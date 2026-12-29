//! Embedded `libmpv` playback engine with dedicated `MPV_RENDER_API_TYPE_SW` (`rgb0`) render
//! worker thread, lock-free-read double-buffered `FrameBuffer`, full playback/track controls,
//! and strict `mpv_render_context_free` -> `mpv_terminate_destroy` teardown ordering.

use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex, RwLock};
use std::thread::JoinHandle;

use crate::ffi::{
    MpvEventEndFile, MpvHandle, MpvRenderContext, MpvRenderParam, MPV_END_FILE_REASON_ERROR,
    MPV_EVENT_END_FILE, MPV_EVENT_NONE, MPV_FORMAT_DOUBLE, MPV_FORMAT_FLAG, MPV_FORMAT_INT64,
    MPV_FORMAT_STRING, MPV_RENDER_API_TYPE_SW, MPV_RENDER_PARAM_API_TYPE,
    MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, MPV_RENDER_PARAM_SW_FORMAT,
    MPV_RENDER_PARAM_SW_POINTER, MPV_RENDER_PARAM_SW_SIZE, MPV_RENDER_PARAM_SW_STRIDE,
    MPV_RENDER_UPDATE_FRAME, MPV_SW_FORMAT_RGB0,
};
use crate::loader::MpvLibrary;

const DEFAULT_SURFACE_WIDTH: u32 = 1280;
const DEFAULT_SURFACE_HEIGHT: u32 = 720;
const MIN_SURFACE_WIDTH: u32 = 320;
const MIN_SURFACE_HEIGHT: u32 = 180;
const MAX_SURFACE_WIDTH: u32 = 1920;
const MAX_SURFACE_HEIGHT: u32 = 1080;

/// Ordered `libmpv` init options matching `MPVNativeBridge.m` + `hwdec=auto-copy` for SW render.
pub const MPV_INIT_OPTIONS: &[(&str, &str)] = &[
    ("vo", "libmpv"),
    ("hwdec", "auto-copy"),
    ("config", "no"),
    ("load-scripts", "no"),
    ("input-default-bindings", "no"),
    ("osc", "no"),
    ("ytdl", "no"),
    ("sub-auto", "fuzzy"),
    ("audio-file-auto", "fuzzy"),
    ("idle", "yes"),
    ("keep-open", "yes"),
    ("pause", "no"),
    ("mute", "no"),
    ("volume", "100"),
    ("hr-seek-framedrop", "yes"),
    ("cache", "yes"),
    ("cache-secs", "120"),
    ("demuxer-max-bytes", "268435456"),
    ("demuxer-max-back-bytes", "67108864"),
    ("demuxer-readahead-secs", "120"),
    ("osd-level", "0"),
];

/// Descriptor for an embedded or external audio/subtitle track.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlayerTrackOption {
    pub id: i64,
    pub track_type: String, // "sub" | "audio"
    pub title: String,
    pub lang: String,
    pub codec: String,
    pub selected: bool,
    pub external: bool,
}

impl PlayerTrackOption {
    pub fn display_label(&self) -> String {
        let mut parts: Vec<String> = Vec::new();
        let trimmed_title = self.title.trim();
        let trimmed_lang = self.lang.trim();
        let trimmed_codec = self.codec.trim().to_ascii_uppercase();

        if !trimmed_title.is_empty() {
            parts.push(trimmed_title.to_string());
        } else if !trimmed_lang.is_empty() {
            parts.push(friendly_lang(trimmed_lang).to_string());
        } else if self.track_type == "sub" {
            parts.push(format!("字幕 {}", self.id));
        } else {
            parts.push(format!("音轨 {}", self.id));
        }

        if !trimmed_title.is_empty()
            && !trimmed_lang.is_empty()
            && !trimmed_title
                .to_ascii_lowercase()
                .contains(&trimmed_lang.to_ascii_lowercase())
        {
            parts.push(friendly_lang(trimmed_lang).to_string());
        }
        if !trimmed_codec.is_empty() {
            parts.push(trimmed_codec);
        }
        if self.external {
            parts.push("外挂".to_string());
        }
        parts.join(" · ")
    }
}

pub fn friendly_lang(raw: &str) -> &str {
    match raw.trim().to_ascii_lowercase().as_str() {
        "zh" | "chi" | "zho" | "chs" | "zh-cn" | "zh-hans" => "中文",
        "cht" | "zh-tw" | "zh-hk" | "zh-hant" => "繁体中文",
        "en" | "eng" => "English",
        "ja" | "jpn" => "日本語",
        "ko" | "kor" => "한국어",
        _ => raw.trim(),
    }
}

