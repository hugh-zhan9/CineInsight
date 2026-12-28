package services

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
	"unicode/utf8"
	"video-master/database"
	"video-master/models"
	"video-master/services/subtitleparser"

	"github.com/google/uuid"
)

type stubVisualZoomProvider struct {
	mu              sync.Mutex
	status          *VisionRouteStatus
	validateErr     error
	extractErr      error
	visionReply     string
	visionErr       error
	extractCalls    int
	visionCalls     int
	lastExtractReq  VisualZoomExtractRequest
	lastVisionReq   VisualZoomVisionRequest
	returnedBuffers [][]byte
	onVisionCalled  func(VisualZoomVisionRequest)
}

func (s *stubVisualZoomProvider) VisionStatus(_ context.Context) (*VisionRouteStatus, error) {
	if s.status == nil {
		return &VisionRouteStatus{Available: false, Reason: "unconfigured"}, nil
	}
	cp := *s.status
	return &cp, nil
}

func (s *stubVisualZoomProvider) ValidateVisionGrant(_ context.Context, purpose, revision string) error {
	if s.validateErr != nil {
		return s.validateErr
	}
	if purpose != AIPurposeVideoQAZoom || s.status == nil || !s.status.Available || revision != s.status.Revision {
		return ErrTextAIConfigChanged
	}
	return nil
}

func (s *stubVisualZoomProvider) ExtractZoomFrames(_ context.Context, req VisualZoomExtractRequest) ([]ZoomFrame, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.extractCalls++
	s.lastExtractReq = req
	if s.extractErr != nil {
		return nil, s.extractErr
	}
	count := req.MaxFrames
	if count <= 0 || count > 4 {
		count = 2
	}
	frames := make([]ZoomFrame, 0, count)
	s.returnedBuffers = nil
	for i := 0; i < count; i++ {
		iv := req.Intervals[i%len(req.Intervals)]
		atMS := iv.StartMS + (iv.EndMS-iv.StartMS)/2
		buf := []byte{0xff, 0xd8, 0xaa, byte(i + 1), 0xff, 0xd9}
		s.returnedBuffers = append(s.returnedBuffers, buf)
		frames = append(frames, ZoomFrame{
			Index:    i + 1,
			AtMS:     atMS,
			MimeType: "image/jpeg",
			JPEG:     buf,
		})
	}
	return frames, nil
}

func (s *stubVisualZoomProvider) CompleteZoomVision(_ context.Context, req VisualZoomVisionRequest) (string, error) {
	s.mu.Lock()
	s.visionCalls++
	s.lastVisionReq = req
	cb := s.onVisionCalled
	reply := s.visionReply
	err := s.visionErr
	s.mu.Unlock()
	if cb != nil {
		cb(req)
	}
	if err != nil {
		return "", err
	}
	return reply, nil
}

func videoQAFixture(t *testing.T, withSRT bool, handler http.HandlerFunc) (*VideoQAService, *TextAIService, models.Video, string, *stubContentAnalysisReader, *stubVisualZoomProvider) {
	t.Helper()
	video, source := notesFixture(t)
	if withSRT {
		text := "1\n00:00:00,000 --> 00:00:01,800\n今晚来到市中心航拍\n\n2\n00:00:02,100 --> 00:00:03,900\n这杯耶加雪菲香气很足\n\n3\n00:00:04,200 --> 00:00:05,900\n天快亮了\n\n"
		if err := os.WriteFile(subtitleparser.SRTPathForVideo(video.Path), []byte(text), 0600); err != nil {
			t.Fatal(err)
		}
	}
	server := httptest.NewServer(handler)
	t.Cleanup(func() {
		server.CloseClientConnections()
		server.Close()
	})
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url": server.URL + "/v1",
		"ai_tagging_model":    "qa-text-model",
		"ai_tagging_api_key":  "qa-super-secret-token",
		"video_qa_enabled":    true,
	}).Error; err != nil {
		t.Fatal(err)
	}
	durMS := chapterDuration(video)
	row := seedPersistedAnalysisRow(t, video, source, strings.Repeat("e", 64), durMS)
	reader := &stubContentAnalysisReader{view: makeSampleAnalysisView(row, durMS, AnalysisFreshnessFresh)}
	zoom := &stubVisualZoomProvider{
		status: &VisionRouteStatus{
			Available: true,
			Provider:  server.URL,
			Model:     "qa-vision-model",
			Revision:  "vision-rev-1",
		},
	}
	ai := NewTextAIService()
	t.Cleanup(ai.Invalidate)
	bookmarks := &BookmarkService{}
	svc := NewVideoQAService(ai, reader, zoom, bookmarks)
	t.Cleanup(svc.StopAndWait)
	return svc, ai, video, source, reader, zoom
}

