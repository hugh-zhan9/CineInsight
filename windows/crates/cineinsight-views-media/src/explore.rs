use cineinsight_core::models::{
    ExploreCard, ExploreResult, ImageCard, PatchImageRequest, PatchVideoRequest, ShortFeedItem,
    ShortFeedScope,
};
use cineinsight_core::{ApiClient, ApiError};
use cineinsight_ui::components::{
    empty_state, remote_image_box, EmptyStateAction, EmptyStateProps, RemoteImageProps,
};
use cineinsight_ui::icons::{icon, Icon};
use cineinsight_ui::intent::{AppIntent, PlayerLaunchRequest};
use cineinsight_ui::theme::{
    canvas_container, card_bottom_scrim, coral_cta_button, font_bold, font_medium, font_semibold,
    hairline_rule, meta_badge_container, pill_button, primary_cta_button, scrollable_style,
    with_alpha, CinemaPalette, CARD_TITLE_SIZE, METADATA_SIZE, RADIUS_LG, RADIUS_MD, RADIUS_PILL,
    SECTION_TITLE_SIZE,
};
use iced::border::Border;
use iced::keyboard;
use iced::widget::scrollable::{Direction, Scrollbar};
use iced::widget::{
    button, column, container, image, mouse_area, row, rule, scrollable, space, stack, text,
};
use iced::{Alignment, Background, Color, ContentFit, Element, Length, Padding, Shadow, Task, Vector};

use crate::image_store::{error_to_intents, ImageStore};
use crate::photo_viewer::{PhotoViewerMessage, PhotoViewerState};

pub const SHORT_FEED_MAX_EXCLUDE: usize = 40;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum ExploreModeTab {
    #[default]
    Gallery,
    ShortFeed,
}

impl ExploreModeTab {
    pub const ALL: [ExploreModeTab; 2] = [ExploreModeTab::Gallery, ExploreModeTab::ShortFeed];

    pub fn label(self) -> &'static str {
        match self {
            Self::Gallery => "画廊发现",
            Self::ShortFeed => "随心连播",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum ExploreScopeOption {
    #[default]
    All,
    Video,
    Image,
    Favorites,
}

impl ExploreScopeOption {
    pub const ALL: [ExploreScopeOption; 4] = [
        ExploreScopeOption::All,
        ExploreScopeOption::Video,
        ExploreScopeOption::Image,
        ExploreScopeOption::Favorites,
    ];

    pub fn api_value(self) -> &'static str {
        match self {
            Self::All => "all",
            Self::Video => "video",
            Self::Image => "image",
            Self::Favorites => "favorites",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::All => "全部",
            Self::Video => "视频",
            Self::Image => "照片",
            Self::Favorites => "收藏",
        }
    }
}

/// Ring history tracking recently shown Short Feed item keys (max 40 excluded per request)
/// with automatic reset upon pool exhaustion matching `ExploreView.swift:410`.
#[derive(Debug, Clone, Default)]
pub struct ShortFeedHistory {
    seen_keys: Vec<String>,
}

impl ShortFeedHistory {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn record(&mut self, key: String) {
        if key.is_empty() {
            return;
        }
        self.seen_keys.push(key);
        if self.seen_keys.len() > SHORT_FEED_MAX_EXCLUDE {
            let excess = self.seen_keys.len() - SHORT_FEED_MAX_EXCLUDE;
            self.seen_keys.drain(..excess);
        }
    }

    pub fn exclude_list(&self) -> Vec<String> {
        let len = self.seen_keys.len();
        let start = len.saturating_sub(SHORT_FEED_MAX_EXCLUDE);
        self.seen_keys[start..].to_vec()
    }

    pub fn is_empty(&self) -> bool {
        self.seen_keys.is_empty()
    }

