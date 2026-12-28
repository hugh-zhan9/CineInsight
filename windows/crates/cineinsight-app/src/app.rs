//! Root `CineInsightApp` Iced 0.14 daemon wiring:
//! - Integrates `cineinsight-core`, `cineinsight-win-sys`, `cineinsight-ui`,
//!   `cineinsight-player`, `cineinsight-views-media`, and `cineinsight-views-manage`.
//! - Manages hybrid Windows User-Mode Tray Daemon & optional Windows Service lifecycle,
//!   frameless Win32 chrome subclassing, close-to-tray persistence, single-instance wake,
//!   SSE live updates, global shortcuts, external player handoff (w/ `LocalMediaRelay`),
//!   and clean shutdown.

use std::hash::{Hash, Hasher};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex as StdMutex};
use std::time::Duration;

use cineinsight_core::models::core::AuthStatusResponse;
use cineinsight_core::{
    ApiClient, ApiError, ClientConfig, CredentialVault, InMemoryVault, LocalMediaRelay,
    ServerProfile, SseClient, SseEvent, SseHandle, WindowBounds,
};
use cineinsight_player::{probe_libmpv, LibmpvAvailability, PlayerMessage, PlayerOverlay};
use cineinsight_ui::{
    modal_overlay, popover_overlay, toast_overlay, AppIntent, AppSection, CinemaPalette,
    DaemonServiceAction, DirectoryKind, OverlayKind, PopoverAnchor, ToastLevel, ToastProps,
    TOP_BAR_HEIGHT, WINDOW_MIN_HEIGHT, WINDOW_MIN_WIDTH,
};
use cineinsight_views_manage::{
    ManageMessage, ManageViewsState, OverlaysHostContext, OverlaysMessage, SettingsHostContext,
    SettingsMessage,
};
use cineinsight_views_media::{
    ExploreMessage, ExploreState, HomeMessage, HomeState, LibraryMediaTab, LibraryMessage,
    LibraryState, VideoDetailMessage, VideoDetailState,
};
use cineinsight_win_sys::{
    copy_text_to_clipboard, default_user_data_dir, detect_installed_players, focus_hwnd,
    install_window_chrome, is_autostart_enabled, launch_external_player,
    open_directory_in_explorer, pick_folder, query_service_state, reveal_in_explorer,
    set_autostart_enabled, ChromeHitTestState, DaemonState, DaemonSupervisor, DetectedPlayer,
    DpapiVault, TrayAction, TrayController, TrayServerItem, TrayStateSnapshot, WindowsServiceState,
};
use iced::futures::{SinkExt as _, Stream};
use iced::widget::{container, space, stack};
use iced::window::raw_window_handle::RawWindowHandle;
use iced::{keyboard, window, Background, Element, Length, Padding, Point, Size, Subscription, Task, Theme};
use tokio::sync::{mpsc, Mutex as AsyncMutex};

use crate::shortcuts::{match_global_shortcut, ShortcutAction};
use crate::topbar::{update_chrome_hit_test, view_top_bar, TopBarMessage, TopBarProps};

pub struct ExternalLaunchOutcome {
    relay: Option<LocalMediaRelay>,
    notice: Option<String>,
}

impl std::fmt::Debug for ExternalLaunchOutcome {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ExternalLaunchOutcome")
            .field("relay_active", &self.relay.is_some())
            .field("notice", &self.notice)
            .finish()
    }
}

pub type ExternalLaunchResult = Result<Arc<StdMutex<Option<ExternalLaunchOutcome>>>, String>;

#[derive(Debug, Clone)]
pub enum AppMessage {
    // Lifecycle & Window
    BootstrapConnect,
    DaemonEnsured(DaemonState, WindowsServiceState),
    AuthStatusChecked(Result<AuthStatusResponse, ApiError>),
    BadgesRefreshed(Option<usize>, Option<usize>),
    WindowOpened(window::Id),
    WindowHandleReady(window::Id, Option<isize>),
    WindowScaleFactor(window::Id, f32),
    WindowResized(window::Id, Size),
    WindowMaximizedChanged(window::Id, bool),
    WindowCloseRequested(window::Id),
    WindowClosed(window::Id),
    WakeSignal,
    QuitFinished,

    // Native Tray, SSE & Keyboard
    TrayEvent(TrayAction),
    SseEvent(SseEvent),
    KeyboardEvent(keyboard::Event),

    // Top Bar & Feature Views
    TopBar(TopBarMessage),
    Home(HomeMessage),
    VideosLibrary(LibraryMessage),
    PhotosLibrary(LibraryMessage),
    VideoDetail(VideoDetailMessage),
    Explore(ExploreMessage),
    Manage(ManageMessage),
    Player(PlayerMessage),

    // Async Platform Operations
    LocalFolderPicked(DirectoryKind, Option<PathBuf>),
    LocalDirectoryAdded(DirectoryKind, Result<(), String>),
    QuickScanDone(Result<(), String>),
    ContentAnalysisStarted(Result<(), String>),
    ExternalPlayerLaunched(ExternalLaunchResult),
    ExplorerRevealed(Result<(), String>),
    DaemonServiceCompleted(DaemonServiceAction, Result<(DaemonState, WindowsServiceState), String>),
    ToastDismissTick(u64),
}

struct UnboundedChannelSub<T> {
    id: u64,
    rx: Arc<AsyncMutex<mpsc::UnboundedReceiver<T>>>,
}

impl<T> Hash for UnboundedChannelSub<T> {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.id.hash(state);
    }
}

struct BoundedChannelSub<T> {
    id: u64,
    rx: Arc<AsyncMutex<mpsc::Receiver<T>>>,
}

impl<T> Hash for BoundedChannelSub<T> {
    fn hash<H: Hasher>(&self, state: &mut H) {
        self.id.hash(state);
    }
}

fn stream_tray_events(sub: &UnboundedChannelSub<TrayAction>) -> impl Stream<Item = AppMessage> {
    let rx = Arc::clone(&sub.rx);
    iced::stream::channel(
        64,
        move |mut output: iced::futures::channel::mpsc::Sender<AppMessage>| async move {
            let mut guard = rx.lock().await;
            while let Some(action) = guard.recv().await {
                if output.send(AppMessage::TrayEvent(action)).await.is_err() {
                    break;
                }
            }
            std::future::pending::<()>().await;
        },
    )
}

fn stream_wake_events(sub: &UnboundedChannelSub<()>) -> impl Stream<Item = AppMessage> {
    let rx = Arc::clone(&sub.rx);
    iced::stream::channel(
        16,
        move |mut output: iced::futures::channel::mpsc::Sender<AppMessage>| async move {
            let mut guard = rx.lock().await;
            while guard.recv().await.is_some() {
                if output.send(AppMessage::WakeSignal).await.is_err() {
                    break;
                }
            }
            std::future::pending::<()>().await;
        },
    )
}

fn stream_sse_events(sub: &BoundedChannelSub<SseEvent>) -> impl Stream<Item = AppMessage> {
    let rx = Arc::clone(&sub.rx);
    iced::stream::channel(
        128,
        move |mut output: iced::futures::channel::mpsc::Sender<AppMessage>| async move {
            let mut guard = rx.lock().await;
            while let Some(ev) = guard.recv().await {
                if output.send(AppMessage::SseEvent(ev)).await.is_err() {
                    break;
                }
            }
            std::future::pending::<()>().await;
        },
    )
}

pub struct CineInsightApp {
    // Core configuration & services
    config: ClientConfig,
    vault: Arc<dyn CredentialVault>,
    api: ApiClient,
    daemon: DaemonSupervisor,
    daemon_state: DaemonState,
    service_state: WindowsServiceState,
    libmpv_availability: LibmpvAvailability,
    cached_libmpv_detail: String,
    cached_active_profile: ServerProfile,
    cached_all_profiles: Vec<ServerProfile>,
    detected_players: Vec<DetectedPlayer>,

    // Native tray, wake IPC & SSE streams
    tray: Option<TrayController>,
    tray_rx: Option<Arc<AsyncMutex<mpsc::UnboundedReceiver<TrayAction>>>>,
    wake_tx: mpsc::UnboundedSender<()>,
    wake_rx: Arc<AsyncMutex<mpsc::UnboundedReceiver<()>>>,
    sse_handle: Option<SseHandle>,
    sse_rx: Option<Arc<AsyncMutex<mpsc::Receiver<SseEvent>>>>,
    sse_generation: u64,
    external_relay: Option<LocalMediaRelay>,

