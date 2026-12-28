//! Raw C ABI bindings for `libmpv` (`mpv/client.h` + `mpv/render.h`).
//! Verified directly against `native/playback/include/mpv/{client,render}.h`.

use std::ffi::{c_char, c_double, c_int, c_void};

/// Opaque `mpv_handle` pointer returned by `mpv_create()`.
#[repr(C)]
pub struct MpvHandle {
    _private: [u8; 0],
}

/// Opaque `mpv_render_context` pointer created by `mpv_render_context_create()`.
#[repr(C)]
pub struct MpvRenderContext {
    _private: [u8; 0],
}

// `mpv_format` enum values (`client.h:630`)
pub const MPV_FORMAT_NONE: c_int = 0;
pub const MPV_FORMAT_STRING: c_int = 1;
pub const MPV_FORMAT_OSD_STRING: c_int = 2;
pub const MPV_FORMAT_FLAG: c_int = 3;
pub const MPV_FORMAT_INT64: c_int = 4;
pub const MPV_FORMAT_DOUBLE: c_int = 5;
pub const MPV_FORMAT_NODE: c_int = 6;

// `mpv_event_id` enum values (`client.h:1242`)
pub const MPV_EVENT_NONE: c_int = 0;
pub const MPV_EVENT_SHUTDOWN: c_int = 1;
pub const MPV_EVENT_START_FILE: c_int = 6;
pub const MPV_EVENT_END_FILE: c_int = 7;
pub const MPV_EVENT_FILE_LOADED: c_int = 8;
pub const MPV_EVENT_SEEK: c_int = 20;
pub const MPV_EVENT_PLAYBACK_RESTART: c_int = 21;

// `mpv_end_file_reason` enum values (`client.h:1461`)
pub const MPV_END_FILE_REASON_EOF: c_int = 0;
pub const MPV_END_FILE_REASON_STOP: c_int = 2;
pub const MPV_END_FILE_REASON_QUIT: c_int = 3;
pub const MPV_END_FILE_REASON_ERROR: c_int = 4;
pub const MPV_END_FILE_REASON_REDIRECT: c_int = 5;

// `mpv_render_param_type` enum values (`render.h:183`)
pub const MPV_RENDER_PARAM_INVALID: c_int = 0;
pub const MPV_RENDER_PARAM_API_TYPE: c_int = 1;
pub const MPV_RENDER_PARAM_OPENGL_INIT_PARAMS: c_int = 2;
pub const MPV_RENDER_PARAM_OPENGL_FBO: c_int = 3;
pub const MPV_RENDER_PARAM_FLIP_Y: c_int = 4;
pub const MPV_RENDER_PARAM_DEPTH: c_int = 5;
pub const MPV_RENDER_PARAM_ADVANCED_CONTROL: c_int = 10;
pub const MPV_RENDER_PARAM_NEXT_FRAME_INFO: c_int = 11;
pub const MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME: c_int = 12;
pub const MPV_RENDER_PARAM_SKIP_RENDERING: c_int = 13;
pub const MPV_RENDER_PARAM_SW_SIZE: c_int = 17;
pub const MPV_RENDER_PARAM_SW_FORMAT: c_int = 18;
pub const MPV_RENDER_PARAM_SW_STRIDE: c_int = 19;
pub const MPV_RENDER_PARAM_SW_POINTER: c_int = 20;

// `mpv_render_update_flag` (`render.h:678`)
pub const MPV_RENDER_UPDATE_FRAME: u64 = 1 << 0;

// Null-terminated C string literals for `MPV_RENDER_API_TYPE_SW` & `rgb0`.
pub const MPV_RENDER_API_TYPE_SW: &[u8] = b"sw\0";
pub const MPV_SW_FORMAT_RGB0: &[u8] = b"rgb0\0";

/// `struct mpv_event` (`client.h:1580`).
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MpvEvent {
    pub event_id: c_int,
    pub error: c_int,
    pub reply_userdata: u64,
    pub data: *mut c_void,
}

/// `struct mpv_event_end_file` (`client.h:1504`).
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MpvEventEndFile {
    pub reason: c_int,
    pub error: c_int,
    pub playlist_entry_id: i64,
    pub playlist_insert_id: i64,
    pub playlist_insert_num_entries: c_int,
}

/// `struct mpv_render_param` (`render.h:472`).
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct MpvRenderParam {
    pub param_type: c_int,
    pub data: *mut c_void,
}

impl MpvRenderParam {
    pub const fn invalid() -> Self {
        Self {
            param_type: MPV_RENDER_PARAM_INVALID,
            data: std::ptr::null_mut(),
        }
    }

    pub const fn new(param_type: c_int, data: *mut c_void) -> Self {
        Self { param_type, data }
    }
}

