use std::collections::HashMap;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::{
    de_bool_or_default, de_f64_or_default, de_i32_or_default, de_i64_or_default, de_null_default,
    de_u64_or_default, format_file_size, ImageCard, VideoCard,
};

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize)]
pub struct PersonItem {
    pub id: u64,
    pub display_name: String,
    pub original_name: String,
    pub video_count: i32,
    pub image_count: i32,
}

impl<'de> Deserialize<'de> for PersonItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Nested {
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
        struct Raw {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            display_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            original_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            alias: String,
            #[serde(default)]
            person: Option<Nested>,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            video_count: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            active_video_count: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            image_count: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            active_image_count: i32,
        }
        let r = Raw::deserialize(deserializer)?;
        let (id, display_name, original_name) = if let Some(n) = r.person {
            (
                n.id,
                if !n.display_name.is_empty() {
                    n.display_name
                } else {
                    n.name
                },
                n.original_name,
            )
        } else {
            (
                r.id,
                if !r.display_name.is_empty() {
                    r.display_name
                } else {
                    r.name
                },
                if !r.original_name.is_empty() {
                    r.original_name
                } else {
                    r.alias
                },
            )
        };
        Ok(Self {
            id,
            display_name,
            original_name,
            video_count: if r.video_count > 0 {
                r.video_count
            } else {
                r.active_video_count
            },
            image_count: if r.image_count > 0 {
                r.image_count
            } else {
                r.active_image_count
            },
        })
    }
}

impl PersonItem {
    pub fn avatar_thumb_path(&self) -> String {
        format!("/api/ios/v1/thumb/person/{}", self.id)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct PersonDetailResponse {
    #[serde(default)]
    pub person: PersonItem,
    #[serde(default, deserialize_with = "de_null_default")]
    pub videos: Vec<VideoCard>,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub next_video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub images: Vec<ImageCard>,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub next_image_id: u64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize)]
pub struct CollectionItem {
    pub id: u64,
    pub name: String,
    pub description: String,
    pub video_count: i32,
    pub watched_count: i32,
}

impl<'de> Deserialize<'de> for CollectionItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Nested {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            description: String,
        }
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            description: String,
            #[serde(default)]
            collection: Option<Nested>,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            video_count: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            active_video_count: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            watched_count: i32,
        }
        let r = Raw::deserialize(deserializer)?;
        let (id, name, description) = if let Some(n) = r.collection {
            (n.id, n.name, n.description)
        } else {
            (r.id, r.name, r.description)
        };
        Ok(Self {
            id,
            name,
            description,
            video_count: if r.video_count > 0 {
                r.video_count
            } else {
                r.active_video_count
            },
            watched_count: r.watched_count,
        })
    }
}

