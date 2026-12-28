//! Dynamic `libmpv` (`libmpv-2.dll` / `mpv-2.dll` on Windows; `libmpv.2.dylib` on macOS) loader
//! via `libloading 0.9.1`, with graceful degradation when the shared library is absent.

use std::ffi::{CStr, OsStr};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use libloading::Library;

use crate::ffi::{
    MpvCommandFn, MpvCreateFn, MpvErrorStringFn, MpvFreeFn, MpvGetPropertyFn, MpvInitializeFn,
    MpvRenderContextCreateFn, MpvRenderContextFreeFn, MpvRenderContextRenderFn,
    MpvRenderContextSetUpdateCallbackFn, MpvRenderContextUpdateFn, MpvSetOptionFn,
    MpvSetOptionStringFn, MpvSetPropertyFn, MpvTerminateDestroyFn, MpvWaitEventFn,
};

pub const ENV_LIBMPV_PATH: &str = "CINEINSIGHT_LIBMPV_PATH";

/// Result of probing dynamic `libmpv` availability (used by Settings -> 播放 & `--self-check`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LibmpvAvailability {
    Available {
        path: PathBuf,
    },
    Missing {
        searched_paths: Vec<PathBuf>,
        reason: String,
    },
}

impl LibmpvAvailability {
    pub fn is_available(&self) -> bool {
        matches!(self, Self::Available { .. })
    }

    pub fn loaded_path(&self) -> Option<&Path> {
        match self {
            Self::Available { path } => Some(path.as_path()),
            Self::Missing { .. } => None,
        }
    }

    pub fn status_label(&self) -> String {
        match self {
            Self::Available { path } => {
                let name = path
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("libmpv");
                format!("已就绪（{name}）")
            }
            Self::Missing { .. } => {
                "未检测到 libmpv-2.dll（可将 DLL 置于程序目录或使用外部播放器）".to_string()
            }
        }
    }
}

/// Process-lifetime dynamically loaded `libmpv` symbol table (all 16 C ABI entry points).
pub struct MpvLibrary {
    // Keep the loaded DLL/dylib resident for the lifetime of all resolved function pointers.
    _library: Library,
    pub path: PathBuf,

    pub mpv_create: MpvCreateFn,
    pub mpv_initialize: MpvInitializeFn,
    pub mpv_set_option_string: MpvSetOptionStringFn,
    pub mpv_set_option: MpvSetOptionFn,
    pub mpv_set_property: MpvSetPropertyFn,
    pub mpv_get_property: MpvGetPropertyFn,
    pub mpv_free: MpvFreeFn,
    pub mpv_command: MpvCommandFn,
    pub mpv_wait_event: MpvWaitEventFn,
    pub mpv_error_string: MpvErrorStringFn,
    pub mpv_terminate_destroy: MpvTerminateDestroyFn,
    pub mpv_render_context_create: MpvRenderContextCreateFn,
    pub mpv_render_context_render: MpvRenderContextRenderFn,
    pub mpv_render_context_update: MpvRenderContextUpdateFn,
    pub mpv_render_context_set_update_callback: MpvRenderContextSetUpdateCallbackFn,
    pub mpv_render_context_free: MpvRenderContextFreeFn,
}

// SAFETY: `Library` holds an OS module handle and all resolved function pointers are immutable
// C entry points safe to share across threads (`libmpv` handles internal locking).
unsafe impl Send for MpvLibrary {}
unsafe impl Sync for MpvLibrary {}

impl std::fmt::Debug for MpvLibrary {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("MpvLibrary")
            .field("path", &self.path)
            .finish()
    }
}

static LOADED_LIBRARY: Mutex<Option<Arc<MpvLibrary>>> = Mutex::new(None);

impl MpvLibrary {
    /// Returns the cached `MpvLibrary` or searches standard Windows/macOS/Linux candidate paths.
    pub fn load() -> Result<Arc<Self>, String> {
        if let Ok(guard) = LOADED_LIBRARY.lock() {
            if let Some(lib) = guard.as_ref() {
                return Ok(lib.clone());
            }
        }

        let candidates = candidate_library_paths();
        let mut last_err = String::from("未找到 libmpv 动态库");
        for candidate in &candidates {
            // Skip explicit filesystem paths that clearly don't exist; still try bare DLL names
            // (no directory component) so OS `LoadLibraryW` / `dlopen` searches system PATH.
            let is_bare_name = candidate.parent().is_none_or(|p| p.as_os_str().is_empty());
            if !is_bare_name && !candidate.is_file() {
                continue;
            }
            match Self::load_from_path(candidate) {
                Ok(lib) => {
                    if let Ok(mut guard) = LOADED_LIBRARY.lock() {
                        *guard = Some(lib.clone());
                    }
                    return Ok(lib);
                }
                Err(err) => {
                    last_err = err;
                }
            }
        }

        Err(last_err)
    }

