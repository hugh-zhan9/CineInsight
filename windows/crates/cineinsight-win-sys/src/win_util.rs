use std::fs;
use std::path::{Path, PathBuf};

use cineinsight_core::error::ApiError;

/// Encodes a Rust string into a NUL-terminated UTF-16 vector for Win32 `*W` APIs.
#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
pub(crate) fn to_wide_null(s: &str) -> Vec<u16> {
    let mut wide: Vec<u16> = s.encode_utf16().collect();
    wide.push(0);
    wide
}

/// Decodes a UTF-16 slice up to the first NUL terminator (if any).
#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
pub(crate) fn from_wide_slice(slice: &[u16]) -> String {
    let end = slice.iter().position(|&c| c == 0).unwrap_or(slice.len());
    String::from_utf16_lossy(&slice[..end])
}

/// Returns the directory containing the currently running executable.
pub(crate) fn current_exe_dir() -> Option<PathBuf> {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
}

/// Atomically writes bytes to `path` via a sibling `.tmp` file + OS atomic replace.
/// On Windows, uses `MoveFileExW(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)` so
/// replacing an existing destination succeeds even when `std::fs::rename` semantics vary.
pub(crate) fn atomic_write_bytes(path: &Path, bytes: &[u8]) -> Result<(), ApiError> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| ApiError::Io(e.to_string()))?;
    }
    let file_name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("cineinsight");
    let tmp_path = path.with_file_name(format!("{file_name}.tmp"));
    fs::write(&tmp_path, bytes).map_err(|e| ApiError::Io(e.to_string()))?;

    #[cfg(target_os = "windows")]
    {
        use windows_sys::Win32::Foundation::GetLastError;
        use windows_sys::Win32::Storage::FileSystem::{
            MoveFileExW, MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH,
        };

        let src = to_wide_null(&tmp_path.to_string_lossy());
        let dst = to_wide_null(&path.to_string_lossy());
        // SAFETY: Both pointers are valid NUL-terminated UTF-16 buffers for the duration of the call.
        let ok = unsafe {
            MoveFileExW(
                src.as_ptr(),
                dst.as_ptr(),
                MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH,
            )
        };
        if ok == 0 {
            let err = unsafe { GetLastError() };
            let _ = fs::remove_file(&tmp_path);
            return Err(ApiError::Io(format!(
                "MoveFileExW failed (win32 error {err})"
            )));
        }
        Ok(())
    }

    #[cfg(not(target_os = "windows"))]
    {
        fs::rename(&tmp_path, path).map_err(|e| {
            let _ = fs::remove_file(&tmp_path);
            ApiError::Io(e.to_string())
        })
    }
}

/// Strips the Win32 verbatim prefix (`\\?\`) if present so `explorer.exe` and external players
/// receive a clean standard Windows path.
pub(crate) fn strip_verbatim_prefix(path: &Path) -> String {
    let raw = path.to_string_lossy();
    if let Some(rest) = raw.strip_prefix(r"\\?\UNC\") {
        format!(r"\\{rest}")
    } else if let Some(rest) = raw.strip_prefix(r"\\?\") {
        rest.to_string()
    } else {
        raw.into_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wide_roundtrip_handles_cjk() {
        let input = "析微影策 C:\\影片\\测试.mp4";
        let wide = to_wide_null(input);
        assert_eq!(*wide.last().unwrap(), 0);
        assert_eq!(from_wide_slice(&wide), input);
    }

    #[test]
    fn strip_verbatim_prefix_normalizes_paths() {
        assert_eq!(
            strip_verbatim_prefix(Path::new(r"\\?\D:\Movies\film.mkv")),
            r"D:\Movies\film.mkv"
        );
        assert_eq!(
            strip_verbatim_prefix(Path::new(r"\\?\UNC\nas\share\film.mkv")),
            r"\\nas\share\film.mkv"
        );
        assert_eq!(
            strip_verbatim_prefix(Path::new(r"C:\Users\demo\a.mp4")),
            r"C:\Users\demo\a.mp4"
        );
    }
}
