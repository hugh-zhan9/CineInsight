/// Media extensions stripped from display titles, matching `MediaFormatting.cleanTitle` in macOS.
const MEDIA_EXTENSIONS: &[&str] = &[
    "mp4", "mkv", "mov", "avi", "webm", "m4v", "ts", "flv", "wmv", "mpg", "mpeg", "rmvb", "rm",
    "3gp", "jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp", "tiff",
];

/// Strips a trailing known video/image file extension (case-insensitive) from a display title.
pub fn clean_title(text: &str) -> String {
    let trimmed = text.trim();
    let Some(dot_idx) = trimmed.rfind('.') else {
        return trimmed.to_string();
    };
    if dot_idx == 0 {
        return trimmed.to_string();
    }
    let ext = &trimmed[dot_idx + 1..];
    let is_media_ext = MEDIA_EXTENSIONS
        .iter()
        .any(|candidate| ext.eq_ignore_ascii_case(candidate));
    if !is_media_ext {
        return trimmed.to_string();
    }
    let base = trimmed[..dot_idx].trim();
    if base.is_empty() {
        trimmed.to_string()
    } else {
        base.to_string()
    }
}

/// Filters noisy automatic negative tags (`"低清"`) from card/hero display tag lists.
pub fn clean_display_tags<S: AsRef<str>>(tags: &[S]) -> Vec<&str> {
    tags.iter()
        .map(AsRef::as_ref)
        .filter(|name| *name != "低清")
        .collect()
}

/// Filters arbitrary tag structs by excluding `"低清"`.
pub fn clean_display_tag_items<T>(tags: &[T], name_of: impl Fn(&T) -> &str) -> Vec<&T> {
    tags.iter().filter(|t| name_of(t) != "低清").collect()
}

/// Returns the standardized STARVEIL resolution badge (`8K`, `4K`, `2K`, `1080p`, `720p`, `480p`, `SD`, or `""`).
pub fn resolution_badge(width: u32, height: u32) -> &'static str {
    let max_dim = width.max(height);
    let min_dim = width.min(height);
    if max_dim == 0 || min_dim == 0 {
        return "";
    }
    if min_dim >= 4320 || max_dim >= 7680 {
        "8K"
    } else if min_dim >= 2160 || max_dim >= 3840 {
        "4K"
    } else if min_dim >= 1440 || max_dim >= 2560 {
        "2K"
    } else if min_dim >= 1080 || max_dim >= 1920 {
        "1080p"
    } else if min_dim >= 720 || max_dim >= 1280 {
        "720p"
    } else if min_dim >= 480 || max_dim >= 854 {
        "480p"
    } else {
        "SD"
    }
}

/// Returns `true` only for badges worth stamping on video cards (`1080p`, `2K`, `4K`, `8K`).
pub fn is_hd_plus(badge: &str) -> bool {
    matches!(badge, "1080p" | "2K" | "4K" | "8K")
}

/// Returns `true` for ultra-HD badges highlighted in coral-bright (`4K`, `8K`).
pub fn is_4k_plus(badge: &str) -> bool {
    matches!(badge, "4K" | "8K")
}

/// Formats seconds as `MM:SS` or `H:MM:SS` (matches `MediaFormatting.durationString`).
pub fn format_duration(seconds: f64) -> String {
    if !seconds.is_finite() || seconds <= 0.0 {
        return "00:00".to_string();
    }
    let total = seconds.floor() as u64;
    let hours = total / 3600;
    let minutes = (total % 3600) / 60;
    let secs = total % 60;
    if hours > 0 {
        format!("{hours}:{minutes:02}:{secs:02}")
    } else {
        format!("{minutes:02}:{secs:02}")
    }
}

/// Formats milliseconds as `MM:SS` or `H:MM:SS`.
pub fn format_duration_ms(milliseconds: i64) -> String {
    if milliseconds <= 0 {
        return "00:00".to_string();
    }
    format_duration(milliseconds as f64 / 1000.0)
}

/// Formats seconds as strict `HH:MM:SS` timecode (used for player timecode & PotPlayer `/seek=`).
pub fn format_timecode(seconds: f64) -> String {
    if !seconds.is_finite() || seconds <= 0.0 {
        return "00:00:00".to_string();
    }
    let total = seconds.floor() as u64;
    let hours = total / 3600;
    let minutes = (total % 3600) / 60;
    let secs = total % 60;
    format!("{hours:02}:{minutes:02}:{secs:02}")
}

