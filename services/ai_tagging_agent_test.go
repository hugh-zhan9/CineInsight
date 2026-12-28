package services

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

type scriptedAgentClient struct {
	decisions []AITagAgentDecision
	index     int
}

func (c *scriptedAgentClient) AnalyzeTags(context.Context, AITaggingRequest) ([]AITagSuggestion, error) {
	return nil, nil
}

func (c *scriptedAgentClient) DecideNextAction(context.Context, AITagAgentDecisionRequest) (AITagAgentDecision, error) {
	decision := c.decisions[c.index]
	c.index++
	return decision, nil
}

type fakeTemporaryTranscriptProvider struct{}

func (fakeTemporaryTranscriptProvider) GenerateTemporaryTranscript(context.Context, models.Video, int) (TemporaryTranscriptEvidence, error) {
	return TemporaryTranscriptEvidence{Text: "private temporary transcript", DetectedLang: "zh", Engine: "whisperx"}, nil
}

type fakeSameSourceProvider struct{}

func (fakeSameSourceProvider) FindSameSource(context.Context, models.Video, AITaggingAIClient) (AISameSourceEvidence, error) {
	return AISameSourceEvidence{Summary: "发现同源视频 candidate.mp4", Relations: []VideoSameSourceReviewItem{{ID: 9}}}, nil
}

func TestAgentEvidenceLoopUsesEachExpensiveToolOnceAndDoesNotPersistTranscript(t *testing.T) {
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "agent.mp4", Path: "/tmp/agent.mp4", Duration: 60}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	service := NewAITaggingService()
	service.transcript = fakeTemporaryTranscriptProvider{}
	service.sameSource = fakeSameSourceProvider{}
	if err := service.setProcessing(video.ID, strings.Repeat("a", 64)); err != nil {
		t.Fatal(err)
	}
	client := &scriptedAgentClient{decisions: []AITagAgentDecision{
		{Action: models.AITagAgentActionTranscript},
		{Action: models.AITagAgentActionFindSameSource},
		{Action: models.AITagAgentActionFinalize},
	}}
	evidence, err := service.runAgentEvidenceLoop(context.Background(), video, nil, AITaggingEvidence{}, strings.Repeat("a", 64), AITaggingConfig{MaxExtraFrames: 20, SubtitleCharLimit: 1000}, client)
	if err != nil {
		t.Fatal(err)
	}
	if evidence.SubtitleText != "private temporary transcript" || !evidence.SubtitleTemporary {
		t.Fatalf("temporary transcript missing from in-memory evidence: %+v", evidence)
	}
	if !strings.Contains(evidence.AdditionalProperties["same_source_evidence"], "candidate.mp4") {
		t.Fatalf("same-source evidence missing: %+v", evidence.AdditionalProperties)
	}
	if strings.Contains(evidence.SummaryJSON(), "private temporary transcript") {
		t.Fatal("temporary transcript must not be persisted in evidence summary")
	}
	tag := models.Tag{Name: "temporary-evidence"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := service.persistSuggestions(video, []models.Tag{tag}, evidence, []AITagSuggestion{{
		Label: "temporary-evidence", Confidence: models.AITagConfidenceHigh,
		Reasoning: "private temporary transcript",
	}}); err != nil {
		t.Fatal(err)
	}
	var candidate models.AITagCandidate
	if err := database.DB.First(&candidate).Error; err != nil {
		t.Fatal(err)
	}
	if strings.Contains(candidate.Reasoning, "private temporary transcript") || !strings.Contains(candidate.Reasoning, "正文未保存") {
		t.Fatalf("temporary transcript must not leak through model reasoning: %q", candidate.Reasoning)
	}
	var steps []models.AITagAgentStep
	if err := database.DB.Order("round").Find(&steps).Error; err != nil {
		t.Fatal(err)
	}
	if len(steps) != 3 || steps[0].Action != models.AITagAgentActionTranscript || steps[1].ActualCount != 1 || steps[2].FinishReason != "model_finalize" {
		t.Fatalf("unexpected persisted agent steps: %+v", steps)
	}
}

func TestAgentEvidenceLoopForcesFinalizeAtDecisionBudget(t *testing.T) {
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "budget.mp4", Path: "/tmp/budget.mp4", Duration: 60}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	service := NewAITaggingService()
	service.transcript = fakeTemporaryTranscriptProvider{}
	if err := service.setProcessing(video.ID, strings.Repeat("b", 64)); err != nil {
		t.Fatal(err)
	}
	client := &scriptedAgentClient{decisions: []AITagAgentDecision{
		{Action: models.AITagAgentActionTranscript},
		{Action: models.AITagAgentActionTranscript},
		{Action: models.AITagAgentActionTranscript},
		{Action: models.AITagAgentActionTranscript},
	}}
	if _, err := service.runAgentEvidenceLoop(context.Background(), video, nil, AITaggingEvidence{}, strings.Repeat("b", 64), AITaggingConfig{MaxExtraFrames: 20}, client); err != nil {
		t.Fatal(err)
	}
	var final models.AITagAgentStep
	if err := database.DB.Order("round DESC").First(&final).Error; err != nil {
		t.Fatal(err)
	}
	if final.Round != aiTagAgentMaxDecisions || final.FinishReason != "decision_budget_exhausted" || final.ToolStatus != models.AITagToolStatusRejected {
		t.Fatalf("fourth decision must force finalization: %+v", final)
	}
}

