use serde::{Deserialize, Serialize};

use super::{
    clean_title_str, de_bool_or_default, de_f64_or_default, de_i32_or_default, de_i64_or_default,
    de_null_default, de_u64_or_default, format_duration_secs, format_file_size,
    resolution_badge_from_dims,
};

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ServerCapabilities {
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub semantic_search: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub scene_search: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub bt_enabled: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub enhancement_available: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct PingResponse {
    #[serde(default = "default_true", deserialize_with = "de_bool_or_default")]
    pub ok: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub server_name: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub version: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub port: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub pin_required: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub pin_authenticated: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub lan_hosts: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tailnet_hosts: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub server_time: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub capabilities: ServerCapabilities,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuthStatusResponse {
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub pin_required: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub token_required: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub authenticated: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub login_locked: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub locked_until: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub server_name: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub capabilities: ServerCapabilities,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuthResponse {
    #[serde(default = "default_true", deserialize_with = "de_bool_or_default")]
    pub ok: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub authenticated: bool,
    #[serde(
        default,
        alias = "token",
        deserialize_with = "de_null_default"
    )]
    pub session_token: String,
    #[serde(default)]
    pub capabilities: Option<ServerCapabilities>,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct MediaTag {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub name: String,
    #[serde(default = "default_tag_color", deserialize_with = "de_null_default")]
    pub color: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub category: String,
    #[serde(
        default,
        alias = "automatic",
        deserialize_with = "de_bool_or_default"
    )]
    pub is_auto: bool,
}

fn default_tag_color() -> String {
    "#E5A93C".to_string()
}

impl Default for MediaTag {
    fn default() -> Self {
        Self {
            id: 0,
            name: String::new(),
            color: default_tag_color(),
            category: String::new(),
            is_auto: false,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize)]
pub struct NamedRef {
    pub id: u64,
    pub name: String,
    pub subtitle: String,
}

impl<'de> Deserialize<'de> for NamedRef {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct NestedPerson {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            display_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            original_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
        }
        #[derive(Deserialize)]
        struct NestedCollection {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            description: String,
        }
        #[derive(Deserialize)]
        struct RawRef {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            display_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            subtitle: String,
            #[serde(default)]
            person: Option<NestedPerson>,
            #[serde(default)]
            collection: Option<NestedCollection>,
        }
        let raw = RawRef::deserialize(deserializer)?;
        if let Some(p) = raw.person {
            return Ok(Self {
                id: p.id,
                name: if !p.display_name.is_empty() {
                    p.display_name
                } else {
                    p.name
                },
                subtitle: p.original_name,
            });
        }
        if let Some(c) = raw.collection {
            return Ok(Self {
                id: c.id,
                name: c.name,
                subtitle: c.description,
            });
        }
        Ok(Self {
            id: raw.id,
            name: if !raw.name.is_empty() {
                raw.name
            } else {
                raw.display_name
            },
            subtitle: raw.subtitle,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct VideoCard {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(
        default,
        alias = "display_title",
        deserialize_with = "de_null_default"
    )]
    pub title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub original_title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub name: String,
    #[serde(
        default,
        alias = "description",
        deserialize_with = "de_null_default"
    )]
    pub detail: String,
    #[serde(default, deserialize_with = "de_f64_or_default")]
    pub duration: f64,
    #[serde(
        default,
        alias = "position",
        deserialize_with = "de_f64_or_default"
    )]
    pub watch_position: f64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub size: i64,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub width: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub height: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub year: i32,
    #[serde(
        default,
        alias = "personal_rating",
        deserialize_with = "de_f64_or_default"
    )]
    pub rating: f64,
    #[serde(
        default,
        alias = "is_watched",
        deserialize_with = "de_bool_or_default"
    )]
    pub watched: bool,
    #[serde(
        default,
        alias = "is_favorite",
        deserialize_with = "de_bool_or_default"
    )]
    pub favorite: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub liked: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub resumable: bool,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub play_count: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_subtitle: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_fanart: bool,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub version_count: i32,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub version_group_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tags: Vec<MediaTag>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub created_at: String,
    #[serde(default)]
    pub last_played_at: Option<String>,
}

