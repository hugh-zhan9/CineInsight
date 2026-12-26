package services

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

type recordingTaggingClient struct {
	config              AITaggingConfig
	decisions           []AITagAgentDecision
	decisionCalls       int
	decisionFrameCounts []int
	analyzeCalls        int
	lastRequest         AITaggingRequest
	suggestions         []AITagSuggestion
	decisionErr         error
	analyzeErr          error
}

func (c *recordingTaggingClient) DecideNextAction(_ context.Context, req AITagAgentDecisionRequest) (AITagAgentDecision, error) {
	idx := c.decisionCalls
	c.decisionCalls++
	c.decisionFrameCounts = append(c.decisionFrameCounts, len(req.Evidence.Frames))
	if c.decisionErr != nil {
		return AITagAgentDecision{}, c.decisionErr
	}
	if idx < len(c.decisions) {
		return c.decisions[idx], nil
	}
	return AITagAgentDecision{Action: models.AITagAgentActionFinalize}, nil
}

func (c *recordingTaggingClient) AnalyzeTags(_ context.Context, req AITaggingRequest) ([]AITagSuggestion, error) {
	c.analyzeCalls++
	c.lastRequest = req
	if c.analyzeErr != nil {
		return nil, c.analyzeErr
	}
	return c.suggestions, nil
}

func (c *recordingTaggingClient) AITaggingUsage() AITaggingUsage {
	return AITaggingUsage{RequestCount: c.decisionCalls + c.analyzeCalls}
}

func createRealTempVideoForTagging(t *testing.T, name string, duration float64) (models.Video, string) {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte("fake video content bytes for stat"), 0600); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	video := models.Video{
		Name:      name,
		Path:      path,
		Directory: dir,
		Duration:  duration,
		Size:      info.Size(),
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	fp, err := mediaProbeStat(video.Path)
	if err != nil {
		t.Fatal(err)
	}
	return video, videoSourceVersion(video.ID, fp.size, fp.modTimeNS)
}

func TestAITaggingPromptNeverLeaksLocalPath(t *testing.T) {
	secretPath := "/Users/alice/PrivateVault/SecretFolder/clip_001.mp4"
	video := models.Video{
		ID:           7,
		Name:         "clip_001.mp4",
		DisplayTitle: "深夜街头记录",
		Path:         secretPath,
		Directory:    "/Users/alice/PrivateVault/SecretFolder",
		Duration:     90,
	}
	client := NewOpenAICompatibleAITaggingClient(AITaggingConfig{
		BaseURL:           "http://127.0.0.1:1234/v1",
		Model:             "text-model",
		SubtitleCharLimit: 1000,
	}).(*OpenAICompatibleAITaggingClient)

	prompt := buildAITaggingPromptText(AITaggingRequest{
		Video:        video,
		ExistingTags: []models.Tag{{Name: "纪录片", Namespace: "题材"}},
		Evidence: AITaggingEvidence{
			Warnings: []string{"stat failed on " + secretPath},
		},
	}, 1000)
	for _, forbidden := range []string{secretPath, "/Users/alice", "PrivateVault", "视频路径："} {
		if strings.Contains(prompt, forbidden) {
			t.Fatalf("buildAITaggingPromptText leaked %q:\n%s", forbidden, prompt)
		}
	}

	decisionBody := client.buildDecisionRequest(AITagAgentDecisionRequest{
		Video: video,
		Round: 1, MaxRounds: 4, RemainingExtraFrames: 10,
	})
	rawDecision, _ := json.Marshal(decisionBody)
	if strings.Contains(string(rawDecision), secretPath) || strings.Contains(string(rawDecision), "/Users/alice") {
		t.Fatalf("buildDecisionRequest leaked path: %s", string(rawDecision))
	}

	sameSourceBody := client.buildSameSourceRequest(AISameSourceComparisonRequest{
		Video:     video,
		Candidate: models.Video{ID: 8, Name: "/Users/bob/other.mp4", Path: "/Users/bob/other.mp4"},
	})
	rawSameSource, _ := json.Marshal(sameSourceBody)
	if strings.Contains(string(rawSameSource), "/Users/alice") || strings.Contains(string(rawSameSource), "/Users/bob") {
		t.Fatalf("buildSameSourceRequest leaked path: %s", string(rawSameSource))
	}
}

