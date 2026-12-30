package app

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"image/jpeg"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

const editAPI = "/api/ios/v1/video-edit/"

func TestVideoEditCapabilities(t *testing.T) {
	h := newIOSTestHarness(t)
	web := h.server.WebHandler(newWebTestFS())
	const token = "test-access-token"
	h.server.SetWebAccessToken(token)
	if err := h.app.shortFeedService.SetShortFeedPIN("123456"); err != nil {
		t.Fatal(err)
	}

	check := func(t *testing.T, rec *httptest.ResponseRecorder, want bool) {
		t.Helper()
		if rec.Code != http.StatusOK {
			t.Fatalf("status %d", rec.Code)
		}
		var body struct {
			Capabilities map[string]bool `json:"capabilities"`
		}
		decodeTestJSON(t, rec, &body)
		if got, ok := body.Capabilities["video_edit"]; !ok || got != want {
			t.Errorf("want video_edit=%t, got capabilities=%v", want, body.Capabilities)
		}
	}
	for _, tc := range []struct {
		name, method, path string
		body               any
	}{
		{"ping", "GET", "ping", nil},
		{"status", "GET", "auth/status", nil},
		{"access-token", "POST", "auth", map[string]string{"access_token": token}},
		{"pin", "POST", "auth", map[string]string{"pin": "123456"}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := iosAPIPrefix + tc.path
			check(t, doWebReq(t, web, tc.method, path, "127.0.0.1:50001", tc.body, nil, nil), true)
			check(t, doWebReq(t, web, tc.method, path, "192.168.1.50:50001", tc.body, nil, nil), false)
			check(t, h.do(tc.method, path, tc.body, nil), false)
		})
	}
	t.Run("without-pin-service", func(t *testing.T) {
		// 未配置 PIN 服务时，远程 Web 请求仍要求访问令牌；配对手机可走这个成功分支。
		h.app.shortFeedService = nil
		path := iosAPIPrefix + "auth"
		body := map[string]string{}
		check(t, doWebReq(t, web, "POST", path, "127.0.0.1:50001", body, nil, nil), true)
		check(t, h.do("POST", path, body, nil), false)
	})
	h.app.videoEdit = nil
	check(t, doWebReq(t, web, "GET", iosAPIPrefix+"auth/status", "127.0.0.1:50001", nil, nil, nil), false)
}