    // Main window & frameless Win32 chrome state
    chrome_state: Arc<ChromeHitTestState>,
    main_window_id: Option<window::Id>,
    main_hwnd: Option<isize>,
    window_visible: bool,
    window_size: Size,
    window_scale_factor: f32,
    is_maximized: bool,
    is_fullscreen: bool,
    is_quitting: bool,

    // Navigation, global overlays & notifications
    selected_section: AppSection,
    active_detail_video_id: Option<u64>,
    active_overlay: Option<OverlayKind>,
    active_task_count: usize,
    pending_inbox_count: usize,
    toast: Option<ToastProps>,
    toast_generation: u64,

    // Feature view states
    home: HomeState,
    videos_library: LibraryState,
    photos_library: LibraryState,
    video_detail: VideoDetailState,
    explore: ExploreState,
    manage: ManageViewsState,
    player: PlayerOverlay,
}

impl CineInsightApp {
    pub fn boot(start_minimized: bool) -> (Self, Task<AppMessage>) {
        let mut config = ClientConfig::load_default().unwrap_or_else(|err| {
            tracing::warn!(error = %err, "Failed to load client.json; falling back to defaults");
            ClientConfig::default()
        });

        // Sync persisted auto-start toggle with real registry state on Windows.
        if let Ok(actual_autostart) = is_autostart_enabled() {
            if cfg!(target_os = "windows") {
                config.launch_at_login = actual_autostart;
            }
        }

        let vault: Arc<dyn CredentialVault> = match DpapiVault::open_default() {
            Ok(v) => Arc::new(v),
            Err(err) => {
                tracing::warn!(error = %err, "DPAPI vault unavailable; falling back to in-memory vault");
                Arc::new(InMemoryVault::new())
            }
        };

        let active_profile = config.active_profile();
        let all_profiles = config.all_profiles();
        let api = ApiClient::new(active_profile.clone(), Arc::clone(&vault))
            .unwrap_or_else(|_| {
                ApiClient::new(ServerProfile::local_default(), Arc::clone(&vault))
                    .expect("local default ApiClient")
            });

        let daemon = DaemonSupervisor::with_defaults();
        let service_state = query_service_state();
        let libmpv_availability = probe_libmpv();
        let cached_libmpv_detail = libmpv_availability.status_label();
        let detected_players = detect_installed_players();
        let chrome_state = Arc::new(ChromeHitTestState::new());

        let (wake_tx, wake_rx) = mpsc::unbounded_channel();

        let initial_window_size = Size::new(
            config.window_bounds.width.max(WINDOW_MIN_WIDTH),
            config.window_bounds.height.max(WINDOW_MIN_HEIGHT),
        );

        let mut app = Self {
            config,
            vault,
            api,
            daemon,
            daemon_state: DaemonState::Idle,
            service_state,
            libmpv_availability,
            cached_libmpv_detail,
            cached_active_profile: active_profile,
            cached_all_profiles: all_profiles,
            detected_players,
            tray: None,
            tray_rx: None,
            wake_tx,
            wake_rx: Arc::new(AsyncMutex::new(wake_rx)),
            sse_handle: None,
            sse_rx: None,
            sse_generation: 0,
            external_relay: None,
            chrome_state,
            main_window_id: None,
            main_hwnd: None,
            window_visible: !start_minimized,
            window_size: initial_window_size,
            window_scale_factor: 1.0,
            is_maximized: false,
            is_fullscreen: false,
            is_quitting: false,
            selected_section: AppSection::Home,
            active_detail_video_id: None,
            active_overlay: None,
            active_task_count: 0,
            pending_inbox_count: 0,
            toast: None,
            toast_generation: 0,
            home: HomeState::new(),
            videos_library: LibraryState::new(LibraryMediaTab::Videos),
            photos_library: LibraryState::new(LibraryMediaTab::Photos),
            video_detail: VideoDetailState::new(0),
            explore: ExploreState::new(),
            manage: ManageViewsState::new(),
            player: PlayerOverlay::new(),
        };

        let initial_tray = app.build_tray_snapshot();
        match TrayController::new(initial_tray) {
            Ok((controller, rx)) => {
                app.tray = Some(controller);
                app.tray_rx = Some(Arc::new(AsyncMutex::new(rx)));
            }
            Err(err) => {
                tracing::warn!(error = %err, "System tray initialization failed");
            }
        }

        // Always open the main top-level window (hidden when `--minimized`) so Win32
        // `chrome_subclass_proc` is installed on its live `HWND` and can receive
        // `CineInsight.WakeMainWindow` broadcasts from a second instance launch.
        let tasks = vec![
            Task::done(AppMessage::BootstrapConnect),
            app.open_main_window(!start_minimized),
        ];

        (app, Task::batch(tasks))
    }

    pub fn title(&self, _window: window::Id) -> String {
        "析微影策".to_string()
    }

    pub fn palette(&self) -> CinemaPalette {
        CinemaPalette::for_mode(self.config.appearance_mode)
    }

    pub fn theme(&self, _window: window::Id) -> Theme {
        self.palette().to_iced_theme()
    }

    pub fn style(&self, _theme: &Theme) -> iced::theme::Style {
        let p = self.palette();
        iced::theme::Style {
            background_color: p.canvas,
            text_color: p.ink_primary,
        }
    }

    pub fn subscription(&self) -> Subscription<AppMessage> {
        let mut subs = vec![
            window::open_events().map(AppMessage::WindowOpened),
            window::close_requests().map(AppMessage::WindowCloseRequested),
            window::close_events().map(AppMessage::WindowClosed),
            window::resize_events().map(|(id, size)| AppMessage::WindowResized(id, size)),
            iced::event::listen_with(filter_window_rescaled),
            Subscription::run_with(
                UnboundedChannelSub {
                    id: 0x0001_0001,
                    rx: Arc::clone(&self.wake_rx),
                },
                stream_wake_events,
            ),
        ];

        // Subscribe to global keyboard events ONLY when the embedded player is closed, because
        // `PlayerOverlay::subscription()` already owns `keyboard::listen()` while open (avoiding
        // double-dispatch of Space/M/F/F11/Left/Right/Esc).
        if !self.player.is_open() {
            subs.push(keyboard::listen().map(AppMessage::KeyboardEvent));
        }

        if let Some(tray_rx) = &self.tray_rx {
            subs.push(Subscription::run_with(
                UnboundedChannelSub {
                    id: 0x0001_0002,
                    rx: Arc::clone(tray_rx),
                },
                stream_tray_events,
            ));
        }

        if let Some(sse_rx) = &self.sse_rx {
            subs.push(Subscription::run_with(
                BoundedChannelSub {
                    id: 0x0002_0000 + self.sse_generation,
                    rx: Arc::clone(sse_rx),
                },
                stream_sse_events,
            ));
        }

        // Feature-scoped subscriptions (Home hero carousel, Detail analysis poll, Charts poll, Player)
        if self.window_visible && self.main_window_id.is_some() {
            if self.player.is_open() {
                subs.push(self.player.subscription().map(AppMessage::Player));
            } else {
                if self.active_detail_video_id.is_some() {
                    subs.push(self.video_detail.subscription().map(AppMessage::VideoDetail));
                } else if self.selected_section == AppSection::Home {
                    subs.push(self.home.subscription().map(AppMessage::Home));
                }
                subs.push(self.manage.subscription().map(AppMessage::Manage));
            }
        }

        Subscription::batch(subs)
    }