func TestAITaggingReuseContentAnalysisZeroFramesAndTextRouting(t *testing.T) {
	setupVideoServiceTestDB(t)
	video, sv := createRealTempVideoForTagging(t, "night_coffee.mp4", 6.0)
	tag := configuredAITag("城市夜景", "#3b82f6")
	tag.Namespace = "场景"
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url": "http://127.0.0.1:9999/v1",
		"ai_tagging_model":    "default-vision-model",
		"ai_text_base_url":    "http://127.0.0.1:8888/v1",
		"ai_text_model":       "dedicated-text-model",
	}).Error; err != nil {
		t.Fatal(err)
	}
	row := seedPersistedAnalysisRow(t, video, sv, strings.Repeat("b", 64), 6000)
	reader := &stubContentAnalysisReader{view: makeSampleAnalysisView(row, 6000, AnalysisFreshnessFresh)}

	var createdConfigs []AITaggingConfig
	var createdClients []*recordingTaggingClient
	svc := NewAITaggingService()
	svc.SetContentAnalysisReader(reader)
	svc.SetCapabilityRouter(NewTextAIService())
	svc.clientFactory = func(cfg AITaggingConfig) AITaggingAIClient {
		createdConfigs = append(createdConfigs, cfg)
		c := &recordingTaggingClient{
			config: cfg,
			suggestions: []AITagSuggestion{
				{Label: "城市夜景", MatchedExistingName: "城市夜景", Confidence: "high", EvidenceSeqs: []int{1, 3}, Reasoning: "时间线包含航拍夜景"},
			},
		}
		createdClients = append(createdClients, c)
		return c
	}

	if err := svc.ProcessVideo(context.Background(), video.ID); err != nil {
		t.Fatalf("ProcessVideo reuse failed: %v", err)
	}
	if len(createdConfigs) != 1 || createdConfigs[0].Model != "dedicated-text-model" {
		t.Fatalf("reuse mode without zoom frames must route to AICapabilityText, got configs=%+v", createdConfigs)
	}
	if len(createdClients[0].lastRequest.Evidence.Frames) != 0 || !createdClients[0].lastRequest.Evidence.AnalysisReused {
		t.Fatalf("reuse mode must send 0 initial frames and set AnalysisReused=true, got %+v", createdClients[0].lastRequest.Evidence)
	}

	// Verify AITaggingRun attribution + review item fields + sanitized SourceSummary.
	var run models.AITaggingRun
	if err := database.DB.First(&run).Error; err != nil {
		t.Fatal(err)
	}
	if run.ModelIdentifier != "dedicated-text-model" || run.PromptSchemaVersion != aiTaggingPromptSchemaVersionReuse {
		t.Fatalf("unexpected run attribution: %+v", run)
	}
	page, err := svc.ListCandidatePage(video.ID, "", models.AITagCandidateStatusPending, 0, 20)
	if err != nil || len(page.Items) != 1 {
		t.Fatalf("unexpected candidate page: %+v err=%v", page, err)
	}
	item := page.Items[0]
	if !item.AnalysisReused || item.CandidateKind != models.AITagCandidateKindExisting || item.SuggestedNamespace != "场景" {
		t.Fatalf("unexpected review item: %+v", item)
	}
	if len(item.EvidenceTimestampsMS) != 2 || item.EvidenceTimestampsMS[0] != 1000 || item.EvidenceTimestampsMS[1] != 5000 {
		t.Fatalf("evidence_seqs were not mapped to RepresentativeMS [1000, 5000]: %+v", item.EvidenceTimestampsMS)
	}
	if strings.Contains(item.SourceSummary, video.Path) || strings.Contains(item.SourceSummary, video.Directory) {
		t.Fatalf("SourceSummary leaked local path: %s", item.SourceSummary)
	}
}

