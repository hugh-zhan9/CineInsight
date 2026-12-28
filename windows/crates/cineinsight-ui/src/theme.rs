use std::f32::consts::{FRAC_PI_2, FRAC_PI_4, PI};

use cineinsight_core::config::AppearanceMode;
use iced::border::{self, Border};
use iced::font::{Family, Stretch, Style as FontStyle, Weight};
use iced::gradient::{ColorStop, Linear};
use iced::widget::{button, container, progress_bar, rule, scrollable, slider, text_input};
use iced::{Background, Color, Font, Gradient, Radians, Shadow, Theme, Vector};

// MARK: - Radii & Layout Metrics (STARVEIL Frameless Cinema)

pub const RADIUS_SM: f32 = 8.0;
pub const RADIUS_MD: f32 = 12.0;
pub const RADIUS_LG: f32 = 16.0;
pub const RADIUS_XL: f32 = 22.0;
pub const RADIUS_PILL: f32 = 9999.0;

pub const TOP_BAR_HEIGHT: f32 = 54.0;
pub const WINDOW_DEFAULT_WIDTH: f32 = 1400.0;
pub const WINDOW_DEFAULT_HEIGHT: f32 = 880.0;
pub const WINDOW_MIN_WIDTH: f32 = 1060.0;
pub const WINDOW_MIN_HEIGHT: f32 = 700.0;

// Typography sizes (pt/px)
pub const HERO_TITLE_SIZE: f32 = 40.0;
pub const HERO_EMPTY_TITLE_SIZE: f32 = 38.0;
pub const DETAIL_TITLE_SIZE: f32 = 28.0;
pub const SECTION_TITLE_SIZE: f32 = 20.0;
pub const SHEET_TITLE_SIZE: f32 = 18.0;
pub const CARD_TITLE_SIZE: f32 = 13.5;
pub const BODY_SIZE: f32 = 13.5;
pub const METADATA_SIZE: f32 = 12.0;
pub const CAPTION_SIZE: f32 = 11.5;

// MARK: - Hex Color Helpers

/// Constructs an opaque sRGB [`Color`] from a 24-bit `0xRRGGBB` literal.
pub const fn rgb_hex(hex: u32) -> Color {
    let r = ((hex >> 16) & 0xFF) as f32 / 255.0;
    let g = ((hex >> 8) & 0xFF) as f32 / 255.0;
    let b = (hex & 0xFF) as f32 / 255.0;
    Color::from_rgb(r, g, b)
}

/// Constructs an sRGB [`Color`] from a 24-bit `0xRRGGBB` literal and alpha in `0.0..=1.0`.
pub const fn rgba_hex(hex: u32, alpha: f32) -> Color {
    let r = ((hex >> 16) & 0xFF) as f32 / 255.0;
    let g = ((hex >> 8) & 0xFF) as f32 / 255.0;
    let b = (hex & 0xFF) as f32 / 255.0;
    Color::from_rgba(r, g, b, alpha)
}

/// Parses a `#RRGGBB` or `RRGGBB` tag color string, falling back to STARVEIL `sky` (`#38BDF8`).
pub fn parse_hex_color(hex: Option<&str>) -> Color {
    let Some(raw) = hex.map(str::trim).filter(|s| !s.is_empty()) else {
        return CinemaPalette::SKY;
    };
    let cleaned = raw.strip_prefix('#').unwrap_or(raw);
    if cleaned.len() != 6 {
        return CinemaPalette::SKY;
    }
    match u32::from_str_radix(cleaned, 16) {
        Ok(val) => rgb_hex(val),
        Err(_) => CinemaPalette::SKY,
    }
}

/// Returns a copy of `color` with its alpha replaced by `alpha`.
pub const fn with_alpha(color: Color, alpha: f32) -> Color {
    Color { a: alpha, ..color }
}

// MARK: - STARVEIL Palette Tokens (Dark & Light)

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CinemaPalette {
    pub is_dark: bool,

    // Adaptive Surfaces
    pub canvas: Color,
    pub sidebar: Color,
    pub surface: Color,
    pub surface_elevated: Color,
    pub surface_highlight: Color,

    // Adaptive Typography Ink
    pub ink_primary: Color,
    pub ink_secondary: Color,
    pub ink_muted: Color,

    // Borders & Overlays
    pub hairline: Color,
    pub hairline_bright: Color,
    pub amber_border: Color,
    pub glass_tint: Color,

    // Brand & Semantic Accents
    pub coral: Color,
    pub coral_bright: Color,
    pub terracotta: Color,
    pub emerald: Color,
    pub crimson: Color,
    pub sky: Color,

    // Primary CTA Pill (White pill in dark mode, Ink pill in light mode)
    pub primary_button_fill: Color,
    pub primary_button_ink: Color,
}

