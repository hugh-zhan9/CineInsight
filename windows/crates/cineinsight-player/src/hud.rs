//! STARVEIL Immersive Cinema Player Stage & HUD Overlay matching
//! `macos/CineInsightMac/Player/EmbeddedPlayerViews.swift` and #10 Section 4.

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Instant;

use cineinsight_core::models::detail::{SaveBookmarkRequest, SubtitleGenerationStatus};
use cineinsight_core::{ApiClient, LocalMediaRelay, TempSubtitleFile};
use cineinsight_ui::components::{popover_overlay, PopoverAnchor};
use cineinsight_ui::formatting::{clean_title, format_duration};
use cineinsight_ui::icons::{icon, Icon};
use cineinsight_ui::intent::{AppIntent, PlayerLaunchRequest, ToastLevel};
use cineinsight_ui::theme::{
    coral_cta_button, coral_pill_button, danger_button, font_bold, font_medium, font_semibold,
    hairline_rule, modal_container, primary_cta_button, slider_style, subtle_button,
    text_input_style, with_alpha, CinemaPalette, CAPTION_SIZE, METADATA_SIZE, RADIUS_LG,
    RADIUS_PILL, RADIUS_SM, TOP_BAR_HEIGHT,
};
use cineinsight_win_sys::{open_directory_in_explorer, pick_subtitle_file};
use iced::border::Border;
use iced::gradient::{ColorStop, Linear};
use iced::keyboard::{self, key::Named, Key};
use iced::widget::{
    button, column, container, mouse_area, opaque, row, rule, slider, space, stack, text,
    text_input,
};
use iced::{
    Alignment, Background, Color, Element, Gradient, Length, Padding, Radians, Subscription, Task,
};

use crate::engine::{MpvEngine, PlayerTrackOption};
use crate::loader::{probe_libmpv, LibmpvAvailability, MpvLibrary};
use crate::surface::{video_surface_view, VideoFrameSource};
use crate::sync::{
    should_auto_hide_hud, should_refresh_tracks, ProgressReport, ProgressSyncTracker,
    SubGenHotLoadAction, SubGenPollState, SUBGEN_POLL_INTERVAL, TELEMETRY_POLL_INTERVAL,
};

pub const PLAYBACK_SPEEDS: &[f64] = &[0.75, 1.0, 1.25, 1.5, 2.0];
pub const ASR_LANG_OPTIONS: &[(&str, &str)] = &[
    ("auto", "自动"),
    ("zh", "中文"),
    ("en", "英语"),
    ("ja", "日语"),
    ("ko", "韩语"),
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum ActivePopover {
    #[default]
    None,
    Bookmark,
    Subtitle,
    Audio,
    Speed,
}

pub struct PreparedMedia {
    pub session_token: u64,
    pub local_path: Option<String>,
    pub target_uri: String,
    pub relay: Option<LocalMediaRelay>,
}

impl std::fmt::Debug for PreparedMedia {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PreparedMedia")
            .field("session_token", &self.session_token)
            .field("local_path", &self.local_path)
            .field("target_uri", &self.target_uri)
            .field("relay_active", &self.relay.is_some())
            .finish()
    }
}

#[derive(Debug, Clone)]
pub enum PlayerMessage {
    MediaPrepared(Result<Arc<std::sync::Mutex<Option<PreparedMedia>>>, (u64, String)>),
    RemoteSrtLoaded(u64, Option<Arc<TempSubtitleFile>>),
    SubGenStatusLoaded(u64, bool, Result<SubtitleGenerationStatus, String>),
    SubGenActionCompleted(u64, Result<(), String>),
    TelemetryTick,
    FrameTick,
    SubGenPollTick,
    BumpHud,
    StageClicked,
    TogglePause,
    SeekRelative(f64),
    ScrubChanged(f64),
    ScrubCommitted,
    VolumeChanged(f64),
    ToggleMute,
    SetSpeed(f64),
    SelectSubtitleTrack(i64),
    SelectAudioTrack(i64),
    PromptExternalSubtitle,
    ExternalSubtitlePicked(Option<PathBuf>),
    TogglePopover(ActivePopover),
    ClosePopover,
    BookmarkTitleChanged(String),
    SaveBookmark,
    BookmarkSaved(Result<String, String>),
    SetSubGenLang(String),
    StartSubGen,
    CancelSubGen,
    OpenInExternalPlayer,
    RevealInExplorer,
    OpenAppDirectory,
    ToggleFullscreen,
    CloseRequested,
    ProgressSynced(Result<(), String>),
    KeyPressed(keyboard::Event),
}

/// Self-contained STARVEIL embedded cinema player stage managed by `cineinsight-app`.
pub struct PlayerOverlay {
    session_token: u64,
    request: Option<PlayerLaunchRequest>,
    api: Option<ApiClient>,

    engine: Option<Arc<MpvEngine>>,
    frame_source: Option<Arc<dyn VideoFrameSource>>,
    missing_libmpv: Option<LibmpvAvailability>,
    software_surface_override: bool,

    resolved_local_path: Option<String>,
    resolved_target_uri: Option<String>,
    media_relay: Option<LocalMediaRelay>,
    temp_remote_srt: Option<Arc<TempSubtitleFile>>,

    // Live playback telemetry
    position: f64,
    duration: f64,
    is_paused: bool,
    is_buffering: bool,
    volume: f64,
    is_muted: bool,
    speed: f64,
    active_sub_id: i64,
    active_audio_id: i64,
    subtitle_tracks: Vec<PlayerTrackOption>,
    audio_tracks: Vec<PlayerTrackOption>,
    is_scrubbing: bool,
    scrub_draft: f64,
    playback_error: Option<String>,

    // HUD & popovers
    hud_visible: bool,
    last_interaction_at: Instant,
    active_popover: ActivePopover,
    bookmark_title: String,
    is_fullscreen: bool,
    telemetry_tick: u64,
    last_rendered_gen: u64,

    // Sync & subtitle generation
    progress_sync: Option<ProgressSyncTracker>,
    sub_gen: SubGenPollState,
}

impl Default for PlayerOverlay {
    fn default() -> Self {
        Self::new()
    }
}

impl PlayerOverlay {
    pub fn new() -> Self {
        Self {
            session_token: 0,
            request: None,
            api: None,
            engine: None,
            frame_source: None,
            missing_libmpv: None,
            software_surface_override: false,
            resolved_local_path: None,
            resolved_target_uri: None,
            media_relay: None,
            temp_remote_srt: None,
            position: 0.0,
            duration: 0.0,
            is_paused: false,
            is_buffering: false,
            volume: 100.0,
            is_muted: false,
            speed: 1.0,
            active_sub_id: 0,
            active_audio_id: 0,
            subtitle_tracks: Vec::new(),
            audio_tracks: Vec::new(),
            is_scrubbing: false,
            scrub_draft: 0.0,
            playback_error: None,
            hud_visible: true,
            last_interaction_at: Instant::now(),
            active_popover: ActivePopover::None,
            bookmark_title: String::new(),
            is_fullscreen: false,
            telemetry_tick: 0,
            last_rendered_gen: 0,
            progress_sync: None,
            sub_gen: SubGenPollState::default(),
        }
    }

    pub fn is_open(&self) -> bool {
        self.request.is_some()
    }

    pub fn is_fullscreen(&self) -> bool {
        self.is_fullscreen
    }

    pub fn active_popover(&self) -> ActivePopover {
        self.active_popover
    }

    pub fn set_software_surface_override(&mut self, force_sw: bool) {
        self.software_surface_override = force_sw;
    }

    /// Opens the embedded cinema player for `request`, resolving local file vs loopback
    /// `LocalMediaRelay` and loading `libmpv` dynamically (degrading gracefully if missing).
    pub fn open(&mut self, request: PlayerLaunchRequest, api: ApiClient) -> Task<PlayerMessage> {
        self.teardown_session_resources();

        self.session_token = self.session_token.wrapping_add(1);
        let token = self.session_token;
        let video_id = request.video_id;

        self.position = request.start_seconds.max(0.0);
        self.duration = request.duration.max(0.0);
        self.is_paused = false;
        self.is_buffering = false;
        self.volume = 100.0;
        self.is_muted = false;
        self.speed = 1.0;
        self.active_sub_id = 0;
        self.active_audio_id = 0;
        self.subtitle_tracks.clear();
        self.audio_tracks.clear();
        self.is_scrubbing = false;
        self.scrub_draft = self.position;
        self.playback_error = None;
        self.hud_visible = true;
        self.last_interaction_at = Instant::now();
        self.active_popover = ActivePopover::None;
        self.bookmark_title.clear();
        self.telemetry_tick = 0;
        self.last_rendered_gen = 0;
        self.progress_sync = Some(ProgressSyncTracker::new(video_id, request.duration));
        self.sub_gen = SubGenPollState::default();
        self.request = Some(request);
        self.api = Some(api.clone());

        // Dynamic libmpv load (graceful degradation if DLL is missing).
        match MpvLibrary::load() {
            Ok(lib) => match MpvEngine::new(lib) {
                Ok(engine) => {
                    let engine = Arc::new(engine);
                    let source: Arc<dyn VideoFrameSource> = engine.frame_slot();
                    self.engine = Some(engine);
                    self.frame_source = Some(source);
                    self.missing_libmpv = None;
                }
                Err(err) => {
                    self.engine = None;
                    self.frame_source = None;
                    self.playback_error = Some(err);
                    self.missing_libmpv = None;
                }
            },
            Err(_) => {
                self.engine = None;
                self.frame_source = None;
                self.missing_libmpv = Some(probe_libmpv());
            }
        }

        let api_media = api;
        Task::perform(
            async move { prepare_media_target(token, video_id, api_media).await },
            PlayerMessage::MediaPrepared,
        )
    }

