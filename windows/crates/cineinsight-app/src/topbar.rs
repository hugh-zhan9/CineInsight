//! STARVEIL 54px Frameless Top Navigation Bar + Windows Native Caption Controls
//! (Minimize / Maximize-Restore / Close-to-Tray) + atomic `ChromeHitTestState` sync for
//! Windows 11 Snap Layouts (`HTMAXBUTTON`) and Aero Snap (`HTCAPTION`).

use cineinsight_core::AppearanceMode;
use cineinsight_ui::{
    font_bold, font_medium, font_semibold, ghost_icon_button, hero_top_vignette, icon, icon_native,
    pill_button, rgba_hex, window_caption_button, with_alpha, AppSection, CinemaPalette, Icon,
    OverlayKind, RADIUS_PILL, TOP_BAR_HEIGHT,
};
use cineinsight_win_sys::{ChromeHitTestState, DaemonState, HitRect};
use iced::border::Border;
use iced::widget::{button, column, container, mouse_area, row, space, stack, text, tooltip};
use iced::{Alignment, Background, Color, Element, Length, Padding, Size};

pub const CAPTION_BUTTON_WIDTH: f32 = 46.0;
pub const CAPTION_BUTTON_HEIGHT: f32 = 38.0;
pub const CAPTION_GROUP_WIDTH: f32 = CAPTION_BUTTON_WIDTH * 3.0; // 138px
const LEFT_TABS_WIDTH_BRAND: f32 = 528.0;
const LEFT_TABS_WIDTH_BACK: f32 = 472.0;
const RIGHT_UTILITY_GROUP_WIDTH: f32 = 264.0;

#[derive(Debug, Clone)]
pub enum TopBarMessage {
    SelectSection(AppSection),
    CloseDetail,
    ToggleOverlay(OverlayKind),
    ToggleAppearance,
    DragWindow,
    MinimizeWindow,
    ToggleMaximizeWindow,
    CloseToTray,
}

#[derive(Debug, Clone, Copy)]
pub struct TopBarProps<'a> {
    pub selected_section: AppSection,
    pub has_active_detail: bool,
    pub appearance_mode: AppearanceMode,
    pub is_connected: bool,
    pub daemon_state: &'a DaemonState,
    pub active_task_count: usize,
    pub pending_inbox_count: usize,
    pub is_maximized: bool,
    pub is_fullscreen: bool,
}

/// Synchronizes `ChromeHitTestState` (read wait-free by Win32 `WM_NCHITTEST`) with current
/// window dimensions, DPI scale factor, and top-bar geometry so:
/// - Hovering the Maximize button triggers native Windows 11 Snap Layouts (`HTMAXBUTTON`)
/// - Dragging the empty top-bar region triggers native Aero Snap (`HTCAPTION`)
/// - Interactive tabs, utility icons, Minimize, and Close remain clickable (`HTCLIENT`)
pub fn update_chrome_hit_test(
    window_size: Size,
    scale_factor: f32,
    is_maximized: bool,
    is_fullscreen: bool,
    has_active_detail: bool,
    chrome: &ChromeHitTestState,
) {
    let scale = if scale_factor.is_finite() && scale_factor > 0.25 {
        scale_factor
    } else {
        1.0
    };
    let win_w = (window_size.width * scale).round() as i32;
    let topbar_h = (TOP_BAR_HEIGHT * scale).round() as i32;
    let border_px = if is_maximized {
        0
    } else {
        (8.0 * scale).round() as i32
    };
    let btn_w = (CAPTION_BUTTON_WIDTH * scale).round() as i32;
    let btn_h = (CAPTION_BUTTON_HEIGHT * scale).round().min(topbar_h as f32) as i32;

    // Far-right caption buttons: [Min][Max][Close]
    let max_left = (win_w - btn_w * 2).max(0);
    let max_right = (win_w - btn_w).max(max_left);
    if is_fullscreen || win_w <= btn_w * 3 {
        chrome.set_max_button_rect(HitRect::default());
    } else {
        chrome.set_max_button_rect(HitRect::new(max_left, 0, max_right, btn_h));
    }

    let left_zone = ((if has_active_detail {
        LEFT_TABS_WIDTH_BACK
    } else {
        LEFT_TABS_WIDTH_BRAND
    }) * scale)
        .round() as i32;
    let right_zone = ((RIGHT_UTILITY_GROUP_WIDTH
        + if is_fullscreen {
            0.0
        } else {
            CAPTION_GROUP_WIDTH
        })
        * scale)
        .round() as i32;
    let drag_left = left_zone.max(border_px);
    let drag_right = (win_w - right_zone).max(drag_left);

    chrome.set_resize_border_px((8.0 * scale).round() as i32);
    chrome.set_caption_drag_strip(topbar_h, drag_left, drag_right);
    chrome.set_fullscreen(is_fullscreen);
}