impl CinemaPalette {
    pub const CORAL: Color = rgb_hex(0xF43F5E);
    pub const CORAL_BRIGHT: Color = rgb_hex(0xFB5678);
    pub const TERRACOTTA: Color = rgb_hex(0xE11D48);
    pub const EMERALD: Color = rgb_hex(0x34D399);
    pub const CRIMSON: Color = rgb_hex(0xEF4444);
    pub const SKY: Color = rgb_hex(0x38BDF8);
    pub const AMBER_BORDER: Color = rgba_hex(0xF43F5E, 0.42);

    /// STARVEIL Cool Graphite-Obsidian Dark Mode.
    pub const DARK: Self = Self {
        is_dark: true,
        canvas: rgb_hex(0x0E1015),
        sidebar: rgba_hex(0x12151B, 0.86),
        surface: rgb_hex(0x161921),
        surface_elevated: rgb_hex(0x1E222C),
        surface_highlight: rgb_hex(0x292E3B),

        ink_primary: rgb_hex(0xF7F9FC),
        ink_secondary: rgb_hex(0x99A3B5),
        ink_muted: rgb_hex(0x677184),

        hairline: rgba_hex(0xFFFFFF, 0.075),
        hairline_bright: rgba_hex(0xFFFFFF, 0.15),
        amber_border: Self::AMBER_BORDER,
        glass_tint: rgba_hex(0x0E1015, 0.82),

        coral: Self::CORAL,
        coral_bright: Self::CORAL_BRIGHT,
        terracotta: Self::TERRACOTTA,
        emerald: Self::EMERALD,
        crimson: Self::CRIMSON,
        sky: Self::SKY,

        primary_button_fill: rgb_hex(0xFFFFFF),
        primary_button_ink: rgb_hex(0x0E1015),
    };

    /// STARVEIL Crisp Alabaster Light Mode.
    pub const LIGHT: Self = Self {
        is_dark: false,
        canvas: rgb_hex(0xF5F6FA),
        sidebar: rgba_hex(0xFFFFFF, 0.86),
        surface: rgb_hex(0xFFFFFF),
        surface_elevated: rgb_hex(0xEFF1F7),
        surface_highlight: rgb_hex(0xE4E7F0),

        ink_primary: rgb_hex(0x0F172A),
        ink_secondary: rgb_hex(0x64748B),
        ink_muted: rgb_hex(0x94A3B8),

        hairline: rgba_hex(0x0F172A, 0.075),
        hairline_bright: rgba_hex(0x0F172A, 0.13),
        amber_border: Self::AMBER_BORDER,
        glass_tint: rgba_hex(0xF5F6FA, 0.82),

        coral: Self::CORAL,
        coral_bright: Self::CORAL_BRIGHT,
        terracotta: Self::TERRACOTTA,
        emerald: Self::EMERALD,
        crimson: Self::CRIMSON,
        sky: Self::SKY,

        primary_button_fill: rgb_hex(0x111725),
        primary_button_ink: rgb_hex(0xFFFFFF),
    };

    pub const fn for_mode(mode: AppearanceMode) -> Self {
        match mode {
            AppearanceMode::Dark => Self::DARK,
            AppearanceMode::Light => Self::LIGHT,
        }
    }

    /// Builds a matching [`iced::Theme`] so built-in controls (pick lists, togglers, radios)
    /// inherit STARVEIL colors automatically.
    pub fn to_iced_theme(&self) -> Theme {
        let name = if self.is_dark {
            "STARVEIL Dark"
        } else {
            "STARVEIL Light"
        };
        Theme::custom(
            name.to_string(),
            iced::theme::Palette {
                background: self.canvas,
                text: self.ink_primary,
                primary: self.coral,
                success: self.emerald,
                warning: self.coral_bright,
                danger: self.crimson,
            },
        )
    }
}

// MARK: - Gradient Helpers (verified against iced_core::Radians::to_distance)
// In Iced 0.14: PI = top->bottom, FRAC_PI_2 = left->right, 3*FRAC_PI_4 = top-left->bottom-right.

/// Bottom scrim melting full-bleed Hero artwork seamlessly into `palette.canvas`.
pub fn hero_bottom_gradient(palette: CinemaPalette) -> Gradient {
    Gradient::Linear(Linear::new(Radians(PI)).add_stops([
        ColorStop {
            offset: 0.0,
            color: Color::TRANSPARENT,
        },
        ColorStop {
            offset: 0.45,
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.18),
        },
        ColorStop {
            offset: 0.84,
            color: with_alpha(palette.canvas, 0.88),
        },
        ColorStop {
            offset: 1.0,
            color: palette.canvas,
        },
    ]))
}

/// Left-to-right readability vignette behind Hero typography.
pub fn hero_leading_gradient() -> Gradient {
    Gradient::Linear(Linear::new(Radians(FRAC_PI_2)).add_stops([
        ColorStop {
            offset: 0.0,
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.76),
        },
        ColorStop {
            offset: 0.42,
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.42),
        },
        ColorStop {
            offset: 0.82,
            color: Color::TRANSPARENT,
        },
    ]))
}

