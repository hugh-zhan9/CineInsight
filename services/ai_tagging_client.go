package services

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"
	"video-master/models"
)

type AITaggingAIClient interface {
	AnalyzeTags(ctx context.Context, req AITaggingRequest) ([]AITagSuggestion, error)
}

type AITaggingDecisionClient interface {
	DecideNextAction(ctx context.Context, req AITagAgentDecisionRequest) (AITagAgentDecision, error)
}

type AITaggingSameSourceClient interface {
	CompareSameSource(ctx context.Context, req AISameSourceComparisonRequest) (AISameSourceComparison, error)
}

type OpenAICompatibleAITaggingClient struct {
	config         AITaggingConfig
	client         *http.Client
	retryBaseDelay time.Duration
	requestCount   atomic.Int64
}

type AITaggingUsage struct {
	RequestCount int
}

type AITaggingUsageReporter interface {
	AITaggingUsage() AITaggingUsage
}

func (c *OpenAICompatibleAITaggingClient) AITaggingUsage() AITaggingUsage {
	return AITaggingUsage{RequestCount: int(c.requestCount.Load())}
}

const (
	aiTaggingRequestTimeout = 5 * time.Minute
	aiTaggingMaxAttempts    = 3
	aiTaggingRetryBaseDelay = 1500 * time.Millisecond
)

type aiTaggingHTTPStatusError struct {
	StatusCode int
}

func (e *aiTaggingHTTPStatusError) Error() string {
	return fmt.Sprintf("AI tagging API returned %d", e.StatusCode)
}

func isRetryableAITaggingError(ctx context.Context, err error) bool {
	if err == nil || ctx.Err() != nil || errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		return false
	}
	var statusErr *aiTaggingHTTPStatusError
	if errors.As(err, &statusErr) {
		return statusErr.StatusCode == http.StatusTooManyRequests ||
			statusErr.StatusCode == http.StatusRequestTimeout ||
			statusErr.StatusCode >= http.StatusInternalServerError
	}
	return true
}

func NewOpenAICompatibleAITaggingClient(config AITaggingConfig) AITaggingAIClient {
	return &OpenAICompatibleAITaggingClient{
		config:         config,
		client:         &http.Client{Timeout: aiTaggingRequestTimeout},
		retryBaseDelay: aiTaggingRetryBaseDelay,
	}
}

func (c *OpenAICompatibleAITaggingClient) waitBeforeRetry(ctx context.Context, attempt int) error {
	if c.retryBaseDelay <= 0 {
		return ctx.Err()
	}
	delay := c.retryBaseDelay * time.Duration(attempt)
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}

func (c *OpenAICompatibleAITaggingClient) AnalyzeTags(ctx context.Context, req AITaggingRequest) ([]AITagSuggestion, error) {
	batches := splitAITaggingFrames(req.Evidence.Frames, c.config.ImagesPerRequest)
	merged := make([]AITagSuggestion, 0)
	positionsByKey := make(map[string]int)
	matcher := newAITagMatcher(req.ExistingTags)
	for i, frames := range batches {
		batchReq := req
		batchReq.Evidence.Frames = frames
		batchReq.BatchIndex = i + 1
		batchReq.BatchCount = len(batches)
		batchReq.TotalFrames = len(req.Evidence.Frames)
		suggestions, err := c.analyzeBatch(ctx, batchReq)
		if err != nil {
			return nil, fmt.Errorf("AI tagging batch %d/%d: %w", i+1, len(batches), err)
		}
		merged = mergeAITagSuggestions(merged, positionsByKey, suggestions, matcher)
	}
	return merged, nil
}

func (c *OpenAICompatibleAITaggingClient) analyzeBatch(ctx context.Context, req AITaggingRequest) ([]AITagSuggestion, error) {
	body := c.buildRequest(req)
	var lastErr error
	for attempt := 1; attempt <= aiTaggingMaxAttempts; attempt++ {
		content, err := c.doChatCompletion(ctx, req.Video.ID, "tag_analysis", body)
		if err == nil {
			var suggestions []AITagSuggestion
			suggestions, err = parseAITagSuggestions(content)
			if err == nil {
				log.Printf("[AITagging] parsed suggestions video_id=%d count=%d", req.Video.ID, len(suggestions))
				return suggestions, nil
			}
			log.Printf("[AITagging] response content parse failed video_id=%d operation=tag_analysis attempt=%d/%d err=%v", req.Video.ID, attempt, aiTaggingMaxAttempts, err)
		}
		lastErr = err
		if attempt == aiTaggingMaxAttempts || !isRetryableAITaggingError(ctx, err) {
			return nil, lastErr
		}
		log.Printf("[AITagging] retrying tag_analysis batch %d/%d (attempt %d/%d) video_id=%d err=%v",
			req.BatchIndex, req.BatchCount, attempt+1, aiTaggingMaxAttempts, req.Video.ID, err)
		if waitErr := c.waitBeforeRetry(ctx, attempt); waitErr != nil {
			return nil, waitErr
		}
	}
	return nil, lastErr
}

