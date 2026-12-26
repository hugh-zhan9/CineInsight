package services

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services/subtitleparser"

	"github.com/google/uuid"
)

type stubContentAnalysisReader struct {
	view   *VideoContentAnalysisView
	err    error
	events []TimelineEventView
}

func (s *stubContentAnalysisReader) GetAnalysis(_ context.Context, videoID uint) (*VideoContentAnalysisView, error) {
	if s.err != nil {
		return nil, s.err
	}
	if s.view == nil || (s.view.VideoID != 0 && s.view.VideoID != videoID) {
		return nil, ErrContentAnalysisNotFound
	}
	cp := *s.view
	return &cp, nil
}

func (s *stubContentAnalysisReader) QueryTimelineEvents(_ context.Context, _ TimelineEventQuery) ([]TimelineEventView, error) {
	if s.err != nil {
		return nil, s.err
	}
	if len(s.events) > 0 {
		return append([]TimelineEventView(nil), s.events...), nil
	}
	if s.view != nil {
		return append([]TimelineEventView(nil), s.view.Events...), nil
	}
	return nil, nil
}

func seedPersistedAnalysisRow(t *testing.T, video models.Video, sourceVersion string, fingerprint string, durationMS int64) models.VideoContentAnalysis {
	t.Helper()
	row := models.VideoContentAnalysis{
		VideoID:             video.ID,
		Revision:            1,
		SourceVersion:       sourceVersion,
		SourceSize:          video.Size,
		AnalysisFingerprint: fingerprint,
		AnalysisMode:        models.ContentAnalysisModeVisualOnly,
		QualityTier:         models.ContentAnalysisTierBalanced,
		PipelineVersion:     "v1",
		OneLineSummary:      "一段城市夜景航拍与街头咖啡探店记录",
		FullSummary:         "开场航拍夜景，中段进入咖啡馆体验手冲，结尾回到天台看日出。",
		KeyTakeawaysJSON:    `["城市夜景航拍","手冲咖啡体验","天台日出收尾"]`,
		ChapterSeedsJSON:    `[]`,
		WarningsJSON:        `[]`,
		AnalyzedAt:          time.Now(),
	}
	if err := database.DB.Create(&row).Error; err != nil {
		t.Fatalf("create analysis row: %v", err)
	}
	_ = durationMS
	return row
}

func makeSampleAnalysisView(row models.VideoContentAnalysis, durationMS int64, freshness string) *VideoContentAnalysisView {
	return &VideoContentAnalysisView{
		ID:                  row.ID,
		VideoID:             row.VideoID,
		Revision:            row.Revision,
		Freshness:           freshness,
		SourceVersion:       row.SourceVersion,
		AnalysisFingerprint: row.AnalysisFingerprint,
		DurationMS:          durationMS,
		AnalysisMode:        row.AnalysisMode,
		QualityTier:         row.QualityTier,
		PipelineVersion:     row.PipelineVersion,
		OneLineSummary:      row.OneLineSummary,
		FullSummary:         row.FullSummary,
		KeyTakeaways:        []string{"城市夜景航拍", "手冲咖啡体验", "天台日出收尾"},
		Events: []TimelineEventView{
			{EventSeq: 1, StartMS: 0, EndMS: 2000, RepresentativeMS: 1000, Title: "夜景开场", Description: "无人机俯拍高楼灯光", VisualFacts: []string{"城市夜景", "车流光轨"}, Importance: 4, IsHighlight: true, HighlightReason: "震撼航拍"},
			{EventSeq: 2, StartMS: 2000, EndMS: 4000, RepresentativeMS: 3000, Title: "咖啡手冲", Description: "咖啡师注水闷蒸", VisualFacts: []string{"手冲壶", "蒸汽"}, OCRTexts: []string{"ETHIOPIA YIRGACHEFFE"}, Importance: 5, IsHighlight: true, HighlightReason: "近景细节"},
			{EventSeq: 3, StartMS: 4000, EndMS: 6000, RepresentativeMS: 5000, Title: "天台日出", Description: "金色晨光洒向天际线", VisualFacts: []string{"日出", "天台"}, Importance: 4, ChapterBoundaryHint: true},
		},
		Highlights: []TimelineEventView{
			{EventSeq: 2, StartMS: 2000, EndMS: 4000, RepresentativeMS: 3000, Title: "咖啡手冲", Description: "咖啡师注水闷蒸", VisualFacts: []string{"手冲壶"}, OCRTexts: []string{"ETHIOPIA YIRGACHEFFE"}, Importance: 5, IsHighlight: true, HighlightReason: "近景细节"},
		},
		ChapterSeeds: []ContentChapterSeed{
			{Title: "夜景航拍开场", Summary: "无人机俯拍城市灯光", StartMS: 0, EndMS: 2000, EventSeqs: []int{1}},
			{Title: "手冲咖啡与天台日出", Summary: "咖啡馆体验与天台收尾", StartMS: 2000, EndMS: 6000, EventSeqs: []int{2, 3}},
		},
	}
}