/// Renders the 54px STARVEIL frameless top navigation bar.
pub fn view_top_bar<'a>(
    palette: CinemaPalette,
    props: TopBarProps<'a>,
) -> Element<'a, TopBarMessage> {
    let on_hero = props.selected_section == AppSection::Home && !props.has_active_detail;
    let active_tab_color = palette.coral_bright;
    let inactive_tab_color = if on_hero {
        rgba_hex(0xFFFFFF, 0.88)
    } else {
        palette.ink_secondary
    };
    let brand_text_color = if on_hero {
        Color::WHITE
    } else {
        palette.ink_primary
    };
    let icon_tint = if on_hero {
        rgba_hex(0xFFFFFF, 0.92)
    } else {
        palette.ink_secondary
    };

    // Left anchor: `< 返回` pill when VideoDetail is open, else Brand Emblem + `析微影策`.
    let left_anchor: Element<'a, TopBarMessage> = if props.has_active_detail {
        button(
            row![
                icon(Icon::ChevronLeft, 13.0, palette.ink_primary),
                text("返回")
                    .size(13.5)
                    .font(font_semibold())
                    .color(palette.ink_primary),
            ]
            .spacing(6)
            .align_y(Alignment::Center),
        )
        .padding([6, 13])
        .on_press(TopBarMessage::CloseDetail)
        .style(pill_button(palette, false))
        .into()
    } else {
        button(
            row![
                icon_native(Icon::BrandMark, 26.0),
                text("析微影策")
                    .size(15.5)
                    .font(font_bold())
                    .color(brand_text_color),
            ]
            .spacing(8)
            .align_y(Alignment::Center),
        )
        .padding([4, 6])
        .on_press(TopBarMessage::SelectSection(AppSection::Home))
        .style(ghost_icon_button(palette, on_hero))
        .into()
    };

    // Primary 6 frameless 2-character tabs with coral underline indicator.
    let mut tabs_row = row![].spacing(22).align_y(Alignment::Center);
    for tab in AppSection::PRIMARY_TOP_TABS {
        let is_selected = props.selected_section == tab && !props.has_active_detail;
        let underline_color = if is_selected {
            active_tab_color
        } else {
            Color::TRANSPARENT
        };
        let label_font = if is_selected {
            font_semibold()
        } else {
            font_medium()
        };
        let tab_btn = button(
            column![
                text(tab.title())
                    .size(14.5)
                    .font(label_font)
                    .color(if is_selected {
                        active_tab_color
                    } else {
                        inactive_tab_color
                    }),
                container(space::horizontal())
                    .width(Length::Fixed(22.0))
                    .height(Length::Fixed(2.5))
                    .style(move |_| container::Style {
                        background: Some(Background::Color(underline_color)),
                        border: Border {
                            radius: RADIUS_PILL.into(),
                            ..Default::default()
                        },
                        ..Default::default()
                    }),
            ]
            .spacing(5)
            .align_x(Alignment::Center),
        )
        .padding(Padding {
            top: 8.0,
            right: 4.0,
            bottom: 4.0,
            left: 4.0,
        })
        .on_press(TopBarMessage::SelectSection(tab))
        .style(move |_, _| button::Style {
            background: None,
            text_color: if is_selected {
                active_tab_color
            } else {
                inactive_tab_color
            },
            ..Default::default()
        });
        tabs_row = tabs_row.push(tab_btn);
    }

    // Draggable center region (also supports double-click maximize on all platforms).
    let drag_strip: Element<'a, TopBarMessage> = mouse_area(
        space::horizontal()
            .width(Length::Fill)
            .height(Length::Fixed(TOP_BAR_HEIGHT)),
    )
    .on_press(TopBarMessage::DragWindow)
    .on_double_click(TopBarMessage::ToggleMaximizeWindow)
    .into();

    // 6 STARVEIL utility icons
    let status_dot_color = if props.is_connected {
        palette.emerald
    } else if matches!(
        props.daemon_state,
        DaemonState::Checking | DaemonState::Starting
    ) {
        palette.coral_bright
    } else {
        palette.crimson
    };

    let inbox_tint = if props.selected_section == AppSection::InboxTasks && !props.has_active_detail
    {
        active_tab_color
    } else {
        icon_tint
    };

    let search_btn = header_icon_button(
        palette,
        on_hero,
        Icon::Search,
        icon_tint,
        false,
        "快速搜索 (Ctrl+F)",
        TopBarMessage::ToggleOverlay(OverlayKind::QuickSearch),
    );
    let inbox_tip = if props.pending_inbox_count > 0 {
        format!("AI 整理台（{} 项待审标签）", props.pending_inbox_count)
    } else {
        "AI 整理台与废纸篓 (Ctrl+7)".to_string()
    };
    let inbox_btn = header_icon_button(
        palette,
        on_hero,
        Icon::Sparkles,
        inbox_tint,
        props.pending_inbox_count > 0,
        inbox_tip,
        TopBarMessage::SelectSection(AppSection::InboxTasks),
    );
    let mobile_btn = header_icon_button(
        palette,
        on_hero,
        Icon::Smartphone,
        icon_tint,
        false,
        "手机扫码连接 (:18445)",
        TopBarMessage::ToggleOverlay(OverlayKind::MobilePairing),
    );
    let theme_btn = header_icon_button(
        palette,
        on_hero,
        if props.appearance_mode == AppearanceMode::Dark {
            Icon::Sun
        } else {
            Icon::Moon
        },
        icon_tint,
        false,
        if props.appearance_mode == AppearanceMode::Dark {
            "切换为浅色外观 (Ctrl+Shift+L)"
        } else {
            "切换为深色影院外观 (Ctrl+Shift+L)"
        },
        TopBarMessage::ToggleAppearance,
    );
    let tasks_tip = if props.active_task_count > 0 {
        format!("后台任务运行中（{}）", props.active_task_count)
    } else {
        "任务与快速扫描 (Ctrl+Shift+S)".to_string()
    };
    let tasks_btn = header_icon_button(
        palette,
        on_hero,
        Icon::Bell,
        icon_tint,
        props.active_task_count > 0,
        tasks_tip,
        TopBarMessage::ToggleOverlay(OverlayKind::QuickTasks),
    );

    // 6. Settings & Server Switcher circular badge + status dot
    let server_circle_bg = if on_hero {
        rgba_hex(0xFFFFFF, 0.14)
    } else {
        palette.surface_elevated
    };
    let server_icon_color = if on_hero {
        Color::WHITE
    } else {
        palette.ink_primary
    };
    let server_badge = stack![
        container(icon(Icon::Sliders, 13.0, server_icon_color))
            .width(Length::Fixed(28.0))
            .height(Length::Fixed(28.0))
            .center_x(Length::Fixed(28.0))
            .center_y(Length::Fixed(28.0))
            .style(move |_| container::Style {
                background: Some(Background::Color(server_circle_bg)),
                border: Border {
                    radius: RADIUS_PILL.into(),
                    ..Default::default()
                },
                ..Default::default()
            }),
        container(
            container(space::horizontal())
                .width(Length::Fixed(8.0))
                .height(Length::Fixed(8.0))
                .style(move |_| container::Style {
                    background: Some(Background::Color(status_dot_color)),
                    border: Border {
                        color: palette.canvas,
                        width: 1.5,
                        radius: RADIUS_PILL.into(),
                    },
                    ..Default::default()
                })
        )
        .width(Length::Fixed(28.0))
        .height(Length::Fixed(28.0))
        .align_x(iced::alignment::Horizontal::Right)
        .align_y(iced::alignment::Vertical::Bottom),
    ];
    let server_btn = tooltip(
        button(server_badge)
            .padding(2)
            .on_press(TopBarMessage::ToggleOverlay(OverlayKind::ServerSwitcher))
            .style(move |_, _| button::Style {
                background: None,
                ..Default::default()
            }),
        container(
            text("设置 (Ctrl+,) 与服务器切换")
                .size(11.5)
                .color(palette.ink_primary),
        )
        .padding([4, 8])
        .style(move |_| container::Style {
            background: Some(Background::Color(palette.surface_elevated)),
            border: Border {
                color: palette.hairline_bright,
                width: 1.0,
                radius: 6.0.into(),
            },
            ..Default::default()
        }),
        tooltip::Position::Bottom,
    );

    let utility_row = row![
        search_btn,
        inbox_btn,
        mobile_btn,
        theme_btn,
        tasks_btn,
        server_btn,
    ]
    .spacing(5)
    .align_y(Alignment::Center);

    let utility_cluster: Element<'a, TopBarMessage> = if on_hero {
        container(utility_row)
            .padding([3, 8])
            .style(move |_| container::Style {
                background: Some(Background::Color(rgba_hex(0x000000, 0.30))),
                border: Border {
                    color: rgba_hex(0xFFFFFF, 0.11),
                    width: 0.8,
                    radius: RADIUS_PILL.into(),
                },
                ..Default::default()
            })
            .into()
    } else {
        utility_row.into()
    };

    // Windows caption controls (Min / Max-Restore / Close-to-tray), hidden in fullscreen.
    let mut bar_row = row![
        space::horizontal().width(Length::Fixed(16.0)),
        left_anchor,
        space::horizontal().width(Length::Fixed(24.0)),
        tabs_row,
        drag_strip,
        utility_cluster,
    ]
    .align_y(Alignment::Center)
    .width(Length::Fill)
    .height(Length::Fixed(TOP_BAR_HEIGHT));

    if props.is_fullscreen {
        bar_row = bar_row.push(space::horizontal().width(Length::Fixed(16.0)));
    } else {
        let cap_color = if on_hero {
            Color::WHITE
        } else {
            palette.ink_primary
        };
        let caption_controls = row![
            caption_btn(
                palette,
                on_hero,
                false,
                Icon::WinMinimize,
                cap_color,
                TopBarMessage::MinimizeWindow,
            ),
            caption_btn(
                palette,
                on_hero,
                false,
                if props.is_maximized {
                    Icon::WinRestore
                } else {
                    Icon::WinMaximize
                },
                cap_color,
                TopBarMessage::ToggleMaximizeWindow,
            ),
            caption_btn(
                palette,
                on_hero,
                true,
                Icon::WinClose,
                cap_color,
                TopBarMessage::CloseToTray,
            ),
        ]
        .spacing(0)
        .align_y(Alignment::Start);

        bar_row = bar_row
            .push(space::horizontal().width(Length::Fixed(10.0)))
            .push(
                container(caption_controls)
                    .height(Length::Fixed(TOP_BAR_HEIGHT))
                    .align_y(iced::alignment::Vertical::Top),
            );
    }

    if on_hero {
        stack![
            container(space::horizontal())
                .width(Length::Fill)
                .height(Length::Fixed(112.0))
                .style(|_| container::Style {
                    background: Some(Background::Gradient(hero_top_vignette())),
                    ..Default::default()
                }),
            container(bar_row)
                .width(Length::Fill)
                .height(Length::Fixed(TOP_BAR_HEIGHT)),
        ]
        .width(Length::Fill)
        .into()
    } else {
        column![
            container(bar_row)
                .width(Length::Fill)
                .height(Length::Fixed(TOP_BAR_HEIGHT - 1.0))
                .style(move |_| container::Style {
                    background: Some(Background::Color(with_alpha(palette.canvas, 0.92))),
                    ..Default::default()
                }),
            container(space::horizontal())
                .width(Length::Fill)
                .height(Length::Fixed(1.0))
                .style(move |_| container::Style {
                    background: Some(Background::Color(palette.hairline)),
                    ..Default::default()
                }),
        ]
        .width(Length::Fill)
        .into()
    }
}