func TestVideoQAPrepareModesAndDisabledGuard(t *testing.T) {
	svc, _, video, source, reader, _ := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"answer":"ok","grounded":true,"citations":[],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
	})
	ctx := context.Background()

	// Both analysis + SRT -> analysis_and_subtitle
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatalf("PrepareVideoQA failed: %v", err)
	}
	if !prep.CanAsk || prep.ContextMode != "analysis_and_subtitle" || prep.EventCount != 3 || prep.SubtitleSegmentCount != 3 || !prep.VisionZoomAvailable || prep.VisionRevision != "vision-rev-1" {
		t.Fatalf("unexpected prep: %+v", prep)
	}
	if strings.Contains(prep.Provider, "/v1") || strings.Contains(prep.Provider, "qa-super-secret-token") {
		t.Fatalf("provider disclosure leaked path or secret: %q", prep.Provider)
	}

	// No analysis, with SRT -> subtitle_only
	savedView := reader.view
	reader.view = nil
	prepSub, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatalf("PrepareVideoQA subtitle_only failed: %v", err)
	}
	if !prepSub.CanAsk || prepSub.ContextMode != "subtitle_only" || prepSub.SubtitleSegmentCount != 3 {
		t.Fatalf("unexpected subtitle_only prep: %+v", prepSub)
	}

	// Neither analysis nor SRT -> CanAsk=false, UnavailableReason="analysis_and_subtitle_missing"
	_ = os.Remove(subtitleparser.SRTPathForVideo(video.Path))
	prepNone, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatalf("PrepareVideoQA none failed: %v", err)
	}
	if prepNone.CanAsk || prepNone.ContextMode != "none" || prepNone.UnavailableReason != "analysis_and_subtitle_missing" {
		t.Fatalf("expected CanAsk=false/analysis_and_subtitle_missing, got %+v", prepNone)
	}

	// Analysis only -> analysis_only
	reader.view = savedView
	prepOnly, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil || !prepOnly.CanAsk || prepOnly.ContextMode != "analysis_only" {
		t.Fatalf("expected analysis_only, got %+v err=%v", prepOnly, err)
	}

	// Disabled flag -> Prepare returns CanAsk=false/qa_disabled, AskVideo fails with ErrVideoQADisabled
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("video_qa_enabled", false).Error; err != nil {
		t.Fatal(err)
	}
	prepDisabled, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil || prepDisabled.CanAsk || prepDisabled.UnavailableReason != "qa_disabled" {
		t.Fatalf("expected qa_disabled preparation, got %+v err=%v", prepDisabled, err)
	}
	if _, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prepOnly.AnalysisFingerprint,
		ProviderRevision:    prepOnly.ProviderRevision,
		Question:            "已关闭用途时提问",
		ConfirmedDisclosure: true,
	}); !errors.Is(err, ErrVideoQADisabled) {
		t.Fatalf("expected ErrVideoQADisabled, got %v", err)
	}
}

