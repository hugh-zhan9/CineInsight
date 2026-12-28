use std::fs::{self, File, OpenOptions};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use cineinsight_core::config::ClientConfig;
use cineinsight_core::error::ApiError;
use rand::RngExt;

use crate::service::{
    self, install_and_start_service, query_service_state, uninstall_service, WindowsServiceState,
};
use crate::win_util::current_exe_dir;

pub const DEFAULT_LISTEN_ADDR: &str = "127.0.0.1:18090";
pub const DEFAULT_PING_URL: &str = "http://127.0.0.1:18090/api/ios/v1/ping";
pub const DEFAULT_MAX_LOG_BYTES: u64 = 10 * 1024 * 1024; // 10 MiB
pub const DEFAULT_STARTUP_TIMEOUT: Duration = Duration::from_secs(20);
pub const DEFAULT_SHUTDOWN_TIMEOUT: Duration = Duration::from_secs(10);

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DaemonState {
    Idle,
    Checking,
    Starting,
    RunningManaged { pid: u32 },
    RunningWindowsService,
    RunningExternal,
    BinaryMissing,
    Failed(String),
}

impl DaemonState {
    pub fn is_healthy(&self) -> bool {
        matches!(
            self,
            Self::RunningManaged { .. } | Self::RunningWindowsService | Self::RunningExternal
        )
    }

    pub fn label(&self) -> String {
        match self {
            Self::Idle => "未启动".to_string(),
            Self::Checking => "正在检测本机引擎…".to_string(),
            Self::Starting => "正在启动本机引擎…".to_string(),
            Self::RunningManaged { .. } => "本机引擎运行中（托盘模式）".to_string(),
            Self::RunningWindowsService => "本机引擎运行中（Windows 服务）".to_string(),
            Self::RunningExternal => "已连接外部本机引擎".to_string(),
            Self::BinaryMissing => "未找到 cineinsightd.exe".to_string(),
            Self::Failed(msg) => format!("引擎异常：{msg}"),
        }
    }
}

#[derive(Debug, Clone)]
pub struct DaemonConfig {
    pub listen_addr: String,
    pub ping_url: String,
    pub log_path: PathBuf,
    pub max_log_bytes: u64,
    pub startup_timeout: Duration,
    pub shutdown_timeout: Duration,
    pub explicit_binary_path: Option<PathBuf>,
}

impl DaemonConfig {
    pub fn default_config() -> Self {
        let log_dir = ClientConfig::default_config_dir()
            .unwrap_or_else(|_| std::env::temp_dir().join("CineInsight"))
            .join("logs");
        Self {
            listen_addr: DEFAULT_LISTEN_ADDR.to_string(),
            ping_url: DEFAULT_PING_URL.to_string(),
            log_path: log_dir.join("cineinsightd.log"),
            max_log_bytes: DEFAULT_MAX_LOG_BYTES,
            startup_timeout: DEFAULT_STARTUP_TIMEOUT,
            shutdown_timeout: DEFAULT_SHUTDOWN_TIMEOUT,
            explicit_binary_path: None,
        }
    }
}

struct ManagedProcess {
    child: Child,
    #[cfg(target_os = "windows")]
    shutdown_event: Option<usize>, // Raw HANDLE stored as usize for Send safety.
}

impl ManagedProcess {
    fn pid(&self) -> u32 {
        self.child.id()
    }

    fn is_running(&mut self) -> bool {
        matches!(self.child.try_wait(), Ok(None))
    }

    fn stop_gracefully(&mut self, timeout: Duration) {
        #[cfg(target_os = "windows")]
        {
            use windows_sys::Win32::Foundation::{CloseHandle, HANDLE};
            use windows_sys::Win32::System::Threading::SetEvent;

            if let Some(raw_handle) = self.shutdown_event.take() {
                let handle = raw_handle as HANDLE;
                if !handle.is_null() {
                    // SAFETY: `handle` was created by `CreateEventW` and owned exclusively here.
                    unsafe {
                        SetEvent(handle);
                    }
                    let deadline = Instant::now() + timeout;
                    while Instant::now() < deadline {
                        if !self.is_running() {
                            break;
                        }
                        std::thread::sleep(Duration::from_millis(50));
                    }
                    unsafe {
                        CloseHandle(handle);
                    }
                }
            }
            if self.is_running() {
                let _ = self.child.kill();
                let _ = self.child.wait();
            }
        }

        #[cfg(not(target_os = "windows"))]
        {
            let _ = timeout;
            if self.is_running() {
                let _ = self.child.kill();
                let _ = self.child.wait();
            }
        }
    }
}

