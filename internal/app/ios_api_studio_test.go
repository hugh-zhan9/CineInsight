package app

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func TestVideoEditStudioLocalOnly(t *testing.T) {
	h := newIOSTestHarness(t)
	web := h.server.WebHandler(newWebTestFS())
	for _, route := range []string{"open-project", "projects/1/sources", "projects/1/analyze", "projects/1/version-group", "merge/sort", "merge/discover", "merge/preview", "merge/create"} {
		method := "POST"
		if strings.HasSuffix(route, "sources") {
			method = "GET"
		}
		for _, rec := range []*httptest.ResponseRecorder{doWebReq(t, web, method, editAPI+route, "192.168.1.9:4321", nil, nil, nil), h.do(method, editAPI+route, nil, nil)} {
			if rec.Code != 403 || !strings.Contains(rec.Body.String(), "video_edit_local_only") {
				t.Errorf("%s: %d %s", route, rec.Code, rec.Body)
			}
		}
	}
}

func TestVideoEditStudioHTTP(t *testing.T) {
	h := newIOSTestHarness(t)
	defer h.app.videoEdit.StopAndWait()
	web := h.server.WebHandler(newWebTestFS())
	call := func(method, route string, body any, status int) *httptest.ResponseRecorder {
		t.Helper()
		rec := doWebReq(t, web, method, editAPI+route, "127.0.0.1:1234", body, nil, nil)
		if rec.Code != status || strings.Contains(rec.Body.String(), h.scanDir) || strings.Contains(rec.Body.String(), `"directory":`) {
			t.Fatalf("%s: %d %s", route, rec.Code, rec.Body)
		}
		return rec
	}
	b := models.Video{Path: filepath.Join(h.scanDir, "part2.mp4"), Directory: h.scanDir, Name: "part2.mp4", Duration: 10, DisplayTitle: h.scanDir + "/private"}
	if err := database.DB.Create(&b).Error; err != nil {
		t.Fatal(err)
	}
	ids := []uint{h.video.ID, b.ID}
	var opened struct {
		Project services.EditProjectView
		Created bool
	}
	decodeTestJSON(t, call("POST", "open-project", map[string]any{"kind": "trim_intro", "video_ids": ids}, 200), &opened)
	if !opened.Created {
		t.Fatal(opened)
	}
	route := fmt.Sprintf("projects/%d/", opened.Project.ID)
	var sources struct {
		Sources []struct {
			ID       uint   `json:"video_id"`
			Code     string `json:"error_code"`
			Name     string
			Duration int64  `json:"duration_ms"`
			Version  string `json:"source_version"`
		}
	}
	decodeTestJSON(t, call("GET", route+"sources", nil, 200), &sources)
	if len(sources.Sources) != 2 || sources.Sources[0].Code != "source_missing" || sources.Sources[0].Duration != 10000 || sources.Sources[0].Name != b.Name || sources.Sources[1].Code != "probe_failed" {
		t.Fatal(sources)
	}
	call("POST", route+"analyze", map[string]int{"expected_revision": 99}, 409)
	var started services.EditProjectView
	decodeTestJSON(t, call("POST", route+"analyze", map[string]int{"expected_revision": 1}, 200), &started)
	if started.Status != "analyzing" {
		t.Fatal(started.Status)
	}
	deadline := time.Now().Add(10 * time.Second)
	for h.app.videoEdit.MemoryStatus().AnalyzingProjectID != 0 {
		if time.Now().After(deadline) {
			t.Fatal("analysis timeout")
		}
		time.Sleep(10 * time.Millisecond)
	}
	var done services.EditProjectView
	decodeTestJSON(t, call("GET", strings.TrimSuffix(route, "/"), nil, 200), &done)
	if done.Analysis == nil || len(done.Analysis.Cuts) != 4 {
		t.Fatal(done.Analysis)
	}
	for _, cut := range done.Analysis.Cuts {
		if cut.Status != "unreadable" || cut.DurationMS != 0 {
			t.Fatal(cut)
		}
	}
	for _, path := range []string{h.video.Path, b.Path} {
		if out, err := exec.Command("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:d=2", "-threads", "2", path).CombinedOutput(); err != nil {
			t.Fatalf("%v %s", err, out)
		}
	}
	decodeTestJSON(t, call("GET", route+"sources", nil, 200), &sources)
	if sources.Sources[0].ID != b.ID || sources.Sources[1].ID != h.video.ID || sources.Sources[1].Version == "" || sources.Sources[1].Duration != 2000 {
		t.Fatal(sources)
	}
	var sorted struct{ Sources []services.EditMergeSource }
	decodeTestJSON(t, call("POST", "merge/sort", map[string]any{"video_ids": ids, "sort_by": "natural"}, 200), &sorted)
	if len(sorted.Sources) != 2 || sorted.Sources[0].ChapterTitle != "part2" {
		t.Fatal(sorted)
	}
	var discovery struct {
		Directories []struct {
			ID string `json:"dir_id"`
		}
	}
	decodeTestJSON(t, call("POST", "merge/discover", map[string]int{"max_duration_seconds": 180, "min_count": 2}, 200), &discovery)
	if len(discovery.Directories) != 1 || discovery.Directories[0].ID == "" {
		t.Fatal(discovery)
	}
	req := map[string]any{"dir_id": discovery.Directories[0].ID, "max_duration_seconds": 180, "sort_by": "natural", "group_mode": "single"}
	var preview struct {
		ID    string `json:"dir_id"`
		Clips []services.ShortVideoMergeClipInfo
	}
	decodeTestJSON(t, call("POST", "merge/preview", req, 200), &preview)
	if preview.ID != discovery.Directories[0].ID || len(preview.Clips) != 2 {
		t.Fatal(preview)
	}
	hidden := models.Video{Path: filepath.Join(t.TempDir(), "outside.mp4"), Name: "outside.mp4"}
	if err := database.DB.Create(&hidden).Error; err != nil {
		t.Fatal(err)
	}
	groups := []services.BatchMergeGroupSpec{{VideoIDs: ids, Title: h.scanDir + "/title", ChapterTitles: map[uint]string{b.ID: h.scanDir + "/secret"}}, {VideoIDs: []uint{hidden.ID, b.ID}}}
	call("POST", "merge/create", services.BatchMergeProjectCreateRequest{Groups: groups}, 404)
	var n int64
	if err := database.DB.Model(&models.VideoEditProject{}).Where("kind = ?", "merge").Count(&n).Error; err != nil || n != 0 {
		t.Fatal(n, err)
	}
	call("POST", "merge/create", services.BatchMergeProjectCreateRequest{Groups: groups[:1]}, 200)
	var hd struct{ Project services.EditProjectView }
	decodeTestJSON(t, call("POST", "open-project", map[string]any{"kind": "hd_replace", "video_ids": ids}, 200), &hd)
	output := models.Video{Path: filepath.Join(h.scanDir, "out.mp4"), Directory: h.scanDir, Name: "out.mp4"}
	if err := database.DB.Create(&output).Error; err != nil {
		t.Fatal(err)
	}
	item := models.VideoEditItem{ProjectID: hd.Project.ID, Seq: 1, Status: "completed", OutputVideoID: &output.ID, PlanJSON: fmt.Sprintf(`{"sources":[{"video_id":%d},{"video_id":%d}]}`, b.ID, h.video.ID)}
	if err := database.DB.Create(&item).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.VideoEditProject{}).Where("id = ?", hd.Project.ID).Update("status", "completed").Error; err != nil {
		t.Fatal(err)
	}
	hdRoute := fmt.Sprintf("projects/%d/", hd.Project.ID)
	call("GET", hdRoute+"sources", nil, 200)
	for i := 0; i < 2; i++ {
		var linked services.EditVersionResult
		decodeTestJSON(t, call("POST", hdRoute+"version-group", nil, 200), &linked)
		if linked.Linked != 1-i || linked.Skipped != i || len(linked.Failed) != 0 {
			t.Fatal(linked)
		}
	}
	var members []uint
	if err := database.DB.Model(&models.VideoVersionMember{}).Order("video_id").Pluck("video_id", &members).Error; err != nil || len(members) != 2 || members[0] != h.video.ID || members[1] != output.ID {
		t.Fatal(members, err)
	}
	ids = append(ids, output.ID)
	if err := database.DB.Delete(&models.Video{}, ids).Error; err != nil {
		t.Fatal(err)
	}
	if rec := call("POST", "merge/preview", req, 404); !strings.Contains(rec.Body.String(), "merge_directory_not_found") {
		t.Fatal(rec.Body)
	}
	decodeTestJSON(t, call("GET", route+"sources", nil, 200), &sources)
	if len(sources.Sources) != 2 || sources.Sources[0].Code != "source_missing" {
		t.Fatal(sources)
	}
}

