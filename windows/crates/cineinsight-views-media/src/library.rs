use std::collections::HashSet;
use std::fmt;
use std::time::Duration;

use cineinsight_core::models::{
    ImageCard, ImageQueryRequest, ImageQueryResponse, MediaTag, PatchImageRequest,
    PatchVideoRequest, VideoCard, VideoQueryRequest, VideoQueryResponse,
};
use cineinsight_core::{ApiClient, ApiError};
use cineinsight_ui::components::{
    empty_state, modal_overlay, photo_card, trash_confirm_dialog, video_poster_card,
    video_tag_editor_sheet, EmptyStateAction, EmptyStateProps, PhotoCardCallbacks, PhotoCardProps,
    TrashDialogProps, VideoCardCallbacks, VideoTagEditorCallbacks, VideoTagEditorProps,
};
use cineinsight_ui::icons::{icon, Icon};
use cineinsight_ui::intent::{
    AppIntent, DirectoryKind, PlayerLaunchRequest, ToastLevel, VideoFilterPill,
};
use cineinsight_ui::theme::{
    canvas_container, capsule_text_input_style, font_medium, font_semibold, hairline_rule,
    pill_button, scrollable_style, with_alpha, CinemaPalette, METADATA_SIZE, RADIUS_PILL,
    RADIUS_SM,
};
use iced::border::Border;
use iced::keyboard;
use iced::overlay::menu;
use iced::widget::{
    button, column, container, image, pick_list, row, rule, scrollable, space, text, text_input,
};
use iced::{Alignment, Background, Color, Element, Length, Padding, Task};
use serde_json::Value;

use crate::image_store::{
    error_to_intents, media_tag_to_chip_props, video_card_to_props, ImageStore,
};
use crate::photo_viewer::{PhotoViewerMessage, PhotoViewerState};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum LibraryMediaTab {
    #[default]
    Videos,
    Photos,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum VideoSortOption {
    #[default]
    AddedDesc,
    RecentPlayed,
    RatingDesc,
    DurationDesc,
    NameAsc,
}

impl VideoSortOption {
    pub const ALL: &'static [VideoSortOption] = &[
        VideoSortOption::AddedDesc,
        VideoSortOption::RecentPlayed,
        VideoSortOption::RatingDesc,
        VideoSortOption::DurationDesc,
        VideoSortOption::NameAsc,
    ];

    pub fn api_value(self) -> &'static str {
        match self {
            Self::AddedDesc => "added_desc",
            Self::RecentPlayed => "recent_played",
            Self::RatingDesc => "rating_desc",
            Self::DurationDesc => "duration_desc",
            Self::NameAsc => "name_asc",
        }
    }

    pub fn photo_sort_mode(self) -> &'static str {
        match self {
            Self::AddedDesc | Self::RecentPlayed => "added_desc",
            Self::RatingDesc => "rating_desc",
            Self::DurationDesc => "size_desc",
            Self::NameAsc => "name_asc",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::AddedDesc => "最新入库",
            Self::RecentPlayed => "最近播放",
            Self::RatingDesc => "评分最高",
            Self::DurationDesc => "时长最长",
            Self::NameAsc => "片名 A-Z",
        }
    }
}

impl fmt::Display for VideoSortOption {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.label())
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TagPickerOption {
    pub id: Option<u64>,
    pub label: String,
}

impl fmt::Display for TagPickerOption {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.label)
    }
}

/// Primary 5 Video filter pills matching `LibraryView.swift`.
pub const PRIMARY_VIDEO_FILTERS: [VideoFilterPill; 5] = [
    VideoFilterPill::All,
    VideoFilterPill::Unwatched,
    VideoFilterPill::ContinueWatching,
    VideoFilterPill::Watched,
    VideoFilterPill::Favorites,
];

pub fn smart_view_for_pill(pill: VideoFilterPill) -> Option<&'static str> {
    match pill {
        VideoFilterPill::All => None,
        VideoFilterPill::Unwatched => Some("unwatched"),
        VideoFilterPill::ContinueWatching => Some("continue_watching"),
        VideoFilterPill::Watched => Some("watched"),
        VideoFilterPill::Favorites => Some("favorites"),
        VideoFilterPill::Liked => Some("liked"),
        VideoFilterPill::RecentPlayed => Some("recently_played"),
    }
}

#[derive(Debug, Clone)]
pub enum LibraryMessage {
    Reload { silent: bool },
    SetVideoFilter(VideoFilterPill),
    SetPhotoFavoritesOnly(bool),
    SelectTag(Option<u64>),
    SelectTagOption(TagPickerOption),
    SelectSort(VideoSortOption),
    SearchChanged(String),
    ClearSearch,
    SearchDebounceElapsed(u64),
    TagsLoaded(Result<Vec<MediaTag>, ApiError>),
    VideosLoaded {
        append: bool,
        result: Result<VideoQueryResponse, ApiError>,
    },
    ImagesLoaded {
        append: bool,
        result: Result<ImageQueryResponse, ApiError>,
    },
    LoadMore,
    GridScrolled(scrollable::Viewport),
    CardHover(Option<u64>),
    CardToggleMenu(u64),
    PlayVideo { id: u64, force_embedded: bool },
    OpenVideoDetail(u64),
    OpenExternal(u64),
    RevealInExplorer(u64),
    AnalyzeVideo(u64),
    ToggleVideoFavorite { id: u64, next: bool },
    VideoFavoriteFinished(Result<(u64, bool), ApiError>),
    OpenTagEditor(u64),
    TagEditorNewNameChanged(String),
    TagEditorFilterChanged(String),
    TagEditorCreateAndAttach,
    TagEditorToggle { tag_id: u64, currently_assigned: bool },
    TagEditorMutated(Result<(u64, Vec<MediaTag>, Option<MediaTag>), ApiError>),
    CloseTagEditor,
    RequestTrashVideo(u64),
    OpenPhotoViewer(usize),
    PhotoViewer(PhotoViewerMessage),
    TogglePhotoFavorite { id: u64, next: bool },
    PhotoFavoriteFinished(Result<(u64, bool), ApiError>),
    RotatePhoto90(u64),
    PhotoRotateFinished(Result<u64, ApiError>),
    RequestTrashPhoto(u64),
    DismissTrash,
    ConfirmTrash { delete_file: bool },
    TrashVideoFinished(Result<(u64, bool), ApiError>),
    TrashPhotoFinished(Result<(u64, bool), ApiError>),
    PromptAddDirectory,
    ImageLoaded(String, Option<image::Handle>),
}

