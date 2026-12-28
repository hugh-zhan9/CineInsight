package services

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"

	"github.com/google/uuid"
)

func seedContentAnalysisVideo(t *testing.T, dir, name string, durationSec float64, srtContent string) models.Video {
	t.Helper()
	videoPath := filepath.Join(dir, name)
	if err := os.WriteFile(videoPath, []byte("synthetic-video-payload-"+name), 0o644); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(videoPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := database.DB.FirstOrCreate(&models.ScanDirectory{}, models.ScanDirectory{Path: dir}).Error; err != nil {
		t.Fatal(err)
	}
	video := models.Video{
		Name:      name,
		Path:      videoPath,
		Directory: dir,
		Size:      info.Size(),
		Duration:  durationSec,
		Width:     1920,
		Height:    1080,
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	if srtContent != "" {
		srtPath := strings.TrimSuffix(videoPath, filepath.Ext(videoPath)) + ".srt"
		if err := os.WriteFile(srtPath, []byte(srtContent), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return video
}

func configureContentAnalysisRouting(t *testing.T, visionURL, textURL string) {
	t.Helper()
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url":            visionURL,
		"ai_vision_api_key":             "secret-vision-key-xyz",
		"ai_vision_model":               "vlm-test",
		"ai_text_base_url":              textURL,
		"ai_text_api_key":               "secret-text-key-xyz",
		"ai_text_model":                 "llm-test",
		"content_analysis_enabled":      true,
		"video_qa_enabled":              true,
		"content_analysis_quality_tier": models.ContentAnalysisTierBalanced,
	}).Error; err != nil {
		t.Fatal(err)
	}
}

func waitContentAnalysisJobDone(t *testing.T, svc *ContentAnalysisService, jobID uint) models.VideoContentAnalysisJob {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		var job models.VideoContentAnalysisJob
		if err := database.DB.First(&job, jobID).Error; err == nil {
			if job.Status != models.ContentAnalysisJobQueued && job.Status != models.ContentAnalysisJobRunning {
				return job
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for job %d", jobID)
	return models.VideoContentAnalysisJob{}
}

func TestContentTimelineCrossWindowNormalizationAndRepClamp(t *testing.T) {
	// 1. 轻度跨窗重叠（4000ms <= 5000ms）应按中点切分，且 RepresentativeMS 严格 < EndMS。
	w0 := windowCheckpointPayload{
		WindowIndex:    0,
		StartMS:        0,
		EndMS:          60_000,
		CellTimestamps: map[int]int64{1: 10_000, 2: 59_999},
		MapOutput: ContentMapOutput{
			SchemaVersion: contentMapSchemaVersion,
			WindowSummary: "第一窗",
			Events: []ContentMapEvent{
				{StartMS: 0, EndMS: 60_000, FrameCells: []int{1, 2}, Title: "段落一", Description: "开场", Importance: 4},
			},
		},
	}
	w1 := windowCheckpointPayload{
		WindowIndex:    1,
		StartMS:        56_000,
		EndMS:          120_000,
		CellTimestamps: map[int]int64{1: 58_000, 2: 120_000},
		MapOutput: ContentMapOutput{
			SchemaVersion: contentMapSchemaVersion,
			WindowSummary: "第二窗",
			Events: []ContentMapEvent{
				{StartMS: 56_000, EndMS: 120_000, FrameCells: []int{1, 2}, Title: "段落二", Description: "结尾", Importance: 3},
			},
		},
	}
	events, err := normalizeMergedTimelineEvents([]windowCheckpointPayload{w0, w1}, 120_000)
	if err != nil {
		t.Fatalf("expected midpoint split for 4000ms overlap, got err=%v", err)
	}
	if len(events) != 2 || events[0].EndMS != 58_000 || events[1].StartMS != 58_000 {
		t.Fatalf("midpoint split wrong: %+v", events)
	}
	for _, ev := range events {
		if ev.RepresentativeMS < ev.StartMS || ev.RepresentativeMS >= ev.EndMS {
			t.Fatalf("RepresentativeMS out of [StartMS, EndMS): %+v", ev)
		}
	}

	// 2. 重度重叠（>5000ms）与包裹式重叠也应由本地确定性切分收敛，绝不因模型时间边界偏差整单作废。
	w1Heavy := w1
	w1Heavy.MapOutput.Events = []ContentMapEvent{{StartMS: 40_000, EndMS: 120_000, FrameCells: []int{1, 2}, Title: "重度重叠", Description: "自动切分", Importance: 3}}
	heavyMerged, err := normalizeMergedTimelineEvents([]windowCheckpointPayload{w0, w1Heavy}, 120_000)
	if err != nil || len(heavyMerged) != 2 || heavyMerged[0].EndMS != 50_000 || heavyMerged[1].StartMS != 50_000 {
		t.Fatalf("overlap > 5s should split deterministically at 50000ms: got=%+v err=%v", heavyMerged, err)
	}

	// 3. 参照 Darwin 宽进严洗策略：包裹文本、额外字段、越界 cell 与 visual_only 幻觉音轨均由本地收敛，仅真正无可用事件/错误 schema 才拒绝。
	validCells := map[int]int64{1: 5000, 2: 15000}
	salvagePayloads := []struct {
		name string
		body string
	}{
		{"extra field ignored", `{"schema_version":"content-map-v1","window_summary":"ok","extra":1,"events":[{"start_ms":0,"end_ms":10000,"frame_cells":[1],"title":"t","description":"d","visual_facts":[],"ocr_texts":[],"audio_cues":[],"importance":3}]}`},
		{"prose wrapper extracted", "模型说明：\n" + `{"schema_version":"content-map-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":10000,"frame_cells":[1],"title":"t","description":"d","visual_facts":[],"ocr_texts":[],"audio_cues":[],"importance":3}]}` + "\n以上为结果"},
		{"out-of-range cell snapped to nearest valid cell", `{"schema_version":"content-map-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":10000,"frame_cells":[9],"title":"t","description":"d","visual_facts":[],"ocr_texts":[],"audio_cues":[],"importance":3}]}`},
		{"visual_only hallucinated audio stripped locally", `{"schema_version":"content-map-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":10000,"frame_cells":[1],"title":"t","description":"d","visual_facts":[],"ocr_texts":[],"audio_cues":["编造对白"],"importance":9}]}`},
	}
	for _, tc := range salvagePayloads {
		parsed, err := parseAndValidateMapOutput(tc.body, 0, 30_000, 30_000, validCells, true)
		if err != nil || len(parsed.Events) != 1 || len(parsed.Events[0].FrameCells) == 0 || len(parsed.Events[0].AudioCues) != 0 {
			t.Fatalf("%s should salvage cleanly with empty audio_cues: parsed=%+v err=%v", tc.name, parsed, err)
		}
	}
	// 错误 schema_version 或无任何有效事件仍必须拒绝。
	for _, badBody := range []string{
		`{"schema_version":"wrong-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":10000,"frame_cells":[1],"title":"t","description":"d"}]}`,
		`{"schema_version":"content-map-v1","window_summary":"ok","events":[]}`,
		`完全不是 JSON 文本`,
	} {
		if _, err := parseAndValidateMapOutput(badBody, 0, 30_000, 30_000, validCells, true); !errors.Is(err, ErrContentAnalysisOutputInvalid) {
			t.Fatalf("expected unusable Map output rejected: body=%q err=%v", badBody, err)
		}
	}
	// 单个干净 JSON 代码块围栏应允许。
	fenced := "```json\n" + `{"schema_version":"content-map-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":10000,"frame_cells":[1],"title":"开场","description":"清晰画面","visual_facts":["街道"],"ocr_texts":[],"audio_cues":[],"importance":4,"is_highlight":true,"highlight_reason":"构图佳"}]}` + "\n```"
	if parsed, err := parseAndValidateMapOutput(fenced, 0, 30_000, 30_000, validCells, true); err != nil || len(parsed.Events) != 1 {
		t.Fatalf("clean single code fence should pass: %+v err=%v", parsed, err)
	}
}

func TestContentAnalysisEndToEndMapZoomReduceAndReader(t *testing.T) {
	setupVideoServiceTestDB(t)
	dir := t.TempDir()
	srt := "1\n00:00:05,000 --> 00:00:12,000\n雨夜里的街道灯光闪烁\n\n2\n00:00:40,000 --> 00:00:50,000\n黑板上写着核心公式\n\n"
	video := seedContentAnalysisVideo(t, dir, "demo-film.mp4", 90, srt)

	var mapCalls, zoomCalls, reduceCalls, directSummaryCalls atomic.Int64
	var leakedPath atomic.Bool

	visionSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		bodyStr := string(raw)
		if strings.Contains(bodyStr, dir) || strings.Contains(bodyStr, video.Path) || strings.Contains(bodyStr, "secret-vision-key-xyz") {
			leakedPath.Store(true)
		}
		if strings.Contains(bodyStr, "content-zoom-v1") {
			zoomCalls.Add(1)
			textAIReply(w, `{"schema_version":"content-zoom-v1","updates":[{"event_seq":2,"added_visual_facts":["高清板书特写"],"added_ocr_texts":["E=mc^2"]}]}`)
			return
		}
		mapCalls.Add(1)
		textAIReply(w, `{
			"schema_version":"content-map-v1",
			"window_summary":"雨夜开场随后进入黑板讲解。",
			"events":[
				{"start_ms":0,"end_ms":40000,"frame_cells":[1,2],"title":"雨夜街景","description":"霓虹倒映湿润路面","visual_facts":["雨伞"],"ocr_texts":["东口"],"audio_cues":["雨夜里的街道灯光闪烁"],"scene_setting":"城市夜景","mood":"沉静","importance":4,"is_highlight":true,"highlight_reason":"开场氛围突出","chapter_boundary_hint":true},
				{"start_ms":40000,"end_ms":90000,"frame_cells":[3,4],"title":"黑板讲解","description":"展示核心公式推导","visual_facts":["粉笔板书"],"ocr_texts":[],"audio_cues":["黑板上写着核心公式"],"scene_setting":"教室","mood":"严谨","importance":5,"is_highlight":true,"highlight_reason":"核心知识点","chapter_boundary_hint":true}
			],
			"zoom_requests":[{"start_ms":42000,"end_ms":48000,"reason":"放大黑板公式"}]
		}`)
	}))
	defer visionSrv.Close()

	textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		bodyStr := string(raw)
		if strings.Contains(bodyStr, dir) || strings.Contains(bodyStr, video.Path) || strings.Contains(bodyStr, "secret-text-key-xyz") || strings.Contains(bodyStr, "secret-vision-key-xyz") {
			leakedPath.Store(true)
		}
		if strings.Contains(bodyStr, "content-reduce-v1") {
			reduceCalls.Add(1)
		} else {
			directSummaryCalls.Add(1)
		}
		textAIReply(w, `{
			"schema_version":"content-reduce-v1",
			"one_line_summary":"雨夜街景引入与黑板公式讲解",
			"full_summary":"影片先呈现雨夜街头氛围，随后转入室内黑板核心公式推导。",
			"key_takeaways":["雨夜霓虹开场","核心公式高清推导","双场景清晰过渡"],
			"highlights":[{"event_id":2,"title":"黑板核心公式","reason":"包含完整高清公式","score":5}],
			"chapter_seeds":[
				{"title":"雨夜序幕","summary":"街景引入","event_ids":[1]},
				{"title":"公式推导","summary":"黑板讲解","event_ids":[2]}
			],
			"structured_facets":{
				"genre":[{"value":"教学演示","confidence":"high","event_ids":[2]}],
				"setting":[{"value":"城市夜景","confidence":"high","event_ids":[1]},{"value":"教室","confidence":"medium","event_ids":[2]}],
				"mood":[{"value":"低置信度应过滤","confidence":"low","event_ids":[1]}]
			},
			"tag_evidence":[
				{"label":"教学演示","facet_key":"genre","confidence":"high","reasoning":"板书推导","event_ids":[2]}
			]
		}`)
	}))
	defer textSrv.Close()

	configureContentAnalysisRouting(t, visionSrv.URL+"/v1", textSrv.URL+"/v1")
	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
	t.Cleanup(svc.StopAndWait)
	svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		return syntheticTexturedFrame(w, h, int(atMS/1000)+1), nil
	}

	var mu sync.Mutex
	var events []ContentAnalysisStateEvent
	svc.SetEventEmitter(func(ev ContentAnalysisStateEvent) {
		mu.Lock()
		events = append(events, ev)
		mu.Unlock()
	})

	prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
	if err != nil {
		t.Fatalf("PrepareContentAnalysis failed: %v", err)
	}
	if prep.AnalysisMode != models.ContentAnalysisModeAudiovisualHybrid || prep.SubtitleFingerprint == "" || prep.EstimatedMapRequests != 1 || prep.ReusableExisting {
		t.Fatalf("unexpected preparation: %+v", prep)
	}

	start, err := svc.StartContentAnalysis(context.Background(), StartContentAnalysisRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       prep.SourceVersion,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		QualityTier:         prep.QualityTier,
		PurposeRevision:     prep.PurposeRevision,
		ConfirmedScope:      true,
	})
	if err != nil {
		t.Fatalf("StartContentAnalysis failed: %v", err)
	}
	doneJob := waitContentAnalysisJobDone(t, svc, start.JobID)
	if doneJob.Status != models.ContentAnalysisJobReady || mapCalls.Load() != 1 || zoomCalls.Load() != 1 || reduceCalls.Load() != 1 || directSummaryCalls.Load() != 1 {
		t.Fatalf("unexpected job completion: job=%+v map=%d zoom=%d reduce=%d direct_summary=%d", doneJob, mapCalls.Load(), zoomCalls.Load(), reduceCalls.Load(), directSummaryCalls.Load())
	}
	if leakedPath.Load() {
		t.Fatal("outbound HTTP payload leaked local path or API key")
	}

	// 验证 ContentAnalysisReader.GetAnalysis
	view, err := svc.GetAnalysis(context.Background(), video.ID)
	if err != nil {
		t.Fatalf("GetAnalysis failed: %v", err)
	}
	if view.Freshness != AnalysisFreshnessFresh || view.AnalysisFingerprint == "" || view.DurationMS != 90_000 ||
		len(view.Events) != 2 || len(view.Highlights) != 1 || len(view.ChapterSeeds) != 2 || len(view.Facets) != 3 || len(view.TagEvidence) != 1 {
		t.Fatalf("unexpected published analysis view: %+v", view)
	}
	if !view.Events[1].ZoomRefined || len(view.Events[1].OCRTexts) != 1 || view.Events[1].OCRTexts[0] != "E=mc^2" {
		t.Fatalf("zoom refinement did not merge into event 2: %+v", view.Events[1])
	}

	// 验证 QueryTimelineEvents（高光过滤 + 关键词 + 时间窗）
	hlOnly, err := svc.QueryTimelineEvents(context.Background(), TimelineEventQuery{VideoID: video.ID, HighlightsOnly: true})
	if err != nil || len(hlOnly) != 1 || hlOnly[0].EventSeq != 2 {
		t.Fatalf("highlights query mismatch: %+v err=%v", hlOnly, err)
	}
	kwHits, err := svc.QueryTimelineEvents(context.Background(), TimelineEventQuery{VideoID: video.ID, Keyword: "E=mc^2"})
	if err != nil || len(kwHits) != 1 || kwHits[0].EventSeq != 2 {
		t.Fatalf("keyword query mismatch: %+v err=%v", kwHits, err)
	}

	// 验证 ResolveContentAnalysisPoint 钳制片尾并核验源版本
	res, err := svc.ResolveContentAnalysisPoint(context.Background(), ResolveAnalysisPointRequest{
		VideoID: video.ID, AnalysisID: view.ID, StartMS: 999_999, SourceVersion: view.SourceVersion,
	})
	if err != nil || res.StartMS != 89_999 || res.VideoID != video.ID {
		t.Fatalf("ResolveContentAnalysisPoint mismatch: %+v err=%v", res, err)
	}

	// 验证 PrepareContentAnalysis 标记 ReusableExisting=true
	prep2, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
	if err != nil || !prep2.ReusableExisting || prep2.ReusableAnalysisID != view.ID {
		t.Fatalf("expected reusable existing analysis: %+v err=%v", prep2, err)
	}

	// 验证四态新鲜度演进：stale_subtitle -> stale_source -> source_unavailable（不删旧分析！）
	srtPath := strings.TrimSuffix(video.Path, ".mp4") + ".srt"
	if err := os.WriteFile(srtPath, []byte("1\n00:00:01,000 --> 00:00:02,000\n修改后的字幕\n\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if vSub, err := svc.GetAnalysis(context.Background(), video.ID); err != nil || vSub.Freshness != AnalysisFreshnessStaleSubtitle {
		t.Fatalf("expected stale_subtitle, got %+v err=%v", vSub, err)
	}
	if err := os.WriteFile(video.Path, []byte("modified-source-video-longer-payload"), 0o644); err != nil {
		t.Fatal(err)
	}
	if vSrc, err := svc.GetAnalysis(context.Background(), video.ID); err != nil || vSrc.Freshness != AnalysisFreshnessStaleSource {
		t.Fatalf("expected stale_source, got %+v err=%v", vSrc, err)
	}
	if err := os.Remove(video.Path); err != nil {
		t.Fatal(err)
	}
	if vOff, err := svc.GetAnalysis(context.Background(), video.ID); err != nil || vOff.Freshness != AnalysisFreshnessSourceUnavailable || vOff.OneLineSummary == "" {
		t.Fatalf("expected source_unavailable keeping summary intact, got %+v err=%v", vOff, err)
	}

	// 验证 DeleteVideoContentAnalysis 级联清理分析，不动视频与作业墓碑
	deleted, err := svc.DeleteVideoContentAnalysis(context.Background(), video.ID)
	if err != nil || !deleted {
		t.Fatalf("DeleteVideoContentAnalysis failed: deleted=%v err=%v", deleted, err)
	}
	if _, err := svc.GetAnalysis(context.Background(), video.ID); !errors.Is(err, ErrContentAnalysisNotFound) {
		t.Fatalf("expected ErrContentAnalysisNotFound after delete, got %v", err)
	}
}