impl Drop for ManagedProcess {
    fn drop(&mut self) {
        #[cfg(target_os = "windows")]
        if let Some(raw_handle) = self.shutdown_event.take() {
            let handle = raw_handle as windows_sys::Win32::Foundation::HANDLE;
            if !handle.is_null() {
                // SAFETY: `handle` was created by `CreateEventW` and is closed once on Drop.
                unsafe {
                    windows_sys::Win32::Foundation::CloseHandle(handle);
                }
            }
        }
    }
}

struct SupervisorInner {
    state: DaemonState,
    resolved_binary: Option<PathBuf>,
    managed: Option<ManagedProcess>,
}

/// Hybrid Windows Daemon & Windows Service lifecycle supervisor for `cineinsightd.exe`.
///
/// Guarantees:
/// - Serializes all lifecycle transitions (`ensure_running`, `restart_managed`, Windows Service
///   install/start/stop/uninstall) with an async mutex so concurrent callers never double-spawn.
/// - Never spawns a competing process on `:18090` if `CineInsightDaemon` Windows Service
///   is `Running`, `StartPending`, or `StopPending`, or if an external daemon answers `/ping`.
/// - Spawns user-mode `cineinsightd.exe` with `CREATE_NO_WINDOW` + named Win32 shutdown event.
/// - Cleanly stops **only** the child process spawned by this supervisor (never kills an external
///   daemon or the Windows Service).
#[derive(Clone)]
pub struct DaemonSupervisor {
    config: Arc<DaemonConfig>,
    inner: Arc<Mutex<SupervisorInner>>,
    op_lock: Arc<tokio::sync::Mutex<()>>,
    http: reqwest::Client,
}

impl std::fmt::Debug for DaemonSupervisor {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("DaemonSupervisor")
            .field("listen_addr", &self.config.listen_addr)
            .field("state", &self.state())
            .finish()
    }
}

impl DaemonSupervisor {
    pub fn new(config: DaemonConfig) -> Self {
        cineinsight_core::init_crypto_provider();
        let http = reqwest::Client::builder()
            .no_proxy()
            .build()
            .unwrap_or_else(|_| reqwest::Client::new());
        Self {
            config: Arc::new(config),
            inner: Arc::new(Mutex::new(SupervisorInner {
                state: DaemonState::Idle,
                resolved_binary: None,
                managed: None,
            })),
            op_lock: Arc::new(tokio::sync::Mutex::new(())),
            http,
        }
    }

    pub fn with_defaults() -> Self {
        Self::new(DaemonConfig::default_config())
    }

    pub fn state(&self) -> DaemonState {
        self.inner
            .lock()
            .map(|g| g.state.clone())
            .unwrap_or(DaemonState::Idle)
    }

    pub fn resolved_binary_path(&self) -> Option<PathBuf> {
        self.inner
            .lock()
            .ok()
            .and_then(|g| g.resolved_binary.clone())
            .or_else(|| self.locate_daemon_binary())
    }

    pub fn log_path(&self) -> &Path {
        &self.config.log_path
    }

    pub fn logs_dir(&self) -> PathBuf {
        self.config
            .log_path
            .parent()
            .map(|p| p.to_path_buf())
            .unwrap_or_else(|| PathBuf::from("."))
    }

    /// Ensures a local `cineinsightd` instance is reachable on `:18090`:
    /// 1. Serializes concurrent callers via `op_lock`.
    /// 2. Queries SCM status (read-only, no UAC) and waits out `StartPending`/`StopPending`.
    /// 3. Probes `GET /api/ios/v1/ping` (1.5s) and attaches cleanly without port collision.
    /// 4. If a managed child is already alive (e.g. still warming up), waits on it instead of
    ///    spawning a duplicate.
    /// 5. Otherwise spawns bundled `cineinsightd.exe` with `CREATE_NO_WINDOW` + shutdown event.
    pub async fn ensure_running(&self) -> DaemonState {
        let _guard = self.op_lock.lock().await;
        self.ensure_running_locked().await
    }