func (c *OpenAICompatibleAITaggingClient) DecideNextAction(ctx context.Context, req AITagAgentDecisionRequest) (AITagAgentDecision, error) {
	body := c.buildDecisionRequest(req)
	var lastErr error
	for attempt := 1; attempt <= aiTaggingMaxAttempts; attempt++ {
		content, err := c.doChatCompletion(ctx, req.Video.ID, "agent_decision", body)
		if err == nil {
			var decision AITagAgentDecision
			decision, err = parseAITagAgentDecision(content)
			if err == nil {
				return decision, nil
			}
		}
		lastErr = err
		if attempt == aiTaggingMaxAttempts || !isRetryableAITaggingError(ctx, err) {
			return AITagAgentDecision{}, lastErr
		}
		log.Printf("[AITagging] retrying agent_decision (attempt %d/%d) video_id=%d err=%v",
			attempt+1, aiTaggingMaxAttempts, req.Video.ID, err)
		if waitErr := c.waitBeforeRetry(ctx, attempt); waitErr != nil {
			return AITagAgentDecision{}, waitErr
		}
	}
	return AITagAgentDecision{}, lastErr
}

func (c *OpenAICompatibleAITaggingClient) CompareSameSource(ctx context.Context, req AISameSourceComparisonRequest) (AISameSourceComparison, error) {
	body := c.buildSameSourceRequest(req)
	var lastErr error
	for attempt := 1; attempt <= aiTaggingMaxAttempts; attempt++ {
		content, err := c.doChatCompletion(ctx, req.Video.ID, "same_source_compare", body)
		if err == nil {
			content = normalizeAITaggingJSONContent(content)
			var comparison AISameSourceComparison
			if unmarshalErr := json.Unmarshal([]byte(content), &comparison); unmarshalErr != nil {
				err = fmt.Errorf("parse same-source comparison: %w", unmarshalErr)
			} else {
				comparison.Confidence = normalizeAIConfidence(comparison.Confidence)
				if comparison.Confidence == "" {
					comparison.Confidence = models.AITagConfidenceLow
				}
				comparison.Reasoning = strings.TrimSpace(comparison.Reasoning)
				return comparison, nil
			}
		}
		lastErr = err
		if attempt == aiTaggingMaxAttempts || !isRetryableAITaggingError(ctx, err) {
			return AISameSourceComparison{}, lastErr
		}
		log.Printf("[AITagging] retrying same_source_compare (attempt %d/%d) video_id=%d err=%v",
			attempt+1, aiTaggingMaxAttempts, req.Video.ID, err)
		if waitErr := c.waitBeforeRetry(ctx, attempt); waitErr != nil {
			return AISameSourceComparison{}, waitErr
		}
	}
	return AISameSourceComparison{}, lastErr
}

