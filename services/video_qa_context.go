package services

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
	"video-master/models"
)

const (
	videoQAMaxContextRunes          = 24000
	videoQAMaxContextBytes          = 120 * 1024
	videoQAMetaBudgetRunes          = 300
	videoQASummaryBudgetRunes       = 2500
	videoQAHistoryBudgetRunes       = 2500
	videoQAEventsBudgetRunes        = 12000
	videoQASubtitleBudgetRunes      = 6700
	videoQAHistoryMaxTurns          = 4
	videoQAAgentMaxToolResultRunes  = 6000
	videoQAAgentMaxSubtitleHits     = 15
	videoQAAgentMaxSubtitleReturned = 30
	videoQAAgentMaxEventsReturned   = 24
)

type videoQAChapterBrief struct {
	Title   string `json:"title"`
	Summary string `json:"summary,omitempty"`
	StartMS int64  `json:"start_ms"`
	EndMS   int64  `json:"end_ms"`
}

var (
	qaColonTimePattern   = regexp.MustCompile(`(?:\b(\d{1,2}):)?(\d{1,2}):(\d{2})\b`)
	qaChineseMinPattern  = regexp.MustCompile(`(\d{1,3})\s*(?:分钟|分)`)
	qaChineseHourPattern = regexp.MustCompile(`(?:第\s*)?(\d{1,2})\s*(?:小时|钟头)`)
)

type videoQATurnRecord struct {
	TurnID    string
	Question  string
	Answer    string
	Citations []VideoQACitation
}

type videoQAContextPayload struct {
	VideoMeta     map[string]any       `json:"video"`
	Summary       string               `json:"summary,omitempty"`
	History       []map[string]string  `json:"history,omitempty"`
	Events        []chapterVisualEvent `json:"events,omitempty"`
	Subtitles     []chapterCue         `json:"subtitles,omitempty"`
	ZoomFramesMS  []map[string]any     `json:"zoom_frames,omitempty"`
	Question      string               `json:"question"`
	ContextNotice string               `json:"context_notice,omitempty"`
}

type builtVideoQAContext struct {
	JSONText   string
	SentEvents map[int]TimelineEventView
	SentCues   map[int]chapterCue
	Runes      int
}

func qaVisibleTitle(video models.Video) string {
	title := strings.TrimSpace(video.DisplayTitle)
	if title == "" {
		title = filepath.Base(strings.TrimSpace(video.Name))
	}
	return truncateSemanticRunes(sanitizeSemanticIndexText(title, ""), 160)
}

func extractQuestionTokens(question string) []string {
	lower := strings.ToLower(strings.TrimSpace(question))
	if lower == "" {
		return nil
	}
	seen := map[string]bool{}
	tokens := []string{}
	add := func(tok string) {
		tok = strings.TrimSpace(tok)
		if tok == "" || seen[tok] {
			return
		}
		seen[tok] = true
		tokens = append(tokens, tok)
	}

	var asciiBuf strings.Builder
	var cjkRunes []rune
	flushASCII := func() {
		if asciiBuf.Len() >= 2 {
			add(asciiBuf.String())
		}
		asciiBuf.Reset()
	}
	flushCJK := func() {
		if len(cjkRunes) == 1 {
			add(string(cjkRunes))
		} else {
			for i := 0; i < len(cjkRunes)-1; i++ {
				add(string(cjkRunes[i : i+2]))
			}
		}
		cjkRunes = cjkRunes[:0]
	}

	for _, r := range lower {
		switch {
		case r <= 127 && (unicode.IsLetter(r) || unicode.IsDigit(r)):
			flushCJK()
			asciiBuf.WriteRune(r)
		case unicode.Is(unicode.Han, r) || unicode.Is(unicode.Hiragana, r) || unicode.Is(unicode.Katakana, r) || unicode.Is(unicode.Hangul, r):
			flushASCII()
			cjkRunes = append(cjkRunes, r)
		default:
			flushASCII()
			flushCJK()
		}
	}
	flushASCII()
	flushCJK()
	return tokens
}

func extractQuestionTimeHintsMS(question string, durationMS int64) []TimeIntervalMS {
	if durationMS <= 0 {
		return nil
	}
	hints := []TimeIntervalMS{}
	addWindow := func(startMS, endMS int64) {
		if startMS < 0 {
			startMS = 0
		}
		if endMS > durationMS {
			endMS = durationMS
		}
		if endMS > startMS {
			hints = append(hints, TimeIntervalMS{StartMS: startMS, EndMS: endMS})
		}
	}
	for _, m := range qaColonTimePattern.FindAllStringSubmatch(question, 4) {
		var h, minVal, sec int64
		if m[1] != "" {
			h, _ = strconv.ParseInt(m[1], 10, 64)
		}
		minVal, _ = strconv.ParseInt(m[2], 10, 64)
		sec, _ = strconv.ParseInt(m[3], 10, 64)
		target := (h*3600 + minVal*60 + sec) * 1000
		addWindow(target-90_000, target+90_000)
	}
	for _, m := range qaChineseMinPattern.FindAllStringSubmatch(question, 4) {
		minVal, _ := strconv.ParseInt(m[1], 10, 64)
		target := minVal * 60 * 1000
		addWindow(target-90_000, target+90_000)
	}
	for _, m := range qaChineseHourPattern.FindAllStringSubmatch(question, 2) {
		h, _ := strconv.ParseInt(m[1], 10, 64)
		target := h * 3600 * 1000
		addWindow(target-180_000, target+180_000)
	}
	if strings.Contains(question, "开头") || strings.Contains(question, "开始") || strings.Contains(question, "片头") {
		addWindow(0, max(int64(60_000), durationMS/10))
	}
	if strings.Contains(question, "结尾") || strings.Contains(question, "结局") || strings.Contains(question, "片尾") || strings.Contains(question, "最后") {
		addWindow(min(durationMS-60_000, durationMS*85/100), durationMS)
	}
	if strings.Contains(question, "前半") {
		addWindow(0, durationMS/2)
	}
	if strings.Contains(question, "后半") {
		addWindow(durationMS/2, durationMS)
	}
	if strings.Contains(question, "中间") || strings.Contains(question, "中段") {
		addWindow(durationMS*35/100, durationMS*65/100)
	}
	return hints
}