func TestAITaggingAgentTargetedZoomIntervalsAndVisionSwitch(t *testing.T) {
	setupVideoServiceTestDB(t)
	video, sv := createRealTempVideoForTagging(t, "zoom_target.mp4", 6.0)
	tag := configuredAITag("手冲咖啡", "#10b981")
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url": "http://127.0.0.1:9999/v1",
		"ai_tagging_model":    "default-model",
		"ai_text_base_url":    "http://127.0.0.1:8888/v1",
		"ai_text_model":       "text-route-model",
		"ai_vision_base_url":  "http://127.0.0.1:7777/v1",
		"ai_vision_model":     "vision-route-model",
	}).Error; err != nil {
		t.Fatal(err)
	}
	row := seedPersistedAnalysisRow(t, video, sv, strings.Repeat("c", 64), 6000)
	reader := &stubContentAnalysisReader{view: makeSampleAnalysisView(row, 6000, AnalysisFreshnessFresh)}
	zoom := &stubVisualZoomProvider{
		status: &VisionRouteStatus{Available: true, Provider: "http://127.0.0.1:7777", Model: "vision-route-model", Revision: "rev"},
	}

	var usedModels []string
	var clients []*recordingTaggingClient
	svc := NewAITaggingService()
	svc.SetContentAnalysisReader(reader)
	svc.SetVisualZoomProvider(zoom)
	svc.SetCapabilityRouter(NewTextAIService())
	svc.clientFactory = func(cfg AITaggingConfig) AITaggingAIClient {
		usedModels = append(usedModels, cfg.Model)
		c := &recordingTaggingClient{
			config: cfg,
			suggestions: []AITagSuggestion{
				{Label: "手冲咖啡", MatchedExistingName: "手冲咖啡", Confidence: "high", EvidenceSeqs: []int{2}},
			},
		}
		if cfg.Model == "text-route-model" {
			c.decisions = []AITagAgentDecision{
				// Round 1: illegal target_intervals on finalize -> rejected with unexpected_zoom_intervals.
				{Action: models.AITagAgentActionFinalize, TargetIntervals: []AITagZoomInterval{{StartMS: 1000, EndMS: 2000, Reason: "secret reason"}}},
				// Round 2: out-of-range interval -> rejected with invalid_zoom_interval.
				{Action: models.AITagAgentActionMoreFrames, RequestedFrameCount: 2, TargetIntervals: []AITagZoomInterval{{StartMS: 2000, EndMS: 99999}}},
				// Round 3: valid targeted zoom interval -> extracts 2 zoom frames and upgrades client immediately.
				{Action: models.AITagAgentActionMoreFrames, RequestedFrameCount: 2, TargetIntervals: []AITagZoomInterval{{StartMS: 2000, EndMS: 4000, Reason: "看清手冲壶"}}},
			}
		} else {
			// Round 4 runs on the upgraded Vision client with the 2 extracted zoom frames.
			c.decisions = []AITagAgentDecision{
				{Action: models.AITagAgentActionFinalize},
			}
		}
		clients = append(clients, c)
		return c
	}

	if err := svc.ProcessVideo(context.Background(), video.ID); err != nil {
		t.Fatalf("ProcessVideo with targeted zoom failed: %v", err)
	}
	if len(usedModels) != 2 || usedModels[0] != "text-route-model" || usedModels[1] != "vision-route-model" {
		t.Fatalf("expected routing Text -> Vision after Zoom-in, got %v", usedModels)
	}
	for i, n := range clients[0].decisionFrameCounts {
		if n != 0 {
			t.Fatalf("text-route-model decision #%d must never receive image frames, got %d", i+1, n)
		}
	}
	if len(clients[1].decisionFrameCounts) != 1 || clients[1].decisionFrameCounts[0] != 2 {
		t.Fatalf("post-zoom decision should run on vision-route-model with 2 frames, got %v", clients[1].decisionFrameCounts)
	}
	if zoom.extractCalls != 1 || len(zoom.lastExtractReq.Intervals) != 1 || zoom.lastExtractReq.MaxFrames != 2 {
		t.Fatalf("unexpected zoom extraction call: calls=%d req=%+v", zoom.extractCalls, zoom.lastExtractReq)
	}
	for _, buf := range zoom.returnedBuffers {
		if !bytes.Equal(buf, make([]byte, len(buf))) {
			t.Fatalf("ZoomFrame JPEG buffer was not zeroed in AITagging")
		}
	}
	if len(clients[1].lastRequest.Evidence.Frames) != 2 {
		t.Fatalf("vision AnalyzeTags did not receive extracted zoom frames: %d", len(clients[1].lastRequest.Evidence.Frames))
	}

	var steps []models.AITagAgentStep
	if err := database.DB.Order("round ASC").Find(&steps).Error; err != nil {
		t.Fatal(err)
	}
	if len(steps) != 4 || steps[0].ObservationCode != "unexpected_zoom_intervals" || steps[1].ObservationCode != "invalid_zoom_interval" || steps[2].ObservationCode != "interval_frames_collected" {
		t.Fatalf("unexpected agent steps: %+v", steps)
	}
	var run models.AITaggingRun
	if err := database.DB.First(&run).Error; err != nil {
		t.Fatal(err)
	}
	if run.ModelIdentifier != "vision-route-model" || run.RequestCount != 5 {
		t.Fatalf("run attribution should reflect final vision model and summed requests (4 decisions + 1 analyze), got %+v", run)
	}
}