    /// Closes the player overlay, commits final watch progress if `pos >= 1.0`, exits fullscreen
    /// if active, and releases `libmpv` + `LocalMediaRelay` + temp `.srt`.
    pub fn close(&mut self) -> (Task<PlayerMessage>, Vec<AppIntent>) {
        if !self.is_open() {
            return (Task::none(), Vec::new());
        }

        // Invalidate any in-flight `prepare_media_target`, `RemoteSrtLoaded`, or `SubGen*` tasks
        // from this session so late arrivals cannot install a leaked relay or temp `.srt`.
        self.session_token = self.session_token.wrapping_add(1);

        if let Some(engine) = &self.engine {
            let snap = engine.snapshot_telemetry(false);
            if snap.position > 0.0 {
                self.position = snap.position;
            }
            if snap.duration > 0.0 {
                self.duration = snap.duration;
            }
            engine.set_paused(true);
        }

        let mut tasks = Vec::new();
        let mut intents = Vec::new();

        if let (Some(api), Some(tracker)) = (self.api.clone(), self.progress_sync.as_ref()) {
            if let Some(report) = tracker.build_close_report(self.position, self.duration) {
                tasks.push(spawn_progress_report(api, report));
                intents.push(AppIntent::RefreshLibrary);
            }
        }

        if self.is_fullscreen {
            self.is_fullscreen = false;
            tasks.push(set_window_fullscreen_task(false));
        }

        self.teardown_session_resources();
        self.request = None;
        self.api = None;
        self.progress_sync = None;
        self.active_popover = ActivePopover::None;
        intents.push(AppIntent::ClosePlayer);

        (Task::batch(tasks), intents)
    }

    /// Maps an Iced keyboard event into a [`PlayerMessage`] respecting active popovers & IME.
    pub fn handle_key_event(&self, event: &keyboard::Event) -> Option<PlayerMessage> {
        if !self.is_open() {
            return None;
        }
        let keyboard::Event::KeyPressed {
            key, modifiers, ..
        } = event
        else {
            return None;
        };

        // Esc always closes an open popover first, otherwise closes the player.
        if matches!(key, Key::Named(Named::Escape)) {
            return if self.active_popover != ActivePopover::None {
                Some(PlayerMessage::ClosePopover)
            } else {
                Some(PlayerMessage::CloseRequested)
            };
        }

        // Do not intercept typing while the Bookmark popover TextInput is open (preserves CJK IME).
        if self.active_popover == ActivePopover::Bookmark {
            return None;
        }

        let no_cmd_mods = !modifiers.control() && !modifiers.alt() && !modifiers.logo();

        match key {
            Key::Named(Named::Space) if no_cmd_mods => Some(PlayerMessage::TogglePause),
            Key::Character(c) if c.as_str() == " " && no_cmd_mods => {
                Some(PlayerMessage::TogglePause)
            }
            Key::Named(Named::ArrowLeft) if no_cmd_mods => Some(PlayerMessage::SeekRelative(-10.0)),
            Key::Named(Named::ArrowRight) if no_cmd_mods => Some(PlayerMessage::SeekRelative(10.0)),
            Key::Named(Named::F11) => Some(PlayerMessage::ToggleFullscreen),
            Key::Character(c) if c.eq_ignore_ascii_case("f") && no_cmd_mods => {
                Some(PlayerMessage::ToggleFullscreen)
            }
            Key::Character(c) if c.eq_ignore_ascii_case("m") && no_cmd_mods => {
                Some(PlayerMessage::ToggleMute)
            }
            _ => None,
        }
    }

    pub fn subscription(&self) -> Subscription<PlayerMessage> {
        if !self.is_open() {
            return Subscription::none();
        }
        let mut subs = vec![
            iced::time::every(TELEMETRY_POLL_INTERVAL).map(|_| PlayerMessage::TelemetryTick),
            iced::keyboard::listen().map(PlayerMessage::KeyPressed),
        ];
        if self.engine.is_some() && !self.is_paused {
            subs.push(iced::window::frames().map(|_| PlayerMessage::FrameTick));
        }
        if self.sub_gen.is_generating() {
            subs.push(iced::time::every(SUBGEN_POLL_INTERVAL).map(|_| PlayerMessage::SubGenPollTick));
        }
        Subscription::batch(subs)
    }