func TestVideoEditStudioWailsRoundTrip(t *testing.T) {
	h := newIOSTestHarness(t)
	v, err := h.app.videoEdit.CreateProject(context.Background(), services.EditProjectCreateRequest{Kind: "trim_intro", VideoIDs: []uint{h.video.ID}})
	if err != nil {
		t.Fatal(err)
	}
	var req services.EditRecipeUpdateRequest
	raw := fmt.Sprintf(`{"project_id":%d,"expected_revision":1,"recipe":{"v":1,"trim_intro":{"targets":["outro"],"items":[{"video_id":%d,"origin":"manual","cuts":[{"kind":"outro","status":"manual","start_ms":9000,"end_ms":11000,"match_rate":0.9}]}]}}}`, v.ID, h.video.ID)
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		t.Fatal(err)
	}
	updated, err := h.app.UpdateEditRecipe(req)
	if err != nil {
		t.Fatal(err)
	}
	data, err := json.Marshal(updated.Recipe)
	if err != nil || !strings.Contains(string(data), `"targets":["outro"]`) || !strings.Contains(string(data), `"cuts":[{"kind":"outro","status":"manual","start_ms":9000,"end_ms":11000,"match_rate":0.9}`) {
		t.Fatalf("%s %v", data, err)
	}
}

