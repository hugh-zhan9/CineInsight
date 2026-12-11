package services

import (
	"context"
	"errors"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"sync"
	"time"

	"video-master/internal/perfdiag"
)

const (
	thumbnailRoutePrefix            = "/preview/thumbnail/"
	thumbnailTimeout                = 10 * time.Second
	posterConcurrency               = 4
	posterTimingLogsPerSecond       = 10
	seekSpriteRoutePrefix           = "/preview/seek-sprite/"
	seekSpriteFrameWidth            = 160
	seekSpriteFrameHeight           = 90
	seekSpriteMaxColumns            = 10
	seekSpriteMaxFrames             = 100
	seekSpriteTargetInterval        = 10.0
	seekSpriteCacheLimit      int64 = 256 << 20
)

// ThumbnailMedia 描述可由 HTTP 资源处理器返回的缩略图。
type ThumbnailMedia struct {
	Path    string
	ModTime time.Time
}

type thumbnailRunner func(ctx context.Context, binary, sourcePath, destinationPath string, seekSeconds float64) error
type seekSpriteRunner func(ctx context.Context, binary, sourcePath, destinationPath string, descriptor SeekSpriteDescriptor) error

// SeekSpriteDescriptor 描述 seek sprite 的帧索引和资源位置。
type SeekSpriteDescriptor struct {
	LocatorValue    string  `json:"locator_value"`
	FrameWidth      int     `json:"frame_width"`
	FrameHeight     int     `json:"frame_height"`
	Columns         int     `json:"columns"`
	Rows            int     `json:"rows"`
	FrameCount      int     `json:"frame_count"`
	IntervalSeconds float64 `json:"interval_seconds"`
}

// ErrSeekSpriteNotReady 表示 sprite 尚未生成完成，后台任务已经排队。
var ErrSeekSpriteNotReady = errors.New("seek sprite 尚未生成")

var errPosterCold = errors.New("poster cache miss")

// ThumbnailService 管理可重建的本地视频缩略图缓存。
type ThumbnailService struct {
	videoService            *VideoService
	cacheDir                string
	findFFmpeg              func() (string, error)
	runFFmpeg               thumbnailRunner
	runSeekSprite           seekSpriteRunner
	runFrameAt              frameAtRunner
	frameCache              *frameAtCache
	frameSem                chan struct{}
	posterSem               chan struct{}
	posterExplorationSem    chan struct{}
	posterTimingMu          sync.Mutex
	posterTimingWindow      time.Time
	posterTimingCount       int
	maxSeekSpriteCacheBytes int64
	locks                   sync.Map
	spriteLocks             sync.Map
	spriteJobs              sync.Map
	spriteSem               chan struct{}
	cacheMu                 sync.Mutex
	explorationOnce         sync.Once
	explorationCache        *explorationThumbnailCache
	externalRevalidateSem   chan struct{}
	externalRevalidateAt    sync.Map
}

// NewThumbnailService 创建缩略图服务。
func NewThumbnailService(videoService *VideoService, dataDir string) *ThumbnailService {
	return &ThumbnailService{
		videoService:            videoService,
		cacheDir:                filepath.Join(dataDir, "thumbnails"),
		findFFmpeg:              findThumbnailFFmpeg,
		runFFmpeg:               runThumbnailFFmpeg,
		runSeekSprite:           runSeekSpriteFFmpeg,
		runFrameAt:              runFrameAtFFmpeg,
		frameCache:              newFrameAtCache(frameAtCacheEntries),
		frameSem:                make(chan struct{}, frameAtConcurrency),
		posterSem:               make(chan struct{}, posterConcurrency),
		posterExplorationSem:    make(chan struct{}, 1),
		maxSeekSpriteCacheBytes: seekSpriteCacheLimit,
		spriteSem:               make(chan struct{}, 1),
		externalRevalidateSem:   make(chan struct{}, 1),
	}
}

// ThumbnailPath 返回主前端可使用的缩略图资源路径。
func ThumbnailPath(videoID uint) string {
	return fmt.Sprintf("%s%d", thumbnailRoutePrefix, videoID)
}