    pub fn update(&mut self, message: AppMessage) -> Task<AppMessage> {
        match message {
            AppMessage::BootstrapConnect => self.connect_to_active_server(),

            AppMessage::DaemonEnsured(daemon_state, service_state) => {
                self.daemon_state = daemon_state;
                self.service_state = service_state;
                self.sync_tray();
                self.check_auth_and_load_task()
            }

            AppMessage::AuthStatusChecked(res) => match res {
                Ok(auth) => {
                    if (auth.pin_required || auth.token_required) && !auth.authenticated {
                        self.stop_sse();
                        self.active_overlay = Some(OverlayKind::AuthGate);
                        self.sync_tray();
                        self.manage
                            .open_overlay(&self.api, OverlayKind::AuthGate)
                            .map(AppMessage::Manage)
                    } else {
                        if self.active_overlay == Some(OverlayKind::AuthGate) {
                            self.active_overlay = None;
                        }
                        self.start_sse();
                        self.sync_tray();
                        Task::batch([
                            self.load_active_stage(false),
                            self.refresh_badges_task(),
                        ])
                    }
                }
                Err(ApiError::PinRequired | ApiError::TokenRequired) => {
                    self.stop_sse();
                    self.active_overlay = Some(OverlayKind::AuthGate);
                    self.sync_tray();
                    self.manage
                        .open_overlay(&self.api, OverlayKind::AuthGate)
                        .map(AppMessage::Manage)
                }
                Err(_) => {
                    // Still load Home so disconnected state renders cleanly with retry button.
                    self.sync_tray();
                    self.load_active_stage(false)
                }
            },

            AppMessage::BadgesRefreshed(tasks, inbox) => {
                if let Some(t) = tasks {
                    self.active_task_count = t;
                }
                if let Some(i) = inbox {
                    self.pending_inbox_count = i;
                }
                self.sync_tray();
                Task::none()
            }

            AppMessage::WindowOpened(id) => {
                self.main_window_id = Some(id);
                let handle_task = window::run(id, extract_win32_hwnd)
                    .map(move |hwnd| AppMessage::WindowHandleReady(id, hwnd));
                let scale_task = window::scale_factor(id)
                    .map(move |s| AppMessage::WindowScaleFactor(id, s));
                let max_task = window::is_maximized(id)
                    .map(move |m| AppMessage::WindowMaximizedChanged(id, m));
                self.sync_chrome_hit_test();
                Task::batch([handle_task, scale_task, max_task])
            }

            AppMessage::WindowHandleReady(id, hwnd) => {
                if self.main_window_id == Some(id) {
                    self.main_hwnd = hwnd;
                    if let Some(raw_hwnd) = hwnd {
                        if let Err(err) = install_window_chrome(
                            raw_hwnd,
                            Arc::clone(&self.chrome_state),
                            Some(self.wake_tx.clone()),
                        ) {
                            tracing::warn!(error = %err, "Failed to install Win32 frameless chrome");
                        }
                    }
                    self.sync_chrome_hit_test();
                }
                Task::none()
            }

            AppMessage::WindowScaleFactor(id, scale) => {
                if self.main_window_id == Some(id) {
                    self.window_scale_factor = scale;
                    self.sync_chrome_hit_test();
                }
                Task::none()
            }

            AppMessage::WindowResized(id, size) => {
                if self.main_window_id == Some(id) {
                    self.window_size = size;
                    if !self.is_maximized && !self.is_fullscreen {
                        self.config.window_bounds = WindowBounds {
                            width: size.width.max(WINDOW_MIN_WIDTH),
                            height: size.height.max(WINDOW_MIN_HEIGHT),
                            maximized: false,
                            ..self.config.window_bounds
                        };
                    }
                    self.sync_chrome_hit_test();
                    return window::is_maximized(id)
                        .map(move |m| AppMessage::WindowMaximizedChanged(id, m));
                }
                Task::none()
            }

            AppMessage::WindowMaximizedChanged(id, maximized) => {
                if self.main_window_id == Some(id) && self.is_maximized != maximized {
                    self.is_maximized = maximized;
                    self.config.window_bounds.maximized = maximized;
                    self.sync_chrome_hit_test();
                }
                Task::none()
            }

            AppMessage::WindowCloseRequested(id) => {
                if self.is_quitting {
                    return window::close(id);
                }
                if self.config.minimize_to_tray_on_close {
                    self.hide_main_window_to_tray()
                } else {
                    self.begin_clean_quit()
                }
            }

            AppMessage::WindowClosed(id) => {
                if self.main_window_id == Some(id) {
                    self.main_window_id = None;
                    self.main_hwnd = None;
                    self.window_visible = false;
                }
                Task::none()
            }

            AppMessage::WakeSignal => self.open_or_focus_main_window(),

            AppMessage::QuitFinished => iced::exit(),

            AppMessage::TrayEvent(action) => self.handle_tray_action(action),

            AppMessage::SseEvent(event) => self.handle_sse_event(event),

            AppMessage::KeyboardEvent(ev) => self.handle_keyboard_event(ev),

            AppMessage::TopBar(msg) => self.handle_topbar_message(msg),

            AppMessage::Home(msg) => {
                let (task, intents) = self.home.update(msg, &self.api);
                let mut tasks = vec![task.map(AppMessage::Home)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::VideosLibrary(msg) => {
                let (task, intents) = self.videos_library.update(msg, &self.api);
                let mut tasks = vec![task.map(AppMessage::VideosLibrary)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::PhotosLibrary(msg) => {
                let (task, intents) = self.photos_library.update(msg, &self.api);
                let mut tasks = vec![task.map(AppMessage::PhotosLibrary)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::VideoDetail(msg) => {
                let (task, intents) = self.video_detail.update(msg, &self.api);
                let mut tasks = vec![task.map(AppMessage::VideoDetail)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::Explore(msg) => {
                let (task, intents) = self.explore.update(msg, &self.api);
                let mut tasks = vec![task.map(AppMessage::Explore)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::Manage(msg) => {
                let (task, intents) = self.manage.update(&self.api, msg);
                let mut tasks = vec![task.map(AppMessage::Manage)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::Player(msg) => {
                if let PlayerMessage::KeyPressed(ref ev) = msg {
                    if self.player.handle_key_event(ev).is_none() {
                        if let Some(shortcut) = match_global_shortcut(ev) {
                            if !matches!(shortcut, ShortcutAction::DismissTopLayer) {
                                return self.execute_global_shortcut(shortcut);
                            }
                        }
                        return Task::none();
                    }
                }
                let was_fs = self.player.is_fullscreen();
                let (task, intents) = self.player.update(msg);
                let now_fs = self.player.is_fullscreen();
                if was_fs != now_fs {
                    self.is_fullscreen = now_fs;
                    self.sync_chrome_hit_test();
                }
                let mut tasks = vec![task.map(AppMessage::Player)];
                tasks.push(self.apply_intents(intents));
                Task::batch(tasks)
            }

            AppMessage::LocalFolderPicked(kind, maybe_path) => {
                let Some(path) = maybe_path else {
                    return Task::none();
                };
                let api = self.api.clone();
                let path_str = path.to_string_lossy().to_string();
                let kind_str = kind.as_api_str().to_string();
                let scan_action = match kind {
                    DirectoryKind::Video => "scan_videos",
                    DirectoryKind::Image => "scan_images",
                };
                Task::perform(
                    async move {
                        api.add_directory(&kind_str, &path_str, "")
                            .await
                            .map_err(|e| e.to_string())?;
                        let _ = api.trigger_task_action(scan_action, None).await;
                        Ok(())
                    },
                    move |res| AppMessage::LocalDirectoryAdded(kind, res),
                )
            }

            AppMessage::LocalDirectoryAdded(_kind, res) => match res {
                Ok(()) => {
                    let mut tasks = vec![
                        self.show_toast("已添加目录，正在扫描入库…", ToastLevel::Success),
                        self.refresh_active_stage(true),
                        self.refresh_badges_task(),
                    ];
                    if self.active_overlay == Some(OverlayKind::Settings) {
                        tasks.push(
                            self.manage
                                .open_overlay(&self.api, OverlayKind::Settings)
                                .map(AppMessage::Manage),
                        );
                    }
                    Task::batch(tasks)
                }
                Err(err) => self.show_toast(err, ToastLevel::Error),
            },

            AppMessage::QuickScanDone(res) => match res {
                Ok(()) => Task::batch([
                    self.show_toast("已开始增量扫描片库与图库", ToastLevel::Info),
                    self.refresh_badges_task(),
                    self.manage
                        .refresh_on_tasks_event(&self.api)
                        .map(AppMessage::Manage),
                ]),
                Err(err) => self.show_toast(err, ToastLevel::Error),
            },

            AppMessage::ContentAnalysisStarted(res) => match res {
                Ok(()) => Task::batch([
                    self.show_toast("已开始分析视频内容", ToastLevel::Info),
                    self.refresh_badges_task(),
                ]),
                Err(err) => self.show_toast(err, ToastLevel::Error),
            },

            AppMessage::ExternalPlayerLaunched(res) => match res {
                Ok(slot) => {
                    if let Ok(mut guard) = slot.lock() {
                        if let Some(outcome) = guard.take() {
                            if let Some(relay) = outcome.relay {
                                if let Some(mut prev) = self.external_relay.replace(relay) {
                                    prev.stop();
                                }
                            }
                            if let Some(notice) = outcome.notice {
                                return self.show_toast(notice, ToastLevel::Info);
                            }
                        }
                    }
                    Task::none()
                }
                Err(err) => self.show_toast(err, ToastLevel::Error),
            },

            AppMessage::ExplorerRevealed(res) => match res {
                Ok(()) => Task::none(),
                Err(err) => self.show_toast(err, ToastLevel::Error),
            },

            AppMessage::DaemonServiceCompleted(action, res) => match res {
                Ok((daemon_state, service_state)) => {
                    self.daemon_state = daemon_state;
                    self.service_state = service_state;
                    self.sync_tray();
                    let msg = match action {
                        DaemonServiceAction::InstallAndStart => "已安装并启动 Windows 服务（开机后台运行）",
                        DaemonServiceAction::Start => "Windows 服务已启动",
                        DaemonServiceAction::Stop => "Windows 服务已停止",
                        DaemonServiceAction::Uninstall => "已卸载 Windows 服务",
                        DaemonServiceAction::RestartManaged => "已重启本机引擎",
                        DaemonServiceAction::OpenLogsDir => "已打开日志目录",
                    };
                    Task::batch([
                        self.show_toast(msg, ToastLevel::Success),
                        self.check_auth_and_load_task(),
                    ])
                }
                Err(err) => {
                    self.service_state = query_service_state();
                    self.sync_tray();
                    self.show_toast(err, ToastLevel::Error)
                }
            },

            AppMessage::ToastDismissTick(gen) => {
                if self.toast_generation == gen {
                    self.toast = None;
                }
                Task::none()
            }
        }
    }

    pub fn view(&self, _window: window::Id) -> Element<'_, AppMessage> {
        let palette = self.palette();
        let is_local = self.api.profile().is_local;
        let on_hero =
            self.selected_section == AppSection::Home && self.active_detail_video_id.is_none();

        let stage_content: Element<'_, AppMessage> = if self.active_detail_video_id.is_some() {
            container(
                self.video_detail
                    .view(palette, is_local)
                    .map(AppMessage::VideoDetail),
            )
            .padding(Padding {
                top: TOP_BAR_HEIGHT,
                right: 0.0,
                bottom: 0.0,
                left: 0.0,
            })
            .width(Length::Fill)
            .height(Length::Fill)
            .into()
        } else {
            let inner: Element<'_, AppMessage> = match self.selected_section {
                AppSection::Home => self.home.view(palette, is_local).map(AppMessage::Home),
                AppSection::Library => self
                    .videos_library
                    .view(palette, is_local)
                    .map(AppMessage::VideosLibrary),
                AppSection::Photos => self
                    .photos_library
                    .view(palette, is_local)
                    .map(AppMessage::PhotosLibrary),
                AppSection::Explore => self
                    .explore
                    .view(palette, is_local)
                    .map(AppMessage::Explore),
                AppSection::PeopleCollections => self
                    .manage
                    .view_people_collections(palette, is_local)
                    .map(AppMessage::Manage),
                AppSection::DiscoverDownloads => self
                    .manage
                    .view_discover_downloads(palette)
                    .map(AppMessage::Manage),
                AppSection::InboxTasks => self
                    .manage
                    .view_inbox_tasks(palette)
                    .map(AppMessage::Manage),
            };

            if on_hero {
                inner
            } else {
                container(inner)
                    .padding(Padding {
                        top: TOP_BAR_HEIGHT,
                        right: 0.0,
                        bottom: 0.0,
                        left: 0.0,
                    })
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .into()
            }
        };

        let base_canvas = container(stage_content)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.canvas)),
                text_color: Some(palette.ink_primary),
                ..Default::default()
            });

        let lightbox_open = self.is_photo_lightbox_open();
        let status_snap = self.api.status_snapshot();

        let top_bar_layer: Element<'_, AppMessage> = if self.player.is_open() || lightbox_open {
            space::horizontal().width(Length::Shrink).into()
        } else {
            view_top_bar(
                palette,
                TopBarProps {
                    selected_section: self.selected_section,
                    has_active_detail: self.active_detail_video_id.is_some(),
                    appearance_mode: self.config.appearance_mode,
                    is_connected: status_snap.is_connected,
                    daemon_state: &self.daemon_state,
                    active_task_count: self.active_task_count,
                    pending_inbox_count: self.pending_inbox_count,
                    is_maximized: self.is_maximized,
                    is_fullscreen: self.is_fullscreen,
                },
            )
            .map(AppMessage::TopBar)
        };

        let mut layered: Element<'_, AppMessage> = stack![base_canvas, top_bar_layer]
            .width(Length::Fill)
            .height(Length::Fill)
            .into();

        // Layer global overlays (Settings, Spotlight, AuthGate, TopBar popovers, AddRemote, FsPicker)
        if self.active_overlay == Some(OverlayKind::Settings) {
            let settings_host = SettingsHostContext {
                active_profile: &self.cached_active_profile,
                all_profiles: &self.cached_all_profiles,
                preferred_player: self.config.preferred_player,
                custom_external_player_path: &self.config.custom_external_player_path,
                launch_at_login: self.config.launch_at_login,
                daemon_state: &self.daemon_state,
                service_state: self.service_state,
                libmpv_ready: self.libmpv_availability.is_available(),
                libmpv_detail: &self.cached_libmpv_detail,
                detected_players: &self.detected_players,
            };
            layered = modal_overlay(
                layered,
                self.manage
                    .view_settings(palette, &settings_host)
                    .map(AppMessage::Manage),
                AppMessage::Manage(ManageMessage::Settings(SettingsMessage::CloseModal)),
            );
        }

        if let Some(kind) = self
            .active_overlay
            .filter(|&k| k != OverlayKind::Settings)
        {
            let overlays_host = OverlaysHostContext {
                active_profile: &self.cached_active_profile,
                all_profiles: &self.cached_all_profiles,
                active_task_count: self.active_task_count,
                pin_required: status_snap.pin_required,
                token_required: status_snap.token_required,
            };
            layered = match kind {
                OverlayKind::QuickSearch => modal_overlay(
                    layered,
                    self.manage
                        .overlays
                        .view_spotlight_sheet(palette)
                        .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                    AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::SpotlightClose)),
                ),
                OverlayKind::AuthGate => modal_overlay(
                    layered,
                    self.manage
                        .overlays
                        .view_auth_gate_sheet(palette, &overlays_host)
                        .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                    AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::AuthCancel)),
                ),
                OverlayKind::MobilePairing => popover_overlay(
                    palette,
                    layered,
                    self.manage
                        .overlays
                        .view_mobile_pairing_popover(palette)
                        .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                    PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 290.0,
                    },
                    AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::DismissOverlay(
                        OverlayKind::MobilePairing,
                    ))),
                ),
                OverlayKind::QuickTasks => popover_overlay(
                    palette,
                    layered,
                    self.manage
                        .overlays
                        .view_quick_tasks_popover(palette, &overlays_host)
                        .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                    PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 214.0,
                    },
                    AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::DismissOverlay(
                        OverlayKind::QuickTasks,
                    ))),
                ),
                OverlayKind::ServerSwitcher => popover_overlay(
                    palette,
                    layered,
                    self.manage
                        .overlays
                        .view_server_switcher_popover(palette, &overlays_host)
                        .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                    PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 152.0,
                    },
                    AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::DismissOverlay(
                        OverlayKind::ServerSwitcher,
                    ))),
                ),
                OverlayKind::Settings => layered,
            };
        }

        if self.manage.overlays.show_add_remote_sheet {
            layered = modal_overlay(
                layered,
                self.manage
                    .overlays
                    .view_add_remote_sheet(palette)
                    .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::CloseAddRemoteSheet)),
            );
        }

        if self.manage.overlays.fs_picker.is_open() {
            layered = modal_overlay(
                layered,
                self.manage
                    .overlays
                    .view_remote_folder_picker_sheet(palette)
                    .map(|m| AppMessage::Manage(ManageMessage::Overlays(m))),
                AppMessage::Manage(ManageMessage::Overlays(OverlaysMessage::FsPickerClose)),
            );
        }

        // Immersive embedded libmpv Cinema Player overlay
        if self.player.is_open() {
            layered = stack![
                layered,
                self.player.view(palette).map(AppMessage::Player),
            ]
            .width(Length::Fill)
            .height(Length::Fill)
            .into();
        }

        // Top-center floating toast
        if self.toast.is_some() {
            layered = stack![layered, toast_overlay(palette, self.toast.as_ref())]
                .width(Length::Fill)
                .height(Length::Fill)
                .into();
        }

        layered
    }

    // MARK: - Window, Tray & Connection Helpers

    fn open_main_window(&mut self, visible: bool) -> Task<AppMessage> {
        let position = match (self.config.window_bounds.x, self.config.window_bounds.y) {
            (Some(x), Some(y)) => window::Position::Specific(Point::new(x, y)),
            _ => window::Position::Centered,
        };
        let settings = window::Settings {
            size: Size::new(
                self.config.window_bounds.width.max(WINDOW_MIN_WIDTH),
                self.config.window_bounds.height.max(WINDOW_MIN_HEIGHT),
            ),
            min_size: Some(Size::new(WINDOW_MIN_WIDTH, WINDOW_MIN_HEIGHT)),
            position,
            visible,
            decorations: false,
            exit_on_close_request: false,
            ..Default::default()
        };
        let (id, open_task) = window::open(settings);
        self.main_window_id = Some(id);
        self.window_visible = visible;
        open_task.discard()
    }

    fn open_or_focus_main_window(&mut self) -> Task<AppMessage> {
        if let Some(id) = self.main_window_id {
            let was_hidden = !self.window_visible;
            self.window_visible = true;
            let mut tasks = Vec::new();
            if was_hidden {
                tasks.push(
                    window::set_mode(id, window::Mode::Windowed).chain(window::gain_focus(id)),
                );
                tasks.push(self.refresh_active_stage(true));
            } else {
                tasks.push(window::gain_focus(id));
            }
            if let Some(hwnd) = self.main_hwnd {
                focus_hwnd(hwnd);
            }
            return Task::batch(tasks);
        }

        self.open_main_window(true)
    }

    fn hide_main_window_to_tray(&mut self) -> Task<AppMessage> {
        self.save_config_quietly();
        let mut tasks = Vec::new();
        if self.player.is_open() {
            let (player_task, intents) = self.player.close();
            tasks.push(player_task.map(AppMessage::Player));
            tasks.push(self.apply_intents(intents));
            self.is_fullscreen = false;
        }
        self.window_visible = false;
        // Keep the top-level HWND alive (Hidden) so Win32 `chrome_subclass_proc` continues
        // receiving `CineInsight.WakeMainWindow` single-instance broadcasts while in tray.
        if let Some(id) = self.main_window_id {
            tasks.push(window::set_mode(id, window::Mode::Hidden));
        }
        Task::batch(tasks)
    }

    fn begin_clean_quit(&mut self) -> Task<AppMessage> {
        if self.is_quitting {
            return Task::none();
        }
        self.is_quitting = true;
        self.stop_sse();
        if let Some(mut relay) = self.external_relay.take() {
            relay.stop();
        }
        let mut pre_tasks = vec![self.close_active_detail().discard()];
        if self.player.is_open() {
            let (player_task, _) = self.player.close();
            pre_tasks.push(player_task.discard());
        }
        self.save_config_quietly();

        let daemon = self.daemon.clone();
        let stop_task = Task::perform(
            async move {
                let _ = tokio::task::spawn_blocking(move || {
                    daemon.stop_managed_gracefully();
                })
                .await;
            },
            |()| AppMessage::QuitFinished,
        );
        // Sequence close-time HTTP requests (final watch progress & QA cancel) strictly
        // BEFORE stopping the managed local daemon and exiting the Iced event loop.
        Task::batch(pre_tasks).chain(stop_task)
    }

    fn connect_to_active_server(&mut self) -> Task<AppMessage> {
        self.stop_sse();
        if self.api.profile().is_local {
            self.daemon_state = DaemonState::Checking;
            self.sync_tray();
            let daemon = self.daemon.clone();
            Task::perform(
                async move {
                    let daemon_state = daemon.ensure_running().await;
                    let service_state = tokio::task::spawn_blocking(query_service_state)
                        .await
                        .unwrap_or(WindowsServiceState::NotInstalled);
                    (daemon_state, service_state)
                },
                |(ds, ss)| AppMessage::DaemonEnsured(ds, ss),
            )
        } else {
            self.sync_tray();
            self.check_auth_and_load_task()
        }
    }

    fn check_auth_and_load_task(&self) -> Task<AppMessage> {
        let api = self.api.clone();
        Task::perform(
            async move { api.fetch_auth_status().await },
            AppMessage::AuthStatusChecked,
        )
    }

    fn refresh_badges_task(&self) -> Task<AppMessage> {
        let api = self.api.clone();
        Task::perform(
            async move {
                let tasks = api.fetch_tasks().await.ok().map(|t| t.active_count);
                let inbox = api
                    .fetch_inbox()
                    .await
                    .ok()
                    .map(|i| i.pending_total.max(0) as usize);
                (tasks, inbox)
            },
            |(t, i)| AppMessage::BadgesRefreshed(t, i),
        )
    }

    fn start_sse(&mut self) {
        if self.sse_handle.is_some() {
            return;
        }
        let (rx, handle) = SseClient::start(self.api.clone());
        self.sse_generation = self.sse_generation.wrapping_add(1);
        self.sse_handle = Some(handle);
        self.sse_rx = Some(Arc::new(AsyncMutex::new(rx)));
    }

    fn stop_sse(&mut self) {
        if let Some(handle) = self.sse_handle.take() {
            handle.stop();
        }
        self.sse_rx = None;
    }

    fn sync_chrome_hit_test(&self) {
        update_chrome_hit_test(
            self.window_size,
            self.window_scale_factor,
            self.is_maximized,
            self.is_fullscreen,
            self.active_detail_video_id.is_some(),
            &self.chrome_state,
        );
    }

    fn build_tray_snapshot(&self) -> TrayStateSnapshot {
        let active = self.config.active_profile();
        let connected = self.api.status_snapshot().is_connected;
        let status_headline = if connected {
            if active.is_local {
                format!("● {}（{}）", active.name, self.daemon_state.label())
            } else {
                format!("● {}（{}）", active.name, active.address_summary())
            }
        } else if active.is_local {
            format!("○ {}", self.daemon_state.label())
        } else {
            format!("○ 未连接 {}", active.name)
        };

        let servers = self
            .config
            .all_profiles()
            .into_iter()
            .map(|p| TrayServerItem {
                active: p.id == active.id,
                id: p.id,
                name: p.name,
            })
            .collect();

        TrayStateSnapshot {
            status_headline,
            active_task_count: self.active_task_count,
            servers,
            launch_at_login: self.config.launch_at_login,
            service_state: self.service_state,
        }
    }

    fn sync_tray(&mut self) {
        let snap = self.build_tray_snapshot();
        if let Some(tray) = self.tray.as_mut() {
            if let Err(err) = tray.update_state(&snap) {
                tracing::warn!(error = %err, "Failed to update system tray menu");
            }
        }
    }

    fn save_config_quietly(&self) {
        if let Err(err) = self.config.save_default() {
            tracing::warn!(error = %err, "Failed to save client.json");
        }
    }

    fn show_toast(&mut self, text: impl Into<String>, level: ToastLevel) -> Task<AppMessage> {
        self.toast_generation = self.toast_generation.wrapping_add(1);
        let gen = self.toast_generation;
        self.toast = Some(ToastProps {
            text: text.into(),
            level,
        });
        let secs = if matches!(level, ToastLevel::Error) {
            4200
        } else {
            2600
        };
        Task::perform(
            async move {
                tokio::time::sleep(Duration::from_millis(secs)).await;
            },
            move |()| AppMessage::ToastDismissTick(gen),
        )
    }

    fn close_active_detail(&mut self) -> Task<AppMessage> {
        if self.active_detail_video_id.take().is_some() {
            self.video_detail
                .close(&self.api)
                .map(AppMessage::VideoDetail)
        } else {
            Task::none()
        }
    }

    fn is_photo_lightbox_open(&self) -> bool {
        self.videos_library.photo_viewer.is_some()
            || self.photos_library.photo_viewer.is_some()
            || self.explore.photo_viewer.is_some()
    }

    fn load_active_stage(&mut self, silent: bool) -> Task<AppMessage> {
        if let Some(vid) = self.active_detail_video_id {
            return self
                .video_detail
                .load_all(&self.api, silent)
                .map(AppMessage::VideoDetail)
                .chain(Task::none())
                .map(move |m| {
                    let _ = vid;
                    m
                });
        }
        match self.selected_section {
            AppSection::Home => self.home.load(&self.api, silent).map(AppMessage::Home),
            AppSection::Library => {
                if silent {
                    self.videos_library
                        .reload(&self.api, true)
                        .map(AppMessage::VideosLibrary)
                } else {
                    self.videos_library
                        .load_initial(&self.api)
                        .map(AppMessage::VideosLibrary)
                }
            }
            AppSection::Photos => {
                if silent {
                    self.photos_library
                        .reload(&self.api, true)
                        .map(AppMessage::PhotosLibrary)
                } else {
                    self.photos_library
                        .load_initial(&self.api)
                        .map(AppMessage::PhotosLibrary)
                }
            }
            AppSection::Explore => self
                .explore
                .load_initial(&self.api)
                .map(AppMessage::Explore),
            AppSection::PeopleCollections
            | AppSection::DiscoverDownloads
            | AppSection::InboxTasks => self
                .manage
                .load_section(&self.api, self.selected_section)
                .map(AppMessage::Manage),
        }
    }

    fn refresh_active_stage(&mut self, silent: bool) -> Task<AppMessage> {
        self.load_active_stage(silent)
    }

    // MARK: - Event Handlers

    fn handle_tray_action(&mut self, action: TrayAction) -> Task<AppMessage> {
        match action {
            TrayAction::OpenMainWindow => self.open_or_focus_main_window(),
            TrayAction::TriggerQuickScan => self.apply_intent(AppIntent::TriggerQuickScan),
            TrayAction::SelectServerProfile(profile_id) => {
                self.apply_intent(AppIntent::SelectServerProfile {
                    profile_id,
                    token_override: None,
                })
            }
            TrayAction::ToggleLaunchAtLogin => {
                let next = !self.config.launch_at_login;
                self.apply_intent(AppIntent::SetLaunchAtLogin(next))
            }
            TrayAction::InstallWindowsService => {
                self.apply_intent(AppIntent::DaemonService(DaemonServiceAction::InstallAndStart))
            }
            TrayAction::StartWindowsService => {
                self.apply_intent(AppIntent::DaemonService(DaemonServiceAction::Start))
            }
            TrayAction::StopWindowsService => {
                self.apply_intent(AppIntent::DaemonService(DaemonServiceAction::Stop))
            }
            TrayAction::UninstallWindowsService => {
                self.apply_intent(AppIntent::DaemonService(DaemonServiceAction::Uninstall))
            }
            TrayAction::OpenSettings => {
                let open_win = self.open_or_focus_main_window();
                let open_set = self.apply_intent(AppIntent::OpenOverlay(OverlayKind::Settings));
                Task::batch([open_win, open_set])
            }
            TrayAction::QuitApplication => self.begin_clean_quit(),
        }
    }

    fn handle_sse_event(&mut self, event: SseEvent) -> Task<AppMessage> {
        match event {
            SseEvent::Connected => {
                self.sync_tray();
                Task::none()
            }
            SseEvent::Disconnected(_) => {
                self.sync_tray();
                Task::none()
            }
            SseEvent::Heartbeat => Task::none(),
            SseEvent::AuthRequired => {
                self.stop_sse();
                self.active_overlay = Some(OverlayKind::AuthGate);
                self.sync_tray();
                self.manage
                    .open_overlay(&self.api, OverlayKind::AuthGate)
                    .map(AppMessage::Manage)
            }
            SseEvent::MediaState(_) => {
                let mut tasks = vec![self.refresh_badges_task()];
                if self.window_visible && self.main_window_id.is_some() {
                    if self.active_detail_video_id.is_some() {
                        tasks.push(
                            self.video_detail
                                .refresh_on_media_state(&self.api)
                                .map(AppMessage::VideoDetail),
                        );
                    } else {
                        match self.selected_section {
                            AppSection::Home => tasks.push(
                                self.home
                                    .refresh_on_media_state(&self.api)
                                    .map(AppMessage::Home),
                            ),
                            AppSection::Library => tasks.push(
                                self.videos_library
                                    .refresh_on_media_state(&self.api)
                                    .map(AppMessage::VideosLibrary),
                            ),
                            AppSection::Photos => tasks.push(
                                self.photos_library
                                    .refresh_on_media_state(&self.api)
                                    .map(AppMessage::PhotosLibrary),
                            ),
                            AppSection::Explore => tasks.push(
                                self.explore
                                    .refresh_on_media_state(&self.api)
                                    .map(AppMessage::Explore),
                            ),
                            other => tasks.push(
                                self.manage
                                    .refresh_on_media_state(&self.api, other)
                                    .map(AppMessage::Manage),
                            ),
                        }
                    }
                }
                Task::batch(tasks)
            }
            SseEvent::Tasks(ev) => {
                self.active_task_count = ev.active_count.max(0) as usize;
                self.sync_tray();
                if self.window_visible
                    && self.main_window_id.is_some()
                    && self.selected_section == AppSection::InboxTasks
                {
                    self.manage
                        .refresh_on_tasks_event(&self.api)
                        .map(AppMessage::Manage)
                } else {
                    Task::none()
                }
            }
        }
    }

    fn handle_keyboard_event(&mut self, ev: keyboard::Event) -> Task<AppMessage> {
        // 1. Active Photo Lightbox gets Left / Right / Esc.
        if self.selected_section == AppSection::Photos && self.photos_library.photo_viewer.is_some()
        {
            if let Some(lmsg) = self.photos_library.handle_keyboard_event(&ev) {
                return self.update(AppMessage::PhotosLibrary(lmsg));
            }
        }
        if self.selected_section == AppSection::Library
            && self.videos_library.photo_viewer.is_some()
        {
            if let Some(lmsg) = self.videos_library.handle_keyboard_event(&ev) {
                return self.update(AppMessage::VideosLibrary(lmsg));
            }
        }
        if self.selected_section == AppSection::Explore && self.explore.photo_viewer.is_some() {
            if let Some(emsg) = self.explore.handle_keyboard_event(&ev) {
                return self.update(AppMessage::Explore(emsg));
            }
        }

        // 2. Global Windows Ctrl / Ctrl+Shift / Esc shortcuts.
        let Some(shortcut) = match_global_shortcut(&ev) else {
            return Task::none();
        };
        self.execute_global_shortcut(shortcut)
    }

    fn execute_global_shortcut(&mut self, shortcut: ShortcutAction) -> Task<AppMessage> {
        match shortcut {
            ShortcutAction::Quit => self.begin_clean_quit(),
            ShortcutAction::QuickSearch => {
                self.apply_intent(AppIntent::ToggleOverlay(OverlayKind::QuickSearch))
            }
            ShortcutAction::RefreshCurrentView => Task::batch([
                self.refresh_active_stage(false),
                self.refresh_badges_task(),
            ]),
            ShortcutAction::TriggerQuickScan => self.apply_intent(AppIntent::TriggerQuickScan),
            ShortcutAction::ToggleAppearance => self.apply_intent(AppIntent::ToggleAppearance),
            ShortcutAction::OpenSettings => {
                self.apply_intent(AppIntent::ToggleOverlay(OverlayKind::Settings))
            }
            ShortcutAction::SwitchSection(sec) => self.apply_intent(AppIntent::Navigate(sec)),
            ShortcutAction::DismissTopLayer => {
                if self.manage.overlays.fs_picker.is_open() {
                    self.update(AppMessage::Manage(ManageMessage::Overlays(
                        OverlaysMessage::FsPickerClose,
                    )))
                } else if self.manage.overlays.show_add_remote_sheet {
                    self.update(AppMessage::Manage(ManageMessage::Overlays(
                        OverlaysMessage::CloseAddRemoteSheet,
                    )))
                } else if let Some(kind) = self.active_overlay {
                    if kind != OverlayKind::AuthGate {
                        self.active_overlay = None;
                    }
                    Task::none()
                } else if self.active_detail_video_id.is_some() {
                    self.apply_intent(AppIntent::CloseVideoDetail)
                } else {
                    Task::none()
                }
            }
        }
    }

    fn handle_topbar_message(&mut self, msg: TopBarMessage) -> Task<AppMessage> {
        match msg {
            TopBarMessage::SelectSection(sec) => self.apply_intent(AppIntent::Navigate(sec)),
            TopBarMessage::CloseDetail => self.apply_intent(AppIntent::CloseVideoDetail),
            TopBarMessage::ToggleOverlay(kind) => {
                self.apply_intent(AppIntent::ToggleOverlay(kind))
            }
            TopBarMessage::ToggleAppearance => self.apply_intent(AppIntent::ToggleAppearance),
            TopBarMessage::DragWindow => {
                if let Some(id) = self.main_window_id {
                    window::drag(id)
                } else {
                    Task::none()
                }
            }
            TopBarMessage::MinimizeWindow => {
                if let Some(id) = self.main_window_id {
                    window::minimize(id, true)
                } else {
                    Task::none()
                }
            }
            TopBarMessage::ToggleMaximizeWindow => {
                if let Some(id) = self.main_window_id {
                    self.is_maximized = !self.is_maximized;
                    self.sync_chrome_hit_test();
                    window::toggle_maximize(id)
                } else {
                    Task::none()
                }
            }
            TopBarMessage::CloseToTray => {
                if self.config.minimize_to_tray_on_close {
                    self.hide_main_window_to_tray()
                } else {
                    self.begin_clean_quit()
                }
            }
        }
    }

    // MARK: - Unified AppIntent Router

    fn apply_intents(&mut self, intents: Vec<AppIntent>) -> Task<AppMessage> {
        if intents.is_empty() {
            return Task::none();
        }
        let tasks: Vec<Task<AppMessage>> = intents
            .into_iter()
            .map(|intent| self.apply_intent(intent))
            .collect();
        Task::batch(tasks)
    }

    fn apply_intent(&mut self, intent: AppIntent) -> Task<AppMessage> {
        match intent {
            AppIntent::Navigate(section) => {
                let close_task = self.close_active_detail();
                self.active_overlay = None;
                self.selected_section = section;
                self.sync_chrome_hit_test();
                Task::batch([close_task, self.load_active_stage(false)])
            }

            AppIntent::OpenVideoDetail(video_id) => {
                self.active_overlay = None;
                self.active_detail_video_id = Some(video_id);
                self.sync_chrome_hit_test();
                self.video_detail
                    .open_video(video_id, &self.api)
                    .map(AppMessage::VideoDetail)
            }

            AppIntent::CloseVideoDetail => {
                let close_task = self.close_active_detail();
                self.sync_chrome_hit_test();
                close_task
            }

            AppIntent::OpenLibraryWithFilter(pill) => {
                let close_task = self.close_active_detail();
                self.active_overlay = None;
                self.selected_section = AppSection::Library;
                self.sync_chrome_hit_test();
                Task::batch([
                    close_task,
                    self.videos_library
                        .apply_filter_and_reload(pill, &self.api)
                        .map(AppMessage::VideosLibrary),
                ])
            }

            AppIntent::OpenLibraryWithTag(tag_id) => {
                let close_task = self.close_active_detail();
                self.active_overlay = None;
                self.selected_section = AppSection::Library;
                self.sync_chrome_hit_test();
                Task::batch([
                    close_task,
                    self.videos_library
                        .apply_tag_and_reload(tag_id, &self.api)
                        .map(AppMessage::VideosLibrary),
                ])
            }

            AppIntent::OpenBtSearch(query) => {
                let close_task = self.close_active_detail();
                self.active_overlay = None;
                self.selected_section = AppSection::DiscoverDownloads;
                self.sync_chrome_hit_test();
                Task::batch([
                    close_task,
                    self.manage
                        .open_bt_search(&self.api, query)
                        .map(AppMessage::Manage),
                ])
            }

            AppIntent::OpenInboxTab(tab_name) => {
                let close_task = self.close_active_detail();
                self.active_overlay = None;
                self.selected_section = AppSection::InboxTasks;
                self.sync_chrome_hit_test();
                Task::batch([
                    close_task,
                    self.manage
                        .open_inbox_tab(&self.api, &tab_name)
                        .map(AppMessage::Manage),
                ])
            }

            AppIntent::PlayVideo(req) => {
                if !req.force_embedded && !self.config.preferred_player.is_embedded() {
                    return self.apply_intent(AppIntent::OpenExternalPlayer {
                        video_id: req.video_id,
                        start_seconds: if req.start_seconds > 1.0 {
                            Some(req.start_seconds)
                        } else {
                            None
                        },
                    });
                }
                self.active_overlay = None;
                self.player
                    .open(req, self.api.clone())
                    .map(AppMessage::Player)
            }

            AppIntent::ClosePlayer => {
                let mut tasks = Vec::new();
                if self.player.is_open() {
                    let (t, _) = self.player.close();
                    tasks.push(t.map(AppMessage::Player));
                }
                if self.is_fullscreen {
                    self.is_fullscreen = false;
                    self.sync_chrome_hit_test();
                    if let Some(id) = self.main_window_id {
                        tasks.push(window::set_mode(id, window::Mode::Windowed));
                    }
                }
                tasks.push(self.refresh_active_stage(true));
                Task::batch(tasks)
            }

            AppIntent::OpenExternalPlayer {
                video_id,
                start_seconds,
            } => {
                let api = self.api.clone();
                let preferred = self.config.preferred_player;
                let custom_path = if self.config.custom_external_player_path.trim().is_empty() {
                    None
                } else {
                    Some(PathBuf::from(
                        self.config.custom_external_player_path.trim(),
                    ))
                };
                Task::perform(
                    async move {
                        let mut relay: Option<LocalMediaRelay> = None;
                        let target = if api.profile().is_local {
                            match api.fetch_video_local_info(video_id).await {
                                Ok(info) if info.exists && !info.path.is_empty() => info.path,
                                _ => {
                                    let url = api
                                        .video_media_url(video_id)
                                        .ok_or_else(|| "无法构建视频流地址".to_string())?;
                                    if api.needs_media_relay() {
                                        let r = LocalMediaRelay::start(
                                            url.to_string(),
                                            api.auth_headers(),
                                            api.streaming_client(),
                                        )
                                        .await
                                        .map_err(|e| e.to_string())?;
                                        let u = r.local_url().to_string();
                                        relay = Some(r);
                                        u
                                    } else {
                                        url.to_string()
                                    }
                                }
                            }
                        } else {
                            let url = api
                                .video_media_url(video_id)
                                .ok_or_else(|| "无法构建远程视频流地址".to_string())?;
                            if api.needs_media_relay() {
                                let r = LocalMediaRelay::start(
                                    url.to_string(),
                                    api.auth_headers(),
                                    api.streaming_client(),
                                )
                                .await
                                .map_err(|e| e.to_string())?;
                                let u = r.local_url().to_string();
                                relay = Some(r);
                                u
                            } else {
                                url.to_string()
                            }
                        };

                        let notice = tokio::task::spawn_blocking(move || {
                            launch_external_player(
                                preferred,
                                custom_path.as_deref(),
                                &target,
                                start_seconds,
                            )
                        })
                        .await
                        .map_err(|e| format!("外部播放器任务异常: {e}"))?
                        .map_err(|e| e.to_string())?;

                        Ok(Arc::new(StdMutex::new(Some(ExternalLaunchOutcome {
                            relay,
                            notice,
                        }))))
                    },
                    AppMessage::ExternalPlayerLaunched,
                )
            }

            AppIntent::RevealInExplorer(video_id) => {
                if !self.api.profile().is_local {
                    return self.show_toast(
                        "远程服务器暂不支持在本地资源管理器中显示",
                        ToastLevel::Error,
                    );
                }
                let api = self.api.clone();
                Task::perform(
                    async move {
                        let info = api
                            .fetch_video_local_info(video_id)
                            .await
                            .map_err(|e| format!("获取本地路径失败：{e}"))?;
                        if !info.exists || info.path.is_empty() {
                            return Err("本地文件不存在或磁盘未挂载".to_string());
                        }
                        let path = PathBuf::from(info.path);
                        tokio::task::spawn_blocking(move || reveal_in_explorer(Path::new(&path)))
                            .await
                            .map_err(|e| e.to_string())?
                            .map_err(|e| e.to_string())
                    },
                    AppMessage::ExplorerRevealed,
                )
            }

            AppIntent::OpenOverlay(kind) => {
                self.active_overlay = Some(kind);
                if kind == OverlayKind::Settings {
                    self.libmpv_availability = probe_libmpv();
                    self.cached_libmpv_detail = self.libmpv_availability.status_label();
                    self.detected_players = detect_installed_players();
                    self.service_state = query_service_state();
                }
                self.manage
                    .open_overlay(&self.api, kind)
                    .map(AppMessage::Manage)
            }

            AppIntent::CloseOverlay(kind) => {
                if self.active_overlay == Some(kind) {
                    self.active_overlay = None;
                }
                if kind == OverlayKind::AuthGate && self.api.status_snapshot().is_connected {
                    self.start_sse();
                    self.sync_tray();
                }
                Task::none()
            }

            AppIntent::ToggleOverlay(kind) => {
                if self.active_overlay == Some(kind) {
                    self.active_overlay = None;
                    Task::none()
                } else {
                    self.apply_intent(AppIntent::OpenOverlay(kind))
                }
            }

            AppIntent::OpenTagEditor { video_id } => {
                self.apply_intent(AppIntent::OpenVideoDetail(video_id))
            }

            AppIntent::PromptAddLocalDirectory(kind) => {
                if !self.api.profile().is_local {
                    return self
                        .manage
                        .open_remote_folder_picker(&self.api, kind)
                        .map(AppMessage::Manage);
                }
                let title = match kind {
                    DirectoryKind::Video => "选择要纳入片库扫描的本地影片文件夹",
                    DirectoryKind::Image => "选择要纳入图库扫描的本地图片文件夹",
                };
                Task::perform(
                    async move { pick_folder(title).await },
                    move |picked| AppMessage::LocalFolderPicked(kind, picked),
                )
            }

            AppIntent::TriggerQuickScan => {
                let api = self.api.clone();
                Task::perform(
                    async move {
                        api.trigger_task_action("scan_videos", None)
                            .await
                            .map_err(|e| e.to_string())?;
                        let _ = api.trigger_task_action("scan_images", None).await;
                        Ok(())
                    },
                    AppMessage::QuickScanDone,
                )
            }

            AppIntent::StartContentAnalysis {
                video_id,
                quality_tier,
            } => {
                let api = self.api.clone();
                let tier = quality_tier.unwrap_or_default();
                Task::perform(
                    async move {
                        api.start_content_analysis(video_id, &tier)
                            .await
                            .map(|_| ())
                            .map_err(|e| e.to_string())
                    },
                    AppMessage::ContentAnalysisStarted,
                )
            }

            AppIntent::ToggleAppearance => {
                let next = self.config.appearance_mode.toggled();
                self.apply_intent(AppIntent::SetAppearance(next))
            }

            AppIntent::SetAppearance(mode) => {
                self.config.appearance_mode = mode;
                self.save_config_quietly();
                Task::none()
            }

            AppIntent::SetPreferredPlayer(player) => {
                self.config.preferred_player = player;
                self.save_config_quietly();
                Task::none()
            }

            AppIntent::SetCustomExternalPlayer(path) => {
                self.config.custom_external_player_path = path;
                self.save_config_quietly();
                Task::none()
            }

            AppIntent::SetLaunchAtLogin(enabled) => match set_autostart_enabled(enabled) {
                Ok(()) => {
                    self.config.launch_at_login = enabled;
                    self.save_config_quietly();
                    self.sync_tray();
                    self.show_toast(
                        if enabled {
                            "已开启开机自动启动（托盘常驻）"
                        } else {
                            "已关闭开机自动启动"
                        },
                        ToastLevel::Info,
                    )
                }
                Err(err) => self.show_toast(err.to_string(), ToastLevel::Error),
            },

            AppIntent::SelectServerProfile {
                profile_id,
                token_override,
            } => {
                let target = self
                    .config
                    .all_profiles()
                    .into_iter()
                    .find(|p| p.id == profile_id)
                    .unwrap_or_else(ServerProfile::local_default);
                self.switch_active_profile(target, token_override.as_deref())
            }

            AppIntent::AddRemoteProfile { profile, token } => {
                let mut clean = profile;
                clean.is_local = false;
                if !token.trim().is_empty() {
                    let key = self.vault.token_account(&clean.id);
                    if let Err(err) = self.vault.save(&key, token.trim()) {
                        return self.show_toast(
                            format!("保存远程服务器令牌失败：{err}"),
                            ToastLevel::Error,
                        );
                    }
                }
                self.config.upsert_remote_profile(clean.clone());
                self.save_config_quietly();
                self.switch_active_profile(clean, Some(token.trim()))
            }

            AppIntent::RemoveRemoteProfile(id) => {
                let _ = self.vault.delete(&self.vault.token_account(&id));
                let _ = self.vault.delete(&self.vault.session_account(&id));
                let was_active = self.config.active_profile_id == id;
                self.config.remove_remote_profile(&id);
                self.cached_active_profile = self.config.active_profile();
                self.cached_all_profiles = self.config.all_profiles();
                self.save_config_quietly();
                self.sync_tray();
                if was_active {
                    self.switch_active_profile(ServerProfile::local_default(), None)
                } else {
                    self.show_toast("已移除远程服务器配置", ToastLevel::Info)
                }
            }

            AppIntent::DaemonService(action) => self.handle_daemon_service_action(action),

            AppIntent::RefreshLibrary => {
                if self.active_overlay == Some(OverlayKind::AuthGate) {
                    self.active_overlay = None;
                    self.start_sse();
                }
                let mut tasks = vec![self.refresh_active_stage(true)];
                if self.active_overlay == Some(OverlayKind::Settings) {
                    tasks.push(
                        self.manage
                            .open_overlay(&self.api, OverlayKind::Settings)
                            .map(AppMessage::Manage),
                    );
                }
                Task::batch(tasks)
            }

            AppIntent::RefreshTasks => {
                let mut tasks = vec![self.refresh_badges_task()];
                if self.selected_section == AppSection::InboxTasks {
                    tasks.push(
                        self.manage
                            .refresh_on_tasks_event(&self.api)
                            .map(AppMessage::Manage),
                    );
                }
                Task::batch(tasks)
            }

            AppIntent::RefreshBadges => self.refresh_badges_task(),

            AppIntent::InvalidateImageCache(maybe_substr) => {
                let cache = self.api.image_cache();
                if let Some(sub) = maybe_substr {
                    cache.evict_matching(&sub);
                } else {
                    cache.clear();
                }
                Task::none()
            }

            AppIntent::ShowToast { text, level } => self.show_toast(text, level),

            AppIntent::CopyToClipboard { text, toast } => match copy_text_to_clipboard(&text) {
                Ok(()) => {
                    if let Some(msg) = toast {
                        self.show_toast(msg, ToastLevel::Info)
                    } else {
                        Task::none()
                    }
                }
                Err(err) => self.show_toast(err.to_string(), ToastLevel::Error),
            },

            AppIntent::QuitApplication => self.begin_clean_quit(),
        }
    }

    fn switch_active_profile(
        &mut self,
        profile: ServerProfile,
        token_override: Option<&str>,
    ) -> Task<AppMessage> {
        self.stop_sse();
        let close_detail_task = self.close_active_detail();
        if let Some(mut relay) = self.external_relay.take() {
            relay.stop();
        }
        self.config.active_profile_id = profile.id.clone();
        self.cached_active_profile = self.config.active_profile();
        self.cached_all_profiles = self.config.all_profiles();
        self.save_config_quietly();

        if let Err(err) = self.api.switch_profile(profile, token_override) {
            return Task::batch([
                close_detail_task,
                self.show_toast(format!("切换服务器失败：{err}"), ToastLevel::Error),
            ]);
        }

        self.active_overlay = None;
        self.active_task_count = 0;
        self.pending_inbox_count = 0;
        self.home.clear_for_profile_switch();
        self.videos_library.clear_for_profile_switch();
        self.photos_library.clear_for_profile_switch();
        self.video_detail.clear_for_profile_switch();
        self.explore.clear_for_profile_switch();
        self.manage.clear_for_profile_switch();
        self.sync_chrome_hit_test();
        self.sync_tray();

        Task::batch([close_detail_task, self.connect_to_active_server()])
    }

    fn handle_daemon_service_action(&mut self, action: DaemonServiceAction) -> Task<AppMessage> {
        let daemon = self.daemon.clone();
        let hwnd = self.main_hwnd;

        if action == DaemonServiceAction::OpenLogsDir {
            let dir = daemon.logs_dir();
            return match open_directory_in_explorer(&dir) {
                Ok(()) => self.show_toast("已打开日志目录", ToastLevel::Info),
                Err(err) => self.show_toast(err.to_string(), ToastLevel::Error),
            };
        }

        Task::perform(
            async move {
                let res: Result<DaemonState, ApiError> = match action {
                    DaemonServiceAction::InstallAndStart => match default_user_data_dir() {
                        Ok(data_dir) => {
                            daemon
                                .install_and_switch_to_service(&data_dir, None, hwnd)
                                .await
                        }
                        Err(e) => Err(e),
                    },
                    DaemonServiceAction::Start => daemon.start_windows_service(hwnd).await,
                    DaemonServiceAction::Stop => {
                        daemon.stop_windows_service(hwnd).await.map(|_| DaemonState::Idle)
                    }
                    DaemonServiceAction::Uninstall => {
                        daemon.uninstall_service_and_fallback(hwnd, true).await
                    }
                    DaemonServiceAction::RestartManaged => Ok(daemon.restart_managed().await),
                    DaemonServiceAction::OpenLogsDir => Ok(daemon.state()),
                };
                let svc = tokio::task::spawn_blocking(query_service_state)
                    .await
                    .unwrap_or(WindowsServiceState::NotInstalled);
                res.map(|ds| (ds, svc)).map_err(|e| e.to_string())
            },
            move |res| AppMessage::DaemonServiceCompleted(action, res),
        )
    }
}

fn filter_window_rescaled(
    event: iced::Event,
    _status: iced::event::Status,
    id: window::Id,
) -> Option<AppMessage> {
    match event {
        iced::Event::Window(window::Event::Rescaled(scale)) => {
            Some(AppMessage::WindowScaleFactor(id, scale))
        }
        _ => None,
    }
}

fn extract_win32_hwnd(window: &dyn iced::Window) -> Option<isize> {
    let handle = window.window_handle().ok()?;
    match handle.as_raw() {
        RawWindowHandle::Win32(win32) => Some(win32.hwnd.get()),
        _ => None,
    }
}
