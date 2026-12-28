package app

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func TestGovernanceCleanupProjection(t *testing.T) {
	const dir = "/private/library/Movies"
	video := func(id uint, size int64) models.Video {
		name := fmt.Sprintf("movie-%d.mp4", id)
		return models.Video{ID: id, Name: name, Directory: dir, Path: filepath.Join(dir, name), Size: size, Duration: 120, Width: 1920, Height: 1080}
	}
	full, clip, short, low := video(1, 5000), video(6, 400), video(7, 200), video(8, 300)
	full.DisplayTitle, clip.Duration, short.Duration, low.Width, low.Height = "Film", 12, 3, 320, 240
	d := desktopVideoCleanupStatus(&services.CleanupStatus{
		Completed: true, Stale: true, Progress: services.CleanupProgress{Stage: "done", Current: 8, Total: 8, Path: full.Path},
		Analysis: &services.CleanupAnalysis{
			DuplicateGroups:     []services.CleanupDuplicateGroup{{Original: full, Candidates: []models.Video{video(2, 5000)}}},
			NearDuplicateGroups: []services.CleanupDuplicateGroup{{Original: full, Candidates: []models.Video{video(3, 900), video(4, 800)}}},
			SameSourceGroups:    []services.CleanupSameSourceGroup{{RelationID: 41, Preferred: full, Alternative: video(5, 600), EstimatedSavings: 600}},
			ClipGroups:          []services.CleanupClipGroup{{Full: full, Clip: clip, MatchRate: .96, OffsetSeconds: 12, EstimatedSavings: 400}},
			LowDuration:         []models.Video{short}, LowResolution: []models.Video{low},
			Thresholds:     services.CleanupThresholds{ShortSeconds: 5, LowWidth: 480, LowHeight: 320},
			Curation:       map[uint]services.CleanupCuration{1: {Favorite: true, Liked: true, Subtitle: true, Progress: true}},
			StaleHashCount: 2, StaleFrameHashCount: 3, SkippedUnavailable: 1,
		},
	})
	if !d.Completed || !d.Stale || d.TotalGroups != 6 || d.TotalSavingsBytes != 8200 || d.StaleHashCount != 2 || d.StaleFrameHashCount != 3 || d.SkippedUnavailable != 1 {
		t.Fatalf("video totals: %+v", d)
	}
	for i, key := range []string{"v_exact:1", "v_near:1", "v_same:41", "v_clip:1:6", "v_short:7", "v_low:8"} {
		g := d.Groups[i]
		if g.GroupKey != key || g.DefaultSelectCandidates != (i < 3) || g.CanMergeMetadata != (i < 4) ||
			g.SkipPlaybackAndSubtitleOnMerge != (i == 3) || (g.Keeper != nil) != (i < 4) || g.Candidates[0].CurationBadges == nil {
			t.Fatalf("group %s: %+v", key, g)
		}
	}
	k := d.Groups[0].Keeper
	if k.Title != "Film" || k.FolderName != "Movies" || k.ThumbPath != "/api/ios/v1/thumb/video/1" || k.CurationScore != 4 ||
		!slices.Equal(k.CurationBadges, []string{"收藏", "点赞", "字幕", "观看进度"}) ||
		d.Groups[1].DismissKind != "video_near_group" || d.Groups[1].EstimatedSavings != 1700 ||
		d.Groups[3].Reason != "匹配完整片 96%（起点 12s）" || d.Groups[4].Reason != "时长低于 5 秒" ||
		d.Groups[4].DismissCategory != "short" || d.Groups[5].DismissKind != "video_single" || d.Groups[5].Reason != "分辨率低于 480×320" {
		t.Fatalf("unexpected video groups: %+v", d.Groups)
	}

	original := services.ImageCleanupMember{Image: models.Image{ID: 11, Name: "photo.jpg", Path: dir + "/photo.jpg", Directory: dir, Format: "jpg", Size: 700},
		Curation: services.ImageCleanupCuration{Rating: true, Tags: true}}
	exact := services.ImageCleanupMember{Image: models.Image{ID: 12, Name: "copy.jpg", Directory: dir, Size: 690}, FileSize: 700}
	near := services.ImageCleanupMember{Image: models.Image{ID: 13, Name: "similar.jpg", Directory: dir, Size: 500}}
	img := desktopImageCleanupStatus(&services.ImageCleanupStatus{
		Completed: true, Progress: services.ImageCleanupProgress{Path: original.Path},
		Analysis: &services.ImageCleanupAnalysis{
			DuplicateGroups:     []services.ImageCleanupDuplicateGroup{{Original: original, Candidates: []services.ImageCleanupMember{exact}}},
			NearDuplicateGroups: []services.ImageCleanupDuplicateGroup{{Original: original, Candidates: []services.ImageCleanupMember{near}}},
		},
	})
	if img.TotalGroups != 2 || img.TotalSavingsBytes != 1200 || img.Groups[0].GroupKey != "i_exact:11" ||
		img.Groups[0].Candidates[0].Size != 700 || img.Groups[1].GroupKey != "i_near:11" || img.Groups[1].DismissKind != "image_near_group" {
		t.Fatalf("image groups: %+v", img)
	}
	for _, g := range img.Groups {
		if !g.DefaultSelectCandidates || !g.CanMergeMetadata || !g.SkipPlaybackAndSubtitleOnMerge ||
			g.Keeper.ThumbPath != "/api/ios/v1/thumb/image/11" || !slices.Equal(g.Keeper.CurationBadges, []string{"评分", "标签"}) {
			t.Fatalf("image group: %+v", g)
		}
	}
	failed := desktopVideoCleanupStatus(&services.CleanupStatus{
		Error:    "open " + full.Path + ": permission denied",
		Progress: services.CleanupProgress{Stage: "done", Message: "分析失败：open " + full.Path + ": permission denied"},
	})
	raw, err := json.Marshal([]desktopCleanupScopeStatusDTO{d, img, failed})
	if err != nil || bytes.Contains(raw, []byte("/private/")) || bytes.Contains(raw, []byte(`"path":`)) {
		t.Fatalf("cleanup path exposure: %s (%v)", raw, err)
	}
}