func (c *OpenAICompatibleAITaggingClient) doChatCompletion(ctx context.Context, videoID uint, operation string, body map[string]interface{}) (string, error) {
	payload, err := json.Marshal(body)
	if err != nil {
		return "", err
	}
	log.Printf("[AITagging] request video_id=%d operation=%s model=%q payload_bytes=%d",
		videoID, operation, c.config.Model, len(payload))
	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, openAIChatCompletionsURL(c.config.BaseURL), bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	httpReq.Header.Set("Content-Type", "application/json")
	if strings.TrimSpace(c.config.APIKey) != "" {
		httpReq.Header.Set("Authorization", "Bearer "+c.config.APIKey)
	}
	c.requestCount.Add(1)
	resp, err := c.client.Do(httpReq)
	if err != nil {
		log.Printf("[AITagging] request failed video_id=%d operation=%s", videoID, operation)
		return "", err
	}
	defer resp.Body.Close()
	respBody, readErr := io.ReadAll(resp.Body)
	if readErr != nil {
		return "", readErr
	}
	var content, finishReason string
	defer func() {
		log.Printf("[AITagging] response video_id=%d operation=%s status=%d bytes=%d finish_reason=%q", videoID, operation, resp.StatusCode, len(respBody), finishReason)
	}()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", &aiTaggingHTTPStatusError{StatusCode: resp.StatusCode}
	}
	var parsed struct {
		Choices []struct {
			FinishReason string `json:"finish_reason"`
			Message      struct {
				Content string `json:"content"`
			} `json:"message"`
		} `json:"choices"`
	}
	if err := json.Unmarshal(respBody, &parsed); err != nil {
		return "", fmt.Errorf("parse AI tagging API response: %w", err)
	}
	if len(parsed.Choices) > 0 {
		content = parsed.Choices[0].Message.Content
		finishReason = parsed.Choices[0].FinishReason
	}
	if strings.TrimSpace(content) == "" {
		if finishReason != "" {
			return "", fmt.Errorf("AI tagging API returned empty content (finish_reason=%s)", finishReason)
		}
		return "", fmt.Errorf("AI tagging API returned empty content")
	}
	if finishReason == "length" && !json.Valid([]byte(normalizeAITaggingJSONContent(content))) {
		return "", fmt.Errorf("AI tagging API output truncated (finish_reason=length)")
	}
	return content, nil
}

func splitAITaggingFrames(frames []AITaggingFrame, limit int) [][]AITaggingFrame {
	if len(frames) == 0 {
		return [][]AITaggingFrame{nil}
	}
	if limit <= 0 {
		limit = defaultAITaggingImagesPerRequest
	}
	batches := make([][]AITaggingFrame, 0, (len(frames)+limit-1)/limit)
	for start := 0; start < len(frames); start += limit {
		end := start + limit
		if end > len(frames) {
			end = len(frames)
		}
		batches = append(batches, frames[start:end])
	}
	return batches
}

func mergeAITagSuggestions(merged []AITagSuggestion, positionsByKey map[string]int, incoming []AITagSuggestion, matcher aiTagMatcher) []AITagSuggestion {
	for _, suggestion := range incoming {
		matched := false
		if tag, ok := matcher.match(suggestion.MatchedExistingName, suggestion.Label); ok {
			suggestion.Label = tag.Name
			suggestion.MatchedExistingName = tag.Name
			matched = true
		}
		var key string
		if matched {
			key = "tag:" + strings.TrimSpace(suggestion.MatchedExistingName)
		} else {
			base := strings.TrimSpace(suggestion.MatchedExistingName)
			if base == "" {
				base = strings.TrimSpace(suggestion.Label)
			}
			if base == "" {
				continue
			}
			key = "open:" + normalizeAITagName(base) + "\x00" + strings.ToLower(strings.TrimSpace(suggestion.FacetKey))
		}
		if position, exists := positionsByKey[key]; exists {
			existing := merged[position]
			seqs := mergeUniqueInts(existing.EvidenceSeqs, suggestion.EvidenceSeqs)
			if aiConfidenceRank(suggestion.Confidence) > aiConfidenceRank(existing.Confidence) {
				if strings.TrimSpace(suggestion.FacetKey) == "" {
					suggestion.FacetKey = existing.FacetKey
				}
				suggestion.EvidenceSeqs = seqs
				merged[position] = suggestion
			} else {
				existing.EvidenceSeqs = seqs
				if strings.TrimSpace(existing.FacetKey) == "" {
					existing.FacetKey = suggestion.FacetKey
				}
				merged[position] = existing
			}
			continue
		}
		suggestion.EvidenceSeqs = mergeUniqueInts(nil, suggestion.EvidenceSeqs)
		positionsByKey[key] = len(merged)
		merged = append(merged, suggestion)
	}
	return merged
}

func mergeUniqueInts(a, b []int) []int {
	if len(a) == 0 && len(b) == 0 {
		return nil
	}
	seen := make(map[int]struct{}, len(a)+len(b))
	out := make([]int, 0, len(a)+len(b))
	for _, list := range [][]int{a, b} {
		for _, v := range list {
			if v <= 0 {
				continue
			}
			if _, ok := seen[v]; ok {
				continue
			}
			seen[v] = struct{}{}
			out = append(out, v)
		}
	}
	return out
}