#[derive(Debug, Clone)]
enum TrashCandidate {
    Video(VideoCard),
    Photo(ImageCard),
}

impl TrashCandidate {
    fn title(&self) -> String {
        match self {
            Self::Video(v) => v.effective_title(),
            Self::Photo(p) => p.name.clone(),
        }
    }
}

pub struct LibraryState {
    pub media_tab: LibraryMediaTab,
    pub video_filter: VideoFilterPill,
    pub photo_favorites_only: bool,
    pub selected_tag_id: Option<u64>,
    pub sort_option: VideoSortOption,
    pub search_text: String,
    search_seq: u64,

    pub all_tags: Vec<MediaTag>,
    pub videos: Vec<VideoCard>,
    pub video_total: i64,
    pub video_cursor: Option<Value>,
    pub video_has_more: bool,

    pub images: Vec<ImageCard>,
    pub image_cursor: Option<Value>,
    pub image_has_more: bool,

    pub is_loading: bool,
    pub is_loading_more: bool,
    pub error_message: Option<String>,

    hovered_id: Option<u64>,
    open_menu_id: Option<u64>,
    tag_editor: Option<VideoTagEditorProps>,
    trash_candidate: Option<TrashCandidate>,
    trash_busy: bool,

    pub photo_viewer: Option<PhotoViewerState>,
    image_store: ImageStore,
}

impl LibraryState {
    pub fn new(media_tab: LibraryMediaTab) -> Self {
        Self {
            media_tab,
            video_filter: VideoFilterPill::All,
            photo_favorites_only: false,
            selected_tag_id: None,
            sort_option: VideoSortOption::AddedDesc,
            search_text: String::new(),
            search_seq: 0,
            all_tags: Vec::new(),
            videos: Vec::new(),
            video_total: 0,
            video_cursor: None,
            video_has_more: false,
            images: Vec::new(),
            image_cursor: None,
            image_has_more: false,
            is_loading: false,
            is_loading_more: false,
            error_message: None,
            hovered_id: None,
            open_menu_id: None,
            tag_editor: None,
            trash_candidate: None,
            trash_busy: false,
            photo_viewer: None,
            image_store: ImageStore::new(),
        }
    }

    pub fn load_initial(&mut self, api: &ApiClient) -> Task<LibraryMessage> {
        let tags_api = api.clone();
        let tags_task = Task::perform(
            async move { tags_api.fetch_tags().await },
            LibraryMessage::TagsLoaded,
        );
        Task::batch([tags_task, self.reload(api, false)])
    }

    pub fn apply_filter_and_reload(
        &mut self,
        filter: VideoFilterPill,
        api: &ApiClient,
    ) -> Task<LibraryMessage> {
        self.media_tab = LibraryMediaTab::Videos;
        self.video_filter = filter;
        self.reload(api, false)
    }

    pub fn apply_tag_and_reload(&mut self, tag_id: u64, api: &ApiClient) -> Task<LibraryMessage> {
        self.media_tab = LibraryMediaTab::Videos;
        self.selected_tag_id = Some(tag_id);
        self.reload(api, false)
    }

    pub fn refresh_on_media_state(&mut self, api: &ApiClient) -> Task<LibraryMessage> {
        self.reload(api, true)
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.all_tags.clear();
        self.videos.clear();
        self.video_total = 0;
        self.video_cursor = None;
        self.video_has_more = false;
        self.images.clear();
        self.image_cursor = None;
        self.image_has_more = false;
        self.error_message = None;
        self.hovered_id = None;
        self.open_menu_id = None;
        self.tag_editor = None;
        self.trash_candidate = None;
        self.photo_viewer = None;
        self.image_store.clear();
    }

    /// Forwards keyboard events (`Left`/`Right`/`Esc`) when the photo lightbox is open.
    pub fn handle_keyboard_event(&self, event: &keyboard::Event) -> Option<LibraryMessage> {
        self.photo_viewer
            .as_ref()?
            .handle_keyboard_event(event)
            .map(LibraryMessage::PhotoViewer)
    }

    pub fn build_video_query_request(&self, cursor: Option<Value>) -> VideoQueryRequest {
        let kw = self.search_text.trim();
        VideoQueryRequest {
            keyword: (!kw.is_empty()).then(|| kw.to_string()),
            smart_view: smart_view_for_pill(self.video_filter).map(str::to_string),
            tag_ids: self.selected_tag_id.map(|id| vec![id]),
            sort_mode: Some(self.sort_option.api_value().to_string()),
            cursor,
            limit: Some(60),
            ..Default::default()
        }
    }

    pub fn build_image_query_request(&self, cursor: Option<Value>) -> ImageQueryRequest {
        let kw = self.search_text.trim();
        ImageQueryRequest {
            keyword: (!kw.is_empty()).then(|| kw.to_string()),
            favorite_only: self.photo_favorites_only.then_some(true),
            tag_ids: self.selected_tag_id.map(|id| vec![id]),
            sort_mode: Some(self.sort_option.photo_sort_mode().to_string()),
            cursor,
            limit: Some(80),
            ..Default::default()
        }
    }

    pub fn reload(&mut self, api: &ApiClient, silent: bool) -> Task<LibraryMessage> {
        if !silent {
            self.is_loading = true;
        }
        self.error_message = None;
        let api = api.clone();
        match self.media_tab {
            LibraryMediaTab::Videos => {
                let req = self.build_video_query_request(None);
                Task::perform(
                    async move { api.query_videos(&req).await },
                    |result| LibraryMessage::VideosLoaded {
                        append: false,
                        result,
                    },
                )
            }
            LibraryMediaTab::Photos => {
                let req = self.build_image_query_request(None);
                Task::perform(
                    async move { api.query_images(&req).await },
                    |result| LibraryMessage::ImagesLoaded {
                        append: false,
                        result,
                    },
                )
            }
        }
    }

