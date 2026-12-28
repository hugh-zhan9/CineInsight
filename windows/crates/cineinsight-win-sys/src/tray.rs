use crate::service::WindowsServiceState;

const MENU_ID_OPEN_MAIN: &str = "open_main";
const MENU_ID_QUICK_SCAN: &str = "quick_scan";
const MENU_ID_TOGGLE_AUTOSTART: &str = "toggle_autostart";
const MENU_ID_SVC_INSTALL: &str = "svc_install";
const MENU_ID_SVC_START: &str = "svc_start";
const MENU_ID_SVC_STOP: &str = "svc_stop";
const MENU_ID_SVC_UNINSTALL: &str = "svc_uninstall";
const MENU_ID_OPEN_SETTINGS: &str = "open_settings";
const MENU_ID_QUIT_APP: &str = "quit_app";
const MENU_ID_SERVER_PREFIX: &str = "server:";

/// Typed actions emitted by the Windows system tray icon and context menu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TrayAction {
    OpenMainWindow,
    TriggerQuickScan,
    SelectServerProfile(String),
    ToggleLaunchAtLogin,
    InstallWindowsService,
    StartWindowsService,
    StopWindowsService,
    UninstallWindowsService,
    OpenSettings,
    QuitApplication,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrayServerItem {
    pub id: String,
    pub name: String,
    pub active: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrayStateSnapshot {
    pub status_headline: String,
    pub active_task_count: usize,
    pub servers: Vec<TrayServerItem>,
    pub launch_at_login: bool,
    pub service_state: WindowsServiceState,
}

impl Default for TrayStateSnapshot {
    fn default() -> Self {
        Self {
            status_headline: "○ 正在检测本机引擎…".to_string(),
            active_task_count: 0,
            servers: vec![TrayServerItem {
                id: cineinsight_core::config::LOCAL_PROFILE_ID.to_string(),
                name: "本机引擎".to_string(),
                active: true,
            }],
            launch_at_login: false,
            service_state: WindowsServiceState::NotInstalled,
        }
    }
}

/// Maps a `muda::MenuId` string back into a strongly-typed `TrayAction`.
pub fn parse_menu_id(id: &str) -> Option<TrayAction> {
    if let Some(profile_id) = id.strip_prefix(MENU_ID_SERVER_PREFIX) {
        if !profile_id.is_empty() {
            return Some(TrayAction::SelectServerProfile(profile_id.to_string()));
        }
        return None;
    }
    match id {
        MENU_ID_OPEN_MAIN => Some(TrayAction::OpenMainWindow),
        MENU_ID_QUICK_SCAN => Some(TrayAction::TriggerQuickScan),
        MENU_ID_TOGGLE_AUTOSTART => Some(TrayAction::ToggleLaunchAtLogin),
        MENU_ID_SVC_INSTALL => Some(TrayAction::InstallWindowsService),
        MENU_ID_SVC_START => Some(TrayAction::StartWindowsService),
        MENU_ID_SVC_STOP => Some(TrayAction::StopWindowsService),
        MENU_ID_SVC_UNINSTALL => Some(TrayAction::UninstallWindowsService),
        MENU_ID_OPEN_SETTINGS => Some(TrayAction::OpenSettings),
        MENU_ID_QUIT_APP => Some(TrayAction::QuitApplication),
        _ => None,
    }
}

/// Generates a crisp 32×32 STARVEIL coral-rose (`#F43F5E`) rounded-square RGBA fallback icon
/// for dev runs where the Windows `.exe` icon resource ordinal `1` is not embedded.
pub fn fallback_tray_icon_rgba() -> (Vec<u8>, u32, u32) {
    const SIZE: u32 = 32;
    let mut rgba = vec![0u8; (SIZE * SIZE * 4) as usize];
    let radius = 7.0f32;
    for y in 0..SIZE {
        for x in 0..SIZE {
            let fx = x as f32 + 0.5;
            let fy = y as f32 + 0.5;
            // Rounded square SDF in [2..30]
            let cx = (fx - 16.0).abs() - (14.0 - radius);
            let cy = (fy - 16.0).abs() - (14.0 - radius);
            let dist = (cx.max(0.0).hypot(cy.max(0.0))) + cx.max(cy).min(0.0) - radius;
            if dist <= 0.5 {
                let alpha = ((0.5 - dist).clamp(0.0, 1.0) * 255.0) as u8;
                // Simple white play triangle in center
                let in_play = (12.0..=22.5).contains(&fx)
                    && (fy - 16.0).abs() <= (22.5 - fx) * 0.62;
                let idx = ((y * SIZE + x) * 4) as usize;
                if in_play {
                    rgba[idx] = 255;
                    rgba[idx + 1] = 255;
                    rgba[idx + 2] = 255;
                    rgba[idx + 3] = alpha;
                } else {
                    // Coral-rose gradient #FB5678 -> #F43F5E
                    let t = (fx + fy) / 64.0;
                    rgba[idx] = (251.0 + (244.0 - 251.0) * t) as u8;
                    rgba[idx + 1] = (86.0 + (63.0 - 86.0) * t) as u8;
                    rgba[idx + 2] = (120.0 + (94.0 - 120.0) * t) as u8;
                    rgba[idx + 3] = alpha;
                }
            }
        }
    }
    (rgba, SIZE, SIZE)
}

#[cfg(target_os = "windows")]
mod imp {
    use std::sync::{Arc, OnceLock, RwLock};

    use cineinsight_core::error::ApiError;
    use tokio::sync::mpsc;
    use tray_icon::menu::{
        CheckMenuItem, IsMenuItem, Menu, MenuEvent, MenuItem, PredefinedMenuItem, Submenu,
    };
    use tray_icon::{Icon, MouseButton, TrayIcon, TrayIconBuilder, TrayIconEvent};

    use super::{
        fallback_tray_icon_rgba, parse_menu_id, TrayAction, TrayStateSnapshot,
        MENU_ID_OPEN_MAIN, MENU_ID_OPEN_SETTINGS, MENU_ID_QUICK_SCAN, MENU_ID_QUIT_APP,
        MENU_ID_SERVER_PREFIX, MENU_ID_SVC_INSTALL, MENU_ID_SVC_START, MENU_ID_SVC_STOP,
        MENU_ID_SVC_UNINSTALL, MENU_ID_TOGGLE_AUTOSTART,
    };
    use crate::service::WindowsServiceState;

    static ACTIVE_TX: OnceLock<RwLock<Option<mpsc::UnboundedSender<TrayAction>>>> = OnceLock::new();
    static TRAY_HANDLER_INSTALLED: OnceLock<()> = OnceLock::new();

    fn active_tx_slot() -> &'static RwLock<Option<mpsc::UnboundedSender<TrayAction>>> {
        ACTIVE_TX.get_or_init(|| RwLock::new(None))
    }

    fn dispatch_action(action: TrayAction) {
        if let Ok(guard) = active_tx_slot().read() {
            if let Some(tx) = guard.as_ref() {
                let _ = tx.send(action);
            }
        }
    }

    fn install_global_handlers(tx: mpsc::UnboundedSender<TrayAction>) {
        if let Ok(mut guard) = active_tx_slot().write() {
            *guard = Some(tx);
        }

        MenuEvent::set_event_handler(Some(Arc::new(|event: MenuEvent| {
            if let Some(action) = parse_menu_id(event.id().as_ref()) {
                dispatch_action(action);
            }
        })));

        // `TrayIconEvent::set_event_handler` uses a OnceLock inside `tray-icon`, so install once
        // and route dynamically through `ACTIVE_TX`.
        TRAY_HANDLER_INSTALLED.get_or_init(|| {
            TrayIconEvent::set_event_handler(Some(|event: TrayIconEvent| {
                if let TrayIconEvent::DoubleClick {
                    button: MouseButton::Left,
                    ..
                } = event
                {
                    dispatch_action(TrayAction::OpenMainWindow);
                }
            }));
        });
    }

    fn load_tray_icon() -> Result<Icon, ApiError> {
        if let Ok(icon) = Icon::from_resource(1, None) {
            return Ok(icon);
        }
        let (rgba, w, h) = fallback_tray_icon_rgba();
        Icon::from_rgba(rgba, w, h)
            .map_err(|e| ApiError::Config(format!("创建系统托盘图标失败: {e}")))
    }

    fn build_tray_menu(state: &TrayStateSnapshot) -> Result<Menu, ApiError> {
        let menu = Menu::new();

        let status_item = MenuItem::new(&state.status_headline, false, None);
        menu.append(&status_item)
            .map_err(|e| ApiError::Config(e.to_string()))?;

        if state.active_task_count > 0 {
            let task_item = MenuItem::new(
                format!("后台任务运行中：{} 项", state.active_task_count),
                false,
                None,
            );
            menu.append(&task_item)
                .map_err(|e| ApiError::Config(e.to_string()))?;
        }

        menu.append(&PredefinedMenuItem::separator())
            .map_err(|e| ApiError::Config(e.to_string()))?;

        let open_main = MenuItem::with_id(MENU_ID_OPEN_MAIN, "打开主窗口", true, None);
        let quick_scan = MenuItem::with_id(MENU_ID_QUICK_SCAN, "立即扫描片库与图库", true, None);
        menu.append_items(&[&open_main as &dyn IsMenuItem, &quick_scan])
            .map_err(|e| ApiError::Config(e.to_string()))?;

        // Dynamic server switcher submenu
        let server_menu = Submenu::new("切换服务器", true);
        for srv in &state.servers {
            let item_id = format!("{MENU_ID_SERVER_PREFIX}{}", srv.id);
            let check = CheckMenuItem::with_id(item_id, &srv.name, true, srv.active, None);
            server_menu
                .append(&check)
                .map_err(|e| ApiError::Config(e.to_string()))?;
        }
        menu.append(&server_menu)
            .map_err(|e| ApiError::Config(e.to_string()))?;

        // Background lifecycle submenu (Auto-start + Windows Service)
        let bg_menu = Submenu::new("后台运行模式", true);
        let autostart_item = CheckMenuItem::with_id(
            MENU_ID_TOGGLE_AUTOSTART,
            "开机自动启动（托盘常驻）",
            true,
            state.launch_at_login,
            None,
        );
        let svc_status_item = MenuItem::new(
            format!("Windows 服务：{}", state.service_state.label()),
            false,
            None,
        );
        bg_menu
            .append_items(&[
                &autostart_item as &dyn IsMenuItem,
                &PredefinedMenuItem::separator(),
                &svc_status_item,
            ])
            .map_err(|e| ApiError::Config(e.to_string()))?;

        match state.service_state {
            WindowsServiceState::NotInstalled => {
                let install = MenuItem::with_id(
                    MENU_ID_SVC_INSTALL,
                    "安装并启动 Windows 服务…",
                    true,
                    None,
                );
                bg_menu
                    .append(&install)
                    .map_err(|e| ApiError::Config(e.to_string()))?;
            }
            WindowsServiceState::Stopped => {
                let start = MenuItem::with_id(MENU_ID_SVC_START, "启动 Windows 服务", true, None);
                let uninstall =
                    MenuItem::with_id(MENU_ID_SVC_UNINSTALL, "卸载 Windows 服务…", true, None);
                bg_menu
                    .append_items(&[&start as &dyn IsMenuItem, &uninstall])
                    .map_err(|e| ApiError::Config(e.to_string()))?;
            }
            WindowsServiceState::Running => {
                let stop = MenuItem::with_id(MENU_ID_SVC_STOP, "停止 Windows 服务", true, None);
                let uninstall =
                    MenuItem::with_id(MENU_ID_SVC_UNINSTALL, "卸载 Windows 服务…", true, None);
                bg_menu
                    .append_items(&[&stop as &dyn IsMenuItem, &uninstall])
                    .map_err(|e| ApiError::Config(e.to_string()))?;
            }
            WindowsServiceState::StartPending
            | WindowsServiceState::StopPending
            | WindowsServiceState::Unknown(_) => {
                let pending = MenuItem::new("服务状态切换中…", false, None);
                bg_menu
                    .append(&pending)
                    .map_err(|e| ApiError::Config(e.to_string()))?;
            }
        }
        menu.append(&bg_menu)
            .map_err(|e| ApiError::Config(e.to_string()))?;

        let settings = MenuItem::with_id(MENU_ID_OPEN_SETTINGS, "设置…", true, None);
        let quit = MenuItem::with_id(MENU_ID_QUIT_APP, "退出析微影策", true, None);
        menu.append_items(&[
            &settings as &dyn IsMenuItem,
            &PredefinedMenuItem::separator(),
            &quit,
        ])
        .map_err(|e| ApiError::Config(e.to_string()))?;

        Ok(menu)
    }

    pub struct TrayController {
        tray: TrayIcon,
        last_state: TrayStateSnapshot,
    }

    impl TrayController {
        pub fn new(
            initial_state: TrayStateSnapshot,
        ) -> Result<(Self, mpsc::UnboundedReceiver<TrayAction>), ApiError> {
            let (tx, rx) = mpsc::unbounded_channel();
            install_global_handlers(tx);

            let icon = load_tray_icon()?;
            let menu = build_tray_menu(&initial_state)?;
            let tooltip = if initial_state.active_task_count > 0 {
                format!("析微影策（{} 项后台任务）", initial_state.active_task_count)
            } else {
                "析微影策".to_string()
            };

            let tray = TrayIconBuilder::new()
                .with_id("cineinsight-tray")
                .with_tooltip(&tooltip)
                .with_menu_on_left_click(false)
                .with_icon(icon)
                .with_menu(Box::new(menu))
                .build()
                .map_err(|e| ApiError::Config(format!("初始化系统托盘失败: {e}")))?;

            Ok((
                Self {
                    tray,
                    last_state: initial_state,
                },
                rx,
            ))
        }

        pub fn update_state(&mut self, state: &TrayStateSnapshot) -> Result<(), ApiError> {
            if &self.last_state == state {
                return Ok(());
            }
            let menu = build_tray_menu(state)?;
            self.tray.set_menu(Some(Box::new(menu)));
            let tooltip = if state.active_task_count > 0 {
                format!("析微影策（{} 项后台任务）", state.active_task_count)
            } else {
                "析微影策".to_string()
            };
            let _ = self.tray.set_tooltip(Some(&tooltip));
            self.last_state = state.clone();
            Ok(())
        }

        pub fn current_state(&self) -> &TrayStateSnapshot {
            &self.last_state
        }
    }

    impl Drop for TrayController {
        fn drop(&mut self) {
            if let Ok(mut guard) = active_tx_slot().write() {
                *guard = None;
            }
            let _ = MenuEvent::set_event_handler(None);
        }
    }
}