func TestAgentEvidenceLoopRejectsWholeOverBudgetFrameRequest(t *testing.T) {
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "over-budget.mp4", Path: "/tmp/over-budget.mp4", Duration: 60}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	service := NewAITaggingService()
	fingerprint := strings.Repeat("c", 64)
	if err := service.setProcessing(video.ID, fingerprint); err != nil {
		t.Fatal(err)
	}
	client := &scriptedAgentClient{decisions: []AITagAgentDecision{
		{Action: models.AITagAgentActionMoreFrames, RequestedFrameCount: 21},
		{Action: models.AITagAgentActionFinalize},
	}}
	evidence, err := service.runAgentEvidenceLoop(context.Background(), video, nil, AITaggingEvidence{}, fingerprint, AITaggingConfig{MaxExtraFrames: 20}, client)
	if err != nil {
		t.Fatal(err)
	}
	if len(evidence.Frames) != 0 {
		t.Fatalf("over-budget request must be rejected atomically, got %d frames", len(evidence.Frames))
	}
	var first models.AITagAgentStep
	if err := database.DB.Order("round").First(&first).Error; err != nil {
		t.Fatal(err)
	}
	if first.ToolStatus != models.AITagToolStatusRejected || first.ObservationCode != "extra_frame_budget_exceeded" {
		t.Fatalf("unexpected over-budget step: %+v", first)
	}
}

func TestAgentEvidenceLoopRejectsFrameCountOnNonFrameAction(t *testing.T) {
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "invalid-count.mp4", Path: "/tmp/invalid-count.mp4"}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	service := NewAITaggingService()
	service.transcript = fakeTemporaryTranscriptProvider{}
	fingerprint := strings.Repeat("f", 64)
	if err := service.setProcessing(video.ID, fingerprint); err != nil {
		t.Fatal(err)
	}
	client := &scriptedAgentClient{decisions: []AITagAgentDecision{
		{Action: models.AITagAgentActionTranscript, RequestedFrameCount: 3},
		{Action: models.AITagAgentActionFinalize},
	}}
	evidence, err := service.runAgentEvidenceLoop(context.Background(), video, nil, AITaggingEvidence{}, fingerprint, AITaggingConfig{MaxExtraFrames: 20}, client)
	if err != nil {
		t.Fatal(err)
	}
	if evidence.SubtitleText != "" {
		t.Fatal("non-frame action with frame count must not execute")
	}
	var first models.AITagAgentStep
	if err := database.DB.Order("round").First(&first).Error; err != nil {
		t.Fatal(err)
	}
	if first.ObservationCode != "unexpected_frame_count" || first.ToolStatus != models.AITagToolStatusRejected {
		t.Fatalf("unexpected rejected step: %+v", first)
	}
}

func TestParseAITagAgentDecisionAndRepresentativeFrameBoundary(t *testing.T) {
	decision, err := parseAITagAgentDecision("```json\n{\"action\":\"request_more_frames\",\"requested_frame_count\":7}\n```")
	if err != nil || decision.Action != models.AITagAgentActionMoreFrames || decision.RequestedFrameCount != 7 {
		t.Fatalf("unexpected decision=%+v err=%v", decision, err)
	}
	if _, err := parseAITagAgentDecision(`{"action":"unknown"}`); err == nil {
		t.Fatal("unknown action must fail")
	}
	legacy, err := parseAITagAgentDecision(`{"reasoning":"enough evidence"}`)
	if err != nil || legacy.Action != models.AITagAgentActionFinalize {
		t.Fatalf("missing action must preserve legacy finalize compatibility: %+v err=%v", legacy, err)
	}
	frames := []AITaggingFrame{{Index: 1}, {Index: 2}, {Index: 3}}
	selected := selectRepresentativeAITaggingFrames(frames, 1)
	if len(selected) != 1 || selected[0].Index != 2 {
		t.Fatalf("single representative frame must use the middle frame: %+v", selected)
	}
}

func TestRejectedSameSourcePairBlocksOnlyUnchangedFingerprints(t *testing.T) {
	setupVideoServiceTestDB(t)
	videos := []models.Video{{Name: "a.mp4", Path: "/tmp/a.mp4"}, {Name: "b.mp4", Path: "/tmp/b.mp4"}}
	if err := database.DB.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	relation := models.VideoSameSourceRelation{
		VideoAID: videos[0].ID, VideoBID: videos[1].ID,
		VideoAFingerprint: "left-v1", VideoBFingerprint: "right-v1",
		Status: models.VideoSameSourceStatusRejected, Confidence: models.AITagConfidenceHigh,
		DetectionVersion: sameSourceFingerprintVersion, IsUnread: false, RejectedAt: &now,
	}
	if err := database.DB.Create(&relation).Error; err != nil {
		t.Fatal(err)
	}
	blocked, err := rejectedSameSourcePairStillCurrent(videos[1].ID, videos[0].ID, "right-v1", "left-v1")
	if err != nil || !blocked {
		t.Fatalf("unchanged rejected fingerprints must remain blocked: blocked=%v err=%v", blocked, err)
	}
	blocked, err = rejectedSameSourcePairStillCurrent(videos[0].ID, videos[1].ID, "left-v2", "right-v1")
	if err != nil || blocked {
		t.Fatalf("changed content fingerprint must allow re-confirmation: blocked=%v err=%v", blocked, err)
	}
}

func TestTemporaryTranscriptSlotWaitIsContextAware(t *testing.T) {
	service := NewSubtitleService(t.TempDir())
	if err := service.acquireTranscriptionSlot(context.Background()); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if err := service.acquireTranscriptionSlot(ctx); err == nil {
		t.Fatal("cancelled waiter must not block on the shared transcription slot")
	}
	service.releaseTranscriptionSlot()
}