func TestVideoEditHTTPAccess(t *testing.T) {
	h := newIOSTestHarness(t)
	web := h.server.WebHandler(newWebTestFS())
	for _, tc := range []struct {
		name, remote, forward string
		listener              http.Handler
		local                 bool
	}{
		{"phone", "127.0.0.1:8080", "", h.handler, false},
		{"remote", "192.168.1.4:1234", "", web, false},
		{"proxy", "127.0.0.1:8000", "X-Forwarded-For", web, false},
		{"real-ip", "127.0.0.1:8000", "X-Real-IP", web, false},
		{"forwarded", "127.0.0.1:8000", "Forwarded", web, false},
		{"local", "127.0.0.1:8000", "", web, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			headers := map[string]string{"X-CineInsight-iOS": h.identity.Key}
			if tc.forward != "" {
				headers[tc.forward] = "192.168.1.100"
			}
			req := func(path string) *httptest.ResponseRecorder {
				return doWebReq(t, tc.listener, "GET", path, tc.remote, nil, headers, nil)
			}
			ping := req("/api/ios/v1/ping")
			if ping.Code != 200 || !strings.Contains(ping.Body.String(), fmt.Sprintf(`"video_edit":%t`, tc.local)) {
				t.Fatal(ping.Body.String())
			}
			if !tc.local {
				if still := req(fmt.Sprintf("%svideos/%d/still?ms=0", editAPI, h.video.ID)); still.Code != 403 || !strings.Contains(still.Body.String(), "video_edit_local_only") {
					t.Fatalf("still %d %s", still.Code, still.Body)
				}
				delete(headers, "X-CineInsight-iOS")
				if unpaired := req(editAPI + "status"); unpaired.Code != 403 || !strings.Contains(unpaired.Body.String(), "video_edit_local_only") {
					t.Fatalf("unpaired: %d %s", unpaired.Code, unpaired.Body)
				}
				headers["X-CineInsight-iOS"] = h.identity.Key
			}
			rec := req(editAPI + "status")
			if tc.local {
				if rec.Code != 200 || !strings.Contains(rec.Body.String(), "worker_running") {
					t.Fatal(rec.Body.String())
				}
			} else if rec.Code != 403 || !strings.Contains(rec.Body.String(), "video_edit_local_only") {
				t.Fatalf("access: %d %s", rec.Code, rec.Body)
			}
		})
	}
	hidden := models.Video{Path: filepath.Join(t.TempDir(), "outside.mp4"), Name: "outside.mp4"}
	if err := database.DB.Create(&hidden).Error; err != nil {
		t.Fatal(err)
	}
	rec := doWebReq(t, web, "POST", editAPI+"open", "127.0.0.1:1", map[string]uint{"video_id": hidden.ID}, nil, nil)
	if rec.Code != 404 || !strings.Contains(rec.Body.String(), "video_not_found") {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	h.app.videoEdit = nil
	rec = doWebReq(t, web, "GET", editAPI+"status", "127.0.0.1:1", nil, nil, nil)
	if rec.Code != 503 || !strings.Contains(rec.Body.String(), "video_edit_unavailable") {
		t.Fatal(rec.Body.String())
	}
	rec = doWebReq(t, web, "GET", "/api/ios/v1/ping", "127.0.0.1:1", nil, nil, nil)
	if !strings.Contains(rec.Body.String(), `"video_edit":false`) {
		t.Fatal(rec.Body.String())
	}
}

