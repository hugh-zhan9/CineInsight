use iced::widget::{container, mouse_area, opaque, space, stack};
use iced::{Element, Length, Padding};

use crate::theme::{popover_container, CinemaPalette};

/// Positioning anchor for [`popover_overlay`] relative to the window bounds.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum PopoverAnchor {
    TopRight { top: f32, right: f32 },
    TopLeft { top: f32, left: f32 },
    BottomRight { bottom: f32, right: f32 },
    BottomLeft { bottom: f32, left: f32 },
    Center,
}

/// Renders a positioned floating STARVEIL popover panel above `base` using Iced 0.14
/// `Stack` + transparent `MouseArea` backdrop dismiss + `opaque(...)` card wrapper.
pub fn popover_overlay<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    base: impl Into<Element<'a, Message>>,
    content: impl Into<Element<'a, Message>>,
    anchor: PopoverAnchor,
    on_dismiss: Message,
) -> Element<'a, Message> {
    let dismiss_backdrop = mouse_area(
        container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fill),
    )
    .on_press(on_dismiss);

    let panel = opaque(
        container(content.into())
            .style(popover_container(palette)),
    );

    let positioned = match anchor {
        PopoverAnchor::TopRight { top, right } => container(panel)
            .width(Length::Fill)
            .height(Length::Fill)
            .align_right(Length::Fill)
            .align_top(Length::Fill)
            .padding(Padding {
                top,
                right,
                bottom: 0.0,
                left: 0.0,
            }),
        PopoverAnchor::TopLeft { top, left } => container(panel)
            .width(Length::Fill)
            .height(Length::Fill)
            .align_left(Length::Fill)
            .align_top(Length::Fill)
            .padding(Padding {
                top,
                right: 0.0,
                bottom: 0.0,
                left,
            }),
        PopoverAnchor::BottomRight { bottom, right } => container(panel)
            .width(Length::Fill)
            .height(Length::Fill)
            .align_right(Length::Fill)
            .align_bottom(Length::Fill)
            .padding(Padding {
                top: 0.0,
                right,
                bottom,
                left: 0.0,
            }),
        PopoverAnchor::BottomLeft { bottom, left } => container(panel)
            .width(Length::Fill)
            .height(Length::Fill)
            .align_left(Length::Fill)
            .align_bottom(Length::Fill)
            .padding(Padding {
                top: 0.0,
                right: 0.0,
                bottom,
                left,
            }),
        PopoverAnchor::Center => container(panel)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill),
    };

    stack![base.into(), dismiss_backdrop, positioned]
        .width(Length::Fill)
        .height(Length::Fill)
        .into()
}
