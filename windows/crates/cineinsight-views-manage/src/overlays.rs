use std::time::Duration;

use cineinsight_core::config::ServerProfile;
use cineinsight_core::models::{
    FsBrowseEntry, FsBrowseResponse, IosPairingInfo, VideoCard, VideoQueryRequest,
};
use cineinsight_core::ApiClient;
use cineinsight_ui::{
    coral_cta_button, elevated_container, font_bold, font_medium, font_semibold, hairline_rule,
    icon, modal_container, modal_overlay, pill_button, popover_overlay, qr_code_box, qr_code_data,
    remote_image_box, scrollable_style, subtle_button, text_input_style, with_alpha, AppIntent,
    AppSection, CinemaPalette, DirectoryKind, Icon, OverlayKind, PopoverAnchor, RemoteImageProps,
    ToastLevel, CAPTION_SIZE, CARD_TITLE_SIZE, METADATA_SIZE, RADIUS_SM, SHEET_TITLE_SIZE,
};
use iced::widget::{
    button, column, container, image, qr_code, row, rule, scrollable, space, text, text_input,
    toggler,
};
use iced::{Alignment, ContentFit, Element, Length, Task};

use crate::image_store::ImageStore;

/// Virtual drive-letter root marker returned by Go's Windows `handleDesktopFSBrowse`.
pub const WINDOWS_DRIVES_ROOT: &str = "__drives__";

/// Borrowed host context passed by `cineinsight-app` when rendering global overlays/popovers.
#[derive(Debug, Clone)]
pub struct OverlaysHostContext<'a> {
    pub active_profile: &'a ServerProfile,
    pub all_profiles: &'a [ServerProfile],
    pub active_task_count: usize,
    pub pin_required: bool,
    pub token_required: bool,
}

#[derive(Debug, Clone)]
pub enum Message {
    // 1. Spotlight Quick Search
    SpotlightOpen,
    SpotlightClose,
    SpotlightQueryChanged(String),
    SpotlightDebounceFire(u64),
    SpotlightSubmitNow,
    SpotlightClear,
    SpotlightResultsLoaded(u64, Result<Vec<VideoCard>, String>),
    SpotlightOpenVideo(u64),
    SpotlightSearchInBt(String),

    // 2. Mobile Pairing Popover
    MobilePairingLoad,
    MobilePairingLoaded(Result<Option<IosPairingInfo>, String>),
    MobilePairingToggle(bool),
    MobilePairingUpdated(Result<IosPairingInfo, String>),
    MobilePairingCopyUri(String),

    // 3. Quick Tasks & Scan Popover
    QuickScanTrigger,
    QuickAddLocalDir(DirectoryKind),
    QuickOpenInbox,

    // 4. Server Switcher & Add Remote Server Sheet
    OpenSettingsFromPopover,
    SwitchProfile(String),
    ReconnectLocalEngine,
    OpenAddRemoteSheet,
    CloseAddRemoteSheet,
    RemotePairingUriChanged(String),
    RemoteParsePairingUri,
    RemoteNameChanged(String),
    RemoteHostChanged(String),
    RemotePortChanged(String),
    RemoteTlsToggled(bool),
    RemoteTokenChanged(String),
    RemoteFingerprintChanged(String),
    RemoteSubmit,

    // 5. Auth Gate Sheet
    AuthCredentialChanged(String),
    AuthSubmit,
    AuthCancel,
    AuthResult(Result<(), String>),

    // 6. Remote Folder Picker Sheet (/api/ios/v1/fs/browse)
    FsPickerOpen(DirectoryKind),
    FsPickerClose,
    FsPickerBrowse(Option<String>),
    FsPickerGoParent,
    FsPickerLoaded(Result<FsBrowseResponse, String>),
    FsPickerConfirmCurrent,
    FsPickerDirectoryAdded(Result<(), String>),

    // Dismiss & Images
    DismissOverlay(OverlayKind),
    ImageLoaded(String, Option<image::Handle>),
}

/// Self-contained form state for `AddRemoteServerSheet` (`w: 480`) — directly unit-testable.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AddRemoteServerForm {
    pub pairing_uri: String,
    pub name: String,
    pub host: String,
    pub port_text: String,
    pub use_tls: bool,
    pub token: String,
    pub fingerprint: String,
    pub error_text: Option<String>,
}

impl Default for AddRemoteServerForm {
    fn default() -> Self {
        Self {
            pairing_uri: String::new(),
            name: String::new(),
            host: String::new(),
            port_text: "18090".to_string(),
            use_tls: false,
            token: String::new(),
            fingerprint: String::new(),
            error_text: None,
        }
    }
}

impl AddRemoteServerForm {
    pub fn set_use_tls(&mut self, use_tls: bool) {
        self.use_tls = use_tls;
        if use_tls && self.port_text.trim() == "18090" {
            self.port_text = "18445".to_string();
        } else if !use_tls && self.port_text.trim() == "18445" {
            self.port_text = "18090".to_string();
        }
    }

    pub fn apply_pairing_uri(&mut self) -> bool {
        if let Some((profile, token)) = ServerProfile::parse_pairing_uri(&self.pairing_uri) {
            self.name = profile.name;
            self.host = profile.host;
            self.port_text = profile.port.to_string();
            self.use_tls = profile.use_tls;
            self.fingerprint = profile.fingerprint;
            self.token = token;
            self.error_text = None;
            true
        } else {
            self.error_text = Some("无法识别该配对链接格式".to_string());
            false
        }
    }