    async fn ensure_running_locked(&self) -> DaemonState {
        self.set_state(DaemonState::Checking);

        let mut svc_state = tokio::task::spawn_blocking(query_service_state)
            .await
            .unwrap_or(WindowsServiceState::NotInstalled);

        // If the Windows Service is currently stopping, wait for it to release :18090 first.
        if svc_state == WindowsServiceState::StopPending {
            let stop_deadline = Instant::now() + Duration::from_secs(15);
            while Instant::now() < stop_deadline {
                tokio::time::sleep(Duration::from_millis(250)).await;
                svc_state = tokio::task::spawn_blocking(query_service_state)
                    .await
                    .unwrap_or(WindowsServiceState::NotInstalled);
                if svc_state != WindowsServiceState::StopPending {
                    break;
                }
            }
        }

        if self.probe_ping(Duration::from_millis(1500)).await {
            let next = if svc_state == WindowsServiceState::Running {
                DaemonState::RunningWindowsService
            } else if let Some(pid) = self.alive_managed_pid() {
                DaemonState::RunningManaged { pid }
            } else {
                DaemonState::RunningExternal
            };
            self.set_state(next.clone());
            return next;
        }

        // Wait for an in-progress Windows Service boot instead of colliding on :18090.
        if svc_state == WindowsServiceState::StartPending {
            self.set_state(DaemonState::Starting);
            let deadline = Instant::now() + self.config.startup_timeout;
            while Instant::now() < deadline {
                if self.probe_ping(Duration::from_millis(800)).await {
                    let next = DaemonState::RunningWindowsService;
                    self.set_state(next.clone());
                    return next;
                }
                tokio::time::sleep(Duration::from_millis(250)).await;
            }
            let err = DaemonState::Failed("等待 Windows 服务响应超时（20 秒）".to_string());
            self.set_state(err.clone());
            return err;
        }

        // If we already have a live managed child still initializing, wait for it instead of
        // overwriting `guard.managed` and orphaning it on :18090.
        if let Some(pid) = self.alive_managed_pid() {
            self.set_state(DaemonState::Starting);
            return self.wait_for_managed_ready(pid).await;
        }

        // Reap any dead managed handle before spawning fresh.
        self.clear_dead_managed();

        let Some(binary) = self.locate_daemon_binary() else {
            let missing = DaemonState::BinaryMissing;
            self.set_state(missing.clone());
            return missing;
        };

        if let Ok(mut guard) = self.inner.lock() {
            guard.resolved_binary = Some(binary.clone());
            guard.state = DaemonState::Starting;
        }

        match self.spawn_managed_child(&binary) {
            Ok(pid) => self.wait_for_managed_ready(pid).await,
            Err(err) => {
                let failed = DaemonState::Failed(err.to_string());
                self.set_state(failed.clone());
                failed
            }
        }
    }

    async fn wait_for_managed_ready(&self, pid: u32) -> DaemonState {
        let deadline = Instant::now() + self.config.startup_timeout;
        while Instant::now() < deadline {
            if let Some(code) = self.check_managed_early_exit() {
                let failed = DaemonState::Failed(format!("本机引擎启动后退出（code {code}）"));
                self.set_state(failed.clone());
                return failed;
            }
            if self.probe_ping(Duration::from_millis(800)).await {
                let running = DaemonState::RunningManaged { pid };
                self.set_state(running.clone());
                return running;
            }
            tokio::time::sleep(Duration::from_millis(250)).await;
        }
        let failed = DaemonState::Failed("等待本机引擎响应超时（20 秒）".to_string());
        self.set_state(failed.clone());
        failed
    }

    /// Gracefully stops the child process spawned by this supervisor (if any).
    /// NEVER terminates an external daemon or Windows Service.
    pub fn stop_managed_gracefully(&self) {
        let taken = {
            let Ok(mut guard) = self.inner.lock() else {
                return;
            };
            let proc = guard.managed.take();
            if proc.is_some() {
                guard.state = DaemonState::Idle;
            }
            proc
        };
        if let Some(mut proc) = taken {
            proc.stop_gracefully(self.config.shutdown_timeout);
        }
    }

    /// Stops managed child (if running) and starts a fresh user-mode daemon.
    pub async fn restart_managed(&self) -> DaemonState {
        let _guard = self.op_lock.lock().await;
        let supervisor = self.clone();
        let _ = tokio::task::spawn_blocking(move || supervisor.stop_managed_gracefully()).await;
        tokio::time::sleep(Duration::from_millis(300)).await;
        self.ensure_running_locked().await
    }

