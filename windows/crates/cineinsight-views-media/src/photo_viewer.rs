use cineinsight_core::models::{ImageCard, PatchImageRequest};
use cineinsight_core::{ApiClient, ApiError};
use cineinsight_ui::components::{
    modal_overlay, remote_image_box, trash_confirm_dialog, RemoteImageProps, TrashDialogProps,
};
use cineinsight_ui::icons::{icon, Icon};
use cineinsight_ui::intent::{AppIntent, ToastLevel};
use cineinsight_ui::theme::{
    font_medium, font_semibold, ghost_icon_button, pill_button, with_alpha, CinemaPalette,
    CAPTION_SIZE, RADIUS_PILL,
};
use iced::border::Border;
use iced::keyboard::{self, key::Named, Key};
use iced::widget::{button, column, container, image, row, space, stack, text};
use iced::{Alignment, Background, Color, ContentFit, Element, Length, Task};

use crate::image_store::{error_to_intents, ImageStore};

#[derive(Debug, Clone)]
pub enum PhotoViewerMessage {
    Step(isize),
    ToggleFavorite,
    FavoriteFinished(Result<(u64, bool), ApiError>),
    Rotate90,
    RotateFinished(Result<u64, ApiError>),
    OpenTrashConfirm,
    DismissTrashConfirm,
    ConfirmTrash { delete_file: bool },
    TrashFinished(Result<(u64, bool), ApiError>),
    Close,
    ImageLoaded(String, Option<image::Handle>),
}

/// Result of updating [`PhotoViewerState`], telling the hosting view whether the lightbox closed
/// or mutated photo metadata/rotation/trash so the grid can sync immediately.
pub struct PhotoViewerUpdate {
    pub task: Task<PhotoViewerMessage>,
    pub intents: Vec<AppIntent>,
    pub closed: bool,
    pub mutated: bool,
}

/// Full-stage black-canvas photo lightbox matching `PhotoViewerSheet.swift`.
pub struct PhotoViewerState {
    pub images: Vec<ImageCard>,
    pub current_index: usize,
    pub reload_nonce: u64,
    pub show_trash_confirm: bool,
    pub is_busy: bool,
    image_store: ImageStore,
}

impl PhotoViewerState {
    pub fn open(
        images: Vec<ImageCard>,
        initial_index: usize,
        api: &ApiClient,
    ) -> (Self, Task<PhotoViewerMessage>) {
        let clamped = if images.is_empty() {
            0
        } else {
            initial_index.min(images.len() - 1)
        };
        let mut state = Self {
            images,
            current_index: clamped,
            reload_nonce: 0,
            show_trash_confirm: false,
            is_busy: false,
            image_store: ImageStore::new(),
        };
        let task = state.request_current_and_adjacent(api);
        (state, task)
    }

    pub fn current_photo(&self) -> Option<&ImageCard> {
        self.images.get(self.current_index)
    }

    pub fn current_media_path(&self) -> Option<String> {
        let photo = self.current_photo()?;
        if self.reload_nonce > 0 {
            Some(format!("{}?r={}", photo.media_path(), self.reload_nonce))
        } else {
            Some(photo.media_path())
        }
    }

    /// Keyboard shortcut handler matching `PhotoViewerSheet` (`Left`, `Right`, `Esc`).
    pub fn handle_key(&self, key: &Key) -> Option<PhotoViewerMessage> {
        match key {
            Key::Named(Named::Escape) => {
                if self.show_trash_confirm {
                    Some(PhotoViewerMessage::DismissTrashConfirm)
                } else {
                    Some(PhotoViewerMessage::Close)
                }
            }
            Key::Named(Named::ArrowLeft) if !self.show_trash_confirm => {
                Some(PhotoViewerMessage::Step(-1))
            }
            Key::Named(Named::ArrowRight) if !self.show_trash_confirm => {
                Some(PhotoViewerMessage::Step(1))
            }
            _ => None,
        }
    }

    pub fn handle_keyboard_event(&self, event: &keyboard::Event) -> Option<PhotoViewerMessage> {
        if let keyboard::Event::KeyPressed { key, .. } = event {
            self.handle_key(key)
        } else {
            None
        }
    }

    fn request_current_and_adjacent(&mut self, api: &ApiClient) -> Task<PhotoViewerMessage> {
        let mut paths = Vec::new();
        if let Some(p) = self.current_media_path() {
            paths.push(p);
        }
        if self.current_index > 0 {
            if let Some(prev) = self.images.get(self.current_index - 1) {
                paths.push(prev.media_path());
            }
        }
        if let Some(next) = self.images.get(self.current_index + 1) {
            paths.push(next.media_path());
        }
        self.image_store
            .request_many(api, paths, PhotoViewerMessage::ImageLoaded)
    }

