use cineinsight_core::error::ApiError;

pub const INSTANCE_MUTEX_NAME: &str = "Local\\CineInsightDesktopApp";

/// Holds the single-instance Win32 Named Mutex for the lifetime of the desktop GUI process.
/// When a second `CineInsight.exe` launches, `acquire_or_wake()` broadcasts the registered
/// `CineInsight.WakeMainWindow` message to raise the existing tray-hidden window and returns
/// `Ok(None)` so the duplicate process exits immediately.
#[derive(Debug)]
pub struct SingleInstanceGuard {
    #[cfg(target_os = "windows")]
    mutex_handle: usize,
}

impl SingleInstanceGuard {
    /// Attempts to claim single-instance ownership.
    /// - `Ok(Some(guard))`: this is the primary instance; keep `guard` alive until app exit.
    /// - `Ok(None)`: another instance is already running and has been signaled to wake/focus.
    pub fn acquire_or_wake() -> Result<Option<Self>, ApiError> {
        #[cfg(target_os = "windows")]
        {
            use std::ptr::null;
            use windows_sys::Win32::Foundation::{
                CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, FALSE,
            };
            use windows_sys::Win32::System::Threading::CreateMutexW;

            use crate::win_util::to_wide_null;

            let name = to_wide_null(INSTANCE_MUTEX_NAME);
            // SAFETY: Valid NUL-terminated UTF-16 mutex name.
            let handle = unsafe { CreateMutexW(null(), FALSE, name.as_ptr()) };
            if handle.is_null() {
                let err = unsafe { GetLastError() };
                return Err(ApiError::Config(format!(
                    "创建单实例互斥锁失败 (win32 error {err})"
                )));
            }
            let last_err = unsafe { GetLastError() };
            if last_err == ERROR_ALREADY_EXISTS {
                unsafe {
                    CloseHandle(handle);
                }
                wake_existing_instance();
                return Ok(None);
            }
            Ok(Some(Self {
                mutex_handle: handle as usize,
            }))
        }

        #[cfg(not(target_os = "windows"))]
        {
            Ok(Some(Self {}))
        }
    }
}

/// Broadcasts the registered `CineInsight.WakeMainWindow` message non-blockingly so any existing
/// CineInsight window restores and focuses itself.
pub fn wake_existing_instance() {
    #[cfg(target_os = "windows")]
    {
        use windows_sys::Win32::UI::WindowsAndMessaging::{
            RegisterWindowMessageW, SendNotifyMessageW, HWND_BROADCAST,
        };

        use crate::win_util::to_wide_null;
        use crate::window_chrome::WAKE_MESSAGE_NAME;

        let wide = to_wide_null(WAKE_MESSAGE_NAME);
        // SAFETY: Valid NUL-terminated UTF-16 message name; `SendNotifyMessageW` is non-blocking.
        unsafe {
            let msg = RegisterWindowMessageW(wide.as_ptr());
            if msg != 0 {
                SendNotifyMessageW(HWND_BROADCAST, msg, 0, 0);
            }
        }
    }
}

#[cfg(target_os = "windows")]
impl Drop for SingleInstanceGuard {
    fn drop(&mut self) {
        if self.mutex_handle != 0 {
            // SAFETY: `mutex_handle` was created by `CreateMutexW` and is closed once on Drop.
            unsafe {
                windows_sys::Win32::Foundation::CloseHandle(
                    self.mutex_handle as windows_sys::Win32::Foundation::HANDLE,
                );
            }
            self.mutex_handle = 0;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn single_instance_acquires_cleanly() {
        let guard = SingleInstanceGuard::acquire_or_wake().expect("acquire");
        assert!(guard.is_some());
    }
}
