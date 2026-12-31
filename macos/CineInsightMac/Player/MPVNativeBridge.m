#import "MPVNativeBridge.h"
#import <OpenGL/gl3.h>
#include <dlfcn.h>
#include <pthread.h>
#include <math.h>
#include "mpv/client.h"
#include "mpv/render.h"
#include "mpv/render_gl.h"

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

#define MPV_SYM(name) static __typeof__(name) *fn_##name
MPV_SYM(mpv_create);
MPV_SYM(mpv_initialize);
MPV_SYM(mpv_set_option_string);
MPV_SYM(mpv_set_option);
MPV_SYM(mpv_set_property);
MPV_SYM(mpv_get_property);
MPV_SYM(mpv_free);
MPV_SYM(mpv_command);
MPV_SYM(mpv_wait_event);
MPV_SYM(mpv_error_string);
MPV_SYM(mpv_terminate_destroy);
MPV_SYM(mpv_render_context_create);
MPV_SYM(mpv_render_context_render);
MPV_SYM(mpv_render_context_update);
MPV_SYM(mpv_render_context_set_update_callback);
MPV_SYM(mpv_render_context_free);

static void *gLibraryHandle = NULL;
static char *gLoadedPath = NULL;
static pthread_mutex_t gLibraryMutex = PTHREAD_MUTEX_INITIALIZER;

static NSError *makeMPVError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"com.cineinsight.mpv"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"libmpv error"}];
}

static BOOL loadMPVLibrary(NSString *path, NSError **error) {
    pthread_mutex_lock(&gLibraryMutex);
    const char *cPath = path.fileSystemRepresentation;
    if (gLibraryHandle != NULL) {
        if (gLoadedPath != NULL && strcmp(gLoadedPath, cPath) == 0) {
            pthread_mutex_unlock(&gLibraryMutex);
            return YES;
        }
        // Reuse already loaded handle in this process if same library family.
        pthread_mutex_unlock(&gLibraryMutex);
        return YES;
    }

    void *handle = dlopen(cPath, RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        const char *err = dlerror();
        NSString *msg = err ? [NSString stringWithUTF8String:err] : @"dlopen failed";
        pthread_mutex_unlock(&gLibraryMutex);
        if (error) *error = makeMPVError(-1, [NSString stringWithFormat:@"无法加载 libmpv: %@", msg]);
        return NO;
    }

#define LOAD_SYM(sym) do { \
    fn_##sym = dlsym(handle, #sym); \
    if (!fn_##sym) { \
        dlclose(handle); \
        pthread_mutex_unlock(&gLibraryMutex); \
        if (error) *error = makeMPVError(-2, [NSString stringWithFormat:@"libmpv 缺少符号: %s", #sym]); \
        return NO; \
    } \
} while (0)

    LOAD_SYM(mpv_create);
    LOAD_SYM(mpv_initialize);
    LOAD_SYM(mpv_set_option_string);
    LOAD_SYM(mpv_set_option);
    LOAD_SYM(mpv_set_property);
    LOAD_SYM(mpv_get_property);
    LOAD_SYM(mpv_free);
    LOAD_SYM(mpv_command);
    LOAD_SYM(mpv_wait_event);
    LOAD_SYM(mpv_error_string);
    LOAD_SYM(mpv_terminate_destroy);
    LOAD_SYM(mpv_render_context_create);
    LOAD_SYM(mpv_render_context_render);
    LOAD_SYM(mpv_render_context_update);
    LOAD_SYM(mpv_render_context_set_update_callback);
    LOAD_SYM(mpv_render_context_free);
#undef LOAD_SYM

    gLibraryHandle = handle;
    gLoadedPath = strdup(cPath);
    pthread_mutex_unlock(&gLibraryMutex);
    return YES;
}

static void *mpvGLProcAddress(void *ctx, const char *name) {
    (void)ctx;
    return dlsym(RTLD_DEFAULT, name);
}

@implementation MPVMediaTrackInfo
- (instancetype)init {
    self = [super init];
    if (self) {
        _type = @"";
        _title = @"";
        _lang = @"";
        _codec = @"";
    }
    return self;
}
@end

@implementation MPVPlaybackSnapshot
- (instancetype)init {
    self = [super init];
    if (self) {
        _errorMessage = @"";
        _speed = 1.0;
        _volume = 100.0;
    }
    return self;
}
@end

@interface MPVOpenGLSurfaceView : NSOpenGLView {
    NSLock *_lock;
    dispatch_queue_t _renderQueue;
    BOOL _queued;
    BOOL _stopped;
    NSSize _backingSize;
}
@property (nonatomic, assign, nullable) mpv_render_context *renderContext;
- (void)requestRender;
- (void)updateBackingMetrics;
- (void)stopAndDrain;
- (void)freeRenderContextAndStop:(mpv_render_context *)renderer;
@end

static void mpvRenderUpdateCallback(void *ctx) {
    MPVOpenGLSurfaceView *view = (__bridge MPVOpenGLSurfaceView *)ctx;
    [view requestRender];
}

@implementation MPVOpenGLSurfaceView

- (instancetype)initWithFrame:(NSRect)frameRect pixelFormat:(NSOpenGLPixelFormat *)format {
    self = [super initWithFrame:frameRect pixelFormat:format];
    if (self) {
        _lock = [[NSLock alloc] init];
        _renderQueue = dispatch_queue_create("com.cineinsight.macos.mpv.render", DISPATCH_QUEUE_SERIAL);
        self.wantsBestResolutionOpenGLSurface = YES;
        self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    }
    return self;
}

- (void)prepareOpenGL {
    [super prepareOpenGL];
    GLint swapInt = 1;
    [self.openGLContext setValues:&swapInt forParameter:NSOpenGLContextParameterSwapInterval];
    [self updateBackingMetrics];
}

- (void)reshape {
    [super reshape];
    [self updateBackingMetrics];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self updateBackingMetrics];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self updateBackingMetrics];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) {
        [self updateBackingMetrics];
    }
}