func TestVideoQAAskTextOnlyMultiTurnCitationVerificationAndRedaction(t *testing.T) {
	var seenBodies []string
	var mu sync.Mutex
	var capturedPath atomic.Value
	svc, _, video, source, _, _ := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		mu.Lock()
		seenBodies = append(seenBodies, string(raw))
		callIdx := len(seenBodies)
		mu.Unlock()
		if strings.Contains(string(raw), `"image_url"`) {
			t.Errorf("default VideoQA must send 0 images, got image_url in body")
		}
		if p, ok := capturedPath.Load().(string); ok && p != "" && strings.Contains(string(raw), p) {
			t.Errorf("outbound payload leaked local path")
		}
		if strings.Contains(string(raw), "qa-super-secret-token") {
			t.Errorf("outbound payload leaked secret")
		}
		if callIdx == 1 {
			// 1 valid event citation (with out-of-range start/end that must be clamped to [2000, 4000]),
			// 1 duplicate >=80% overlap citation (must be deduped),
			// 1 fabricated ref_id 999 (must be dropped + increment DroppedCitations + add notice),
			// 1 valid suggested zoom range + 1 out-of-range zoom range (must be dropped).
			textAIReply(w, `{
				"answer": "咖啡手冲片段在 00:02 附近，包装显示是耶加雪菲。",
				"grounded": true,
				"citations": [
					{"ref_type": "event", "ref_id": 2, "start_ms": 1800, "end_ms": 99999, "label": "手冲咖啡"},
					{"ref_type": "event", "ref_id": 2, "start_ms": 2000, "end_ms": 4000, "label": "重复片段"},
					{"ref_type": "event", "ref_id": 999, "start_ms": 1000, "end_ms": 2000, "label": "捏造片段"}
				],
				"needs_visual_zoom": true,
				"suggested_zoom_ranges": [
					{"start_ms": 2000, "end_ms": 3500, "reason": "看清豆袋小字"},
					{"start_ms": 125000, "end_ms": 130000, "reason": "越界应丢弃"}
				]
			}`)
			return
		}
		textAIReply(w, `{"answer":"第二轮回答：最后是天台日出。","grounded":true,"citations":[{"ref_type":"event","ref_id":3,"start_ms":4000,"end_ms":6000,"label":"天台日出"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
	})
	capturedPath.Store(video.Path)

	ctx := context.Background()
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	reqID := uuid.NewString()
	ans1, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           reqID,
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "视频里冲的是什么咖啡？",
		ConfirmedDisclosure: true,
	})
	if err != nil {
		t.Fatalf("AskVideo turn 1 failed: %v", err)
	}
	if ans1.SessionID == "" || ans1.TurnID == "" || ans1.UsedVisualZoom || !ans1.Grounded {
		t.Fatalf("unexpected ans1 metadata: %+v", ans1)
	}
	if len(ans1.Citations) != 1 {
		t.Fatalf("expected exactly 1 verified deduplicated citation, got %+v", ans1.Citations)
	}
	c0 := ans1.Citations[0]
	if c0.StartMS != 2000 || c0.EndMS != 4000 || !c0.Clamped {
		t.Fatalf("citation was not clamped to event bounds [2000, 4000]: %+v", c0)
	}
	if !strings.Contains(c0.FrameURL, fmt.Sprintf("/preview/frame/%d?ms=", video.ID)) || !strings.Contains(c0.FrameURL, "source_version=") {
		t.Fatalf("invalid FrameURL: %q", c0.FrameURL)
	}
	if ans1.DroppedCitations != 1 || len(ans1.Notices) == 0 {
		t.Fatalf("expected DroppedCitations=1 + honest notice for fabricated ref_id, got dropped=%d notices=%v", ans1.DroppedCitations, ans1.Notices)
	}
	if !ans1.NeedsVisualZoom || len(ans1.SuggestedZoomRanges) != 1 || ans1.SuggestedZoomRanges[0].StartMS != 2000 || ans1.EstimatedZoomFrames <= 0 || ans1.EstimatedZoomFrames > 4 {
		t.Fatalf("unexpected validated zoom suggestions: %+v", ans1)
	}

	// Reusing the same RequestID must return ErrVideoQARequestUsed.
	if _, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           reqID,
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "重复请求",
		ConfirmedDisclosure: true,
	}); !errors.Is(err, ErrVideoQARequestUsed) {
		t.Fatalf("expected ErrVideoQARequestUsed, got %v", err)
	}

	// Turn 2 reuses SessionID and carries Turn 1 history in outbound context.
	ans2, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		SessionID:           ans1.SessionID,
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "最后去了哪里？",
		ConfirmedDisclosure: true,
	})
	if err != nil {
		t.Fatalf("AskVideo turn 2 failed: %v", err)
	}
	if ans2.SessionID != ans1.SessionID || len(ans2.Citations) != 1 || ans2.Citations[0].StartMS != 4000 {
		t.Fatalf("unexpected turn 2 result: %+v", ans2)
	}
	mu.Lock()
	secondBody := seenBodies[1]
	mu.Unlock()
	if !strings.Contains(secondBody, "耶加雪菲") {
		t.Fatalf("turn 2 outbound payload did not include turn 1 history")
	}
}

func TestVideoQALongVideoContextBudgetAndTimeRecall(t *testing.T) {
	durationMS := int64(90 * 60 * 1000) // 90 minutes
	events := make([]TimelineEventView, 0, 180)
	for i := 1; i <= 180; i++ {
		start := int64(i-1) * 30000
		end := start + 30000
		title := fmt.Sprintf("常规片段 %d", i)
		desc := strings.Repeat("这是一段较长的画面细节描述文本用于测试长视频预算截断。", 4)
		if i == 85 { // 42:00 - 42:30
			title = "关键白板公式推导"
			desc = "讲师在黑板上写下贝叶斯公式并展示红色激光笔指示。"
		}
		events = append(events, TimelineEventView{
			EventSeq:         i,
			StartMS:          start,
			EndMS:            end,
			RepresentativeMS: start + 15000,
			Title:            title,
			Description:      desc,
			Importance:       2,
		})
	}
	cues := make([]chapterCue, 0, 600)
	for i := 1; i <= 600; i++ {
		start := int64(i-1) * 9000
		end := start + 8000
		txt := "日常过渡旁白句子内容填充" + strings.Repeat("文字", 8)
		if i == 281 { // ~42:00
			txt = "这里我们重点看贝叶斯公式的后验概率推导"
		}
		cues = append(cues, chapterCue{ID: i, StartMS: start, EndMS: end, Text: txt})
	}
	analysis := &VideoContentAnalysisView{
		ID:             10,
		VideoID:        1,
		DurationMS:     durationMS,
		OneLineSummary: "90分钟公开课",
		FullSummary:    strings.Repeat("课程摘要内容。", 60),
		Events:         events,
	}
	built := buildVideoQAContext(
		models.Video{ID: 1, Name: "lecture.mp4", Path: "/Users/secret/lecture.mp4"},
		durationMS,
		analysis,
		cues,
		nil,
		nil,
		"第42分钟讲师写的贝叶斯公式是什么？",
		"test-api-key-123",
	)
	if utf8.RuneCountInString(built.JSONText) > videoQAMaxContextRunes {
		t.Fatalf("context exceeded rune budget: %d > %d", utf8.RuneCountInString(built.JSONText), videoQAMaxContextRunes)
	}
	if len(built.JSONText) > videoQAMaxContextBytes {
		t.Fatalf("context exceeded byte budget: %d > %d", len(built.JSONText), videoQAMaxContextBytes)
	}
	if _, ok := built.SentEvents[85]; !ok {
		t.Fatalf("expected event 85 (42:00 贝叶斯公式) to be recalled into SentEvents")
	}
	if _, ok := built.SentCues[281]; !ok {
		t.Fatalf("expected cue 281 (42:00 贝叶斯公式) to be recalled into SentCues")
	}
	if strings.Contains(built.JSONText, "/Users/secret") {
		t.Fatalf("context leaked local path")
	}
}

func TestVideoQACancelPreCancelTombstoneAndInflightCancel(t *testing.T) {
	var outboundCalls atomic.Int64
	inflightStarted := make(chan struct{}, 1)
	releaseHandler := make(chan struct{})
	defer close(releaseHandler)
	svc, _, video, source, _, _ := videoQAFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		outboundCalls.Add(1)
		select {
		case inflightStarted <- struct{}{}:
		default:
		}
		select {
		case <-r.Context().Done():
		case <-releaseHandler:
		}
	})
	ctx := context.Background()
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}

	// 1. Pre-cancel tombstone before AskVideo starts -> 0 outbound calls.
	preCancelID := uuid.NewString()
	st, err := svc.CancelVideoQA(ctx, preCancelID)
	if err != nil || st.Status != "cancelled" {
		t.Fatalf("CancelVideoQA pre-cancel failed: st=%+v err=%v", st, err)
	}
	_, err = svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           preCancelID,
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "已被提前取消的问题",
		ConfirmedDisclosure: true,
	})
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("expected context.Canceled for pre-cancelled request, got %v", err)
	}
	if outboundCalls.Load() != 0 {
		t.Fatalf("pre-cancelled request must not call LLM, calls=%d", outboundCalls.Load())
	}

	// 2. Inflight cancel aborts running HTTP call cleanly.
	inflightID := uuid.NewString()
	errCh := make(chan error, 1)
	go func() {
		_, askErr := svc.AskVideo(ctx, AskVideoRequest{
			RequestID:           inflightID,
			VideoID:             video.ID,
			SourceVersion:       source,
			AnalysisFingerprint: prep.AnalysisFingerprint,
			ProviderRevision:    prep.ProviderRevision,
			Question:            "运行中被取消的问题",
			ConfirmedDisclosure: true,
		})
		errCh <- askErr
	}()
	select {
	case <-inflightStarted:
	case <-time.After(3 * time.Second):
		t.Fatal("inflight request did not start")
	}
	if st, err := svc.CancelVideoQA(ctx, inflightID); err != nil || st.Status != "cancelled" {
		t.Fatalf("CancelVideoQA inflight failed: st=%+v err=%v", st, err)
	}
	select {
	case askErr := <-errCh:
		if !errors.Is(askErr, context.Canceled) {
			t.Fatalf("expected context.Canceled after inflight cancel, got %v", askErr)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("inflight AskVideo did not return after cancel")
	}
}

func TestVideoQAOptInVisualZoomAndBookmarkSaveAndStopWipe(t *testing.T) {
	svc, _, video, source, _, zoom := videoQAFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"answer":"text fallback","grounded":true,"citations":[],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
	})
	zoom.visionReply = `{"answer":"放大画面后可以看到咖啡豆袋上写着水洗耶加雪菲。","grounded":true,"citations":[{"ref_type":"zoom_frame","ref_id":1,"start_ms":2000,"end_ms":3500,"label":"豆袋特写"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`
	ctx := context.Background()
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}

	// Missing ConfirmedImages must fail with ErrVideoQAZoomInvalid.
	if _, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "看清豆袋上的字",
		ConfirmedDisclosure: true,
		VisualZoom: &VideoQAVisualZoomConfirmation{
			VisionRevision:  prep.VisionRevision,
			Ranges:          []TimeIntervalMS{{StartMS: 2000, EndMS: 3500}},
			MaxFrames:       2,
			ConfirmedImages: false,
		},
	}); !errors.Is(err, ErrVideoQAZoomInvalid) {
		t.Fatalf("expected ErrVideoQAZoomInvalid without ConfirmedImages, got %v", err)
	}

	// Wrong VisionRevision fails closed with ErrVideoQAZoomInvalid.
	if _, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "看清豆袋上的字",
		ConfirmedDisclosure: true,
		VisualZoom: &VideoQAVisualZoomConfirmation{
			VisionRevision:  "stale-vision-rev",
			Ranges:          []TimeIntervalMS{{StartMS: 2000, EndMS: 3500}},
			MaxFrames:       2,
			ConfirmedImages: true,
		},
	}); !errors.Is(err, ErrVideoQAZoomInvalid) {
		t.Fatalf("expected ErrVideoQAZoomInvalid for mismatched VisionRevision, got %v", err)
	}

	// Too many ranges (>2) fails with ErrVideoQAZoomInvalid.
	if _, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "太多区间",
		ConfirmedDisclosure: true,
		VisualZoom: &VideoQAVisualZoomConfirmation{
			VisionRevision:  prep.VisionRevision,
			Ranges:          []TimeIntervalMS{{StartMS: 0, EndMS: 1000}, {StartMS: 1000, EndMS: 2000}, {StartMS: 2000, EndMS: 3000}},
			MaxFrames:       2,
			ConfirmedImages: true,
		},
	}); !errors.Is(err, ErrVideoQAZoomInvalid) {
		t.Fatalf("expected ErrVideoQAZoomInvalid for >2 zoom ranges, got %v", err)
	}

	// Valid two-step Visual Zoom-in succeeds, zeroes JPEG buffers, and verifies zoom_frame citation.
	ans, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "豆袋上写的什么字？",
		ConfirmedDisclosure: true,
		VisualZoom: &VideoQAVisualZoomConfirmation{
			VisionRevision:  prep.VisionRevision,
			Ranges:          []TimeIntervalMS{{StartMS: 2000, EndMS: 3500}},
			MaxFrames:       2,
			ConfirmedImages: true,
		},
	})
	if err != nil {
		t.Fatalf("AskVideo zoom failed: %v", err)
	}
	if !ans.UsedVisualZoom || ans.VisualFramesSent == 0 || len(ans.Citations) != 1 || ans.Citations[0].RefType != "zoom_frame" {
		t.Fatalf("unexpected zoom answer: %+v", ans)
	}
	for _, buf := range zoom.returnedBuffers {
		if !bytes.Equal(buf, make([]byte, len(buf))) {
			t.Fatalf("ZoomFrame JPEG buffer was not zeroed after call: %x", buf)
		}
	}

	// SaveVideoQAToBookmark persists verified CitationIndex into bookmarks table via BookmarkService.Save.
	bm, err := svc.SaveVideoQAToBookmark(ctx, SaveVideoQABookmarkRequest{
		SessionID:     ans.SessionID,
		TurnID:        ans.TurnID,
		CitationIndex: 0,
		Title:         "豆袋特写笔记",
	})
	if err != nil {
		t.Fatalf("SaveVideoQAToBookmark failed: %v", err)
	}
	if bm.VideoID != video.ID || bm.StartMS != ans.Citations[0].StartMS || bm.Title != "豆袋特写笔记" {
		t.Fatalf("unexpected saved bookmark: %+v", bm)
	}

	// Out-of-range CitationIndex rejected.
	if _, err := svc.SaveVideoQAToBookmark(ctx, SaveVideoQABookmarkRequest{
		SessionID:     ans.SessionID,
		TurnID:        ans.TurnID,
		CitationIndex: 5,
	}); !errors.Is(err, ErrVideoQAInvalid) {
		t.Fatalf("expected ErrVideoQAInvalid for out-of-range citation_index, got %v", err)
	}

	// StopAndWait wipes ephemeral sessions; Reopen allows fresh sessions while old session returns ErrVideoQASessionExpired.
	svc.StopAndWait()
	svc.Reopen()
	if _, err := svc.SaveVideoQAToBookmark(ctx, SaveVideoQABookmarkRequest{
		SessionID:     ans.SessionID,
		TurnID:        ans.TurnID,
		CitationIndex: 0,
	}); !errors.Is(err, ErrVideoQASessionExpired) {
		t.Fatalf("expected ErrVideoQASessionExpired after StopAndWait, got %v", err)
	}
}

func TestVideoQAVerifyCitationsCapAndZoomFrameGuards(t *testing.T) {
	sentEvents := make(map[int]TimelineEventView, 12)
	var citParts []string
	for i := 1; i <= 12; i++ {
		start := int64((i - 1) * 5000)
		end := start + 4000
		sentEvents[i] = TimelineEventView{EventSeq: i, StartMS: start, EndMS: end, Title: fmt.Sprintf("事件%d", i)}
		citParts = append(citParts, fmt.Sprintf(`{"ref_type":"event","ref_id":%d,"start_ms":%d,"end_ms":%d,"label":"事件%d"}`, i, start, end, i))
	}
	// Include a zoom_frame citation while usedZoom=false -> must be dropped.
	citParts = append(citParts, `{"ref_type":"zoom_frame","ref_id":1,"start_ms":1000,"end_ms":3000,"label":"非法补帧引用"}`)
	raw := fmt.Sprintf(`{"answer":"多段核验","grounded":true,"citations":[%s],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`, strings.Join(citParts, ","))

	verified, err := verifyVideoQAResponse(raw, 42, "sv-1", 120000, sentEvents, nil, nil, false)
	if err != nil {
		t.Fatalf("verifyVideoQAResponse failed: %v", err)
	}
	if len(verified.Citations) != videoQAMaxCitations {
		t.Fatalf("expected citations capped at %d, got %d", videoQAMaxCitations, len(verified.Citations))
	}
	if verified.DroppedCitations != 1 {
		t.Fatalf("expected 1 dropped zoom_frame citation when usedZoom=false, got %d", verified.DroppedCitations)
	}
	for i := 1; i < len(verified.Citations); i++ {
		if verified.Citations[i].StartMS < verified.Citations[i-1].StartMS {
			t.Fatalf("citations not sorted ascending: %+v", verified.Citations)
		}
	}
}

func TestVideoQAZoomRedactsDistinctVisionAPIKey(t *testing.T) {
	svc, _, video, source, _, zoom := videoQAFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	})
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url": "http://127.0.0.1:9999/v1",
		"ai_vision_model":    "qa-vision-model",
		"ai_vision_api_key":  "vision-only-secret-xyz",
	}).Error; err != nil {
		t.Fatal(err)
	}
	zoom.visionReply = `{"answer":"已核验","grounded":true,"citations":[],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`
	ctx := context.Background()
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "包含 vision-only-secret-xyz 的问题",
		ConfirmedDisclosure: true,
		VisualZoom: &VideoQAVisualZoomConfirmation{
			VisionRevision:  prep.VisionRevision,
			Ranges:          []TimeIntervalMS{{StartMS: 2000, EndMS: 3500}},
			MaxFrames:       2,
			ConfirmedImages: true,
		},
	}); err != nil {
		t.Fatalf("AskVideo zoom failed: %v", err)
	}
	if strings.Contains(zoom.lastVisionReq.TextPayload, "vision-only-secret-xyz") {
		t.Fatalf("zoom vision payload leaked distinct vision API key")
	}
}

func qaToolCallsReply(w http.ResponseWriter, calls []map[string]any) {
	_ = json.NewEncoder(w).Encode(map[string]any{
		"choices": []any{map[string]any{
			"finish_reason": "tool_calls",
			"message": map[string]any{
				"role":       "assistant",
				"content":    nil,
				"tool_calls": calls,
			},
		}},
	})
}

func TestVideoQAAgentLoopMultiToolFrameInspectionAndMemoryWipe(t *testing.T) {
	var round atomic.Int64
	var seenBodies []string
	var mu sync.Mutex
	var capturedPath atomic.Value

	svc, _, video, source, _, zoom := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		bodyStr := string(raw)
		mu.Lock()
		seenBodies = append(seenBodies, bodyStr)
		mu.Unlock()
		if strings.Contains(bodyStr, "qa-super-secret-token") {
			t.Errorf("agent loop leaked API key")
		}
		if p, ok := capturedPath.Load().(string); ok && p != "" && strings.Contains(bodyStr, p) {
			t.Errorf("agent loop leaked local path")
		}
		switch round.Add(1) {
		case 1:
			qaToolCallsReply(w, []map[string]any{
				{
					"id":   "call_overview",
					"type": "function",
					"function": map[string]any{
						"name":      "get_video_overview",
						"arguments": `{}`,
					},
				},
				{
					"id":   "call_sub",
					"type": "function",
					"function": map[string]any{
						"name":      "search_subtitles",
						"arguments": `{"query":"耶加雪菲"}`,
					},
				},
			})
		case 2:
			qaToolCallsReply(w, []map[string]any{
				{
					"id":   "call_events",
					"type": "function",
					"function": map[string]any{
						"name":      "list_timeline_events",
						"arguments": `{"only_highlights":false}`,
					},
				},
				{
					"id":   "call_frames",
					"type": "function",
					"function": map[string]any{
						"name":      "inspect_video_frames",
						"arguments": `{"start_ms":2000,"end_ms":3800,"frame_count":2,"reason":"查看豆袋文字"}`,
					},
				},
			})
		default:
			// Includes 1 valid cue, 1 valid event, 1 valid frame, and 1 fabricated frame ID 99 (must be dropped).
			textAIReply(w, `{
				"answer": "片中在 00:02 附近手冲的是水洗耶加雪菲，台词也提到香气很足。",
				"grounded": true,
				"citations": [
					{"ref_type": "cue", "ref_id": 2, "start_ms": 2100, "end_ms": 3900, "label": "耶加雪菲台词"},
					{"ref_type": "event", "ref_id": 3, "start_ms": 4000, "end_ms": 6000, "label": "天台日出"},
					{"ref_type": "frame", "ref_id": 1, "start_ms": 2000, "end_ms": 3500, "label": "豆袋特写"},
					{"ref_type": "frame", "ref_id": 99, "start_ms": 1000, "end_ms": 2000, "label": "捏造帧"}
				],
				"needs_visual_zoom": false,
				"suggested_zoom_ranges": []
			}`)
		}
	})
	capturedPath.Store(video.Path)
	zoom.visionReply = `{"observations":[{"frame_id":1,"at_ms":2900,"visual_summary":"白色豆袋写着水洗耶加雪菲","ocr_texts":["耶加雪菲"]}],"summary":"镜头特写展示水洗耶加雪菲豆袋"}`

	ctx := context.Background()
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	ans, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "手冲的是什么豆子？画面上写着什么？",
		ConfirmedDisclosure: true,
		AutoToolLoop:        true,
	})
	if err != nil {
		t.Fatalf("AskVideo agent loop failed: %v", err)
	}
	if !ans.Grounded || !ans.UsedVisualZoom || ans.VisualFramesSent != 2 {
		t.Fatalf("unexpected agent loop answer flags: %+v", ans)
	}
	if len(ans.ToolSteps) != 4 {
		t.Fatalf("expected 4 tool steps, got %+v", ans.ToolSteps)
	}
	wantTools := []string{"get_video_overview", "search_subtitles", "list_timeline_events", "inspect_video_frames"}
	for i, name := range wantTools {
		if ans.ToolSteps[i].Tool != name {
			t.Fatalf("step %d tool=%q want %q", i, ans.ToolSteps[i].Tool, name)
		}
	}
	if ans.DroppedCitations != 1 {
		t.Fatalf("expected 1 dropped fabricated frame citation, got %d (citations=%+v)", ans.DroppedCitations, ans.Citations)
	}
	if len(ans.Citations) < 2 {
		t.Fatalf("expected verified citations, got %+v", ans.Citations)
	}
	for _, buf := range zoom.returnedBuffers {
		if !bytes.Equal(buf, make([]byte, len(buf))) {
			t.Fatalf("agent loop did not wipe ZoomFrame JPEG buffer: %x", buf)
		}
	}
}

func TestVideoQAAgentLoopHardRoundCapAndFrameBudgetCap(t *testing.T) {
	var llmCalls atomic.Int64
	var finalSawTools atomic.Bool

	svc, _, video, source, _, zoom := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		n := llmCalls.Add(1)
		if n <= videoQAAgentMaxToolRounds {
			// Hallucinate endless inspect_video_frames(frame_count=4) every round.
			qaToolCallsReply(w, []map[string]any{{
				"id":   fmt.Sprintf("call_loop_%d", n),
				"type": "function",
				"function": map[string]any{
					"name":      "inspect_video_frames",
					"arguments": `{"start_ms":1000,"end_ms":5000,"frame_count":4,"reason":"继续看帧"}`,
				},
			}})
			return
		}
		if _, hasTools := body["tools"]; hasTools {
			finalSawTools.Store(true)
		}
		textAIReply(w, `{"answer":"已达到预算后总结完毕。","grounded":true,"citations":[{"ref_type":"frame","ref_id":1,"start_ms":2000,"end_ms":4000,"label":"首帧"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
	})
	zoom.visionReply = `{"summary":"画面清晰"}`

	ctx := context.Background()
	prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
	if err != nil {
		t.Fatal(err)
	}
	ans, err := svc.AskVideo(ctx, AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       source,
		AnalysisFingerprint: prep.AnalysisFingerprint,
		SubtitleFingerprint: prep.SubtitleFingerprint,
		ProviderRevision:    prep.ProviderRevision,
		Question:            "不断抽帧测试上限",
		ConfirmedDisclosure: true,
		AutoToolLoop:        true,
	})
	if err != nil {
		t.Fatalf("AskVideo bounded loop failed: %v", err)
	}
	if llmCalls.Load() != videoQAAgentMaxToolRounds+1 {
		t.Fatalf("expected %d LLM calls (4 tool rounds + 1 final synthesis), got %d", videoQAAgentMaxToolRounds+1, llmCalls.Load())
	}
	if finalSawTools.Load() {
		t.Fatalf("final synthesis call must omit tools")
	}
	if ans.VisualFramesSent != videoQAAgentMaxTotalFrames {
		t.Fatalf("expected VisualFramesSent capped at %d, got %d", videoQAAgentMaxTotalFrames, ans.VisualFramesSent)
	}
	if zoom.extractCalls != 2 {
		t.Fatalf("expected 2 ExtractZoomFrames calls (4 + 2 = 6 frames) before budget exhaustion, got %d", zoom.extractCalls)
	}
}

func TestVideoQAAgentLoopFailedVisionStillConsumesFrameBudgetAndPlainFallbackIsUngrounded(t *testing.T) {
	t.Run("failed_vision_uploads_count_against_6_frame_cap", func(t *testing.T) {
		var llmCalls atomic.Int64
		var totalFramesPassedToVision atomic.Int64

		svc, _, video, source, _, zoom := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
			n := llmCalls.Add(1)
			if n <= videoQAAgentMaxToolRounds {
				qaToolCallsReply(w, []map[string]any{{
					"id":   fmt.Sprintf("call_fail_v_%d", n),
					"type": "function",
					"function": map[string]any{
						"name":      "inspect_video_frames",
						"arguments": `{"start_ms":1000,"end_ms":5000,"frame_count":4,"reason":"重试看帧"}`,
					},
				}})
				return
			}
			// Model tries to cite frame 1 even though vision failed -> must be dropped.
			textAIReply(w, `{"answer":"视觉服务异常，已基于文本尽力作答。","grounded":false,"citations":[{"ref_type":"frame","ref_id":1,"start_ms":2000,"end_ms":4000,"label":"失败帧"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
		})
		zoom.visionErr = ErrTextAIFailed
		zoom.onVisionCalled = func(req VisualZoomVisionRequest) {
			totalFramesPassedToVision.Add(int64(len(req.Frames)))
		}

		ctx := context.Background()
		prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
		if err != nil {
			t.Fatal(err)
		}
		ans, err := svc.AskVideo(ctx, AskVideoRequest{
			RequestID:           uuid.NewString(),
			VideoID:             video.ID,
			SourceVersion:       source,
			AnalysisFingerprint: prep.AnalysisFingerprint,
			SubtitleFingerprint: prep.SubtitleFingerprint,
			ProviderRevision:    prep.ProviderRevision,
			Question:            "画面细节是什么？",
			ConfirmedDisclosure: true,
			AutoToolLoop:        true,
		})
		if err != nil {
			t.Fatalf("AskVideo failed: %v", err)
		}
		if totalFramesPassedToVision.Load() != videoQAAgentMaxTotalFrames {
			t.Fatalf("expected total frames uploaded to CompleteZoomVision capped at %d even on visionErr, got %d",
				videoQAAgentMaxTotalFrames, totalFramesPassedToVision.Load())
		}
		if zoom.extractCalls != 2 || zoom.visionCalls != 2 {
			t.Fatalf("expected exactly 2 extract+vision cycles (4+2=6), got extract=%d vision=%d", zoom.extractCalls, zoom.visionCalls)
		}
		if ans.VisualFramesSent != videoQAAgentMaxTotalFrames || !ans.UsedVisualZoom {
			t.Fatalf("expected VisualFramesSent=%d and UsedVisualZoom=true, got %+v", videoQAAgentMaxTotalFrames, ans)
		}
		if len(ans.Citations) != 0 || ans.DroppedCitations != 1 {
			t.Fatalf("citations referencing failed vision frames must be dropped: citations=%+v dropped=%d", ans.Citations, ans.DroppedCitations)
		}
	})

	t.Run("plain_text_final_fallback_sets_grounded_false", func(t *testing.T) {
		var calls atomic.Int64
		svc, _, video, source, _, _ := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
			if calls.Add(1) == 1 {
				qaToolCallsReply(w, []map[string]any{{
					"id":   "call_sub",
					"type": "function",
					"function": map[string]any{
						"name":      "search_subtitles",
						"arguments": `{"query":"耶加雪菲"}`,
					},
				}})
				return
			}
			// Non-JSON plain text reply on both post-tool reply and forced final synthesis.
			textAIReply(w, `这是一段未按 JSON 格式返回的纯文本回答。`)
		})

		ctx := context.Background()
		prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
		if err != nil {
			t.Fatal(err)
		}
		ans, err := svc.AskVideo(ctx, AskVideoRequest{
			RequestID:           uuid.NewString(),
			VideoID:             video.ID,
			SourceVersion:       source,
			AnalysisFingerprint: prep.AnalysisFingerprint,
			SubtitleFingerprint: prep.SubtitleFingerprint,
			ProviderRevision:    prep.ProviderRevision,
			Question:            "提到了什么咖啡？",
			ConfirmedDisclosure: true,
			AutoToolLoop:        true,
		})
		if err != nil {
			t.Fatalf("AskVideo plain fallback failed: %v", err)
		}
		if ans.Grounded || len(ans.Citations) != 0 {
			t.Fatalf("plain-text fallback with 0 verified citations must set Grounded=false, got grounded=%v citations=%+v", ans.Grounded, ans.Citations)
		}
		if !strings.Contains(ans.Answer, "纯文本回答") {
			t.Fatalf("unexpected plain fallback answer: %q", ans.Answer)
		}
	})
}

func TestVideoQAAgentLoopVisionUnavailableAndToolsFallback(t *testing.T) {
	t.Run("vision_unavailable_graceful", func(t *testing.T) {
		var calls atomic.Int64
		var sawUnavailable atomic.Bool
		svc, _, video, source, _, zoom := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
			raw, _ := io.ReadAll(r.Body)
			if strings.Contains(string(raw), "vision_unavailable") {
				sawUnavailable.Store(true)
			}
			if calls.Add(1) == 1 {
				qaToolCallsReply(w, []map[string]any{{
					"id":   "call_v",
					"type": "function",
					"function": map[string]any{
						"name":      "inspect_video_frames",
						"arguments": `{"start_ms":0,"end_ms":2000,"frame_count":2}`,
					},
				}})
				return
			}
			textAIReply(w, `{"answer":"当前没有视觉模型，基于已知信息作答。","grounded":true,"citations":[],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
		})
		zoom.status = &VisionRouteStatus{Available: false, Reason: "unconfigured"}

		ctx := context.Background()
		prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
		if err != nil {
			t.Fatal(err)
		}
		ans, err := svc.AskVideo(ctx, AskVideoRequest{
			RequestID:           uuid.NewString(),
			VideoID:             video.ID,
			SourceVersion:       source,
			AnalysisFingerprint: prep.AnalysisFingerprint,
			SubtitleFingerprint: prep.SubtitleFingerprint,
			ProviderRevision:    prep.ProviderRevision,
			Question:            "画面背景是什么颜色？",
			ConfirmedDisclosure: true,
			AutoToolLoop:        true,
		})
		if err != nil {
			t.Fatalf("AskVideo vision_unavailable failed: %v", err)
		}
		if !sawUnavailable.Load() {
			t.Fatalf("expected vision_unavailable tool observation to be delivered to agent")
		}
		if ans.UsedVisualZoom || ans.VisualFramesSent != 0 || zoom.extractCalls != 0 {
			t.Fatalf("expected 0 zoom extraction when vision unavailable: ans=%+v extractCalls=%d", ans, zoom.extractCalls)
		}
	})

	t.Run("tools_rejected_seamless_fallback", func(t *testing.T) {
		var calls atomic.Int64
		svc, _, video, source, _, _ := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
			raw, _ := io.ReadAll(r.Body)
			var body map[string]any
			_ = json.Unmarshal(raw, &body)
			calls.Add(1)
			if _, hasTools := body["tools"]; hasTools {
				w.WriteHeader(http.StatusBadRequest)
				_, _ = io.WriteString(w, `{"error":{"message":"tools unsupported"}}`)
				return
			}
			textAIReply(w, `{"answer":"通过单轮降级路径回答：今晚市中心航拍。","grounded":true,"citations":[{"ref_type":"cue","ref_id":1,"start_ms":0,"end_ms":1800,"label":"开场字幕"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
		})

		ctx := context.Background()
		prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
		if err != nil {
			t.Fatal(err)
		}
		ans, err := svc.AskVideo(ctx, AskVideoRequest{
			RequestID:           uuid.NewString(),
			VideoID:             video.ID,
			SourceVersion:       source,
			AnalysisFingerprint: prep.AnalysisFingerprint,
			SubtitleFingerprint: prep.SubtitleFingerprint,
			ProviderRevision:    prep.ProviderRevision,
			Question:            "开场说了什么？",
			ConfirmedDisclosure: true,
			AutoToolLoop:        true,
		})
		if err != nil {
			t.Fatalf("AskVideo tools fallback failed: %v", err)
		}
		if calls.Load() != 2 || len(ans.Citations) != 1 || ans.Citations[0].RefType != "cue" || !strings.Contains(ans.Answer, "降级") {
			t.Fatalf("unexpected fallback result: calls=%d ans=%+v", calls.Load(), ans)
		}
	})

	t.Run("round1_direct_json_answer", func(t *testing.T) {
		var calls atomic.Int64
		svc, _, video, source, _, _ := videoQAFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
			calls.Add(1)
			textAIReply(w, `{"answer":"这是一段约 6 秒的夜景与手冲咖啡短片。","grounded":true,"citations":[],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`)
		})

		ctx := context.Background()
		prep, err := svc.PrepareVideoQA(ctx, PrepareVideoQARequest{VideoID: video.ID})
		if err != nil {
			t.Fatal(err)
		}
		ans, err := svc.AskVideo(ctx, AskVideoRequest{
			RequestID:           uuid.NewString(),
			VideoID:             video.ID,
			SourceVersion:       source,
			AnalysisFingerprint: prep.AnalysisFingerprint,
			SubtitleFingerprint: prep.SubtitleFingerprint,
			ProviderRevision:    prep.ProviderRevision,
			Question:            "这部视频大概讲什么？",
			ConfirmedDisclosure: true,
			AutoToolLoop:        true,
		})
		if err != nil {
			t.Fatalf("AskVideo direct round1 failed: %v", err)
		}
		if calls.Load() != 1 || !ans.Grounded || len(ans.ToolSteps) != 0 {
			t.Fatalf("expected 1-call direct answer, got calls=%d ans=%+v", calls.Load(), ans)
		}
	})
}