func scoreTimelineEventForQuestion(ev TimelineEventView, tokens []string, timeHints []TimeIntervalMS) float64 {
	var textBuilder strings.Builder
	textBuilder.WriteString(strings.ToLower(ev.Title))
	textBuilder.WriteByte(' ')
	textBuilder.WriteString(strings.ToLower(ev.Description))
	for _, s := range ev.VisualFacts {
		textBuilder.WriteByte(' ')
		textBuilder.WriteString(strings.ToLower(s))
	}
	for _, s := range ev.OCRTexts {
		textBuilder.WriteByte(' ')
		textBuilder.WriteString(strings.ToLower(s))
	}
	for _, s := range ev.AudioCues {
		textBuilder.WriteByte(' ')
		textBuilder.WriteString(strings.ToLower(s))
	}
	textBuilder.WriteByte(' ')
	textBuilder.WriteString(strings.ToLower(ev.SceneSetting))
	textBuilder.WriteByte(' ')
	textBuilder.WriteString(strings.ToLower(ev.Mood))
	haystack := textBuilder.String()

	score := float64(ev.Importance) * 0.25
	if ev.IsHighlight {
		score += 0.8
	}
	for _, tok := range tokens {
		if strings.Contains(haystack, tok) {
			score += 2.0
		}
	}
	for _, hint := range timeHints {
		if ev.EndMS > hint.StartMS && ev.StartMS < hint.EndMS {
			score += 4.5
		}
	}
	return score
}

func selectBoundedEventsForQA(events []TimelineEventView, question string, durationMS int64, budgetRunes int) ([]chapterVisualEvent, map[int]TimelineEventView, map[int]float64) {
	if len(events) == 0 || budgetRunes <= 0 {
		return nil, map[int]TimelineEventView{}, map[int]float64{}
	}
	tokens := extractQuestionTokens(question)
	timeHints := extractQuestionTimeHintsMS(question, durationMS)
	scoresBySeq := make(map[int]float64, len(events))
	for _, ev := range events {
		scoresBySeq[ev.EventSeq] = scoreTimelineEventForQuestion(ev, tokens, timeHints)
	}
	converted := make([]chapterVisualEvent, len(events))
	totalRunes := 0
	for i, ev := range events {
		converted[i] = toChapterVisualEvent(ev)
		totalRunes += visualEventRuneCount(converted[i])
	}
	if totalRunes <= budgetRunes {
		sent := make(map[int]TimelineEventView, len(events))
		for _, ev := range events {
			sent[ev.EventSeq] = ev
		}
		return converted, sent, scoresBySeq
	}

	// Layered long-video budget: 30% whole-video skeleton + 70% local relevance/time Top-K.
	skeletonBudget := budgetRunes * 30 / 100
	detailBudget := budgetRunes - skeletonBudget

	chosen := map[int]chapterVisualEvent{}
	sent := map[int]TimelineEventView{}

	buckets := 16
	if len(events) < buckets {
		buckets = len(events)
	}
	usedSkeleton := 0
	for b := 0; b < buckets; b++ {
		startIdx := b * len(events) / buckets
		endIdx := (b + 1) * len(events) / buckets
		if endIdx <= startIdx {
			continue
		}
		bestIdx := startIdx
		for i := startIdx + 1; i < endIdx; i++ {
			if events[i].IsHighlight && !events[bestIdx].IsHighlight {
				bestIdx = i
			} else if events[i].Importance > events[bestIdx].Importance {
				bestIdx = i
			}
		}
		compact := chapterVisualEvent{
			EventSeq:    converted[bestIdx].EventSeq,
			StartMS:     converted[bestIdx].StartMS,
			EndMS:       converted[bestIdx].EndMS,
			Title:       truncateSemanticRunes(converted[bestIdx].Title, 40),
			Description: truncateSemanticRunes(converted[bestIdx].Description, 140),
			Importance:  converted[bestIdx].Importance,
			IsHighlight: converted[bestIdx].IsHighlight,
		}
		cost := visualEventRuneCount(compact)
		if usedSkeleton+cost > skeletonBudget && len(chosen) > 0 {
			continue
		}
		chosen[events[bestIdx].EventSeq] = compact
		sent[events[bestIdx].EventSeq] = events[bestIdx]
		usedSkeleton += cost
	}

	type scoredIdx struct {
		idx   int
		score float64
	}
	scored := make([]scoredIdx, len(events))
	for i, ev := range events {
		scored[i] = scoredIdx{idx: i, score: scoresBySeq[ev.EventSeq]}
	}
	sort.Slice(scored, func(i, j int) bool {
		if scored[i].score != scored[j].score {
			return scored[i].score > scored[j].score
		}
		return events[scored[i].idx].StartMS < events[scored[j].idx].StartMS
	})

	usedDetail := 0
	for _, item := range scored {
		ev := events[item.idx]
		full := converted[item.idx]
		cost := visualEventRuneCount(full)
		if prev, exists := chosen[ev.EventSeq]; exists {
			delta := cost - visualEventRuneCount(prev)
			if delta <= 0 {
				chosen[ev.EventSeq] = full
				continue
			}
			if usedDetail+delta > detailBudget {
				continue
			}
			chosen[ev.EventSeq] = full
			usedDetail += delta
			continue
		}
		if usedDetail+cost > detailBudget {
			continue
		}
		chosen[ev.EventSeq] = full
		sent[ev.EventSeq] = ev
		usedDetail += cost
	}

	out := make([]chapterVisualEvent, 0, len(chosen))
	for _, ev := range chosen {
		out = append(out, ev)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].StartMS != out[j].StartMS {
			return out[i].StartMS < out[j].StartMS
		}
		return out[i].EventSeq < out[j].EventSeq
	})
	return out, sent, scoresBySeq
}