func visualChapterFixture(t *testing.T, withSRT bool, handler http.HandlerFunc) (*ChapterService, *TextAIService, models.Video, string, *stubContentAnalysisReader) {
	t.Helper()
	video, source := notesFixture(t)
	if withSRT {
		text := "1\n00:00:00,000 --> 00:00:01,800\n今晚来到市中心航拍\n\n2\n00:00:02,100 --> 00:00:03,900\n这杯耶加雪菲香气很足\n\n3\n00:00:04,200 --> 00:00:05,900\n天快亮了\n\n"
		if err := os.WriteFile(subtitleparser.SRTPathForVideo(video.Path), []byte(text), 0600); err != nil {
			t.Fatal(err)
		}
	}
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url":     server.URL + "/v1",
		"ai_tagging_model":        "chapter-text-model",
		"ai_tagging_api_key":      "chapter-secret-key",
		"chapter_summary_enabled": true,
		"visual_chapter_enabled":  true,
	}).Error; err != nil {
		t.Fatal(err)
	}
	durMS := chapterDuration(video)
	row := seedPersistedAnalysisRow(t, video, source, strings.Repeat("f", 64), durMS)
	reader := &stubContentAnalysisReader{view: makeSampleAnalysisView(row, durMS, AnalysisFreshnessFresh)}
	ai := NewTextAIService()
	t.Cleanup(ai.Invalidate)
	svc := NewChapterService(ai)
	svc.SetContentAnalysisReader(reader)
	t.Cleanup(svc.StopAndWait)
	return svc, ai, video, source, reader
}

func TestChapterVisualModeWithoutSRTAndReuseSeedsFastPath(t *testing.T) {
	var outboundCalls atomic.Int64
	svc, _, video, source, _ := visualChapterFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		outboundCalls.Add(1)
		w.WriteHeader(http.StatusInternalServerError)
	})
	ctx := context.Background()

	// auto without SRT must freeze into visual mode; PreferAnalysisSeeds reuses seeds with 0 outbound calls.
	prep, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{
		VideoID:             video.ID,
		Scope:               ChapterScope{Whole: true},
		InputMode:           ChapterInputModeAuto,
		PreferAnalysisSeeds: true,
	})
	if err != nil {
		t.Fatalf("PrepareChapterDraft failed: %v", err)
	}
	if prep.InputMode != ChapterInputModeVisual {
		t.Fatalf("InputMode = %q, want visual", prep.InputMode)
	}
	if !prep.ReusedFromAnalysis || prep.EstimatedRequests != 0 || prep.EventCount != 3 || prep.AnalysisID == nil || *prep.AnalysisID == 0 {
		t.Fatalf("unexpected seeds preparation: %+v", prep)
	}

	reqID := uuid.NewString()
	start, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               reqID,
		VideoID:                 video.ID,
		SourceVersion:           prep.SourceVersion,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		InputMode:               prep.InputMode,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		ReuseAnalysisSeeds:      true,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil {
		t.Fatalf("StartChapterDraft seeds failed: %v", err)
	}
	if start.Status != "draft_ready" {
		t.Fatalf("seeds fast path should immediately reach draft_ready, got %+v", start)
	}
	if outboundCalls.Load() != 0 {
		t.Fatalf("seeds fast path must make 0 outbound calls, got %d", outboundCalls.Load())
	}

	// Idempotent replay of the same RequestID returns the same JobID.
	replay, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               reqID,
		VideoID:                 video.ID,
		SourceVersion:           prep.SourceVersion,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		InputMode:               prep.InputMode,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		ReuseAnalysisSeeds:      true,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil || replay.JobID != start.JobID {
		t.Fatalf("idempotent replay failed: replay=%+v err=%v", replay, err)
	}

	view, err := svc.GetChapterDraft(ctx, start.JobID)
	if err != nil {
		t.Fatalf("GetChapterDraft failed: %v", err)
	}
	if len(view.Chapters) != 2 || view.Job.InputMode != ChapterInputModeVisual || view.Job.AnalysisID == nil {
		t.Fatalf("unexpected draft view: %+v", view)
	}
	if view.Chapters[0].StartMS != 0 || view.Chapters[0].EndMS != 2000 || view.Chapters[1].StartMS != 2000 || view.Chapters[1].EndMS != 6000 {
		t.Fatalf("unexpected grounded seed timestamps: %+v", view.Chapters)
	}

	// Preview + Apply must succeed with CAS and write chapters.
	preview, err := svc.PreviewChapterApplication(ctx, ChapterApplicationRequest{
		JobID:                   start.JobID,
		ExpectedJobRevision:     view.Job.Revision,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
	})
	if err != nil {
		t.Fatalf("PreviewChapterApplication failed: %v", err)
	}
	applied, err := svc.ApplyChapterDraft(ctx, preview.ApplyToken)
	if err != nil {
		t.Fatalf("ApplyChapterDraft failed: %v", err)
	}
	if applied.Revision <= prep.ExpectedChapterRevision {
		t.Fatalf("unexpected receipt: %+v", applied)
	}
	saved, err := svc.GetVideoChapterSets(ctx, video.ID)
	if err != nil || saved.Manual == nil || len(saved.Manual.Chapters) != 2 || saved.SourceVersion != source {
		t.Fatalf("applied chapters mismatch: %+v err=%v", saved, err)
	}
}

