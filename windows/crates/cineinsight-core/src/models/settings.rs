use serde::{Deserialize, Serialize};

use super::{
    de_bool_or_default, de_i32_or_default, de_i64_or_default, de_null_default, de_u64_or_default,
    format_file_size,
};

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct AiCapabilitySlotStatus {
    #[serde(default, deserialize_with = "de_null_default")]
    pub slot: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub available: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub provider: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub model: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub reason: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct AiRoutingStatus {
    #[serde(default)]
    pub vision: Option<AiCapabilitySlotStatus>,
    #[serde(default)]
    pub text: Option<AiCapabilitySlotStatus>,
    #[serde(default)]
    pub embedding: Option<AiCapabilitySlotStatus>,
    #[serde(default = "default_lang_zh", deserialize_with = "de_null_default")]
    pub output_language: String,
}

fn default_lang_zh() -> String {
    "zh-CN".to_string()
}

impl Default for AiRoutingStatus {
    fn default() -> Self {
        Self {
            vision: None,
            text: None,
            embedding: None,
            output_language: default_lang_zh(),
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AiConnectionProbeResult {
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub ok: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub slot: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub provider: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub model: String,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub latency_ms: i64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub reply: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub message: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppSettingsModel {
    #[serde(default, deserialize_with = "de_null_default")]
    pub desktop_player: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub jellyfin_enabled: bool,
    #[serde(default = "default_jellyfin_port", deserialize_with = "de_i32_or_default")]
    pub jellyfin_port: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub auto_scan_on_startup: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub library_watch_enabled: bool,
    #[serde(default = "default_resume_mode", deserialize_with = "de_null_default")]
    pub playback_resume_mode: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub ai_tagging_base_url: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub ai_tagging_api_key: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub ai_tagging_model: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub content_analysis_enabled: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub ai_tagging_suggest_new_tags: bool,
    #[serde(default = "default_tier_balanced", deserialize_with = "de_null_default")]
    pub content_analysis_quality_tier: String,
    #[serde(default = "default_lang_zh", deserialize_with = "de_null_default")]
    pub ai_output_language: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub short_feed_enabled: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub video_qa_enabled: bool,
}

fn default_jellyfin_port() -> i32 {
    8096
}

fn default_resume_mode() -> String {
    "resume".to_string()
}

fn default_tier_balanced() -> String {
    "balanced".to_string()
}

impl Default for AppSettingsModel {
    fn default() -> Self {
        Self {
            desktop_player: String::new(),
            jellyfin_enabled: false,
            jellyfin_port: 8096,
            auto_scan_on_startup: false,
            library_watch_enabled: false,
            playback_resume_mode: default_resume_mode(),
            ai_tagging_base_url: String::new(),
            ai_tagging_api_key: String::new(),
            ai_tagging_model: String::new(),
            content_analysis_enabled: false,
            ai_tagging_suggest_new_tags: false,
            content_analysis_quality_tier: default_tier_balanced(),
            ai_output_language: default_lang_zh(),
            short_feed_enabled: false,
            video_qa_enabled: false,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct IosPairingInfo {
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub enabled: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub running: bool,
    #[serde(default = "default_ios_port", deserialize_with = "de_i32_or_default")]
    pub port: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub host: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub lan_hosts: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub server_name: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub fingerprint: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub pairing_uri: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub qr_code: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub pin_set: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub error: String,
}

fn default_ios_port() -> i32 {
    18445
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct BackupFileItem {
    #[serde(default, deserialize_with = "de_null_default")]
    pub name: String,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub size: i64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub created_at: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub fingerprint: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub legacy: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub manifest_error: String,
}

impl BackupFileItem {
    pub fn formatted_size(&self) -> String {
        format_file_size(self.size)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DatabaseStatusInfo {
    #[serde(default = "default_db_sqlite", deserialize_with = "de_null_default")]
    pub backend: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub backups: Vec<BackupFileItem>,
}

fn default_db_sqlite() -> String {
    "sqlite".to_string()
}

impl Default for DatabaseStatusInfo {
    fn default() -> Self {
        Self {
            backend: default_db_sqlite(),
            backups: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SettingsPayload {
    #[serde(default)]
    pub settings: AppSettingsModel,
    #[serde(default)]
    pub routing: Option<AiRoutingStatus>,
    #[serde(default)]
    pub pairing: Option<IosPairingInfo>,
    #[serde(default)]
    pub database: Option<DatabaseStatusInfo>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ScanDirectoryItem {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub path: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub alias: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub created_at: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DirectoriesResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub video_directories: Vec<ScanDirectoryItem>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub image_directories: Vec<ScanDirectoryItem>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct FsBrowseEntry {
    #[serde(default, deserialize_with = "de_null_default")]
    pub name: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub path: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FsBrowseResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub current_path: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub parent_path: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub entries: Vec<FsBrowseEntry>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupsResponse {
    #[serde(default = "default_true", deserialize_with = "de_bool_or_default")]
    pub ok: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub backups: Vec<BackupFileItem>,
}

fn default_true() -> bool {
    true
}
