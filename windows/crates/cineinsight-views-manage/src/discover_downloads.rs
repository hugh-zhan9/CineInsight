use std::collections::BTreeSet;
use std::fmt;
use std::time::Duration;

use chrono::Datelike;
use cineinsight_core::models::{
    BrowserDownloadItem, BtResourceDetail, BtSearchResult, BtStatusResponse, BtTaskItem,
    DownloadsResponse, MovieChartItem, MovieChartsResponse, WatchedMovieYearGroup, WatchlistItem,
    WatchlistKindOption,
};
use cineinsight_core::ApiClient;
use cineinsight_ui::{
    capsule_text_input_style, card_container, coral_cta_button, coral_pill_button, danger_button,
    detect_av_code, elevated_container, empty_state, font_bold, font_medium, font_semibold,
    hairline_rule, icon, modal_container, modal_overlay, pill_button, progress_bar_style,
    rating_badge_container, remote_image_box, scrollable_style, section_header, short_date,
    with_alpha, AppIntent, CinemaPalette, EmptyStateAction, EmptyStateProps, Icon,
    RemoteImageProps, ToastLevel, CAPTION_SIZE, CARD_TITLE_SIZE, METADATA_SIZE, RADIUS_MD,
    RADIUS_PILL, RADIUS_SM, SHEET_TITLE_SIZE,
};
use iced::border::Border;
use iced::widget::{
    button, checkbox, column, container, image, pick_list, progress_bar, row, rule, scrollable,
    space, stack, text, text_input,
};
use iced::{Alignment, Background, Color, ContentFit, Element, Length, Subscription, Task};

use crate::image_store::ImageStore;

