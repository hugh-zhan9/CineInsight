package app

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"video-master/database"
	"video-master/models"
	"video-master/services"

	"github.com/google/uuid"
)

func TestVideoQAAppBindingsLifecycleAndBookmarkSave(t *testing.T) {
	setupAppTestDB(t)

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []any{map[string]any{
				"finish_reason": "stop",
				"message": map[string]string{
					"content": `{"answer":"片中在开场介绍了夜景航拍。","grounded":true,"citations":[{"ref_type":"cue","ref_id":1,"start_ms":0,"end_ms":2000,"label":"开场字幕"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`,
				},
			}},
		})
	}))
	defer server.Close()

	root := t.TempDir()
	videoPath := filepath.Join(root, "qa_demo.mp4")
	if err := os.WriteFile(videoPath, []byte("qa-video-bytes"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "qa_demo.srt"), []byte("1\n00:00:00,000 --> 00:00:02,000\n今晚来到市中心航拍夜景\n"), 0600); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(videoPath)
	if err != nil {
		t.Fatal(err)
	}
	video := models.Video{Name: "qa_demo.mp4", Path: videoPath, Directory: root, Duration: 10, Size: info.Size()}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	settings := models.Settings{
		VideoExtensions:  ".mp4",
		AITaggingBaseURL: server.URL + "/v1",
		AITaggingModel:   "qa-model",
		AITaggingAPIKey:  "qa-key",
		VideoQAEnabled:   true,
	}
	if err := database.DB.Create(&settings).Error; err != nil {
		t.Fatal(err)
	}

	// Nil videoQA must return video_qa_unavailable envelope.
	unwired := &App{ctx: context.Background()}
	if res := unwired.PrepareVideoQA(services.PrepareVideoQARequest{VideoID: video.ID}); res.Status != "error" || res.Error == nil || res.Error.Code != "video_qa_unavailable" {
		t.Fatalf("expected video_qa_unavailable for nil service, got %+v", res)
	}

	textAI := services.NewTextAIService()
	t.Cleanup(textAI.Invalidate)
	videoQA := services.NewVideoQAService(textAI, nil, nil, &services.BookmarkService{})
	t.Cleanup(videoQA.StopAndWait)
	a := &App{ctx: context.Background(), textAI: textAI, videoQA: videoQA}
	t.Cleanup(func() { a.stopFunctionalPolish(false) })

	prepRes := a.PrepareVideoQA(services.PrepareVideoQARequest{VideoID: video.ID})
	if prepRes.Status != "ok" || prepRes.Data == nil || !prepRes.Data.CanAsk || prepRes.Data.ContextMode != "subtitle_only" {
		t.Fatalf("PrepareVideoQA failed: %+v", prepRes)
	}

	// Pre-cancel tombstone prevents AskVideo from reaching HTTP.
	preCancelID := uuid.NewString()
	cancelRes := a.CancelVideoQA(preCancelID)
	if cancelRes.Status != "ok" || cancelRes.Data == nil || cancelRes.Data.Status != "cancelled" {
		t.Fatalf("CancelVideoQA failed: %+v", cancelRes)
	}
	abortedRes := a.AskVideo(services.AskVideoRequest{
		RequestID:           preCancelID,
		VideoID:             video.ID,
		SourceVersion:       prepRes.Data.SourceVersion,
		SubtitleFingerprint: prepRes.Data.SubtitleFingerprint,
		ProviderRevision:    prepRes.Data.ProviderRevision,
		Question:            "这条已被提前取消",
		ConfirmedDisclosure: true,
	})
	if abortedRes.Status != "error" || abortedRes.Error == nil || abortedRes.Error.Code != "cancelled" {
		t.Fatalf("expected cancelled for pre-cancelled AskVideo, got %+v", abortedRes)
	}

	// Normal AskVideo + SaveVideoQAToBookmark using server-verified citation_index.
	askRes := a.AskVideo(services.AskVideoRequest{
		RequestID:           uuid.NewString(),
		VideoID:             video.ID,
		SourceVersion:       prepRes.Data.SourceVersion,
		SubtitleFingerprint: prepRes.Data.SubtitleFingerprint,
		ProviderRevision:    prepRes.Data.ProviderRevision,
		Question:            "开场拍了什么？",
		ConfirmedDisclosure: true,
	})
	if askRes.Status != "ok" || askRes.Data == nil || len(askRes.Data.Citations) != 1 {
		t.Fatalf("AskVideo failed: %+v", askRes)
	}

	bmRes := a.SaveVideoQAToBookmark(services.SaveVideoQABookmarkRequest{
		SessionID:     askRes.Data.SessionID,
		TurnID:        askRes.Data.TurnID,
		CitationIndex: 0,
		Title:         "夜景航拍问答笔记",
	})
	if bmRes.Status != "ok" || bmRes.Data == nil || bmRes.Data.VideoID != video.ID || bmRes.Data.StartMS != 0 {
		t.Fatalf("SaveVideoQAToBookmark failed: %+v", bmRes)
	}
}

func TestAppApproveStructuredFacetCandidateBinding(t *testing.T) {
	setupAppTestDB(t)
	video := models.Video{Name: "facet.mp4", Path: "/tmp/facet.mp4", Duration: 60}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	cand := models.AITagCandidate{
		VideoID:            video.ID,
		SuggestedName:      "航拍记录",
		NormalizedName:     "航拍记录",
		CandidateKind:      models.AITagCandidateKindStructuredFacet,
		SuggestedNamespace: "题材",
		Confidence:         models.AITagConfidenceHigh,
		Status:             models.AITagCandidateStatusPending,
		Reasoning:          "全片多段航拍镜头",
	}
	if err := database.DB.Create(&cand).Error; err != nil {
		t.Fatal(err)
	}

	a := &App{ctx: context.Background(), aiTaggingService: services.NewAITaggingService()}
	item, err := a.ApproveStructuredFacetCandidate(services.ApproveStructuredFacetRequest{
		CandidateID:       cand.ID,
		OverrideName:      "航拍纪录片",
		OverrideNamespace: "题材",
	})
	if err != nil {
		t.Fatalf("ApproveStructuredFacetCandidate failed: %v", err)
	}
	if item == nil || item.Status != models.AITagCandidateStatusApproved || item.MatchedTagID == nil || item.SuggestedName != "航拍纪录片" || item.SuggestedNamespace != "题材" {
		t.Fatalf("unexpected approved item: %+v", item)
	}
}