func TestVideoEditStudioAnalyzeVisibility(t *testing.T) {
	h := newIOSTestHarness(t)
	svc := h.app.videoEdit
	defer svc.StopAndWait()
	ctx := context.Background()
	web := h.server.WebHandler(newWebTestFS())
	hidden := models.Video{Name: "private.mp4", Directory: t.TempDir()}
	hidden.Path = filepath.Join(hidden.Directory, hidden.Name)
	if err := database.DB.Create(&hidden).Error; err != nil {
		t.Fatal(err)
	}
	// 两份素材均能正常探测，只有片库可见性不同。
	for _, path := range []string{h.video.Path, hidden.Path} {
		if out, err := exec.Command("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:d=2", "-threads", "2", path).CombinedOutput(); err != nil {
			t.Fatalf("%v %s", err, out)
		}
	}
	ids := []uint{h.video.ID, hidden.ID}
	request := func(p *services.EditProjectView) *httptest.ResponseRecorder {
		return doWebReq(t, web, "POST", fmt.Sprintf("%sprojects/%d/analyze", editAPI, p.ID), "127.0.0.1:1234", map[string]uint64{"expected_revision": p.Revision}, nil, nil)
	}
	for _, kind := range []string{"trim_intro", "hd_replace", "crop"} {
		legacy, err := svc.CreateProject(ctx, services.EditProjectCreateRequest{Kind: kind, VideoIDs: ids})
		if err != nil {
			t.Fatal(err)
		}
		if rec := request(legacy); rec.Code != 404 || !strings.Contains(rec.Body.String(), "video_not_found") {
			t.Fatalf("%s %d %s", kind, rec.Code, rec.Body)
		}
		if err := svc.DeleteProject(ctx, legacy.ID); err != nil {
			t.Fatal(err)
		}
	}
	opened, err := svc.OpenProject(ctx, "trim_intro", ids)
	if err != nil {
		t.Fatal(err)
	}
	p := opened.Project
	for _, allHidden := range []bool{false, true} {
		if allHidden {
			if err := database.DB.Delete(&h.video).Error; err != nil {
				t.Fatal(err)
			}
		}
		rec := request(p)
		if rec.Code != 200 {
			t.Fatalf("%d %s", rec.Code, rec.Body)
		}
		deadline := time.Now().Add(10 * time.Second)
		for svc.MemoryStatus().AnalyzingProjectID != 0 {
			if time.Now().After(deadline) {
				t.Fatal("analysis timeout")
			}
			time.Sleep(10 * time.Millisecond)
		}
		p, err = svc.GetProject(ctx, p.ID)
		if err != nil || p.Analysis == nil || p.Analysis.Status != "completed" || len(p.Analysis.Cuts) != 4 {
			t.Fatal(p, err)
		}
		for _, cut := range p.Analysis.Cuts {
			if cut.VideoID == hidden.ID || allHidden {
				if cut.Status != "unreadable" || cut.DurationMS != 0 {
					t.Fatalf("invisible video probed: %+v", cut)
				}
			} else if cut.Status != "undetected" || cut.DurationMS != 2000 {
				t.Fatalf("visible video: %+v", cut)
			}
		}
	}
}

