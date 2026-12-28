pub mod core;
pub mod detail;
pub mod discover;
pub mod inbox;
pub mod library;
pub mod settings;

pub use core::*;
pub use detail::*;
pub use discover::*;
pub use inbox::*;
pub use library::*;
pub use settings::*;

use serde::{Deserialize, Deserializer};

/// Deserialize a JSON `null` or missing value as `T::default()` (Go often serializes nil slices as `null`).
pub(crate) fn de_null_default<'de, D, T>(deserializer: D) -> Result<T, D::Error>
where
    D: Deserializer<'de>,
    T: Default + Deserialize<'de>,
{
    Ok(Option::<T>::deserialize(deserializer)?.unwrap_or_default())
}

pub(crate) fn de_f64_or_default<'de, D>(deserializer: D) -> Result<f64, D::Error>
where
    D: Deserializer<'de>,
{
    let val = Option::<serde_json::Value>::deserialize(deserializer)?;
    Ok(match val {
        Some(serde_json::Value::Number(n)) => {
            let f = n.as_f64().unwrap_or(0.0);
            if f.is_finite() { f } else { 0.0 }
        }
        Some(serde_json::Value::String(s)) => {
            s.trim().parse::<f64>().ok().filter(|v| v.is_finite()).unwrap_or(0.0)
        }
        _ => 0.0,
    })
}

pub(crate) fn de_i64_or_default<'de, D>(deserializer: D) -> Result<i64, D::Error>
where
    D: Deserializer<'de>,
{
    let val = Option::<serde_json::Value>::deserialize(deserializer)?;
    Ok(match val {
        Some(serde_json::Value::Number(n)) => {
            n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)).unwrap_or(0)
        }
        Some(serde_json::Value::String(s)) => s.trim().parse::<i64>().unwrap_or(0),
        _ => 0,
    })
}

pub(crate) fn de_u64_or_default<'de, D>(deserializer: D) -> Result<u64, D::Error>
where
    D: Deserializer<'de>,
{
    let val = Option::<serde_json::Value>::deserialize(deserializer)?;
    Ok(match val {
        Some(serde_json::Value::Number(n)) => n
            .as_u64()
            .or_else(|| n.as_i64().filter(|&i| i >= 0).map(|i| i as u64))
            .unwrap_or(0),
        Some(serde_json::Value::String(s)) => s.trim().parse::<u64>().unwrap_or(0),
        _ => 0,
    })
}

pub(crate) fn de_i32_or_default<'de, D>(deserializer: D) -> Result<i32, D::Error>
where
    D: Deserializer<'de>,
{
    let v = de_i64_or_default(deserializer)?;
    Ok(i32::try_from(v).unwrap_or(0))
}

pub(crate) fn de_bool_or_default<'de, D>(deserializer: D) -> Result<bool, D::Error>
where
    D: Deserializer<'de>,
{
    let val = Option::<serde_json::Value>::deserialize(deserializer)?;
    Ok(match val {
        Some(serde_json::Value::Bool(b)) => b,
        Some(serde_json::Value::Number(n)) => n.as_i64().unwrap_or(0) != 0,
        Some(serde_json::Value::String(s)) => matches!(
            s.trim().to_ascii_lowercase().as_str(),
            "true" | "1" | "yes"
        ),
        _ => false,
    })
}

const MEDIA_EXTENSIONS: &[&str] = &[
    "mp4", "mkv", "mov", "avi", "webm", "m4v", "ts", "flv", "wmv", "mpg", "mpeg", "rmvb", "rm",
    "3gp", "jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp", "tiff",
];

/// Strips trailing media file extensions (e.g., `.mp4`, `.mkv`) matching `MediaFormatting.cleanTitle`.
pub fn clean_title_str(text: &str) -> String {
    let trimmed = text.trim();
    if let Some(dot) = trimmed.rfind('.') {
        if dot > 0 {
            let ext = trimmed[dot + 1..].to_ascii_lowercase();
            if MEDIA_EXTENSIONS.contains(&ext.as_str()) {
                let base = trimmed[..dot].trim();
                if !base.is_empty() {
                    return base.to_string();
                }
            }
        }
    }
    trimmed.to_string()
}

pub fn format_duration_secs(seconds: f64) -> String {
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

pub fn format_duration_ms(milliseconds: i64) -> String {
    format_duration_secs((milliseconds.max(0) as f64) / 1000.0)
}

pub fn format_file_size(bytes: i64) -> String {
    if bytes <= 0 {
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

pub fn resolution_badge_from_dims(width: i32, height: i32) -> &'static str {
    let max_dim = width.max(height);
    let min_dim = width.min(height);
    if max_dim <= 0 || min_dim <= 0 {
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