fn header_icon_button<'a>(
    palette: CinemaPalette,
    on_hero: bool,
    glyph: Icon,
    tint: Color,
    badge_dot: bool,
    tip: impl Into<String>,
    on_press: TopBarMessage,
) -> Element<'a, TopBarMessage> {
    let content: Element<'a, TopBarMessage> = if badge_dot {
        stack![
            container(icon(glyph, 15.0, tint))
                .width(Length::Fixed(32.0))
                .height(Length::Fixed(32.0))
                .center_x(Length::Fixed(32.0))
                .center_y(Length::Fixed(32.0)),
            container(
                container(space::horizontal())
                    .width(Length::Fixed(7.0))
                    .height(Length::Fixed(7.0))
                    .style(move |_| container::Style {
                        background: Some(Background::Color(palette.coral_bright)),
                        border: Border {
                            radius: RADIUS_PILL.into(),
                            ..Default::default()
                        },
                        ..Default::default()
                    })
            )
            .width(Length::Fixed(32.0))
            .height(Length::Fixed(32.0))
            .padding(Padding {
                top: 5.0,
                right: 5.0,
                bottom: 0.0,
                left: 0.0,
            })
            .align_x(iced::alignment::Horizontal::Right)
            .align_y(iced::alignment::Vertical::Top),
        ]
        .into()
    } else {
        container(icon(glyph, 15.0, tint))
            .width(Length::Fixed(32.0))
            .height(Length::Fixed(32.0))
            .center_x(Length::Fixed(32.0))
            .center_y(Length::Fixed(32.0))
            .into()
    };

    let btn = button(content)
        .padding(0)
        .on_press(on_press)
        .style(ghost_icon_button(palette, on_hero));

    let tip_text = tip.into();
    tooltip(
        btn,
        container(text(tip_text).size(11.5).color(palette.ink_primary))
            .padding([4, 8])
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.surface_elevated)),
                border: Border {
                    color: palette.hairline_bright,
                    width: 1.0,
                    radius: 6.0.into(),
                },
                ..Default::default()
            }),
        tooltip::Position::Bottom,
    )
    .into()
}