- (void)updateBackingMetrics {
    NSSize px = [self convertRectToBacking:self.bounds].size;
    [_lock lock];
    _backingSize = px;
    [_lock unlock];
    if (self.openGLContext) {
        CGLLockContext(self.openGLContext.CGLContextObj);
        [self.openGLContext update];
        CGLUnlockContext(self.openGLContext.CGLContextObj);
    }
    [self requestRender];
}

- (void)requestRender {
    [_lock lock];
    if (_queued || _stopped) {
        [_lock unlock];
        return;
    }
    _queued = YES;
    [_lock unlock];

    __weak typeof(self) weakSelf = self;
    dispatch_async(_renderQueue, ^{
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        [strongSelf->_lock lock];
        NSSize size = strongSelf->_backingSize;
        BOOL stopped = strongSelf->_stopped;
        strongSelf->_queued = NO;
        mpv_render_context *renderer = strongSelf->_renderContext;
        [strongSelf->_lock unlock];

        if (stopped || renderer == NULL || size.width < 1 || size.height < 1) {
            return;
        }

        NSOpenGLContext *context = strongSelf.openGLContext;
        if (!context) return;

        CGLLockContext(context.CGLContextObj);
        [context makeCurrentContext];
        glBindFramebuffer(GL_FRAMEBUFFER, 0);

        mpv_opengl_fbo fbo = {
            .fbo = 0,
            .w = (int)llround(size.width),
            .h = (int)llround(size.height),
            .internal_format = 0
        };
        int flipY = 1;
        int blockTarget = 0;
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_OPENGL_FBO, &fbo},
            {MPV_RENDER_PARAM_FLIP_Y, &flipY},
            {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &blockTarget},
            {MPV_RENDER_PARAM_INVALID, NULL}
        };

        if (fn_mpv_render_context_update) {
            fn_mpv_render_context_update(renderer);
        }
        if (fn_mpv_render_context_render) {
            fn_mpv_render_context_render(renderer, params);
        }
        [context flushBuffer];
        CGLUnlockContext(context.CGLContextObj);
    });
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    [self requestRender];
}