#[cfg(not(target_os = "windows"))]
mod imp {
    use cineinsight_core::error::ApiError;
    use tokio::sync::mpsc;

    use super::{TrayAction, TrayStateSnapshot};

    /// Non-Windows stub preserving identical `TrayController` API for macOS/Linux dev & tests.
    pub struct TrayController {
        _tx: mpsc::UnboundedSender<TrayAction>,
        last_state: TrayStateSnapshot,
    }

    impl TrayController {
        pub fn new(
            initial_state: TrayStateSnapshot,
        ) -> Result<(Self, mpsc::UnboundedReceiver<TrayAction>), ApiError> {
            let (tx, rx) = mpsc::unbounded_channel();
            Ok((
                Self {
                    _tx: tx,
                    last_state: initial_state,
                },
                rx,
            ))
        }

        pub fn update_state(&mut self, state: &TrayStateSnapshot) -> Result<(), ApiError> {
            self.last_state = state.clone();
            Ok(())
        }

        pub fn current_state(&self) -> &TrayStateSnapshot {
            &self.last_state
        }
    }
}

pub use imp::TrayController;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_menu_ids_cover_all_tray_actions() {
        assert_eq!(parse_menu_id("open_main"), Some(TrayAction::OpenMainWindow));
        assert_eq!(
            parse_menu_id("quick_scan"),
            Some(TrayAction::TriggerQuickScan)
        );
        assert_eq!(
            parse_menu_id("server:remote-nas-18445"),
            Some(TrayAction::SelectServerProfile(
                "remote-nas-18445".to_string()
            ))
        );
        assert_eq!(parse_menu_id("server:"), None);
        assert_eq!(
            parse_menu_id("toggle_autostart"),
            Some(TrayAction::ToggleLaunchAtLogin)
        );
        assert_eq!(
            parse_menu_id("svc_install"),
            Some(TrayAction::InstallWindowsService)
        );
        assert_eq!(
            parse_menu_id("svc_start"),
            Some(TrayAction::StartWindowsService)
        );
        assert_eq!(
            parse_menu_id("svc_stop"),
            Some(TrayAction::StopWindowsService)
        );
        assert_eq!(
            parse_menu_id("svc_uninstall"),
            Some(TrayAction::UninstallWindowsService)
        );
        assert_eq!(
            parse_menu_id("open_settings"),
            Some(TrayAction::OpenSettings)
        );
        assert_eq!(parse_menu_id("quit_app"), Some(TrayAction::QuitApplication));
        assert_eq!(parse_menu_id("unknown"), None);
    }

    #[test]
    fn fallback_tray_icon_has_valid_rgba_dimensions() {
        let (rgba, w, h) = fallback_tray_icon_rgba();
        assert_eq!(w, 32);
        assert_eq!(h, 32);
        assert_eq!(rgba.len(), (w * h * 4) as usize);
        // Center pixel should be opaque white play glyph.
        let center = ((16 * 32 + 16) * 4) as usize;
        assert_eq!(rgba[center + 3], 255);
    }

    #[test]
    fn tray_controller_updates_state_cleanly() {
        let initial = TrayStateSnapshot::default();
        let (mut controller, _rx) = TrayController::new(initial.clone()).unwrap();
        assert_eq!(controller.current_state(), &initial);

        let mut next = initial;
        next.active_task_count = 2;
        next.launch_at_login = true;
        next.service_state = WindowsServiceState::Running;
        controller.update_state(&next).unwrap();
        assert_eq!(controller.current_state().active_task_count, 2);
        assert!(controller.current_state().launch_at_login);
    }
}