func selectBoundedCuesForQA(cues []chapterCue, question string, durationMS int64, selectedEvents []chapterVisualEvent, budgetRunes int, roots []string) ([]chapterCue, map[int]chapterCue, map[int]int) {
	if len(cues) == 0 || budgetRunes <= 0 {
		return nil, map[int]chapterCue{}, map[int]int{}
	}
	const cueJSONOverheadRunes = 52
	totalRunes := 0
	for _, cue := range cues {
		totalRunes += utf8.RuneCountInString(cue.Text) + cueJSONOverheadRunes
	}
	if totalRunes <= budgetRunes {
		sent := make(map[int]chapterCue, len(cues))
		prios := make(map[int]int, len(cues))
		out := make([]chapterCue, len(cues))
		for i, cue := range cues {
			cleaned := cue
			cleaned.Text = sanitizeSemanticIndexTextWithRoots(cue.Text, "", roots)
			out[i] = cleaned
			sent[cue.ID] = cleaned
			prios[cue.ID] = 1
		}
		return out, sent, prios
	}

	tokens := extractQuestionTokens(question)
	timeHints := extractQuestionTimeHintsMS(question, durationMS)
	picked := map[int]int{} // slice index -> priority (higher better)

	for i, cue := range cues {
		lower := strings.ToLower(cue.Text)
		hits := 0
		for _, tok := range tokens {
			if strings.Contains(lower, tok) {
				hits++
			}
		}
		if hits > 0 {
			prio := 10 + hits*3
			for n := max(0, i-3); n <= min(len(cues)-1, i+3); n++ {
				p := prio - absInt(n-i)
				if p > picked[n] {
					picked[n] = p
				}
			}
		}
		for _, hint := range timeHints {
			if cue.EndMS > hint.StartMS && cue.StartMS < hint.EndMS {
				if 8 > picked[i] {
					picked[i] = 8
				}
			}
		}
		for _, ev := range selectedEvents {
			if cue.EndMS > ev.StartMS && cue.StartMS < ev.EndMS {
				if 4 > picked[i] {
					picked[i] = 4
				}
				break
			}
		}
	}

	type candidate struct {
		idx  int
		prio int
	}
	candidates := make([]candidate, 0, len(picked))
	for idx, prio := range picked {
		candidates = append(candidates, candidate{idx: idx, prio: prio})
	}
	if len(candidates) == 0 {
		// Fall back to evenly spaced cues across the video so subtitle-only Q&A still has coverage.
		step := max(1, len(cues)/60)
		for i := 0; i < len(cues); i += step {
			candidates = append(candidates, candidate{idx: i, prio: 1})
		}
	}
	sort.Slice(candidates, func(i, j int) bool {
		if candidates[i].prio != candidates[j].prio {
			return candidates[i].prio > candidates[j].prio
		}
		return candidates[i].idx < candidates[j].idx
	})

	keptIdx := []int{}
	used := 0
	for _, c := range candidates {
		text := sanitizeSemanticIndexTextWithRoots(cues[c.idx].Text, "", roots)
		cost := utf8.RuneCountInString(text) + cueJSONOverheadRunes
		if cost <= cueJSONOverheadRunes {
			continue
		}
		if used+cost > budgetRunes && len(keptIdx) > 0 {
			continue
		}
		keptIdx = append(keptIdx, c.idx)
		used += cost
	}
	sort.Ints(keptIdx)
	out := make([]chapterCue, 0, len(keptIdx))
	sent := make(map[int]chapterCue, len(keptIdx))
	prios := make(map[int]int, len(keptIdx))
	for _, idx := range keptIdx {
		c := cues[idx]
		c.Text = sanitizeSemanticIndexTextWithRoots(c.Text, "", roots)
		out = append(out, c)
		sent[c.ID] = c
		prios[c.ID] = picked[idx]
	}
	return out, sent, prios
}

