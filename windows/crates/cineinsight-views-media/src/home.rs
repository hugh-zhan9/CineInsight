use std::collections::HashSet;
use std::time::Duration;

use cineinsight_core::models::{
    HomeResponse, ImageCard, ImageQueryRequest, MediaTag, PatchVideoRequest, TonightItem, VideoCard,
};
use cineinsight_core::{ApiClient, ApiError};
use cineinsight_ui::components::{
    empty_state, horizontal_rail, modal_overlay, rail_scroll_left, rail_scroll_right,
    remote_image_box, section_header, trash_confirm_dialog, video_poster_card,
    video_tag_editor_sheet, EmptyStateAction, EmptyStateProps, HorizontalRailProps,
    RemoteImageProps, SectionHeaderAction, TrashDialogProps, VideoCardCallbacks,
    VideoTagEditorCallbacks, VideoTagEditorProps, RAIL_SCROLL_STEP,
};
use cineinsight_ui::formatting::format_duration;
use cineinsight_ui::icons::{icon, Icon};
use cineinsight_ui::intent::{
    AppIntent, AppSection, DirectoryKind, OverlayKind, PlayerLaunchRequest, ToastLevel,
    VideoFilterPill,
};
use cineinsight_ui::theme::{
    canvas_container, elevated_container, font_bold, font_medium, font_semibold,
    frosted_hero_button, hero_bottom_gradient, hero_leading_gradient, hero_top_vignette,
    primary_cta_button, scrollable_style, with_alpha, CinemaPalette, HERO_EMPTY_TITLE_SIZE,
    HERO_TITLE_SIZE, RADIUS_MD, RADIUS_PILL,
};
use iced::border::Border;
use iced::gradient::{ColorStop, Linear};
use iced::widget::{button, column, container, image, mouse_area, row, scrollable, space, stack, text, Id};
use iced::{Alignment, Background, Color, ContentFit, Element, Gradient, Length, Padding, Radians, Subscription, Task};

use crate::image_store::{error_to_intents, media_tag_to_chip_props, video_card_to_props, ImageStore};

const HERO_HEIGHT: f32 = 510.0;
const EMPTY_HERO_HEIGHT: f32 = 500.0;

#[derive(Debug, Clone)]
pub enum HomeMessage {
    Reload { silent: bool },
    HomeLoaded(Result<(Box<HomeResponse>, Vec<ImageCard>), ApiError>),
    HeroPrev,
    HeroNext,
    HeroSelect(usize),
    HeroAutoTick,
    HeroHover(bool),
    HeroPlay,
    HeroOpenDetail,
    HeroToggleFavorite,
    HeroOpenExternal,
    RefreshTonight,
    TonightRefreshed(Result<(Vec<TonightItem>, bool), ApiError>),
    RailScrollLeft(Id),
    RailScrollRight(Id),
    CardHover(Option<u64>),
    CardToggleMenu(u64),
    PlayVideo { id: u64, force_embedded: bool },
    OpenDetail(u64),
    OpenExternal(u64),
    RevealInExplorer(u64),
    AnalyzeVideo(u64),
    ToggleFavorite { id: u64, next: bool },
    FavoriteFinished(Result<(u64, bool), ApiError>),
    OpenTagEditor(u64),
    AllTagsLoaded(Result<Vec<MediaTag>, ApiError>),
    TagEditorNewNameChanged(String),
    TagEditorFilterChanged(String),
    TagEditorCreateAndAttach,
    TagEditorToggle { tag_id: u64, currently_assigned: bool },
    TagEditorMutated(Result<(u64, Vec<u64>, Option<MediaTag>), ApiError>),
    CloseTagEditor,
    RequestTrash(u64),
    DismissTrash,
    ConfirmTrash { delete_file: bool },
    TrashFinished(Result<(u64, bool), ApiError>),
    OpenLibrarySection,
    OpenContinueWatchingLibrary,
    OpenPhotosSection,
    PromptAddDirectory(DirectoryKind),
    OpenServerSwitcher,
    Reconnect,
    ImageLoaded(String, Option<image::Handle>),
}

/// Deduplicates Hero carousel slides in exact STARVEIL priority order:
/// `continue_watching + tonight + hero + recently_added`, capped at 6 unique videos.
pub fn build_hero_slides(home: &HomeResponse, tonight: &[TonightItem]) -> Vec<VideoCard> {
    let mut seen = HashSet::new();
    let mut slides = Vec::with_capacity(6);
    let candidates = home
        .continue_watching
        .iter()
        .chain(tonight.iter().map(|t| &t.video))
        .chain(home.hero.iter())
        .chain(home.recently_added.iter());

    for video in candidates {
        if seen.insert(video.id) {
            slides.push(video.clone());
            if slides.len() >= 6 {
                break;
            }
        }
    }
    slides
}

pub struct HomeState {
    pub home: Option<HomeResponse>,
    pub tonight_items: Vec<TonightItem>,
    pub seen_tonight_ids: Vec<u64>,
    pub recent_photos: Vec<ImageCard>,
    pub is_loading: bool,
    pub is_refreshing_tonight: bool,
    pub error_message: Option<String>,

    pub hero_index: usize,
    pub is_hero_hovered: bool,
    hovered_video_id: Option<u64>,
    open_menu_video_id: Option<u64>,

    tag_editor: Option<VideoTagEditorProps>,
    trash_candidate: Option<VideoCard>,
    trash_busy: bool,

    images: ImageStore,
    continue_rail_id: Id,
    tonight_rail_id: Id,
    recent_rail_id: Id,
    favorites_rail_id: Id,
}

impl Default for HomeState {
    fn default() -> Self {
        Self::new()
    }
}