func TestGovernanceCleanupExecute(t *testing.T) {
	h := newIOSTestHarness(t)
	keeper := models.Video{Name: "full.mp4", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "full.mp4"), Duration: 600, Size: 5000}
	if err := database.DB.Create(&keeper).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&h.video).Updates(map[string]any{"is_liked": true, "watch_position_seconds": 45}).Error; err != nil {
		t.Fatal(err)
	}
	_, events, unsubscribe := services.AddMediaStateSubscriber()
	defer unsubscribe()
	trashCalls := 0
	defer services.SetSystemTrashHooksForTest(func(string) (string, error) {
		trashCalls++
		return "", services.ErrTrashUnsupportedVolume
	}, nil)()
	const endpoint = "/api/ios/v1/cleanup/execute"
	merge := map[string]any{"keeper_id": keeper.ID, "source_ids": []uint{h.video.ID}, "skip_playback_state": true, "skip_subtitle": true}
	body := map[string]any{
		"kind": "video", "delete_file": true, "delete_ids": []uint{h.video.ID, h.video.ID},
		"merges": []any{merge, map[string]any{"keeper_id": keeper.ID, "source_ids": []uint{keeper.ID}}},
	}
	rec := h.do(http.MethodPost, endpoint, body, nil)
	if rec.Code != 400 || !strings.Contains(rec.Body.String(), `"code":"merge_failed"`) || trashCalls != 0 {
		t.Fatalf("merge failure did not stop deletion: %d %s calls=%d", rec.Code, rec.Body, trashCalls)
	}
	if err := database.DB.First(&models.Video{}, h.video.ID).Error; err != nil {
		t.Fatalf("source deleted after merge failure: %v", err)
	}
	if data, err := os.ReadFile(h.video.Path); err != nil || !bytes.Equal(data, h.videoRaw) {
		t.Fatalf("source file changed: %v", err)
	}
	if err := database.DB.First(&keeper, keeper.ID).Error; err != nil || !keeper.IsLiked || keeper.WatchPositionSeconds != 0 {
		t.Fatalf("first merge should persist without playback: %+v %v", keeper, err)
	}
	if _, err := os.Stat(filepath.Join(h.scanDir, "full.srt")); !os.IsNotExist(err) {
		t.Fatalf("clip subtitle copied: %v", err)
	}
	body["merges"] = []any{merge}
	rec = h.do(http.MethodPost, endpoint, body, nil)
	var result struct {
		OK          bool   `json:"ok"`
		Merged      int    `json:"merged_groups"`
		Requested   int    `json:"requested"`
		Succeeded   int    `json:"succeeded"`
		Failed      int    `json:"failed"`
		Unsupported []uint `json:"trash_unsupported_ids"`
		BatchID     string `json:"batch_id"`
	}
	decodeTestJSON(t, rec, &result)
	if rec.Code != 200 || !result.OK || result.Merged != 1 || result.Requested != 1 || result.Failed != 1 ||
		!slices.Equal(result.Unsupported, []uint{h.video.ID}) || len(events) != 0 {
		t.Fatalf("trash unsupported: %d %s", rec.Code, rec.Body)
	}
	body["delete_file"] = false
	rec = h.do(http.MethodPost, endpoint, body, nil)
	decodeTestJSON(t, rec, &result)
	if rec.Code != 200 || result.Requested != 1 || result.Succeeded != 1 || result.Failed != 0 || result.BatchID == "" ||
		result.Unsupported == nil || len(result.Unsupported) != 0 || len(events) != 1 {
		t.Fatalf("record-only delete: %d %s events=%d", rec.Code, rec.Body, len(events))
	}
	if e := <-events; e.Kind != "video" || e.Action != "delete" || e.Source != "ios" || !slices.Equal(e.RemovedIDs, []uint{h.video.ID}) {
		t.Fatal(e)
	}
}

