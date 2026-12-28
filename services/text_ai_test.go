package services

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

func textAIFixture(t *testing.T, handler http.HandlerFunc) (*TextAIService, *httptest.Server) {
	t.Helper()
	setupVideoServiceTestDB(t)
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	settings := models.Settings{AITaggingBaseURL: server.URL + "/v1", AITaggingModel: "fixture-model", AITaggingAPIKey: "fixture-key", QueryParseEnabled: true}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{"ai_tagging_base_url": settings.AITaggingBaseURL, "ai_tagging_model": settings.AITaggingModel, "ai_tagging_api_key": settings.AITaggingAPIKey, "query_parse_enabled": true}).Error; err != nil {
		t.Fatal(err)
	}
	service := NewTextAIService()
	t.Cleanup(service.Invalidate)
	return service, server
}
func textAIReply(w http.ResponseWriter, content string) {
	json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"finish_reason": "stop", "message": map[string]any{"content": content}}}})
}
func TestTextAIExplicitPurposeSendsOnlyReviewedTextAndRejectsDisabled(t *testing.T) {
	var calls atomic.Int64
	text := "未看 收藏 120分钟以内"
	service, _ := textAIFixture(t, func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if r.URL.Path != "/v1/chat/completions" || r.Header.Get("Authorization") != "Bearer fixture-key" {
			t.Error("wrong endpoint/auth")
		}
		raw, _ := io.ReadAll(r.Body)
		var body map[string]json.RawMessage
		if json.Unmarshal(raw, &body) != nil || len(body) != 3 {
			t.Errorf("unexpected payload: %s", raw)
		}
		var messages []map[string]string
		json.Unmarshal(body["messages"], &messages)
		if len(messages) != 2 || messages[1]["content"] != text || messages[1]["role"] != "user" {
			t.Errorf("unexpected messages %+v", messages)
		}
		textAIReply(w, `{"conditions":[],"unsupported":["未看 收藏 120分钟以内"]}`)
	})
	status, err := service.Status(context.Background())
	if err != nil || !status.Available || status.SummaryEnabled || calls.Load() != 0 {
		t.Fatalf("%+v %v", status, err)
	}
	if _, err := service.Complete(context.Background(), TextAIChapterPurpose, status.ProviderRevision, "fixture", text); !errors.Is(err, ErrTextAIDisabled) {
		t.Fatal(err)
	}
	if _, err := service.Complete(context.Background(), TextAIQueryPurpose, "old", "fixture", text); !errors.Is(err, ErrTextAIConfigChanged) {
		t.Fatal(err)
	}
	if calls.Load() != 0 {
		t.Fatal("called without purpose grant")
	}
	if _, err := service.Complete(context.Background(), TextAIQueryPurpose, status.ProviderRevision, "fixture", text); err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 1 {
		t.Fatal(calls.Load())
	}
}
func TestTextAIConfigurationChangeCancelsFlightAndPreventsABA(t *testing.T) {
	started := make(chan struct{})
	cancelled := make(chan struct{})
	release := make(chan struct{})
	service, _ := textAIFixture(t, func(w http.ResponseWriter, r *http.Request) {
		io.Copy(io.Discard, r.Body)
		close(started)
		select {
		case <-r.Context().Done():
			close(cancelled)
		case <-release:
		}
	})
	t.Cleanup(func() { close(release) })
	status, err := service.Status(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	result := make(chan error, 1)
	go func() {
		_, err := service.Complete(context.Background(), TextAIQueryPurpose, status.ProviderRevision, "fixture", "未看")
		result <- err
	}()
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("request not started")
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("query_parse_enabled", false).Error; err != nil {
		t.Fatal(err)
	}
	service.Invalidate()
	select {
	case err := <-result:
		if !errors.Is(err, context.Canceled) {
			t.Fatal(err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("flight not cancelled")
	}
	select {
	case <-cancelled:
	case <-time.After(5 * time.Second):
		t.Fatal("server request not cancelled")
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("query_parse_enabled", true).Error; err != nil {
		t.Fatal(err)
	}
	next, err := service.Status(context.Background())
	if err != nil || next.ProviderRevision == status.ProviderRevision {
		t.Fatalf("ABA grant %+v %v", next, err)
	}
	if err := service.Validate(context.Background(), TextAIQueryPurpose, status.ProviderRevision); !errors.Is(err, ErrTextAIConfigChanged) {
		t.Fatal(err)
	}
}
func TestTextAINoRedirectsNoRetriesAndBoundedResponse(t *testing.T) {
	for _, mode := range []string{"redirect", "failed", "too_large", "tools"} {
		t.Run(mode, func(t *testing.T) {
			var calls, targetCalls atomic.Int64
			target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { targetCalls.Add(1) }))
			defer target.Close()
			service, _ := textAIFixture(t, func(w http.ResponseWriter, r *http.Request) {
				calls.Add(1)
				switch mode {
				case "redirect":
					http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
				case "failed":
					http.Error(w, "private response", 500)
				case "too_large":
					io.WriteString(w, strings.Repeat("x", 1024*1024+1))
				case "tools":
					io.WriteString(w, `{"choices":[{"message":{"content":"{}","tool_calls":[{}]}}]}`)
				}
			})
			status, err := service.Status(context.Background())
			if err != nil {
				t.Fatal(err)
			}
			if _, err := service.Complete(context.Background(), TextAIQueryPurpose, status.ProviderRevision, "fixture", "未看"); err == nil {
				t.Fatal("accepted failed/unbounded/tool response")
			}
			if calls.Load() != 1 || targetCalls.Load() != 0 {
				t.Fatalf("retried or redirected: %d/%d", calls.Load(), targetCalls.Load())
			}
		})
	}
}

func TestTextAIRoutingStatusAll6PurposesAndZeroNetwork(t *testing.T) {
	var calls atomic.Int64
	service, server := textAIFixture(t, func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		textAIReply(w, `{}`)
	})
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url":       server.URL + "/vision/v1",
		"ai_vision_model":          "vision-m",
		"ai_text_base_url":         server.URL + "/text/v1",
		"ai_text_model":            "text-m",
		"semantic_embedding_model": "embed-m",
		"visual_chapter_enabled":   true,
		"video_qa_enabled":         true,
	}).Error; err != nil {
		t.Fatal(err)
	}

	routing, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if calls.Load() != 0 {
		t.Fatalf("RoutingStatus must make 0 network requests, got %d", calls.Load())
	}
	if !routing.Vision.Available || routing.Vision.Model != "vision-m" || routing.Vision.Provider != server.URL || routing.Vision.InheritedFromDefault {
		t.Fatalf("unexpected vision slot status: %+v", routing.Vision)
	}
	if !routing.Text.Available || routing.Text.Model != "text-m" || routing.Text.Provider != server.URL || routing.Text.InheritedFromDefault {
		t.Fatalf("unexpected text slot status: %+v", routing.Text)
	}
	if !routing.Embedding.Available || routing.Embedding.Model != "embed-m" || routing.Embedding.Provider != server.URL {
		t.Fatalf("unexpected embedding slot status: %+v", routing.Embedding)
	}
	if len(routing.Purposes) != 6 {
		t.Fatalf("expected 6 purposes, got %d: %+v", len(routing.Purposes), routing.Purposes)
	}
	for _, p := range allAIPurposes {
		if routing.Purposes[p].Revision == "" {
			t.Fatalf("missing revision for purpose %s", p)
		}
	}
	if !routing.Purposes[TextAIQueryPurpose].Enabled || routing.Purposes[TextAIChapterPurpose].Enabled ||
		routing.Purposes[AIPurposeContentAnalysis].Enabled || !routing.Purposes[AIPurposeVisualChapter].Enabled ||
		!routing.Purposes[AIPurposeVideoQA].Enabled || !routing.Purposes[AIPurposeVideoQAZoom].Enabled {
		t.Fatalf("unexpected purpose enabled flags: %+v", routing.Purposes)
	}

	// Legacy Status() stays unchanged and reads effectiveText.
	legacy, err := service.Status(context.Background())
	if err != nil || !legacy.Available || legacy.Model != "text-m" || legacy.Provider != server.URL ||
		legacy.ProviderRevision != routing.Purposes[TextAIQueryPurpose].Revision ||
		legacy.SummaryRevision != routing.Purposes[TextAIChapterPurpose].Revision {
		t.Fatalf("legacy Status mismatch: %+v err=%v", legacy, err)
	}

	// ResolveCapability returns effective endpoints for all 3 slots.
	for slot, wantModel := range map[AICapabilitySlot]string{
		AICapabilityVision: "vision-m", AICapabilityText: "text-m", AICapabilityEmbedding: "embed-m",
	} {
		cfg, err := service.ResolveCapability(context.Background(), slot)
		if err != nil || cfg.Model != wantModel {
			t.Fatalf("ResolveCapability(%s)=%+v err=%v", slot, cfg, err)
		}
	}
}