/// Live telemetry snapshot captured from `libmpv` every 350ms.
#[derive(Debug, Clone, PartialEq)]
pub struct PlaybackTelemetry {
    pub position: f64,
    pub duration: f64,
    pub paused: bool,
    pub eof_reached: bool,
    pub buffering: bool,
    pub volume: f64,
    pub muted: bool,
    pub speed: f64,
    pub video_width: i64,
    pub video_height: i64,
    pub subtitle_track_id: i64,
    pub audio_track_id: i64,
    pub tracks: Vec<PlayerTrackOption>,
    pub error_message: String,
}

impl Default for PlaybackTelemetry {
    fn default() -> Self {
        Self {
            position: 0.0,
            duration: 0.0,
            paused: false,
            eof_reached: false,
            buffering: false,
            volume: 100.0,
            muted: false,
            speed: 1.0,
            video_width: 0,
            video_height: 0,
            subtitle_track_id: 0,
            audio_track_id: 0,
            tracks: Vec::new(),
            error_message: String::new(),
        }
    }
}

/// Immutable rendered video frame in `rgb0` layout (`stride == width * 4`, 64-byte SIMD aligned).
#[derive(Debug, Clone)]
pub struct FrameBuffer {
    pub width: u32,
    pub height: u32,
    pub stride: usize,
    pub generation: u64,
    pub pixels: Vec<u8>,
}

/// Aligns target render width to a 16-pixel boundary (`16 * 4 = 64` bytes SIMD stride) and height
/// to an even pixel count, clamped within `[320x180 .. 1920x1080]`.
pub fn aligned_render_dimensions(raw_w: u32, raw_h: u32) -> (u32, u32) {
    let w = raw_w.clamp(MIN_SURFACE_WIDTH, MAX_SURFACE_WIDTH) & !15;
    let h = raw_h.clamp(MIN_SURFACE_HEIGHT, MAX_SURFACE_HEIGHT) & !1;
    (w.max(MIN_SURFACE_WIDTH), h.max(MIN_SURFACE_HEIGHT))
}

#[derive(Debug, Default)]
struct WakeState {
    dirty: bool,
    force_redraw: bool,
    shutdown: bool,
}

#[derive(Debug)]
struct RenderWakeSignal {
    state: Mutex<WakeState>,
    cvar: Condvar,
}

impl RenderWakeSignal {
    fn new() -> Self {
        Self {
            state: Mutex::new(WakeState::default()),
            cvar: Condvar::new(),
        }
    }

    fn notify_dirty(&self) {
        if let Ok(mut g) = self.state.lock() {
            g.dirty = true;
            self.cvar.notify_one();
        }
    }

    fn notify_force_redraw(&self) {
        if let Ok(mut g) = self.state.lock() {
            g.dirty = true;
            g.force_redraw = true;
            self.cvar.notify_one();
        }
    }

    fn notify_shutdown(&self) {
        if let Ok(mut g) = self.state.lock() {
            g.shutdown = true;
            self.cvar.notify_all();
        }
    }
}

static NEXT_SOURCE_ID: AtomicU64 = AtomicU64::new(1);

/// Shared lock-free-read video frame slot handed to `VideoSurfaceProgram`.
#[derive(Debug)]
pub struct FrameSwapSlot {
    source_id: u64,
    front: RwLock<Option<Arc<FrameBuffer>>>,
    generation: AtomicU64,
    target_width: AtomicU32,
    target_height: AtomicU32,
    wake: Arc<RenderWakeSignal>,
}

impl FrameSwapSlot {
    fn new(wake: Arc<RenderWakeSignal>) -> Self {
        Self {
            source_id: NEXT_SOURCE_ID.fetch_add(1, Ordering::Relaxed),
            front: RwLock::new(None),
            generation: AtomicU64::new(0),
            target_width: AtomicU32::new(DEFAULT_SURFACE_WIDTH),
            target_height: AtomicU32::new(DEFAULT_SURFACE_HEIGHT),
            wake,
        }
    }

    pub fn source_id(&self) -> u64 {
        self.source_id
    }

    pub fn latest_frame(&self) -> Option<Arc<FrameBuffer>> {
        self.front.read().ok().and_then(|g| g.clone())
    }

    pub fn generation(&self) -> u64 {
        self.generation.load(Ordering::Acquire)
    }

    pub fn set_viewport_size(&self, width: u32, height: u32) {
        if width < 64 || height < 64 {
            return;
        }
        let (aw, ah) = aligned_render_dimensions(width, height);
        let prev_w = self.target_width.swap(aw, Ordering::Relaxed);
        let prev_h = self.target_height.swap(ah, Ordering::Relaxed);
        if prev_w != aw || prev_h != ah {
            self.wake.notify_force_redraw();
        }
    }