func aiConfidenceRank(confidence string) int {
	switch normalizeAIConfidence(confidence) {
	case models.AITagConfidenceHigh:
		return 3
	case models.AITagConfidenceMedium:
		return 2
	case models.AITagConfidenceLow:
		return 1
	default:
		return 0
	}
}

func (c *OpenAICompatibleAITaggingClient) buildRequest(req AITaggingRequest) map[string]interface{} {
	if strings.TrimSpace(req.OutputLanguage) == "" {
		req.OutputLanguage = c.config.OutputLanguage
	}
	evidence := req.Evidence
	totalFrames := req.TotalFrames
	if totalFrames <= 0 {
		totalFrames = len(evidence.Frames)
	}
	text := buildAITaggingPromptText(req, c.config.SubtitleCharLimit)
	var userContent interface{}
	if len(evidence.Frames) == 0 {
		userContent = text
	} else {
		frameContents := make([]map[string]interface{}, 0, len(evidence.Frames)*2+1)
		frameContents = append(frameContents, map[string]interface{}{"type": "text", "text": text})
		for _, frame := range evidence.Frames {
			frameContents = append(frameContents, map[string]interface{}{
				"type": "text",
				"text": fmt.Sprintf("视频抽帧 %d/%d，约 %.1f 秒。请把这张图与当前批次其他抽帧综合比较，不要单独依赖文件名。", frame.Index, totalFrames, frame.Position),
			})
			frameContents = append(frameContents, map[string]interface{}{
				"type": "image_url",
				"image_url": map[string]string{
					"url": frame.DataURL,
				},
			})
		}
		userContent = frameContents
	}
	return map[string]interface{}{
		"model": c.config.Model,
		"messages": []map[string]interface{}{
			{"role": "system", "content": "你是视频库标签审核助手。你只能输出 JSON，不要输出 Markdown。"},
			{"role": "user", "content": userContent},
		},
		"temperature": 0.1,
	}
}

func (c *OpenAICompatibleAITaggingClient) buildDecisionRequest(req AITagAgentDecisionRequest) map[string]interface{} {
	frameLimit := c.config.ImagesPerRequest
	if frameLimit <= 0 {
		frameLimit = defaultAITaggingImagesPerRequest
	}
	frames := selectRepresentativeAITaggingFrames(req.Evidence.Frames, frameLimit)
	observations, _ := json.Marshal(req.Observations)
	properties, _ := json.Marshal(req.Evidence.AdditionalProperties)
	analysisContext := ""
	if req.Evidence.AnalysisReused {
		analysisContext = "\n已复用的视频内容分析：\n" + formatAnalysisEvidenceForTagging(req.Evidence, 6000)
	}
	promptText := fmt.Sprintf(`你正在决定视频标签分析的下一步。每轮只能选择一个动作。

可选动作：
- finalize：现有证据足够，进入最终标签判断。
- request_more_frames：需要更多画面；requested_frame_count 必须是正整数且不超过剩余额度。若已知可疑片段，可附加最多 3 个 target_intervals（毫秒区间 [{"start_ms":1000,"end_ms":5000,"reason":"..."}]）执行精准局部补帧。
- request_transcript：需要本地临时转写补充语义证据。
- find_same_source：需要查找清晰度变化、重编码或空间裁剪后的同源视频。

规则：
1. 当前是第 %d/%d 轮；最后一轮必须 finalize。
2. 临时字幕和同源查找各最多执行一次；已执行后不要再次请求。
3. 工具失败只是观察；应根据剩余证据继续决策。
4. 同源结果只作为标签证据，不能直接当作正式标签。
5. 只输出 JSON：{"action":"finalize|request_more_frames|request_transcript|find_same_source","requested_frame_count":0,"target_intervals":[],"reasoning":"简短理由"}。

视频名称：%s
时长：%.2f 秒
已复用内容分析：%t
当前画面数：%d
额外帧剩余额度：%d
已有字幕：%t
临时字幕已请求：%t
同源查找已请求：%t
字幕摘要：%s%s
同源证据：%s
工具观察：%s`,
		req.Round, req.MaxRounds, sanitizedAITaggingDisplayName(req.Video), req.Video.Duration,
		req.Evidence.AnalysisReused, len(req.Evidence.Frames), req.RemainingExtraFrames,
		strings.TrimSpace(req.Evidence.SubtitleText) != "", req.TranscriptUsed, req.SameSourceUsed,
		sanitizeSemanticIndexText(truncateRunes(req.Evidence.SubtitleText, c.config.SubtitleCharLimit), ""),
		analysisContext,
		sanitizeSemanticIndexText(string(properties), ""),
		string(observations))
	var userContent interface{}
	if len(frames) == 0 {
		userContent = promptText
	} else {
		content := make([]map[string]interface{}, 0, len(frames)*2+1)
		content = append(content, map[string]interface{}{"type": "text", "text": promptText})
		for _, frame := range frames {
			content = append(content,
				map[string]interface{}{"type": "text", "text": fmt.Sprintf("现有证据帧，约 %.1f 秒。", frame.Position)},
				map[string]interface{}{"type": "image_url", "image_url": map[string]string{"url": frame.DataURL}},
			)
		}
		userContent = content
	}
	return map[string]interface{}{
		"model": c.config.Model,
		"messages": []map[string]interface{}{
			{"role": "system", "content": "你是视频分析 Agent 的决策器。只输出严格 JSON，不输出 Markdown。"},
			{"role": "user", "content": userContent},
		},
		"temperature": 0.1,
	}
}