func TestSameSourceRelationReviewLifecycleIsNormalizedAndIdempotent(t *testing.T) {
	setupVideoServiceTestDB(t)
	videos := []models.Video{{Name: "left.mp4", Path: "/tmp/left.mp4"}, {Name: "right.mp4", Path: "/tmp/right.mp4"}}
	if err := database.DB.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	service := NewAISameSourceService(nil)
	leftFingerprint := models.VideoVisualFingerprint{VideoID: videos[0].ID, ContentFingerprint: "left-content"}
	rightFingerprint := models.VideoVisualFingerprint{VideoID: videos[1].ID, ContentFingerprint: "right-content"}
	relation, err := service.persistDetectedRelation(videos[1], videos[0], rightFingerprint, leftFingerprint, AISameSourceComparison{
		SameSource: true, Confidence: models.AITagConfidenceHigh, Reasoning: "matching frames",
	})
	if err != nil {
		t.Fatal(err)
	}
	if relation.VideoAID != videos[0].ID || relation.VideoBID != videos[1].ID || !relation.IsUnread {
		t.Fatalf("relation pair must be normalized and unread: %+v", relation)
	}
	if err := service.MarkRelationRead(relation.ID); err != nil {
		t.Fatal(err)
	}
	if err := service.MarkRelationRead(relation.ID); err != nil {
		t.Fatalf("mark read must be idempotent: %v", err)
	}
	if err := service.RejectRelation(relation.ID); err != nil {
		t.Fatal(err)
	}
	if err := service.RejectRelation(relation.ID); err != nil {
		t.Fatalf("reject must be idempotent: %v", err)
	}
	protected, err := service.persistDetectedRelation(videos[0], videos[1], leftFingerprint, rightFingerprint, AISameSourceComparison{
		SameSource: true, Confidence: models.AITagConfidenceHigh, Reasoning: "late model response",
	})
	if err != nil {
		t.Fatal(err)
	}
	if protected.Status != models.VideoSameSourceStatusRejected {
		t.Fatalf("late detection must not overwrite a current user rejection: %+v", protected)
	}
	blocked, err := rejectedSameSourcePairStillCurrent(videos[0].ID, videos[1].ID, "left-content", "right-content")
	if err != nil || !blocked {
		t.Fatalf("rejected current relation must block re-confirmation: blocked=%v err=%v", blocked, err)
	}
}

func TestSameSourceReviewCanBeConfirmedAndExcludesDeletedVideos(t *testing.T) {
	setupVideoServiceTestDB(t)
	videos := []models.Video{{Name: "left.mp4", Path: "/tmp/left-review.mp4"}, {Name: "right.mp4", Path: "/tmp/right-review.mp4"}}
	if err := database.DB.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	service := NewAISameSourceService(nil)
	relation, err := service.persistDetectedRelation(
		videos[0], videos[1],
		models.VideoVisualFingerprint{VideoID: videos[0].ID, ContentFingerprint: "left-review"},
		models.VideoVisualFingerprint{VideoID: videos[1].ID, ContentFingerprint: "right-review"},
		AISameSourceComparison{SameSource: true, Confidence: models.AITagConfidenceHigh, Reasoning: "same"},
	)
	if err != nil {
		t.Fatal(err)
	}
	items, err := service.ListRelations(models.VideoSameSourceStatusDetected, false)
	if err != nil || len(items) != 1 {
		t.Fatalf("unreviewed relation should be visible: items=%+v err=%v", items, err)
	}
	if err := service.ConfirmRelation(relation.ID); err != nil {
		t.Fatal(err)
	}
	if err := service.ConfirmRelation(relation.ID); err != nil {
		t.Fatalf("confirm must be idempotent: %v", err)
	}
	items, err = service.ListRelations(models.VideoSameSourceStatusDetected, false)
	if err != nil || len(items) != 0 {
		t.Fatalf("confirmed relation should leave the workbench: items=%+v err=%v", items, err)
	}

	if err := database.DB.Model(&relation).Updates(map[string]interface{}{"reviewed_at": nil, "is_unread": true}).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Delete(&videos[0]).Error; err != nil {
		t.Fatal(err)
	}
	items, err = service.ListRelations(models.VideoSameSourceStatusDetected, false)
	if err != nil || len(items) != 0 {
		t.Fatalf("relations containing a deleted video should be hidden: items=%+v err=%v", items, err)
	}
}

type agentWireMessage struct {
	Role       string `json:"role"`
	Content    any    `json:"content"`
	ToolCallID string `json:"tool_call_id"`
	ToolCalls  []struct {
		ID       string `json:"id"`
		Function struct {
			Arguments string `json:"arguments"`
		} `json:"function"`
	} `json:"tool_calls"`
}

type agentWireRequest struct {
	Messages []agentWireMessage `json:"messages"`
	Tools    []struct {
		Type     string `json:"type"`
		Function struct {
			Name       string `json:"name"`
			Parameters struct {
				Required []string `json:"required"`
			} `json:"parameters"`
		} `json:"function"`
	} `json:"tools"`
	raw string
}

func (r agentWireRequest) check(t *testing.T, tools bool, images int, roles ...string) {
	t.Helper()
	if strings.Contains(r.raw, `"parallel_tool_calls"`) || strings.Contains(r.raw, `"response_format"`) {
		t.Fatal("unexpected gateway options")
	}
	if tools {
		var names []string
		for _, tool := range r.Tools {
			if tool.Type != "function" {
				t.Fatalf("unexpected tool type %q", tool.Type)
			}
			names = append(names, tool.Function.Name)
			if tool.Function.Name == "request_more_frames" && !slices.Contains(tool.Function.Parameters.Required, "requested_frame_count") {
				t.Fatal("request_more_frames must require a frame count")
			}
		}
		slices.Sort(names)
		if !slices.Equal(names, []string{"finalize", "find_same_source", "request_more_frames", "request_transcript"}) {
			t.Fatalf("tools = %v", names)
		}
	} else if strings.Contains(r.raw, `"tools":`) {
		t.Fatal("final or stateless turn advertised tools")
	}
	if got := strings.Count(r.raw, `"type":"image_url"`); got != images {
		t.Fatalf("images = %d, want %d", got, images)
	}
	var gotRoles, pending []string
	for i, msg := range r.Messages {
		gotRoles = append(gotRoles, msg.Role)
		if msg.Role == "tool" {
			if len(pending) == 0 || msg.ToolCallID != pending[0] {
				t.Fatalf("orphan or out-of-order tool id %q, pending %v", msg.ToolCallID, pending)
			}
			pending = pending[1:]
			if content, ok := msg.Content.(string); !ok || !json.Valid([]byte(content)) {
				t.Fatal("tool content must be JSON text")
			}
		} else if len(pending) != 0 {
			t.Fatalf("missing tool replies for %v before %s", pending, msg.Role)
		}
		for _, call := range msg.ToolCalls {
			if call.ID == "" || msg.Role != "assistant" {
				t.Fatal("tool call must have an ID and belong to assistant")
			}
			pending = append(pending, call.ID)
		}
		if _, ok := msg.Content.([]any); ok && (msg.Role != "user" || i != len(r.Messages)-1 || images == 0) {
			t.Fatalf("multimodal content in message %d (%s)", i, msg.Role)
		}
	}
	if len(pending) != 0 || len(roles) > 0 && !slices.Equal(gotRoles, roles) {
		t.Fatalf("roles = %v, want %v, unanswered calls = %v", gotRoles, roles, pending)
	}
}