/// Top-to-bottom 112px vignette behind the transparent Home top navigation bar.
pub fn hero_top_vignette() -> Gradient {
    Gradient::Linear(Linear::new(Radians(PI)).add_stops([
        ColorStop {
            offset: 0.0,
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.82),
        },
        ColorStop {
            offset: 0.52,
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.46),
        },
        ColorStop {
            offset: 1.0,
            color: Color::TRANSPARENT,
        },
    ]))
}

/// Subtle bottom scrim for poster/landscape video cards (center transparent -> bottom 72% black).
pub fn card_bottom_scrim() -> Gradient {
    Gradient::Linear(Linear::new(Radians(PI)).add_stops([
        ColorStop {
            offset: 0.0,
            color: Color::TRANSPARENT,
        },
        ColorStop {
            offset: 0.48,
            color: Color::TRANSPARENT,
        },
        ColorStop {
            offset: 1.0,
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.74),
        },
    ]))
}

/// Brand coral-rose gradient (`#FB5678` -> `#F43F5E`, top-leading to bottom-trailing).
pub fn coral_gradient() -> Gradient {
    Gradient::Linear(Linear::new(Radians(3.0 * FRAC_PI_4)).add_stops([
        ColorStop {
            offset: 0.0,
            color: CinemaPalette::CORAL_BRIGHT,
        },
        ColorStop {
            offset: 1.0,
            color: CinemaPalette::CORAL,
        },
    ]))
}

// MARK: - Sans-Serif Typography Helpers (NEVER Serif / Songti!)

#[cfg(target_os = "windows")]
const UI_SANS_FAMILY: Family = Family::Name("Microsoft YaHei UI");

#[cfg(not(target_os = "windows"))]
const UI_SANS_FAMILY: Family = Family::SansSerif;

pub const fn default_font() -> Font {
    Font {
        family: UI_SANS_FAMILY,
        weight: Weight::Normal,
        stretch: Stretch::Normal,
        style: FontStyle::Normal,
    }
}

pub const fn font_regular() -> Font {
    default_font()
}

pub const fn font_medium() -> Font {
    Font {
        weight: Weight::Medium,
        ..default_font()
    }
}

pub const fn font_semibold() -> Font {
    Font {
        weight: Weight::Semibold,
        ..default_font()
    }
}

pub const fn font_bold() -> Font {
    Font {
        weight: Weight::Bold,
        ..default_font()
    }
}

pub const fn font_mono() -> Font {
    Font::MONOSPACE
}

// MARK: - Iced 0.14 Reusable Style Builders

pub fn canvas_container(palette: CinemaPalette) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.canvas)),
        text_color: Some(palette.ink_primary),
        ..Default::default()
    }
}

pub fn card_container(
    palette: CinemaPalette,
    radius: f32,
    hovered: bool,
) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.surface)),
        text_color: Some(palette.ink_primary),
        border: Border {
            color: if hovered {
                palette.hairline_bright
            } else {
                palette.hairline
            },
            width: 1.0,
            radius: radius.into(),
        },
        shadow: if hovered {
            Shadow {
                color: Color::from_rgba(0.0, 0.0, 0.0, 0.24),
                offset: Vector::new(0.0, 6.0),
                blur_radius: 14.0,
            }
        } else {
            Shadow::default()
        },
        ..Default::default()
    }
}

pub fn elevated_container(
    palette: CinemaPalette,
    radius: f32,
) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.surface_elevated)),
        text_color: Some(palette.ink_primary),
        border: Border {
            color: palette.hairline,
            width: 1.0,
            radius: radius.into(),
        },
        ..Default::default()
    }
}

pub fn surface_container(
    palette: CinemaPalette,
    radius: f32,
) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.surface)),
        text_color: Some(palette.ink_primary),
        border: Border {
            color: palette.hairline,
            width: 1.0,
            radius: radius.into(),
        },
        ..Default::default()
    }
}

pub fn sidebar_container(palette: CinemaPalette) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.sidebar)),
        text_color: Some(palette.ink_primary),
        ..Default::default()
    }
}

pub fn popover_container(palette: CinemaPalette) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.surface)),
        text_color: Some(palette.ink_primary),
        border: Border {
            color: palette.hairline_bright,
            width: 1.0,
            radius: RADIUS_MD.into(),
        },
        shadow: Shadow {
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.42),
            offset: Vector::new(0.0, 10.0),
            blur_radius: 24.0,
        },
        ..Default::default()
    }
}

