use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::{
    clean_title_str, de_bool_or_default, de_f64_or_default, de_i32_or_default, de_i64_or_default,
    de_null_default, de_u64_or_default, format_duration_secs, ImageCard, VideoCard,
};
use super::discover::{CollectionItem, PersonItem};

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct TonightItem {
    pub video: VideoCard,
    #[serde(default, deserialize_with = "de_null_default")]
    pub reasons: Vec<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct LibraryStats {
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub video_count: i64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub image_count: i64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub watched_count: i64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub total_size_bytes: i64,
    #[serde(default, deserialize_with = "de_f64_or_default")]
    pub total_duration_seconds: f64,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct HomeResponse {
    #[serde(default)]
    pub hero: Option<VideoCard>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub continue_watching: Vec<VideoCard>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tonight: Vec<TonightItem>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub catch_up: Vec<Value>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub recently_added: Vec<VideoCard>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub favorites: Vec<VideoCard>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub watchlist_in_library: Vec<Value>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub anniversaries: Vec<ImageCard>,
    #[serde(default)]
    pub recap: Option<Value>,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub active_task_count: i32,
    #[serde(default)]
    pub stats: Option<LibraryStats>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct TonightRefreshResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub items: Vec<TonightItem>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct VideoQueryRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub keyword: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub search_mode: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub smart_view: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub watch_state: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub favorites_only: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub saved_view_id: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tag_ids: Option<Vec<u64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub person_id: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub person_ids: Option<Vec<u64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub collection_id: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_rating: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sort_mode: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub collapse_versions: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cursor: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub limit: Option<u32>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct VideoQueryResponse {
    #[serde(default, alias = "items", deserialize_with = "de_null_default")]
    pub videos: Vec<VideoCard>,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub total: i64,
    #[serde(default)]
    pub next_cursor: Option<Value>,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_more: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct RandomVideoRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub smart_view: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub mode: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unwatched_only: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tag_ids: Option<Vec<u64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub person_id: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub person_ids: Option<Vec<u64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub exclude_ids: Option<Vec<u64>>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct RandomVideoResponse {
    pub video: VideoCard,
    #[serde(default, deserialize_with = "de_null_default")]
    pub reason: String,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ImageQueryRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub filter: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub keyword: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub directory: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tag_ids: Option<Vec<u64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub person_ids: Option<Vec<u64>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub favorite_only: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub min_rating: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sort_mode: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cursor: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub limit: Option<u32>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ImageQueryResponse {
    #[serde(default, alias = "items", deserialize_with = "de_null_default")]
    pub images: Vec<ImageCard>,
    #[serde(default)]
    pub next_cursor: Option<Value>,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_more: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ImageDetailResponse {
    pub image: ImageCard,
    #[serde(default)]
    pub detail: Option<Value>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ImageRotateResponse {
    #[serde(default)]
    pub image: Option<ImageCard>,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub width: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub height: i32,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub size: i64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub version: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub lossless: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct ExploreCard {
    pub id: String,
    pub entry_id: u64,
    pub item_key: String,
    pub item_id: u64,
    pub kind: String,
    pub title: String,
    pub width: i32,
    pub height: i32,
    pub duration: f64,
    pub is_favorite: bool,
    pub thumb_path: String,
    pub media_path: String,
}

impl<'de> Deserialize<'de> for ExploreCard {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            id: String,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            entry_id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            item_key: String,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            item_id: u64,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            media_id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            kind: String,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            width: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            height: i32,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            duration: f64,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            is_favorite: bool,
            #[serde(default, deserialize_with = "de_null_default")]
            thumb_path: String,
            #[serde(default, deserialize_with = "de_null_default")]
            media_path: String,
        }
        let r = Raw::deserialize(deserializer)?;
        let kind = if r.kind.is_empty() {
            "video".to_string()
        } else {
            r.kind
        };
        let item_id = if r.item_id != 0 { r.item_id } else { r.media_id };
        let item_key = if r.item_key.is_empty() {
            format!("{kind}:{item_id}")
        } else {
            r.item_key
        };
        let id = if r.id.is_empty() {
            item_key.clone()
        } else {
            r.id
        };
        Ok(Self {
            id,
            entry_id: r.entry_id,
            item_key,
            item_id,
            kind,
            title: r.title,
            width: r.width,
            height: r.height,
            duration: r.duration,
            is_favorite: r.is_favorite,
            thumb_path: r.thumb_path,
            media_path: r.media_path,
        })
    }
}

impl ExploreCard {
    pub fn effective_thumb_path(&self) -> String {
        if !self.thumb_path.is_empty() {
            self.thumb_path.clone()
        } else {
            format!("/api/ios/v1/thumb/{}/{}", self.kind, self.item_id)
        }
    }

    pub fn effective_media_path(&self) -> String {
        if !self.media_path.is_empty() {
            self.media_path.clone()
        } else {
            format!("/api/ios/v1/media/{}/{}", self.kind, self.item_id)
        }
    }

    pub fn clean_title(&self) -> String {
        let cleaned = clean_title_str(&self.title);
        if cleaned.is_empty() {
            if self.kind == "image" {
                format!("照片 #{}", self.item_id)
            } else {
                format!("视频 #{}", self.item_id)
            }
        } else {
            cleaned
        }
    }

    pub fn formatted_duration(&self) -> String {
        format_duration_secs(self.duration)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ExploreResult {
    #[serde(default, deserialize_with = "de_null_default")]
    pub status: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub session_id: String,
    #[serde(default = "default_scope_all", deserialize_with = "de_null_default")]
    pub scope: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub total: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub remaining: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub round: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_more: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub items: Vec<ExploreCard>,
}

fn default_scope_all() -> String {
    "all".to_string()
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct ShortFeedScope {
    pub key: String,
    pub name: String,
    pub count: i32,
}

impl<'de> Deserialize<'de> for ShortFeedScope {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            id: String,
            #[serde(default, deserialize_with = "de_null_default")]
            key: String,
            #[serde(default, deserialize_with = "de_null_default")]
            scope: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            label: String,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            count: i32,
        }
        let r = Raw::deserialize(deserializer)?;
        let key = if !r.key.is_empty() {
            r.key
        } else if !r.scope.is_empty() {
            r.scope
        } else {
            r.id
        };
        let name = if !r.name.is_empty() {
            r.name
        } else if !r.label.is_empty() {
            r.label
        } else {
            key.clone()
        };
        Ok(Self {
            key,
            name,
            count: r.count,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct ShortFeedItem {
    pub item_key: String,
    pub item_id: u64,
    pub kind: String,
    pub title: String,
    pub duration: f64,
    pub is_favorite: bool,
    pub thumb_path: String,
    pub media_path: String,
}

impl<'de> Deserialize<'de> for ShortFeedItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            kind: String,
            #[serde(default, deserialize_with = "de_null_default")]
            media_kind: String,
            #[serde(default, deserialize_with = "de_null_default")]
            item_key: String,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            item_id: u64,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            media_id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            duration: f64,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            is_favorite: bool,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            favorite: bool,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            favorited: bool,
            #[serde(default, deserialize_with = "de_null_default")]
            thumb_path: String,
            #[serde(default, deserialize_with = "de_null_default")]
            media_path: String,
        }
        let r = Raw::deserialize(deserializer)?;
        let kind = if !r.kind.is_empty() {
            r.kind
        } else if !r.media_kind.is_empty() {
            r.media_kind
        } else {
            "video".to_string()
        };
        let item_id = if r.item_id != 0 {
            r.item_id
        } else if r.media_id != 0 {
            r.media_id
        } else {
            r.id
        };
        let item_key = if !r.item_key.is_empty() {
            r.item_key
        } else {
            format!("{kind}:{item_id}")
        };
        let title = if !r.title.is_empty() { r.title } else { r.name };
        Ok(Self {
            item_key,
            item_id,
            kind,
            title,
            duration: r.duration,
            is_favorite: r.is_favorite || r.favorite || r.favorited,
            thumb_path: r.thumb_path,
            media_path: r.media_path,
        })
    }
}

impl ShortFeedItem {
    pub fn effective_thumb_path(&self) -> String {
        if !self.thumb_path.is_empty() {
            self.thumb_path.clone()
        } else {
            format!("/api/ios/v1/thumb/{}/{}", self.kind, self.item_id)
        }
    }

    pub fn effective_media_path(&self) -> String {
        if !self.media_path.is_empty() {
            self.media_path.clone()
        } else {
            format!("/api/ios/v1/media/{}/{}", self.kind, self.item_id)
        }
    }

    pub fn clean_title(&self) -> String {
        let cleaned = clean_title_str(&self.title);
        if cleaned.is_empty() {
            if self.kind == "image" {
                format!("照片 #{}", self.item_id)
            } else {
                format!("视频 #{}", self.item_id)
            }
        } else {
            cleaned
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct SceneHit {
    pub video_id: u64,
    pub video_name: String,
    pub source: String,
    pub start_ms: i64,
    pub end_ms: i64,
    pub snippet: String,
    pub context_before: String,
    pub context_after: String,
    pub score: f64,
}

impl<'de> Deserialize<'de> for SceneHit {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            video_id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            video_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            source: String,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            start_ms: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            end_ms: i64,
            #[serde(default, deserialize_with = "de_null_default")]
            text: String,
            #[serde(default, deserialize_with = "de_null_default")]
            snippet: String,
            #[serde(default, deserialize_with = "de_null_default")]
            context_before: String,
            #[serde(default, deserialize_with = "de_null_default")]
            context_after: String,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            score: f64,
        }
        let r = Raw::deserialize(deserializer)?;
        Ok(Self {
            video_id: r.video_id,
            video_name: if !r.title.is_empty() {
                r.title
            } else {
                r.video_name
            },
            source: r.source,
            start_ms: r.start_ms,
            end_ms: r.end_ms,
            snippet: if !r.text.is_empty() {
                r.text
            } else {
                r.snippet
            },
            context_before: r.context_before,
            context_after: r.context_after,
            score: r.score,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SemanticHit {
    pub video: VideoCard,
    #[serde(default, deserialize_with = "de_f64_or_default")]
    pub score: f64,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SearchResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub videos: Vec<VideoCard>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub people: Vec<PersonItem>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub collections: Vec<CollectionItem>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub dialogue_hits: Vec<SceneHit>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub visual_hits: Vec<SceneHit>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub semantic_hits: Vec<SemanticHit>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub notices: Vec<String>,
}