func agentCall(id, name string, args any) map[string]any {
	return map[string]any{"id": id, "type": "function", "function": map[string]any{"name": name, "arguments": args}}
}

// Each scripted reply is an HTTP status, JSON content, or one or more tool calls.
func newAgentRelay(t *testing.T, replies ...any) (*OpenAICompatibleAITaggingClient, func() []agentWireRequest) {
	t.Helper()
	var mu sync.Mutex
	var requests []agentWireRequest
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		var req agentWireRequest
		if err != nil || json.Unmarshal(body, &req) != nil {
			t.Error("invalid request")
			w.WriteHeader(401)
			return
		}
		req.raw = string(body)
		mu.Lock()
		index := len(requests)
		requests = append(requests, req)
		mu.Unlock()
		if index >= len(replies) {
			t.Errorf("unexpected request %d", index+1)
			w.WriteHeader(401)
			return
		}
		msg := map[string]any{"role": "assistant"}
		reason := "tool_calls"
		switch reply := replies[index].(type) {
		case int:
			http.Error(w, "relay error: private temporary transcript secret-test-key", reply)
			return
		case string:
			msg["content"], msg["tool_calls"], reason = reply, []any{}, "stop"
		case map[string]any:
			msg["tool_calls"] = []any{reply}
		case []map[string]any:
			msg["tool_calls"] = reply
		}
		json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"finish_reason": reason, "message": msg}}})
	}))
	t.Cleanup(server.Close)
	c := NewOpenAICompatibleAITaggingClient(AITaggingConfig{
		BaseURL: server.URL, APIKey: "secret-test-key", Model: "tag-test", ImagesPerRequest: 2,
		MaxExtraFrames: 8, SubtitleCharLimit: 100,
	}).(*OpenAICompatibleAITaggingClient)
	c.retryBaseDelay = 0
	return c, func() []agentWireRequest {
		t.Helper()
		server.Close()
		if len(requests) != len(replies) || c.AITaggingUsage().RequestCount != len(replies) {
			t.Fatalf("HTTP calls = %d, usage = %d, want %d", len(requests), c.AITaggingUsage().RequestCount, len(replies))
		}
		if len(c.sessions) != 0 {
			t.Fatal("session still registered")
		}
		return requests
	}
}

func agentLoopFixture(t *testing.T) (*AITaggingService, models.Video, []models.Tag) {
	t.Helper()
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "agent.mp4", Path: "/private/secret vault/agent.mp4", Directory: "/private/secret vault", Duration: 10}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	tags := []models.Tag{{Name: "咖啡", Namespace: "场景"}}
	if err := database.DB.Create(&tags).Error; err != nil {
		t.Fatal(err)
	}
	svc := NewAITaggingService()
	svc.transcript = fakeTemporaryTranscriptProvider{}
	svc.sameSource = fakeSameSourceProvider{}
	svc.SetVisualZoomProvider(&stubVisualZoomProvider{})
	if err := svc.setProcessing(video.ID, strings.Repeat("a", 64)); err != nil {
		t.Fatal(err)
	}
	return svc, video, tags
}

func agentTestFrames(n int) []AITaggingFrame {
	frames := make([]AITaggingFrame, n)
	for i := range frames {
		frames[i] = AITaggingFrame{Index: i + 1, Position: float64(i + 1), DataURL: fmt.Sprintf("data:image/jpeg;base64,AAA%d", i)}
	}
	return frames
}

func checkAgentUploads(t *testing.T, requests []agentWireRequest, frames []AITaggingFrame) {
	t.Helper()
	for _, f := range frames {
		count := 0
		for _, r := range requests {
			count += strings.Count(r.raw, f.DataURL)
		}
		if count != 1 {
			t.Fatalf("frame %d appeared %d times, want exactly once", f.Index, count)
		}
	}
}

const agentZoomArgs = `{"requested_frame_count":2,"target_intervals":[{"start_ms":2000,"end_ms":4000,"reason":"看清细节"}],"reasoning":"桌上有杯子"}`
const agentCoffeeTags = `{"suggestions":[{"label":"咖啡","confidence":"high","reasoning":"杯中有咖啡"}]}`