func buildVideoQASummarySection(analysis *VideoContentAnalysisView, video models.Video) string {
	var parts []string
	if analysis != nil {
		if s := strings.TrimSpace(analysis.OneLineSummary); s != "" {
			parts = append(parts, "一句话概览："+s)
		}
		if s := strings.TrimSpace(analysis.FullSummary); s != "" {
			parts = append(parts, "全片摘要："+s)
		}
		if len(analysis.KeyTakeaways) > 0 {
			parts = append(parts, "核心要点："+strings.Join(analysis.KeyTakeaways, "；"))
		}
		if len(analysis.Highlights) > 0 {
			hl := make([]string, 0, min(len(analysis.Highlights), 8))
			for i, h := range analysis.Highlights {
				if i >= 8 {
					break
				}
				line := fmt.Sprintf("[E%d %s] %s", h.EventSeq, formatQATimestamp(h.StartMS), strings.TrimSpace(h.Title))
				if r := strings.TrimSpace(h.HighlightReason); r != "" {
					line += "：" + r
				}
				hl = append(hl, line)
			}
			parts = append(parts, "内容亮点："+strings.Join(hl, " | "))
		}
	}
	manualTags := make([]string, 0, len(video.Tags))
	for _, tag := range video.Tags {
		if tag.AutomaticKind == "" && strings.TrimSpace(tag.Name) != "" {
			manualTags = append(manualTags, strings.TrimSpace(tag.Name))
		}
	}
	if len(manualTags) > 0 {
		sort.Strings(manualTags)
		parts = append(parts, "已确认标签："+strings.Join(manualTags, " / "))
	}
	return truncateSemanticRunes(sanitizeSemanticIndexText(strings.Join(parts, "\n"), ""), videoQASummaryBudgetRunes)
}

func buildVideoQAHistorySection(turns []videoQATurnRecord) []map[string]string {
	if len(turns) == 0 {
		return nil
	}
	start := 0
	if len(turns) > videoQAHistoryMaxTurns {
		start = len(turns) - videoQAHistoryMaxTurns
	}
	recent := turns[start:]
	out := make([]map[string]string, 0, len(recent))
	used := 0
	for _, turn := range recent {
		q := truncateSemanticRunes(sanitizeSemanticIndexText(turn.Question, ""), 150)
		a := truncateSemanticRunes(sanitizeSemanticIndexText(turn.Answer, ""), 400)
		cost := utf8.RuneCountInString(q) + utf8.RuneCountInString(a)
		if used+cost > videoQAHistoryBudgetRunes && len(out) > 0 {
			break
		}
		out = append(out, map[string]string{"q": q, "a": a})
		used += cost
	}
	return out
}

func buildVideoQAContext(
	video models.Video,
	durationMS int64,
	analysis *VideoContentAnalysisView,
	cues []chapterCue,
	history []videoQATurnRecord,
	zoomFrames []ZoomFrame,
	question string,
	apiKey string,
) builtVideoQAContext {
	roots := knownLibraryRootPaths()
	meta := map[string]any{
		"title":      qaVisibleTitle(video),
		"duration":   formatQATimestamp(durationMS),
		"resolution": strings.TrimSpace(video.Resolution),
	}
	summary := buildVideoQASummarySection(analysis, video)
	hist := buildVideoQAHistorySection(history)

	var events []TimelineEventView
	if analysis != nil {
		events = analysis.Events
	}
	selectedEvents, sentEvents, eventScores := selectBoundedEventsForQA(events, question, durationMS, videoQAEventsBudgetRunes)
	selectedCues, sentCues, cuePrios := selectBoundedCuesForQA(cues, question, durationMS, selectedEvents, videoQASubtitleBudgetRunes, roots)

	var zoomMeta []map[string]any
	if len(zoomFrames) > 0 {
		zoomMeta = make([]map[string]any, 0, len(zoomFrames))
		for i, frame := range zoomFrames {
			idx := frame.Index
			if idx <= 0 {
				idx = i + 1
			}
			zoomMeta = append(zoomMeta, map[string]any{
				"zoom_frame_id": idx,
				"at_ms":         frame.AtMS,
				"timestamp":     formatQATimestamp(frame.AtMS),
			})
		}
	}

	payload := videoQAContextPayload{
		VideoMeta:    meta,
		Summary:      summary,
		History:      hist,
		Events:       selectedEvents,
		Subtitles:    selectedCues,
		ZoomFramesMS: zoomMeta,
		Question:     sanitizeSemanticIndexTextWithRoots(question, apiKey, roots),
	}

	marshalSanitized := func() string {
		raw, _ := json.Marshal(payload)
		return sanitizeSemanticIndexTextWithRoots(string(raw), apiKey, roots)
	}

	encoded := marshalSanitized()
	// Enforce hard byte & rune ceilings by trimming lowest-priority items first without dropping the question.
	for (len(encoded) > videoQAMaxContextBytes || utf8.RuneCountInString(encoded) > videoQAMaxContextRunes) && (len(payload.Subtitles) > 0 || len(payload.Events) > 1) {
		if len(payload.Subtitles) > 0 {
			cut := max(1, len(payload.Subtitles)/4)
			order := make([]int, len(payload.Subtitles))
			for i := range payload.Subtitles {
				order[i] = i
			}
			sort.Slice(order, func(i, j int) bool {
				pi := cuePrios[payload.Subtitles[order[i]].ID]
				pj := cuePrios[payload.Subtitles[order[j]].ID]
				if pi != pj {
					return pi < pj // drop lowest priority first
				}
				return order[i] > order[j]
			})
			dropSet := make(map[int]bool, cut)
			for i := 0; i < cut && i < len(order); i++ {
				dropSet[order[i]] = true
				delete(sentCues, payload.Subtitles[order[i]].ID)
			}
			kept := make([]chapterCue, 0, len(payload.Subtitles)-len(dropSet))
			for i, cue := range payload.Subtitles {
				if !dropSet[i] {
					kept = append(kept, cue)
				}
			}
			payload.Subtitles = kept
		} else if len(payload.Events) > 1 {
			cut := max(1, len(payload.Events)/4)
			if cut >= len(payload.Events) {
				cut = len(payload.Events) - 1
			}
			order := make([]int, len(payload.Events))
			for i := range payload.Events {
				order[i] = i
			}
			sort.Slice(order, func(i, j int) bool {
				si := eventScores[payload.Events[order[i]].EventSeq]
				sj := eventScores[payload.Events[order[j]].EventSeq]
				if si != sj {
					return si < sj // drop lowest-relevance events first
				}
				return order[i] > order[j]
			})
			dropSet := make(map[int]bool, cut)
			for i := 0; i < cut && i < len(order); i++ {
				dropSet[order[i]] = true
				delete(sentEvents, payload.Events[order[i]].EventSeq)
			}
			kept := make([]chapterVisualEvent, 0, len(payload.Events)-len(dropSet))
			for i, ev := range payload.Events {
				if !dropSet[i] {
					kept = append(kept, ev)
				}
			}
			payload.Events = kept
		}
		payload.ContextNotice = "视频较长，已按相关性自动裁剪上下文"
		encoded = marshalSanitized()
	}

	return builtVideoQAContext{
		JSONText:   encoded,
		SentEvents: sentEvents,
		SentCues:   sentCues,
		Runes:      utf8.RuneCountInString(encoded),
	}
}