impl HomeState {
    pub fn new() -> Self {
        Self {
            home: None,
            tonight_items: Vec::new(),
            seen_tonight_ids: Vec::new(),
            recent_photos: Vec::new(),
            is_loading: true,
            is_refreshing_tonight: false,
            error_message: None,
            hero_index: 0,
            is_hero_hovered: false,
            hovered_video_id: None,
            open_menu_video_id: None,
            tag_editor: None,
            trash_candidate: None,
            trash_busy: false,
            images: ImageStore::new(),
            continue_rail_id: Id::new("home_continue_rail"),
            tonight_rail_id: Id::new("home_tonight_rail"),
            recent_rail_id: Id::new("home_recent_rail"),
            favorites_rail_id: Id::new("home_favorites_rail"),
        }
    }

    pub fn load(&mut self, api: &ApiClient, silent: bool) -> Task<HomeMessage> {
        if !silent {
            self.is_loading = true;
        }
        let api = api.clone();
        Task::perform(
            async move {
                let home = api.fetch_home().await?;
                let photo_req = ImageQueryRequest {
                    limit: Some(6),
                    ..Default::default()
                };
                let photos = api
                    .query_images(&photo_req)
                    .await
                    .map(|r| r.images)
                    .unwrap_or_default();
                Ok((Box::new(home), photos))
            },
            HomeMessage::HomeLoaded,
        )
    }

    pub fn refresh_on_media_state(&mut self, api: &ApiClient) -> Task<HomeMessage> {
        self.load(api, true)
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.home = None;
        self.tonight_items.clear();
        self.seen_tonight_ids.clear();
        self.recent_photos.clear();
        self.hero_index = 0;
        self.error_message = None;
        self.is_loading = true;
        self.hovered_video_id = None;
        self.open_menu_video_id = None;
        self.tag_editor = None;
        self.trash_candidate = None;
        self.images.clear();
    }

    pub fn hero_slides(&self) -> Vec<VideoCard> {
        match &self.home {
            Some(home) => build_hero_slides(home, &self.tonight_items),
            None => Vec::new(),
        }
    }

    /// 7-second automatic Hero Carousel advance (automatically paused while hovered or <2 slides).
    pub fn subscription(&self) -> Subscription<HomeMessage> {
        if self.hero_slides().len() > 1 && !self.is_hero_hovered {
            iced::time::every(Duration::from_secs(7)).map(|_| HomeMessage::HeroAutoTick)
        } else {
            Subscription::none()
        }
    }

    fn find_video(&self, id: u64) -> Option<VideoCard> {
        if let Some(home) = &self.home {
            if let Some(v) = home.continue_watching.iter().find(|v| v.id == id) {
                return Some(v.clone());
            }
            if let Some(v) = self.tonight_items.iter().map(|t| &t.video).find(|v| v.id == id) {
                return Some(v.clone());
            }
            if let Some(v) = home.hero.as_ref().filter(|v| v.id == id) {
                return Some(v.clone());
            }
            if let Some(v) = home.recently_added.iter().find(|v| v.id == id) {
                return Some(v.clone());
            }
            if let Some(v) = home.favorites.iter().find(|v| v.id == id) {
                return Some(v.clone());
            }
        }
        None
    }

    fn request_visible_images(&mut self, api: &ApiClient) -> Task<HomeMessage> {
        let mut paths = Vec::new();
        for slide in self.hero_slides() {
            paths.push(slide.landscape_thumb_path());
            paths.push(slide.hd_frame_path());
        }
        if let Some(home) = &self.home {
            for v in home
                .continue_watching
                .iter()
                .chain(self.tonight_items.iter().map(|t| &t.video))
                .chain(home.recently_added.iter())
                .chain(home.favorites.iter())
            {
                paths.push(v.landscape_thumb_path());
            }
        }
        for photo in self.recent_photos.iter().take(6) {
            paths.push(photo.thumb_path());
        }
        self.images
            .request_many(api, paths, HomeMessage::ImageLoaded)
    }