func TestAgentNativeToolLoop(t *testing.T) {
	for _, inline := range []bool{true, false} {
		t.Run(fmt.Sprintf("inline=%t", inline), func(t *testing.T) {
			svc, video, tags := agentLoopFixture(t)
			var logs bytes.Buffer
			writer := log.Writer()
			log.SetOutput(&logs)
			defer log.SetOutput(writer)

			final := `{"reasoning":"杯中有咖啡"}`
			if inline {
				final = agentCoffeeTags
			}
			frames := agentTestFrames(2)
			// Even an echo in the assistant's reasoning must not put an image back in history.
			zoom := strings.Replace(agentZoomArgs, "桌上有杯子", "桌上有杯子 "+frames[0].DataURL+" "+video.Path+" secret-test-key", 1)
			replies := []any{
				agentCall("zoom", "request_more_frames", zoom),
				agentCall("", "request_transcript", map[string]any{"reasoning": "确认品种"}),
				agentCall("done", "finalize", final),
			}
			if !inline {
				replies = append(replies, agentCoffeeTags)
			}
			c, captured := newAgentRelay(t, replies...)
			initial := AITaggingEvidence{Frames: frames, Path: video.Path, Directory: video.Directory,
				SubtitlePath: video.Directory + "/agent.srt", Warnings: []string{"unavailable " + video.Path + " " + c.config.APIKey}}
			ctx := context.Background()
			ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, initial, strings.Repeat("a", 64), c.config, c)
			if err != nil {
				t.Fatal(err)
			}
			s := c.sessions[video.ID]
			if s == nil || len(ev.Frames) != 4 || len(s.sentFrames) != 4 || s.pendingFrames != nil {
				t.Fatal("expected four sent frames and no remaining frame payload")
			}
			history, _ := json.Marshal(s.history)
			if bytes.Contains(history, []byte("data:image")) || bytes.Contains(history, []byte("image_url")) {
				t.Fatal("history retained image payloads")
			}
			got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
			if err != nil || len(got) != 1 || got[0].MatchedExistingName != "咖啡" {
				t.Fatalf("suggestions = %+v, err = %v", got, err)
			}
			if !s.closed || s.history != nil || s.pendingToolResult != nil || s.sentFrames != nil || s.finalSuggestions != nil {
				t.Fatal("consumed session was not cleared")
			}
			if n, err := svc.persistSuggestions(video, tags, ev, got); err != nil || n != 1 {
				t.Fatalf("persisted %d candidates, err = %v", n, err)
			}
			var steps []models.AITagAgentStep
			if err := database.DB.Order("round").Find(&steps).Error; err != nil {
				t.Fatal(err)
			}
			if len(steps) != 3 || steps[0].ObservationCode != "interval_frames_collected" || steps[0].ActualCount != 2 ||
				steps[1].ObservationCode != "temporary_transcript_collected" || steps[2].FinishReason != "model_finalize" {
				t.Fatalf("audit steps = %+v", steps)
			}
			var candidate models.AITagCandidate
			if err := database.DB.First(&candidate).Error; err != nil {
				t.Fatal(err)
			}
			persisted, _ := json.Marshal([]any{steps, candidate})
			requests := captured()
			requests[0].check(t, true, 2, "system", "user")
			requests[1].check(t, true, 2, "system", "user", "assistant", "tool", "user")
			requests[2].check(t, true, 0, "system", "user", "assistant", "tool", "user", "assistant", "tool")
			if !inline {
				requests[3].check(t, false, 0, "system", "user", "assistant", "tool", "user", "assistant", "tool", "assistant", "tool", "user")
				if requests[3].Messages[8].ToolCallID != "done" {
					t.Fatal("finalize result missing")
				}
			}
			if !strings.Contains(requests[0].raw, "场景: 咖啡") || !strings.Contains(requests[1].raw, "桌上有杯子") ||
				!strings.Contains(requests[1].Messages[3].Content.(string), `"position_ms":3000`) ||
				!strings.Contains(requests[2].Messages[6].Content.(string), "private temporary transcript") {
				t.Fatal("missing policy, visual summary, frame timestamp or transcript observation")
			}
			checkAgentUploads(t, requests[:1], ev.Frames[:2])
			checkAgentUploads(t, requests[1:2], ev.Frames[2:])
			checkAgentUploads(t, requests, ev.Frames)
			for _, secret := range []string{video.Directory, video.Path, c.config.APIKey, "private temporary transcript", "data:image"} {
				if strings.Contains(logs.String(), secret) || bytes.Contains(persisted, []byte(secret)) {
					t.Fatal("sensitive value in logs or persisted audit/candidate")
				}
			}
			for _, r := range requests {
				if strings.Contains(r.raw, video.Directory) || strings.Contains(r.raw, c.config.APIKey) {
					t.Fatal("local path or API key in prompt")
				}
			}
		})
	}
}

func TestAgentUnsentFrameBatches(t *testing.T) {
	for _, tc := range []struct {
		name        string
		n           int
		inline      bool
		imageCounts []int
	}{
		{"inline", 7, true, []int{2, 2, 2, 1}},
		{"harvest", 7, false, []int{2, 0, 2, 2, 1}},
		{"single-final-turn", 4, false, []int{2, 2}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			frames := agentTestFrames(tc.n)
			// A repeated zoom frame with a new index must not send the same JPEG again.
			frames = append(frames, AITaggingFrame{Index: 20, Position: 30, DataURL: frames[1].DataURL})
			initial := `{"suggestions":[{"label":"咖啡","confidence":"medium","evidence_seqs":[1]}]}`
			var replies []any
			if tc.inline {
				replies = append(replies, agentCall("done", "finalize", initial))
			} else {
				replies = append(replies, agentCall("done", "finalize", `{"suggestions":null}`), initial)
			}
			for len(replies) < len(tc.imageCounts) {
				replies = append(replies, `{"suggestions":[{"label":"咖啡","confidence":"high","evidence_seqs":[2]}]}`)
			}
			c, captured := newAgentRelay(t, replies...)
			video := models.Video{ID: 11}
			ev := AITaggingEvidence{Frames: frames}
			tags := []models.Tag{{Name: "咖啡"}}
			s := c.StartTaggingSession(AITaggingSessionStartRequest{Video: video, ExistingTags: tags, Evidence: ev, MaxRounds: 4})
			ctx := context.Background()
			if _, err := s.DecideNextAction(ctx, AITagAgentDecisionRequest{Video: video, Evidence: ev, Round: 1, MaxRounds: 4}); err != nil {
				t.Fatal(err)
			}
			s.RecordToolResult(AITaggingToolResult{Observation: AITagAgentObservation{Tool: "finalize", Status: "not_run"}})
			got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
			if err != nil || len(got) != 1 || got[0].MatchedExistingName != "咖啡" {
				t.Fatalf("suggestions = %+v, err = %v", got, err)
			}
			if tc.n == 7 && (got[0].Confidence != "high" || !slices.Equal(got[0].EvidenceSeqs, []int{1, 2})) {
				t.Fatalf("did not merge representative and unsent frames: %+v", got)
			}
			requests := captured()
			for i, n := range tc.imageCounts {
				if i == 1 && !tc.inline {
					requests[i].check(t, false, n, "system", "user", "assistant", "tool", "user")
				} else {
					requests[i].check(t, i == 0, n, "system", "user")
				}
			}
			checkAgentUploads(t, requests, frames[:tc.n])
			checkAgentUploads(t, requests[:1], []AITaggingFrame{frames[0], frames[tc.n-1]})
		})
	}
}