func sanitizeQAAgentText(value string, secrets []string, roots []string) string {
	cleaned := sanitizeSemanticIndexTextWithRoots(value, "", roots)
	return redactSecretsFromString(cleaned, secrets)
}

func videoQAAgentTools() []TextAIToolDefinition {
	return []TextAIToolDefinition{
		{
			Type: "function",
			Function: TextAIToolFunctionDef{
				Name:        "get_video_overview",
				Description: "读取本片概览，包括片长、摘要、核心看点、章节、标签与人物元数据。",
				Parameters: map[string]any{
					"type":       "object",
					"properties": map[string]any{},
				},
			},
		},
		{
			Type: "function",
			Function: TextAIToolFunctionDef{
				Name:        "search_subtitles",
				Description: "按关键词或毫秒时间区间检索本片已加载字幕，返回命中的 cue_id、起止时间、正文及相邻上下文。",
				Parameters: map[string]any{
					"type": "object",
					"properties": map[string]any{
						"query": map[string]any{
							"type":        "string",
							"description": "检索关键词（可选；留空并给时间区间时返回该时段字幕）",
						},
						"start_ms": map[string]any{
							"type":        "integer",
							"description": "可选起始毫秒",
						},
						"end_ms": map[string]any{
							"type":        "integer",
							"description": "可选结束毫秒",
						},
						"limit": map[string]any{
							"type":        "integer",
							"description": "最多返回命中数（默认 12，上限 20）",
						},
					},
				},
			},
		},
		{
			Type: "function",
			Function: TextAIToolFunctionDef{
				Name:        "list_timeline_events",
				Description: "读取已保存内容分析的时间线事件，返回 event_id、起止毫秒、标题、描述、OCR 文字与视觉事实。",
				Parameters: map[string]any{
					"type": "object",
					"properties": map[string]any{
						"start_ms": map[string]any{
							"type":        "integer",
							"description": "可选起始毫秒",
						},
						"end_ms": map[string]any{
							"type":        "integer",
							"description": "可选结束毫秒",
						},
						"only_highlights": map[string]any{
							"type":        "boolean",
							"description": "是否仅返回高光片段",
						},
						"limit": map[string]any{
							"type":        "integer",
							"description": "最多返回事件数（默认 16，上限 24）",
						},
					},
				},
			},
		},
		{
			Type: "function",
			Function: TextAIToolFunctionDef{
				Name:        "inspect_video_frames",
				Description: "仅在需要查看具体画面细节、屏幕文字或镜头外观时，抽取指定时间区间 1-4 帧由视觉模型观察并返回 frame_id 与描述。",
				Parameters: map[string]any{
					"type": "object",
					"properties": map[string]any{
						"start_ms": map[string]any{
							"type":        "integer",
							"description": "起始毫秒（将被钳制到片长范围内）",
						},
						"end_ms": map[string]any{
							"type":        "integer",
							"description": "结束毫秒（将被钳制到片长范围内）",
						},
						"frame_count": map[string]any{
							"type":        "integer",
							"description": "抽帧数量（1-4，全流程总计上限 6 帧）",
						},
						"reason": map[string]any{
							"type":        "string",
							"description": "需要查看画面的具体原因",
						},
					},
					"required": []string{"start_ms", "end_ms"},
				},
			},
		},
	}
}

func buildVideoQAAgentInitialContext(
	input *videoQAInputData,
	history []videoQATurnRecord,
	question string,
	visionAvailable bool,
	secrets []string,
	roots []string,
) string {
	eventCount := 0
	oneLine := ""
	if input.analysis != nil {
		eventCount = len(input.analysis.Events)
		oneLine = truncateSemanticRunes(sanitizeQAAgentText(input.analysis.OneLineSummary, secrets, roots), 240)
	}
	payload := map[string]any{
		"video": map[string]any{
			"title":       qaVisibleTitle(input.video),
			"duration_ms": input.durationMS,
			"duration":    formatQATimestamp(input.durationMS),
			"resolution":  strings.TrimSpace(input.video.Resolution),
		},
		"available_sources": map[string]any{
			"has_analysis":       input.analysis != nil,
			"event_count":        eventCount,
			"subtitle_cue_count": len(input.cues),
			"chapter_count":      len(input.chapters),
			"vision_available":   visionAvailable,
			"one_line_summary":   oneLine,
		},
		"question": sanitizeQAAgentText(question, secrets, roots),
	}
	if hist := buildVideoQAHistorySection(history); len(hist) > 0 {
		for i := range hist {
			hist[i]["q"] = sanitizeQAAgentText(hist[i]["q"], secrets, roots)
			hist[i]["a"] = sanitizeQAAgentText(hist[i]["a"], secrets, roots)
		}
		payload["history"] = hist
	}
	raw, _ := json.Marshal(payload)
	return sanitizeQAAgentText(string(raw), secrets, roots)
}