/// Normalizes download progress returned by backend (`0.0..=1.0` ratio OR `0.0..=100.0` percentage)
/// into a safe `0.0..=1.0` `f32` for progress bars.
pub fn normalize_download_progress(raw: f64) -> f32 {
    if !raw.is_finite() || raw <= 0.0 {
        return 0.0;
    }
    let normalized = if raw > 1.0 { raw / 100.0 } else { raw };
    (normalized as f32).clamp(0.0, 1.0)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum DiscoverSubTab {
    #[default]
    Charts,
    Watchlist,
    Watched,
    BtSearch,
    Downloads,
}

impl DiscoverSubTab {
    pub const ALL: [Self; 5] = [
        Self::Charts,
        Self::Watchlist,
        Self::Watched,
        Self::BtSearch,
        Self::Downloads,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::Charts => "年度榜单",
            Self::Watchlist => "想看片单",
            Self::Watched => "观影记录",
            Self::BtSearch => "资源搜索",
            Self::Downloads => "下载队列",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChartYearOption(pub i32);

impl fmt::Display for ChartYearOption {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{} 年", self.0)
    }
}

#[derive(Debug, Clone)]
pub enum Message {
    LoadActiveTab,
    SelectTab(DiscoverSubTab),

    // 1. Charts
    ChartYearSelected(ChartYearOption),
    ChartSortChanged(String),
    ChartToggleShowMarked,
    ChartPagePrev,
    ChartPageNext,
    ChartTriggerRefresh,
    ChartCancelRefresh,
    ChartMark { douban_id: String, mark: String },
    ChartPollTick,
    ChartsLoaded(Result<MovieChartsResponse, String>),
    ChartActionDone(Result<Option<String>, String>),

    // 2. Watchlist
    WatchlistTitleChanged(String),
    WatchlistKindPicked(WatchlistKindOption),
    WatchlistAddSubmit,
    WatchlistFilterKindChanged(String),
    WatchlistSearchChanged(String),
    WatchlistDelete(u64),
    WatchlistRetryEnrich(u64),
    WatchlistOpenVideo(u64),
    WatchlistLoaded(Result<Vec<WatchlistItem>, String>),
    WatchlistAdded(Result<(), String>),
    WatchlistDeleted(Result<u64, String>),
    WatchlistRetried(Result<(), String>),

    // 3. Watched
    WatchedLoaded(Result<Vec<WatchedMovieYearGroup>, String>),

    // 4. BT Search
    BtJumpWithQuery(String),
    BtQueryChanged(String),
    BtClearQuery,
    BtSearchSubmit,
    BtStatusLoaded(Result<BtStatusResponse, String>),
    BtResultsLoaded(Result<Vec<BtSearchResult>, String>),
    BtOpenDetail(String),
    BtDetailLoaded {
        token: String,
        fallback: Option<Box<BtSearchResult>>,
        result: Result<Box<BtResourceDetail>, String>,
    },
    BtCloseDetail,
    BtToggleDetailFile(i32, bool),
    BtSelectAllDetailFiles(bool),
    BtSubmitQuick(String),
    BtSubmitFromDetail,
    BtSubmitted(Result<(), String>),

    // 5. Downloads
    DownloadsRefresh,
    DownloadsLoaded(Result<DownloadsResponse, String>),
    BtTaskControl {
        task_id: String,
        action: String,
        revision: u64,
    },
    BrowserDownloadControl {
        id: String,
        action: String,
    },
    DownloadControlDone(Result<(), String>),

    ImageLoaded(String, Option<image::Handle>),
}

#[derive(Debug)]
pub struct DiscoverDownloadsState {
    pub active_tab: DiscoverSubTab,

    // 1. Charts
    pub chart_year: i32,
    pub chart_sort: String,
    pub chart_page: i32,
    pub show_marked_charts: bool,
    pub chart_data: Option<MovieChartsResponse>,
    pub is_loading_charts: bool,

    // 2. Watchlist
    pub watchlist: Vec<WatchlistItem>,
    pub is_loading_watchlist: bool,
    pub new_watch_title: String,
    pub new_watch_kind: WatchlistKindOption,
    pub kind_manually_picked: bool,
    pub watch_filter_kind: String,
    pub watch_search_text: String,

    // 3. Watched
    pub watched_groups: Vec<WatchedMovieYearGroup>,
    pub is_loading_watched: bool,

    // 4. BT Search
    pub bt_status: Option<BtStatusResponse>,
    pub bt_query: String,
    pub bt_results: Vec<BtSearchResult>,
    pub is_searching_bt: bool,
    pub bt_detail: Option<BtResourceDetail>,
    pub bt_detail_selected_files: BTreeSet<i32>,
    pub is_loading_bt_detail: bool,

    // 5. Downloads
    pub downloads: Option<DownloadsResponse>,
    pub is_loading_downloads: bool,

    images: ImageStore,
}

impl Default for DiscoverDownloadsState {
    fn default() -> Self {
        Self::new()
    }
}

impl DiscoverDownloadsState {
    pub fn new() -> Self {
        let current_year = chrono::Local::now().year();
        Self {
            active_tab: DiscoverSubTab::Charts,
            chart_year: current_year,
            chart_sort: "release".to_string(),
            chart_page: 1,
            show_marked_charts: false,
            chart_data: None,
            is_loading_charts: false,
            watchlist: Vec::new(),
            is_loading_watchlist: false,
            new_watch_title: String::new(),
            new_watch_kind: WatchlistKindOption::Movie,
            kind_manually_picked: false,
            watch_filter_kind: "all".to_string(),
            watch_search_text: String::new(),
            watched_groups: Vec::new(),
            is_loading_watched: false,
            bt_status: None,
            bt_query: String::new(),
            bt_results: Vec::new(),
            is_searching_bt: false,
            bt_detail: None,
            bt_detail_selected_files: BTreeSet::new(),
            is_loading_bt_detail: false,
            downloads: None,
            is_loading_downloads: false,
            images: ImageStore::new(),
        }
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.chart_data = None;
        self.watchlist.clear();
        self.watched_groups.clear();
        self.bt_status = None;
        self.bt_results.clear();
        self.bt_detail = None;
        self.bt_detail_selected_files.clear();
        self.downloads = None;
        self.images.clear();
    }

    /// Handles external navigation into BT Search with a prefilled query (e.g. from Spotlight or VideoDetail).
    pub fn open_bt_search(&mut self, api: &ApiClient, query: String) -> Task<Message> {
        self.bt_query = query;
        self.active_tab = DiscoverSubTab::BtSearch;
        Task::batch([self.fetch_bt_status_task(api), self.run_bt_search_task(api)])
    }

    /// Updates composer input with automatic AV code detection (respecting manual category override,
    /// and resetting the manual override flag when the input becomes empty).
    pub fn apply_watchlist_title_input(&mut self, value: String) {
        self.new_watch_title = value;
        if self.new_watch_title.trim().is_empty() {
            self.kind_manually_picked = false;
        } else if !self.kind_manually_picked && detect_av_code(&self.new_watch_title) {
            self.new_watch_kind = WatchlistKindOption::Av;
        }
    }

    pub fn select_watchlist_kind_manually(&mut self, kind: WatchlistKindOption) {
        self.new_watch_kind = kind;
        self.kind_manually_picked = true;
    }

    pub fn needs_chart_poll(&self) -> bool {
        if self.active_tab != DiscoverSubTab::Charts {
            return false;
        }
        self.chart_data
            .as_ref()
            .is_some_and(|d| d.cache.refreshing || d.backfill.pending > 0)
    }

    pub fn subscription(&self) -> Subscription<Message> {
        if self.needs_chart_poll() {
            iced::time::every(Duration::from_secs(5)).map(|_| Message::ChartPollTick)
        } else {
            Subscription::none()
        }
    }

    pub fn update(
        &mut self,
        api: &ApiClient,
        message: Message,
    ) -> (Task<Message>, Vec<AppIntent>) {
        let mut intents = Vec::new();
        match message {
            Message::LoadActiveTab => {
                return (
                    self.reload_active_tab(api, self.active_tab == DiscoverSubTab::Charts),
                    intents,
                );
            }
            Message::SelectTab(tab) => {
                self.active_tab = tab;
                return (
                    self.reload_active_tab(api, tab == DiscoverSubTab::Charts),
                    intents,
                );
            }

            // 1. Charts
            Message::ChartYearSelected(ChartYearOption(year)) => {
                self.chart_year = year;
                self.chart_page = 1;
                return (self.fetch_charts_task(api, true, false), intents);
            }
            Message::ChartSortChanged(sort) => {
                if self.chart_sort != sort {
                    self.chart_sort = sort;
                    self.chart_page = 1;
                    return (self.fetch_charts_task(api, false, false), intents);
                }
            }
            Message::ChartToggleShowMarked => {
                self.show_marked_charts = !self.show_marked_charts;
                self.chart_page = 1;
                return (self.fetch_charts_task(api, false, false), intents);
            }
            Message::ChartPagePrev => {
                if self.chart_page > 1 {
                    self.chart_page -= 1;
                    return (self.fetch_charts_task(api, false, false), intents);
                }
            }
            Message::ChartPageNext => {
                let total_pages = self
                    .chart_data
                    .as_ref()
                    .map(|d| d.total_pages())
                    .unwrap_or(1);
                if self.chart_page < total_pages {
                    self.chart_page += 1;
                    return (self.fetch_charts_task(api, false, false), intents);
                }
            }
            Message::ChartTriggerRefresh => {
                let year = self.chart_year;
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .refresh_charts(year)
                                .await
                                .map(|_| Some(format!("已开始同步 {year} 年度榜单")))
                                .map_err(|e| e.to_string())
                        },
                        Message::ChartActionDone,
                    ),
                    intents,
                );
            }
            Message::ChartCancelRefresh => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .cancel_charts_refresh()
                                .await
                                .map(|_| None)
                                .map_err(|e| e.to_string())
                        },
                        Message::ChartActionDone,
                    ),
                    intents,
                );
            }
            Message::ChartMark { douban_id, mark } => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .mark_chart(&douban_id, &mark)
                                .await
                                .map(|_| None)
                                .map_err(|e| e.to_string())
                        },
                        Message::ChartActionDone,
                    ),
                    intents,
                );
            }
            Message::ChartPollTick => {
                return (self.fetch_charts_task(api, false, true), intents);
            }
            Message::ChartsLoaded(res) => {
                self.is_loading_charts = false;
                if let Ok(data) = res {
                    let paths: Vec<String> = data
                        .items
                        .iter()
                        .filter(|i| i.has_poster)
                        .map(|i| i.poster_path())
                        .collect();
                    self.chart_data = Some(data);
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
            }
            Message::ChartActionDone(res) => match res {
                Ok(toast_msg) => {
                    if let Some(msg) = toast_msg {
                        intents.push(AppIntent::ShowToast {
                            text: msg,
                            level: ToastLevel::Info,
                        });
                    }
                    return (self.fetch_charts_task(api, false, true), intents);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },

            // 2. Watchlist
            Message::WatchlistTitleChanged(val) => {
                self.apply_watchlist_title_input(val);
            }
            Message::WatchlistKindPicked(kind) => {
                self.select_watchlist_kind_manually(kind);
            }
            Message::WatchlistAddSubmit => {
                let title = self.new_watch_title.trim().to_string();
                if title.is_empty() {
                    return (Task::none(), intents);
                }
                let kind = self.new_watch_kind.as_api_str().to_string();
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .create_watchlist(&title, &kind)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::WatchlistAdded,
                    ),
                    intents,
                );
            }
            Message::WatchlistAdded(res) => match res {
                Ok(()) => {
                    self.new_watch_title.clear();
                    self.kind_manually_picked = false;
                    intents.push(AppIntent::ShowToast {
                        text: "已加入想看片单".to_string(),
                        level: ToastLevel::Success,
                    });
                    return (self.fetch_watchlist_task(api), intents);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::WatchlistFilterKindChanged(k) => {
                self.watch_filter_kind = k;
            }
            Message::WatchlistSearchChanged(q) => {
                self.watch_search_text = q;
            }
            Message::WatchlistDelete(id) => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .delete_watchlist(id)
                                .await
                                .map(|_| id)
                                .map_err(|e| e.to_string())
                        },
                        Message::WatchlistDeleted,
                    ),
                    intents,
                );
            }
            Message::WatchlistDeleted(res) => match res {
                Ok(id) => {
                    self.watchlist.retain(|item| item.id != id);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::WatchlistRetryEnrich(id) => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .retry_watchlist_enrichment(id)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::WatchlistRetried,
                    ),
                    intents,
                );
            }
            Message::WatchlistRetried(res) => match res {
                Ok(()) => {
                    intents.push(AppIntent::ShowToast {
                        text: "已重新触发片单补全".to_string(),
                        level: ToastLevel::Info,
                    });
                    return (self.fetch_watchlist_task(api), intents);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::WatchlistOpenVideo(video_id) => {
                intents.push(AppIntent::OpenVideoDetail(video_id));
            }
            Message::WatchlistLoaded(res) => {
                self.is_loading_watchlist = false;
                if let Ok(items) = res {
                    let paths: Vec<String> = items
                        .iter()
                        .filter(|i| i.has_poster)
                        .map(|i| i.poster_path())
                        .collect();
                    self.watchlist = items;
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
            }

            // 3. Watched
            Message::WatchedLoaded(res) => {
                self.is_loading_watched = false;
                if let Ok(groups) = res {
                    let paths: Vec<String> = groups
                        .iter()
                        .flat_map(|g| g.items.iter())
                        .filter(|m| m.has_poster)
                        .map(|m| m.poster_path())
                        .collect();
                    self.watched_groups = groups;
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
            }

            // 4. BT Search
            Message::BtJumpWithQuery(q) => {
                return (self.open_bt_search(api, q), intents);
            }
            Message::BtQueryChanged(q) => {
                self.bt_query = q;
            }
            Message::BtClearQuery => {
                self.bt_query.clear();
                self.bt_results.clear();
            }
            Message::BtSearchSubmit => {
                return (self.run_bt_search_task(api), intents);
            }
            Message::BtStatusLoaded(res) => {
                if let Ok(st) = res {
                    self.bt_status = Some(st);
                }
            }
            Message::BtResultsLoaded(res) => {
                self.is_searching_bt = false;
                match res {
                    Ok(items) => self.bt_results = items,
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }
            Message::BtOpenDetail(token) => {
                self.is_loading_bt_detail = true;
                let fallback = self
                    .bt_results
                    .iter()
                    .find(|item| item.token == token)
                    .cloned()
                    .map(Box::new);
                let client = api.clone();
                let req_token = token.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .fetch_bt_detail(&req_token)
                                .await
                                .map(Box::new)
                                .map_err(|e| e.to_string())
                        },
                        move |result| Message::BtDetailLoaded {
                            token,
                            fallback,
                            result,
                        },
                    ),
                    intents,
                );
            }
            Message::BtDetailLoaded {
                token,
                fallback,
                result,
            } => {
                self.is_loading_bt_detail = false;
                match result {
                    Ok(detail) => {
                        let source = fallback
                            .as_deref()
                            .or_else(|| self.bt_results.iter().find(|r| r.token == token));
                        let detail = backfill_bt_detail(*detail, &token, source);
                        self.bt_detail_selected_files =
                            (0..detail.files.len() as i32).collect();
                        self.bt_detail = Some(detail);
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }
            Message::BtCloseDetail => {
                self.bt_detail = None;
                self.bt_detail_selected_files.clear();
            }
            Message::BtToggleDetailFile(index, checked) => {
                if checked {
                    self.bt_detail_selected_files.insert(index);
                } else {
                    self.bt_detail_selected_files.remove(&index);
                }
            }
            Message::BtSelectAllDetailFiles(select_all) => {
                if select_all {
                    if let Some(detail) = &self.bt_detail {
                        self.bt_detail_selected_files =
                            (0..detail.files.len() as i32).collect();
                    }
                } else {
                    self.bt_detail_selected_files.clear();
                }
            }
            Message::BtSubmitQuick(token) => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .submit_bt(&token, None)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::BtSubmitted,
                    ),
                    intents,
                );
            }
            Message::BtSubmitFromDetail => {
                if let Some(detail) = self.bt_detail.take() {
                    if detail.token.trim().is_empty() {
                        self.bt_detail_selected_files.clear();
                        intents.push(AppIntent::ShowToast {
                            text: "缺少资源标识，请重新搜索后再试".to_string(),
                            level: ToastLevel::Error,
                        });
                        return (Task::none(), intents);
                    }
                    let selected: Option<Vec<i32>> = if detail.files.is_empty()
                        || self.bt_detail_selected_files.len() == detail.files.len()
                    {
                        None
                    } else {
                        Some(self.bt_detail_selected_files.iter().copied().collect())
                    };
                    self.bt_detail_selected_files.clear();
                    let client = api.clone();
                    return (
                        Task::perform(
                            async move {
                                client
                                    .submit_bt(&detail.token, selected.as_deref())
                                    .await
                                    .map_err(|e| e.to_string())
                            },
                            Message::BtSubmitted,
                        ),
                        intents,
                    );
                }
            }
            Message::BtSubmitted(res) => match res {
                Ok(()) => {
                    intents.push(AppIntent::ShowToast {
                        text: "已提交至下载队列".to_string(),
                        level: ToastLevel::Success,
                    });
                    self.active_tab = DiscoverSubTab::Downloads;
                    return (self.fetch_downloads_task(api), intents);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },

            // 5. Downloads
            Message::DownloadsRefresh => {
                return (self.fetch_downloads_task(api), intents);
            }
            Message::DownloadsLoaded(res) => {
                self.is_loading_downloads = false;
                if let Ok(dl) = res {
                    self.downloads = Some(dl);
                }
            }
            Message::BtTaskControl {
                task_id,
                action,
                revision,
            } => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .control_bt(&task_id, &action, false, revision)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::DownloadControlDone,
                    ),
                    intents,
                );
            }
            Message::BrowserDownloadControl { id, action } => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .browser_download_action(&id, &action, None)
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::DownloadControlDone,
                    ),
                    intents,
                );
            }
            Message::DownloadControlDone(res) => match res {
                Ok(()) => return (self.fetch_downloads_task(api), intents),
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },

            Message::ImageLoaded(path, handle) => {
                self.images.on_loaded(path, handle);
            }
        }
        (Task::none(), intents)
    }

    pub fn view(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let top_bar = self.view_top_sub_tab_bar(palette);
        let content = match self.active_tab {
            DiscoverSubTab::Charts => self.view_charts_pane(palette),
            DiscoverSubTab::Watchlist => self.view_watchlist_pane(palette),
            DiscoverSubTab::Watched => self.view_watched_pane(palette),
            DiscoverSubTab::BtSearch => self.view_bt_search_pane(palette),
            DiscoverSubTab::Downloads => self.view_downloads_pane(palette),
        };

        let base: Element<'_, Message> = column![
            top_bar,
            rule::horizontal(1).style(hairline_rule(palette)),
            content,
        ]
        .width(Length::Fill)
        .height(Length::Fill)
        .into();

        if let Some(detail) = &self.bt_detail {
            return modal_overlay(
                base,
                self.view_bt_detail_modal(palette, detail),
                Message::BtCloseDetail,
            );
        }

        base
    }

    fn view_top_sub_tab_bar(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut tabs = row![].spacing(8).align_y(Alignment::Center);
        for tab in DiscoverSubTab::ALL {
            let active = self.active_tab == tab;
            tabs = tabs.push(
                button(
                    text(tab.label())
                        .size(13.0)
                        .font(if active { font_semibold() } else { font_medium() }),
                )
                .padding([6, 14])
                .style(pill_button(palette, active))
                .on_press(Message::SelectTab(tab)),
            );
        }

        let mut bar = row![tabs, space::horizontal()]
            .spacing(12)
            .align_y(Alignment::Center)
            .width(Length::Fill);

        match self.active_tab {
            DiscoverSubTab::Charts => {
                bar = bar.push(self.view_charts_toolbar_controls(palette));
            }
            DiscoverSubTab::Downloads => {
                bar = bar.push(glass_action_pill(
                    palette,
                    Icon::Refresh,
                    "刷新",
                    Some(Message::DownloadsRefresh),
                ));
            }
            _ => {}
        }

        container(bar).padding([12, 28]).width(Length::Fill).into()
    }

    // MARK: - 1. 年度榜单

    fn view_charts_toolbar_controls(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut controls = row![].spacing(10).align_y(Alignment::Center);

        if let Some(badge) = self.chart_sync_status_text() {
            controls = controls.push(
                text(badge)
                    .size(11.5)
                    .font(font_medium())
                    .color(if self.chart_has_failure() {
                        palette.crimson
                    } else {
                        palette.ink_muted
                    }),
            );
        }

        let years: Vec<ChartYearOption> = self
            .available_years()
            .into_iter()
            .map(ChartYearOption)
            .collect();
        controls = controls.push(
            pick_list(
                years,
                Some(ChartYearOption(self.chart_year)),
                Message::ChartYearSelected,
            )
            .text_size(12.5)
            .padding([5, 10]),
        );

        let sort_group = container(
            row![
                sort_segment_pill(palette, "按上映", "release", &self.chart_sort),
                sort_segment_pill(palette, "按评分", "rating", &self.chart_sort),
            ]
            .spacing(2),
        )
        .padding(2)
        .style(elevated_container(palette, RADIUS_PILL));
        controls = controls.push(sort_group);

        controls = controls.push(
            button(
                text("含已标")
                    .size(12.0)
                    .font(if self.show_marked_charts {
                        font_semibold()
                    } else {
                        font_medium()
                    }),
            )
            .padding([6, 11])
            .style(pill_button(palette, self.show_marked_charts))
            .on_press(Message::ChartToggleShowMarked),
        );

        let is_refreshing = self
            .chart_data
            .as_ref()
            .is_some_and(|d| d.cache.refreshing);
        if is_refreshing {
            controls = controls.push(glass_action_pill(
                palette,
                Icon::X,
                "停止",
                Some(Message::ChartCancelRefresh),
            ));
        } else {
            controls = controls.push(glass_action_pill(
                palette,
                Icon::Refresh,
                "更新",
                Some(Message::ChartTriggerRefresh),
            ));
        }

        controls.into()
    }

    fn view_charts_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        if self.is_loading_charts && self.chart_data.is_none() {
            return container(
                text("正在加载年度榜单…")
                    .size(13.5)
                    .color(palette.ink_secondary),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into();
        }

        let Some(data) = &self.chart_data else {
            return empty_state(
                palette,
                EmptyStateProps::new(Icon::Film, "暂无榜单记录")
                    .action(EmptyStateAction::primary("立即同步", Message::ChartTriggerRefresh)),
            );
        };

        if data.items.is_empty() {
            let mut props = EmptyStateProps::new(
                Icon::Film,
                if data.cache.refreshing {
                    format!("正在同步 {} 年度榜单…", self.chart_year)
                } else {
                    "暂无榜单记录".to_string()
                },
            )
            .message(self.chart_failure_message());
            if !data.cache.refreshing {
                props = props.action(EmptyStateAction::primary(
                    "立即同步",
                    Message::ChartTriggerRefresh,
                ));
            }
            return empty_state(palette, props);
        }

        let cards: Vec<Element<'_, Message>> = data
            .items
            .iter()
            .enumerate()
            .map(|(idx, item)| {
                let rank = (data.page - 1) * data.page_size + idx as i32 + 1;
                self.view_chart_movie_card(palette, item, rank)
            })
            .collect();

        let mut body = column![row(cards).spacing(16).wrap().vertical_spacing(14)]
            .spacing(22)
            .padding([20, 28])
            .width(Length::Fill);

        let total_pages = data.total_pages();
        if total_pages > 1 {
            let pagination = row![
                space::horizontal(),
                glass_action_pill(
                    palette,
                    Icon::ChevronLeft,
                    "上一页",
                    (data.page > 1).then_some(Message::ChartPagePrev),
                ),
                text(format!("{} / {}", data.page, total_pages))
                    .size(METADATA_SIZE + 0.5)
                    .font(font_medium())
                    .color(palette.ink_secondary),
                glass_action_pill(
                    palette,
                    Icon::ChevronRight,
                    "下一页",
                    (data.page < total_pages).then_some(Message::ChartPageNext),
                ),
                space::horizontal(),
            ]
            .spacing(14)
            .align_y(Alignment::Center);
            body = body.push(pagination);
        }

        scrollable(body)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
    }

    fn view_chart_movie_card<'a>(
        &'a self,
        palette: CinemaPalette,
        item: &'a MovieChartItem,
        rank: i32,
    ) -> Element<'a, Message> {
        let poster_handle = if item.has_poster {
            self.images.get(&item.poster_path())
        } else {
            None
        };
        let placeholder_prefix: String = item.title.chars().take(2).collect();
        let poster_img = remote_image_box(
            palette,
            RemoteImageProps::new(poster_handle)
                .width(Length::Fixed(78.0))
                .height(Length::Fixed(112.0))
                .border_radius(9.0)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::Film, 16.0)
                .placeholder_label(placeholder_prefix),
        );

        let rank_badge = container(
            container(
                text(format!("#{rank}"))
                    .size(10.5)
                    .font(font_bold())
                    .color(Color::WHITE),
            )
            .padding([2, 6])
            .style(|_| container::Style {
                background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.74))),
                border: Border {
                    radius: 4.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            }),
        )
        .padding(5);

        let poster = stack![poster_img, rank_badge];

        let mut title_row = row![text(&item.title)
            .size(14.5)
            .font(font_semibold())
            .color(palette.ink_primary)
            .wrapping(text::Wrapping::None)]
        .spacing(6)
        .align_y(Alignment::Center);
        if !item.original_title.is_empty() && item.original_title != item.title {
            title_row = title_row.push(
                text(&item.original_title)
                    .size(12.0)
                    .color(palette.ink_muted)
                    .wrapping(text::Wrapping::None),
            );
        }

        let mut meta_row = row![].spacing(8).align_y(Alignment::Center);
        if item.rating > 0.0 {
            meta_row = meta_row.push(rating_pill(palette, item.rating));
        }
        if !item.release_date.is_empty() {
            meta_row = meta_row.push(
                text(&item.release_date)
                    .size(11.5)
                    .font(font_medium())
                    .color(palette.ink_secondary),
            );
        } else if item.release_scope.is_empty() {
            meta_row = meta_row.push(text("待定档").size(11.0).color(palette.ink_muted));
        }

        let mut info = column![title_row, meta_row].spacing(6).width(Length::Fill);
        if !item.card_subtitle.is_empty() {
            info = info.push(
                text(&item.card_subtitle)
                    .size(12.0)
                    .color(palette.ink_secondary),
            );
        }

        let want_next = if item.mark == "want" { "clear" } else { "want" };
        let watched_next = if item.mark == "watched" {
            "clear"
        } else {
            "watched"
        };
        let skip_next = if item.mark == "skip" { "clear" } else { "skip" };

        let actions = row![
            mark_pill(
                palette,
                "想看",
                item.mark == "want",
                Message::ChartMark {
                    douban_id: item.douban_id.clone(),
                    mark: want_next.to_string(),
                },
            ),
            mark_pill(
                palette,
                "已看",
                item.mark == "watched",
                Message::ChartMark {
                    douban_id: item.douban_id.clone(),
                    mark: watched_next.to_string(),
                },
            ),
            mark_pill(
                palette,
                "略过",
                item.mark == "skip",
                Message::ChartMark {
                    douban_id: item.douban_id.clone(),
                    mark: skip_next.to_string(),
                },
            ),
            space::horizontal(),
            glass_action_pill(
                palette,
                Icon::Search,
                "找片",
                Some(Message::BtJumpWithQuery(item.title.clone())),
            ),
        ]
        .spacing(6)
        .align_y(Alignment::Center);

        info = info.push(space::vertical()).push(actions);

        container(row![poster, info].spacing(14).align_y(Alignment::Start))
            .width(Length::Fixed(460.0))
            .height(Length::Fixed(144.0))
            .padding(13)
            .style(card_container(palette, RADIUS_MD, false))
            .into()
    }

    // MARK: - 2. 想看片单

    fn filtered_watchlist(&self) -> Vec<&WatchlistItem> {
        let q = self.watch_search_text.trim().to_lowercase();
        self.watchlist
            .iter()
            .filter(|item| {
                if self.watch_filter_kind != "all" && item.kind != self.watch_filter_kind {
                    return false;
                }
                if !q.is_empty() {
                    return item.title.to_lowercase().contains(&q)
                        || item.original_title.to_lowercase().contains(&q)
                        || item.genres.to_lowercase().contains(&q);
                }
                true
            })
            .collect()
    }

    fn view_watchlist_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut kind_selector = row![].spacing(3).align_y(Alignment::Center);
        for opt in WatchlistKindOption::ALL {
            let selected = self.new_watch_kind == opt;
            kind_selector = kind_selector.push(
                button(
                    text(opt.label())
                        .size(12.5)
                        .font(if selected { font_semibold() } else { font_medium() }),
                )
                .padding([6, 12])
                .style(coral_pill_button(palette, selected))
                .on_press(Message::WatchlistKindPicked(opt)),
            );
        }
        let kind_bar = container(kind_selector)
            .padding(3)
            .style(elevated_container(palette, RADIUS_PILL));

        let can_add = !self.new_watch_title.trim().is_empty();
        let mut composer_input = text_input("输入片名或番号，回车加入想看…", &self.new_watch_title)
            .on_input(Message::WatchlistTitleChanged)
            .padding([8, 14])
            .size(13.5)
            .width(Length::Fill)
            .style(capsule_text_input_style(palette));
        if can_add {
            composer_input = composer_input.on_submit(Message::WatchlistAddSubmit);
        }

        let mut add_btn = button(text("加入想看").size(13.0).font(font_semibold()))
            .padding([8, 18])
            .style(coral_cta_button(palette));
        if can_add {
            add_btn = add_btn.on_press(Message::WatchlistAddSubmit);
        }

        let mut composer_col = column![row![kind_bar, composer_input, add_btn]
            .spacing(10)
            .align_y(Alignment::Center)]
        .spacing(12)
        .padding([16, 28])
        .width(Length::Fill);

        if !self.watchlist.is_empty() {
            let mut filter_row = row![category_filter_pill(
                palette,
                "全部",
                "all",
                self.watchlist.len(),
                self.watch_filter_kind == "all",
            )]
            .spacing(8)
            .align_y(Alignment::Center);

            for opt in WatchlistKindOption::ALL {
                let api_k = opt.as_api_str();
                let count = self.watchlist.iter().filter(|i| i.kind == api_k).count();
                filter_row = filter_row.push(category_filter_pill(
                    palette,
                    opt.label(),
                    api_k,
                    count,
                    self.watch_filter_kind == api_k,
                ));
            }

            let filter_search = text_input("筛选片单…", &self.watch_search_text)
                .on_input(Message::WatchlistSearchChanged)
                .padding([5, 11])
                .size(12.5)
                .width(Length::Fixed(180.0))
                .style(capsule_text_input_style(palette));

            filter_row = filter_row.push(space::horizontal()).push(filter_search);
            composer_col = composer_col.push(filter_row);
        }

        let filtered = self.filtered_watchlist();
        let list_body: Element<'_, Message> = if self.is_loading_watchlist && self.watchlist.is_empty()
        {
            container(text("正在加载想看片单…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into()
        } else if filtered.is_empty() {
            empty_state(
                palette,
                EmptyStateProps::new(
                    Icon::Bookmark,
                    if self.watchlist.is_empty() {
                        "想看片单为空"
                    } else {
                        "暂无匹配条目"
                    },
                ),
            )
        } else {
            let cards: Vec<Element<'_, Message>> = filtered
                .into_iter()
                .map(|item| self.view_watchlist_card(palette, item))
                .collect();
            scrollable(
                container(row(cards).spacing(16).wrap().vertical_spacing(14))
                    .padding([20, 28])
                    .width(Length::Fill),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
        };

        column![
            composer_col,
            rule::horizontal(1).style(hairline_rule(palette)),
            list_body,
        ]
        .width(Length::Fill)
        .height(Length::Fill)
        .into()
    }

    fn view_watchlist_card<'a>(
        &'a self,
        palette: CinemaPalette,
        item: &'a WatchlistItem,
    ) -> Element<'a, Message> {
        let handle = if item.has_poster {
            self.images.get(&item.poster_path())
        } else {
            None
        };
        let placeholder_prefix: String = item.title.chars().take(2).collect();
        let poster = remote_image_box(
            palette,
            RemoteImageProps::new(handle)
                .width(Length::Fixed(76.0))
                .height(Length::Fixed(108.0))
                .border_radius(9.0)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::Film, 16.0)
                .placeholder_label(placeholder_prefix),
        );

        let mut title_row = row![text(&item.title)
            .size(14.5)
            .font(font_semibold())
            .color(palette.ink_primary)
            .wrapping(text::Wrapping::None)]
        .spacing(6)
        .align_y(Alignment::Center);
        if !item.original_title.is_empty() && item.original_title != item.title {
            title_row = title_row.push(
                text(&item.original_title)
                    .size(12.0)
                    .color(palette.ink_muted)
                    .wrapping(text::Wrapping::None),
            );
        }

        let mut badges = row![container(
            text(item.kind_label())
                .size(11.0)
                .font(font_semibold())
                .color(palette.coral_bright),
        )
        .padding([2, 7])
        .style(move |_| container::Style {
            background: Some(Background::Color(with_alpha(palette.coral, 0.15))),
            border: Border {
                radius: RADIUS_PILL.into(),
                ..Default::default()
            },
            ..Default::default()
        })]
        .spacing(7)
        .align_y(Alignment::Center);

        if item.year > 0 {
            badges = badges.push(
                text(item.year.to_string())
                    .size(11.5)
                    .font(font_medium())
                    .color(palette.ink_secondary),
            );
        }
        if item.rating > 0.0 {
            badges = badges.push(rating_pill(palette, item.rating));
        }
        if item.in_library {
            badges = badges.push(
                container(
                    text("已在库")
                        .size(10.5)
                        .font(font_bold())
                        .color(Color::BLACK),
                )
                .padding([2, 7])
                .style(move |_| container::Style {
                    background: Some(Background::Color(palette.emerald)),
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
            );
        }

        let mut info = column![title_row, badges].spacing(6).width(Length::Fill);
        let meta_line = [&item.genres, &item.credits]
            .into_iter()
            .filter(|s| !s.is_empty())
            .map(|s| s.as_str())
            .collect::<Vec<_>>()
            .join(" · ");
        if !meta_line.is_empty() {
            info = info.push(
                text(meta_line)
                    .size(12.0)
                    .color(palette.ink_secondary)
                    .wrapping(text::Wrapping::None),
            );
        } else if !item.overview.is_empty() {
            info = info.push(
                text(&item.overview)
                    .size(12.0)
                    .color(palette.ink_secondary)
                    .wrapping(text::Wrapping::None),
            );
        }

        let mut actions = row![].spacing(8).align_y(Alignment::Center);
        if let Some(vid) = item.linked_video_id.filter(|&v| v > 0) {
            actions = actions.push(
                button(
                    row![
                        icon(Icon::Play, 10.0, Color::WHITE),
                        text("播放").size(11.5).font(font_semibold()),
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center),
                )
                .padding([5, 11])
                .style(coral_cta_button(palette))
                .on_press(Message::WatchlistOpenVideo(vid)),
            );
        }

        actions = actions.push(glass_action_pill(
            palette,
            Icon::Search,
            "找片",
            Some(Message::BtJumpWithQuery(item.title.clone())),
        ));

        if item.enrichment_status == "failed" {
            actions = actions.push(glass_action_pill(
                palette,
                Icon::Refresh,
                "重试补全",
                Some(Message::WatchlistRetryEnrich(item.id)),
            ));
        }

        actions = actions.push(space::horizontal()).push(
            button(icon(Icon::Trash, 13.0, palette.ink_muted))
                .padding(6)
                .style(pill_button(palette, false))
                .on_press(Message::WatchlistDelete(item.id)),
        );

        info = info.push(space::vertical()).push(actions);

        container(row![poster, info].spacing(14).align_y(Alignment::Start))
            .width(Length::Fixed(460.0))
            .height(Length::Fixed(138.0))
            .padding(13)
            .style(card_container(palette, RADIUS_MD, false))
            .into()
    }

    // MARK: - 3. 观影记录

    fn view_watched_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        if self.is_loading_watched && self.watched_groups.is_empty() {
            return container(text("正在加载观影记录…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }
        if self.watched_groups.is_empty() {
            return empty_state(
                palette,
                EmptyStateProps::new(Icon::CheckCircle, "暂无观影记录"),
            );
        }

        let mut sections = column![].spacing(28).padding([22, 28]).width(Length::Fill);
        for group in &self.watched_groups {
            let heading = if group.year > 0 {
                format!("{} 年", group.year)
            } else {
                "年份待定".to_string()
            };
            let posters: Vec<Element<'_, Message>> = group
                .items
                .iter()
                .map(|movie| {
                    let handle = if movie.has_poster {
                        self.images.get(&movie.poster_path())
                    } else {
                        None
                    };
                    let prefix: String = movie.title.chars().take(2).collect();
                    column![
                        remote_image_box(
                            palette,
                            RemoteImageProps::new(handle)
                                .width(Length::Fixed(148.0))
                                .height(Length::Fixed(222.0))
                                .border_radius(10.0)
                                .content_fit(ContentFit::Cover)
                                .placeholder_icon(Icon::Film, 20.0)
                                .placeholder_label(prefix),
                        ),
                        text(&movie.title)
                            .size(13.0)
                            .font(font_semibold())
                            .color(palette.ink_primary)
                            .wrapping(text::Wrapping::None),
                    ]
                    .spacing(7)
                    .width(Length::Fixed(148.0))
                    .into()
                })
                .collect();

            sections = sections.push(
                column![
                    section_header(
                        palette,
                        heading,
                        Some(format!("{} 部", group.items.len())),
                        None,
                    ),
                    row(posters).spacing(16).wrap().vertical_spacing(18),
                ]
                .spacing(14)
                .width(Length::Fill),
            );
        }

        scrollable(sections)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
    }

    // MARK: - 4. 资源搜索 (Prowlarr BT)

    fn view_bt_search_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let can_search = !self.bt_query.trim().is_empty() && !self.is_searching_bt;
        let mut search_input = text_input("搜索资源关键词或片名…", &self.bt_query)
            .on_input(Message::BtQueryChanged)
            .padding([8, 14])
            .size(13.5)
            .width(Length::Fill)
            .style(capsule_text_input_style(palette));
        if can_search {
            search_input = search_input.on_submit(Message::BtSearchSubmit);
        }

        let mut bar = row![search_input].spacing(10).align_y(Alignment::Center);
        if !self.bt_query.is_empty() {
            bar = bar.push(
                button(icon(Icon::X, 13.0, palette.ink_secondary))
                    .padding(8)
                    .style(pill_button(palette, false))
                    .on_press(Message::BtClearQuery),
            );
        }

        let mut submit_btn = button(
            text(if self.is_searching_bt {
                "搜索中…"
            } else {
                "搜索"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .padding([8, 20])
        .style(coral_cta_button(palette));
        if can_search {
            submit_btn = submit_btn.on_press(Message::BtSearchSubmit);
        }
        bar = bar.push(submit_btn);

        let body: Element<'_, Message> = if let Some(st) = &self.bt_status {
            if !st.enabled() {
                empty_state(
                    palette,
                    EmptyStateProps::new(Icon::Search, "尚未配置 BT 搜索").message(&st.error),
                )
            } else {
                self.view_bt_results_body(palette)
            }
        } else {
            self.view_bt_results_body(palette)
        };

        column![
            container(bar).padding([16, 28]).width(Length::Fill),
            rule::horizontal(1).style(hairline_rule(palette)),
            body,
        ]
        .width(Length::Fill)
        .height(Length::Fill)
        .into()
    }

    fn view_bt_results_body(&self, palette: CinemaPalette) -> Element<'_, Message> {
        if self.is_searching_bt {
            return container(text("正在搜索资源…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }
        if self.bt_results.is_empty() {
            return empty_state(
                palette,
                EmptyStateProps::new(Icon::Search, "输入片名搜索资源"),
            );
        }

        let mut list = column![].spacing(10).padding([20, 28]).width(Length::Fill);
        for res in &self.bt_results {
            let mut meta = row![
                text(&res.indexer_name)
                    .size(CAPTION_SIZE)
                    .color(palette.coral_bright),
                text(res.formatted_size())
                    .size(CAPTION_SIZE)
                    .color(palette.ink_secondary),
                text(format!("做种 {}", res.seeders))
                    .size(CAPTION_SIZE)
                    .color(palette.emerald),
            ]
            .spacing(10)
            .align_y(Alignment::Center);
            if !res.publish_date.is_empty() {
                meta = meta.push(
                    text(short_date(&res.publish_date))
                        .size(CAPTION_SIZE)
                        .color(palette.ink_secondary),
                );
            }

            let row_card = container(
                row![
                    column![
                        text(&res.title)
                            .size(CARD_TITLE_SIZE)
                            .font(font_semibold())
                            .color(palette.ink_primary),
                        meta,
                    ]
                    .spacing(5)
                    .width(Length::Fill),
                    glass_action_pill(
                        palette,
                        Icon::Eye,
                        "详情",
                        (!self.is_loading_bt_detail)
                            .then(|| Message::BtOpenDetail(res.token.clone())),
                    ),
                    button(
                        row![
                            icon(Icon::Download, 12.0, Color::WHITE),
                            text("下载").size(12.0).font(font_semibold()),
                        ]
                        .spacing(5)
                        .align_y(Alignment::Center),
                    )
                    .padding([6, 13])
                    .style(coral_cta_button(palette))
                    .on_press(Message::BtSubmitQuick(res.token.clone())),
                ]
                .spacing(12)
                .align_y(Alignment::Center),
            )
            .padding(14)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

            list = list.push(row_card);
        }

        scrollable(list)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
    }

    fn view_bt_detail_modal<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a BtResourceDetail,
    ) -> Element<'a, Message> {
        let mut content = column![
            text(&detail.title)
                .size(SHEET_TITLE_SIZE - 1.0)
                .font(font_bold())
                .color(palette.ink_primary),
            row![
                text(&detail.indexer_name)
                    .size(12.0)
                    .color(palette.coral_bright),
                text(cineinsight_ui::format_bytes(
                    detail.size_bytes.max(0) as u64
                ))
                .size(12.0)
                .color(palette.ink_secondary),
                text(format!("做种 {} · 下载 {}", detail.seeders, detail.leechers))
                    .size(12.0)
                    .color(palette.ink_secondary),
            ]
            .spacing(12),
        ]
        .spacing(12)
        .width(Length::Fill);

        if !detail.overview.is_empty() {
            content = content.push(
                container(
                    scrollable(
                        text(&detail.overview)
                            .size(12.5)
                            .color(palette.ink_secondary),
                    )
                    .height(Length::Fixed(140.0))
                    .style(scrollable_style(palette)),
                )
                .padding(10)
                .width(Length::Fill)
                .style(elevated_container(palette, RADIUS_SM)),
            );
        }

        if !detail.files.is_empty() {
            let all_selected = self.bt_detail_selected_files.len() == detail.files.len();
            let header = row![
                text(format!(
                    "包含文件（{} / {} 已选）",
                    self.bt_detail_selected_files.len(),
                    detail.files.len()
                ))
                .size(13.0)
                .font(font_semibold())
                .color(palette.ink_primary),
                space::horizontal(),
                button(
                    text(if all_selected { "取消全选" } else { "全选" })
                        .size(11.5)
                        .color(palette.coral_bright),
                )
                .padding([3, 8])
                .style(pill_button(palette, false))
                .on_press(Message::BtSelectAllDetailFiles(!all_selected)),
            ]
            .align_y(Alignment::Center);

            let mut file_col = column![].spacing(6).width(Length::Fill);
            for (pos, file) in detail.files.iter().enumerate() {
                let idx = pos as i32;
                let checked = self.bt_detail_selected_files.contains(&idx);
                file_col = file_col.push(
                    row![
                        checkbox(checked)
                            .label(&file.name)
                            .size(15.0)
                            .text_size(12.0)
                            .on_toggle(move |v| Message::BtToggleDetailFile(idx, v)),
                        space::horizontal(),
                        text(file.formatted_size())
                            .size(11.0)
                            .color(palette.ink_secondary),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                );
            }

            content = content.push(header).push(
                container(
                    scrollable(file_col)
                        .height(Length::Fixed(160.0))
                        .style(scrollable_style(palette)),
                )
                .padding(10)
                .width(Length::Fill)
                .style(elevated_container(palette, RADIUS_SM)),
            );
        }

        let can_submit = detail.files.is_empty() || !self.bt_detail_selected_files.is_empty();
        let mut submit_btn = button(text("提交下载").size(13.0).font(font_semibold()))
            .padding([7, 16])
            .style(coral_cta_button(palette));
        if can_submit {
            submit_btn = submit_btn.on_press(Message::BtSubmitFromDetail);
        }

        content = content.push(
            row![
                space::horizontal(),
                button(text("关闭").size(13.0))
                    .padding([7, 14])
                    .style(pill_button(palette, false))
                    .on_press(Message::BtCloseDetail),
                submit_btn,
            ]
            .spacing(10),
        );

        container(content)
            .width(Length::Fixed(560.0))
            .padding(22)
            .style(modal_container(palette))
            .into()
    }

    // MARK: - 5. 下载队列

    fn view_downloads_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        if self.is_loading_downloads && self.downloads.is_none() {
            return container(text("正在加载下载队列…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .into();
        }

        let bt_list = self
            .downloads
            .as_ref()
            .map(|d| d.bt_tasks.as_slice())
            .unwrap_or(&[]);
        let browser_list = self
            .downloads
            .as_ref()
            .map(|d| d.browser_tasks.as_slice())
            .unwrap_or(&[]);

        if bt_list.is_empty() && browser_list.is_empty() {
            return empty_state(
                palette,
                EmptyStateProps::new(Icon::Download, "下载队列为空"),
            );
        }

        let mut col = column![].spacing(20).padding([20, 28]).width(Length::Fill);

        if !bt_list.is_empty() {
            col = col.push(section_header(
                palette,
                "BT 下载",
                Some(bt_list.len().to_string()),
                None,
            ));
            for task in bt_list {
                col = col.push(view_bt_task_row(palette, task));
            }
        }

        if !browser_list.is_empty() {
            col = col.push(section_header(
                palette,
                "浏览器下载",
                Some(browser_list.len().to_string()),
                None,
            ));
            for item in browser_list {
                col = col.push(view_browser_download_row(palette, item));
            }
        }

        scrollable(col)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(scrollable_style(palette))
            .into()
    }

    // MARK: - Helpers & API Tasks

    fn available_years(&self) -> Vec<i32> {
        if let Some(data) = &self.chart_data {
            if !data.available_years.is_empty() {
                return data.available_years.clone();
            }
        }
        let cur = chrono::Local::now().year();
        ((cur - 5)..=(cur + 1)).rev().collect()
    }

    fn chart_has_failure(&self) -> bool {
        self.chart_data
            .as_ref()
            .is_some_and(|d| !d.cache.last_failure.is_empty() && !d.cache.refreshing)
    }

    fn chart_failure_message(&self) -> String {
        let Some(code) = self
            .chart_data
            .as_ref()
            .map(|d| d.cache.last_failure.as_str())
            .filter(|s| !s.is_empty())
        else {
            return String::new();
        };
        match code {
            "proxy_unreachable" => "出网代理不可用".to_string(),
            "network_unreachable" => "无法连接豆瓣".to_string(),
            "source_error" => "豆瓣响应受限，请稍后重试".to_string(),
            other => other.to_string(),
        }
    }

    fn chart_sync_status_text(&self) -> Option<String> {
        let data = self.chart_data.as_ref()?;
        if data.cache.refreshing {
            return Some("同步中…".to_string());
        }
        if data.backfill.pending > 0 && data.backfill.total > 0 {
            return Some(format!(
                "补全 {}/{}",
                data.backfill.total - data.backfill.pending,
                data.backfill.total
            ));
        }
        if !data.cache.last_failure.is_empty() {
            return Some(self.chart_failure_message());
        }
        if data.total > 0 {
            return Some(format!("{} 部", data.total));
        }
        None
    }

    fn reload_active_tab(&mut self, api: &ApiClient, open_year_if_charts: bool) -> Task<Message> {
        match self.active_tab {
            DiscoverSubTab::Charts => self.fetch_charts_task(api, open_year_if_charts, false),
            DiscoverSubTab::Watchlist => self.fetch_watchlist_task(api),
            DiscoverSubTab::Watched => self.fetch_watched_task(api),
            DiscoverSubTab::BtSearch => {
                let mut tasks = vec![self.fetch_bt_status_task(api)];
                if !self.bt_query.trim().is_empty() && self.bt_results.is_empty() {
                    tasks.push(self.run_bt_search_task(api));
                }
                Task::batch(tasks)
            }
            DiscoverSubTab::Downloads => self.fetch_downloads_task(api),
        }
    }

    fn fetch_charts_task(
        &mut self,
        api: &ApiClient,
        open_year: bool,
        silent: bool,
    ) -> Task<Message> {
        if !silent {
            self.is_loading_charts = true;
        }
        let year = self.chart_year;
        let sort = self.chart_sort.clone();
        let page = self.chart_page;
        let show_marked = self.show_marked_charts;
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_charts(year, &sort, page, show_marked, open_year)
                    .await
                    .map_err(|e| e.to_string())
            },
            Message::ChartsLoaded,
        )
    }

    fn fetch_watchlist_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.is_loading_watchlist = true;
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_watchlist("")
                    .await
                    .map(|r| r.items)
                    .map_err(|e| e.to_string())
            },
            Message::WatchlistLoaded,
        )
    }

    fn fetch_watched_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.is_loading_watched = true;
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_watched_movies()
                    .await
                    .map_err(|e| e.to_string())
            },
            Message::WatchedLoaded,
        )
    }

    fn fetch_bt_status_task(&self, api: &ApiClient) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move { client.fetch_bt_status().await.map_err(|e| e.to_string()) },
            Message::BtStatusLoaded,
        )
    }

    fn run_bt_search_task(&mut self, api: &ApiClient) -> Task<Message> {
        let q = self.bt_query.trim().to_string();
        if q.is_empty() {
            return Task::none();
        }
        self.is_searching_bt = true;
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .search_bt(&q, &[])
                    .await
                    .map(|r| r.items)
                    .map_err(|e| e.to_string())
            },
            Message::BtResultsLoaded,
        )
    }

    fn fetch_downloads_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.is_loading_downloads = true;
        let client = api.clone();
        Task::perform(
            async move { client.fetch_downloads().await.map_err(|e| e.to_string()) },
            Message::DownloadsLoaded,
        )
    }
}