func TestAgentNativeReuseSwitchesToVision(t *testing.T) {
	svc, video, tags := agentLoopFixture(t)
	textClient, textCalls := newAgentRelay(t, agentCall("zoom", "request_more_frames", agentZoomArgs))
	vision, visionCalls := newAgentRelay(t, agentCall("done", "finalize", `{}`), agentCoffeeTags)
	ctx := context.Background()
	provider := func() (AITaggingAIClient, string) { return vision, "vision" }
	ev, active, err := svc.runAgentEvidenceLoopWithSource(ctx, video, tags,
		AITaggingEvidence{AnalysisReused: true, ContentSummary: "咖啡店场景"}, strings.Repeat("a", 64), "sv",
		textClient.config, textClient, provider)
	if err != nil || active != vision || len(ev.Frames) != 2 || len(textClient.sessions) != 0 {
		t.Fatalf("vision switch: active=%T frames=%d err=%v", active, len(ev.Frames), err)
	}
	vc, _ := provider()
	got, err := vc.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
	if err != nil || len(got) != 1 {
		t.Fatalf("vision suggestions=%v err=%v", got, err)
	}
	text, images := textCalls(), visionCalls()
	text[0].check(t, true, 0, "system", "user")
	if content, ok := text[0].Messages[1].Content.(string); !ok || !strings.Contains(content, "咖啡店场景") {
		t.Fatal("text model needs plain analysis text")
	}
	images[0].check(t, true, 2, "system", "user")
	images[1].check(t, false, 0, "system", "user", "assistant", "tool", "user")
	checkAgentUploads(t, append(text, images...), ev.Frames)
}

func TestAgentRelayFallback(t *testing.T) {
	for _, status := range []int{400, 404, 422, 501, 401, 403} {
		t.Run(fmt.Sprint(status), func(t *testing.T) {
			svc, video, tags := agentLoopFixture(t)
			auth := status == 401 || status == 403
			replies := []any{status}
			if !auth {
				replies = append(replies, `{"action":"request_transcript"}`, `{"action":"finalize"}`, agentCoffeeTags, `{"action":"finalize"}`, agentCoffeeTags)
			}
			c, captured := newAgentRelay(t, replies...)
			ctx := context.Background()
			for i := 0; i < 2; i++ {
				ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{Frames: agentTestFrames(1)}, strings.Repeat("a", 64), c.config, c)
				if auth {
					if err == nil || err.Error() != fmt.Sprintf("AI tagging API returned %d", status) || c.toolsUnsupported.Load() {
						t.Fatalf("authentication error was retried or leaked server content: %v", err)
					}
					break
				}
				if err != nil || !c.toolsUnsupported.Load() {
					t.Fatalf("expected sticky tool fallback, got %v", err)
				}
				got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
				if err != nil || len(got) != 1 {
					t.Fatalf("stateless suggestions=%v err=%v", got, err)
				}
				if i == 0 {
					if err := svc.setProcessing(video.ID, strings.Repeat("a", 64)); err != nil {
						t.Fatal(err)
					}
				}
			}
			for i, r := range captured() {
				r.check(t, i == 0, 1, "system", "user")
				if i == 1 && !strings.Contains(r.raw, "可选动作") {
					t.Fatal("fallback did not use the legacy JSON prompt")
				}
			}
		})
	}
}

func TestAgentFinalToolHistoryFallback(t *testing.T) {
	svc, video, tags := agentLoopFixture(t)
	c, captured := newAgentRelay(t, agentCall("finish", "finalize", `{}`), 422, agentCoffeeTags)
	ctx := context.Background()
	ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{Frames: agentTestFrames(1)}, strings.Repeat("a", 64), c.config, c)
	if err != nil {
		t.Fatal(err)
	}
	got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
	if err != nil || len(got) != 1 || !c.toolsUnsupported.Load() {
		t.Fatalf("stateless fallback got=%v err=%v", got, err)
	}
	reqs := captured()
	reqs[0].check(t, true, 1, "system", "user")
	reqs[1].check(t, false, 0, "system", "user", "assistant", "tool", "user")
	reqs[2].check(t, false, 1, "system", "user")
}