    /// Transitions cleanly from User-Mode Tray Daemon to Windows Service (`CineInsightDaemon`):
    /// stops managed child first so `:18090` is released, invokes UAC-elevated service install,
    /// and verifies healthy attachment as `RunningWindowsService`.
    pub async fn install_and_switch_to_service(
        &self,
        data_dir: &Path,
        ios_port: Option<i32>,
        parent_hwnd: Option<isize>,
    ) -> Result<DaemonState, ApiError> {
        let _guard = self.op_lock.lock().await;
        let daemon_exe = self
            .resolved_binary_path()
            .ok_or_else(|| ApiError::Config("未找到 cineinsightd.exe".to_string()))?;

        // 1. Stop our managed user-mode daemon so the Windows Service never collides on :18090.
        let sup = self.clone();
        let _ = tokio::task::spawn_blocking(move || sup.stop_managed_gracefully()).await;
        let release_deadline = Instant::now() + Duration::from_secs(4);
        while Instant::now() < release_deadline {
            if !self.probe_ping(Duration::from_millis(300)).await {
                break;
            }
            tokio::time::sleep(Duration::from_millis(150)).await;
        }

        // 2. Elevate via UAC to register & start the Windows Service.
        install_and_start_service(
            &daemon_exe,
            data_dir,
            &self.config.listen_addr,
            ios_port,
            parent_hwnd,
        )
        .await?;

        // 3. Attach cleanly.
        Ok(self.ensure_running_locked().await)
    }

    /// Uninstalls the Windows Service via UAC and optionally falls back to user-mode daemon.
    pub async fn uninstall_service_and_fallback(
        &self,
        parent_hwnd: Option<isize>,
        restart_user_daemon: bool,
    ) -> Result<DaemonState, ApiError> {
        let _guard = self.op_lock.lock().await;
        let daemon_exe = self
            .resolved_binary_path()
            .ok_or_else(|| ApiError::Config("未找到 cineinsightd.exe".to_string()))?;
        uninstall_service(&daemon_exe, parent_hwnd).await?;
        if restart_user_daemon {
            Ok(self.ensure_running_locked().await)
        } else {
            self.set_state(DaemonState::Idle);
            Ok(DaemonState::Idle)
        }
    }

    pub async fn start_windows_service(
        &self,
        parent_hwnd: Option<isize>,
    ) -> Result<DaemonState, ApiError> {
        let _guard = self.op_lock.lock().await;
        let daemon_exe = self
            .resolved_binary_path()
            .ok_or_else(|| ApiError::Config("未找到 cineinsightd.exe".to_string()))?;
        let sup = self.clone();
        let _ = tokio::task::spawn_blocking(move || sup.stop_managed_gracefully()).await;
        service::start_service(&daemon_exe, parent_hwnd).await?;
        Ok(self.ensure_running_locked().await)
    }

    pub async fn stop_windows_service(
        &self,
        parent_hwnd: Option<isize>,
    ) -> Result<WindowsServiceState, ApiError> {
        let _guard = self.op_lock.lock().await;
        let daemon_exe = self
            .resolved_binary_path()
            .ok_or_else(|| ApiError::Config("未找到 cineinsightd.exe".to_string()))?;
        let st = service::stop_service(&daemon_exe, parent_hwnd).await?;
        self.set_state(DaemonState::Idle);
        Ok(st)
    }

    /// Probes the configured `/api/ios/v1/ping` endpoint within `timeout`.
    pub async fn probe_ping(&self, timeout: Duration) -> bool {
        let req = self
            .http
            .get(&self.config.ping_url)
            .header("Accept", "application/json")
            .timeout(timeout);
        match req.send().await {
            Ok(resp) => resp.status().is_success(),
            Err(_) => false,
        }
    }

    /// Locates `cineinsightd.exe` (Windows) or `cineinsightd` (non-Windows) near the running exe.
    pub fn locate_daemon_binary(&self) -> Option<PathBuf> {
        if let Some(explicit) = &self.config.explicit_binary_path {
            if explicit.is_file() {
                return Some(explicit.clone());
            }
        }
        let mut candidates = Vec::new();
        let bin_name = if cfg!(target_os = "windows") {
            "cineinsightd.exe"
        } else {
            "cineinsightd"
        };

        if let Some(exe_dir) = current_exe_dir() {
            candidates.push(exe_dir.join(bin_name));
            candidates.push(exe_dir.join("bin").join(bin_name));
        }
        if let Ok(env_path) = std::env::var("CINEINSIGHTD_PATH") {
            let trimmed = env_path.trim();
            if !trimmed.is_empty() {
                candidates.push(PathBuf::from(trimmed));
            }
        }
        if let Ok(cwd) = std::env::current_dir() {
            candidates.push(cwd.join("dist").join("windows-amd64").join(bin_name));
            candidates.push(cwd.join("build").join("bin").join(bin_name));
            candidates.push(cwd.join(bin_name));
        }

        candidates.into_iter().find(|p| p.is_file())
    }

