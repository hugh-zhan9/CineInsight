use iced::border::Border;
use iced::widget::{button, column, container, row, text};
use iced::{Alignment, Background, Color, Element, Length};

use crate::icons::{icon, Icon};
use crate::theme::{
    coral_cta_button, font_bold, font_semibold, pill_button, with_alpha, CinemaPalette, RADIUS_PILL,
};

/// Action button displayed under a [`empty_state`] card.
#[derive(Debug, Clone)]
pub struct EmptyStateAction<Message> {
    pub label: String,
    pub icon: Option<Icon>,
    pub primary: bool,
    pub on_press: Message,
}

impl<Message> EmptyStateAction<Message> {
    pub fn primary(label: impl Into<String>, on_press: Message) -> Self {
        Self {
            label: label.into(),
            icon: None,
            primary: true,
            on_press,
        }
    }

    pub fn secondary(label: impl Into<String>, on_press: Message) -> Self {
        Self {
            label: label.into(),
            icon: None,
            primary: false,
            on_press,
        }
    }

    pub fn with_icon(mut self, glyph: Icon) -> Self {
        self.icon = Some(glyph);
        self
    }
}

/// Self-contained props for [`empty_state`], matching macOS `CinemaEmptyState`.
#[derive(Debug, Clone)]
pub struct EmptyStateProps<Message> {
    pub icon: Icon,
    pub title: String,
    pub message: String,
    pub actions: Vec<EmptyStateAction<Message>>,
}

impl<Message> EmptyStateProps<Message> {
    pub fn new(icon: Icon, title: impl Into<String>) -> Self {
        Self {
            icon,
            title: title.into(),
            message: String::new(),
            actions: Vec::new(),
        }
    }

    pub fn message(mut self, message: impl Into<String>) -> Self {
        self.message = message.into();
        self
    }

    pub fn action(mut self, action: EmptyStateAction<Message>) -> Self {
        self.actions.push(action);
        self
    }

    pub fn actions(mut self, actions: Vec<EmptyStateAction<Message>>) -> Self {
        self.actions = actions;
        self
    }
}

/// Centered STARVEIL empty / error / disconnected view with medallion icon, title, subtitle,
/// and coral gradient primary + secondary pill CTAs.
pub fn empty_state<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: EmptyStateProps<Message>,
) -> Element<'a, Message> {
    let medallion = container(icon(props.icon, 30.0, with_alpha(palette.coral, 0.85)))
        .padding(16)
        .style(move |_| container::Style {
            background: Some(Background::Color(palette.surface_elevated)),
            border: Border {
                color: palette.hairline,
                width: 1.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        });

    let mut text_block = column![text(props.title)
        .size(17.0)
        .font(font_bold())
        .color(palette.ink_primary)]
    .spacing(6)
    .align_x(Alignment::Center);

    if !props.message.trim().is_empty() {
        text_block = text_block.push(
            container(
                text(props.message)
                    .size(13.0)
                    .color(palette.ink_secondary)
                    .align_x(iced::alignment::Horizontal::Center),
            )
            .max_width(400.0),
        );
    }

    let mut content = column![medallion, text_block]
        .spacing(14)
        .align_x(Alignment::Center);

    if !props.actions.is_empty() {
        let mut action_row = row![].spacing(10).align_y(Alignment::Center);
        for act in props.actions {
            let icon_tint = if act.primary {
                Color::WHITE
            } else {
                palette.ink_primary
            };
            let mut inner = row![].spacing(6).align_y(Alignment::Center);
            if let Some(glyph) = act.icon {
                inner = inner.push(icon(glyph, 13.0, icon_tint));
            }
            inner = inner.push(text(act.label).size(13.0).font(font_semibold()));

            let btn = if act.primary {
                button(inner)
                    .padding([8, 18])
                    .style(coral_cta_button(palette))
                    .on_press(act.on_press)
            } else {
                button(inner)
                    .padding([8, 16])
                    .style(pill_button(palette, false))
                    .on_press(act.on_press)
            };
            action_row = action_row.push(btn);
        }
        content = content.push(container(action_row).padding([4, 0]));
    }

    container(content)
        .width(Length::Fill)
        .center_x(Length::Fill)
        .padding([56, 24])
        .into()
}