func TestVideoEditStudioVersionVisibility(t *testing.T) {
	h := newIOSTestHarness(t)
	web := h.server.WebHandler(newWebTestFS())
	var videos []models.Video
	for i := 0; i < 6; i++ {
		dir := h.scanDir
		if i == 4 {
			dir = t.TempDir()
		}
		name := fmt.Sprintf("private%d.mp4", i)
		videos = append(videos, models.Video{Name: name, DisplayTitle: "private title", Directory: dir, Path: filepath.Join(dir, name)})
	}
	if err := database.DB.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	p, err := h.app.videoEdit.OpenProject(context.Background(), "trim_intro", []uint{videos[0].ID, videos[1].ID, videos[2].ID})
	if err != nil {
		t.Fatal(err)
	}
	items := make([]models.VideoEditItem, 3)
	for i := range items {
		items[i] = models.VideoEditItem{ProjectID: p.Project.ID, Seq: i + 1, Status: "completed", OutputVideoID: &videos[i+3].ID, PlanJSON: fmt.Sprintf(`{"sources":[{"video_id":%d}]}`, videos[i].ID)}
	}
	if err := database.DB.Create(&items).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Delete(&videos[0]).Error; err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		rec := doWebReq(t, web, "POST", fmt.Sprintf("%sprojects/%d/version-group", editAPI, p.Project.ID), "127.0.0.1:1234", nil, nil, nil)
		if rec.Code != 200 || strings.Contains(rec.Body.String(), "private") {
			t.Fatalf("%d %s", rec.Code, rec.Body)
		}
		var result services.EditVersionResult
		decodeTestJSON(t, rec, &result)
		if len(result.Failed) != 2 || result.Linked != 1-i || result.Skipped != i {
			t.Fatal(result)
		}
		for j, f := range result.Failed {
			if f.ItemID != items[j].ID || f.Code != "source_missing" {
				t.Fatal(f)
			}
		}
	}
	var members []uint
	if err := database.DB.Model(&models.VideoVersionMember{}).Order("video_id").Pluck("video_id", &members).Error; err != nil || len(members) != 2 || members[0] != videos[2].ID || members[1] != videos[5].ID {
		t.Fatal(members, err)
	}
}

func TestVideoEditStudioHTTPHDTitle(t *testing.T) {
	h := newIOSTestHarness(t)
	web := h.server.WebHandler(newWebTestFS())
	hd := models.Video{Name: "HD.mp4", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "HD.mp4"), DisplayTitle: "蓝光版：" + h.scanDir + "/private.mp4"}
	if err := database.DB.Create(&hd).Error; err != nil {
		t.Fatal(err)
	}
	for _, kind := range []string{"merge", "hd_replace"} {
		body := map[string]any{"kind": kind, "video_ids": []uint{h.video.ID, hd.ID}}
		if rec := doWebReq(t, web, "POST", editAPI+"open-project", "127.0.0.1:1", body, nil, nil); rec.Code != 200 {
			t.Fatalf("%d %s", rec.Code, rec.Body)
		}
	}
	rec := doWebReq(t, web, "GET", editAPI+"projects", "127.0.0.1:1", nil, nil, nil)
	if rec.Code != 200 || strings.Contains(rec.Body.String(), h.scanDir) {
		t.Fatalf("%d %s", rec.Code, rec.Body)
	}
	var body struct {
		Projects []map[string]any `json:"projects"`
	}
	decodeTestJSON(t, rec, &body)
	if len(body.Projects) != 2 {
		t.Fatal(body.Projects)
	}
	title, _ := body.Projects[0]["hd_title"].(string)
	if !strings.HasPrefix(title, "蓝光版") || strings.Contains(title, "private.mp4") {
		t.Fatal(body.Projects[0])
	}
	if _, ok := body.Projects[1]["hd_title"]; ok {
		t.Fatal(body.Projects[1])
	}
}