    fn set_state(&self, next: DaemonState) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.state = next;
        }
    }

    fn alive_managed_pid(&self) -> Option<u32> {
        let mut guard = self.inner.lock().ok()?;
        if let Some(proc) = guard.managed.as_mut() {
            if proc.is_running() {
                return Some(proc.pid());
            }
        }
        None
    }

    fn clear_dead_managed(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            if let Some(proc) = guard.managed.as_mut() {
                if !proc.is_running() {
                    guard.managed = None;
                }
            }
        }
    }

    fn check_managed_early_exit(&self) -> Option<i32> {
        let mut guard = self.inner.lock().ok()?;
        let proc = guard.managed.as_mut()?;
        match proc.child.try_wait() {
            Ok(Some(status)) => {
                let code = status.code().unwrap_or(-1);
                guard.managed = None;
                Some(code)
            }
            _ => None,
        }
    }

    fn spawn_managed_child(&self, binary: &Path) -> Result<u32, ApiError> {
        let log_file = rotate_log_if_needed(&self.config.log_path, self.config.max_log_bytes)?;
        let log_err = log_file
            .try_clone()
            .map_err(|e| ApiError::Io(format!("复制日志文件句柄失败: {e}")))?;

        let mut cmd = Command::new(binary);
        cmd.arg("--listen").arg(&self.config.listen_addr);
        cmd.stdin(Stdio::null());
        cmd.stdout(Stdio::from(log_file));
        cmd.stderr(Stdio::from(log_err));

        #[cfg(target_os = "windows")]
        let shutdown_event = {
            use std::os::windows::process::CommandExt;
            use std::ptr::null;
            use windows_sys::Win32::Foundation::{GetLastError, FALSE, TRUE};
            use windows_sys::Win32::System::Threading::{CreateEventW, CREATE_NO_WINDOW};

            use crate::win_util::to_wide_null;

            let event_name = generate_shutdown_event_name();
            let wide_name = to_wide_null(&event_name);
            // SAFETY: Manual-reset initially unsignaled named Win32 event.
            let handle = unsafe { CreateEventW(null(), TRUE, FALSE, wide_name.as_ptr()) };
            if handle.is_null() {
                let err = unsafe { GetLastError() };
                return Err(ApiError::Config(format!(
                    "创建优雅退出事件失败 (win32 error {err})"
                )));
            }
            cmd.arg("--shutdown-event").arg(&event_name);
            cmd.creation_flags(CREATE_NO_WINDOW);
            Some(handle as usize)
        };

        let child = cmd.spawn().map_err(|e| {
            #[cfg(target_os = "windows")]
            if let Some(raw) = shutdown_event {
                unsafe {
                    windows_sys::Win32::Foundation::CloseHandle(
                        raw as windows_sys::Win32::Foundation::HANDLE,
                    );
                }
            }
            ApiError::Io(format!("启动 cineinsightd 失败: {e}"))
        })?;
        let pid = child.id();

        let managed = ManagedProcess {
            child,
            #[cfg(target_os = "windows")]
            shutdown_event,
        };
        if let Ok(mut guard) = self.inner.lock() {
            guard.managed = Some(managed);
        }
        Ok(pid)
    }
}

/// Generates a unique Win32 named event path `Local\CineInsightStop-<16-hex>`.
pub fn generate_shutdown_event_name() -> String {
    let token: u64 = rand::rng().random();
    format!("Local\\CineInsightStop-{token:016x}")
}