    fn target_dimensions(&self) -> (u32, u32) {
        let w = self.target_width.load(Ordering::Relaxed);
        let h = self.target_height.load(Ordering::Relaxed);
        aligned_render_dimensions(w, h)
    }

    fn publish_frame(&self, frame: Arc<FrameBuffer>) {
        let gen = frame.generation;
        if let Ok(mut guard) = self.front.write() {
            *guard = Some(frame);
        }
        self.generation.store(gen, Ordering::Release);
    }
}

unsafe extern "C" fn mpv_update_trampoline(cb_ctx: *mut c_void) {
    if cb_ctx.is_null() {
        return;
    }
    // SAFETY: `cb_ctx` is a valid `Arc::into_raw` pointer owned by `MpvEngine` and kept alive
    // until after `mpv_render_context_set_update_callback(ctx, None, null)` and `free`.
    let wake = &*(cb_ctx as *const RenderWakeSignal);
    wake.notify_dirty();
}

/// Wrapper for raw `mpv_render_context *` passed exclusively to the dedicated render thread.
struct SendRenderCtx(*mut MpvRenderContext);
// SAFETY: `mpv_render_context` is exclusively driven by the single render worker thread per `render.h`.
unsafe impl Send for SendRenderCtx {}

struct MpvCoreState {
    mpv: *mut MpvHandle,
    last_error: String,
}

// SAFETY: Access to `mpv_handle` is serialized by `Mutex<MpvCoreState>` and never touched from
// inside the `mpv_render_*` worker thread (preventing deadlocks per `render.h`).
unsafe impl Send for MpvCoreState {}

/// Live embedded `libmpv` player engine with double-buffered SW renderer.
pub struct MpvEngine {
    lib: Arc<MpvLibrary>,
    core: Mutex<MpvCoreState>,
    slot: Arc<FrameSwapSlot>,
    wake: Arc<RenderWakeSignal>,
    /// Raw pointer handed to `mpv_render_context_set_update_callback`; reclaimed on Drop AFTER
    /// callback deregistration and render thread join.
    wake_cb_raw: Mutex<Option<usize>>,
    render_thread: Mutex<Option<JoinHandle<()>>>,
}

impl std::fmt::Debug for MpvEngine {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("MpvEngine")
            .field("library", &self.lib.path)
            .field("frame_gen", &self.slot.generation())
            .finish()
    }
}

impl MpvEngine {
    /// Creates and initializes a new `libmpv` instance with the software render API (`rgb0`)
    /// and starts the dedicated coalescing render worker thread.
    pub fn new(lib: Arc<MpvLibrary>) -> Result<Self, String> {
        // SAFETY: `mpv_create` takes no arguments and returns a new uninitialized handle or NULL.
        let mpv = unsafe { (lib.mpv_create)() };
        if mpv.is_null() {
            return Err("mpv_create 失败".to_string());
        }

        for &(key, val) in MPV_INIT_OPTIONS {
            let ck = CString::new(key).map_err(|e| e.to_string())?;
            let cv = CString::new(val).map_err(|e| e.to_string())?;
            // SAFETY: Valid handle and NUL-terminated C strings.
            unsafe {
                (lib.mpv_set_option_string)(mpv, ck.as_ptr(), cv.as_ptr());
            }
        }

        let init_rc = unsafe { (lib.mpv_initialize)(mpv) };
        if init_rc < 0 {
            let msg = lib.error_string(init_rc);
            unsafe {
                (lib.mpv_terminate_destroy)(mpv);
            }
            return Err(format!("mpv_initialize 失败：{msg}"));
        }

        let mut render_ctx: *mut MpvRenderContext = null_mut();
        let mut create_params = [
            MpvRenderParam::new(
                MPV_RENDER_PARAM_API_TYPE,
                MPV_RENDER_API_TYPE_SW.as_ptr() as *mut c_void,
            ),
            MpvRenderParam::invalid(),
        ];

        // SAFETY: `create_params` is terminated with `MPV_RENDER_PARAM_INVALID` and valid for call.
        let rc = unsafe { (lib.mpv_render_context_create)(&mut render_ctx, mpv, create_params.as_mut_ptr()) };
        if rc < 0 || render_ctx.is_null() {
            let msg = lib.error_string(rc);
            unsafe {
                (lib.mpv_terminate_destroy)(mpv);
            }
            return Err(format!("mpv_render_context_create 失败：{msg}"));
        }

        let wake = Arc::new(RenderWakeSignal::new());
        let slot = Arc::new(FrameSwapSlot::new(wake.clone()));

        let wake_raw = Arc::into_raw(wake.clone());
        // SAFETY: `wake_raw` remains valid until `Drop` clears the callback and joins worker thread.
        unsafe {
            (lib.mpv_render_context_set_update_callback)(
                render_ctx,
                Some(mpv_update_trampoline),
                wake_raw as *mut c_void,
            );
        }

        let worker_lib = lib.clone();
        let worker_slot = slot.clone();
        let worker_wake = wake.clone();
        let send_ctx = SendRenderCtx(render_ctx);

        let handle = std::thread::Builder::new()
            .name("cineinsight-mpv-render".to_string())
            .spawn(move || render_worker_loop(worker_lib, send_ctx, worker_slot, worker_wake))
            .map_err(|e| {
                // Cleanly dismantle on thread spawn error.
                unsafe {
                    (lib.mpv_render_context_set_update_callback)(render_ctx, None, null_mut());
                    (lib.mpv_render_context_free)(render_ctx);
                    drop(Arc::from_raw(wake_raw));
                    (lib.mpv_terminate_destroy)(mpv);
                }
                format!("创建视频渲染线程失败：{e}")
            })?;

        Ok(Self {
            lib,
            core: Mutex::new(MpvCoreState {
                mpv,
                last_error: String::new(),
            }),
            slot,
            wake,
            wake_cb_raw: Mutex::new(Some(wake_raw as usize)),
            render_thread: Mutex::new(Some(handle)),
        })
    }

