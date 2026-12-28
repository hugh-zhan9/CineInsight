use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::sync::Arc;

use cineinsight_core::error::ApiError;
use tokio::sync::mpsc;

pub const SUBCLASS_ID: usize = 0xC1AE;
pub const WAKE_MESSAGE_NAME: &str = "CineInsight.WakeMainWindow";
pub const DEFAULT_RESIZE_BORDER_PX: i32 = 8;
pub const DEFAULT_TOPBAR_HEIGHT_PX: i32 = 54;
pub const DEFAULT_MIN_WIDTH_LOGICAL: i32 = 1060;
pub const DEFAULT_MIN_HEIGHT_LOGICAL: i32 = 700;

/// Client-coordinate rectangle (in physical pixels or logical pixels when DPI=96).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct HitRect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl HitRect {
    pub const fn new(left: i32, top: i32, right: i32, bottom: i32) -> Self {
        Self {
            left,
            top,
            right,
            bottom,
        }
    }

    pub const fn is_empty(self) -> bool {
        self.right <= self.left || self.bottom <= self.top
    }

    pub const fn contains(self, x: i32, y: i32) -> bool {
        !self.is_empty() && x >= self.left && x < self.right && y >= self.top && y < self.bottom
    }
}

/// Logical hit-test result mapped directly to Win32 `HT*` constants inside `WM_NCHITTEST`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HitTestZone {
    Client,
    Caption,
    MaxButton,
    Left,
    Right,
    Top,
    Bottom,
    TopLeft,
    TopRight,
    BottomLeft,
    BottomRight,
}

/// Snapshot of chrome geometry read inside `WM_NCHITTEST` without locks.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChromeLayoutSnapshot {
    pub resize_border_px: i32,
    pub topbar_height_px: i32,
    pub drag_left_px: i32,
    pub drag_right_px: i32,
    pub max_button: HitRect,
    pub is_fullscreen: bool,
    pub min_width_logical: i32,
    pub min_height_logical: i32,
}

/// Wait-free atomic state shared between the Iced UI thread and the Win32 `WM_NCHITTEST` subclass.
///
/// The UI updates `max_button` (unlocking Windows 11 Snap Layouts via `HTMAXBUTTON`) and the
/// empty 54px topbar drag strip `[drag_left_px .. drag_right_px]` (excluding interactive tabs,
/// utility icons, and caption buttons) whenever window size or layout changes.
#[derive(Debug)]
pub struct ChromeHitTestState {
    resize_border_px: AtomicI32,
    topbar_height_px: AtomicI32,
    drag_left_px: AtomicI32,
    drag_right_px: AtomicI32,
    max_btn_left: AtomicI32,
    max_btn_top: AtomicI32,
    max_btn_right: AtomicI32,
    max_btn_bottom: AtomicI32,
    is_fullscreen: AtomicBool,
    min_width_logical: AtomicI32,
    min_height_logical: AtomicI32,
}

impl Default for ChromeHitTestState {
    fn default() -> Self {
        Self::new()
    }
}

impl ChromeHitTestState {
    pub fn new() -> Self {
        Self {
            resize_border_px: AtomicI32::new(DEFAULT_RESIZE_BORDER_PX),
            topbar_height_px: AtomicI32::new(DEFAULT_TOPBAR_HEIGHT_PX),
            drag_left_px: AtomicI32::new(0),
            drag_right_px: AtomicI32::new(0),
            max_btn_left: AtomicI32::new(0),
            max_btn_top: AtomicI32::new(0),
            max_btn_right: AtomicI32::new(0),
            max_btn_bottom: AtomicI32::new(0),
            is_fullscreen: AtomicBool::new(false),
            min_width_logical: AtomicI32::new(DEFAULT_MIN_WIDTH_LOGICAL),
            min_height_logical: AtomicI32::new(DEFAULT_MIN_HEIGHT_LOGICAL),
        }
    }

