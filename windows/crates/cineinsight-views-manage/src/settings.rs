use std::path::PathBuf;

use cineinsight_core::config::{PreferredPlayer, ServerProfile};
use cineinsight_core::models::{
    AiConnectionProbeResult, BackupsResponse, DirectoriesResponse, IosPairingInfo,
    ScanDirectoryItem, SettingsPayload,
};
use cineinsight_core::ApiClient;
use cineinsight_ui::{
    card_container, coral_cta_button, danger_button, elevated_container, font_bold, font_medium,
    font_semibold, hairline_rule, icon, pill_button, qr_code_box_styled, qr_code_data,
    scrollable_style, short_date, text_input_style, AppIntent, CinemaPalette, DaemonServiceAction,
    DirectoryKind, Icon, OverlayKind, ToastLevel, CAPTION_SIZE, CARD_TITLE_SIZE, METADATA_SIZE,
    RADIUS_MD, RADIUS_SM, SHEET_TITLE_SIZE,
};
use cineinsight_win_sys::{DaemonState, DetectedPlayer, WindowsServiceState};
use iced::widget::{
    button, checkbox, column, container, qr_code, radio, row, rule, scrollable, space, text,
    text_input, toggler,
};
use iced::{Alignment, Element, Length, Task};
use serde_json::{json, Map, Value};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum SettingsTab {
    #[default]
    Library,
    Playback,
    Ai,
    Connection,
    Data,
}

impl SettingsTab {
    pub const ALL: [Self; 5] = [
        Self::Library,
        Self::Playback,
        Self::Ai,
        Self::Connection,
        Self::Data,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::Library => "片库",
            Self::Playback => "播放",
            Self::Ai => "AI",
            Self::Connection => "连接",
            Self::Data => "数据",
        }
    }

    pub fn glyph(self) -> Icon {
        match self {
            Self::Library => Icon::Folder,
            Self::Playback => Icon::Play,
            Self::Ai => Icon::Sparkles,
            Self::Connection => Icon::Server,
            Self::Data => Icon::Database,
        }
    }
}

/// Live host snapshot supplied by `cineinsight-app` when rendering Settings.
#[derive(Debug, Clone)]
pub struct SettingsHostContext<'a> {
    pub active_profile: &'a ServerProfile,
    pub all_profiles: &'a [ServerProfile],
    pub preferred_player: PreferredPlayer,
    pub custom_external_player_path: &'a str,
    pub launch_at_login: bool,
    pub daemon_state: &'a DaemonState,
    pub service_state: WindowsServiceState,
    pub libmpv_ready: bool,
    pub libmpv_detail: &'a str,
    pub detected_players: &'a [DetectedPlayer],
}

#[derive(Debug, Clone)]
pub enum Message {
    LoadAll,
    SelectTab(SettingsTab),
    CloseModal,

    SettingsLoaded(Result<Box<SettingsPayload>, String>),
    DirectoriesLoaded(Result<DirectoriesResponse, String>),

    // 1. Library tab
    PickAddDirectory {
        kind: DirectoryKind,
        is_local: bool,
    },
    LocalFolderPicked(DirectoryKind, Option<PathBuf>),
    DirectoryAdded(Result<DirectoriesResponse, String>),
    RemoveDirectory {
        id: u64,
        kind: DirectoryKind,
    },
    DirectoryRemoved(Result<(), String>),
    ToggleLibraryWatch(bool),
    ToggleAutoScanStartup(bool),

    // 2. Playback tab
    SelectPreferredPlayer(PreferredPlayer),
    CustomPlayerPathChanged(String),
    BrowseCustomPlayerExe,
    CustomPlayerExePicked(Option<PathBuf>),
    SelectResumeMode(String),

    // 3. AI tab
    AiBaseUrlChanged(String),
    AiApiKeyChanged(String),
    AiModelChanged(String),
    ToggleRevealApiKey,
    AiLanguageSelected(String),
    AiTierSelected(String),
    ToggleContentAnalysis(bool),
    ToggleAiSuggestNewTags(bool),
    ProbeAiConnection,
    AiProbed(Result<AiConnectionProbeResult, String>),
    SaveAiSettings,
    SettingsPatched(Result<Box<SettingsPayload>, String>, Option<String>),

    // 4. Connection tab
    ToggleMobileAccess(bool),
    NewPinChanged(String),
    SubmitSetPin,
    ClearPin,
    MobileAccessUpdated(Result<Box<IosPairingInfo>, String>, Option<String>),
    CopyPairingUri(String),
    ToggleLaunchAtLogin(bool),
    DaemonServiceTrigger(DaemonServiceAction),
    OpenAddRemoteServer,
    SwitchServerProfile(String),
    RemoveServerProfile(String),

    // 5. Data tab
    CreateBackupNow,
    BackupCreated(Result<BackupsResponse, String>),
}

#[derive(Debug)]
pub struct SettingsState {
    pub active_tab: SettingsTab,
    pub payload: Option<SettingsPayload>,
    pub directories: Option<DirectoriesResponse>,
    pub is_loading: bool,

    // Library tab
    pub library_watch_enabled: bool,
    pub auto_scan_on_startup: bool,

    // Playback tab
    pub playback_resume_mode: String,

    // AI tab (with explicit dirty tracking on API key so untouched masked keys are never overwritten!)
    pub ai_base_url: String,
    pub ai_api_key: String,
    pub ai_api_key_dirty: bool,
    pub ai_model: String,
    pub ai_output_language: String,
    pub content_analysis_tier: String,
    pub content_analysis_enabled: bool,
    pub ai_suggest_new_tags: bool,
    pub reveal_api_key: bool,
    pub is_probing_ai: bool,
    pub probe_result: Option<AiConnectionProbeResult>,
    pub is_saving_ai: bool,

    // Connection tab
    pub mobile_access_enabled: bool,
    pub new_pin: String,
    qr_cached_uri: String,
    qr_data: Option<qr_code::Data>,

    // Data tab
    pub is_creating_backup: bool,
}

impl Default for SettingsState {
    fn default() -> Self {
        Self::new()
    }
}

impl SettingsState {
    pub fn new() -> Self {
        Self {
            active_tab: SettingsTab::Library,
            payload: None,
            directories: None,
            is_loading: false,
            library_watch_enabled: false,
            auto_scan_on_startup: false,
            playback_resume_mode: "resume".to_string(),
            ai_base_url: String::new(),
            ai_api_key: String::new(),
            ai_api_key_dirty: false,
            ai_model: String::new(),
            ai_output_language: "zh-CN".to_string(),
            content_analysis_tier: "balanced".to_string(),
            content_analysis_enabled: false,
            ai_suggest_new_tags: false,
            reveal_api_key: false,
            is_probing_ai: false,
            probe_result: None,
            is_saving_ai: false,
            mobile_access_enabled: false,
            new_pin: String::new(),
            qr_cached_uri: String::new(),
            qr_data: None,
            is_creating_backup: false,
        }
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.payload = None;
        self.directories = None;
        self.probe_result = None;
        self.ai_api_key_dirty = false;
        self.new_pin.clear();
        self.qr_cached_uri.clear();
        self.qr_data = None;
    }

