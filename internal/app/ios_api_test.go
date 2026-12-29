package app

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/internal/lan"
	"video-master/models"
	"video-master/services"
)

type iosTestHarness struct {
	t        *testing.T
	app      *App
	server   *iosHTTPServer
	handler  http.Handler
	identity *lan.IOSIdentity
	scanDir  string
	video    models.Video
	videoRaw []byte
}

func newIOSTestHarness(t *testing.T) *iosTestHarness {
	t.Helper()
	setupAppTestDB(t)

	homeDir := t.TempDir()
	t.Setenv("HOME", homeDir)
	dataDir := filepath.Join(homeDir, ".CineInsight")

	app := NewApp()
	app.rebuildMovieChartService()
	t.Cleanup(func() {
		app.stopIOSServerLocked()
		if app.playbackQueue != nil {
			_ = app.quiescePlaybackForShutdown()
		}
		if app.bt != nil {
			_ = app.stopBT(context.Background())
		}
	})

	var settingsCount int64
	if err := database.DB.Model(&models.Settings{}).Count(&settingsCount).Error; err != nil {
		t.Fatalf("count settings: %v", err)
	}
	if settingsCount == 0 {
		if err := database.DB.Create(&models.Settings{
			ShortFeedEnabled: true,
			PlayWeight:       2.0,
		}).Error; err != nil {
			t.Fatalf("create settings: %v", err)
		}
	} else {
		if err := database.DB.Model(&models.Settings{}).Where("1 = 1").Updates(map[string]any{
			"short_feed_enabled":  true,
			"short_feed_pin_hash": "",
			"play_weight":         2.0,
		}).Error; err != nil {
			t.Fatalf("update settings: %v", err)
		}
	}

	identity, err := lan.EnsureIOSIdentity(dataDir)
	if err != nil {
		t.Fatalf("EnsureIOSIdentity: %v", err)
	}

	scanDir := t.TempDir()
	if err := database.DB.Create(&models.ScanDirectory{Path: scanDir, Alias: "Movies"}).Error; err != nil {
		t.Fatalf("create scan dir: %v", err)
	}

	videoPayload := []byte("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
	videoPath := filepath.Join(scanDir, "sample_movie.mp4")
	if err := os.WriteFile(videoPath, videoPayload, 0644); err != nil {
		t.Fatalf("write sample video: %v", err)
	}
	srtPath := filepath.Join(scanDir, "sample_movie.srt")
	srtContent := "1\n00:00:01,000 --> 00:00:03,000\nHello CineInsight\n\n"
	if err := os.WriteFile(srtPath, []byte(srtContent), 0644); err != nil {
		t.Fatalf("write sample srt: %v", err)
	}

	video := models.Video{
		Name:         "sample_movie.mp4",
		DisplayTitle: "Sample Movie",
		Path:         videoPath,
		Directory:    scanDir,
		Size:         int64(len(videoPayload)),
		Duration:     120,
		Width:        1920,
		Height:       1080,
		Resolution:   "1920x1080",
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("create video: %v", err)
	}

	srv := newIOSHTTPServer(app, identity, 0)
	return &iosTestHarness{
		t:        t,
		app:      app,
		server:   srv,
		handler:  srv.Handler(),
		identity: identity,
		scanDir:  scanDir,
		video:    video,
		videoRaw: videoPayload,
	}
}

func (h *iosTestHarness) do(method, path string, body any, headers map[string]string) *httptest.ResponseRecorder {
	h.t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			h.t.Fatalf("marshal body: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	req.RemoteAddr = "127.0.0.1:54321"
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if _, hasPair := headers["X-CineInsight-iOS"]; !hasPair {
		req.Header.Set("X-CineInsight-iOS", h.identity.Key)
	}
	for k, v := range headers {
		if v == "" {
			req.Header.Del(k)
		} else {
			req.Header.Set(k, v)
		}
	}
	rec := httptest.NewRecorder()
	h.handler.ServeHTTP(rec, req)
	return rec
}

func decodeTestJSON(t *testing.T, rec *httptest.ResponseRecorder, dst any) {
	t.Helper()
	if err := json.Unmarshal(rec.Body.Bytes(), dst); err != nil {
		t.Fatalf("unmarshal response (status=%d body=%s): %v", rec.Code, rec.Body.String(), err)
	}
}

func TestIOSIdentityLifecycleAndTLSFingerprint(t *testing.T) {
	dir := t.TempDir()
	id1, err := lan.EnsureIOSIdentity(dir)
	if err != nil {
		t.Fatalf("EnsureIOSIdentity failed: %v", err)
	}
	if len(id1.Key) != 64 || len(id1.FingerprintSHA256) != 64 {
		t.Fatalf("unexpected token/fingerprint lengths: key=%d fp=%d", len(id1.Key), len(id1.FingerprintSHA256))
	}
	for _, p := range []string{id1.TokenPath, id1.CertPath, id1.KeyPath} {
		info, err := os.Stat(p)
		if err != nil {
			t.Fatalf("stat %s: %v", p, err)
		}
		if perm := info.Mode().Perm(); perm != 0600 {
			t.Fatalf("%s mode=%o, want 0600", p, perm)
		}
	}

	// Second call must load existing identity unchanged.
	id2, err := lan.EnsureIOSIdentity(dir)
	if err != nil {
		t.Fatalf("second EnsureIOSIdentity failed: %v", err)
	}
	if id2.Key != id1.Key || id2.FingerprintSHA256 != id1.FingerprintSHA256 {
		t.Fatalf("EnsureIOSIdentity regenerated existing credentials")
	}

	uri := lan.BuildIOSPairingURI("192.168.1.10", lan.IOSViewerPort, id1.Key, id1.FingerprintSHA256, "My Mac")
	if !strings.HasPrefix(uri, "cineinsight-ios://pair?") || !strings.Contains(uri, "port=18445") || !strings.Contains(uri, "fp="+id1.FingerprintSHA256) {
		t.Fatalf("unexpected pairing URI: %s", uri)
	}

	// Reset must rotate both key and cert fingerprint.
	id3, err := lan.ResetIOSIdentity(dir)
	if err != nil {
		t.Fatalf("ResetIOSIdentity failed: %v", err)
	}
	if id3.Key == id1.Key || id3.FingerprintSHA256 == id1.FingerprintSHA256 {
		t.Fatalf("ResetIOSIdentity did not rotate credentials")
	}

	// Verify real TLS server serves leaf cert matching FingerprintSHA256.
	t.Setenv("HOME", t.TempDir())
	setupAppTestDB(t)
	if err := database.DB.Create(&models.Settings{ShortFeedEnabled: true, PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("create settings: %v", err)
	}
	app := NewApp()
	srv := newIOSHTTPServer(app, id3, 0)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	if err := srv.Start(ctx); err != nil {
		t.Fatalf("start ios server: %v", err)
	}
	defer func() {
		stopCtx, stopCancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer stopCancel()
		if err := srv.Stop(stopCtx); err != nil {
			t.Errorf("stop ios server: %v", err)
		}
		srv.mu.RLock()
		defer srv.mu.RUnlock()
		if srv.running || srv.bonjour != nil {
			t.Error("iOS server or Bonjour advertiser still active after Stop")
		}
	}()

	client := &http.Client{
		Transport: &http.Transport{
			TLSClientConfig: &tls.Config{InsecureSkipVerify: true},
		},
	}
	req, _ := http.NewRequest(http.MethodGet, fmt.Sprintf("https://127.0.0.1:%d/api/ios/v1/ping", srv.Port()), nil)
	req.Header.Set("X-CineInsight-iOS", id3.Key)
	resp, err := client.Do(req)
	if err != nil {
		t.Fatalf("HTTPS ping failed: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("HTTPS ping status=%d, want 200", resp.StatusCode)
	}
	var ping map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&ping); err != nil {
		t.Fatal(err)
	}
	if host, ok := ping["local_host"].(string); !ok || host != lan.LocalHostname() {
		t.Errorf("unexpected ping local_host: %#v", ping["local_host"])
	}
	if resp.TLS == nil || len(resp.TLS.PeerCertificates) == 0 {
		t.Fatalf("expected peer certificate")
	}
	sum := sha256.Sum256(resp.TLS.PeerCertificates[0].Raw)
	if got := hex.EncodeToString(sum[:]); got != id3.FingerprintSHA256 {
		t.Fatalf("TLS cert fingerprint=%s, want %s", got, id3.FingerprintSHA256)
	}
}

func TestIOSAuthPairingAndPINFlow(t *testing.T) {
	h := newIOSTestHarness(t)

	// 1. Public RemoteAddr -> 403 lan_only
	req := httptest.NewRequest(http.MethodGet, "/api/ios/v1/ping", nil)
	req.RemoteAddr = "8.8.8.8:12345"
	req.Header.Set("X-CineInsight-iOS", h.identity.Key)
	rec := httptest.NewRecorder()
	h.handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("public IP status=%d, want 403", rec.Code)
	}
	var errBody map[string]string
	decodeTestJSON(t, rec, &errBody)
	if errBody["code"] != "lan_only" {
		t.Fatalf("public IP code=%q, want lan_only", errBody["code"])
	}

	// 2. Missing/invalid pairing token -> 403 pair_required
	rec = h.do(http.MethodGet, "/api/ios/v1/ping", nil, map[string]string{"X-CineInsight-iOS": ""})
	if rec.Code != http.StatusForbidden {
		t.Fatalf("missing pair token status=%d, want 403", rec.Code)
	}
	decodeTestJSON(t, rec, &errBody)
	if errBody["code"] != "pair_required" {
		t.Fatalf("missing pair token code=%q, want pair_required", errBody["code"])
	}

	// 3. Valid pairing token, no PIN -> /ping succeeds
	rec = h.do(http.MethodGet, "/api/ios/v1/ping", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("ping status=%d body=%s", rec.Code, rec.Body.String())
	}
	var ping map[string]any
	decodeTestJSON(t, rec, &ping)
	if ping["version"] != "1.0" || ping["pin_required"] != false || ping["pin_authenticated"] != true {
		t.Fatalf("unexpected ping response: %+v", ping)
	}

	req = httptest.NewRequest(http.MethodGet, "/api/ios/v1/ping", nil)
	req.RemoteAddr = "100.101.102.103:5555"
	req.Header.Set("X-CineInsight-iOS", h.identity.Key)
	rec = httptest.NewRecorder()
	h.handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("Tailnet ping status=%d body=%s", rec.Code, rec.Body.String())
	}
	var tailnetPing struct {
		TailnetHosts []string `json:"tailnet_hosts"`
	}
	decodeTestJSON(t, rec, &tailnetPing)
	if tailnetPing.TailnetHosts == nil {
		t.Fatalf("tailnet_hosts must be a JSON array: %s", rec.Body.String())
	}

	// 4. Configure PIN -> protected routes return 401 pin_required; /ping & /auth/status remain accessible
	if err := h.app.shortFeedService.SetShortFeedPIN("123456"); err != nil {
		t.Fatalf("SetShortFeedPIN: %v", err)
	}

	rec = h.do(http.MethodGet, "/api/ios/v1/home", nil, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated /home status=%d, want 401", rec.Code)
	}
	decodeTestJSON(t, rec, &errBody)
	if errBody["code"] != "pin_required" {
		t.Fatalf("code=%q, want pin_required", errBody["code"])
	}

	rec = h.do(http.MethodGet, "/api/ios/v1/auth/status", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("auth/status status=%d", rec.Code)
	}
	var authStatus map[string]any
	decodeTestJSON(t, rec, &authStatus)
	if authStatus["pin_required"] != true || authStatus["authenticated"] != false {
		t.Fatalf("unexpected auth status: %+v", authStatus)
	}

	// Wrong PIN -> 401 pin_invalid
	rec = h.do(http.MethodPost, "/api/ios/v1/auth", map[string]string{"pin": "000000"}, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("wrong PIN status=%d, want 401", rec.Code)
	}

	// Correct PIN -> 200 with session_token and cookie
	rec = h.do(http.MethodPost, "/api/ios/v1/auth", map[string]string{"pin": "123456"}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("valid PIN status=%d body=%s", rec.Code, rec.Body.String())
	}
	var authResp struct {
		Authenticated bool   `json:"authenticated"`
		SessionToken  string `json:"session_token"`
	}
	decodeTestJSON(t, rec, &authResp)
	if !authResp.Authenticated || authResp.SessionToken == "" {
		t.Fatalf("expected session_token, got %+v", authResp)
	}
	if len(rec.Result().Cookies()) == 0 {
		t.Fatalf("expected session cookie to be set")
	}

	// Protected route succeeds with X-CineInsight-Session header
	rec = h.do(http.MethodGet, "/api/ios/v1/home", nil, map[string]string{
		"X-CineInsight-Session": authResp.SessionToken,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("authenticated /home status=%d body=%s", rec.Code, rec.Body.String())
	}
}

func TestIOSLibraryMediaAndMutations(t *testing.T) {
	h := newIOSTestHarness(t)

	// Verify additive media state subscriber works alongside SetMediaStateListener.
	listenerEvents := 0
	services.SetMediaStateListener(func(ev services.MediaStateChange) {
		listenerEvents++
	})
	defer services.SetMediaStateListener(nil)
	_, subCh, unsub := services.AddMediaStateSubscriber()
	if subCh == nil {
		t.Fatalf("AddMediaStateSubscriber returned nil channel")
	}
	defer unsub()

	// 1. /home
	rec := h.do(http.MethodGet, "/api/ios/v1/home", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/home status=%d body=%s", rec.Code, rec.Body.String())
	}
	var home map[string]any
	decodeTestJSON(t, rec, &home)
	if _, ok := home["recently_added"]; !ok {
		t.Fatalf("/home missing recently_added: %+v", home)
	}

	// 2. POST /videos/query
	rec = h.do(http.MethodPost, "/api/ios/v1/videos/query", map[string]any{
		"keyword":           "Sample",
		"sort_mode":         "added_desc",
		"collapse_versions": true,
		"limit":             24,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/videos/query status=%d body=%s", rec.Code, rec.Body.String())
	}
	var qResp struct {
		Videos  []iosVideoCard `json:"videos"`
		Total   int64          `json:"total"`
		HasMore bool           `json:"has_more"`
	}
	decodeTestJSON(t, rec, &qResp)
	if len(qResp.Videos) != 1 || qResp.Total != 1 || qResp.Videos[0].ID != h.video.ID {
		t.Fatalf("unexpected /videos/query result: %+v", qResp)
	}

	// 2b. POST /videos/random (must pick without launching desktop player)
	rec = h.do(http.MethodPost, "/api/ios/v1/videos/random", map[string]any{
		"mode": "balanced",
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/videos/random status=%d body=%s", rec.Code, rec.Body.String())
	}
	var randResp struct {
		Video  iosVideoCard `json:"video"`
		Reason string       `json:"reason"`
	}
	decodeTestJSON(t, rec, &randResp)
	if randResp.Video.ID != h.video.ID {
		t.Fatalf("unexpected /videos/random result: %+v", randResp)
	}

	// 3. GET /videos/{id}
	rec = h.do(http.MethodGet, fmt.Sprintf("/api/ios/v1/videos/%d", h.video.ID), nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /videos/{id} status=%d body=%s", rec.Code, rec.Body.String())
	}
	var detailResp struct {
		Video         iosVideoCard `json:"video"`
		SourceVersion string       `json:"source_version"`
		Directory     string       `json:"directory"`
	}
	decodeTestJSON(t, rec, &detailResp)
	if detailResp.Video.ID != h.video.ID || detailResp.SourceVersion == "" || detailResp.Directory != h.scanDir {
		t.Fatalf("unexpected video detail: %+v", detailResp)
	}

	// 4. PATCH /videos/{id}
	rating := 8.5
	rec = h.do(http.MethodPatch, fmt.Sprintf("/api/ios/v1/videos/%d", h.video.ID), map[string]any{
		"display_title":   "Renamed Sample",
		"personal_rating": rating,
		"favorite":        true,
		"liked":           true,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("PATCH /videos/{id} status=%d body=%s", rec.Code, rec.Body.String())
	}
	var patchResp struct {
		Video iosVideoCard `json:"video"`
	}
	decodeTestJSON(t, rec, &patchResp)
	if patchResp.Video.Title != "Renamed Sample" || !patchResp.Video.Favorite || !patchResp.Video.Liked || patchResp.Video.Rating == nil || *patchResp.Video.Rating != 8.5 {
		t.Fatalf("unexpected PATCH result: %+v", patchResp.Video)
	}

	// Ensure SSE subscriber and desktop listener both received events.
	select {
	case ev := <-subCh:
		if ev.Source != services.MediaStateSourceIOS {
			t.Fatalf("expected source=ios, got %q", ev.Source)
		}
	case <-time.After(time.Second):
		t.Fatalf("expected media state event from PATCH")
	}
	if listenerEvents == 0 {
		t.Fatalf("expected desktop SetMediaStateListener to still receive events")
	}

	// 5. POST /videos/{id}/progress
	rec = h.do(http.MethodPost, fmt.Sprintf("/api/ios/v1/videos/%d/progress", h.video.ID), map[string]any{
		"position":  42.5,
		"duration":  120.0,
		"completed": false,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /progress status=%d body=%s", rec.Code, rec.Body.String())
	}
	decodeTestJSON(t, rec, &patchResp)
	if patchResp.Video.WatchPosition < 42 || !patchResp.Video.Resumable {
		t.Fatalf("unexpected progress video state: %+v", patchResp.Video)
	}

	// 6. GET /videos/{id}/subtitle (json & srt)
	rec = h.do(http.MethodGet, fmt.Sprintf("/api/ios/v1/videos/%d/subtitle?format=json", h.video.ID), nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET subtitle json status=%d body=%s", rec.Code, rec.Body.String())
	}
	var subResp struct {
		Status string                         `json:"status"`
		Cues   []services.PlaybackSubtitleCue `json:"cues"`
	}
	decodeTestJSON(t, rec, &subResp)
	if subResp.Status != "ready" || len(subResp.Cues) != 1 || subResp.Cues[0].Text != "Hello CineInsight" {
		t.Fatalf("unexpected subtitle json: %+v", subResp)
	}

	rec = h.do(http.MethodGet, fmt.Sprintf("/api/ios/v1/videos/%d/subtitle?format=srt", h.video.ID), nil, nil)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "Hello CineInsight") {
		t.Fatalf("GET subtitle srt status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 7. GET /media/video/{id} with Range header -> 206 Partial Content + ETag
	rec = h.do(http.MethodGet, fmt.Sprintf("/api/ios/v1/media/video/%d", h.video.ID), nil, map[string]string{
		"Range": "bytes=0-9",
	})
	if rec.Code != http.StatusPartialContent {
		t.Fatalf("Range GET status=%d, want 206 body=%s", rec.Code, rec.Body.String())
	}
	if rec.Body.String() != "0123456789" {
		t.Fatalf("Range body=%q, want 0123456789", rec.Body.String())
	}
	if gotETag := rec.Header().Get("ETag"); !strings.Contains(gotETag, detailResp.SourceVersion) {
		t.Fatalf("ETag=%q, want to contain %q", gotETag, detailResp.SourceVersion)
	}
}

func TestIOSImageRotate(t *testing.T) {
	h := newIOSTestHarness(t)
	if err := database.DB.Create(&models.ImageDirectory{Path: h.scanDir}).Error; err != nil {
		t.Fatal(err)
	}
	var raw bytes.Buffer
	if err := png.Encode(&raw, image.NewNRGBA(image.Rect(0, 0, 4, 2))); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(h.scanDir, "photo.png")
	if err := os.WriteFile(path, raw.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	img := models.Image{Name: "photo.png", Path: path, Directory: h.scanDir, Format: "png", Width: 4, Height: 2, Size: int64(raw.Len())}
	if err := database.DB.Create(&img).Error; err != nil {
		t.Fatal(err)
	}
	cacheDir := filepath.Join(os.Getenv("HOME"), ".CineInsight", "image-thumbnails")
	if err := os.MkdirAll(cacheDir, 0700); err != nil {
		t.Fatal(err)
	}
	cachePath := filepath.Join(cacheDir, fmt.Sprintf("%d.jpg", img.ID))
	if err := os.WriteFile(cachePath, []byte("old"), 0600); err != nil {
		t.Fatal(err)
	}
	_, events, unsubscribe := services.AddMediaStateSubscriber()
	defer unsubscribe()
	endpoint := fmt.Sprintf("/api/ios/v1/images/%d/rotate", img.ID)
	invalid := h.do(http.MethodPost, endpoint, map[string]int{"degrees": 45}, nil)
	if invalid.Code != http.StatusBadRequest || !strings.Contains(invalid.Body.String(), `"code":"rotate_invalid"`) {
		t.Fatalf("invalid rotation status=%d body=%s", invalid.Code, invalid.Body)
	}
	rec := h.do(http.MethodPost, endpoint, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("rotation status=%d body=%s", rec.Code, rec.Body)
	}
	var response struct {
		Image iosImageCard `json:"image"`
		services.ImageRotateResult
	}
	decodeTestJSON(t, rec, &response)
	if response.Width != 2 || response.Height != 4 || response.Version == "" || !response.Lossless || response.Size <= 0 ||
		response.Image.ID != img.ID || response.Image.Width != 2 || response.Image.Height != 4 || response.Image.Size != response.Size {
		t.Fatalf("unexpected rotation response: %+v", response)
	}
	if _, err := os.Stat(cachePath); !os.IsNotExist(err) {
		t.Fatalf("thumbnail at test data root was not invalidated: %v", err)
	}
	select {
	case ev := <-events:
		if ev.Kind != "image" || ev.Action != "rotate" || ev.Source != "ios" || len(ev.IDs) != 1 || ev.IDs[0] != img.ID {
			t.Fatalf("unexpected media event: %+v", ev)
		}
	default:
		t.Fatal("missing rotation media event")
	}
}

func TestIOSConsoleAndTrashRestore(t *testing.T) {
	h := newIOSTestHarness(t)

	// /tasks
	rec := h.do(http.MethodGet, "/api/ios/v1/tasks", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/tasks status=%d body=%s", rec.Code, rec.Body.String())
	}
	var tasksResp map[string]any
	decodeTestJSON(t, rec, &tasksResp)
	if _, ok := tasksResp["snapshot"]; !ok {
		t.Fatalf("/tasks missing snapshot")
	}

	// /queue
	rec = h.do(http.MethodGet, "/api/ios/v1/queue", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/queue status=%d body=%s", rec.Code, rec.Body.String())
	}

	// /bt/status
	rec = h.do(http.MethodGet, "/api/ios/v1/bt/status", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/bt/status status=%d body=%s", rec.Code, rec.Body.String())
	}

	// /downloads
	rec = h.do(http.MethodGet, "/api/ios/v1/downloads", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/downloads status=%d body=%s", rec.Code, rec.Body.String())
	}
	var dlResp map[string]any
	decodeTestJSON(t, rec, &dlResp)
	if _, ok := dlResp["bt_tasks"]; !ok {
		t.Fatalf("/downloads missing bt_tasks")
	}
	if _, ok := dlResp["browser_tasks"]; !ok {
		t.Fatalf("/downloads missing browser_tasks")
	}

	// /videos/{id}/trash (delete_file=false -> record_only trash entry, never permanently deletes)
	rec = h.do(http.MethodPost, fmt.Sprintf("/api/ios/v1/videos/%d/trash", h.video.ID), map[string]any{
		"delete_file": false,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("/videos/{id}/trash status=%d body=%s", rec.Code, rec.Body.String())
	}

	// /trash lists the trashed video
	rec = h.do(http.MethodGet, "/api/ios/v1/trash?kind=video&limit=50", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /trash status=%d body=%s", rec.Code, rec.Body.String())
	}
	var trashPage services.TrashPage
	decodeTestJSON(t, rec, &trashPage)
	if len(trashPage.Items) != 1 || trashPage.Items[0].EntityID != h.video.ID {
		t.Fatalf("unexpected trash page: %+v", trashPage)
	}

	// /trash/restore restores the entry
	rec = h.do(http.MethodPost, "/api/ios/v1/trash/restore", map[string]any{
		"kind": "video",
		"ids":  []uint{trashPage.Items[0].ID},
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /trash/restore status=%d body=%s", rec.Code, rec.Body.String())
	}
	var restoreRes services.BatchResult
	decodeTestJSON(t, rec, &restoreRes)
	if restoreRes.Succeeded != 1 {
		t.Fatalf("expected 1 restored item, got %+v", restoreRes)
	}
}

func TestIOSPairingInfoDisabledDoesNotStartServer(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	setupAppTestDB(t)
	if err := database.DB.Create(&models.Settings{ShortFeedEnabled: false, PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("create settings: %v", err)
	}
	app := NewApp()
	t.Cleanup(func() { app.stopIOSServerLocked() })

	info, err := app.GetIOSPairingInfo()
	if err != nil {
		t.Fatalf("GetIOSPairingInfo: %v", err)
	}
	if info.Enabled || info.Running || info.PairingURI != "" {
		t.Fatalf("expected disabled/not running pairing info, got %+v", info)
	}
	if app.iosServer != nil {
		t.Fatalf("expected iosServer to remain nil when disabled")
	}
}

func TestIOSExploreSkipsWatchedAndAdvancesBatches(t *testing.T) {
	h := newIOSTestHarness(t)

	// Seed 28 unwatched videos + 2 watched/in-progress videos so there are > 1 batch (24 per batch).
	watchedPath := filepath.Join(h.scanDir, "watched.mp4")
	resumablePath := filepath.Join(h.scanDir, "resumable.mp4")
	_ = os.WriteFile(watchedPath, []byte("mp4-watched"), 0644)
	_ = os.WriteFile(resumablePath, []byte("mp4-resumable"), 0644)
	watchedVid := models.Video{
		Name:      "watched.mp4",
		Path:      watchedPath,
		Directory: h.scanDir,
		Duration:  60,
		IsWatched: true,
	}
	resumableVid := models.Video{
		Name:                 "resumable.mp4",
		Path:                 resumablePath,
		Directory:            h.scanDir,
		Duration:             60,
		WatchPositionSeconds: 15,
	}
	if err := database.DB.Create(&watchedVid).Error; err != nil {
		t.Fatalf("create watched video: %v", err)
	}
	if err := database.DB.Create(&resumableVid).Error; err != nil {
		t.Fatalf("create resumable video: %v", err)
	}
	for i := 0; i < 28; i++ {
		p := filepath.Join(h.scanDir, fmt.Sprintf("unwatched_%02d.mp4", i))
		_ = os.WriteFile(p, []byte("mp4-data"), 0644)
		v := models.Video{
			Name:      fmt.Sprintf("unwatched_%02d.mp4", i),
			Path:      p,
			Directory: h.scanDir,
			Duration:  60,
		}
		if err := database.DB.Create(&v).Error; err != nil {
			t.Fatalf("create unwatched video %d: %v", i, err)
		}
	}

	type exploreResp struct {
		Status    string           `json:"status"`
		SessionID string           `json:"session_id"`
		Remaining int64            `json:"remaining"`
		Items     []iosExploreCard `json:"items"`
	}

	// 1. Open video explore: must exclude watched & resumable videos and return first batch (24).
	rec := h.do(http.MethodGet, "/api/ios/v1/explore/open?scope=video", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("explore/open status=%d body=%s", rec.Code, rec.Body.String())
	}
	var batch1 exploreResp
	decodeTestJSON(t, rec, &batch1)
	if len(batch1.Items) != defaultIOSExploreBatchSize {
		t.Fatalf("expected %d items in batch1, got %d", defaultIOSExploreBatchSize, len(batch1.Items))
	}
	seenBatch1 := map[uint]bool{}
	entryIDs1 := make([]uint, 0, len(batch1.Items))
	for _, item := range batch1.Items {
		if item.ItemID == watchedVid.ID || item.ItemID == resumableVid.ID {
			t.Fatalf("watched/resumable video leaked into explore batch1: id=%d", item.ItemID)
		}
		seenBatch1[item.ItemID] = true
		entryIDs1 = append(entryIDs1, item.EntryID)
	}

	// 2. Advance batch1: marks batch1 presented and returns genuinely new non-overlapping items.
	rec = h.do(http.MethodPost, "/api/ios/v1/explore/update", map[string]any{
		"scope":      "video",
		"action":     "advance",
		"entry_ids":  entryIDs1,
		"session_id": batch1.SessionID,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("explore/update advance status=%d body=%s", rec.Code, rec.Body.String())
	}
	var batch2 exploreResp
	decodeTestJSON(t, rec, &batch2)
	if len(batch2.Items) == 0 {
		t.Fatalf("expected non-empty batch2 after advancing")
	}
	for _, item := range batch2.Items {
		if item.ItemID == watchedVid.ID || item.ItemID == resumableVid.ID {
			t.Fatalf("watched/resumable video leaked into explore batch2: id=%d", item.ItemID)
		}
		if seenBatch1[item.ItemID] {
			t.Fatalf("batch1 item %d repeated in batch2 after advance", item.ItemID)
		}
	}

	// 3. Re-opening explore/open must NOT repeat already-presented batch1 items.
	rec = h.do(http.MethodGet, "/api/ios/v1/explore/open?scope=video", nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("re-open status=%d body=%s", rec.Code, rec.Body.String())
	}
	var reopened exploreResp
	decodeTestJSON(t, rec, &reopened)
	for _, item := range reopened.Items {
		if seenBatch1[item.ItemID] {
			t.Fatalf("already-presented batch1 item %d reappeared on reopen", item.ItemID)
		}
	}

	// 4. next_round reshuffles cleanly into a fresh round and still excludes watched videos.
	rec = h.do(http.MethodPost, "/api/ios/v1/explore/update", map[string]any{
		"scope":      "video",
		"action":     "next_round",
		"session_id": batch2.SessionID,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("explore/update next_round status=%d body=%s", rec.Code, rec.Body.String())
	}
	var reshuffled exploreResp
	decodeTestJSON(t, rec, &reshuffled)
	if len(reshuffled.Items) != defaultIOSExploreBatchSize {
		t.Fatalf("expected %d items after next_round reshuffle, got %d", defaultIOSExploreBatchSize, len(reshuffled.Items))
	}
	for _, item := range reshuffled.Items {
		if item.ItemID == watchedVid.ID || item.ItemID == resumableVid.ID {
			t.Fatalf("watched/resumable video leaked after next_round: id=%d", item.ItemID)
		}
	}
}

func TestIOSVideoAITagCandidatesApproveAndReject(t *testing.T) {
	h := newIOSTestHarness(t)

	existingTag := models.Tag{Name: "悬疑", Color: "#E5A93C"}
	if err := database.DB.Create(&existingTag).Error; err != nil {
		t.Fatal(err)
	}
	c1 := models.AITagCandidate{
		VideoID:        h.video.ID,
		SuggestedName:  "悬疑",
		NormalizedName: "悬疑",
		MatchedTagID:   &existingTag.ID,
		Confidence:     models.AITagConfidenceHigh,
		Reasoning:      "多帧出现悬疑线索",
		Status:         models.AITagCandidateStatusPending,
	}
	c2 := models.AITagCandidate{
		VideoID:            h.video.ID,
		SuggestedName:      "雨夜街头",
		NormalizedName:     "雨夜街头",
		CandidateKind:      models.AITagCandidateKindStructuredFacet,
		SuggestedNamespace: "setting",
		Confidence:         models.AITagConfidenceHigh,
		Reasoning:          "全片主要在雨夜街道拍摄",
		Status:             models.AITagCandidateStatusPending,
	}
	if err := database.DB.Create(&c1).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&c2).Error; err != nil {
		t.Fatal(err)
	}

	// 1. Video detail returns pending AI tag candidates.
	rec := h.do(http.MethodGet, fmt.Sprintf("/api/ios/v1/videos/%d", h.video.ID), nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET detail status=%d body=%s", rec.Code, rec.Body.String())
	}
	var detail struct {
		Candidates []services.AITaggingReviewItem `json:"ai_tag_candidates"`
	}
	decodeTestJSON(t, rec, &detail)
	if len(detail.Candidates) != 2 {
		t.Fatalf("expected 2 pending AI tag candidates, got %d", len(detail.Candidates))
	}

	// 2. Reject candidate 1.
	rec = h.do(http.MethodPost, fmt.Sprintf("/api/ios/v1/videos/%d/ai-tags", h.video.ID), map[string]any{
		"action":       "reject",
		"candidate_id": c1.ID,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST reject status=%d body=%s", rec.Code, rec.Body.String())
	}
	var afterReject struct {
		Tags       []iosTag                       `json:"tags"`
		Candidates []services.AITaggingReviewItem `json:"ai_tag_candidates"`
	}
	decodeTestJSON(t, rec, &afterReject)
	if len(afterReject.Candidates) != 1 || afterReject.Candidates[0].ID != c2.ID {
		t.Fatalf("unexpected candidates after reject: %+v", afterReject.Candidates)
	}

	// 3. Approve structured facet candidate 2.
	rec = h.do(http.MethodPost, fmt.Sprintf("/api/ios/v1/videos/%d/ai-tags", h.video.ID), map[string]any{
		"action":       "approve",
		"candidate_id": c2.ID,
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST approve status=%d body=%s", rec.Code, rec.Body.String())
	}
	var afterApprove struct {
		Approved   int                            `json:"approved"`
		Tags       []iosTag                       `json:"tags"`
		Candidates []services.AITaggingReviewItem `json:"ai_tag_candidates"`
	}
	decodeTestJSON(t, rec, &afterApprove)
	if afterApprove.Approved != 1 || len(afterApprove.Candidates) != 0 {
		t.Fatalf("unexpected result after approve: %+v", afterApprove)
	}
	found := false
	for _, tg := range afterApprove.Tags {
		if tg.Name == "雨夜街头" {
			found = true
			break
		}
	}
	if !found {
		t.Fatalf("expected newly approved tag 雨夜街头 in video tags, got %+v", afterApprove.Tags)
	}
}