    /// Updates the maximize button hit-rect (physical client pixels) for Win11 Snap Layouts.
    pub fn set_max_button_rect(&self, rect: HitRect) {
        self.max_btn_left.store(rect.left, Ordering::Relaxed);
        self.max_btn_top.store(rect.top, Ordering::Relaxed);
        self.max_btn_right.store(rect.right, Ordering::Relaxed);
        self.max_btn_bottom.store(rect.bottom, Ordering::Relaxed);
    }

    /// Updates the empty draggable strip inside the 54px STARVEIL top bar (physical pixels).
    /// Interactive tabs lie to the left of `drag_left_px`; utility icons + window buttons lie to
    /// the right of `drag_right_px`.
    pub fn set_caption_drag_strip(&self, topbar_height_px: i32, drag_left_px: i32, drag_right_px: i32) {
        self.topbar_height_px
            .store(topbar_height_px.max(0), Ordering::Relaxed);
        self.drag_left_px.store(drag_left_px.max(0), Ordering::Relaxed);
        self.drag_right_px
            .store(drag_right_px.max(0), Ordering::Relaxed);
    }

    pub fn set_resize_border_px(&self, border_px: i32) {
        self.resize_border_px
            .store(border_px.max(0), Ordering::Relaxed);
    }

    pub fn set_fullscreen(&self, fullscreen: bool) {
        self.is_fullscreen.store(fullscreen, Ordering::Relaxed);
    }

    pub fn set_min_logical_size(&self, width: i32, height: i32) {
        self.min_width_logical.store(width.max(320), Ordering::Relaxed);
        self.min_height_logical.store(height.max(240), Ordering::Relaxed);
    }

    pub fn snapshot(&self) -> ChromeLayoutSnapshot {
        ChromeLayoutSnapshot {
            resize_border_px: self.resize_border_px.load(Ordering::Relaxed),
            topbar_height_px: self.topbar_height_px.load(Ordering::Relaxed),
            drag_left_px: self.drag_left_px.load(Ordering::Relaxed),
            drag_right_px: self.drag_right_px.load(Ordering::Relaxed),
            max_button: HitRect::new(
                self.max_btn_left.load(Ordering::Relaxed),
                self.max_btn_top.load(Ordering::Relaxed),
                self.max_btn_right.load(Ordering::Relaxed),
                self.max_btn_bottom.load(Ordering::Relaxed),
            ),
            is_fullscreen: self.is_fullscreen.load(Ordering::Relaxed),
            min_width_logical: self.min_width_logical.load(Ordering::Relaxed),
            min_height_logical: self.min_height_logical.load(Ordering::Relaxed),
        }
    }
}

/// Pure, unit-testable hit-test evaluator shared by `WM_NCHITTEST` on Windows and tests on macOS.
pub fn compute_hit_test(
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    is_maximized: bool,
    layout: &ChromeLayoutSnapshot,
) -> HitTestZone {
    if layout.is_fullscreen || width <= 0 || height <= 0 {
        return HitTestZone::Client;
    }

    // 1. Custom Maximize button takes priority for Windows 11 Snap Layouts flyout (`HTMAXBUTTON`).
    if layout.max_button.contains(x, y) {
        return HitTestZone::MaxButton;
    }

    // 2. Frameless resize borders (disabled while maximized so edge clicks hit controls/tabs).
    let b = if is_maximized {
        0
    } else {
        layout.resize_border_px.max(0)
    };
    if b > 0 {
        let on_left = x < b;
        let on_right = x >= width - b;
        let on_top = y < b;
        let on_bottom = y >= height - b;

        match (on_left, on_right, on_top, on_bottom) {
            (true, _, true, _) => return HitTestZone::TopLeft,
            (_, true, true, _) => return HitTestZone::TopRight,
            (true, _, _, true) => return HitTestZone::BottomLeft,
            (_, true, _, true) => return HitTestZone::BottomRight,
            (true, _, _, _) => return HitTestZone::Left,
            (_, true, _, _) => return HitTestZone::Right,
            (_, _, true, _) => return HitTestZone::Top,
            (_, _, _, true) => return HitTestZone::Bottom,
            _ => {}
        }
    }

    // 3. 54px top bar empty drag strip (`HTCAPTION`), excluding left tabs & right utility icons.
    if y >= 0 && y < layout.topbar_height_px {
        let (drag_l, drag_r) = if layout.drag_right_px > layout.drag_left_px {
            (layout.drag_left_px, layout.drag_right_px)
        } else {
            // Sensible default before the first UI layout pass reports exact strip bounds.
            (b, (width - 138).max(b))
        };
        if x >= drag_l && x < drag_r {
            return HitTestZone::Caption;
        }
    }

    HitTestZone::Client
}