func TestGovernanceImageCleanupExecute(t *testing.T) {
	h := newIOSTestHarness(t)
	keeper := models.Image{Name: "keeper.png", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "keeper.png"), Format: "png"}
	source := models.Image{Name: "source.png", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "source.png"), Format: "png", IsLiked: true}
	for _, img := range []*models.Image{&keeper, &source} {
		if err := database.DB.Create(img).Error; err != nil {
			t.Fatal(err)
		}
	}
	_, events, unsubscribe := services.AddMediaStateSubscriber()
	defer unsubscribe()
	rec := doWebReq(t, h.server.WebHandler(newWebTestFS()), http.MethodPost, iosAPIPrefix+"cleanup/execute", "127.0.0.1:51234", map[string]any{
		"kind": "image", "delete_file": false, "delete_ids": []uint{source.ID, source.ID},
		"merges": []any{map[string]any{"keeper_id": keeper.ID, "source_ids": []uint{source.ID}}},
	}, nil, nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"succeeded":1`) || len(events) != 1 {
		t.Fatalf("image cleanup: %d %s events=%d", rec.Code, rec.Body, len(events))
	}
	if e := <-events; e.Kind != "image" || e.Action != "delete" || !slices.Equal(e.RemovedIDs, []uint{source.ID}) {
		t.Fatal(e)
	}
	if err := database.DB.First(&keeper, keeper.ID).Error; err != nil || !keeper.IsLiked {
		t.Fatalf("image merge: %+v %v", keeper, err)
	}
}

func TestGovernanceInboxImageTags(t *testing.T) {
	h := newIOSTestHarness(t)
	h.app.resetImageAITaggingService()
	tag := models.Tag{Name: "Travel"}
	img := models.Image{Name: "trip.jpg", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "trip.jpg"), Format: "jpg"}
	deleted := models.Image{Name: "old.jpg", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "old.jpg"), Format: "jpg"}
	for _, row := range []any{&tag, &img, &deleted} {
		if err := database.DB.Create(row).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := database.DB.Delete(&deleted).Error; err != nil {
		t.Fatal(err)
	}
	videoTag := models.AITagCandidate{VideoID: h.video.ID, SuggestedName: tag.Name, NormalizedName: "travel", MatchedTagID: &tag.ID,
		CandidateKind: models.AITagCandidateKindExisting, Confidence: models.AITagConfidenceHigh, Status: models.AITagCandidateStatusPending}
	if err := database.DB.Create(&videoTag).Error; err != nil {
		t.Fatal(err)
	}
	candidates := []models.ImageAITagCandidate{
		{ImageID: img.ID, SuggestedName: tag.Name, NormalizedName: "travel", MatchedTagID: &tag.ID, Confidence: models.AITagConfidenceHigh, Reasoning: "mountains", SourceSummary: "photo"},
		{ImageID: img.ID, SuggestedName: "Beach", NormalizedName: "beach", Confidence: models.AITagConfidenceLow},
		{ImageID: deleted.ID, SuggestedName: "River", NormalizedName: "river", Confidence: models.AITagConfidenceLow},
	}
	if err := database.DB.Create(&candidates).Error; err != nil {
		t.Fatal(err)
	}
	const inbox = "/api/ios/v1/inbox"
	rec := h.do(http.MethodGet, inbox, nil, nil)
	var page struct {
		Items []desktopInboxImageAITagItem `json:"pending_image_ai_tags"`
		Video int64                        `json:"video_pending_total"`
		Image int64                        `json:"image_pending_total"`
		Total int64                        `json:"pending_total"`
	}
	decodeTestJSON(t, rec, &page)
	if rec.Code != 200 || page.Video != 1 || page.Image != 2 || page.Total != 3 || len(page.Items) != 2 || strings.Contains(rec.Body.String(), h.scanDir) {
		t.Fatalf("inbox: %d %s", rec.Code, rec.Body)
	}
	if item := page.Items[1]; item.ImageName != img.Name || item.ImageID != img.ID || item.MatchedTagID == nil || *item.MatchedTagID != tag.ID ||
		item.ThumbPath != fmt.Sprintf("/api/ios/v1/thumb/image/%d", img.ID) || item.CreatedAt == "" || item.Reasoning != "mountains" || item.SourceSummary != "photo" {
		t.Fatalf("image candidate: %+v", item)
	}
	_, events, unsubscribe := services.AddMediaStateSubscriber()
	defer unsubscribe()
	missing := candidates[2].ID + 1
	for _, body := range []map[string]any{
		{"kind": "image", "action": "approve_batch", "candidate_ids": []uint{missing, candidates[0].ID}},
		{"kind": "image", "action": "reject", "candidate_id": candidates[1].ID},
	} {
		rec = h.do(http.MethodPost, inbox+"/ai-tags", body, nil)
		if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"processed":1`) {
			t.Fatalf("image review: %d %s", rec.Code, rec.Body)
		}
	}
	rec = h.do(http.MethodPost, inbox+"/ai-tags", map[string]any{"kind": "image", "action": "approve", "candidate_id": missing}, nil)
	if rec.Code != 404 || len(events) != 1 {
		t.Fatalf("missing candidate: %d %s events=%d", rec.Code, rec.Body, len(events))
	}
	if e := <-events; e.Kind != "image" || e.Action != "tag" || e.Source != "ios" || !slices.Equal(e.IDs, []uint{img.ID}) {
		t.Fatal(e)
	}
	rec = h.do(http.MethodGet, inbox, nil, nil)
	decodeTestJSON(t, rec, &page)
	if page.Items == nil || len(page.Items) != 0 || page.Total != 1 || page.Video != 1 || page.Image != 0 {
		t.Fatalf("reviewed inbox: %s", rec.Body)
	}
}