func marshalBoundedQAToolJSON(payload any, secrets []string, roots []string) string {
	raw, _ := json.Marshal(payload)
	text := sanitizeQAAgentText(string(raw), secrets, roots)
	if utf8.RuneCountInString(text) <= videoQAAgentMaxToolResultRunes {
		return text
	}
	fallback, _ := json.Marshal(map[string]any{
		"truncated": true,
		"preview":   truncateSemanticRunes(text, videoQAAgentMaxToolResultRunes-80),
	})
	return string(fallback)
}

func executeQAGetOverview(
	input *videoQAInputData,
	visionAvailable bool,
	observedEvents map[int]TimelineEventView,
	secrets []string,
	roots []string,
) (string, int) {
	tags := make([]string, 0, min(len(input.video.Tags), 30))
	seenTags := map[string]bool{}
	for _, tag := range input.video.Tags {
		if len(tags) >= 30 {
			break
		}
		name := strings.TrimSpace(tag.Name)
		if name == "" || seenTags[name] {
			continue
		}
		seenTags[name] = true
		tags = append(tags, truncateSemanticRunes(sanitizeQAAgentText(name, secrets, roots), 40))
	}
	sort.Strings(tags)

	people := make([]string, 0, min(len(input.people), 20))
	for _, p := range input.people {
		if len(people) >= 20 {
			break
		}
		cleaned := truncateSemanticRunes(sanitizeQAAgentText(p, secrets, roots), 40)
		if cleaned != "" {
			people = append(people, cleaned)
		}
	}

	chapters := make([]map[string]any, 0, min(len(input.chapters), 20))
	for i, ch := range input.chapters {
		if i >= 20 {
			break
		}
		chapters = append(chapters, map[string]any{
			"title":     truncateSemanticRunes(sanitizeQAAgentText(ch.Title, secrets, roots), 60),
			"summary":   truncateSemanticRunes(sanitizeQAAgentText(ch.Summary, secrets, roots), 100),
			"start_ms":  ch.StartMS,
			"end_ms":    ch.EndMS,
			"timestamp": formatQATimestamp(ch.StartMS),
		})
	}

	out := map[string]any{
		"title":              qaVisibleTitle(input.video),
		"duration_ms":        input.durationMS,
		"duration":           formatQATimestamp(input.durationMS),
		"resolution":         strings.TrimSpace(input.video.Resolution),
		"has_analysis":       input.analysis != nil,
		"subtitle_cue_count": len(input.cues),
		"vision_available":   visionAvailable,
		"tags":               tags,
		"people":             people,
		"chapters":           chapters,
	}
	if input.video.Year != nil && *input.video.Year > 0 {
		out["year"] = *input.video.Year
	}
	if desc := strings.TrimSpace(input.video.Description); desc != "" {
		out["description"] = truncateSemanticRunes(sanitizeQAAgentText(desc, secrets, roots), 500)
	}
	if input.analysis != nil {
		out["event_count"] = len(input.analysis.Events)
		if s := strings.TrimSpace(input.analysis.OneLineSummary); s != "" {
			out["one_line_summary"] = truncateSemanticRunes(sanitizeQAAgentText(s, secrets, roots), 300)
		}
		if s := strings.TrimSpace(input.analysis.FullSummary); s != "" {
			out["full_summary"] = truncateSemanticRunes(sanitizeQAAgentText(s, secrets, roots), 1400)
		}
		if len(input.analysis.KeyTakeaways) > 0 {
			takeaways := make([]string, 0, min(len(input.analysis.KeyTakeaways), 10))
			for i, item := range input.analysis.KeyTakeaways {
				if i >= 10 {
					break
				}
				takeaways = append(takeaways, truncateSemanticRunes(sanitizeQAAgentText(item, secrets, roots), 160))
			}
			out["key_takeaways"] = takeaways
		}
		if len(input.analysis.Highlights) > 0 {
			hls := make([]map[string]any, 0, min(len(input.analysis.Highlights), 8))
			for i, h := range input.analysis.Highlights {
				if i >= 8 {
					break
				}
				observedEvents[h.EventSeq] = h
				hls = append(hls, map[string]any{
					"event_id":  h.EventSeq,
					"start_ms":  h.StartMS,
					"end_ms":    h.EndMS,
					"timestamp": formatQATimestamp(h.StartMS),
					"title":     truncateSemanticRunes(sanitizeQAAgentText(h.Title, secrets, roots), 80),
					"reason":    truncateSemanticRunes(sanitizeQAAgentText(h.HighlightReason, secrets, roots), 120),
				})
			}
			out["highlights"] = hls
		}
	}
	return marshalBoundedQAToolJSON(out, secrets, roots), len(chapters)
}

