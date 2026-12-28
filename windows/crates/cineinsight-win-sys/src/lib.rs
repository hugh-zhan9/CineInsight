//! Windows OS integration layer (DPAPI, Registry Auto-Start, DaemonSupervisor, Windows Service
//! SCM/UAC, System Tray, Frameless HWND Subclass, Single-Instance, External Players, Pickers).
//! Non-Windows builds expose compile-clean stubs so the workspace builds and tests on macOS/Linux.

pub use cineinsight_core::vault::{CredentialVault, InMemoryVault};