    pub fn update(&mut self, message: PlayerMessage) -> (Task<PlayerMessage>, Vec<AppIntent>) {
        match message {
            PlayerMessage::MediaPrepared(Ok(cell)) => {
                let prepared = cell.lock().ok().and_then(|mut g| g.take());
                let Some(mut prepared) = prepared else {
                    return (Task::none(), Vec::new());
                };
                if !self.is_open() || prepared.session_token != self.session_token {
                    if let Some(mut relay) = prepared.relay.take() {
                        relay.stop();
                    }
                    return (Task::none(), Vec::new());
                }
                self.resolved_local_path = prepared.local_path;
                self.resolved_target_uri = Some(prepared.target_uri.clone());
                self.media_relay = prepared.relay;

                if let Some(tracker) = &mut self.progress_sync {
                    tracker.mark_prepared();
                }

                let mut tasks = Vec::new();
                if let Some(engine) = &self.engine {
                    let start = self.request.as_ref().map_or(0.0, |r| r.start_seconds);
                    if let Err(err) = engine.load_file(&prepared.target_uri, start) {
                        self.playback_error = Some(err);
                    }
                }

                if let (Some(api), Some(req)) = (self.api.clone(), self.request.as_ref()) {
                    let vid = req.video_id;
                    let tok = self.session_token;
                    let is_local = self.resolved_local_path.is_some();

                    // Auto-attach remote `.srt` when streaming over HTTP/HTTPS.
                    if !is_local && self.engine.is_some() {
                        let api_srt = api.clone();
                        tasks.push(Task::perform(
                            async move {
                                TempSubtitleFile::download_for_video(&api_srt, vid)
                                    .await
                                    .ok()
                                    .map(Arc::new)
                            },
                            move |opt| PlayerMessage::RemoteSrtLoaded(tok, opt),
                        ));
                    }

                    // Query ASR subtitle-generation status strictly AFTER `resolved_local_path`
                    // is populated and `engine.load_file()` has run (matching macOS
                    // `EmbeddedPlayerViews.swift:318`). For local files, hot-load an existing
                    // generated `.srt`; for remote streams, the initial `.srt` download above
                    // already handles pre-existing subtitles so avoid a duplicate download.
                    if self.engine.is_some() {
                        tasks.push(Task::perform(
                            async move {
                                api.fetch_subtitle_generation_status(vid)
                                    .await
                                    .map_err(|e| e.to_string())
                            },
                            move |res| PlayerMessage::SubGenStatusLoaded(tok, is_local, res),
                        ));
                    }
                }
                (Task::batch(tasks), Vec::new())
            }
            PlayerMessage::MediaPrepared(Err((tok, err))) => {
                if self.is_open() && tok == self.session_token {
                    self.playback_error = Some(err);
                }
                (Task::none(), Vec::new())
            }
            PlayerMessage::RemoteSrtLoaded(tok, Some(tmp_srt)) => {
                if !self.is_open() || tok != self.session_token {
                    return (Task::none(), Vec::new());
                }
                if let Some(engine) = &self.engine {
                    let path_str = tmp_srt.path().to_string_lossy().into_owned();
                    engine.add_external_sub(&path_str);
                    self.refresh_tracks_from_engine();
                }
                self.temp_remote_srt = Some(tmp_srt);
                (Task::none(), Vec::new())
            }
            PlayerMessage::RemoteSrtLoaded(_, None) => (Task::none(), Vec::new()),

            PlayerMessage::SubGenStatusLoaded(tok, hot_load, Ok(status)) => {
                if !self.is_open() || tok != self.session_token {
                    return (Task::none(), Vec::new());
                }
                let is_local = self.resolved_local_path.is_some();
                let action = self.sub_gen.apply_status(&status, is_local, hot_load);
                let mut tasks = Vec::new();
                let mut intents = Vec::new();

                match action {
                    SubGenHotLoadAction::HotLoadLocalPath { path, show_toast } => {
                        if let Some(engine) = &self.engine {
                            engine.add_external_sub(&path);
                            self.refresh_tracks_from_engine();
                        }
                        if show_toast {
                            intents.push(AppIntent::ShowToast {
                                text: "字幕已生成并自动挂载".to_string(),
                                level: ToastLevel::Success,
                            });
                        }
                    }
                    SubGenHotLoadAction::DownloadRemoteSrt { show_toast } => {
                        if let (Some(api), Some(req)) = (self.api.clone(), self.request.as_ref()) {
                            let vid = req.video_id;
                            tasks.push(Task::perform(
                                async move {
                                    TempSubtitleFile::download_for_video(&api, vid)
                                        .await
                                        .ok()
                                        .map(Arc::new)
                                },
                                move |opt| PlayerMessage::RemoteSrtLoaded(tok, opt),
                            ));
                        }
                        if show_toast {
                            intents.push(AppIntent::ShowToast {
                                text: "字幕已生成并自动挂载".to_string(),
                                level: ToastLevel::Success,
                            });
                        }
                    }
                    SubGenHotLoadAction::None => {}
                }
                (Task::batch(tasks), intents)
            }
            PlayerMessage::SubGenStatusLoaded(_, _, Err(_)) => (Task::none(), Vec::new()),

            PlayerMessage::SubGenPollTick => {
                if !self.sub_gen.is_generating() {
                    return (Task::none(), Vec::new());
                }
                if let (Some(api), Some(req)) = (self.api.clone(), self.request.as_ref()) {
                    let vid = req.video_id;
                    let tok = self.session_token;
                    let task = Task::perform(
                        async move {
                            api.fetch_subtitle_generation_status(vid)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        move |res| PlayerMessage::SubGenStatusLoaded(tok, true, res),
                    );
                    return (task, Vec::new());
                }
                (Task::none(), Vec::new())
            }

            PlayerMessage::FrameTick => {
                if let Some(src) = &self.frame_source {
                    self.last_rendered_gen = src.frame_generation();
                }
                (Task::none(), Vec::new())
            }

            PlayerMessage::TelemetryTick => {
                self.telemetry_tick += 1;
                let mut tasks = Vec::new();

                if let Some(engine) = &self.engine {
                    let want_tracks = should_refresh_tracks(self.telemetry_tick);
                    let snap = engine.snapshot_telemetry(want_tracks);
                    if !self.is_scrubbing {
                        self.position = snap.position;
                    }
                    if snap.duration > 0.0 {
                        self.duration = snap.duration;
                    }
                    self.is_paused = snap.paused;
                    self.is_buffering = snap.buffering;
                    self.volume = snap.volume;
                    self.is_muted = snap.muted;
                    self.speed = snap.speed;
                    self.active_sub_id = snap.subtitle_track_id;
                    self.active_audio_id = snap.audio_track_id;
                    if !snap.error_message.is_empty() {
                        self.playback_error = Some(snap.error_message);
                    }
                    if want_tracks {
                        self.split_tracks(snap.tracks);
                    }

                    if let (Some(api), Some(tracker)) =
                        (self.api.clone(), self.progress_sync.as_mut())
                    {
                        if let Some(report) = tracker.evaluate_tick(
                            Instant::now(),
                            self.position,
                            self.duration,
                            self.is_paused,
                            snap.eof_reached,
                        ) {
                            tasks.push(spawn_progress_report(api, report));
                        }
                    }
                }

                if let Some(src) = &self.frame_source {
                    self.last_rendered_gen = src.frame_generation();
                }

                let elapsed = self.last_interaction_at.elapsed();
                if should_auto_hide_hud(
                    self.hud_visible,
                    self.is_paused,
                    self.is_scrubbing,
                    self.active_popover != ActivePopover::None,
                    elapsed,
                ) {
                    self.hud_visible = false;
                }

                (Task::batch(tasks), Vec::new())
            }

            PlayerMessage::BumpHud => {
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::StageClicked => {
                if self.active_popover != ActivePopover::None {
                    self.active_popover = ActivePopover::None;
                    self.bump_hud();
                    return (Task::none(), Vec::new());
                }
                if let Some(engine) = &self.engine {
                    engine.toggle_pause();
                    self.is_paused = !self.is_paused;
                }
                self.bump_hud();
                if let Some(tracker) = &mut self.progress_sync {
                    tracker.set_paused_state(self.is_paused);
                }
                let task = if self.is_paused {
                    self.force_sync_progress(false)
                } else {
                    Task::none()
                };
                (task, Vec::new())
            }

            PlayerMessage::TogglePause => {
                if let Some(engine) = &self.engine {
                    engine.toggle_pause();
                    self.is_paused = !self.is_paused;
                }
                self.bump_hud();
                if let Some(tracker) = &mut self.progress_sync {
                    tracker.set_paused_state(self.is_paused);
                }
                let task = if self.is_paused {
                    self.force_sync_progress(false)
                } else {
                    Task::none()
                };
                (task, Vec::new())
            }

            PlayerMessage::SeekRelative(delta) => {
                if let Some(engine) = &self.engine {
                    engine.seek_rel(delta);
                }
                self.position = (self.position + delta).clamp(0.0, self.duration.max(0.0));
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::ScrubChanged(val) => {
                self.is_scrubbing = true;
                self.scrub_draft = val.clamp(0.0, self.duration.max(1.0));
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::ScrubCommitted => {
                self.is_scrubbing = false;
                self.position = self.scrub_draft;
                if let Some(engine) = &self.engine {
                    engine.seek_abs(self.scrub_draft);
                }
                self.bump_hud();
                let task = self.force_sync_progress(false);
                (task, Vec::new())
            }

            PlayerMessage::VolumeChanged(val) => {
                let clamped = val.clamp(0.0, 100.0);
                self.volume = clamped;
                self.is_muted = clamped <= 0.1;
                if let Some(engine) = &self.engine {
                    engine.set_mute(self.is_muted);
                    engine.set_volume(clamped);
                }
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::ToggleMute => {
                self.is_muted = !self.is_muted;
                if let Some(engine) = &self.engine {
                    engine.set_mute(self.is_muted);
                }
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::SetSpeed(spd) => {
                self.speed = spd;
                self.active_popover = ActivePopover::None;
                if let Some(engine) = &self.engine {
                    engine.set_speed(spd);
                }
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::SelectSubtitleTrack(tid) => {
                self.active_sub_id = tid;
                if let Some(engine) = &self.engine {
                    engine.select_sub_track(tid);
                    self.refresh_tracks_from_engine();
                }
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::SelectAudioTrack(tid) => {
                self.active_audio_id = tid;
                if let Some(engine) = &self.engine {
                    engine.select_audio_track(tid);
                    self.refresh_tracks_from_engine();
                }
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::PromptExternalSubtitle => {
                self.active_popover = ActivePopover::None;
                let task = Task::perform(pick_subtitle_file(), PlayerMessage::ExternalSubtitlePicked);
                (task, Vec::new())
            }

            PlayerMessage::ExternalSubtitlePicked(Some(path)) => {
                let file_name = path
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("字幕文件")
                    .to_string();
                if let Some(engine) = &self.engine {
                    let s = path.to_string_lossy().into_owned();
                    engine.add_external_sub(&s);
                    self.refresh_tracks_from_engine();
                }
                self.bump_hud();
                (
                    Task::none(),
                    vec![AppIntent::ShowToast {
                        text: format!("已加载字幕：{file_name}"),
                        level: ToastLevel::Success,
                    }],
                )
            }
            PlayerMessage::ExternalSubtitlePicked(None) => (Task::none(), Vec::new()),

            PlayerMessage::TogglePopover(kind) => {
                self.bump_hud();
                if self.active_popover == kind {
                    self.active_popover = ActivePopover::None;
                    return (Task::none(), Vec::new());
                }
                self.active_popover = kind;
                let mut tasks = Vec::new();
                match kind {
                    ActivePopover::Bookmark => {
                        self.bookmark_title = format!("片段 {}", format_duration(self.position));
                    }
                    ActivePopover::Subtitle => {
                        self.refresh_tracks_from_engine();
                        if let (Some(api), Some(req)) = (self.api.clone(), self.request.as_ref()) {
                            let vid = req.video_id;
                            let tok = self.session_token;
                            tasks.push(Task::perform(
                                async move {
                                    api.fetch_subtitle_generation_status(vid)
                                        .await
                                        .map_err(|e| e.to_string())
                                },
                                move |res| PlayerMessage::SubGenStatusLoaded(tok, false, res),
                            ));
                        }
                    }
                    ActivePopover::Audio => {
                        self.refresh_tracks_from_engine();
                    }
                    ActivePopover::Speed | ActivePopover::None => {}
                }
                (Task::batch(tasks), Vec::new())
            }

            PlayerMessage::ClosePopover => {
                self.active_popover = ActivePopover::None;
                self.bump_hud();
                (Task::none(), Vec::new())
            }

            PlayerMessage::BookmarkTitleChanged(text) => {
                self.bookmark_title = text;
                (Task::none(), Vec::new())
            }

            PlayerMessage::SaveBookmark => {
                let title = self.bookmark_title.trim().to_string();
                if title.is_empty() {
                    return (Task::none(), Vec::new());
                }
                self.active_popover = ActivePopover::None;
                let Some(api) = self.api.clone() else {
                    return (Task::none(), Vec::new());
                };
                let Some(req) = self.request.as_ref() else {
                    return (Task::none(), Vec::new());
                };
                let vid = req.video_id;
                let save_req = SaveBookmarkRequest {
                    id: None,
                    title: title.clone(),
                    note: String::new(),
                    start_ms: (self.position.max(0.0) * 1000.0) as i64,
                    source_token: req.source_version.clone(),
                };
                let task = Task::perform(
                    async move {
                        api.save_bookmark(vid, &save_req)
                            .await
                            .map(|_| title)
                            .map_err(|e| e.to_string())
                    },
                    PlayerMessage::BookmarkSaved,
                );
                (task, Vec::new())
            }

            PlayerMessage::BookmarkSaved(Ok(title)) => (
                Task::none(),
                vec![
                    AppIntent::ShowToast {
                        text: format!("已保存书签：{title}"),
                        level: ToastLevel::Success,
                    },
                    AppIntent::RefreshLibrary,
                ],
            ),
            PlayerMessage::BookmarkSaved(Err(err)) => (
                Task::none(),
                vec![AppIntent::ShowToast {
                    text: err,
                    level: ToastLevel::Error,
                }],
            ),

            PlayerMessage::SetSubGenLang(lang) => {
                self.sub_gen.lang = lang;
                (Task::none(), Vec::new())
            }

            PlayerMessage::StartSubGen => {
                let Some(api) = self.api.clone() else {
                    return (Task::none(), Vec::new());
                };
                let Some(req) = self.request.as_ref() else {
                    return (Task::none(), Vec::new());
                };
                self.sub_gen.did_hot_load = false;
                self.sub_gen.last_error.clear();
                self.sub_gen.queue_status = "queued".to_string();
                let vid = req.video_id;
                let lang = self.sub_gen.lang.clone();
                let tok = self.session_token;
                let task = Task::perform(
                    async move {
                        api.trigger_subtitle_generation(vid, "start", &lang)
                            .await
                            .map_err(|e| e.to_string())
                    },
                    move |res| PlayerMessage::SubGenActionCompleted(tok, res),
                );
                (task, Vec::new())
            }

            PlayerMessage::CancelSubGen => {
                let Some(api) = self.api.clone() else {
                    return (Task::none(), Vec::new());
                };
                let Some(req) = self.request.as_ref() else {
                    return (Task::none(), Vec::new());
                };
                self.sub_gen.queue_status.clear();
                let vid = req.video_id;
                let tok = self.session_token;
                let task = Task::perform(
                    async move {
                        api.trigger_subtitle_generation(vid, "cancel", "auto")
                            .await
                            .map_err(|e| e.to_string())
                    },
                    move |res| PlayerMessage::SubGenActionCompleted(tok, res),
                );
                (task, Vec::new())
            }

            PlayerMessage::SubGenActionCompleted(tok, res) => {
                if !self.is_open() || tok != self.session_token {
                    return (Task::none(), Vec::new());
                }
                if let Err(err) = res {
                    self.sub_gen.last_error = err;
                    self.sub_gen.queue_status.clear();
                }
                if let (Some(api), Some(req)) = (self.api.clone(), self.request.as_ref()) {
                    let vid = req.video_id;
                    let task = Task::perform(
                        async move {
                            api.fetch_subtitle_generation_status(vid)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        move |st| PlayerMessage::SubGenStatusLoaded(tok, false, st),
                    );
                    return (task, Vec::new());
                }
                (Task::none(), Vec::new())
            }

            PlayerMessage::OpenInExternalPlayer => {
                let Some(req) = self.request.as_ref() else {
                    return (Task::none(), Vec::new());
                };
                let vid = req.video_id;
                if let Some(engine) = &self.engine {
                    engine.set_paused(true);
                    self.is_paused = true;
                }
                let sync_task = self.force_sync_progress(false);
                (
                    sync_task,
                    vec![AppIntent::OpenExternalPlayer {
                        video_id: vid,
                        start_seconds: Some(self.position),
                    }],
                )
            }

            PlayerMessage::RevealInExplorer => {
                if let Some(req) = self.request.as_ref() {
                    return (Task::none(), vec![AppIntent::RevealInExplorer(req.video_id)]);
                }
                (Task::none(), Vec::new())
            }

            PlayerMessage::OpenAppDirectory => {
                if let Ok(exe) = std::env::current_exe() {
                    if let Some(dir) = exe.parent() {
                        if let Err(err) = open_directory_in_explorer(dir) {
                            return (
                                Task::none(),
                                vec![AppIntent::ShowToast {
                                    text: err.to_string(),
                                    level: ToastLevel::Error,
                                }],
                            );
                        }
                    }
                }
                (Task::none(), Vec::new())
            }

            PlayerMessage::ToggleFullscreen => {
                self.is_fullscreen = !self.is_fullscreen;
                self.bump_hud();
                (set_window_fullscreen_task(self.is_fullscreen), Vec::new())
            }

            PlayerMessage::CloseRequested => self.close(),

            PlayerMessage::ProgressSynced(_) => (Task::none(), Vec::new()),

            PlayerMessage::KeyPressed(ev) => {
                if let Some(mapped) = self.handle_key_event(&ev) {
                    self.update(mapped)
                } else {
                    (Task::none(), Vec::new())
                }
            }
        }
    }

    /// Renders the full-stage STARVEIL Cinema Player overlay (`Stack` over video surface).
    pub fn view(&self, palette: CinemaPalette) -> Element<'_, PlayerMessage> {
        let Some(req) = self.request.as_ref() else {
            return container(space::horizontal())
                .width(Length::Fill)
                .height(Length::Fill)
                .into();
        };

        // Layer 0: Pure black canvas + Video surface (wgpu shader or tiny-skia fallback).
        let video_layer: Element<'_, PlayerMessage> = if let Some(src) = &self.frame_source {
            video_surface_view(src.clone(), self.software_surface_override)
        } else {
            container(space::horizontal())
                .width(Length::Fill)
                .height(Length::Fill)
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::BLACK)),
                    ..Default::default()
                })
                .into()
        };

        // Layer 1: Interactive click/double-click/hover catcher behind HUD chrome.
        let stage_catcher = mouse_area(
            container(space::horizontal())
                .width(Length::Fill)
                .height(Length::Fill),
        )
        .on_press(PlayerMessage::StageClicked)
        .on_double_click(PlayerMessage::ToggleFullscreen)
        .on_move(|_| PlayerMessage::BumpHud);

        let mut layers = stack![video_layer, stage_catcher]
            .width(Length::Fill)
            .height(Length::Fill);

        // Layer 2: Buffering pill indicator
        if self.is_buffering && self.missing_libmpv.is_none() && self.playback_error.is_none() {
            let spinner = container(
                container(
                    text("正在缓冲…")
                        .size(13)
                        .font(font_medium())
                        .color(Color::WHITE),
                )
                .padding([10, 18])
                .style(move |_| container::Style {
                    background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.68))),
                    border: Border {
                        color: with_alpha(palette.coral_bright, 0.45),
                        width: 1.0,
                        radius: RADIUS_PILL.into(),
                    },
                    ..Default::default()
                }),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill);
            layers = layers.push(spinner);
        }

        // Layer 3: Missing libmpv graceful fallback card OR playback error card.
        if let Some(missing) = &self.missing_libmpv {
            layers = layers.push(self.view_missing_libmpv_card(palette, missing));
        } else if let Some(err) = &self.playback_error {
            layers = layers.push(self.view_error_card(palette, err));
        }

        // Layer 4: Top & Bottom STARVEIL HUD bars
        let show_hud = self.hud_visible
            || self.is_paused
            || self.is_scrubbing
            || self.active_popover != ActivePopover::None
            || self.missing_libmpv.is_some()
            || self.playback_error.is_some();

        if show_hud {
            let mut hud_col = column![self.view_top_bar(palette, req), space::vertical()]
                .width(Length::Fill)
                .height(Length::Fill);
            if self.missing_libmpv.is_none() {
                hud_col = hud_col.push(self.view_bottom_bar(palette));
            }
            layers = layers.push(hud_col);
        }

        let base: Element<'_, PlayerMessage> = layers.into();

        // Layer 5: Floating HUD Popovers (Bookmark, Subtitle, Audio, Speed)
        match self.active_popover {
            ActivePopover::None => base,
            ActivePopover::Bookmark => popover_overlay(
                palette,
                base,
                self.view_bookmark_popover(palette),
                PopoverAnchor::TopRight {
                    top: 58.0,
                    right: 160.0,
                },
                PlayerMessage::ClosePopover,
            ),
            ActivePopover::Subtitle => popover_overlay(
                palette,
                base,
                self.view_subtitle_popover(palette),
                PopoverAnchor::BottomRight {
                    bottom: 84.0,
                    right: 150.0,
                },
                PlayerMessage::ClosePopover,
            ),
            ActivePopover::Audio => popover_overlay(
                palette,
                base,
                self.view_audio_popover(palette),
                PopoverAnchor::BottomRight {
                    bottom: 84.0,
                    right: 76.0,
                },
                PlayerMessage::ClosePopover,
            ),
            ActivePopover::Speed => popover_overlay(
                palette,
                base,
                self.view_speed_popover(palette),
                PopoverAnchor::BottomRight {
                    bottom: 84.0,
                    right: 24.0,
                },
                PlayerMessage::ClosePopover,
            ),
        }
    }

    fn view_top_bar<'a>(
        &'a self,
        palette: CinemaPalette,
        req: &'a PlayerLaunchRequest,
    ) -> Element<'a, PlayerMessage> {
        let back_btn = hud_chip_button(
            palette,
            Icon::ChevronLeft,
            "返回",
            false,
            PlayerMessage::CloseRequested,
        );

