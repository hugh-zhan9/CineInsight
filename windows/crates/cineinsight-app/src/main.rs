#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod app;
mod shortcuts;
mod topbar;

use std::fs::{self, OpenOptions};
use std::path::PathBuf;
use std::process::ExitCode;

use cineinsight_core::{init_crypto_provider, ClientConfig};
use cineinsight_player::probe_libmpv;
use cineinsight_ui::theme::default_font;
use cineinsight_win_sys::{run_platform_self_check, SingleInstanceGuard};
use serde::Serialize;

use crate::app::CineInsightApp;

#[derive(Debug, Clone, PartialEq, Eq, Default)]
struct CliArgs {
    minimized: bool,
    self_check: bool,
    self_check_out: Option<PathBuf>,
}

impl CliArgs {
    fn parse<I, S>(args: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: AsRef<str>,
    {
        let mut parsed = Self::default();
        let mut iter = args.into_iter().skip(1);
        while let Some(arg) = iter.next() {
            let s = arg.as_ref();
            match s {
                "--minimized" => parsed.minimized = true,
                "--self-check" => parsed.self_check = true,
                "--self-check-out" => {
                    if let Some(val) = iter.next() {
                        let path = val.as_ref().trim();
                        if !path.is_empty() {
                            parsed.self_check_out = Some(PathBuf::from(path));
                        }
                    }
                }
                _ => {
                    if let Some(rest) = s.strip_prefix("--self-check-out=") {
                        let path = rest.trim();
                        if !path.is_empty() {
                            parsed.self_check_out = Some(PathBuf::from(path));
                        }
                    }
                }
            }
        }
        parsed
    }
}

#[derive(Debug, Serialize)]
struct SelfCheckLibmpv {
    available: bool,
    loaded_path: Option<String>,
    status_label: String,
    searched_paths: Vec<String>,
}

#[derive(Debug, Serialize)]
struct SelfCheckPlayer {
    kind: String,
    name: String,
    executable: String,
}

#[derive(Debug, Serialize)]
struct SelfCheckOutput {
    ok: bool,
    version: String,
    os: String,
    arch: String,
    iced_backend: String,
    wgpu_backend: String,
    dpapi_ok: bool,
    service_state: String,
    autostart_enabled: bool,
    config_dir: String,
    default_profile_url: String,
    libmpv: SelfCheckLibmpv,
    detected_players: Vec<SelfCheckPlayer>,
    warnings: Vec<String>,
}

fn attach_parent_console_if_windows() {
    #[cfg(target_os = "windows")]
    {
        // With `windows_subsystem = "windows"`, attach to the invoking PowerShell/CI console
        // so `--self-check` stdout is visible when run from a terminal.
        const ATTACH_PARENT_PROCESS: u32 = u32::MAX;
        #[link(name = "kernel32")]
        extern "system" {
            fn AttachConsole(dw_process_id: u32) -> i32;
        }
        unsafe {
            let _ = AttachConsole(ATTACH_PARENT_PROCESS);
        }
    }
}

fn run_self_check(out_path: Option<&PathBuf>) -> ExitCode {
    attach_parent_console_if_windows();

    let platform = match run_platform_self_check() {
        Ok(report) => report,
        Err(err) => {
            let err_json = serde_json::json!({
                "ok": false,
                "error": err.to_string(),
                "version": env!("CARGO_PKG_VERSION"),
                "os": std::env::consts::OS,
                "arch": std::env::consts::ARCH,
            });
            let pretty = serde_json::to_string_pretty(&err_json).unwrap_or_default();
            if let Some(path) = out_path {
                if let Some(parent) = path.parent() {
                    let _ = fs::create_dir_all(parent);
                }
                let _ = fs::write(path, &pretty);
            }
            println!("{pretty}");
            return ExitCode::FAILURE;
        }
    };

    let mpv = probe_libmpv();
    let cfg = ClientConfig::default();

    let output = SelfCheckOutput {
        ok: platform.dpapi_ok,
        version: env!("CARGO_PKG_VERSION").to_string(),
        os: std::env::consts::OS.to_string(),
        arch: std::env::consts::ARCH.to_string(),
        iced_backend: std::env::var("ICED_BACKEND").unwrap_or_else(|_| "auto(wgpu+tiny-skia)".to_string()),
        wgpu_backend: std::env::var("WGPU_BACKEND").unwrap_or_else(|_| "auto(dx12)".to_string()),
        dpapi_ok: platform.dpapi_ok,
        service_state: format!("{:?}", platform.service_state),
        autostart_enabled: platform.autostart_enabled,
        config_dir: platform.config_dir.display().to_string(),
        default_profile_url: cfg.active_profile().base_url(),
        libmpv: SelfCheckLibmpv {
            available: mpv.is_available(),
            loaded_path: mpv.loaded_path().map(|p| p.display().to_string()),
            status_label: mpv.status_label(),
            searched_paths: match &mpv {
                cineinsight_player::LibmpvAvailability::Missing { searched_paths, .. } => {
                    searched_paths.iter().map(|p| p.display().to_string()).collect()
                }
                cineinsight_player::LibmpvAvailability::Available { path } => {
                    vec![path.display().to_string()]
                }
            },
        },
        detected_players: platform
            .detected_players
            .into_iter()
            .map(|p| SelfCheckPlayer {
                kind: format!("{:?}", p.kind),
                name: p.name,
                executable: p.executable.display().to_string(),
            })
            .collect(),
        warnings: platform.warnings,
    };

    let pretty = serde_json::to_string_pretty(&output).unwrap_or_else(|_| "{}".to_string());
    if let Some(path) = out_path {
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if let Err(err) = fs::write(path, &pretty) {
            eprintln!("failed to write --self-check-out file: {err}");
            return ExitCode::FAILURE;
        }
    }
    println!("{pretty}");
    if output.ok {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

fn init_logging() {
    let filter = tracing_subscriber::EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info,wgpu=warn,naga=warn,iced_wgpu=warn"));

    let log_file = ClientConfig::default_config_dir()
        .ok()
        .map(|d| d.join("logs").join("cineinsight-app.log"))
        .and_then(|path| {
            if let Some(parent) = path.parent() {
                let _ = fs::create_dir_all(parent);
            }
            if let Ok(meta) = fs::metadata(&path) {
                if meta.len() > 8 * 1024 * 1024 {
                    let rotated = path.with_extension("log.1");
                    let _ = fs::remove_file(&rotated);
                    let _ = fs::rename(&path, &rotated);
                }
            }
            OpenOptions::new().create(true).append(true).open(&path).ok()
        });

    if cfg!(debug_assertions) {
        let _ = tracing_subscriber::fmt()
            .with_env_filter(filter)
            .with_target(false)
            .try_init();
    } else if let Some(file) = log_file {
        let writer = std::sync::Mutex::new(file);
        let _ = tracing_subscriber::fmt()
            .with_env_filter(filter)
            .with_ansi(false)
            .with_target(false)
            .with_writer(writer)
            .try_init();
    } else {
        let _ = tracing_subscriber::fmt()
            .with_env_filter(filter)
            .with_target(false)
            .try_init();
    }
}

fn main() -> ExitCode {
    init_crypto_provider();
    let cli = CliArgs::parse(std::env::args());

    if cli.self_check {
        return run_self_check(cli.self_check_out.as_ref());
    }

    init_logging();

    let _single_instance_guard = match SingleInstanceGuard::acquire_or_wake() {
        Ok(Some(guard)) => guard,
        Ok(None) => {
            tracing::info!("Another CineInsight instance is already running; signaled wake.");
            return ExitCode::SUCCESS;
        }
        Err(err) => {
            tracing::warn!(error = %err, "Single-instance guard unavailable; continuing startup");
            // Keep running cleanly even if mutex creation failed in a restricted sandbox.
            return run_gui_daemon(cli.minimized);
        }
    };

    run_gui_daemon(cli.minimized)
}

fn run_gui_daemon(start_minimized: bool) -> ExitCode {
    let result = iced::daemon(
        move || CineInsightApp::boot(start_minimized),
        CineInsightApp::update,
        CineInsightApp::view,
    )
    .title(CineInsightApp::title)
    .subscription(CineInsightApp::subscription)
    .theme(CineInsightApp::theme)
    .style(CineInsightApp::style)
    .settings(iced::Settings {
        default_font: default_font(),
        antialiasing: true,
        ..Default::default()
    })
    .run();

    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            tracing::error!(error = %err, "CineInsight iced daemon exited with error");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cli_args_parse_flags_cleanly() {
        let a = CliArgs::parse(["CineInsight.exe", "--minimized"]);
        assert!(a.minimized);
        assert!(!a.self_check);
        assert_eq!(a.self_check_out, None);

        let b = CliArgs::parse([
            "CineInsight.exe",
            "--self-check",
            "--self-check-out",
            "smoke.json",
        ]);
        assert!(b.self_check);
        assert_eq!(b.self_check_out, Some(PathBuf::from("smoke.json")));

        let c = CliArgs::parse(["CineInsight.exe", "--self-check", "--self-check-out=out.json"]);
        assert!(c.self_check);
        assert_eq!(c.self_check_out, Some(PathBuf::from("out.json")));
    }
}
