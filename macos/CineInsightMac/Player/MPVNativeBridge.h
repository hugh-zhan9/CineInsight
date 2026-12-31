#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface MPVMediaTrackInfo : NSObject
@property (nonatomic, assign) NSInteger trackID;
@property (nonatomic, copy) NSString *type; // "sub" | "audio" | "video"
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *lang;
@property (nonatomic, copy) NSString *codec;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL external;
@end

@interface MPVPlaybackSnapshot : NSObject
@property (nonatomic, assign) double position;
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) BOOL paused;
@property (nonatomic, assign) BOOL eofReached;
@property (nonatomic, assign) BOOL buffering;
/// A load or seek finished since the last capture.
@property (nonatomic, assign) BOOL playbackRestarted;
@property (nonatomic, assign) double volume;
@property (nonatomic, assign) BOOL muted;
@property (nonatomic, assign) double speed;
@property (nonatomic, assign) NSInteger videoWidth;
@property (nonatomic, assign) NSInteger videoHeight;
@property (nonatomic, assign) NSInteger subtitleTrackID;
@property (nonatomic, assign) NSInteger audioTrackID;
@property (nonatomic, copy) NSString *errorMessage;
@end

/// Pure native macOS NSView hosting an OpenGL mpv_render_context loaded dynamically from libmpv.2.dylib.
@interface MPVNativePlayerView : NSView

@property (nonatomic, readonly, getter=isReady) BOOL ready;
@property (nonatomic, copy, readonly, nullable) NSString *loadedLibraryPath;

/// Resolves libmpv.2.dylib in priority order (App Bundle Resources -> env override -> dev repo build).
+ (nullable NSString *)resolveLibraryPath;

/// Initializes mpv handle + OpenGL render context using the given dylib path.
- (BOOL)setupWithLibraryPath:(NSString *)libraryPath error:(NSError * _Nullable * _Nullable)error;

/// Loads a local file path or loopback/HTTP URL, optionally seeking to startSeconds.
- (BOOL)loadMedia:(NSString *)pathOrURL
     startSeconds:(double)startSeconds
            error:(NSError * _Nullable * _Nullable)error;

/// Loads media and optionally keeps playback paused after load.
- (BOOL)loadMedia:(NSString *)pathOrURL
     startSeconds:(double)startSeconds
      startPaused:(BOOL)startPaused
            error:(NSError * _Nullable * _Nullable)error;

- (void)play;
- (void)pause;
- (void)togglePause;
- (void)seekAbsolute:(double)seconds;
- (void)seekAbsoluteExact:(double)seconds;
- (void)seekRelative:(double)deltaSeconds;
- (void)setVolume:(double)volume0To100;
- (void)setMuted:(BOOL)muted;
- (void)setSpeed:(double)speed;
- (void)cycleSubtitleTrack;
- (void)cycleAudioTrack;
- (void)selectSubtitleTrack:(NSInteger)trackID;
- (void)selectAudioTrack:(NSInteger)trackID;
- (void)loadExternalSubtitle:(NSString *)path;
- (NSArray<MPVMediaTrackInfo *> *)mediaTracks;

- (MPVPlaybackSnapshot *)captureSnapshot;

/// Synchronously drains render callbacks, frees mpv_render_context, and terminates mpv_handle.
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