/// Opens `log_path` in append mode, rotating to `<log_path>.1` first if existing size exceeds `max_bytes`.
pub fn rotate_log_if_needed(log_path: &Path, max_bytes: u64) -> Result<File, ApiError> {
    if let Some(parent) = log_path.parent() {
        fs::create_dir_all(parent).map_err(|e| ApiError::Io(e.to_string()))?;
    }
    if let Ok(meta) = fs::metadata(log_path) {
        if meta.len() > max_bytes {
            let rotated = log_path.with_extension("log.1");
            let _ = fs::remove_file(&rotated);
            let _ = fs::rename(log_path, &rotated);
        }
    }
    OpenOptions::new()
        .create(true)
        .append(true)
        .open(log_path)
        .map_err(|e| ApiError::Io(format!("无法打开引擎日志文件: {e}")))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    #[test]
    fn shutdown_event_name_has_expected_prefix() {
        let a = generate_shutdown_event_name();
        let b = generate_shutdown_event_name();
        assert!(a.starts_with("Local\\CineInsightStop-"));
        assert_eq!(a.len(), "Local\\CineInsightStop-".len() + 16);
        assert_ne!(a, b);
    }

    #[test]
    fn log_rotation_rolls_oversized_file() {
        let suffix: u64 = rand::rng().random();
        let dir = std::env::temp_dir().join(format!("cineinsight-logrot-{suffix}"));
        let log_path = dir.join("cineinsightd.log");

        {
            let mut f = rotate_log_if_needed(&log_path, 32).unwrap();
            f.write_all(&[b'A'; 64]).unwrap();
        }
        assert!(fs::metadata(&log_path).unwrap().len() >= 64);

        {
            let mut f = rotate_log_if_needed(&log_path, 32).unwrap();
            f.write_all(b"fresh\n").unwrap();
        }
        let rotated = log_path.with_extension("log.1");
        assert!(rotated.exists());
        assert_eq!(fs::read_to_string(&log_path).unwrap(), "fresh\n");

        let _ = fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn supervisor_attaches_to_external_daemon_without_spawning() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let server = tokio::spawn(async move {
            if let Ok((mut sock, _)) = listener.accept().await {
                let mut buf = [0u8; 512];
                let _ = sock.read(&mut buf).await;
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}";
                let _ = sock.write_all(resp.as_bytes()).await;
            }
        });

        let mut cfg = DaemonConfig::default_config();
        cfg.listen_addr = addr.to_string();
        cfg.ping_url = format!("http://{addr}/api/ios/v1/ping");
        cfg.explicit_binary_path = Some(PathBuf::from("/nonexistent/cineinsightd"));

        let supervisor = DaemonSupervisor::new(cfg);
        let state = supervisor.ensure_running().await;
        assert_eq!(state, DaemonState::RunningExternal);
        assert!(state.is_healthy());

        // Stopping managed must NOT disturb external state.
        supervisor.stop_managed_gracefully();
        assert_eq!(supervisor.state(), DaemonState::RunningExternal);
        let _ = server.await;
    }

    #[tokio::test]
    async fn supervisor_reports_binary_missing_when_unreachable_and_no_exe() {
        let mut cfg = DaemonConfig::default_config();
        cfg.ping_url = "http://127.0.0.1:1/api/ios/v1/ping".to_string();
        cfg.explicit_binary_path = Some(PathBuf::from("/definitely-missing/cineinsightd.exe"));

        let supervisor = DaemonSupervisor::new(cfg);
        let state = supervisor.ensure_running().await;
        assert_eq!(state, DaemonState::BinaryMissing);
        assert!(!state.is_healthy());
    }

    #[tokio::test]
    async fn supervisor_serializes_concurrent_ensure_running_calls() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();

        let server = tokio::spawn(async move {
            for _ in 0..4 {
                if let Ok((mut sock, _)) = listener.accept().await {
                    let mut buf = [0u8; 512];
                    let _ = sock.read(&mut buf).await;
                    let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}";
                    let _ = sock.write_all(resp.as_bytes()).await;
                }
            }
        });

        let mut cfg = DaemonConfig::default_config();
        cfg.listen_addr = addr.to_string();
        cfg.ping_url = format!("http://{addr}/api/ios/v1/ping");
        cfg.explicit_binary_path = Some(PathBuf::from("/nonexistent/cineinsightd"));

        let supervisor = DaemonSupervisor::new(cfg);
        let (s1, s2, s3) = tokio::join!(
            supervisor.ensure_running(),
            supervisor.ensure_running(),
            supervisor.ensure_running(),
        );
        assert_eq!(s1, DaemonState::RunningExternal);
        assert_eq!(s2, DaemonState::RunningExternal);
        assert_eq!(s3, DaemonState::RunningExternal);
        server.abort();
    }
}