func TestChapterVisualModeCallsTextLLMAndRejectsFabricatedEventSeqs(t *testing.T) {
	var mode atomic.Int32 // 0 = valid, 1 = fabricated event_seq
	var capturedPath atomic.Value
	svc, _, video, _, _ := visualChapterFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		if p, ok := capturedPath.Load().(string); ok && p != "" && strings.Contains(string(raw), p) {
			t.Errorf("outbound payload leaked private path: %s", string(raw))
		}
		if strings.Contains(string(raw), "chapter-secret-key") {
			t.Errorf("outbound payload leaked secret: %s", string(raw))
		}
		if mode.Load() == 1 {
			textAIReply(w, `{"chapters":[{"title":"幻觉章节","summary":"伪造序号","event_seqs":[999]}]}`)
			return
		}
		textAIReply(w, `{"chapters":[{"title":"城市夜景","summary":"航拍开场","event_seqs":[1]},{"title":"咖啡与日出","summary":"手冲与天台","event_seqs":[2,3]}]}`)
	})
	capturedPath.Store(video.Path)
	ctx := context.Background()

	// Disabled visual_chapter_enabled must fail closed even when chapter_summary_enabled is true.
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("visual_chapter_enabled", false).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{VideoID: video.ID, Scope: ChapterScope{Whole: true}, InputMode: ChapterInputModeVisual}); !errors.Is(err, ErrTextAIDisabled) {
		t.Fatalf("expected ErrTextAIDisabled when visual_chapter_enabled=false, got %v", err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("visual_chapter_enabled", true).Error; err != nil {
		t.Fatal(err)
	}

	prep, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{VideoID: video.ID, Scope: ChapterScope{Whole: true}, InputMode: ChapterInputModeVisual, PreferAnalysisSeeds: false})
	if err != nil {
		t.Fatalf("PrepareChapterDraft failed: %v", err)
	}
	if prep.ReusedFromAnalysis || prep.EstimatedRequests != 1 {
		t.Fatalf("expected 1 LLM request when PreferAnalysisSeeds=false, got %+v", prep)
	}

	// Valid LLM response grounded locally via event_seqs.
	start, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               uuid.NewString(),
		VideoID:                 video.ID,
		SourceVersion:           prep.SourceVersion,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		InputMode:               ChapterInputModeVisual,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil {
		t.Fatalf("StartChapterDraft failed: %v", err)
	}
	view := waitChapterJob(t, svc, start.JobID, "draft_ready")
	if len(view.Chapters) != 2 || view.Chapters[1].StartMS != 2000 || view.Chapters[1].EndMS != 6000 {
		t.Fatalf("unexpected visual chapters: %+v", view.Chapters)
	}

	// Fabricated event_seq must fail job with invalid output (never invent timestamps).
	mode.Store(1)
	badStart, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               uuid.NewString(),
		VideoID:                 video.ID,
		SourceVersion:           prep.SourceVersion,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		InputMode:               ChapterInputModeVisual,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil {
		t.Fatalf("StartChapterDraft bad failed: %v", err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		v, err := svc.GetChapterDraft(ctx, badStart.JobID)
		if err != nil {
			t.Fatal(err)
		}
		if v.Job.Status == "failed" {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("fabricated event_seq job did not fail")
}

func TestChapterHybridModeAndCancelActiveDraftsByMode(t *testing.T) {
	blockCh := make(chan struct{})
	startedCh := make(chan struct{}, 2)
	var blocking atomic.Bool
	svc, _, video, _, _ := visualChapterFixture(t, true, func(w http.ResponseWriter, r *http.Request) {
		if blocking.Load() {
			select {
			case startedCh <- struct{}{}:
			default:
			}
			select {
			case <-blockCh:
			case <-r.Context().Done():
				return
			}
		}
		textAIReply(w, `{"chapters":[{"title":"夜景航拍","summary":"画面与字幕一致","event_seqs":[1],"cue_ids":[1]},{"title":"手冲与日出","summary":"混合证据","event_seqs":[2,3],"cue_ids":[2,3]}]}`)
	})
	ctx := context.Background()

	// auto with both analysis and SRT must resolve to hybrid.
	prep, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{VideoID: video.ID, Scope: ChapterScope{Whole: true}, InputMode: ChapterInputModeAuto})
	if err != nil {
		t.Fatalf("PrepareChapterDraft auto hybrid failed: %v", err)
	}
	if prep.InputMode != ChapterInputModeHybrid || prep.CueCount != 3 || prep.EventCount != 3 {
		t.Fatalf("unexpected hybrid prep: %+v", prep)
	}

	start, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               uuid.NewString(),
		VideoID:                 video.ID,
		SourceVersion:           prep.SourceVersion,
		SubtitleFingerprint:     prep.SubtitleFingerprint,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		InputMode:               ChapterInputModeHybrid,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil {
		t.Fatalf("StartChapterDraft hybrid failed: %v", err)
	}
	view := waitChapterJob(t, svc, start.JobID, "draft_ready")
	if len(view.Chapters) != 2 || len(view.Chapters[0].Evidence) < 2 {
		t.Fatalf("expected combined event + cue evidence, got %+v", view.Chapters)
	}

	// CancelActiveDraftsByMode("subtitle") must NOT cancel an active hybrid job;
	// CancelActiveDraftsByMode("visual", "hybrid") MUST cancel it.
	blocking.Store(true)
	defer close(blockCh)
	activeStart, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               uuid.NewString(),
		VideoID:                 video.ID,
		SourceVersion:           prep.SourceVersion,
		SubtitleFingerprint:     prep.SubtitleFingerprint,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		InputMode:               ChapterInputModeHybrid,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil {
		t.Fatalf("StartChapterDraft blocking hybrid failed: %v", err)
	}
	select {
	case <-startedCh:
	case <-time.After(3 * time.Second):
		t.Fatal("hybrid worker did not start HTTP call")
	}
	if cancelled := svc.CancelActiveDraftsByMode(ChapterInputModeSubtitle); cancelled != 0 {
		t.Fatalf("subtitle cancel must not touch hybrid job, cancelled=%d", cancelled)
	}
	if cancelled := svc.CancelActiveDraftsByMode(ChapterInputModeVisual, ChapterInputModeHybrid); cancelled != 1 {
		t.Fatalf("visual/hybrid cancel must cancel 1 job, got %d", cancelled)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		v, err := svc.GetChapterDraft(ctx, activeStart.JobID)
		if err != nil {
			t.Fatal(err)
		}
		if v.Job.Status == "cancelled" {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("hybrid job did not transition to cancelled")
}

func TestChapterVisualErrorsAndCompactionCleanup(t *testing.T) {
	svc, _, video, _, reader := visualChapterFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"chapters":[{"title":"章节","summary":"摘要","event_seqs":[1,2,3]}]}`)
	})
	ctx := context.Background()

	// Stale source analysis returns ErrChapterAnalysisStale.
	reader.view.Freshness = AnalysisFreshnessStaleSource
	if _, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{VideoID: video.ID, Scope: ChapterScope{Whole: true}, InputMode: ChapterInputModeVisual}); !errors.Is(err, ErrChapterAnalysisStale) {
		t.Fatalf("expected ErrChapterAnalysisStale, got %v", err)
	}

	// Missing analysis without SRT: visual -> ErrChapterAnalysisUnavailable, auto -> ErrChapterInputUnavailable.
	reader.view = nil
	if _, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{VideoID: video.ID, Scope: ChapterScope{Whole: true}, InputMode: ChapterInputModeVisual}); !errors.Is(err, ErrChapterAnalysisUnavailable) {
		t.Fatalf("expected ErrChapterAnalysisUnavailable, got %v", err)
	}
	if _, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{VideoID: video.ID, Scope: ChapterScope{Whole: true}, InputMode: ChapterInputModeAuto}); !errors.Is(err, ErrChapterInputUnavailable) {
		t.Fatalf("expected ErrChapterInputUnavailable, got %v", err)
	}

	// Verify compaction clears input_mode/analysis_id/analysis_fingerprint on older terminal jobs (>20) while keeping request_id tombstone.
	videoID := video.ID
	analysisID := uint(42)
	var firstJob models.ChapterDraftJob
	for i := 0; i < 21; i++ {
		job := models.ChapterDraftJob{
			RequestID:           uuid.NewString(),
			VideoID:             &videoID,
			Status:              "applied",
			InputMode:           ChapterInputModeVisual,
			AnalysisID:          &analysisID,
			AnalysisFingerprint: strings.Repeat("a", 64),
			DraftJSON:           "",
		}
		if err := database.DB.Create(&job).Error; err != nil {
			t.Fatal(err)
		}
		if i == 0 {
			firstJob = job
		}
	}
	if err := compactChapterJobs(database.DB); err != nil {
		t.Fatalf("compactChapterJobs failed: %v", err)
	}
	var reloaded models.ChapterDraftJob
	if err := database.DB.First(&reloaded, firstJob.ID).Error; err != nil {
		t.Fatal(err)
	}
	if reloaded.RequestID != firstJob.RequestID || !reloaded.Compacted {
		t.Fatalf("request_id tombstone or compacted flag mismatch: %+v", reloaded)
	}
	if reloaded.InputMode != "" || reloaded.AnalysisID != nil || reloaded.AnalysisFingerprint != "" || reloaded.DraftJSON != "" {
		t.Fatalf("compaction failed to clear sensitive/analysis fields: %+v", reloaded)
	}
}

type flippingAnalysisReader struct {
	mu    atomic.Int32
	first *VideoContentAnalysisView
	next  *VideoContentAnalysisView
}

func (f *flippingAnalysisReader) GetAnalysis(_ context.Context, _ uint) (*VideoContentAnalysisView, error) {
	if f.mu.Add(1) == 1 {
		cp := *f.first
		return &cp, nil
	}
	cp := *f.next
	return &cp, nil
}

func (f *flippingAnalysisReader) QueryTimelineEvents(_ context.Context, _ TimelineEventQuery) ([]TimelineEventView, error) {
	return nil, nil
}

func TestChapterReuseSeedsObsoleteCommitDoesNotDeadlock(t *testing.T) {
	svc, _, video, _, reader := visualChapterFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	})
	ctx := context.Background()
	prep, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{
		VideoID:             video.ID,
		Scope:               ChapterScope{Whole: true},
		InputMode:           ChapterInputModeVisual,
		PreferAnalysisSeeds: true,
	})
	if err != nil || !prep.ReusedFromAnalysis {
		t.Fatalf("PrepareChapterDraft failed: prep=%+v err=%v", prep, err)
	}

	var changedCalls atomic.Int32
	svc.SetChangedListener(func() { changedCalls.Add(1) })

	// Mutate analysis fingerprint on the 2nd read (commit step inside StartChapterDraft)
	// so commitErr == ErrChapterDraftObsolete triggers finishChapterDraftRow under owner.mu.
	mutated := *reader.view
	mutated.AnalysisFingerprint = strings.Repeat("9", 64)
	svc.SetContentAnalysisReader(&flippingAnalysisReader{first: reader.view, next: &mutated})

	done := make(chan *ChapterDraftStart, 1)
	errCh := make(chan error, 1)
	go func() {
		st, startErr := svc.StartChapterDraft(ctx, StartChapterRequest{
			RequestID:               uuid.NewString(),
			VideoID:                 video.ID,
			SourceVersion:           prep.SourceVersion,
			ExpectedChapterRevision: prep.ExpectedChapterRevision,
			ProviderRevision:        prep.ProviderRevision,
			InputMode:               prep.InputMode,
			AnalysisID:              prep.AnalysisID,
			AnalysisFingerprint:     prep.AnalysisFingerprint,
			ReuseAnalysisSeeds:      true,
			Scope:                   prep.Scope,
			ConfirmedScope:          true,
		})
		if startErr != nil {
			errCh <- startErr
			return
		}
		done <- st
	}()

	select {
	case startErr := <-errCh:
		t.Fatalf("unexpected error: %v", startErr)
	case st := <-done:
		if st.Status != "obsolete" {
			t.Fatalf("expected obsolete status on concurrent analysis drift, got %+v", st)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("StartChapterDraft deadlocked on ReuseAnalysisSeeds commit error")
	}
	if changedCalls.Load() == 0 {
		t.Fatal("expected changed listener to fire after obsolete fast-path finish")
	}
}

func TestChapterPartialHybridScopeStaggeredBoundariesIdempotent(t *testing.T) {
	svc, _, video, _, _ := visualChapterFixture(t, false, func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"chapters":[{"title":"局部混合章节","summary":"中段事件与跨界字幕对齐","event_seqs":[2,3],"cue_ids":[2,3,4]}]}`)
	})
	// Cues stagger across event boundaries: cue 4 starts at 5200 (outside initial [2000,4500] but inside event 3 [4000,6000]).
	srt := "1\n00:00:00,000 --> 00:00:01,800\n开场字幕\n\n" +
		"2\n00:00:02,100 --> 00:00:03,900\n中段手冲\n\n" +
		"3\n00:00:03,950 --> 00:00:05,000\n跨越边界的字幕\n\n" +
		"4\n00:00:05,200 --> 00:00:05,950\n尾部日出字幕\n\n"
	if err := os.WriteFile(subtitleparser.SRTPathForVideo(video.Path), []byte(srt), 0600); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	prep, err := svc.PrepareChapterDraft(ctx, PrepareChapterRequest{
		VideoID:   video.ID,
		Scope:     ChapterScope{StartMS: 2000, EndMS: 4500, Whole: false},
		InputMode: ChapterInputModeHybrid,
	})
	if err != nil {
		t.Fatalf("PrepareChapterDraft partial hybrid failed: %v", err)
	}
	if prep.Scope.StartMS != 2000 || prep.Scope.EndMS != 6000 || prep.Scope.Whole {
		t.Fatalf("expected converged partial scope [2000, 6000], got %+v", prep.Scope)
	}
	start, err := svc.StartChapterDraft(ctx, StartChapterRequest{
		RequestID:               uuid.NewString(),
		VideoID:                 video.ID,
		InputMode:               ChapterInputModeHybrid,
		SourceVersion:           prep.SourceVersion,
		SubtitleFingerprint:     prep.SubtitleFingerprint,
		AnalysisID:              prep.AnalysisID,
		AnalysisFingerprint:     prep.AnalysisFingerprint,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
		ProviderRevision:        prep.ProviderRevision,
		Scope:                   prep.Scope,
		ConfirmedScope:          true,
	})
	if err != nil {
		t.Fatalf("StartChapterDraft partial hybrid failed: %v", err)
	}
	view := waitChapterJob(t, svc, start.JobID, "draft_ready")
	preview, err := svc.PreviewChapterApplication(ctx, ChapterApplicationRequest{
		JobID:                   start.JobID,
		ExpectedJobRevision:     view.Job.Revision,
		ExpectedChapterRevision: prep.ExpectedChapterRevision,
	})
	if err != nil {
		t.Fatalf("PreviewChapterApplication failed: %v", err)
	}
	if _, err := svc.ApplyChapterDraft(ctx, preview.ApplyToken); err != nil {
		t.Fatalf("ApplyChapterDraft partial hybrid failed: %v", err)
	}
}