pub fn modal_container(palette: CinemaPalette) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.surface)),
        text_color: Some(palette.ink_primary),
        border: Border {
            color: palette.hairline_bright,
            width: 1.0,
            radius: RADIUS_LG.into(),
        },
        shadow: Shadow {
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.55),
            offset: Vector::new(0.0, 14.0),
            blur_radius: 32.0,
        },
        ..Default::default()
    }
}

pub fn meta_badge_container(highlighted: bool) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(Color::from_rgba(0.0, 0.0, 0.0, 0.64))),
        text_color: Some(if highlighted {
            CinemaPalette::CORAL_BRIGHT
        } else {
            Color::WHITE
        }),
        border: Border {
            color: if highlighted {
                with_alpha(CinemaPalette::CORAL, 0.45)
            } else {
                rgba_hex(0xFFFFFF, 0.14)
            },
            width: 0.8,
            radius: 5.0.into(),
        },
        ..Default::default()
    }
}

pub fn rating_badge_container(palette: CinemaPalette) -> impl Fn(&Theme) -> container::Style {
    move |_| container::Style {
        background: Some(Background::Color(palette.coral)),
        text_color: Some(Color::WHITE),
        border: Border {
            color: Color::TRANSPARENT,
            width: 0.0,
            radius: 5.0.into(),
        },
        ..Default::default()
    }
}

pub fn hairline_rule(palette: CinemaPalette) -> impl Fn(&Theme) -> rule::Style {
    move |_| rule::Style {
        color: palette.hairline,
        radius: 0.0.into(),
        fill_mode: rule::FillMode::Full,
        snap: true,
    }
}

/// Filter/tab capsule pill button: `active` uses `primary_button_fill`/`ink`, inactive uses `surface_elevated`.
pub fn pill_button(
    palette: CinemaPalette,
    active: bool,
) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let (bg, fg, border_color) = if active {
            let fill = match status {
                button::Status::Hovered => with_alpha(palette.primary_button_fill, 0.92),
                button::Status::Pressed => with_alpha(palette.primary_button_fill, 0.84),
                button::Status::Disabled => with_alpha(palette.primary_button_fill, 0.45),
                button::Status::Active => palette.primary_button_fill,
            };
            (fill, palette.primary_button_ink, Color::TRANSPARENT)
        } else {
            let fill = match status {
                button::Status::Hovered => palette.surface_highlight,
                button::Status::Pressed => palette.surface_elevated,
                button::Status::Disabled => with_alpha(palette.surface_elevated, 0.5),
                button::Status::Active => palette.surface_elevated,
            };
            let text = if matches!(status, button::Status::Disabled) {
                palette.ink_muted
            } else {
                palette.ink_primary
            };
            (fill, text, palette.hairline)
        };

        button::Style {
            background: Some(Background::Color(bg)),
            text_color: fg,
            border: Border {
                color: border_color,
                width: if active { 0.0 } else { 1.0 },
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    }
}

/// Soft coral-tinted pill button (used for Explore scope pills, Watchlist categories, chart mark toggles).
pub fn coral_pill_button(
    palette: CinemaPalette,
    active: bool,
) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        if active {
            let bg = match status {
                button::Status::Hovered => palette.coral_bright,
                button::Status::Pressed => palette.terracotta,
                button::Status::Disabled => with_alpha(palette.coral, 0.45),
                button::Status::Active => palette.coral,
            };
            button::Style {
                background: Some(Background::Color(bg)),
                text_color: Color::WHITE,
                border: Border {
                    color: palette.coral,
                    width: 1.0,
                    radius: RADIUS_PILL.into(),
                },
                ..Default::default()
            }
        } else {
            let bg = match status {
                button::Status::Hovered => palette.surface_highlight,
                _ => palette.surface_elevated,
            };
            button::Style {
                background: Some(Background::Color(bg)),
                text_color: palette.ink_secondary,
                border: Border {
                    color: palette.hairline,
                    width: 1.0,
                    radius: RADIUS_PILL.into(),
                },
                ..Default::default()
            }
        }
    }
}

/// High-contrast primary CTA pill (Pure White in Dark mode, Deep Ink in Light mode).
pub fn primary_cta_button(
    palette: CinemaPalette,
) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let bg = match status {
            button::Status::Hovered => with_alpha(palette.primary_button_fill, 0.90),
            button::Status::Pressed => with_alpha(palette.primary_button_fill, 0.80),
            button::Status::Disabled => with_alpha(palette.primary_button_fill, 0.40),
            button::Status::Active => palette.primary_button_fill,
        };
        button::Style {
            background: Some(Background::Color(bg)),
            text_color: palette.primary_button_ink,
            border: Border {
                color: Color::TRANSPARENT,
                width: 0.0,
                radius: RADIUS_PILL.into(),
            },
            shadow: Shadow {
                color: Color::from_rgba(0.0, 0.0, 0.0, 0.25),
                offset: Vector::new(0.0, 4.0),
                blur_radius: 12.0,
            },
            ..Default::default()
        }
    }
}

