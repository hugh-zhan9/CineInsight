//! Windows native OS integration layer for CineInsight:
//! - DPAPI credential vault (`dpapi`)
//! - `HKCU\...\Run` auto-start (`autostart`)
//! - Hybrid User-Mode Tray Daemon & Windows Service supervisor (`daemon`, `service`)
//! - Native system tray & context menu (`tray`)
//! - Frameless Win32 chrome & Windows 11 Snap Layouts subclass (`window_chrome`)
//! - Single-instance Named Mutex & window wake (`single_instance`)
//! - External player auto-discovery & File Explorer reveal (`external_player`)
//! - Async native folder/file pickers & clipboard (`picker`)
//!
//! All modules expose compile-clean non-Windows fallbacks so the entire workspace builds and
//! runs unit tests locally on macOS/Linux before CI verification on `windows-latest`.

pub mod autostart;
pub mod daemon;
pub mod dpapi;
pub mod external_player;
pub mod picker;
pub mod service;
pub mod single_instance;
pub mod tray;
pub mod window_chrome;
mod win_util;

use std::path::PathBuf;

use cineinsight_core::config::ClientConfig;
use cineinsight_core::error::ApiError;

pub use autostart::{
    format_autostart_command, is_autostart_enabled, parse_autostart_exe, set_autostart_enabled,
    set_autostart_for_exe,
};
pub use cineinsight_core::vault::{CredentialVault, InMemoryVault};
pub use daemon::{DaemonConfig, DaemonState, DaemonSupervisor};
pub use dpapi::{dpapi_self_test, DpapiVault};
pub use external_player::{
    build_player_args, detect_installed_players, format_potplayer_seek, launch_external_player,
    open_directory_in_explorer, reveal_in_explorer, DetectedPlayer,
};
pub use picker::{
    copy_text_to_clipboard, pick_executable, pick_folder, pick_subtitle_file,
    read_text_from_clipboard,
};
pub use service::{
    build_service_action_args, build_service_install_args, default_user_data_dir,
    install_and_start_service, query_service_state, quote_win32_arg, start_service, stop_service,
    uninstall_service, ServiceControlOp, WindowsServiceState, SERVICE_DISPLAY_NAME, SERVICE_NAME,
};
pub use single_instance::{wake_existing_instance, SingleInstanceGuard, INSTANCE_MUTEX_NAME};
pub use tray::{
    fallback_tray_icon_rgba, parse_menu_id, TrayAction, TrayController, TrayServerItem,
    TrayStateSnapshot,
};
pub use window_chrome::{
    compute_hit_test, focus_hwnd, install_window_chrome, ChromeHitTestState, ChromeLayoutSnapshot,
    HitRect, HitTestZone, SUBCLASS_ID, WAKE_MESSAGE_NAME,
};

/// Result returned by `run_platform_self_check()` for `--self-check` CI verification on Windows.
#[derive(Debug, Clone)]
pub struct PlatformSelfCheckReport {
    pub dpapi_ok: bool,
    pub service_state: WindowsServiceState,
    pub autostart_enabled: bool,
    pub detected_players: Vec<DetectedPlayer>,
    pub config_dir: PathBuf,
    pub warnings: Vec<String>,
}

/// Executes non-destructive platform diagnostics (DPAPI roundtrip, SCM query, Registry read,
/// external player probe, config directory resolution).
pub fn run_platform_self_check() -> Result<PlatformSelfCheckReport, ApiError> {
    dpapi_self_test()?;
    let service_state = query_service_state();
    let mut warnings = Vec::new();
    let autostart_enabled = match is_autostart_enabled() {
        Ok(v) => v,
        Err(err) => {
            warnings.push(format!("autostart check failed: {err}"));
            false
        }
    };
    let detected_players = detect_installed_players();
    let config_dir = ClientConfig::default_config_dir()?;

    Ok(PlatformSelfCheckReport {
        dpapi_ok: true,
        service_state,
        autostart_enabled,
        detected_players,
        config_dir,
        warnings,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn platform_self_check_succeeds() {
        let report = run_platform_self_check().expect("platform self-check");
        assert!(report.dpapi_ok);
        assert!(report.config_dir.ends_with("CineInsight"));
    }
}
