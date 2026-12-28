//! STARVEIL Management Views & Global Overlays:
//! - `people_collections`: Master-detail People & Collections CRUD
//! - `discover_downloads`: Movie Charts, 5-category Watchlist (with AV auto-detection),
//!   Watched Movies, Prowlarr BT Search (+ selective file detail), Downloads Queue
//! - `inbox_tasks`: AI Tag Review Inbox, Background Tasks (6 quick triggers), Trash Restore
//! - `settings`: 5-tab STARVEIL Settings (片库 / 播放 / AI / 连接 w/ Windows Service card / 数据)
//! - `overlays`: Quick Spotlight Search, Mobile Pairing QR Popover, Quick Tasks/Scan Popover,
//!   Server Switcher Popover, Add Remote Server Sheet, Auth Gate Sheet, Remote Folder Picker Sheet

pub mod discover_downloads;
mod image_store;
pub mod inbox_tasks;
pub mod overlays;
pub mod people_collections;
pub mod settings;

use cineinsight_core::ApiClient;
use cineinsight_ui::{modal_overlay, AppIntent, AppSection, CinemaPalette, DirectoryKind, OverlayKind};
use iced::{Element, Subscription, Task};

pub use discover_downloads::{
    normalize_download_progress, DiscoverDownloadsState, DiscoverSubTab,
    Message as DiscoverDownloadsMessage,
};
pub use inbox_tasks::{
    InboxSubTab, InboxTasksState, Message as InboxTasksMessage, QUICK_TASK_TRIGGERS,
};
pub use overlays::{
    AddRemoteServerForm, Message as OverlaysMessage, OverlaysHostContext, OverlaysState,
    RemoteFolderPickerState, WINDOWS_DRIVES_ROOT,
};
pub use people_collections::{
    Message as PeopleCollectionsMessage, PeopleCollectionsState, PeopleCollectionsTab,
};
pub use settings::{
    Message as SettingsMessage, SettingsExternalRequest, SettingsHostContext, SettingsState,
    SettingsTab,
};

/// Unified message type for `cineinsight-views-manage`, wired directly into `cineinsight-app`.
#[derive(Debug, Clone)]
pub enum ManageMessage {
    PeopleCollections(PeopleCollectionsMessage),
    DiscoverDownloads(DiscoverDownloadsMessage),
    InboxTasks(InboxTasksMessage),
    Settings(SettingsMessage),
    Overlays(OverlaysMessage),
}

/// Aggregated state for all management screens and global overlays.
#[derive(Debug, Default)]
pub struct ManageViewsState {
    pub people_collections: PeopleCollectionsState,
    pub discover_downloads: DiscoverDownloadsState,
    pub inbox_tasks: InboxTasksState,
    pub settings: SettingsState,
    pub overlays: OverlaysState,
}

impl ManageViewsState {
    pub fn new() -> Self {
        Self {
            people_collections: PeopleCollectionsState::new(),
            discover_downloads: DiscoverDownloadsState::new(),
            inbox_tasks: InboxTasksState::new(),
            settings: SettingsState::new(),
            overlays: OverlaysState::new(),
        }
    }

    pub fn update(
        &mut self,
        api: &ApiClient,
        message: ManageMessage,
    ) -> (Task<ManageMessage>, Vec<AppIntent>) {
        match message {
            ManageMessage::PeopleCollections(msg) => {
                let (task, intents) = self.people_collections.update(api, msg);
                (task.map(ManageMessage::PeopleCollections), intents)
            }
            ManageMessage::DiscoverDownloads(msg) => {
                let (task, intents) = self.discover_downloads.update(api, msg);
                (task.map(ManageMessage::DiscoverDownloads), intents)
            }
            ManageMessage::InboxTasks(msg) => {
                let (task, intents) = self.inbox_tasks.update(api, msg);
                (task.map(ManageMessage::InboxTasks), intents)
            }
            ManageMessage::Settings(msg) => {
                let (task, intents, external) = self.settings.update(api, msg);
                let mut tasks = vec![task.map(ManageMessage::Settings)];
                if let Some(req) = external {
                    match req {
                        SettingsExternalRequest::OpenRemoteFolderPicker(kind) => {
                            let t = self.overlays.open_remote_folder_picker(api, kind);
                            tasks.push(t.map(ManageMessage::Overlays));
                        }
                        SettingsExternalRequest::OpenAddRemoteSheet => {
                            let (t, _) = self
                                .overlays
                                .update(api, OverlaysMessage::OpenAddRemoteSheet);
                            tasks.push(t.map(ManageMessage::Overlays));
                        }
                    }
                }
                (Task::batch(tasks), intents)
            }
            ManageMessage::Overlays(msg) => {
                let is_remote_dir_added = matches!(
                    msg,
                    OverlaysMessage::FsPickerDirectoryAdded(Ok(()))
                );
                let (task, intents) = self.overlays.update(api, msg);
                let mut tasks = vec![task.map(ManageMessage::Overlays)];
                if is_remote_dir_added {
                    tasks.push(
                        self.settings
                            .reload_directories_task(api)
                            .map(ManageMessage::Settings),
                    );
                }
                (Task::batch(tasks), intents)
            }
        }
    }