fn view_bt_task_row<'a>(palette: CinemaPalette, task: &'a BtTaskItem) -> Element<'a, Message> {
    let ratio = normalize_download_progress(task.progress);
    container(
        column![
            row![
                text(&task.title)
                    .size(CARD_TITLE_SIZE)
                    .font(font_semibold())
                    .color(palette.ink_primary)
                    .wrapping(text::Wrapping::None),
                space::horizontal(),
                text(&task.status)
                    .size(CAPTION_SIZE)
                    .color(palette.coral_bright),
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            progress_bar(0.0..=1.0, ratio)
                .girth(4.0)
                .length(Length::Fill)
                .style(progress_bar_style(palette)),
            row![
                text(format!(
                    "{} · {} · {:.0}%",
                    task.formatted_size(),
                    task.formatted_speed(),
                    ratio * 100.0
                ))
                .size(CAPTION_SIZE)
                .color(palette.ink_secondary),
                space::horizontal(),
                glass_action_pill(
                    palette,
                    Icon::Pause,
                    "暂停",
                    Some(Message::BtTaskControl {
                        task_id: task.id.clone(),
                        action: "pause".to_string(),
                        revision: task.revision,
                    }),
                ),
                glass_action_pill(
                    palette,
                    Icon::Play,
                    "继续",
                    Some(Message::BtTaskControl {
                        task_id: task.id.clone(),
                        action: "resume".to_string(),
                        revision: task.revision,
                    }),
                ),
                button(
                    row![
                        icon(Icon::Trash, 11.0, palette.crimson),
                        text("移除").size(11.5).font(font_medium()),
                    ]
                    .spacing(4)
                    .align_y(Alignment::Center),
                )
                .padding([5, 10])
                .style(danger_button(palette))
                .on_press(Message::BtTaskControl {
                    task_id: task.id.clone(),
                    action: "delete".to_string(),
                    revision: task.revision,
                }),
            ]
            .spacing(6)
            .align_y(Alignment::Center),
        ]
        .spacing(8),
    )
    .padding(14)
    .width(Length::Fill)
    .style(card_container(palette, RADIUS_MD, false))
    .into()
}