    fn load_more(&mut self, api: &ApiClient) -> Task<LibraryMessage> {
        if self.is_loading_more {
            return Task::none();
        }
        match self.media_tab {
            LibraryMediaTab::Videos => {
                let Some(cursor) = self.video_cursor.clone() else {
                    return Task::none();
                };
                if !self.video_has_more {
                    return Task::none();
                }
                self.is_loading_more = true;
                let req = self.build_video_query_request(Some(cursor));
                let api = api.clone();
                Task::perform(
                    async move { api.query_videos(&req).await },
                    |result| LibraryMessage::VideosLoaded {
                        append: true,
                        result,
                    },
                )
            }
            LibraryMediaTab::Photos => {
                let Some(cursor) = self.image_cursor.clone() else {
                    return Task::none();
                };
                if !self.image_has_more {
                    return Task::none();
                }
                self.is_loading_more = true;
                let req = self.build_image_query_request(Some(cursor));
                let api = api.clone();
                Task::perform(
                    async move { api.query_images(&req).await },
                    |result| LibraryMessage::ImagesLoaded {
                        append: true,
                        result,
                    },
                )
            }
        }
    }

    fn selected_tag_name(&self) -> Option<&str> {
        let id = self.selected_tag_id?;
        self.all_tags
            .iter()
            .find(|t| t.id == id)
            .map(|t| t.name.as_str())
    }