- (void)stopAndDrain {
    [_lock lock];
    _stopped = YES;
    _renderContext = NULL;
    [_lock unlock];
    dispatch_sync(_renderQueue, ^{});
}

- (void)freeRenderContextAndStop:(mpv_render_context *)renderer {
    [self stopAndDrain];
    if (renderer != NULL && fn_mpv_render_context_free) {
        NSOpenGLContext *context = self.openGLContext;
        if (context) {
            CGLContextObj cgl = context.CGLContextObj;
            CGLLockContext(cgl);
            [context makeCurrentContext];
            fn_mpv_render_context_free(renderer);
            [NSOpenGLContext clearCurrentContext];
            CGLUnlockContext(cgl);
        } else {
            fn_mpv_render_context_free(renderer);
        }
    }
}

- (BOOL)acceptsFirstResponder {
    return NO;
}

@end

@interface MPVNativePlayerView () {
    mpv_handle *_mpv;
    mpv_render_context *_renderer;
    MPVOpenGLSurfaceView *_glView;
    BOOL _isShutdown;
    NSString *_lastErrorText;
}
@property (nonatomic, readwrite, getter=isReady) BOOL ready;
@property (nonatomic, copy, readwrite, nullable) NSString *loadedLibraryPath;
@end

@implementation MPVNativePlayerView

+ (nullable NSString *)resolveLibraryPath {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];

    NSURL *resURL = [NSBundle mainBundle].resourceURL;
    if (resURL) {
        NSString *bundled = [[resURL URLByAppendingPathComponent:@"native-playback/lib/libmpv.2.dylib"] path];
        if (bundled) [candidates addObject:bundled];
    }

#ifdef DEBUG
    NSString *envDir = [NSProcessInfo processInfo].environment[@"CINEINSIGHT_NATIVE_RUNTIME_DIR"];
    if (envDir.length > 0) {
        [candidates addObject:[envDir stringByAppendingPathComponent:@"lib/libmpv.2.dylib"]];
    }

    NSString *cwd = fm.currentDirectoryPath;
    if (cwd.length > 0) {
        [candidates addObject:[cwd stringByAppendingPathComponent:@"build/native-playback/runtime/lib/libmpv.2.dylib"]];
    }