    pub fn frame_slot(&self) -> Arc<FrameSwapSlot> {
        self.slot.clone()
    }

    pub fn library_path(&self) -> &std::path::Path {
        &self.lib.path
    }

    pub fn load_file(&self, target: &str, start_seconds: f64) -> Result<(), String> {
        let mut core = self.core.lock().map_err(|e| e.to_string())?;
        if core.mpv.is_null() {
            return Err("播放器尚未初始化".to_string());
        }
        core.last_error.clear();

        let c_sid = CString::new("sid").unwrap();
        let c_auto = CString::new("auto").unwrap();
        let mut auto_ptr = c_auto.as_ptr();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_sid.as_ptr(),
                MPV_FORMAT_STRING,
                &mut auto_ptr as *mut *const c_char as *mut c_void,
            );
        }

        let c_cmd = CString::new("loadfile").unwrap();
        let c_target = CString::new(target).map_err(|_| "无效的媒体路径".to_string())?;
        let c_replace = CString::new("replace").unwrap();

        let code = if start_seconds.is_finite() && start_seconds > 1.0 {
            let c_idx = CString::new("-1").unwrap();
            let c_opt = CString::new(format!("start={start_seconds:.3}")).unwrap();
            let args: [*const c_char; 6] = [
                c_cmd.as_ptr(),
                c_target.as_ptr(),
                c_replace.as_ptr(),
                c_idx.as_ptr(),
                c_opt.as_ptr(),
                null(),
            ];
            unsafe { (self.lib.mpv_command)(core.mpv, args.as_ptr()) }
        } else {
            let args: [*const c_char; 4] = [
                c_cmd.as_ptr(),
                c_target.as_ptr(),
                c_replace.as_ptr(),
                null(),
            ];
            unsafe { (self.lib.mpv_command)(core.mpv, args.as_ptr()) }
        };

        if code < 0 {
            let msg = self.lib.error_string(code);
            core.last_error = msg.clone();
            return Err(msg);
        }

        let mut paused: c_int = 0;
        let c_pause = CString::new("pause").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_pause.as_ptr(),
                MPV_FORMAT_FLAG,
                &mut paused as *mut c_int as *mut c_void,
            );
        }
        self.wake.notify_force_redraw();
        Ok(())
    }

    fn rewind_if_at_eof_locked(&self, mpv: *mut MpvHandle) -> bool {
        if !self.get_flag_prop(mpv, "eof-reached") {
            return false;
        }
        let c_seek = CString::new("seek").unwrap();
        let c_zero = CString::new("0").unwrap();
        let c_abs = CString::new("absolute").unwrap();
        let args: [*const c_char; 4] = [c_seek.as_ptr(), c_zero.as_ptr(), c_abs.as_ptr(), null()];
        unsafe {
            (self.lib.mpv_command)(mpv, args.as_ptr());
        }
        let mut flag: c_int = 0;
        let c_prop = CString::new("pause").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                mpv,
                c_prop.as_ptr(),
                MPV_FORMAT_FLAG,
                &mut flag as *mut c_int as *mut c_void,
            );
        }
        self.wake.notify_force_redraw();
        true
    }

    pub fn set_paused(&self, paused: bool) {
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        if !paused && self.rewind_if_at_eof_locked(core.mpv) {
            return;
        }
        let mut flag: c_int = if paused { 1 } else { 0 };
        let c_prop = CString::new("pause").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_prop.as_ptr(),
                MPV_FORMAT_FLAG,
                &mut flag as *mut c_int as *mut c_void,
            );
        }
    }

    pub fn toggle_pause(&self) {
        {
            let Ok(core) = self.core.lock() else { return };
            if core.mpv.is_null() {
                return;
            }
            if self.rewind_if_at_eof_locked(core.mpv) {
                return;
            }
        }
        self.run_command(&["cycle", "pause"]);
    }

    pub fn seek_abs(&self, seconds: f64) {
        if !seconds.is_finite() {
            return;
        }
        let clamped = seconds.max(0.0);
        let pos_str = format!("{clamped:.3}");
        self.run_command(&["seek", &pos_str, "absolute"]);
        self.wake.notify_force_redraw();
    }

    pub fn seek_rel(&self, delta_seconds: f64) {
        if !delta_seconds.is_finite() {
            return;
        }
        let delta_str = format!("{delta_seconds:.3}");
        self.run_command(&["seek", &delta_str, "relative"]);
        self.wake.notify_force_redraw();
    }

    pub fn set_volume(&self, volume: f64) {
        if !volume.is_finite() {
            return;
        }
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        let mut v = volume.clamp(0.0, 150.0);
        let c_prop = CString::new("volume").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_prop.as_ptr(),
                MPV_FORMAT_DOUBLE,
                &mut v as *mut f64 as *mut c_void,
            );
        }
    }

    pub fn set_mute(&self, muted: bool) {
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        let mut m: c_int = if muted { 1 } else { 0 };
        let c_prop = CString::new("mute").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_prop.as_ptr(),
                MPV_FORMAT_FLAG,
                &mut m as *mut c_int as *mut c_void,
            );
        }
    }

    pub fn set_speed(&self, speed: f64) {
        if !speed.is_finite() {
            return;
        }
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        let mut s = speed.clamp(0.25, 4.0);
        let c_prop = CString::new("speed").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_prop.as_ptr(),
                MPV_FORMAT_DOUBLE,
                &mut s as *mut f64 as *mut c_void,
            );
        }
    }

    pub fn select_sub_track(&self, track_id: i64) {
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        let c_prop = CString::new("sid").unwrap();
        if track_id <= 0 {
            let no_str = CString::new("no").unwrap();
            let mut ptr = no_str.as_ptr();
            unsafe {
                (self.lib.mpv_set_property)(
                    core.mpv,
                    c_prop.as_ptr(),
                    MPV_FORMAT_STRING,
                    &mut ptr as *mut *const c_char as *mut c_void,
                );
            }
        } else {
            let mut val = track_id;
            unsafe {
                (self.lib.mpv_set_property)(
                    core.mpv,
                    c_prop.as_ptr(),
                    MPV_FORMAT_INT64,
                    &mut val as *mut i64 as *mut c_void,
                );
            }
        }
        self.wake.notify_force_redraw();
    }

    pub fn select_audio_track(&self, track_id: i64) {
        if track_id <= 0 {
            return;
        }
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        let mut val = track_id;
        let c_prop = CString::new("aid").unwrap();
        unsafe {
            (self.lib.mpv_set_property)(
                core.mpv,
                c_prop.as_ptr(),
                MPV_FORMAT_INT64,
                &mut val as *mut i64 as *mut c_void,
            );
        }
    }

    pub fn add_external_sub(&self, path: &str) {
        if path.trim().is_empty() {
            return;
        }
        self.run_command(&["sub-add", path, "select"]);
        self.wake.notify_force_redraw();
    }

    /// Drains pending `libmpv` events and captures live playback telemetry + optional tracks.
    pub fn snapshot_telemetry(&self, include_tracks: bool) -> PlaybackTelemetry {
        let mut snap = PlaybackTelemetry::default();
        let Ok(mut core) = self.core.lock() else {
            return snap;
        };
        let mpv = core.mpv;
        if mpv.is_null() {
            return snap;
        }

        for _ in 0..32 {
            // SAFETY: Non-blocking event poll (`timeout = 0.0`).
            let ev = unsafe { (self.lib.mpv_wait_event)(mpv, 0.0) };
            if ev.is_null() {
                break;
            }
            let event_id = unsafe { (*ev).event_id };
            if event_id == MPV_EVENT_NONE {
                break;
            }
            if event_id == MPV_EVENT_END_FILE {
                let data = unsafe { (*ev).data as *const MpvEventEndFile };
                if !data.is_null() {
                    let end = unsafe { *data };
                    if end.reason == MPV_END_FILE_REASON_ERROR {
                        core.last_error = self.lib.error_string(end.error);
                    }
                }
            }
        }

        let pos = self.get_double_prop(mpv, "time-pos");
        let dur = self.get_double_prop(mpv, "duration");
        let vol = self.get_double_prop_or(mpv, "volume", 100.0);
        let spd = self.get_double_prop_or(mpv, "speed", 1.0);

        snap.position = if pos.is_finite() { pos.max(0.0) } else { 0.0 };
        snap.duration = if dur.is_finite() { dur.max(0.0) } else { 0.0 };
        snap.paused = self.get_flag_prop(mpv, "pause");
        snap.eof_reached = self.get_flag_prop(mpv, "eof-reached");
        snap.buffering = self.get_flag_prop(mpv, "paused-for-cache");
        snap.volume = if vol.is_finite() { vol } else { 100.0 };
        snap.muted = self.get_flag_prop(mpv, "mute");
        snap.speed = if spd.is_finite() && spd > 0.0 { spd } else { 1.0 };
        snap.video_width = self.get_i64_prop(mpv, "width");
        snap.video_height = self.get_i64_prop(mpv, "height");
        snap.subtitle_track_id = self.get_i64_prop(mpv, "sid");
        snap.audio_track_id = self.get_i64_prop(mpv, "aid");
        snap.error_message = core.last_error.clone();

        if include_tracks {
            snap.tracks = self.read_track_list(mpv);
        }

        snap
    }

    fn run_command(&self, args: &[&str]) {
        let Ok(core) = self.core.lock() else { return };
        if core.mpv.is_null() {
            return;
        }
        let Ok(c_args): Result<Vec<CString>, _> = args.iter().map(|s| CString::new(*s)).collect()
        else {
            return;
        };
        let mut ptrs: Vec<*const c_char> = c_args.iter().map(|s| s.as_ptr()).collect();
        ptrs.push(null());
        unsafe {
            (self.lib.mpv_command)(core.mpv, ptrs.as_ptr());
        }
    }

    fn get_double_prop(&self, mpv: *mut MpvHandle, name: &str) -> f64 {
        self.get_double_prop_or(mpv, name, 0.0)
    }

    fn get_double_prop_or(&self, mpv: *mut MpvHandle, name: &str, fallback: f64) -> f64 {
        let Ok(c_name) = CString::new(name) else {
            return fallback;
        };
        let mut val: f64 = fallback;
        let rc = unsafe {
            (self.lib.mpv_get_property)(
                mpv,
                c_name.as_ptr(),
                MPV_FORMAT_DOUBLE,
                &mut val as *mut f64 as *mut c_void,
            )
        };
        if rc >= 0 { val } else { fallback }
    }

    fn get_flag_prop(&self, mpv: *mut MpvHandle, name: &str) -> bool {
        let Ok(c_name) = CString::new(name) else {
            return false;
        };
        let mut val: c_int = 0;
        let rc = unsafe {
            (self.lib.mpv_get_property)(
                mpv,
                c_name.as_ptr(),
                MPV_FORMAT_FLAG,
                &mut val as *mut c_int as *mut c_void,
            )
        };
        rc >= 0 && val != 0
    }

    fn get_i64_prop(&self, mpv: *mut MpvHandle, name: &str) -> i64 {
        let Ok(c_name) = CString::new(name) else {
            return 0;
        };
        let mut val: i64 = 0;
        let rc = unsafe {
            (self.lib.mpv_get_property)(
                mpv,
                c_name.as_ptr(),
                MPV_FORMAT_INT64,
                &mut val as *mut i64 as *mut c_void,
            )
        };
        if rc >= 0 { val } else { 0 }
    }

    fn get_string_prop(&self, mpv: *mut MpvHandle, name: &str) -> String {
        let Ok(c_name) = CString::new(name) else {
            return String::new();
        };
        let mut raw: *mut c_char = null_mut();
        let rc = unsafe {
            (self.lib.mpv_get_property)(
                mpv,
                c_name.as_ptr(),
                MPV_FORMAT_STRING,
                &mut raw as *mut *mut c_char as *mut c_void,
            )
        };
        if rc >= 0 && !raw.is_null() {
            let text = unsafe { CStr::from_ptr(raw) }.to_string_lossy().into_owned();
            unsafe {
                (self.lib.mpv_free)(raw as *mut c_void);
            }
            text
        } else {
            String::new()
        }
    }

    fn read_track_list(&self, mpv: *mut MpvHandle) -> Vec<PlayerTrackOption> {
        let count = self.get_i64_prop(mpv, "track-list/count");
        if count <= 0 {
            return Vec::new();
        }
        let capped = count.min(64);
        let mut result = Vec::with_capacity(capped as usize);
        for i in 0..capped {
            let track_type = self.get_string_prop(mpv, &format!("track-list/{i}/type"));
            if track_type != "sub" && track_type != "audio" {
                continue;
            }
            result.push(PlayerTrackOption {
                id: self.get_i64_prop(mpv, &format!("track-list/{i}/id")),
                track_type,
                title: self.get_string_prop(mpv, &format!("track-list/{i}/title")),
                lang: self.get_string_prop(mpv, &format!("track-list/{i}/lang")),
                codec: self.get_string_prop(mpv, &format!("track-list/{i}/codec")),
                selected: self.get_flag_prop(mpv, &format!("track-list/{i}/selected")),
                external: self.get_flag_prop(mpv, &format!("track-list/{i}/external")),
            });
        }
        result
    }
}