    pub fn update(
        &mut self,
        msg: HomeMessage,
        api: &ApiClient,
    ) -> (Task<HomeMessage>, Vec<AppIntent>) {
        match msg {
            HomeMessage::Reload { silent } => (self.load(api, silent), Vec::new()),
            HomeMessage::HomeLoaded(res) => {
                self.is_loading = false;
                match res {
                    Ok((fetched, photos)) => {
                        let fetched = *fetched;
                        self.tonight_items = fetched.tonight.clone();
                        self.seen_tonight_ids =
                            self.tonight_items.iter().map(|t| t.video.id).collect();
                        self.recent_photos = photos;
                        self.home = Some(fetched);
                        self.error_message = None;
                        let count = self.hero_slides().len().max(1);
                        if self.hero_index >= count {
                            self.hero_index = 0;
                        }
                        let img_task = self.request_visible_images(api);
                        (img_task, vec![AppIntent::RefreshBadges])
                    }
                    Err(err) => {
                        self.error_message = Some(err.to_string());
                        if err.is_auth_required() {
                            (
                                Task::none(),
                                vec![AppIntent::OpenOverlay(OverlayKind::AuthGate)],
                            )
                        } else {
                            (Task::none(), Vec::new())
                        }
                    }
                }
            }
            HomeMessage::HeroPrev => {
                let len = self.hero_slides().len();
                if len > 1 {
                    self.hero_index = (self.hero_index + len - 1) % len;
                }
                (Task::none(), Vec::new())
            }
            HomeMessage::HeroNext | HomeMessage::HeroAutoTick => {
                let len = self.hero_slides().len();
                if len > 1 {
                    self.hero_index = (self.hero_index + 1) % len;
                }
                (Task::none(), Vec::new())
            }
            HomeMessage::HeroSelect(idx) => {
                let len = self.hero_slides().len();
                if idx < len {
                    self.hero_index = idx;
                }
                (Task::none(), Vec::new())
            }
            HomeMessage::HeroHover(hovered) => {
                self.is_hero_hovered = hovered;
                (Task::none(), Vec::new())
            }
            HomeMessage::HeroPlay => {
                let slides = self.hero_slides();
                let Some(video) = slides.get(self.hero_index.min(slides.len().saturating_sub(1)))
                else {
                    return (Task::none(), Vec::new());
                };
                let start = if video.is_resumable() {
                    video.watch_position
                } else {
                    0.0
                };
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: video.id,
                        title: video.effective_title(),
                        start_seconds: start,
                        duration: video.duration,
                        source_version: String::new(),
                        force_embedded: false,
                    })],
                )
            }
            HomeMessage::HeroOpenDetail => {
                let slides = self.hero_slides();
                let Some(video) = slides.get(self.hero_index.min(slides.len().saturating_sub(1)))
                else {
                    return (Task::none(), Vec::new());
                };
                (Task::none(), vec![AppIntent::OpenVideoDetail(video.id)])
            }
            HomeMessage::HeroToggleFavorite => {
                let slides = self.hero_slides();
                let Some(video) = slides.get(self.hero_index.min(slides.len().saturating_sub(1)))
                else {
                    return (Task::none(), Vec::new());
                };
                self.update(
                    HomeMessage::ToggleFavorite {
                        id: video.id,
                        next: !video.favorite,
                    },
                    api,
                )
            }
            HomeMessage::HeroOpenExternal => {
                let slides = self.hero_slides();
                let Some(video) = slides.get(self.hero_index.min(slides.len().saturating_sub(1)))
                else {
                    return (Task::none(), Vec::new());
                };
                (
                    Task::none(),
                    vec![AppIntent::OpenExternalPlayer {
                        video_id: video.id,
                        start_seconds: video.is_resumable().then_some(video.watch_position),
                    }],
                )
            }
            HomeMessage::RefreshTonight => {
                if self.is_refreshing_tonight {
                    return (Task::none(), Vec::new());
                }
                self.is_refreshing_tonight = true;
                let exclude = self.seen_tonight_ids.clone();
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let fresh = api.refresh_tonight(&exclude, 9).await?;
                        if fresh.is_empty() && !exclude.is_empty() {
                            let reset = api.refresh_tonight(&[], 9).await?;
                            Ok((reset, true))
                        } else {
                            Ok((fresh, false))
                        }
                    },
                    HomeMessage::TonightRefreshed,
                );
                (task, Vec::new())
            }
            HomeMessage::TonightRefreshed(res) => {
                self.is_refreshing_tonight = false;
                match res {
                    Ok((items, was_reset)) => {
                        if was_reset {
                            self.seen_tonight_ids = items.iter().map(|t| t.video.id).collect();
                        } else {
                            self.seen_tonight_ids
                                .extend(items.iter().map(|t| t.video.id));
                        }
                        self.tonight_items = items;
                        let img_task = self.request_visible_images(api);
                        (img_task, Vec::new())
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            HomeMessage::RailScrollLeft(id) => (rail_scroll_left(id, RAIL_SCROLL_STEP), Vec::new()),
            HomeMessage::RailScrollRight(id) => {
                (rail_scroll_right(id, RAIL_SCROLL_STEP), Vec::new())
            }
            HomeMessage::CardHover(id) => {
                self.hovered_video_id = id;
                (Task::none(), Vec::new())
            }
            HomeMessage::CardToggleMenu(id) => {
                self.open_menu_video_id = if self.open_menu_video_id == Some(id) {
                    None
                } else {
                    Some(id)
                };
                (Task::none(), Vec::new())
            }
            HomeMessage::PlayVideo { id, force_embedded } => {
                self.open_menu_video_id = None;
                let Some(video) = self.find_video(id) else {
                    return (Task::none(), Vec::new());
                };
                let start = if video.is_resumable() {
                    video.watch_position
                } else {
                    0.0
                };
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: video.id,
                        title: video.effective_title(),
                        start_seconds: start,
                        duration: video.duration,
                        source_version: String::new(),
                        force_embedded,
                    })],
                )
            }
            HomeMessage::OpenDetail(id) => {
                self.open_menu_video_id = None;
                (Task::none(), vec![AppIntent::OpenVideoDetail(id)])
            }
            HomeMessage::OpenExternal(id) => {
                self.open_menu_video_id = None;
                let start = self
                    .find_video(id)
                    .filter(|v| v.is_resumable())
                    .map(|v| v.watch_position);
                (
                    Task::none(),
                    vec![AppIntent::OpenExternalPlayer {
                        video_id: id,
                        start_seconds: start,
                    }],
                )
            }
            HomeMessage::RevealInExplorer(id) => {
                self.open_menu_video_id = None;
                (Task::none(), vec![AppIntent::RevealInExplorer(id)])
            }
            HomeMessage::AnalyzeVideo(id) => {
                self.open_menu_video_id = None;
                (
                    Task::none(),
                    vec![AppIntent::StartContentAnalysis {
                        video_id: id,
                        quality_tier: None,
                    }],
                )
            }
            HomeMessage::ToggleFavorite { id, next } => {
                self.open_menu_video_id = None;
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let patch = PatchVideoRequest {
                            favorite: Some(next),
                            ..Default::default()
                        };
                        api.patch_video(id, &patch).await.map(|()| (id, next))
                    },
                    HomeMessage::FavoriteFinished,
                );
                (task, Vec::new())
            }
            HomeMessage::FavoriteFinished(res) => match res {
                Ok((_, next)) => {
                    let reload = self.load(api, true);
                    (
                        reload,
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
                    )
                }
                Err(err) => (Task::none(), error_to_intents(&err)),
            },
            HomeMessage::OpenTagEditor(id) => {
                self.open_menu_video_id = None;
                let Some(video) = self.find_video(id) else {
                    return (Task::none(), Vec::new());
                };
                self.tag_editor = Some(VideoTagEditorProps {
                    video_id: video.id,
                    video_title: video.effective_title(),
                    all_tags: Vec::new(),
                    assigned_tag_ids: video.tags.iter().map(|t| t.id).collect(),
                    new_tag_name: String::new(),
                    filter_text: String::new(),
                    is_busy: false,
                });
                let api = api.clone();
                (
                    Task::perform(async move { api.fetch_tags().await }, HomeMessage::AllTagsLoaded),
                    Vec::new(),
                )
            }
            HomeMessage::AllTagsLoaded(res) => {
                if let (Some(ed), Ok(tags)) = (self.tag_editor.as_mut(), res) {
                    ed.all_tags = tags
                        .iter()
                        .map(|t| media_tag_to_chip_props(t, false))
                        .collect();
                }
                (Task::none(), Vec::new())
            }
            HomeMessage::TagEditorNewNameChanged(val) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.new_tag_name = val;
                }
                (Task::none(), Vec::new())
            }
            HomeMessage::TagEditorFilterChanged(val) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.filter_text = val;
                }
                (Task::none(), Vec::new())
            }
            HomeMessage::TagEditorCreateAndAttach => {
                let Some(ed) = self.tag_editor.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let name = ed.new_tag_name.trim().to_string();
                if name.is_empty() || ed.is_busy {
                    return (Task::none(), Vec::new());
                }
                ed.is_busy = true;
                let video_id = ed.video_id;
                let mut assigned_ids = ed.assigned_tag_ids.clone();
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let created = api.create_tag(&name, "#F43F5E", "").await?;
                        api.add_video_tag(video_id, created.id).await?;
                        if !assigned_ids.contains(&created.id) {
                            assigned_ids.push(created.id);
                        }
                        Ok((video_id, assigned_ids, Some(created)))
                    },
                    HomeMessage::TagEditorMutated,
                );
                (task, Vec::new())
            }
            HomeMessage::TagEditorToggle {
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
                let mut assigned_ids = ed.assigned_tag_ids.clone();
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        if currently_assigned {
                            api.remove_video_tag(video_id, tag_id).await?;
                            assigned_ids.retain(|&id| id != tag_id);
                        } else {
                            api.add_video_tag(video_id, tag_id).await?;
                            if !assigned_ids.contains(&tag_id) {
                                assigned_ids.push(tag_id);
                            }
                        }
                        Ok((video_id, assigned_ids, None))
                    },
                    HomeMessage::TagEditorMutated,
                );
                (task, Vec::new())
            }
            HomeMessage::TagEditorMutated(res) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.is_busy = false;
                }
                match res {
                    Ok((_video_id, assigned_ids, created)) => {
                        if let Some(ed) = self.tag_editor.as_mut() {
                            ed.assigned_tag_ids = assigned_ids;
                            if let Some(tag) = created {
                                ed.new_tag_name.clear();
                                if !ed.all_tags.iter().any(|t| t.id == tag.id) {
                                    ed.all_tags.insert(0, media_tag_to_chip_props(&tag, false));
                                }
                            }
                        }
                        (self.load(api, true), vec![AppIntent::RefreshLibrary])
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            HomeMessage::CloseTagEditor => {
                self.tag_editor = None;
                (Task::none(), Vec::new())
            }
            HomeMessage::RequestTrash(id) => {
                self.open_menu_video_id = None;
                self.trash_candidate = self.find_video(id);
                (Task::none(), Vec::new())
            }
            HomeMessage::DismissTrash => {
                self.trash_candidate = None;
                (Task::none(), Vec::new())
            }
            HomeMessage::ConfirmTrash { delete_file } => {
                let Some(video) = self.trash_candidate.clone() else {
                    return (Task::none(), Vec::new());
                };
                self.trash_busy = true;
                let api = api.clone();
                let id = video.id;
                let task = Task::perform(
                    async move {
                        api.trash_video(id, delete_file, "")
                            .await
                            .map(|()| (id, delete_file))
                    },
                    HomeMessage::TrashFinished,
                );
                (task, Vec::new())
            }
            HomeMessage::TrashFinished(res) => {
                self.trash_busy = false;
                self.trash_candidate = None;
                match res {
                    Ok((_, delete_file)) => (
                        self.load(api, true),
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
                    ),
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            HomeMessage::OpenLibrarySection => {
                (Task::none(), vec![AppIntent::Navigate(AppSection::Library)])
            }
            HomeMessage::OpenContinueWatchingLibrary => (
                Task::none(),
                vec![AppIntent::OpenLibraryWithFilter(
                    VideoFilterPill::ContinueWatching,
                )],
            ),
            HomeMessage::OpenPhotosSection => {
                (Task::none(), vec![AppIntent::Navigate(AppSection::Photos)])
            }
            HomeMessage::PromptAddDirectory(kind) => (
                Task::none(),
                vec![AppIntent::PromptAddLocalDirectory(kind)],
            ),
            HomeMessage::OpenServerSwitcher => (
                Task::none(),
                vec![AppIntent::OpenOverlay(OverlayKind::ServerSwitcher)],
            ),
            HomeMessage::Reconnect => (self.load(api, false), vec![AppIntent::RefreshLibrary]),
            HomeMessage::ImageLoaded(path, handle) => {
                self.images.on_loaded(path, handle);
                (Task::none(), Vec::new())
            }
        }
    }

    pub fn view(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, HomeMessage> {
        let base: Element<'_, HomeMessage> = if self.is_loading && self.home.is_none() {
            container(
                column![
                    icon(Icon::Film, 28.0, palette.coral_bright),
                    text("正在加载首页…")
                        .size(13.5)
                        .color(palette.ink_secondary),
                ]
                .spacing(12)
                .align_x(Alignment::Center),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .style(canvas_container(palette))
            .into()
        } else if let Some(home) = &self.home {
            let slides = self.hero_slides();
            let hero_view = if !slides.is_empty() {
                self.view_hero_carousel(palette, &slides)
            } else {
                self.view_empty_onboarding_hero(palette, is_local)
            };

            let mut shelves = column![].spacing(34).width(Length::Fill);

            let has_any_video = !home.continue_watching.is_empty()
                || !self.tonight_items.is_empty()
                || !home.recently_added.is_empty();
            if has_any_video {
                shelves = shelves.push(self.view_continue_watching_shelf(
                    palette,
                    &home.continue_watching,
                    is_local,
                ));
            }
            if !self.tonight_items.is_empty() {
                shelves = shelves.push(self.view_tonight_shelf(palette, is_local));
            }
            if !home.recently_added.is_empty() {
                shelves = shelves.push(self.view_video_shelf(
                    palette,
                    self.recent_rail_id.clone(),
                    "最近添加",
                    &home.recently_added,
                    Some(SectionHeaderAction {
                        label: "全部片库".to_string(),
                        icon: Some(Icon::ArrowRight),
                        on_press: HomeMessage::OpenLibrarySection,
                    }),
                    is_local,
                ));
            }
            if !home.favorites.is_empty() {
                shelves = shelves.push(self.view_video_shelf(
                    palette,
                    self.favorites_rail_id.clone(),
                    "我的收藏",
                    &home.favorites,
                    None,
                    is_local,
                ));
            }
            if !self.recent_photos.is_empty() {
                shelves = shelves.push(self.view_recent_photos_shelf(palette));
            }

            let content = column![
                hero_view,
                container(shelves).padding(Padding {
                    top: 0.0,
                    right: 36.0,
                    bottom: 42.0,
                    left: 36.0,
                }),
            ]
            .spacing(34)
            .width(Length::Fill);

            container(
                scrollable(content)
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .style(scrollable_style(palette)),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .style(canvas_container(palette))
            .into()
        } else {
            let msg = self
                .error_message
                .clone()
                .unwrap_or_else(|| "正在等待本机或远程服务响应…".to_string());
            let card = empty_state(
                palette,
                EmptyStateProps::new(Icon::Server, "正在连接本机引擎")
                    .message(msg)
                    .action(
                        EmptyStateAction::primary("立即重连", HomeMessage::Reconnect)
                            .with_icon(Icon::Refresh),
                    ),
            );
            container(card)
                .width(Length::Fill)
                .height(Length::Fill)
                .center_y(Length::Fill)
                .style(canvas_container(palette))
                .into()
        };

        // Modals
        if let Some(ed) = &self.tag_editor {
            let sheet = video_tag_editor_sheet(
                palette,
                ed,
                VideoTagEditorCallbacks {
                    on_new_tag_changed: Box::new(HomeMessage::TagEditorNewNameChanged),
                    on_create_and_attach: HomeMessage::TagEditorCreateAndAttach,
                    on_filter_changed: Box::new(HomeMessage::TagEditorFilterChanged),
                    on_toggle_tag: Box::new(|tag_id, currently_assigned| {
                        HomeMessage::TagEditorToggle {
                            tag_id,
                            currently_assigned,
                        }
                    }),
                    on_close: HomeMessage::CloseTagEditor,
                },
            );
            return modal_overlay(base, sheet, HomeMessage::CloseTagEditor);
        }

        if let Some(video) = &self.trash_candidate {
            let dialog = trash_confirm_dialog(
                palette,
                &TrashDialogProps::new(video.effective_title()).busy(self.trash_busy),
                HomeMessage::ConfirmTrash { delete_file: false },
                HomeMessage::ConfirmTrash { delete_file: true },
                HomeMessage::DismissTrash,
            );
            return modal_overlay(base, dialog, HomeMessage::DismissTrash);
        }

        base
    }

    fn view_hero_carousel<'a>(
        &'a self,
        palette: CinemaPalette,
        slides: &[VideoCard],
    ) -> Element<'a, HomeMessage> {
        let safe_idx = self.hero_index.min(slides.len().saturating_sub(1));
        let video = &slides[safe_idx];
        let is_resumable = video.is_resumable();

        let backdrop_handle = self
            .images
            .get(&video.hd_frame_path())
            .or_else(|| self.images.get(&video.landscape_thumb_path()));

        let backdrop: Element<'a, HomeMessage> = if let Some(handle) = backdrop_handle {
            remote_image_box(
                palette,
                RemoteImageProps::new(Some(handle))
                    .width(Length::Fill)
                    .height(Length::Fixed(HERO_HEIGHT))
                    .border_radius(0.0)
                    .content_fit(ContentFit::Cover),
            )
        } else {
            atmospheric_backdrop(HERO_HEIGHT)
        };

        let leading_scrim = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(HERO_HEIGHT))
            .style(|_| container::Style {
                background: Some(Background::Gradient(hero_leading_gradient())),
                ..Default::default()
            });

        let bottom_scrim = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(HERO_HEIGHT))
            .style(move |_| container::Style {
                background: Some(Background::Gradient(hero_bottom_gradient(palette))),
                ..Default::default()
            });

        let top_scrim = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(112.0))
            .style(|_| container::Style {
                background: Some(Background::Gradient(hero_top_vignette())),
                ..Default::default()
            });

        let badge = container(
            text(if is_resumable { "继续放映" } else { "精选推荐" })
                .size(11.5)
                .font(font_semibold())
                .color(Color::from_rgba(1.0, 1.0, 1.0, 0.94)),
        )
        .padding([4, 10])
        .style(|_| container::Style {
            background: Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, 0.16))),
            border: Border {
                color: Color::from_rgba(1.0, 1.0, 1.0, 0.12),
                width: 0.8,
                radius: 6.0.into(),
            },
            ..Default::default()
        });

        let hero_title = container(
            text(video.effective_title())
                .size(HERO_TITLE_SIZE)
                .font(font_bold())
                .color(Color::WHITE),
        )
        .max_width(680.0);

        let sub_line = hero_subtitle_line(video, is_resumable);
        let mut copy_col = column![badge, hero_title].spacing(14);
        if !sub_line.is_empty() {
            copy_col = copy_col.push(
                text(sub_line)
                    .size(14.0)
                    .font(font_medium())
                    .color(Color::from_rgba(1.0, 1.0, 1.0, 0.78)),
            );
        }

        // STARVEIL Hero 4-Button Row
        let play_btn = button(
            row![
                icon(Icon::Play, 13.0, Color::from_rgb(0.06, 0.07, 0.09)),
                text(if is_resumable { "继续播放" } else { "播放" })
                    .size(14.5)
                    .font(font_bold())
                    .color(Color::from_rgb(0.06, 0.07, 0.09)),
            ]
            .spacing(8)
            .align_y(Alignment::Center),
        )
        .padding([10, 26])
        .style(primary_cta_button(CinemaPalette::DARK))
        .on_press(HomeMessage::HeroPlay);

        let detail_btn = button(
            row![
                text("影片详情")
                    .size(14.0)
                    .font(font_semibold())
                    .color(Color::WHITE),
                icon(Icon::ArrowUpRight, 12.5, Color::WHITE),
            ]
            .spacing(6)
            .align_y(Alignment::Center),
        )
        .padding([10, 22])
        .style(frosted_hero_button())
        .on_press(HomeMessage::HeroOpenDetail);

        let fav_glyph = if video.favorite {
            Icon::HeartFilled
        } else {
            Icon::Heart
        };
        let fav_tint = if video.favorite {
            palette.coral_bright
        } else {
            Color::WHITE
        };
        let fav_btn = button(
            container(icon(fav_glyph, 16.0, fav_tint))
                .width(Length::Fixed(42.0))
                .height(Length::Fixed(42.0))
                .center_x(Length::Fixed(42.0))
                .center_y(Length::Fixed(42.0)),
        )
        .padding(0)
        .style(frosted_hero_button())
        .on_press(HomeMessage::HeroToggleFavorite);

        let ext_btn = button(
            container(icon(
                Icon::ExternalPlayer,
                15.0,
                Color::from_rgba(1.0, 1.0, 1.0, 0.90),
            ))
            .width(Length::Fixed(42.0))
            .height(Length::Fixed(42.0))
            .center_x(Length::Fixed(42.0))
            .center_y(Length::Fixed(42.0)),
        )
        .padding(0)
        .style(frosted_hero_button())
        .on_press(HomeMessage::HeroOpenExternal);

        copy_col = copy_col.push(
            container(
                row![play_btn, detail_btn, fav_btn, ext_btn]
                    .spacing(12)
                    .align_y(Alignment::Center),
            )
            .padding(Padding {
                top: 4.0,
                ..Padding::ZERO
            }),
        );

        let mut bottom_row = row![copy_col, space::horizontal()]
            .spacing(20)
            .align_y(Alignment::End)
            .width(Length::Fill);

        if slides.len() > 1 {
            let prev = button(
                container(icon(Icon::ChevronLeft, 15.0, Color::WHITE))
                    .width(Length::Fixed(38.0))
                    .height(Length::Fixed(38.0))
                    .center_x(Length::Fixed(38.0))
                    .center_y(Length::Fixed(38.0)),
            )
            .padding(0)
            .style(frosted_hero_button())
            .on_press(HomeMessage::HeroPrev);

            let next = button(
                container(icon(Icon::ChevronRight, 15.0, Color::WHITE))
                    .width(Length::Fixed(38.0))
                    .height(Length::Fixed(38.0))
                    .center_x(Length::Fixed(38.0))
                    .center_y(Length::Fixed(38.0)),
            )
            .padding(0)
            .style(frosted_hero_button())
            .on_press(HomeMessage::HeroNext);

            bottom_row = bottom_row.push(row![prev, next].spacing(10).align_y(Alignment::Center));
        }

        let mut dots_bar = row![].spacing(6).align_y(Alignment::Center);
        if slides.len() > 1 {
            for idx in 0..slides.len() {
                let active = idx == safe_idx;
                let w = if active { 22.0 } else { 6.0 };
                let dot = button(
                    container(space::horizontal())
                        .width(Length::Fixed(w))
                        .height(Length::Fixed(5.5))
                        .style(move |_| container::Style {
                            background: Some(Background::Color(if active {
                                Color::WHITE
                            } else {
                                Color::from_rgba(1.0, 1.0, 1.0, 0.34)
                            })),
                            border: Border {
                                radius: RADIUS_PILL.into(),
                                ..Default::default()
                            },
                            ..Default::default()
                        }),
                )
                .padding([4, 0])
                .style(|_, _| button::Style::default())
                .on_press(HomeMessage::HeroSelect(idx));
                dots_bar = dots_bar.push(dot);
            }
        }

        let foreground = column![
            space::vertical(),
            container(bottom_row).padding(Padding {
                top: 0.0,
                right: 48.0,
                bottom: 22.0,
                left: 48.0,
            }),
            container(dots_bar)
                .width(Length::Fill)
                .center_x(Length::Fill)
                .padding(Padding {
                    top: 0.0,
                    right: 0.0,
                    bottom: 14.0,
                    left: 0.0,
                }),
        ]
        .width(Length::Fill)
        .height(Length::Fixed(HERO_HEIGHT));

        let hero_stack = stack![backdrop, leading_scrim, bottom_scrim, top_scrim, foreground]
            .width(Length::Fill)
            .height(Length::Fixed(HERO_HEIGHT));

        mouse_area(hero_stack)
            .on_enter(HomeMessage::HeroHover(true))
            .on_exit(HomeMessage::HeroHover(false))
            .into()
    }

    fn view_empty_onboarding_hero(
        &self,
        palette: CinemaPalette,
        is_local: bool,
    ) -> Element<'_, HomeMessage> {
        let backdrop = atmospheric_backdrop(EMPTY_HERO_HEIGHT);
        let leading = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(EMPTY_HERO_HEIGHT))
            .style(|_| container::Style {
                background: Some(Background::Gradient(hero_leading_gradient())),
                ..Default::default()
            });
        let bottom = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(EMPTY_HERO_HEIGHT))
            .style(move |_| container::Style {
                background: Some(Background::Gradient(hero_bottom_gradient(palette))),
                ..Default::default()
            });

        let mut actions = row![].spacing(12).align_y(Alignment::Center);
        if is_local {
            actions = actions.push(
                button(
                    row![
                        icon(Icon::Plus, 14.0, Color::from_rgb(0.06, 0.07, 0.09)),
                        text("添加影片目录")
                            .size(14.0)
                            .font(font_bold())
                            .color(Color::from_rgb(0.06, 0.07, 0.09)),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                )
                .padding([10, 24])
                .style(primary_cta_button(CinemaPalette::DARK))
                .on_press(HomeMessage::PromptAddDirectory(DirectoryKind::Video)),
            );

            actions = actions.push(
                button(
                    row![
                        icon(Icon::Photo, 14.0, Color::WHITE),
                        text("添加图片目录")
                            .size(14.0)
                            .font(font_semibold())
                            .color(Color::WHITE),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                )
                .padding([10, 20])
                .style(frosted_hero_button())
                .on_press(HomeMessage::PromptAddDirectory(DirectoryKind::Image)),
            );
        }

        actions = actions.push(
            button(
                row![
                    text("连接远程 NAS / Mac")
                        .size(13.5)
                        .font(font_medium())
                        .color(Color::from_rgba(1.0, 1.0, 1.0, 0.92)),
                    icon(Icon::ArrowUpRight, 12.0, Color::WHITE),
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            )
            .padding([10, 18])
            .style(frosted_hero_button())
            .on_press(HomeMessage::OpenServerSwitcher),
        );

        let foreground = column![
            space::vertical(),
            column![
                text("添加媒体目录")
                    .size(HERO_EMPTY_TITLE_SIZE)
                    .font(font_bold())
                    .color(Color::WHITE),
                actions,
            ]
            .spacing(16)
            .padding(Padding {
                top: 0.0,
                right: 48.0,
                bottom: 48.0,
                left: 48.0,
            }),
        ]
        .width(Length::Fill)
        .height(Length::Fixed(EMPTY_HERO_HEIGHT));

        stack![backdrop, leading, bottom, foreground]
            .width(Length::Fill)
            .height(Length::Fixed(EMPTY_HERO_HEIGHT))
            .into()
    }

    fn view_continue_watching_shelf<'a>(
        &'a self,
        palette: CinemaPalette,
        videos: &'a [VideoCard],
        is_local: bool,
    ) -> Element<'a, HomeMessage> {
        if videos.is_empty() {
            let header = section_header::<HomeMessage>(palette, "继续观看", None, None);
            let empty_strip = container(
                row![
                    icon(Icon::Play, 14.0, palette.ink_muted),
                    text("暂无播放记录")
                        .size(13.0)
                        .font(font_medium())
                        .color(palette.ink_muted),
                    space::horizontal(),
                ]
                .spacing(10)
                .align_y(Alignment::Center),
            )
            .padding([14, 16])
            .width(Length::Fill)
            .style(elevated_container(palette, RADIUS_MD));

            return column![header, empty_strip]
                .spacing(14)
                .width(Length::Fill)
                .into();
        }

        let cards = videos
            .iter()
            .map(|v| {
                self.render_video_card(palette, v, is_local, Some(v.resume_subtitle_text()))
            })
            .collect();

        let id = self.continue_rail_id.clone();
        horizontal_rail(
            palette,
            HorizontalRailProps::new(id.clone(), "继续观看")
                .action(SectionHeaderAction {
                    label: "查看全部".to_string(),
                    icon: Some(Icon::ArrowRight),
                    on_press: HomeMessage::OpenContinueWatchingLibrary,
                })
                .paddles(
                    HomeMessage::RailScrollLeft(id.clone()),
                    HomeMessage::RailScrollRight(id),
                ),
            cards,
        )
    }

    fn view_tonight_shelf(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, HomeMessage> {
        let cards = self
            .tonight_items
            .iter()
            .map(|item| self.render_video_card(palette, &item.video, is_local, None))
            .collect();

        let id = self.tonight_rail_id.clone();
        horizontal_rail(
            palette,
            HorizontalRailProps::new(id.clone(), "今晚看什么")
                .action(SectionHeaderAction {
                    label: if self.is_refreshing_tonight {
                        "刷新中…".to_string()
                    } else {
                        "换一批".to_string()
                    },
                    icon: Some(Icon::Refresh),
                    on_press: HomeMessage::RefreshTonight,
                })
                .paddles(
                    HomeMessage::RailScrollLeft(id.clone()),
                    HomeMessage::RailScrollRight(id),
                ),
            cards,
        )
    }

    fn view_video_shelf<'a>(
        &'a self,
        palette: CinemaPalette,
        rail_id: Id,
        title: &'a str,
        videos: &'a [VideoCard],
        action: Option<SectionHeaderAction<HomeMessage>>,
        is_local: bool,
    ) -> Element<'a, HomeMessage> {
        let cards = videos
            .iter()
            .map(|v| self.render_video_card(palette, v, is_local, None))
            .collect();

        let mut props = HorizontalRailProps::new(rail_id.clone(), title).paddles(
            HomeMessage::RailScrollLeft(rail_id.clone()),
            HomeMessage::RailScrollRight(rail_id),
        );
        if let Some(act) = action {
            props = props.action(act);
        }
        horizontal_rail(palette, props, cards)
    }

    fn view_recent_photos_shelf(&self, palette: CinemaPalette) -> Element<'_, HomeMessage> {
        let header = section_header(
            palette,
            "图库精选",
            None,
            Some(SectionHeaderAction {
                label: "打开图库".to_string(),
                icon: Some(Icon::Photo),
                on_press: HomeMessage::OpenPhotosSection,
            }),
        );

        let tiles: Vec<Element<'_, HomeMessage>> = self
            .recent_photos
            .iter()
            .take(6)
            .map(|img| {
                let thumb = self.images.get(&img.thumb_path());
                button(remote_image_box(
                    palette,
                    RemoteImageProps::new(thumb)
                        .width(Length::Fixed(204.0))
                        .height(Length::Fixed(150.0))
                        .border_radius(RADIUS_MD)
                        .content_fit(ContentFit::Cover)
                        .placeholder_icon(Icon::Photo, 22.0),
                ))
                .padding(0)
                .style(|_, _| button::Style::default())
                .on_press(HomeMessage::OpenPhotosSection)
                .into()
            })
            .collect();

        column![header, row(tiles).spacing(14).wrap().vertical_spacing(14)]
            .spacing(14)
            .width(Length::Fill)
            .into()
    }

    fn render_video_card<'a>(
        &'a self,
        palette: CinemaPalette,
        video: &VideoCard,
        is_local: bool,
        custom_subtitle: Option<String>,
    ) -> Element<'a, HomeMessage> {
        let hovered = self.hovered_video_id == Some(video.id);
        let menu_open = self.open_menu_video_id == Some(video.id);
        let props = video_card_to_props(
            video,
            &self.images,
            274.0,
            is_local,
            hovered,
            menu_open,
            custom_subtitle,
        );
        video_poster_card(
            palette,
            &props,
            VideoCardCallbacks {
                on_open_detail: Some(HomeMessage::OpenDetail(video.id)),
                on_play: Some(HomeMessage::PlayVideo {
                    id: video.id,
                    force_embedded: false,
                }),
                on_toggle_favorite: Some(HomeMessage::ToggleFavorite {
                    id: video.id,
                    next: !video.favorite,
                }),
                on_open_external: Some(HomeMessage::OpenExternal(video.id)),
                on_reveal: is_local.then_some(HomeMessage::RevealInExplorer(video.id)),
                on_analyze: Some(HomeMessage::AnalyzeVideo(video.id)),
                on_edit_tags: Some(HomeMessage::OpenTagEditor(video.id)),
                on_trash: Some(HomeMessage::RequestTrash(video.id)),
                on_hover_enter: Some(HomeMessage::CardHover(Some(video.id))),
                on_hover_exit: Some(HomeMessage::CardHover(None)),
                on_toggle_menu: Some(HomeMessage::CardToggleMenu(video.id)),
            },
        )
    }
}

