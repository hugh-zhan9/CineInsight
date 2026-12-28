use std::path::{Path, PathBuf};

use cineinsight_core::error::ApiError;

pub const RUN_SUBKEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
pub const RUN_VALUE_NAME: &str = "CineInsight";
pub const MINIMIZED_ARG: &str = "--minimized";

/// Formats the `HKCU\...\Run` command line value: `"<exe_path>" --minimized`.
pub fn format_autostart_command(exe_path: &Path) -> String {
    let cleaned = exe_path.to_string_lossy().replace('"', "");
    format!("\"{cleaned}\" {MINIMIZED_ARG}")
}

/// Extracts the executable path from a Windows `Run` registry command string.
pub fn parse_autostart_exe(command: &str) -> Option<PathBuf> {
    let trimmed = command.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(rest) = trimmed.strip_prefix('"') {
        let end = rest.find('"')?;
        let exe = rest[..end].trim();
        if exe.is_empty() {
            None
        } else {
            Some(PathBuf::from(exe))
        }
    } else {
        let exe = trimmed.split_whitespace().next()?;
        Some(PathBuf::from(exe))
    }
}

/// Returns whether CineInsight auto-start is currently registered under `HKCU\...\Run`.
pub fn is_autostart_enabled() -> Result<bool, ApiError> {
    #[cfg(target_os = "windows")]
    {
        Ok(read_run_registry_value()?.is_some())
    }
    #[cfg(not(target_os = "windows"))]
    {
        Ok(false)
    }
}

/// Enables or disables login auto-start for the currently running executable.
pub fn set_autostart_enabled(enabled: bool) -> Result<(), ApiError> {
    let exe = std::env::current_exe()
        .map_err(|e| ApiError::Config(format!("无法定位当前程序路径: {e}")))?;
    set_autostart_for_exe(&exe, enabled)
}

/// Enables or disables login auto-start for a specific executable path.
pub fn set_autostart_for_exe(exe_path: &Path, enabled: bool) -> Result<(), ApiError> {
    #[cfg(target_os = "windows")]
    {
        if enabled {
            let cmd = format_autostart_command(exe_path);
            write_run_registry_value(&cmd)
        } else {
            delete_run_registry_value()
        }
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (exe_path, enabled);
        Ok(())
    }
}

#[cfg(target_os = "windows")]
fn read_run_registry_value() -> Result<Option<String>, ApiError> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS};
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER, KEY_QUERY_VALUE,
        REG_EXPAND_SZ, REG_SZ, REG_VALUE_TYPE,
    };

    use crate::win_util::{from_wide_slice, to_wide_null};

    let subkey = to_wide_null(RUN_SUBKEY);
    let value_name = to_wide_null(RUN_VALUE_NAME);
    let mut hkey: HKEY = null_mut();

    // SAFETY: Valid NUL-terminated UTF-16 subkey pointer and writable output HKEY.
    let open_status = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            KEY_QUERY_VALUE,
            &mut hkey,
        )
    };
    if open_status == ERROR_FILE_NOT_FOUND {
        return Ok(None);
    }
    if open_status != ERROR_SUCCESS {
        return Err(ApiError::Config(format!(
            "读取开机自启注册表失败 (win32 error {open_status})"
        )));
    }

    let mut reg_type: REG_VALUE_TYPE = 0;
    let mut byte_len: u32 = 0;
    // SAFETY: Querying size only with null data buffer.
    let size_status = unsafe {
        RegQueryValueExW(
            hkey,
            value_name.as_ptr(),
            null(),
            &mut reg_type,
            null_mut(),
            &mut byte_len,
        )
    };
    if size_status == ERROR_FILE_NOT_FOUND {
        unsafe {
            RegCloseKey(hkey);
        }
        return Ok(None);
    }
    if size_status != ERROR_SUCCESS {
        unsafe {
            RegCloseKey(hkey);
        }
        return Err(ApiError::Config(format!(
            "查询开机自启项长度失败 (win32 error {size_status})"
        )));
    }
    if reg_type != REG_SZ && reg_type != REG_EXPAND_SZ {
        unsafe {
            RegCloseKey(hkey);
        }
        return Ok(None);
    }

    let u16_len = (byte_len as usize).div_ceil(2);
    let mut buf = vec![0u16; u16_len.max(1)];
    let mut actual_bytes = (buf.len() * 2) as u32;
    // SAFETY: `buf` is properly aligned and `actual_bytes` matches its byte capacity.
    let read_status = unsafe {
        RegQueryValueExW(
            hkey,
            value_name.as_ptr(),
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
        return Err(ApiError::Config(format!(
            "读取开机自启项内容失败 (win32 error {read_status})"
        )));
    }
    let decoded = from_wide_slice(&buf);
    if decoded.trim().is_empty() {
        Ok(None)
    } else {
        Ok(Some(decoded))
    }
}