func TestVideoEditHTTPProjectsAndEvents(t *testing.T) {
	h := newIOSTestHarness(t)
	if out, err := exec.Command("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:d=4", "-c:v", "libx264", "-threads", "2", "-g", "25", h.video.Path).CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	defer h.app.videoEdit.StopAndWait()
	web := h.server.WebHandler(newWebTestFS())
	wails := make(chan services.VideoEditStateEvent, 64)
	h.app.wireStartupHooks(func(name string, data any) {
		if name == videoEditStateEvent {
			wails <- data.(services.VideoEditStateEvent)
		}
	})
	defer services.SetPlaybackLaunchedHook(nil)
	defer services.SetVideoRelocatedNotifier(nil)
	defer services.SetRecapActivityListener(nil)
	defer services.SetMediaStateListener(nil)
	server := httptest.NewServer(web)
	defer server.Close()
	client := server.Client()
	client.Timeout = 30 * time.Second
	stream, err := client.Get(server.URL + "/api/ios/v1/events")
	if err != nil {
		t.Fatal(err)
	}
	defer stream.Body.Close()
	if stream.StatusCode != 200 {
		t.Fatal(stream.Status)
	}
	call := func(method, path string, body any, status int) *httptest.ResponseRecorder {
		t.Helper()
		rec := doWebReq(t, web, method, editAPI+path, "127.0.0.1:1010", body, nil, nil)
		if rec.Code != status || strings.Contains(rec.Body.String(), h.scanDir) || strings.Contains(rec.Body.String(), `"path":`) {
			t.Fatalf("%s %s: %d %.1200s", method, path, rec.Code, rec.Body)
		}
		return rec
	}
	open := map[string]uint{"video_id": h.video.ID}
	var result services.EditOpenResult
	decodeTestJSON(t, call("POST", "open", open, 200), &result)
	if !result.Created || result.Source.SourceVersion == "" || result.Project.Recipe.Crop.Items[0].SourceVersion != result.Source.SourceVersion || result.Project.Recipe.Crop.Items[0].Rect.Width != 160 {
		t.Fatalf("open: %+v", result)
	}
	id := result.Project.ID
	select {
	case e := <-wails:
		if e.ProjectID != id || e.Status != "draft" {
			t.Fatal(e)
		}
	default:
		t.Fatal("Wails callback missing")
	}
	scan := bufio.NewScanner(stream.Body)
	nextEvent := func(status string) {
		t.Helper()
		for scan.Scan() {
			if scan.Text() != "event: video_edit_state" {
				continue
			}
			if !scan.Scan() {
				break
			}
			var event services.VideoEditStateEvent
			if err := json.Unmarshal([]byte(strings.TrimPrefix(scan.Text(), "data: ")), &event); err != nil {
				t.Fatal(err)
			}
			if event.ProjectID == id && event.Status == status {
				return
			}
			if event.Status == "failed" {
				t.Fatal(event)
			}
		}
		t.Fatalf("SSE missing %s: %v", status, scan.Err())
	}
	nextEvent("draft")
	decodeTestJSON(t, call("POST", "open", open, 200), &result)
	if result.Created || result.Project.ID != id {
		t.Fatal("draft not reused")
	}
	project := fmt.Sprintf("projects/%d", id)
	video := fmt.Sprintf("videos/%d", h.video.ID)
	var listed struct {
		Projects []services.EditProjectSummary `json:"projects"`
	}
	decodeTestJSON(t, call("GET", "projects?before_id=&limit=1", nil, 200), &listed)
	if len(listed.Projects) != 1 || len(listed.Projects[0].VideoIDs) != 1 || listed.Projects[0].VideoIDs[0] != h.video.ID {
		t.Fatalf("projects: %+v", listed)
	}
	call("GET", project, nil, 200)
	still := call("GET", video+"/still?ms=4000", nil, 200)
	if still.Header().Get("Content-Type") != "image/jpeg" || still.Header().Get("Cache-Control") != "no-store" || still.Header().Get("X-Frame-Width") != "160" || still.Header().Get("X-Frame-Height") != "90" || strings.Contains(fmt.Sprint(still.Header()), h.scanDir) {
		t.Fatal(still.Header())
	}
	if img, err := jpeg.Decode(still.Body); err != nil || img.Bounds().Dx() != 160 || img.Bounds().Dy() != 90 {
		t.Fatalf("invalid still %v", err)
	}
	for _, q := range []string{"ms=-1", "ms=4001", "ms=0&w=63", "ms=0&w=161", "ms=0&w=0", "ms=0&w="} {
		if rec := call("GET", video+"/still?"+q, nil, 400); !strings.Contains(rec.Body.String(), "frame_invalid") {
			t.Fatal(rec.Body.String())
		}
	}
	call("GET", video+"/cut-suggestions", nil, 200)
	strip := call("GET", video+"/filmstrip?start_ms=0&end_ms=1000&count=4&w=160", nil, 200)
	var film struct {
		Frames []map[string]int64 `json:"frames"`
	}
	decodeTestJSON(t, strip, &film)
	if len(film.Frames) != 4 {
		t.Fatalf("filmstrip frames: %v", film.Frames)
	}
	for _, frame := range film.Frames {
		if _, ok := frame["at_ms"]; !ok || len(frame) != 1 {
			t.Fatalf("unexpected filmstrip frame fields: %v", frame)
		}
	}
	for _, bad := range []string{"count=0&w=100", "count=41&w=160", "count=1&w=63", "count=1&w=321"} {
		rec := call("GET", video+"/filmstrip?start_ms=0&end_ms=1000&"+bad, nil, 400)
		if !strings.Contains(rec.Body.String(), "invalid_filmstrip") {
			t.Fatal(rec.Body.String())
		}
	}
	pos := call("POST", project+"/frame-position", map[string]any{"video_id": h.video.ID, "source_version": result.Source.SourceVersion, "at_ms": 0, "direction": 1}, 200)
	if !strings.Contains(pos.Body.String(), `"at_ms":40`) {
		t.Fatal(pos.Body.String())
	}
	var window struct {
		Start *int64  `json:"window_start_ms"`
		End   int64   `json:"window_end_ms"`
		Times []int64 `json:"frame_times_ms"`
	}
	decodeTestJSON(t, pos, &window)
	if window.Start == nil || *window.Start != 0 || window.End != 4000 || len(window.Times) != 100 {
		t.Fatalf("frame window: %s", pos.Body)
	}
	for i, ms := range window.Times {
		if ms != int64(i)*40 {
			t.Fatalf("frame %d: %d ms", i, ms)
		}
	}
	var duplicate services.EditProjectView
	decodeTestJSON(t, call("POST", project+"/duplicate", nil, 200), &duplicate)
	func() {
		if err := h.app.mediaWorkSlot.Acquire(context.Background()); err != nil {
			t.Fatal(err)
		}
		defer h.app.mediaWorkSlot.Release()
		dup := fmt.Sprintf("projects/%d", duplicate.ID)
		rec := call("POST", dup+"/detect-crop", map[string]uint64{"expected_revision": duplicate.Revision}, 200)
		if !strings.Contains(rec.Body.String(), `"status":"analyzing"`) {
			t.Fatal(rec.Body.String())
		}
		call("POST", dup+"/cancel", nil, 200)
	}()
	call("DELETE", fmt.Sprintf("projects/%d", duplicate.ID), nil, 200)
	call("GET", fmt.Sprintf("projects/%d", duplicate.ID), nil, 404)
	recipe := result.Project.Recipe
	recipe.Crop.Items[0].RemoveRanges = []services.EditCropRange{{StartMS: 1000, EndMS: 2000}}
	req := map[string]any{"recipe": recipe, "expected_revision": result.Project.Revision, "mode": "fast", "title": h.video.Path}
	var saved services.EditProjectView
	decodeTestJSON(t, call("PUT", project+"/recipe", req, 200), &saved)
	if saved.Revision != 2 || saved.Mode != "fast" || len(saved.Recipe.Crop.Items[0].RemoveRanges) != 1 {
		t.Fatal(saved)
	}
	if rec := call("PUT", project+"/recipe", req, 409); !strings.Contains(rec.Body.String(), "edit_project_conflict") {
		t.Fatal(rec.Body.String())
	}
	var pre services.EditPreflight
	decodeTestJSON(t, call("POST", project+"/preflight", nil, 200), &pre)
	if !pre.Ready || len(pre.Warnings) == 0 || pre.Outputs[0].PublishMode != "save_copy" {
		t.Fatalf("preflight: %+v", pre)
	}
	queue := map[string]any{"expected_revision": saved.Revision}
	var queued services.EditQueueResult
	decodeTestJSON(t, call("POST", project+"/queue", queue, 200), &queued)
	if queued.Queued || len(queued.Unacknowledged) == 0 {
		t.Fatal(queued)
	}
	queue["acknowledged_warnings"] = queued.Unacknowledged
	decodeTestJSON(t, call("POST", project+"/queue", queue, 200), &queued)
	if !queued.Queued {
		t.Fatal(queued)
	}
	nextEvent("completed")
	var completed services.EditProjectView
	decodeTestJSON(t, call("GET", project, nil, 200), &completed)
	if len(completed.Items) != 1 || completed.Items[0].Status != "completed" {
		t.Fatalf("items: %+v", completed.Items)
	}
	call("POST", fmt.Sprintf("items/%d/recover", completed.Items[0].ID), nil, 409)
	call("POST", project+"/requeue", queue, 409)
	h.server.CloseSSE()
	if _, err := io.Copy(io.Discard, stream.Body); err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Delete(&h.video).Error; err != nil {
		t.Fatal(err)
	}
	call("GET", project, nil, 200)
}

