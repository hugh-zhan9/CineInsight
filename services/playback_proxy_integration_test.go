package services

import (
	"context"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"video-master/database"
	"video-master/models"
)

// 真实 ffmpeg 集成：本机装了 ffmpeg/ffprobe 才跑，否则 skip。
// stub 测试钉的是参数数组，这里钉的是"这套参数真的能产出可播的 mp4"——
// 前者防回归，后者防"参数看着对但 ffmpeg 不接受"。

func requireRealFFmpeg(t *testing.T) (string, string) {
	t.Helper()
	ffmpeg, err := findThumbnailFFmpeg()
	if err != nil {
		t.Skipf("本机没有 ffmpeg，跳过真实转封装集成测试: %v", err)
	}
	ffprobe, err := findFFProbeBinary()
	if err != nil {
		t.Skipf("本机没有 ffprobe，跳过真实转封装集成测试: %v", err)
	}
	return ffmpeg, ffprobe
}

func ffmpegHasEncoder(t *testing.T, ffmpeg, encoder string) bool {
	t.Helper()
	output, err := exec.Command(ffmpeg, "-hide_banner", "-encoders").CombinedOutput()
	if err != nil {
		t.Logf("列出 ffmpeg 编码器失败: %v", err)
		return false
	}
	return strings.Contains(string(output), encoder)
}

// synthesizeMedia 用 lavfi 合成一段素材，返回文件路径。
func synthesizeMedia(t *testing.T, ffmpeg, name string, args ...string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), name)
	full := append([]string{"-hide_banner", "-v", "error", "-y"}, args...)
	full = append(full, path)
	output, err := exec.Command(ffmpeg, full...).CombinedOutput()
	if err != nil {
		t.Skipf("合成 %s 失败（本机 ffmpeg 缺少所需编码器）: %v\n%s", name, err, output)
	}
	return path
}

// createRegisteredVideo 把一个已经存在的文件登记进片库。
func createRegisteredVideo(t *testing.T, path string, duration float64) models.Video {
	t.Helper()
	video := models.Video{
		Name:      filepath.Base(path),
		Path:      path,
		Directory: filepath.Dir(path),
		Duration:  duration,
	}
	if info, err := os.Stat(path); err == nil {
		video.Size = info.Size()
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("登记合成视频失败: %v", err)
	}
	return video
}

// newRealProxyService 用真 ffmpeg / ffprobe 跑完整流程。
func newRealProxyService(t *testing.T) *PlaybackProxyService {
	t.Helper()
	service := NewPlaybackProxyService(t.TempDir(), NewMediaProbeService())
	t.Cleanup(service.StopAndWait)
	return service
}

// H.264 + AAC 的 mkv：走 remux，产物可被 ffprobe 读出且时长与源相差不超过 2%。
func TestPlaybackProxyRealRemuxFromMKV(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "real-remux.mkv",
		"-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=10",
		"-f", "lavfi", "-i", "sine=duration=2",
		"-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac")
	video := createRegisteredVideo(t, source, 2)

	service := newRealProxyService(t)
	result := runProxyOnce(t, service, video.ID)
	if result.Code != PlaybackProxyCodeCreated {
		t.Fatalf("真实 mkv 应当生成成功: %#v", result)
	}
	if result.Strategy != models.PlaybackProxyStrategyRemux {
		t.Fatalf("H.264 + AAC 应走 remux: %s", result.Strategy)
	}
	assertProxyPlayable(t, service, video, 2)
}

// mpeg4 的 avi：走 VideoToolbox 转码。本机没有该编码器时 skip 并说明。
func TestPlaybackProxyRealTranscodeFromAVI(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	if !ffmpegHasEncoder(t, ffmpeg, "h264_videotoolbox") {
		t.Skip("本机 ffmpeg 没有 h264_videotoolbox 编码器（非 macOS 或自建 ffmpeg），跳过真实转码集成测试")
	}
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "real-transcode.avi",
		"-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=10",
		"-c:v", "mpeg4", "-an")
	video := createRegisteredVideo(t, source, 2)

	service := newRealProxyService(t)
	result := runProxyOnce(t, service, video.ID)
	if result.Code != PlaybackProxyCodeCreated {
		t.Fatalf("真实 avi 应当生成成功: %#v", result)
	}
	if result.Strategy != models.PlaybackProxyStrategyTranscode {
		t.Fatalf("mpeg4 应走转码: %s", result.Strategy)
	}
	assertProxyPlayable(t, service, video, 2)
}