func (c *OpenAICompatibleAITaggingClient) buildSameSourceRequest(req AISameSourceComparisonRequest) map[string]interface{} {
	count := minInt(len(req.Left), len(req.Right))
	if count > 5 {
		count = 5
	}
	content := make([]map[string]interface{}, 0, count*4+1)
	content = append(content, map[string]interface{}{
		"type": "text",
		"text": fmt.Sprintf(`判断两个本地视频是否来自同一段原始内容。允许清晰度下降、重新编码、加边框和空间裁剪；仅有相似主题、同一人物或同一场景不算同源。
只有证据明确时才返回 high。只输出 JSON：{"same_source":true|false,"confidence":"high|medium|low","reasoning":"简短理由"}。
视频 A：%s，时长 %.2f 秒
视频 B：%s，时长 %.2f 秒`, sanitizedAITaggingDisplayName(req.Video), req.Video.Duration, sanitizedAITaggingDisplayName(req.Candidate), req.Candidate.Duration),
	})
	for index := 0; index < count; index++ {
		content = append(content,
			map[string]interface{}{"type": "text", "text": fmt.Sprintf("对应采样点 %d，视频 A。", index+1)},
			map[string]interface{}{"type": "image_url", "image_url": map[string]string{"url": req.Left[index].DataURL}},
			map[string]interface{}{"type": "text", "text": fmt.Sprintf("对应采样点 %d，视频 B。", index+1)},
			map[string]interface{}{"type": "image_url", "image_url": map[string]string{"url": req.Right[index].DataURL}},
		)
	}
	return map[string]interface{}{
		"model": c.config.Model,
		"messages": []map[string]interface{}{
			{"role": "system", "content": "你是严格的视频同源比对器，只输出 JSON。"},
			{"role": "user", "content": content},
		},
		"temperature": 0,
	}
}

func selectRepresentativeAITaggingFrames(frames []AITaggingFrame, limit int) []AITaggingFrame {
	if limit <= 0 || len(frames) <= limit {
		return append([]AITaggingFrame(nil), frames...)
	}
	if limit == 1 {
		return []AITaggingFrame{frames[len(frames)/2]}
	}
	selected := make([]AITaggingFrame, 0, limit)
	for index := 0; index < limit; index++ {
		position := index * (len(frames) - 1) / (limit - 1)
		selected = append(selected, frames[position])
	}
	return selected
}

func parseAITagAgentDecision(content string) (AITagAgentDecision, error) {
	content = normalizeAITaggingJSONContent(content)
	var decision AITagAgentDecision
	if err := json.Unmarshal([]byte(content), &decision); err != nil {
		return decision, fmt.Errorf("parse AI agent decision: %w", err)
	}
	decision.Action = strings.TrimSpace(decision.Action)
	if decision.Action == "" {
		decision.Action = models.AITagAgentActionFinalize
	}
	switch decision.Action {
	case models.AITagAgentActionFinalize,
		models.AITagAgentActionMoreFrames,
		models.AITagAgentActionTranscript,
		models.AITagAgentActionFindSameSource:
	default:
		return decision, fmt.Errorf("unsupported AI agent action %q", decision.Action)
	}
	decision.Reasoning = strings.TrimSpace(decision.Reasoning)
	return decision, nil
}

