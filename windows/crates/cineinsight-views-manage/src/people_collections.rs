use cineinsight_core::models::{
    CollectionDetailResponse, CollectionItem, PatchVideoRequest, PersonDetailResponse, PersonItem,
    VideoCard,
};
use cineinsight_core::ApiClient;
use cineinsight_ui::{
    capsule_text_input_style, card_container, coral_cta_button, empty_state, font_bold,
    font_medium, font_semibold, hairline_rule, icon, modal_container, modal_overlay, pill_button,
    remote_image_box, scrollable_style, section_header, sidebar_container, subtle_button,
    text_input_style, trash_confirm_dialog, video_poster_card, with_alpha, AppIntent,
    CinemaPalette, EmptyStateProps, Icon, PlayerLaunchRequest, RemoteImageProps, ToastLevel,
    TrashDialogProps, VideoCardCallbacks, CAPTION_SIZE, DETAIL_TITLE_SIZE, RADIUS_MD, RADIUS_PILL,
    SHEET_TITLE_SIZE,
};
use iced::widget::{
    button, column, container, image, row, rule, scrollable, space, text, text_input,
};
use iced::{Alignment, Background, ContentFit, Element, Length, Task};

use crate::image_store::{video_card_to_props, ImageStore};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum PeopleCollectionsTab {
    #[default]
    People,
    Collections,
}

impl PeopleCollectionsTab {
    pub const ALL: [Self; 2] = [Self::People, Self::Collections];

    pub fn label(self) -> &'static str {
        match self {
            Self::People => "人物",
            Self::Collections => "合集",
        }
    }
}

#[derive(Debug, Clone)]
pub enum Message {
    Load,
    SelectTab(PeopleCollectionsTab),
    SearchChanged(String),
    PeopleLoaded(Result<Vec<PersonItem>, String>),
    CollectionsLoaded(Result<Vec<CollectionItem>, String>),
    SelectPerson(u64),
    SelectCollection(u64),
    PersonDetailLoaded(Result<PersonDetailResponse, String>),
    CollectionDetailLoaded(Result<CollectionDetailResponse, String>),

    // Create modal
    OpenCreateModal,
    CloseCreateModal,
    CreatePrimaryChanged(String),
    CreateSecondaryChanged(String),
    SubmitCreate,
    PersonCreated(Result<PersonItem, String>),
    CollectionCreated(Result<CollectionItem, String>),

    // Inline header editing
    BeginInlineEdit,
    CancelInlineEdit,
    EditPrimaryChanged(String),
    EditSecondaryChanged(String),
    SubmitInlineEdit,
    PersonUpdated(Result<PersonItem, String>),
    CollectionUpdated(Result<CollectionItem, String>),

    // Video card interactions inside detail grid
    CardHover(u64, bool),
    CardToggleMenu(u64),
    CardOpenDetail(u64),
    CardPlay(u64),
    CardOpenExternal(u64),
    CardReveal(u64),
    CardAnalyze(u64),
    CardToggleFavorite(u64),
    CardFavoriteResult(Result<(u64, bool), String>),
    CardEditTags(u64),
    CardRequestTrash(u64),
    ConfirmTrash { delete_file: bool },
    CancelTrash,
    TrashCompleted(Result<(u64, bool), String>),

    ImageLoaded(String, Option<image::Handle>),
}

#[derive(Debug, Default)]
pub struct PeopleCollectionsState {
    pub tab: PeopleCollectionsTab,
    pub search_text: String,
    pub people: Vec<PersonItem>,
    pub collections: Vec<CollectionItem>,
    pub selected_person: Option<PersonDetailResponse>,
    pub selected_collection: Option<CollectionDetailResponse>,
    pub is_loading: bool,

    // Create sheet
    pub show_create_modal: bool,
    pub create_primary: String,
    pub create_secondary: String,
    pub is_submitting_create: bool,

    // Inline edit
    pub is_editing_inline: bool,
    pub edit_primary: String,
    pub edit_secondary: String,
    pub is_saving_inline: bool,

    // Video card UI state
    hovered_video_id: Option<u64>,
    menu_video_id: Option<u64>,
    trash_candidate: Option<(u64, String)>,
    is_trashing: bool,

    images: ImageStore,
}

impl PeopleCollectionsState {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn clear_for_profile_switch(&mut self) {
        self.people.clear();
        self.collections.clear();
        self.selected_person = None;
        self.selected_collection = None;
        self.is_editing_inline = false;
        self.show_create_modal = false;
        self.hovered_video_id = None;
        self.menu_video_id = None;
        self.trash_candidate = None;
        self.images.clear();
    }