    pub fn apply_payload(&mut self, fetched: SettingsPayload) {
        let s = &fetched.settings;
        self.library_watch_enabled = s.library_watch_enabled;
        self.auto_scan_on_startup = s.auto_scan_on_startup;
        self.playback_resume_mode = if s.playback_resume_mode.is_empty() {
            "resume".to_string()
        } else {
            s.playback_resume_mode.clone()
        };
        self.ai_base_url = s.ai_tagging_base_url.clone();
        self.ai_api_key = s.ai_tagging_api_key.clone();
        self.ai_api_key_dirty = false;
        self.ai_model = s.ai_tagging_model.clone();
        self.ai_output_language = if s.ai_output_language.is_empty() {
            "zh-CN".to_string()
        } else {
            s.ai_output_language.clone()
        };
        self.content_analysis_tier = if s.content_analysis_quality_tier.is_empty() {
            "balanced".to_string()
        } else {
            s.content_analysis_quality_tier.clone()
        };
        self.content_analysis_enabled = s.content_analysis_enabled;
        self.ai_suggest_new_tags = s.ai_tagging_suggest_new_tags;
        self.mobile_access_enabled = fetched
            .pairing
            .as_ref()
            .map(|p| p.enabled)
            .unwrap_or(s.short_feed_enabled);
        self.sync_qr_cache(fetched.pairing.as_ref());
        self.payload = Some(fetched);
    }

    /// Builds the `PUT /api/ios/v1/settings` merge-patch for the AI tab.
    /// **Crucial**: omits `"ai_tagging_api_key"` unless `ai_api_key_dirty == true`,
    /// preventing masked/unchanged server keys from being clobbered.
    pub fn build_ai_settings_patch(&self) -> Value {
        let mut map = Map::new();
        map.insert(
            "ai_tagging_base_url".to_string(),
            Value::String(self.ai_base_url.trim().to_string()),
        );
        map.insert(
            "ai_tagging_model".to_string(),
            Value::String(self.ai_model.trim().to_string()),
        );
        map.insert(
            "ai_output_language".to_string(),
            Value::String(self.ai_output_language.clone()),
        );
        map.insert(
            "content_analysis_quality_tier".to_string(),
            Value::String(self.content_analysis_tier.clone()),
        );
        map.insert(
            "content_analysis_enabled".to_string(),
            Value::Bool(self.content_analysis_enabled),
        );
        map.insert(
            "ai_tagging_suggest_new_tags".to_string(),
            Value::Bool(self.ai_suggest_new_tags),
        );
        if self.ai_api_key_dirty {
            map.insert(
                "ai_tagging_api_key".to_string(),
                Value::String(self.ai_api_key.trim().to_string()),
            );
        }
        Value::Object(map)
    }