#[cfg(target_os = "windows")]
fn write_run_registry_value(command: &str) -> Result<(), ApiError> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegCreateKeyExW, RegSetValueExW, HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE,
        REG_OPTION_NON_VOLATILE, REG_SZ,
    };

    use crate::win_util::to_wide_null;

    let subkey = to_wide_null(RUN_SUBKEY);
    let value_name = to_wide_null(RUN_VALUE_NAME);
    let data_wide = to_wide_null(command);
    let mut hkey: HKEY = null_mut();

    // SAFETY: All pointers are valid UTF-16 or null optional parameters.
    let status = unsafe {
        RegCreateKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            null(),
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            null(),
            &mut hkey,
            null_mut(),
        )
    };
    if status != ERROR_SUCCESS {
        return Err(ApiError::Config(format!(
            "打开开机自启注册表失败 (win32 error {status})"
        )));
    }

    let byte_len = (data_wide.len() * std::mem::size_of::<u16>()) as u32;
    // SAFETY: `data_wide` is NUL-terminated UTF-16 and `byte_len` includes the trailing NUL.
    let set_status = unsafe {
        RegSetValueExW(
            hkey,
            value_name.as_ptr(),
            0,
            REG_SZ,
            data_wide.as_ptr() as *const u8,
            byte_len,
        )
    };
    unsafe {
        RegCloseKey(hkey);
    }
    if set_status != ERROR_SUCCESS {
        return Err(ApiError::Config(format!(
            "写入开机自启注册表失败 (win32 error {set_status})"
        )));
    }
    Ok(())
}

#[cfg(target_os = "windows")]
fn delete_run_registry_value() -> Result<(), ApiError> {
    use std::ptr::null_mut;
    use windows_sys::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS};
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegDeleteValueW, RegOpenKeyExW, HKEY, HKEY_CURRENT_USER, KEY_SET_VALUE,
    };

    use crate::win_util::to_wide_null;

    let subkey = to_wide_null(RUN_SUBKEY);
    let value_name = to_wide_null(RUN_VALUE_NAME);
    let mut hkey: HKEY = null_mut();

    // SAFETY: Valid NUL-terminated UTF-16 subkey pointer.
    let open_status = unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            subkey.as_ptr(),
            0,
            KEY_SET_VALUE,
            &mut hkey,
        )
    };
    if open_status == ERROR_FILE_NOT_FOUND {
        return Ok(());
    }
    if open_status != ERROR_SUCCESS {
        return Err(ApiError::Config(format!(
            "打开开机自启注册表失败 (win32 error {open_status})"
        )));
    }

    // SAFETY: `hkey` is open with `KEY_SET_VALUE` and `value_name` is NUL-terminated UTF-16.
    let del_status = unsafe { RegDeleteValueW(hkey, value_name.as_ptr()) };
    unsafe {
        RegCloseKey(hkey);
    }
    if del_status == ERROR_SUCCESS || del_status == ERROR_FILE_NOT_FOUND {
        Ok(())
    } else {
        Err(ApiError::Config(format!(
            "移除开机自启注册表失败 (win32 error {del_status})"
        )))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn format_and_parse_autostart_command_with_spaces_and_cjk() {
        let exe = Path::new(r"C:\Users\张宇坤\AppData\Local\Programs\CineInsight\CineInsight.exe");
        let cmd = format_autostart_command(exe);
        assert_eq!(
            cmd,
            r#""C:\Users\张宇坤\AppData\Local\Programs\CineInsight\CineInsight.exe" --minimized"#
        );
        assert_eq!(parse_autostart_exe(&cmd).as_deref(), Some(exe));
    }

    #[test]
    fn parse_autostart_handles_unquoted_and_empty() {
        assert_eq!(
            parse_autostart_exe(r"C:\CineInsight\CineInsight.exe --minimized"),
            Some(PathBuf::from(r"C:\CineInsight\CineInsight.exe"))
        );
        assert_eq!(parse_autostart_exe("   "), None);
    }
}