func truncateRunes(value string, limit int) string {
	value = strings.TrimSpace(value)
	if limit <= 0 {
		return value
	}
	runes := []rune(value)
	if len(runes) <= limit {
		return value
	}
	return string(runes[:limit])
}

func formatAITagClockMS(ms int64) string {
	if ms < 0 {
		ms = 0
	}
	totalSec := ms / 1000
	h := totalSec / 3600
	m := (totalSec % 3600) / 60
	s := totalSec % 60
	if h > 0 {
		return fmt.Sprintf("%02d:%02d:%02d", h, m, s)
	}
	return fmt.Sprintf("%02d:%02d", m, s)
}

func sanitizedAITaggingDisplayName(video models.Video) string {
	name := strings.TrimSpace(video.DisplayTitle)
	if name == "" {
		raw := strings.ReplaceAll(strings.TrimSpace(video.Name), "\\", "/")
		if raw != "" {
			name = strings.TrimSpace(filepath.Base(raw))
		}
	}
	if name == "." || name == "/" {
		return ""
	}
	return sanitizeSemanticIndexText(name, "")
}

func formatAnalysisEvidenceForTagging(evidence AITaggingEvidence, maxRunes int) string {
	var b strings.Builder
	if summary := strings.TrimSpace(evidence.ContentSummary); summary != "" {
		b.WriteString("内容总览：\n")
		b.WriteString(truncateRunes(summary, 2000))
		b.WriteString("\n")
	}
	if len(evidence.TimelineEvents) > 0 {
		b.WriteString("时间线事件（请用 event_seq 作为 evidence_seqs 编号）：\n")
		for _, ev := range evidence.TimelineEvents {
			line := fmt.Sprintf("[seq=%d %s-%s] %s",
				ev.EventSeq,
				formatAITagClockMS(ev.StartMS),
				formatAITagClockMS(ev.EndMS),
				strings.TrimSpace(ev.Title))
			if desc := strings.TrimSpace(ev.Description); desc != "" {
				line += " — " + truncateRunes(desc, 120)
			}
			if len(ev.VisualFacts) > 0 {
				line += "；画面：" + truncateRunes(strings.Join(ev.VisualFacts, "、"), 80)
			}
			if len(ev.OCRTexts) > 0 {
				line += "；文字：" + truncateRunes(strings.Join(ev.OCRTexts, "、"), 60)
			}
			b.WriteString(line)
			b.WriteString("\n")
			if maxRunes > 0 && len([]rune(b.String())) >= maxRunes {
				break
			}
		}
	}
	if len(evidence.StructuredFacets) > 0 {
		parts := make([]string, 0, len(evidence.StructuredFacets))
		for _, f := range evidence.StructuredFacets {
			if strings.TrimSpace(f.FacetKey) == "" || strings.TrimSpace(f.Value) == "" {
				continue
			}
			parts = append(parts, fmt.Sprintf("%s=%s(%s)", f.FacetKey, strings.TrimSpace(f.Value), f.Confidence))
		}
		if len(parts) > 0 {
			b.WriteString("初步维度线索：")
			b.WriteString(strings.Join(parts, "；"))
			b.WriteString("\n")
		}
	}
	if len(evidence.TagEvidence) > 0 {
		parts := make([]string, 0, len(evidence.TagEvidence))
		for _, te := range evidence.TagEvidence {
			if strings.TrimSpace(te.Label) == "" {
				continue
			}
			parts = append(parts, fmt.Sprintf("%s[%s/%s]", strings.TrimSpace(te.Label), te.FacetKey, te.Confidence))
		}
		if len(parts) > 0 {
			b.WriteString("初步标签线索：")
			b.WriteString(strings.Join(parts, "；"))
			b.WriteString("\n")
		}
	}
	return sanitizeSemanticIndexText(truncateRunes(b.String(), maxRunes), "")
}