func TestVideoEditSSESlowReader(t *testing.T) {
	a := &App{}
	var sub videoEditSubscriber
	defer a.subscribeVideoEdit(&sub)()
	flood := func() {
		for i := 0; i < 500; i++ {
			a.publishVideoEdit(services.VideoEditStateEvent{ProjectID: 99, Status: "running", Progress: float64(i) / 500})
		}
	}
	flood()
	for _, status := range []string{"completed", "failed", "cancelled"} {
		a.publishVideoEdit(services.VideoEditStateEvent{ProjectID: 1, Status: status})
		flood()
	}
	if len(sub.queue) > 32 {
		t.Fatal("unbounded queue")
	}
	var statuses []string
	for len(sub.queue) > 0 {
		select {
		case <-sub.ready:
		default:
			t.Fatal("missing notification")
		}
		e := a.nextVideoEdit(&sub)
		if e.ProjectID == 1 {
			statuses = append(statuses, e.Status)
		}
	}
	if strings.Join(statuses, ",") != "completed,failed,cancelled" {
		t.Fatalf("lost states %v", statuses)
	}
}

func TestVideoEditHTTPErrorPrivacy(t *testing.T) {
	for _, tc := range []struct {
		err  error
		code int
		want string
	}{
		{context.DeadlineExceeded, 504, "video_edit_timeout"},
		{&services.VideoEditError{Code: "source_missing", Message: "open /private/movie.mkv"}, 404, "source_missing"},
		{fmt.Errorf("read /private/movie.mkv"), 500, "internal_error"},
	} {
		rec := httptest.NewRecorder()
		writeVideoEditError(rec, tc.err)
		if rec.Code != tc.code || !strings.Contains(rec.Body.String(), tc.want) || strings.Contains(rec.Body.String(), "/private") {
			t.Fatalf("%d %s", rec.Code, rec.Body)
		}
	}
}