func TestGovernanceRoutesAndTasks(t *testing.T) {
	h := newIOSTestHarness(t)
	for _, route := range []string{
		"cleanup/status", "cleanup/start", "cleanup/cancel", "cleanup/dismiss", "cleanup/execute",
		"images/lossless/status", "images/lossless/preview", "images/lossless/start", "images/lossless/cancel", "images/lossless/single",
	} {
		method := http.MethodGet
		if strings.HasSuffix(route, "/status") {
			method = http.MethodPost
		}
		if rec := h.do(method, iosAPIPrefix+route, nil, nil); rec.Code != 405 {
			t.Fatalf("%s %s: %d %s", method, route, rec.Code, rec.Body)
		}
	}
	rec := doWebReq(t, h.server.WebHandler(newWebTestFS()), http.MethodGet, iosAPIPrefix+"cleanup/status", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != 200 || strings.Count(rec.Body.String(), `"groups":[]`) != 2 {
		t.Fatalf("empty status: %d %s", rec.Code, rec.Body)
	}
	for _, key := range []string{"cleanup", "video_cleanup", "image_cleanup"} {
		rec = h.do(http.MethodPost, iosAPIPrefix+"tasks/action", map[string]string{"action": "cancel", "task_key": key}, nil)
		if rec.Code != 400 || !strings.Contains(rec.Body.String(), `"code":"cancel_failed"`) {
			t.Fatalf("idle %s: %d %s", key, rec.Code, rec.Body)
		}
	}
	rec = h.do(http.MethodPost, iosAPIPrefix+"tasks/action", map[string]string{"action": "cancel", "task_key": "image_jxl"}, nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"cancelled":true`) {
		t.Fatalf("cancel JXL: %d %s", rec.Code, rec.Body)
	}
	rec = h.do(http.MethodPost, iosAPIPrefix+"tasks/action", map[string]string{"action": "image_phash"}, nil)
	h.app.imagePHashBackfill.StopAndWait()
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"running":true`) {
		t.Fatalf("start image hash: %d %s", rec.Code, rec.Body)
	}
	if err := database.DB.Model(&h.video).Update("duration", 3).Error; err != nil {
		t.Fatal(err)
	}
	done := make(chan struct{}, 1)
	h.app.backgroundTasks.SetOnChange(func(running []string) {
		if len(running) == 0 {
			done <- struct{}{}
		}
	})
	for _, kind := range []string{"video", "image"} {
		rec = h.do(http.MethodPost, iosAPIPrefix+"cleanup/start", map[string]string{"kind": kind}, nil)
		var status struct {
			OK    bool                         `json:"ok"`
			Video desktopCleanupScopeStatusDTO `json:"video"`
			Image desktopCleanupScopeStatusDTO `json:"image"`
		}
		decodeTestJSON(t, rec, &status)
		if rec.Code != 200 || !status.OK || status.Video.Running != (kind == "video") || status.Image.Running != (kind == "image") {
			t.Fatalf("start %s: %d %s", kind, rec.Code, rec.Body)
		}
		select {
		case <-done:
		case <-time.After(5 * time.Second):
			t.Fatalf("%s cleanup did not finish", kind)
		}
	}
	if status := h.app.GetCleanupStatus(); status.Analysis == nil || len(status.Analysis.LowDuration) != 1 {
		t.Fatalf("expected one short video: %+v", status)
	}
	rec = h.do(http.MethodPost, iosAPIPrefix+"cleanup/dismiss", map[string]any{
		"dismiss_kind": "video_single", "ids": []uint{h.video.ID}, "category": "short",
	}, nil)
	if rec.Code != 200 || !h.app.GetCleanupStatus().Stale {
		t.Fatalf("dismiss and invalidate: %d %s", rec.Code, rec.Body)
	}
	for _, body := range []map[string]any{{"kind": "image"}, {"kind": "unknown", "delete_ids": []uint{h.video.ID}}} {
		rec = h.do(http.MethodPost, iosAPIPrefix+"cleanup/execute", body, nil)
		if rec.Code != 400 {
			t.Fatalf("invalid delete: %d %s", rec.Code, rec.Body)
		}
	}
}

func TestGovernanceLosslessPreviewAndActions(t *testing.T) {
	h := newIOSTestHarness(t)
	const prefix = "/api/ios/v1/images/lossless/"
	img := models.Image{Name: "photo.jpg", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "photo.jpg"), Format: "jpg", Size: 2048}
	if err := database.DB.Create(&img).Error; err != nil {
		t.Fatal(err)
	}
	rec := h.do(http.MethodGet, prefix+"status", nil, nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"jxl":{`) {
		t.Fatalf("JXL status: %d %s", rec.Code, rec.Body)
	}
	rec = h.do(http.MethodPost, prefix+"preview", map[string]any{"image_ids": []uint{img.ID}}, nil)
	var preview services.ImageJXLPreviewResult
	decodeTestJSON(t, rec, &preview)
	if rec.Code != 200 || preview.CandidateCount != 1 || len(preview.Directories) != 1 ||
		preview.Directories[0].Directory != h.scanDir || preview.Directories[0].Name != filepath.Base(h.scanDir) {
		t.Fatalf("JXL preview: %d %s", rec.Code, rec.Body)
	}
	rec = h.do(http.MethodPost, prefix+"cancel", nil, nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"ok":true`) {
		t.Fatalf("JXL cancel: %d %s", rec.Code, rec.Body)
	}
	for _, action := range []string{"to_jxl", "repair_to_jxl", "restore_jpeg", "optimize_copy"} {
		rec = h.do(http.MethodPost, prefix+"single", map[string]any{"image_id": img.ID + 1, "action": action}, nil)
		if rec.Code != 400 || !strings.Contains(rec.Body.String(), `"code":"lossless_failed"`) {
			t.Fatalf("%s missing image: %d %s", action, rec.Code, rec.Body)
		}
	}
}

func TestGovernanceOptimizeCopy(t *testing.T) {
	h := newIOSTestHarness(t)
	events := stubRuntimeEvents(t)
	h.app.ctx = context.Background()
	if err := database.DB.Create(&models.ImageDirectory{Path: h.scanDir}).Error; err != nil {
		t.Fatal(err)
	}
	var raw bytes.Buffer
	encoder := png.Encoder{CompressionLevel: png.NoCompression}
	if err := encoder.Encode(&raw, image.NewNRGBA(image.Rect(0, 0, 64, 64))); err != nil {
		t.Fatal(err)
	}
	img := models.Image{Name: "photo.png", Directory: h.scanDir, Path: filepath.Join(h.scanDir, "photo.png"), Format: "png", Size: int64(raw.Len()), Width: 64, Height: 64}
	existing := filepath.Join(h.scanDir, "photo.optimized.png")
	for _, path := range []string{img.Path, existing} {
		if err := os.WriteFile(path, raw.Bytes(), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := database.DB.Create(&img).Error; err != nil {
		t.Fatal(err)
	}
	const endpoint = "/api/ios/v1/images/lossless/single"
	rec := h.do(http.MethodPost, endpoint, map[string]any{"image_id": img.ID, "action": "optimize_copy"}, nil)
	var result struct {
		OK        bool   `json:"ok"`
		SavedName string `json:"saved_name"`
		Before    int64  `json:"bytes_before"`
		After     int64  `json:"bytes_after"`
		Saved     int64  `json:"bytes_saved"`
	}
	decodeTestJSON(t, rec, &result)
	if rec.Code != 200 || !result.OK || result.SavedName != "photo.optimized-2.png" ||
		result.Before != img.Size || result.Saved <= 0 || result.Saved != result.Before-result.After {
		t.Fatalf("optimize: %d %s", rec.Code, rec.Body)
	}
	deadline := time.Now().Add(5 * time.Second)
	for !slices.ContainsFunc(events(), func(e recordedEvent) bool { return e.name == "library-media-changed" }) {
		if time.Now().After(deadline) {
			t.Fatal("optimized copy scan did not finish")
		}
		time.Sleep(10 * time.Millisecond)
	}
	for _, path := range []string{img.Path, existing} {
		if data, err := os.ReadFile(path); err != nil || !bytes.Equal(data, raw.Bytes()) {
			t.Fatalf("file overwritten: %s %v", path, err)
		}
	}
	var copyImage models.Image
	if err := database.DB.Where("path = ?", filepath.Join(h.scanDir, result.SavedName)).First(&copyImage).Error; err != nil || copyImage.Size != result.After {
		t.Fatalf("optimized copy missing: %+v %v", copyImage, err)
	}
	rec = h.do(http.MethodPost, endpoint, map[string]any{"image_id": copyImage.ID, "action": "optimize_copy"}, nil)
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"not_smaller":true`) || !strings.Contains(rec.Body.String(), `"bytes_saved":0`) {
		t.Fatalf("already optimized: %d %s", rec.Code, rec.Body)
	}
}