fn view_browser_download_row<'a>(
    palette: CinemaPalette,
    item: &'a BrowserDownloadItem,
) -> Element<'a, Message> {
    let ratio = normalize_download_progress(item.progress);
    let mut footer = row![].spacing(6).align_y(Alignment::Center);
    if !item.error.is_empty() {
        footer = footer.push(text(&item.error).size(11.0).color(palette.crimson));
    }
    footer = footer
        .push(space::horizontal())
        .push(glass_action_pill(
            palette,
            Icon::Refresh,
            "重试",
            Some(Message::BrowserDownloadControl {
                id: item.id.clone(),
                action: "retry".to_string(),
            }),
        ))
        .push(glass_action_pill(
            palette,
            Icon::X,
            "取消",
            Some(Message::BrowserDownloadControl {
                id: item.id.clone(),
                action: "cancel".to_string(),
            }),
        ));

    container(
        column![
            row![
                text(&item.title)
                    .size(CARD_TITLE_SIZE)
                    .font(font_semibold())
                    .color(palette.ink_primary)
                    .wrapping(text::Wrapping::None),
                space::horizontal(),
                text(&item.status)
                    .size(CAPTION_SIZE)
                    .color(palette.ink_secondary),
            ]
            .spacing(10)
            .align_y(Alignment::Center),
            progress_bar(0.0..=1.0, ratio)
                .girth(4.0)
                .length(Length::Fill)
                .style(progress_bar_style(palette)),
            footer,
        ]
        .spacing(8),
    )
    .padding(14)
    .width(Length::Fill)
    .style(card_container(palette, RADIUS_MD, false))
    .into()
}