#endif

    for (NSString *path in candidates) {
        if ([fm isReadableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.backgroundColor = [NSColor blackColor].CGColor;
        _lastErrorText = @"";
    }
    return self;
}

- (void)dealloc {
    if ([NSThread isMainThread]) {
        [self shutdown];
    } else if (!_isShutdown) {
        _isShutdown = YES;
        mpv_render_context *renderer = _renderer;
        mpv_handle *mpv = _mpv;
        MPVOpenGLSurfaceView *glView = _glView;
        _renderer = NULL;
        _mpv = NULL;
        _glView = nil;
        if (renderer && fn_mpv_render_context_set_update_callback) {
            fn_mpv_render_context_set_update_callback(renderer, NULL, NULL);
        }
        if (glView) {
            [glView freeRenderContextAndStop:renderer];
        } else if (renderer && fn_mpv_render_context_free) {
            fn_mpv_render_context_free(renderer);
        }
        if (mpv && fn_mpv_terminate_destroy) {
            fn_mpv_terminate_destroy(mpv);
        }
    }
}

- (BOOL)setupWithLibraryPath:(NSString *)libraryPath error:(NSError **)error {
    if (self.ready) return YES;
    if (!loadMPVLibrary(libraryPath, error)) {
        return NO;
    }

    _mpv = fn_mpv_create();
    if (!_mpv) {
        if (error) *error = makeMPVError(-3, @"mpv_create 失败");
        return NO;
    }

    const char *options[][2] = {
        {"vo", "libmpv"},
        {"config", "no"},
        {"load-scripts", "no"},
        {"input-default-bindings", "no"},
        {"osc", "no"},
        {"ytdl", "no"},
        {"sub-auto", "fuzzy"},
        {"audio-file-auto", "fuzzy"},
        {"idle", "yes"},
        {"keep-open", "yes"},
        {"pause", "no"},
        {"mute", "no"},
        {"volume", "100"},
        {"hwdec", "auto-safe"},
        {"hr-seek-framedrop", "yes"},
        {"cache", "yes"},
        {"cache-secs", "120"},
        {"demuxer-max-bytes", "268435456"},
        {"demuxer-max-back-bytes", "67108864"},
        {"demuxer-readahead-secs", "120"},
        {"osd-level", "0"}
    };

    for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
        fn_mpv_set_option_string(_mpv, options[i][0], options[i][1]);
    }

    int initCode = fn_mpv_initialize(_mpv);
    if (initCode < 0) {
        const char *msg = fn_mpv_error_string(initCode);
        if (error) *error = makeMPVError(initCode, [NSString stringWithFormat:@"mpv_initialize 失败: %s", msg ?: "unknown"]);
        [self shutdown];
        return NO;
    }

    NSOpenGLPixelFormatAttribute attrs[] = {
        NSOpenGLPFAOpenGLProfile, NSOpenGLProfileVersion3_2Core,
        NSOpenGLPFADoubleBuffer,
        NSOpenGLPFAAccelerated,
        NSOpenGLPFAColorSize, 24,
        NSOpenGLPFAAlphaSize, 8,
        0
    };
    NSOpenGLPixelFormat *pixelFormat = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
    if (!pixelFormat) {
        if (error) *error = makeMPVError(-4, @"无法创建 OpenGL PixelFormat");
        [self shutdown];
        return NO;
    }

    _glView = [[MPVOpenGLSurfaceView alloc] initWithFrame:self.bounds pixelFormat:pixelFormat];
    [self addSubview:_glView];

    [_glView.openGLContext makeCurrentContext];
    mpv_opengl_init_params glInit = {
        .get_proc_address = mpvGLProcAddress,
        .get_proc_address_ctx = NULL
    };
    mpv_render_param renderParams[] = {
        {MPV_RENDER_PARAM_API_TYPE, MPV_RENDER_API_TYPE_OPENGL},
        {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &glInit},
        {MPV_RENDER_PARAM_INVALID, NULL}
    };

    int rcCode = fn_mpv_render_context_create(&_renderer, _mpv, renderParams);
    if (rcCode < 0 || !_renderer) {
        const char *msg = fn_mpv_error_string(rcCode);
        if (error) *error = makeMPVError(rcCode, [NSString stringWithFormat:@"mpv_render_context_create 失败: %s", msg ?: "unknown"]);
        [self shutdown];
        return NO;
    }

    _glView.renderContext = _renderer;
    fn_mpv_render_context_set_update_callback(_renderer, mpvRenderUpdateCallback, (__bridge void *)_glView);
    [_glView updateBackingMetrics];

    self.loadedLibraryPath = libraryPath;
    self.ready = YES;
    return YES;
}

- (BOOL)loadMedia:(NSString *)pathOrURL
     startSeconds:(double)startSeconds
            error:(NSError **)error {
    return [self loadMedia:pathOrURL startSeconds:startSeconds startPaused:NO error:error];
}