        let title = text(clean_title(&req.title))
            .size(14.5)
            .font(font_semibold())
            .color(Color::WHITE);

        let mut right_controls = row![
            hud_chip_button(
                palette,
                Icon::Bookmark,
                "书签",
                self.active_popover == ActivePopover::Bookmark,
                PlayerMessage::TogglePopover(ActivePopover::Bookmark),
            ),
            hud_chip_button(
                palette,
                Icon::ExternalPlayer,
                "外部播放",
                false,
                PlayerMessage::OpenInExternalPlayer,
            ),
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        if self.resolved_local_path.is_some() {
            right_controls = right_controls.push(hud_chip_button(
                palette,
                Icon::Folder,
                "资源管理器",
                false,
                PlayerMessage::RevealInExplorer,
            ));
        }

        right_controls = right_controls.push(hud_chip_button(
            palette,
            Icon::Fullscreen,
            if self.is_fullscreen { "退出全屏" } else { "全屏" },
            self.is_fullscreen,
            PlayerMessage::ToggleFullscreen,
        ));

        let bar = row![back_btn, title, space::horizontal(), right_controls]
            .spacing(12)
            .align_y(Alignment::Center)
            .padding(Padding {
                top: 0.0,
                right: 20.0,
                bottom: 0.0,
                left: 20.0,
            })
            .height(Length::Fixed(TOP_BAR_HEIGHT));

        opaque(
            mouse_area(
                container(bar)
                    .width(Length::Fill)
                    .height(Length::Fixed(82.0))
                    .align_top(Length::Fill)
                    .style(|_| container::Style {
                        background: Some(Background::Gradient(Gradient::Linear(
                            Linear::new(Radians(std::f32::consts::PI)).add_stops([
                                ColorStop {
                                    offset: 0.0,
                                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.84),
                                },
                                ColorStop {
                                    offset: 0.55,
                                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.36),
                                },
                                ColorStop {
                                    offset: 1.0,
                                    color: Color::TRANSPARENT,
                                },
                            ]),
                        ))),
                        ..Default::default()
                    }),
            )
            .on_move(|_| PlayerMessage::BumpHud),
        )
    }

    fn view_bottom_bar(&self, palette: CinemaPalette) -> Element<'_, PlayerMessage> {
        let display_pos = if self.is_scrubbing {
            self.scrub_draft
        } else {
            self.position
        };
        let max_dur = self.duration.max(1.0);

        // Row 1: Timecode + Coral Scrub Slider + Duration
        let scrub_row = row![
            text(format_duration(display_pos))
                .size(METADATA_SIZE)
                .font(font_medium())
                .color(Color::WHITE)
                .width(Length::Fixed(62.0)),
            slider(0.0..=max_dur, display_pos.clamp(0.0, max_dur), PlayerMessage::ScrubChanged)
                .step(0.25)
                .on_release(PlayerMessage::ScrubCommitted)
                .width(Length::Fill)
                .style(slider_style(palette, palette.coral)),
            text(format_duration(self.duration))
                .size(METADATA_SIZE)
                .font(font_medium())
                .color(Color::from_rgba(1.0, 1.0, 1.0, 0.78))
                .width(Length::Fixed(62.0)),
        ]
        .spacing(12)
        .align_y(Alignment::Center);

        // Row 2 Left: -10s, 38x38 White Play/Pause circle, +10s, Mute + 0..100 Volume slider
        let play_pause_btn = button(
            container(icon(
                if self.is_paused {
                    Icon::Play
                } else {
                    Icon::Pause
                },
                16.0,
                Color::BLACK,
            ))
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill),
        )
        .width(Length::Fixed(38.0))
        .height(Length::Fixed(38.0))
        .padding(0)
        .on_press(PlayerMessage::TogglePause)
        .style(|_, status| {
            let alpha = match status {
                button::Status::Hovered => 0.90,
                button::Status::Pressed => 0.80,
                _ => 1.0,
            };
            button::Style {
                background: Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, alpha))),
                text_color: Color::BLACK,
                border: Border {
                    color: Color::TRANSPARENT,
                    width: 0.0,
                    radius: RADIUS_PILL.into(),
                },
                ..Default::default()
            }
        });

        let transport_left = row![
            hud_icon_button(Icon::Rewind10, PlayerMessage::SeekRelative(-10.0)),
            play_pause_btn,
            hud_icon_button(Icon::Forward10, PlayerMessage::SeekRelative(10.0)),
            space::horizontal().width(Length::Fixed(8.0)),
            hud_icon_button(
                if self.is_muted || self.volume <= 0.1 {
                    Icon::VolumeMute
                } else {
                    Icon::VolumeOn
                },
                PlayerMessage::ToggleMute,
            ),
            slider(
                0.0..=100.0,
                if self.is_muted { 0.0 } else { self.volume.clamp(0.0, 100.0) },
                PlayerMessage::VolumeChanged,
            )
            .step(1.0)
            .width(Length::Fixed(90.0))
            .style(slider_style(palette, Color::WHITE)),
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        // Row 2 Right: Subtitle Popover, Audio Popover, Speed Menu
        let sub_label = if self.sub_gen.is_generating() {
            "字幕生成中…".to_string()
        } else if self.subtitle_tracks.len() > 1 {
            format!("字幕 {}", self.subtitle_tracks.len())
        } else {
            "字幕".to_string()
        };
        let audio_label = if self.audio_tracks.len() > 1 {
            format!("音轨 {}", self.audio_tracks.len())
        } else {
            "音轨".to_string()
        };
        let speed_label = format_speed_label(self.speed);

        let transport_right = row![
            hud_chip_button(
                palette,
                if self.sub_gen.is_generating() {
                    Icon::Sparkles
                } else {
                    Icon::Subtitles
                },
                &sub_label,
                self.active_sub_id > 0
                    || self.sub_gen.is_generating()
                    || self.active_popover == ActivePopover::Subtitle,
                PlayerMessage::TogglePopover(ActivePopover::Subtitle),
            ),
            hud_chip_button(
                palette,
                Icon::AudioWaveform,
                &audio_label,
                self.active_popover == ActivePopover::Audio,
                PlayerMessage::TogglePopover(ActivePopover::Audio),
            ),
            hud_text_chip_button(
                palette,
                &speed_label,
                self.active_popover == ActivePopover::Speed || (self.speed - 1.0).abs() > 0.01,
                PlayerMessage::TogglePopover(ActivePopover::Speed),
            ),
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        let controls_row = row![transport_left, space::horizontal(), transport_right]
            .spacing(16)
            .align_y(Alignment::Center);

        opaque(
            mouse_area(
                container(column![scrub_row, controls_row].spacing(10))
                    .width(Length::Fill)
                    .padding(Padding {
                        top: 24.0,
                        right: 24.0,
                        bottom: 20.0,
                        left: 24.0,
                    })
                    .style(|_| container::Style {
                        background: Some(Background::Gradient(Gradient::Linear(
                            Linear::new(Radians(std::f32::consts::PI)).add_stops([
                                ColorStop {
                                    offset: 0.0,
                                    color: Color::TRANSPARENT,
                                },
                                ColorStop {
                                    offset: 0.42,
                                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.65),
                                },
                                ColorStop {
                                    offset: 1.0,
                                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.92),
                                },
                            ]),
                        ))),
                        ..Default::default()
                    }),
            )
            .on_move(|_| PlayerMessage::BumpHud),
        )
    }

    fn view_bookmark_popover(&self, palette: CinemaPalette) -> Element<'_, PlayerMessage> {
        let header = text(format!("在 {} 添加书签", format_duration(self.position)))
            .size(13)
            .font(font_semibold())
            .color(palette.ink_primary);

        let input = text_input("书签标题", &self.bookmark_title)
            .on_input(PlayerMessage::BookmarkTitleChanged)
            .on_submit(PlayerMessage::SaveBookmark)
            .padding([7, 10])
            .size(13)
            .style(text_input_style(palette));

        let actions = row![
            space::horizontal(),
            button(text("取消").size(12.5))
                .padding([6, 12])
                .on_press(PlayerMessage::ClosePopover)
                .style(subtle_button(palette, false)),
            button(text("保存").size(12.5).font(font_semibold()))
                .padding([6, 14])
                .on_press(PlayerMessage::SaveBookmark)
                .style(coral_cta_button(palette)),
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        container(column![header, input, actions].spacing(10))
            .width(Length::Fixed(276.0))
            .padding(14)
            .into()
    }

    fn view_subtitle_popover(&self, palette: CinemaPalette) -> Element<'_, PlayerMessage> {
        let header = row![
            text("字幕")
                .size(13)
                .font(font_bold())
                .color(palette.ink_primary),
            space::horizontal(),
            button(
                row![
                    icon(Icon::Folder, 12.0, palette.coral_bright),
                    text("加载文件…")
                        .size(11.5)
                        .font(font_medium())
                        .color(palette.coral_bright),
                ]
                .spacing(5)
                .align_y(Alignment::Center),
            )
            .padding([3, 6])
            .on_press(PlayerMessage::PromptExternalSubtitle)
            .style(subtle_button(palette, false)),
        ]
        .align_y(Alignment::Center);

        let mut col = column![header].spacing(10);

        if self.subtitle_tracks.is_empty() {
            col = col.push(
                text("当前暂无字幕轨")
                    .size(12)
                    .color(palette.ink_muted),
            );
        } else {
            let mut list = column![track_option_row(
                palette,
                "关闭字幕",
                self.active_sub_id <= 0,
                PlayerMessage::SelectSubtitleTrack(0),
            )]
            .spacing(4);

            for tr in &self.subtitle_tracks {
                let selected = tr.selected || self.active_sub_id == tr.id;
                list = list.push(track_option_row(
                    palette,
                    &tr.display_label(),
                    selected,
                    PlayerMessage::SelectSubtitleTrack(tr.id),
                ));
            }
            col = col.push(list);
        }

        // Only show 1-click quick subtitle generation when backend reports `supported == true`.
        if self.sub_gen.supported {
            col = col.push(rule::horizontal(1).style(hairline_rule(palette)));
            if self.sub_gen.is_generating() {
                let status_text = if self.sub_gen.queue_status == "queued" {
                    "排队等待识别…"
                } else {
                    "正在识别语音生成字幕…"
                };
                col = col.push(
                    row![
                        text(status_text)
                            .size(12)
                            .font(font_medium())
                            .color(palette.ink_primary),
                        space::horizontal(),
                        button(text("取消").size(11.5).color(palette.crimson))
                            .padding([4, 8])
                            .on_press(PlayerMessage::CancelSubGen)
                            .style(danger_button(palette)),
                    ]
                    .align_y(Alignment::Center),
                );
            } else {
                let mut langs = row![].spacing(4);
                for &(code, label) in ASR_LANG_OPTIONS {
                    let active = self.sub_gen.lang == code;
                    langs = langs.push(
                        button(text(label).size(11))
                            .padding([3, 8])
                            .on_press(PlayerMessage::SetSubGenLang(code.to_string()))
                            .style(coral_pill_button(palette, active)),
                    );
                }

                let gen_label = if self.subtitle_tracks.is_empty() {
                    "快速生成字幕"
                } else {
                    "重新生成字幕"
                };
                let gen_btn = button(
                    row![
                        icon(Icon::Sparkles, 12.0, Color::WHITE),
                        text(gen_label).size(12.5).font(font_semibold()),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                )
                .width(Length::Fill)
                .padding([7, 12])
                .on_press(PlayerMessage::StartSubGen)
                .style(coral_cta_button(palette));

                let mut gen_col = column![langs, gen_btn].spacing(8);
                if !self.sub_gen.last_error.is_empty() {
                    gen_col = gen_col.push(
                        text(&self.sub_gen.last_error)
                            .size(11)
                            .color(palette.crimson),
                    );
                }
                col = col.push(gen_col);
            }
        }

        container(col).width(Length::Fixed(268.0)).padding(14).into()
    }

    fn view_audio_popover(&self, palette: CinemaPalette) -> Element<'_, PlayerMessage> {
        let mut col = column![text("音轨")
            .size(13)
            .font(font_bold())
            .color(palette.ink_primary)]
        .spacing(8);

        if self.audio_tracks.is_empty() {
            col = col.push(text("未检测到音轨").size(12).color(palette.ink_muted));
        } else {
            let mut list = column![].spacing(4);
            for tr in &self.audio_tracks {
                let selected = tr.selected || self.active_audio_id == tr.id;
                list = list.push(track_option_row(
                    palette,
                    &tr.display_label(),
                    selected,
                    PlayerMessage::SelectAudioTrack(tr.id),
                ));
            }
            col = col.push(list);
        }

        container(col).width(Length::Fixed(244.0)).padding(14).into()
    }

    fn view_speed_popover(&self, palette: CinemaPalette) -> Element<'_, PlayerMessage> {
        let mut list = column![text("倍速")
            .size(13)
            .font(font_bold())
            .color(palette.ink_primary)]
        .spacing(4);
        for &spd in PLAYBACK_SPEEDS {
            let selected = (self.speed - spd).abs() < 0.01;
            let label = format_speed_label(spd);
            list = list.push(track_option_row(
                palette,
                &label,
                selected,
                PlayerMessage::SetSpeed(spd),
            ));
        }
        container(list).width(Length::Fixed(132.0)).padding(12).into()
    }

    fn view_missing_libmpv_card<'a>(
        &'a self,
        palette: CinemaPalette,
        availability: &'a LibmpvAvailability,
    ) -> Element<'a, PlayerMessage> {
        let detail = match availability {
            LibmpvAvailability::Missing { reason, .. } => format!(
                "请将 libmpv-2.dll（或 mpv-2.dll）置于 CineInsight 程序目录，或直接使用外部播放器播放。\n（检测详情：{reason}）"
            ),
            LibmpvAvailability::Available { .. } => String::new(),
        };

        let card = opaque(
            container(
                column![
                    icon(Icon::AlertTriangle, 30.0, palette.coral_bright),
                    text("未检测到内置播放引擎（libmpv-2.dll）")
                        .size(16)
                        .font(font_bold())
                        .color(palette.ink_primary),
                    text(detail)
                        .size(12.5)
                        .color(palette.ink_secondary),
                    row![
                        button(
                            row![
                                icon(Icon::ExternalPlayer, 13.0, Color::WHITE),
                                text("用外部播放器打开").size(13).font(font_semibold()),
                            ]
                            .spacing(6)
                            .align_y(Alignment::Center),
                        )
                        .padding([8, 16])
                        .on_press(PlayerMessage::OpenInExternalPlayer)
                        .style(coral_cta_button(palette)),
                        button(
                            row![
                                icon(Icon::Folder, 13.0, palette.primary_button_ink),
                                text("打开程序目录").size(13).font(font_semibold()),
                            ]
                            .spacing(6)
                            .align_y(Alignment::Center),
                        )
                        .padding([8, 14])
                        .on_press(PlayerMessage::OpenAppDirectory)
                        .style(primary_cta_button(palette)),
                        button(text("关闭").size(13))
                            .padding([8, 14])
                            .on_press(PlayerMessage::CloseRequested)
                            .style(subtle_button(palette, false)),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                ]
                .spacing(14)
                .align_x(Alignment::Center),
            )
            .max_width(480.0)
            .padding(26)
            .style(modal_container(palette)),
        );

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into()
    }

    fn view_error_card<'a>(
        &'a self,
        palette: CinemaPalette,
        error: &'a str,
    ) -> Element<'a, PlayerMessage> {
        let card = opaque(
            container(
                column![
                    icon(Icon::AlertTriangle, 28.0, palette.coral_bright),
                    text(error)
                        .size(13.5)
                        .color(palette.ink_primary),
                    row![
                        button(text("用外部播放器打开").size(13).font(font_semibold()))
                            .padding([7, 16])
                            .on_press(PlayerMessage::OpenInExternalPlayer)
                            .style(coral_cta_button(palette)),
                        button(text("关闭").size(13))
                            .padding([7, 14])
                            .on_press(PlayerMessage::CloseRequested)
                            .style(subtle_button(palette, false)),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                ]
                .spacing(12)
                .align_x(Alignment::Center),
            )
            .max_width(440.0)
            .padding(24)
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.surface_elevated)),
                text_color: Some(palette.ink_primary),
                border: Border {
                    color: palette.hairline_bright,
                    width: 1.0,
                    radius: RADIUS_LG.into(),
                },
                ..Default::default()
            }),
        );

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into()
    }

    fn bump_hud(&mut self) {
        self.last_interaction_at = Instant::now();
        self.hud_visible = true;
    }

    fn refresh_tracks_from_engine(&mut self) {
        if let Some(engine) = &self.engine {
            let snap = engine.snapshot_telemetry(true);
            self.active_sub_id = snap.subtitle_track_id;
            self.active_audio_id = snap.audio_track_id;
            self.split_tracks(snap.tracks);
        }
    }

    fn split_tracks(&mut self, all: Vec<PlayerTrackOption>) {
        self.subtitle_tracks = all
            .iter()
            .filter(|t| t.track_type == "sub")
            .cloned()
            .collect();
        self.audio_tracks = all
            .into_iter()
            .filter(|t| t.track_type == "audio")
            .collect();
    }

    fn force_sync_progress(&mut self, eof: bool) -> Task<PlayerMessage> {
        if let (Some(api), Some(tracker)) = (self.api.clone(), self.progress_sync.as_mut()) {
            if let Some(report) =
                tracker.force_report(Instant::now(), self.position, self.duration, eof)
            {
                return spawn_progress_report(api, report);
            }
        }
        Task::none()
    }

    fn teardown_session_resources(&mut self) {
        // Drop frame source reference first, then drop engine (frees render_ctx before mpv_handle).
        self.frame_source = None;
        self.engine = None;
        if let Some(mut relay) = self.media_relay.take() {
            relay.stop();
        }
        self.temp_remote_srt = None;
        self.resolved_local_path = None;
        self.resolved_target_uri = None;
    }
}