    pub fn subscription(&self) -> Subscription<ManageMessage> {
        self.discover_downloads
            .subscription()
            .map(ManageMessage::DiscoverDownloads)
    }

    /// Loads data for a management section when navigated to.
    pub fn load_section(&mut self, api: &ApiClient, section: AppSection) -> Task<ManageMessage> {
        match section {
            AppSection::PeopleCollections => {
                let (t, _) = self
                    .people_collections
                    .update(api, PeopleCollectionsMessage::Load);
                t.map(ManageMessage::PeopleCollections)
            }
            AppSection::DiscoverDownloads => {
                let (t, _) = self
                    .discover_downloads
                    .update(api, DiscoverDownloadsMessage::LoadActiveTab);
                t.map(ManageMessage::DiscoverDownloads)
            }
            AppSection::InboxTasks => self
                .inbox_tasks
                .reload_all_task(api)
                .map(ManageMessage::InboxTasks),
            _ => Task::none(),
        }
    }

    /// Jumps directly into DiscoverDownloads -> BT Search with a prefilled keyword.
    pub fn open_bt_search(&mut self, api: &ApiClient, query: String) -> Task<ManageMessage> {
        self.discover_downloads
            .open_bt_search(api, query)
            .map(ManageMessage::DiscoverDownloads)
    }

    /// Opens InboxTasks directly to a named sub-tab (`"ai_tags"`, `"tasks"`, `"trash"`).
    pub fn open_inbox_tab(&mut self, api: &ApiClient, tab_name: &str) -> Task<ManageMessage> {
        self.inbox_tasks
            .open_tab_by_name(api, tab_name)
            .map(ManageMessage::InboxTasks)
    }

    /// Prepares an overlay or Settings modal when opened from the top bar, tray, or shortcut.
    pub fn open_overlay(&mut self, api: &ApiClient, kind: OverlayKind) -> Task<ManageMessage> {
        match kind {
            OverlayKind::Settings => self
                .settings
                .load_all_task(api)
                .map(ManageMessage::Settings),
            other => self
                .overlays
                .prepare_overlay(api, other)
                .map(ManageMessage::Overlays),
        }
    }

    /// Opens the remote server directory browser sheet directly.
    pub fn open_remote_folder_picker(
        &mut self,
        api: &ApiClient,
        kind: DirectoryKind,
    ) -> Task<ManageMessage> {
        self.overlays
            .open_remote_folder_picker(api, kind)
            .map(ManageMessage::Overlays)
    }

    /// Refreshes whichever management view is currently active on SSE `media_state` events.
    pub fn refresh_on_media_state(
        &mut self,
        api: &ApiClient,
        active_section: AppSection,
    ) -> Task<ManageMessage> {
        match active_section {
            AppSection::PeopleCollections => {
                let (t, _) = self
                    .people_collections
                    .update(api, PeopleCollectionsMessage::Load);
                t.map(ManageMessage::PeopleCollections)
            }
            AppSection::InboxTasks => self
                .inbox_tasks
                .reload_all_task(api)
                .map(ManageMessage::InboxTasks),
            _ => Task::none(),
        }
    }

    /// Refreshes background tasks when an SSE `tasks` event arrives.
    pub fn refresh_on_tasks_event(&mut self, api: &ApiClient) -> Task<ManageMessage> {
        let (t, _) = self
            .inbox_tasks
            .update(api, InboxTasksMessage::ReloadTasks);
        t.map(ManageMessage::InboxTasks)
    }

    /// Clears all cached server data & thumbnails when switching active server profiles.
    pub fn clear_for_profile_switch(&mut self) {
        self.people_collections.clear_for_profile_switch();
        self.discover_downloads.clear_for_profile_switch();
        self.inbox_tasks.clear_for_profile_switch();
        self.settings.clear_for_profile_switch();
        self.overlays.clear_for_profile_switch();
    }

    // MARK: - View Composition Helpers

