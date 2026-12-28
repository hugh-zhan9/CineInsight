use iced::border::Border;
use iced::widget::{container, row, space, text};
use iced::{Alignment, Background, Color, Element, Length, Padding, Shadow, Vector};

use crate::icons::{icon, Icon};
use crate::intent::ToastLevel;
use crate::theme::{font_medium, with_alpha, CinemaPalette, RADIUS_PILL};

/// Self-contained props for the STARVEIL top-center floating toast capsule.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToastProps {
    pub text: String,
    pub level: ToastLevel,
}

impl ToastProps {
    pub fn info(text: impl Into<String>) -> Self {
        Self {
            text: text.into(),
            level: ToastLevel::Info,
        }
    }

    pub fn success(text: impl Into<String>) -> Self {
        Self {
            text: text.into(),
            level: ToastLevel::Success,
        }
    }

    pub fn error(text: impl Into<String>) -> Self {
        Self {
            text: text.into(),
            level: ToastLevel::Error,
        }
    }
}

/// Renders the top-center floating toast pill (`top: 64px`, safely below the 54px top bar),
/// or an empty zero-height placeholder when `toast` is `None`.
pub fn toast_overlay<'a, Message: 'a>(
    palette: CinemaPalette,
    toast: Option<&'a ToastProps>,
) -> Element<'a, Message> {
    let Some(toast) = toast else {
        return space::horizontal().height(Length::Fixed(0.0)).into();
    };

    let is_error = matches!(toast.level, ToastLevel::Error);
    let glyph = if is_error {
        Icon::AlertTriangle
    } else {
        Icon::CheckCircle
    };
    let icon_color = if is_error {
        palette.crimson
    } else {
        palette.emerald
    };
    let border_color = if is_error {
        with_alpha(palette.crimson, 0.45)
    } else {
        palette.hairline_bright
    };

    let capsule = container(
        row![
            icon(glyph, 15.0, icon_color),
            text(&toast.text)
                .size(13.0)
                .font(font_medium())
                .color(palette.ink_primary),
        ]
        .spacing(8)
        .align_y(Alignment::Center),
    )
    .padding([9, 16])
    .style(move |_| container::Style {
        background: Some(Background::Color(with_alpha(
            palette.surface_elevated,
            0.96,
        ))),
        border: Border {
            color: border_color,
            width: 1.0,
            radius: RADIUS_PILL.into(),
        },
        shadow: Shadow {
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.35),
            offset: Vector::new(0.0, 6.0),
            blur_radius: 14.0,
        },
        ..Default::default()
    });

    container(capsule)
        .width(Length::Fill)
        .center_x(Length::Fill)
        .align_top(Length::Fill)
        .padding(Padding {
            top: 64.0,
            right: 16.0,
            bottom: 0.0,
            left: 16.0,
        })
        .into()
}