    pub fn load_all_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.is_loading = true;
        let c1 = api.clone();
        let c2 = api.clone();
        Task::batch([
            Task::perform(
                async move {
                    c1.fetch_settings()
                        .await
                        .map(Box::new)
                        .map_err(|e| e.to_string())
                },
                Message::SettingsLoaded,
            ),
            Task::perform(
                async move { c2.fetch_directories().await.map_err(|e| e.to_string()) },
                Message::DirectoriesLoaded,
            ),
        ])
    }

    pub fn reload_directories_task(&self, api: &ApiClient) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move { client.fetch_directories().await.map_err(|e| e.to_string()) },
            Message::DirectoriesLoaded,
        )
    }

    pub fn update(
        &mut self,
        api: &ApiClient,
        message: Message,
    ) -> (Task<Message>, Vec<AppIntent>, Option<SettingsExternalRequest>) {
        let mut intents = Vec::new();
        let mut external = None;

        match message {
            Message::LoadAll => {
                return (self.load_all_task(api), intents, external);
            }
            Message::SelectTab(tab) => {
                self.active_tab = tab;
            }
            Message::CloseModal => {
                intents.push(AppIntent::CloseOverlay(OverlayKind::Settings));
            }
            Message::SettingsLoaded(res) => {
                self.is_loading = false;
                if let Ok(fetched) = res {
                    self.apply_payload(*fetched);
                }
            }
            Message::DirectoriesLoaded(res) => {
                if let Ok(dirs) = res {
                    self.directories = Some(dirs);
                }
            }

            // 1. Library tab
            Message::PickAddDirectory { kind, is_local } => {
                if is_local {
                    let title = if kind == DirectoryKind::Image {
                        "选择照片扫描目录"
                    } else {
                        "选择视频扫描目录"
                    };
                    return (
                        Task::perform(
                            async move { cineinsight_win_sys::pick_folder(title).await },
                            move |path| Message::LocalFolderPicked(kind, path),
                        ),
                        intents,
                        external,
                    );
                } else {
                    external = Some(SettingsExternalRequest::OpenRemoteFolderPicker(kind));
                }
            }
            Message::LocalFolderPicked(kind, Some(path)) => {
                let path_str = path.to_string_lossy().to_string();
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .add_directory(kind.as_api_str(), &path_str, "")
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::DirectoryAdded,
                    ),
                    intents,
                    external,
                );
            }
            Message::LocalFolderPicked(_, None) => {}
            Message::DirectoryAdded(res) => match res {
                Ok(updated) => {
                    self.directories = Some(updated);
                    intents.push(AppIntent::ShowToast {
                        text: "已添加目录并开始扫描".to_string(),
                        level: ToastLevel::Success,
                    });
                    intents.push(AppIntent::RefreshLibrary);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::RemoveDirectory { id, kind } => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .delete_directory(id, kind.as_api_str())
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::DirectoryRemoved,
                    ),
                    intents,
                    external,
                );
            }
            Message::DirectoryRemoved(res) => match res {
                Ok(()) => {
                    intents.push(AppIntent::ShowToast {
                        text: "已移除扫描目录".to_string(),
                        level: ToastLevel::Success,
                    });
                    return (self.reload_directories_task(api), intents, external);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::ToggleLibraryWatch(val) => {
                self.library_watch_enabled = val;
                return (
                    self.patch_settings_task(api, json!({ "library_watch_enabled": val }), None),
                    intents,
                    external,
                );
            }
            Message::ToggleAutoScanStartup(val) => {
                self.auto_scan_on_startup = val;
                return (
                    self.patch_settings_task(api, json!({ "auto_scan_on_startup": val }), None),
                    intents,
                    external,
                );
            }

            // 2. Playback tab
            Message::SelectPreferredPlayer(player) => {
                intents.push(AppIntent::SetPreferredPlayer(player));
                let backend_val = backend_desktop_player_value(player);
                return (
                    self.patch_settings_task(api, json!({ "desktop_player": backend_val }), None),
                    intents,
                    external,
                );
            }
            Message::CustomPlayerPathChanged(path) => {
                intents.push(AppIntent::SetCustomExternalPlayer(path));
            }
            Message::BrowseCustomPlayerExe => {
                return (
                    Task::perform(
                        async { cineinsight_win_sys::pick_executable("选择外部播放器可执行文件").await },
                        Message::CustomPlayerExePicked,
                    ),
                    intents,
                    external,
                );
            }
            Message::CustomPlayerExePicked(Some(path)) => {
                let path_str = path.to_string_lossy().to_string();
                intents.push(AppIntent::SetCustomExternalPlayer(path_str));
                intents.push(AppIntent::SetPreferredPlayer(PreferredPlayer::Custom));
                let backend_val = backend_desktop_player_value(PreferredPlayer::Custom);
                return (
                    self.patch_settings_task(api, json!({ "desktop_player": backend_val }), None),
                    intents,
                    external,
                );
            }
            Message::CustomPlayerExePicked(None) => {}
            Message::SelectResumeMode(mode) => {
                self.playback_resume_mode = mode.clone();
                return (
                    self.patch_settings_task(api, json!({ "playback_resume_mode": mode }), None),
                    intents,
                    external,
                );
            }

            // 3. AI tab
            Message::AiBaseUrlChanged(v) => self.ai_base_url = v,
            Message::AiApiKeyChanged(v) => {
                self.ai_api_key = v;
                self.ai_api_key_dirty = true;
            }
            Message::AiModelChanged(v) => self.ai_model = v,
            Message::ToggleRevealApiKey => self.reveal_api_key = !self.reveal_api_key,
            Message::AiLanguageSelected(lang) => self.ai_output_language = lang,
            Message::AiTierSelected(tier) => self.content_analysis_tier = tier,
            Message::ToggleContentAnalysis(v) => self.content_analysis_enabled = v,
            Message::ToggleAiSuggestNewTags(v) => self.ai_suggest_new_tags = v,
            Message::ProbeAiConnection => {
                if self.is_probing_ai {
                    return (Task::none(), intents, external);
                }
                self.is_probing_ai = true;
                self.probe_result = None;
                let base_url = self.ai_base_url.trim().to_string();
                let api_key = if self.ai_api_key_dirty {
                    self.ai_api_key.trim().to_string()
                } else {
                    String::new()
                };
                let model = self.ai_model.trim().to_string();
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .probe_ai_connection("vision", &base_url, &api_key, &model, true)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::AiProbed,
                    ),
                    intents,
                    external,
                );
            }
            Message::AiProbed(res) => {
                self.is_probing_ai = false;
                match res {
                    Ok(result) => self.probe_result = Some(result),
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }
            Message::SaveAiSettings => {
                if self.is_saving_ai {
                    return (Task::none(), intents, external);
                }
                self.is_saving_ai = true;
                let patch = self.build_ai_settings_patch();
                return (
                    self.patch_settings_task(api, patch, Some("AI 设置已保存".to_string())),
                    intents,
                    external,
                );
            }
            Message::SettingsPatched(res, toast_msg) => {
                self.is_saving_ai = false;
                match res {
                    Ok(updated) => {
                        self.apply_payload(*updated);
                        if let Some(msg) = toast_msg {
                            intents.push(AppIntent::ShowToast {
                                text: msg,
                                level: ToastLevel::Success,
                            });
                        }
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }

            // 4. Connection tab
            Message::ToggleMobileAccess(enabled) => {
                self.mobile_access_enabled = enabled;
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .update_mobile_access(enabled, "", false)
                                .await
                                .map(Box::new)
                                .map_err(|e| e.to_string())
                        },
                        |r| Message::MobileAccessUpdated(r, None),
                    ),
                    intents,
                    external,
                );
            }
            Message::NewPinChanged(v) => self.new_pin = v,
            Message::SubmitSetPin => {
                let pin = self.new_pin.trim().to_string();
                if pin.len() < 4 {
                    return (Task::none(), intents, external);
                }
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .update_mobile_access(true, &pin, false)
                                .await
                                .map(Box::new)
                                .map_err(|e| e.to_string())
                        },
                        |r| Message::MobileAccessUpdated(r, Some("访问 PIN 已更新".to_string())),
                    ),
                    intents,
                    external,
                );
            }
            Message::ClearPin => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .update_mobile_access(true, "", true)
                                .await
                                .map(Box::new)
                                .map_err(|e| e.to_string())
                        },
                        |r| Message::MobileAccessUpdated(r, Some("已清除访问 PIN".to_string())),
                    ),
                    intents,
                    external,
                );
            }
            Message::MobileAccessUpdated(res, toast_msg) => match res {
                Ok(info) => {
                    let info = *info;
                    self.mobile_access_enabled = info.enabled;
                    self.sync_qr_cache(Some(&info));
                    if let Some(p) = &mut self.payload {
                        p.pairing = Some(info);
                    }
                    if let Some(msg) = toast_msg {
                        self.new_pin.clear();
                        intents.push(AppIntent::ShowToast {
                            text: msg,
                            level: ToastLevel::Success,
                        });
                    }
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::CopyPairingUri(uri) => {
                intents.push(AppIntent::CopyToClipboard {
                    text: uri,
                    toast: Some("已复制配对链接".to_string()),
                });
            }
            Message::ToggleLaunchAtLogin(enabled) => {
                intents.push(AppIntent::SetLaunchAtLogin(enabled));
            }
            Message::DaemonServiceTrigger(action) => {
                intents.push(AppIntent::DaemonService(action));
            }
            Message::OpenAddRemoteServer => {
                external = Some(SettingsExternalRequest::OpenAddRemoteSheet);
            }
            Message::SwitchServerProfile(profile_id) => {
                intents.push(AppIntent::SelectServerProfile {
                    profile_id,
                    token_override: None,
                });
            }
            Message::RemoveServerProfile(profile_id) => {
                intents.push(AppIntent::RemoveRemoteProfile(profile_id));
            }

            // 5. Data tab
            Message::CreateBackupNow => {
                if self.is_creating_backup {
                    return (Task::none(), intents, external);
                }
                self.is_creating_backup = true;
                let client = api.clone();
                return (
                    Task::perform(
                        async move { client.create_backup().await.map_err(|e| e.to_string()) },
                        Message::BackupCreated,
                    ),
                    intents,
                    external,
                );
            }
            Message::BackupCreated(res) => {
                self.is_creating_backup = false;
                match res {
                    Ok(resp) => {
                        if let Some(p) = &mut self.payload {
                            if let Some(db) = &mut p.database {
                                db.backups = resp.backups;
                            }
                        }
                        intents.push(AppIntent::ShowToast {
                            text: "数据库备份创建成功".to_string(),
                            level: ToastLevel::Success,
                        });
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }
        }

        (Task::none(), intents, external)
    }

    /// Renders the 680×540 STARVEIL 5-tab Settings modal body.
    pub fn view<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &SettingsHostContext<'a>,
    ) -> Element<'a, Message> {
        let mut tab_row = row![].spacing(6).align_y(Alignment::Center);
        for tab in SettingsTab::ALL {
            let active = self.active_tab == tab;
            let icon_tint = if active {
                palette.primary_button_ink
            } else {
                palette.ink_secondary
            };
            tab_row = tab_row.push(
                button(
                    row![
                        icon(tab.glyph(), 13.0, icon_tint),
                        text(tab.label())
                            .size(12.5)
                            .font(if active { font_semibold() } else { font_medium() }),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                )
                .padding([7, 13])
                .style(pill_button(palette, active))
                .on_press(Message::SelectTab(tab)),
            );
        }

        let header = container(
            row![
                text("偏好设置")
                    .size(SHEET_TITLE_SIZE)
                    .font(font_bold())
                    .color(palette.ink_primary),
                space::horizontal(),
                tab_row,
                space::horizontal(),
                button(icon(Icon::X, 14.0, palette.ink_secondary))
                    .padding(6)
                    .style(pill_button(palette, false))
                    .on_press(Message::CloseModal),
            ]
            .spacing(12)
            .align_y(Alignment::Center),
        )
        .padding([14, 20])
        .width(Length::Fill);

        let body = match self.active_tab {
            SettingsTab::Library => self.view_library_tab(palette, host),
            SettingsTab::Playback => self.view_playback_tab(palette, host),
            SettingsTab::Ai => self.view_ai_tab(palette),
            SettingsTab::Connection => self.view_connection_tab(palette, host),
            SettingsTab::Data => self.view_data_tab(palette),
        };

        container(
            column![
                header,
                rule::horizontal(1).style(hairline_rule(palette)),
                body,
            ]
            .width(Length::Fill)
            .height(Length::Fill),
        )
        .width(Length::Fixed(720.0))
        .height(Length::Fixed(560.0))
        .style(cineinsight_ui::modal_container(palette))
        .into()
    }

    // MARK: - Tab 1: 片库

    fn view_library_tab<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &SettingsHostContext<'a>,
    ) -> Element<'a, Message> {
        let video_dirs = self
            .directories
            .as_ref()
            .map(|d| d.video_directories.as_slice())
            .unwrap_or(&[]);
        let image_dirs = self
            .directories
            .as_ref()
            .map(|d| d.image_directories.as_slice())
            .unwrap_or(&[]);

        let auto_sync_card = container(
            column![
                text("自动同步")
                    .size(14.0)
                    .font(font_semibold())
                    .color(palette.ink_primary),
                toggler(self.library_watch_enabled)
                    .label("实时监听目录变化")
                    .text_size(13.0)
                    .on_toggle(Message::ToggleLibraryWatch),
                toggler(self.auto_scan_on_startup)
                    .label("启动引擎时自动增量扫描")
                    .text_size(13.0)
                    .on_toggle(Message::ToggleAutoScanStartup),
            ]
            .spacing(10),
        )
        .padding(16)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false));

        scrollable(
            column![
                view_directory_section(
                    palette,
                    "视频扫描目录",
                    DirectoryKind::Video,
                    video_dirs,
                    host.active_profile.is_local,
                ),
                view_directory_section(
                    palette,
                    "照片扫描目录",
                    DirectoryKind::Image,
                    image_dirs,
                    host.active_profile.is_local,
                ),
                auto_sync_card,
            ]
            .spacing(16)
            .padding(22)
            .width(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(scrollable_style(palette))
        .into()
    }

    // MARK: - Tab 2: 播放

    fn view_playback_tab<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &SettingsHostContext<'a>,
    ) -> Element<'a, Message> {
        let player_choices = [
            PreferredPlayer::EmbeddedMpv,
            PreferredPlayer::PotPlayer,
            PreferredPlayer::MpvExternal,
            PreferredPlayer::Vlc,
            PreferredPlayer::Custom,
            PreferredPlayer::SystemDefault,
        ];

        let mut radio_col = column![text("默认播放器")
            .size(14.0)
            .font(font_semibold())
            .color(palette.ink_primary)]
        .spacing(8);

        for choice in player_choices {
            radio_col = radio_col.push(
                radio(
                    choice.label(),
                    choice,
                    Some(host.preferred_player),
                    Message::SelectPreferredPlayer,
                )
                .size(16.0)
                .text_size(13.0),
            );
        }

        // libmpv status row
        let mpv_status_row = row![
            text("内置 libmpv 状态")
                .size(12.5)
                .color(palette.ink_secondary),
            space::horizontal(),
            icon(
                if host.libmpv_ready {
                    Icon::CheckCircle
                } else {
                    Icon::AlertTriangle
                },
                13.0,
                if host.libmpv_ready {
                    palette.emerald
                } else {
                    palette.coral_bright
                },
            ),
            text(if host.libmpv_ready {
                "已就绪"
            } else {
                "未检测到"
            })
            .size(12.5)
            .color(if host.libmpv_ready {
                palette.emerald
            } else {
                palette.coral_bright
            }),
        ]
        .spacing(6)
        .align_y(Alignment::Center);

        radio_col = radio_col
            .push(rule::horizontal(1).style(hairline_rule(palette)))
            .push(mpv_status_row);

        if !host.libmpv_detail.is_empty() {
            radio_col = radio_col.push(
                text(host.libmpv_detail)
                    .size(11.0)
                    .color(palette.ink_muted)
                    .wrapping(text::Wrapping::None),
            );
        }

        // Detected Windows external players summary
        if !host.detected_players.is_empty() {
            let names: Vec<String> = host
                .detected_players
                .iter()
                .map(|p| format!("{} ({})", p.name, p.executable.display()))
                .collect();
            radio_col = radio_col.push(
                text(format!("已检测到外部播放器：{}", names.join(" · ")))
                    .size(11.5)
                    .color(palette.ink_secondary),
            );
        }

        // Custom external player exe row
        let custom_row = row![
            text("自定义播放器路径")
                .size(12.5)
                .color(palette.ink_secondary),
            text_input(
                "输入或选择外部播放器 .exe 路径…",
                host.custom_external_player_path,
            )
            .on_input(Message::CustomPlayerPathChanged)
            .padding([6, 10])
            .size(12.0)
            .width(Length::Fill)
            .style(text_input_style(palette)),
            button(text("浏览…").size(12.0).font(font_medium()))
                .padding([6, 12])
                .style(pill_button(palette, false))
                .on_press(Message::BrowseCustomPlayerExe),
        ]
        .spacing(10)
        .align_y(Alignment::Center);
        radio_col = radio_col.push(custom_row);

        let player_card = container(radio_col)
            .padding(16)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

        // Resume policy card
        let resume_options = [
            ("resume", "自动续播上次进度"),
            ("restart_watched", "未看完续播，已看完从头播放"),
            ("restart", "始终从头播放"),
        ];
        let mut resume_col = column![text("续播规则")
            .size(14.0)
            .font(font_semibold())
            .color(palette.ink_primary)]
        .spacing(8);

        for (val, label) in resume_options {
            resume_col = resume_col.push(
                radio(
                    label,
                    val,
                    Some(self.playback_resume_mode.as_str()),
                    |v| Message::SelectResumeMode(v.to_string()),
                )
                .size(16.0)
                .text_size(13.0),
            );
        }

        let resume_card = container(resume_col)
            .padding(16)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

        scrollable(
            column![player_card, resume_card]
                .spacing(16)
                .padding(22)
                .width(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(scrollable_style(palette))
        .into()
    }

    // MARK: - Tab 3: AI

    fn view_ai_tab(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut probe_row = row![button(
            text(if self.is_probing_ai {
                "正在测试…"
            } else {
                "测试连接"
            })
            .size(12.5)
            .font(font_medium()),
        )
        .padding([6, 14])
        .style(pill_button(palette, false))
        .on_press(Message::ProbeAiConnection)]
        .spacing(12)
        .align_y(Alignment::Center);

        if let Some(res) = &self.probe_result {
            let color = if res.ok {
                palette.emerald
            } else {
                palette.crimson
            };
            let msg = if res.latency_ms > 0 {
                format!("{} ({}ms)", res.message, res.latency_ms)
            } else {
                res.message.clone()
            };
            probe_row = probe_row.push(
                row![
                    icon(
                        if res.ok {
                            Icon::CheckCircle
                        } else {
                            Icon::AlertTriangle
                        },
                        13.0,
                        color,
                    ),
                    text(msg).size(12.0).color(color),
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            );
        }

        let api_card = container(
            column![
                text("OpenAI 兼容接口")
                    .size(14.0)
                    .font(font_semibold())
                    .color(palette.ink_primary),
                labeled_field(
                    palette,
                    "Base URL",
                    text_input("https://api.openai.com/v1", &self.ai_base_url)
                        .on_input(Message::AiBaseUrlChanged)
                        .padding([7, 10])
                        .size(13.0)
                        .width(Length::Fill)
                        .style(text_input_style(palette)),
                ),
                labeled_field(
                    palette,
                    "API Key",
                    row![
                        text_input("sk-...", &self.ai_api_key)
                            .secure(!self.reveal_api_key)
                            .on_input(Message::AiApiKeyChanged)
                            .padding([7, 10])
                            .size(13.0)
                            .width(Length::Fill)
                            .style(text_input_style(palette)),
                        button(icon(
                            if self.reveal_api_key {
                                Icon::EyeOff
                            } else {
                                Icon::Eye
                            },
                            14.0,
                            palette.ink_secondary,
                        ))
                        .padding(8)
                        .style(pill_button(palette, false))
                        .on_press(Message::ToggleRevealApiKey),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                ),
                labeled_field(
                    palette,
                    "模型名称",
                    text_input("例如 gpt-4.1-mini / gemini-2.5-flash", &self.ai_model)
                        .on_input(Message::AiModelChanged)
                        .padding([7, 10])
                        .size(13.0)
                        .width(Length::Fill)
                        .style(text_input_style(palette)),
                ),
                probe_row,
            ]
            .spacing(12),
        )
        .padding(16)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false));

        let lang_options = [
            ("zh-CN", "简体中文"),
            ("zh-TW", "繁體中文"),
            ("en", "English"),
            ("ja", "日本語"),
            ("ko", "한국어"),
        ];
        let mut lang_pills = row![].spacing(6).align_y(Alignment::Center);
        for (code, label) in lang_options {
            let active = self.ai_output_language == code;
            lang_pills = lang_pills.push(
                button(text(label).size(12.0).font(font_medium()))
                    .padding([5, 10])
                    .style(pill_button(palette, active))
                    .on_press(Message::AiLanguageSelected(code.to_string())),
            );
        }

        let tier_options = [("economy", "省流"), ("balanced", "均衡"), ("detailed", "精细")];
        let mut tier_pills = row![].spacing(6).align_y(Alignment::Center);
        for (code, label) in tier_options {
            let active = self.content_analysis_tier == code;
            tier_pills = tier_pills.push(
                button(text(label).size(12.0).font(font_medium()))
                    .padding([5, 12])
                    .style(pill_button(palette, active))
                    .on_press(Message::AiTierSelected(code.to_string())),
            );
        }

        let pref_card = container(
            column![
                text("内容分析与标签偏好")
                    .size(14.0)
                    .font(font_semibold())
                    .color(palette.ink_primary),
                labeled_field(palette, "AI 产物语言", lang_pills),
                labeled_field(palette, "分析精度", tier_pills),
                toggler(self.content_analysis_enabled)
                    .label("启用视频内容分析（人文观影导览）")
                    .text_size(13.0)
                    .on_toggle(Message::ToggleContentAnalysis),
                toggler(self.ai_suggest_new_tags)
                    .label("AI 打标允许建议新标签")
                    .text_size(13.0)
                    .on_toggle(Message::ToggleAiSuggestNewTags),
            ]
            .spacing(12),
        )
        .padding(16)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false));

        let mut save_btn = button(
            text(if self.is_saving_ai {
                "保存中…"
            } else {
                "保存 AI 设置"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .padding([8, 18])
        .style(coral_cta_button(palette));
        if !self.is_saving_ai {
            save_btn = save_btn.on_press(Message::SaveAiSettings);
        }

        scrollable(
            column![api_card, pref_card, row![space::horizontal(), save_btn]]
                .spacing(16)
                .padding(22)
                .width(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(scrollable_style(palette))
        .into()
    }

    // MARK: - Tab 4: 连接 (Mobile Pairing + Windows Service & Auto-Start + Multi-Server + Jellyfin)

    fn view_connection_tab<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &SettingsHostContext<'a>,
    ) -> Element<'a, Message> {
        // 1. Mobile pairing card
        let mut pairing_col = column![row![
            text("iOS 手机端配对")
                .size(14.0)
                .font(font_semibold())
                .color(palette.ink_primary),
            space::horizontal(),
            toggler(self.mobile_access_enabled)
                .label("开启局域网访问")
                .text_size(12.5)
                .on_toggle(Message::ToggleMobileAccess),
        ]
        .align_y(Alignment::Center)]
        .spacing(12);

        if let Some(pairing) = self
            .payload
            .as_ref()
            .and_then(|p| p.pairing.as_ref())
            .filter(|p| p.enabled)
        {
            let addr_text = if pairing.host.is_empty() {
                "等待局域网 IP".to_string()
            } else {
                format!("{}:{}", pairing.host, pairing.port)
            };

            let mut detail_col = column![text(format!("地址：{addr_text}"))
                .size(12.5)
                .font(font_medium())
                .color(palette.ink_primary)]
            .spacing(8);

            if !pairing.pairing_uri.is_empty() {
                detail_col = detail_col.push(
                    button(text("复制配对链接").size(12.0).font(font_medium()))
                        .padding([5, 12])
                        .style(pill_button(palette, false))
                        .on_press(Message::CopyPairingUri(pairing.pairing_uri.clone())),
                );
            }

            let can_set_pin = self.new_pin.trim().len() >= 4;
            let mut set_pin_btn = button(text("设置 PIN").size(12.0).font(font_medium()))
                .padding([6, 12])
                .style(pill_button(palette, can_set_pin));
            if can_set_pin {
                set_pin_btn = set_pin_btn.on_press(Message::SubmitSetPin);
            }

            let mut pin_row = row![
                text_input(
                    if pairing.pin_set {
                        "更新 PIN（至少 4 位）"
                    } else {
                        "设置访问 PIN（可选）"
                    },
                    &self.new_pin,
                )
                .secure(true)
                .on_input(Message::NewPinChanged)
                .padding([6, 10])
                .size(12.5)
                .width(Length::Fixed(180.0))
                .style(text_input_style(palette)),
                set_pin_btn,
            ]
            .spacing(8)
            .align_y(Alignment::Center);

            if pairing.pin_set {
                pin_row = pin_row.push(
                    button(text("清除 PIN").size(12.0))
                        .padding([6, 10])
                        .style(danger_button(palette))
                        .on_press(Message::ClearPin),
                );
            }
            detail_col = detail_col.push(pin_row);

            let mut body_row = row![].spacing(18).align_y(Alignment::Start);
            if let Some(qr) = &self.qr_data {
                body_row = body_row.push(qr_code_box_styled(qr, 124.0, 6.0, 10.0));
            }
            body_row = body_row.push(detail_col);
            pairing_col = pairing_col.push(body_row);
        }

        let pairing_card = container(pairing_col)
            .padding(16)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

        // 2. Windows Background Service & Auto-Start card
        let windows_service_card = view_windows_service_card(palette, host);

        // 3. Multi-Server Switcher card
        let mut servers_col = column![row![
            text("服务器列表")
                .size(14.0)
                .font(font_semibold())
                .color(palette.ink_primary),
            space::horizontal(),
            button(
                row![
                    icon(Icon::Plus, 12.0, palette.ink_primary),
                    text("添加远程服务器…").size(12.0).font(font_medium()),
                ]
                .spacing(5)
                .align_y(Alignment::Center),
            )
            .padding([5, 11])
            .style(pill_button(palette, false))
            .on_press(Message::OpenAddRemoteServer),
        ]
        .align_y(Alignment::Center)]
        .spacing(10);

        for profile in host.all_profiles {
            let is_active = profile.id == host.active_profile.id;
            let mut row_line = row![
                icon(
                    if profile.is_local {
                        Icon::Desktop
                    } else {
                        Icon::Server
                    },
                    14.0,
                    if is_active {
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
                    text(profile.base_url())
                        .size(11.0)
                        .color(palette.ink_secondary),
                ]
                .spacing(1)
                .width(Length::Fill),
            ]
            .spacing(10)
            .align_y(Alignment::Center);

            if is_active {
                row_line = row_line.push(
                    text("当前连接")
                        .size(11.5)
                        .font(font_semibold())
                        .color(palette.emerald),
                );
            } else {
                row_line = row_line.push(
                    button(text("切换").size(11.5).font(font_medium()))
                        .padding([4, 10])
                        .style(pill_button(palette, false))
                        .on_press(Message::SwitchServerProfile(profile.id.clone())),
                );
            }

            if !profile.is_local {
                row_line = row_line.push(
                    button(icon(Icon::Trash, 12.5, palette.ink_muted))
                        .padding(6)
                        .style(pill_button(palette, false))
                        .on_press(Message::RemoveServerProfile(profile.id.clone())),
                );
            }

            servers_col = servers_col.push(
                container(row_line)
                    .padding(10)
                    .width(Length::Fill)
                    .style(elevated_container(palette, RADIUS_SM)),
            );
        }

        let servers_card = container(servers_col)
            .padding(16)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

        // 4. Jellyfin status card
        let mut stack_col = column![pairing_card, windows_service_card, servers_card]
            .spacing(16)
            .padding(22)
            .width(Length::Fill);

        if let Some(s) = self.payload.as_ref().map(|p| &p.settings) {
            let status_text = if s.jellyfin_enabled {
                format!("已开启（端口 {}）", s.jellyfin_port)
            } else {
                "未开启".to_string()
            };
            stack_col = stack_col.push(
                container(
                    row![
                        text("Jellyfin 兼容服务")
                            .size(13.0)
                            .font(font_semibold())
                            .color(palette.ink_primary),
                        space::horizontal(),
                        text(status_text).size(12.0).color(if s.jellyfin_enabled {
                            palette.emerald
                        } else {
                            palette.ink_muted
                        }),
                    ]
                    .align_y(Alignment::Center),
                )
                .padding(14)
                .width(Length::Fill)
                .style(card_container(palette, RADIUS_MD, false)),
            );
        }

        scrollable(stack_col)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
    }

    // MARK: - Tab 5: 数据

    fn view_data_tab(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let backend_name = self
            .payload
            .as_ref()
            .and_then(|p| p.database.as_ref())
            .map(|d| d.backend.to_ascii_uppercase())
            .unwrap_or_else(|| "SQLITE".to_string());

        let mut backup_btn = button(
            text(if self.is_creating_backup {
                "正在备份…"
            } else {
                "立即备份"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .padding([7, 16])
        .style(coral_cta_button(palette));
        if !self.is_creating_backup {
            backup_btn = backup_btn.on_press(Message::CreateBackupNow);
        }

        let db_card = container(
            row![
                column![
                    text("当前数据库后端")
                        .size(14.0)
                        .font(font_semibold())
                        .color(palette.ink_primary),
                    text(backend_name)
                        .size(13.0)
                        .font(font_bold())
                        .color(palette.coral_bright),
                ]
                .spacing(3),
                space::horizontal(),
                backup_btn,
            ]
            .align_y(Alignment::Center),
        )
        .padding(16)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false));

        let backups = self
            .payload
            .as_ref()
            .and_then(|p| p.database.as_ref())
            .map(|d| d.backups.as_slice())
            .unwrap_or(&[]);

        let mut history_col = column![text("历史备份快照")
            .size(14.0)
            .font(font_semibold())
            .color(palette.ink_primary)]
        .spacing(10);

        if backups.is_empty() {
            history_col = history_col.push(text("暂无备份文件").size(12.0).color(palette.ink_muted));
        } else {
            for item in backups {
                let is_ok = item.manifest_error.is_empty();
                history_col = history_col.push(
                    container(
                        row![
                            column![
                                text(&item.name)
                                    .size(13.0)
                                    .font(font_medium())
                                    .color(palette.ink_primary),
                                text(format!(
                                    "{} · {}",
                                    item.formatted_size(),
                                    short_date(&item.created_at)
                                ))
                                .size(CAPTION_SIZE)
                                .color(palette.ink_secondary),
                            ]
                            .spacing(2)
                            .width(Length::Fill),
                            text(if is_ok { "完好" } else { "校验异常" })
                                .size(11.5)
                                .font(font_semibold())
                                .color(if is_ok {
                                    palette.emerald
                                } else {
                                    palette.crimson
                                }),
                        ]
                        .align_y(Alignment::Center),
                    )
                    .padding(10)
                    .width(Length::Fill)
                    .style(elevated_container(palette, RADIUS_SM)),
                );
            }
        }

        let history_card = container(history_col)
            .padding(16)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

        scrollable(
            column![db_card, history_card]
                .spacing(16)
                .padding(22)
                .width(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(scrollable_style(palette))
        .into()
    }

    fn sync_qr_cache(&mut self, pairing: Option<&IosPairingInfo>) {
        let uri = pairing
            .filter(|p| p.enabled)
            .map(|p| p.pairing_uri.as_str())
            .unwrap_or("");
        if uri != self.qr_cached_uri {
            self.qr_cached_uri = uri.to_string();
            self.qr_data = if uri.is_empty() {
                None
            } else {
                qr_code_data(uri).ok()
            };
        }
    }

    fn patch_settings_task(
        &self,
        api: &ApiClient,
        patch: Value,
        toast_msg: Option<String>,
    ) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move {
                let res = client
                    .update_settings_patch(&patch)
                    .await
                    .map(Box::new)
                    .map_err(|e| e.to_string());
                (res, toast_msg)
            },
            |(r, t)| Message::SettingsPatched(r, t),
        )
    }
}

/// Cross-overlay actions requested by `SettingsState` and fulfilled by `ManageViewsState`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SettingsExternalRequest {
    OpenRemoteFolderPicker(DirectoryKind),
    OpenAddRemoteSheet,
}

fn view_directory_section<'a>(
    palette: CinemaPalette,
    title: &'a str,
    kind: DirectoryKind,
    items: &'a [ScanDirectoryItem],
    is_local: bool,
) -> Element<'a, Message> {
    let mut col = column![row![
        text(title)
            .size(14.0)
            .font(font_semibold())
            .color(palette.ink_primary),
        space::horizontal(),
        button(
            row![
                icon(Icon::FolderPlus, 12.0, iced::Color::WHITE),
                text("添加目录…").size(12.0).font(font_semibold()),
            ]
            .spacing(5)
            .align_y(Alignment::Center),
        )
        .padding([5, 12])
        .style(coral_cta_button(palette))
        .on_press(Message::PickAddDirectory { kind, is_local }),
    ]
    .align_y(Alignment::Center)]
    .spacing(10);

    if items.is_empty() {
        col = col.push(text("尚未添加目录").size(12.0).color(palette.ink_muted));
    } else {
        for dir in items {
            let display_name = if !dir.alias.is_empty() {
                dir.alias.clone()
            } else {
                dir.path
                    .rsplit(['/', '\\'])
                    .find(|seg| !seg.is_empty())
                    .unwrap_or(&dir.path)
                    .to_string()
            };
            col = col.push(
                container(
                    row![
                        column![
                            text(display_name)
                                .size(13.0)
                                .font(font_semibold())
                                .color(palette.ink_primary),
                            text(&dir.path)
                                .size(CAPTION_SIZE)
                                .color(palette.ink_secondary)
                                .wrapping(text::Wrapping::None),
                        ]
                        .spacing(2)
                        .width(Length::Fill),
                        button(icon(Icon::Trash, 13.0, palette.ink_muted))
                            .padding(6)
                            .style(pill_button(palette, false))
                            .on_press(Message::RemoveDirectory { id: dir.id, kind }),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                )
                .padding(10)
                .width(Length::Fill)
                .style(elevated_container(palette, RADIUS_SM)),
            );
        }
    }

    container(col)
        .padding(14)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false))
        .into()
}