/// Formats byte sizes as human-readable `B` / `KB` / `MB` / `GB` / `TB`.
pub fn format_bytes(bytes: u64) -> String {
    if bytes == 0 {
        return "0 B".to_string();
    }
    const KB: f64 = 1024.0;
    const MB: f64 = KB * 1024.0;
    const GB: f64 = MB * 1024.0;
    const TB: f64 = GB * 1024.0;
    let value = bytes as f64;
    if value >= TB {
        format!("{:.2} TB", value / TB)
    } else if value >= GB {
        format!("{:.2} GB", value / GB)
    } else if value >= MB {
        format!("{:.1} MB", value / MB)
    } else if value >= KB {
        format!("{:.0} KB", value / KB)
    } else {
        format!("{bytes} B")
    }
}

/// Formats transfer speeds (`0 B/s` or `{size}/s`).
pub fn format_speed(bytes_per_sec: u64) -> String {
    if bytes_per_sec == 0 {
        "0 B/s".to_string()
    } else {
        format!("{}/s", format_bytes(bytes_per_sec))
    }
}

/// Extracts `YYYY-MM-DD` from an ISO-8601 timestamp safely.
pub fn short_date(iso: &str) -> &str {
    let trimmed = iso.trim();
    match trimmed.char_indices().nth(10) {
        Some((byte_idx, _)) => &trimmed[..byte_idx],
        None => trimmed,
    }
}

/// Formats the "Continue Watching" card subtitle (`已看至 X · 剩余 Y`).
pub fn format_resume_subtitle(watch_position: f64, duration: f64) -> String {
    let pos_text = format_duration(watch_position);
    if duration > watch_position && duration > 0.0 {
        let rem_text = format_duration((duration - watch_position).max(0.0));
        format!("已看至 {pos_text} · 剩余 {rem_text}")
    } else {
        format!("已看至 {pos_text}")
    }
}

/// Detects AV codes matching macOS `WatchlistKindOption.looksLikeAVCode`:
/// 1. `^[0-9]{0,4}[A-Za-z]{2,6}-[0-9]{3,5}$`
/// 2. `(?i)^FC2-?(?:PPV-?)?[0-9]{6,10}$`
pub fn detect_av_code(input: &str) -> bool {
    let s = input.trim();
    if s.is_empty() || !s.is_ascii() {
        return false;
    }
    matches_standard_av_code(s.as_bytes()) || matches_fc2_code(s.as_bytes())
}

fn matches_standard_av_code(bytes: &[u8]) -> bool {
    let mut i = 0;
    // [0-9]{0,4}
    let digit_start = i;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        i += 1;
    }
    if i - digit_start > 4 {
        return false;
    }
    // [A-Za-z]{2,6}
    let alpha_start = i;
    while i < bytes.len() && bytes[i].is_ascii_alphabetic() {
        i += 1;
    }
    let alpha_len = i - alpha_start;
    if !(2..=6).contains(&alpha_len) {
        return false;
    }
    // '-'
    if i >= bytes.len() || bytes[i] != b'-' {
        return false;
    }
    i += 1;
    // [0-9]{3,5}$
    let num_start = i;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        i += 1;
    }
    let num_len = i - num_start;
    i == bytes.len() && (3..=5).contains(&num_len)
}

