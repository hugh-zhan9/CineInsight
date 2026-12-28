use iced::widget::svg::{self, Svg};
use iced::{Color, Length};

/// Embedded monochrome SVG glyph catalog for the STARVEIL Windows client.
/// All glyphs live in `windows/assets/icons/*.svg` and are tinted at render time via `svg::Style`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Icon {
    // Topbar & Navigation
    Search,
    Sparkles,
    Smartphone,
    Sun,
    Moon,
    Bell,
    Sliders,
    Settings,
    ChevronLeft,
    ChevronRight,
    ChevronDown,
    ChevronUp,
    ArrowUpRight,
    ArrowRight,
    ArrowUpDown,

    // Native Window Caption Controls (Windows 11)
    WinMinimize,
    WinMaximize,
    WinRestore,
    WinClose,

    // Media & Player
    Play,
    Pause,
    Rewind10,
    Forward10,
    VolumeOn,
    VolumeMute,
    Subtitles,
    AudioWaveform,
    Fullscreen,
    ExternalPlayer,
    Film,
    Photo,
    RotateCw,

    // Actions, Metadata & Management
    Heart,
    HeartFilled,
    Star,
    StarHalf,
    StarFilled,
    Check,
    CheckCircle,
    Bookmark,
    Tag,
    Folder,
    FolderPlus,
    Trash,
    Edit,
    Plus,
    X,
    Refresh,
    Shuffle,
    Download,
    Copy,
    Eye,
    EyeOff,
    Lock,
    Server,
    Desktop,
    User,
    Layers,
    Database,
    Send,
    AlertTriangle,
    MoreHorizontal,
    BrandMark,
}

