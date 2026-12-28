use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use cineinsight_core::config::PreferredPlayer;
use cineinsight_core::error::ApiError;

use crate::win_util::strip_verbatim_prefix;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DetectedPlayer {
    pub kind: PreferredPlayer,
    pub name: String,
    pub executable: PathBuf,
}

/// Formats seek position for PotPlayer CLI (`/seek=HH:MM:SS`).
pub fn format_potplayer_seek(seconds: f64) -> String {
    let total = if seconds.is_finite() && seconds > 0.0 {
        seconds.floor() as u64
    } else {
        0
    };
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    format!("/seek={h:02}:{m:02}:{s:02}")
}

/// Builds command-line arguments for each supported external player.
pub fn build_player_args(
    kind: PreferredPlayer,
    target: &str,
    start_seconds: Option<f64>,
) -> Vec<String> {
    let seek = start_seconds.filter(|s| s.is_finite() && *s > 1.0);
    match kind {
        PreferredPlayer::PotPlayer => {
            let mut args = vec![target.to_string()];
            if let Some(sec) = seek {
                args.push(format_potplayer_seek(sec));
            }
            args
        }
        PreferredPlayer::MpvExternal => {
            let mut args = Vec::new();
            if let Some(sec) = seek {
                args.push(format!("--start={sec:.3}"));
            }
            args.push(target.to_string());
            args
        }
        PreferredPlayer::Vlc => {
            let mut args = Vec::new();
            if let Some(sec) = seek {
                args.push(format!("--start-time={}", sec.floor() as u64));
            }
            args.push(target.to_string());
            args
        }
        PreferredPlayer::Custom | PreferredPlayer::SystemDefault | PreferredPlayer::EmbeddedMpv => {
            vec![target.to_string()]
        }
    }
}

/// Auto-discovers installed Windows external video players in priority order:
/// PotPlayer -> mpv -> VLC.
pub fn detect_installed_players() -> Vec<DetectedPlayer> {
    let mut found = Vec::new();

    if let Some(exe) = find_potplayer() {
        found.push(DetectedPlayer {
            kind: PreferredPlayer::PotPlayer,
            name: "PotPlayer".to_string(),
            executable: exe,
        });
    }
    if let Some(exe) = find_mpv() {
        found.push(DetectedPlayer {
            kind: PreferredPlayer::MpvExternal,
            name: "mpv".to_string(),
            executable: exe,
        });
    }
    if let Some(exe) = find_vlc() {
        found.push(DetectedPlayer {
            kind: PreferredPlayer::Vlc,
            name: "VLC".to_string(),
            executable: exe,
        });
    }

    found
}

/// Launches `target` (local canonical path or loopback `LocalMediaRelay` URL) in an external player.
/// Returns `Ok(Some(notice))` when falling back to another player or the OS default player.
pub fn launch_external_player(
    preferred: PreferredPlayer,
    custom_path: Option<&Path>,
    target: &str,
    start_seconds: Option<f64>,
) -> Result<Option<String>, ApiError> {
    let target = target.trim();
    if target.is_empty() {
        return Err(ApiError::Config("无法定位视频文件或流地址".to_string()));
    }

    // 1. Explicit custom executable path.
    if preferred == PreferredPlayer::Custom {
        if let Some(exe) = custom_path.filter(|p| p.is_file()) {
            let args = build_player_args(PreferredPlayer::Custom, target, start_seconds);
            spawn_detached(exe, &args)?;
            return Ok(None);
        }
    }

    // 2. Explicit Windows default handler.
    if preferred == PreferredPlayer::SystemDefault {
        open_with_system_default(target)?;
        return Ok(None);
    }

    let detected = detect_installed_players();

    // 3. Exact preferred player if installed.
    if let Some(matched) = detected.iter().find(|p| p.kind == preferred) {
        let args = build_player_args(matched.kind, target, start_seconds);
        spawn_detached(&matched.executable, &args)?;
        return Ok(None);
    }

    // 4. Priority fallback: PotPlayer -> mpv -> VLC.
    if let Some(first) = detected.first() {
        let args = build_player_args(first.kind, target, start_seconds);
        spawn_detached(&first.executable, &args)?;
        let notice = if preferred.is_embedded() {
            None
        } else {
            Some(format!("未检测到 {}，已使用 {} 打开", preferred.label(), first.name))
        };
        return Ok(notice);
    }

    // 5. System default player via ShellExecuteW / open.
    open_with_system_default(target)?;
    Ok(Some("未检测到 PotPlayer/mpv/VLC，已改用系统默认播放器打开".to_string()))
}

