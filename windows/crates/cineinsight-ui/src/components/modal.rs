use iced::widget::{button, center, column, container, mouse_area, opaque, row, space, stack, text};
use iced::{Alignment, Background, Color, Element, Length};

use crate::icons::{icon, Icon};
use crate::theme::{
    danger_button, font_bold, font_medium, font_semibold, modal_container, pill_button,
    CinemaPalette, SHEET_TITLE_SIZE,
};

/// Wraps `base` with a dimmed full-window backdrop that dismisses via `on_backdrop_press`,
/// centering `modal_card` on top with `opaque(...)` so inner clicks never leak through.
pub fn modal_overlay<'a, Message: Clone + 'a>(
    base: impl Into<Element<'a, Message>>,
    modal_card: impl Into<Element<'a, Message>>,
    on_backdrop_press: Message,
) -> Element<'a, Message> {
    let backdrop = mouse_area(
        container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fill)
            .style(|_| container::Style {
                background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.58))),
                ..Default::default()
            }),
    )
    .on_press(on_backdrop_press);

    let centered_modal = center(opaque(modal_card.into()))
        .width(Length::Fill)
        .height(Length::Fill);

    stack![base.into(), backdrop, centered_modal]
        .width(Length::Fill)
        .height(Length::Fill)
        .into()
}

/// Props for the 2-option STARVEIL trash confirmation dialog matching macOS `confirmationDialog`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrashDialogProps {
    pub item_title: String,
    pub is_busy: bool,
}

impl TrashDialogProps {
    pub fn new(item_title: impl Into<String>) -> Self {
        Self {
            item_title: item_title.into(),
            is_busy: false,
        }
    }

    pub fn busy(mut self, is_busy: bool) -> Self {
        self.is_busy = is_busy;
        self
    }
}

/// Exact 2-option Trash confirmation dialog:
/// - `仅移除片库记录（保留原文件）` (`delete_file: false`)
/// - `移入系统废纸篓` (`delete_file: true`, destructive crimson)
/// - `取消`
pub fn trash_confirm_dialog<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &TrashDialogProps,
    on_remove_record_only: Message,
    on_move_to_recycle_bin: Message,
    on_cancel: Message,
) -> Element<'a, Message> {
    let heading = row![
        container(icon(Icon::Trash, 18.0, palette.crimson))
            .padding(10)
            .style(move |_| container::Style {
                background: Some(Background::Color(Color::from_rgba(
                    palette.crimson.r,
                    palette.crimson.g,
                    palette.crimson.b,
                    0.14,
                ))),
                border: iced::border::Border {
                    radius: 9999.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            }),
        column![
            text(format!("将「{}」移入废纸篓？", props.item_title))
                .size(SHEET_TITLE_SIZE - 1.0)
                .font(font_bold())
                .color(palette.ink_primary),
            text("请选择仅移除片库索引，或将磁盘文件一并移入系统回收站。")
                .size(12.5)
                .color(palette.ink_secondary),
        ]
        .spacing(4)
        .width(Length::Fill),
    ]
    .spacing(12)
    .align_y(Alignment::Center);

    let mut remove_record_btn = button(
        container(
            text("仅移除片库记录（保留原文件）")
                .size(13.0)
                .font(font_medium()),
        )
        .center_x(Length::Fill),
    )
    .width(Length::Fill)
    .padding([9, 14])
    .style(pill_button(palette, false));
    if !props.is_busy {
        remove_record_btn = remove_record_btn.on_press(on_remove_record_only);
    }

    let mut recycle_btn = button(
        container(
            text(if props.is_busy {
                "正在处理…"
            } else {
                "移入系统废纸篓"
            })
            .size(13.0)
            .font(font_semibold()),
        )
        .center_x(Length::Fill),
    )
    .width(Length::Fill)
    .padding([9, 14])
    .style(danger_button(palette));
    if !props.is_busy {
        recycle_btn = recycle_btn.on_press(on_move_to_recycle_bin);
    }

    let cancel_btn = button(
        container(text("取消").size(13.0).font(font_medium())).center_x(Length::Fill),
    )
    .width(Length::Fill)
    .padding([8, 14])
    .style(pill_button(palette, false))
    .on_press(on_cancel);

    container(
        column![
            heading,
            column![remove_record_btn, recycle_btn, cancel_btn]
                .spacing(8)
                .width(Length::Fill),
        ]
        .spacing(18)
        .width(Length::Fill),
    )
    .width(Length::Fixed(420.0))
    .padding(22)
    .style(modal_container(palette))
    .into()
}