    pub fn update(
        &mut self,
        msg: LibraryMessage,
        api: &ApiClient,
    ) -> (Task<LibraryMessage>, Vec<AppIntent>) {
        match msg {
            LibraryMessage::Reload { silent } => (self.reload(api, silent), Vec::new()),
            LibraryMessage::SetVideoFilter(pill) => {
                self.video_filter = pill;
                (self.reload(api, false), Vec::new())
            }
            LibraryMessage::SetPhotoFavoritesOnly(fav_only) => {
                self.photo_favorites_only = fav_only;
                (self.reload(api, false), Vec::new())
            }
            LibraryMessage::SelectTag(tag_id) => {
                self.selected_tag_id = tag_id;
                (self.reload(api, false), Vec::new())
            }
            LibraryMessage::SelectTagOption(opt) => {
                self.selected_tag_id = opt.id;
                (self.reload(api, false), Vec::new())
            }
            LibraryMessage::SelectSort(sort) => {
                self.sort_option = sort;
                (self.reload(api, false), Vec::new())
            }
            LibraryMessage::SearchChanged(text) => {
                self.search_text = text;
                self.search_seq = self.search_seq.wrapping_add(1);
                let seq = self.search_seq;
                let task = Task::perform(
                    async move {
                        tokio::time::sleep(Duration::from_millis(260)).await;
                        seq
                    },
                    LibraryMessage::SearchDebounceElapsed,
                );
                (task, Vec::new())
            }
            LibraryMessage::ClearSearch => {
                self.search_text.clear();
                self.search_seq = self.search_seq.wrapping_add(1);
                (self.reload(api, false), Vec::new())
            }
            LibraryMessage::SearchDebounceElapsed(seq) => {
                if seq == self.search_seq {
                    (self.reload(api, false), Vec::new())
                } else {
                    (Task::none(), Vec::new())
                }
            }
            LibraryMessage::TagsLoaded(res) => {
                if let Ok(tags) = res {
                    if let Some(ed) = self.tag_editor.as_mut() {
                        ed.all_tags = tags
                            .iter()
                            .map(|t| media_tag_to_chip_props(t, false))
                            .collect();
                    }
                    self.all_tags = tags;
                }
                (Task::none(), Vec::new())
            }
            LibraryMessage::VideosLoaded { append, result } => {
                if append {
                    self.is_loading_more = false;
                } else {
                    self.is_loading = false;
                }
                match result {
                    Ok(res) => {
                        let new_paths: Vec<String> = res
                            .videos
                            .iter()
                            .map(|v| v.landscape_thumb_path())
                            .collect();
                        if append {
                            let existing: HashSet<u64> =
                                self.videos.iter().map(|v| v.id).collect();
                            self.videos.extend(
                                res.videos.into_iter().filter(|v| !existing.contains(&v.id)),
                            );
                        } else {
                            self.videos = res.videos;
                            self.video_total = res.total;
                        }
                        self.video_cursor = res.next_cursor;
                        self.video_has_more = res.has_more;
                        let img_task = self.image_store.request_many(
                            api,
                            new_paths,
                            LibraryMessage::ImageLoaded,
                        );
                        (img_task, Vec::new())
                    }
                    Err(err) => {
                        self.error_message = Some(err.to_string());
                        (Task::none(), error_to_intents(&err))
                    }
                }
            }
            LibraryMessage::ImagesLoaded { append, result } => {
                if append {
                    self.is_loading_more = false;
                } else {
                    self.is_loading = false;
                }
                match result {
                    Ok(res) => {
                        let new_paths: Vec<String> =
                            res.images.iter().map(|i| i.thumb_path()).collect();
                        if append {
                            let existing: HashSet<u64> =
                                self.images.iter().map(|i| i.id).collect();
                            self.images.extend(
                                res.images.into_iter().filter(|i| !existing.contains(&i.id)),
                            );
                        } else {
                            self.images = res.images;
                        }
                        self.image_cursor = res.next_cursor;
                        self.image_has_more = res.has_more;
                        let img_task = self.image_store.request_many(
                            api,
                            new_paths,
                            LibraryMessage::ImageLoaded,
                        );
                        (img_task, Vec::new())
                    }
                    Err(err) => {
                        self.error_message = Some(err.to_string());
                        (Task::none(), error_to_intents(&err))
                    }
                }
            }
            LibraryMessage::LoadMore => (self.load_more(api), Vec::new()),
            LibraryMessage::GridScrolled(viewport) => {
                if viewport.relative_offset().y > 0.88 {
                    (self.load_more(api), Vec::new())
                } else {
                    (Task::none(), Vec::new())
                }
            }
            LibraryMessage::CardHover(id) => {
                self.hovered_id = id;
                (Task::none(), Vec::new())
            }
            LibraryMessage::CardToggleMenu(id) => {
                self.open_menu_id = if self.open_menu_id == Some(id) {
                    None
                } else {
                    Some(id)
                };
                (Task::none(), Vec::new())
            }
            LibraryMessage::PlayVideo { id, force_embedded } => {
                self.open_menu_id = None;
                let Some(v) = self.videos.iter().find(|v| v.id == id) else {
                    return (Task::none(), Vec::new());
                };
                let start = if v.is_resumable() {
                    v.watch_position
                } else {
                    0.0
                };
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: v.id,
                        title: v.effective_title(),
                        start_seconds: start,
                        duration: v.duration,
                        source_version: String::new(),
                        force_embedded,
                    })],
                )
            }
            LibraryMessage::OpenVideoDetail(id) => {
                self.open_menu_id = None;
                (Task::none(), vec![AppIntent::OpenVideoDetail(id)])
            }
            LibraryMessage::OpenExternal(id) => {
                self.open_menu_id = None;
                let start = self
                    .videos
                    .iter()
                    .find(|v| v.id == id && v.is_resumable())
                    .map(|v| v.watch_position);
                (
                    Task::none(),
                    vec![AppIntent::OpenExternalPlayer {
                        video_id: id,
                        start_seconds: start,
                    }],
                )
            }
            LibraryMessage::RevealInExplorer(id) => {
                self.open_menu_id = None;
                (Task::none(), vec![AppIntent::RevealInExplorer(id)])
            }
            LibraryMessage::AnalyzeVideo(id) => {
                self.open_menu_id = None;
                (
                    Task::none(),
                    vec![AppIntent::StartContentAnalysis {
                        video_id: id,
                        quality_tier: None,
                    }],
                )
            }
            LibraryMessage::ToggleVideoFavorite { id, next } => {
                self.open_menu_id = None;
                if let Some(v) = self.videos.iter_mut().find(|v| v.id == id) {
                    v.favorite = next;
                }
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let patch = PatchVideoRequest {
                            favorite: Some(next),
                            ..Default::default()
                        };
                        api.patch_video(id, &patch).await.map(|()| (id, next))
                    },
                    LibraryMessage::VideoFavoriteFinished,
                );
                (task, Vec::new())
            }
            LibraryMessage::VideoFavoriteFinished(res) => match res {
                Ok((_, next)) => (
                    self.reload(api, true),
                    vec![
                        AppIntent::ShowToast {
                            text: if next {
                                "已加入收藏".to_string()
                            } else {
                                "已取消收藏".to_string()
                            },
                            level: ToastLevel::Success,
                        },
                        AppIntent::RefreshLibrary,
                    ],
                ),
                Err(err) => (self.reload(api, true), error_to_intents(&err)),
            },
            LibraryMessage::OpenTagEditor(id) => {
                self.open_menu_id = None;
                let Some(video) = self.videos.iter().find(|v| v.id == id) else {
                    return (Task::none(), Vec::new());
                };
                self.tag_editor = Some(VideoTagEditorProps {
                    video_id: video.id,
                    video_title: video.effective_title(),
                    all_tags: self
                        .all_tags
                        .iter()
                        .map(|t| media_tag_to_chip_props(t, false))
                        .collect(),
                    assigned_tag_ids: video.tags.iter().map(|t| t.id).collect(),
                    new_tag_name: String::new(),
                    filter_text: String::new(),
                    is_busy: false,
                });
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.fetch_tags().await },
                        LibraryMessage::TagsLoaded,
                    ),
                    Vec::new(),
                )
            }
            LibraryMessage::TagEditorNewNameChanged(val) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.new_tag_name = val;
                }
                (Task::none(), Vec::new())
            }
            LibraryMessage::TagEditorFilterChanged(val) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.filter_text = val;
                }
                (Task::none(), Vec::new())
            }
            LibraryMessage::TagEditorCreateAndAttach => {
                let Some(ed) = self.tag_editor.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let name = ed.new_tag_name.trim().to_string();
                if name.is_empty() || ed.is_busy {
                    return (Task::none(), Vec::new());
                }
                ed.is_busy = true;
                let video_id = ed.video_id;
                let mut assigned = self
                    .videos
                    .iter()
                    .find(|v| v.id == video_id)
                    .map(|v| v.tags.clone())
                    .unwrap_or_default();
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let created = api.create_tag(&name, "#F43F5E", "").await?;
                        api.add_video_tag(video_id, created.id).await?;
                        if !assigned.iter().any(|t| t.id == created.id) {
                            assigned.push(created.clone());
                        }
                        Ok((video_id, assigned, Some(created)))
                    },
                    LibraryMessage::TagEditorMutated,
                );
                (task, Vec::new())
            }
            LibraryMessage::TagEditorToggle {
                tag_id,
                currently_assigned,
            } => {
                let Some(ed) = self.tag_editor.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                if ed.is_busy {
                    return (Task::none(), Vec::new());
                }
                ed.is_busy = true;
                let video_id = ed.video_id;
                let mut assigned = self
                    .videos
                    .iter()
                    .find(|v| v.id == video_id)
                    .map(|v| v.tags.clone())
                    .unwrap_or_default();
                let maybe_tag = self.all_tags.iter().find(|t| t.id == tag_id).cloned();
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        if currently_assigned {
                            api.remove_video_tag(video_id, tag_id).await?;
                            assigned.retain(|t| t.id != tag_id);
                        } else {
                            api.add_video_tag(video_id, tag_id).await?;
                            if let Some(tag) = maybe_tag {
                                if !assigned.iter().any(|t| t.id == tag.id) {
                                    assigned.push(tag);
                                }
                            }
                        }
                        Ok((video_id, assigned, None))
                    },
                    LibraryMessage::TagEditorMutated,
                );
                (task, Vec::new())
            }
            LibraryMessage::TagEditorMutated(res) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.is_busy = false;
                }
                match res {
                    Ok((video_id, assigned, created)) => {
                        if let Some(tag) = created {
                            if !self.all_tags.iter().any(|t| t.id == tag.id) {
                                self.all_tags.insert(0, tag.clone());
                            }
                            if let Some(ed) = self.tag_editor.as_mut() {
                                ed.new_tag_name.clear();
                                if !ed.all_tags.iter().any(|t| t.id == tag.id) {
                                    ed.all_tags.insert(0, media_tag_to_chip_props(&tag, false));
                                }
                            }
                        }
                        if let Some(ed) = self.tag_editor.as_mut() {
                            ed.assigned_tag_ids = assigned.iter().map(|t| t.id).collect();
                        }
                        if let Some(video) = self.videos.iter_mut().find(|v| v.id == video_id) {
                            video.tags = assigned;
                        }
                        (Task::none(), vec![AppIntent::RefreshLibrary])
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            LibraryMessage::CloseTagEditor => {
                self.tag_editor = None;
                (Task::none(), Vec::new())
            }
            LibraryMessage::RequestTrashVideo(id) => {
                self.open_menu_id = None;
                self.trash_candidate = self
                    .videos
                    .iter()
                    .find(|v| v.id == id)
                    .cloned()
                    .map(TrashCandidate::Video);
                (Task::none(), Vec::new())
            }
            LibraryMessage::OpenPhotoViewer(index) => {
                self.open_menu_id = None;
                if self.images.is_empty() {
                    return (Task::none(), Vec::new());
                }
                let (viewer, task) = PhotoViewerState::open(self.images.clone(), index, api);
                self.photo_viewer = Some(viewer);
                (task.map(LibraryMessage::PhotoViewer), Vec::new())
            }
            LibraryMessage::PhotoViewer(pv_msg) => {
                let Some(viewer) = self.photo_viewer.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let out = viewer.update(pv_msg, api);
                if out.closed {
                    self.photo_viewer = None;
                }
                let mut tasks = vec![out.task.map(LibraryMessage::PhotoViewer)];
                if out.mutated {
                    self.image_store.clear();
                    tasks.push(self.reload(api, true));
                }
                (Task::batch(tasks), out.intents)
            }
            LibraryMessage::TogglePhotoFavorite { id, next } => {
                self.open_menu_id = None;
                if let Some(img) = self.images.iter_mut().find(|i| i.id == id) {
                    img.favorite = next;
                }
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let patch = PatchImageRequest {
                            favorite: Some(next),
                            ..Default::default()
                        };
                        api.patch_image(id, &patch).await.map(|()| (id, next))
                    },
                    LibraryMessage::PhotoFavoriteFinished,
                );
                (task, Vec::new())
            }
            LibraryMessage::PhotoFavoriteFinished(res) => match res {
                Ok(_) => (self.reload(api, true), Vec::new()),
                Err(err) => (self.reload(api, true), error_to_intents(&err)),
            },
            LibraryMessage::RotatePhoto90(id) => {
                self.open_menu_id = None;
                let api = api.clone();
                let task = Task::perform(
                    async move { api.rotate_image(id, 90).await.map(|_| id) },
                    LibraryMessage::PhotoRotateFinished,
                );
                (task, Vec::new())
            }
            LibraryMessage::PhotoRotateFinished(res) => match res {
                Ok(id) => {
                    let needle = format!("/image/{id}");
                    self.image_store.evict_matching(&needle);
                    api.image_cache().evict_matching(&needle);
                    (
                        self.reload(api, true),
                        vec![
                            AppIntent::InvalidateImageCache(Some(needle)),
                            AppIntent::ShowToast {
                                text: "已顺时针旋转 90°".to_string(),
                                level: ToastLevel::Success,
                            },
                        ],
                    )
                }
                Err(err) => (Task::none(), error_to_intents(&err)),
            },
            LibraryMessage::RequestTrashPhoto(id) => {
                self.open_menu_id = None;
                self.trash_candidate = self
                    .images
                    .iter()
                    .find(|i| i.id == id)
                    .cloned()
                    .map(TrashCandidate::Photo);
                (Task::none(), Vec::new())
            }
            LibraryMessage::DismissTrash => {
                self.trash_candidate = None;
                (Task::none(), Vec::new())
            }
            LibraryMessage::ConfirmTrash { delete_file } => {
                let Some(candidate) = self.trash_candidate.clone() else {
                    return (Task::none(), Vec::new());
                };
                self.trash_busy = true;
                let api = api.clone();
                match candidate {
                    TrashCandidate::Video(v) => {
                        let id = v.id;
                        (
                            Task::perform(
                                async move {
                                    api.trash_video(id, delete_file, "")
                                        .await
                                        .map(|()| (id, delete_file))
                                },
                                LibraryMessage::TrashVideoFinished,
                            ),
                            Vec::new(),
                        )
                    }
                    TrashCandidate::Photo(p) => {
                        let id = p.id;
                        (
                            Task::perform(
                                async move {
                                    api.trash_image(id, delete_file)
                                        .await
                                        .map(|()| (id, delete_file))
                                },
                                LibraryMessage::TrashPhotoFinished,
                            ),
                            Vec::new(),
                        )
                    }
                }
            }
            LibraryMessage::TrashVideoFinished(res) => {
                self.trash_busy = false;
                self.trash_candidate = None;
                match res {
                    Ok((id, delete_file)) => {
                        self.videos.retain(|v| v.id != id);
                        self.video_total = (self.video_total - 1).max(0);
                        (
                            Task::none(),
                            vec![
                                AppIntent::ShowToast {
                                    text: if delete_file {
                                        "已移入废纸篓".to_string()
                                    } else {
                                        "已从片库移除记录".to_string()
                                    },
                                    level: ToastLevel::Success,
                                },
                                AppIntent::RefreshLibrary,
                            ],
                        )
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            LibraryMessage::TrashPhotoFinished(res) => {
                self.trash_busy = false;
                self.trash_candidate = None;
                match res {
                    Ok((id, delete_file)) => {
                        self.images.retain(|i| i.id != id);
                        (
                            Task::none(),
                            vec![
                                AppIntent::ShowToast {
                                    text: if delete_file {
                                        "照片已移入废纸篓".to_string()
                                    } else {
                                        "已移除照片记录".to_string()
                                    },
                                    level: ToastLevel::Success,
                                },
                                AppIntent::RefreshLibrary,
                            ],
                        )
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            LibraryMessage::PromptAddDirectory => {
                let kind = match self.media_tab {
                    LibraryMediaTab::Videos => DirectoryKind::Video,
                    LibraryMediaTab::Photos => DirectoryKind::Image,
                };
                (
                    Task::none(),
                    vec![AppIntent::PromptAddLocalDirectory(kind)],
                )
            }
            LibraryMessage::ImageLoaded(path, handle) => {
                self.image_store.on_loaded(path, handle);
                (Task::none(), Vec::new())
            }
        }
    }

    pub fn view(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, LibraryMessage> {
        // Full-stage photo lightbox takes over the entire stage cleanly.
        if let Some(viewer) = &self.photo_viewer {
            return viewer.view(palette).map(LibraryMessage::PhotoViewer);
        }

        let content = match self.media_tab {
            LibraryMediaTab::Videos => self.view_videos_content(palette, is_local),
            LibraryMediaTab::Photos => self.view_photos_content(palette, is_local),
        };

        let base: Element<'_, LibraryMessage> = container(
            column![
                self.view_filter_bar(palette, is_local),
                rule::horizontal(1).style(hairline_rule(palette)),
                content,
            ]
            .width(Length::Fill)
            .height(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(canvas_container(palette))
        .into();

        if let Some(ed) = &self.tag_editor {
            let sheet = video_tag_editor_sheet(
                palette,
                ed,
                VideoTagEditorCallbacks {
                    on_new_tag_changed: Box::new(LibraryMessage::TagEditorNewNameChanged),
                    on_create_and_attach: LibraryMessage::TagEditorCreateAndAttach,
                    on_filter_changed: Box::new(LibraryMessage::TagEditorFilterChanged),
                    on_toggle_tag: Box::new(|tag_id, currently_assigned| {
                        LibraryMessage::TagEditorToggle {
                            tag_id,
                            currently_assigned,
                        }
                    }),
                    on_close: LibraryMessage::CloseTagEditor,
                },
            );
            return modal_overlay(base, sheet, LibraryMessage::CloseTagEditor);
        }

        if let Some(candidate) = &self.trash_candidate {
            let dialog = trash_confirm_dialog(
                palette,
                &TrashDialogProps::new(candidate.title()).busy(self.trash_busy),
                LibraryMessage::ConfirmTrash { delete_file: false },
                LibraryMessage::ConfirmTrash { delete_file: true },
                LibraryMessage::DismissTrash,
            );
            return modal_overlay(base, dialog, LibraryMessage::DismissTrash);
        }

        base
    }

    fn view_filter_bar(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, LibraryMessage> {
        let mut bar = row![].spacing(10).align_y(Alignment::Center);

        match self.media_tab {
            LibraryMediaTab::Videos => {
                for pill in PRIMARY_VIDEO_FILTERS {
                    let active = self.video_filter == pill;
                    bar = bar.push(
                        button(
                            text(pill.label())
                                .size(12.5)
                                .font(if active { font_semibold() } else { font_medium() }),
                        )
                        .padding([6, 14])
                        .style(pill_button(palette, active))
                        .on_press(LibraryMessage::SetVideoFilter(pill)),
                    );
                }
            }
            LibraryMediaTab::Photos => {
                bar = bar.push(
                    button(
                        text("全部图片")
                            .size(12.5)
                            .font(if !self.photo_favorites_only {
                                font_semibold()
                            } else {
                                font_medium()
                            }),
                    )
                    .padding([6, 14])
                    .style(pill_button(palette, !self.photo_favorites_only))
                    .on_press(LibraryMessage::SetPhotoFavoritesOnly(false)),
                );
                bar = bar.push(
                    button(
                        text("收藏")
                            .size(12.5)
                            .font(if self.photo_favorites_only {
                                font_semibold()
                            } else {
                                font_medium()
                            }),
                    )
                    .padding([6, 14])
                    .style(pill_button(palette, self.photo_favorites_only))
                    .on_press(LibraryMessage::SetPhotoFavoritesOnly(true)),
                );
            }
        }

        if let Some(tag_name) = self.selected_tag_name() {
            bar = bar.push(
                container(
                    row![
                        text(format!("# {tag_name}"))
                            .size(12.0)
                            .font(font_semibold())
                            .color(palette.coral_bright),
                        button(icon(Icon::X, 10.0, palette.ink_secondary))
                            .padding([2, 3])
                            .style(|_, _| button::Style::default())
                            .on_press(LibraryMessage::SelectTag(None)),
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center),
                )
                .padding([5, 10])
                .style(move |_| container::Style {
                    background: Some(Background::Color(with_alpha(palette.coral, 0.14))),
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
            );
        }

        bar = bar.push(space::horizontal());

        // Inline search capsule
        let placeholder = match self.media_tab {
            LibraryMediaTab::Videos => "搜索影片、标签…",
            LibraryMediaTab::Photos => "搜索图片名称…",
        };
        let mut search_row = row![
            text_input(placeholder, &self.search_text)
                .on_input(LibraryMessage::SearchChanged)
                .padding([6, 12])
                .size(12.5)
                .width(Length::Fixed(210.0))
                .style(capsule_text_input_style(palette)),
        ]
        .spacing(4)
        .align_y(Alignment::Center);

        if !self.search_text.is_empty() {
            search_row = search_row.push(
                button(icon(Icon::X, 12.0, palette.ink_muted))
                    .padding(6)
                    .style(pill_button(palette, false))
                    .on_press(LibraryMessage::ClearSearch),
            );
        }
        bar = bar.push(search_row);

        // Tag picker (Videos)
        if self.media_tab == LibraryMediaTab::Videos {
            let mut options = Vec::with_capacity(self.all_tags.len() + 1);
            options.push(TagPickerOption {
                id: None,
                label: "全部标签".to_string(),
            });
            for tag in &self.all_tags {
                options.push(TagPickerOption {
                    id: Some(tag.id),
                    label: tag.name.clone(),
                });
            }
            let selected = options
                .iter()
                .find(|o| o.id == self.selected_tag_id)
                .cloned();
            bar = bar.push(
                pick_list(options, selected, LibraryMessage::SelectTagOption)
                    .placeholder("标签")
                    .text_size(12.0)
                    .padding([5, 11])
                    .style(starveil_pick_list_style(palette))
                    .menu_style(starveil_menu_style(palette)),
            );
        }

        // Sort picker
        bar = bar.push(
            pick_list(
                VideoSortOption::ALL,
                Some(self.sort_option),
                LibraryMessage::SelectSort,
            )
            .text_size(12.0)
            .padding([5, 11])
            .style(starveil_pick_list_style(palette))
            .menu_style(starveil_menu_style(palette)),
        );

        if is_local {
            bar = bar.push(
                button(
                    container(icon(Icon::Plus, 13.0, palette.ink_primary))
                        .width(Length::Fixed(28.0))
                        .height(Length::Fixed(28.0))
                        .center_x(Length::Fixed(28.0))
                        .center_y(Length::Fixed(28.0)),
                )
                .padding(0)
                .style(pill_button(palette, false))
                .on_press(LibraryMessage::PromptAddDirectory),
            );
        }

        let count_text = match self.media_tab {
            LibraryMediaTab::Videos => format!("{} 部", self.video_total),
            LibraryMediaTab::Photos => format!("{} 张", self.images.len()),
        };
        bar = bar.push(
            text(count_text)
                .size(METADATA_SIZE)
                .font(font_medium())
                .color(palette.ink_secondary),
        );

        container(bar)
            .width(Length::Fill)
            .padding([12, 32])
            .style(canvas_container(palette))
            .into()
    }

    fn view_videos_content(
        &self,
        palette: CinemaPalette,
        is_local: bool,
    ) -> Element<'_, LibraryMessage> {
        if self.is_loading && self.videos.is_empty() {
            return container(text("正在加载影片…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }

        if self.videos.is_empty() {
            let title = if self.search_text.trim().is_empty() {
                "片库暂无影片"
            } else {
                "未找到匹配的影片"
            };
            let mut props = EmptyStateProps::new(Icon::Film, title)
                .message(self.error_message.clone().unwrap_or_default());
            if is_local {
                props = props.action(
                    EmptyStateAction::primary("添加影片目录", LibraryMessage::PromptAddDirectory)
                        .with_icon(Icon::FolderPlus),
                );
            }
            return container(empty_state(palette, props))
                .width(Length::Fill)
                .height(Length::Fill)
                .into();
        }

        let cards: Vec<Element<'_, LibraryMessage>> = self
            .videos
            .iter()
            .map(|video| {
                let hovered = self.hovered_id == Some(video.id);
                let menu_open = self.open_menu_id == Some(video.id);
                let props = video_card_to_props(
                    video,
                    &self.image_store,
                    256.0,
                    is_local,
                    hovered,
                    menu_open,
                    None,
                );
                video_poster_card(
                    palette,
                    &props,
                    VideoCardCallbacks {
                        on_open_detail: Some(LibraryMessage::OpenVideoDetail(video.id)),
                        on_play: Some(LibraryMessage::PlayVideo {
                            id: video.id,
                            force_embedded: false,
                        }),
                        on_toggle_favorite: Some(LibraryMessage::ToggleVideoFavorite {
                            id: video.id,
                            next: !video.favorite,
                        }),
                        on_open_external: Some(LibraryMessage::OpenExternal(video.id)),
                        on_reveal: is_local.then_some(LibraryMessage::RevealInExplorer(video.id)),
                        on_analyze: Some(LibraryMessage::AnalyzeVideo(video.id)),
                        on_edit_tags: Some(LibraryMessage::OpenTagEditor(video.id)),
                        on_trash: Some(LibraryMessage::RequestTrashVideo(video.id)),
                        on_hover_enter: Some(LibraryMessage::CardHover(Some(video.id))),
                        on_hover_exit: Some(LibraryMessage::CardHover(None)),
                        on_toggle_menu: Some(LibraryMessage::CardToggleMenu(video.id)),
                    },
                )
            })
            .collect();

        let mut body = column![row(cards).spacing(20).wrap().vertical_spacing(22)]
            .spacing(22)
            .padding(24)
            .width(Length::Fill);

        if self.video_has_more {
            let label = if self.is_loading_more {
                "加载中…"
            } else {
                "加载更多影片"
            };
            let mut more_btn = button(text(label).size(13.0).font(font_medium()))
                .padding([8, 20])
                .style(pill_button(palette, false));
            if !self.is_loading_more {
                more_btn = more_btn.on_press(LibraryMessage::LoadMore);
            }
            body = body.push(
                container(more_btn)
                    .width(Length::Fill)
                    .center_x(Length::Fill)
                    .padding(Padding {
                        top: 4.0,
                        bottom: 18.0,
                        ..Padding::ZERO
                    }),
            );
        }

        scrollable(body)
            .width(Length::Fill)
            .height(Length::Fill)
            .on_scroll(LibraryMessage::GridScrolled)
            .style(scrollable_style(palette))
            .into()
    }

    fn view_photos_content(
        &self,
        palette: CinemaPalette,
        is_local: bool,
    ) -> Element<'_, LibraryMessage> {
        if self.is_loading && self.images.is_empty() {
            return container(text("正在加载照片…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }

        if self.images.is_empty() {
            let title = if self.search_text.trim().is_empty() {
                "图库暂无图片"
            } else {
                "未找到匹配的图片"
            };
            let mut props = EmptyStateProps::new(Icon::Photo, title)
                .message(self.error_message.clone().unwrap_or_default());
            if is_local {
                props = props.action(
                    EmptyStateAction::primary("添加图片目录", LibraryMessage::PromptAddDirectory)
                        .with_icon(Icon::FolderPlus),
                );
            }
            return container(empty_state(palette, props))
                .width(Length::Fill)
                .height(Length::Fill)
                .into();
        }

        let tiles: Vec<Element<'_, LibraryMessage>> = self
            .images
            .iter()
            .enumerate()
            .map(|(idx, photo)| {
                let props = PhotoCardProps {
                    id: photo.id,
                    name: photo.name.clone(),
                    is_favorite: photo.favorite,
                    thumb: self.image_store.get(&photo.thumb_path()),
                    size_px: 196.0,
                    hovered: self.hovered_id == Some(photo.id),
                    menu_open: self.open_menu_id == Some(photo.id),
                };
                photo_card(
                    palette,
                    &props,
                    PhotoCardCallbacks {
                        on_open: Some(LibraryMessage::OpenPhotoViewer(idx)),
                        on_toggle_favorite: Some(LibraryMessage::TogglePhotoFavorite {
                            id: photo.id,
                            next: !photo.favorite,
                        }),
                        on_rotate: Some(LibraryMessage::RotatePhoto90(photo.id)),
                        on_trash: Some(LibraryMessage::RequestTrashPhoto(photo.id)),
                        on_hover_enter: Some(LibraryMessage::CardHover(Some(photo.id))),
                        on_hover_exit: Some(LibraryMessage::CardHover(None)),
                        on_toggle_menu: Some(LibraryMessage::CardToggleMenu(photo.id)),
                    },
                )
            })
            .collect();

        let mut body = column![row(tiles).spacing(14).wrap().vertical_spacing(14)]
            .spacing(20)
            .padding(24)
            .width(Length::Fill);

        if self.image_has_more {
            let label = if self.is_loading_more {
                "加载中…"
            } else {
                "加载更多照片"
            };
            let mut more_btn = button(text(label).size(13.0).font(font_medium()))
                .padding([8, 20])
                .style(pill_button(palette, false));
            if !self.is_loading_more {
                more_btn = more_btn.on_press(LibraryMessage::LoadMore);
            }
            body = body.push(
                container(more_btn)
                    .width(Length::Fill)
                    .center_x(Length::Fill)
                    .padding(Padding {
                        top: 4.0,
                        bottom: 18.0,
                        ..Padding::ZERO
                    }),
            );
        }

        scrollable(body)
            .width(Length::Fill)
            .height(Length::Fill)
            .on_scroll(LibraryMessage::GridScrolled)
            .style(scrollable_style(palette))
            .into()
    }
}

pub(crate) fn starveil_pick_list_style(
    palette: CinemaPalette,
) -> impl Fn(&iced::Theme, pick_list::Status) -> pick_list::Style {
    move |_, status| {
        let border_color = match status {
            pick_list::Status::Opened { .. } => palette.amber_border,
            pick_list::Status::Hovered => palette.hairline_bright,
            pick_list::Status::Active => palette.hairline,
        };
        pick_list::Style {
            text_color: palette.ink_secondary,
            placeholder_color: palette.ink_muted,
            handle_color: palette.ink_secondary,
            background: Background::Color(palette.surface_elevated),
            border: Border {
                color: border_color,
                width: 1.0,
                radius: RADIUS_PILL.into(),
            },
        }
    }
}

pub(crate) fn starveil_menu_style(
    palette: CinemaPalette,
) -> impl Fn(&iced::Theme) -> menu::Style {
    move |_| menu::Style {
        background: Background::Color(palette.surface),
        border: Border {
            color: palette.hairline_bright,
            width: 1.0,
            radius: RADIUS_SM.into(),
        },
        text_color: palette.ink_primary,
        selected_text_color: Color::WHITE,
        selected_background: Background::Color(palette.coral),
        shadow: iced::Shadow {
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.40),
            offset: iced::Vector::new(0.0, 8.0),
            blur_radius: 18.0,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn library_video_query_request_maps_filter_sort_tag_and_keyword() {
        let mut st = LibraryState::new(LibraryMediaTab::Videos);
        st.video_filter = VideoFilterPill::ContinueWatching;
        st.sort_option = VideoSortOption::RatingDesc;
        st.selected_tag_id = Some(17);
        st.search_text = "  Blade Runner  ".to_string();

        let req = st.build_video_query_request(None);
        assert_eq!(req.keyword.as_deref(), Some("Blade Runner"));
        assert_eq!(req.smart_view.as_deref(), Some("continue_watching"));
        assert_eq!(req.tag_ids, Some(vec![17]));
        assert_eq!(req.sort_mode.as_deref(), Some("rating_desc"));
        assert_eq!(req.limit, Some(60));
        assert!(req.cursor.is_none());

        // Clearing filter & keyword omits them from JSON
        st.video_filter = VideoFilterPill::All;
        st.selected_tag_id = None;
        st.search_text = "   ".to_string();
        let req2 = st.build_video_query_request(Some(serde_json::json!({"offset": 60})));
        assert!(req2.keyword.is_none());
        assert!(req2.smart_view.is_none());
        assert!(req2.tag_ids.is_none());
        assert!(req2.cursor.is_some());
    }

    #[test]
    fn library_photo_query_request_maps_sort_modes_and_favorite_only() {
        let mut st = LibraryState::new(LibraryMediaTab::Photos);
        st.photo_favorites_only = true;
        st.sort_option = VideoSortOption::DurationDesc;
        let req = st.build_image_query_request(None);
        assert_eq!(req.favorite_only, Some(true));
        assert_eq!(req.sort_mode.as_deref(), Some("size_desc"));
        assert_eq!(req.limit, Some(80));

        st.sort_option = VideoSortOption::RecentPlayed;
        assert_eq!(
            st.build_image_query_request(None).sort_mode.as_deref(),
            Some("added_desc")
        );
        st.sort_option = VideoSortOption::NameAsc;
        assert_eq!(
            st.build_image_query_request(None).sort_mode.as_deref(),
            Some("name_asc")
        );
    }
}
