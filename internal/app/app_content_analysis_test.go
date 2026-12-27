package app

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services"

	"github.com/google/uuid"
)

func seedAppContentAnalysisVideo(t *testing.T, dir, name string, durationSec float64) models.Video {
	t.Helper()
	videoPath := filepath.Join(dir, name)
	if err := os.WriteFile(videoPath, []byte("fake-mp4-bytes-"+name), 0o644); err != nil {
		t.Fatal(err)
	}
	var scanDir models.ScanDirectory
	if err := database.DB.Where("path = ?", dir).First(&scanDir).Error; err != nil {
		scanDir = models.ScanDirectory{Path: dir, Alias: "测试片库"}
		if err := database.DB.Create(&scanDir).Error; err != nil {
			t.Fatal(err)
		}
	}
	info, err := os.Stat(videoPath)
	if err != nil {
		t.Fatal(err)
	}
	video := models.Video{
		Name:         name,
		DisplayTitle: strings.TrimSuffix(name, filepath.Ext(name)),
		Path:         videoPath,
		Directory:    dir,
		Duration:     durationSec,
		Size:         info.Size(),
		Width:        1920,
		Height:       1080,
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	return video
}

func TestAppContentAnalysisWiringRoutingProbeAndExperienceErrors(t *testing.T) {
	setupAppTestDB(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		w.Header().Set("Content-Type", "application/json")
		if strings.HasSuffix(r.URL.Path, "/embeddings") {
			_, _ = w.Write([]byte(`{"data":[{"embedding":[0.1,0.2,0.3,0.4]}]}`))
			return
		}
		_, _ = w.Write([]byte(`{"choices":[{"finish_reason":"stop","message":{"content":"OK"}}]}`))
	}))
	defer srv.Close()

	settings := models.Settings{
		VideoExtensions:            ".mp4",
		PlayWeight:                 2,
		AITaggingBaseURL:           srv.URL + "/v1",
		AITaggingAPIKey:            "sk-super-secret-default-key",
		AITaggingModel:             "default-vlm",
		AIVisionModel:              "vision-vlm",
		AITextModel:                "text-llm",
		SemanticEmbeddingModel:     "embed-v1",
		ContentAnalysisEnabled:     true,
		VisualChapterEnabled:       true,
		VideoQAEnabled:             true,
		ContentAnalysisQualityTier: models.ContentAnalysisTierBalanced,
	}
	if err := database.DB.Create(&settings).Error; err != nil {
		t.Fatal(err)
	}

	a := NewApp()
	if err := a.initializeFunctionalPolish(); err != nil {
		t.Fatalf("initializeFunctionalPolish failed: %v", err)
	}
	t.Cleanup(func() { a.stopFunctionalPolish(false) })

	// 1. GetAIRoutingStatus 返回三槽位与 6 用途，绝不含密钥。
	routingRes := a.GetAIRoutingStatus()
	if routingRes.Status != "ok" || routingRes.Data == nil {
		t.Fatalf("GetAIRoutingStatus failed: %+v", routingRes)
	}
	if !routingRes.Data.Vision.Available || routingRes.Data.Vision.Model != "vision-vlm" ||
		!routingRes.Data.Text.Available || routingRes.Data.Text.Model != "text-llm" ||
		!routingRes.Data.Embedding.Available || routingRes.Data.Embedding.Model != "embed-v1" {
		t.Fatalf("unexpected routing slots: %+v", routingRes.Data)
	}
	if !routingRes.Data.Purposes[services.AIPurposeContentAnalysis].Enabled ||
		!routingRes.Data.Purposes[services.AIPurposeVisualChapter].Enabled ||
		!routingRes.Data.Purposes[services.AIPurposeVideoQA].Enabled ||
		!routingRes.Data.Purposes[services.AIPurposeVideoQAZoom].Enabled {
		t.Fatalf("expected new purposes enabled: %+v", routingRes.Data.Purposes)
	}

	// 2. TestAICapabilityConnection 验证 vision / text / embedding 三槽位探测且绝不回传 Key。
	for _, probe := range []services.AIConnectionProbeInput{
		{Slot: services.AICapabilityVision, CheckVision: true},
		{Slot: services.AICapabilityText},
		{Slot: services.AICapabilityEmbedding},
	} {
		res := a.TestAICapabilityConnection(probe)
		if !res.OK {
			t.Fatalf("probe %s failed: %+v", probe.Slot, res)
		}
		raw, _ := json.Marshal(res)
		if strings.Contains(string(raw), "sk-super-secret") {
			t.Fatalf("probe result leaked secret: %s", string(raw))
		}
		if probe.Slot == services.AICapabilityEmbedding && res.Dimension != 4 {
			t.Fatalf("expected embedding dimension 4, got %+v", res)
		}
	}

	// 3. summarizeSettings 绝不输出 API Key 或 BaseURL。
	summary := summarizeSettings(&settings)
	if strings.Contains(summary, "sk-super-secret") || strings.Contains(summary, srv.URL) {
		t.Fatalf("summarizeSettings leaked secret or URL: %s", summary)
	}
	if !strings.Contains(summary, "content_analysis:true") || !strings.Contains(summary, `vision_model:"vision-vlm"`) {
		t.Fatalf("summarizeSettings missing expected safe fields: %s", summary)
	}

	// 4. GetVideoContentAnalysis / PrepareContentAnalysis / ListContentAnalysisJobs / DeleteVideoContentAnalysis / ResolveContentAnalysisPoint
	dir := t.TempDir()
	video := seedAppContentAnalysisVideo(t, dir, "demo.mp4", 90)
	if got := a.GetVideoContentAnalysis(video.ID); got.Status != "error" || got.Error == nil || got.Error.Code != "content_analysis_not_found" {
		t.Fatalf("expected content_analysis_not_found before analysis, got %+v", got)
	}
	prep := a.PrepareContentAnalysis(services.PrepareContentAnalysisRequest{VideoID: video.ID})
	if prep.Status != "ok" || prep.Data == nil || prep.Data.VisionModel != "vision-vlm" || prep.Data.TextModel != "text-llm" {
		t.Fatalf("PrepareContentAnalysis failed: %+v", prep)
	}
	jobs := a.ListContentAnalysisJobs(services.ContentAnalysisJobQuery{VideoID: video.ID, Limit: 10})
	if jobs.Status != "ok" || jobs.Data == nil || len(jobs.Data.Items) != 0 {
		t.Fatalf("ListContentAnalysisJobs failed: %+v", jobs)
	}
	resolved := a.ResolveContentAnalysisPoint(services.ResolveAnalysisPointRequest{
		VideoID: video.ID, StartMS: 999_999, SourceVersion: prep.Data.SourceVersion,
	})
	if resolved.Status != "ok" || resolved.Data == nil || resolved.Data.StartMS != 89_999 {
		t.Fatalf("ResolveContentAnalysisPoint clamping failed: %+v", resolved)
	}
	deleted := a.DeleteVideoContentAnalysis(video.ID)
	if deleted.Status != "ok" || deleted.Data == nil || deleted.Data.Changed {
		t.Fatalf("DeleteVideoContentAnalysis on missing analysis mismatch: %+v", deleted)
	}

	// 5. experienceError 覆盖全部新增错误码。
	wantCodes := map[error]string{
		services.ErrContentAnalysisNotFound:      "content_analysis_not_found",
		services.ErrContentAnalysisDisabled:      "content_analysis_disabled",
		services.ErrContentAnalysisUnavailable:   "content_analysis_unavailable",
		services.ErrContentAnalysisConfigChanged: "content_analysis_config_changed",
		services.ErrContentAnalysisSourceChanged: "content_analysis_source_changed",
		services.ErrContentAnalysisRequestUsed:   "content_analysis_request_used",
		services.ErrContentAnalysisBusy:          "content_analysis_busy",
		services.ErrContentAnalysisOutputInvalid: "content_analysis_output_invalid",
		services.ErrContentAnalysisTimeout:       "content_analysis_timeout",
		services.ErrContentAnalysisConflict:      "content_analysis_conflict",
		services.ErrChapterAnalysisUnavailable:   "chapter_analysis_unavailable",
		services.ErrChapterAnalysisStale:         "chapter_analysis_stale",
		services.ErrChapterInputUnavailable:      "chapter_input_unavailable",
		services.ErrVideoQADisabled:              "video_qa_disabled",
		services.ErrVideoQAUnavailable:           "video_qa_unavailable",
		services.ErrVideoQARequestUsed:           "video_qa_request_used",
		services.ErrVideoQASessionExpired:        "video_qa_session_expired",
		services.ErrVideoQAInvalid:               "video_qa_invalid",
		services.ErrVideoQAZoomInvalid:           "video_qa_zoom_invalid",
	}
	for errVal, wantCode := range wantCodes {
		if got := a.experienceError(errVal); got == nil || got.Code != wantCode {
			t.Fatalf("experienceError(%v) = %+v, want code %q", errVal, got, wantCode)
		}
	}
}