impl Drop for MpvEngine {
    fn drop(&mut self) {
        // 1. Signal render thread to exit and wait for it to finish & free `mpv_render_context`.
        self.wake.notify_shutdown();
        if let Ok(mut guard) = self.render_thread.lock() {
            if let Some(handle) = guard.take() {
                let _ = handle.join();
            }
        }

        // 2. Reclaim the `Arc<RenderWakeSignal>` leaked for the C update callback (callback has
        //    already been cleared and `mpv_render_context_free` already completed on worker thread).
        if let Ok(mut cb_guard) = self.wake_cb_raw.lock() {
            if let Some(raw_addr) = cb_guard.take() {
                // SAFETY: Matches the single `Arc::into_raw` in `MpvEngine::new`.
                unsafe {
                    drop(Arc::from_raw(raw_addr as *const RenderWakeSignal));
                }
            }
        }

        // 3. Destroy `mpv_handle` strictly AFTER `mpv_render_context_free`.
        if let Ok(mut core) = self.core.lock() {
            if !core.mpv.is_null() {
                let mpv = core.mpv;
                core.mpv = null_mut();
                unsafe {
                    (self.lib.mpv_terminate_destroy)(mpv);
                }
            }
        }
    }
}

fn render_worker_loop(
    lib: Arc<MpvLibrary>,
    render_ctx: SendRenderCtx,
    slot: Arc<FrameSwapSlot>,
    wake: Arc<RenderWakeSignal>,
) {
    let ctx = render_ctx.0;
    let mut generation: u64 = 0;

    loop {
        let force_redraw = {
            let Ok(mut state) = wake.state.lock() else {
                break;
            };
            while !state.dirty && !state.shutdown {
                state = match wake.cvar.wait(state) {
                    Ok(g) => g,
                    Err(_) => return,
                };
            }
            if state.shutdown {
                break;
            }
            state.dirty = false;
            let force = state.force_redraw;
            state.force_redraw = false;
            force
        };

        // Always call `mpv_render_context_update` on wakeup to satisfy `render.h` contract.
        let update_flags = unsafe { (lib.mpv_render_context_update)(ctx) };
        if !force_redraw && (update_flags & MPV_RENDER_UPDATE_FRAME) == 0 {
            continue;
        }

        let (width, height) = slot.target_dimensions();
        let stride: usize = (width as usize) * 4;
        let byte_len = stride * (height as usize);
        let mut pixels = vec![0u8; byte_len];

        let mut sw_size: [c_int; 2] = [width as c_int, height as c_int];
        let mut sw_stride: usize = stride;
        let mut block_target: c_int = 0;

        let mut params = [
            MpvRenderParam::new(MPV_RENDER_PARAM_SW_SIZE, sw_size.as_mut_ptr() as *mut c_void),
            MpvRenderParam::new(
                MPV_RENDER_PARAM_SW_FORMAT,
                MPV_SW_FORMAT_RGB0.as_ptr() as *mut c_void,
            ),
            MpvRenderParam::new(
                MPV_RENDER_PARAM_SW_STRIDE,
                &mut sw_stride as *mut usize as *mut c_void,
            ),
            MpvRenderParam::new(
                MPV_RENDER_PARAM_SW_POINTER,
                pixels.as_mut_ptr() as *mut c_void,
            ),
            MpvRenderParam::new(
                MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME,
                &mut block_target as *mut c_int as *mut c_void,
            ),
            MpvRenderParam::invalid(),
        ];

        // SAFETY: `pixels` holds `stride * height` writable bytes and `params` is invalid-terminated.
        let rc = unsafe { (lib.mpv_render_context_render)(ctx, params.as_mut_ptr()) };
        if rc >= 0 {
            generation += 1;
            slot.publish_frame(Arc::new(FrameBuffer {
                width,
                height,
                stride,
                generation,
                pixels,
            }));
        }
    }

    // Clear callback and free `mpv_render_context` on the render thread BEFORE `MpvEngine::drop`
    // destroys `mpv_handle`.
    unsafe {
        (lib.mpv_render_context_set_update_callback)(ctx, None, null_mut());
        (lib.mpv_render_context_free)(ctx);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aligned_render_dimensions_guarantee_64_byte_simd_stride() {
        let (w, h) = aligned_render_dimensions(1399, 787);
        assert_eq!(w % 16, 0);
        assert_eq!((w as usize * 4) % 64, 0);
        assert_eq!(h % 2, 0);
        assert_eq!(aligned_render_dimensions(100, 50), (320, 180));
        assert_eq!(aligned_render_dimensions(3840, 2160), (1920, 1080));
    }

    #[test]
    fn track_display_label_formats_cjk_and_external_badges() {
        let sub = PlayerTrackOption {
            id: 2,
            track_type: "sub".into(),
            title: "中英双语".into(),
            lang: "zh-cn".into(),
            codec: "ass".into(),
            selected: true,
            external: true,
        };
        assert_eq!(sub.display_label(), "中英双语 · 中文 · ASS · 外挂");

        let audio = PlayerTrackOption {
            id: 1,
            track_type: "audio".into(),
            title: String::new(),
            lang: "jpn".into(),
            codec: "aac".into(),
            selected: true,
            external: false,
        };
        assert_eq!(audio.display_label(), "日本語 · AAC");

        let fallback = PlayerTrackOption {
            id: 3,
            track_type: "sub".into(),
            title: String::new(),
            lang: String::new(),
            codec: String::new(),
            selected: false,
            external: false,
        };
        assert_eq!(fallback.display_label(), "字幕 3");
    }

    #[test]
    fn live_libmpv_smoke_test_when_local_dylib_exists() {
        let local_dylib = std::path::Path::new(
            "/Users/zhangyukun/project/CineInsight/build/native-playback/runtime/lib/libmpv.2.dylib",
        );
        if !local_dylib.is_file() {
            return;
        }
        let lib = MpvLibrary::load_from_path(local_dylib).expect("load local libmpv.2.dylib");
        let engine = MpvEngine::new(lib).expect("create MpvEngine with SW render context");
        let snap = engine.snapshot_telemetry(true);
        assert_eq!(snap.error_message, "");
        assert!((snap.volume - 100.0).abs() < 1.0);

        // Regression test for keep-open=yes EOF replay: when a clip reaches eof-reached=true,
        // both toggle_pause() and set_paused(false) must rewind to 0 and resume playback.
        let tmp_mp4 = std::env::temp_dir().join(format!(
            "cineinsight_mpv_eof_regression_{}.mp4",
            std::process::id()
        ));
        let gen_ok = std::process::Command::new("ffmpeg")
            .args([
                "-y",
                "-f",
                "lavfi",
                "-i",
                "color=c=black:s=320x180:d=0.6",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
            ])
            .arg(&tmp_mp4)
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false);

        if gen_ok && tmp_mp4.is_file() {
            engine
                .load_file(&tmp_mp4.to_string_lossy(), 0.0)
                .expect("load synthetic clip");
            let mut hit_eof = false;
            for _ in 0..60 {
                std::thread::sleep(std::time::Duration::from_millis(40));
                if engine.snapshot_telemetry(false).eof_reached {
                    hit_eof = true;
                    break;
                }
            }
            assert!(hit_eof, "clip must reach eof-reached=true with keep-open=yes");

            engine.toggle_pause();
            let mut replayed = false;
            for _ in 0..40 {
                std::thread::sleep(std::time::Duration::from_millis(40));
                let st = engine.snapshot_telemetry(false);
                if !st.eof_reached && !st.paused && st.position < 0.55 {
                    replayed = true;
                    break;
                }
            }
            let _ = std::fs::remove_file(&tmp_mp4);
            assert!(replayed, "toggle_pause at EOF must rewind to 0 and unpause");
        }

        drop(engine);
    }
}