impl Drop for PlayerOverlay {
    fn drop(&mut self) {
        self.teardown_session_resources();
    }
}

async fn prepare_media_target(
    session_token: u64,
    video_id: u64,
    api: ApiClient,
) -> Result<Arc<std::sync::Mutex<Option<PreparedMedia>>>, (u64, String)> {
    // 1. Local profile & file exists on disk -> play direct path (zero relay overhead).
    if api.profile().is_local {
        if let Ok(local) = api.fetch_video_local_info(video_id).await {
            if local.exists && !local.path.is_empty() && std::path::Path::new(&local.path).is_file()
            {
                return Ok(Arc::new(std::sync::Mutex::new(Some(PreparedMedia {
                    session_token,
                    local_path: Some(local.path.clone()),
                    target_uri: local.path,
                    relay: None,
                }))));
            }
        }
    }

    // 2. HTTP / TLS stream -> start loopback `LocalMediaRelay` whenever TLS or auth headers apply.
    let stream_url = api
        .endpoint_url(&format!("/api/ios/v1/media/video/{video_id}"), &[])
        .ok_or_else(|| (session_token, "无法解析视频播放地址".to_string()))?;

    if api.needs_media_relay() {
        let relay = LocalMediaRelay::start(
            stream_url.to_string(),
            api.auth_headers(),
            api.streaming_client(),
        )
        .await
        .map_err(|e| (session_token, format!("启动加密媒体中继失败：{e}")))?;
        let local_url = relay.local_url().to_string();
        Ok(Arc::new(std::sync::Mutex::new(Some(PreparedMedia {
            session_token,
            local_path: None,
            target_uri: local_url,
            relay: Some(relay),
        }))))
    } else {
        Ok(Arc::new(std::sync::Mutex::new(Some(PreparedMedia {
            session_token,
            local_path: None,
            target_uri: stream_url.to_string(),
            relay: None,
        }))))
    }
}