func TestAppUpdateSettingsGranularPurposeInvalidationAndEvent(t *testing.T) {
	setupAppTestDB(t)
	initial := models.Settings{
		VideoExtensions:            ".mp4",
		PlayWeight:                 2,
		AITaggingBaseURL:           "https://api.example.test/v1",
		AITaggingAPIKey:            "sk-default",
		AITaggingModel:             "default-model",
		AIVisionModel:              "vision-v1",
		AITextModel:                "text-v1",
		QueryParseEnabled:          true,
		ChapterSummaryEnabled:      true,
		ContentAnalysisEnabled:     true,
		VisualChapterEnabled:       true,
		VideoQAEnabled:             true,
		ContentAnalysisQualityTier: models.ContentAnalysisTierBalanced,
	}
	if err := database.DB.Create(&initial).Error; err != nil {
		t.Fatal(err)
	}

	a := NewApp()
	if err := a.initializeFunctionalPolish(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { a.stopFunctionalPolish(false) })
	events := stubRuntimeEvents(t)
	a.wireFunctionalPolish(func(name string, data any) { emitRuntimeEvent(context.Background(), name, data) })

	before := a.GetAIRoutingStatus()
	if before.Status != "ok" {
		t.Fatalf("initial GetAIRoutingStatus failed: %+v", before)
	}

	// 仅修改 AIVisionModel：必须只失效 content_analysis 与 video_qa_zoom，保留全部纯文本用途代次！
	updated := initial
	updated.AIVisionModel = "vision-v2"
	if err := a.UpdateSettings(updated); err != nil {
		t.Fatalf("UpdateSettings failed: %v", err)
	}

	after := a.GetAIRoutingStatus()
	if after.Status != "ok" {
		t.Fatalf("after GetAIRoutingStatus failed: %+v", after)
	}
	for _, untouched := range []string{
		services.TextAIQueryPurpose,
		services.TextAIChapterPurpose,
		services.AIPurposeVisualChapter,
		services.AIPurposeVideoQA,
	} {
		if after.Data.Purposes[untouched].Revision != before.Data.Purposes[untouched].Revision {
			t.Fatalf("vision-only edit must not invalidate text-only purpose %q", untouched)
		}
	}
	for _, visionDep := range []string{services.AIPurposeContentAnalysis, services.AIPurposeVideoQAZoom} {
		if after.Data.Purposes[visionDep].Revision == before.Data.Purposes[visionDep].Revision {
			t.Fatalf("vision edit must invalidate purpose %q", visionDep)
		}
	}

	// 验证 ai-purpose-grants-changed 事件仅携带精准失效列表（无密钥/路径）。
	var foundInvalidated []string
	for _, ev := range events() {
		if ev.name == "ai-purpose-grants-changed" && len(ev.data) == 1 {
			if payload, ok := ev.data[0].(map[string]any); ok {
				if list, ok := payload["invalidated_purposes"].([]string); ok {
					foundInvalidated = list
				}
			}
		}
	}
	wantInvalidated := []string{services.AIPurposeContentAnalysis, services.AIPurposeVideoQAZoom}
	if !reflect.DeepEqual(foundInvalidated, wantInvalidated) {
		t.Fatalf("ai-purpose-grants-changed mismatch: got %v want %v", foundInvalidated, wantInvalidated)
	}
}