func TestVideoEditHTTPCutSuggestionsTimeout(t *testing.T) {
	h := newIOSTestHarness(t)
	if out, err := exec.Command("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=s=160x90:r=5:d=10", "-c:v", "libx264", h.video.Path).CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	collection := models.MediaCollection{Name: "Show", NormalizedName: "show"}
	if err := database.DB.Create(&collection).Error; err != nil {
		t.Fatal(err)
	}
	other := models.Video{Name: "other.mp4", Path: filepath.Join(h.scanDir, "other.mp4"), Duration: 10}
	if err := database.DB.Create(&other).Error; err != nil {
		t.Fatal(err)
	}
	for i, id := range []uint{h.video.ID, other.ID} {
		if err := database.DB.Create(&models.CollectionVideo{CollectionID: collection.ID, VideoID: id, Position: i + 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := h.app.mediaWorkSlot.Acquire(context.Background()); err != nil {
		t.Fatal(err)
	}
	defer h.app.mediaWorkSlot.Release()
	web := h.server.WebHandler(newWebTestFS())
	request := func() *httptest.ResponseRecorder {
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		req := httptest.NewRequestWithContext(ctx, "GET", fmt.Sprintf("%svideos/%d/cut-suggestions", editAPI, h.video.ID), nil)
		req.RemoteAddr, req.Host = "127.0.0.1:8000", "127.0.0.1:18090"
		rec := httptest.NewRecorder()
		web.ServeHTTP(rec, req)
		if ctx.Err() != context.DeadlineExceeded {
			t.Fatal("did not wait for occupied slot")
		}
		return rec
	}
	if rec := request(); rec.Code != 504 || !strings.Contains(rec.Body.String(), "video_edit_timeout") {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	stat, err := os.Stat(h.video.Path)
	if err != nil {
		t.Fatal(err)
	}
	size, mod := stat.Size(), stat.ModTime().UnixNano()
	chapters := `[{"title":"OP","start_ms":0,"end_ms":1000}]`
	if err := database.DB.Create(&models.VideoTechnicalMetadata{VideoID: h.video.ID, SuccessfulSourceSize: &size, SuccessfulSourceModTimeNS: &mod, ChaptersJSON: &chapters}).Error; err != nil {
		t.Fatal(err)
	}
	rec := request()
	var got services.EditCutSuggestions
	decodeTestJSON(t, rec, &got)
	if rec.Code != 200 || len(got.Suggestions) != 1 || got.Suggestions[0] != (services.EditCutSuggestion{Kind: "intro", Source: "chapter", EndMS: 1000}) {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
}