/// Brand coral gradient CTA pill (`#FB5678` -> `#F43F5E`, crisp white label).
pub fn coral_cta_button(palette: CinemaPalette) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let background = match status {
            button::Status::Active => Some(Background::Gradient(coral_gradient())),
            button::Status::Hovered => Some(Background::Color(palette.coral_bright)),
            button::Status::Pressed => Some(Background::Color(palette.terracotta)),
            button::Status::Disabled => Some(Background::Color(palette.surface_highlight)),
        };
        let text_color = if matches!(status, button::Status::Disabled) {
            palette.ink_muted
        } else {
            Color::WHITE
        };
        button::Style {
            background,
            text_color,
            border: Border {
                color: Color::TRANSPARENT,
                width: 0.0,
                radius: RADIUS_PILL.into(),
            },
            shadow: if matches!(status, button::Status::Disabled) {
                Shadow::default()
            } else {
                Shadow {
                    color: with_alpha(palette.coral, 0.30),
                    offset: Vector::new(0.0, 3.0),
                    blur_radius: 10.0,
                }
            },
            ..Default::default()
        }
    }
}

/// Frosted white translucent pill for Hero secondary buttons ("影片详情 ↗", circular Heart/External).
pub fn frosted_hero_button() -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let alpha = match status {
            button::Status::Hovered => 0.24,
            button::Status::Pressed => 0.12,
            button::Status::Disabled => 0.08,
            button::Status::Active => 0.16,
        };
        button::Style {
            background: Some(Background::Color(Color::from_rgba(1.0, 1.0, 1.0, alpha))),
            text_color: Color::WHITE,
            border: Border {
                color: Color::from_rgba(1.0, 1.0, 1.0, 0.14),
                width: 0.8,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    }
}

/// Minimalist frameless icon button for top bar & toolbars (transparent idle, soft circle on hover).
pub fn ghost_icon_button(
    palette: CinemaPalette,
    on_hero: bool,
) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let bg = match status {
            button::Status::Hovered => Some(Background::Color(if on_hero || palette.is_dark {
                rgba_hex(0xFFFFFF, 0.12)
            } else {
                rgba_hex(0x0F172A, 0.08)
            })),
            button::Status::Pressed => Some(Background::Color(if on_hero || palette.is_dark {
                rgba_hex(0xFFFFFF, 0.18)
            } else {
                rgba_hex(0x0F172A, 0.14)
            })),
            _ => None,
        };
        let fg = match status {
            button::Status::Hovered | button::Status::Pressed => {
                if on_hero {
                    Color::WHITE
                } else {
                    palette.ink_primary
                }
            }
            button::Status::Disabled => palette.ink_muted,
            button::Status::Active => {
                if on_hero {
                    Color::from_rgba(1.0, 1.0, 1.0, 0.92)
                } else {
                    palette.ink_secondary
                }
            }
        };
        button::Style {
            background: bg,
            text_color: fg,
            border: Border {
                color: Color::TRANSPARENT,
                width: 0.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    }
}

/// Native Windows 11 frameless caption button (Minimize / Maximize / Restore / Close).
pub fn window_caption_button(
    palette: CinemaPalette,
    on_hero: bool,
    is_close: bool,
) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let bg = match status {
            button::Status::Hovered => Some(Background::Color(if is_close {
                rgb_hex(0xE81123)
            } else if on_hero || palette.is_dark {
                rgba_hex(0xFFFFFF, 0.10)
            } else {
                rgba_hex(0x0F172A, 0.08)
            })),
            button::Status::Pressed => Some(Background::Color(if is_close {
                rgb_hex(0xC50F1F)
            } else if on_hero || palette.is_dark {
                rgba_hex(0xFFFFFF, 0.16)
            } else {
                rgba_hex(0x0F172A, 0.14)
            })),
            _ => None,
        };
        let fg = if is_close && matches!(status, button::Status::Hovered | button::Status::Pressed)
        {
            Color::WHITE
        } else if on_hero {
            Color::from_rgba(1.0, 1.0, 1.0, 0.92)
        } else {
            palette.ink_primary
        };
        button::Style {
            background: bg,
            text_color: fg,
            border: Border::default(),
            ..Default::default()
        }
    }
}

/// Destructive crimson-tinted button ("移入系统废纸篓", "取消", "移除").
pub fn danger_button(palette: CinemaPalette) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let (bg, fg) = match status {
            button::Status::Hovered => (palette.crimson, Color::WHITE),
            button::Status::Pressed => (rgba_hex(0xDC2626, 1.0), Color::WHITE),
            button::Status::Disabled => (
                with_alpha(palette.crimson, 0.08),
                with_alpha(palette.crimson, 0.45),
            ),
            button::Status::Active => (with_alpha(palette.crimson, 0.13), palette.crimson),
        };
        button::Style {
            background: Some(Background::Color(bg)),
            text_color: fg,
            border: Border {
                color: with_alpha(palette.crimson, 0.30),
                width: 1.0,
                radius: RADIUS_PILL.into(),
            },
            ..Default::default()
        }
    }
}