impl VideoCard {
    /// Returns the display title stripped of trailing media file extensions.
    pub fn clean_title(&self) -> String {
        let raw = if !self.title.trim().is_empty() {
            self.title.as_str()
        } else if !self.name.trim().is_empty() {
            self.name.as_str()
        } else {
            return format!("视频 #{}", self.id);
        };
        clean_title_str(raw)
    }

    pub fn effective_title(&self) -> String {
        self.clean_title()
    }

    /// Filters out noisy automatic negative tag `"低清"` from display tags.
    pub fn clean_display_tags(&self) -> Vec<&MediaTag> {
        self.tags.iter().filter(|t| t.name != "低清").collect()
    }

    pub fn resolution_badge(&self) -> &'static str {
        resolution_badge_from_dims(self.width, self.height)
    }

    pub fn is_high_def_badge_worth_showing(&self) -> bool {
        matches!(self.resolution_badge(), "8K" | "4K" | "2K" | "1080p")
    }

    pub fn is_resumable(&self) -> bool {
        !self.watched && (self.resumable || self.watch_position > 0.5)
    }

    pub fn progress_ratio(&self) -> f64 {
        if self.duration > 0.0 && self.watch_position > 0.0 {
            (self.watch_position / self.duration).clamp(0.0, 1.0)
        } else {
            0.0
        }
    }

    pub fn formatted_duration(&self) -> String {
        format_duration_secs(self.duration)
    }

    pub fn formatted_size(&self) -> String {
        format_file_size(self.size)
    }

    pub fn resume_subtitle_text(&self) -> String {
        let pos_text = format_duration_secs(self.watch_position);
        if self.duration > self.watch_position && self.duration > 0.0 {
            let rem_text = format_duration_secs((self.duration - self.watch_position).max(0.0));
            format!("已看至 {pos_text} · 剩余 {rem_text}")
        } else {
            format!("已看至 {pos_text}")
        }
    }

    pub fn poster_thumb_path(&self) -> String {
        format!("/api/ios/v1/thumb/video/{}", self.id)
    }

    pub fn landscape_thumb_path(&self) -> String {
        format!("/api/ios/v1/thumb/video/{}?kind=thumb", self.id)
    }

    pub fn media_stream_path(&self) -> String {
        format!("/api/ios/v1/media/video/{}", self.id)
    }

    pub fn hd_frame_path(&self) -> String {
        let target_sec = if !self.watched && self.watch_position > 3.0 {
            self.watch_position
        } else if self.duration > 12.0 {
            (self.duration * 0.22).min((self.duration - 2.0).max(4.0))
        } else {
            (self.duration * 0.25).max(0.0)
        };
        let ms = (target_sec * 1000.0).max(0.0) as i64;
        format!("/api/ios/v1/videos/{}/frame?ms={ms}&w=1280", self.id)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ImageCard {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub name: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub width: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub height: i32,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub size: i64,
    #[serde(
        default,
        alias = "is_favorite",
        deserialize_with = "de_bool_or_default"
    )]
    pub favorite: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub liked: bool,
    #[serde(default, deserialize_with = "de_f64_or_default")]
    pub rating: f64,
    #[serde(default)]
    pub taken_at: Option<String>,
    #[serde(default)]
    pub latitude: Option<f64>,
    #[serde(default)]
    pub longitude: Option<f64>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tags: Vec<MediaTag>,
}

impl ImageCard {
    pub fn thumb_path(&self) -> String {
        format!("/api/ios/v1/thumb/image/{}", self.id)
    }

    pub fn media_path(&self) -> String {
        format!("/api/ios/v1/media/image/{}", self.id)
    }

    pub fn formatted_size(&self) -> String {
        format_file_size(self.size)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MediaStateEvent {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub seq: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub kind: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub action: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub source: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub ids: Vec<u64>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub removed_ids: Vec<u64>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub at: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TasksSseEvent {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub active_count: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub running: Vec<String>,
}

impl TasksSseEvent {
    pub fn effective_active_count(&self) -> usize {
        if self.active_count > 0 {
            self.active_count as usize
        } else {
            self.running.len()
        }
    }
}