func TestAITaggingStructuredFacetsGovernanceApproveAndRefusalMemory(t *testing.T) {
	setupVideoServiceTestDB(t)
	video1, sv1 := createRealTempVideoForTagging(t, "vlog_1.mp4", 6.0)
	video2, sv2 := createRealTempVideoForTagging(t, "vlog_2.mp4", 6.0)
	row1 := seedPersistedAnalysisRow(t, video1, sv1, strings.Repeat("1", 64), 6000)
	row2 := seedPersistedAnalysisRow(t, video2, sv2, strings.Repeat("2", 64), 6000)

	// Start with EMPTY tag library + AITaggingSuggestNewTags=true -> allowed to produce structured_facet candidates.
	client := &fakeAITaggingClient{
		suggestions: []AITagSuggestion{
			{Label: "旅行Vlog", Confidence: "high", MatchType: "structured_facet", FacetKey: "genre", EvidenceSeqs: []int{1, 2}, Reasoning: "城市探店风格"},
			{Label: "治愈松弛", Confidence: "medium", MatchType: "structured_facet", FacetKey: "mood", EvidenceSeqs: []int{3}, Reasoning: "日出慢节奏"},
			{Label: "张三", Confidence: "high", MatchType: "structured_facet", FacetKey: "person", Reasoning: "非法 facet 应被拦截"},
			{Label: ShortVideoTagName, Confidence: "high", MatchType: "structured_facet", FacetKey: "visual_style", Reasoning: "系统标签名应被拦截"},
			{Label: "非法/斜杠", Confidence: "high", MatchType: "structured_facet", FacetKey: "setting", Reasoning: "斜杠应被拦截"},
		},
	}
	svc := newTestAITaggingService(client, fakeAITaggingConfigProvider{config: AITaggingConfig{
		BaseURL: "http://127.0.0.1:9999/v1", Model: "text-v1", ImagesPerRequest: 10, SubtitleCharLimit: 1000, SuggestNewTags: true,
	}})
	svc.SetContentAnalysisReader(&stubContentAnalysisReader{view: makeSampleAnalysisView(row1, 6000, AnalysisFreshnessFresh)})

	if err := svc.ProcessVideo(context.Background(), video1.ID); err != nil {
		t.Fatalf("ProcessVideo video1 failed: %v", err)
	}
	// Run video2 too with the same suggestion so video2 gets a sibling pending structured_facet candidate.
	svc.SetContentAnalysisReader(&stubContentAnalysisReader{view: makeSampleAnalysisView(row2, 6000, AnalysisFreshnessFresh)})
	if err := svc.ProcessVideo(context.Background(), video2.ID); err != nil {
		t.Fatalf("ProcessVideo video2 failed: %v", err)
	}

	// No official tags or video_tags created before approval.
	if got := countRows(t, "tags"); got != 0 {
		t.Fatalf("tags must remain 0 before approval, got %d", got)
	}
	if got := countRows(t, "video_tags"); got != 0 {
		t.Fatalf("video_tags must remain 0 before approval, got %d", got)
	}

	page1, err := svc.ListCandidatePage(video1.ID, "", models.AITagCandidateStatusPending, 0, 20)
	if err != nil || len(page1.Items) != 2 {
		t.Fatalf("expected exactly 2 valid structured_facet candidates for video1 (illegal ones dropped), got %+v err=%v", page1, err)
	}

	var vlogCand, moodCand AITaggingReviewItem
	for _, it := range page1.Items {
		if it.SuggestedName == "旅行Vlog" {
			vlogCand = it
		}
		if it.SuggestedName == "治愈松弛" {
			moodCand = it
		}
	}
	if vlogCand.ID == 0 || vlogCand.CandidateKind != models.AITagCandidateKindStructuredFacet || vlogCand.SuggestedNamespace != "题材" || vlogCand.MatchedTagID != nil {
		t.Fatalf("unexpected vlog candidate: %+v", vlogCand)
	}

	// Hard-ban "人物" and "自动" namespaces during promotion.
	if _, err := svc.ApproveStructuredFacetCandidate(context.Background(), ApproveStructuredFacetRequest{
		CandidateID:       vlogCand.ID,
		OverrideNamespace: personTagNamespace,
	}); !errors.Is(err, ErrStructuredFacetNamespaceInvalid) {
		t.Fatalf("expected ErrStructuredFacetNamespaceInvalid for 人物, got %v", err)
	}
	if _, err := svc.ApproveStructuredFacetCandidate(context.Background(), ApproveStructuredFacetRequest{
		CandidateID:       vlogCand.ID,
		OverrideNamespace: automaticTagNamespace,
	}); !errors.Is(err, ErrStructuredFacetNamespaceInvalid) {
		t.Fatalf("expected ErrStructuredFacetNamespaceInvalid for 自动, got %v", err)
	}

	// Promote vlogCand on video1 -> creates official tag in "题材", links video1, AND auto-binds video2's sibling candidate!
	approved, err := svc.ApproveStructuredFacetCandidate(context.Background(), ApproveStructuredFacetRequest{
		CandidateID: vlogCand.ID,
	})
	if err != nil {
		t.Fatalf("ApproveStructuredFacetCandidate failed: %v", err)
	}
	if approved.Status != models.AITagCandidateStatusApproved || approved.MatchedTagID == nil || approved.MatchedTag == nil || approved.MatchedTag.Namespace != "题材" {
		t.Fatalf("unexpected approved item: %+v", approved)
	}
	if got := countRows(t, "video_tags"); got != 1 {
		t.Fatalf("expected 1 video_tag after promotion, got %d", got)
	}

	// Check video2's sibling pending candidates:
	// 1. "旅行Vlog" was auto-bound to the new tag ID!
	// 2. "治愈松弛" (unmatched structured_facet) was NOT wiped by resetAITaggingAfterLibraryChange (Trap #1)!
	page2, err := svc.ListCandidatePage(video2.ID, "", models.AITagCandidateStatusPending, 0, 20)
	if err != nil || len(page2.Items) != 2 {
		t.Fatalf("video2 pending candidates must stay intact (1 auto-bound + 1 unmatched), got %+v err=%v", page2, err)
	}
	var v2Vlog, v2Mood AITaggingReviewItem
	for _, it := range page2.Items {
		if it.SuggestedName == "旅行Vlog" {
			v2Vlog = it
		}
		if it.SuggestedName == "治愈松弛" {
			v2Mood = it
		}
	}
	if v2Vlog.MatchedTagID == nil || *v2Vlog.MatchedTagID != *approved.MatchedTagID {
		t.Fatalf("video2 sibling 旅行Vlog should be auto-bound to new tag %d, got %+v", *approved.MatchedTagID, v2Vlog)
	}
	if v2Mood.MatchedTagID != nil || v2Mood.Status != models.AITagCandidateStatusPending {
		t.Fatalf("video2 unrelated structured_facet 治愈松弛 must remain pending & unmatched, got %+v", v2Mood)
	}

	// Reject moodCand on video1 -> open-suggestion refusal memory must prevent it from reappearing on retry.
	if err := svc.RejectCandidate(moodCand.ID); err != nil {
		t.Fatalf("RejectCandidate failed: %v", err)
	}
	recreated, err := svc.persistSuggestions(video1, nil, AITaggingEvidence{SuggestNewTags: true}, []AITagSuggestion{
		{Label: "治愈松弛", Confidence: "high", FacetKey: "mood", Reasoning: "再次尝试建议已拒绝项"},
	})
	if err != nil || recreated != 0 {
		t.Fatalf("rejected open suggestion must not be re-created, created=%d err=%v", recreated, err)
	}
}