/// Subtle rounded rectangular button (for menu items, list rows, popover items).
pub fn subtle_button(
    palette: CinemaPalette,
    selected: bool,
) -> impl Fn(&Theme, button::Status) -> button::Style {
    move |_, status| {
        let bg = match status {
            button::Status::Hovered => Some(Background::Color(palette.surface_highlight)),
            button::Status::Pressed => Some(Background::Color(palette.surface_elevated)),
            _ if selected => Some(Background::Color(palette.surface_elevated)),
            _ => None,
        };
        button::Style {
            background: bg,
            text_color: palette.ink_primary,
            border: Border {
                color: if selected {
                    palette.amber_border
                } else {
                    Color::TRANSPARENT
                },
                width: if selected { 1.0 } else { 0.0 },
                radius: RADIUS_SM.into(),
            },
            ..Default::default()
        }
    }
}

/// Standard rounded STARVEIL text input style (`RADIUS_SM`).
pub fn text_input_style(
    palette: CinemaPalette,
) -> impl Fn(&Theme, text_input::Status) -> text_input::Style {
    text_input_with_radius(palette, RADIUS_SM)
}

/// Capsule STARVEIL search/composer input style (`RADIUS_PILL`).
pub fn capsule_text_input_style(
    palette: CinemaPalette,
) -> impl Fn(&Theme, text_input::Status) -> text_input::Style {
    text_input_with_radius(palette, RADIUS_PILL)
}

fn text_input_with_radius(
    palette: CinemaPalette,
    radius: f32,
) -> impl Fn(&Theme, text_input::Status) -> text_input::Style {
    move |_, status| {
        let border_color = match status {
            text_input::Status::Focused { .. } => palette.amber_border,
            text_input::Status::Hovered => palette.hairline_bright,
            text_input::Status::Active => palette.hairline,
            text_input::Status::Disabled => with_alpha(palette.hairline, 0.5),
        };
        text_input::Style {
            background: Background::Color(palette.surface_elevated),
            border: Border {
                color: border_color,
                width: 1.0,
                radius: radius.into(),
            },
            icon: palette.ink_muted,
            placeholder: palette.ink_muted,
            value: if matches!(status, text_input::Status::Disabled) {
                palette.ink_muted
            } else {
                palette.ink_primary
            },
            selection: with_alpha(palette.coral, 0.32),
        }
    }
}

/// Slim STARVEIL scrollable style with subtle translucent scrollbars.
pub fn scrollable_style(
    palette: CinemaPalette,
) -> impl Fn(&Theme, scrollable::Status) -> scrollable::Style {
    move |_, status| {
        let idle_scroller = if palette.is_dark {
            rgba_hex(0xFFFFFF, 0.16)
        } else {
            rgba_hex(0x0F172A, 0.18)
        };
        let hover_scroller = if palette.is_dark {
            rgba_hex(0xFFFFFF, 0.30)
        } else {
            rgba_hex(0x0F172A, 0.34)
        };

        let make_rail = |color: Color| scrollable::Rail {
            background: None,
            border: border::rounded(4),
            scroller: scrollable::Scroller {
                background: Background::Color(color),
                border: border::rounded(4),
            },
        };

        let (v_color, h_color) = match status {
            scrollable::Status::Active { .. } => (idle_scroller, idle_scroller),
            scrollable::Status::Hovered {
                is_horizontal_scrollbar_hovered,
                is_vertical_scrollbar_hovered,
                ..
            } => (
                if is_vertical_scrollbar_hovered {
                    hover_scroller
                } else {
                    idle_scroller
                },
                if is_horizontal_scrollbar_hovered {
                    hover_scroller
                } else {
                    idle_scroller
                },
            ),
            scrollable::Status::Dragged {
                is_horizontal_scrollbar_dragged,
                is_vertical_scrollbar_dragged,
                ..
            } => (
                if is_vertical_scrollbar_dragged {
                    palette.coral
                } else {
                    idle_scroller
                },
                if is_horizontal_scrollbar_dragged {
                    palette.coral
                } else {
                    idle_scroller
                },
            ),
        };

        scrollable::Style {
            container: container::Style::default(),
            vertical_rail: make_rail(v_color),
            horizontal_rail: make_rail(h_color),
            gap: None,
            auto_scroll: scrollable::AutoScroll {
                background: Background::Color(with_alpha(palette.surface_elevated, 0.92)),
                border: Border {
                    color: palette.hairline_bright,
                    width: 1.0,
                    radius: RADIUS_PILL.into(),
                },
                shadow: Shadow {
                    color: Color::from_rgba(0.0, 0.0, 0.0, 0.35),
                    offset: Vector::ZERO,
                    blur_radius: 6.0,
                },
                icon: palette.ink_primary,
            },
        }
    }
}