fn hero_subtitle_line(video: &VideoCard, is_resumable: bool) -> String {
    let mut parts = Vec::new();
    if video.year > 0 {
        parts.push(video.year.to_string());
    }
    let clean_tags = video.clean_display_tags();
    if !clean_tags.is_empty() {
        parts.push(
            clean_tags
                .into_iter()
                .take(3)
                .map(|t| t.name.as_str())
                .collect::<Vec<_>>()
                .join(" / "),
        );
    }
    let badge = video.resolution_badge();
    if !badge.is_empty() {
        parts.push(badge.to_string());
    }
    if video.duration > 0.0 {
        parts.push(video.formatted_duration());
    }
    if video.rating > 0.0 {
        parts.push(format!("★ {:.1}", video.rating));
    }
    if is_resumable {
        parts.push(format!("已观看至 {}", format_duration(video.watch_position)));
    }
    parts.join(" · ")
}

fn atmospheric_backdrop<'a, M: 'a>(height: f32) -> Element<'a, M> {
    let grad = Gradient::Linear(Linear::new(Radians(2.4)).add_stops([
        ColorStop {
            offset: 0.0,
            color: Color::from_rgb(0.06, 0.11, 0.18),
        },
        ColorStop {
            offset: 0.42,
            color: Color::from_rgb(0.14, 0.16, 0.24),
        },
        ColorStop {
            offset: 0.72,
            color: with_alpha(Color::from_rgb(0.24, 0.15, 0.18), 1.0),
        },
        ColorStop {
            offset: 1.0,
            color: Color::from_rgb(0.06, 0.07, 0.10),
        },
    ]));
    container(space::horizontal())
        .width(Length::Fill)
        .height(Length::Fixed(height))
        .style(move |_| container::Style {
            background: Some(Background::Gradient(grad)),
            ..Default::default()
        })
        .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_video(id: u64, title: &str) -> VideoCard {
        VideoCard {
            id,
            title: title.to_string(),
            ..Default::default()
        }
    }

    #[test]
    fn build_hero_slides_deduplicates_in_starveil_priority_order_and_caps_at_six() {
        let home = HomeResponse {
            continue_watching: vec![mk_video(1, "CW1"), mk_video(2, "CW2")],
            tonight: vec![
                TonightItem {
                    video: mk_video(2, "CW2 dup"),
                    reasons: vec![],
                },
                TonightItem {
                    video: mk_video(3, "Tonight1"),
                    reasons: vec![],
                },
            ],
            hero: Some(mk_video(4, "Hero1")),
            recently_added: vec![
                mk_video(1, "CW1 dup"),
                mk_video(5, "Recent1"),
                mk_video(6, "Recent2"),
                mk_video(7, "Recent3 overflow"),
            ],
            ..Default::default()
        };

        let slides = build_hero_slides(&home, &home.tonight);
        let ids: Vec<u64> = slides.iter().map(|v| v.id).collect();
        assert_eq!(ids, vec![1, 2, 3, 4, 5, 6]);
    }
}