fn caption_btn<'a>(
    palette: CinemaPalette,
    on_hero: bool,
    is_close: bool,
    glyph: Icon,
    tint: Color,
    on_press: TopBarMessage,
) -> Element<'a, TopBarMessage> {
    button(
        container(icon(glyph, 11.5, tint))
            .width(Length::Fixed(CAPTION_BUTTON_WIDTH))
            .height(Length::Fixed(CAPTION_BUTTON_HEIGHT))
            .center_x(Length::Fixed(CAPTION_BUTTON_WIDTH))
            .center_y(Length::Fixed(CAPTION_BUTTON_HEIGHT)),
    )
    .padding(0)
    .on_press(on_press)
    .style(window_caption_button(palette, on_hero, is_close))
    .into()
}

#[cfg(test)]
mod tests {
    use super::*;
    use cineinsight_win_sys::{compute_hit_test, HitTestZone};

    #[test]
    fn chrome_hit_test_syncs_snap_maximize_and_drag_strip_at_150_dpi() {
        let chrome = ChromeHitTestState::new();
        update_chrome_hit_test(
            Size::new(1400.0, 880.0),
            1.5,
            false,
            false,
            false,
            &chrome,
        );
        let snap = chrome.snapshot();
        // Physical window width = 2100, caption btn = 69px -> MaxButton = [1962..2031, 0..57]
        assert_eq!(snap.max_button, HitRect::new(1962, 0, 2031, 57));
        assert_eq!(
            compute_hit_test(1995, 20, 2100, 1320, false, &snap),
            HitTestZone::MaxButton
        );
        // Empty center drag strip should hit HTCAPTION
        assert_eq!(
            compute_hit_test(1100, 30, 2100, 1320, false, &snap),
            HitTestZone::Caption
        );
        // Left tabs & right utility buttons stay HTCLIENT
        assert_eq!(
            compute_hit_test(300, 30, 2100, 1320, false, &snap),
            HitTestZone::Client
        );
        assert_eq!(
            compute_hit_test(1700, 30, 2100, 1320, false, &snap),
            HitTestZone::Client
        );
        // Close button stays HTCLIENT
        assert_eq!(
            compute_hit_test(2060, 20, 2100, 1320, false, &snap),
            HitTestZone::Client
        );
    }

    #[test]
    fn chrome_hit_test_clears_max_button_in_fullscreen() {
        let chrome = ChromeHitTestState::new();
        update_chrome_hit_test(Size::new(1920.0, 1080.0), 1.0, false, true, false, &chrome);
        let snap = chrome.snapshot();
        assert!(snap.is_fullscreen);
        assert!(snap.max_button.is_empty());
        assert_eq!(
            compute_hit_test(1850, 20, 1920, 1080, false, &snap),
            HitTestZone::Client
        );
    }
}