/// Cinema scrub/volume slider style (`accent` is `palette.coral` for timeline, `Color::WHITE` for volume).
pub fn slider_style(
    palette: CinemaPalette,
    accent: Color,
) -> impl Fn(&Theme, slider::Status) -> slider::Style {
    move |_, status| {
        let active_color = match status {
            slider::Status::Hovered | slider::Status::Dragged => {
                if accent == palette.coral {
                    palette.coral_bright
                } else {
                    accent
                }
            }
            slider::Status::Active => accent,
        };
        let handle_radius = match status {
            slider::Status::Active => 5.5,
            slider::Status::Hovered | slider::Status::Dragged => 7.0,
        };
        slider::Style {
            rail: slider::Rail {
                backgrounds: (
                    Background::Color(active_color),
                    Background::Color(Color::from_rgba(1.0, 1.0, 1.0, 0.22)),
                ),
                width: 4.0,
                border: border::rounded(2),
            },
            handle: slider::Handle {
                shape: slider::HandleShape::Circle {
                    radius: handle_radius,
                },
                background: Background::Color(Color::WHITE),
                border_width: 1.5,
                border_color: active_color,
            },
        }
    }
}

/// Sleek STARVEIL capsule progress bar (translucent track + coral-rose gradient fill).
pub fn progress_bar_style(palette: CinemaPalette) -> impl Fn(&Theme) -> progress_bar::Style {
    move |_| progress_bar::Style {
        background: Background::Color(if palette.is_dark {
            rgba_hex(0xFFFFFF, 0.18)
        } else {
            rgba_hex(0x0F172A, 0.12)
        }),
        bar: Background::Gradient(coral_gradient()),
        border: border::rounded(RADIUS_PILL),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_color_hex(c: Color, expected_hex: u32, expected_alpha: f32) {
        let er = ((expected_hex >> 16) & 0xFF) as f32 / 255.0;
        let eg = ((expected_hex >> 8) & 0xFF) as f32 / 255.0;
        let eb = (expected_hex & 0xFF) as f32 / 255.0;
        assert!(
            (c.r - er).abs() < 1e-4
                && (c.g - eg).abs() < 1e-4
                && (c.b - eb).abs() < 1e-4
                && (c.a - expected_alpha).abs() < 1e-4,
            "color mismatch: got {:?}, expected #{:06X} alpha {}",
            c,
            expected_hex,
            expected_alpha
        );
    }

    #[test]
    fn dark_palette_matches_starveil_spec() {
        let p = CinemaPalette::for_mode(AppearanceMode::Dark);
        assert!(p.is_dark);
        assert_color_hex(p.canvas, 0x0E1015, 1.0);
        assert_color_hex(p.sidebar, 0x12151B, 0.86);
        assert_color_hex(p.surface, 0x161921, 1.0);
        assert_color_hex(p.surface_elevated, 0x1E222C, 1.0);
        assert_color_hex(p.surface_highlight, 0x292E3B, 1.0);
        assert_color_hex(p.ink_primary, 0xF7F9FC, 1.0);
        assert_color_hex(p.ink_secondary, 0x99A3B5, 1.0);
        assert_color_hex(p.ink_muted, 0x677184, 1.0);
        assert_color_hex(p.hairline, 0xFFFFFF, 0.075);
        assert_color_hex(p.hairline_bright, 0xFFFFFF, 0.15);
        assert_color_hex(p.coral, 0xF43F5E, 1.0);
        assert_color_hex(p.coral_bright, 0xFB5678, 1.0);
        assert_color_hex(p.terracotta, 0xE11D48, 1.0);
        assert_color_hex(p.amber_border, 0xF43F5E, 0.42);
        assert_color_hex(p.primary_button_fill, 0xFFFFFF, 1.0);
        assert_color_hex(p.primary_button_ink, 0x0E1015, 1.0);
        assert_color_hex(p.emerald, 0x34D399, 1.0);
        assert_color_hex(p.crimson, 0xEF4444, 1.0);
        assert_color_hex(p.sky, 0x38BDF8, 1.0);
        assert_color_hex(p.glass_tint, 0x0E1015, 0.82);
    }

    #[test]
    fn light_palette_matches_starveil_spec() {
        let p = CinemaPalette::for_mode(AppearanceMode::Light);
        assert!(!p.is_dark);
        assert_color_hex(p.canvas, 0xF5F6FA, 1.0);
        assert_color_hex(p.sidebar, 0xFFFFFF, 0.86);
        assert_color_hex(p.surface, 0xFFFFFF, 1.0);
        assert_color_hex(p.surface_elevated, 0xEFF1F7, 1.0);
        assert_color_hex(p.surface_highlight, 0xE4E7F0, 1.0);
        assert_color_hex(p.ink_primary, 0x0F172A, 1.0);
        assert_color_hex(p.ink_secondary, 0x64748B, 1.0);
        assert_color_hex(p.ink_muted, 0x94A3B8, 1.0);
        assert_color_hex(p.hairline, 0x0F172A, 0.075);
        assert_color_hex(p.hairline_bright, 0x0F172A, 0.13);
        assert_color_hex(p.primary_button_fill, 0x111725, 1.0);
        assert_color_hex(p.primary_button_ink, 0xFFFFFF, 1.0);
        assert_color_hex(p.glass_tint, 0xF5F6FA, 0.82);
    }

    #[test]
    fn parse_hex_color_handles_valid_and_fallback() {
        assert_color_hex(parse_hex_color(Some("#34D399")), 0x34D399, 1.0);
        assert_color_hex(parse_hex_color(Some("  f43f5e ")), 0xF43F5E, 1.0);
        assert_color_hex(parse_hex_color(None), 0x38BDF8, 1.0);
        assert_color_hex(parse_hex_color(Some("")), 0x38BDF8, 1.0);
        assert_color_hex(parse_hex_color(Some("#123")), 0x38BDF8, 1.0);
        assert_color_hex(parse_hex_color(Some("ZZZZZZ")), 0x38BDF8, 1.0);
    }

    #[test]
    fn fonts_never_use_serif() {
        for f in [
            default_font(),
            font_regular(),
            font_medium(),
            font_semibold(),
            font_bold(),
        ] {
            assert_ne!(f.family, Family::Serif);
        }
        assert_eq!(font_bold().weight, Weight::Bold);
        assert_eq!(font_semibold().weight, Weight::Semibold);
        assert_eq!(font_medium().weight, Weight::Medium);
    }

    #[test]
    fn radii_and_gradients_construct_cleanly() {
        assert_eq!(RADIUS_SM, 8.0);
        assert_eq!(RADIUS_MD, 12.0);
        assert_eq!(RADIUS_LG, 16.0);
        assert_eq!(RADIUS_XL, 22.0);
        assert_eq!(TOP_BAR_HEIGHT, 54.0);

        let Gradient::Linear(bottom) = hero_bottom_gradient(CinemaPalette::DARK);
        assert!((bottom.angle.0 - PI).abs() < 1e-5);
        assert!(bottom.stops[0].is_some() && bottom.stops[3].is_some());

        let Gradient::Linear(leading) = hero_leading_gradient();
        assert!((leading.angle.0 - FRAC_PI_2).abs() < 1e-5);

        let Gradient::Linear(top) = hero_top_vignette();
        assert!((top.angle.0 - PI).abs() < 1e-5);

        let Gradient::Linear(coral) = coral_gradient();
        assert!((coral.angle.0 - 3.0 * FRAC_PI_4).abs() < 1e-5);
    }

    #[test]
    fn style_builders_and_iced_theme_execute_for_both_modes() {
        for mode in [AppearanceMode::Dark, AppearanceMode::Light] {
            let p = CinemaPalette::for_mode(mode);
            let theme = p.to_iced_theme();
            let _ = canvas_container(p)(&theme);
            let _ = card_container(p, RADIUS_MD, false)(&theme);
            let _ = card_container(p, RADIUS_MD, true)(&theme);
            let _ = elevated_container(p, RADIUS_SM)(&theme);
            let _ = popover_container(p)(&theme);
            let _ = modal_container(p)(&theme);
            let _ = hairline_rule(p)(&theme);
            let _ = progress_bar_style(p)(&theme);

            for status in [
                button::Status::Active,
                button::Status::Hovered,
                button::Status::Pressed,
                button::Status::Disabled,
            ] {
                let _ = pill_button(p, true)(&theme, status);
                let _ = pill_button(p, false)(&theme, status);
                let _ = coral_pill_button(p, true)(&theme, status);
                let _ = primary_cta_button(p)(&theme, status);
                let _ = coral_cta_button(p)(&theme, status);
                let _ = ghost_icon_button(p, true)(&theme, status);
                let _ = window_caption_button(p, false, true)(&theme, status);
                let _ = danger_button(p)(&theme, status);
                let _ = subtle_button(p, true)(&theme, status);
            }

            let _ = text_input_style(p)(&theme, text_input::Status::Active);
            let _ = capsule_text_input_style(p)(
                &theme,
                text_input::Status::Focused { is_hovered: false },
            );
            let _ = slider_style(p, p.coral)(&theme, slider::Status::Hovered);
            let _ = scrollable_style(p)(
                &theme,
                scrollable::Status::Active {
                    is_horizontal_scrollbar_disabled: false,
                    is_vertical_scrollbar_disabled: false,
                },
            );
        }
    }
}