- (BOOL)loadMedia:(NSString *)pathOrURL
     startSeconds:(double)startSeconds
      startPaused:(BOOL)startPaused
            error:(NSError **)error {
    if (!self.ready || !_mpv) {
        if (error) *error = makeMPVError(-5, @"播放器尚未初始化");
        return NO;
    }

    _lastErrorText = @"";
    const char *autoSid = "auto";
    fn_mpv_set_property(_mpv, "sid", MPV_FORMAT_STRING, &autoSid);

    int initialPause = startPaused ? 1 : 0;
    fn_mpv_set_property(_mpv, "pause", MPV_FORMAT_FLAG, &initialPause);

    const char *target = pathOrURL.UTF8String;
    int code = 0;
    BOOL useStartOption = startPaused ? (startSeconds > 0.001 && isfinite(startSeconds))
                                      : (startSeconds > 1.0 && isfinite(startSeconds));
    if (useStartOption) {
        char startOpt[64];
        snprintf(startOpt, sizeof(startOpt), "start=%.3f", startSeconds);
        const char *args[] = {"loadfile", target, "replace", "-1", startOpt, NULL};
        code = fn_mpv_command(_mpv, args);
    } else {
        const char *args[] = {"loadfile", target, "replace", NULL};
        code = fn_mpv_command(_mpv, args);
    }

    if (code < 0) {
        const char *msg = fn_mpv_error_string(code);
        _lastErrorText = msg ? [NSString stringWithUTF8String:msg] : @"loadfile failed";
        if (error) *error = makeMPVError(code, _lastErrorText);
        return NO;
    }

    int paused = startPaused ? 1 : 0;
    fn_mpv_set_property(_mpv, "pause", MPV_FORMAT_FLAG, &paused);
    [_glView updateBackingMetrics];
    return YES;
}

- (BOOL)rewindIfAtEOF {
    if (!_mpv) return NO;
    int eof = 0;
    if (fn_mpv_get_property(_mpv, "eof-reached", MPV_FORMAT_FLAG, &eof) >= 0 && eof != 0) {
        const char *seekArgs[] = {"seek", "0", "absolute", NULL};
        fn_mpv_command(_mpv, seekArgs);
        int paused = 0;
        fn_mpv_set_property(_mpv, "pause", MPV_FORMAT_FLAG, &paused);
        [_glView requestRender];
        return YES;
    }
    return NO;
}

- (void)play {
    if (!_mpv) return;
    if ([self rewindIfAtEOF]) return;
    int paused = 0;
    fn_mpv_set_property(_mpv, "pause", MPV_FORMAT_FLAG, &paused);
}

- (void)pause {
    if (!_mpv) return;
    int paused = 1;
    fn_mpv_set_property(_mpv, "pause", MPV_FORMAT_FLAG, &paused);
}

- (void)togglePause {
    if (!_mpv) return;
    if ([self rewindIfAtEOF]) return;
    const char *args[] = {"cycle", "pause", NULL};
    fn_mpv_command(_mpv, args);
}

- (void)seekAbsolute:(double)seconds {
    if (!_mpv || !isfinite(seconds)) return;
    double clamped = fmax(0.0, seconds);
    char buf[64];
    snprintf(buf, sizeof(buf), "%.3f", clamped);
    const char *args[] = {"seek", buf, "absolute", NULL};
    fn_mpv_command(_mpv, args);
}

- (void)seekAbsoluteExact:(double)seconds {
    if (!_mpv || !isfinite(seconds)) return;
    double clamped = fmax(0.0, seconds);
    char buf[64];
    snprintf(buf, sizeof(buf), "%.3f", clamped);
    const char *args[] = {"seek", buf, "absolute+exact", NULL};
    fn_mpv_command(_mpv, args);
    [_glView requestRender];
}

- (void)seekRelative:(double)deltaSeconds {
    if (!_mpv || !isfinite(deltaSeconds)) return;
    char buf[64];
    snprintf(buf, sizeof(buf), "%.3f", deltaSeconds);
    const char *args[] = {"seek", buf, "relative", NULL};
    fn_mpv_command(_mpv, args);
}

- (void)setVolume:(double)volume0To100 {
    if (!_mpv || !isfinite(volume0To100)) return;
    double v = fmin(150.0, fmax(0.0, volume0To100));
    fn_mpv_set_property(_mpv, "volume", MPV_FORMAT_DOUBLE, &v);
}

- (void)setMuted:(BOOL)muted {
    if (!_mpv) return;
    int m = muted ? 1 : 0;
    fn_mpv_set_property(_mpv, "mute", MPV_FORMAT_FLAG, &m);
}