impl Icon {
    pub const ALL: &'static [Icon] = &[
        Icon::Search,
        Icon::Sparkles,
        Icon::Smartphone,
        Icon::Sun,
        Icon::Moon,
        Icon::Bell,
        Icon::Sliders,
        Icon::Settings,
        Icon::ChevronLeft,
        Icon::ChevronRight,
        Icon::ChevronDown,
        Icon::ChevronUp,
        Icon::ArrowUpRight,
        Icon::ArrowRight,
        Icon::ArrowUpDown,
        Icon::WinMinimize,
        Icon::WinMaximize,
        Icon::WinRestore,
        Icon::WinClose,
        Icon::Play,
        Icon::Pause,
        Icon::Rewind10,
        Icon::Forward10,
        Icon::VolumeOn,
        Icon::VolumeMute,
        Icon::Subtitles,
        Icon::AudioWaveform,
        Icon::Fullscreen,
        Icon::ExternalPlayer,
        Icon::Film,
        Icon::Photo,
        Icon::RotateCw,
        Icon::Heart,
        Icon::HeartFilled,
        Icon::Star,
        Icon::StarHalf,
        Icon::StarFilled,
        Icon::Check,
        Icon::CheckCircle,
        Icon::Bookmark,
        Icon::Tag,
        Icon::Folder,
        Icon::FolderPlus,
        Icon::Trash,
        Icon::Edit,
        Icon::Plus,
        Icon::X,
        Icon::Refresh,
        Icon::Shuffle,
        Icon::Download,
        Icon::Copy,
        Icon::Eye,
        Icon::EyeOff,
        Icon::Lock,
        Icon::Server,
        Icon::Desktop,
        Icon::User,
        Icon::Layers,
        Icon::Database,
        Icon::Send,
        Icon::AlertTriangle,
        Icon::MoreHorizontal,
        Icon::BrandMark,
    ];

    pub const fn bytes(self) -> &'static [u8] {
        match self {
            Icon::Search => include_bytes!("../../../assets/icons/search.svg"),
            Icon::Sparkles => include_bytes!("../../../assets/icons/sparkles.svg"),
            Icon::Smartphone => include_bytes!("../../../assets/icons/smartphone.svg"),
            Icon::Sun => include_bytes!("../../../assets/icons/sun.svg"),
            Icon::Moon => include_bytes!("../../../assets/icons/moon.svg"),
            Icon::Bell => include_bytes!("../../../assets/icons/bell.svg"),
            Icon::Sliders => include_bytes!("../../../assets/icons/sliders.svg"),
            Icon::Settings => include_bytes!("../../../assets/icons/settings.svg"),
            Icon::ChevronLeft => include_bytes!("../../../assets/icons/chevron-left.svg"),
            Icon::ChevronRight => include_bytes!("../../../assets/icons/chevron-right.svg"),
            Icon::ChevronDown => include_bytes!("../../../assets/icons/chevron-down.svg"),
            Icon::ChevronUp => include_bytes!("../../../assets/icons/chevron-up.svg"),
            Icon::ArrowUpRight => include_bytes!("../../../assets/icons/arrow-up-right.svg"),
            Icon::ArrowRight => include_bytes!("../../../assets/icons/arrow-right.svg"),
            Icon::ArrowUpDown => include_bytes!("../../../assets/icons/arrow-up-down.svg"),
            Icon::WinMinimize => include_bytes!("../../../assets/icons/win-minimize.svg"),
            Icon::WinMaximize => include_bytes!("../../../assets/icons/win-maximize.svg"),
            Icon::WinRestore => include_bytes!("../../../assets/icons/win-restore.svg"),
            Icon::WinClose => include_bytes!("../../../assets/icons/win-close.svg"),
            Icon::Play => include_bytes!("../../../assets/icons/play.svg"),
            Icon::Pause => include_bytes!("../../../assets/icons/pause.svg"),
            Icon::Rewind10 => include_bytes!("../../../assets/icons/rewind-10.svg"),
            Icon::Forward10 => include_bytes!("../../../assets/icons/forward-10.svg"),
            Icon::VolumeOn => include_bytes!("../../../assets/icons/volume-on.svg"),
            Icon::VolumeMute => include_bytes!("../../../assets/icons/volume-mute.svg"),
            Icon::Subtitles => include_bytes!("../../../assets/icons/subtitles.svg"),
            Icon::AudioWaveform => include_bytes!("../../../assets/icons/audio-waveform.svg"),
            Icon::Fullscreen => include_bytes!("../../../assets/icons/fullscreen.svg"),
            Icon::ExternalPlayer => include_bytes!("../../../assets/icons/external-player.svg"),
            Icon::Film => include_bytes!("../../../assets/icons/film.svg"),
            Icon::Photo => include_bytes!("../../../assets/icons/photo.svg"),
            Icon::RotateCw => include_bytes!("../../../assets/icons/rotate-cw.svg"),
            Icon::Heart => include_bytes!("../../../assets/icons/heart.svg"),
            Icon::HeartFilled => include_bytes!("../../../assets/icons/heart-filled.svg"),
            Icon::Star => include_bytes!("../../../assets/icons/star.svg"),
            Icon::StarHalf => include_bytes!("../../../assets/icons/star-half.svg"),
            Icon::StarFilled => include_bytes!("../../../assets/icons/star-filled.svg"),
            Icon::Check => include_bytes!("../../../assets/icons/check.svg"),
            Icon::CheckCircle => include_bytes!("../../../assets/icons/check-circle.svg"),
            Icon::Bookmark => include_bytes!("../../../assets/icons/bookmark.svg"),
            Icon::Tag => include_bytes!("../../../assets/icons/tag.svg"),
            Icon::Folder => include_bytes!("../../../assets/icons/folder.svg"),
            Icon::FolderPlus => include_bytes!("../../../assets/icons/folder-plus.svg"),
            Icon::Trash => include_bytes!("../../../assets/icons/trash.svg"),
            Icon::Edit => include_bytes!("../../../assets/icons/edit.svg"),
            Icon::Plus => include_bytes!("../../../assets/icons/plus.svg"),
            Icon::X => include_bytes!("../../../assets/icons/x.svg"),
            Icon::Refresh => include_bytes!("../../../assets/icons/refresh.svg"),
            Icon::Shuffle => include_bytes!("../../../assets/icons/shuffle.svg"),
            Icon::Download => include_bytes!("../../../assets/icons/download.svg"),
            Icon::Copy => include_bytes!("../../../assets/icons/copy.svg"),
            Icon::Eye => include_bytes!("../../../assets/icons/eye.svg"),
            Icon::EyeOff => include_bytes!("../../../assets/icons/eye-off.svg"),
            Icon::Lock => include_bytes!("../../../assets/icons/lock.svg"),
            Icon::Server => include_bytes!("../../../assets/icons/server.svg"),
            Icon::Desktop => include_bytes!("../../../assets/icons/desktop.svg"),
            Icon::User => include_bytes!("../../../assets/icons/user.svg"),
            Icon::Layers => include_bytes!("../../../assets/icons/layers.svg"),
            Icon::Database => include_bytes!("../../../assets/icons/database.svg"),
            Icon::Send => include_bytes!("../../../assets/icons/send.svg"),
            Icon::AlertTriangle => include_bytes!("../../../assets/icons/alert-triangle.svg"),
            Icon::MoreHorizontal => include_bytes!("../../../assets/icons/more-horizontal.svg"),
            Icon::BrandMark => include_bytes!("../../../assets/icons/brand-mark.svg"),
        }
    }

    pub fn handle(self) -> svg::Handle {
        svg::Handle::from_memory(self.bytes())
    }
}

/// Renders an embedded monochrome SVG icon tinted with `color` at `size × size`.
pub fn icon<'a>(kind: Icon, size: f32, color: Color) -> Svg<'a> {
    Svg::new(kind.handle())
        .width(Length::Fixed(size))
        .height(Length::Fixed(size))
        .style(move |_, _| svg::Style { color: Some(color) })
}

/// Renders an embedded SVG icon preserving its intrinsic colors (e.g. `Icon::BrandMark`).
pub fn icon_native<'a>(kind: Icon, size: f32) -> Svg<'a> {
    Svg::new(kind.handle())
        .width(Length::Fixed(size))
        .height(Length::Fixed(size))
        .style(|_, _| svg::Style { color: None })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_embedded_svgs_are_valid_non_empty_documents() {
        assert_eq!(Icon::ALL.len(), 63);
        for &kind in Icon::ALL {
            let text = std::str::from_utf8(kind.bytes()).expect("svg must be UTF-8");
            assert!(
                text.starts_with("<svg ") && text.trim_end().ends_with("</svg>"),
                "icon {:?} malformed: {}",
                kind,
                text
            );
        }
    }
}