func executeQASearchSubtitles(
	input *videoQAInputData,
	argsJSON string,
	observedCues map[int]chapterCue,
	secrets []string,
	roots []string,
) (string, string, int) {
	var args struct {
		Query   string `json:"query"`
		StartMS *int64 `json:"start_ms"`
		EndMS   *int64 `json:"end_ms"`
		Limit   int    `json:"limit"`
	}
	_ = json.Unmarshal([]byte(strings.TrimSpace(argsJSON)), &args)

	if len(input.cues) == 0 {
		out := map[string]any{"matches": []any{}, "total_cues": 0, "message": "该影片暂无可用字幕"}
		return marshalBoundedQAToolJSON(out, secrets, roots), "无可用字幕", 0
	}

	limit := args.Limit
	if limit <= 0 {
		limit = 12
	}
	if limit > videoQAAgentMaxSubtitleHits {
		limit = videoQAAgentMaxSubtitleHits
	}

	hasStart := args.StartMS != nil && *args.StartMS >= 0
	hasEnd := args.EndMS != nil && *args.EndMS > 0
	startMS := int64(0)
	endMS := input.durationMS
	if hasStart {
		startMS = *args.StartMS
	}
	if hasEnd {
		endMS = *args.EndMS
	}
	if hasStart && hasEnd && endMS < startMS {
		startMS, endMS = endMS, startMS
	}

	inWindow := func(c chapterCue) bool {
		if hasStart && c.EndMS <= startMS {
			return false
		}
		if hasEnd && c.StartMS >= endMS {
			return false
		}
		return true
	}

	query := strings.TrimSpace(args.Query)
	lowerQuery := strings.ToLower(query)
	tokens := extractQuestionTokens(query)

	type scoredCue struct {
		idx   int
		score int
	}
	matchedIndices := make(map[int]bool)
	selectedHitIdxs := make([]int, 0, limit)

	if query != "" {
		scored := make([]scoredCue, 0, 32)
		for i, cue := range input.cues {
			if !inWindow(cue) {
				continue
			}
			lowerText := strings.ToLower(cue.Text)
			score := 0
			if strings.Contains(lowerText, lowerQuery) {
				score += 10
			}
			for _, tok := range tokens {
				if strings.Contains(lowerText, tok) {
					score += 2
				}
			}
			if score > 0 {
				scored = append(scored, scoredCue{idx: i, score: score})
			}
		}
		sort.Slice(scored, func(i, j int) bool {
			if scored[i].score != scored[j].score {
				return scored[i].score > scored[j].score
			}
			return scored[i].idx < scored[j].idx
		})
		for i := 0; i < len(scored) && i < limit; i++ {
			selectedHitIdxs = append(selectedHitIdxs, scored[i].idx)
			matchedIndices[scored[i].idx] = true
		}
	} else {
		windowIdxs := make([]int, 0, 64)
		for i, cue := range input.cues {
			if inWindow(cue) {
				windowIdxs = append(windowIdxs, i)
			}
		}
		if len(windowIdxs) <= limit {
			for _, idx := range windowIdxs {
				selectedHitIdxs = append(selectedHitIdxs, idx)
				matchedIndices[idx] = true
			}
		} else {
			step := float64(len(windowIdxs)-1) / float64(max(1, limit-1))
			for k := 0; k < limit; k++ {
				pos := int(float64(k)*step + 0.5)
				if pos >= len(windowIdxs) {
					pos = len(windowIdxs) - 1
				}
				idx := windowIdxs[pos]
				if !matchedIndices[idx] {
					selectedHitIdxs = append(selectedHitIdxs, idx)
					matchedIndices[idx] = true
				}
			}
		}
	}

	// Include +/- 1 surrounding context cue around each match for coherence.
	keptSet := make(map[int]bool, len(selectedHitIdxs)*3)
	for _, idx := range selectedHitIdxs {
		for n := max(0, idx-1); n <= min(len(input.cues)-1, idx+1); n++ {
			keptSet[n] = true
		}
	}
	keptIdxs := make([]int, 0, len(keptSet))
	for idx := range keptSet {
		keptIdxs = append(keptIdxs, idx)
	}
	sort.Ints(keptIdxs)
	if len(keptIdxs) > videoQAAgentMaxSubtitleReturned {
		// Prefer keeping direct matches first, then fill with surrounding context.
		trimmed := make([]int, 0, videoQAAgentMaxSubtitleReturned)
		used := make(map[int]bool, videoQAAgentMaxSubtitleReturned)
		for _, idx := range keptIdxs {
			if matchedIndices[idx] && len(trimmed) < videoQAAgentMaxSubtitleReturned {
				trimmed = append(trimmed, idx)
				used[idx] = true
			}
		}
		for _, idx := range keptIdxs {
			if !used[idx] && len(trimmed) < videoQAAgentMaxSubtitleReturned {
				trimmed = append(trimmed, idx)
				used[idx] = true
			}
		}
		sort.Ints(trimmed)
		keptIdxs = trimmed
	}

	items := make([]map[string]any, 0, len(keptIdxs))
	usedRunes := 160
	for _, idx := range keptIdxs {
		cue := input.cues[idx]
		cleaned := cue
		cleaned.Text = truncateSemanticRunes(sanitizeQAAgentText(cue.Text, secrets, roots), 200)
		entry := map[string]any{
			"cue_id":    cleaned.ID,
			"start_ms":  cleaned.StartMS,
			"end_ms":    cleaned.EndMS,
			"timestamp": formatQATimestamp(cleaned.StartMS),
			"text":      cleaned.Text,
			"is_match":  matchedIndices[idx],
		}
		entryRaw, _ := json.Marshal(entry)
		entryRunes := utf8.RuneCount(entryRaw) + 2
		if usedRunes+entryRunes > videoQAAgentMaxToolResultRunes && len(items) > 0 {
			break
		}
		usedRunes += entryRunes
		observedCues[cleaned.ID] = cleaned
		items = append(items, entry)
	}

	out := map[string]any{
		"total_cues": len(input.cues),
		"match_count": len(selectedHitIdxs),
		"cues":       items,
	}
	summary := fmt.Sprintf("检索字幕 %d 条", len(selectedHitIdxs))
	if query != "" {
		summary = fmt.Sprintf("检索字幕「%s」命中 %d 条", truncateSemanticRunes(query, 18), len(selectedHitIdxs))
	} else if hasStart || hasEnd {
		summary = fmt.Sprintf("浏览 %s–%s 字幕 %d 条", formatQATimestamp(startMS), formatQATimestamp(endMS), len(selectedHitIdxs))
	}
	return marshalBoundedQAToolJSON(out, secrets, roots), summary, len(selectedHitIdxs)
}