- (void)setSpeed:(double)speed {
    if (!_mpv || !isfinite(speed)) return;
    double s = fmin(4.0, fmax(0.25, speed));
    fn_mpv_set_property(_mpv, "speed", MPV_FORMAT_DOUBLE, &s);
}

- (void)cycleSubtitleTrack {
    if (!_mpv) return;
    const char *args[] = {"cycle", "sub", NULL};
    fn_mpv_command(_mpv, args);
}

- (void)cycleAudioTrack {
    if (!_mpv) return;
    const char *args[] = {"cycle", "audio", NULL};
    fn_mpv_command(_mpv, args);
}

- (void)loadExternalSubtitle:(NSString *)path {
    if (!_mpv || path.length == 0) return;
    const char *args[] = {"sub-add", path.UTF8String, "select", NULL};
    fn_mpv_command(_mpv, args);
}

- (void)selectSubtitleTrack:(NSInteger)trackID {
    if (!_mpv) return;
    if (trackID <= 0) {
        const char *noStr = "no";
        fn_mpv_set_property(_mpv, "sid", MPV_FORMAT_STRING, &noStr);
    } else {
        int64_t val = (int64_t)trackID;
        fn_mpv_set_property(_mpv, "sid", MPV_FORMAT_INT64, &val);
    }
}

- (void)selectAudioTrack:(NSInteger)trackID {
    if (!_mpv || trackID <= 0) return;
    int64_t val = (int64_t)trackID;
    fn_mpv_set_property(_mpv, "aid", MPV_FORMAT_INT64, &val);
}

static NSString *readMPVStringProp(mpv_handle *mpv, const char *key) {
    char *raw = NULL;
    if (fn_mpv_get_property(mpv, key, MPV_FORMAT_STRING, &raw) >= 0 && raw != NULL) {
        NSString *res = [NSString stringWithUTF8String:raw] ?: @"";
        if (fn_mpv_free) {
            fn_mpv_free(raw);
        }
        return res;
    }
    return @"";
}

- (NSArray<MPVMediaTrackInfo *> *)mediaTracks {
    if (!_mpv) return @[];
    int64_t count = 0;
    if (fn_mpv_get_property(_mpv, "track-list/count", MPV_FORMAT_INT64, &count) < 0 || count <= 0) {
        return @[];
    }
    NSMutableArray<MPVMediaTrackInfo *> *result = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    char keyBuf[96];
    for (int64_t i = 0; i < count && i < 64; i++) {
        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/type", (long long)i);
        NSString *type = readMPVStringProp(_mpv, keyBuf);
        if (![type isEqualToString:@"sub"] && ![type isEqualToString:@"audio"]) {
            continue;
        }
        int64_t tid = 0;
        int selected = 0, external = 0;
        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/id", (long long)i);
        fn_mpv_get_property(_mpv, keyBuf, MPV_FORMAT_INT64, &tid);
        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/selected", (long long)i);
        fn_mpv_get_property(_mpv, keyBuf, MPV_FORMAT_FLAG, &selected);
        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/external", (long long)i);
        fn_mpv_get_property(_mpv, keyBuf, MPV_FORMAT_FLAG, &external);

        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/title", (long long)i);
        NSString *title = readMPVStringProp(_mpv, keyBuf);
        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/lang", (long long)i);
        NSString *lang = readMPVStringProp(_mpv, keyBuf);
        snprintf(keyBuf, sizeof(keyBuf), "track-list/%lld/codec", (long long)i);
        NSString *codec = readMPVStringProp(_mpv, keyBuf);

        MPVMediaTrackInfo *info = [[MPVMediaTrackInfo alloc] init];
        info.trackID = (NSInteger)tid;
        info.type = type;
        info.title = title;
        info.lang = lang;
        info.codec = codec;
        info.selected = selected != 0;
        info.external = external != 0;
        [result addObject:info];
    }
    return result;
}