fn rating_pill<'a>(palette: CinemaPalette, rating: f64) -> Element<'a, Message> {
    container(
        row![
            icon(Icon::StarFilled, 9.0, Color::WHITE),
            text(format!("{rating:.1}"))
                .size(11.0)
                .font(font_bold())
                .color(Color::WHITE),
        ]
        .spacing(3)
        .align_y(Alignment::Center),
    )
    .padding([2, 6])
    .style(rating_badge_container(palette))
    .into()
}

fn sort_segment_pill<'a>(
    palette: CinemaPalette,
    label: &'a str,
    value: &'a str,
    current: &str,
) -> Element<'a, Message> {
    let active = current == value;
    button(
        text(label)
            .size(12.0)
            .font(if active { font_semibold() } else { font_medium() })
            .color(if active {
                palette.coral_bright
            } else {
                palette.ink_secondary
            }),
    )
    .padding([4, 11])
    .style(move |_, _| button::Style {
        background: if active {
            Some(Background::Color(with_alpha(palette.coral, 0.16)))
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
    .on_press(Message::ChartSortChanged(value.to_string()))
    .into()
}

fn mark_pill<'a>(
    palette: CinemaPalette,
    label: &'a str,
    active: bool,
    msg: Message,
) -> Element<'a, Message> {
    button(
        text(label)
            .size(11.5)
            .font(if active { font_semibold() } else { font_medium() }),
    )
    .padding([4, 10])
    .style(coral_pill_button(palette, active))
    .on_press(msg)
    .into()
}

