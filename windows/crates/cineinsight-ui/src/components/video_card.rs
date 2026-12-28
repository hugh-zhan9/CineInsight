use iced::border::Border;
use iced::widget::{
    button, column, container, image, mouse_area, progress_bar, row, rule, space, stack, text,
};
use iced::{Alignment, Background, Color, ContentFit, Element, Length, Padding, Shadow, Vector};

use crate::components::remote_image::{remote_image_box, RemoteImageProps};
use crate::formatting::{
    clean_display_tag_items, clean_title, format_bytes, format_duration, is_4k_plus, is_hd_plus,
    resolution_badge,
};
use crate::icons::{icon, Icon};
use crate::theme::{
    card_bottom_scrim, font_bold, font_medium, font_semibold, hairline_rule, meta_badge_container,
    progress_bar_style, rating_badge_container, subtle_button, with_alpha, CinemaPalette,
    CAPTION_SIZE, CARD_TITLE_SIZE, RADIUS_MD, RADIUS_PILL, RADIUS_SM,
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VideoCardTag {
    pub name: String,
    pub color: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum VideoCardAspect {
    #[default]
    Landscape16x9,
    Poster2x3,
}

/// Self-contained props for [`video_poster_card`], decoupled from `cineinsight-core::models`.
#[derive(Debug, Clone)]
pub struct VideoCardProps {
    pub id: u64,
    pub title: String,
    pub year: Option<u32>,
    pub duration: f64,
    pub watch_position: f64,
    pub width: u32,
    pub height: u32,
    pub size_bytes: u64,
    pub rating: f64,
    pub is_watched: bool,
    pub is_favorite: bool,
    pub resumable: bool,
    pub tags: Vec<VideoCardTag>,
    pub custom_subtitle: Option<String>,
    pub thumb: Option<image::Handle>,
    pub aspect: VideoCardAspect,
    pub card_width: f32,
    pub is_local: bool,
    pub hovered: bool,
    pub menu_open: bool,
}

impl VideoCardProps {
    pub fn effective_title(&self) -> String {
        let cleaned = clean_title(&self.title);
        if cleaned.is_empty() {
            format!("视频 #{}", self.id)
        } else {
            cleaned
        }
    }

    pub fn is_resumable(&self) -> bool {
        !self.is_watched && (self.resumable || self.watch_position > 0.5)
    }

    pub fn progress_ratio(&self) -> f32 {
        if self.duration <= 0.0 || self.watch_position <= 0.0 {
            return 0.0;
        }
        ((self.watch_position / self.duration) as f32).clamp(0.0, 1.0)
    }

    pub fn media_height(&self) -> f32 {
        match self.aspect {
            VideoCardAspect::Landscape16x9 => (self.card_width * 9.0 / 16.0).round(),
            VideoCardAspect::Poster2x3 => (self.card_width * 1.5).round(),
        }
    }

    pub fn default_subtitle_line(&self) -> String {
        let mut parts: Vec<String> = Vec::new();
        if let Some(year) = self.year.filter(|&y| y > 0) {
            parts.push(year.to_string());
        }
        let clean_tags = clean_display_tag_items(&self.tags, |t| &t.name);
        if !clean_tags.is_empty() {
            let joined = clean_tags
                .into_iter()
                .take(2)
                .map(|t| t.name.as_str())
                .collect::<Vec<_>>()
                .join(" · ");
            parts.push(joined);
        } else if self.size_bytes > 0 {
            parts.push(format_bytes(self.size_bytes));
        }
        parts.join(" · ")
    }
}

/// Optional action messages emitted by [`video_poster_card`].
#[derive(Debug, Clone)]
pub struct VideoCardCallbacks<Message> {
    pub on_open_detail: Option<Message>,
    pub on_play: Option<Message>,
    pub on_toggle_favorite: Option<Message>,
    pub on_open_external: Option<Message>,
    pub on_reveal: Option<Message>,
    pub on_analyze: Option<Message>,
    pub on_edit_tags: Option<Message>,
    pub on_trash: Option<Message>,
    pub on_hover_enter: Option<Message>,
    pub on_hover_exit: Option<Message>,
    pub on_toggle_menu: Option<Message>,
}

impl<Message> Default for VideoCardCallbacks<Message> {
    fn default() -> Self {
        Self {
            on_open_detail: None,
            on_play: None,
            on_toggle_favorite: None,
            on_open_external: None,
            on_reveal: None,
            on_analyze: None,
            on_edit_tags: None,
            on_trash: None,
            on_hover_enter: None,
            on_hover_exit: None,
            on_toggle_menu: None,
        }
    }
}

/// Unified STARVEIL video card (`16:9` landscape or `2:3` poster) with badges, progress bar,
/// hover Play CTA, and inline quick-action context menu matching macOS `VideoPosterCard`.
pub fn video_poster_card<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &VideoCardProps,
    callbacks: VideoCardCallbacks<Message>,
) -> Element<'a, Message> {
    let media_w = props.card_width;
    let media_h = props.media_height();
    let res_badge = resolution_badge(props.width, props.height);
    let show_hd = is_hd_plus(res_badge);
    let is_resumable = props.is_resumable();

    // Base artwork
    let image_layer = remote_image_box(
        palette,
        RemoteImageProps::new(props.thumb.clone())
            .width(Length::Fixed(media_w))
            .height(Length::Fixed(media_h))
            .border_radius(RADIUS_MD)
            .content_fit(ContentFit::Cover)
            .placeholder_icon(Icon::Film, 24.0),
    );

    // Bottom readability gradient scrim
    let scrim_layer = container(space::horizontal())
        .width(Length::Fixed(media_w))
        .height(Length::Fixed(media_h))
        .style(|_| container::Style {
            background: Some(Background::Gradient(card_bottom_scrim())),
            border: Border {
                radius: RADIUS_MD.into(),
                ..Default::default()
            },
            ..Default::default()
        });

    // Top-left & top-right badges
    let mut top_row = row![].spacing(5).align_y(Alignment::Center);
    if show_hd {
        let highlighted = is_4k_plus(res_badge);
        top_row = top_row.push(
            container(text(res_badge).size(10.5).font(font_semibold()))
                .padding([2, 7])
                .style(meta_badge_container(highlighted)),
        );
    }
    if props.is_favorite {
        top_row = top_row.push(
            container(icon(Icon::HeartFilled, 10.5, palette.crimson))
                .padding(5)
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.58))),
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
        );
    }

    top_row = top_row.push(space::horizontal());

    if props.rating > 0.0 {
        top_row = top_row.push(
            container(
                row![
                    icon(Icon::StarFilled, 9.0, Color::WHITE),
                    text(format!("{:.1}", props.rating))
                        .size(11.0)
                        .font(font_bold())
                        .color(Color::WHITE),
                ]
                .spacing(3)
                .align_y(Alignment::Center),
            )
            .padding([2, 6])
            .style(rating_badge_container(palette)),
        );
    }

    if let Some(toggle_menu) = callbacks.on_toggle_menu.clone() {
        let show_menu_btn = props.hovered || props.menu_open;
        if show_menu_btn {
            top_row = top_row.push(
                button(icon(Icon::MoreHorizontal, 13.0, Color::WHITE))
                    .padding([4, 6])
                    .style(|_, status| {
                        let alpha = match status {
                            button::Status::Hovered => 0.85,
                            button::Status::Pressed => 0.95,
                            _ => 0.60,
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

    // Bottom status row (watched checkmark + duration pill + 3px progress bar)
    let mut bottom_meta = row![].spacing(6).align_y(Alignment::Center);
    if props.is_watched {
        bottom_meta = bottom_meta.push(icon(Icon::CheckCircle, 12.0, palette.emerald));
    }
    bottom_meta = bottom_meta.push(space::horizontal());
    if props.duration > 0.0 {
        bottom_meta = bottom_meta.push(
            container(
                text(format_duration(props.duration))
                    .size(10.5)
                    .font(font_medium())
                    .color(Color::from_rgba(1.0, 1.0, 1.0, 0.92)),
            )
            .padding([2, 6])
            .style(|_| container::Style {
                background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.62))),
                border: Border {
                    radius: 4.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            }),
        );
    }

    let mut bottom_stack = column![container(bottom_meta).padding(Padding {
        top: 0.0,
        right: 8.0,
        bottom: if is_resumable { 4.0 } else { 7.0 },
        left: 8.0,
    })]
    .width(Length::Fill);

    if is_resumable {
        let ratio = props.progress_ratio().max(0.03);
        bottom_stack = bottom_stack.push(
            progress_bar(0.0..=1.0, ratio)
                .girth(3.0)
                .length(Length::Fill)
                .style(progress_bar_style(palette)),
        );
    }

    let chrome_overlay = column![
        container(top_row).padding(8),
        space::vertical(),
        bottom_stack,
    ]
    .width(Length::Fixed(media_w))
    .height(Length::Fixed(media_h));

    let mut media_layers = stack![image_layer, scrim_layer];

    // Hover centered white circular Play button (42×42)
    if props.hovered && !props.menu_open {
        if let Some(play_msg) = callbacks.on_play.clone() {
            let play_btn = button(
                container(icon(Icon::Play, 16.0, Color::BLACK))
                    .width(Length::Fixed(42.0))
                    .height(Length::Fixed(42.0))
                    .center_x(Length::Fixed(42.0))
                    .center_y(Length::Fixed(42.0)),
            )
            .padding(0)
            .style(|_, status| {
                let bg = match status {
                    button::Status::Hovered => Color::from_rgba(1.0, 1.0, 1.0, 0.92),
                    button::Status::Pressed => Color::from_rgba(0.92, 0.92, 0.92, 1.0),
                    _ => Color::WHITE,
                };
                button::Style {
                    background: Some(Background::Color(bg)),
                    text_color: Color::BLACK,
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    shadow: Shadow {
                        color: Color::from_rgba(0.0, 0.0, 0.0, 0.38),
                        offset: Vector::new(0.0, 3.0),
                        blur_radius: 12.0,
                    },
                    ..Default::default()
                }
            })
            .on_press(play_msg);

            let dim_and_play = container(play_btn)
                .width(Length::Fixed(media_w))
                .height(Length::Fixed(media_h))
                .center_x(Length::Fixed(media_w))
                .center_y(Length::Fixed(media_h))
                .style(|_| container::Style {
                    background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.24))),
                    border: Border {
                        radius: RADIUS_MD.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                });
            media_layers = media_layers.push(dim_and_play);
        }
    }

    media_layers = media_layers.push(chrome_overlay);

    // Inline quick-action context menu when opened via right-click or `⋯`
    if props.menu_open {
        let menu_panel = build_video_action_menu(palette, props, &callbacks);
        let positioned = container(menu_panel)
            .width(Length::Fixed(media_w))
            .height(Length::Fixed(media_h))
            .align_right(Length::Fixed(media_w))
            .padding(Padding {
                top: 34.0,
                right: 6.0,
                bottom: 6.0,
                left: 6.0,
            });
        media_layers = media_layers.push(positioned);
    }

    let hovered = props.hovered;
    let media_frame = container(media_layers)
        .width(Length::Fixed(media_w))
        .height(Length::Fixed(media_h))
        .clip(true)
        .style(move |_| container::Style {
            border: Border {
                color: if hovered {
                    palette.hairline_bright
                } else {
                    palette.hairline
                },
                width: 1.0,
                radius: RADIUS_MD.into(),
            },
            shadow: Shadow {
                color: Color::from_rgba(0.0, 0.0, 0.0, if hovered { 0.28 } else { 0.14 }),
                offset: Vector::new(0.0, if hovered { 6.0 } else { 3.0 }),
                blur_radius: if hovered { 14.0 } else { 6.0 },
            },
            ..Default::default()
        });

    // Title & subtitle block below artwork
    let title_text = text(props.effective_title())
        .size(CARD_TITLE_SIZE)
        .font(font_semibold())
        .color(palette.ink_primary)
        .wrapping(text::Wrapping::None);

    let (sub_str, sub_color) = match props
        .custom_subtitle
        .as_deref()
        .filter(|s| !s.trim().is_empty())
    {
        Some(custom) => (custom.to_string(), with_alpha(palette.coral_bright, 0.90)),
        None => (props.default_subtitle_line(), palette.ink_secondary),
    };

    let mut meta_col = column![title_text].spacing(3).width(Length::Fixed(media_w));
    if !sub_str.is_empty() {
        meta_col = meta_col.push(
            text(sub_str)
                .size(CAPTION_SIZE)
                .color(sub_color)
                .wrapping(text::Wrapping::None),
        );
    }

    let card_body = column![
        media_frame,
        container(meta_col)
            .padding([0, 2])
            .width(Length::Fixed(media_w))
            .clip(true),
    ]
    .spacing(8)
    .width(Length::Fixed(media_w));

    let mut area = mouse_area(card_body);
    if let Some(open_msg) = callbacks.on_open_detail {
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

fn build_video_action_menu<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    props: &VideoCardProps,
    callbacks: &VideoCardCallbacks<Message>,
) -> Element<'a, Message> {
    let mut items = column![].spacing(2).width(Length::Fixed(164.0));

    if let Some(msg) = callbacks.on_play.clone() {
        items = items.push(menu_row(
            palette,
            Icon::Play,
            "播放",
            palette.ink_primary,
            msg,
        ));
    }
    if let Some(msg) = callbacks.on_open_external.clone() {
        items = items.push(menu_row(
            palette,
            Icon::ExternalPlayer,
            "用外部播放器打开",
            palette.ink_primary,
            msg,
        ));
    }
    if props.is_local {
        if let Some(msg) = callbacks.on_reveal.clone() {
            items = items.push(menu_row(
                palette,
                Icon::Folder,
                "在资源管理器中显示",
                palette.ink_primary,
                msg,
            ));
        }
    }

    let has_mid = callbacks.on_analyze.is_some()
        || callbacks.on_toggle_favorite.is_some()
        || callbacks.on_edit_tags.is_some();
    if has_mid {
        items = items.push(rule::horizontal(1).style(hairline_rule(palette)));
    }
    if let Some(msg) = callbacks.on_analyze.clone() {
        items = items.push(menu_row(
            palette,
            Icon::Sparkles,
            "分析视频内容",
            palette.coral_bright,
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
        items = items.push(menu_row(palette, glyph, label, tint, msg));
    }
    if let Some(msg) = callbacks.on_edit_tags.clone() {
        items = items.push(menu_row(
            palette,
            Icon::Tag,
            "编辑标签…",
            palette.ink_primary,
            msg,
        ));
    }
    if let Some(msg) = callbacks.on_trash.clone() {
        items = items.push(rule::horizontal(1).style(hairline_rule(palette)));
        items = items.push(menu_row(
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
                color: Color::from_rgba(0.0, 0.0, 0.0, 0.50),
                offset: Vector::new(0.0, 6.0),
                blur_radius: 18.0,
            },
            ..Default::default()
        })
        .into()
}

fn menu_row<'a, Message: Clone + 'a>(
    palette: CinemaPalette,
    glyph: Icon,
    label: &'a str,
    tint: Color,
    msg: Message,
) -> Element<'a, Message> {
    button(
        row![
            icon(glyph, 12.0, tint),
            text(label).size(12.0).color(tint),
        ]
        .spacing(8)
        .align_y(Alignment::Center),
    )
    .width(Length::Fill)
    .padding([5, 8])
    .style(subtle_button(palette, false))
    .on_press(msg)
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_props() -> VideoCardProps {
        VideoCardProps {
            id: 42,
            title: "Blade.Runner.2049.mkv".to_string(),
            year: Some(2017),
            duration: 9840.0,
            watch_position: 1200.0,
            width: 3840,
            height: 2160,
            size_bytes: 4 * 1024 * 1024 * 1024,
            rating: 8.6,
            is_watched: false,
            is_favorite: true,
            resumable: false,
            tags: vec![
                VideoCardTag {
                    name: "低清".to_string(),
                    color: None,
                },
                VideoCardTag {
                    name: "科幻".to_string(),
                    color: Some("#38BDF8".to_string()),
                },
                VideoCardTag {
                    name: "赛博朋克".to_string(),
                    color: None,
                },
                VideoCardTag {
                    name: "第三标签".to_string(),
                    color: None,
                },
            ],
            custom_subtitle: None,
            thumb: None,
            aspect: VideoCardAspect::Landscape16x9,
            card_width: 274.0,
            is_local: true,
            hovered: false,
            menu_open: false,
        }
    }

    #[test]
    fn video_card_props_helpers_match_starveil_rules() {
        let mut p = sample_props();
        assert_eq!(p.effective_title(), "Blade.Runner.2049");
        assert!(p.is_resumable());
        assert!((p.progress_ratio() - (1200.0 / 9840.0)).abs() < 1e-4);
        assert_eq!(p.media_height(), 154.0);
        // Filters "低清" and shows at most 2 tags
        assert_eq!(p.default_subtitle_line(), "2017 · 科幻 · 赛博朋克");

        // Fallback to size when no clean display tags remain
        p.tags = vec![VideoCardTag {
            name: "低清".to_string(),
            color: None,
        }];
        assert_eq!(p.default_subtitle_line(), "2017 · 4.00 GB");

        // Watched video is never resumable
        p.is_watched = true;
        assert!(!p.is_resumable());

        // Poster 2:3 height
        p.aspect = VideoCardAspect::Poster2x3;
        assert_eq!(p.media_height(), 411.0);

        // Empty title fallback
        p.title = "   ".to_string();
        assert_eq!(p.effective_title(), "视频 #42");
    }
}