func TestContentAnalysisReleasesMediaWorkSlotBeforeNetworkIO(t *testing.T) {
	setupVideoServiceTestDB(t)
	dir := t.TempDir()
	video := seedContentAnalysisVideo(t, dir, "slot-test.mp4", 60, "")

	inHTTP := make(chan struct{})
	releaseHTTP := make(chan struct{})
	t.Cleanup(func() { close(releaseHTTP) })

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		select {
		case <-inHTTP:
		default:
			close(inHTTP)
		}
		select {
		case <-releaseHTTP:
		case <-r.Context().Done():
			return
		}
		textAIReply(w, `{"schema_version":"content-map-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":60000,"frame_cells":[1],"title":"全片","description":"内容","visual_facts":[],"ocr_texts":[],"audio_cues":[],"importance":3}]}`)
	}))
	defer srv.Close()

	textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"schema_version":"content-reduce-v1","one_line_summary":"摘要","full_summary":"完整摘要","key_takeaways":["要点"],"highlights":[],"chapter_seeds":[{"title":"全片","summary":"概要","event_ids":[1]}],"structured_facets":{},"tag_evidence":[]}`)
	}))
	defer textSrv.Close()

	configureContentAnalysisRouting(t, srv.URL+"/v1", textSrv.URL+"/v1")
	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	sharedSlot := NewMediaWorkSlot()
	svc := NewContentAnalysisService(textAI, sharedSlot)
	t.Cleanup(svc.StopAndWait)
	svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		return syntheticTexturedFrame(w, h, int(atMS)+1), nil
	}

	prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	start, err := svc.StartContentAnalysis(context.Background(), StartContentAnalysisRequest{
		RequestID: uuid.NewString(), VideoID: video.ID, SourceVersion: prep.SourceVersion,
		SubtitleFingerprint: prep.SubtitleFingerprint, QualityTier: prep.QualityTier,
		PurposeRevision: prep.PurposeRevision, ConfirmedScope: true,
	})
	if err != nil {
		t.Fatal(err)
	}

	select {
	case <-inHTTP:
	case <-time.After(5 * time.Second):
		t.Fatal("vision HTTP request did not start")
	}

	// 网络 I/O 期间：另一个消费者必须能立即拿到共享 MediaWorkSlot 和片库路径写锁！
	acquireCtx, cancel := context.WithTimeout(context.Background(), 500*time.Millisecond)
	defer cancel()
	if err := sharedSlot.Acquire(acquireCtx); err != nil {
		t.Fatalf("MediaWorkSlot was held across network I/O: %v", err)
	}
	sharedSlot.Release()

	unlockWrite, err := LockLibraryPathsContext(acquireCtx)
	if err != nil {
		t.Fatalf("library path lock was held across network I/O: %v", err)
	}
	unlockWrite()

	// 同时验证纯内存 ActiveQuitSnapshot 无需数据库即可准确报告运行中任务。
	prevDB := database.DB
	database.DB = nil
	quitSnap := svc.ActiveQuitSnapshot()
	database.DB = prevDB
	if quitSnap.Running != 1 || len(quitSnap.Names) != 1 || quitSnap.Names[0] != "slot-test.mp4" {
		t.Fatalf("ActiveQuitSnapshot mismatch while running: %+v", quitSnap)
	}

	// 取消后验证 worker 干净退出。
	changed, err := svc.CancelContentAnalysis(context.Background(), start.JobID, 0)
	if err != nil || !changed {
		t.Fatalf("CancelContentAnalysis(rev=0) failed: changed=%v err=%v", changed, err)
	}
}

func TestContentAnalysisWindowCheckpointResumePartialAndRecovery(t *testing.T) {
	setupVideoServiceTestDB(t)
	dir := t.TempDir()
	// 10 分钟中片 balanced = 3 窗口（27 帧 / 3 张 3x3）。
	video := seedContentAnalysisVideo(t, dir, "resume-test.mp4", 10*60, "")

	var visionCallCount atomic.Int64
	var failSecondWindow atomic.Bool
	failSecondWindow.Store(true)

	visionSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		n := visionCallCount.Add(1)
		raw, _ := io.ReadAll(r.Body)
		var req struct {
			Messages []struct {
				Content json.RawMessage `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(raw, &req)
		var parts []map[string]any
		_ = json.Unmarshal(req.Messages[1].Content, &parts)
		var meta struct {
			WindowIndex   int   `json:"window_index"`
			WindowStartMS int64 `json:"window_start_ms"`
			WindowEndMS   int64 `json:"window_end_ms"`
		}
		_ = json.Unmarshal([]byte(parts[0]["text"].(string)), &meta)

		if failSecondWindow.Load() && meta.WindowIndex == 1 {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		_ = n
		reply := fmt.Sprintf(`{"schema_version":"content-map-v1","window_summary":"窗%d","events":[{"start_ms":%d,"end_ms":%d,"frame_cells":[1],"title":"窗%d事件","description":"描述%d","visual_facts":["事实"],"ocr_texts":[],"audio_cues":[],"importance":3}]}`,
			meta.WindowIndex, meta.WindowStartMS, meta.WindowEndMS, meta.WindowIndex, meta.WindowIndex)
		textAIReply(w, reply)
	}))
	defer visionSrv.Close()

	textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var req struct {
			Messages []struct {
				Content string `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(raw, &req)
		var payload struct {
			Events []struct {
				EventID int `json:"event_id"`
			} `json:"events"`
		}
		_ = json.Unmarshal([]byte(req.Messages[1].Content), &payload)
		ids := make([]int, 0, len(payload.Events))
		for _, ev := range payload.Events {
			ids = append(ids, ev.EventID)
		}
		idsJSON, _ := json.Marshal(ids)
		textAIReply(w, fmt.Sprintf(`{"schema_version":"content-reduce-v1","one_line_summary":"续跑成功","full_summary":"完整汇总","key_takeaways":["检查点有效"],"highlights":[],"chapter_seeds":[{"title":"全片","summary":"概要","event_ids":%s}],"structured_facets":{},"tag_evidence":[]}`, idsJSON))
	}))
	defer textSrv.Close()

	configureContentAnalysisRouting(t, visionSrv.URL+"/v1", textSrv.URL+"/v1")
	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
	t.Cleanup(svc.StopAndWait)
	svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		return syntheticTexturedFrame(w, h, int(atMS/1000)+1), nil
	}

	prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	if prep.EstimatedMapRequests != 3 {
		t.Fatalf("expected 3 windows for 10m balanced, got %d", prep.EstimatedMapRequests)
	}

	// 1. 首轮：窗 0 成功落检查点，窗 1 HTTP 500 失败（0 次重试）。
	start, err := svc.StartContentAnalysis(context.Background(), StartContentAnalysisRequest{
		RequestID: uuid.NewString(), VideoID: video.ID, SourceVersion: prep.SourceVersion,
		SubtitleFingerprint: prep.SubtitleFingerprint, QualityTier: prep.QualityTier,
		PurposeRevision: prep.PurposeRevision, ConfirmedScope: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	failedJob := waitContentAnalysisJobDone(t, svc, start.JobID)
	if failedJob.Status != models.ContentAnalysisJobFailed || failedJob.CompletedWindows != 1 || visionCallCount.Load() != 2 {
		t.Fatalf("expected failed at window 1 with 1 completed checkpoint: job=%+v calls=%d", failedJob, visionCallCount.Load())
	}

	// 2. 续跑：窗 0 从检查点跳过，只发窗 1 + 窗 2（2 次 Vision 调用，总计 4 次，而非 5 次！）。
	failSecondWindow.Store(false)
	resumed, err := svc.ResumeContentAnalysis(context.Background(), ResumeContentAnalysisRequest{
		JobID: failedJob.ID, RequestID: uuid.NewString(), PurposeRevision: prep.PurposeRevision,
	})
	if err != nil {
		t.Fatalf("ResumeContentAnalysis failed: %v", err)
	}
	readyJob := waitContentAnalysisJobDone(t, svc, resumed.JobID)
	if readyJob.Status != models.ContentAnalysisJobReady || visionCallCount.Load() != 4 {
		t.Fatalf("resume should skip window 0 and only invoke 2 remaining windows: job=%+v calls=%d", readyJob, visionCallCount.Load())
	}

	// 3. 部分降级汇总（allow_partial=true）：构造 5 窗里已完成 4 窗（80%）的 interrupted 作业。
	videoID := video.ID
	partialJob := models.VideoContentAnalysisJob{
		RequestID: uuid.NewString(), RequestDigest: "partial-digest", VideoID: &videoID,
		TitleSnapshot: "resume-test.mp4", Status: models.ContentAnalysisJobInterrupted, Revision: 1, Attempt: 1,
		SourceSize: video.Size, SourceModTimeNS: func() int64 { info, _ := os.Stat(video.Path); return info.ModTime().UnixNano() }(),
		SourceVersion: prep.SourceVersion, AnalysisMode: models.ContentAnalysisModeVisualOnly,
		QualityTier: models.ContentAnalysisTierDetailed, PipelineVersion: contentAnalysisPipelineVersion,
		VisionModel: "vlm-test", TextModel: "llm-test", TotalWindows: 5, CompletedWindows: 4, DurationMS: 600_000,
	}
	if err := database.DB.Create(&partialJob).Error; err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 4; i++ {
		ckpt := windowCheckpointPayload{
			WindowIndex:    i,
			StartMS:        int64(i) * 120_000,
			EndMS:          int64(i+1) * 120_000,
			CellTimestamps: map[int]int64{1: int64(i)*120_000 + 5000},
			MapOutput: ContentMapOutput{
				SchemaVersion: contentMapSchemaVersion,
				WindowSummary: "ok",
				Events:        []ContentMapEvent{{StartMS: int64(i) * 120_000, EndMS: int64(i+1) * 120_000, FrameCells: []int{1}, Title: fmt.Sprintf("段%d", i), Description: "内容", Importance: 3}},
			},
		}
		raw, _ := json.Marshal(ckpt)
		if err := database.DB.Create(&models.VideoContentAnalysisWindow{
			JobID: partialJob.ID, WindowIndex: i, StartMS: ckpt.StartMS, EndMS: ckpt.EndMS, Status: models.ContentAnalysisWindowCompleted, ResultJSON: string(raw),
		}).Error; err != nil {
			t.Fatal(err)
		}
	}
	callsBeforePartial := visionCallCount.Load()
	partialStart, err := svc.ResumeContentAnalysis(context.Background(), ResumeContentAnalysisRequest{
		JobID: partialJob.ID, RequestID: uuid.NewString(), PurposeRevision: prep.PurposeRevision, AllowPartial: true,
	})
	if err != nil {
		t.Fatalf("allow_partial resume failed: %v", err)
	}
	partialDone := waitContentAnalysisJobDone(t, svc, partialStart.JobID)
	if partialDone.Status != models.ContentAnalysisJobReady || visionCallCount.Load() != callsBeforePartial {
		t.Fatalf("allow_partial should not call Vision again: job=%+v calls=%d/%d", partialDone, visionCallCount.Load(), callsBeforePartial)
	}
	partialView, err := svc.GetAnalysis(context.Background(), video.ID)
	if err != nil || !partialView.IsPartial || len(partialView.MissingRanges) == 0 || partialView.CoverageRatio >= 1.0 {
		t.Fatalf("expected partial analysis view with missing ranges: %+v err=%v", partialView, err)
	}

	// 4. 启动恢复（RecoverInterrupted）：残留 queued/running 翻为 interrupted，0 次自动外部请求。
	staleRunning := models.VideoContentAnalysisJob{
		RequestID: uuid.NewString(), RequestDigest: "d-running", VideoID: &videoID,
		Status: models.ContentAnalysisJobRunning, Revision: 1,
	}
	if err := database.DB.Create(&staleRunning).Error; err != nil {
		t.Fatal(err)
	}
	callsBeforeRecover := visionCallCount.Load()
	if err := svc.RecoverInterrupted(context.Background()); err != nil {
		t.Fatalf("RecoverInterrupted failed: %v", err)
	}
	var recovered models.VideoContentAnalysisJob
	if err := database.DB.First(&recovered, staleRunning.ID).Error; err != nil || recovered.Status != models.ContentAnalysisJobInterrupted || visionCallCount.Load() != callsBeforeRecover {
		t.Fatalf("RecoverInterrupted must mark interrupted with 0 external calls: %+v", recovered)
	}
}

func TestContentAnalysisIdempotencyCompactionAndZoomProvider(t *testing.T) {
	setupVideoServiceTestDB(t)
	dir := t.TempDir()
	video := seedContentAnalysisVideo(t, dir, "idem.mp4", 60, "")

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		if strings.Contains(string(raw), "zoom-check") {
			textAIReply(w, `{"answer":"zoom ok"}`)
			return
		}
		if strings.Contains(string(raw), "content-map-v1") {
			textAIReply(w, `{"schema_version":"content-map-v1","window_summary":"ok","events":[{"start_ms":0,"end_ms":60000,"frame_cells":[1],"title":"全片","description":"内容","visual_facts":[],"ocr_texts":[],"audio_cues":[],"importance":3}]}`)
			return
		}
		textAIReply(w, `{"schema_version":"content-reduce-v1","one_line_summary":"摘要","full_summary":"完整摘要","key_takeaways":["要点"],"highlights":[],"chapter_seeds":[{"title":"全片","summary":"概要","event_ids":[1]}],"structured_facets":{},"tag_evidence":[]}`)
	}))
	defer srv.Close()

	configureContentAnalysisRouting(t, srv.URL+"/v1", srv.URL+"/v1")
	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
	t.Cleanup(svc.StopAndWait)
	svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		return syntheticTexturedFrame(w, h, int(atMS)+1), nil
	}

	prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	reqID := uuid.NewString()
	req := StartContentAnalysisRequest{
		RequestID: reqID, VideoID: video.ID, SourceVersion: prep.SourceVersion,
		SubtitleFingerprint: prep.SubtitleFingerprint, QualityTier: prep.QualityTier,
		PurposeRevision: prep.PurposeRevision, ConfirmedScope: true,
	}
	first, err := svc.StartContentAnalysis(context.Background(), req)
	if err != nil {
		t.Fatal(err)
	}
	waitContentAnalysisJobDone(t, svc, first.JobID)

	// 相同 RequestID + 相同参数 -> 幂等返回原 job
	dup, err := svc.StartContentAnalysis(context.Background(), req)
	if err != nil || dup.JobID != first.JobID {
		t.Fatalf("idempotent start failed: got=%+v want=%+v err=%v", dup, first, err)
	}
	// 相同 RequestID + 不同参数 -> ErrContentAnalysisRequestUsed
	changedReq := req
	changedReq.QualityTier = models.ContentAnalysisTierDetailed
	if _, err := svc.StartContentAnalysis(context.Background(), changedReq); !errors.Is(err, ErrContentAnalysisRequestUsed) {
		t.Fatalf("reusing request_id with different params must return ErrContentAnalysisRequestUsed, got %v", err)
	}

	// 终态压缩：写入 25 条终态作业 + 窗口子行，触发压缩后仅保留最新 20 条，老作业被压缩但墓碑永存。
	videoID := video.ID
	for i := 0; i < 25; i++ {
		j := models.VideoContentAnalysisJob{
			RequestID: uuid.NewString(), RequestDigest: fmt.Sprintf("digest-%d", i),
			VideoID: &videoID, TitleSnapshot: "idem.mp4", Status: models.ContentAnalysisJobReady, Revision: 1,
		}
		if err := database.DB.Create(&j).Error; err != nil {
			t.Fatal(err)
		}
		if err := database.DB.Create(&models.VideoContentAnalysisWindow{
			JobID: j.ID, WindowIndex: 0, StartMS: 0, EndMS: 1000, Status: models.ContentAnalysisWindowCompleted, ResultJSON: "{}",
		}).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := compactContentAnalysisJobs(database.DB); err != nil {
		t.Fatalf("compactContentAnalysisJobs failed: %v", err)
	}
	// 原始 first.JobID 已被压缩，重放相同 RequestID 必须返回 status="job_compacted"！
	compactedReplay, err := svc.StartContentAnalysis(context.Background(), req)
	if err != nil || compactedReplay.Status != "job_compacted" || compactedReplay.JobID != first.JobID {
		t.Fatalf("compacted tombstone replay mismatch: %+v err=%v", compactedReplay, err)
	}
	var compactedRow models.VideoContentAnalysisJob
	if err := database.DB.First(&compactedRow, first.JobID).Error; err != nil || !compactedRow.Compacted || compactedRow.VideoID != nil {
		t.Fatalf("compacted row should clear video_id while keeping tombstone: %+v", compactedRow)
	}

	// 验证 VideoVisualZoomProvider 接口：VisionStatus + ValidateVisionGrant + ExtractZoomFrames + CompleteZoomVision
	vStatus, err := svc.VisionStatus(context.Background())
	if err != nil || !vStatus.Available || vStatus.Revision == "" {
		t.Fatalf("VisionStatus failed: %+v err=%v", vStatus, err)
	}
	if err := svc.ValidateVisionGrant(context.Background(), AIPurposeVideoQAZoom, vStatus.Revision); err != nil {
		t.Fatalf("ValidateVisionGrant failed: %v", err)
	}
	frames, err := svc.ExtractZoomFrames(context.Background(), VisualZoomExtractRequest{
		VideoID: video.ID, SourceVersion: prep.SourceVersion,
		Intervals: []TimeIntervalMS{{StartMS: 10_000, EndMS: 25_000}}, MaxFrames: 2, MaxWidth: 768,
	})
	if err != nil || len(frames) != 2 || len(frames[0].JPEG) == 0 || len(frames[0].JPEG) > contentZoomFrameSoftBytes {
		t.Fatalf("ExtractZoomFrames failed: frames=%d err=%v", len(frames), err)
	}
	zoomReply, err := svc.CompleteZoomVision(context.Background(), VisualZoomVisionRequest{
		Purpose: AIPurposeVideoQAZoom, Revision: vStatus.Revision,
		Instruction: "zoom-check", TextPayload: "zoom-check", Frames: frames, TimeoutSec: 60,
	})
	if err != nil || zoomReply != `{"answer":"zoom ok"}` {
		t.Fatalf("CompleteZoomVision failed: reply=%q err=%v", zoomReply, err)
	}
	// 源版本失配时 ExtractZoomFrames 拒绝。
	if _, err := svc.ExtractZoomFrames(context.Background(), VisualZoomExtractRequest{
		VideoID: video.ID, SourceVersion: "wrong-source", Intervals: []TimeIntervalMS{{StartMS: 0, EndMS: 5000}}, MaxFrames: 1,
	}); !errors.Is(err, ErrContentAnalysisSourceChanged) {
		t.Fatalf("expected ErrContentAnalysisSourceChanged on mismatch, got %v", err)
	}

	// 验证严格 CAS 取消失败与 ListRecentJobsWithOpen
	if _, err := svc.CancelContentAnalysis(context.Background(), first.JobID, 999); !errors.Is(err, ErrContentAnalysisConflict) {
		t.Fatalf("expected ErrContentAnalysisConflict on stale revision cancel, got %v", err)
	}
	recent, err := svc.ListRecentJobsWithOpen(context.Background(), 5)
	if err != nil || len(recent) != 5 {
		t.Fatalf("ListRecentJobsWithOpen mismatch: len=%d err=%v", len(recent), err)
	}
}

func TestContentAnalysisHierarchicalReduceForLargeTimelines(t *testing.T) {
	setupVideoServiceTestDB(t)
	var hierCalls, topCalls atomic.Int64
	var capturedTopPayload atomic.Value
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var reqBody struct {
			Messages []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(raw, &reqBody)
		userContent := ""
		for _, m := range reqBody.Messages {
			if m.Role == "user" {
				userContent = m.Content
			}
		}
		if strings.Contains(string(raw), "content-hier-v1") {
			hierCalls.Add(1)
			var groupBody struct {
				Events []struct {
					EventID int `json:"event_id"`
				} `json:"events"`
			}
			_ = json.Unmarshal([]byte(userContent), &groupBody)
			ids := make([]int, 0, len(groupBody.Events))
			for _, ev := range groupBody.Events {
				ids = append(ids, ev.EventID)
			}
			idsJSON, _ := json.Marshal(ids)
			textAIReply(w, fmt.Sprintf(`{"schema_version":"content-hier-v1","segments":[{"event_ids":%s,"title":"分段","summary":"压缩摘要","key_facts":"事实"}]}`, string(idsJSON)))
			return
		}
		capturedTopPayload.Store(userContent)
		topCalls.Add(1)
		textAIReply(w, `{"schema_version":"content-reduce-v1","one_line_summary":"超长视频归约","full_summary":"分段归约结果","key_takeaways":["层级归约成功"],"highlights":[],"chapter_seeds":[{"title":"全片","summary":"概要","event_ids":[1,2]}],"structured_facets":{},"tag_evidence":[]}`)
	}))
	defer srv.Close()

	configureContentAnalysisRouting(t, srv.URL+"/v1", srv.URL+"/v1")
	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())

	routing, err := textAI.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	// 构造 > 24,000 runes 的超长事件序列，触发两级分层文本归约。
	events := make([]normalizedTimelineEvent, 0, 120)
	longDesc := strings.Repeat("这是一段详细描述画面动作与场景变化的文本", 12) // ~216 runes
	for i := 0; i < 120; i++ {
		events = append(events, normalizedTimelineEvent{
			EventSeq: i + 1, StartMS: int64(i) * 60_000, EndMS: int64(i+1) * 60_000, RepresentativeMS: int64(i)*60_000 + 1000,
			Title: fmt.Sprintf("事件%d", i+1), Description: longDesc, Importance: 3,
		})
	}
	reply, calls, err := svc.runReduceWithHierarchy(
		context.Background(),
		routing.Purposes[AIPurposeContentAnalysis].Revision,
		models.Video{ID: 1, Name: "long.mp4"},
		120*60_000,
		models.ContentAnalysisModeVisualOnly,
		events,
		"secret",
	)
	if err != nil {
		t.Fatalf("hierarchical reduce failed: %v", err)
	}
	if hierCalls.Load() < 3 || topCalls.Load() != 1 || calls != int(hierCalls.Load()+topCalls.Load()) {
		t.Fatalf("expected >=3 hierarchical calls + 1 top call, got hier=%d top=%d total=%d", hierCalls.Load(), topCalls.Load(), calls)
	}
	if topStr, _ := capturedTopPayload.Load().(string); !json.Valid([]byte(topStr)) {
		t.Fatalf("top reduce payload must be valid JSON, got %q", topStr)
	}
	if !strings.Contains(reply, "content-reduce-v1") {
		t.Fatalf("unexpected reply: %q", reply)
	}

	// 验证 parseAndValidateHierarchicalOutput 拒绝错误 schema_version、越组 event_ids 与空 event_ids。
	group := events[10:20] // EventSeq 11..20
	if _, err := parseAndValidateHierarchicalOutput(`{"schema_version":"wrong-v1","segments":[{"event_ids":[11],"title":"段","summary":"摘要","key_facts":""}]}`, group); !errors.Is(err, ErrContentAnalysisOutputInvalid) {
		t.Fatalf("expected invalid on wrong schema_version, got %v", err)
	}
	if _, err := parseAndValidateHierarchicalOutput(`{"schema_version":"content-hier-v1","segments":[{"event_ids":[1],"title":"段","summary":"摘要","key_facts":""}]}`, group); !errors.Is(err, ErrContentAnalysisOutputInvalid) {
		t.Fatalf("expected invalid on out-of-group event_id, got %v", err)
	}
	if _, err := parseAndValidateHierarchicalOutput(`{"schema_version":"content-hier-v1","segments":[{"event_ids":[],"title":"段","summary":"摘要","key_facts":""}]}`, group); !errors.Is(err, ErrContentAnalysisOutputInvalid) {
		t.Fatalf("expected invalid on empty event_ids, got %v", err)
	}

	// 验证超大 segments 结构化收缩后仍是合法 JSON 且 <= 24,000 runes / 128 KiB（绝不截断字节流）。
	hugeSegs := make([]hierarchicalSegment, 0, 60)
	for i := 0; i < 60; i++ {
		hugeSegs = append(hugeSegs, hierarchicalSegment{
			EventIDs: []int{i + 1},
			Title:    strings.Repeat("标", 100),
			Summary:  strings.Repeat("摘", 500),
			KeyFacts: strings.Repeat("事", 350),
		})
	}
	boundedTop, err := marshalBoundedTopReducePayload(models.Video{ID: 1, Name: "huge.mp4"}, 3600_000, models.ContentAnalysisModeVisualOnly, 60, hugeSegs, "secret")
	if err != nil {
		t.Fatalf("marshalBoundedTopReducePayload failed: %v", err)
	}
	if !json.Valid([]byte(boundedTop)) || len([]rune(boundedTop)) > contentReduceMaxRunes || len(boundedTop) > contentReduceMaxBytes {
		t.Fatalf("bounded top payload invalid or oversized: valid=%v runes=%d bytes=%d", json.Valid([]byte(boundedTop)), len([]rune(boundedTop)), len(boundedTop))
	}

	// 验证 forbidden auto tag（短视频 / 低清）在任意 facet 键与 tag_evidence 中均被本地过滤剔除，而不炸毁整单摘要。
	noisyReduce := `{
		"schema_version":"content-reduce-v1",
		"extra_note":"ignored",
		"one_line_summary":"全片核心梗概",
		"full_summary":"完整内容摘要",
		"key_takeaways":[],
		"highlights":[
			{"event_id":1,"title":"看点A","reason":"构图清晰","score":9,"start_ms":0},
			{"event_id":1,"title":"重复看点","reason":"应自动去重","score":5},
			{"event_id":999,"title":"越界看点","reason":"应跳过","score":5}
		],
		"chapter_seeds":[
			{"title":"第一章","summary":"开场","event_ids":[1,2],"start_ms":0,"end_ms":120000},
			{"title":"第二章（边界重叠2应自动去重）","summary":"后续","event_ids":[2,3]}
		],
		"structured_facets":{
			"genre":[{"value":"短视频","confidence":"high","event_ids":[1]},{"value":"室内/纪实","confidence":"high","event_ids":[]}],
			"unknown_bucket":[{"value":"未知桶","confidence":"high","event_ids":[1]}]
		},
		"tag_evidence":[
			{"label":"低清","facet_key":"content_highlight","confidence":"high","reasoning":"r","event_ids":[1]},
			{"label":"近景/特写镜头展示细节并且长度超过三十二个字符也会被安全截断保留","facet_key":"style","confidence":"very_high","reasoning":"特写","event_ids":[]}
		]
	}`
	cleanedReduce, err := parseAndValidateReduceOutput(noisyReduce, events[:3], 180_000, "src", "")
	if err != nil {
		t.Fatalf("expected noisy real-world Reduce JSON salvaged cleanly, got err=%v", err)
	}
	if len(cleanedReduce.ChapterSeeds) != 2 || len(cleanedReduce.ChapterSeeds[1].EventSeqs) != 1 || cleanedReduce.ChapterSeeds[1].EventSeqs[0] != 3 {
		t.Fatalf("expected overlapping boundary event_id deduplicated across chapters: %+v", cleanedReduce.ChapterSeeds)
	}
	for _, f := range cleanedReduce.Facets {
		if f.Value == "短视频" || f.Value == "低清" || strings.ContainsAny(f.Value, `/\`) {
			t.Fatalf("forbidden or slash-containing facet leaked: %+v", f)
		}
	}
	if len(cleanedReduce.Facets) != 1 || cleanedReduce.Facets[0].Value != "室内·纪实" {
		t.Fatalf("expected valid facet sanitized and kept: %+v", cleanedReduce.Facets)
	}
	if len(cleanedReduce.TagEvidence) != 1 || cleanedReduce.TagEvidence[0].FacetKey != "visual_style" || strings.ContainsAny(cleanedReduce.TagEvidence[0].Label, `/\`) {
		t.Fatalf("expected forbidden tag_evidence dropped and alias/slash normalized: %+v", cleanedReduce.TagEvidence)
	}
	// 空摘要（无任何可用正文）仍必须拒绝。
	if _, err := parseAndValidateReduceOutput(`{"schema_version":"content-reduce-v1","one_line_summary":"","full_summary":""}`, events[:1], 60_000, "src", ""); !errors.Is(err, ErrContentAnalysisOutputInvalid) {
		t.Fatalf("expected completely empty reduce summary rejected, got %v", err)
	}
}

func TestContentAnalysisFinalizeTerminalSurvivesRevisionDriftAndDetailedZoomCeiling(t *testing.T) {
	setupVideoServiceTestDB(t)
	dir := t.TempDir()
	video := seedContentAnalysisVideo(t, dir, "drift-zoom.mp4", 3600, "")
	configureContentAnalysisRouting(t, "https://vision.example.test/v1", "https://text.example.test/v1")

	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
	svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		return syntheticTexturedFrame(w, h, int(atMS/1000)+1), nil
	}

	// 1. 验证 ExtractZoomFrames 允许 detailed 档位满额 8 帧（不再静默截断为 6 帧）。
	info, err := os.Stat(video.Path)
	if err != nil {
		t.Fatal(err)
	}
	srcVer := videoSourceVersion(video.ID, info.Size(), info.ModTime().UnixNano())
	intervals := make([]TimeIntervalMS, 0, 8)
	for i := 0; i < 8; i++ {
		intervals = append(intervals, TimeIntervalMS{StartMS: int64(i*60_000 + 1000), EndMS: int64(i*60_000 + 10_000)})
	}
	zoomFrames, err := svc.ExtractZoomFrames(context.Background(), VisualZoomExtractRequest{
		VideoID: video.ID, SourceVersion: srcVer, Intervals: intervals, MaxFrames: 8, MaxWidth: 768,
	})
	if err != nil || len(zoomFrames) != 8 {
		t.Fatalf("expected 8 zoom frames for detailed ceiling, got %d err=%v", len(zoomFrames), err)
	}

	// 2. 模拟作业运行中且前序事务回滚导致内存 job.Revision 漂移领先于 DB，finalizeJobTerminal 仍必须收口到 failed（绝不卡死在 running）。
	vid := video.ID
	row := models.VideoContentAnalysisJob{
		RequestID:       uuid.NewString(),
		RequestDigest:   "digest-drift",
		VideoID:         &vid,
		TitleSnapshot:   "drift-zoom.mp4",
		Status:          models.ContentAnalysisJobRunning,
		Phase:           "committing",
		Revision:        4,
		Attempt:         1,
		SourceVersion:   srcVer,
		AnalysisMode:    models.ContentAnalysisModeVisualOnly,
		QualityTier:     models.ContentAnalysisTierDetailed,
		PipelineVersion: contentAnalysisPipelineVersion,
		DurationMS:      0,
	}
	if err := database.DB.Create(&row).Error; err != nil {
		t.Fatal(err)
	}
	if row.DurationMS != 0 {
		t.Fatalf("new job DurationMS should start at 0, got %d", row.DurationMS)
	}
	var lastEvent ContentAnalysisStateEvent
	var emitted bool
	svc.SetEventEmitter(func(ev ContentAnalysisStateEvent) {
		lastEvent = ev
		emitted = true
	})

	driftedCopy := row
	driftedCopy.Revision = row.Revision + 3 // 模拟内存 revision 漂移
	svc.finalizeJobTerminal(database.DB, &driftedCopy, models.ContentAnalysisJobFailed, "content_analysis_failed", errors.New("tx commit failed"), 2, 1, 0, 3, 1234)

	var persisted models.VideoContentAnalysisJob
	if err := database.DB.First(&persisted, row.ID).Error; err != nil {
		t.Fatal(err)
	}
	if persisted.Status != models.ContentAnalysisJobFailed || persisted.Revision != row.Revision+1 || persisted.DurationMS != 1234 {
		t.Fatalf("finalizeJobTerminal failed to rescue drifted running job: %+v", persisted)
	}
	if !emitted || lastEvent.Status != models.ContentAnalysisJobFailed || lastEvent.Revision != persisted.Revision {
		t.Fatalf("emitted state mismatch after drift rescue: emitted=%v ev=%+v", emitted, lastEvent)
	}
}

func TestContentAnalysisPromptSchemasThinkBlocksAndTimeoutCeiling(t *testing.T) {
	// 1. 系统提示词必须显式声明严格解码器要求的完整 JSON 字段名，避免真实模型盲猜字段导致 output_invalid。
	for _, key := range []string{
		"content-map-v1", "window_summary", "events", "start_ms", "end_ms", "frame_cells",
		"title", "description", "visual_facts", "ocr_texts", "audio_cues",
		"scene_setting", "mood", "importance", "is_highlight", "highlight_reason", "chapter_boundary_hint",
	} {
		if !strings.Contains(contentMapInstruction, key) {
			t.Fatalf("contentMapInstruction missing required schema key %q", key)
		}
	}
	for _, key := range []string{
		"content-reduce-v1", "one_line_summary", "full_summary", "key_takeaways",
		"highlights", "chapter_seeds", "structured_facets", "tag_evidence",
	} {
		if !strings.Contains(contentReduceInstruction, key) {
			t.Fatalf("contentReduceInstruction missing required schema key %q", key)
		}
	}

	// 2. 推理模型常见 <think>...</think> 前缀（含代码块围栏、超长文案与越界补帧请求）应兼容，未闭合或未知字段仍拒绝。
	validCells := map[int]int64{1: 5000, 2: 15000}
	longTitle := strings.Repeat("镜", 55)
	thinkMapReply := "<think>\n逐格核对接触表时间戳与画面主体...\n</think>\n```json\n" +
		fmt.Sprintf(`{"schema_version":"content-map-v1","window_summary":"首窗画面清晰","events":[{"start_ms":0,"end_ms":20000,"frame_cells":[1,2],"title":%q,"description":"人物走入室内并交谈","visual_facts":["室内灯光"],"ocr_texts":[],"audio_cues":[],"scene_setting":"客厅","mood":"日常","importance":4,"is_highlight":true,"highlight_reason":"核心开场"}],"zoom_requests":[{"start_ms":1000,"end_ms":25000,"reason":"放大细节"}]}`, longTitle) +
		"\n```"
	parsedMap, err := parseAndValidateMapOutput(thinkMapReply, 0, 30_000, 30_000, validCells, true)
	if err != nil {
		t.Fatalf("expected <think> + fenced JSON to pass Map validation: %v", err)
	}
	if len([]rune(parsedMap.Events[0].Title)) != 40 {
		t.Fatalf("expected overlong event title clamped to 40 runes, got %d", len([]rune(parsedMap.Events[0].Title)))
	}
	if len(parsedMap.ZoomRequests) != 1 || parsedMap.ZoomRequests[0].EndMS-parsedMap.ZoomRequests[0].StartMS != contentMaxZoomRangeMS {
		t.Fatalf("expected zoom request clamped to %dms, got %+v", contentMaxZoomRangeMS, parsedMap.ZoomRequests)
	}
	if _, err := parseAndValidateMapOutput("<think>未闭合思考"+`{"schema_version":"content-map-v1"}`, 0, 30_000, 30_000, validCells, true); !errors.Is(err, ErrContentAnalysisOutputInvalid) {
		t.Fatalf("unclosed <think> block must be rejected, got %v", err)
	}

	events := []normalizedTimelineEvent{{EventSeq: 1, StartMS: 0, EndMS: 20_000, RepresentativeMS: 5000, Title: "开场", Description: "描述", Importance: 4}}
	thinkReduceReply := "<THINK>汇总全片事件</THINK>\n" + `{"schema_version":"content-reduce-v1","one_line_summary":"全片一句话梗概","full_summary":"完整内容摘要","key_takeaways":["要点一"],"highlights":[{"event_id":1,"title":"开场看点","reason":"构图清晰","score":4}],"chapter_seeds":[{"title":"第一章","summary":"开场段落","event_ids":[1]}],"structured_facets":{"setting":[{"value":"室内","confidence":"high","event_ids":[1]}]},"tag_evidence":[{"label":"室内","facet_key":"setting","confidence":"high","reasoning":"客厅场景","event_ids":[1]}]}`
	if _, err := parseAndValidateReduceOutput(thinkReduceReply, events, 30_000, "sv-1", ""); err != nil {
		t.Fatalf("expected <THINK> prefixed JSON to pass Reduce validation: %v", err)
	}

	// 3. content_analysis 单次多模态请求超时上限提升至 300s，而交互式 video_qa_zoom 仍受 90s 硬上限约束。
	setupVideoServiceTestDB(t)
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url":       "https://vision.invalid/v1",
		"ai_vision_model":          "grok-vision",
		"ai_text_base_url":         "https://text.invalid/v1",
		"ai_text_model":            "grok-text",
		"content_analysis_enabled": true,
		"video_qa_enabled":         true,
	}).Error; err != nil {
		t.Fatal(err)
	}
	var observedRemaining atomic.Int64
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"ok":true}`)
	}))
	defer srv.Close()
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url": srv.URL + "/v1",
		"ai_text_base_url":   srv.URL + "/v1",
	}).Error; err != nil {
		t.Fatal(err)
	}

	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	origTransport := textAI.client.Transport
	textAI.client.Transport = roundTripFunc(func(req *http.Request) (*http.Response, error) {
		if dl, ok := req.Context().Deadline(); ok {
			observedRemaining.Store(int64(time.Until(dl)))
		}
		rt := origTransport
		if rt == nil {
			rt = http.DefaultTransport
		}
		return rt.RoundTrip(req)
	})
	routing, err := textAI.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	parts := []map[string]any{{"type": "text", "text": "check"}}
	if _, err := textAI.CompleteVision(context.Background(), AIPurposeContentAnalysis, routing.Purposes[AIPurposeContentAnalysis].Revision, "sys", parts, VisionCompletionOpts{Timeout: 300 * time.Second}); err != nil {
		t.Fatalf("CompleteVision(content_analysis) failed: %v", err)
	}
	if rem := time.Duration(observedRemaining.Load()); rem < 240*time.Second || rem > 305*time.Second {
		t.Fatalf("expected ~300s deadline for content_analysis vision call, got %v", rem)
	}
	if _, err := textAI.CompleteVision(context.Background(), AIPurposeVideoQAZoom, routing.Purposes[AIPurposeVideoQAZoom].Revision, "sys", parts, VisionCompletionOpts{Timeout: 300 * time.Second}); err != nil {
		t.Fatalf("CompleteVision(video_qa_zoom) failed: %v", err)
	}
	if rem := time.Duration(observedRemaining.Load()); rem <= 0 || rem > 95*time.Second {
		t.Fatalf("expected interactive video_qa_zoom clamped to <=90s, got %v", rem)
	}
}

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

func TestContentAnalysisDecoupledDirectSummaryOverridesAndPreservesGrounding(t *testing.T) {
	setupVideoServiceTestDB(t)
	dir := t.TempDir()
	srt := "1\n00:00:04,000 --> 00:00:11,000\n先在白板上画出数组和左右指针\n\n2\n00:00:42,000 --> 00:00:55,000\n右指针扩张后左指针按条件收缩，实时更新最短长度\n\n"
	video := seedContentAnalysisVideo(t, dir, "sliding-window-lecture.mp4", 90, srt)

	visionSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		textAIReply(w, `{
			"schema_version":"content-map-v1",
			"window_summary":"讲师在白板上推导滑动窗口算法。",
			"events":[
				{"start_ms":0,"end_ms":40000,"frame_cells":[1,2],"title":"画出数组与指针","description":"讲师在白板上画出示例数组并标出左右指针","visual_facts":["白板数组图示"],"ocr_texts":["left=0, right=0"],"audio_cues":["先在白板上画出数组和左右指针"],"scene_setting":"室内","mood":"专注","importance":4,"is_highlight":true,"highlight_reason":"初始化双指针","chapter_boundary_hint":true},
				{"start_ms":40000,"end_ms":90000,"frame_cells":[3,4],"title":"推导窗口收缩条件","description":"讲师逐步演示右指针扩张与左指针收缩过程并写出复杂度","visual_facts":["窗口收缩箭头"],"ocr_texts":["O(n)"],"audio_cues":["右指针扩张后左指针按条件收缩，实时更新最短长度"],"scene_setting":"室内","mood":"专注","importance":5,"is_highlight":true,"highlight_reason":"核心推导步骤","chapter_boundary_hint":true}
			]
		}`)
	}))
	defer visionSrv.Close()

	var (
		reduceCalls           atomic.Int64
		directSummaryCalls    atomic.Int64
		reduceHadJSONMode     atomic.Bool
		directHadNoJSON       atomic.Bool
		directHadContractKeys atomic.Bool
		directHadEventID      atomic.Bool
		directHadRoomNoise    atomic.Bool
		directLeaked          atomic.Bool
	)

	const (
		baselineOneLine = "基线：讲师讲解数组算法"
		baselineFull    = "基线：先画数组指针，再讲解窗口收缩。"
		directOneLine   = "讲师在白板上推导滑动窗口算法"
		directSummary   = "讲师先在白板上画出示例数组和左右指针，再逐步演示窗口扩张、左指针收缩并更新最短长度的完整推导。"
	)

	textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		bodyStr := string(raw)
		if strings.Contains(bodyStr, dir) || strings.Contains(bodyStr, video.Path) || strings.Contains(bodyStr, "secret-text-key-xyz") || strings.Contains(bodyStr, "secret-vision-key-xyz") {
			directLeaked.Store(true)
		}
		var req struct {
			ResponseFormat map[string]any `json:"response_format"`
			Messages       []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(raw, &req)
		sysPrompt := ""
		userPrompt := ""
		for _, m := range req.Messages {
			if m.Role == "system" {
				sysPrompt = m.Content
			} else if m.Role == "user" {
				userPrompt = m.Content
			}
		}

		if strings.Contains(sysPrompt, "content-reduce-v1") {
			reduceCalls.Add(1)
			if req.ResponseFormat != nil && req.ResponseFormat["type"] == "json_object" {
				reduceHadJSONMode.Store(true)
			}
			textAIReply(w, fmt.Sprintf(`{
				"schema_version":"content-reduce-v1",
				"one_line_summary":%q,
				"full_summary":%q,
				"key_takeaways":["基线要点一","基线要点二"],
				"highlights":[{"event_id":2,"title":"滑动窗口收缩推导","reason":"演示了指针收缩与 O(n) 复杂度","score":5}],
				"chapter_seeds":[
					{"title":"双指针初始化","summary":"画出数组与左右指针","event_ids":[1]},
					{"title":"窗口扩张与收缩","summary":"演示收缩条件与时间复杂度","event_ids":[2]}
				],
				"structured_facets":{
					"genre":[{"value":"算法讲解","confidence":"high","event_ids":[2]}],
					"setting":[{"value":"室内","confidence":"high","event_ids":[1]}],
					"mood":[{"value":"专注","confidence":"high","event_ids":[2]}]
				},
				"tag_evidence":[
					{"label":"算法讲解","facet_key":"genre","confidence":"high","reasoning":"白板推导滑动窗口","event_ids":[2]}
				]
			}`, baselineOneLine, baselineFull))
			return
		}

		directSummaryCalls.Add(1)
		if req.ResponseFormat == nil {
			directHadNoJSON.Store(true)
		}
		if strings.Contains(sysPrompt, "[ONE_LINE]") &&
			strings.Contains(sysPrompt, "[SUMMARY]") &&
			strings.Contains(sysPrompt, "[TAKEAWAYS]") &&
			strings.Contains(sysPrompt, "谁在做什么") &&
			strings.Contains(sysPrompt, "灯光") &&
			strings.Contains(sysPrompt, "卧室") &&
			strings.Contains(sysPrompt, "野外") &&
			strings.Contains(sysPrompt, "输出语言要求") {
			directHadContractKeys.Store(true)
		}
		if strings.Contains(userPrompt, "event_id") {
			directHadEventID.Store(true)
		}
		if strings.Contains(userPrompt, "地点：室内") || strings.Contains(userPrompt, "特殊地点：室内") {
			directHadRoomNoise.Store(true)
		}
		textAIReply(w, "<think>用一句大白话直说谁在做什么，不写灯光和室内背景。</think>\n"+
			"[ONE_LINE]\n"+directOneLine+"\n\n"+
			"[SUMMARY]\n"+directSummary+"\n\n"+
			"[TAKEAWAYS]\n"+
			"- 用左右指针表示当前滑动窗口区间\n"+
			"- 满足条件后移动左指针收缩窗口并刷新最短解\n"+
			"- 左右指针各遍历数组一次，时间复杂度 O(n)\n")
	}))
	defer textSrv.Close()

	configureContentAnalysisRouting(t, visionSrv.URL+"/v1", textSrv.URL+"/v1")
	textAI := NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
	t.Cleanup(svc.StopAndWait)
	svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		return syntheticTexturedFrame(w, h, int(atMS/1000)+1), nil
	}

	prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
	if err != nil {
		t.Fatalf("PrepareContentAnalysis failed: %v", err)
	}
	if prep.EstimatedReduceCalls != 2 {
		t.Fatalf("expected EstimatedReduceCalls=2 for decoupled reduce+direct_summary, got %d", prep.EstimatedReduceCalls)
	}

	start, err := svc.StartContentAnalysis(context.Background(), StartContentAnalysisRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       prep.SourceVersion,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		QualityTier:         prep.QualityTier,
		PurposeRevision:     prep.PurposeRevision,
		ConfirmedScope:      true,
	})
	if err != nil {
		t.Fatalf("StartContentAnalysis failed: %v", err)
	}
	doneJob := waitContentAnalysisJobDone(t, svc, start.JobID)
	if doneJob.Status != models.ContentAnalysisJobReady {
		t.Fatalf("expected job ready, got %+v", doneJob)
	}
	if reduceCalls.Load() != 1 || directSummaryCalls.Load() != 1 || doneJob.RequestCount != 3 {
		t.Fatalf("unexpected call counts: reduce=%d direct_summary=%d job.RequestCount=%d", reduceCalls.Load(), directSummaryCalls.Load(), doneJob.RequestCount)
	}
	if !reduceHadJSONMode.Load() || !directHadNoJSON.Load() || !directHadContractKeys.Load() {
		t.Fatalf("wire protocol mismatch: reduceJSON=%v directNoJSON=%v directContract=%v", reduceHadJSONMode.Load(), directHadNoJSON.Load(), directHadContractKeys.Load())
	}
	if directHadEventID.Load() || directHadRoomNoise.Load() || directLeaked.Load() {
		t.Fatalf("direct summary payload hygiene violation: hadEventID=%v hadRoomNoise=%v leaked=%v", directHadEventID.Load(), directHadRoomNoise.Load(), directLeaked.Load())
	}

	view, err := svc.GetAnalysis(context.Background(), video.ID)
	if err != nil {
		t.Fatalf("GetAnalysis failed: %v", err)
	}
	if view.OneLineSummary != directOneLine {
		t.Fatalf("OneLineSummary not overridden by direct summary pass: got=%q want=%q", view.OneLineSummary, directOneLine)
	}
	if view.FullSummary != directSummary {
		t.Fatalf("FullSummary not overridden by direct summary pass: got=%q want=%q", view.FullSummary, directSummary)
	}
	if len(view.KeyTakeaways) != 3 || view.KeyTakeaways[0] != "用左右指针表示当前滑动窗口区间" {
		t.Fatalf("KeyTakeaways not overridden by direct summary pass: %+v", view.KeyTakeaways)
	}
	if len(view.Warnings) != 0 {
		t.Fatalf("expected zero warnings on clean direct summary pass, got %+v", view.Warnings)
	}

	// Grounded structured outputs from Step 5a must remain 100% intact!
	if len(view.Highlights) != 1 || view.Highlights[0].EventSeq != 2 || view.Highlights[0].HighlightReason != "演示了指针收缩与 O(n) 复杂度" {
		t.Fatalf("Highlights grounding altered: %+v", view.Highlights)
	}
	if len(view.ChapterSeeds) != 2 || view.ChapterSeeds[0].Title != "双指针初始化" || view.ChapterSeeds[0].StartMS != 0 || view.ChapterSeeds[0].EndMS != 40_000 ||
		view.ChapterSeeds[1].Title != "窗口扩张与收缩" || view.ChapterSeeds[1].StartMS != 40_000 || view.ChapterSeeds[1].EndMS != 90_000 {
		t.Fatalf("ChapterSeeds grounding altered: %+v", view.ChapterSeeds)
	}
	if len(view.Facets) != 3 || len(view.TagEvidence) != 1 || view.TagEvidence[0].Label != "算法讲解" || len(view.TagEvidence[0].EvidenceSeqs) != 1 || view.TagEvidence[0].EvidenceSeqs[0] != 2 {
		t.Fatalf("Facets/TagEvidence grounding altered: facets=%+v evidence=%+v", view.Facets, view.TagEvidence)
	}

	// AnalysisFingerprint must match the final direct summary (not the stale Step 5a baseline).
	baselineEvents := make([]normalizedTimelineEvent, 0, len(view.Events))
	for _, ev := range view.Events {
		baselineEvents = append(baselineEvents, normalizedTimelineEvent{
			EventSeq:            ev.EventSeq,
			StartMS:             ev.StartMS,
			EndMS:               ev.EndMS,
			RepresentativeMS:    ev.RepresentativeMS,
			Title:               ev.Title,
			Description:         ev.Description,
			VisualFacts:         ev.VisualFacts,
			OCRTexts:            ev.OCRTexts,
			AudioCues:           ev.AudioCues,
			SceneSetting:        ev.SceneSetting,
			Mood:                ev.Mood,
			Importance:          ev.Importance,
			IsHighlight:         ev.IsHighlight,
			HighlightReason:     ev.HighlightReason,
			ChapterBoundaryHint: ev.ChapterBoundaryHint,
			ZoomRefined:         ev.ZoomRefined,
		})
	}
	baselineFP := computeAnalysisFingerprint(view.SourceVersion, view.SubtitleFingerprint, view.PipelineVersion, baselineOneLine, baselineFull, baselineEvents, view.ChapterSeeds, view.Facets)
	if view.AnalysisFingerprint == "" || view.AnalysisFingerprint == baselineFP {
		t.Fatalf("AnalysisFingerprint was not updated after direct summary override: fp=%q baselineFP=%q", view.AnalysisFingerprint, baselineFP)
	}
}

func TestContentAnalysisDirectSummaryFallbackKeepsBaselineOnFailureAndStub(t *testing.T) {
	const (
		baselineOneLine = "一对学生在看书"
		baselineFull    = "两个学生坐在桌边一起翻看教材并做笔记。"
	)
	baselineTakeaways := []string{"两人一起翻看教材", "轮流划重点并做笔记"}

	runCase := func(t *testing.T, name string, summaryHandler func(w http.ResponseWriter, textAI *TextAIService)) (*VideoContentAnalysisView, models.VideoContentAnalysisJob, int64) {
		t.Helper()
		setupVideoServiceTestDB(t)
		dir := t.TempDir()
		video := seedContentAnalysisVideo(t, dir, name+".mp4", 60, "")

		visionSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_, _ = io.Copy(io.Discard, r.Body)
			textAIReply(w, `{"schema_version":"content-map-v1","window_summary":"一对学生在看书","events":[{"start_ms":0,"end_ms":60000,"frame_cells":[1],"title":"一起看书","description":"两个学生在桌边看书并记笔记","visual_facts":["翻看教材"],"ocr_texts":[],"audio_cues":[],"importance":4,"is_highlight":true,"highlight_reason":"一起翻书做笔记"}]}`)
		}))
		t.Cleanup(visionSrv.Close)

		var textAI *TextAIService
		var directCalls atomic.Int64
		textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw, _ := io.ReadAll(r.Body)
			if strings.Contains(string(raw), "content-reduce-v1") {
				textAIReply(w, fmt.Sprintf(`{
					"schema_version":"content-reduce-v1",
					"one_line_summary":%q,
					"full_summary":%q,
					"key_takeaways":["两人一起翻看教材","轮流划重点并做笔记"],
					"highlights":[{"event_id":1,"title":"翻书做笔记","reason":"核心动作片段","score":4}],
					"chapter_seeds":[{"title":"看书学习","summary":"两人翻看教材做笔记","event_ids":[1]}],
					"structured_facets":{"genre":[{"value":"日常学习","confidence":"high","event_ids":[1]}]},
					"tag_evidence":[{"label":"日常学习","facet_key":"genre","confidence":"high","reasoning":"看书做笔记","event_ids":[1]}]
				}`, baselineOneLine, baselineFull))
				return
			}
			directCalls.Add(1)
			summaryHandler(w, textAI)
		}))
		t.Cleanup(textSrv.Close)

		configureContentAnalysisRouting(t, visionSrv.URL+"/v1", textSrv.URL+"/v1")
		textAI = NewTextAIService()
		t.Cleanup(textAI.Invalidate)
		svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
		t.Cleanup(svc.StopAndWait)
		svc.extractFrame = func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
			return syntheticTexturedFrame(w, h, int(atMS/1000)+1), nil
		}

		prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
		if err != nil {
			t.Fatalf("PrepareContentAnalysis failed: %v", err)
		}
		start, err := svc.StartContentAnalysis(context.Background(), StartContentAnalysisRequest{
			RequestID: uuid.NewString(), VideoID: video.ID, SourceVersion: prep.SourceVersion,
			SubtitleFingerprint: prep.SubtitleFingerprint, QualityTier: prep.QualityTier,
			PurposeRevision: prep.PurposeRevision, ConfirmedScope: true,
		})
		if err != nil {
			t.Fatalf("StartContentAnalysis failed: %v", err)
		}
		doneJob := waitContentAnalysisJobDone(t, svc, start.JobID)
		view, _ := svc.GetAnalysis(context.Background(), video.ID)
		return view, doneJob, directCalls.Load()
	}

	t.Run("http_500_falls_back_to_baseline", func(t *testing.T) {
		view, job, calls := runCase(t, "fallback-500", func(w http.ResponseWriter, _ *TextAIService) {
			w.WriteHeader(http.StatusInternalServerError)
		})
		if job.Status != models.ContentAnalysisJobReady || calls != 1 || job.RequestCount != 3 {
			t.Fatalf("expected ready with graceful fallback: job=%+v calls=%d", job, calls)
		}
		if view == nil || view.OneLineSummary != baselineOneLine || view.FullSummary != baselineFull || len(view.KeyTakeaways) != 2 || view.KeyTakeaways[0] != baselineTakeaways[0] {
			t.Fatalf("baseline summary not preserved on Step 5b 500: %+v", view)
		}
		if len(view.Facets) != 1 || len(view.ChapterSeeds) != 1 || len(view.Highlights) != 1 || len(view.TagEvidence) != 1 {
			t.Fatalf("grounded fields lost on fallback: %+v", view)
		}
		if len(view.Warnings) != 1 || view.Warnings[0] != "direct_summary_skipped" {
			t.Fatalf("expected direct_summary_skipped warning, got %+v", view.Warnings)
		}
	})

	t.Run("json_stub_without_markers_falls_back_to_baseline", func(t *testing.T) {
		view, job, calls := runCase(t, "fallback-json-stub", func(w http.ResponseWriter, _ *TextAIService) {
			textAIReply(w, `{"schema_version":"content-reduce-v1","one_line_summary":"不同摘要不应覆盖","full_summary":"桩返回JSON"}`)
		})
		if job.Status != models.ContentAnalysisJobReady || calls != 1 {
			t.Fatalf("expected ready on JSON stub fallback: job=%+v calls=%d", job, calls)
		}
		if view == nil || view.OneLineSummary != baselineOneLine || view.FullSummary != baselineFull {
			t.Fatalf("baseline summary not preserved on JSON stub: %+v", view)
		}
	})

	t.Run("incomplete_blocks_missing_summary_falls_back_to_baseline", func(t *testing.T) {
		view, job, calls := runCase(t, "fallback-missing-summary", func(w http.ResponseWriter, _ *TextAIService) {
			textAIReply(w, "[ONE_LINE]\n只有一句话但缺正文区块")
		})
		if job.Status != models.ContentAnalysisJobReady || calls != 1 {
			t.Fatalf("expected ready on incomplete block fallback: job=%+v calls=%d", job, calls)
		}
		if view == nil || view.OneLineSummary != baselineOneLine || view.FullSummary != baselineFull {
			t.Fatalf("baseline summary not preserved when [SUMMARY] missing: %+v", view)
		}
	})

	t.Run("config_invalidated_during_direct_summary_cancels_job", func(t *testing.T) {
		view, job, calls := runCase(t, "cancel-on-config-change", func(w http.ResponseWriter, textAI *TextAIService) {
			textAI.InvalidatePurpose(AIPurposeContentAnalysis)
			textAIReply(w, "[ONE_LINE]\n不应发布\n\n[SUMMARY]\n配置已失效不应落库。")
		})
		if job.Status != models.ContentAnalysisJobCancelled || job.ErrorCode != "content_analysis_config_changed" || calls != 1 {
			t.Fatalf("expected cancelled/config_changed when grant invalidated during Step 5b: job=%+v calls=%d", job, calls)
		}
		if view != nil {
			t.Fatalf("must not publish analysis after config invalidation: %+v", view)
		}
	})

	t.Run("allow_partial_skips_direct_summary_and_does_not_increment_requests", func(t *testing.T) {
		setupVideoServiceTestDB(t)
		dir := t.TempDir()
		video := seedContentAnalysisVideo(t, dir, "partial-skip-direct.mp4", 600, "")

		var reduceCalls, directCalls atomic.Int64
		textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw, _ := io.ReadAll(r.Body)
			if strings.Contains(string(raw), "content-reduce-v1") {
				reduceCalls.Add(1)
				textAIReply(w, fmt.Sprintf(`{"schema_version":"content-reduce-v1","one_line_summary":%q,"full_summary":%q,"key_takeaways":["局部汇总"],"highlights":[],"chapter_seeds":[{"title":"局部","summary":"概要","event_ids":[1,2,3,4]}],"structured_facets":{},"tag_evidence":[]}`, baselineOneLine, baselineFull))
				return
			}
			directCalls.Add(1)
			textAIReply(w, "[ONE_LINE]\n不应执行\n\n[SUMMARY]\nAllowPartial 不应触发 Step 5b。")
		}))
		defer textSrv.Close()

		configureContentAnalysisRouting(t, textSrv.URL+"/v1", textSrv.URL+"/v1")
		textAI := NewTextAIService()
		t.Cleanup(textAI.Invalidate)
		svc := NewContentAnalysisService(textAI, NewMediaWorkSlot())
		t.Cleanup(svc.StopAndWait)

		prep, err := svc.PrepareContentAnalysis(context.Background(), PrepareContentAnalysisRequest{VideoID: video.ID})
		if err != nil {
			t.Fatal(err)
		}
		info, _ := os.Stat(video.Path)
		vid := video.ID
		interrupted := models.VideoContentAnalysisJob{
			RequestID: uuid.NewString(), RequestDigest: "partial-direct-skip", VideoID: &vid,
			TitleSnapshot: "partial-skip-direct.mp4", Status: models.ContentAnalysisJobInterrupted, Revision: 1, Attempt: 1,
			SourceSize: video.Size, SourceModTimeNS: info.ModTime().UnixNano(), SourceVersion: prep.SourceVersion,
			AnalysisMode: models.ContentAnalysisModeVisualOnly, QualityTier: models.ContentAnalysisTierDetailed,
			PipelineVersion: contentAnalysisPipelineVersion, VisionModel: "vlm-test", TextModel: "llm-test",
			TotalWindows: 5, CompletedWindows: 4, DurationMS: 600_000,
		}
		if err := database.DB.Create(&interrupted).Error; err != nil {
			t.Fatal(err)
		}
		for i := 0; i < 4; i++ {
			ckpt := windowCheckpointPayload{
				WindowIndex: i, StartMS: int64(i) * 120_000, EndMS: int64(i+1) * 120_000,
				CellTimestamps: map[int]int64{1: int64(i)*120_000 + 5000},
				MapOutput: ContentMapOutput{
					SchemaVersion: contentMapSchemaVersion, WindowSummary: "ok",
					Events: []ContentMapEvent{{StartMS: int64(i) * 120_000, EndMS: int64(i+1) * 120_000, FrameCells: []int{1}, Title: fmt.Sprintf("段%d", i), Description: "内容", Importance: 3}},
				},
			}
			raw, _ := json.Marshal(ckpt)
			if err := database.DB.Create(&models.VideoContentAnalysisWindow{
				JobID: interrupted.ID, WindowIndex: i, StartMS: ckpt.StartMS, EndMS: ckpt.EndMS, Status: models.ContentAnalysisWindowCompleted, ResultJSON: string(raw),
			}).Error; err != nil {
				t.Fatal(err)
			}
		}

		resumed, err := svc.ResumeContentAnalysis(context.Background(), ResumeContentAnalysisRequest{
			JobID: interrupted.ID, RequestID: uuid.NewString(), PurposeRevision: prep.PurposeRevision, AllowPartial: true,
		})
		if err != nil {
			t.Fatal(err)
		}
		doneJob := waitContentAnalysisJobDone(t, svc, resumed.JobID)
		if doneJob.Status != models.ContentAnalysisJobReady || reduceCalls.Load() != 1 || directCalls.Load() != 0 || doneJob.RequestCount != 1 {
			t.Fatalf("allow_partial must skip Step 5b without incrementing requestCount: job=%+v reduce=%d direct=%d", doneJob, reduceCalls.Load(), directCalls.Load())
		}
	})
}

func TestParseDirectSummaryOutputPayloadBoundsAndAntiFluffPrompts(t *testing.T) {
	// 0. 核验 Map / Reduce / DirectSummary 三段提示词均贯彻“直白说清谁在做什么、禁灯光/普通室内废话、仅特殊地点点出地点”且不含文艺影评腔。
	for name, prompt := range map[string]string{
		"contentMapInstruction":           contentMapInstruction,
		"contentReduceInstruction":        contentReduceInstruction,
		"contentDirectSummaryInstruction": contentDirectSummaryInstruction,
	} {
		for _, required := range []string{"谁在做什么", "灯光", "卧室", "野外"} {
			if !strings.Contains(prompt, required) {
				t.Fatalf("%s missing direct-summary anti-fluff rule keyword %q", name, required)
			}
		}
		for _, bannedFluff := range []string{"私人影像策展人", "观影随笔", "情绪余味", "光影质感"} {
			if strings.Contains(prompt, bannedFluff) {
				t.Fatalf("%s must not encourage literary/film-critic fluff %q", name, bannedFluff)
			}
		}
	}

	// 1. 支持 <think>、Markdown 代码围栏、标题修饰、行内首行、多种列表符号与自动去重。
	fenced := "<think>提炼一句直白概括</think>\n```markdown\n" +
		"总结如下：\n\n" +
		"### [ONE_LINE]: 讲师在白板上推导滑动窗口算法\n\n" +
		"**[SUMMARY]**\n第一阶段先画出数组。\n\n\n第二阶段演示左右指针收缩。\n\n" +
		"[TAKEAWAYS]\n" +
		"- 要点一\n" +
		"* 要点二\n" +
		"• 要点三\n" +
		"1. 要点四\n" +
		"2、要点五\n" +
		"- 要点一\n" + // 重复项应去重
		"3.14 秒处给出边界条件\n" + // 不应误剥小数前缀
		"```"
	parsed, ok := parseDirectSummaryOutput(fenced)
	if !ok || parsed == nil {
		t.Fatalf("expected fenced decorated direct summary parsed cleanly")
	}
	if parsed.OneLineSummary != "讲师在白板上推导滑动窗口算法" {
		t.Fatalf("unexpected OneLineSummary: got %q", parsed.OneLineSummary)
	}
	if parsed.FullSummary != "第一阶段先画出数组。\n\n第二阶段演示左右指针收缩。" {
		t.Fatalf("unexpected paragraph normalization: %q", parsed.FullSummary)
	}
	if len(parsed.KeyTakeaways) != 6 || parsed.KeyTakeaways[0] != "要点一" || parsed.KeyTakeaways[5] != "3.14 秒处给出边界条件" {
		t.Fatalf("unexpected takeaways parsing: %+v", parsed.KeyTakeaways)
	}

	// 2. 缺 [TAKEAWAYS] 但具备有效 [ONE_LINE] + [SUMMARY] 时允许通过（由调用方保留 Step 5a 要点）。
	noTakeaways, ok := parseDirectSummaryOutput("[ONE_LINE]\n一对学生在看书\n\n[SUMMARY]\n两个学生并排翻看课本并记笔记。")
	if !ok || noTakeaways.OneLineSummary != "一对学生在看书" || len(noTakeaways.KeyTakeaways) != 0 {
		t.Fatalf("expected valid direct summary without takeaways: ok=%v parsed=%+v", ok, noTakeaways)
	}

	// 3. 拒绝 JSON、未闭合 <think>、超长 ONE_LINE（>80 runes 避免腰斩句子而回退 5a）、缺区块或纯噪声回复。
	for _, bad := range []string{
		`{"one_line_summary":"json","full_summary":"json"}`,
		"```json\n{\"schema_version\":\"content-reduce-v1\"}\n```",
		"<think>截断未闭合\n[ONE_LINE]\n一句话\n[SUMMARY]\n正文",
		"[ONE_LINE]\n" + strings.Repeat("字", 81) + "\n\n[SUMMARY]\n正文正常但一句概括超长应回退基线。",
		"[ONE_LINE]\n只有一句",
		"[SUMMARY]\n只有正文没有一句概括",
		"OK",
	} {
		if out, ok := parseDirectSummaryOutput(bad); ok || out != nil {
			t.Fatalf("expected rejected direct summary output for %q, got %+v", bad, out)
		}
	}

	// 4. 超长 120 事件时间线：脱敏密钥与绝对路径，过滤普通室内背景但保留特殊地点（如野外），严格受字数/字节双上限约束且不含 event_id。
	events := make([]normalizedTimelineEvent, 0, 120)
	for i := 0; i < 120; i++ {
		setting := "卧室"
		if i == 60 {
			setting = "野外"
		}
		events = append(events, normalizedTimelineEvent{
			EventSeq:     i + 1,
			StartMS:      int64(i) * 60_000,
			EndMS:        int64(i+1) * 60_000,
			Title:        fmt.Sprintf("段落%d", i+1),
			Description:  strings.Repeat("核心动作记录", 25) + " /Users/alice/private/secret.mp4 sk-text-secret sk-vision-secret",
			SceneSetting: setting,
			IsHighlight:  i == 60,
			Importance:   3,
		})
	}
	reduced := &validatedReduceResult{
		Events: events,
		ChapterSeeds: []ContentChapterSeed{
			{Title: "开篇", Summary: "引入 /Users/alice/private/doc.txt", StartMS: 0, EndMS: 3600_000, EventSeqs: []int{1}},
		},
		Facets: []ContentFacetView{
			{FacetKey: "setting", Value: "卧室", NormalizedValue: "卧室", Confidence: models.AITagConfidenceHigh, EvidenceSeqs: []int{1}},
			{FacetKey: "setting", Value: "野外", NormalizedValue: "野外", Confidence: models.AITagConfidenceHigh, EvidenceSeqs: []int{61}},
			{FacetKey: "mood", Value: "暖光氛围", NormalizedValue: "暖光氛围", Confidence: models.AITagConfidenceHigh, EvidenceSeqs: []int{1}},
		},
	}
	payload := buildDirectSummaryUserPayload(models.Video{ID: 7, Name: "lecture.mp4", Path: "/Users/alice/private/lecture.mp4"}, 120*60_000, models.ContentAnalysisModeVisualOnly, reduced, "sk-text-secret", "sk-vision-secret")
	if payload == "" || len([]rune(payload)) > contentDirectSummaryMaxRunes || len(payload) > contentDirectSummaryMaxBytes {
		t.Fatalf("direct summary payload out of bounds: runes=%d bytes=%d", len([]rune(payload)), len(payload))
	}
	for _, forbidden := range []string{"sk-text-secret", "sk-vision-secret", "/Users/alice/private", "event_id", "地点：卧室", "特殊地点：卧室", "暖光氛围"} {
		if strings.Contains(payload, forbidden) {
			t.Fatalf("direct summary payload leaked or contained forbidden token %q", forbidden)
		}
	}
	if !strings.Contains(payload, "特殊地点：野外") || !strings.Contains(payload, "地点：野外") {
		t.Fatalf("direct summary payload should keep unusual setting (野外): %s", payload)
	}
	if !strings.Contains(payload, "段落1") || !strings.Contains(payload, "段落61") || !strings.Contains(payload, "段落120") {
		t.Fatalf("direct summary payload should preserve opening, highlight, and ending beats")
	}
	// 空密钥调用安全且正常脱敏路径。
	if emptySecretPayload := buildDirectSummaryUserPayload(models.Video{ID: 7, Name: "lecture.mp4", Path: "/Users/alice/private/lecture.mp4"}, 60_000, models.ContentAnalysisModeVisualOnly, reduced, "", ""); emptySecretPayload == "" || strings.Contains(emptySecretPayload, "/Users/alice/private") {
		t.Fatalf("empty-secret payload failed path redaction: %q", emptySecretPayload)
	}
}