    pub fn clear(&mut self) {
        self.seen_keys.clear();
    }
}

#[derive(Debug, Clone)]
pub enum ExploreMessage {
    SetMode(ExploreModeTab),
    SetGalleryScope(ExploreScopeOption),
    GalleryLoaded(Result<ExploreResult, ApiError>),
    AdvanceGallery,
    ReshuffleGallery,
    GalleryHover(Option<String>),
    GalleryTapItem(String),
    GalleryPlayItem(String),
    ShortFeedScopesLoaded(Result<Vec<ShortFeedScope>, ApiError>),
    SelectFeedScope(String),
    LoadNextShortFeed,
    ShortFeedLoaded {
        was_reset_retry: bool,
        result: Result<ShortFeedItem, ApiError>,
    },
    ShortFeedPlay,
    ShortFeedOpenDetail,
    ShortFeedToggleFavorite,
    ShortFeedFavoriteFinished(Result<bool, ApiError>),
    PhotoViewer(PhotoViewerMessage),
    ImageLoaded(String, Option<image::Handle>),
}

pub struct ExploreState {
    pub mode: ExploreModeTab,
    pub scope: ExploreScopeOption,
    pub explore_result: Option<ExploreResult>,
    pub is_loading_gallery: bool,
    pub error_message: Option<String>,
    hovered_gallery_key: Option<String>,

    pub feed_scopes: Vec<ShortFeedScope>,
    pub selected_feed_scope: String,
    pub current_feed_item: Option<ShortFeedItem>,
    pub feed_history: ShortFeedHistory,
    pub is_loading_feed: bool,

    pub photo_viewer: Option<PhotoViewerState>,
    images: ImageStore,
}

impl Default for ExploreState {
    fn default() -> Self {
        Self::new()
    }
}

impl ExploreState {
    pub fn new() -> Self {
        Self {
            mode: ExploreModeTab::Gallery,
            scope: ExploreScopeOption::All,
            explore_result: None,
            is_loading_gallery: false,
            error_message: None,
            hovered_gallery_key: None,
            feed_scopes: Vec::new(),
            selected_feed_scope: String::new(),
            current_feed_item: None,
            feed_history: ShortFeedHistory::new(),
            is_loading_feed: false,
            photo_viewer: None,
            images: ImageStore::new(),
        }
    }

    pub fn load_initial(&mut self, api: &ApiClient) -> Task<ExploreMessage> {
        let g = self.load_gallery(api);
        let api_scopes = api.clone();
        let scopes_task = Task::perform(
            async move { api_scopes.fetch_short_feed_scopes("all").await },
            ExploreMessage::ShortFeedScopesLoaded,
        );
        Task::batch([g, scopes_task])
    }

    pub fn refresh_on_media_state(&mut self, api: &ApiClient) -> Task<ExploreMessage> {
        if self.mode == ExploreModeTab::Gallery {
            self.load_gallery(api)
        } else {
            Task::none()
        }
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.explore_result = None;
        self.error_message = None;
        self.hovered_gallery_key = None;
        self.feed_scopes.clear();
        self.selected_feed_scope.clear();
        self.current_feed_item = None;
        self.feed_history.clear();
        self.photo_viewer = None;
        self.images.clear();
    }

    pub fn handle_keyboard_event(&self, event: &keyboard::Event) -> Option<ExploreMessage> {
        self.photo_viewer
            .as_ref()?
            .handle_keyboard_event(event)
            .map(ExploreMessage::PhotoViewer)
    }

    fn load_gallery(&mut self, api: &ApiClient) -> Task<ExploreMessage> {
        self.is_loading_gallery = true;
        let scope = self.scope.api_value().to_string();
        let api = api.clone();
        Task::perform(
            async move { api.open_explore(&scope).await },
            ExploreMessage::GalleryLoaded,
        )
    }

    fn fetch_next_short_feed(
        &mut self,
        api: &ApiClient,
        was_reset_retry: bool,
    ) -> Task<ExploreMessage> {
        self.is_loading_feed = true;
        let scope = self.selected_feed_scope.clone();
        let exclude = self.feed_history.exclude_list();
        let api = api.clone();
        Task::perform(
            async move { api.fetch_short_feed_next(&scope, "all", &exclude).await },
            move |result| ExploreMessage::ShortFeedLoaded {
                was_reset_retry,
                result,
            },
        )
    }