    pub fn update(&mut self, msg: PhotoViewerMessage, api: &ApiClient) -> PhotoViewerUpdate {
        match msg {
            PhotoViewerMessage::Step(delta) => {
                if self.images.is_empty() {
                    return PhotoViewerUpdate {
                        task: Task::none(),
                        intents: Vec::new(),
                        closed: false,
                        mutated: false,
                    };
                }
                let next = (self.current_index as isize + delta)
                    .clamp(0, (self.images.len() - 1) as isize) as usize;
                if next != self.current_index {
                    self.current_index = next;
                    let task = self.request_current_and_adjacent(api);
                    return PhotoViewerUpdate {
                        task,
                        intents: Vec::new(),
                        closed: false,
                        mutated: false,
                    };
                }
                PhotoViewerUpdate {
                    task: Task::none(),
                    intents: Vec::new(),
                    closed: false,
                    mutated: false,
                }
            }
            PhotoViewerMessage::ToggleFavorite => {
                let Some(photo) = self.images.get_mut(self.current_index) else {
                    return PhotoViewerUpdate {
                        task: Task::none(),
                        intents: Vec::new(),
                        closed: false,
                        mutated: false,
                    };
                };
                let id = photo.id;
                let next = !photo.favorite;
                photo.favorite = next;
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        let patch = PatchImageRequest {
                            favorite: Some(next),
                            ..Default::default()
                        };
                        api.patch_image(id, &patch).await.map(|()| (id, next))
                    },
                    PhotoViewerMessage::FavoriteFinished,
                );
                PhotoViewerUpdate {
                    task,
                    intents: Vec::new(),
                    closed: false,
                    mutated: true,
                }
            }
            PhotoViewerMessage::FavoriteFinished(res) => match res {
                Ok(_) => PhotoViewerUpdate {
                    task: Task::none(),
                    intents: Vec::new(),
                    closed: false,
                    mutated: true,
                },
                Err(err) => {
                    if let Some(photo) = self.images.get_mut(self.current_index) {
                        photo.favorite = !photo.favorite;
                    }
                    PhotoViewerUpdate {
                        task: Task::none(),
                        intents: error_to_intents(&err),
                        closed: false,
                        mutated: false,
                    }
                }
            },
            PhotoViewerMessage::Rotate90 => {
                let Some(id) = self.current_photo().map(|p| p.id) else {
                    return PhotoViewerUpdate {
                        task: Task::none(),
                        intents: Vec::new(),
                        closed: false,
                        mutated: false,
                    };
                };
                if self.is_busy {
                    return PhotoViewerUpdate {
                        task: Task::none(),
                        intents: Vec::new(),
                        closed: false,
                        mutated: false,
                    };
                }
                self.is_busy = true;
                let api = api.clone();
                let task = Task::perform(
                    async move { api.rotate_image(id, 90).await.map(|_| id) },
                    PhotoViewerMessage::RotateFinished,
                );
                PhotoViewerUpdate {
                    task,
                    intents: Vec::new(),
                    closed: false,
                    mutated: false,
                }
            }
            PhotoViewerMessage::RotateFinished(res) => {
                self.is_busy = false;
                match res {
                    Ok(id) => {
                        self.reload_nonce += 1;
                        self.image_store.evict_matching(&format!("/image/{id}"));
                        api.image_cache().evict_matching(&format!("/image/{id}"));
                        let task = self.request_current_and_adjacent(api);
                        PhotoViewerUpdate {
                            task,
                            intents: vec![
                                AppIntent::InvalidateImageCache(Some(format!("/image/{id}"))),
                                AppIntent::ShowToast {
                                    text: "已无损旋转 90°".to_string(),
                                    level: ToastLevel::Success,
                                },
                            ],
                            closed: false,
                            mutated: true,
                        }
                    }
                    Err(err) => PhotoViewerUpdate {
                        task: Task::none(),
                        intents: error_to_intents(&err),
                        closed: false,
                        mutated: false,
                    },
                }
            }
            PhotoViewerMessage::OpenTrashConfirm => {
                self.show_trash_confirm = true;
                PhotoViewerUpdate {
                    task: Task::none(),
                    intents: Vec::new(),
                    closed: false,
                    mutated: false,
                }
            }
            PhotoViewerMessage::DismissTrashConfirm => {
                self.show_trash_confirm = false;
                PhotoViewerUpdate {
                    task: Task::none(),
                    intents: Vec::new(),
                    closed: false,
                    mutated: false,
                }
            }
            PhotoViewerMessage::ConfirmTrash { delete_file } => {
                let Some(id) = self.current_photo().map(|p| p.id) else {
                    return PhotoViewerUpdate {
                        task: Task::none(),
                        intents: Vec::new(),
                        closed: false,
                        mutated: false,
                    };
                };
                self.is_busy = true;
                self.show_trash_confirm = false;
                let api = api.clone();
                let task = Task::perform(
                    async move {
                        api.trash_image(id, delete_file)
                            .await
                            .map(|()| (id, delete_file))
                    },
                    PhotoViewerMessage::TrashFinished,
                );
                PhotoViewerUpdate {
                    task,
                    intents: Vec::new(),
                    closed: false,
                    mutated: false,
                }
            }
            PhotoViewerMessage::TrashFinished(res) => {
                self.is_busy = false;
                match res {
                    Ok((id, delete_file)) => {
                        self.images.retain(|img| img.id != id);
                        PhotoViewerUpdate {
                            task: Task::none(),
                            intents: vec![AppIntent::ShowToast {
                                text: if delete_file {
                                    "照片已移入废纸篓".to_string()
                                } else {
                                    "已移除照片记录".to_string()
                                },
                                level: ToastLevel::Success,
                            }],
                            closed: true,
                            mutated: true,
                        }
                    }
                    Err(err) => PhotoViewerUpdate {
                        task: Task::none(),
                        intents: error_to_intents(&err),
                        closed: false,
                        mutated: false,
                    },
                }
            }
            PhotoViewerMessage::Close => PhotoViewerUpdate {
                task: Task::none(),
                intents: Vec::new(),
                closed: true,
                mutated: false,
            },
            PhotoViewerMessage::ImageLoaded(path, handle) => {
                self.image_store.on_loaded(path, handle);
                PhotoViewerUpdate {
                    task: Task::none(),
                    intents: Vec::new(),
                    closed: false,
                    mutated: false,
                }
            }
        }
    }

    pub fn view(&self, palette: CinemaPalette) -> Element<'_, PhotoViewerMessage> {
        let Some(photo) = self.current_photo() else {
            return container(text("无可预览图片").color(Color::WHITE))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::BLACK)),
                    ..Default::default()
                })
                .into();
        };

        let meta_line = format!(
            "{} / {} · {}×{} · {}",
            self.current_index + 1,
            self.images.len(),
            photo.width,
            photo.height,
            photo.formatted_size()
        );

        let fav_glyph = if photo.favorite {
            Icon::HeartFilled
        } else {
            Icon::Heart
        };
        let fav_tint = if photo.favorite {
            palette.crimson
        } else {
            Color::WHITE
        };

        let top_bar = container(
            row![
                column![
                    text(&photo.name)
                        .size(14.0)
                        .font(font_semibold())
                        .color(Color::WHITE)
                        .wrapping(text::Wrapping::None),
                    text(meta_line)
                        .size(CAPTION_SIZE)
                        .color(palette.ink_secondary),
                ]
                .spacing(2)
                .width(Length::Fill),
                row![
                    button(icon(fav_glyph, 16.0, fav_tint))
                        .padding(7)
                        .style(ghost_icon_button(palette, true))
                        .on_press(PhotoViewerMessage::ToggleFavorite),
                    button(icon(Icon::RotateCw, 16.0, Color::WHITE))
                        .padding(7)
                        .style(ghost_icon_button(palette, true))
                        .on_press(PhotoViewerMessage::Rotate90),
                    button(icon(Icon::Trash, 16.0, palette.crimson))
                        .padding(7)
                        .style(ghost_icon_button(palette, true))
                        .on_press(PhotoViewerMessage::OpenTrashConfirm),
                    button(text("关闭").size(12.5).font(font_medium()))
                        .padding([6, 14])
                        .style(pill_button(palette, false))
                        .on_press(PhotoViewerMessage::Close),
                ]
                .spacing(8)
                .align_y(Alignment::Center),
            ]
            .spacing(12)
            .align_y(Alignment::Center),
        )
        .width(Length::Fill)
        .padding([12, 18])
        .style(move |_| container::Style {
            background: Some(Background::Color(with_alpha(palette.surface, 0.94))),
            ..Default::default()
        });

        let media_path = self.current_media_path().unwrap_or_default();
        let image_handle = self
            .image_store
            .get(&media_path)
            .or_else(|| self.image_store.get(&photo.media_path()));

        let stage_img = container(remote_image_box(
            palette,
            RemoteImageProps::new(image_handle)
                .width(Length::Fill)
                .height(Length::Fill)
                .border_radius(0.0)
                .content_fit(ContentFit::Contain)
                .placeholder_icon(Icon::Photo, 36.0)
                .placeholder_label("正在加载原图…"),
        ))
        .width(Length::Fill)
        .height(Length::Fill)
        .padding(16);

        let can_prev = self.current_index > 0;
        let can_next = self.current_index + 1 < self.images.len();

        let prev_btn = nav_circle_button(
            Icon::ChevronLeft,
            can_prev.then_some(PhotoViewerMessage::Step(-1)),
        );
        let next_btn = nav_circle_button(
            Icon::ChevronRight,
            can_next.then_some(PhotoViewerMessage::Step(1)),
        );

        let nav_overlay = container(
            row![prev_btn, space::horizontal(), next_btn]
                .align_y(Alignment::Center)
                .width(Length::Fill),
        )
        .width(Length::Fill)
        .height(Length::Fill)
        .center_y(Length::Fill)
        .padding([0, 18]);

        let stage = stack![stage_img, nav_overlay]
            .width(Length::Fill)
            .height(Length::Fill);

        let root = container(column![top_bar, stage].width(Length::Fill).height(Length::Fill))
            .width(Length::Fill)
            .height(Length::Fill)
            .style(|_| container::Style {
                background: Some(Background::Color(Color::BLACK)),
                ..Default::default()
            });

        if self.show_trash_confirm {
            let dialog = trash_confirm_dialog(
                palette,
                &TrashDialogProps::new(&photo.name).busy(self.is_busy),
                PhotoViewerMessage::ConfirmTrash { delete_file: false },
                PhotoViewerMessage::ConfirmTrash { delete_file: true },
                PhotoViewerMessage::DismissTrashConfirm,
            );
            modal_overlay(root, dialog, PhotoViewerMessage::DismissTrashConfirm)
        } else {
            root.into()
        }
    }
}