func TestTextAIPurposeGrantIsolationAndABA(t *testing.T) {
	setupVideoServiceTestDB(t)
	visionStarted := make(chan struct{})
	visionCancelled := make(chan struct{})
	visionRelease := make(chan struct{})
	t.Cleanup(func() { close(visionRelease) })

	visionSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		close(visionStarted)
		select {
		case <-r.Context().Done():
			close(visionCancelled)
		case <-visionRelease:
			textAIReply(w, `{"ok":true}`)
		}
	}))
	defer visionSrv.Close()

	textSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		textAIReply(w, `{"answer":"ok"}`)
	}))
	defer textSrv.Close()

	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url":       visionSrv.URL + "/v1",
		"ai_vision_model":          "v1",
		"ai_text_base_url":         textSrv.URL + "/v1",
		"ai_text_model":            "t1",
		"query_parse_enabled":      true,
		"chapter_summary_enabled":  true,
		"content_analysis_enabled": true,
		"visual_chapter_enabled":   true,
		"video_qa_enabled":         true,
	}).Error; err != nil {
		t.Fatal(err)
	}

	service := NewTextAIService()
	t.Cleanup(service.Invalidate)

	before, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}

	// Start an in-flight video_qa_zoom request on effectiveVision.
	zoomErrCh := make(chan error, 1)
	go func() {
		_, callErr := service.CompleteVision(
			context.Background(),
			AIPurposeVideoQAZoom,
			before.Purposes[AIPurposeVideoQAZoom].Revision,
			"zoom-inst",
			[]map[string]any{{"type": "text", "text": "check frame"}},
			VisionCompletionOpts{},
		)
		zoomErrCh <- callErr
	}()
	select {
	case <-visionStarted:
	case <-time.After(5 * time.Second):
		t.Fatal("vision zoom request did not start")
	}

	// Mutating ONLY ai_vision_model must cancel & rotate vision-dependent grants
	// while keeping all 4 text-only grants (query_parse, chapter_summary, visual_chapter, video_qa) untouched!
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("ai_vision_model", "v2").Error; err != nil {
		t.Fatal(err)
	}
	afterVision, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-zoomErrCh:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("expected context.Canceled on vision grant rotation, got %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("in-flight video_qa_zoom was not cancelled")
	}
	select {
	case <-visionCancelled:
	case <-time.After(5 * time.Second):
		t.Fatal("vision server request was not cancelled")
	}
	for _, textOnly := range []string{TextAIQueryPurpose, TextAIChapterPurpose, AIPurposeVisualChapter, AIPurposeVideoQA} {
		if afterVision.Purposes[textOnly].Revision != before.Purposes[textOnly].Revision {
			t.Fatalf("vision change unexpectedly rotated text-only purpose %s", textOnly)
		}
	}
	for _, visionDep := range []string{AIPurposeContentAnalysis, AIPurposeVideoQAZoom} {
		if afterVision.Purposes[visionDep].Revision == before.Purposes[visionDep].Revision {
			t.Fatalf("vision change failed to rotate vision-dependent purpose %s", visionDep)
		}
	}

	// Mutating ONLY ai_text_model must rotate text-dependent grants while preserving video_qa_zoom!
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("ai_text_model", "t2").Error; err != nil {
		t.Fatal(err)
	}
	afterText, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if afterText.Purposes[AIPurposeVideoQAZoom].Revision != afterVision.Purposes[AIPurposeVideoQAZoom].Revision {
		t.Fatal("text change unexpectedly rotated vision-only purpose video_qa_zoom")
	}
	for _, textDep := range []string{TextAIQueryPurpose, TextAIChapterPurpose, AIPurposeContentAnalysis, AIPurposeVisualChapter, AIPurposeVideoQA} {
		if afterText.Purposes[textDep].Revision == afterVision.Purposes[textDep].Revision {
			t.Fatalf("text change failed to rotate purpose %s", textDep)
		}
	}

	// Toggle visual_chapter_enabled false -> true (ABA): old revision rejected, chapter_summary untouched.
	oldVisualRev := afterText.Purposes[AIPurposeVisualChapter].Revision
	oldChapterRev := afterText.Purposes[TextAIChapterPurpose].Revision
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("visual_chapter_enabled", false).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := service.RoutingStatus(context.Background()); err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("visual_chapter_enabled", true).Error; err != nil {
		t.Fatal(err)
	}
	afterABA, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if afterABA.Purposes[AIPurposeVisualChapter].Revision == oldVisualRev {
		t.Fatal("ABA toggle reused old visual_chapter revision")
	}
	if afterABA.Purposes[TextAIChapterPurpose].Revision != oldChapterRev {
		t.Fatal("toggling visual_chapter unexpectedly rotated chapter_summary")
	}
	if err := service.Validate(context.Background(), AIPurposeVisualChapter, oldVisualRev); !errors.Is(err, ErrTextAIConfigChanged) {
		t.Fatalf("old ABA revision should fail with ErrTextAIConfigChanged, got %v", err)
	}

	// visual_chapter works using effectiveText ONLY even when effectiveVision is unconfigured!
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url": "",
		"ai_tagging_model":    "",
		"ai_vision_base_url":  "",
		"ai_vision_model":     "",
	}).Error; err != nil {
		t.Fatal(err)
	}
	textOnlyStatus, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if textOnlyStatus.Vision.Available || !textOnlyStatus.Text.Available {
		t.Fatalf("expected text available & vision unavailable: %+v", textOnlyStatus)
	}
	if _, err := service.CompleteText(context.Background(), AIPurposeVisualChapter, textOnlyStatus.Purposes[AIPurposeVisualChapter].Revision, "inst", "timeline", TextCompletionOpts{}); err != nil {
		t.Fatalf("visual_chapter should succeed with text-only config: %v", err)
	}
	if err := service.Validate(context.Background(), AIPurposeContentAnalysis, textOnlyStatus.Purposes[AIPurposeContentAnalysis].Revision); !errors.Is(err, ErrTextAIUnavailable) {
		t.Fatalf("content_analysis must require vision+text: %v", err)
	}
	if err := service.Validate(context.Background(), AIPurposeVideoQAZoom, textOnlyStatus.Purposes[AIPurposeVideoQAZoom].Revision); !errors.Is(err, ErrTextAIUnavailable) {
		t.Fatalf("video_qa_zoom must require vision: %v", err)
	}
}