fn view_windows_service_card<'a>(
    palette: CinemaPalette,
    host: &SettingsHostContext<'a>,
) -> Element<'a, Message> {
    let status_color = if host.daemon_state.is_healthy() {
        palette.emerald
    } else {
        palette.coral_bright
    };

    let mut action_buttons: Vec<Element<'a, Message>> = Vec::new();
    match host.service_state {
        WindowsServiceState::NotInstalled => {
            action_buttons.push(
                button(
                    text("安装并启动 Windows 服务 (UAC)")
                        .size(12.0)
                        .font(font_semibold()),
                )
                .padding([6, 12])
                .style(coral_cta_button(palette))
                .on_press(Message::DaemonServiceTrigger(
                    DaemonServiceAction::InstallAndStart,
                ))
                .into(),
            );
        }
        WindowsServiceState::Stopped => {
            action_buttons.push(
                button(text("启动服务 (UAC)").size(12.0).font(font_semibold()))
                    .padding([6, 12])
                    .style(coral_cta_button(palette))
                    .on_press(Message::DaemonServiceTrigger(DaemonServiceAction::Start))
                    .into(),
            );
            action_buttons.push(
                button(text("卸载服务 (UAC)").size(12.0).font(font_medium()))
                    .padding([6, 12])
                    .style(danger_button(palette))
                    .on_press(Message::DaemonServiceTrigger(
                        DaemonServiceAction::Uninstall,
                    ))
                    .into(),
            );
        }
        WindowsServiceState::Running => {
            action_buttons.push(
                button(text("停止服务 (UAC)").size(12.0).font(font_medium()))
                    .padding([6, 12])
                    .style(pill_button(palette, false))
                    .on_press(Message::DaemonServiceTrigger(DaemonServiceAction::Stop))
                    .into(),
            );
            action_buttons.push(
                button(text("卸载服务 (UAC)").size(12.0).font(font_medium()))
                    .padding([6, 12])
                    .style(danger_button(palette))
                    .on_press(Message::DaemonServiceTrigger(
                        DaemonServiceAction::Uninstall,
                    ))
                    .into(),
            );
        }
        WindowsServiceState::StartPending
        | WindowsServiceState::StopPending
        | WindowsServiceState::Unknown(_) => {
            action_buttons.push(
                text(host.service_state.label().to_string())
                    .size(12.0)
                    .color(palette.ink_secondary)
                    .into(),
            );
        }
    }

    action_buttons.push(
        button(text("重启托盘引擎").size(12.0).font(font_medium()))
            .padding([6, 12])
            .style(pill_button(palette, false))
            .on_press(Message::DaemonServiceTrigger(
                DaemonServiceAction::RestartManaged,
            ))
            .into(),
    );
    action_buttons.push(
        button(text("打开日志目录").size(12.0).font(font_medium()))
            .padding([6, 12])
            .style(pill_button(palette, false))
            .on_press(Message::DaemonServiceTrigger(
                DaemonServiceAction::OpenLogsDir,
            ))
            .into(),
    );

    container(
        column![
            row![
                text("Windows 后台服务与开机自启")
                    .size(14.0)
                    .font(font_semibold())
                    .color(palette.ink_primary),
                space::horizontal(),
                text(format!("服务：{}", host.service_state.label()))
                    .size(METADATA_SIZE)
                    .color(palette.ink_secondary),
            ]
            .align_y(Alignment::Center),
            row![
                text("当前运行模式：")
                    .size(12.5)
                    .color(palette.ink_secondary),
                text(host.daemon_state.label())
                    .size(12.5)
                    .font(font_semibold())
                    .color(status_color),
            ]
            .spacing(4),
            checkbox(host.launch_at_login)
                .label("开机自动启动（托盘常驻）")
                .size(16.0)
                .text_size(13.0)
                .on_toggle(Message::ToggleLaunchAtLogin),
            row(action_buttons).spacing(8).wrap().vertical_spacing(8),
            text("安装或启停 Windows 服务将弹出 UAC 管理员确认；启用服务后即使未登录桌面也可 24/7 后台提供局域网与手机访问。")
                .size(11.5)
                .color(palette.ink_muted),
        ]
        .spacing(10),
    )
    .padding(16)
    .width(Length::Fill)
    .style(card_container(palette, RADIUS_MD, false))
    .into()
}