func TestAgentRelayJSONContent(t *testing.T) {
	svc, video, tags := agentLoopFixture(t)
	c, captured := newAgentRelay(t,
		`{"action":"request_more_frames",`+agentZoomArgs[1:],
		`{"action":"find_same_source"}`,
		"\x60\x60\x60json\n"+agentCoffeeTags+"\n\x60\x60\x60")
	ctx := context.Background()
	ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{Frames: agentTestFrames(2)}, strings.Repeat("a", 64), c.config, c)
	if err != nil {
		t.Fatal(err)
	}
	got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
	if err != nil || len(got) != 1 || c.toolsUnsupported.Load() {
		t.Fatalf("JSON relay got=%v err=%v", got, err)
	}
	r := captured()
	r[0].check(t, true, 2, "system", "user")
	r[1].check(t, true, 2, "system", "user", "assistant", "user")
	r[2].check(t, true, 0, "system", "user", "assistant", "user", "assistant", "user")
	if !strings.Contains(r[1].raw, "interval_frames_collected") || !strings.Contains(r[2].raw, "candidate.mp4") {
		t.Fatal("missing user observation for JSON relay")
	}
	checkAgentUploads(t, r, ev.Frames)
}

func TestAgentNativeRejectionsAndBudget(t *testing.T) {
	svc, video, tags := agentLoopFixture(t)
	c, captured := newAgentRelay(t,
		[]map[string]any{agentCall("bad", "request_more_frames", `{"requested_frame_count":"bad"}`), agentCall("ignored", "request_transcript", `{}`)},
		agentCall("over", "request_more_frames", `{"requested_frame_count":9}`),
		agentCall("illegal", "finalize", `{"target_intervals":[{"start_ms":1,"end_ms":3}],"suggestions":[]}`),
		agentCall("late", "find_same_source", `{}`),
		agentCoffeeTags)
	ctx := context.Background()
	ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{Frames: agentTestFrames(1)}, strings.Repeat("a", 64), c.config, c)
	if err != nil || len(ev.Frames) != 1 || ev.SubtitleText != "" || len(ev.AdditionalProperties) != 0 {
		t.Fatalf("unexpected tool execution or error %v", err)
	}
	got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
	if err != nil || len(got) != 1 {
		t.Fatalf("final tags=%v err=%v", got, err)
	}
	var steps []models.AITagAgentStep
	if err := database.DB.Order("round").Find(&steps).Error; err != nil {
		t.Fatal(err)
	}
	if len(steps) != 4 || steps[3].FinishReason != "decision_budget_exhausted" {
		t.Fatalf("steps=%+v", steps)
	}
	r := captured()
	r[0].check(t, true, 1, "system", "user")
	r[1].check(t, true, 0, "system", "user", "assistant", "tool", "tool")
	if r[1].Messages[4].Content != `{"status":"rejected","code":"one_tool_per_round"}` {
		t.Fatal("second tool call must be explicitly rejected")
	}
	for i, code := range []string{"invalid_frame_count", "extra_frame_budget_exceeded", "unexpected_zoom_intervals", "decision_budget_exhausted"} {
		if steps[i].ToolStatus != "rejected" || steps[i].ObservationCode != code || !strings.Contains(r[i+1].raw, code) {
			t.Fatalf("rejection %d missing from audit or next turn: %+v", i, steps[i])
		}
		r[i+1].check(t, i < 3, 0)
	}
	last := r[4].Messages
	if last[len(last)-2].ToolCallID != "late" || last[len(last)-1].Role != "user" {
		t.Fatal("missing budget rejection before final instruction")
	}
	checkAgentUploads(t, r, ev.Frames)
}

func TestAgentSessionInlinePolicy(t *testing.T) {
	for _, tc := range []struct {
		name       string
		language   string
		suggest    bool
		changeTags bool
		wantPolicy string
	}{
		{"equivalent empty array", "en-US", false, false, ""},
		{"language", "ja", false, false, "日本語"},
		{"facets", "", true, false, "subject_traits"},
		{"library", "en", false, true, "咖啡"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			replies := []any{agentCall("finish", "finalize", `{"suggestions":[]}`)}
			if tc.wantPolicy != "" {
				replies = append(replies, agentCoffeeTags)
			}
			c, captured := newAgentRelay(t, replies...)
			c.config.OutputLanguage = "en"
			video := models.Video{ID: 81}
			ev := AITaggingEvidence{Frames: agentTestFrames(1)}
			start := AITaggingSessionStartRequest{Video: video, MaxRounds: 4, Evidence: ev}
			stale := c.StartTaggingSession(start).(*openAITaggingSession)
			s := c.StartTaggingSession(start)
			if !stale.closed {
				t.Fatal("replacement did not close stale session")
			}
			stale.Close()
			if stale.history != nil || c.sessions[video.ID] != s {
				t.Fatal("stale session retained state or removed the replacement")
			}
			ctx := context.Background()
			if _, err := s.DecideNextAction(ctx, AITagAgentDecisionRequest{Video: video, Evidence: ev, Round: 1, MaxRounds: 4}); err != nil {
				t.Fatal(err)
			}
			s.RecordToolResult(AITaggingToolResult{Observation: AITagAgentObservation{Tool: "finalize", Status: "not_run"}})
			req := AITaggingRequest{Video: video, Evidence: ev, OutputLanguage: tc.language}
			req.Evidence.SuggestNewTags = tc.suggest
			if tc.changeTags {
				req.ExistingTags = []models.Tag{{Name: "咖啡"}}
			}
			got, err := c.AnalyzeTags(ctx, req)
			if err != nil || len(got) != len(replies)-1 {
				t.Fatalf("inline result=%v err=%v", got, err)
			}
			r := captured()
			checkAgentUploads(t, r, ev.Frames)
			if tc.wantPolicy != "" {
				r[1].check(t, false, 0, "system", "user", "assistant", "tool", "user")
				if !strings.Contains(r[1].Messages[4].Content.(string), tc.wantPolicy) {
					t.Fatal("final instruction did not refresh the policy")
				}
			}
		})
	}
}

