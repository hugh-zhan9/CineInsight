use std::collections::HashSet;

use cineinsight_core::models::{
    AiTagCandidateItem, BackgroundTaskItem, InboxResponse, TasksResponse, TrashItem,
};
use cineinsight_core::ApiClient;
use cineinsight_ui::{
    card_container, coral_cta_button, danger_button, empty_state, font_bold, font_medium,
    font_semibold, hairline_rule, icon, pill_button, progress_bar_style, remote_image_box,
    scrollable_style, section_header, short_date, with_alpha, AppIntent, CinemaPalette,
    EmptyStateProps, Icon, RemoteImageProps, ToastLevel, CAPTION_SIZE, CARD_TITLE_SIZE,
    METADATA_SIZE, RADIUS_MD, RADIUS_PILL,
};
use iced::border::Border;
use iced::widget::{
    button, checkbox, column, container, image, progress_bar, row, rule, scrollable, space, text,
};
use iced::{Alignment, Background, ContentFit, Element, Length, Task};

use crate::image_store::ImageStore;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum InboxSubTab {
    #[default]
    AiTags,
    Tasks,
    Trash,
}

impl InboxSubTab {
    pub const ALL: [Self; 3] = [Self::AiTags, Self::Tasks, Self::Trash];

    pub fn label(self) -> &'static str {
        match self {
            Self::AiTags => "AI 标签待审",
            Self::Tasks => "后台任务",
            Self::Trash => "废纸篓",
        }
    }

    pub fn from_name(raw: &str) -> Self {
        match raw.trim().to_ascii_lowercase().as_str() {
            "tasks" | "task" => Self::Tasks,
            "trash" => Self::Trash,
            _ => Self::AiTags,
        }
    }
}

/// The exact 6 1-click maintenance task triggers matching macOS `InboxTasksView`.
pub const QUICK_TASK_TRIGGERS: [(&str, Icon, &str); 6] = [
    ("扫描视频片库", Icon::Folder, "scan_videos"),
    ("扫描照片库", Icon::Photo, "scan_images"),
    ("AI 视频打标", Icon::Sparkles, "ai_tagging"),
    ("人脸识别", Icon::User, "face_analysis"),
    ("场景视觉索引", Icon::Eye, "scene_index"),
    ("补全技术信息", Icon::Sliders, "technical_backfill"),
];

#[derive(Debug, Clone)]
pub enum Message {
    ReloadAll,
    ReloadTasks,
    SelectTab(InboxSubTab),

    // 1. AI Tag Review
    InboxLoaded(Result<InboxResponse, String>),
    ToggleSelectCandidate(u64, bool),
    ToggleSelectAll,
    ApproveSingle(u64),
    RejectSingle(u64),
    ApproveBatch,
    RejectBatch,
    OpenVideo(u64),
    InboxMutated(Result<Option<String>, String>),

    // 2. Background Tasks
    TasksLoaded(Result<TasksResponse, String>),
    TriggerTask {
        action: String,
        task_key: Option<String>,
    },
    TaskTriggered(Result<(), String>),

    // 3. Trash
    SelectTrashKind(String),
    TrashLoaded(Result<Vec<TrashItem>, String>),
    RestoreTrashItem(u64),
    TrashRestored(Result<u64, String>),

    ImageLoaded(String, Option<image::Handle>),
}

#[derive(Debug)]
pub struct InboxTasksState {
    pub active_tab: InboxSubTab,

    // AI Tags
    pub pending_tags: Vec<AiTagCandidateItem>,
    pub pending_total: i64,
    pub selected_candidate_ids: HashSet<u64>,
    pub is_mutating_inbox: bool,

    // Tasks
    pub tasks: Vec<BackgroundTaskItem>,

    // Trash
    pub trash_kind: String,
    pub trash_items: Vec<TrashItem>,

    pub is_loading: bool,
    images: ImageStore,
}

impl Default for InboxTasksState {
    fn default() -> Self {
        Self::new()
    }
}

impl InboxTasksState {
    pub fn new() -> Self {
        Self {
            active_tab: InboxSubTab::AiTags,
            pending_tags: Vec::new(),
            pending_total: 0,
            selected_candidate_ids: HashSet::new(),
            is_mutating_inbox: false,
            tasks: Vec::new(),
            trash_kind: "video".to_string(),
            trash_items: Vec::new(),
            is_loading: false,
            images: ImageStore::new(),
        }
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.pending_tags.clear();
        self.pending_total = 0;
        self.selected_candidate_ids.clear();
        self.tasks.clear();
        self.trash_items.clear();
        self.images.clear();
    }

