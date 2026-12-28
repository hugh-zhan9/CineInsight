use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use cineinsight_core::error::ApiError;
use directories::UserDirs;

pub const SERVICE_NAME: &str = "CineInsightDaemon";
pub const SERVICE_DISPLAY_NAME: &str = "CineInsight Media Server";

/// Observed Windows Service Control Manager (SCM) status for `CineInsightDaemon`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum WindowsServiceState {
    NotInstalled,
    Stopped,
    StartPending,
    Running,
    StopPending,
    Unknown(u32),
}

impl WindowsServiceState {
    pub fn is_installed(self) -> bool {
        !matches!(self, Self::NotInstalled)
    }

    pub fn is_running(self) -> bool {
        matches!(self, Self::Running)
    }

    pub fn is_pending(self) -> bool {
        matches!(self, Self::StartPending | Self::StopPending)
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::NotInstalled => "未安装",
            Self::Stopped => "已停止",
            Self::StartPending => "正在启动…",
            Self::Running => "运行中",
            Self::StopPending => "正在停止…",
            Self::Unknown(_) => "状态未知",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ServiceControlOp {
    Start,
    Stop,
    Uninstall,
}

/// Resolves the installing user's shared CineInsight data directory (`%USERPROFILE%\.CineInsight`),
/// matching Go's `internal/appdata/appdata.go`. Passing this via `--data-dir` when registering the
/// Windows Service ensures `LocalSystem` shares the exact same DB, thumbnails, and TLS identity as
/// User-Mode Tray Daemon.
pub fn default_user_data_dir() -> Result<PathBuf, ApiError> {
    let user_dirs =
        UserDirs::new().ok_or_else(|| ApiError::Config("无法定位当前用户目录".to_string()))?;
    Ok(user_dirs.home_dir().join(".CineInsight"))
}

/// Quotes a single argument following Win32 `CommandLineToArgvW` / Go `os.Args` rules:
/// doubles any run of backslashes preceding an embedded `"` AND doubles any trailing backslashes
/// right before the closing `"` so paths like `D:\` or `C:\Data\` never escape the closing quote.
pub fn quote_win32_arg(arg: &str) -> String {
    let mut out = String::with_capacity(arg.len() + 4);
    out.push('"');
    let mut pending_backslashes = 0usize;
    for ch in arg.chars() {
        match ch {
            '\\' => {
                pending_backslashes += 1;
            }
            '"' => {
                for _ in 0..(pending_backslashes * 2 + 1) {
                    out.push('\\');
                }
                out.push('"');
                pending_backslashes = 0;
            }
            other => {
                for _ in 0..pending_backslashes {
                    out.push('\\');
                }
                pending_backslashes = 0;
                out.push(other);
            }
        }
    }
    for _ in 0..(pending_backslashes * 2) {
        out.push('\\');
    }
    out.push('"');
    out
}

/// Formats CLI arguments for `cineinsightd.exe service install ...` (aligned with `@go-backend` #15).
pub fn build_service_install_args(
    data_dir: &Path,
    listen_addr: &str,
    ios_port: Option<i32>,
    start_now: bool,
) -> String {
    let clean_dir = crate::win_util::strip_verbatim_prefix(data_dir);
    let listen = if listen_addr.trim().is_empty() {
        "127.0.0.1:18090"
    } else {
        listen_addr.trim()
    };
    let mut parts = vec![
        "service".to_string(),
        "install".to_string(),
        "--data-dir".to_string(),
        quote_win32_arg(&clean_dir),
        "--listen".to_string(),
        listen.to_string(),
    ];
    if let Some(port) = ios_port {
        parts.push("--ios-port".to_string());
        parts.push(port.to_string());
    }
    if start_now {
        parts.push("--start".to_string());
    }
    parts.join(" ")
}

/// Formats CLI arguments for `service start|stop|uninstall`.
pub fn build_service_action_args(op: ServiceControlOp) -> &'static str {
    match op {
        ServiceControlOp::Start => "service start",
        ServiceControlOp::Stop => "service stop",
        ServiceControlOp::Uninstall => "service uninstall",
    }
}

/// Queries the SCM status of `CineInsightDaemon` read-only (zero UAC required).
pub fn query_service_state() -> WindowsServiceState {
    #[cfg(target_os = "windows")]
    {
        query_service_state_win32()
    }
    #[cfg(not(target_os = "windows"))]
    {
        WindowsServiceState::NotInstalled
    }
}

/// Installs and starts `CineInsightDaemon` via UAC-elevated `ShellExecuteExW("runas")`,
/// then polls SCM until the service settles in `Running`.
pub async fn install_and_start_service(
    daemon_exe: &Path,
    data_dir: &Path,
    listen_addr: &str,
    ios_port: Option<i32>,
    parent_hwnd: Option<isize>,
) -> Result<WindowsServiceState, ApiError> {
    let args = build_service_install_args(data_dir, listen_addr, ios_port, true);
    run_elevated_service_command(daemon_exe, &args, parent_hwnd).await?;
    poll_service_until(
        Duration::from_secs(20),
        |state| matches!(state, WindowsServiceState::Running),
        "等待 Windows 服务进入运行状态超时",
    )
    .await
}

/// Starts an already-installed `CineInsightDaemon` via UAC elevation and waits until `Running`.
pub async fn start_service(
    daemon_exe: &Path,
    parent_hwnd: Option<isize>,
) -> Result<WindowsServiceState, ApiError> {
    let args = build_service_action_args(ServiceControlOp::Start);
    run_elevated_service_command(daemon_exe, args, parent_hwnd).await?;
    poll_service_until(
        Duration::from_secs(20),
        |state| matches!(state, WindowsServiceState::Running),
        "等待 Windows 服务启动超时",
    )
    .await
}

/// Stops `CineInsightDaemon` via UAC elevation and waits until `Stopped` or `NotInstalled`.
pub async fn stop_service(
    daemon_exe: &Path,
    parent_hwnd: Option<isize>,
) -> Result<WindowsServiceState, ApiError> {
    let args = build_service_action_args(ServiceControlOp::Stop);
    run_elevated_service_command(daemon_exe, args, parent_hwnd).await?;
    poll_service_until(
        Duration::from_secs(15),
        |state| {
            matches!(
                state,
                WindowsServiceState::Stopped | WindowsServiceState::NotInstalled
            )
        },
        "等待 Windows 服务停止超时",
    )
    .await
}

/// Uninstalls `CineInsightDaemon` via UAC elevation and waits until `NotInstalled`.
pub async fn uninstall_service(
    daemon_exe: &Path,
    parent_hwnd: Option<isize>,
) -> Result<WindowsServiceState, ApiError> {
    let args = build_service_action_args(ServiceControlOp::Uninstall);
    run_elevated_service_command(daemon_exe, args, parent_hwnd).await?;
    poll_service_until(
        Duration::from_secs(15),
        |state| matches!(state, WindowsServiceState::NotInstalled),
        "等待 Windows 服务卸载完成超时",
    )
    .await
}

async fn poll_service_until<F>(
    timeout: Duration,
    predicate: F,
    timeout_msg: &str,
) -> Result<WindowsServiceState, ApiError>
where
    F: Fn(WindowsServiceState) -> bool,
{
    let deadline = Instant::now() + timeout;
    loop {
        let state = tokio::task::spawn_blocking(query_service_state)
            .await
            .map_err(|e| ApiError::Config(format!("查询服务状态失败: {e}")))?;
        if predicate(state) {
            return Ok(state);
        }
        if Instant::now() >= deadline {
            return Err(ApiError::Config(format!(
                "{timeout_msg}（当前状态：{}）",
                state.label()
            )));
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
}

async fn run_elevated_service_command(
    daemon_exe: &Path,
    args: &str,
    parent_hwnd: Option<isize>,
) -> Result<(), ApiError> {
    let exe = daemon_exe.to_path_buf();
    let args = args.to_string();
    tokio::task::spawn_blocking(move || run_elevated_blocking(&exe, &args, parent_hwnd))
        .await
        .map_err(|e| ApiError::Config(format!("调用管理员服务命令失败: {e}")))?
}

#[cfg(target_os = "windows")]
fn query_service_state_win32() -> WindowsServiceState {
    use std::ptr::null;
    use windows_sys::Win32::Foundation::{GetLastError, ERROR_SERVICE_DOES_NOT_EXIST};
    use windows_sys::Win32::System::Services::{
        CloseServiceHandle, OpenSCManagerW, OpenServiceW, QueryServiceStatus, SC_MANAGER_CONNECT,
        SERVICE_QUERY_STATUS, SERVICE_STATUS,
    };

    use crate::win_util::to_wide_null;

    // SAFETY: Read-only SCM open with `SC_MANAGER_CONNECT` (no elevation required).
    let scm = unsafe { OpenSCManagerW(null(), null(), SC_MANAGER_CONNECT) };
    if scm.is_null() {
        return WindowsServiceState::NotInstalled;
    }

    let svc_name = to_wide_null(SERVICE_NAME);
    // SAFETY: `scm` is valid and `svc_name` is NUL-terminated UTF-16.
    let svc = unsafe { OpenServiceW(scm, svc_name.as_ptr(), SERVICE_QUERY_STATUS) };
    if svc.is_null() {
        let err = unsafe { GetLastError() };
        unsafe {
            CloseServiceHandle(scm);
        }
        if err == ERROR_SERVICE_DOES_NOT_EXIST {
            return WindowsServiceState::NotInstalled;
        }
        return WindowsServiceState::Unknown(err);
    }

    let mut status: SERVICE_STATUS = unsafe { std::mem::zeroed() };
    // SAFETY: `svc` is a valid service handle and `status` is writable.
    let ok = unsafe { QueryServiceStatus(svc, &mut status) };
    let state = if ok == 0 {
        let err = unsafe { GetLastError() };
        WindowsServiceState::Unknown(err)
    } else {
        map_scm_state(status.dwCurrentState)
    };

    unsafe {
        CloseServiceHandle(svc);
        CloseServiceHandle(scm);
    }
    state
}

#[cfg(target_os = "windows")]
fn map_scm_state(raw: u32) -> WindowsServiceState {
    use windows_sys::Win32::System::Services::{
        SERVICE_RUNNING, SERVICE_START_PENDING, SERVICE_STOPPED, SERVICE_STOP_PENDING,
    };
    match raw {
        SERVICE_STOPPED => WindowsServiceState::Stopped,
        SERVICE_START_PENDING => WindowsServiceState::StartPending,
        SERVICE_RUNNING => WindowsServiceState::Running,
        SERVICE_STOP_PENDING => WindowsServiceState::StopPending,
        other => WindowsServiceState::Unknown(other),
    }
}

#[cfg(target_os = "windows")]
fn run_elevated_blocking(
    daemon_exe: &Path,
    args: &str,
    parent_hwnd: Option<isize>,
) -> Result<(), ApiError> {
    use windows_sys::Win32::Foundation::{
        CloseHandle, GetLastError, ERROR_CANCELLED, HWND, WAIT_OBJECT_0,
    };
    use windows_sys::Win32::System::Threading::{GetExitCodeProcess, WaitForSingleObject};
    use windows_sys::Win32::UI::Shell::{
        ShellExecuteExW, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW,
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::SW_HIDE;

    use crate::win_util::{strip_verbatim_prefix, to_wide_null};

    if !daemon_exe.exists() {
        return Err(ApiError::Config(format!(
            "未找到 cineinsightd.exe：{}",
            daemon_exe.display()
        )));
    }

    let clean_exe = strip_verbatim_prefix(daemon_exe);
    let verb = to_wide_null("runas");
    let file = to_wide_null(&clean_exe);
    let params = to_wide_null(args);
    let work_dir = daemon_exe
        .parent()
        .map(|p| to_wide_null(&strip_verbatim_prefix(p)));

    // SAFETY: `SHELLEXECUTEINFOW` is a C struct whose zeroed union is valid; `cbSize` is set.
    let mut sei: SHELLEXECUTEINFOW = unsafe { std::mem::zeroed() };
    sei.cbSize = std::mem::size_of::<SHELLEXECUTEINFOW>() as u32;
    sei.fMask = SEE_MASK_NOCLOSEPROCESS;
    sei.hwnd = parent_hwnd.unwrap_or(0) as HWND;
    sei.lpVerb = verb.as_ptr();
    sei.lpFile = file.as_ptr();
    sei.lpParameters = params.as_ptr();
    sei.lpDirectory = work_dir
        .as_ref()
        .map_or(std::ptr::null(), |w| w.as_ptr());
    sei.nShow = SW_HIDE;

    // SAFETY: All wide string buffers live beyond `ShellExecuteExW` returning.
    let ok = unsafe { ShellExecuteExW(&mut sei) };
    if ok == 0 {
        let err = unsafe { GetLastError() };
        if err == ERROR_CANCELLED {
            return Err(ApiError::Config("已取消管理员授权".to_string()));
        }
        return Err(ApiError::Config(format!(
            "请求管理员权限执行服务操作失败 (win32 error {err})"
        )));
    }

    if !sei.hProcess.is_null() {
        // SAFETY: `sei.hProcess` is a valid process handle returned due to `SEE_MASK_NOCLOSEPROCESS`.
        let wait = unsafe { WaitForSingleObject(sei.hProcess, 30_000) };
        let mut exit_code: u32 = 0;
        let got_code = unsafe { GetExitCodeProcess(sei.hProcess, &mut exit_code) };
        unsafe {
            CloseHandle(sei.hProcess);
        }
        if wait != WAIT_OBJECT_0 {
            return Err(ApiError::Config("等待服务管理命令执行超时".to_string()));
        }
        if got_code != 0 && exit_code != 0 {
            return Err(ApiError::Config(format!(
                "Windows 服务命令返回失败（退出码 {exit_code}）"
            )));
        }
    }

    Ok(())
}

#[cfg(not(target_os = "windows"))]
fn run_elevated_blocking(
    _daemon_exe: &Path,
    _args: &str,
    _parent_hwnd: Option<isize>,
) -> Result<(), ApiError> {
    Err(ApiError::Config(
        "Windows 服务管理仅在 Windows 平台可用".to_string(),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn build_service_install_args_formats_all_flags() {
        let args = build_service_install_args(
            Path::new(r"C:\Users\Demo User\.CineInsight"),
            "127.0.0.1:18090",
            Some(18445),
            true,
        );
        assert_eq!(
            args,
            r#"service install --data-dir "C:\Users\Demo User\.CineInsight" --listen 127.0.0.1:18090 --ios-port 18445 --start"#
        );

        let minimal = build_service_install_args(
            Path::new(r"C:\Data\.CineInsight"),
            "",
            None,
            false,
        );
        assert_eq!(
            minimal,
            r#"service install --data-dir "C:\Data\.CineInsight" --listen 127.0.0.1:18090"#
        );
    }

    #[test]
    fn quote_win32_arg_escapes_trailing_backslashes_and_quotes() {
        assert_eq!(quote_win32_arg(r"D:\"), r#""D:\\""#);
        assert_eq!(quote_win32_arg(r"C:\Data\"), r#""C:\Data\\""#);
        assert_eq!(quote_win32_arg(r"C:\Data\\"), r#""C:\Data\\\\""#);
        assert_eq!(quote_win32_arg(r#"C:\a"b\c\"#), r#""C:\a\"b\c\\""#);
        assert_eq!(
            build_service_install_args(Path::new(r"\\?\D:\"), "127.0.0.1:18090", None, true),
            r#"service install --data-dir "D:\\" --listen 127.0.0.1:18090 --start"#
        );
    }

    #[test]
    fn service_action_args_match_go_cli() {
        assert_eq!(
            build_service_action_args(ServiceControlOp::Start),
            "service start"
        );
        assert_eq!(
            build_service_action_args(ServiceControlOp::Stop),
            "service stop"
        );
        assert_eq!(
            build_service_action_args(ServiceControlOp::Uninstall),
            "service uninstall"
        );
    }

    #[test]
    fn default_user_data_dir_ends_with_dot_cineinsight() {
        let dir = default_user_data_dir().expect("home dir available");
        assert_eq!(dir.file_name().and_then(|s| s.to_str()), Some(".CineInsight"));
    }
}
