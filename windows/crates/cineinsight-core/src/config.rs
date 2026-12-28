use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};

use directories::BaseDirs;
use serde::{Deserialize, Serialize};
use url::Url;

use crate::error::ApiError;

pub const LOCAL_PROFILE_ID: &str = "local-127-0-0-1-18090";
pub const CLIENT_CONFIG_SCHEMA_VERSION: u32 = 1;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum AppearanceMode {
    #[default]
    Dark,
    Light,
}

impl AppearanceMode {
    pub fn toggled(self) -> Self {
        match self {
            Self::Dark => Self::Light,
            Self::Light => Self::Dark,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum PreferredPlayer {
    #[default]
    EmbeddedMpv,
    PotPlayer,
    MpvExternal,
    Vlc,
    Custom,
    SystemDefault,
}

impl PreferredPlayer {
    pub fn label(self) -> &'static str {
        match self {
            Self::EmbeddedMpv => "内置 libmpv 播放器",
            Self::PotPlayer => "PotPlayer",
            Self::MpvExternal => "外部 mpv 播放器",
            Self::Vlc => "VLC 播放器",
            Self::Custom => "自定义外部播放器",
            Self::SystemDefault => "系统默认播放器",
        }
    }

    pub fn is_embedded(self) -> bool {
        matches!(self, Self::EmbeddedMpv)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct ServerProfile {
    pub id: String,
    pub name: String,
    pub host: String,
    pub port: u16,
    #[serde(default)]
    pub use_tls: bool,
    #[serde(default)]
    pub fingerprint: String,
    #[serde(default)]
    pub is_local: bool,
}

impl ServerProfile {
    pub fn local_default() -> Self {
        Self {
            id: LOCAL_PROFILE_ID.to_string(),
            name: "本机引擎".to_string(),
            host: "127.0.0.1".to_string(),
            port: 18090,
            use_tls: false,
            fingerprint: String::new(),
            is_local: true,
        }
    }

    pub fn scheme(&self) -> &'static str {
        if self.use_tls {
            "https"
        } else {
            "http"
        }
    }

    pub fn base_url(&self) -> String {
        let host = self.host.trim();
        let formatted_host = if host.contains(':') && !host.starts_with('[') {
            format!("[{host}]")
        } else {
            host.to_string()
        };
        format!("{}://{}:{}", self.scheme(), formatted_host, self.port)
    }

    pub fn address_summary(&self) -> String {
        format!("{}:{}", self.host.trim(), self.port)
    }

    /// Parses a `cineinsight-ios://?host=...&port=...&token=...&fp=...&name=...` pairing URI.
    /// Requires non-empty `host` and `token`, matching `CoreModels.swift`.
    pub fn parse_pairing_uri(raw: &str) -> Option<(Self, String)> {
        let parsed = Url::parse(raw.trim()).ok()?;
        if !parsed.scheme().eq_ignore_ascii_case("cineinsight-ios") {
            return None;
        }
        let mut host = String::new();
        let mut port: u16 = 18445;
        let mut token = String::new();
        let mut fp = String::new();
        let mut name = String::new();

        for (k, v) in parsed.query_pairs() {
            match k.to_ascii_lowercase().as_str() {
                "host" => host = v.trim().to_string(),
                "port" => {
                    if let Ok(p) = v.trim().parse::<u16>() {
                        if p > 0 {
                            port = p;
                        }
                    }
                }
                "token" => token = v.trim().to_string(),
                "fp" | "fingerprint" => {
                    fp = v.trim().replace(':', "").to_ascii_lowercase();
                }
                "name" => name = v.trim().to_string(),
                _ => {}
            }
        }
        if host.is_empty() || token.is_empty() {
            return None;
        }
        if name.is_empty() {
            name = host.clone();
        }
        let id = format!("remote-{}-{}", host.replace([':', '.'], "-"), port);
        Some((
            Self {
                id,
                name,
                host,
                port,
                use_tls: true,
                fingerprint: fp,
                is_local: false,
            },
            token,
        ))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WindowBounds {
    pub x: Option<f32>,
    pub y: Option<f32>,
    pub width: f32,
    pub height: f32,
    #[serde(default)]
    pub maximized: bool,
}

impl Default for WindowBounds {
    fn default() -> Self {
        Self {
            x: None,
            y: None,
            width: 1400.0,
            height: 880.0,
            maximized: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ClientConfig {
    #[serde(default = "default_schema_version")]
    pub schema_version: u32,
    #[serde(default = "default_active_profile_id")]
    pub active_profile_id: String,
    #[serde(default)]
    pub saved_profiles: Vec<ServerProfile>,
    #[serde(default)]
    pub preferred_player: PreferredPlayer,
    #[serde(default)]
    pub custom_external_player_path: String,
    #[serde(default)]
    pub appearance_mode: AppearanceMode,
    #[serde(default)]
    pub launch_at_login: bool,
    #[serde(default = "default_true")]
    pub minimize_to_tray_on_close: bool,
    #[serde(default)]
    pub window_bounds: WindowBounds,
}

fn default_schema_version() -> u32 {
    CLIENT_CONFIG_SCHEMA_VERSION
}

fn default_active_profile_id() -> String {
    LOCAL_PROFILE_ID.to_string()
}

fn default_true() -> bool {
    true
}

impl Default for ClientConfig {
    fn default() -> Self {
        Self {
            schema_version: CLIENT_CONFIG_SCHEMA_VERSION,
            active_profile_id: LOCAL_PROFILE_ID.to_string(),
            saved_profiles: Vec::new(),
            preferred_player: PreferredPlayer::EmbeddedMpv,
            custom_external_player_path: String::new(),
            appearance_mode: AppearanceMode::Dark,
            launch_at_login: false,
            minimize_to_tray_on_close: true,
            window_bounds: WindowBounds::default(),
        }
    }
}

impl ClientConfig {
    pub fn all_profiles(&self) -> Vec<ServerProfile> {
        let mut list = Vec::with_capacity(1 + self.saved_profiles.len());
        list.push(ServerProfile::local_default());
        list.extend(self.saved_profiles.iter().filter(|p| !p.is_local).cloned());
        list
    }

    pub fn active_profile(&self) -> ServerProfile {
        self.all_profiles()
            .into_iter()
            .find(|p| p.id == self.active_profile_id)
            .unwrap_or_else(ServerProfile::local_default)
    }

    pub fn upsert_remote_profile(&mut self, mut profile: ServerProfile) {
        profile.is_local = false;
        self.saved_profiles.retain(|p| p.id != profile.id);
        self.saved_profiles.push(profile);
    }

    pub fn remove_remote_profile(&mut self, id: &str) {
        self.saved_profiles.retain(|p| p.id != id);
        if self.active_profile_id == id {
            self.active_profile_id = LOCAL_PROFILE_ID.to_string();
        }
    }

    pub fn default_config_dir() -> Result<PathBuf, ApiError> {
        let base = BaseDirs::new()
            .ok_or_else(|| ApiError::Config("无法定位系统本地配置目录".to_string()))?;
        Ok(base.data_local_dir().join("CineInsight"))
    }

    pub fn default_config_path() -> Result<PathBuf, ApiError> {
        Ok(Self::default_config_dir()?.join("client.json"))
    }

    pub fn load_default() -> Result<Self, ApiError> {
        let path = Self::default_config_path()?;
        Self::load_from_path(&path)
    }

    pub fn save_default(&self) -> Result<(), ApiError> {
        let path = Self::default_config_path()?;
        self.save_to_path(&path)
    }

    pub fn load_from_path(path: &Path) -> Result<Self, ApiError> {
        if !path.exists() {
            return Ok(Self::default());
        }
        let raw = fs::read_to_string(path).map_err(|e| ApiError::Io(e.to_string()))?;
        let mut cfg: Self =
            serde_json::from_str(&raw).map_err(|e| ApiError::Serialization(e.to_string()))?;
        cfg.saved_profiles.retain(|p| !p.is_local);
        Ok(cfg)
    }

    /// Atomically persists configuration via a sibling `.tmp` file flushed to disk and renamed.
    pub fn save_to_path(&self, path: &Path) -> Result<(), ApiError> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| ApiError::Io(e.to_string()))?;
        }
        let payload = serde_json::to_string_pretty(self)
            .map_err(|e| ApiError::Serialization(e.to_string()))?;
        let tmp = path.with_extension("json.tmp");
        {
            let mut f = File::create(&tmp).map_err(|e| ApiError::Io(e.to_string()))?;
            f.write_all(payload.as_bytes())
                .map_err(|e| ApiError::Io(e.to_string()))?;
            f.sync_all().map_err(|e| ApiError::Io(e.to_string()))?;
        }
        fs::rename(&tmp, path).map_err(|e| ApiError::Io(e.to_string()))?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_pairing_uri_extracts_profile_and_token() {
        let uri =
            "cineinsight-ios://?host=192.168.0.161&port=18445&token=abcdef01&fp=AA:BB:CC&name=HomePC";
        let (profile, token) = ServerProfile::parse_pairing_uri(uri).expect("valid pairing uri");
        assert_eq!(profile.host, "192.168.0.161");
        assert_eq!(profile.port, 18445);
        assert!(profile.use_tls);
        assert!(!profile.is_local);
        assert_eq!(profile.fingerprint, "aabbcc");
        assert_eq!(profile.name, "HomePC");
        assert_eq!(token, "abcdef01");
        assert_eq!(profile.base_url(), "https://192.168.0.161:18445");
    }

    #[test]
    fn parse_pairing_uri_rejects_missing_host_token_or_wrong_scheme() {
        assert!(ServerProfile::parse_pairing_uri("https://192.168.0.161:18445").is_none());
        assert!(ServerProfile::parse_pairing_uri("cineinsight-ios://?host=192.168.0.161").is_none());
        assert!(ServerProfile::parse_pairing_uri("cineinsight-ios://?token=abc").is_none());
    }

    #[test]
    fn parse_pairing_uri_defaults_port_and_name() {
        let uri = "cineinsight-ios://?host=10.0.0.2&token=tok123&fingerprint=01:23";
        let (profile, token) = ServerProfile::parse_pairing_uri(uri).expect("valid");
        assert_eq!(profile.port, 18445);
        assert_eq!(profile.name, "10.0.0.2");
        assert_eq!(profile.fingerprint, "0123");
        assert_eq!(token, "tok123");
    }

    #[test]
    fn default_config_uses_local_profile() {
        let cfg = ClientConfig::default();
        let active = cfg.active_profile();
        assert!(active.is_local);
        assert_eq!(active.base_url(), "http://127.0.0.1:18090");
    }

    #[test]
    fn atomic_save_and_load_roundtrip() {
        let dir = std::env::temp_dir().join(format!(
            "cineinsight-cfg-test-{}-{}",
            std::process::id(),
            rand::random::<u64>()
        ));
        let path = dir.join("client.json");
        let mut cfg = ClientConfig {
            appearance_mode: AppearanceMode::Light,
            preferred_player: PreferredPlayer::PotPlayer,
            launch_at_login: true,
            ..Default::default()
        };
        let (remote, _) = ServerProfile::parse_pairing_uri(
            "cineinsight-ios://?host=192.168.1.9&port=18445&token=xyz&fp=deadbeef&name=NAS",
        )
        .unwrap();
        cfg.active_profile_id = remote.id.clone();
        cfg.upsert_remote_profile(remote);

        cfg.save_to_path(&path).unwrap();
        assert!(path.exists());
        assert!(!path.with_extension("json.tmp").exists());

        let loaded = ClientConfig::load_from_path(&path).unwrap();
        assert_eq!(loaded, cfg);
        assert_eq!(loaded.active_profile().name, "NAS");

        let _ = fs::remove_dir_all(&dir);
    }
}