    pub fn view_people_collections(
        &self,
        palette: CinemaPalette,
        is_local: bool,
    ) -> Element<'_, ManageMessage> {
        self.people_collections
            .view(palette, is_local)
            .map(ManageMessage::PeopleCollections)
    }

    pub fn view_discover_downloads(&self, palette: CinemaPalette) -> Element<'_, ManageMessage> {
        self.discover_downloads
            .view(palette)
            .map(ManageMessage::DiscoverDownloads)
    }

    pub fn view_inbox_tasks(&self, palette: CinemaPalette) -> Element<'_, ManageMessage> {
        self.inbox_tasks
            .view(palette)
            .map(ManageMessage::InboxTasks)
    }

    pub fn view_settings<'a>(
        &'a self,
        palette: CinemaPalette,
        host: &SettingsHostContext<'a>,
    ) -> Element<'a, ManageMessage> {
        self.settings.view(palette, host).map(ManageMessage::Settings)
    }

    /// Wraps `base` with Settings (when `active_overlay == Some(OverlayKind::Settings)`) AND
    /// any active top-bar popover, Spotlight Search, Auth Gate, Add Remote Server, or Remote Folder Picker.
    pub fn wrap_with_global_overlays<'a>(
        &'a self,
        palette: CinemaPalette,
        overlays_host: &OverlaysHostContext<'a>,
        settings_host: &SettingsHostContext<'a>,
        active_overlay: Option<OverlayKind>,
        base: Element<'a, ManageMessage>,
    ) -> Element<'a, ManageMessage> {
        let mut layered = base;

        if active_overlay == Some(OverlayKind::Settings) {
            layered = modal_overlay(
                layered,
                self.view_settings(palette, settings_host),
                ManageMessage::Settings(SettingsMessage::CloseModal),
            );
        }

        // Layer remaining popovers/modals above base & Settings (so AddRemoteServerSheet and
        // RemoteFolderPickerSheet open cleanly on top of Settings!)
        if let Some(kind) = active_overlay.filter(|&k| k != OverlayKind::Settings) {
            layered = match kind {
                OverlayKind::QuickSearch => modal_overlay(
                    layered,
                    self.overlays
                        .view_spotlight_sheet(palette)
                        .map(ManageMessage::Overlays),
                    ManageMessage::Overlays(OverlaysMessage::SpotlightClose),
                ),
                OverlayKind::AuthGate => modal_overlay(
                    layered,
                    self.overlays
                        .view_auth_gate_sheet(palette, overlays_host)
                        .map(ManageMessage::Overlays),
                    ManageMessage::Overlays(OverlaysMessage::AuthCancel),
                ),
                OverlayKind::MobilePairing => cineinsight_ui::popover_overlay(
                    palette,
                    layered,
                    self.overlays
                        .view_mobile_pairing_popover(palette)
                        .map(ManageMessage::Overlays),
                    cineinsight_ui::PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 170.0,
                    },
                    ManageMessage::Overlays(OverlaysMessage::DismissOverlay(
                        OverlayKind::MobilePairing,
                    )),
                ),
                OverlayKind::QuickTasks => cineinsight_ui::popover_overlay(
                    palette,
                    layered,
                    self.overlays
                        .view_quick_tasks_popover(palette, overlays_host)
                        .map(ManageMessage::Overlays),
                    cineinsight_ui::PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 92.0,
                    },
                    ManageMessage::Overlays(OverlaysMessage::DismissOverlay(
                        OverlayKind::QuickTasks,
                    )),
                ),
                OverlayKind::ServerSwitcher => cineinsight_ui::popover_overlay(
                    palette,
                    layered,
                    self.overlays
                        .view_server_switcher_popover(palette, overlays_host)
                        .map(ManageMessage::Overlays),
                    cineinsight_ui::PopoverAnchor::TopRight {
                        top: 58.0,
                        right: 20.0,
                    },
                    ManageMessage::Overlays(OverlaysMessage::DismissOverlay(
                        OverlayKind::ServerSwitcher,
                    )),
                ),
                OverlayKind::Settings => layered,
            };
        }

        if self.overlays.show_add_remote_sheet {
            layered = modal_overlay(
                layered,
                self.overlays
                    .view_add_remote_sheet(palette)
                    .map(ManageMessage::Overlays),
                ManageMessage::Overlays(OverlaysMessage::CloseAddRemoteSheet),
            );
        }

        if self.overlays.fs_picker.is_open() {
            layered = modal_overlay(
                layered,
                self.overlays
                    .view_remote_folder_picker_sheet(palette)
                    .map(ManageMessage::Overlays),
                ManageMessage::Overlays(OverlaysMessage::FsPickerClose),
            );
        }

        layered
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use cineinsight_core::config::{PreferredPlayer, ServerProfile};
    use cineinsight_win_sys::{DaemonState, WindowsServiceState};
    use iced::widget::text;

    #[test]
    fn wrap_with_global_overlays_accepts_stack_local_host_contexts() {
        fn render_root<'a>(
            views: &'a ManageViewsState,
            profile: &'a ServerProfile,
            profiles: &'a [ServerProfile],
            daemon: &'a DaemonState,
        ) -> Element<'a, ManageMessage> {
            let overlays_host = OverlaysHostContext {
                active_profile: profile,
                all_profiles: profiles,
                active_task_count: 0,
                pin_required: false,
                token_required: false,
            };
            let settings_host = SettingsHostContext {
                active_profile: profile,
                all_profiles: profiles,
                preferred_player: PreferredPlayer::EmbeddedMpv,
                custom_external_player_path: "",
                launch_at_login: false,
                daemon_state: daemon,
                service_state: WindowsServiceState::NotInstalled,
                libmpv_ready: true,
                libmpv_detail: "",
                detected_players: &[],
            };
            views.wrap_with_global_overlays(
                CinemaPalette::DARK,
                &overlays_host,
                &settings_host,
                Some(OverlayKind::Settings),
                text("base").into(),
            )
        }

        let views = ManageViewsState::new();
        let profile = ServerProfile::local_default();
        let profiles = vec![profile.clone()];
        let daemon = DaemonState::Idle;
        let _elem = render_root(&views, &profile, &profiles, &daemon);
    }
}