    pub fn build_profile(&self) -> Result<(ServerProfile, String), String> {
        let clean_host = self.host.trim();
        if clean_host.is_empty() {
            return Err("请填写服务器 IP 或域名".to_string());
        }
        let port = self
            .port_text
            .trim()
            .parse::<u16>()
            .ok()
            .filter(|&p| p >= 1)
            .ok_or_else(|| "端口号必须在 1–65535 之间".to_string())?;

        let clean_fp = if self.use_tls {
            let norm = self
                .fingerprint
                .trim()
                .replace([':', ' ', '-'], "")
                .to_ascii_lowercase();
            if !norm.is_empty()
                && (norm.len() != 64 || !norm.bytes().all(|b| b.is_ascii_hexdigit()))
            {
                return Err("证书指纹必须为 64 位十六进制 SHA-256".to_string());
            }
            norm
        } else {
            String::new()
        };

        let display_name = self.name.trim();
        let final_name = if display_name.is_empty() {
            format!("{clean_host}:{port}")
        } else {
            display_name.to_string()
        };
        let id = format!(
            "remote-{}-{}",
            clean_host.replace([':', '.', '/'], "-"),
            port
        );

        Ok((
            ServerProfile {
                id,
                name: final_name,
                host: clean_host.to_string(),
                port,
                use_tls: self.use_tls,
                fingerprint: clean_fp,
                is_local: false,
            },
            self.token.trim().to_string(),
        ))
    }
}

/// Self-contained state for `RemoteFolderPickerSheet` (`w: 500`, handles Windows `__drives__`).
#[derive(Debug, Default, Clone)]
pub struct RemoteFolderPickerState {
    pub kind: Option<DirectoryKind>,
    pub current_path: String,
    pub parent_path: String,
    pub entries: Vec<FsBrowseEntry>,
    pub is_loading: bool,
    pub is_submitting: bool,
    pub error: Option<String>,
}

impl RemoteFolderPickerState {
    pub fn is_open(&self) -> bool {
        self.kind.is_some()
    }

    pub fn is_virtual_drives_root(&self) -> bool {
        self.current_path == WINDOWS_DRIVES_ROOT || self.current_path.is_empty()
    }

    pub fn display_path(&self) -> &str {
        if self.is_virtual_drives_root() {
            "此电脑（选择磁盘驱动器）"
        } else {
            &self.current_path
        }
    }

    pub fn can_go_up(&self) -> bool {
        !self.is_loading && !self.parent_path.is_empty() && !self.is_virtual_drives_root()
    }

    pub fn can_select_current(&self) -> bool {
        !self.is_loading && !self.is_submitting && !self.is_virtual_drives_root()
    }

    pub fn apply_browse_response(&mut self, resp: FsBrowseResponse) {
        self.is_loading = false;
        self.error = None;
        self.current_path = resp.current_path;
        self.parent_path = resp.parent_path;
        self.entries = resp.entries;
    }

    /// Returns the path argument to send to `/api/ios/v1/fs/browse` when clicking "上一级".
    pub fn next_parent_query(&self) -> Option<String> {
        if !self.can_go_up() {
            return None;
        }
        Some(self.parent_path.clone())
    }
}

#[derive(Debug, Default)]
pub struct OverlaysState {
    // 1. Spotlight Search
    pub spotlight_query: String,
    pub spotlight_results: Vec<VideoCard>,
    pub spotlight_searching: bool,
    spotlight_seq: u64,

    // 2. Mobile Pairing Popover
    pub mobile_pairing: Option<IosPairingInfo>,
    pub mobile_loading: bool,
    mobile_qr_uri: String,
    mobile_qr_data: Option<qr_code::Data>,

    // 3. Add Remote Server Sheet
    pub show_add_remote_sheet: bool,
    pub add_remote: AddRemoteServerForm,

    // 4. Auth Gate Sheet
    pub auth_credential: String,
    pub auth_submitting: bool,
    pub auth_error: Option<String>,

    // 5. Remote Folder Picker Sheet
    pub fs_picker: RemoteFolderPickerState,

    images: ImageStore,
}