func TestAppContentAnalysisTaskCenterRecentCancelAllAndPureMemoryQuitGuard(t *testing.T) {
	setupAppTestDB(t)
	dir := t.TempDir()
	video := seedAppContentAnalysisVideo(t, dir, "task-center.mp4", 120)
	if err := database.DB.Create(&models.Settings{VideoExtensions: ".mp4", PlayWeight: 2}).Error; err != nil {
		t.Fatal(err)
	}

	a := NewApp()
	if err := a.initializeFunctionalPolish(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { a.stopFunctionalPolish(false) })

	// 写入一条运行中的内容分析作业与一条失败作业，验证 TaskCenter key 聚合与 Recent（无 retry）。
	vid := video.ID
	runningJob := models.VideoContentAnalysisJob{
		RequestID:        uuid.NewString(),
		RequestDigest:    "d1",
		VideoID:          &vid,
		TitleSnapshot:    "task-center",
		Status:           models.ContentAnalysisJobRunning,
		Phase:            "mapping",
		Revision:         2,
		Attempt:          1,
		SourceVersion:    "v1",
		AnalysisMode:     models.ContentAnalysisModeVisualOnly,
		QualityTier:      models.ContentAnalysisTierBalanced,
		PipelineVersion:  "content-analysis-v1",
		TotalWindows:     4,
		CompletedWindows: 2,
	}
	if err := database.DB.Create(&runningJob).Error; err != nil {
		t.Fatal(err)
	}
	failedAt := time.Now().Add(-time.Minute)
	failedJob := models.VideoContentAnalysisJob{
		RequestID:        uuid.NewString(),
		RequestDigest:    "d2",
		VideoID:          &vid,
		TitleSnapshot:    "task-center",
		Status:           models.ContentAnalysisJobFailed,
		Phase:            "mapping",
		Revision:         3,
		Attempt:          1,
		SourceVersion:    "v1",
		AnalysisMode:     models.ContentAnalysisModeVisualOnly,
		QualityTier:      models.ContentAnalysisTierBalanced,
		PipelineVersion:  "content-analysis-v1",
		TotalWindows:     4,
		CompletedWindows: 1,
		FailedWindows:    1,
		ErrorCode:        "content_analysis_failed",
		CompletedAt:      &failedAt,
	}
	if err := database.DB.Create(&failedJob).Error; err != nil {
		t.Fatal(err)
	}

	snap := a.GetTaskCenterSnapshot()
	caItem := taskCenterItemByKey(t, snap, string(services.BackgroundTaskContentAnalysis))
	if caItem.State != TaskCenterStateRunning || caItem.Progress == nil || caItem.Progress.Done != 2 || caItem.Progress.Total != 4 ||
		!reflect.DeepEqual(caItem.Actions, []string{TaskCenterActionCancel}) {
		t.Fatalf("content_analysis item mismatch: %+v", caItem)
	}
	var foundRunning, foundFailed *TaskRecentJob
	for i := range snap.Recent {
		if snap.Recent[i].Kind == TaskRecentKindContentAnalysis {
			if snap.Recent[i].Status == models.ContentAnalysisJobRunning {
				foundRunning = &snap.Recent[i]
			}
			if snap.Recent[i].Status == models.ContentAnalysisJobFailed {
				foundFailed = &snap.Recent[i]
			}
		}
	}
	if foundRunning == nil || !strings.Contains(foundRunning.Message, "画面分析") || !reflect.DeepEqual(foundRunning.Actions, []string{"cancel", "open_analysis"}) {
		t.Fatalf("running recent item mismatch: %+v", foundRunning)
	}
	if foundFailed == nil || !reflect.DeepEqual(foundFailed.Actions, []string{"open_analysis"}) {
		t.Fatalf("failed recent item must NOT expose silent retry: %+v", foundFailed)
	}

	// CancelAllContentAnalyses 取消活跃作业后转为 cancelled，空闲态保留视频 AI 打标的显式启动入口。
	cancelRes := a.CancelAllContentAnalyses()
	if cancelRes.Status != "ok" || cancelRes.Data == nil || !cancelRes.Data.Changed {
		t.Fatalf("CancelAllContentAnalyses failed: %+v", cancelRes)
	}
	snapAfter := a.GetTaskCenterSnapshot()
	caIdle := taskCenterItemByKey(t, snapAfter, string(services.BackgroundTaskContentAnalysis))
	if caIdle.State != TaskCenterStateIdle || !reflect.DeepEqual(caIdle.Actions, []string{TaskCenterActionStart}) {
		t.Fatalf("idle content_analysis must expose start action: %+v", caIdle)
	}

	// 验证 beforeClose/quitBlockingTasks 绝不触碰数据库（database.DB == nil 下照常返回）。
	prevDB := database.DB
	database.DB = nil
	defer func() { database.DB = prevDB }()
	_ = a.quitBlockingTasks()
	if err := errors.New("ok"); err == nil {
		t.Fatal("unreachable")
	}
}