func TestAITaggingFourCodebaseTrapRegressions(t *testing.T) {
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "traps.mp4", Path: "/tmp/traps.mp4", Duration: 120}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	existingTag := configuredAITag("纪录片", "#3b82f6")
	existingTag.Namespace = "题材"
	if err := database.DB.Create(&existingTag).Error; err != nil {
		t.Fatal(err)
	}

	// Seed candidates covering all 4 traps:
	// 1. Legacy existing_tag row (empty candidate_kind)
	legacyCand := models.AITagCandidate{
		VideoID: video.ID, SuggestedName: existingTag.Name, NormalizedName: normalizeAITagName(existingTag.Name),
		MatchedTagID: &existingTag.ID, CandidateKind: "", Confidence: models.AITagConfidenceHigh,
		Status: models.AITagCandidateStatusPending, Reasoning: "旧行兼容",
	}
	// 2. Pending unmatched structured_facet ("赛博夜景" -> will be auto-bound when TagService creates "赛博夜景")
	autoBindCand := models.AITagCandidate{
		VideoID: video.ID, SuggestedName: "赛博夜景", NormalizedName: normalizeAITagName("赛博夜景"),
		MatchedTagID: nil, CandidateKind: models.AITagCandidateKindStructuredFacet, SuggestedNamespace: "场景",
		Confidence: models.AITagConfidenceHigh, Status: models.AITagCandidateStatusPending, Reasoning: "霓虹雨夜",
	}
	// 3. Pending unmatched structured_facet ("悬疑紧张" -> must survive TagService.CreateTag reset!)
	surviveCand := models.AITagCandidate{
		VideoID: video.ID, SuggestedName: "悬疑紧张", NormalizedName: normalizeAITagName("悬疑紧张"),
		MatchedTagID: nil, CandidateKind: models.AITagCandidateKindStructuredFacet, SuggestedNamespace: "氛围",
		Confidence: models.AITagConfidenceHigh, Status: models.AITagCandidateStatusPending, Reasoning: "紧张配乐",
	}
	// 4. Rejected unmatched structured_facet (NULL matched_tag_id -> tests Trap #2 AIQualityService scan!)
	rejectedAt := time.Now()
	rejectedOpenCand := models.AITagCandidate{
		VideoID: video.ID, SuggestedName: "不要这个新标签", NormalizedName: normalizeAITagName("不要这个新标签"),
		MatchedTagID: nil, CandidateKind: models.AITagCandidateKindStructuredFacet, SuggestedNamespace: "画质特征",
		Confidence: models.AITagConfidenceMedium, Status: models.AITagCandidateStatusRejected, RejectedAt: &rejectedAt,
	}
	// 5. Superseded unmatched structured_facet (tests Trap #4 supersededCandidateReason!)
	supersededOpenCand := models.AITagCandidate{
		VideoID: video.ID, SuggestedName: "旧轮次新标签", NormalizedName: normalizeAITagName("旧轮次新标签"),
		MatchedTagID: nil, CandidateKind: models.AITagCandidateKindStructuredFacet, SuggestedNamespace: "内容看点",
		Confidence: models.AITagConfidenceHigh, Status: models.AITagCandidateStatusSuperseded,
	}
	for _, c := range []*models.AITagCandidate{&legacyCand, &autoBindCand, &surviveCand, &rejectedOpenCand, &supersededOpenCand} {
		if err := database.DB.Create(c).Error; err != nil {
			t.Fatal(err)
		}
	}

	// Trap #1: TagService.CreateTagWithCategory("赛博夜景", ..., "场景") must:
	// - auto-bind autoBindCand to the new tag ID
	// - NOT supersede surviveCand!
	tagSvc := &TagService{}
	createdTag, err := tagSvc.CreateTagWithCategory("赛博夜景", "", "场景")
	if err != nil {
		t.Fatalf("CreateTagWithCategory failed: %v", err)
	}
	var reloadedAutoBind, reloadedSurvive models.AITagCandidate
	if err := database.DB.First(&reloadedAutoBind, autoBindCand.ID).Error; err != nil {
		t.Fatal(err)
	}
	if reloadedAutoBind.Status != models.AITagCandidateStatusPending || reloadedAutoBind.MatchedTagID == nil || *reloadedAutoBind.MatchedTagID != createdTag.ID {
		t.Fatalf("Trap #1 failed: expected auto-bind to tag %d, got %+v", createdTag.ID, reloadedAutoBind)
	}
	if err := database.DB.First(&reloadedSurvive, surviveCand.ID).Error; err != nil {
		t.Fatal(err)
	}
	if reloadedSurvive.Status != models.AITagCandidateStatusPending || reloadedSurvive.MatchedTagID != nil {
		t.Fatalf("Trap #1 failed: unrelated pending structured_facet was wrongly superseded: %+v", reloadedSurvive)
	}

	// Trap #2: AIQualityService.Report must cleanly scan NULL matched_tag_id via COALESCE(..., 0).
	qualitySvc := NewAIQualityService()
	report, err := qualitySvc.Report(AIQualityFilter{Window: AIQualityWindowAll})
	if err != nil {
		t.Fatalf("Trap #2 failed: AIQualityService.Report errored on NULL matched_tag_id: %v", err)
	}
	if report.TagSummary.Rejected != 1 {
		t.Fatalf("Trap #2 failed: expected 1 rejected tag sample, got %+v", report.TagSummary)
	}

	// Trap #3: ReviewSearchRequest filters by CandidateKind & SuggestedNamespace + keyword match on suggested_namespace,
	// AND ReviewApprovalWorkflow.Preview excludes unmatched structured_facet while respecting updated videoReviewRevision.
	aiSvc := NewAITaggingService()
	ctx := context.Background()
	onlyExisting, err := aiSvc.SearchCandidatePage(ctx, ReviewSearchRequest{CandidateKind: models.AITagCandidateKindExisting})
	if err != nil || len(onlyExisting.Items) != 1 || onlyExisting.Items[0].ID != legacyCand.ID {
		t.Fatalf("Trap #3 failed: existing_tag filter should match legacy empty candidate_kind row, got %+v err=%v", onlyExisting, err)
	}
	onlyStructured, err := aiSvc.SearchCandidatePage(ctx, ReviewSearchRequest{CandidateKind: models.AITagCandidateKindStructuredFacet, SuggestedNamespace: "氛围"})
	if err != nil || len(onlyStructured.Items) != 1 || onlyStructured.Items[0].ID != surviveCand.ID {
		t.Fatalf("Trap #3 failed: structured_facet + namespace filter mismatch: %+v err=%v", onlyStructured, err)
	}
	nsKeyword, err := aiSvc.SearchCandidatePage(ctx, ReviewSearchRequest{Keyword: "氛围"})
	if err != nil || len(nsKeyword.Items) != 1 || nsKeyword.Items[0].ID != surviveCand.ID {
		t.Fatalf("Trap #3 failed: keyword search did not match suggested_namespace: %+v err=%v", nsKeyword, err)
	}

	preview, err := aiSvc.ReviewApproval().Preview(ctx, ReviewApprovalRequest{
		Scope:  "filtered",
		Filter: ReviewSearchRequest{Status: models.AITagCandidateStatusPending},
	})
	if err != nil {
		t.Fatalf("Trap #3 ReviewApproval.Preview failed: %v", err)
	}
	// Matched = 3 pending rows (legacyCand, autoBindCand[now bound!], surviveCand[unmatched]),
	// LinkCount = 2 (legacyCand + autoBindCand; surviveCand with MatchedTagID==nil must be excluded from batch approval!).
	if preview.Matched != 3 || preview.LinkCount != 2 {
		t.Fatalf("Trap #3 failed: expected Matched=3, LinkCount=2 (excluding unmatched structured_facet), got %+v", preview)
	}
	// Changing SuggestedNamespace must change videoReviewRevision.
	revBefore := videoReviewRevision(reloadedSurvive)
	reloadedSurvive.SuggestedNamespace = "题材"
	if videoReviewRevision(reloadedSurvive) == revBefore {
		t.Fatalf("Trap #3 failed: videoReviewRevision did not include SuggestedNamespace")
	}

	// Trap #4: supersededCandidateReason must report reanalysis (not tag deleted) for superseded unmatched structured_facet.
	if reason := aiSvc.supersededCandidateReason(supersededOpenCand.ID); reason != aiTagSupersededByReanalysis {
		t.Fatalf("Trap #4 failed: got %q, want %q", reason, aiTagSupersededByReanalysis)
	}

	// Unclassified namespace filter ("未分类") must match candidates whose effective namespace is empty.
	unclassifiedTag := configuredAITag("无分类标签", "#6366f1")
	unclassifiedTag.Namespace = ""
	if err := database.DB.Create(&unclassifiedTag).Error; err != nil {
		t.Fatal(err)
	}
	unclassifiedCand := models.AITagCandidate{
		VideoID: video.ID, SuggestedName: unclassifiedTag.Name, NormalizedName: normalizeAITagName(unclassifiedTag.Name),
		MatchedTagID: &unclassifiedTag.ID, CandidateKind: models.AITagCandidateKindExisting, SuggestedNamespace: "",
		Confidence: models.AITagConfidenceHigh, Status: models.AITagCandidateStatusPending, Reasoning: "无分类测试",
	}
	if err := database.DB.Create(&unclassifiedCand).Error; err != nil {
		t.Fatal(err)
	}
	onlyUnclassified, err := aiSvc.SearchCandidatePage(ctx, ReviewSearchRequest{SuggestedNamespace: reviewUnclassifiedNamespace})
	if err != nil || len(onlyUnclassified.Items) != 1 || onlyUnclassified.Items[0].ID != unclassifiedCand.ID {
		t.Fatalf("unclassified namespace filter mismatch: got %+v err=%v", onlyUnclassified, err)
	}
}