    pub fn update(
        &mut self,
        msg: ExploreMessage,
        api: &ApiClient,
    ) -> (Task<ExploreMessage>, Vec<AppIntent>) {
        match msg {
            ExploreMessage::SetMode(mode) => {
                self.mode = mode;
                if mode == ExploreModeTab::ShortFeed && self.current_feed_item.is_none() {
                    return (self.fetch_next_short_feed(api, false), Vec::new());
                }
                (Task::none(), Vec::new())
            }
            ExploreMessage::SetGalleryScope(scope) => {
                self.scope = scope;
                (self.load_gallery(api), Vec::new())
            }
            ExploreMessage::GalleryLoaded(res) => {
                self.is_loading_gallery = false;
                match res {
                    Ok(data) => {
                        let paths: Vec<String> = data
                            .items
                            .iter()
                            .map(|item| item.effective_thumb_path())
                            .collect();
                        self.explore_result = Some(data);
                        self.error_message = None;
                        let task = self
                            .images
                            .request_many(api, paths, ExploreMessage::ImageLoaded);
                        (task, Vec::new())
                    }
                    Err(err) => {
                        self.error_message = Some(err.to_string());
                        (Task::none(), error_to_intents(&err))
                    }
                }
            }
            ExploreMessage::AdvanceGallery => {
                self.is_loading_gallery = true;
                let scope = self.scope.api_value().to_string();
                let keys: Vec<String> = self
                    .explore_result
                    .as_ref()
                    .map(|r| r.items.iter().map(|i| i.item_key.clone()).collect())
                    .unwrap_or_default();
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.update_explore(&scope, "advance", &keys).await },
                        ExploreMessage::GalleryLoaded,
                    ),
                    Vec::new(),
                )
            }
            ExploreMessage::ReshuffleGallery => {
                self.is_loading_gallery = true;
                let scope = self.scope.api_value().to_string();
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.update_explore(&scope, "reshuffle", &[]).await },
                        ExploreMessage::GalleryLoaded,
                    ),
                    Vec::new(),
                )
            }
            ExploreMessage::GalleryHover(key) => {
                self.hovered_gallery_key = key;
                (Task::none(), Vec::new())
            }
            ExploreMessage::GalleryTapItem(item_key) => {
                let Some(item) = self
                    .explore_result
                    .as_ref()
                    .and_then(|r| r.items.iter().find(|i| i.item_key == item_key))
                    .cloned()
                else {
                    return (Task::none(), Vec::new());
                };
                if item.kind == "video" {
                    (Task::none(), vec![AppIntent::OpenVideoDetail(item.item_id)])
                } else {
                    let photo_cards: Vec<ImageCard> = self
                        .explore_result
                        .as_ref()
                        .map(|r| {
                            r.items
                                .iter()
                                .filter(|i| i.kind == "image")
                                .map(|i| ImageCard {
                                    id: i.item_id,
                                    name: i.clean_title(),
                                    width: i.width,
                                    height: i.height,
                                    favorite: i.is_favorite,
                                    ..Default::default()
                                })
                                .collect()
                        })
                        .unwrap_or_default();
                    let idx = photo_cards
                        .iter()
                        .position(|p| p.id == item.item_id)
                        .unwrap_or(0);
                    let (viewer, task) = PhotoViewerState::open(photo_cards, idx, api);
                    self.photo_viewer = Some(viewer);
                    (task.map(ExploreMessage::PhotoViewer), Vec::new())
                }
            }
            ExploreMessage::GalleryPlayItem(item_key) => {
                let Some(item) = self
                    .explore_result
                    .as_ref()
                    .and_then(|r| r.items.iter().find(|i| i.item_key == item_key))
                else {
                    return (Task::none(), Vec::new());
                };
                if item.kind != "video" {
                    return (Task::none(), Vec::new());
                }
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: item.item_id,
                        title: item.clean_title(),
                        start_seconds: 0.0,
                        duration: item.duration,
                        source_version: String::new(),
                        force_embedded: false,
                    })],
                )
            }
            ExploreMessage::ShortFeedScopesLoaded(res) => {
                if let Ok(scopes) = res {
                    self.feed_scopes = scopes;
                }
                (Task::none(), Vec::new())
            }
            ExploreMessage::SelectFeedScope(scope_key) => {
                self.selected_feed_scope = scope_key;
                self.feed_history.clear();
                (self.fetch_next_short_feed(api, false), Vec::new())
            }
            ExploreMessage::LoadNextShortFeed => (self.fetch_next_short_feed(api, false), Vec::new()),
            ExploreMessage::ShortFeedLoaded {
                was_reset_retry,
                result,
            } => {
                self.is_loading_feed = false;
                match result {
                    Ok(item) => {
                        let img_path = if item.kind == "image" {
                            item.effective_media_path()
                        } else {
                            item.effective_thumb_path()
                        };
                        self.feed_history.record(item.item_key.clone());
                        self.current_feed_item = Some(item);
                        let img_task =
                            self.images
                                .request(api, img_path, ExploreMessage::ImageLoaded);
                        (img_task, Vec::new())
                    }
                    Err(err) => {
                        if err.is_auth_required() {
                            return (Task::none(), error_to_intents(&err));
                        }
                        if !was_reset_retry && !self.feed_history.is_empty() {
                            self.feed_history.clear();
                            return (self.fetch_next_short_feed(api, true), Vec::new());
                        }
                        self.current_feed_item = None;
                        (Task::none(), Vec::new())
                    }
                }
            }
            ExploreMessage::ShortFeedPlay => {
                let Some(item) = &self.current_feed_item else {
                    return (Task::none(), Vec::new());
                };
                if item.kind != "video" {
                    return (Task::none(), Vec::new());
                }
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: item.item_id,
                        title: item.clean_title(),
                        start_seconds: 0.0,
                        duration: item.duration,
                        source_version: String::new(),
                        force_embedded: true,
                    })],
                )
            }
            ExploreMessage::ShortFeedOpenDetail => {
                let Some(item) = &self.current_feed_item else {
                    return (Task::none(), Vec::new());
                };
                if item.kind == "video" {
                    (Task::none(), vec![AppIntent::OpenVideoDetail(item.item_id)])
                } else {
                    (Task::none(), Vec::new())
                }
            }
            ExploreMessage::ShortFeedToggleFavorite => {
                let Some(item) = self.current_feed_item.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let next = !item.is_favorite;
                let id = item.item_id;
                let kind = item.kind.clone();
                item.is_favorite = next;
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        if kind == "video" {
                            let patch = PatchVideoRequest {
                                favorite: Some(next),
                                ..Default::default()
                            };
                            api.patch_video(id, &patch).await.map(|()| next)
                        } else {
                            let patch = PatchImageRequest {
                                favorite: Some(next),
                                ..Default::default()
                            };
                            api.patch_image(id, &patch).await.map(|()| next)
                        }
                    },
                    ExploreMessage::ShortFeedFavoriteFinished,
                );
                (task, Vec::new())
            }
            ExploreMessage::ShortFeedFavoriteFinished(res) => match res {
                Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                Err(err) => {
                    if let Some(item) = self.current_feed_item.as_mut() {
                        item.is_favorite = !item.is_favorite;
                    }
                    (Task::none(), error_to_intents(&err))
                }
            },
            ExploreMessage::PhotoViewer(pv_msg) => {
                let Some(viewer) = self.photo_viewer.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let out = viewer.update(pv_msg, api);
                if out.closed {
                    self.photo_viewer = None;
                }
                let mut tasks = vec![out.task.map(ExploreMessage::PhotoViewer)];
                if out.mutated {
                    self.images.clear();
                    tasks.push(self.load_gallery(api));
                }
                (Task::batch(tasks), out.intents)
            }
            ExploreMessage::ImageLoaded(path, handle) => {
                self.images.on_loaded(path, handle);
                (Task::none(), Vec::new())
            }
        }
    }

    pub fn view(&self, palette: CinemaPalette, _is_local: bool) -> Element<'_, ExploreMessage> {
        if let Some(viewer) = &self.photo_viewer {
            return viewer.view(palette).map(ExploreMessage::PhotoViewer);
        }

        let body = match self.mode {
            ExploreModeTab::Gallery => self.view_gallery_content(palette),
            ExploreModeTab::ShortFeed => self.view_short_feed_content(palette),
        };

        container(
            column![
                self.view_top_filter_bar(palette),
                rule::horizontal(1).style(hairline_rule(palette)),
                body,
            ]
            .width(Length::Fill)
            .height(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(canvas_container(palette))
        .into()
    }

    fn view_top_filter_bar(&self, palette: CinemaPalette) -> Element<'_, ExploreMessage> {
        let mut bar = row![].spacing(12).align_y(Alignment::Center);

        // Mode switcher pills
        let mut modes = row![].spacing(4).align_y(Alignment::Center);
        for tab in ExploreModeTab::ALL {
            let active = self.mode == tab;
            modes = modes.push(
                button(
                    text(tab.label())
                        .size(12.5)
                        .font(if active { font_semibold() } else { font_medium() }),
                )
                .padding([6, 13])
                .style(pill_button(palette, active))
                .on_press(ExploreMessage::SetMode(tab)),
            );
        }
        bar = bar.push(modes);
        bar = bar.push(
            container(rule::vertical(1).style(hairline_rule(palette))).height(Length::Fixed(18.0)),
        );

        match self.mode {
            ExploreModeTab::Gallery => {
                for opt in ExploreScopeOption::ALL {
                    let active = self.scope == opt;
                    bar = bar.push(
                        button(
                            text(opt.label())
                                .size(12.5)
                                .font(if active { font_semibold() } else { font_medium() })
                                .color(if active {
                                    palette.coral_bright
                                } else {
                                    palette.ink_secondary
                                }),
                        )
                        .padding([5, 12])
                        .style(move |_, _| button::Style {
                            background: if active {
                                Some(Background::Color(with_alpha(palette.coral, 0.14)))
                            } else {
                                None
                            },
                            text_color: if active {
                                palette.coral_bright
                            } else {
                                palette.ink_secondary
                            },
                            border: Border {
                                radius: RADIUS_PILL.into(),
                                ..Default::default()
                            },
                            ..Default::default()
                        })
                        .on_press(ExploreMessage::SetGalleryScope(opt)),
                    );
                }

                bar = bar.push(space::horizontal());

                if let Some(res) = &self.explore_result {
                    bar = bar.push(
                        text(format!("本轮剩余 {} / {}", res.remaining, res.total))
                            .size(METADATA_SIZE)
                            .font(font_medium())
                            .color(palette.ink_secondary),
                    );
                }

                bar = bar.push(
                    button(
                        row![
                            icon(Icon::Shuffle, 12.0, palette.ink_primary),
                            text("换一批").size(12.0).font(font_medium()),
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                    )
                    .padding([6, 12])
                    .style(pill_button(palette, false))
                    .on_press(ExploreMessage::AdvanceGallery),
                );

                bar = bar.push(
                    button(
                        row![
                            icon(Icon::Refresh, 12.0, palette.ink_primary),
                            text("新一轮").size(12.0).font(font_medium()),
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                    )
                    .padding([6, 12])
                    .style(pill_button(palette, false))
                    .on_press(ExploreMessage::ReshuffleGallery),
                );
            }
            ExploreModeTab::ShortFeed => {
                let mut scope_row = row![button(
                    text("全库随机")
                        .size(12.5)
                        .font(if self.selected_feed_scope.is_empty() {
                            font_semibold()
                        } else {
                            font_medium()
                        }),
                )
                .padding([6, 12])
                .style(pill_button(palette, self.selected_feed_scope.is_empty()))
                .on_press(ExploreMessage::SelectFeedScope(String::new()))]
                .spacing(8)
                .align_y(Alignment::Center);

                for sc in &self.feed_scopes {
                    let active = self.selected_feed_scope == sc.key;
                    scope_row = scope_row.push(
                        button(
                            text(format!("{} ({})", sc.name, sc.count))
                                .size(12.5)
                                .font(if active { font_semibold() } else { font_medium() }),
                        )
                        .padding([6, 12])
                        .style(pill_button(palette, active))
                        .on_press(ExploreMessage::SelectFeedScope(sc.key.clone())),
                    );
                }

                let scope_scroller = scrollable(scope_row)
                    .direction(Direction::Horizontal(
                        Scrollbar::new().width(3).scroller_width(3),
                    ))
                    .width(Length::Fill)
                    .style(scrollable_style(palette));

                bar = bar.push(scope_scroller);

                bar = bar.push(
                    button(
                        row![
                            icon(Icon::ArrowRight, 12.0, palette.ink_primary),
                            text("下一条").size(12.0).font(font_medium()),
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                    )
                    .padding([6, 12])
                    .style(pill_button(palette, false))
                    .on_press(ExploreMessage::LoadNextShortFeed),
                );
            }
        }

        container(bar)
            .width(Length::Fill)
            .padding([12, 32])
            .style(canvas_container(palette))
            .into()
    }

    fn view_gallery_content(&self, palette: CinemaPalette) -> Element<'_, ExploreMessage> {
        if self.is_loading_gallery && self.explore_result.is_none() {
            return container(text("正在探索片库…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }

        let Some(items) = self
            .explore_result
            .as_ref()
            .map(|r| r.items.as_slice())
            .filter(|list| !list.is_empty())
        else {
            let props = EmptyStateProps::new(Icon::Sparkles, "暂无可探索内容")
                .message(self.error_message.clone().unwrap_or_default())
                .action(
                    EmptyStateAction::primary("重新随机", ExploreMessage::ReshuffleGallery)
                        .with_icon(Icon::Refresh),
                );
            return container(empty_state(palette, props))
                .width(Length::Fill)
                .height(Length::Fill)
                .into();
        };

        let tiles: Vec<Element<'_, ExploreMessage>> = items
            .iter()
            .map(|item| self.view_gallery_tile(palette, item))
            .collect();

        let advance_cta = button(
            row![
                icon(Icon::Shuffle, 13.5, Color::WHITE),
                text("换一批").size(13.5).font(font_semibold()),
            ]
            .spacing(6)
            .align_y(Alignment::Center),
        )
        .padding([10, 22])
        .style(coral_cta_button(palette))
        .on_press(ExploreMessage::AdvanceGallery);

        let content = column![
            row(tiles).spacing(18).wrap().vertical_spacing(18),
            container(advance_cta)
                .width(Length::Fill)
                .center_x(Length::Fill)
                .padding(Padding {
                    top: 6.0,
                    bottom: 24.0,
                    ..Padding::ZERO
                }),
        ]
        .spacing(22)
        .padding([22, 28])
        .width(Length::Fill);

        scrollable(content)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
    }

    fn view_gallery_tile<'a>(
        &'a self,
        palette: CinemaPalette,
        item: &'a ExploreCard,
    ) -> Element<'a, ExploreMessage> {
        let card_w = 256.0;
        let card_h = 144.0;
        let hovered = self.hovered_gallery_key.as_deref() == Some(item.item_key.as_str());
        let is_video = item.kind == "video";

        let img = remote_image_box(
            palette,
            RemoteImageProps::new(self.images.get(&item.effective_thumb_path()))
                .width(Length::Fixed(card_w))
                .height(Length::Fixed(card_h))
                .border_radius(RADIUS_MD)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(if is_video { Icon::Film } else { Icon::Photo }, 22.0),
        );

        let scrim = container(space::horizontal())
            .width(Length::Fixed(card_w))
            .height(Length::Fixed(card_h))
            .style(|_| container::Style {
                background: Some(Background::Gradient(card_bottom_scrim())),
                border: Border {
                    radius: RADIUS_MD.into(),
                    ..Default::default()
                },
                ..Default::default()
            });

        let mut bottom_badges = row![].spacing(6).align_y(Alignment::Center);
        if !is_video {
            bottom_badges = bottom_badges.push(
                container(text("照片").size(10.5).font(font_semibold()))
                    .padding([2, 7])
                    .style(meta_badge_container(false)),
            );
        }
        bottom_badges = bottom_badges.push(space::horizontal());
        if is_video && item.duration > 0.0 {
            bottom_badges = bottom_badges.push(
                container(
                    text(item.formatted_duration())
                        .size(11.0)
                        .font(font_medium())
                        .color(Color::from_rgba(1.0, 1.0, 1.0, 0.92)),
                )
                .padding([2, 6])
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.62))),
                    border: Border {
                        radius: 5.0.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
            );
        }

        let mut layers = stack![img, scrim];
        if hovered && is_video {
            let play_btn = button(
                container(icon(Icon::Play, 15.0, Color::BLACK))
                    .width(Length::Fixed(42.0))
                    .height(Length::Fixed(42.0))
                    .center_x(Length::Fixed(42.0))
                    .center_y(Length::Fixed(42.0)),
            )
            .padding(0)
            .style(|_, _| button::Style {
                background: Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, 0.95))),
                text_color: Color::BLACK,
                border: Border {
                    radius: RADIUS_PILL.into(),
                    ..Default::default()
                },
                shadow: Shadow {
                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.42),
                    offset: Vector::new(0.0, 3.0),
                    blur_radius: 10.0,
                },
                ..Default::default()
            })
            .on_press(ExploreMessage::GalleryPlayItem(item.item_key.clone()));

            layers = layers.push(
                container(play_btn)
                    .width(Length::Fixed(card_w))
                    .height(Length::Fixed(card_h))
                    .center_x(Length::Fixed(card_w))
                    .center_y(Length::Fixed(card_h))
                    .style(|_| container::Style {
                        background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.24))),
                        border: Border {
                            radius: RADIUS_MD.into(),
                            ..Default::default()
                        },
                        ..Default::default()
                    }),
            );
        }

        layers = layers.push(
            container(column![space::vertical(), bottom_badges].padding(8))
                .width(Length::Fixed(card_w))
                .height(Length::Fixed(card_h)),
        );

        let frame = container(layers)
            .width(Length::Fixed(card_w))
            .height(Length::Fixed(card_h))
            .clip(true)
            .style(move |_| container::Style {
                border: Border {
                    color: if hovered {
                        palette.hairline_bright
                    } else {
                        palette.hairline
                    },
                    width: 1.0,
                    radius: RADIUS_MD.into(),
                },
                ..Default::default()
            });

        let body = column![
            frame,
            container(
                text(item.clean_title())
                    .size(CARD_TITLE_SIZE - 0.5)
                    .font(font_semibold())
                    .color(palette.ink_primary)
                    .wrapping(text::Wrapping::None),
            )
            .width(Length::Fixed(card_w))
            .clip(true),
        ]
        .spacing(8)
        .width(Length::Fixed(card_w));

        mouse_area(body)
            .on_press(ExploreMessage::GalleryTapItem(item.item_key.clone()))
            .on_enter(ExploreMessage::GalleryHover(Some(item.item_key.clone())))
            .on_exit(ExploreMessage::GalleryHover(None))
            .into()
    }

    fn view_short_feed_content(&self, palette: CinemaPalette) -> Element<'_, ExploreMessage> {
        if self.is_loading_feed && self.current_feed_item.is_none() {
            return container(text("正在抽取…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }

        let Some(item) = &self.current_feed_item else {
            let props = EmptyStateProps::new(Icon::Film, "暂无更多推荐").action(
                EmptyStateAction::primary("重新抽取", ExploreMessage::LoadNextShortFeed)
                    .with_icon(Icon::Refresh),
            );
            return container(empty_state(palette, props))
                .width(Length::Fill)
                .height(Length::Fill)
                .into();
        };

        let is_video = item.kind == "video";
        let media_path = if is_video {
            item.effective_thumb_path()
        } else {
            item.effective_media_path()
        };

        let img = remote_image_box(
            palette,
            RemoteImageProps::new(self.images.get(&media_path))
                .width(Length::Fixed(840.0))
                .height(Length::Fixed(460.0))
                .border_radius(RADIUS_LG)
                .content_fit(ContentFit::Contain)
                .placeholder_icon(if is_video { Icon::Film } else { Icon::Photo }, 32.0),
        );

        let mut stage_layers = stack![container(img)
            .width(Length::Fixed(840.0))
            .height(Length::Fixed(460.0))
            .style(|_| container::Style {
                background: Some(Background::Color(Color::BLACK)),
                border: Border {
                    radius: RADIUS_LG.into(),
                    ..Default::default()
                },
                ..Default::default()
            })];

        if is_video {
            let play_center = button(
                container(icon(Icon::Play, 22.0, Color::BLACK))
                    .width(Length::Fixed(58.0))
                    .height(Length::Fixed(58.0))
                    .center_x(Length::Fixed(58.0))
                    .center_y(Length::Fixed(58.0)),
            )
            .padding(0)
            .style(|_, _| button::Style {
                background: Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, 0.95))),
                text_color: Color::BLACK,
                border: Border {
                    radius: RADIUS_PILL.into(),
                    ..Default::default()
                },
                shadow: Shadow {
                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.45),
                    offset: Vector::new(0.0, 4.0),
                    blur_radius: 14.0,
                },
                ..Default::default()
            })
            .on_press(ExploreMessage::ShortFeedPlay);

            stage_layers = stage_layers.push(
                container(play_center)
                    .width(Length::Fixed(840.0))
                    .height(Length::Fixed(460.0))
                    .center_x(Length::Fixed(840.0))
                    .center_y(Length::Fixed(460.0)),
            );
        }

        let stage_box = container(stage_layers)
            .clip(true)
            .style(move |_| container::Style {
                border: Border {
                    color: palette.hairline_bright,
                    width: 1.0,
                    radius: RADIUS_LG.into(),
                },
                ..Default::default()
            });

        let mut actions = row![].spacing(12).align_y(Alignment::Center);
        if is_video {
            actions = actions.push(
                button(
                    row![
                        icon(Icon::Play, 13.0, palette.primary_button_ink),
                        text("播放").size(13.5).font(font_bold()),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                )
                .padding([9, 18])
                .style(primary_cta_button(palette))
                .on_press(ExploreMessage::ShortFeedPlay),
            );
            actions = actions.push(
                button(
                    row![
                        icon(Icon::Film, 13.0, palette.ink_primary),
                        text("详情").size(13.0).font(font_medium()),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                )
                .padding([9, 14])
                .style(pill_button(palette, false))
                .on_press(ExploreMessage::ShortFeedOpenDetail),
            );
        }

        let fav_glyph = if item.is_favorite {
            Icon::HeartFilled
        } else {
            Icon::Heart
        };
        let fav_tint = if item.is_favorite {
            palette.crimson
        } else {
            palette.ink_primary
        };
        actions = actions.push(
            button(
                row![
                    icon(fav_glyph, 13.0, fav_tint),
                    text(if item.is_favorite { "已收藏" } else { "收藏" })
                        .size(13.0)
                        .font(font_medium())
                        .color(fav_tint),
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            )
            .padding([9, 14])
            .style(pill_button(palette, false))
            .on_press(ExploreMessage::ShortFeedToggleFavorite),
        );

        let mut next_btn = button(
            row![
                icon(Icon::ArrowRight, 13.0, palette.coral_bright),
                text(if self.is_loading_feed {
                    "抽取中…"
                } else {
                    "下一条"
                })
                .size(13.5)
                .font(font_semibold())
                .color(palette.coral_bright),
            ]
            .spacing(6)
            .align_y(Alignment::Center),
        )
        .padding([9, 16])
        .style(move |_, status| {
            let alpha = match status {
                button::Status::Hovered => 0.24,
                _ => 0.15,
            };
            button::Style {
                background: Some(Background::Color(with_alpha(palette.coral, alpha))),
                text_color: palette.coral_bright,
                border: Border {
                    radius: RADIUS_PILL.into(),
                    ..Default::default()
                },
                ..Default::default()
            }
        });
        if !self.is_loading_feed {
            next_btn = next_btn.on_press(ExploreMessage::LoadNextShortFeed);
        }
        actions = actions.push(next_btn);

        container(
            column![
                stage_box,
                column![
                    text(item.clean_title())
                        .size(SECTION_TITLE_SIZE)
                        .font(font_bold())
                        .color(palette.ink_primary),
                    actions,
                ]
                .spacing(12)
                .align_x(Alignment::Center),
            ]
            .spacing(20)
            .align_x(Alignment::Center)
            .padding(24),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .center_x(Length::Fill)
        .center_y(Length::Fill)
        .into()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn short_feed_history_caps_at_40_and_resets_cleanly() {
        let mut h = ShortFeedHistory::new();
        assert!(h.is_empty());
        for i in 1..=55 {
            h.record(format!("video:{i}"));
        }
        let ex = h.exclude_list();
        assert_eq!(ex.len(), SHORT_FEED_MAX_EXCLUDE);
        assert_eq!(ex.first().map(String::as_str), Some("video:16"));
        assert_eq!(ex.last().map(String::as_str), Some("video:55"));

        h.clear();
        assert!(h.is_empty());
        assert!(h.exclude_list().is_empty());
    }
}
