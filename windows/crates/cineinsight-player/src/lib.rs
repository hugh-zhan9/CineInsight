//! Embedded `libmpv` (`libmpv-2.dll` / `mpv-2.dll`) player engine, `wgpu` shader / `tiny-skia`
//! software fallback video surface, progress-sync state machine, and STARVEIL Cinema Player HUD.

pub mod engine;
pub mod ffi;
pub mod hud;
pub mod loader;
pub mod surface;
pub mod sync;

pub use engine::{
    aligned_render_dimensions, friendly_lang, FrameBuffer, FrameSwapSlot, MpvEngine,
    PlaybackTelemetry, PlayerTrackOption, MPV_INIT_OPTIONS,
};
pub use hud::{
    ActivePopover, PlayerMessage, PlayerOverlay, ASR_LANG_OPTIONS, PLAYBACK_SPEEDS,
};
pub use loader::{
    build_candidate_paths, candidate_library_paths, probe_libmpv, LibmpvAvailability, MpvLibrary,
    ENV_LIBMPV_PATH,
};
pub use surface::{
    compute_aspect_scale, is_software_renderer_active, rgb0_to_rgba_opaque, video_surface_view,
    VideoFrameSource, VideoPipeline, VideoPrimitive, VideoSurfaceProgram,
};
pub use sync::{
    compute_completed, should_auto_hide_hud, should_refresh_tracks, ProgressReport,
    ProgressSyncTracker, SubGenHotLoadAction, SubGenPollState, HUD_AUTO_HIDE_DURATION,
    PERIODIC_REPORT_INTERVAL, SUBGEN_POLL_INTERVAL, TELEMETRY_POLL_INTERVAL,
};