/// Maps local Windows `PreferredPlayer` choice to the enum accepted by Go
/// `services/settings_service.go` (`""` for embedded playback, `"system"` for external players).
pub fn backend_desktop_player_value(player: PreferredPlayer) -> &'static str {
    match player {
        PreferredPlayer::EmbeddedMpv => "",
        PreferredPlayer::PotPlayer
        | PreferredPlayer::MpvExternal
        | PreferredPlayer::Vlc
        | PreferredPlayer::Custom
        | PreferredPlayer::SystemDefault => "system",
    }
}

fn labeled_field<'a>(
    palette: CinemaPalette,
    label: &'a str,
    field: impl Into<Element<'a, Message>>,
) -> Element<'a, Message> {
    row![
        text(label)
            .size(CARD_TITLE_SIZE - 0.5)
            .color(palette.ink_secondary)
            .width(Length::Fixed(86.0)),
        field.into(),
    ]
    .spacing(12)
    .align_y(Alignment::Center)
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;
    use cineinsight_core::models::AppSettingsModel;

    #[test]
    fn ai_api_key_dirty_tracking_omits_untouched_key_from_patch() {
        let mut state = SettingsState::new();
        state.apply_payload(SettingsPayload {
            settings: AppSettingsModel {
                ai_tagging_base_url: "https://api.example.com/v1".to_string(),
                ai_tagging_api_key: "sk-****masked".to_string(),
                ai_tagging_model: "gpt-4.1-mini".to_string(),
                ai_output_language: "zh-CN".to_string(),
                content_analysis_quality_tier: "balanced".to_string(),
                content_analysis_enabled: true,
                ai_tagging_suggest_new_tags: false,
                ..Default::default()
            },
            routing: None,
            pairing: None,
            database: None,
        });

        assert!(!state.ai_api_key_dirty);
        let untouched = state.build_ai_settings_patch();
        assert!(untouched.get("ai_tagging_api_key").is_none());
        assert_eq!(
            untouched.get("ai_tagging_model").and_then(Value::as_str),
            Some("gpt-4.1-mini")
        );

        // Editing API key marks it dirty and includes trimmed value in patch
        state.ai_api_key = "  sk-live-secret-999  ".to_string();
        state.ai_api_key_dirty = true;
        let dirty_patch = state.build_ai_settings_patch();
        assert_eq!(
            dirty_patch
                .get("ai_tagging_api_key")
                .and_then(Value::as_str),
            Some("sk-live-secret-999")
        );

        // Re-applying server payload resets dirty flag
        state.apply_payload(SettingsPayload::default());
        assert!(!state.ai_api_key_dirty);
    }

    #[test]
    fn backend_desktop_player_maps_all_external_players_to_system() {
        assert_eq!(
            backend_desktop_player_value(PreferredPlayer::EmbeddedMpv),
            ""
        );
        for external in [
            PreferredPlayer::PotPlayer,
            PreferredPlayer::MpvExternal,
            PreferredPlayer::Vlc,
            PreferredPlayer::Custom,
            PreferredPlayer::SystemDefault,
        ] {
            assert_eq!(backend_desktop_player_value(external), "system");
        }
    }

    #[test]
    fn settings_view_accepts_stack_local_host_context() {
        fn render_with_local_host<'a>(
            state: &'a SettingsState,
            profile: &'a ServerProfile,
            profiles: &'a [ServerProfile],
            daemon_state: &'a DaemonState,
        ) -> Element<'a, Message> {
            let host = SettingsHostContext {
                active_profile: profile,
                all_profiles: profiles,
                preferred_player: PreferredPlayer::EmbeddedMpv,
                custom_external_player_path: "",
                launch_at_login: false,
                daemon_state,
                service_state: WindowsServiceState::NotInstalled,
                libmpv_ready: true,
                libmpv_detail: "ok",
                detected_players: &[],
            };
            state.view(CinemaPalette::DARK, &host)
        }

        let state = SettingsState::new();
        let profile = ServerProfile::local_default();
        let profiles = vec![profile.clone()];
        let daemon = DaemonState::Idle;
        let _elem = render_with_local_host(&state, &profile, &profiles, &daemon);
    }
}
