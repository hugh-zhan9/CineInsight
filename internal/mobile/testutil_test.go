package mobile

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"gorm.io/gorm"

	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
	"video-master/services"
)

func init() {
	services.SetSystemTrashHooksForTest(fakeMobileSystemTrashMove, func(originalPath string) []string {
		return []string{filepath.Join(filepath.Dir(originalPath), ".Trash")}
	})
}

func fakeMobileSystemTrashMove(path string) (string, error) {
	dir := filepath.Join(filepath.Dir(path), ".Trash")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	base := filepath.Base(path)
	ext := filepath.Ext(base)
	name := base[:len(base)-len(ext)]
	target := filepath.Join(dir, base)
	for attempt := 2; ; attempt++ {
		if _, err := os.Lstat(target); os.IsNotExist(err) {
			break
		}
		target = filepath.Join(dir, fmt.Sprintf("%s %d%s", name, attempt, ext))
	}
	if err := os.Rename(path, target); err != nil {
		return "", err
	}
	return target, nil
}

func setupVideoServiceTestDB(t *testing.T) {
	t.Helper()
	db := dbtest.Open(t)
	database.DB = db
	if err := db.Create(&models.Settings{VideoExtensions: ".mp4", PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("初始化设置失败: %v", err)
	}
}

func mustCreateFile(t *testing.T, path string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatalf("创建目录失败: %v", err)
	}
	if err := os.WriteFile(path, []byte("x"), 0644); err != nil {
		t.Fatalf("创建文件失败: %v", err)
	}
}