fn nav_circle_button<'a>(
    glyph: Icon,
    on_press: Option<PhotoViewerMessage>,
) -> Element<'a, PhotoViewerMessage> {
    let enabled = on_press.is_some();
    let tint = if enabled {
        Color::WHITE
    } else {
        Color::from_rgba(1.0, 1.0, 1.0, 0.25)
    };
    let mut btn = button(
        container(icon(glyph, 18.0, tint))
            .width(Length::Fixed(40.0))
            .height(Length::Fixed(40.0))
            .center_x(Length::Fixed(40.0))
            .center_y(Length::Fixed(40.0)),
    )
    .padding(0)
    .style(move |_, status| {
        let alpha = if !enabled {
            0.22
        } else {
            match status {
                button::Status::Hovered => 0.78,
                button::Status::Pressed => 0.90,
                _ => 0.56,
            }
        };
        button::Style {
            background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, alpha))),
            text_color: tint,
            border: Border {
                color: Color::from_rgba(1.0, 1.0, 1.0, if enabled { 0.18 } else { 0.06 }),
                width: 1.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    });
    if let Some(msg) = on_press {
        btn = btn.on_press(msg);
    }
    btn.into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk_photo(id: u64) -> ImageCard {
        ImageCard {
            id,
            name: format!("IMG_{id}.jpg"),
            width: 1920,
            height: 1080,
            ..Default::default()
        }
    }

    #[test]
    fn photo_viewer_key_navigation_and_cache_bust_path() {
        let vault = std::sync::Arc::new(cineinsight_core::vault::InMemoryVault::new());
        let api = ApiClient::new(cineinsight_core::config::ServerProfile::local_default(), vault)
            .expect("api client");
        let (mut pv, _) = PhotoViewerState::open(vec![mk_photo(10), mk_photo(11)], 0, &api);

        assert_eq!(
            pv.current_media_path().as_deref(),
            Some("/api/ios/v1/media/image/10")
        );
        pv.reload_nonce = 2;
        assert_eq!(
            pv.current_media_path().as_deref(),
            Some("/api/ios/v1/media/image/10?r=2")
        );

        assert!(matches!(
            pv.handle_key(&Key::Named(Named::ArrowRight)),
            Some(PhotoViewerMessage::Step(1))
        ));
        assert!(matches!(
            pv.handle_key(&Key::Named(Named::ArrowLeft)),
            Some(PhotoViewerMessage::Step(-1))
        ));
        assert!(matches!(
            pv.handle_key(&Key::Named(Named::Escape)),
            Some(PhotoViewerMessage::Close)
        ));

        // While trash confirm is open, Escape dismisses dialog and arrows are suppressed
        pv.show_trash_confirm = true;
        assert!(pv.handle_key(&Key::Named(Named::ArrowRight)).is_none());
        assert!(matches!(
            pv.handle_key(&Key::Named(Named::Escape)),
            Some(PhotoViewerMessage::DismissTrashConfirm)
        ));
    }
}