func buildAITaggingPromptText(req AITaggingRequest, subtitleCharLimit int) string {
	evidence := req.Evidence
	agentEvidenceJSON, _ := json.Marshal(evidence.AdditionalProperties)
	agentEvidence := sanitizeSemanticIndexText(string(agentEvidenceJSON), "")
	batchContext := ""
	if req.BatchCount > 1 {
		batchContext = fmt.Sprintf("这是第 %d/%d 批画面，本视频共抽取 %d 帧。请只判断当前批次可见的内容；服务端会合并各批结果。\n", req.BatchIndex, req.BatchCount, req.TotalFrames)
	}
	closedLibrary := formatClosedTagLibraryForPrompt(req.ExistingTags)
	suggestNew := req.SuggestNewTags || evidence.SuggestNewTags
	langLabel := AIOutputLanguageLabel(req.OutputLanguage)

	var lead string
	if evidence.AnalysisReused {
		lead = fmt.Sprintf("请根据已复用的全片内容分析（以及附加的 %d 张局部高清补帧，如有）为视频生成标签候选。必须优先根据实际视频内容与时间线证据判断，文件名只能作为辅助证据。", len(evidence.Frames))
	} else {
		lead = fmt.Sprintf("请为本地视频生成标签候选。当前请求包含 %d 张视频抽帧；如果抽帧可用，必须优先根据画面内容判断，文件名只能作为辅助证据。", len(evidence.Frames))
	}

	var policyBlock string
	if !suggestNew {
		policyBlock = fmt.Sprintf(`你只能从下列闭集标签库中选择，禁止输出候选集之外的标签，禁止同义改写。

闭集标签库：
%s

输出 JSON，格式为 {"suggestions":[{"label":"标签名","confidence":"high|medium|low","match_type":"existing_exact|existing_semantic","matched_existing_name":"必须填写闭集中的原始名称","evidence_seqs":[1,2],"reasoning":"简短理由"}]}。

规则：
1. label 与 matched_existing_name 都必须原样使用闭集中的标签名称。
2. 只标注视频中实际出现的内容；不确定就不要输出。
3. 文件名与字幕仅作辅助，不得仅因标题给 high。
4. 不得对闭集中的标签名称做同义改写、扩写或缩写。
5. 若输入包含时间线事件，请在 evidence_seqs 中填写对应 event_seq 整数数组。
6. 单次请求最多输出 8 条最确定的高价值候选，每条 reasoning 使用%s并控制在 25 字以内；直接输出紧凑 JSON，不要附加思考过程或额外解释。`, closedLibrary, langLabel)
	} else {
		policyBlock = fmt.Sprintf(`请优先从下列闭集标签库中匹配已有标签；仅当闭集无法覆盖明确且高价值的内容维度时，才允许补充结构化分类建议。

闭集标签库：
%s

允许的结构化分类 facet_key（仅限以下 6 项，禁止自造分类）：
- genre（题材）：影片类型/体裁，单片最多 3 个
- setting（场景）：主要空间/环境，单片最多 4 个
- mood（氛围）：情绪基调/节奏，单片最多 3 个
- subject_traits（人物特征）：角色形态或群体特征，严禁输出真实人名/演员名/艺名，单片最多 4 个
- content_highlight（内容看点）：高价值镜头或内容看点，单片最多 4 个
- visual_style（画质特征）：拍摄手法/光影色调，严禁输出“短视频”“低清”等系统标签名，单片最多 3 个

输出 JSON，格式为 {"suggestions":[{"label":"标签名","confidence":"high|medium|low","match_type":"existing_exact|existing_semantic|structured_facet","matched_existing_name":"命中闭集时原样填写闭集名称，否则留空","facet_key":"结构化建议必填6项之一","evidence_seqs":[1,2],"reasoning":"简短理由"}]}。

规则：
1. 命中闭集时，label 与 matched_existing_name 必须原样使用闭集中的标签名称，不得同义改写。
2. 未命中闭集的结构化建议必须填写合法 facet_key，标签名必须使用简短的%s（1-24 字，不含斜杠或控制字符）。
3. 严禁建议“人物”“自动”分类下的标签，严禁输出真实人名、“短视频”或“低清”。
4. 只标注视频中实际出现的内容；不确定就不要输出。
5. 若输入包含时间线事件，请在 evidence_seqs 中填写对应 event_seq 整数数组。
6. 单次请求最多输出 8 条最确定的高价值候选，每条 reasoning 使用%s并控制在 25 字以内；直接输出紧凑 JSON，不要附加思考过程或额外解释。`, closedLibrary, langLabel, langLabel)
	}

	analysisSection := ""
	if evidence.AnalysisReused {
		analysisSection = "\n" + formatAnalysisEvidenceForTagging(evidence, 12000)
	}
	safeWarnings := sanitizeSemanticIndexText(strings.Join(evidence.Warnings, "; "), "")
	safeSubtitle := sanitizeSemanticIndexText(truncateLogSnippet(evidence.SubtitleText, subtitleCharLimit), "")

	return fmt.Sprintf(`%s
%s

%s

置信度：
- high: 多段/多帧稳定出现或画面与内容分析共同强确认
- medium: 画面/内容证据较强但不够稳定
- low: 依据不足（服务端会丢弃）

视频名称：%s%s
字幕摘要：%s
Agent 补充证据：%s
采样警告：%s`, lead, batchContext, policyBlock, sanitizedAITaggingDisplayName(req.Video), analysisSection, safeSubtitle, agentEvidence, safeWarnings)
}