func TestAgentFailedTurnDoesNotCommit(t *testing.T) {
	c, captured := newAgentRelay(t,
		agentCall("first", "request_more_frames", agentZoomArgs),
		"not a decision",
		"not a decision",
		"not a decision",
	)
	video := models.Video{ID: 9}
	ctx := context.Background()
	frames := agentTestFrames(2)
	ev := AITaggingEvidence{Frames: frames[:1]}
	s := c.StartTaggingSession(AITaggingSessionStartRequest{Video: video, Evidence: ev, MaxRounds: 4}).(*openAITaggingSession)
	if _, err := s.DecideNextAction(ctx, AITagAgentDecisionRequest{Video: video, Evidence: ev, Round: 1, MaxRounds: 4}); err != nil {
		t.Fatal(err)
	}
	s.RecordToolResult(AITaggingToolResult{Observation: AITagAgentObservation{Tool: "request_more_frames", Status: "partial"}, NewFrames: frames[1:]})
	ev.Frames = frames
	if _, err := s.DecideNextAction(ctx, AITagAgentDecisionRequest{Video: video, Evidence: ev, Round: 2, MaxRounds: 4}); err == nil {
		t.Fatal("expected a parse failure after retries")
	}
	if len(s.history) != 3 || len(s.sentFrames) != 1 || len(s.pendingFrames) != 1 || s.pendingToolResult == nil {
		t.Fatal("failed turn mutated the committed transcript or discarded the pending result")
	}
	s.Close()
	reqs := captured()
	if strings.Count(reqs[1].raw, frames[0].DataURL) != 0 || strings.Count(reqs[2].raw, frames[0].DataURL) != 0 {
		t.Fatal("retries on round 2 must never re-upload round 1 frames")
	}
}

func TestAgentStatefulRetryAndTemporaryTranscriptVisibility(t *testing.T) {
	t.Run("transient 502 recovers in stateful decision and final analysis", func(t *testing.T) {
		svc, video, tags := agentLoopFixture(t)
		c, captured := newAgentRelay(t,
			agentCall("zoom", "request_more_frames", agentZoomArgs),
			502,
			agentCall("done", "finalize", `{"reasoning":"ok"}`),
			502,
			agentCoffeeTags,
		)
		ctx := context.Background()
		ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{Frames: agentTestFrames(2)}, strings.Repeat("a", 64), c.config, c)
		if err != nil {
			t.Fatal(err)
		}
		got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
		if err != nil || len(got) != 1 || got[0].MatchedExistingName != "咖啡" {
			t.Fatalf("expected retry recovery, got=%+v err=%v", got, err)
		}
		reqs := captured()
		// Initial frames appear only in request 0 (never re-uploaded on retry or final turn).
		checkAgentUploads(t, reqs, ev.Frames[:2])
		// Final turn retry never uploads any image.
		reqs[3].check(t, false, 0, "system", "user", "assistant", "tool", "user", "assistant", "tool", "user")
		reqs[4].check(t, false, 0, "system", "user", "assistant", "tool", "user", "assistant", "tool", "user")
	})

	t.Run("temporary transcript reaches model after fallback and vision switch without DB persistence", func(t *testing.T) {
		svc, video, tags := agentLoopFixture(t)
		c, captured := newAgentRelay(t,
			400,
			`{"action":"request_transcript"}`,
			`{"action":"finalize"}`,
			agentCoffeeTags,
		)
		ctx := context.Background()
		ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{Frames: agentTestFrames(1)}, strings.Repeat("a", 64), c.config, c)
		if err != nil || !ev.SubtitleTemporary {
			t.Fatalf("expected temporary transcript in fallback loop: ev=%+v err=%v", ev, err)
		}
		got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
		if err != nil || len(got) != 1 {
			t.Fatalf("fallback AnalyzeTags failed: got=%+v err=%v", got, err)
		}
		reqs := captured()
		if !strings.Contains(reqs[2].raw, "private temporary transcript") || !strings.Contains(reqs[3].raw, "private temporary transcript") {
			t.Fatal("stateless fallback must send temporary transcript to the model")
		}
		if strings.Contains(ev.SummaryJSON(), "private temporary transcript") {
			t.Fatal("temporary transcript must never persist in SummaryJSON")
		}
	})
}

func TestAgentNativeRejectedFinalizeCannotSupplyTags(t *testing.T) {
	svc, video, tags := agentLoopFixture(t)
	c, captured := newAgentRelay(t,
		agentCall("bad-count", "request_transcript", `{"requested_frame_count":1}`),
		[]map[string]any{
			agentCall("source", "find_same_source", `{}`),
			agentCall("ignored", "request_transcript", `{}`),
		},
		agentCall("repeat", "find_same_source", `{}`),
		agentCall("finish", "finalize", `{"target_intervals":[{"start_ms":1,"end_ms":2}],"suggestions":[]}`),
		agentCoffeeTags)
	ctx := context.Background()
	ev, err := svc.runAgentEvidenceLoop(ctx, video, tags, AITaggingEvidence{}, strings.Repeat("a", 64), c.config, c)
	if err != nil || ev.SubtitleTemporary {
		t.Fatalf("unexpected transcript or loop error %v", err)
	}
	got, err := c.AnalyzeTags(ctx, AITaggingRequest{Video: video, ExistingTags: tags, Evidence: ev})
	if err != nil || len(got) != 1 {
		t.Fatalf("rejected finalize bypassed final analysis: %v %v", got, err)
	}
	r := captured()
	second := r[2].Messages
	if second[len(second)-1].ToolCallID != "ignored" || second[len(second)-1].Content != `{"status":"rejected","code":"one_tool_per_round"}` {
		t.Fatal("only the first tool should run, and the second must receive a rejection")
	}
	for i, code := range []string{"unexpected_frame_count", "same_source_checked", "same_source_already_requested", "unexpected_zoom_intervals"} {
		r[i+1].check(t, i < 3, 0)
		if !strings.Contains(r[i+1].raw, code) {
			t.Fatalf("missing tool result %s", code)
		}
	}
}
