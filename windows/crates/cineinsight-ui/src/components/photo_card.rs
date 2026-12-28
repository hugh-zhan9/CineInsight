use iced::border::Border;
use iced::widget::{button, column, container, image, mouse_area, row, rule, space, stack, text};
use iced::{Alignment, Background, Color, ContentFit, Element, Length, Padding, Shadow, Vector};

use crate::components::remote_image::{remote_image_box, RemoteImageProps};
use crate::icons::{icon, Icon};
use crate::theme::{
    hairline_rule, subtle_button, with_alpha, CinemaPalette, RADIUS_MD, RADIUS_PILL, RADIUS_SM,
};

/// Self-contained props for a 1:1 photo grid tile (`LibraryView` / Home recent photos).
#[derive(Debug, Clone)]
pub struct PhotoCardProps {
    pub id: u64,
    pub name: String,
    pub is_favorite: bool,
    pub thumb: Option<image::Handle>,
    pub size_px: f32,
    pub hovered: bool,
    pub menu_open: bool,
}

#[derive(Debug, Clone)]
pub struct PhotoCardCallbacks<Message> {
    pub on_open: Option<Message>,
    pub on_toggle_favorite: Option<Message>,
    pub on_rotate: Option<Message>,
    pub on_trash: Option<Message>,
    pub on_hover_enter: Option<Message>,
    pub on_hover_exit: Option<Message>,
    pub on_toggle_menu: Option<Message>,
}

impl<Message> Default for PhotoCardCallbacks<Message> {
    fn default() -> Self {
        Self {
            on_open: None,
            on_toggle_favorite: None,
            on_rotate: None,
            on_trash: None,
            on_hover_enter: None,
            on_hover_exit: None,
            on_toggle_menu: None,
        }
    }
}

/// 1:1 STARVEIL photo tile with favorite indicator, hover accent border, and quick-action menu.
pub fn photo_card<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &PhotoCardProps,
    callbacks: PhotoCardCallbacks<Message>,
) -> Element<'a, Message> {
    let side = props.size_px;

    let image_layer = remote_image_box(
        palette,
        RemoteImageProps::new(props.thumb.clone())
            .width(Length::Fixed(side))
            .height(Length::Fixed(side))
            .border_radius(RADIUS_MD)
            .content_fit(ContentFit::Cover)
            .placeholder_icon(Icon::Photo, 24.0),
    );

    let mut top_row = row![space::horizontal()].spacing(6).align_y(Alignment::Center);

    if props.is_favorite {
        top_row = top_row.push(
            container(icon(Icon::HeartFilled, 11.0, palette.crimson))
                .padding(5)
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.56))),
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
        );
    }

    if let Some(toggle_menu) = callbacks.on_toggle_menu.clone() {
        if props.hovered || props.menu_open {
            top_row = top_row.push(
                button(icon(Icon::MoreHorizontal, 13.0, Color::WHITE))
                    .padding([4, 6])
                    .style(|_, status| {
                        let alpha = match status {
                            button::Status::Hovered => 0.85,
                            button::Status::Pressed => 0.95,
                            _ => 0.58,
                        };
                        button::Style {
                            background: Some(Background::Color(Color::from_rgba(
                                0.0, 0.0, 0.0, alpha,
                            ))),
                            text_color: Color::WHITE,
                            border: Border {
                                color: Color::from_rgba(1.0, 1.0, 1.0, 0.16),
                                width: 0.8,
                                radius: RADIUS_PILL.into(),
                            },
                            ..Default::default()
                        }
                    })
                    .on_press(toggle_menu),
            );
        }
    }

    let mut layers = stack![
        image_layer,
        container(top_row)
            .width(Length::Fixed(side))
            .padding(7)
    ];

    if props.menu_open {
        let menu = build_photo_menu(palette, props, &callbacks);
        layers = layers.push(
            container(menu)
                .width(Length::Fixed(side))
                .height(Length::Fixed(side))
                .align_right(Length::Fixed(side))
                .padding(Padding {
                    top: 34.0,
                    right: 6.0,
                    bottom: 6.0,
                    left: 6.0,
                }),
        );
    }

    let hovered = props.hovered;
    let tile = container(layers)
        .width(Length::Fixed(side))
        .height(Length::Fixed(side))
        .clip(true)
        .style(move |_| container::Style {
            border: Border {
                color: if hovered {
                    palette.amber_border
                } else {
                    palette.hairline
                },
                width: if hovered { 1.3 } else { 1.0 },
                radius: RADIUS_MD.into(),
            },
            ..Default::default()
        });

    let mut area = mouse_area(tile);
    if let Some(open_msg) = callbacks.on_open {
        area = area.on_press(open_msg);
    }
    if let Some(menu_msg) = callbacks.on_toggle_menu {
        area = area.on_right_press(menu_msg);
    }
    if let Some(enter_msg) = callbacks.on_hover_enter {
        area = area.on_enter(enter_msg);
    }
    if let Some(exit_msg) = callbacks.on_hover_exit {
        area = area.on_exit(exit_msg);
    }

    area.into()
}

fn build_photo_menu<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &PhotoCardProps,
    callbacks: &PhotoCardCallbacks<Message>,
) -> Element<'a, Message> {
    let mut items = column![].spacing(2).width(Length::Fixed(144.0));

    if let Some(msg) = callbacks.on_open.clone() {
        items = items.push(photo_menu_row(
            palette,
            Icon::Eye,
            "查看大图",
            palette.ink_primary,
            msg,
        ));
    }
    if let Some(msg) = callbacks.on_toggle_favorite.clone() {
        let label = if props.is_favorite {
            "取消收藏"
        } else {
            "收藏"
        };
        let glyph = if props.is_favorite {
            Icon::HeartFilled
        } else {
            Icon::Heart
        };
        let tint = if props.is_favorite {
            palette.crimson
        } else {
            palette.ink_primary
        };
        items = items.push(photo_menu_row(palette, glyph, label, tint, msg));
    }
    if let Some(msg) = callbacks.on_rotate.clone() {
        items = items.push(photo_menu_row(
            palette,
            Icon::RotateCw,
            "顺时针旋转 90°",
            palette.ink_primary,
            msg,
        ));
    }
    if let Some(msg) = callbacks.on_trash.clone() {
        items = items.push(rule::horizontal(1).style(hairline_rule(palette)));
        items = items.push(photo_menu_row(
            palette,
            Icon::Trash,
            "移入废纸篓…",
            palette.crimson,
            msg,
        ));
    }

    container(items)
        .padding(6)
        .style(move |_| container::Style {
            background: Some(Background::Color(with_alpha(palette.surface, 0.97))),
            border: Border {
                color: palette.hairline_bright,
                width: 1.0,
                radius: RADIUS_SM.into(),
            },
            shadow: Shadow {
                color: Color::from_rgba(0.0, 0.0, 0.0, 0.48),
                offset: Vector::new(0.0, 6.0),
                blur_radius: 16.0,
            },
            ..Default::default()
        })
        .into()
}

fn photo_menu_row<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    glyph: Icon,
    label: &'a str,
    tint: Color,
    msg: Message,
) -> Element<'a, Message> {
    button(
        row![icon(glyph, 12.0, tint), text(label).size(12.0).color(tint)]
            .spacing(8)
            .align_y(Alignment::Center),
    )
    .width(Length::Fill)
    .padding([5, 8])
    .style(subtle_button(palette, false))
    .on_press(msg)
    .into()
}