func formatClosedTagLibraryForPrompt(tags []models.Tag) string {
	if len(tags) == 0 {
		return ""
	}
	grouped := map[string][]string{}
	order := make([]string, 0)
	tagCount := 0
	for _, tag := range tags {
		if !isAITagEligible(tag) {
			continue
		}
		tagCount++
		ns := strings.TrimSpace(tag.Namespace)
		if ns == "" {
			ns = "other"
		}
		if _, ok := grouped[ns]; !ok {
			order = append(order, ns)
		}
		grouped[ns] = append(grouped[ns], tag.Name)
	}
	if tagCount == 0 {
		return ""
	}
	var b strings.Builder
	for _, ns := range order {
		names := grouped[ns]
		if len(names) == 0 {
			continue
		}
		if b.Len() > 0 {
			b.WriteString("\n")
		}
		b.WriteString(ns)
		b.WriteString(": ")
		b.WriteString(strings.Join(names, " / "))
	}
	return b.String()
}

func openAIChatCompletionsURL(baseURL string) string {
	base := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if strings.HasSuffix(base, "/chat/completions") {
		return base
	}
	if strings.HasSuffix(base, "/v1") {
		return base + "/chat/completions"
	}
	return base + "/v1/chat/completions"
}

func parseAITagSuggestions(content string) ([]AITagSuggestion, error) {
	content = strings.TrimSpace(content)
	content = normalizeAITaggingJSONContent(content)
	var wrapped struct {
		Suggestions []AITagSuggestion `json:"suggestions"`
	}
	if err := json.Unmarshal([]byte(content), &wrapped); err == nil && wrapped.Suggestions != nil {
		return wrapped.Suggestions, nil
	}
	var direct []AITagSuggestion
	if err := json.Unmarshal([]byte(content), &direct); err != nil {
		return nil, err
	}
	return direct, nil
}

func normalizeAITaggingJSONContent(content string) string {
	content = strings.TrimSpace(content)
	if strings.HasPrefix(content, "```") {
		lines := strings.Split(content, "\n")
		if len(lines) >= 2 {
			if strings.HasPrefix(strings.TrimSpace(lines[0]), "```") {
				lines = lines[1:]
			}
			if len(lines) > 0 && strings.HasPrefix(strings.TrimSpace(lines[len(lines)-1]), "```") {
				lines = lines[:len(lines)-1]
			}
			content = strings.TrimSpace(strings.Join(lines, "\n"))
		}
	}
	if json.Valid([]byte(content)) {
		return content
	}
	if extracted, ok := extractFirstJSONValue(content); ok {
		return extracted
	}
	return content
}

func extractFirstJSONValue(content string) (string, bool) {
	for start, r := range content {
		var close rune
		switch r {
		case '{':
			close = '}'
		case '[':
			close = ']'
		default:
			continue
		}
		if end, ok := findJSONValueEnd(content[start:], r, close); ok {
			candidate := content[start : start+end+1]
			if json.Valid([]byte(candidate)) {
				return candidate, true
			}
		} else if start == 0 {
			// 顶层结果被截断时，不能把已闭合的内部数组或对象当成完整回复。
			return "", false
		}
	}
	return "", false
}

func findJSONValueEnd(content string, open rune, close rune) (int, bool) {
	depth := 0
	inString := false
	escaped := false
	for i, r := range content {
		if inString {
			if escaped {
				escaped = false
				continue
			}
			switch r {
			case '\\':
				escaped = true
			case '"':
				inString = false
			}
			continue
		}
		switch r {
		case '"':
			inString = true
		case open:
			depth++
		case close:
			depth--
			if depth == 0 {
				return i, true
			}
		}
	}
	return 0, false
}