fn spawn_progress_report(api: ApiClient, report: ProgressReport) -> Task<PlayerMessage> {
    Task::perform(
        async move {
            api.report_watch_progress(
                report.video_id,
                report.position,
                report.duration,
                report.completed,
            )
            .await
            .map_err(|e| e.to_string())
        },
        PlayerMessage::ProgressSynced,
    )
}

fn set_window_fullscreen_task(fullscreen: bool) -> Task<PlayerMessage> {
    iced::window::oldest().then(move |opt_id| match opt_id {
        Some(id) => iced::window::set_mode(
            id,
            if fullscreen {
                iced::window::Mode::Fullscreen
            } else {
                iced::window::Mode::Windowed
            },
        ),
        None => Task::none(),
    })
}

fn format_speed_label(speed: f64) -> String {
    if (speed - speed.round()).abs() < 0.001 {
        format!("{:.0}x", speed)
    } else if (speed * 10.0 - (speed * 10.0).round()).abs() < 0.001 {
        format!("{:.1}x", speed)
    } else {
        format!("{:.2}x", speed)
    }
}

fn hud_icon_button<'a>(kind: Icon, on_press: PlayerMessage) -> Element<'a, PlayerMessage> {
    button(
        container(icon(kind, 16.0, Color::WHITE))
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill),
    )
    .width(Length::Fixed(32.0))
    .height(Length::Fixed(32.0))
    .padding(0)
    .on_press(on_press)
    .style(|_, status| {
        let bg = match status {
            button::Status::Hovered => Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, 0.14))),
            button::Status::Pressed => Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, 0.22))),
            _ => None,
        };
        button::Style {
            background: bg,
            text_color: Color::WHITE,
            border: Border {
                color: Color::TRANSPARENT,
                width: 0.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    })
    .into()
}