/// Reveals a local file in Windows File Explorer (`explorer.exe /select,"<path>"`).
/// Ignores Explorer's well-known exit code `1` quirk on successful invocation.
pub fn reveal_in_explorer(path: &Path) -> Result<(), ApiError> {
    if !path.exists() {
        return Err(ApiError::Io("本地文件不存在或磁盘未挂载".to_string()));
    }

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;

        let canonical = path.canonicalize().unwrap_or_else(|_| path.to_path_buf());
        let clean = strip_verbatim_prefix(&canonical).replace('"', "");
        let mut child = Command::new("explorer.exe")
            .raw_arg(format!("/select,\"{clean}\""))
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| ApiError::Io(format!("打开资源管理器失败: {e}")))?;

        // Explorer frequently returns exit code 1 even when opening the folder succeeds.
        if let Ok(Some(status)) = child.try_wait() {
            let code = status.code().unwrap_or(0);
            if code != 0 && code != 1 {
                return Err(ApiError::Io(format!(
                    "资源管理器返回异常退出码（code {code}）"
                )));
            }
        }
        Ok(())
    }

    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg("-R")
            .arg(path)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| ApiError::Io(format!("在访达中显示失败: {e}")))?;
        Ok(())
    }

    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    {
        let _ = strip_verbatim_prefix(path);
        Ok(())
    }
}

/// Opens a directory in Windows File Explorer (used for logs dir & runtime DLL folder).
pub fn open_directory_in_explorer(dir: &Path) -> Result<(), ApiError> {
    if !dir.exists() {
        std::fs::create_dir_all(dir).map_err(|e| ApiError::Io(e.to_string()))?;
    }
    let clean = strip_verbatim_prefix(dir);
    open_with_system_default(&clean)
}

fn spawn_detached(exe: &Path, args: &[String]) -> Result<(), ApiError> {
    let mut cmd = Command::new(exe);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    cmd.spawn()
        .map_err(|e| ApiError::Io(format!("启动外部播放器失败（{}）: {e}", exe.display())))?;
    Ok(())
}

fn open_with_system_default(target: &str) -> Result<(), ApiError> {
    #[cfg(target_os = "windows")]
    {
        use std::ptr::{null, null_mut};
        use windows_sys::Win32::UI::Shell::ShellExecuteW;
        use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

        use crate::win_util::to_wide_null;

        let verb = to_wide_null("open");
        let file = to_wide_null(target);
        // SAFETY: Valid NUL-terminated UTF-16 pointers. Return value > 32 indicates success.
        let ret = unsafe {
            ShellExecuteW(
                null_mut(),
                verb.as_ptr(),
                file.as_ptr(),
                null(),
                null(),
                SW_SHOWNORMAL,
            )
        };
        if (ret as isize) <= 32 {
            return Err(ApiError::Io(format!(
                "ShellExecuteW 打开失败（code {}）",
                ret as isize
            )));
        }
        Ok(())
    }

    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg(target)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| ApiError::Io(format!("调用系统默认程序失败: {e}")))?;
        Ok(())
    }

    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    {
        let _ = target;
        Ok(())
    }
}

