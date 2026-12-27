package migrator

import (
	"context"
	"testing"
	"time"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"

	"gorm.io/gorm"
)

func TestMigrateContentAnalysisTablesAndExtendedColumnsRoundTrip(t *testing.T) {
	source, middle, back := sequenceSQLite(t), dbtest.Open(t), sequenceSQLite(t)

	video := models.Video{Name: "analysis-sample.mp4", Path: "/fixture/analysis-sample.mp4", Directory: "/fixture", Size: 4096, Duration: 120}
	if err := source.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	settings := models.Settings{
		VideoExtensions:            ".mp4",
		PlayWeight:                 2.0,
		AIVisionBaseURL:            "https://vision.example.com/v1",
		AIVisionAPIKey:             "vision-key",
		AIVisionModel:              "vision-model",
		AITextBaseURL:              "https://text.example.com/v1",
		AITextAPIKey:               "text-key",
		AITextModel:                "text-model",
		AIEmbeddingBaseURL:         "https://embed.example.com/v1",
		AIEmbeddingAPIKey:          "embed-key",
		SemanticEmbeddingModel:     "embed-model",
		ContentAnalysisEnabled:     false,
		VisualChapterEnabled:       true,
		VideoQAEnabled:             false,
		AITaggingSuggestNewTags:    true,
		ContentAnalysisQualityTier: models.ContentAnalysisTierDetailed,
		AIOutputLanguage:           models.AIOutputLanguageEn,
	}
	if err := source.Create(&settings).Error; err != nil {
		t.Fatal(err)
	}

	now := time.Now().UTC().Truncate(time.Second)
	videoID := video.ID
	job := models.VideoContentAnalysisJob{
		RequestID:           "00000000-0000-4000-8000-000000000101",
		RequestDigest:       "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		VideoID:             &videoID,
		TitleSnapshot:       "analysis-sample.mp4",
		Status:              models.ContentAnalysisJobRunning,
		Phase:               "mapping",
		Revision:            2,
		Attempt:             1,
		SourceSize:          4096,
		SourceModTimeNS:     1700000000123456789,
		SourceVersion:       "1:4096:1700000000123456789",
		SubtitleFingerprint: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		AnalysisMode:        models.ContentAnalysisModeAudiovisualHybrid,
		QualityTier:         models.ContentAnalysisTierBalanced,
		PipelineVersion:     "v1",
		PurposeRevision:     "00000000-0000-4000-8000-000000000199",
		VisionModel:         "vision-model",
		TextModel:           "text-model",
		PlannedFrames:       18,
		PlannedSheets:       2,
		TotalWindows:        2,
		CompletedWindows:    1,
		RequestCount:        1,
		DurationMS:          120000,
	}
	if err := source.Create(&job).Error; err != nil {
		t.Fatal(err)
	}
	window := models.VideoContentAnalysisWindow{
		JobID:        job.ID,
		WindowIndex:  0,
		StartMS:      0,
		EndMS:        60000,
		FrameCount:   9,
		SheetCount:   1,
		Status:       models.ContentAnalysisWindowCompleted,
		ResultJSON:   `{"schema_version":"content-map-v1","window_summary":"opening"}`,
		RequestCount: 1,
		DurationMS:   820,
	}
	if err := source.Create(&window).Error; err != nil {
		t.Fatal(err)
	}
	compacted := models.VideoContentAnalysisJob{
		RequestID:     "00000000-0000-4000-8000-000000000102",
		RequestDigest: "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
		Status:        models.ContentAnalysisJobReady,
		Revision:      3,
		Attempt:       1,
		Compacted:     true,
		CompletedAt:   &now,
	}
	if err := source.Create(&compacted).Error; err != nil {
		t.Fatal(err)
	}

	originJobID := job.ID
	analysis := models.VideoContentAnalysis{
		VideoID:             video.ID,
		OriginJobID:         &originJobID,
		Revision:            1,
		SourceSize:          4096,
		SourceModTimeNS:     1700000000123456789,
		SourceVersion:       "1:4096:1700000000123456789",
		SubtitleFingerprint: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		AnalysisFingerprint: "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
		DurationMS:          120000,
		AnalysisMode:        models.ContentAnalysisModeAudiovisualHybrid,
		QualityTier:         models.ContentAnalysisTierBalanced,
		PipelineVersion:     "v1",
		VisionModel:         "vision-model",
		TextModel:           "text-model",
		OneLineSummary:      "雨夜街景测试片",
		FullSummary:         "第一段雨夜街头漫步，第二段室内灯光对话。",
		KeyTakeawaysJSON:    `["雨夜街头","室内对话"]`,
		ChapterSeedsJSON:    `[{"title":"开场","summary":"雨夜","start_ms":0,"end_ms":60000,"event_seqs":[1]}]`,
		TagEvidenceJSON:     `[{"label":"雨夜","facet_key":"setting","confidence":"high","reasoning":"街道雨景","event_seqs":[1]}]`,
		MissingRangesJSON:   `[]`,
		WarningsJSON:        `[]`,
		IsPartial:           false,
		CoverageRatio:       1.0,
		EventCount:          1,
		HighlightCount:      1,
		AnalyzedAt:          now,
	}
	if err := source.Create(&analysis).Error; err != nil {
		t.Fatal(err)
	}
	event := models.VideoTimelineEvent{
		AnalysisID:          analysis.ID,
		VideoID:             video.ID,
		EventSeq:            1,
		StartMS:             0,
		EndMS:               60000,
		RepresentativeMS:    15000,
		Title:               "雨夜出站",
		Description:         "主角撑伞走出地铁口",
		VisualFactsJSON:     `["撑伞","霓虹灯"]`,
		OCRTextsJSON:        `["东口"]`,
		AudioCuesJSON:       `["雨声"]`,
		SceneSetting:        "城市夜景",
		Mood:                "沉静",
		Importance:          5,
		IsHighlight:         true,
		HighlightReason:     "视觉氛围突出",
		ChapterBoundaryHint: true,
		ZoomRefined:         true,
	}
	if err := source.Create(&event).Error; err != nil {
		t.Fatal(err)
	}
	facet := models.VideoContentFacet{
		AnalysisID:       analysis.ID,
		VideoID:          video.ID,
		FacetKey:         "setting",
		Value:            "城市夜景",
		NormalizedValue:  "城市夜景",
		Confidence:       "high",
		EvidenceSeqsJSON: `[1]`,
	}
	if err := source.Create(&facet).Error; err != nil {
		t.Fatal(err)
	}

	analysisID := analysis.ID
	chapterJob := models.ChapterDraftJob{
		RequestID:           "00000000-0000-4000-8000-000000000103",
		RequestDigest:       "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
		VideoID:             &videoID,
		Status:              "draft_ready",
		Revision:            1,
		InputMode:           "hybrid",
		AnalysisID:          &analysisID,
		AnalysisFingerprint: analysis.AnalysisFingerprint,
	}
	if err := source.Create(&chapterJob).Error; err != nil {
		t.Fatal(err)
	}
	candidate := models.AITagCandidate{
		VideoID:                video.ID,
		SuggestedName:          "城市夜景",
		NormalizedName:         "城市夜景",
		Confidence:             models.AITagConfidenceHigh,
		Status:                 models.AITagCandidateStatusPending,
		CandidateKind:          models.AITagCandidateKindStructuredFacet,
		SuggestedNamespace:     "场景",
		EvidenceTimestampsJSON: `[15000]`,
	}
	if err := source.Create(&candidate).Error; err != nil {
		t.Fatal(err)
	}

	for _, step := range []struct{ from, to *gorm.DB }{{source, middle}, {middle, back}} {
		if _, err := Migrate(context.Background(), Options{Source: step.from, Target: step.to, TargetBackend: database.Backend(step.to.Dialector.Name())}); err != nil {
			t.Fatalf("migrate failed: %v", err)
		}

		var gotSettings models.Settings
		var gotJob, gotTombstone models.VideoContentAnalysisJob
		var gotWindow models.VideoContentAnalysisWindow
		var gotAnalysis models.VideoContentAnalysis
		var gotEvent models.VideoTimelineEvent
		var gotFacet models.VideoContentFacet
		var gotChapterJob models.ChapterDraftJob
		var gotCandidate models.AITagCandidate

		for _, read := range []func() error{
			func() error { return step.to.First(&gotSettings, settings.ID).Error },
			func() error { return step.to.First(&gotJob, job.ID).Error },
			func() error { return step.to.First(&gotTombstone, compacted.ID).Error },
			func() error { return step.to.First(&gotWindow, window.ID).Error },
			func() error { return step.to.First(&gotAnalysis, analysis.ID).Error },
			func() error { return step.to.First(&gotEvent, event.ID).Error },
			func() error { return step.to.First(&gotFacet, facet.ID).Error },
			func() error { return step.to.First(&gotChapterJob, chapterJob.ID).Error },
			func() error { return step.to.First(&gotCandidate, candidate.ID).Error },
		} {
			if err := read(); err != nil {
				t.Fatal(err)
			}
		}

		if gotSettings.AIVisionBaseURL != settings.AIVisionBaseURL ||
			gotSettings.AITextModel != settings.AITextModel ||
			gotSettings.AIEmbeddingAPIKey != settings.AIEmbeddingAPIKey ||
			gotSettings.ContentAnalysisEnabled ||
			!gotSettings.VisualChapterEnabled ||
			gotSettings.VideoQAEnabled ||
			!gotSettings.AITaggingSuggestNewTags ||
			gotSettings.ContentAnalysisQualityTier != models.ContentAnalysisTierDetailed ||
			gotSettings.AIOutputLanguage != models.AIOutputLanguageEn {
			t.Fatalf("settings roundtrip mismatch: %+v", gotSettings)
		}
		if gotJob.RequestID != job.RequestID || gotJob.RequestDigest != job.RequestDigest ||
			gotJob.SourceModTimeNS != job.SourceModTimeNS || gotJob.CompletedWindows != 1 {
			t.Fatalf("analysis job roundtrip mismatch: %+v", gotJob)
		}
		if !gotTombstone.Compacted || gotTombstone.VideoID != nil || gotTombstone.RequestID != compacted.RequestID || gotTombstone.RequestDigest != compacted.RequestDigest {
			t.Fatalf("compacted tombstone mismatch: %+v", gotTombstone)
		}
		if gotWindow.JobID != job.ID || gotWindow.ResultJSON != window.ResultJSON || gotWindow.EndMS != 60000 {
			t.Fatalf("window checkpoint mismatch: %+v", gotWindow)
		}
		if gotAnalysis.AnalysisFingerprint != analysis.AnalysisFingerprint || gotAnalysis.DurationMS != 120000 ||
			gotAnalysis.OneLineSummary != analysis.OneLineSummary || gotAnalysis.CoverageRatio != 1.0 {
			t.Fatalf("published analysis mismatch: %+v", gotAnalysis)
		}
		if gotEvent.EventSeq != 1 || gotEvent.RepresentativeMS != 15000 || !gotEvent.IsHighlight || !gotEvent.ZoomRefined || gotEvent.Importance != 5 {
			t.Fatalf("timeline event mismatch: %+v", gotEvent)
		}
		if gotFacet.FacetKey != "setting" || gotFacet.NormalizedValue != "城市夜景" || gotFacet.EvidenceSeqsJSON != `[1]` {
			t.Fatalf("facet mismatch: %+v", gotFacet)
		}
		if gotChapterJob.InputMode != "hybrid" || gotChapterJob.AnalysisID == nil || *gotChapterJob.AnalysisID != analysis.ID || gotChapterJob.AnalysisFingerprint != analysis.AnalysisFingerprint {
			t.Fatalf("chapter job extended cols mismatch: %+v", gotChapterJob)
		}
		if gotCandidate.CandidateKind != models.AITagCandidateKindStructuredFacet || gotCandidate.SuggestedNamespace != "场景" || gotCandidate.EvidenceTimestampsJSON != `[15000]` {
			t.Fatalf("candidate extended cols mismatch: %+v", gotCandidate)
		}
	}
}