fn matches_fc2_code(bytes: &[u8]) -> bool {
    if bytes.len() < 9 || !bytes[..3].eq_ignore_ascii_case(b"FC2") {
        return false;
    }
    let mut i = 3;
    if i < bytes.len() && bytes[i] == b'-' {
        i += 1;
    }
    if bytes.len() >= i + 3 && bytes[i..i + 3].eq_ignore_ascii_case(b"PPV") {
        i += 3;
        if i < bytes.len() && bytes[i] == b'-' {
            i += 1;
        }
    }
    let num_start = i;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        i += 1;
    }
    let num_len = i - num_start;
    i == bytes.len() && (6..=10).contains(&num_len)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clean_title_strips_all_media_extensions_case_insensitively() {
        for ext in MEDIA_EXTENSIONS {
            let lower = format!("Inception.2010.{ext}");
            assert_eq!(clean_title(&lower), "Inception.2010");
            let upper = format!("  电影名.{}  ", ext.to_uppercase());
            assert_eq!(clean_title(&upper), "电影名");
        }
        assert_eq!(clean_title("NoExtension"), "NoExtension");
        assert_eq!(clean_title("archive.tar.gz"), "archive.tar.gz");
        assert_eq!(clean_title(".mp4"), ".mp4");
        assert_eq!(clean_title("   .mkv"), ".mkv");
        assert_eq!(clean_title("Movie.2024.srt"), "Movie.2024.srt");
    }

    #[test]
    fn clean_display_tags_filters_low_res_tag() {
        let tags = vec!["科幻", "低清", "4K", "悬疑", "低清"];
        assert_eq!(clean_display_tags(&tags), vec!["科幻", "4K", "悬疑"]);

        let owned = vec!["低清".to_string()];
        assert!(clean_display_tags(&owned).is_empty());
    }

    #[test]
    fn resolution_badges_and_thresholds_match_macos() {
        assert_eq!(resolution_badge(0, 1080), "");
        assert_eq!(resolution_badge(7680, 4320), "8K");
        assert_eq!(resolution_badge(4320, 7680), "8K");
        assert_eq!(resolution_badge(3840, 2160), "4K");
        assert_eq!(resolution_badge(3840, 1600), "4K");
        assert_eq!(resolution_badge(2560, 1440), "2K");
        assert_eq!(resolution_badge(1920, 1080), "1080p");
        assert_eq!(resolution_badge(1920, 800), "1080p");
        assert_eq!(resolution_badge(1280, 720), "720p");
        assert_eq!(resolution_badge(854, 480), "480p");
        assert_eq!(resolution_badge(640, 360), "SD");

        assert!(is_hd_plus("8K"));
        assert!(is_hd_plus("4K"));
        assert!(is_hd_plus("2K"));
        assert!(is_hd_plus("1080p"));
        assert!(!is_hd_plus("720p"));
        assert!(!is_hd_plus("480p"));
        assert!(!is_hd_plus("SD"));
        assert!(!is_hd_plus(""));

        assert!(is_4k_plus("8K"));
        assert!(is_4k_plus("4K"));
        assert!(!is_4k_plus("2K"));
        assert!(!is_4k_plus("1080p"));
    }

    #[test]
    fn duration_and_timecode_formatting() {
        assert_eq!(format_duration(0.0), "00:00");
        assert_eq!(format_duration(-5.0), "00:00");
        assert_eq!(format_duration(f64::NAN), "00:00");
        assert_eq!(format_duration(f64::INFINITY), "00:00");
        assert_eq!(format_duration(59.9), "00:59");
        assert_eq!(format_duration(65.0), "01:05");
        assert_eq!(format_duration(3661.0), "1:01:01");
        assert_eq!(format_duration_ms(125_400), "02:05");
        assert_eq!(format_duration_ms(-100), "00:00");

        assert_eq!(format_timecode(0.0), "00:00:00");
        assert_eq!(format_timecode(65.0), "00:01:05");
        assert_eq!(format_timecode(3661.8), "01:01:01");
        assert_eq!(format_resume_subtitle(125.0, 600.0), "已看至 02:05 · 剩余 07:55");
    }

    #[test]
    fn bytes_speed_and_short_date_formatting() {
        assert_eq!(format_bytes(0), "0 B");
        assert_eq!(format_bytes(512), "512 B");
        assert_eq!(format_bytes(2048), "2 KB");
        assert_eq!(format_bytes(15 * 1024 * 1024), "15.0 MB");
        assert_eq!(format_bytes(2 * 1024 * 1024 * 1024 + 512 * 1024 * 1024), "2.50 GB");
        assert_eq!(format_bytes(2 * 1024_u64.pow(4)), "2.00 TB");
        assert_eq!(format_speed(0), "0 B/s");
        assert_eq!(format_speed(1024 * 1024), "1.0 MB/s");
        assert_eq!(short_date("2026-12-28T05:09:52Z"), "2026-12-28");
        assert_eq!(short_date("2026"), "2026");
    }

    #[test]
    fn detect_av_code_matches_standard_and_fc2_patterns() {
        // Positive matches
        assert!(detect_av_code("SSIS-001"));
        assert!(detect_av_code("  abp-1234  "));
        assert!(detect_av_code("1PONDO-12345"));
        assert!(detect_av_code("259LUXU-1421"));
        assert!(detect_av_code("IPX-999"));
        assert!(detect_av_code("FC2-PPV-1234567"));
        assert!(detect_av_code("fc2-ppv-123456"));
        assert!(detect_av_code("FC2PPV1234567890"));
        assert!(detect_av_code("FC2-1234567"));
        assert!(detect_av_code("FC2123456"));

        // Negative matches
        assert!(!detect_av_code(""));
        assert!(!detect_av_code("   "));
        assert!(!detect_av_code("A-123")); // <2 letters
        assert!(!detect_av_code("ABCDEFG-123")); // >6 letters
        assert!(!detect_av_code("12345AB-123")); // >4 leading digits
        assert!(!detect_av_code("AB-12")); // <3 trailing digits
        assert!(!detect_av_code("AB-123456")); // >5 trailing digits
        assert!(!detect_av_code("FC2-12345")); // <6 digits
        assert!(!detect_av_code("FC2-12345678901")); // >10 digits
        assert!(!detect_av_code("Inception 2010"));
        assert!(!detect_av_code("流浪地球2"));
        assert!(!detect_av_code("SSIS-001 字幕"));
    }
}