impl CollectionItem {
    pub fn cover_thumb_path(&self) -> String {
        format!("/api/ios/v1/thumb/collection/{}", self.id)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct CollectionVideoEntry {
    pub video: VideoCard,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub position: i32,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct CollectionDetailResponse {
    pub collection: CollectionItem,
    pub videos: Vec<VideoCard>,
}

impl<'de> Deserialize<'de> for CollectionDetailResponse {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        #[serde(untagged)]
        enum VideoOrWrapped {
            Wrapped(CollectionVideoEntry),
            Direct(VideoCard),
        }
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default)]
            collection: CollectionItem,
            #[serde(default, deserialize_with = "de_null_default")]
            videos: Vec<VideoOrWrapped>,
        }
        let r = Raw::deserialize(deserializer)?;
        let videos = r
            .videos
            .into_iter()
            .map(|item| match item {
                VideoOrWrapped::Wrapped(w) => w.video,
                VideoOrWrapped::Direct(v) => v,
            })
            .collect();
        Ok(Self {
            collection: r.collection,
            videos,
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WatchlistKindOption {
    Movie,
    Tv,
    Anime,
    Show,
    Av,
}

impl WatchlistKindOption {
    pub const ALL: [Self; 5] = [Self::Movie, Self::Tv, Self::Anime, Self::Show, Self::Av];

    pub fn as_api_str(self) -> &'static str {
        match self {
            Self::Movie => "movie",
            Self::Tv => "tv",
            Self::Anime => "anime",
            Self::Show => "show",
            Self::Av => "av",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Movie => "电影",
            Self::Tv => "剧集",
            Self::Anime => "动画",
            Self::Show => "综艺",
            Self::Av => "AV",
        }
    }

    pub fn label_for(raw: &str) -> &'static str {
        match raw {
            "tv" | "series" => "剧集",
            "anime" => "动画",
            "show" | "variety" => "综艺",
            "av" => "AV",
            _ => "电影",
        }
    }

    /// Detects standard AV codes (e.g., `SSIS-123`, `1Pondo-010124`, `FC2-PPV-1234567`) without regex deps.
    pub fn looks_like_av_code(raw: &str) -> bool {
        let s = raw.trim();
        if s.is_empty() || !s.is_ascii() {
            return false;
        }
        let upper = s.to_ascii_uppercase();
        if let Some(rest) = upper.strip_prefix("FC2") {
            let rest = rest.strip_prefix('-').unwrap_or(rest);
            let rest = if let Some(after_ppv) = rest.strip_prefix("PPV") {
                after_ppv.strip_prefix('-').unwrap_or(after_ppv)
            } else {
                rest
            };
            return (6..=10).contains(&rest.len()) && rest.bytes().all(|b| b.is_ascii_digit());
        }
        let Some((lhs, rhs)) = s.split_once('-') else {
            return false;
        };
        if !(3..=5).contains(&rhs.len()) || !rhs.bytes().all(|b| b.is_ascii_digit()) {
            return false;
        }
        let digits_prefix = lhs.bytes().take_while(|b| b.is_ascii_digit()).count();
        let letters_part = &lhs[digits_prefix..];
        digits_prefix <= 4
            && (2..=6).contains(&letters_part.len())
            && letters_part.bytes().all(|b| b.is_ascii_alphabetic())
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct WatchlistItem {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(
        default,
        alias = "source_title",
        deserialize_with = "de_null_default"
    )]
    pub original_title: String,
    #[serde(default = "default_kind_movie", deserialize_with = "de_null_default")]
    pub kind: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub origin: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub year: i32,
    #[serde(default, deserialize_with = "de_f64_or_default")]
    pub rating: f64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub genres: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub credits: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub overview: String,
    #[serde(default = "default_pending", deserialize_with = "de_null_default")]
    pub enrichment_status: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub enrichment_error: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_poster: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub in_library: bool,
    #[serde(default)]
    pub linked_video_id: Option<u64>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub created_at: String,
}

fn default_kind_movie() -> String {
    "movie".to_string()
}

fn default_pending() -> String {
    "pending".to_string()
}

impl WatchlistItem {
    pub fn poster_path(&self) -> String {
        format!("/api/ios/v1/thumb/watchlist/{}", self.id)
    }

    pub fn kind_label(&self) -> &'static str {
        WatchlistKindOption::label_for(&self.kind)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct WatchlistResponse {
    pub items: Vec<WatchlistItem>,
    pub next_id: u64,
    pub origins: HashMap<String, String>,
    pub total: i64,
}

impl<'de> Deserialize<'de> for WatchlistResponse {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            items: Vec<WatchlistItem>,
            #[serde(default, deserialize_with = "de_null_default")]
            entries: Vec<WatchlistItem>,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            next_id: u64,
            #[serde(default)]
            origins: Option<Value>,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            total: i64,
        }
        let r = Raw::deserialize(deserializer)?;
        let items = if !r.items.is_empty() {
            r.items
        } else {
            r.entries
        };
        let total = if r.total > 0 {
            r.total
        } else {
            items.len() as i64
        };
        let mut origins = HashMap::new();
        if let Some(Value::Object(map)) = r.origins {
            for (k, v) in map {
                if let Some(s) = v.as_str() {
                    origins.insert(k, s.to_string());
                }
            }
        }
        Ok(Self {
            items,
            next_id: r.next_id,
            origins,
            total,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct MovieChartItem {
    #[serde(default, deserialize_with = "de_null_default")]
    pub douban_id: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub original_title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub card_subtitle: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub release_date: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub release_scope: String,
    #[serde(default, deserialize_with = "de_f64_or_default")]
    pub rating: f64,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub rating_count: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_poster: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub mark: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub detail_status: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub detail_error: String,
}

impl MovieChartItem {
    pub fn poster_path(&self) -> String {
        format!("/api/ios/v1/thumb/chart/{}", self.douban_id)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MovieChartCacheInfo {
    #[serde(default, deserialize_with = "de_null_default")]
    pub last_refreshed_at: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub last_failure: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub refreshing: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MovieChartBackfillInfo {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub pending: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub total: i32,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct MovieChartsResponse {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub year: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub available_years: Vec<i32>,
    #[serde(default = "default_sort_release", deserialize_with = "de_null_default")]
    pub sort: String,
    #[serde(default = "default_page_one", deserialize_with = "de_i32_or_default")]
    pub page: i32,
    #[serde(default = "default_page_size", deserialize_with = "de_i32_or_default")]
    pub page_size: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_more: bool,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub total: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub items: Vec<MovieChartItem>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub cache: MovieChartCacheInfo,
    #[serde(default, deserialize_with = "de_null_default")]
    pub backfill: MovieChartBackfillInfo,
}

fn default_sort_release() -> String {
    "release".to_string()
}

fn default_page_one() -> i32 {
    1
}

fn default_page_size() -> i32 {
    20
}

impl MovieChartsResponse {
    pub fn total_pages(&self) -> i32 {
        let ps = self.page_size.max(1);
        ((self.total + ps - 1) / ps).max(1)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchedMovieCard {
    #[serde(default, deserialize_with = "de_null_default")]
    pub douban_id: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_poster: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub marked_at: String,
}

impl WatchedMovieCard {
    pub fn poster_path(&self) -> String {
        format!("/api/ios/v1/thumb/chart/{}", self.douban_id)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchedMovieYearGroup {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub year: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub items: Vec<WatchedMovieCard>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct WatchedMoviesResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub movies: Vec<WatchedMovieYearGroup>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BtIndexerInfo {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub id: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub name: String,
    #[serde(default = "default_true", deserialize_with = "de_bool_or_default")]
    pub enabled: bool,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BtConnectionInfo {
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub enabled: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub prowlarr_base: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub qb_base: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BtStatusResponse {
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub ready: bool,
    #[serde(default)]
    pub connection: Option<BtConnectionInfo>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub indexers: Vec<BtIndexerInfo>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub error: String,
}

impl BtStatusResponse {
    pub fn enabled(&self) -> bool {
        self.connection
            .as_ref()
            .map(|c| c.enabled)
            .unwrap_or(self.ready)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BtSearchResult {
    #[serde(
        default,
        alias = "result_token",
        deserialize_with = "de_null_default"
    )]
    pub token: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(default, alias = "indexer", deserialize_with = "de_null_default")]
    pub indexer_name: String,
    #[serde(default, alias = "size", deserialize_with = "de_i64_or_default")]
    pub size_bytes: i64,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub seeders: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub leechers: i32,
    #[serde(
        default,
        alias = "publish_time",
        deserialize_with = "de_null_default"
    )]
    pub publish_date: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub already_in_library: bool,
}

impl BtSearchResult {
    pub fn formatted_size(&self) -> String {
        format_file_size(self.size_bytes)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct BtSearchResponse {
    pub items: Vec<BtSearchResult>,
}

impl<'de> Deserialize<'de> for BtSearchResponse {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            items: Vec<BtSearchResult>,
            #[serde(default, deserialize_with = "de_null_default")]
            resources: Vec<BtSearchResult>,
        }
        let r = Raw::deserialize(deserializer)?;
        Ok(Self {
            items: if !r.items.is_empty() {
                r.items
            } else {
                r.resources
            },
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct BtResourceFile {
    pub id: String,
    pub name: String,
    pub size_bytes: i64,
    pub size_text: String,
    pub index: i32,
}

impl<'de> Deserialize<'de> for BtResourceFile {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            id: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            path: String,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size_bytes: i64,
            #[serde(default)]
            size: Option<Value>,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            index: i32,
        }
        let r = Raw::deserialize(deserializer)?;
        let name = if !r.name.is_empty() { r.name } else { r.path };
        let (size_bytes, size_text) = if r.size_bytes > 0 {
            (r.size_bytes, String::new())
        } else {
            match r.size {
                Some(Value::Number(n)) => (n.as_i64().unwrap_or(0), String::new()),
                Some(Value::String(s)) => {
                    if let Ok(parsed) = s.trim().parse::<i64>() {
                        (parsed, String::new())
                    } else {
                        (0, s)
                    }
                }
                _ => (0, String::new()),
            }
        };
        let id = if !r.id.is_empty() {
            r.id
        } else {
            format!("{}_{}", r.index, name)
        };
        Ok(Self {
            id,
            name,
            size_bytes,
            size_text,
            index: r.index,
        })
    }
}

impl BtResourceFile {
    pub fn formatted_size(&self) -> String {
        if self.size_bytes > 0 {
            format_file_size(self.size_bytes)
        } else if !self.size_text.is_empty() {
            self.size_text.clone()
        } else {
            "0 B".to_string()
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct BtResourceDetail {
    pub token: String,
    pub title: String,
    pub indexer_name: String,
    pub size_bytes: i64,
    pub seeders: i32,
    pub leechers: i32,
    pub overview: String,
    pub files: Vec<BtResourceFile>,
}

impl<'de> Deserialize<'de> for BtResourceDetail {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            token: String,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            indexer_name: String,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size_bytes: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size: i64,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            seeders: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            leechers: i32,
            #[serde(default, deserialize_with = "de_null_default")]
            overview: String,
            #[serde(default, deserialize_with = "de_null_default")]
            description: String,
            #[serde(default, deserialize_with = "de_null_default")]
            media_info: String,
            #[serde(default, deserialize_with = "de_null_default")]
            files: Vec<BtResourceFile>,
        }
        let r = Raw::deserialize(deserializer)?;
        let overview = if !r.overview.is_empty() {
            r.overview
        } else {
            [r.description, r.media_info]
                .into_iter()
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join("\n\n")
        };
        Ok(Self {
            token: r.token,
            title: r.title,
            indexer_name: r.indexer_name,
            size_bytes: if r.size_bytes > 0 { r.size_bytes } else { r.size },
            seeders: r.seeders,
            leechers: r.leechers,
            overview,
            files: r.files,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct BtTaskItem {
    pub id: String,
    pub title: String,
    pub status: String,
    pub progress: f64,
    pub size_bytes: i64,
    pub downloaded_bytes: i64,
    pub download_speed_bytes: i64,
    pub error: String,
    pub revision: u64,
}

impl<'de> Deserialize<'de> for BtTaskItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            id: String,
            #[serde(default, deserialize_with = "de_null_default")]
            token: String,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            status: String,
            #[serde(default, deserialize_with = "de_null_default")]
            stage: String,
            #[serde(default, deserialize_with = "de_null_default")]
            remote_state: String,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            progress: f64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size_bytes: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            total_bytes: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            selected_bytes: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            downloaded_bytes: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            download_speed_bytes: i64,
            #[serde(default, deserialize_with = "de_null_default")]
            error: String,
            #[serde(default, deserialize_with = "de_null_default")]
            error_code: String,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            revision: u64,
        }
        let r = Raw::deserialize(deserializer)?;
        let size_bytes = [r.size_bytes, r.total_bytes, r.selected_bytes, r.size]
            .into_iter()
            .find(|&v| v > 0)
            .unwrap_or(0);
        let status = if !r.status.is_empty() {
            r.status
        } else if !r.stage.is_empty() {
            r.stage
        } else if !r.remote_state.is_empty() {
            r.remote_state
        } else {
            "pending".to_string()
        };
        Ok(Self {
            id: if !r.id.is_empty() { r.id } else { r.token },
            title: r.title,
            status,
            progress: r.progress,
            size_bytes,
            downloaded_bytes: r.downloaded_bytes,
            download_speed_bytes: r.download_speed_bytes,
            error: if !r.error.is_empty() {
                r.error
            } else {
                r.error_code
            },
            revision: r.revision,
        })
    }
}

impl BtTaskItem {
    pub fn formatted_size(&self) -> String {
        format_file_size(self.size_bytes)
    }

    pub fn formatted_speed(&self) -> String {
        if self.download_speed_bytes <= 0 {
            "0 B/s".to_string()
        } else {
            format!("{}/s", format_file_size(self.download_speed_bytes))
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct BrowserDownloadItem {
    pub id: String,
    pub title: String,
    pub filename: String,
    pub status: String,
    pub progress: f64,
    pub size_bytes: i64,
    pub speed_bytes: i64,
    pub video_id: u64,
    pub retryable: bool,
    pub error: String,
}

impl<'de> Deserialize<'de> for BrowserDownloadItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            id: String,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            filename: String,
            #[serde(default, deserialize_with = "de_null_default")]
            status: String,
            #[serde(default, deserialize_with = "de_null_default")]
            state: String,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            progress: f64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size_bytes: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            bytes_written: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            speed_bytes: i64,
            #[serde(default, deserialize_with = "de_u64_or_default")]
            video_id: u64,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            retryable: bool,
            #[serde(default, deserialize_with = "de_null_default")]
            error: String,
        }
        let r = Raw::deserialize(deserializer)?;
        let title = if !r.title.is_empty() {
            r.title
        } else {
            r.filename.clone()
        };
        let status = if !r.status.is_empty() {
            r.status
        } else {
            r.state
        };
        let size_bytes = if r.size_bytes > 0 {
            r.size_bytes
        } else {
            r.bytes_written
        };
        Ok(Self {
            id: r.id,
            title,
            filename: r.filename,
            status,
            progress: r.progress,
            size_bytes,
            speed_bytes: r.speed_bytes,
            video_id: r.video_id,
            retryable: r.retryable,
            error: r.error,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct DownloadsResponse {
    pub bt_tasks: Vec<BtTaskItem>,
    pub browser_tasks: Vec<BrowserDownloadItem>,
}

impl<'de> Deserialize<'de> for DownloadsResponse {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            bt_tasks: Vec<BtTaskItem>,
            #[serde(default, deserialize_with = "de_null_default")]
            browser_tasks: Vec<BrowserDownloadItem>,
            #[serde(default, deserialize_with = "de_null_default")]
            browser_downloads: Vec<BrowserDownloadItem>,
        }
        let r = Raw::deserialize(deserializer)?;
        Ok(Self {
            bt_tasks: r.bt_tasks,
            browser_tasks: if !r.browser_tasks.is_empty() {
                r.browser_tasks
            } else {
                r.browser_downloads
            },
        })
    }
}
