package mobile

import (
	"bytes"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func TestShortFeedIncludesProxiedVideoAndServesProxyBytes(t *testing.T) {
	setupVideoServiceTestDB(t)
	service, _ := newProxyTestService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)

	video := createProxyTestVideo(t, "mobile.mkv", 10)
	candidates, _, err := feed.collectCandidates()
	if err != nil {
		t.Fatalf("收集候选失败: %v", err)
	}
	if len(candidates) != 0 {
		t.Fatalf("没有代理的 mkv 不该入选: %#v", candidates)
	}
	if _, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: video.ID}); !errors.Is(err, ErrShortFeedNoEligibleVideos) {
		t.Fatalf("没有代理时应当明确报没有可播内容: %v", err)
	}

	proxyPath := seedReadyProxy(t, service, video, 2048, time.Now())
	feed.invalidateCandidates()
	candidates, _, err = feed.collectCandidates()
	if err != nil {
		t.Fatalf("收集候选失败: %v", err)
	}
	if len(candidates) != 1 || candidates[0].ref.ID != video.ID {
		t.Fatalf("有代理的 mkv 应当入选: %#v", candidates)
	}

	media, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: video.ID})
	if err != nil {
		t.Fatalf("解析手机端字节失败: %v", err)
	}
	if media.Path != proxyPath {
		t.Fatalf("应当下发代理字节: %s", media.Path)
	}
	if media.MIME != "video/mp4" {
		t.Fatalf("代理 MIME 应为 video/mp4: %s", media.MIME)
	}

	dto, err := feed.videoDTO(&video, "", "")
	if err != nil {
		t.Fatalf("构造条目失败: %v", err)
	}
	if dto.MediaURL == "" || dto.MediaMIME != "video/mp4" {
		t.Fatalf("有代理的条目应当给出媒体地址: %#v", dto)
	}
	if dto.ReasonCode != "" {
		t.Fatalf("有代理时不该报不支持内嵌: %#v", dto)
	}
}

func TestShortFeedResolveMediaRefusesSourceWhenProxyInvalid(t *testing.T) {
	setupVideoServiceTestDB(t)
	service, _ := newProxyTestService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)
	video := createProxyTestVideo(t, "mobilestale.mkv", 10)
	proxyPath := seedReadyProxy(t, service, video, 2048, time.Now())

	if err := os.WriteFile(video.Path, []byte("changed"), 0o600); err != nil {
		t.Fatalf("替换源文件失败: %v", err)
	}
	mustSetFileModTime(t, video.Path, time.Now().Add(4*time.Hour))

	if _, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: video.ID}); !errors.Is(err, ErrShortFeedNoEligibleVideos) {
		t.Fatalf("代理失效后应当明确报没有可播内容，而不是发源文件: %v", err)
	}
	if _, err := os.Stat(proxyPath); !os.IsNotExist(err) {
		t.Fatalf("失效代理应被删除: %v", err)
	}
	row, err := loadProxyRow(video.ID)
	if err != nil {
		t.Fatalf("读取代理记录失败: %v", err)
	}
	if row != nil {
		t.Fatalf("失效代理记录应被删除: %#v", row)
	}
	native := createProxyTestVideo(t, "native.mp4", 10)
	media, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: native.ID})
	if err != nil {
		t.Fatalf("白名单命中时应当照旧下发源字节: %v", err)
	}
	if media.Path != native.Path || media.MIME != "video/mp4" {
		t.Fatalf("白名单路径不该变: %#v", media)
	}
}

func TestShortFeedSkipsVideoWhoseProxyWentStale(t *testing.T) {
	setupVideoServiceTestDB(t)
	service, _ := newProxyTestService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)

	video := createProxyTestVideo(t, "stalefeed.mkv", 10)
	proxyPath := seedReadyProxy(t, service, video, 2048, time.Now())

	if _, err := feed.NextItem(nil); err != nil {
		t.Fatalf("有代理时应当抽得出来: %v", err)
	}

	if err := os.WriteFile(video.Path, []byte("replaced"), 0o600); err != nil {
		t.Fatalf("替换源文件失败: %v", err)
	}
	mustSetFileModTime(t, video.Path, time.Now().Add(5*time.Hour))

	item, err := feed.NextItem(nil)
	if err == nil {
		if item.MediaURL != "" {
			t.Fatalf("失效代理不该再给出媒体地址: %#v", item)
		}
		if item.ReasonCode != "inline_not_supported" {
			t.Fatalf("应当明确报不可内联: %#v", item)
		}
	} else if !errors.Is(err, ErrShortFeedNoEligibleVideos) {
		t.Fatalf("失效之后应当没有可播候选: %v", err)
	}
	if _, err := os.Stat(proxyPath); !os.IsNotExist(err) {
		t.Fatalf("抽中时的校验应当把失效代理清掉: %v", err)
	}
	row, err := loadProxyRow(video.ID)
	if err != nil {
		t.Fatalf("读取代理记录失败: %v", err)
	}
	if row != nil {
		t.Fatalf("失效代理记录应当被清掉: %#v", row)
	}
}

