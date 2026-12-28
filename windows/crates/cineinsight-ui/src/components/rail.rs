use iced::widget::operation::{self, AbsoluteOffset};
use iced::widget::scrollable::{Direction, Scrollbar};
use iced::widget::{button, column, container, row, scrollable, space, text, Id};
use iced::{Alignment, Element, Length, Padding, Task};

use crate::icons::{icon, Icon};
use crate::theme::{
    font_bold, font_medium, pill_button, scrollable_style, CinemaPalette, METADATA_SIZE,
    SECTION_TITLE_SIZE,
};

/// Default horizontal scroll step (~2 landscape video cards + gap).
pub const RAIL_SCROLL_STEP: f32 = 584.0;

/// Returns an Iced `Task` scrolling the horizontal rail left by `step_px`.
pub fn rail_scroll_left<M>(scroll_id: Id, step_px: f32) -> Task<M> {
    operation::scroll_by(
        scroll_id,
        AbsoluteOffset {
            x: -step_px.abs(),
            y: 0.0,
        },
    )
}

/// Returns an Iced `Task` scrolling the horizontal rail right by `step_px`.
pub fn rail_scroll_right<M>(scroll_id: Id, step_px: f32) -> Task<M> {
    operation::scroll_by(
        scroll_id,
        AbsoluteOffset {
            x: step_px.abs(),
            y: 0.0,
        },
    )
}

/// Optional trailing action button in a [`section_header`].
#[derive(Debug, Clone)]
pub struct SectionHeaderAction<Message> {
    pub label: String,
    pub icon: Option<Icon>,
    pub on_press: Message,
}

/// STARVEIL section header matching macOS `CinemaSectionHeader`.
pub fn section_header<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    title: impl Into<String>,
    subtitle: Option<String>,
    action: Option<SectionHeaderAction<Message>>,
) -> Element<'a, Message> {
    let mut left = row![text(title.into())
        .size(SECTION_TITLE_SIZE)
        .font(font_bold())
        .color(palette.ink_primary)]
    .spacing(8)
    .align_y(Alignment::End);

    if let Some(sub) = subtitle.filter(|s| !s.is_empty()) {
        left = left.push(
            text(sub)
                .size(METADATA_SIZE + 0.5)
                .font(font_medium())
                .color(palette.ink_muted),
        );
    }

    let mut header = row![left, space::horizontal()]
        .spacing(10)
        .align_y(Alignment::Center)
        .width(Length::Fill);

    if let Some(act) = action {
        let mut btn_content = row![].spacing(5).align_y(Alignment::Center);
        if let Some(glyph) = act.icon {
            btn_content = btn_content.push(icon(glyph, 12.0, palette.ink_secondary));
        }
        btn_content = btn_content.push(
            text(act.label)
                .size(12.5)
                .font(font_medium())
                .color(palette.ink_secondary),
        );

        header = header.push(
            button(btn_content)
                .padding([6, 12])
                .style(pill_button(palette, false))
                .on_press(act.on_press),
        );
    }

    header.into()
}

/// Configuration props for [`horizontal_rail`].
#[derive(Debug, Clone)]
pub struct HorizontalRailProps<Message> {
    pub scroll_id: Id,
    pub title: String,
    pub subtitle: Option<String>,
    pub action: Option<SectionHeaderAction<Message>>,
    pub on_scroll_left: Option<Message>,
    pub on_scroll_right: Option<Message>,
}

impl<Message> HorizontalRailProps<Message> {
    pub fn new(scroll_id: Id, title: impl Into<String>) -> Self {
        Self {
            scroll_id,
            title: title.into(),
            subtitle: None,
            action: None,
            on_scroll_left: None,
            on_scroll_right: None,
        }
    }

    pub fn subtitle(mut self, subtitle: impl Into<String>) -> Self {
        self.subtitle = Some(subtitle.into());
        self
    }

    pub fn action(mut self, action: SectionHeaderAction<Message>) -> Self {
        self.action = Some(action);
        self
    }

    pub fn paddles(mut self, on_left: Message, on_right: Message) -> Self {
        self.on_scroll_left = Some(on_left);
        self.on_scroll_right = Some(on_right);
        self
    }
}

/// Horizontal STARVEIL cinema shelf: section header + optional left/right scroll paddles
/// + horizontal `Scrollable` rail bound to `props.scroll_id`.
pub fn horizontal_rail<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: HorizontalRailProps<Message>,
    cards: Vec<Element<'a, Message>>,
) -> Element<'a, Message> {
    let mut header_bar = row![section_header(
        palette,
        props.title,
        props.subtitle,
        props.action
    )]
    .spacing(8)
    .align_y(Alignment::Center)
    .width(Length::Fill);

    if props.on_scroll_left.is_some() || props.on_scroll_right.is_some() {
        let mut paddles = row![].spacing(6).align_y(Alignment::Center);
        if let Some(left_msg) = props.on_scroll_left {
            paddles = paddles.push(
                button(icon(Icon::ChevronLeft, 13.0, palette.ink_secondary))
                    .padding([6, 8])
                    .style(pill_button(palette, false))
                    .on_press(left_msg),
            );
        }
        if let Some(right_msg) = props.on_scroll_right {
            paddles = paddles.push(
                button(icon(Icon::ChevronRight, 13.0, palette.ink_secondary))
                    .padding([6, 8])
                    .style(pill_button(palette, false))
                    .on_press(right_msg),
            );
        }
        header_bar = header_bar.push(paddles);
    }

    let cards_row = row(cards)
        .spacing(18)
        .padding(Padding {
            top: 4.0,
            right: 4.0,
            bottom: 10.0,
            left: 0.0,
        })
        .align_y(Alignment::Start);

    let scroller = scrollable(cards_row)
        .id(props.scroll_id)
        .direction(Direction::Horizontal(
            Scrollbar::new()
                .width(5)
                .scroller_width(5)
                .margin(2),
        ))
        .width(Length::Fill)
        .style(scrollable_style(palette));

    column![header_bar, container(scroller).width(Length::Fill)]
        .spacing(14)
        .width(Length::Fill)
        .into()
}