fn category_filter_pill<'a>(
    palette: CinemaPalette,
    label: &'a str,
    value: &'a str,
    count: usize,
    active: bool,
) -> Element<'a, Message> {
    let mut inner = row![text(label)
        .size(12.0)
        .font(if active { font_semibold() } else { font_medium() })]
    .spacing(4)
    .align_y(Alignment::Center);
    if count > 0 {
        inner = inner.push(text(count.to_string()).size(11.0));
    }
    button(inner)
        .padding([5, 11])
        .style(pill_button(palette, active))
        .on_press(Message::WatchlistFilterKindChanged(value.to_string()))
        .into()
}

fn glass_action_pill<'a>(
    palette: CinemaPalette,
    glyph: Icon,
    label: &'a str,
    on_press: Option<Message>,
) -> Element<'a, Message> {
    let tint = if on_press.is_some() {
        palette.ink_secondary
    } else {
        palette.ink_muted
    };
    let mut btn = button(
        row![
            icon(glyph, 11.0, tint),
            text(label).size(11.5).font(font_medium()).color(tint),
        ]
        .spacing(4)
        .align_y(Alignment::Center),
    )
    .padding([5, 10])
    .style(pill_button(palette, false));
    if let Some(msg) = on_press {
        btn = btn.on_press(msg);
    }
    btn.into()
}