    /// Dynamically loads `libmpv` from an explicit path or bare library filename and resolves all
    /// 16 required C ABI symbols.
    pub fn load_from_path(path: impl AsRef<Path>) -> Result<Arc<Self>, String> {
        let path_ref = path.as_ref();
        // SAFETY: Loading a native shared library; every symbol is verified with its exact C ABI.
        let lib = unsafe { Library::new(path_ref.as_os_str()) }
            .map_err(|e| format!("无法加载 {}：{e}", path_ref.display()))?;

        macro_rules! load_sym {
            ($name:literal, $ty:ty) => {{
                let sym = unsafe { lib.get::<$ty>($name) }.map_err(|e| {
                    let clean = String::from_utf8_lossy($name);
                    let clean = clean.trim_end_matches('\0');
                    format!("libmpv 缺少符号 {clean}：{e}")
                })?;
                *sym
            }};
        }

        let loaded = Self {
            mpv_create: load_sym!(b"mpv_create\0", MpvCreateFn),
            mpv_initialize: load_sym!(b"mpv_initialize\0", MpvInitializeFn),
            mpv_set_option_string: load_sym!(b"mpv_set_option_string\0", MpvSetOptionStringFn),
            mpv_set_option: load_sym!(b"mpv_set_option\0", MpvSetOptionFn),
            mpv_set_property: load_sym!(b"mpv_set_property\0", MpvSetPropertyFn),
            mpv_get_property: load_sym!(b"mpv_get_property\0", MpvGetPropertyFn),
            mpv_free: load_sym!(b"mpv_free\0", MpvFreeFn),
            mpv_command: load_sym!(b"mpv_command\0", MpvCommandFn),
            mpv_wait_event: load_sym!(b"mpv_wait_event\0", MpvWaitEventFn),
            mpv_error_string: load_sym!(b"mpv_error_string\0", MpvErrorStringFn),
            mpv_terminate_destroy: load_sym!(b"mpv_terminate_destroy\0", MpvTerminateDestroyFn),
            mpv_render_context_create: load_sym!(
                b"mpv_render_context_create\0",
                MpvRenderContextCreateFn
            ),
            mpv_render_context_render: load_sym!(
                b"mpv_render_context_render\0",
                MpvRenderContextRenderFn
            ),
            mpv_render_context_update: load_sym!(
                b"mpv_render_context_update\0",
                MpvRenderContextUpdateFn
            ),
            mpv_render_context_set_update_callback: load_sym!(
                b"mpv_render_context_set_update_callback\0",
                MpvRenderContextSetUpdateCallbackFn
            ),
            mpv_render_context_free: load_sym!(
                b"mpv_render_context_free\0",
                MpvRenderContextFreeFn
            ),
            _library: lib,
            path: path_ref.to_path_buf(),
        };

        Ok(Arc::new(loaded))
    }

    /// Formats a negative libmpv error code into a UTF-8 string.
    pub fn error_string(&self, code: std::ffi::c_int) -> String {
        // SAFETY: `mpv_error_string` returns a static NUL-terminated C string.
        let ptr = unsafe { (self.mpv_error_string)(code) };
        if ptr.is_null() {
            return format!("mpv error {code}");
        }
        unsafe { CStr::from_ptr(ptr) }
            .to_string_lossy()
            .into_owned()
    }
}

/// Probes whether `libmpv` can be dynamically loaded in the current environment.
pub fn probe_libmpv() -> LibmpvAvailability {
    match MpvLibrary::load() {
        Ok(lib) => LibmpvAvailability::Available {
            path: lib.path.clone(),
        },
        Err(reason) => LibmpvAvailability::Missing {
            searched_paths: candidate_library_paths(),
            reason,
        },
    }
}

/// Returns ordered search candidates for `libmpv` on the active platform.
pub fn candidate_library_paths() -> Vec<PathBuf> {
    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()));
    let cwd = std::env::current_dir().ok();
    let env_override = std::env::var_os(ENV_LIBMPV_PATH);
    let runtime_dir = std::env::var_os("CINEINSIGHT_NATIVE_RUNTIME_DIR");
    build_candidate_paths(
        exe_dir.as_deref(),
        cwd.as_deref(),
        env_override.as_deref(),
        runtime_dir.as_deref(),
        cfg!(target_os = "windows"),
        cfg!(target_os = "macos"),
    )
}

