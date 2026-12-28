use cineinsight_core::config::{AppearanceMode, PreferredPlayer, ServerProfile};
use serde::{Deserialize, Serialize};

/// Top-level navigation sections matching macOS `SidebarSection` in `Core/AppState.swift`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum AppSection {
    #[default]
    Home,
    Library,
    Photos,
    Explore,
    PeopleCollections,
    DiscoverDownloads,
    InboxTasks,
}

impl AppSection {
    /// Primary 2-character tabs rendered in the STARVEIL 54px frameless top bar.
    pub const PRIMARY_TOP_TABS: [AppSection; 6] = [
        AppSection::Home,
        AppSection::Library,
        AppSection::Photos,
        AppSection::Explore,
        AppSection::PeopleCollections,
        AppSection::DiscoverDownloads,
    ];

    pub fn title(self) -> &'static str {
        match self {
            Self::Home => "首页",
            Self::Library => "片库",
            Self::Photos => "图库",
            Self::Explore => "探索",
            Self::PeopleCollections => "专题",
            Self::DiscoverDownloads => "榜单",
            Self::InboxTasks => "整理台",
        }
    }
}

/// Library smart filter pills shared across Home shelf "View All" links and LibraryView.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum VideoFilterPill {
    #[default]
    All,
    ContinueWatching,
    Unwatched,
    Favorites,
    Liked,
    Watched,
    RecentPlayed,
}

impl VideoFilterPill {
    pub fn label(self) -> &'static str {
        match self {
            Self::All => "全部",
            Self::ContinueWatching => "继续观看",
            Self::Unwatched => "未看",
            Self::Favorites => "收藏",
            Self::Liked => "喜欢",
            Self::Watched => "已看",
            Self::RecentPlayed => "最近播放",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DirectoryKind {
    Video,
    Image,
}

impl DirectoryKind {
    pub fn as_api_str(self) -> &'static str {
        match self {
            Self::Video => "video",
            Self::Image => "image",
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct PlayerLaunchRequest {
    pub video_id: u64,
    pub title: String,
    pub start_seconds: f64,
    pub duration: f64,
    pub source_version: String,
    pub force_embedded: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DaemonServiceAction {
    InstallAndStart,
    Start,
    Stop,
    Uninstall,
    RestartManaged,
    OpenLogsDir,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum OverlayKind {
    QuickSearch,
    AuthGate,
    Settings,
    MobilePairing,
    QuickTasks,
    ServerSwitcher,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ToastLevel {
    Info,
    Success,
    Error,
}

/// Frozen cross-crate command/navigation contract emitted by feature views and handled by
/// `cineinsight-app`. Keeping this contract stable allows all Wave 1 & Wave 2 crates to build
/// independently with zero cross-crate coupling.
#[derive(Debug, Clone, PartialEq)]
pub enum AppIntent {
    // Navigation & Cross-View Routing
    Navigate(AppSection),
    OpenVideoDetail(u64),
    CloseVideoDetail,
    OpenLibraryWithFilter(VideoFilterPill),
    OpenLibraryWithTag(u64),
    OpenBtSearch(String),
    OpenInboxTab(String),

    // Playback & Local File Handoff
    PlayVideo(PlayerLaunchRequest),
    ClosePlayer,
    OpenExternalPlayer {
        video_id: u64,
        start_seconds: Option<f64>,
    },
    RevealInExplorer(u64),

    // Global Overlays, Modals & Sheets
    OpenOverlay(OverlayKind),
    CloseOverlay(OverlayKind),
    ToggleOverlay(OverlayKind),
    OpenTagEditor {
        video_id: u64,
    },

    // Local Pickers & Quick Actions
    PromptAddLocalDirectory(DirectoryKind),
    TriggerQuickScan,
    StartContentAnalysis {
        video_id: u64,
        quality_tier: Option<String>,
    },

    // Appearance, Preferences & Multi-Server
    ToggleAppearance,
    SetAppearance(AppearanceMode),
    SetPreferredPlayer(PreferredPlayer),
    SetCustomExternalPlayer(String),
    SetLaunchAtLogin(bool),
    SelectServerProfile {
        profile_id: String,
        token_override: Option<String>,
    },
    AddRemoteProfile {
        profile: ServerProfile,
        token: String,
    },
    RemoveRemoteProfile(String),

    // Windows Hybrid Daemon / Service Lifecycle
    DaemonService(DaemonServiceAction),

    // Realtime Refresh & Feedback
    RefreshLibrary,
    RefreshTasks,
    RefreshBadges,
    InvalidateImageCache(Option<String>),
    ShowToast {
        text: String,
        level: ToastLevel,
    },
    CopyToClipboard {
        text: String,
        toast: Option<String>,
    },
    QuitApplication,
}