func executeQAListTimelineEvents(
	input *videoQAInputData,
	argsJSON string,
	observedEvents map[int]TimelineEventView,
	secrets []string,
	roots []string,
) (string, string, int) {
	var args struct {
		StartMS        *int64 `json:"start_ms"`
		EndMS          *int64 `json:"end_ms"`
		OnlyHighlights bool   `json:"only_highlights"`
		Limit          int    `json:"limit"`
	}
	_ = json.Unmarshal([]byte(strings.TrimSpace(argsJSON)), &args)

	if input.analysis == nil || len(input.analysis.Events) == 0 {
		out := map[string]any{"events": []any{}, "total_events": 0, "message": "该影片暂无已保存的内容分析时间线"}
		return marshalBoundedQAToolJSON(out, secrets, roots), "无时间线事件", 0
	}

	limit := args.Limit
	if limit <= 0 {
		limit = 16
	}
	if limit > videoQAAgentMaxEventsReturned {
		limit = videoQAAgentMaxEventsReturned
	}

	hasStart := args.StartMS != nil && *args.StartMS >= 0
	hasEnd := args.EndMS != nil && *args.EndMS > 0
	startMS := int64(0)
	endMS := input.durationMS
	if hasStart {
		startMS = *args.StartMS
	}
	if hasEnd {
		endMS = *args.EndMS
	}
	if hasStart && hasEnd && endMS < startMS {
		startMS, endMS = endMS, startMS
	}

	filtered := make([]TimelineEventView, 0, len(input.analysis.Events))
	for _, ev := range input.analysis.Events {
		if args.OnlyHighlights && !ev.IsHighlight {
			continue
		}
		if hasStart && ev.EndMS <= startMS {
			continue
		}
		if hasEnd && ev.StartMS >= endMS {
			continue
		}
		filtered = append(filtered, ev)
	}

	selected := filtered
	if len(filtered) > limit {
		selected = make([]TimelineEventView, 0, limit)
		step := float64(len(filtered)-1) / float64(max(1, limit-1))
		seen := map[int]bool{}
		for k := 0; k < limit; k++ {
			pos := int(float64(k)*step + 0.5)
			if pos >= len(filtered) {
				pos = len(filtered) - 1
			}
			if !seen[pos] {
				seen[pos] = true
				selected = append(selected, filtered[pos])
			}
		}
	}

	items := make([]map[string]any, 0, len(selected))
	usedRunes := 160
	for _, ev := range selected {
		ocr := make([]string, 0, min(len(ev.OCRTexts), 6))
		for i, t := range ev.OCRTexts {
			if i >= 6 {
				break
			}
			ocr = append(ocr, truncateSemanticRunes(sanitizeQAAgentText(t, secrets, roots), 100))
		}
		facts := make([]string, 0, min(len(ev.VisualFacts), 6))
		for i, f := range ev.VisualFacts {
			if i >= 6 {
				break
			}
			facts = append(facts, truncateSemanticRunes(sanitizeQAAgentText(f, secrets, roots), 100))
		}
		entry := map[string]any{
			"event_id":     ev.EventSeq,
			"start_ms":     ev.StartMS,
			"end_ms":       ev.EndMS,
			"timestamp":    formatQATimestamp(ev.StartMS),
			"title":        truncateSemanticRunes(sanitizeQAAgentText(ev.Title, secrets, roots), 80),
			"description":  truncateSemanticRunes(sanitizeQAAgentText(ev.Description, secrets, roots), 200),
			"ocr_texts":    ocr,
			"visual_facts": facts,
			"is_highlight": ev.IsHighlight,
			"importance":   ev.Importance,
		}
		entryRaw, _ := json.Marshal(entry)
		entryRunes := utf8.RuneCount(entryRaw) + 2
		if usedRunes+entryRunes > videoQAAgentMaxToolResultRunes && len(items) > 0 {
			break
		}
		usedRunes += entryRunes
		observedEvents[ev.EventSeq] = ev
		items = append(items, entry)
	}

	out := map[string]any{
		"total_events": len(input.analysis.Events),
		"matched":      len(filtered),
		"events":       items,
	}
	summary := fmt.Sprintf("查阅时间线 %d 幕", len(items))
	if args.OnlyHighlights {
		summary = fmt.Sprintf("查阅高光片段 %d 处", len(items))
	} else if hasStart || hasEnd {
		summary = fmt.Sprintf("查阅 %s–%s 时间线 %d 幕", formatQATimestamp(startMS), formatQATimestamp(endMS), len(items))
	}
	return marshalBoundedQAToolJSON(out, secrets, roots), summary, len(items)
}