// SeekSpriteIndex 返回给定时长对应的固定 seek sprite 索引。
func SeekSpriteIndex(videoID uint, durationSeconds float64) *SeekSpriteDescriptor {
	if videoID == 0 || !isFinitePositive(durationSeconds) {
		return nil
	}
	frameCount := int(math.Ceil(durationSeconds / seekSpriteTargetInterval))
	if frameCount < 1 {
		frameCount = 1
	}
	if frameCount > seekSpriteMaxFrames {
		frameCount = seekSpriteMaxFrames
	}
	columns := frameCount
	if columns > seekSpriteMaxColumns {
		columns = seekSpriteMaxColumns
	}
	return &SeekSpriteDescriptor{
		LocatorValue:    fmt.Sprintf("%s%d", seekSpriteRoutePrefix, videoID),
		FrameWidth:      seekSpriteFrameWidth,
		FrameHeight:     seekSpriteFrameHeight,
		Columns:         columns,
		Rows:            (frameCount + columns - 1) / columns,
		FrameCount:      frameCount,
		IntervalSeconds: durationSeconds / float64(frameCount),
	}
}

// ResolveThumbnail 返回有效缓存，必要时按源视频生成。
func (s *ThumbnailService) ResolveThumbnail(ctx context.Context, videoID uint) (*ThumbnailMedia, error) {
	return resolveBoundedPoster(ctx, s, false, func(ctx context.Context, admitted bool) (*ThumbnailMedia, error) {
		release, err := rLockLibraryPathsContext(ctx)
		if err != nil {
			return nil, err
		}
		defer release()
		return s.resolveThumbnailUnderPathRead(ctx, videoID, admitted)
	})
}

// resolveBoundedPoster performs the read-only cache attempt before admission.
// The callback releases all library read locks before retrying cold work, so
// queued posters cannot delay deletion/moves/exports. The retry must repeat
// source and authorization validation under a fresh path read lock.
func resolveBoundedPoster[T any](ctx context.Context, s *ThumbnailService, exploration bool, attempt func(context.Context, bool) (*T, error)) (*T, error) {
	ctx, cancel := context.WithTimeout(ctx, thumbnailTimeout)
	defer cancel()
	var lookup, queue, work time.Duration
	outcome := "lookup"
	cold := false
	start := time.Now()
	defer func() {
		// No log spam for normal warm loads. Use only the opt-in perf sink
		// and deliberately omit all identifiers and errors.
		if perfdiag.Enabled() && (cold || lookup >= 50*time.Millisecond) && s.allowPosterTimingLog() {
			perfdiag.Printf("perf component=poster stage=resolve exploration=%t outcome=%s cache_check_ms=%d queue_ms=%d cold_work_ms=%d",
				exploration, outcome, lookup.Milliseconds(), queue.Milliseconds(), work.Milliseconds())
		}
	}()
	result, err := attempt(ctx, false)
	lookup = time.Since(start)
	if !errors.Is(err, errPosterCold) {
		if err != nil {
			outcome = "unavailable"
		}
		return result, err
	}
	cold = true
	start = time.Now()
	if exploration {
		select {
		case s.posterExplorationSem <- struct{}{}:
			defer func() { <-s.posterExplorationSem }()
		case <-ctx.Done():
			queue, outcome = time.Since(start), "queue_cancelled"
			return nil, ctx.Err()
		}
	}
	select {
	case s.posterSem <- struct{}{}:
		defer func() { <-s.posterSem }()
	case <-ctx.Done():
		queue, outcome = time.Since(start), "queue_cancelled"
		return nil, ctx.Err()
	}
	queue = time.Since(start)
	if err := ctx.Err(); err != nil {
		outcome = "queue_cancelled"
		return nil, err
	}
	start = time.Now()
	result, err = attempt(ctx, true)
	work = time.Since(start)
	outcome = "cold"
	if err != nil {
		outcome = "cold_failed"
	}
	return result, err
}

func (s *ThumbnailService) allowPosterTimingLog() bool {
	s.posterTimingMu.Lock()
	defer s.posterTimingMu.Unlock()
	now := time.Now()
	if s.posterTimingWindow.IsZero() || now.Sub(s.posterTimingWindow) >= time.Second {
		s.posterTimingWindow, s.posterTimingCount = now, 0
	}
	if s.posterTimingCount >= posterTimingLogsPerSecond {
		return false
	}
	s.posterTimingCount++
	return true
}