// assertProxyPlayable 用真 ffprobe 读产物并核对时长。
func assertProxyPlayable(t *testing.T, service *PlaybackProxyService, video models.Video, wantDuration float64) {
	t.Helper()
	row := mustLoadProxyRow(t, video.ID)
	path := service.proxyPathForRow(row)
	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("产物缺失: %v", err)
	}
	if info.Size() == 0 {
		t.Fatalf("产物为空文件")
	}
	if row.OutputSize != info.Size() {
		t.Fatalf("产物大小应记进表里: row=%d file=%d", row.OutputSize, info.Size())
	}
	duration, err := probePlaybackProxyDuration(context.Background(), path)
	if err != nil {
		t.Fatalf("ffprobe 读不出产物: %v", err)
	}
	if math.Abs(duration-wantDuration)/wantDuration > playbackProxyDurationTolerance {
		t.Fatalf("产物时长 %.3fs 与源 %.3fs 相差超过 2%%", duration, wantDuration)
	}
	if names := proxyTempFiles(t, service); len(names) != 0 {
		t.Fatalf("临时目录应为空: %v", names)
	}
	// 产物只在代理目录里，源目录一个字节都没多。
	entries, err := os.ReadDir(filepath.Dir(video.Path))
	if err != nil {
		t.Fatalf("读取源目录失败: %v", err)
	}
	if len(entries) != 1 || entries[0].Name() != video.Name {
		t.Fatalf("源目录不该被写入: %v", entries)
	}
}

// probeDimensions 用真 ffprobe 读产物的宽高。
func probeDimensions(t *testing.T, path string) (int, int) {
	t.Helper()
	output, stderr, err := runLocalFFProbe(context.Background(), path)
	if err != nil {
		t.Fatalf("ffprobe 读不出产物: %v %s", err, stderr)
	}
	parsed, err := parseMediaProbeOutput(output)
	if err != nil {
		t.Fatalf("解析 ffprobe 输出失败: %v", err)
	}
	for _, stream := range parsed.Streams {
		if stream.StreamType != "video" || stream.Width == nil || stream.Height == nil {
			continue
		}
		return *stream.Width, *stream.Height
	}
	t.Fatalf("产物里没有视频流")
	return 0, 0
}

// 横向源：长边收到 1920，比例保持，高度落在 1080。
func TestPlaybackProxyRealTranscodeClampsLandscapeLongEdge(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	if !ffmpegHasEncoder(t, ffmpeg, "h264_videotoolbox") {
		t.Skip("本机 ffmpeg 没有 h264_videotoolbox 编码器，跳过真实转码尺寸测试")
	}
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "landscape.avi",
		"-f", "lavfi", "-i", "testsrc=duration=1:size=2560x1440:rate=5",
		"-c:v", "mpeg4", "-an")
	video := createRegisteredVideo(t, source, 1)

	service := newRealProxyService(t)
	if result := runProxyOnce(t, service, video.ID); result.Code != PlaybackProxyCodeCreated {
		t.Fatalf("应当转码成功: %#v", result)
	}
	width, height := probeDimensions(t, service.proxyPathForRow(mustLoadProxyRow(t, video.ID)))
	if width != 1920 || height != 1080 {
		t.Fatalf("2560×1440 应当收到 1920×1080，实际 %d×%d", width, height)
	}
}

// 竖向源：约束的是**长边**。只限宽的老写法会产出 1920×3413，那比 1080p 高得多。
func TestPlaybackProxyRealTranscodeClampsPortraitLongEdge(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	if !ffmpegHasEncoder(t, ffmpeg, "h264_videotoolbox") {
		t.Skip("本机 ffmpeg 没有 h264_videotoolbox 编码器，跳过真实转码尺寸测试")
	}
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "portrait.avi",
		"-f", "lavfi", "-i", "testsrc=duration=1:size=1080x2160:rate=5",
		"-c:v", "mpeg4", "-an")
	video := createRegisteredVideo(t, source, 1)

	service := newRealProxyService(t)
	if result := runProxyOnce(t, service, video.ID); result.Code != PlaybackProxyCodeCreated {
		t.Fatalf("应当转码成功: %#v", result)
	}
	width, height := probeDimensions(t, service.proxyPathForRow(mustLoadProxyRow(t, video.ID)))
	if height != 1920 || width != 960 {
		t.Fatalf("1080×2160 应当收到 960×1920，实际 %d×%d", width, height)
	}
	if width > 1920 || height > 1920 {
		t.Fatalf("长边不得超过 1920：%d×%d", width, height)
	}
}

// 小于上限的源永不放大。
func TestPlaybackProxyRealTranscodeNeverUpscales(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	if !ffmpegHasEncoder(t, ffmpeg, "h264_videotoolbox") {
		t.Skip("本机 ffmpeg 没有 h264_videotoolbox 编码器，跳过真实转码尺寸测试")
	}
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "small.avi",
		"-f", "lavfi", "-i", "testsrc=duration=1:size=640x480:rate=5",
		"-c:v", "mpeg4", "-an")
	video := createRegisteredVideo(t, source, 1)

	service := newRealProxyService(t)
	if result := runProxyOnce(t, service, video.ID); result.Code != PlaybackProxyCodeCreated {
		t.Fatalf("应当转码成功: %#v", result)
	}
	width, height := probeDimensions(t, service.proxyPathForRow(mustLoadProxyRow(t, video.ID)))
	if width != 640 || height != 480 {
		t.Fatalf("640×480 不该被放大，实际 %d×%d", width, height)
	}
}