- (MPVPlaybackSnapshot *)captureSnapshot {
    MPVPlaybackSnapshot *snap = [[MPVPlaybackSnapshot alloc] init];
    if (!_mpv) return snap;

    for (int i = 0; i < 32; i++) {
        mpv_event *event = fn_mpv_wait_event(_mpv, 0);
        if (!event || event->event_id == MPV_EVENT_NONE) break;
        if (event->event_id == MPV_EVENT_PLAYBACK_RESTART) snap.playbackRestarted = YES;
        if (event->event_id == MPV_EVENT_END_FILE) {
            mpv_event_end_file *end = (mpv_event_end_file *)event->data;
            if (end && end->reason == MPV_END_FILE_REASON_ERROR) {
                const char *msg = fn_mpv_error_string(end->error);
                _lastErrorText = msg ? [NSString stringWithUTF8String:msg] : @"播放中断";
            }
        }
    }

    double pos = 0, dur = 0, vol = 100, spd = 1;
    int paused = 0, eof = 0, muted = 0, buffering = 0;
    int64_t width = 0, height = 0, sid = 0, aid = 0;

    fn_mpv_get_property(_mpv, "time-pos", MPV_FORMAT_DOUBLE, &pos);
    fn_mpv_get_property(_mpv, "duration", MPV_FORMAT_DOUBLE, &dur);
    fn_mpv_get_property(_mpv, "pause", MPV_FORMAT_FLAG, &paused);
    fn_mpv_get_property(_mpv, "eof-reached", MPV_FORMAT_FLAG, &eof);
    fn_mpv_get_property(_mpv, "paused-for-cache", MPV_FORMAT_FLAG, &buffering);
    fn_mpv_get_property(_mpv, "volume", MPV_FORMAT_DOUBLE, &vol);
    fn_mpv_get_property(_mpv, "mute", MPV_FORMAT_FLAG, &muted);
    fn_mpv_get_property(_mpv, "speed", MPV_FORMAT_DOUBLE, &spd);
    fn_mpv_get_property(_mpv, "width", MPV_FORMAT_INT64, &width);
    fn_mpv_get_property(_mpv, "height", MPV_FORMAT_INT64, &height);
    fn_mpv_get_property(_mpv, "sid", MPV_FORMAT_INT64, &sid);
    fn_mpv_get_property(_mpv, "aid", MPV_FORMAT_INT64, &aid);

    snap.position = isfinite(pos) ? fmax(0.0, pos) : 0.0;
    snap.duration = isfinite(dur) ? fmax(0.0, dur) : 0.0;
    snap.paused = paused != 0;
    snap.eofReached = eof != 0;
    snap.buffering = buffering != 0;
    snap.volume = isfinite(vol) ? vol : 100.0;
    snap.muted = muted != 0;
    snap.speed = isfinite(spd) && spd > 0 ? spd : 1.0;
    snap.videoWidth = (NSInteger)width;
    snap.videoHeight = (NSInteger)height;
    snap.subtitleTrackID = (NSInteger)sid;
    snap.audioTrackID = (NSInteger)aid;
    snap.errorMessage = _lastErrorText ?: @"";
    return snap;
}

- (void)shutdown {
    if (_isShutdown) return;
    _isShutdown = YES;
    self.ready = NO;

    if (_renderer && fn_mpv_render_context_set_update_callback) {
        fn_mpv_render_context_set_update_callback(_renderer, NULL, NULL);
    }

    if (_glView) {
        [_glView freeRenderContextAndStop:_renderer];
        _renderer = NULL;
        [_glView removeFromSuperview];
        _glView = nil;
    } else if (_renderer && fn_mpv_render_context_free) {
        fn_mpv_render_context_free(_renderer);
        _renderer = NULL;
    }

    if (_mpv && fn_mpv_terminate_destroy) {
        fn_mpv_terminate_destroy(_mpv);
        _mpv = NULL;
    }
}

@end

#pragma clang diagnostic pop