impl OverlaysState {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.spotlight_results.clear();
        self.mobile_pairing = None;
        self.mobile_qr_uri.clear();
        self.mobile_qr_data = None;
        self.auth_credential.clear();
        self.auth_error = None;
        self.fs_picker = RemoteFolderPickerState::default();
        self.images.clear();
    }

    pub fn prepare_overlay(&mut self, api: &ApiClient, kind: OverlayKind) -> Task<Message> {
        match kind {
            OverlayKind::QuickSearch => {
                self.spotlight_query.clear();
                self.spotlight_results.clear();
                self.spotlight_searching = false;
                Task::none()
            }
            OverlayKind::MobilePairing => self.load_mobile_pairing_task(api),
            OverlayKind::AuthGate => {
                self.auth_credential.clear();
                self.auth_error = None;
                self.auth_submitting = false;
                Task::none()
            }
            _ => Task::none(),
        }
    }

    pub fn open_remote_folder_picker(
        &mut self,
        api: &ApiClient,
        kind: DirectoryKind,
    ) -> Task<Message> {
        self.fs_picker = RemoteFolderPickerState {
            kind: Some(kind),
            is_loading: true,
            ..Default::default()
        };
        self.browse_fs_task(api, None)
    }

    pub fn update(
        &mut self,
        api: &ApiClient,
        message: Message,
    ) -> (Task<Message>, Vec<AppIntent>) {
        let mut intents = Vec::new();
        match message {
            // 1. Spotlight
            Message::SpotlightOpen => {
                self.spotlight_query.clear();
                self.spotlight_results.clear();
            }
            Message::SpotlightClose => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::QuickSearch));
            }
            Message::SpotlightQueryChanged(q) => {
                self.spotlight_query = q;
                self.spotlight_seq = self.spotlight_seq.wrapping_add(1);
                let seq = self.spotlight_seq;
                if self.spotlight_query.trim().is_empty() {
                    self.spotlight_results.clear();
                    self.spotlight_searching = false;
                    return (Task::none(), intents);
                }
                return (
                    Task::perform(
                        async move {
                            tokio::time::sleep(Duration::from_millis(220)).await;
                            seq
                        },
                        Message::SpotlightDebounceFire,
                    ),
                    intents,
                );
            }
            Message::SpotlightDebounceFire(seq) => {
                if seq == self.spotlight_seq {
                    return (self.run_spotlight_search_task(api), intents);
                }
            }
            Message::SpotlightSubmitNow => {
                return (self.run_spotlight_search_task(api), intents);
            }
            Message::SpotlightClear => {
                self.spotlight_query.clear();
                self.spotlight_results.clear();
                self.spotlight_searching = false;
            }
            Message::SpotlightResultsLoaded(seq, res) => {
                if seq != self.spotlight_seq {
                    return (Task::none(), intents);
                }
                self.spotlight_searching = false;
                if let Ok(videos) = res {
                    let paths: Vec<String> =
                        videos.iter().map(|v| v.landscape_thumb_path()).collect();
                    self.spotlight_results = videos;
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
            }
            Message::SpotlightOpenVideo(id) => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::QuickSearch));
                intents.push(AppIntent::OpenVideoDetail(id));
            }
            Message::SpotlightSearchInBt(q) => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::QuickSearch));
                intents.push(AppIntent::OpenBtSearch(q));
            }

            // 2. Mobile Pairing Popover
            Message::MobilePairingLoad => {
                return (self.load_mobile_pairing_task(api), intents);
            }
            Message::MobilePairingLoaded(res) => {
                self.mobile_loading = false;
                if let Ok(pairing) = res {
                    self.set_mobile_pairing(pairing);
                }
            }
            Message::MobilePairingToggle(enabled) => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .update_mobile_access(enabled, "", false)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::MobilePairingUpdated,
                    ),
                    intents,
                );
            }
            Message::MobilePairingUpdated(res) => match res {
                Ok(info) => self.set_mobile_pairing(Some(info)),
                Err(err) => intents.push(AppIntent::ShowToast {
                    text: err,
                    level: ToastLevel::Error,
                }),
            },
            Message::MobilePairingCopyUri(uri) => {
                intents.push(AppIntent::CopyToClipboard {
                    text: uri,
                    toast: Some("已复制手机配对链接".to_string()),
                });
            }

            // 3. Quick Tasks & Scan Popover
            Message::QuickScanTrigger => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::QuickTasks));
                intents.push(AppIntent::TriggerQuickScan);
            }
            Message::QuickAddLocalDir(kind) => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::QuickTasks));
                intents.push(AppIntent::PromptAddLocalDirectory(kind));
            }
            Message::QuickOpenInbox => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::QuickTasks));
                intents.push(AppIntent::Navigate(AppSection::InboxTasks));
            }

            // 4. Server Switcher & Add Remote Server Sheet
            Message::OpenSettingsFromPopover => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::ServerSwitcher));
                intents.push(AppIntent::OpenOverlay(OverlayKind::Settings));
            }
            Message::SwitchProfile(profile_id) => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::ServerSwitcher));
                intents.push(AppIntent::SelectServerProfile {
                    profile_id,
                    token_override: None,
                });
            }
            Message::ReconnectLocalEngine => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::ServerSwitcher));
                intents.push(AppIntent::SelectServerProfile {
                    profile_id: cineinsight_core::config::LOCAL_PROFILE_ID.to_string(),
                    token_override: None,
                });
            }
            Message::OpenAddRemoteSheet => {
                self.add_remote = AddRemoteServerForm::default();
                self.show_add_remote_sheet = true;
                intents.push(AppIntent::CloseOverlay(OverlayKind::ServerSwitcher));
            }
            Message::CloseAddRemoteSheet => {
                self.show_add_remote_sheet = false;
            }
            Message::RemotePairingUriChanged(v) => self.add_remote.pairing_uri = v,
            Message::RemoteParsePairingUri => {
                self.add_remote.apply_pairing_uri();
            }
            Message::RemoteNameChanged(v) => self.add_remote.name = v,
            Message::RemoteHostChanged(v) => self.add_remote.host = v,
            Message::RemotePortChanged(v) => self.add_remote.port_text = v,
            Message::RemoteTlsToggled(v) => self.add_remote.set_use_tls(v),
            Message::RemoteTokenChanged(v) => self.add_remote.token = v,
            Message::RemoteFingerprintChanged(v) => self.add_remote.fingerprint = v,
            Message::RemoteSubmit => match self.add_remote.build_profile() {
                Ok((profile, token)) => {
                    self.show_add_remote_sheet = false;
                    self.add_remote.error_text = None;
                    intents.push(AppIntent::AddRemoteProfile { profile, token });
                }
                Err(err) => {
                    self.add_remote.error_text = Some(err);
                }
            },

            // 5. Auth Gate Sheet
            Message::AuthCredentialChanged(v) => self.auth_credential = v,
            Message::AuthCancel => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::AuthGate));
            }
            Message::AuthSubmit => {
                let trimmed = self.auth_credential.trim().to_string();
                if trimmed.is_empty() || self.auth_submitting {
                    return (Task::none(), intents);
                }
                let snap = api.status_snapshot();
                let needs_token = snap.token_required && !snap.pin_required;
                self.auth_submitting = true;
                self.auth_error = None;
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            let res = if needs_token {
                                client.authenticate(None, Some(&trimmed)).await
                            } else {
                                client.authenticate(Some(&trimmed), None).await
                            };
                            res.map(|_| ()).map_err(|e| e.to_string())
                        },
                        Message::AuthResult,
                    ),
                    intents,
                );
            }
            Message::AuthResult(res) => {
                self.auth_submitting = false;
                match res {
                    Ok(()) => {
                        self.auth_credential.clear();
                        self.auth_error = None;
                        intents.push(AppIntent::CloseOverlay(OverlayKind::AuthGate));
                        intents.push(AppIntent::RefreshLibrary);
                        intents.push(AppIntent::RefreshBadges);
                    }
                    Err(err) => {
                        self.auth_error = Some(err);
                    }
                }
            }

            // 6. Remote Folder Picker Sheet
            Message::FsPickerOpen(kind) => {
                return (self.open_remote_folder_picker(api, kind), intents);
            }
            Message::FsPickerClose => {
                self.fs_picker = RemoteFolderPickerState::default();
            }
            Message::FsPickerBrowse(path) => {
                self.fs_picker.is_loading = true;
                self.fs_picker.error = None;
                return (self.browse_fs_task(api, path), intents);
            }
            Message::FsPickerGoParent => {
                if let Some(parent) = self.fs_picker.next_parent_query() {
                    self.fs_picker.is_loading = true;
                    return (self.browse_fs_task(api, Some(parent)), intents);
                }
            }
            Message::FsPickerLoaded(res) => match res {
                Ok(resp) => self.fs_picker.apply_browse_response(resp),
                Err(err) => {
                    self.fs_picker.is_loading = false;
                    self.fs_picker.error = Some(err);
                }
            },
            Message::FsPickerConfirmCurrent => {
                if let Some(kind) = self.fs_picker.kind {
                    if !self.fs_picker.can_select_current() {
                        return (Task::none(), intents);
                    }
                    self.fs_picker.is_submitting = true;
                    let path = self.fs_picker.current_path.clone();
                    let client = api.clone();
                    return (
                        Task::perform(
                            async move {
                                client
                                    .add_directory(kind.as_api_str(), &path, "")
                                    .await
                                    .map(|_| ())
                                    .map_err(|e| e.to_string())
                            },
                            Message::FsPickerDirectoryAdded,
                        ),
                        intents,
                    );
                }
            }
            Message::FsPickerDirectoryAdded(res) => {
                self.fs_picker.is_submitting = false;
                match res {
                    Ok(()) => {
                        self.fs_picker = RemoteFolderPickerState::default();
                        intents.push(AppIntent::ShowToast {
                            text: "已添加远程扫描目录".to_string(),
                            level: ToastLevel::Success,
                        });
                        intents.push(AppIntent::RefreshLibrary);
                    }
                    Err(err) => {
                        self.fs_picker.error = Some(err);
                    }
                }
            }

            Message::DismissOverlay(kind) => {
                intents.push(AppIntent::CloseOverlay(kind));
            }
            Message::ImageLoaded(path, handle) => {
                self.images.on_loaded(path, handle);
            }
        }
        (Task::none(), intents)
    }

    // MARK: - Overlay View Builders

    /// Wraps `base` with whichever top-bar popover or global modal is currently active.
    pub fn wrap_with_overlays<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &OverlaysHostContext<'a>,
        active_overlay: Option<OverlayKind>,
        base: Element<'a, Message>,
    ) -> Element<'a, Message> {
        let mut layered = base;

        if let Some(kind) = active_overlay {
            layered = match kind {
                OverlayKind::QuickSearch => modal_overlay(
                    layered,
                    self.view_spotlight_sheet(palette),
                    Message::SpotlightClose,
                ),
                OverlayKind::AuthGate => modal_overlay(
                    layered,
                    self.view_auth_gate_sheet(palette, host),
                    Message::AuthCancel,
                ),
                OverlayKind::MobilePairing => popover_overlay(
                    palette,
                    layered,
                    self.view_mobile_pairing_popover(palette),
                    PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 170.0,
                    },
                    Message::DismissOverlay(OverlayKind::MobilePairing),
                ),
                OverlayKind::QuickTasks => popover_overlay(
                    palette,
                    layered,
                    self.view_quick_tasks_popover(palette, host),
                    PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 92.0,
                    },
                    Message::DismissOverlay(OverlayKind::QuickTasks),
                ),
                OverlayKind::ServerSwitcher => popover_overlay(
                    palette,
                    layered,
                    self.view_server_switcher_popover(palette, host),
                    PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 20.0,
                    },
                    Message::DismissOverlay(OverlayKind::ServerSwitcher),
                ),
                OverlayKind::Settings => layered,
            };
        }

        if self.show_add_remote_sheet {
            layered = modal_overlay(
                layered,
                self.view_add_remote_sheet(palette),
                Message::CloseAddRemoteSheet,
            );
        }

        if self.fs_picker.is_open() {
            layered = modal_overlay(
                layered,
                self.view_remote_folder_picker_sheet(palette),
                Message::FsPickerClose,
            );
        }

        layered
    }

    /// 1. `QuickSpotlightSearchSheet` (`w: 560`)
    pub fn view_spotlight_sheet(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut top = row![
            icon(Icon::Search, 16.0, palette.ink_secondary),
            text_input("搜索影片标题、演员或标签…", &self.spotlight_query)
                .on_input(Message::SpotlightQueryChanged)
                .on_submit(Message::SpotlightSubmitNow)
                .padding([8, 8])
                .size(15.5)
                .width(Length::Fill)
                .style(text_input_style(palette)),
        ]
        .spacing(10)
        .align_y(Alignment::Center);

        if !self.spotlight_query.is_empty() {
            top = top.push(
                button(icon(Icon::X, 13.0, palette.ink_muted))
                    .padding(6)
                    .style(pill_button(palette, false))
                    .on_press(Message::SpotlightClear),
            );
        }
        top = top.push(
            button(text("关闭").size(12.5).color(palette.ink_secondary))
                .padding([6, 10])
                .style(pill_button(palette, false))
                .on_press(Message::SpotlightClose),
        );

        let body: Element<'_, Message> = if self.spotlight_searching {
            container(text("正在检索…").size(13.0).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fixed(180.0))
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into()
        } else if self.spotlight_results.is_empty() {
            let trimmed = self.spotlight_query.trim();
            let mut empty_col = column![text(if trimmed.is_empty() {
                "输入关键词即时检索片库".to_string()
            } else {
                format!("未找到匹配「{trimmed}」的影片")
            })
            .size(13.0)
            .color(palette.ink_secondary)]
            .spacing(10)
            .align_x(Alignment::Center);

            if !trimmed.is_empty() {
                empty_col = empty_col.push(
                    button(
                        text(format!("在资源搜索中查找「{trimmed}」"))
                            .size(12.5)
                            .font(font_semibold())
                            .color(palette.coral_bright),
                    )
                    .padding([6, 12])
                    .style(pill_button(palette, false))
                    .on_press(Message::SpotlightSearchInBt(trimmed.to_string())),
                );
            }

            container(empty_col)
                .width(Length::Fill)
                .height(Length::Fixed(180.0))
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into()
        } else {
            let mut list = column![].spacing(4).padding(8).width(Length::Fill);
            for video in &self.spotlight_results {
                let thumb = remote_image_box(
                    palette,
                    RemoteImageProps::new(self.images.get(&video.landscape_thumb_path()))
                        .width(Length::Fixed(84.0))
                        .height(Length::Fixed(48.0))
                        .border_radius(6.0)
                        .content_fit(ContentFit::Cover)
                        .placeholder_icon(Icon::Film, 16.0),
                );
                let mut meta_parts = Vec::new();
                let res = video.resolution_badge();
                if !res.is_empty() {
                    meta_parts.push(res.to_string());
                }
                if video.duration > 0.0 {
                    meta_parts.push(cineinsight_ui::format_duration(video.duration));
                }

                let row_btn = button(
                    row![
                        thumb,
                        column![
                            text(video.effective_title())
                                .size(CARD_TITLE_SIZE)
                                .font(font_semibold())
                                .color(palette.ink_primary)
                                .wrapping(text::Wrapping::None),
                            text(meta_parts.join(" · "))
                                .size(CAPTION_SIZE)
                                .color(palette.ink_secondary),
                        ]
                        .spacing(3)
                        .width(Length::Fill),
                        icon(Icon::Play, 15.0, palette.ink_secondary),
                    ]
                    .spacing(12)
                    .align_y(Alignment::Center),
                )
                .width(Length::Fill)
                .padding([8, 12])
                .style(subtle_button(palette, false))
                .on_press(Message::SpotlightOpenVideo(video.id));

                list = list.push(row_btn);
            }
            scrollable(list)
                .height(Length::Fixed(340.0))
                .style(scrollable_style(palette))
                .into()
        };

        container(column![
            container(top).padding([14, 18]),
            rule::horizontal(1).style(hairline_rule(palette)),
            body,
        ])
        .width(Length::Fixed(560.0))
        .style(modal_container(palette))
        .into()
    }

    /// 2. `MobilePairingQuickPopover` (`w: 246`)
    pub fn view_mobile_pairing_popover(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut header = row![
            icon(Icon::Smartphone, 14.0, palette.coral_bright),
            text("iPhone 扫码连接")
                .size(13.5)
                .font(font_bold())
                .color(palette.ink_primary),
            space::horizontal(),
        ]
        .spacing(6)
        .align_y(Alignment::Center);

        if let Some(p) = &self.mobile_pairing {
            header = header.push(toggler(p.enabled).size(18.0).on_toggle(Message::MobilePairingToggle));
        }

        let mut col = column![header].spacing(12).align_x(Alignment::Center);

        if self.mobile_loading && self.mobile_pairing.is_none() {
            col = col.push(
                container(text("加载中…").size(12.0).color(palette.ink_secondary))
                    .height(Length::Fixed(140.0))
                    .center_y(Length::Fixed(140.0)),
            );
        } else if let Some(pairing) = &self.mobile_pairing {
            if pairing.enabled {
                if let Some(qr_data) = &self.mobile_qr_data {
                    col = col.push(qr_code_box(qr_data, 156.0));
                }
                col = col.push(
                    text(format!("{}:{}", pairing.host, pairing.port))
                        .size(METADATA_SIZE)
                        .font(font_medium())
                        .color(palette.ink_secondary),
                );
                if !pairing.pairing_uri.is_empty() {
                    col = col.push(
                        button(
                            row![
                                icon(Icon::Copy, 12.0, palette.ink_primary),
                                text("复制配对链接").size(12.0).font(font_medium()),
                            ]
                            .spacing(6)
                            .align_y(Alignment::Center),
                        )
                        .width(Length::Fill)
                        .padding([6, 10])
                        .style(pill_button(palette, false))
                        .on_press(Message::MobilePairingCopyUri(pairing.pairing_uri.clone())),
                    );
                }
            } else {
                col = col.push(
                    container(text("手机访问未开启").size(12.0).color(palette.ink_muted))
                        .padding([24, 0]),
                );
            }
        } else {
            col = col.push(
                container(text("无法获取配对状态").size(12.0).color(palette.ink_muted))
                    .padding([24, 0]),
            );
        }

        container(col)
            .width(Length::Fixed(246.0))
            .padding(16)
            .into()
    }

    /// 3. `QuickTasksAndScanPopover` (`w: 280`)
    pub fn view_quick_tasks_popover<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &OverlaysHostContext<'a>,
    ) -> Element<'a, Message> {
        let mut header = row![
            text("片库操作与后台任务")
                .size(13.0)
                .font(font_bold())
                .color(palette.ink_primary),
            space::horizontal(),
        ]
        .align_y(Alignment::Center);
        if host.active_task_count > 0 {
            header = header.push(
                text(format!("{} 运行中", host.active_task_count))
                    .size(11.0)
                    .color(palette.coral_bright),
            );
        }

        let mut col = column![
            header,
            button(
                row![
                    icon(Icon::Refresh, 13.0, palette.ink_primary),
                    text("立即扫描片库与图库").size(12.5).font(font_medium()),
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            )
            .width(Length::Fill)
            .padding([8, 10])
            .style(subtle_button(palette, true))
            .on_press(Message::QuickScanTrigger),
        ]
        .spacing(10);

        if host.active_profile.is_local {
            col = col.push(
                row![
                    button(
                        row![
                            icon(Icon::FolderPlus, 12.0, palette.ink_primary),
                            text("添加影片目录").size(12.0).font(font_medium()),
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                    )
                    .width(Length::Fill)
                    .padding([7, 8])
                    .style(pill_button(palette, false))
                    .on_press(Message::QuickAddLocalDir(DirectoryKind::Video)),
                    button(
                        row![
                            icon(Icon::Photo, 12.0, palette.ink_primary),
                            text("添加图片目录").size(12.0).font(font_medium()),
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                    )
                    .width(Length::Fill)
                    .padding([7, 8])
                    .style(pill_button(palette, false))
                    .on_press(Message::QuickAddLocalDir(DirectoryKind::Image)),
                ]
                .spacing(8),
            );
        }

        col = col
            .push(rule::horizontal(1).style(hairline_rule(palette)))
            .push(
                button(
                    row![
                        text("打开整理台")
                            .size(12.0)
                            .font(font_medium())
                            .color(palette.ink_secondary),
                        space::horizontal(),
                        icon(Icon::ChevronRight, 11.0, palette.ink_muted),
                    ]
                    .align_y(Alignment::Center),
                )
                .width(Length::Fill)
                .padding([5, 6])
                .style(subtle_button(palette, false))
                .on_press(Message::QuickOpenInbox),
            );

        container(col).width(Length::Fixed(280.0)).padding(14).into()
    }

    /// 4. `ServerSwitcherPopover` (`w: 280`)
    pub fn view_server_switcher_popover<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &OverlaysHostContext<'a>,
    ) -> Element<'a, Message> {
        let settings_btn = button(
            row![
                icon(Icon::Settings, 13.5, palette.ink_primary),
                text("偏好设置…")
                    .size(13.0)
                    .font(font_semibold())
                    .color(palette.ink_primary),
                space::horizontal(),
                text("Ctrl+,").size(11.0).color(palette.ink_muted),
            ]
            .spacing(8)
            .align_y(Alignment::Center),
        )
        .width(Length::Fill)
        .padding([8, 10])
        .style(subtle_button(palette, true))
        .on_press(Message::OpenSettingsFromPopover);

        let mut list = column![
            settings_btn,
            rule::horizontal(1).style(hairline_rule(palette)),
            text("切换服务器")
                .size(12.5)
                .font(font_semibold())
                .color(palette.ink_secondary),
        ]
        .spacing(8);

        for profile in host.all_profiles {
            let is_selected = profile.id == host.active_profile.id;
            let glyph = if profile.is_local {
                Icon::Desktop
            } else {
                Icon::Server
            };
            let mut inner = row![
                icon(
                    glyph,
                    14.0,
                    if is_selected {
                        palette.coral_bright
                    } else {
                        palette.ink_secondary
                    },
                ),
                column![
                    text(&profile.name)
                        .size(13.0)
                        .font(font_semibold())
                        .color(palette.ink_primary),
                    text(profile.address_summary())
                        .size(11.0)
                        .color(palette.ink_secondary),
                ]
                .spacing(1)
                .width(Length::Fill),
            ]
            .spacing(10)
            .align_y(Alignment::Center);

            if is_selected {
                inner = inner.push(icon(Icon::Check, 13.0, palette.coral_bright));
            }

            list = list.push(
                button(inner)
                    .width(Length::Fill)
                    .padding([7, 10])
                    .style(subtle_button(palette, is_selected))
                    .on_press(Message::SwitchProfile(profile.id.clone())),
            );
        }

        let mut footer = row![button(
            row![
                icon(Icon::Plus, 12.0, palette.coral_bright),
                text("添加远程服务器…")
                    .size(12.5)
                    .font(font_medium())
                    .color(palette.coral_bright),
            ]
            .spacing(5)
            .align_y(Alignment::Center),
        )
        .padding([5, 6])
        .style(subtle_button(palette, false))
        .on_press(Message::OpenAddRemoteSheet)]
        .align_y(Alignment::Center);

        if host.active_profile.is_local {
            footer = footer.push(space::horizontal()).push(
                button(text("重连引擎").size(12.0).color(palette.ink_secondary))
                    .padding([5, 8])
                    .style(subtle_button(palette, false))
                    .on_press(Message::ReconnectLocalEngine),
            );
        }

        list = list
            .push(rule::horizontal(1).style(hairline_rule(palette)))
            .push(footer);

        container(list).width(Length::Fixed(280.0)).padding(14).into()
    }

    /// 5. `AddRemoteServerSheet` (`w: 480`)
    pub fn view_add_remote_sheet(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let f = &self.add_remote;
        let can_parse = !f.pairing_uri.trim().is_empty();
        let mut parse_btn = button(text("解析").size(12.5).font(font_medium()))
            .padding([7, 12])
            .style(pill_button(palette, can_parse));
        if can_parse {
            parse_btn = parse_btn.on_press(Message::RemoteParsePairingUri);
        }

        let mut col = column![
            text("添加远程服务器")
                .size(SHEET_TITLE_SIZE + 1.0)
                .font(font_bold())
                .color(palette.ink_primary),
            column![
                text("快捷粘贴配对链接（可选）")
                    .size(CAPTION_SIZE)
                    .color(palette.ink_secondary),
                row![
                    text_input("cineinsight-ios://pair?host=...", &f.pairing_uri)
                        .on_input(Message::RemotePairingUriChanged)
                        .padding([7, 10])
                        .size(12.5)
                        .width(Length::Fill)
                        .style(text_input_style(palette)),
                    parse_btn,
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(6),
            rule::horizontal(1).style(hairline_rule(palette)),
            form_row(
                palette,
                "名称",
                text_input("例如：客厅 fnOS / 书房 PC", &f.name)
                    .on_input(Message::RemoteNameChanged)
                    .padding([7, 10])
                    .size(13.0)
                    .width(Length::Fill)
                    .style(text_input_style(palette)),
            ),
            form_row(
                palette,
                "地址",
                row![
                    text_input("192.168.1.100", &f.host)
                        .on_input(Message::RemoteHostChanged)
                        .padding([7, 10])
                        .size(13.0)
                        .width(Length::Fill)
                        .style(text_input_style(palette)),
                    text_input("18090", &f.port_text)
                        .on_input(Message::RemotePortChanged)
                        .padding([7, 10])
                        .size(13.0)
                        .width(Length::Fixed(82.0))
                        .style(text_input_style(palette)),
                ]
                .spacing(8),
            ),
            form_row(
                palette,
                "协议",
                toggler(f.use_tls)
                    .label("使用 HTTPS / TLS（:18445）")
                    .text_size(13.0)
                    .on_toggle(Message::RemoteTlsToggled),
            ),
            form_row(
                palette,
                "令牌",
                text_input("配对令牌或 Access Token（可选）", &f.token)
                    .secure(true)
                    .on_input(Message::RemoteTokenChanged)
                    .padding([7, 10])
                    .size(13.0)
                    .width(Length::Fill)
                    .style(text_input_style(palette)),
            ),
        ]
        .spacing(12);

        if f.use_tls {
            col = col.push(form_row(
                palette,
                "证书指纹",
                text_input("64 位 SHA-256（自签名证书必填）", &f.fingerprint)
                    .on_input(Message::RemoteFingerprintChanged)
                    .padding([7, 10])
                    .size(12.5)
                    .width(Length::Fill)
                    .style(text_input_style(palette)),
            ));
        }

        if let Some(err) = &f.error_text {
            col = col.push(text(err).size(12.0).color(palette.crimson));
        }

        col = col.push(
            row![
                space::horizontal(),
                button(text("取消").size(13.0))
                    .padding([7, 14])
                    .style(pill_button(palette, false))
                    .on_press(Message::CloseAddRemoteSheet),
                button(text("添加并连接").size(13.0).font(font_semibold()))
                    .padding([7, 16])
                    .style(coral_cta_button(palette))
                    .on_press(Message::RemoteSubmit),
            ]
            .spacing(10),
        );

        container(col)
            .width(Length::Fixed(480.0))
            .padding(24)
            .style(modal_container(palette))
            .into()
    }

    /// 6. `AuthGateSheet` (`w: 360`)
    pub fn view_auth_gate_sheet<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &OverlaysHostContext<'a>,
    ) -> Element<'a, Message> {
        let needs_token = host.token_required && !host.pin_required;
        let can_submit = !self.auth_credential.trim().is_empty() && !self.auth_submitting;

        let mut input = text_input(
            if needs_token {
                "Access Token"
            } else {
                "输入 PIN"
            },
            &self.auth_credential,
        )
        .secure(true)
        .on_input(Message::AuthCredentialChanged)
        .padding([8, 12])
        .size(13.5)
        .width(Length::Fixed(260.0))
        .style(text_input_style(palette));
        if can_submit {
            input = input.on_submit(Message::AuthSubmit);
        }

        let mut unlock_btn = button(
            text(if self.auth_submitting {
                "验证中…"
            } else {
                "解锁"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .padding([7, 18])
        .style(coral_cta_button(palette));
        if can_submit {
            unlock_btn = unlock_btn.on_press(Message::AuthSubmit);
        }

        let mut col = column![
            container(icon(Icon::Lock, 28.0, palette.coral_bright))
                .padding(14)
                .style(move |_| container::Style {
                    background: Some(iced::Background::Color(with_alpha(palette.coral, 0.14))),
                    border: iced::border::Border {
                        radius: 9999.0.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
            column![
                text(if needs_token {
                    "验证服务器访问令牌"
                } else {
                    "输入访问 PIN 码"
                })
                .size(SHEET_TITLE_SIZE + 1.0)
                .font(font_bold())
                .color(palette.ink_primary),
                text(&host.active_profile.name)
                    .size(12.0)
                    .color(palette.ink_secondary),
            ]
            .spacing(4)
            .align_x(Alignment::Center),
            input,
        ]
        .spacing(16)
        .align_x(Alignment::Center);

        if let Some(err) = &self.auth_error {
            col = col.push(text(err).size(12.0).color(palette.crimson));
        }

        col = col.push(
            row![
                button(text("取消").size(13.0))
                    .padding([7, 16])
                    .style(pill_button(palette, false))
                    .on_press(Message::AuthCancel),
                unlock_btn,
            ]
            .spacing(12),
        );

        container(col)
            .width(Length::Fixed(360.0))
            .padding(28)
            .style(modal_container(palette))
            .into()
    }

    /// 7. `RemoteFolderPickerSheet` (`w: 500`, supports Windows `__drives__` root)
    pub fn view_remote_folder_picker_sheet(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let kind_label = match self.fs_picker.kind {
            Some(DirectoryKind::Image) => "照片",
            _ => "视频",
        };

        let mut header = row![
            text(format!("选择远程服务器{kind_label}目录"))
                .size(SHEET_TITLE_SIZE - 1.0)
                .font(font_bold())
                .color(palette.ink_primary),
            space::horizontal(),
        ]
        .align_y(Alignment::Center);

        if self.fs_picker.can_go_up() {
            header = header.push(
                button(
                    row![
                        icon(Icon::ChevronLeft, 12.0, palette.ink_primary),
                        text("上一级").size(12.0).font(font_medium()),
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center),
                )
                .padding([5, 10])
                .style(pill_button(palette, false))
                .on_press(Message::FsPickerGoParent),
            );
        }

        let path_banner = container(
            text(self.fs_picker.display_path())
                .size(METADATA_SIZE)
                .font(font_medium())
                .color(palette.coral_bright)
                .wrapping(text::Wrapping::None),
        )
        .padding([7, 10])
        .width(Length::Fill)
        .style(elevated_container(palette, RADIUS_SM));

        let entries_view: Element<'_, Message> = if self.fs_picker.is_loading {
            container(text("正在读取目录…").size(13.0).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fixed(260.0))
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into()
        } else if self.fs_picker.entries.is_empty() {
            container(text("当前目录下没有子文件夹").size(12.5).color(palette.ink_muted))
                .width(Length::Fill)
                .height(Length::Fixed(260.0))
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into()
        } else {
            let mut list = column![].spacing(4).width(Length::Fill);
            for entry in &self.fs_picker.entries {
                list = list.push(
                    button(
                        row![
                            icon(Icon::Folder, 14.0, palette.coral),
                            text(&entry.name)
                                .size(13.0)
                                .color(palette.ink_primary)
                                .wrapping(text::Wrapping::None),
                            space::horizontal(),
                            icon(Icon::ChevronRight, 11.0, palette.ink_muted),
                        ]
                        .spacing(8)
                        .align_y(Alignment::Center),
                    )
                    .width(Length::Fill)
                    .padding([7, 10])
                    .style(subtle_button(palette, false))
                    .on_press(Message::FsPickerBrowse(Some(entry.path.clone()))),
                );
            }
            container(
                scrollable(list)
                    .height(Length::Fixed(260.0))
                    .style(scrollable_style(palette)),
            )
            .padding(6)
            .width(Length::Fill)
            .style(elevated_container(palette, RADIUS_SM))
            .into()
        };

        let mut select_btn = button(
            text(if self.fs_picker.is_submitting {
                "正在添加…"
            } else {
                "选择当前目录"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .padding([7, 16])
        .style(coral_cta_button(palette));
        if self.fs_picker.can_select_current() {
            select_btn = select_btn.on_press(Message::FsPickerConfirmCurrent);
        }

        let mut col = column![header, path_banner, entries_view].spacing(12);
        if let Some(err) = &self.fs_picker.error {
            col = col.push(text(err).size(12.0).color(palette.crimson));
        }
        col = col.push(
            row![
                space::horizontal(),
                button(text("取消").size(13.0))
                    .padding([7, 14])
                    .style(pill_button(palette, false))
                    .on_press(Message::FsPickerClose),
                select_btn,
            ]
            .spacing(10),
        );

        container(col)
            .width(Length::Fixed(500.0))
            .padding(20)
            .style(modal_container(palette))
            .into()
    }

    // MARK: - Internal helpers

    fn set_mobile_pairing(&mut self, pairing: Option<IosPairingInfo>) {
        let uri = pairing
            .as_ref()
            .filter(|p| p.enabled)
            .map(|p| p.pairing_uri.as_str())
            .unwrap_or("");
        if uri != self.mobile_qr_uri {
            self.mobile_qr_uri = uri.to_string();
            self.mobile_qr_data = if uri.is_empty() {
                None
            } else {
                qr_code_data(uri).ok()
            };
        }
        self.mobile_pairing = pairing;
    }

    fn run_spotlight_search_task(&mut self, api: &ApiClient) -> Task<Message> {
        let q = self.spotlight_query.trim().to_string();
        if q.is_empty() {
            self.spotlight_results.clear();
            self.spotlight_searching = false;
            return Task::none();
        }
        self.spotlight_searching = true;
        let seq = self.spotlight_seq;
        let client = api.clone();
        Task::perform(
            async move {
                let req = VideoQueryRequest {
                    keyword: Some(q),
                    limit: Some(20),
                    ..Default::default()
                };
                let res = client
                    .query_videos(&req)
                    .await
                    .map(|r| r.videos)
                    .map_err(|e| e.to_string());
                (seq, res)
            },
            |(s, r)| Message::SpotlightResultsLoaded(s, r),
        )
    }

    fn load_mobile_pairing_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.mobile_loading = true;
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_settings()
                    .await
                    .map(|s| s.pairing)
                    .map_err(|e| e.to_string())
            },
            Message::MobilePairingLoaded,
        )
    }

    fn browse_fs_task(&self, api: &ApiClient, path: Option<String>) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .browse_server_filesystem(path.as_deref())
                    .await
                    .map_err(|e| e.to_string())
            },
            Message::FsPickerLoaded,
        )
    }
}

fn form_row<'a>(
    palette: CinemaPalette,
    label: &'a str,
    field: impl Into<Element<'a, Message>>,
) -> Element<'a, Message> {
    row![
        text(label)
            .size(13.0)
            .color(palette.ink_secondary)
            .width(Length::Fixed(68.0)),
        field.into(),
    ]
    .spacing(12)
    .align_y(Alignment::Center)
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn add_remote_form_parses_pairing_uri_and_flips_default_port() {
        let mut form = AddRemoteServerForm::default();
        assert_eq!(form.port_text, "18090");
        assert!(!form.use_tls);

        // Flipping TLS ON updates default port 18090 -> 18445
        form.set_use_tls(true);
        assert_eq!(form.port_text, "18445");

        // Flipping TLS OFF flips back 18445 -> 18090
        form.set_use_tls(false);
        assert_eq!(form.port_text, "18090");

        // Custom port is preserved across TLS toggles
        form.port_text = "9999".to_string();
        form.set_use_tls(true);
        assert_eq!(form.port_text, "9999");

        // Parsing pairing URI fills host, port, token, fingerprint, name, and enables TLS
        let fp64 = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90";
        form.pairing_uri = format!(
            "cineinsight-ios://pair?host=192.168.1.50&port=18445&token=tok_xyz&fp={fp64}&name=StudioPC"
        );
        assert!(form.apply_pairing_uri());
        assert_eq!(form.host, "192.168.1.50");
        assert_eq!(form.port_text, "18445");
        assert!(form.use_tls);
        assert_eq!(form.name, "StudioPC");
        assert_eq!(form.token, "tok_xyz");
        assert_eq!(form.fingerprint, fp64);

        let (profile, token) = form.build_profile().expect("valid profile");
        assert_eq!(profile.base_url(), "https://192.168.1.50:18445");
        assert_eq!(profile.fingerprint, fp64);
        assert_eq!(token, "tok_xyz");

        // Invalid SHA-256 fingerprint is rejected cleanly
        form.fingerprint = "not-a-valid-hex-fp".to_string();
        assert!(form.build_profile().is_err());

        // Empty host or invalid port rejected cleanly
        form.fingerprint.clear();
        form.host = "   ".to_string();
        assert!(form.build_profile().is_err());
        form.host = "192.168.1.50".to_string();
        form.port_text = "0".to_string();
        assert!(form.build_profile().is_err());
        form.port_text = "99999".to_string();
        assert!(form.build_profile().is_err());
    }

    #[test]
    fn remote_folder_picker_handles_windows_drives_virtual_root() {
        let mut picker = RemoteFolderPickerState {
            kind: Some(DirectoryKind::Video),
            ..Default::default()
        };

        // Initial Windows drive-letter root response (`__drives__`)
        picker.apply_browse_response(FsBrowseResponse {
            current_path: WINDOWS_DRIVES_ROOT.to_string(),
            parent_path: String::new(),
            entries: vec![
                FsBrowseEntry {
                    name: "C:\\".to_string(),
                    path: "C:\\".to_string(),
                },
                FsBrowseEntry {
                    name: "D:\\".to_string(),
                    path: "D:\\".to_string(),
                },
            ],
        });
        assert!(picker.is_virtual_drives_root());
        assert!(!picker.can_go_up());
        assert!(!picker.can_select_current());
        assert_eq!(picker.display_path(), "此电脑（选择磁盘驱动器）");

        // Drilling into D:\ enables both Go Parent (back to __drives__) and Select Current
        picker.apply_browse_response(FsBrowseResponse {
            current_path: "D:\\".to_string(),
            parent_path: WINDOWS_DRIVES_ROOT.to_string(),
            entries: vec![FsBrowseEntry {
                name: "Movies".to_string(),
                path: "D:\\Movies".to_string(),
            }],
        });
        assert!(!picker.is_virtual_drives_root());
        assert!(picker.can_go_up());
        assert!(picker.can_select_current());
        assert_eq!(
            picker.next_parent_query().as_deref(),
            Some(WINDOWS_DRIVES_ROOT)
        );
    }
}