fn hud_chip_button<'a>(
    palette: CinemaPalette,
    kind: Icon,
    label: &str,
    highlighted: bool,
    on_press: PlayerMessage,
) -> Element<'a, PlayerMessage> {
    let fg = if highlighted {
        palette.coral_bright
    } else {
        Color::WHITE
    };
    let label_owned = label.to_string();
    button(
        row![
            icon(kind, 12.0, fg),
            text(label_owned)
                .size(CAPTION_SIZE + 0.5)
                .font(font_medium())
                .color(fg),
        ]
        .spacing(5)
        .align_y(Alignment::Center),
    )
    .padding([6, 11])
    .on_press(on_press)
    .style(move |_, status| {
        let bg_alpha = match status {
            button::Status::Hovered => 0.72,
            button::Status::Pressed => 0.84,
            _ => 0.56,
        };
        button::Style {
            background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, bg_alpha))),
            text_color: fg,
            border: Border {
                color: if highlighted {
                    with_alpha(palette.coral_bright, 0.55)
                } else {
                    Color::from_rgba(1.0, 1.0, 1.0, 0.16)
                },
                width: 1.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    })
    .into()
}

fn hud_text_chip_button<'a>(
    palette: CinemaPalette,
    label: &str,
    highlighted: bool,
    on_press: PlayerMessage,
) -> Element<'a, PlayerMessage> {
    let fg = if highlighted {
        palette.coral_bright
    } else {
        Color::WHITE
    };
    let label_owned = label.to_string();
    button(
        text(label_owned)
            .size(METADATA_SIZE)
            .font(font_medium())
            .color(fg),
    )
    .padding([6, 11])
    .on_press(on_press)
    .style(move |_, status| {
        let bg_alpha = match status {
            button::Status::Hovered => 0.72,
            button::Status::Pressed => 0.84,
            _ => 0.54,
        };
        button::Style {
            background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, bg_alpha))),
            text_color: fg,
            border: Border {
                color: if highlighted {
                    with_alpha(palette.coral_bright, 0.55)
                } else {
                    Color::from_rgba(1.0, 1.0, 1.0, 0.16)
                },
                width: 1.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    })
    .into()
}