/// Callback type passed to `mpv_render_context_set_update_callback()`.
pub type MpvRenderUpdateFn = unsafe extern "C" fn(cb_ctx: *mut c_void);

// 16 C ABI function pointer signatures matching `MPVNativeBridge.m`.
pub type MpvCreateFn = unsafe extern "C" fn() -> *mut MpvHandle;
pub type MpvInitializeFn = unsafe extern "C" fn(ctx: *mut MpvHandle) -> c_int;
pub type MpvSetOptionStringFn =
    unsafe extern "C" fn(ctx: *mut MpvHandle, name: *const c_char, data: *const c_char) -> c_int;
pub type MpvSetOptionFn = unsafe extern "C" fn(
    ctx: *mut MpvHandle,
    name: *const c_char,
    format: c_int,
    data: *mut c_void,
) -> c_int;
pub type MpvSetPropertyFn = unsafe extern "C" fn(
    ctx: *mut MpvHandle,
    name: *const c_char,
    format: c_int,
    data: *mut c_void,
) -> c_int;
pub type MpvGetPropertyFn = unsafe extern "C" fn(
    ctx: *mut MpvHandle,
    name: *const c_char,
    format: c_int,
    data: *mut c_void,
) -> c_int;
pub type MpvFreeFn = unsafe extern "C" fn(data: *mut c_void);
pub type MpvCommandFn =
    unsafe extern "C" fn(ctx: *mut MpvHandle, args: *const *const c_char) -> c_int;
pub type MpvWaitEventFn =
    unsafe extern "C" fn(ctx: *mut MpvHandle, timeout: c_double) -> *mut MpvEvent;
pub type MpvErrorStringFn = unsafe extern "C" fn(error: c_int) -> *const c_char;
pub type MpvTerminateDestroyFn = unsafe extern "C" fn(ctx: *mut MpvHandle);

pub type MpvRenderContextCreateFn = unsafe extern "C" fn(
    res: *mut *mut MpvRenderContext,
    mpv: *mut MpvHandle,
    params: *mut MpvRenderParam,
) -> c_int;
pub type MpvRenderContextRenderFn =
    unsafe extern "C" fn(ctx: *mut MpvRenderContext, params: *mut MpvRenderParam) -> c_int;
pub type MpvRenderContextUpdateFn = unsafe extern "C" fn(ctx: *mut MpvRenderContext) -> u64;
pub type MpvRenderContextSetUpdateCallbackFn = unsafe extern "C" fn(
    ctx: *mut MpvRenderContext,
    callback: Option<MpvRenderUpdateFn>,
    callback_ctx: *mut c_void,
);
pub type MpvRenderContextFreeFn = unsafe extern "C" fn(ctx: *mut MpvRenderContext);

#[cfg(test)]
mod tests {
    use super::*;
    use std::mem::{align_of, size_of};

    #[test]
    fn c_abi_constants_match_mpv_headers() {
        assert_eq!(MPV_FORMAT_NONE, 0);
        assert_eq!(MPV_FORMAT_STRING, 1);
        assert_eq!(MPV_FORMAT_FLAG, 3);
        assert_eq!(MPV_FORMAT_INT64, 4);
        assert_eq!(MPV_FORMAT_DOUBLE, 5);

        assert_eq!(MPV_EVENT_NONE, 0);
        assert_eq!(MPV_EVENT_END_FILE, 7);
        assert_eq!(MPV_END_FILE_REASON_EOF, 0);
        assert_eq!(MPV_END_FILE_REASON_ERROR, 4);

        assert_eq!(MPV_RENDER_PARAM_INVALID, 0);
        assert_eq!(MPV_RENDER_PARAM_API_TYPE, 1);
        assert_eq!(MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, 12);
        assert_eq!(MPV_RENDER_PARAM_SW_SIZE, 17);
        assert_eq!(MPV_RENDER_PARAM_SW_FORMAT, 18);
        assert_eq!(MPV_RENDER_PARAM_SW_STRIDE, 19);
        assert_eq!(MPV_RENDER_PARAM_SW_POINTER, 20);
        assert_eq!(MPV_RENDER_API_TYPE_SW, b"sw\0");
        assert_eq!(MPV_SW_FORMAT_RGB0, b"rgb0\0");
    }

    #[test]
    fn c_abi_structs_have_valid_pointer_aligned_layout() {
        assert_eq!(align_of::<MpvRenderParam>(), align_of::<*mut c_void>());
        assert!(size_of::<MpvRenderParam>() >= size_of::<c_int>() + size_of::<*mut c_void>());
        assert_eq!(align_of::<MpvEvent>(), align_of::<u64>());
        assert!(size_of::<MpvEvent>() >= 24);
        assert!(size_of::<MpvEventEndFile>() >= 24);
        let term = MpvRenderParam::invalid();
        assert_eq!(term.param_type, 0);
        assert!(term.data.is_null());
    }
}