fn find_in_path(exe_name: &str) -> Option<PathBuf> {
    let path_var = std::env::var_os("PATH")?;
    for dir in std::env::split_paths(&path_var) {
        let candidate = dir.join(exe_name);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    None
}

fn find_potplayer() -> Option<PathBuf> {
    #[cfg(target_os = "windows")]
    {
        for subkey in [
            r"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\PotPlayerMini64.exe",
            r"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\PotPlayerMini.exe",
        ] {
            if let Some(p) = read_registry_string_hkcu_or_hklm(subkey, "") {
                let pb = PathBuf::from(p.trim_matches('"'));
                if pb.is_file() {
                    return Some(pb);
                }
            }
        }
        let mut candidates = Vec::new();
        if let Ok(pf) = std::env::var("ProgramFiles") {
            candidates.push(PathBuf::from(&pf).join(r"DAUM\PotPlayer\PotPlayerMini64.exe"));
            candidates.push(PathBuf::from(&pf).join(r"DAUM\PotPlayer\PotPlayerMini.exe"));
        }
        if let Ok(pf86) = std::env::var("ProgramFiles(x86)") {
            candidates.push(PathBuf::from(&pf86).join(r"DAUM\PotPlayer\PotPlayerMini.exe"));
        }
        candidates.into_iter().find(|p| p.is_file())
    }
    #[cfg(not(target_os = "windows"))]
    {
        None
    }
}

fn find_mpv() -> Option<PathBuf> {
    let bin_name = if cfg!(target_os = "windows") {
        "mpv.exe"
    } else {
        "mpv"
    };
    if let Some(p) = find_in_path(bin_name) {
        return Some(p);
    }
    #[cfg(target_os = "windows")]
    {
        let mut candidates = Vec::new();
        if let Ok(local) = std::env::var("LOCALAPPDATA") {
            candidates.push(PathBuf::from(&local).join(r"Programs\mpv\mpv.exe"));
        }
        if let Ok(profile) = std::env::var("USERPROFILE") {
            candidates.push(PathBuf::from(&profile).join(r"scoop\shims\mpv.exe"));
        }
        candidates.push(PathBuf::from(r"C:\ProgramData\chocolatey\bin\mpv.exe"));
        candidates.into_iter().find(|p| p.is_file())
    }
    #[cfg(not(target_os = "windows"))]
    {
        None
    }
}

fn find_vlc() -> Option<PathBuf> {
    #[cfg(target_os = "windows")]
    {
        if let Some(exe) = read_registry_string_hkcu_or_hklm(r"SOFTWARE\VideoLAN\VLC", "") {
            let pb = PathBuf::from(exe.trim_matches('"'));
            if pb.is_file() {
                return Some(pb);
            }
        }
        if let Some(dir) = read_registry_string_hkcu_or_hklm(r"SOFTWARE\VideoLAN\VLC", "InstallDir")
        {
            let pb = PathBuf::from(dir.trim_matches('"')).join("vlc.exe");
            if pb.is_file() {
                return Some(pb);
            }
        }
        let mut candidates = Vec::new();
        if let Ok(pf) = std::env::var("ProgramFiles") {
            candidates.push(PathBuf::from(&pf).join(r"VideoLAN\VLC\vlc.exe"));
        }
        if let Ok(pf86) = std::env::var("ProgramFiles(x86)") {
            candidates.push(PathBuf::from(&pf86).join(r"VideoLAN\VLC\vlc.exe"));
        }
        candidates.into_iter().find(|p| p.is_file())
    }
    #[cfg(not(target_os = "windows"))]
    {
        find_in_path("vlc")
    }
}

#[cfg(target_os = "windows")]
fn read_registry_string_hkcu_or_hklm(subkey: &str, value_name: &str) -> Option<String> {
    use windows_sys::Win32::System::Registry::{HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};

    read_registry_string(HKEY_CURRENT_USER, subkey, value_name)
        .or_else(|| read_registry_string(HKEY_LOCAL_MACHINE, subkey, value_name))
}

#[cfg(target_os = "windows")]
fn read_registry_string(
    root: windows_sys::Win32::System::Registry::HKEY,
    subkey: &str,
    value_name: &str,
) -> Option<String> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY, KEY_QUERY_VALUE, REG_EXPAND_SZ,
        REG_SZ, REG_VALUE_TYPE,
    };

    use crate::win_util::{from_wide_slice, to_wide_null};

    let subkey_w = to_wide_null(subkey);
    let value_w = if value_name.is_empty() {
        None
    } else {
        Some(to_wide_null(value_name))
    };
    let val_ptr = value_w.as_ref().map_or(null(), |w| w.as_ptr());

    let mut hkey: HKEY = null_mut();
    let status = unsafe { RegOpenKeyExW(root, subkey_w.as_ptr(), 0, KEY_QUERY_VALUE, &mut hkey) };
    if status != ERROR_SUCCESS {
        return None;
    }

    let mut reg_type: REG_VALUE_TYPE = 0;
    let mut byte_len: u32 = 0;
    let size_status = unsafe {
        RegQueryValueExW(hkey, val_ptr, null(), &mut reg_type, null_mut(), &mut byte_len)
    };
    if size_status != ERROR_SUCCESS || (reg_type != REG_SZ && reg_type != REG_EXPAND_SZ) {
        unsafe {
            RegCloseKey(hkey);
        }
        return None;
    }

    let mut buf = vec![0u16; (byte_len as usize).div_ceil(2).max(1)];
    let mut actual_bytes = (buf.len() * 2) as u32;
    let read_status = unsafe {
        RegQueryValueExW(
            hkey,
            val_ptr,
            null(),
            &mut reg_type,
            buf.as_mut_ptr() as *mut u8,
            &mut actual_bytes,
        )
    };
    unsafe {
        RegCloseKey(hkey);
    }
    if read_status != ERROR_SUCCESS {
        return None;
    }
    let decoded = from_wide_slice(&buf);
    if decoded.trim().is_empty() {
        None
    } else {
        Some(decoded)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn potplayer_seek_formats_hh_mm_ss() {
        assert_eq!(format_potplayer_seek(0.0), "/seek=00:00:00");
        assert_eq!(format_potplayer_seek(95.8), "/seek=00:01:35");
        assert_eq!(format_potplayer_seek(3661.2), "/seek=01:01:01");
        assert_eq!(format_potplayer_seek(-5.0), "/seek=00:00:00");
    }

    #[test]
    fn build_player_args_formats_seek_flags_per_player() {
        assert_eq!(
            build_player_args(PreferredPlayer::PotPlayer, r"D:\a.mkv", Some(125.0)),
            vec![r"D:\a.mkv".to_string(), "/seek=00:02:05".to_string()]
        );
        assert_eq!(
            build_player_args(PreferredPlayer::MpvExternal, r"D:\a.mkv", Some(42.5)),
            vec!["--start=42.500".to_string(), r"D:\a.mkv".to_string()]
        );
        assert_eq!(
            build_player_args(PreferredPlayer::Vlc, r"D:\a.mkv", Some(42.9)),
            vec!["--start-time=42".to_string(), r"D:\a.mkv".to_string()]
        );
        // Sub-second start skips seek flag.
        assert_eq!(
            build_player_args(PreferredPlayer::MpvExternal, r"D:\a.mkv", Some(0.5)),
            vec![r"D:\a.mkv".to_string()]
        );
    }

    #[test]
    fn reveal_missing_file_returns_clear_error() {
        let err = reveal_in_explorer(Path::new("/definitely/missing/video.mp4")).unwrap_err();
        assert!(err.to_string().contains("本地文件不存在"));
    }
}