func TestTextAICompleteVisionJSONFallbackAndBillingSafeRetries(t *testing.T) {
	var visionCalls atomic.Int64
	var qaCalls atomic.Int64
	var ca500Calls atomic.Int64
	var ca429Calls atomic.Int64

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		switch r.URL.Path {
		case "/vision/v1/chat/completions":
			n := visionCalls.Add(1)
			if n == 1 {
				if _, hasRF := body["response_format"]; !hasRF {
					t.Error("first vision call should send response_format")
				}
				w.WriteHeader(http.StatusBadRequest)
				_, _ = io.WriteString(w, `{"error":{"message":"unsupported parameter: response_format"}}`)
				return
			}
			if _, hasRF := body["response_format"]; hasRF {
				t.Errorf("call %d should omit response_format after fallback", n)
			}
			textAIReply(w, `{"events":[]}`)
		case "/qa429/v1/chat/completions":
			qaCalls.Add(1)
			w.Header().Set("Retry-After", "1")
			w.WriteHeader(http.StatusTooManyRequests)
		case "/ca500/v1/chat/completions":
			ca500Calls.Add(1)
			w.WriteHeader(http.StatusInternalServerError)
		case "/ca429/v1/chat/completions":
			if ca429Calls.Add(1) == 1 {
				w.Header().Set("Retry-After", "1")
				w.WriteHeader(http.StatusTooManyRequests)
				return
			}
			textAIReply(w, `{"ok":true}`)
		}
	}))
	defer server.Close()

	setupVideoServiceTestDB(t)
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url":       server.URL + "/vision/v1",
		"ai_vision_model":          "v-fallback",
		"ai_text_base_url":         server.URL + "/qa429/v1",
		"ai_text_model":            "t-model",
		"content_analysis_enabled": true,
		"video_qa_enabled":         true,
	}).Error; err != nil {
		t.Fatal(err)
	}
	service := NewTextAIService()
	t.Cleanup(service.Invalidate)

	routing, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}

	// 1. Vision response_format 400 fallback + process-local cache on second call.
	parts := []map[string]any{{"type": "text", "text": "analyze"}, {"type": "image_url", "image_url": map[string]any{"url": syntheticProbeVisionDataURL(), "detail": "high"}}}
	out, err := service.CompleteVision(context.Background(), AIPurposeContentAnalysis, routing.Purposes[AIPurposeContentAnalysis].Revision, "sys", parts, VisionCompletionOpts{})
	if err != nil || out != `{"events":[]}` || visionCalls.Load() != 2 {
		t.Fatalf("expected 1 fallback retry on response_format 400: out=%q err=%v calls=%d", out, err, visionCalls.Load())
	}
	// Second call should directly omit response_format (only 1 request).
	if _, err := service.CompleteVision(context.Background(), AIPurposeContentAnalysis, routing.Purposes[AIPurposeContentAnalysis].Revision, "sys", parts, VisionCompletionOpts{}); err != nil || visionCalls.Load() != 3 {
		t.Fatalf("expected cached noJSONMode to avoid extra 400: err=%v calls=%d", err, visionCalls.Load())
	}
	// Reject non-vision purpose on CompleteVision.
	if _, err := service.CompleteVision(context.Background(), AIPurposeVideoQA, routing.Purposes[AIPurposeVideoQA].Revision, "sys", parts, VisionCompletionOpts{}); !errors.Is(err, ErrLibraryQueryInvalid) {
		t.Fatalf("CompleteVision must reject text-only purpose: %v", err)
	}

	// 2. Interactive video_qa MUST NEVER auto-retry even on 429 with Allow429Retry=true.
	if _, err := service.CompleteText(context.Background(), AIPurposeVideoQA, routing.Purposes[AIPurposeVideoQA].Revision, "sys", "what happened?", TextCompletionOpts{Allow429Retry: true}); !errors.Is(err, ErrTextAIFailed) || qaCalls.Load() != 1 {
		t.Fatalf("interactive video_qa must not retry 429: err=%v calls=%d", err, qaCalls.Load())
	}

	// 3. Batch content_analysis MUST NEVER retry HTTP 500.
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("ai_text_base_url", server.URL+"/ca500/v1").Error; err != nil {
		t.Fatal(err)
	}
	routing, _ = service.RoutingStatus(context.Background())
	if _, err := service.CompleteText(context.Background(), AIPurposeContentAnalysis, routing.Purposes[AIPurposeContentAnalysis].Revision, "sys", "reduce", TextCompletionOpts{Allow429Retry: true}); !errors.Is(err, ErrTextAIFailed) || ca500Calls.Load() != 1 {
		t.Fatalf("content_analysis must never retry HTTP 500: err=%v calls=%d", err, ca500Calls.Load())
	}

	// 4. Batch content_analysis with Allow429Retry=true retries 429 cleanly.
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("ai_text_base_url", server.URL+"/ca429/v1").Error; err != nil {
		t.Fatal(err)
	}
	routing, _ = service.RoutingStatus(context.Background())
	out, err = service.CompleteText(context.Background(), AIPurposeContentAnalysis, routing.Purposes[AIPurposeContentAnalysis].Revision, "sys", "reduce", TextCompletionOpts{Allow429Retry: true})
	if err != nil || out != `{"ok":true}` || ca429Calls.Load() != 2 {
		t.Fatalf("content_analysis should retry 429 once and succeed: out=%q err=%v calls=%d", out, err, ca429Calls.Load())
	}
}