func notesFixture(t *testing.T) (models.Video, string) {
	t.Helper()
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	if err := database.DB.Create(&models.ScanDirectory{Path: root}).Error; err != nil {
		t.Fatal(err)
	}
	video := createShortFeedVideo(t, root, "记忆.mp4", 120, false)
	session, err := (&services.VideoService{}).GetPreviewSession(video.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(session.SourceVersion) != 64 {
		t.Fatalf("missing source token: %+v", session)
	}
	return video, session.SourceVersion
}

func mustNoteCount(t *testing.T, model any, want int64) {
	t.Helper()
	var count int64
	if err := database.DB.Model(model).Count(&count).Error; err != nil {
		t.Fatal(err)
	}
	if count != want {
		t.Fatalf("%T count=%d want=%d", model, count, want)
	}
}

type proxyFFmpegStub struct {
	calls    [][]string
	payload  []byte
	duration float64
	err      error
	stderr   string
}

func (s *proxyFFmpegStub) run(ctx context.Context, args []string) (string, error) {
	s.calls = append(s.calls, append([]string(nil), args...))
	if err := ctx.Err(); err != nil {
		return "", fmt.Errorf("signal: killed: %w", err)
	}
	if s.err != nil {
		return s.stderr, s.err
	}
	output := args[len(args)-1]
	payload := s.payload
	if payload == nil {
		payload = bytes.Repeat([]byte("p"), 1024)
	}
	if err := os.WriteFile(output, payload, 0o600); err != nil {
		return "", err
	}
	return "", nil
}

func newProxyTestService(t *testing.T) (*services.PlaybackProxyService, *proxyFFmpegStub) {
	t.Helper()
	service := services.NewPlaybackProxyService(t.TempDir(), services.NewMediaProbeService())
	stub := &proxyFFmpegStub{duration: 10}
	service.SetRunnersForTest(stub.run, func(ctx context.Context, path string) (float64, error) {
		return stub.duration, nil
	})
	t.Cleanup(service.StopAndWait)
	return service, stub
}

func newProxyBackedVideoService(service *services.PlaybackProxyService) *services.VideoService {
	videoService := &services.VideoService{}
	videoService.SetPlaybackProxyService(service)
	return videoService
}

func createProxyTestVideo(t *testing.T, name string, duration float64) models.Video {
	t.Helper()
	path := filepath.Join(t.TempDir(), name)
	mustCreateFile(t, path)
	video := models.Video{
		Name:      name,
		Path:      path,
		Directory: filepath.Dir(path),
		Size:      1,
		Duration:  duration,
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建代理测试视频失败: %v", err)
	}
	return video
}

func writeProxySnapshot(t *testing.T, video models.Video, videoCodec, audioCodec string, videoBitRate, totalBitRate int64) {
	t.Helper()
	fingerprint, err := services.MediaProbeStat(video.Path)
	if err != nil {
		t.Fatalf("读取快照指纹失败: %v", err)
	}
	size := fingerprint.Size()
	modTimeNS := fingerprint.ModTimeNS()
	now := time.Now()
	metadata := models.VideoTechnicalMetadata{
		VideoID:                   video.ID,
		FormatName:                "matroska",
		SuccessfulSourceSize:      &size,
		SuccessfulSourceModTimeNS: &modTimeNS,
		ProbedAt:                  &now,
	}
	if totalBitRate > 0 {
		metadata.TotalBitRate = &totalBitRate
	}
	if err := database.DB.Create(&metadata).Error; err != nil {
		t.Fatalf("写入技术快照失败: %v", err)
	}
	videoStream := models.MediaStream{VideoID: video.ID, StreamIndex: 0, StreamType: "video", CodecName: videoCodec}
	if videoBitRate > 0 {
		videoStream.BitRate = &videoBitRate
	}
	if err := database.DB.Create(&videoStream).Error; err != nil {
		t.Fatalf("写入视频流失败: %v", err)
	}
	if audioCodec == "" {
		return
	}
	audioStream := models.MediaStream{VideoID: video.ID, StreamIndex: 1, StreamType: "audio", CodecName: audioCodec}
	if err := database.DB.Create(&audioStream).Error; err != nil {
		t.Fatalf("写入音频流失败: %v", err)
	}
}

func seedReadyProxy(t *testing.T, service *services.PlaybackProxyService, video models.Video, size int64, lastUsed time.Time) string {
	t.Helper()
	info, err := os.Stat(video.Path)
	if err != nil {
		t.Fatalf("读取源文件失败: %v", err)
	}
	fingerprint := services.PlaybackProxyFingerprintOf(info)
	if err := os.MkdirAll(service.Dir(), 0o755); err != nil {
		t.Fatalf("创建代理目录失败: %v", err)
	}
	row := models.VideoPlaybackProxy{
		VideoID:         video.ID,
		SourceSize:      fingerprint.Size(),
		SourceModTimeNS: fingerprint.ModTimeNS(),
		Strategy:        models.PlaybackProxyStrategyRemux,
		Status:          models.PlaybackProxyStatusReady,
		OutputSize:      size,
		LastUsedAt:      lastUsed,
	}
	path := service.ProxyPathForRowForTest(row)
	if err := os.WriteFile(path, bytes.Repeat([]byte("x"), int(size)), 0o600); err != nil {
		t.Fatalf("写入代理产物失败: %v", err)
	}
	if err := database.DB.Create(&row).Error; err != nil {
		t.Fatalf("写入代理记录失败: %v", err)
	}
	return path
}

func loadProxyRow(videoID uint) (*models.VideoPlaybackProxy, error) {
	var row models.VideoPlaybackProxy
	err := database.DB.Where("video_id = ?", videoID).First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &row, nil
}

func mustLoadProxyRow(t *testing.T, videoID uint) models.VideoPlaybackProxy {
	t.Helper()
	row, err := loadProxyRow(videoID)
	if err != nil {
		t.Fatalf("读取代理记录失败: %v", err)
	}
	if row == nil {
		t.Fatalf("代理记录缺失 video_id=%d", videoID)
	}
	return *row
}

func waitForProxyIdle(t *testing.T, service *services.PlaybackProxyService) services.PlaybackProxyStatus {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		status := service.Status()
		if !status.Running {
			return status
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("等待代理任务结束超时: %#v", service.Status())
	return services.PlaybackProxyStatus{}
}

func runProxyOnce(t *testing.T, service *services.PlaybackProxyService, videoID uint) services.PlaybackProxyItemResult {
	t.Helper()
	if _, err := service.CreatePlaybackProxy(context.Background(), videoID); err != nil {
		t.Fatalf("入队代理任务失败: %v", err)
	}
	status := waitForProxyIdle(t, service)
	if len(status.Results) != 1 {
		t.Fatalf("应当只有一项结果: %#v", status.Results)
	}
	return status.Results[0]
}

func mustSetFileModTime(t *testing.T, path string, modTime time.Time) {
	t.Helper()
	if err := os.Chtimes(path, modTime, modTime); err != nil {
		t.Fatalf("修改文件时间失败: %v", err)
	}
}

func newRealProxyService(t *testing.T) *services.PlaybackProxyService {
	t.Helper()
	service := services.NewPlaybackProxyService(t.TempDir(), services.NewMediaProbeService())
	t.Cleanup(service.StopAndWait)
	return service
}

func requireRealFFmpeg(t *testing.T) (string, string) {
	t.Helper()
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("本机未安装 ffmpeg，跳过真实媒体集成测试")
	}
	ffprobe, err := exec.LookPath("ffprobe")
	if err != nil {
		t.Skip("本机未安装 ffprobe，跳过真实媒体集成测试")
	}
	return ffmpeg, ffprobe
}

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