/// Backfills missing summary metadata on `BtResourceDetail` from the clicked `BtSearchResult`
/// because Go `GET /api/ios/v1/bt/detail/{token}` only returns `{description, media_info, image_paths}`.
pub fn backfill_bt_detail(
    mut detail: BtResourceDetail,
    token: &str,
    source: Option<&BtSearchResult>,
) -> BtResourceDetail {
    if detail.token.trim().is_empty() {
        detail.token = if !token.trim().is_empty() {
            token.to_string()
        } else {
            source.map(|s| s.token.clone()).unwrap_or_default()
        };
    }
    if let Some(src) = source {
        if detail.title.trim().is_empty() {
            detail.title = src.title.clone();
        }
        if detail.indexer_name.trim().is_empty() {
            detail.indexer_name = src.indexer_name.clone();
        }
        if detail.size_bytes <= 0 {
            detail.size_bytes = src.size_bytes;
        }
        if detail.seeders == 0 && src.seeders > 0 {
            detail.seeders = src.seeders;
        }
        if detail.leechers == 0 && src.leechers > 0 {
            detail.leechers = src.leechers;
        }
    }
    detail
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn watchlist_av_auto_detection_and_manual_override_reset() {
        let mut state = DiscoverDownloadsState::new();
        assert_eq!(state.new_watch_kind, WatchlistKindOption::Movie);
        assert!(!state.kind_manually_picked);

        // Typing an AV code auto-switches to AV
        state.apply_watchlist_title_input("SSIS-001".to_string());
        assert_eq!(state.new_watch_kind, WatchlistKindOption::Av);

        // Clearing input resets manual flag
        state.select_watchlist_kind_manually(WatchlistKindOption::Anime);
        assert!(state.kind_manually_picked);
        assert_eq!(state.new_watch_kind, WatchlistKindOption::Anime);

        // While manually picked, typing FC2 code respects manual choice
        state.apply_watchlist_title_input("FC2-PPV-1234567".to_string());
        assert_eq!(state.new_watch_kind, WatchlistKindOption::Anime);

        // Emptying input resets manual override so subsequent AV input auto-detects again
        state.apply_watchlist_title_input("   ".to_string());
        assert!(!state.kind_manually_picked);
        state.apply_watchlist_title_input("FC2-PPV-1234567".to_string());
        assert_eq!(state.new_watch_kind, WatchlistKindOption::Av);
    }

    #[test]
    fn download_progress_normalizes_ratio_and_percentage() {
        assert_eq!(normalize_download_progress(-5.0), 0.0);
        assert_eq!(normalize_download_progress(f64::NAN), 0.0);
        assert_eq!(normalize_download_progress(0.0), 0.0);
        assert!((normalize_download_progress(0.45) - 0.45).abs() < 1e-6);
        assert_eq!(normalize_download_progress(1.0), 1.0);
        assert!((normalize_download_progress(45.0) - 0.45).abs() < 1e-6);
        assert_eq!(normalize_download_progress(100.0), 1.0);
        assert_eq!(normalize_download_progress(150.0), 1.0);
    }

    #[test]
    fn chart_poll_active_only_on_charts_tab_while_refreshing_or_backfilling() {
        let mut state = DiscoverDownloadsState::new();
        assert!(!state.needs_chart_poll());

        state.chart_data = Some(MovieChartsResponse {
            cache: cineinsight_core::models::MovieChartCacheInfo {
                refreshing: true,
                ..Default::default()
            },
            ..Default::default()
        });
        assert!(state.needs_chart_poll());

        state.active_tab = DiscoverSubTab::Watchlist;
        assert!(!state.needs_chart_poll());

        state.active_tab = DiscoverSubTab::Charts;
        state.chart_data.as_mut().unwrap().cache.refreshing = false;
        state.chart_data.as_mut().unwrap().backfill.pending = 3;
        assert!(state.needs_chart_poll());
    }

    #[test]
    fn watchlist_filters_by_category_and_local_search() {
        let mut state = DiscoverDownloadsState::new();
        state.watchlist = vec![
            WatchlistItem {
                id: 1,
                title: "沙丘2".to_string(),
                original_title: "Dune: Part Two".to_string(),
                kind: "movie".to_string(),
                genres: "科幻".to_string(),
                ..Default::default()
            },
            WatchlistItem {
                id: 2,
                title: "葬送的芙莉莲".to_string(),
                kind: "anime".to_string(),
                genres: "奇幻".to_string(),
                ..Default::default()
            },
        ];

        assert_eq!(state.filtered_watchlist().len(), 2);
        state.watch_filter_kind = "anime".to_string();
        assert_eq!(state.filtered_watchlist().len(), 1);
        assert_eq!(state.filtered_watchlist()[0].id, 2);

        state.watch_filter_kind = "all".to_string();
        state.watch_search_text = "dune".to_string();
        assert_eq!(state.filtered_watchlist().len(), 1);
        assert_eq!(state.filtered_watchlist()[0].id, 1);
    }

    #[test]
    fn bt_detail_backfills_metadata_from_search_result_and_preserves_token() {
        // Go GET /api/ios/v1/bt/detail/{token} only returns {description, media_info, image_paths}.
        let raw: BtResourceDetail = serde_json::from_str(
            r#"{"description":"4K Remux 简介","media_info":"HEVC 10bit","image_paths":[]}"#,
        )
        .expect("deserialize Go BTResourceDetail");
        assert!(raw.token.is_empty());
        assert!(raw.title.is_empty());

        let search_row = BtSearchResult {
            token: "ci-bt-abc123".to_string(),
            title: "Dune.Part.Two.2024.2160p".to_string(),
            indexer_name: "MTeam".to_string(),
            size_bytes: 24_000_000_000,
            seeders: 120,
            leechers: 14,
            ..Default::default()
        };

        let filled = backfill_bt_detail(raw, "ci-bt-abc123", Some(&search_row));
        assert_eq!(filled.token, "ci-bt-abc123");
        assert_eq!(filled.title, "Dune.Part.Two.2024.2160p");
        assert_eq!(filled.indexer_name, "MTeam");
        assert_eq!(filled.size_bytes, 24_000_000_000);
        assert_eq!(filled.seeders, 120);
        assert_eq!(filled.leechers, 14);
        assert!(filled.overview.contains("4K Remux 简介"));
        assert!(filled.overview.contains("HEVC 10bit"));
    }

    #[test]
    fn bt_detail_file_selection_keys_by_slice_position_when_file_index_is_zero() {
        use std::sync::Arc;
        use cineinsight_core::models::BtResourceFile;
        use cineinsight_core::{init_crypto_provider, InMemoryVault, ServerProfile};

        init_crypto_provider();
        let mut state = DiscoverDownloadsState::new();
        let api = ApiClient::new(
            ServerProfile::local_default(),
            Arc::new(InMemoryVault::default()),
        )
        .expect("construct ApiClient");

        let detail = BtResourceDetail {
            overview: "desc".to_string(),
            files: vec![
                BtResourceFile {
                    id: "f1".to_string(),
                    name: "movie.mkv".to_string(),
                    size_bytes: 10_000,
                    size_text: String::new(),
                    index: 0,
                },
                BtResourceFile {
                    id: "f2".to_string(),
                    name: "subs.srt".to_string(),
                    size_bytes: 500,
                    size_text: String::new(),
                    index: 0,
                },
                BtResourceFile {
                    id: "f3".to_string(),
                    name: "sample.mkv".to_string(),
                    size_bytes: 2_000,
                    size_text: String::new(),
                    index: 0,
                },
            ],
            ..Default::default()
        };

        let _ = state.update(
            &api,
            Message::BtDetailLoaded {
                token: "ci-bt-xyz".to_string(),
                fallback: None,
                result: Ok(Box::new(detail)),
            },
        );

        assert_eq!(
            state.bt_detail.as_ref().map(|d| d.token.as_str()),
            Some("ci-bt-xyz")
        );
        assert_eq!(
            state.bt_detail_selected_files.iter().copied().collect::<Vec<_>>(),
            vec![0, 1, 2]
        );

        // Uncheck middle file (slice position 1) — must not collide with index 0 or 2
        let _ = state.update(&api, Message::BtToggleDetailFile(1, false));
        assert_eq!(
            state.bt_detail_selected_files.iter().copied().collect::<Vec<_>>(),
            vec![0, 2]
        );

        // Select-all restores all 3 slice positions
        let _ = state.update(&api, Message::BtSelectAllDetailFiles(true));
        assert_eq!(
            state.bt_detail_selected_files.iter().copied().collect::<Vec<_>>(),
            vec![0, 1, 2]
        );
    }
}