/// Installs the Win32 frameless window chrome subclass (`SUBCLASS_ID = 0xC1AE`) on `hwnd`.
///
/// Pass the raw Win32 `HWND` obtained from `raw-window-handle 0.6` (`Win32WindowHandle::hwnd.get()`).
/// Safe to call on the UI thread immediately on `window::open_events()`.
pub fn install_window_chrome(
    hwnd: isize,
    chrome_state: Arc<ChromeHitTestState>,
    wake_tx: Option<mpsc::UnboundedSender<()>>,
) -> Result<(), ApiError> {
    #[cfg(target_os = "windows")]
    {
        win32::install_window_chrome_impl(hwnd, chrome_state, wake_tx)
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (hwnd, chrome_state, wake_tx);
        Ok(())
    }
}

/// Brings an existing window to the foreground (restoring from minimized/hidden state if needed).
pub fn focus_hwnd(hwnd: isize) {
    #[cfg(target_os = "windows")]
    {
        win32::focus_hwnd_impl(hwnd);
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = hwnd;
    }
}

#[cfg(target_os = "windows")]
mod win32 {
    use std::ptr::null_mut;
    use std::sync::Arc;

    use cineinsight_core::error::ApiError;
    use tokio::sync::mpsc;
    use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
    use windows_sys::Win32::Graphics::Dwm::{
        DwmExtendFrameIntoClientArea, DwmSetWindowAttribute, DWMWA_WINDOW_CORNER_PREFERENCE,
        DWMWCP_ROUND,
    };
    use windows_sys::Win32::Graphics::Gdi::ScreenToClient;
    use windows_sys::Win32::UI::Controls::MARGINS;
    use windows_sys::Win32::UI::HiDpi::{GetDpiForWindow, GetSystemMetricsForDpi};
    use windows_sys::Win32::UI::Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass};
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        GetClientRect, IsIconic, IsZoomed, RegisterWindowMessageW, SetForegroundWindow,
        SetWindowPos, ShowWindow, HTBOTTOM, HTBOTTOMLEFT, HTBOTTOMRIGHT, HTCAPTION, HTCLIENT,
        HTLEFT, HTMAXBUTTON, HTRIGHT, HTTOP, HTTOPLEFT, HTTOPRIGHT, MINMAXINFO, NCCALCSIZE_PARAMS,
        SM_CXFRAME, SM_CXPADDEDBORDER, SM_CYFRAME, SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE,
        SWP_NOSIZE, SWP_NOZORDER, SW_MAXIMIZE, SW_RESTORE, SW_SHOW, WM_GETMINMAXINFO,
        WM_NCCALCSIZE, WM_NCDESTROY, WM_NCHITTEST, WM_NCLBUTTONDOWN, WM_NCLBUTTONUP,
    };

    use super::{compute_hit_test, ChromeHitTestState, HitTestZone, SUBCLASS_ID, WAKE_MESSAGE_NAME};
    use crate::win_util::to_wide_null;

    struct SubclassContext {
        state: Arc<ChromeHitTestState>,
        wake_msg: u32,
        wake_tx: Option<mpsc::UnboundedSender<()>>,
    }

    pub(super) fn install_window_chrome_impl(
        raw_hwnd: isize,
        chrome_state: Arc<ChromeHitTestState>,
        wake_tx: Option<mpsc::UnboundedSender<()>>,
    ) -> Result<(), ApiError> {
        if raw_hwnd == 0 {
            return Err(ApiError::Config("无效的 Win32 HWND（空指针）".to_string()));
        }
        let hwnd = raw_hwnd as HWND;

        // 1. Enable Windows 11 native rounded corners (best-effort; ignored on Windows 10).
        let corner_pref: u32 = DWMWCP_ROUND as u32;
        unsafe {
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_WINDOW_CORNER_PREFERENCE as u32,
                &corner_pref as *const u32 as *const core::ffi::c_void,
                std::mem::size_of::<u32>() as u32,
            );
        }

        // 2. Extend 1px DWM frame into client area so frameless windows retain native drop shadow.
        let margins = MARGINS {
            cxLeftWidth: 0,
            cxRightWidth: 0,
            cyTopHeight: 0,
            cyBottomHeight: 1,
        };
        unsafe {
            let _ = DwmExtendFrameIntoClientArea(hwnd, &margins);
        }

        // 3. Register wake broadcast message matching `single_instance.rs`.
        let wake_wide = to_wide_null(WAKE_MESSAGE_NAME);
        let wake_msg = unsafe { RegisterWindowMessageW(wake_wide.as_ptr()) };

        // 4. Install safe ComCtl32 subclass (never clobbers winit's WNDPROC chain).
        let ctx = Box::new(SubclassContext {
            state: chrome_state,
            wake_msg,
            wake_tx,
        });
        let ctx_ptr = Box::into_raw(ctx);

        let ok = unsafe {
            SetWindowSubclass(
                hwnd,
                Some(chrome_subclass_proc),
                SUBCLASS_ID,
                ctx_ptr as usize,
            )
        };
        if ok == 0 {
            // SAFETY: Subclass was not installed, reclaim ownership immediately.
            unsafe {
                drop(Box::from_raw(ctx_ptr));
            }
            return Err(ApiError::Config(
                "安装无边框窗口 SetWindowSubclass 失败".to_string(),
            ));
        }

        // Force Windows to recompute non-client frame immediately.
        unsafe {
            SetWindowPos(
                hwnd,
                null_mut(),
                0,
                0,
                0,
                0,
                SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
            );
        }

        Ok(())
    }

    pub(super) fn focus_hwnd_impl(raw_hwnd: isize) {
        if raw_hwnd == 0 {
            return;
        }
        let hwnd = raw_hwnd as HWND;
        unsafe {
            if IsIconic(hwnd) != 0 {
                ShowWindow(hwnd, SW_RESTORE);
            } else {
                ShowWindow(hwnd, SW_SHOW);
            }
            SetForegroundWindow(hwnd);
        }
    }

    unsafe extern "system" fn chrome_subclass_proc(
        hwnd: HWND,
        msg: u32,
        wparam: WPARAM,
        lparam: LPARAM,
        uid_subclass: usize,
        dw_ref_data: usize,
    ) -> LRESULT {
        let ctx_ptr = dw_ref_data as *mut SubclassContext;
        if ctx_ptr.is_null() {
            return DefSubclassProc(hwnd, msg, wparam, lparam);
        }
        let ctx = &*ctx_ptr;

        match msg {
            WM_NCCALCSIZE => {
                if wparam != 0 && lparam != 0 {
                    if IsZoomed(hwnd) != 0 {
                        let dpi = {
                            let d = GetDpiForWindow(hwnd);
                            if d == 0 { 96 } else { d }
                        };
                        let pad = GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
                        let frame_x = GetSystemMetricsForDpi(SM_CXFRAME, dpi) + pad;
                        let frame_y = GetSystemMetricsForDpi(SM_CYFRAME, dpi) + pad;
                        let params = &mut *(lparam as *mut NCCALCSIZE_PARAMS);
                        params.rgrc[0].left += frame_x;
                        params.rgrc[0].right -= frame_x;
                        params.rgrc[0].top += frame_y;
                        params.rgrc[0].bottom -= frame_y;
                    }
                    return 0;
                }
            }
            WM_NCHITTEST => {
                // Convert screen coords to client coords (`ScreenToClient` + `GetClientRect`) so
                // hit-testing matches Iced's rendered surface pixel-for-pixel in BOTH normal and
                // maximized states (accounting for the `WM_NCCALCSIZE` maximized frame inset).
                let mut pt = POINT {
                    x: (lparam & 0xFFFF) as i16 as i32,
                    y: ((lparam >> 16) & 0xFFFF) as i16 as i32,
                };
                let mut cr = RECT {
                    left: 0,
                    top: 0,
                    right: 0,
                    bottom: 0,
                };
                if ScreenToClient(hwnd, &mut pt) != 0 && GetClientRect(hwnd, &mut cr) != 0 {
                    let w = cr.right - cr.left;
                    let h = cr.bottom - cr.top;
                    let maximized = IsZoomed(hwnd) != 0;
                    let layout = ctx.state.snapshot();
                    let zone = compute_hit_test(pt.x, pt.y, w, h, maximized, &layout);
                    return zone_to_win32(zone);
                }
            }
            WM_NCLBUTTONDOWN => {
                // Returning `HTMAXBUTTON` in `WM_NCHITTEST` causes Windows to emit NC mouse
                // messages instead of client mouse clicks. Swallow the press so `DefSubclassProc`
                // neither drops the click nor paints legacy Win32 caption chrome.
                if wparam == HTMAXBUTTON as WPARAM {
                    return 0;
                }
            }
            WM_NCLBUTTONUP => {
                if wparam == HTMAXBUTTON as WPARAM {
                    let cmd = if IsZoomed(hwnd) != 0 {
                        SW_RESTORE
                    } else {
                        SW_MAXIMIZE
                    };
                    ShowWindow(hwnd, cmd);
                    return 0;
                }
            }
            WM_GETMINMAXINFO => {
                if lparam != 0 {
                    let layout = ctx.state.snapshot();
                    let dpi = {
                        let d = GetDpiForWindow(hwnd);
                        if d == 0 { 96 } else { d }
                    };
                    let min_w = (layout.min_width_logical * dpi as i32 + 48) / 96;
                    let min_h = (layout.min_height_logical * dpi as i32 + 48) / 96;
                    let mmi = &mut *(lparam as *mut MINMAXINFO);
                    mmi.ptMinTrackSize.x = min_w;
                    mmi.ptMinTrackSize.y = min_h;
                }
            }
            WM_NCDESTROY => {
                RemoveWindowSubclass(hwnd, Some(chrome_subclass_proc), uid_subclass);
                // Reclaim boxed SubclassContext on window teardown (zero leak).
                drop(Box::from_raw(ctx_ptr));
                return DefSubclassProc(hwnd, msg, wparam, lparam);
            }
            other if ctx.wake_msg != 0 && other == ctx.wake_msg => {
                if IsIconic(hwnd) != 0 {
                    ShowWindow(hwnd, SW_RESTORE);
                } else {
                    ShowWindow(hwnd, SW_SHOW);
                }
                SetForegroundWindow(hwnd);
                if let Some(tx) = &ctx.wake_tx {
                    let _ = tx.send(());
                }
                return 0;
            }
            _ => {}
        }

        DefSubclassProc(hwnd, msg, wparam, lparam)
    }

    fn zone_to_win32(zone: HitTestZone) -> LRESULT {
        match zone {
            HitTestZone::Client => HTCLIENT as LRESULT,
            HitTestZone::Caption => HTCAPTION as LRESULT,
            HitTestZone::MaxButton => HTMAXBUTTON as LRESULT,
            HitTestZone::Left => HTLEFT as LRESULT,
            HitTestZone::Right => HTRIGHT as LRESULT,
            HitTestZone::Top => HTTOP as LRESULT,
            HitTestZone::Bottom => HTBOTTOM as LRESULT,
            HitTestZone::TopLeft => HTTOPLEFT as LRESULT,
            HitTestZone::TopRight => HTTOPRIGHT as LRESULT,
            HitTestZone::BottomLeft => HTBOTTOMLEFT as LRESULT,
            HitTestZone::BottomRight => HTBOTTOMRIGHT as LRESULT,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_state() -> ChromeHitTestState {
        let state = ChromeHitTestState::new();
        state.set_resize_border_px(8);
        // 1400px wide window: left tabs [0..560], drag strip [560..1020], utility+caption [1020..1400]
        state.set_caption_drag_strip(54, 560, 1020);
        // Maximize button at [1308..1354, 0..38]
        state.set_max_button_rect(HitRect::new(1308, 0, 1354, 38));
        state
    }

    #[test]
    fn hit_test_detects_all_resize_borders_and_corners() {
        let snap = sample_state().snapshot();
        assert_eq!(compute_hit_test(2, 2, 1400, 880, false, &snap), HitTestZone::TopLeft);
        assert_eq!(compute_hit_test(1396, 2, 1400, 880, false, &snap), HitTestZone::TopRight);
        assert_eq!(compute_hit_test(2, 876, 1400, 880, false, &snap), HitTestZone::BottomLeft);
        assert_eq!(compute_hit_test(1396, 876, 1400, 880, false, &snap), HitTestZone::BottomRight);
        assert_eq!(compute_hit_test(3, 400, 1400, 880, false, &snap), HitTestZone::Left);
        assert_eq!(compute_hit_test(1396, 400, 1400, 880, false, &snap), HitTestZone::Right);
        assert_eq!(compute_hit_test(700, 3, 1400, 880, false, &snap), HitTestZone::Top);
        assert_eq!(compute_hit_test(700, 876, 1400, 880, false, &snap), HitTestZone::Bottom);
    }

    #[test]
    fn hit_test_detects_max_button_and_drag_strip_vs_interactive_tabs() {
        let snap = sample_state().snapshot();
        // Maximize button -> HTMAXBUTTON for Windows 11 Snap Layouts even at y=2!
        assert_eq!(compute_hit_test(1330, 2, 1400, 880, false, &snap), HitTestZone::MaxButton);
        assert_eq!(compute_hit_test(1330, 20, 1400, 880, true, &snap), HitTestZone::MaxButton);
        // Empty topbar drag strip -> HTCAPTION
        assert_eq!(compute_hit_test(800, 24, 1400, 880, false, &snap), HitTestZone::Caption);
        // Left tabs & right utility icons -> HTCLIENT
        assert_eq!(compute_hit_test(200, 24, 1400, 880, false, &snap), HitTestZone::Client);
        assert_eq!(compute_hit_test(1150, 24, 1400, 880, false, &snap), HitTestZone::Client);
        // Below 54px topbar -> HTCLIENT
        assert_eq!(compute_hit_test(800, 100, 1400, 880, false, &snap), HitTestZone::Client);
    }

    #[test]
    fn hit_test_disables_resize_borders_when_maximized_and_all_chrome_in_fullscreen() {
        let state = sample_state();
        let snap = state.snapshot();
        // Maximized: y=0 inside drag strip is Caption, not Top resize border.
        assert_eq!(compute_hit_test(700, 0, 1400, 880, true, &snap), HitTestZone::Caption);
        assert_eq!(compute_hit_test(2, 2, 1400, 880, true, &snap), HitTestZone::Client);

        // Fullscreen: everything is Client.
        state.set_fullscreen(true);
        let fs_snap = state.snapshot();
        assert_eq!(compute_hit_test(1330, 20, 1400, 880, false, &fs_snap), HitTestZone::Client);
        assert_eq!(compute_hit_test(800, 24, 1400, 880, false, &fs_snap), HitTestZone::Client);
    }
}