    pub fn open_tab_by_name(&mut self, api: &ApiClient, name: &str) -> Task<Message> {
        self.active_tab = InboxSubTab::from_name(name);
        self.reload_all_task(api)
    }

    pub fn update(
        &mut self,
        api: &ApiClient,
        message: Message,
    ) -> (Task<Message>, Vec<AppIntent>) {
        let mut intents = Vec::new();
        match message {
            Message::ReloadAll => {
                return (self.reload_all_task(api), intents);
            }
            Message::ReloadTasks => {
                return (self.fetch_tasks_task(api), intents);
            }
            Message::SelectTab(tab) => {
                self.active_tab = tab;
            }

            // 1. AI Tags
            Message::InboxLoaded(res) => {
                self.is_loading = false;
                if let Ok(inbox) = res {
                    let paths: Vec<String> = inbox
                        .pending_ai_tags
                        .iter()
                        .map(|t| t.effective_thumb_path())
                        .collect();
                    let valid_ids: HashSet<u64> =
                        inbox.pending_ai_tags.iter().map(|t| t.id).collect();
                    self.selected_candidate_ids
                        .retain(|id| valid_ids.contains(id));
                    self.pending_total = inbox.pending_total;
                    self.pending_tags = inbox.pending_ai_tags;
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
            }
            Message::ToggleSelectCandidate(id, checked) => {
                if checked {
                    self.selected_candidate_ids.insert(id);
                } else {
                    self.selected_candidate_ids.remove(&id);
                }
            }
            Message::ToggleSelectAll => {
                if self.selected_candidate_ids.len() == self.pending_tags.len() {
                    self.selected_candidate_ids.clear();
                } else {
                    self.selected_candidate_ids =
                        self.pending_tags.iter().map(|i| i.id).collect();
                }
            }
            Message::ApproveSingle(id) => {
                if self.is_mutating_inbox {
                    return (Task::none(), intents);
                }
                self.is_mutating_inbox = true;
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .mutate_inbox_ai_tags("approve", Some(id), None)
                                .await
                                .map(|_| None)
                                .map_err(|e| e.to_string())
                        },
                        Message::InboxMutated,
                    ),
                    intents,
                );
            }
            Message::RejectSingle(id) => {
                if self.is_mutating_inbox {
                    return (Task::none(), intents);
                }
                self.is_mutating_inbox = true;
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .mutate_inbox_ai_tags("reject", Some(id), None)
                                .await
                                .map(|_| None)
                                .map_err(|e| e.to_string())
                        },
                        Message::InboxMutated,
                    ),
                    intents,
                );
            }
            Message::ApproveBatch => {
                return (self.batch_mutate_task(api, "approve_batch"), intents);
            }
            Message::RejectBatch => {
                return (self.batch_mutate_task(api, "reject_batch"), intents);
            }
            Message::OpenVideo(video_id) => {
                intents.push(AppIntent::OpenVideoDetail(video_id));
            }
            Message::InboxMutated(res) => {
                self.is_mutating_inbox = false;
                match res {
                    Ok(toast_msg) => {
                        self.selected_candidate_ids.clear();
                        if let Some(msg) = toast_msg {
                            intents.push(AppIntent::ShowToast {
                                text: msg,
                                level: ToastLevel::Success,
                            });
                        }
                        intents.push(AppIntent::RefreshLibrary);
                        intents.push(AppIntent::RefreshBadges);
                        return (self.fetch_inbox_task(api), intents);
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }

            // 2. Tasks
            Message::TasksLoaded(res) => {
                if let Ok(resp) = res {
                    self.tasks = resp.tasks;
                }
            }
            Message::TriggerTask { action, task_key } => {
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .trigger_task_action(&action, task_key.as_deref())
                                .await
                                .map_err(|e| e.to_string())
                        },
                        Message::TaskTriggered,
                    ),
                    intents,
                );
            }
            Message::TaskTriggered(res) => match res {
                Ok(()) => {
                    intents.push(AppIntent::ShowToast {
                        text: "指令已发送".to_string(),
                        level: ToastLevel::Success,
                    });
                    intents.push(AppIntent::RefreshBadges);
                    return (self.fetch_tasks_task(api), intents);
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },

            // 3. Trash
            Message::SelectTrashKind(kind) => {
                if self.trash_kind != kind {
                    self.trash_kind = kind;
                    return (self.fetch_trash_task(api), intents);
                }
            }
            Message::TrashLoaded(res) => {
                if let Ok(items) = res {
                    self.trash_items = items;
                }
            }
            Message::RestoreTrashItem(id) => {
                let kind = self.trash_kind.clone();
                let client = api.clone();
                return (
                    Task::perform(
                        async move {
                            client
                                .restore_trash(&kind, &[id])
                                .await
                                .map(|_| id)
                                .map_err(|e| e.to_string())
                        },
                        Message::TrashRestored,
                    ),
                    intents,
                );
            }
            Message::TrashRestored(res) => match res {
                Ok(id) => {
                    self.trash_items.retain(|i| i.id != id);
                    intents.push(AppIntent::RefreshLibrary);
                    intents.push(AppIntent::ShowToast {
                        text: "已恢复到片库".to_string(),
                        level: ToastLevel::Success,
                    });
                }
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
        let header = self.view_header_tabs(palette);
        let body = match self.active_tab {
            InboxSubTab::AiTags => self.view_ai_tags_pane(palette),
            InboxSubTab::Tasks => self.view_tasks_pane(palette),
            InboxSubTab::Trash => self.view_trash_pane(palette),
        };

        column![
            header,
            rule::horizontal(1).style(hairline_rule(palette)),
            body,
        ]
        .width(Length::Fill)
        .height(Length::Fill)
        .into()
    }

    fn view_header_tabs(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let running_count = self.tasks.iter().filter(|t| t.is_running()).count();
        let mut bar = row![].spacing(10).align_y(Alignment::Center);

        for tab in InboxSubTab::ALL {
            let active = self.active_tab == tab;
            let badge: usize = match tab {
                InboxSubTab::AiTags => self.pending_total.max(0) as usize,
                InboxSubTab::Tasks => running_count,
                InboxSubTab::Trash => self.trash_items.len(),
            };

            let mut inner = row![text(tab.label())
                .size(13.0)
                .font(if active { font_bold() } else { font_medium() })]
            .spacing(6)
            .align_y(Alignment::Center);

            if badge > 0 {
                let badge_bg = if active {
                    iced::Color::from_rgba(0.0, 0.0, 0.0, 0.20)
                } else {
                    with_alpha(palette.coral, 0.22)
                };
                inner = inner.push(
                    container(text(badge.to_string()).size(11.0).font(font_medium()))
                        .padding([1, 6])
                        .style(move |_| container::Style {
                            background: Some(Background::Color(badge_bg)),
                            border: Border {
                                radius: RADIUS_PILL.into(),
                                ..Default::default()
                            },
                            ..Default::default()
                        }),
                );
            }

            bar = bar.push(
                button(inner)
                    .padding([7, 14])
                    .style(pill_button(palette, active))
                    .on_press(Message::SelectTab(tab)),
            );
        }

        container(row![bar, space::horizontal()])
            .padding([12, 24])
            .width(Length::Fill)
            .into()
    }

    // MARK: - 1. AI 标签待审

    fn view_ai_tags_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut col = column![].width(Length::Fill).height(Length::Fill);

        if !self.pending_tags.is_empty() {
            let all_selected = self.selected_candidate_ids.len() == self.pending_tags.len();
            let sel_count = self.selected_candidate_ids.len();

            let approve_label = if sel_count == 0 {
                format!("全部采纳 ({})", self.pending_tags.len())
            } else {
                format!("采纳所选 ({sel_count})")
            };
            let reject_label = if sel_count == 0 {
                "全部忽略"
            } else {
                "忽略所选"
            };

            let mut approve_btn = button(text(approve_label).size(12.5).font(font_semibold()))
                .padding([6, 14])
                .style(coral_cta_button(palette));
            let mut reject_btn = button(text(reject_label).size(12.5).font(font_medium()))
                .padding([6, 12])
                .style(pill_button(palette, false));
            if !self.is_mutating_inbox {
                approve_btn = approve_btn.on_press(Message::ApproveBatch);
                reject_btn = reject_btn.on_press(Message::RejectBatch);
            }

            let batch_bar = container(
                row![
                    button(
                        text(if all_selected { "取消全选" } else { "全选当前" })
                            .size(12.5)
                            .font(font_medium()),
                    )
                    .padding([6, 12])
                    .style(pill_button(palette, false))
                    .on_press(Message::ToggleSelectAll),
                    approve_btn,
                    reject_btn,
                    space::horizontal(),
                    text(format!("共 {} 条待审", self.pending_total))
                        .size(METADATA_SIZE)
                        .color(palette.ink_secondary),
                ]
                .spacing(10)
                .align_y(Alignment::Center),
            )
            .padding([12, 24])
            .width(Length::Fill);

            col = col
                .push(batch_bar)
                .push(rule::horizontal(1).style(hairline_rule(palette)));
        }

        if self.pending_tags.is_empty() && !self.is_loading {
            col = col.push(empty_state(
                palette,
                EmptyStateProps::new(Icon::CheckCircle, "暂无待审标签"),
            ));
        } else {
            let mut list = column![].spacing(10).padding(24).width(Length::Fill);
            for item in &self.pending_tags {
                list = list.push(self.view_inbox_tag_row(palette, item));
            }
            col = col.push(
                scrollable(list)
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .style(scrollable_style(palette)),
            );
        }

        col.into()
    }

    fn view_inbox_tag_row<'a>(
        &'a self,
        palette: CinemaPalette,
        item: &'a AiTagCandidateItem,
    ) -> Element<'a, Message> {
        let checked = self.selected_candidate_ids.contains(&item.id);
        let id = item.id;
        let thumb = button(remote_image_box(
            palette,
            RemoteImageProps::new(self.images.get(&item.effective_thumb_path()))
                .width(Length::Fixed(78.0))
                .height(Length::Fixed(46.0))
                .border_radius(6.0)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::Film, 16.0),
        ))
        .padding(0)
        .style(|_, _| button::Style::default())
        .on_press(Message::OpenVideo(item.video_id));

        let mut header_row = row![
            text(item.display_label())
                .size(CARD_TITLE_SIZE)
                .font(font_semibold())
                .color(palette.coral_bright),
            container(
                text(if item.is_new_tag() { "新标签" } else { "已有标签" })
                    .size(10.5)
                    .font(font_semibold())
                    .color(palette.ink_secondary),
            )
            .padding([2, 6])
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.surface_highlight)),
                border: Border {
                    radius: RADIUS_PILL.into(),
                    ..Default::default()
                },
                ..Default::default()
            }),
        ]
        .spacing(8)
        .align_y(Alignment::Center);

        if !item.video_title.is_empty() {
            header_row = header_row.push(
                button(
                    text(&item.video_title)
                        .size(12.0)
                        .color(palette.ink_secondary)
                        .wrapping(text::Wrapping::None),
                )
                .padding([2, 4])
                .style(|_, _| button::Style::default())
                .on_press(Message::OpenVideo(item.video_id)),
            );
        }

        let mut info = column![header_row].spacing(4).width(Length::Fill);
        if !item.reasoning.is_empty() {
            info = info.push(
                text(&item.reasoning)
                    .size(CAPTION_SIZE)
                    .color(palette.ink_secondary),
            );
        }

        let mut approve = button(text("采纳").size(12.0).font(font_semibold()))
            .padding([5, 12])
            .style(coral_cta_button(palette));
        let mut reject = button(text("忽略").size(12.0).font(font_medium()))
            .padding([5, 10])
            .style(pill_button(palette, false));
        if !self.is_mutating_inbox {
            approve = approve.on_press(Message::ApproveSingle(id));
            reject = reject.on_press(Message::RejectSingle(id));
        }

        container(
            row![
                checkbox(checked)
                    .size(16.0)
                    .on_toggle(move |v| Message::ToggleSelectCandidate(id, v)),
                thumb,
                info,
                row![approve, reject].spacing(8),
            ]
            .spacing(14)
            .align_y(Alignment::Center),
        )
        .padding(12)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false))
        .into()
    }

    // MARK: - 2. 后台任务

    fn view_tasks_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let triggers: Vec<Element<'_, Message>> = QUICK_TASK_TRIGGERS
            .iter()
            .map(|&(label, glyph, action)| {
                button(
                    row![
                        icon(glyph, 13.0, palette.ink_primary),
                        text(label)
                            .size(13.0)
                            .font(font_semibold())
                            .color(palette.ink_primary),
                    ]
                    .spacing(7)
                    .align_y(Alignment::Center),
                )
                .padding([9, 14])
                .style(pill_button(palette, false))
                .on_press(Message::TriggerTask {
                    action: action.to_string(),
                    task_key: None,
                })
                .into()
            })
            .collect();

        let running_count = self.tasks.iter().filter(|t| t.is_running()).count();
        let mut tasks_col = column![section_header(
            palette,
            "任务状态",
            Some(format!("{running_count} 项运行中")),
            None,
        )]
        .spacing(12)
        .width(Length::Fill);

        if self.tasks.is_empty() {
            tasks_col = tasks_col.push(empty_state(
                palette,
                EmptyStateProps::new(Icon::CheckCircle, "暂无后台任务"),
            ));
        } else {
            for task in &self.tasks {
                tasks_col = tasks_col.push(view_task_card(palette, task));
            }
        }

        scrollable(
            column![
                column![
                    section_header(palette, "快捷执行", None, None),
                    row(triggers).spacing(10).wrap().vertical_spacing(10),
                ]
                .spacing(12),
                tasks_col,
            ]
            .spacing(22)
            .padding(24)
            .width(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .style(scrollable_style(palette))
        .into()
    }

    // MARK: - 3. 废纸篓

    fn view_trash_pane(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let toolbar = container(
            row![
                button(text("视频").size(12.5).font(font_medium()))
                    .padding([5, 14])
                    .style(pill_button(palette, self.trash_kind == "video"))
                    .on_press(Message::SelectTrashKind("video".to_string())),
                button(text("照片").size(12.5).font(font_medium()))
                    .padding([5, 14])
                    .style(pill_button(palette, self.trash_kind == "image"))
                    .on_press(Message::SelectTrashKind("image".to_string())),
                space::horizontal(),
                text(format!("{} 项可恢复", self.trash_items.len()))
                    .size(METADATA_SIZE)
                    .color(palette.ink_secondary),
            ]
            .spacing(8)
            .align_y(Alignment::Center),
        )
        .padding([12, 24])
        .width(Length::Fill);

        let body: Element<'_, Message> = if self.trash_items.is_empty() {
            empty_state(palette, EmptyStateProps::new(Icon::Trash, "废纸篓为空"))
        } else {
            let mut list = column![].spacing(10).padding([0, 24]).width(Length::Fill);
            for item in &self.trash_items {
                let title = if item.title.is_empty() {
                    format!("#{}", item.id)
                } else {
                    item.title.clone()
                };
                let mut meta = row![text(item.formatted_size())
                    .size(CAPTION_SIZE)
                    .color(palette.ink_secondary)]
                .spacing(8);
                if !item.deleted_at.is_empty() {
                    meta = meta.push(
                        text(short_date(&item.deleted_at))
                            .size(CAPTION_SIZE)
                            .color(palette.ink_secondary),
                    );
                }
                if !item.path.is_empty() {
                    meta = meta.push(
                        text(&item.path)
                            .size(CAPTION_SIZE)
                            .color(palette.ink_muted)
                            .wrapping(text::Wrapping::None),
                    );
                }

                list = list.push(
                    container(
                        row![
                            column![
                                text(title)
                                    .size(CARD_TITLE_SIZE)
                                    .font(font_semibold())
                                    .color(palette.ink_primary),
                                meta,
                            ]
                            .spacing(3)
                            .width(Length::Fill),
                            button(text("恢复").size(12.0).font(font_semibold()))
                                .padding([6, 14])
                                .style(coral_cta_button(palette))
                                .on_press(Message::RestoreTrashItem(item.id)),
                        ]
                        .spacing(12)
                        .align_y(Alignment::Center),
                    )
                    .padding(14)
                    .width(Length::Fill)
                    .style(card_container(palette, RADIUS_MD, false)),
                );
            }
            scrollable(list)
                .width(Length::Fill)
                .height(Length::Fill)
                .style(scrollable_style(palette))
                .into()
        };

        column![toolbar, body]
            .width(Length::Fill)
            .height(Length::Fill)
            .into()
    }

    // MARK: - API Tasks

    pub fn reload_all_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.is_loading = true;
        Task::batch([
            self.fetch_inbox_task(api),
            self.fetch_tasks_task(api),
            self.fetch_trash_task(api),
        ])
    }

    fn fetch_inbox_task(&self, api: &ApiClient) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move { client.fetch_inbox().await.map_err(|e| e.to_string()) },
            Message::InboxLoaded,
        )
    }

    fn fetch_tasks_task(&self, api: &ApiClient) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move { client.fetch_tasks().await.map_err(|e| e.to_string()) },
            Message::TasksLoaded,
        )
    }

    fn fetch_trash_task(&self, api: &ApiClient) -> Task<Message> {
        let kind = self.trash_kind.clone();
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_trash(&kind)
                    .await
                    .map(|r| r.items)
                    .map_err(|e| e.to_string())
            },
            Message::TrashLoaded,
        )
    }

    fn batch_mutate_task(&mut self, api: &ApiClient, action: &'static str) -> Task<Message> {
        if self.is_mutating_inbox || self.pending_tags.is_empty() {
            return Task::none();
        }
        let ids: Vec<u64> = if self.selected_candidate_ids.is_empty() {
            self.pending_tags.iter().map(|i| i.id).collect()
        } else {
            self.selected_candidate_ids.iter().copied().collect()
        };
        if ids.is_empty() {
            return Task::none();
        }
        self.is_mutating_inbox = true;
        let count = ids.len();
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .mutate_inbox_ai_tags(action, None, Some(&ids))
                    .await
                    .map(|_| {
                        Some(if action == "approve_batch" {
                            format!("已批量采纳 {count} 个标签")
                        } else {
                            format!("已批量忽略 {count} 个标签")
                        })
                    })
                    .map_err(|e| e.to_string())
            },
            Message::InboxMutated,
        )
    }
}