    pub fn update(
        &mut self,
        api: &ApiClient,
        message: Message,
    ) -> (Task<Message>, Vec<AppIntent>) {
        let mut intents = Vec::new();
        match message {
            Message::Load => {
                return (self.fetch_list_task(api), intents);
            }
            Message::SelectTab(tab) => {
                if self.tab != tab {
                    self.tab = tab;
                    self.is_editing_inline = false;
                    self.menu_video_id = None;
                    return (self.fetch_list_task(api), intents);
                }
            }
            Message::SearchChanged(q) => {
                self.search_text = q;
                return (self.fetch_list_task(api), intents);
            }
            Message::PeopleLoaded(res) => {
                self.is_loading = false;
                match res {
                    Ok(list) => {
                        let paths: Vec<String> =
                            list.iter().map(|p| p.avatar_thumb_path()).collect();
                        let prev_id = self.selected_person.as_ref().map(|d| d.person.id);
                        let target_id = prev_id
                            .filter(|id| list.iter().any(|p| p.id == *id))
                            .or_else(|| list.first().map(|p| p.id));
                        self.people = list;
                        let img_task =
                            self.images.request_paths(api, paths, Message::ImageLoaded);
                        if let Some(id) = target_id {
                            return (
                                Task::batch([img_task, self.fetch_person_detail_task(api, id)]),
                                intents,
                            );
                        } else {
                            self.selected_person = None;
                            return (img_task, intents);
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
            Message::CollectionsLoaded(res) => {
                self.is_loading = false;
                match res {
                    Ok(list) => {
                        let paths: Vec<String> =
                            list.iter().map(|c| c.cover_thumb_path()).collect();
                        let prev_id = self.selected_collection.as_ref().map(|d| d.collection.id);
                        let target_id = prev_id
                            .filter(|id| list.iter().any(|c| c.id == *id))
                            .or_else(|| list.first().map(|c| c.id));
                        self.collections = list;
                        let img_task =
                            self.images.request_paths(api, paths, Message::ImageLoaded);
                        if let Some(id) = target_id {
                            return (
                                Task::batch([img_task, self.fetch_collection_detail_task(api, id)]),
                                intents,
                            );
                        } else {
                            self.selected_collection = None;
                            return (img_task, intents);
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
            Message::SelectPerson(id) => {
                self.is_editing_inline = false;
                self.menu_video_id = None;
                return (self.fetch_person_detail_task(api, id), intents);
            }
            Message::SelectCollection(id) => {
                self.is_editing_inline = false;
                self.menu_video_id = None;
                return (self.fetch_collection_detail_task(api, id), intents);
            }
            Message::PersonDetailLoaded(res) => match res {
                Ok(detail) => {
                    let mut paths = vec![detail.person.avatar_thumb_path()];
                    paths.extend(detail.videos.iter().map(|v| v.landscape_thumb_path()));
                    self.selected_person = Some(detail);
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },
            Message::CollectionDetailLoaded(res) => match res {
                Ok(detail) => {
                    let mut paths = vec![detail.collection.cover_thumb_path()];
                    paths.extend(detail.videos.iter().map(|v| v.landscape_thumb_path()));
                    self.selected_collection = Some(detail);
                    return (
                        self.images.request_paths(api, paths, Message::ImageLoaded),
                        intents,
                    );
                }
                Err(err) => {
                    intents.push(AppIntent::ShowToast {
                        text: err,
                        level: ToastLevel::Error,
                    });
                }
            },

            // Create modal
            Message::OpenCreateModal => {
                self.create_primary.clear();
                self.create_secondary.clear();
                self.is_submitting_create = false;
                self.show_create_modal = true;
            }
            Message::CloseCreateModal => {
                self.show_create_modal = false;
            }
            Message::CreatePrimaryChanged(s) => self.create_primary = s,
            Message::CreateSecondaryChanged(s) => self.create_secondary = s,
            Message::SubmitCreate => {
                let primary = self.create_primary.trim().to_string();
                let secondary = self.create_secondary.trim().to_string();
                if primary.is_empty() || self.is_submitting_create {
                    return (Task::none(), intents);
                }
                self.is_submitting_create = true;
                let client = api.clone();
                match self.tab {
                    PeopleCollectionsTab::People => {
                        return (
                            Task::perform(
                                async move {
                                    client
                                        .create_person(&primary, &secondary)
                                        .await
                                        .map_err(|e| e.to_string())
                                },
                                Message::PersonCreated,
                            ),
                            intents,
                        );
                    }
                    PeopleCollectionsTab::Collections => {
                        return (
                            Task::perform(
                                async move {
                                    client
                                        .create_collection(&primary, &secondary)
                                        .await
                                        .map_err(|e| e.to_string())
                                },
                                Message::CollectionCreated,
                            ),
                            intents,
                        );
                    }
                }
            }
            Message::PersonCreated(res) => {
                self.is_submitting_create = false;
                match res {
                    Ok(created) => {
                        self.show_create_modal = false;
                        intents.push(AppIntent::ShowToast {
                            text: format!("已新建人物「{}」", created.display_name),
                            level: ToastLevel::Success,
                        });
                        return (
                            Task::batch([
                                self.fetch_list_task(api),
                                self.fetch_person_detail_task(api, created.id),
                            ]),
                            intents,
                        );
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }
            Message::CollectionCreated(res) => {
                self.is_submitting_create = false;
                match res {
                    Ok(created) => {
                        self.show_create_modal = false;
                        intents.push(AppIntent::ShowToast {
                            text: format!("已新建合集「{}」", created.name),
                            level: ToastLevel::Success,
                        });
                        return (
                            Task::batch([
                                self.fetch_list_task(api),
                                self.fetch_collection_detail_task(api, created.id),
                            ]),
                            intents,
                        );
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }

            // Inline edit
            Message::BeginInlineEdit => match self.tab {
                PeopleCollectionsTab::People => {
                    if let Some(detail) = &self.selected_person {
                        self.edit_primary = detail.person.display_name.clone();
                        self.edit_secondary = detail.person.original_name.clone();
                        self.is_editing_inline = true;
                    }
                }
                PeopleCollectionsTab::Collections => {
                    if let Some(detail) = &self.selected_collection {
                        self.edit_primary = detail.collection.name.clone();
                        self.edit_secondary = detail.collection.description.clone();
                        self.is_editing_inline = true;
                    }
                }
            },
            Message::CancelInlineEdit => {
                self.is_editing_inline = false;
            }
            Message::EditPrimaryChanged(s) => self.edit_primary = s,
            Message::EditSecondaryChanged(s) => self.edit_secondary = s,
            Message::SubmitInlineEdit => {
                let primary = self.edit_primary.trim().to_string();
                let secondary = self.edit_secondary.trim().to_string();
                if primary.is_empty() || self.is_saving_inline {
                    return (Task::none(), intents);
                }
                self.is_saving_inline = true;
                let client = api.clone();
                match self.tab {
                    PeopleCollectionsTab::People => {
                        if let Some(id) = self.selected_person.as_ref().map(|d| d.person.id) {
                            return (
                                Task::perform(
                                    async move {
                                        client
                                            .update_person(id, &primary, &secondary)
                                            .await
                                            .map_err(|e| e.to_string())
                                    },
                                    Message::PersonUpdated,
                                ),
                                intents,
                            );
                        }
                    }
                    PeopleCollectionsTab::Collections => {
                        if let Some(id) = self.selected_collection.as_ref().map(|d| d.collection.id)
                        {
                            return (
                                Task::perform(
                                    async move {
                                        client
                                            .update_collection(id, &primary, &secondary)
                                            .await
                                            .map_err(|e| e.to_string())
                                    },
                                    Message::CollectionUpdated,
                                ),
                                intents,
                            );
                        }
                    }
                }
                self.is_saving_inline = false;
            }
            Message::PersonUpdated(res) => {
                self.is_saving_inline = false;
                match res {
                    Ok(updated) => {
                        if let Some(detail) = &mut self.selected_person {
                            if detail.person.id == updated.id {
                                detail.person = updated;
                            }
                        }
                        self.is_editing_inline = false;
                        intents.push(AppIntent::ShowToast {
                            text: "人物资料已更新".to_string(),
                            level: ToastLevel::Success,
                        });
                        return (self.fetch_list_task(api), intents);
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }
            Message::CollectionUpdated(res) => {
                self.is_saving_inline = false;
                match res {
                    Ok(updated) => {
                        if let Some(detail) = &mut self.selected_collection {
                            if detail.collection.id == updated.id {
                                detail.collection = updated;
                            }
                        }
                        self.is_editing_inline = false;
                        intents.push(AppIntent::ShowToast {
                            text: "合集资料已更新".to_string(),
                            level: ToastLevel::Success,
                        });
                        return (self.fetch_list_task(api), intents);
                    }
                    Err(err) => {
                        intents.push(AppIntent::ShowToast {
                            text: err,
                            level: ToastLevel::Error,
                        });
                    }
                }
            }

            // Video card interactions
            Message::CardHover(id, entered) => {
                if entered {
                    self.hovered_video_id = Some(id);
                } else if self.hovered_video_id == Some(id) {
                    self.hovered_video_id = None;
                }
            }
            Message::CardToggleMenu(id) => {
                self.menu_video_id = if self.menu_video_id == Some(id) {
                    None
                } else {
                    Some(id)
                };
            }
            Message::CardOpenDetail(id) => {
                self.menu_video_id = None;
                intents.push(AppIntent::OpenVideoDetail(id));
            }
            Message::CardPlay(id) => {
                self.menu_video_id = None;
                if let Some(v) = self.find_video(id) {
                    let start = if v.is_resumable() {
                        v.watch_position
                    } else {
                        0.0
                    };
                    intents.push(AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: v.id,
                        title: v.effective_title(),
                        start_seconds: start,
                        duration: v.duration,
                        source_version: String::new(),
                        force_embedded: false,
                    }));
                }
            }
            Message::CardOpenExternal(id) => {
                self.menu_video_id = None;
                let start = self
                    .find_video(id)
                    .filter(|v| v.is_resumable())
                    .map(|v| v.watch_position);
                intents.push(AppIntent::OpenExternalPlayer {
                    video_id: id,
                    start_seconds: start,
                });
            }
            Message::CardReveal(id) => {
                self.menu_video_id = None;
                intents.push(AppIntent::RevealInExplorer(id));
            }
            Message::CardAnalyze(id) => {
                self.menu_video_id = None;
                intents.push(AppIntent::StartContentAnalysis {
                    video_id: id,
                    quality_tier: None,
                });
            }
            Message::CardToggleFavorite(id) => {
                self.menu_video_id = None;
                if let Some(video) = self.find_video(id) {
                    let target = !video.favorite;
                    let client = api.clone();
                    return (
                        Task::perform(
                            async move {
                                let patch = PatchVideoRequest {
                                    favorite: Some(target),
                                    ..Default::default()
                                };
                                client
                                    .patch_video(id, &patch)
                                    .await
                                    .map(|_| (id, target))
                                    .map_err(|e| e.to_string())
                            },
                            Message::CardFavoriteResult,
                        ),
                        intents,
                    );
                }
            }
            Message::CardFavoriteResult(res) => match res {
                Ok((id, fav)) => {
                    self.set_video_favorite(id, fav);
                    intents.push(AppIntent::ShowToast {
                        text: if fav {
                            "已加入收藏".to_string()
                        } else {
                            "已取消收藏".to_string()
                        },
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
            Message::CardEditTags(id) => {
                self.menu_video_id = None;
                intents.push(AppIntent::OpenTagEditor { video_id: id });
            }
            Message::CardRequestTrash(id) => {
                self.menu_video_id = None;
                if let Some(v) = self.find_video(id) {
                    self.trash_candidate = Some((v.id, v.effective_title()));
                }
            }
            Message::CancelTrash => {
                self.trash_candidate = None;
            }
            Message::ConfirmTrash { delete_file } => {
                if let Some((id, _)) = self.trash_candidate.clone() {
                    self.is_trashing = true;
                    let client = api.clone();
                    return (
                        Task::perform(
                            async move {
                                client
                                    .trash_video(id, delete_file, "")
                                    .await
                                    .map(|_| (id, delete_file))
                                    .map_err(|e| e.to_string())
                            },
                            Message::TrashCompleted,
                        ),
                        intents,
                    );
                }
            }
            Message::TrashCompleted(res) => {
                self.is_trashing = false;
                self.trash_candidate = None;
                match res {
                    Ok((id, delete_file)) => {
                        if let Some(d) = &mut self.selected_person {
                            d.videos.retain(|v| v.id != id);
                        }
                        if let Some(d) = &mut self.selected_collection {
                            d.videos.retain(|v| v.id != id);
                        }
                        intents.push(AppIntent::ShowToast {
                            text: if delete_file {
                                "已移入废纸篓".to_string()
                            } else {
                                "已从片库移除记录".to_string()
                            },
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
                }
            }
            Message::ImageLoaded(path, handle) => {
                self.images.on_loaded(path, handle);
            }
        }
        (Task::none(), intents)
    }

    pub fn view(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, Message> {
        let mut mode_pills = row![].spacing(8).align_y(Alignment::Center);
        for t in PeopleCollectionsTab::ALL {
            let active = self.tab == t;
            mode_pills = mode_pills.push(
                button(
                    text(t.label())
                        .size(12.5)
                        .font(if active { font_semibold() } else { font_medium() }),
                )
                .padding([6, 14])
                .style(pill_button(palette, active))
                .on_press(Message::SelectTab(t)),
            );
        }

        let search_box = container(
            row![
                icon(Icon::Search, 12.0, palette.ink_muted),
                text_input(
                    if self.tab == PeopleCollectionsTab::People {
                        "筛选人物…"
                    } else {
                        "筛选合集…"
                    },
                    &self.search_text,
                )
                .on_input(Message::SearchChanged)
                .padding([5, 6])
                .size(12.5)
                .width(Length::Fill)
                .style(capsule_text_input_style(palette)),
            ]
            .spacing(4)
            .align_y(Alignment::Center),
        )
        .width(Length::Fixed(200.0));

        let create_btn = button(
            row![
                icon(Icon::Plus, 12.0, palette.primary_button_ink),
                text(if self.tab == PeopleCollectionsTab::People {
                    "新建人物"
                } else {
                    "新建合集"
                })
                .size(12.0)
                .font(font_semibold()),
            ]
            .spacing(6)
            .align_y(Alignment::Center),
        )
        .padding([6, 13])
        .style(pill_button(palette, true))
        .on_press(Message::OpenCreateModal);

        let top_bar = container(
            row![mode_pills, space::horizontal(), search_box, create_btn]
                .spacing(12)
                .align_y(Alignment::Center),
        )
        .padding([12, 32])
        .width(Length::Fill);

        let split = row![
            self.view_left_list(palette),
            rule::vertical(1).style(hairline_rule(palette)),
            self.view_right_detail(palette, is_local),
        ]
        .width(Length::Fill)
        .height(Length::Fill);

        let base: Element<'_, Message> = column![
            top_bar,
            rule::horizontal(1).style(hairline_rule(palette)),
            split,
        ]
        .width(Length::Fill)
        .height(Length::Fill)
        .into();

        if self.show_create_modal {
            return modal_overlay(
                base,
                self.view_create_modal(palette),
                Message::CloseCreateModal,
            );
        }

        if let Some((_, title)) = &self.trash_candidate {
            let props = TrashDialogProps::new(title.clone()).busy(self.is_trashing);
            return modal_overlay(
                base,
                trash_confirm_dialog(
                    palette,
                    &props,
                    Message::ConfirmTrash { delete_file: false },
                    Message::ConfirmTrash { delete_file: true },
                    Message::CancelTrash,
                ),
                Message::CancelTrash,
            );
        }

        base
    }

    fn view_left_list(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let mut items = column![].spacing(6).padding(12).width(Length::Fill);

        match self.tab {
            PeopleCollectionsTab::People => {
                if self.people.is_empty() && !self.is_loading {
                    items = items.push(
                        container(text("暂无人物").size(13.0).color(palette.ink_muted))
                            .padding([40, 0])
                            .center_x(Length::Fill),
                    );
                } else {
                    let selected_id = self.selected_person.as_ref().map(|d| d.person.id);
                    for person in &self.people {
                        let is_selected = selected_id == Some(person.id);
                        let avatar = remote_image_box(
                            palette,
                            RemoteImageProps::new(self.images.get(&person.avatar_thumb_path()))
                                .width(Length::Fixed(38.0))
                                .height(Length::Fixed(38.0))
                                .border_radius(RADIUS_PILL)
                                .content_fit(ContentFit::Cover)
                                .placeholder_icon(Icon::User, 15.0),
                        );

                        let sub_text = if !person.original_name.is_empty() {
                            format!("{} · {} 视频", person.original_name, person.video_count)
                        } else {
                            format!("{} 视频", person.video_count)
                        };

                        let row_btn = button(
                            row![
                                avatar,
                                column![
                                    text(&person.display_name)
                                        .size(13.5)
                                        .font(font_semibold())
                                        .color(palette.ink_primary)
                                        .wrapping(text::Wrapping::None),
                                    text(sub_text)
                                        .size(11.0)
                                        .color(palette.ink_secondary)
                                        .wrapping(text::Wrapping::None),
                                ]
                                .spacing(2)
                                .width(Length::Fill),
                            ]
                            .spacing(10)
                            .align_y(Alignment::Center),
                        )
                        .width(Length::Fill)
                        .padding([8, 10])
                        .style(subtle_button(palette, is_selected))
                        .on_press(Message::SelectPerson(person.id));

                        items = items.push(row_btn);
                    }
                }
            }
            PeopleCollectionsTab::Collections => {
                if self.collections.is_empty() && !self.is_loading {
                    items = items.push(
                        container(text("暂无合集").size(13.0).color(palette.ink_muted))
                            .padding([40, 0])
                            .center_x(Length::Fill),
                    );
                } else {
                    let selected_id = self.selected_collection.as_ref().map(|d| d.collection.id);
                    for col in &self.collections {
                        let is_selected = selected_id == Some(col.id);
                        let cover = remote_image_box(
                            palette,
                            RemoteImageProps::new(self.images.get(&col.cover_thumb_path()))
                                .width(Length::Fixed(48.0))
                                .height(Length::Fixed(34.0))
                                .border_radius(6.0)
                                .content_fit(ContentFit::Cover)
                                .placeholder_icon(Icon::Layers, 14.0),
                        );

                        let row_btn = button(
                            row![
                                cover,
                                column![
                                    text(&col.name)
                                        .size(13.5)
                                        .font(font_semibold())
                                        .color(palette.ink_primary)
                                        .wrapping(text::Wrapping::None),
                                    text(format!("{} 部影片", col.video_count))
                                        .size(11.0)
                                        .color(palette.ink_secondary),
                                ]
                                .spacing(2)
                                .width(Length::Fill),
                            ]
                            .spacing(10)
                            .align_y(Alignment::Center),
                        )
                        .width(Length::Fill)
                        .padding([8, 10])
                        .style(subtle_button(palette, is_selected))
                        .on_press(Message::SelectCollection(col.id));

                        items = items.push(row_btn);
                    }
                }
            }
        }

        container(
            scrollable(items)
                .height(Length::Fill)
                .style(scrollable_style(palette)),
        )
        .width(Length::Fixed(280.0))
        .height(Length::Fill)
        .style(sidebar_container(palette))
        .into()
    }

    fn view_right_detail(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, Message> {
        match self.tab {
            PeopleCollectionsTab::People => {
                let Some(detail) = &self.selected_person else {
                    return empty_state(palette, EmptyStateProps::new(Icon::User, "选择一位人物"));
                };
                let header = self.view_person_header(palette, &detail.person);
                let body = self.view_video_grid(
                    palette,
                    "相关影片",
                    "暂无关联视频",
                    &detail.videos,
                    is_local,
                );
                scrollable(column![header, body].spacing(22).padding(24).width(Length::Fill))
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .style(scrollable_style(palette))
                    .into()
            }
            PeopleCollectionsTab::Collections => {
                let Some(detail) = &self.selected_collection else {
                    return empty_state(palette, EmptyStateProps::new(Icon::Layers, "选择一个合集"));
                };
                let header = self.view_collection_header(palette, &detail.collection);
                let body = self.view_video_grid(
                    palette,
                    "合集影片",
                    "暂无影片",
                    &detail.videos,
                    is_local,
                );
                scrollable(column![header, body].spacing(22).padding(24).width(Length::Fill))
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .style(scrollable_style(palette))
                    .into()
            }
        }
    }

    fn view_person_header<'a>(
        &'a self,
        palette: CinemaPalette,
        person: &'a PersonItem,
    ) -> Element<'a, Message> {
        let avatar = remote_image_box(
            palette,
            RemoteImageProps::new(self.images.get(&person.avatar_thumb_path()))
                .width(Length::Fixed(78.0))
                .height(Length::Fixed(78.0))
                .border_radius(RADIUS_PILL)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::User, 28.0),
        );

        let info_col: Element<'a, Message> = if self.is_editing_inline {
            column![
                text_input("显示名称", &self.edit_primary)
                    .on_input(Message::EditPrimaryChanged)
                    .on_submit(Message::SubmitInlineEdit)
                    .padding([7, 10])
                    .size(13.0)
                    .width(Length::Fixed(320.0))
                    .style(text_input_style(palette)),
                text_input("原名 / 别名（可选）", &self.edit_secondary)
                    .on_input(Message::EditSecondaryChanged)
                    .on_submit(Message::SubmitInlineEdit)
                    .padding([7, 10])
                    .size(13.0)
                    .width(Length::Fixed(320.0))
                    .style(text_input_style(palette)),
                row![
                    button(text(if self.is_saving_inline { "保存中…" } else { "保存" }).size(12.5).font(font_semibold()))
                        .padding([6, 14])
                        .style(coral_cta_button(palette))
                        .on_press(Message::SubmitInlineEdit),
                    button(text("取消").size(12.5))
                        .padding([6, 12])
                        .style(pill_button(palette, false))
                        .on_press(Message::CancelInlineEdit),
                ]
                .spacing(8),
            ]
            .spacing(8)
            .into()
        } else {
            let mut col = column![row![
                text(&person.display_name)
                    .size(DETAIL_TITLE_SIZE - 4.0)
                    .font(font_bold())
                    .color(palette.ink_primary),
                edit_pill_button(palette),
            ]
            .spacing(10)
            .align_y(Alignment::Center)]
            .spacing(6);

            if !person.original_name.is_empty() {
                col = col.push(
                    text(&person.original_name)
                        .size(13.0)
                        .color(palette.ink_secondary),
                );
            }
            col = col.push(
                text(format!(
                    "{} 部影片 · {} 张照片",
                    person.video_count, person.image_count
                ))
                .size(CAPTION_SIZE)
                .color(palette.ink_muted),
            );
            col.into()
        };

        container(
            row![avatar, info_col, space::horizontal()]
                .spacing(18)
                .align_y(Alignment::Start),
        )
        .padding(20)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false))
        .into()
    }

    fn view_collection_header<'a>(
        &'a self,
        palette: CinemaPalette,
        col: &'a CollectionItem,
    ) -> Element<'a, Message> {
        let cover = remote_image_box(
            palette,
            RemoteImageProps::new(self.images.get(&col.cover_thumb_path()))
                .width(Length::Fixed(120.0))
                .height(Length::Fixed(78.0))
                .border_radius(10.0)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::Layers, 26.0),
        );

        let info_col: Element<'a, Message> = if self.is_editing_inline {
            column![
                text_input("合集名称", &self.edit_primary)
                    .on_input(Message::EditPrimaryChanged)
                    .on_submit(Message::SubmitInlineEdit)
                    .padding([7, 10])
                    .size(13.0)
                    .width(Length::Fixed(360.0))
                    .style(text_input_style(palette)),
                text_input("合集描述（可选）", &self.edit_secondary)
                    .on_input(Message::EditSecondaryChanged)
                    .on_submit(Message::SubmitInlineEdit)
                    .padding([7, 10])
                    .size(13.0)
                    .width(Length::Fixed(440.0))
                    .style(text_input_style(palette)),
                row![
                    button(text(if self.is_saving_inline { "保存中…" } else { "保存" }).size(12.5).font(font_semibold()))
                        .padding([6, 14])
                        .style(coral_cta_button(palette))
                        .on_press(Message::SubmitInlineEdit),
                    button(text("取消").size(12.5))
                        .padding([6, 12])
                        .style(pill_button(palette, false))
                        .on_press(Message::CancelInlineEdit),
                ]
                .spacing(8),
            ]
            .spacing(8)
            .into()
        } else {
            let mut info = column![row![
                text(&col.name)
                    .size(DETAIL_TITLE_SIZE - 4.0)
                    .font(font_bold())
                    .color(palette.ink_primary),
                edit_pill_button(palette),
            ]
            .spacing(10)
            .align_y(Alignment::Center)]
            .spacing(6);

            if !col.description.is_empty() {
                info = info.push(
                    text(&col.description)
                        .size(13.0)
                        .color(palette.ink_secondary),
                );
            }
            info = info.push(
                text(format!("{} 部影片", col.video_count))
                    .size(CAPTION_SIZE)
                    .color(palette.ink_muted),
            );
            info.into()
        };

        container(
            row![cover, info_col, space::horizontal()]
                .spacing(18)
                .align_y(Alignment::Start),
        )
        .padding(20)
        .width(Length::Fill)
        .style(card_container(palette, RADIUS_MD, false))
        .into()
    }

    fn view_video_grid<'a>(
        &'a self,
        palette: CinemaPalette,
        heading: &'a str,
        empty_title: &'a str,
        videos: &'a [VideoCard],
        is_local: bool,
    ) -> Element<'a, Message> {
        if videos.is_empty() {
            return empty_state(palette, EmptyStateProps::new(Icon::Film, empty_title));
        }

        let cards: Vec<Element<'a, Message>> = videos
            .iter()
            .map(|v| {
                let props = video_card_to_props(
                    v,
                    self.images.get(&v.landscape_thumb_path()),
                    244.0,
                    is_local,
                    self.hovered_video_id == Some(v.id),
                    self.menu_video_id == Some(v.id),
                );
                let callbacks = VideoCardCallbacks {
                    on_open_detail: Some(Message::CardOpenDetail(v.id)),
                    on_play: Some(Message::CardPlay(v.id)),
                    on_toggle_favorite: Some(Message::CardToggleFavorite(v.id)),
                    on_open_external: Some(Message::CardOpenExternal(v.id)),
                    on_reveal: is_local.then_some(Message::CardReveal(v.id)),
                    on_analyze: Some(Message::CardAnalyze(v.id)),
                    on_edit_tags: Some(Message::CardEditTags(v.id)),
                    on_trash: Some(Message::CardRequestTrash(v.id)),
                    on_hover_enter: Some(Message::CardHover(v.id, true)),
                    on_hover_exit: Some(Message::CardHover(v.id, false)),
                    on_toggle_menu: Some(Message::CardToggleMenu(v.id)),
                };
                video_poster_card(palette, &props, callbacks)
            })
            .collect();

        column![
            section_header(
                palette,
                heading,
                Some(format!("{} 部", videos.len())),
                None,
            ),
            row(cards).spacing(16).wrap().vertical_spacing(18),
        ]
        .spacing(16)
        .width(Length::Fill)
        .into()
    }

    fn view_create_modal(&self, palette: CinemaPalette) -> Element<'_, Message> {
        let is_people = self.tab == PeopleCollectionsTab::People;
        let can_submit = !self.create_primary.trim().is_empty() && !self.is_submitting_create;

        let mut primary_input = text_input(
            if is_people { "人物显示名称" } else { "合集名称" },
            &self.create_primary,
        )
        .on_input(Message::CreatePrimaryChanged)
        .padding([8, 12])
        .size(13.0)
        .style(text_input_style(palette));
        if can_submit {
            primary_input = primary_input.on_submit(Message::SubmitCreate);
        }

        let secondary_input = text_input(
            if is_people {
                "原名 / 别名（可选）"
            } else {
                "合集简介（可选）"
            },
            &self.create_secondary,
        )
        .on_input(Message::CreateSecondaryChanged)
        .padding([8, 12])
        .size(13.0)
        .style(text_input_style(palette));

        let mut submit_btn = button(
            text(if self.is_submitting_create {
                "创建中…"
            } else {
                "创建"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .padding([7, 16])
        .style(coral_cta_button(palette));
        if can_submit {
            submit_btn = submit_btn.on_press(Message::SubmitCreate);
        }

        container(
            column![
                text(if is_people { "新建人物" } else { "新建合集" })
                    .size(SHEET_TITLE_SIZE)
                    .font(font_bold())
                    .color(palette.ink_primary),
                primary_input,
                secondary_input,
                row![
                    space::horizontal(),
                    button(text("取消").size(13.0))
                        .padding([7, 14])
                        .style(pill_button(palette, false))
                        .on_press(Message::CloseCreateModal),
                    submit_btn,
                ]
                .spacing(10),
            ]
            .spacing(14),
        )
        .width(Length::Fixed(400.0))
        .padding(22)
        .style(modal_container(palette))
        .into()
    }

    fn fetch_list_task(&mut self, api: &ApiClient) -> Task<Message> {
        self.is_loading = true;
        let q = self.search_text.trim().to_string();
        let client = api.clone();
        match self.tab {
            PeopleCollectionsTab::People => Task::perform(
                async move {
                    client
                        .fetch_people(&q, "count", 200)
                        .await
                        .map_err(|e| e.to_string())
                },
                Message::PeopleLoaded,
            ),
            PeopleCollectionsTab::Collections => Task::perform(
                async move {
                    client
                        .fetch_collections(&q, 200)
                        .await
                        .map_err(|e| e.to_string())
                },
                Message::CollectionsLoaded,
            ),
        }
    }

    fn fetch_person_detail_task(&self, api: &ApiClient, id: u64) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_person_detail(id)
                    .await
                    .map_err(|e| e.to_string())
            },
            Message::PersonDetailLoaded,
        )
    }

    fn fetch_collection_detail_task(&self, api: &ApiClient, id: u64) -> Task<Message> {
        let client = api.clone();
        Task::perform(
            async move {
                client
                    .fetch_collection_detail(id)
                    .await
                    .map_err(|e| e.to_string())
            },
            Message::CollectionDetailLoaded,
        )
    }

    fn find_video(&self, id: u64) -> Option<&VideoCard> {
        match self.tab {
            PeopleCollectionsTab::People => self
                .selected_person
                .as_ref()
                .and_then(|d| d.videos.iter().find(|v| v.id == id)),
            PeopleCollectionsTab::Collections => self
                .selected_collection
                .as_ref()
                .and_then(|d| d.videos.iter().find(|v| v.id == id)),
        }
    }

    fn set_video_favorite(&mut self, id: u64, fav: bool) {
        if let Some(d) = &mut self.selected_person {
            if let Some(v) = d.videos.iter_mut().find(|v| v.id == id) {
                v.favorite = fav;
            }
        }
        if let Some(d) = &mut self.selected_collection {
            if let Some(v) = d.videos.iter_mut().find(|v| v.id == id) {
                v.favorite = fav;
            }
        }
    }
}

fn edit_pill_button<'a>(palette: CinemaPalette) -> Element<'a, Message> {
    button(
        row![
            icon(Icon::Edit, 11.5, palette.coral_bright),
            text("编辑")
                .size(12.0)
                .font(font_semibold())
                .color(palette.coral_bright),
        ]
        .spacing(5)
        .align_y(Alignment::Center),
    )
    .padding([4, 10])
    .style(move |_, status| {
        let alpha = match status {
            button::Status::Hovered => 0.24,
            _ => 0.14,
        };
        button::Style {
            background: Some(Background::Color(with_alpha(palette.coral, alpha))),
            text_color: palette.coral_bright,
            border: iced::border::Border {
                radius: RADIUS_PILL.into(),
                ..Default::default()
            },
            ..Default::default()
        }
    })
    .on_press(Message::BeginInlineEdit)
    .into()
}