func TestTextAICompleteAgentTurnToolsFallbackRedactionAndGuards(t *testing.T) {
	var mode atomic.Value
	mode.Store("tool_call")
	var calls atomic.Int64
	var lastBody atomic.Value

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		raw, _ := io.ReadAll(r.Body)
		lastBody.Store(string(raw))
		switch mode.Load().(string) {
		case "tool_call":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []any{map[string]any{
					"finish_reason": "tool_calls",
					"message": map[string]any{
						"role":    "assistant",
						"content": nil,
						"tool_calls": []any{map[string]any{
							"id":   "",
							"type": "function",
							"function": map[string]any{
								"name":      "search_subtitles",
								"arguments": `{"query":"咖啡"}`,
							},
						}},
					},
				}},
			})
		case "reject_400":
			w.WriteHeader(http.StatusBadRequest)
			_, _ = io.WriteString(w, `{"error":{"message":"tools parameter not supported"}}`)
		case "reject_422":
			w.WriteHeader(http.StatusUnprocessableEntity)
			_, _ = io.WriteString(w, `{"error":{"message":"unprocessable tools"}}`)
		case "reject_501":
			w.WriteHeader(http.StatusNotImplemented)
			_, _ = io.WriteString(w, `{"error":{"message":"not implemented"}}`)
		case "redirect":
			http.Redirect(w, r, "http://127.0.0.1:1/never", http.StatusTemporaryRedirect)
		case "too_large":
			_, _ = io.WriteString(w, strings.Repeat("a", textAIDefaultRespBytes+16))
		case "final_json":
			textAIReply(w, `{"answer":"完成","grounded":true,"citations":[]}`)
		}
	}))
	defer server.Close()

	setupVideoServiceTestDB(t)
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_text_base_url":   server.URL + "/v1",
		"ai_text_model":      "agent-text-model",
		"ai_text_api_key":    "sk-text-secret-999",
		"ai_vision_base_url": server.URL + "/v1",
		"ai_vision_model":    "agent-vision-model",
		"ai_vision_api_key":  "sk-vision-secret-888",
		"video_qa_enabled":   true,
		"ai_output_language": "zh-CN",
	}).Error; err != nil {
		t.Fatal(err)
	}

	service := NewTextAIService()
	t.Cleanup(service.Invalidate)
	routing, err := service.RoutingStatus(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	qaRev := routing.Purposes[AIPurposeVideoQA].Revision
	tools := []TextAIToolDefinition{{
		Type:     "function",
		Function: TextAIToolFunctionDef{Name: "search_subtitles", Description: "search"},
	}}

	// 1. Disallowed purpose (query_parse) must be rejected with zero network calls.
	if _, err := service.CompleteAgentTurn(context.Background(), TextAIQueryPurpose, routing.Purposes[TextAIQueryPurpose].Revision, "sys", []TextAIAgentMessage{{Role: "user", Content: "hi"}}, tools, AgentTurnOpts{}); !errors.Is(err, ErrLibraryQueryInvalid) {
		t.Fatalf("expected ErrLibraryQueryInvalid for query_parse agent turn, got %v", err)
	}
	// 2. Text slot rejects multimodal ContentParts.
	if _, err := service.CompleteAgentTurn(context.Background(), AIPurposeVideoQA, qaRev, "sys", []TextAIAgentMessage{{
		Role:         "user",
		ContentParts: []map[string]any{{"type": "image_url", "image_url": map[string]any{"url": syntheticProbeVisionDataURL()}}},
	}}, tools, AgentTurnOpts{Slot: AICapabilityText}); !errors.Is(err, ErrLibraryQueryInvalid) {
		t.Fatalf("expected ErrLibraryQueryInvalid for multimodal parts on text slot, got %v", err)
	}
	if calls.Load() != 0 {
		t.Fatalf("expected 0 outbound calls on rejected turns, got %d", calls.Load())
	}

	// 3. Normal tool_calls turn: redacts both API keys, appends output language directive, synthesizes empty call ID.
	res, err := service.CompleteAgentTurn(
		context.Background(),
		AIPurposeVideoQA,
		qaRev,
		"test-sys sk-text-secret-999",
		[]TextAIAgentMessage{{Role: "user", Content: "leak sk-text-secret-999 and sk-vision-secret-888"}},
		tools,
		AgentTurnOpts{Slot: AICapabilityText},
	)
	if err != nil {
		t.Fatalf("CompleteAgentTurn failed: %v", err)
	}
	if len(res.ToolCalls) != 1 || res.ToolCalls[0].ID != "call_1" || res.ToolCalls[0].Function.Name != "search_subtitles" {
		t.Fatalf("unexpected tool calls: %+v", res.ToolCalls)
	}
	sentPayload, _ := lastBody.Load().(string)
	if strings.Contains(sentPayload, "sk-text-secret-999") || strings.Contains(sentPayload, "sk-vision-secret-888") {
		t.Fatalf("outbound agent payload leaked secret: %s", sentPayload)
	}
	if !strings.Contains(sentPayload, "简体中文") {
		t.Fatalf("outbound agent payload missing output language directive")
	}

	// 4. Redirect & response byte cap enforcement (0 retries).
	mode.Store("redirect")
	beforeCalls := calls.Load()
	if _, err := service.CompleteAgentTurn(context.Background(), AIPurposeVideoQA, qaRev, "sys", []TextAIAgentMessage{{Role: "user", Content: "q"}}, nil, AgentTurnOpts{}); !errors.Is(err, ErrTextAIFailed) {
		t.Fatalf("expected ErrTextAIFailed on redirect, got %v", err)
	}
	if calls.Load() != beforeCalls+1 {
		t.Fatalf("expected 0 retries on redirect")
	}
	mode.Store("too_large")
	if _, err := service.CompleteAgentTurn(context.Background(), AIPurposeVideoQA, qaRev, "sys", []TextAIAgentMessage{{Role: "user", Content: "q"}}, nil, AgentTurnOpts{}); !errors.Is(err, ErrTextAIOutput) {
		t.Fatalf("expected ErrTextAIOutput on oversized response, got %v", err)
	}

	// 5. HTTP 400/422/501 with tools returns ErrTextAIToolsUnsupported and caches noToolsMode.
	for _, rejectMode := range []string{"reject_400", "reject_422", "reject_501"} {
		service.Invalidate()
		routing, _ = service.RoutingStatus(context.Background())
		qaRev = routing.Purposes[AIPurposeVideoQA].Revision
		mode.Store(rejectMode)
		before := calls.Load()
		if _, err := service.CompleteAgentTurn(context.Background(), AIPurposeVideoQA, qaRev, "sys", []TextAIAgentMessage{{Role: "user", Content: "q"}}, tools, AgentTurnOpts{}); !errors.Is(err, ErrTextAIToolsUnsupported) {
			t.Fatalf("%s: expected ErrTextAIToolsUnsupported, got %v", rejectMode, err)
		}
		// Second call with tools hits cache without extra HTTP call.
		if _, err := service.CompleteAgentTurn(context.Background(), AIPurposeVideoQA, qaRev, "sys", []TextAIAgentMessage{{Role: "user", Content: "q"}}, tools, AgentTurnOpts{}); !errors.Is(err, ErrTextAIToolsUnsupported) {
			t.Fatalf("%s cached: expected ErrTextAIToolsUnsupported, got %v", rejectMode, err)
		}
		if calls.Load() != before+1 {
			t.Fatalf("%s: expected cached noToolsMode to skip second HTTP call, calls=%d", rejectMode, calls.Load()-before)
		}
	}
}