func (s *ThumbnailService) resolveThumbnailUnderPathRead(ctx context.Context, videoID uint, admitted bool) (*ThumbnailMedia, error) {
	if videoID == 0 {
		return nil, fmt.Errorf("视频 ID 不能为空")
	}
	video, err := s.videoService.GetVideo(videoID)
	if err != nil {
		return nil, err
	}
	cachePath := filepath.Join(s.cacheDir, strconv.FormatUint(uint64(videoID), 10)+".jpg")
	if !admitted && IsExternalOrRemotePath(video.Path) {
		if media, ok := existingThumbnailCache(cachePath); ok {
			s.revalidateExternalThumbnailAsync(videoID, video.Path, cachePath, media.ModTime)
			return media, nil
		}
	}
	sourceInfo, err := os.Stat(video.Path)
	if err != nil {
		return nil, err
	}
	if sourceInfo.IsDir() {
		return nil, fmt.Errorf("缩略图源路径不是文件")
	}
	if media, ok := validThumbnailCache(cachePath, sourceInfo.ModTime()); ok {
		return media, nil
	}
	if !admitted {
		return nil, errPosterCold
	}
	if err := os.MkdirAll(s.cacheDir, 0755); err != nil {
		return nil, fmt.Errorf("创建缩略图缓存目录失败: %w", err)
	}

	lockValue, _ := s.locks.LoadOrStore(videoID, make(chan struct{}, 1))
	lock := lockValue.(chan struct{})
	select {
	case lock <- struct{}{}:
		defer func() { <-lock }()
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}

	if media, ok := validThumbnailCache(cachePath, sourceInfo.ModTime()); ok {
		return media, nil
	}

	ffmpegPath, err := s.findFFmpeg()
	if err != nil {
		return nil, err
	}
	tempFile, err := os.CreateTemp(s.cacheDir, fmt.Sprintf(".%d-*.jpg", videoID))
	if err != nil {
		return nil, fmt.Errorf("创建缩略图临时文件失败: %w", err)
	}
	tempPath := tempFile.Name()
	if err := tempFile.Close(); err != nil {
		_ = os.Remove(tempPath)
		return nil, fmt.Errorf("关闭缩略图临时文件失败: %w", err)
	}
	if err := os.Remove(tempPath); err != nil && !os.IsNotExist(err) {
		return nil, fmt.Errorf("准备缩略图临时路径失败: %w", err)
	}
	defer os.Remove(tempPath)

	seekSeconds := thumbnailSeekSeconds(video.Duration)
	generateStart := time.Now()
	err = s.runFFmpeg(ctx, ffmpegPath, video.Path, tempPath, seekSeconds)
	if perfdiag.Enabled() && s.allowPosterTimingLog() {
		perfdiag.Printf("perf component=poster stage=generate success=%t elapsed_ms=%d", err == nil, time.Since(generateStart).Milliseconds())
	}
	if err != nil {
		return nil, fmt.Errorf("生成缩略图失败: %w", err)
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	generatedInfo, err := os.Stat(tempPath)
	if err != nil {
		return nil, fmt.Errorf("读取生成的缩略图失败: %w", err)
	}
	if generatedInfo.IsDir() || generatedInfo.Size() == 0 {
		return nil, fmt.Errorf("生成的缩略图为空")
	}
	if runtime.GOOS == "windows" {
		if err := os.Remove(cachePath); err != nil && !os.IsNotExist(err) {
			return nil, fmt.Errorf("替换旧缩略图失败: %w", err)
		}
	}
	if err := os.Rename(tempPath, cachePath); err != nil {
		return nil, fmt.Errorf("提交缩略图缓存失败: %w", err)
	}
	if sourceInfo.ModTime().After(time.Now()) {
		_ = os.Chtimes(cachePath, sourceInfo.ModTime(), sourceInfo.ModTime())
	}
	cacheInfo, err := os.Stat(cachePath)
	if err != nil {
		return nil, err
	}
	return &ThumbnailMedia{Path: cachePath, ModTime: cacheInfo.ModTime()}, nil
}

// seekSpriteCacheName 把帧数与采样间隔编进缓存名：DB 时长被元数据重探修正
// 后描述符变化，旧缓存自然失配并重建，避免 hover 网格与描述符错位。
func seekSpriteCacheName(videoID uint, descriptor SeekSpriteDescriptor) string {
	return fmt.Sprintf("%d.seek.f%d-i%d.jpg", videoID, descriptor.FrameCount, int(math.Round(descriptor.IntervalSeconds*1000)))
}

// ResolveSeekSprite 只返回已就绪的 seek sprite 缓存；未就绪时排入后台生成
// 并返回 ErrSeekSpriteNotReady。生成不占用请求生命周期，也不与缩略图共用锁，
// 长视频的全片解码不会阻塞悬停请求或同视频的缩略图路由。
func (s *ThumbnailService) ResolveSeekSprite(ctx context.Context, videoID uint) (*ThumbnailMedia, error) {
	release, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer release()
	return s.resolveSeekSpriteUnderPathRead(ctx, videoID)
}
func (s *ThumbnailService) resolveSeekSpriteUnderPathRead(ctx context.Context, videoID uint) (*ThumbnailMedia, error) {
	if videoID == 0 {
		return nil, fmt.Errorf("视频 ID 不能为空")
	}
	video, err := s.videoService.GetVideo(videoID)
	if err != nil {
		return nil, err
	}
	descriptor := SeekSpriteIndex(videoID, video.Duration)
	if descriptor == nil {
		return nil, fmt.Errorf("视频时长无效，无法生成 seek sprite")
	}
	sourceInfo, err := os.Stat(video.Path)
	if err != nil {
		return nil, err
	}
	if sourceInfo.IsDir() {
		return nil, fmt.Errorf("seek sprite 源路径不是文件")
	}
	cachePath := filepath.Join(s.cacheDir, seekSpriteCacheName(videoID, *descriptor))
	if media, ok := validThumbnailCache(cachePath, sourceInfo.ModTime()); ok {
		return media, nil
	}
	s.ensureSeekSpriteAsync(videoID)
	return nil, ErrSeekSpriteNotReady
}

// ensureSeekSpriteAsync 为单个视频排队一次后台生成；全局同时只跑一个
// sprite 任务，重复请求在任务完成前直接去重。
func (s *ThumbnailService) ensureSeekSpriteAsync(videoID uint) {
	if _, running := s.spriteJobs.LoadOrStore(videoID, struct{}{}); running {
		return
	}
	go func() {
		defer s.spriteJobs.Delete(videoID)
		s.spriteSem <- struct{}{}
		defer func() { <-s.spriteSem }()
		_, _ = s.generateSeekSprite(context.Background(), videoID)
	}()
}

// generateSeekSprite 同步生成并提交 seek sprite 缓存。
func (s *ThumbnailService) generateSeekSprite(ctx context.Context, videoID uint) (*ThumbnailMedia, error) {
	release, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer release()
	return s.generateSeekSpriteUnderPathRead(ctx, videoID)
}
func (s *ThumbnailService) generateSeekSpriteUnderPathRead(ctx context.Context, videoID uint) (*ThumbnailMedia, error) {
	video, err := s.videoService.GetVideo(videoID)
	if err != nil {
		return nil, err
	}
	descriptor := SeekSpriteIndex(videoID, video.Duration)
	if descriptor == nil {
		return nil, fmt.Errorf("视频时长无效，无法生成 seek sprite")
	}
	sourceInfo, err := os.Stat(video.Path)
	if err != nil {
		return nil, err
	}
	if sourceInfo.IsDir() {
		return nil, fmt.Errorf("seek sprite 源路径不是文件")
	}
	if err := os.MkdirAll(s.cacheDir, 0755); err != nil {
		return nil, fmt.Errorf("创建缩略图缓存目录失败: %w", err)
	}

	lockValue, _ := s.spriteLocks.LoadOrStore(videoID, &sync.Mutex{})
	lock := lockValue.(*sync.Mutex)
	lock.Lock()
	defer lock.Unlock()

	cachePath := filepath.Join(s.cacheDir, seekSpriteCacheName(videoID, *descriptor))
	if media, ok := validThumbnailCache(cachePath, sourceInfo.ModTime()); ok {
		return media, nil
	}

	ffmpegPath, err := s.findFFmpeg()
	if err != nil {
		return nil, err
	}
	tempFile, err := os.CreateTemp(s.cacheDir, fmt.Sprintf(".%d-seek-*.jpg", videoID))
	if err != nil {
		return nil, fmt.Errorf("创建 seek sprite 临时文件失败: %w", err)
	}
	tempPath := tempFile.Name()
	if err := tempFile.Close(); err != nil {
		_ = os.Remove(tempPath)
		return nil, fmt.Errorf("关闭 seek sprite 临时文件失败: %w", err)
	}
	if err := os.Remove(tempPath); err != nil && !os.IsNotExist(err) {
		return nil, fmt.Errorf("准备 seek sprite 临时路径失败: %w", err)
	}
	defer os.Remove(tempPath)

	if err := s.runSeekSprite(ctx, ffmpegPath, video.Path, tempPath, *descriptor); err != nil {
		return nil, fmt.Errorf("生成 seek sprite 失败: %w", err)
	}
	generatedInfo, err := os.Stat(tempPath)
	if err != nil {
		return nil, fmt.Errorf("读取生成的 seek sprite 失败: %w", err)
	}
	if generatedInfo.IsDir() || generatedInfo.Size() == 0 {
		return nil, fmt.Errorf("生成的 seek sprite 为空")
	}
	if generatedInfo.Size() > s.maxSeekSpriteCacheBytes {
		return nil, fmt.Errorf("生成的 seek sprite 超过缓存上限")
	}
	s.cacheMu.Lock()
	defer s.cacheMu.Unlock()
	if runtime.GOOS == "windows" {
		if err := os.Remove(cachePath); err != nil && !os.IsNotExist(err) {
			return nil, fmt.Errorf("替换旧 seek sprite 失败: %w", err)
		}
	}
	if err := os.Rename(tempPath, cachePath); err != nil {
		return nil, fmt.Errorf("提交 seek sprite 缓存失败: %w", err)
	}
	if sourceInfo.ModTime().After(time.Now()) {
		_ = os.Chtimes(cachePath, sourceInfo.ModTime(), sourceInfo.ModTime())
	}
	cacheInfo, err := os.Stat(cachePath)
	if err != nil {
		return nil, err
	}
	if variants, globErr := filepath.Glob(filepath.Join(s.cacheDir, fmt.Sprintf("%d.seek*.jpg", videoID))); globErr == nil {
		for _, variant := range variants {
			if variant != cachePath {
				_ = os.Remove(variant)
			}
		}
	}
	s.pruneSeekSpriteCacheLocked(cachePath)
	return &ThumbnailMedia{Path: cachePath, ModTime: cacheInfo.ModTime()}, nil
}

func validThumbnailCache(path string, sourceModTime time.Time) (*ThumbnailMedia, bool) {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() || info.Size() == 0 || info.ModTime().Before(sourceModTime) {
		return nil, false
	}
	return &ThumbnailMedia{Path: path, ModTime: info.ModTime()}, true
}

func existingThumbnailCache(path string) (*ThumbnailMedia, bool) {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() || info.Size() == 0 {
		return nil, false
	}
	return &ThumbnailMedia{Path: path, ModTime: info.ModTime()}, true
}

func (s *ThumbnailService) revalidateExternalThumbnailAsync(videoID uint, sourcePath, cachePath string, cacheModTime time.Time) {
	if s.externalRevalidateSem == nil {
		return
	}
	now := time.Now()
	if prev, ok := s.externalRevalidateAt.Load(videoID); ok {
		if ts, ok := prev.(time.Time); ok && now.Sub(ts) < externalVolumeRevalidateInterval {
			return
		}
	}
	select {
	case s.externalRevalidateSem <- struct{}{}:
	default:
		return
	}
	s.externalRevalidateAt.Store(videoID, now)
	go func() {
		defer func() { <-s.externalRevalidateSem }()
		done := make(chan os.FileInfo, 1)
		go func() {
			if info, err := os.Stat(sourcePath); err == nil && !info.IsDir() {
				done <- info
				return
			}
			done <- nil
		}()
		select {
		case info := <-done:
			if info != nil && info.ModTime().After(cacheModTime) {
				_ = os.Remove(cachePath)
			}
		case <-time.After(externalVolumeRevalidateTimeout):
		}
	}()
}

func thumbnailSeekSeconds(duration float64) float64 {
	seek := duration * 0.1
	if seek < 1 {
		seek = 1
	}
	if seek > 30 {
		seek = 30
	}
	return seek
}

func isFinitePositive(value float64) bool {
	return value > 0 && !math.IsInf(value, 0) && !math.IsNaN(value)
}

func (s *ThumbnailService) pruneSeekSpriteCacheLocked(keepPath string) {
	entries, err := filepath.Glob(filepath.Join(s.cacheDir, "*.seek*.jpg"))
	if err != nil {
		return
	}
	type cacheEntry struct {
		path    string
		size    int64
		modTime time.Time
	}
	files := make([]cacheEntry, 0, len(entries))
	var total int64
	for _, path := range entries {
		info, statErr := os.Stat(path)
		if statErr != nil || info.IsDir() {
			continue
		}
		files = append(files, cacheEntry{path: path, size: info.Size(), modTime: info.ModTime()})
		total += info.Size()
	}
	if total <= s.maxSeekSpriteCacheBytes {
		return
	}
	sort.Slice(files, func(i, j int) bool { return files[i].modTime.Before(files[j].modTime) })
	for _, file := range files {
		if total <= s.maxSeekSpriteCacheBytes {
			return
		}
		if file.path == keepPath {
			continue
		}
		if err := os.Remove(file.path); err == nil || os.IsNotExist(err) {
			total -= file.size
		}
	}
}

func findThumbnailFFmpeg() (string, error) {
	if binary, err := exec.LookPath("ffmpeg"); err == nil {
		return binary, nil
	}
	if runtime.GOOS == "darwin" {
		for _, path := range []string{"/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"} {
			if info, err := os.Stat(path); err == nil && !info.IsDir() {
				return path, nil
			}
		}
	}
	return "", fmt.Errorf("未找到 FFmpeg，无法生成缩略图")
}

func runThumbnailFFmpeg(ctx context.Context, binary, sourcePath, destinationPath string, seekSeconds float64) error {
	cmd := exec.CommandContext(ctx, binary,
		"-v", "error",
		"-ss", strconv.FormatFloat(seekSeconds, 'f', 3, 64),
		"-i", sourcePath,
		"-frames:v", "1",
		"-vf", "scale=480:-2:force_original_aspect_ratio=decrease",
		"-q:v", "4",
		"-y", destinationPath,
	)
	cmd.WaitDelay = 2 * time.Second
	if output, err := cmd.CombinedOutput(); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return fmt.Errorf("ffmpeg: %w: %s", err, truncateLogSnippet(string(output), 400))
	}
	return nil
}

