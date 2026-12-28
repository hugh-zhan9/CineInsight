use iced::border::Border;
use iced::widget::{button, column, container, row, scrollable, space, text, text_input};
use iced::{Alignment, Background, Element, Length};

use crate::icons::{icon, Icon};
use crate::theme::{
    coral_cta_button, font_bold, font_medium, modal_container, parse_hex_color, pill_button,
    scrollable_style, text_input_style, with_alpha, CinemaPalette, CAPTION_SIZE, RADIUS_PILL,
    SHEET_TITLE_SIZE,
};

/// Self-contained tag chip descriptor matching macOS `CinemaTagChip`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TagChipProps {
    pub id: u64,
    pub name: String,
    pub color_hex: Option<String>,
    pub removable: bool,
}

impl TagChipProps {
    pub fn new(id: u64, name: impl Into<String>, color_hex: Option<String>) -> Self {
        Self {
            id,
            name: name.into(),
            color_hex,
            removable: false,
        }
    }

    pub fn removable(mut self, removable: bool) -> Self {
        self.removable = removable;
        self
    }
}

/// Capsule tag chip: 6px colored dot + label + optional `×` remove trigger.
pub fn tag_chip<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &TagChipProps,
    on_tap: Option<Message>,
    on_remove: Option<Message>,
) -> Element<'a, Message> {
    let tint = parse_hex_color(props.color_hex.as_deref());

    let dot = container(space::horizontal())
        .width(Length::Fixed(6.0))
        .height(Length::Fixed(6.0))
        .style(move |_| container::Style {
            background: Some(Background::Color(tint)),
            border: Border {
                radius: RADIUS_PILL.into(),
                ..Default::default()
            },
            ..Default::default()
        });

    let label = text(props.name.clone())
        .size(12.0)
        .font(font_medium())
        .color(palette.ink_primary);

    let mut content = row![dot, label].spacing(6).align_y(Alignment::Center);

    if props.removable {
        if let Some(remove_msg) = on_remove {
            let remove_btn = button(icon(Icon::X, 9.5, palette.ink_secondary))
                .padding([2, 3])
                .style(|_, _| button::Style::default())
                .on_press(remove_msg);
            content = content.push(remove_btn);
        }
    }

    let chip_box = container(content).padding([5, 10]).style(move |_| container::Style {
        background: Some(Background::Color(with_alpha(tint, 0.14))),
        border: Border {
            color: with_alpha(tint, 0.32),
            width: 1.0,
            radius: RADIUS_PILL.into(),
        },
        ..Default::default()
    });

    if let Some(tap_msg) = on_tap {
        button(chip_box)
            .padding(0)
            .style(|_, _| button::Style::default())
            .on_press(tap_msg)
            .into()
    } else {
        chip_box.into()
    }
}

/// State/props for the reusable `VideoTagEditorSheet` modal (`w: 480`).
#[derive(Debug, Clone)]
pub struct VideoTagEditorProps {
    pub video_id: u64,
    pub video_title: String,
    pub all_tags: Vec<TagChipProps>,
    pub assigned_tag_ids: Vec<u64>,
    pub new_tag_name: String,
    pub filter_text: String,
    pub is_busy: bool,
}

/// Callbacks for [`video_tag_editor_sheet`].
pub struct VideoTagEditorCallbacks<'a, Message> {
    pub on_new_tag_changed: Box<dyn Fn(String) -> Message + 'a>,
    pub on_create_and_attach: Message,
    pub on_filter_changed: Box<dyn Fn(String) -> Message + 'a>,
    pub on_toggle_tag: Box<dyn Fn(u64, bool) -> Message + 'a>,
    pub on_close: Message,
}

/// Reusable STARVEIL `480px` tag editor modal matching macOS `VideoTagEditorSheet`.
pub fn video_tag_editor_sheet<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &'a VideoTagEditorProps,
    callbacks: VideoTagEditorCallbacks<'a, Message>,
) -> Element<'a, Message> {
    let header = row![
        column![
            text("编辑标签")
                .size(SHEET_TITLE_SIZE)
                .font(font_bold())
                .color(palette.ink_primary),
            text(&props.video_title)
                .size(CAPTION_SIZE)
                .color(palette.ink_secondary)
                .wrapping(text::Wrapping::None),
        ]
        .spacing(2)
        .width(Length::Fill),
        button(text("完成").size(13.0).font(font_medium()))
            .padding([6, 14])
            .style(coral_cta_button(palette))
            .on_press(callbacks.on_close),
    ]
    .spacing(12)
    .align_y(Alignment::Center);

    let can_create = !props.new_tag_name.trim().is_empty() && !props.is_busy;
    let mut create_input = text_input("新建标签名称…", &props.new_tag_name)
        .on_input(callbacks.on_new_tag_changed)
        .padding([8, 12])
        .size(13.0)
        .style(text_input_style(palette));
    if can_create {
        create_input = create_input.on_submit(callbacks.on_create_and_attach.clone());
    }

    let mut create_btn = button(text("新建并添加").size(12.5).font(font_medium()))
        .padding([8, 14])
        .style(pill_button(palette, can_create));
    if can_create {
        create_btn = create_btn.on_press(callbacks.on_create_and_attach);
    }

    let create_row = row![create_input, create_btn]
        .spacing(8)
        .align_y(Alignment::Center);

    let filter_input = text_input("筛选已有标签…", &props.filter_text)
        .on_input(callbacks.on_filter_changed)
        .padding([8, 12])
        .size(13.0)
        .style(text_input_style(palette));

    let query = props.filter_text.trim().to_lowercase();
    let tag_pills: Vec<Element<'a, Message>> = props
        .all_tags
        .iter()
        .filter(|tag| query.is_empty() || tag.name.to_lowercase().contains(&query))
        .map(|tag| {
            let assigned = props.assigned_tag_ids.contains(&tag.id);
            let icon_color = if assigned {
                palette.primary_button_ink
            } else {
                palette.ink_secondary
            };
            let glyph = if assigned { Icon::CheckCircle } else { Icon::Tag };
            let mut pill = button(
                row![
                    icon(glyph, 12.0, icon_color),
                    text(&tag.name).size(12.5).font(font_medium()),
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            )
            .padding([6, 11])
            .style(pill_button(palette, assigned));

            if !props.is_busy {
                pill = pill.on_press((callbacks.on_toggle_tag)(tag.id, assigned));
            }
            pill.into()
        })
        .collect();

    let tags_body: Element<'a, Message> = if tag_pills.is_empty() {
        container(
            text(if query.is_empty() {
                "暂无已有标签，请在上方新建"
            } else {
                "无匹配标签"
            })
            .size(12.5)
            .color(palette.ink_muted),
        )
        .padding([28, 8])
        .center_x(Length::Fill)
        .into()
    } else {
        let flow = row(tag_pills).spacing(8).wrap().vertical_spacing(8);
        scrollable(container(flow).width(Length::Fill).padding([4, 2]))
            .height(Length::Fixed(240.0))
            .style(scrollable_style(palette))
            .into()
    };

    container(
        column![header, create_row, filter_input, tags_body]
            .spacing(14)
            .width(Length::Fill),
    )
    .width(Length::Fixed(480.0))
    .padding(22)
    .style(modal_container(palette))
    .into()
}