func TestShortFeedResolveMediaPlayabilityMatrix(t *testing.T) {
	setupVideoServiceTestDB(t)
	service, _ := newProxyTestService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)

	native := createProxyTestVideo(t, "native.mp4", 10)
	media, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: native.ID})
	if err != nil {
		t.Fatalf("白名单命中应当发源文件: %v", err)
	}
	if media.Path != native.Path || media.MIME != "video/mp4" {
		t.Fatalf("白名单路径不该变: %#v", media)
	}

	never := createProxyTestVideo(t, "never.mkv", 10)
	if _, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: never.ID}); !errors.Is(err, ErrShortFeedNoEligibleVideos) {
		t.Fatalf("非白名单且无代理应当报没有可播内容: %v", err)
	}

	proxied := createProxyTestVideo(t, "proxied.mkv", 10)
	proxyPath := seedReadyProxy(t, service, proxied, 2048, time.Now())
	media, err = feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: proxied.ID})
	if err != nil {
		t.Fatalf("有有效代理应当发代理字节: %v", err)
	}
	if media.Path != proxyPath || media.MIME != "video/mp4" {
		t.Fatalf("应当发代理产物: %#v", media)
	}

	if err := os.Remove(proxyPath); err != nil {
		t.Fatalf("删除代理产物失败: %v", err)
	}
	if _, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: proxied.ID}); !errors.Is(err, ErrShortFeedNoEligibleVideos) {
		t.Fatalf("产物缺失应当报没有可播内容: %v", err)
	}
	row, err := loadProxyRow(proxied.ID)
	if err != nil {
		t.Fatalf("读取代理记录失败: %v", err)
	}
	if row != nil {
		t.Fatalf("孤儿代理记录应当被收掉: %#v", row)
	}

	failed := createProxyTestVideo(t, "failedrow2.mkv", 10)
	info, err := os.Stat(failed.Path)
	if err != nil {
		t.Fatalf("读取源文件失败: %v", err)
	}
	fingerprint := services.PlaybackProxyFingerprintOf(info)
	if err := database.DB.Create(&models.VideoPlaybackProxy{
		VideoID: failed.ID, SourceSize: fingerprint.Size(), SourceModTimeNS: fingerprint.ModTimeNS(),
		Strategy: models.PlaybackProxyStrategyTranscode, Status: models.PlaybackProxyStatusFailed,
		LastUsedAt: time.Now(), LastError: "boom",
	}).Error; err != nil {
		t.Fatalf("写入失败记录失败: %v", err)
	}
	if _, err := feed.ResolveMedia(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: failed.ID}); !errors.Is(err, ErrShortFeedNoEligibleVideos) {
		t.Fatalf("failed 行不算有代理，应当报没有可播内容: %v", err)
	}
}

func TestShortFeedCandidateCheckRejectsStaleProxyAtDrawTime(t *testing.T) {
	setupVideoServiceTestDB(t)
	service, _ := newProxyTestService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)

	video := createProxyTestVideo(t, "drawstale.mkv", 10)
	proxyPath := seedReadyProxy(t, service, video, 2048, time.Now())

	candidate := shortFeedCandidate{
		ref:   ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: video.ID},
		video: &video,
	}
	if !feed.candidateFileExists(candidate) {
		t.Fatalf("代理有效时该条候选应当通得过")
	}

	if err := os.WriteFile(video.Path, []byte("replaced"), 0o600); err != nil {
		t.Fatalf("替换源文件失败: %v", err)
	}
	mustSetFileModTime(t, video.Path, time.Now().Add(6*time.Hour))

	if feed.candidateFileExists(candidate) {
		t.Fatalf("代理失效之后该条候选必须被剔除")
	}
	if _, err := os.Stat(proxyPath); !os.IsNotExist(err) {
		t.Fatalf("这一步校验应当顺手把失效代理删掉: %v", err)
	}
}