fn view_task_card<'a>(palette: CinemaPalette, task: &'a BackgroundTaskItem) -> Element<'a, Message> {
    let is_running = task.is_running();
    let mut left = column![row![
        text(&task.name)
            .size(CARD_TITLE_SIZE)
            .font(font_semibold())
            .color(palette.ink_primary),
        container(
            text(task.status_label())
                .size(11.0)
                .color(if is_running {
                    palette.coral_bright
                } else {
                    palette.ink_secondary
                }),
        )
        .padding([2, 7])
        .style(move |_| container::Style {
            background: Some(Background::Color(palette.surface_highlight)),
            border: Border {
                radius: RADIUS_PILL.into(),
                ..Default::default()
            },
            ..Default::default()
        }),
    ]
    .spacing(8)
    .align_y(Alignment::Center)]
    .spacing(6)
    .width(Length::Fill);

    if is_running && task.total > 0 {
        left = left
            .push(
                progress_bar(0.0..=1.0, (task.progress as f32).clamp(0.0, 1.0))
                    .girth(3.5)
                    .length(Length::Fill)
                    .style(progress_bar_style(palette)),
            )
            .push(
                text(format!("{} / {}", task.processed, task.total))
                    .size(11.0)
                    .color(palette.ink_secondary),
            );
    } else if !task.message.is_empty() {
        left = left.push(
            text(&task.message)
                .size(CAPTION_SIZE)
                .color(palette.ink_secondary),
        );
    } else if !task.wait_reason.is_empty() {
        left = left.push(
            text(&task.wait_reason)
                .size(CAPTION_SIZE)
                .color(palette.ink_muted),
        );
    }

    let mut actions = row![].spacing(8).align_y(Alignment::Center);
    if task.status.eq_ignore_ascii_case("waiting") {
        actions = actions.push(
            button(text("立即运行").size(12.0).font(font_medium()))
                .padding([5, 11])
                .style(pill_button(palette, false))
                .on_press(Message::TriggerTask {
                    action: "run_gated_now".to_string(),
                    task_key: Some(task.key.clone()),
                }),
        );
    }
    if is_running && task.cancellable {
        actions = actions.push(
            button(text("取消").size(12.0).font(font_medium()))
                .padding([5, 11])
                .style(danger_button(palette))
                .on_press(Message::TriggerTask {
                    action: "cancel".to_string(),
                    task_key: Some(task.key.clone()),
                }),
        );
    }

    container(
        row![left, actions]
            .spacing(14)
            .align_y(Alignment::Center),
    )
    .padding(14)
    .width(Length::Fill)
    .style(card_container(palette, RADIUS_MD, false))
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn inbox_sub_tabs_and_six_quick_triggers_match_spec() {
        assert_eq!(InboxSubTab::from_name("tasks"), InboxSubTab::Tasks);
        assert_eq!(InboxSubTab::from_name("trash"), InboxSubTab::Trash);
        assert_eq!(InboxSubTab::from_name("ai_tags"), InboxSubTab::AiTags);
        assert_eq!(InboxSubTab::from_name("unknown"), InboxSubTab::AiTags);

        assert_eq!(QUICK_TASK_TRIGGERS.len(), 6);
        let actions: Vec<&str> = QUICK_TASK_TRIGGERS.iter().map(|t| t.2).collect();
        assert_eq!(
            actions,
            vec![
                "scan_videos",
                "scan_images",
                "ai_tagging",
                "face_analysis",
                "scene_index",
                "technical_backfill",
            ]
        );
    }
}
