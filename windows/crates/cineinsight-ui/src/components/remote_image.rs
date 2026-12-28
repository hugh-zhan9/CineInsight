use iced::border::Border;
use iced::widget::{column, container, image, text, Image};
use iced::{Alignment, Background, ContentFit, Element, Length};

use crate::icons::{icon, Icon};
use crate::theme::{font_semibold, CinemaPalette, RADIUS_MD};

/// Self-contained props for rendering a remotely fetched thumbnail/poster with STARVEIL fallback.
#[derive(Debug, Clone)]
pub struct RemoteImageProps {
    pub handle: Option<image::Handle>,
    pub width: Length,
    pub height: Length,
    pub border_radius: f32,
    pub content_fit: ContentFit,
    pub placeholder_icon: Icon,
    pub placeholder_icon_size: f32,
    pub placeholder_label: Option<String>,
}

impl RemoteImageProps {
    pub fn new(handle: Option<image::Handle>) -> Self {
        Self {
            handle,
            width: Length::Fill,
            height: Length::Fill,
            border_radius: RADIUS_MD,
            content_fit: ContentFit::Cover,
            placeholder_icon: Icon::Film,
            placeholder_icon_size: 24.0,
            placeholder_label: None,
        }
    }

    pub fn width(mut self, width: impl Into<Length>) -> Self {
        self.width = width.into();
        self
    }

    pub fn height(mut self, height: impl Into<Length>) -> Self {
        self.height = height.into();
        self
    }

    pub fn border_radius(mut self, radius: f32) -> Self {
        self.border_radius = radius;
        self
    }

    pub fn content_fit(mut self, fit: ContentFit) -> Self {
        self.content_fit = fit;
        self
    }

    pub fn placeholder_icon(mut self, kind: Icon, size: f32) -> Self {
        self.placeholder_icon = kind;
        self.placeholder_icon_size = size;
        self
    }

    pub fn placeholder_label(mut self, label: impl Into<String>) -> Self {
        self.placeholder_label = Some(label.into());
        self
    }
}

/// Renders an optional decoded [`image::Handle`] inside a rounded STARVEIL box, falling back
/// to an elevated surface placeholder with centered icon when loading or absent.
pub fn remote_image_box<'a, Message: 'a>(
    palette: CinemaPalette,
    props: RemoteImageProps,
) -> Element<'a, Message> {
    let radius = props.border_radius;
    if let Some(handle) = props.handle {
        container(
            Image::new(handle)
                .width(props.width)
                .height(props.height)
                .content_fit(props.content_fit)
                .border_radius(radius),
        )
        .width(props.width)
        .height(props.height)
        .clip(true)
        .style(move |_| container::Style {
            background: Some(Background::Color(palette.surface_elevated)),
            border: Border {
                radius: radius.into(),
                ..Default::default()
            },
            ..Default::default()
        })
        .into()
    } else {
        let mut inner = column![icon(
            props.placeholder_icon,
            props.placeholder_icon_size,
            palette.ink_muted
        )]
        .spacing(6)
        .align_x(Alignment::Center);

        if let Some(label) = props.placeholder_label {
            if !label.is_empty() {
                inner = inner.push(
                    text(label)
                        .size(11.0)
                        .font(font_semibold())
                        .color(palette.ink_muted),
                );
            }
        }

        container(inner)
            .width(props.width)
            .height(props.height)
            .center_x(props.width)
            .center_y(props.height)
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.surface_elevated)),
                border: Border {
                    color: palette.hairline,
                    width: 1.0,
                    radius: radius.into(),
                },
                ..Default::default()
            })
            .into()
    }
}