func seekSpriteFFmpegArgs(sourcePath, destinationPath string, descriptor SeekSpriteDescriptor) []string {
	interval := strconv.FormatFloat(descriptor.IntervalSeconds, 'f', 6, 64)
	filter := fmt.Sprintf(
		"fps=1/%s,scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2,tile=%dx%d:nb_frames=%d",
		interval,
		descriptor.FrameWidth,
		descriptor.FrameHeight,
		descriptor.FrameWidth,
		descriptor.FrameHeight,
		descriptor.Columns,
		descriptor.Rows,
		descriptor.FrameCount,
	)
	args := []string{"-v", "error"}
	if descriptor.IntervalSeconds >= 4.0 {
		args = append(args, "-skip_frame", "nokey")
	}
	return append(args,
		"-i", sourcePath,
		"-an",
		"-vf", filter,
		"-frames:v", "1",
		"-q:v", "5",
		"-y", destinationPath,
	)
}

func runSeekSpriteFFmpeg(ctx context.Context, binary, sourcePath, destinationPath string, descriptor SeekSpriteDescriptor) error {
	cmd := exec.CommandContext(ctx, binary, seekSpriteFFmpegArgs(sourcePath, destinationPath, descriptor)...)
	if output, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("ffmpeg: %w: %s", err, truncateLogSnippet(string(output), 400))
	}
	return nil
}

// invalidateReplacementThumbnails runs under the caller's path write lock.
func invalidateReplacementThumbnails(dataDir string, id uint) error {
	dir := filepath.Join(dataDir, "thumbnails")
	names := []string{filepath.Join(dir, fmt.Sprintf("%d.jpg", id))}
	extra, err := filepath.Glob(filepath.Join(dir, fmt.Sprintf("%d.seek*.jpg", id)))
	if err != nil {
		return err
	}
	names = append(names, extra...)
	for _, p := range names {
		if err = os.Remove(p); err != nil && !os.IsNotExist(err) {
			return err
		}
	}
	return nil
}