/// Pure, unit-testable candidate path builder covering Windows, macOS, and Linux layouts.
pub fn build_candidate_paths(
    exe_dir: Option<&Path>,
    cwd: Option<&Path>,
    env_override: Option<&OsStr>,
    runtime_dir: Option<&OsStr>,
    is_windows: bool,
    is_macos: bool,
) -> Vec<PathBuf> {
    let mut out = Vec::new();

    if let Some(env_p) = env_override.filter(|s| !s.is_empty()) {
        out.push(PathBuf::from(env_p));
    }

    if is_windows {
        if let Some(dir) = exe_dir {
            out.push(dir.join("libmpv-2.dll"));
            out.push(dir.join("mpv-2.dll"));
            out.push(dir.join("runtime").join("libmpv-2.dll"));
            out.push(dir.join("runtime").join("mpv-2.dll"));
        }
        if let Some(rt) = runtime_dir.filter(|s| !s.is_empty()) {
            let rt_dir = PathBuf::from(rt);
            out.push(rt_dir.join("libmpv-2.dll"));
            out.push(rt_dir.join("mpv-2.dll"));
        }
        if let Some(dir) = cwd {
            out.push(dir.join("dist").join("stage").join("libmpv-2.dll"));
            out.push(dir.join("dist").join("stage").join("mpv-2.dll"));
        }
        // Bare DLL names delegate to Windows standard DLL/PATH search order.
        out.push(PathBuf::from("libmpv-2.dll"));
        out.push(PathBuf::from("mpv-2.dll"));
    } else if is_macos {
        if let Some(dir) = exe_dir {
            out.push(dir.join("libmpv.2.dylib"));
            out.push(
                dir.join("..")
                    .join("Resources")
                    .join("native-playback")
                    .join("lib")
                    .join("libmpv.2.dylib"),
            );
        }
        if let Some(rt) = runtime_dir.filter(|s| !s.is_empty()) {
            out.push(PathBuf::from(rt).join("lib").join("libmpv.2.dylib"));
        }
        if let Some(dir) = cwd {
            out.push(
                dir.join("build")
                    .join("native-playback")
                    .join("runtime")
                    .join("lib")
                    .join("libmpv.2.dylib"),
            );
        }
        out.push(PathBuf::from("/opt/homebrew/lib/libmpv.2.dylib"));
        out.push(PathBuf::from("/usr/local/lib/libmpv.2.dylib"));
        out.push(PathBuf::from("libmpv.2.dylib"));
    } else {
        if let Some(dir) = exe_dir {
            out.push(dir.join("libmpv.so.2"));
            out.push(dir.join("lib").join("libmpv.so.2"));
        }
        out.push(PathBuf::from("libmpv.so.2"));
    }

    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_candidate_order_matches_spec() {
        let paths = build_candidate_paths(
            Some(Path::new(r"C:\Apps\CineInsight")),
            None,
            None,
            None,
            true,
            false,
        );
        let names: Vec<String> = paths
            .iter()
            .map(|p| p.to_string_lossy().replace('\\', "/"))
            .collect();
        assert_eq!(names[0], "C:/Apps/CineInsight/libmpv-2.dll");
        assert_eq!(names[1], "C:/Apps/CineInsight/mpv-2.dll");
        assert_eq!(names[2], "C:/Apps/CineInsight/runtime/libmpv-2.dll");
        assert_eq!(names[3], "C:/Apps/CineInsight/runtime/mpv-2.dll");
        assert!(names.contains(&"libmpv-2.dll".to_string()));
        assert!(names.contains(&"mpv-2.dll".to_string()));
    }

    #[test]
    fn env_override_has_highest_priority() {
        let paths = build_candidate_paths(
            Some(Path::new(r"C:\Apps\CineInsight")),
            None,
            Some(OsStr::new(r"D:\custom\mpv-2.dll")),
            None,
            true,
            false,
        );
        assert_eq!(paths[0], PathBuf::from(r"D:\custom\mpv-2.dll"));
    }

    #[test]
    fn missing_library_returns_descriptive_error() {
        let err = MpvLibrary::load_from_path("/definitely/nonexistent/libmpv-2.dll").unwrap_err();
        assert!(err.contains("无法加载"));
    }

    #[test]
    fn availability_labels_are_clear() {
        let ok = LibmpvAvailability::Available {
            path: PathBuf::from(r"C:\CineInsight\libmpv-2.dll"),
        };
        assert!(ok.is_available());
        assert!(ok.status_label().contains("libmpv-2.dll"));

        let missing = LibmpvAvailability::Missing {
            searched_paths: vec![],
            reason: "not found".into(),
        };
        assert!(!missing.is_available());
        assert!(missing.status_label().contains("未检测到"));
    }
}