func TestPlaybackProxyRealShortFeedRouteServesProxyBytes(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "route-remux.mkv",
		"-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=10",
		"-f", "lavfi", "-i", "sine=duration=2",
		"-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac")
	video := createRegisteredVideo(t, source, 2)

	service := newRealProxyService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)
	server := NewShortFeedHTTPServer(feed, nil, ShortFeedHTTPServerConfig{})
	handler := server.Handler()
	target := fmt.Sprintf("/short-media/video/%d", video.ID)

	before := httptest.NewRecorder()
	request := httptest.NewRequest(http.MethodGet, target, nil)
	request.Host = "127.0.0.1"
	request.RemoteAddr = "127.0.0.1:12345"
	handler.ServeHTTP(before, request)
	if before.Code != http.StatusNotFound {
		t.Fatalf("无代理时媒体路由应当报 404，实际 %d body=%s", before.Code, before.Body.String())
	}

	if result := runProxyOnce(t, service, video.ID); result.Code != services.PlaybackProxyCodeCreated {
		t.Fatalf("代理应当生成成功: %#v", result)
	}
	row := mustLoadProxyRow(t, video.ID)
	proxyBytes, err := os.ReadFile(service.ProxyPathForRowForTest(row))
	if err != nil {
		t.Fatalf("读取代理产物失败: %v", err)
	}

	feed.invalidateCandidates()
	after := httptest.NewRecorder()
	request = httptest.NewRequest(http.MethodGet, target, nil)
	request.Host = "127.0.0.1"
	request.RemoteAddr = "127.0.0.1:12345"
	handler.ServeHTTP(after, request)
	if after.Code != http.StatusOK {
		t.Fatalf("媒体路由应返回 200: %d", after.Code)
	}
	if got := after.Header().Get("Content-Type"); got != "video/mp4" {
		t.Fatalf("命中代理时应报 video/mp4: %s", got)
	}
	if !bytes.Equal(after.Body.Bytes(), proxyBytes) {
		t.Fatalf("下发的字节应当逐字节等于代理产物: got=%d want=%d", after.Body.Len(), len(proxyBytes))
	}

	var count int64
	if err := database.DB.Model(&models.Video{}).Count(&count).Error; err != nil {
		t.Fatalf("统计视频失败: %v", err)
	}
	if count != 1 {
		t.Fatalf("代理不该新增视频记录: videos=%d", count)
	}
}

func TestPlaybackProxyRealShortFeedRouteSupportsRange(t *testing.T) {
	ffmpeg, _ := requireRealFFmpeg(t)
	setupVideoServiceTestDB(t)
	source := synthesizeMedia(t, ffmpeg, "range-remux.mkv",
		"-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=10",
		"-f", "lavfi", "-i", "sine=duration=2",
		"-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac")
	video := createRegisteredVideo(t, source, 2)

	service := newRealProxyService(t)
	videoService := newProxyBackedVideoService(service)
	feed := NewShortFeedService(videoService)
	server := NewShortFeedHTTPServer(feed, nil, ShortFeedHTTPServerConfig{})
	if result := runProxyOnce(t, service, video.ID); result.Code != services.PlaybackProxyCodeCreated {
		t.Fatalf("代理应当生成成功: %#v", result)
	}
	proxyBytes, err := os.ReadFile(service.ProxyPathForRowForTest(mustLoadProxyRow(t, video.ID)))
	if err != nil {
		t.Fatalf("读取代理产物失败: %v", err)
	}
	if len(proxyBytes) < 200 {
		t.Fatalf("产物太小，无法测 Range: %d", len(proxyBytes))
	}

	recorder := httptest.NewRecorder()
	request := httptest.NewRequest(http.MethodGet, fmt.Sprintf("/short-media/video/%d", video.ID), nil)
	request.Host = "127.0.0.1"
	request.RemoteAddr = "127.0.0.1:12345"
	request.Header.Set("Range", "bytes=100-199")
	server.Handler().ServeHTTP(recorder, request)

	assertProxyRangeResponse(t, recorder, proxyBytes)
}

func assertProxyRangeResponse(t *testing.T, recorder *httptest.ResponseRecorder, full []byte) {
	t.Helper()
	if recorder.Code != http.StatusPartialContent {
		t.Fatalf("Range 请求应当返回 206，实际 %d", recorder.Code)
	}
	wantRange := fmt.Sprintf("bytes 100-199/%d", len(full))
	if got := recorder.Header().Get("Content-Range"); got != wantRange {
		t.Fatalf("Content-Range 不符: got=%q want=%q", got, wantRange)
	}
	if got := recorder.Header().Get("Accept-Ranges"); got != "bytes" {
		t.Fatalf("应当声明支持 Range: %q", got)
	}
	if recorder.Body.Len() != 100 {
		t.Fatalf("应当只回 100 字节，实际 %d", recorder.Body.Len())
	}
	if !bytes.Equal(recorder.Body.Bytes(), full[100:200]) {
		t.Fatalf("回的应当正好是 [100,200) 这一段")
	}
}