fn track_option_row<'a>(
    palette: CinemaPalette,
    title: &str,
    selected: bool,
    on_press: PlayerMessage,
) -> Element<'a, PlayerMessage> {
    let title_owned = title.to_string();
    let check_color = if selected {
        palette.coral_bright
    } else {
        Color::TRANSPARENT
    };
    button(
        row![
            icon(Icon::Check, 12.0, check_color),
            text(title_owned)
                .size(12.5)
                .font(if selected {
                    font_semibold()
                } else {
                    font_medium()
                })
                .color(if selected {
                    palette.ink_primary
                } else {
                    palette.ink_secondary
                }),
            space::horizontal(),
        ]
        .spacing(8)
        .align_y(Alignment::Center),
    )
    .width(Length::Fill)
    .padding([6, 8])
    .on_press(on_press)
    .style(move |_, status| {
        let bg = if selected {
            with_alpha(palette.coral, 0.15)
        } else if matches!(status, button::Status::Hovered) {
            palette.surface_highlight
        } else {
            with_alpha(palette.surface_elevated, 0.6)
        };
        button::Style {
            background: Some(Background::Color(bg)),
            text_color: palette.ink_primary,
            border: Border {
                color: if selected {
                    with_alpha(palette.coral, 0.35)
                } else {
                    Color::TRANSPARENT
                },
                width: if selected { 1.0 } else { 0.0 },
                radius: RADIUS_SM.into(),
            },
            ..Default::default()
        }
    })
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;
    use iced::keyboard::{Location, Modifiers};

    fn key_event(key: Key, modifiers: Modifiers) -> keyboard::Event {
        keyboard::Event::KeyPressed {
            key: key.clone(),
            modified_key: key,
            physical_key: keyboard::key::Physical::Unidentified(
                keyboard::key::NativeCode::Unidentified,
            ),
            location: Location::Standard,
            modifiers,
            text: None,
            repeat: false,
        }
    }

    fn open_test_overlay() -> PlayerOverlay {
        let mut overlay = PlayerOverlay::new();
        overlay.request = Some(PlayerLaunchRequest {
            video_id: 11,
            title: "Test.Movie.2026.mkv".into(),
            start_seconds: 30.0,
            duration: 600.0,
            source_version: "v1".into(),
            force_embedded: true,
        });
        overlay
    }

    #[test]
    fn esc_closes_popover_first_then_closes_player() {
        let mut overlay = open_test_overlay();
        overlay.active_popover = ActivePopover::Subtitle;

        let esc = key_event(Key::Named(Named::Escape), Modifiers::empty());
        assert!(matches!(
            overlay.handle_key_event(&esc),
            Some(PlayerMessage::ClosePopover)
        ));

        let _ = overlay.update(PlayerMessage::ClosePopover);
        assert_eq!(overlay.active_popover(), ActivePopover::None);

        assert!(matches!(
            overlay.handle_key_event(&esc),
            Some(PlayerMessage::CloseRequested)
        ));
    }

    #[test]
    fn playback_hotkeys_map_and_respect_bookmark_input_focus() {
        let mut overlay = open_test_overlay();

        let space = key_event(Key::Named(Named::Space), Modifiers::empty());
        let left = key_event(Key::Named(Named::ArrowLeft), Modifiers::empty());
        let right = key_event(Key::Named(Named::ArrowRight), Modifiers::empty());
        let f_key = key_event(Key::Character("f".into()), Modifiers::empty());
        let f11 = key_event(Key::Named(Named::F11), Modifiers::empty());
        let m_key = key_event(Key::Character("m".into()), Modifiers::empty());
        let ctrl_f = key_event(Key::Character("f".into()), Modifiers::CTRL);

        assert!(matches!(
            overlay.handle_key_event(&space),
            Some(PlayerMessage::TogglePause)
        ));
        assert!(matches!(
            overlay.handle_key_event(&left),
            Some(PlayerMessage::SeekRelative(d)) if (d + 10.0).abs() < 1e-6
        ));
        assert!(matches!(
            overlay.handle_key_event(&right),
            Some(PlayerMessage::SeekRelative(d)) if (d - 10.0).abs() < 1e-6
        ));
        assert!(matches!(
            overlay.handle_key_event(&f_key),
            Some(PlayerMessage::ToggleFullscreen)
        ));
        assert!(matches!(
            overlay.handle_key_event(&f11),
            Some(PlayerMessage::ToggleFullscreen)
        ));
        assert!(matches!(
            overlay.handle_key_event(&m_key),
            Some(PlayerMessage::ToggleMute)
        ));
        // Ctrl+F must pass through to global Spotlight search.
        assert!(overlay.handle_key_event(&ctrl_f).is_none());

        // While Bookmark popover input is active, only Esc is intercepted so typing/IME works.
        overlay.active_popover = ActivePopover::Bookmark;
        assert!(overlay.handle_key_event(&space).is_none());
        assert!(overlay.handle_key_event(&f_key).is_none());
        assert!(overlay.handle_key_event(&m_key).is_none());
        assert!(overlay.handle_key_event(&left).is_none());
        let esc = key_event(Key::Named(Named::Escape), Modifiers::empty());
        assert!(matches!(
            overlay.handle_key_event(&esc),
            Some(PlayerMessage::ClosePopover)
        ));
    }

    #[test]
    fn speed_label_formatting_is_compact() {
        assert_eq!(format_speed_label(0.75), "0.75x");
        assert_eq!(format_speed_label(1.0), "1x");
        assert_eq!(format_speed_label(1.25), "1.25x");
        assert_eq!(format_speed_label(1.5), "1.5x");
        assert_eq!(format_speed_label(2.0), "2x");
    }

    #[test]
    fn toggle_bookmark_popover_prefills_timecode_title() {
        let mut overlay = open_test_overlay();
        overlay.position = 125.0;
        let _ = overlay.update(PlayerMessage::TogglePopover(ActivePopover::Bookmark));
        assert_eq!(overlay.active_popover(), ActivePopover::Bookmark);
        assert_eq!(overlay.bookmark_title, "片段 02:05");
    }

    #[test]
    fn stage_click_dismisses_open_popover_without_toggling_pause() {
        let mut overlay = open_test_overlay();
        overlay.is_paused = false;
        overlay.active_popover = ActivePopover::Audio;

        let _ = overlay.update(PlayerMessage::StageClicked);
        assert_eq!(overlay.active_popover(), ActivePopover::None);
        assert!(!overlay.is_paused);
    }

    #[test]
    fn close_invalidates_session_token_and_stops_late_media_prepared_relay() {
        cineinsight_core::init_crypto_provider();
        let rt = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("build tokio runtime");

        let mut overlay = open_test_overlay();
        overlay.session_token = 7;
        let old_tok = overlay.session_token;

        // Close mid-prepare: must bump `session_token` and clear `is_open()`.
        let _ = overlay.close();
        assert!(!overlay.is_open());
        assert_ne!(overlay.session_token, old_tok);

        // Start a real loopback LocalMediaRelay to prove stale MediaPrepared stops it cleanly.
        let (relay, relay_url) = rt.block_on(async {
            let client = cineinsight_core::ApiClient::new(
                cineinsight_core::ServerProfile::local_default(),
                Arc::new(cineinsight_core::InMemoryVault::default()),
            )
            .expect("api client")
            .streaming_client();
            let relay = LocalMediaRelay::start(
                "http://127.0.0.1:1/video".to_string(),
                Vec::new(),
                client,
            )
            .await
            .expect("start loopback relay");
            let url = relay.local_url().to_string();
            (relay, url)
        });

        let prepared = PreparedMedia {
            session_token: old_tok,
            local_path: None,
            target_uri: relay_url.clone(),
            relay: Some(relay),
        };
        let cell = Arc::new(std::sync::Mutex::new(Some(prepared)));
        let _ = overlay.update(PlayerMessage::MediaPrepared(Ok(cell)));

        assert!(overlay.media_relay.is_none());
        assert!(overlay.resolved_target_uri.is_none());
        assert!(overlay.resolved_local_path.is_none());

        // Late error & late SubGenStatusLoaded must also be ignored while closed.
        let _ = overlay.update(PlayerMessage::MediaPrepared(Err((
            old_tok,
            "stale error".to_string(),
        ))));
        assert!(overlay.playback_error.is_none());

        let status = SubtitleGenerationStatus {
            supported: true,
            has_subtitle: true,
            queue_status: "running".to_string(),
            ..Default::default()
        };
        let _ = overlay.update(PlayerMessage::SubGenStatusLoaded(old_tok, true, Ok(status)));
        assert!(!overlay.sub_gen.supported);
        assert!(!overlay.sub_gen.is_generating());

        // Verify the stopped relay is no longer accepting connections.
        rt.block_on(async {
            tokio::task::yield_now().await;
            let addr = relay_url
                .trim_start_matches("http://")
                .split('/')
                .next()
                .expect("host:port");
            assert!(tokio::net::TcpStream::connect(addr).await.is_err());
        });
    }
}
