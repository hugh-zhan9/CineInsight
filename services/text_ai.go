package services

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
	"video-master/database"
	"video-master/models"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

const (
	TextAIQueryPurpose       = "query_parse"
	TextAIChapterPurpose     = "chapter_summary"
	AIPurposeContentAnalysis = "content_analysis"
	AIPurposeVisualChapter   = "visual_chapter"
	AIPurposeVideoQA         = "video_qa"
	AIPurposeVideoQAZoom     = "video_qa_zoom"
)

var allAIPurposes = []string{
	TextAIQueryPurpose,
	TextAIChapterPurpose,
	AIPurposeContentAnalysis,
	AIPurposeVisualChapter,
	AIPurposeVideoQA,
	AIPurposeVideoQAZoom,
}

var (
	ErrTextAIDisabled      = errors.New("text_ai_disabled: 此文本用途尚未启用")
	ErrTextAIConfigChanged = errors.New("text_ai_config_changed: 服务配置已变化，请重新核对发送范围")
	ErrTextAIUnavailable   = errors.New("text_ai_unavailable: 请先配置可用的文本模型地址和模型")
	ErrTextAIFailed        = errors.New("text_ai_failed: 文本模型调用失败，请检查服务配置")
)

type TextAIStatus struct {
	QueryEnabled     bool   `json:"query_enabled"`
	SummaryEnabled   bool   `json:"summary_enabled"`
	Available        bool   `json:"available"`
	Provider         string `json:"provider"`
	Model            string `json:"model"`
	ProviderRevision string `json:"provider_revision"`
	SummaryRevision  string `json:"summary_revision"`
	Reason           string `json:"reason"`
}

// TextCompletionOpts 控制 CompleteText 的超时、响应上限与计费安全行为。
// 零值安全：默认开启 json_object、0 次自动重试、按用途套用超时与输入上限。
type TextCompletionOpts struct {
	Timeout          time.Duration
	MaxInputBytes    int
	MaxResponseBytes int64
	DisableJSONMode  bool
	Allow429Retry    bool
}

// VisionCompletionOpts 控制 CompleteVision 的超时、响应上限与计费安全行为。
// 零值安全：默认开启 json_object、0 次自动重试、响应上限 2 MiB。
type VisionCompletionOpts struct {
	Timeout          time.Duration
	MaxResponseBytes int64
	DisableJSONMode  bool
	Allow429Retry    bool
}

type textAIConfig struct {
	db                     *gorm.DB
	vision                 ResolvedEndpointConfig
	text                   ResolvedEndpointConfig
	embedding              ResolvedEndpointConfig
	qualityTier            string
	outputLanguage         string
	queryEnabled           bool
	summaryEnabled         bool
	contentAnalysisEnabled bool
	visualChapterEnabled   bool
	videoQAEnabled         bool
}

func (c textAIConfig) purposeEnabled(purpose string) (bool, bool) {
	switch purpose {
	case TextAIQueryPurpose:
		return c.queryEnabled, true
	case TextAIChapterPurpose:
		return c.summaryEnabled, true
	case AIPurposeContentAnalysis:
		return c.contentAnalysisEnabled, true
	case AIPurposeVisualChapter:
		return c.visualChapterEnabled, true
	case AIPurposeVideoQA:
		return c.videoQAEnabled, true
	case AIPurposeVideoQAZoom:
		return c.videoQAEnabled, true
	default:
		return false, false
	}
}

// purposeDependencyKey 返回每个用途精确依赖的生效配置签名：
// 改 AIVision* 绝不改变纯文本用途的签名，改 AIText* 绝不改变 video_qa_zoom 的签名。
func (c textAIConfig) purposeDependencyKey(purpose string) string {
	lang := NormalizeAIOutputLanguage(c.outputLanguage)
	switch purpose {
	case TextAIQueryPurpose:
		return "q:" + strconv.FormatBool(c.queryEnabled) + ":" + c.text.Fingerprint
	case TextAIChapterPurpose:
		return "c:" + strconv.FormatBool(c.summaryEnabled) + ":" + c.text.Fingerprint + ":" + lang
	case AIPurposeContentAnalysis:
		return "ca:" + strconv.FormatBool(c.contentAnalysisEnabled) + ":" + c.vision.Fingerprint + ":" + c.text.Fingerprint + ":" + c.qualityTier + ":" + lang
	case AIPurposeVisualChapter:
		return "vc:" + strconv.FormatBool(c.visualChapterEnabled) + ":" + c.text.Fingerprint + ":" + lang
	case AIPurposeVideoQA:
		return "qa:" + strconv.FormatBool(c.videoQAEnabled) + ":" + c.text.Fingerprint + ":" + lang
	case AIPurposeVideoQAZoom:
		return "qz:" + strconv.FormatBool(c.videoQAEnabled) + ":" + c.vision.Fingerprint + ":" + lang
	default:
		return ""
	}
}

// TextAIService owns configuration generations, capability routing, and per-purpose grants.
// Configuration cancellation supplements each admitted App operation's lifetime.
type textAIPurposeGrant struct {
	revision   string
	depKey     string
	generation context.Context
	cancel     context.CancelFunc
}

type TextAIService struct {
	mu         sync.Mutex
	client     *http.Client
	loaded     bool
	config     textAIConfig
	grants     map[string]textAIPurposeGrant
	noJSONMode map[string]bool
}

func NewTextAIService() *TextAIService {
	return &TextAIService{
		client: &http.Client{
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
		noJSONMode: map[string]bool{},
	}
}

func loadTextAIConfig(ctx context.Context) (textAIConfig, error) {
	var settings models.Settings
	var dbIdentity *gorm.DB
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		dbIdentity = database.DB
		return db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).First(&settings).Error
	})
	if err != nil {
		return textAIConfig{}, err
	}
	return textAIConfig{
		db:                     dbIdentity,
		vision:                 ResolveCapabilityConfig(&settings, AICapabilityVision),
		text:                   ResolveCapabilityConfig(&settings, AICapabilityText),
		embedding:              ResolveCapabilityConfig(&settings, AICapabilityEmbedding),
		qualityTier:            NormalizeContentAnalysisQualityTier(settings.ContentAnalysisQualityTier),
		outputLanguage:         NormalizeAIOutputLanguage(settings.AIOutputLanguage),
		queryEnabled:           settings.QueryParseEnabled,
		summaryEnabled:         settings.ChapterSummaryEnabled,
		contentAnalysisEnabled: settings.ContentAnalysisEnabled,
		visualChapterEnabled:   settings.VisualChapterEnabled,
		videoQAEnabled:         settings.VideoQAEnabled,
	}, nil
}

// refreshLocked reads one persisted settings snapshot; no network I/O holds mu.
func (s *TextAIService) rotatePurposeLocked(purpose, depKey string) {
	if old, ok := s.grants[purpose]; ok {
		old.cancel()
	}
	if s.grants == nil {
		s.grants = map[string]textAIPurposeGrant{}
	}
	generation, cancel := context.WithCancel(context.Background())
	s.grants[purpose] = textAIPurposeGrant{
		revision:   uuid.NewString(),
		depKey:     depKey,
		generation: generation,
		cancel:     cancel,
	}
}

func (s *TextAIService) refreshLocked(ctx context.Context) error {
	config, err := loadTextAIConfig(ctx)
	if err != nil {
		for _, grant := range s.grants {
			grant.cancel()
		}
		s.grants = nil
		s.loaded = false
		return err
	}
	dbChanged := !s.loaded || s.config.db != config.db
	for _, purpose := range allAIPurposes {
		depKey := config.purposeDependencyKey(purpose)
		existing, ok := s.grants[purpose]
		if dbChanged || !ok || existing.depKey != depKey {
			s.rotatePurposeLocked(purpose, depKey)
		}
	}
	s.config = config
	s.loaded = true
	return nil
}

// Invalidate retires all purpose grants for shutdown, database or shared provider changes.
func (s *TextAIService) Invalidate() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, grant := range s.grants {
		grant.cancel()
	}
	s.grants = nil
	s.loaded = false
}

// InvalidatePurpose retires one purpose grant while preserving all other independent grants.
func (s *TextAIService) InvalidatePurpose(purpose string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if grant, ok := s.grants[purpose]; ok {
		grant.cancel()
		delete(s.grants, purpose)
	}
}

// Status 保持既有 TextAIStatus 契约 100% 不变（只读设置与环境，零网络探测）。
func (s *TextAIService) Status(ctx context.Context) (*TextAIStatus, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.refreshLocked(ctx); err != nil {
		return nil, err
	}
	result := &TextAIStatus{
		QueryEnabled:     s.config.queryEnabled,
		SummaryEnabled:   s.config.summaryEnabled,
		Model:            s.config.text.Model,
		ProviderRevision: s.grants[TextAIQueryPurpose].revision,
		SummaryRevision:  s.grants[TextAIChapterPurpose].revision,
	}
	_, provider, err := resolvedEndpointURL(s.config.text)
	if err != nil {
		result.Reason = "请先在 AI 设置中填写接口地址与模型"
		return result, nil
	}
	result.Provider = provider
	result.Available = true
	return result, nil
}

// RoutingStatus 返回三能力槽位可用状态及全部 6 个用途的授权开关与代次（零网络探测，不返回 API Key）。
func (s *TextAIService) RoutingStatus(ctx context.Context) (*AIRoutingStatus, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.refreshLocked(ctx); err != nil {
		return nil, err
	}
	purposes := make(map[string]AIPurposeStatus, len(allAIPurposes))
	for _, purpose := range allAIPurposes {
		enabled, _ := s.config.purposeEnabled(purpose)
		purposes[purpose] = AIPurposeStatus{
			Enabled:  enabled,
			Revision: s.grants[purpose].revision,
		}
	}
	return &AIRoutingStatus{
		Vision:         slotStatusFromResolved(s.config.vision),
		Text:           slotStatusFromResolved(s.config.text),
		Embedding:      slotStatusFromResolved(s.config.embedding),
		OutputLanguage: NormalizeAIOutputLanguage(s.config.outputLanguage),
		Purposes:       purposes,
	}, nil
}

// ResolveCapability 读取当前设置并返回指定能力槽位的生效端点（供打标与语义索引复用）。
func (s *TextAIService) ResolveCapability(ctx context.Context, slot AICapabilitySlot) (ResolvedEndpointConfig, error) {
	if !isValidAICapabilitySlot(slot) {
		return ResolvedEndpointConfig{}, ErrLibraryQueryInvalid
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.refreshLocked(ctx); err != nil {
		return ResolvedEndpointConfig{}, err
	}
	var resolved ResolvedEndpointConfig
	switch slot {
	case AICapabilityVision:
		resolved = s.config.vision
	case AICapabilityText:
		resolved = s.config.text
	case AICapabilityEmbedding:
		resolved = s.config.embedding
	}
	if _, _, err := resolvedEndpointURL(resolved); err != nil {
		return ResolvedEndpointConfig{}, ErrTextAIUnavailable
	}
	return resolved, nil
}

// ProbeCapability 执行显式连通性探测（代理至 ProbeAICapabilityConnection）。
func (s *TextAIService) ProbeCapability(ctx context.Context, input AIConnectionProbeInput) AIConnectionProbeResult {
	return ProbeAICapabilityConnection(ctx, input)
}

func (s *TextAIService) validateLocked(purpose, revision string) error {
	enabled, known := s.config.purposeEnabled(purpose)
	if !known {
		return ErrLibraryQueryInvalid
	}
	if !enabled {
		return ErrTextAIDisabled
	}
	if revision == "" || revision != s.grants[purpose].revision {
		return ErrTextAIConfigChanged
	}
	switch purpose {
	case TextAIQueryPurpose, TextAIChapterPurpose, AIPurposeVisualChapter, AIPurposeVideoQA:
		_, _, err := resolvedEndpointURL(s.config.text)
		return err
	case AIPurposeVideoQAZoom:
		_, _, err := resolvedEndpointURL(s.config.vision)
		return err
	case AIPurposeContentAnalysis:
		if _, _, err := resolvedEndpointURL(s.config.vision); err != nil {
			return err
		}
		_, _, err := resolvedEndpointURL(s.config.text)
		return err
	default:
		return ErrLibraryQueryInvalid
	}
}

func (s *TextAIService) Validate(ctx context.Context, purpose, revision string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.refreshLocked(ctx); err != nil {
		return err
	}
	return s.validateLocked(purpose, revision)
}

// Complete sends only the caller's explicitly reviewed text and a fixed-purpose
// instruction. It has no tools, follows no redirects and never retries.
func (s *TextAIService) Complete(owner context.Context, purpose, revision, instruction, text string) (string, error) {
	if purpose != TextAIQueryPurpose && purpose != TextAIChapterPurpose {
		return "", ErrLibraryQueryInvalid
	}
	return s.CompleteText(owner, purpose, revision, instruction, text, TextCompletionOpts{})
}

const (
	textAIMaxTimeout                = 90 * time.Second
	textAIContentAnalysisMaxTimeout = 300 * time.Second
	textAIDefaultRespBytes          = 1024 * 1024
	textAIMaxRespBytes              = 2 * 1024 * 1024
	textAIMax429Retries             = 2
	textAIMaxRetryAfter             = 15 * time.Second
)

// CompleteText 使用 effectiveText 槽位执行纯文本请求；交互用途严格 0 次自动重试。
func (s *TextAIService) CompleteText(owner context.Context, purpose, revision, instruction, userContent string, opts TextCompletionOpts) (string, error) {
	var defaultTimeout time.Duration
	maxTimeout := textAIMaxTimeout
	var defaultMaxBytes int
	var defaultRespBytes int64 = textAIDefaultRespBytes
	switch purpose {
	case TextAIQueryPurpose:
		if utf8.RuneCountInString(userContent) > 500 {
			return "", ErrLibraryQueryInvalid
		}
		defaultTimeout = 20 * time.Second
		defaultMaxBytes = 4096
	case TextAIChapterPurpose, AIPurposeVisualChapter:
		defaultTimeout = 60 * time.Second
		defaultMaxBytes = 256 * 1024
	case AIPurposeVideoQA:
		defaultTimeout = 45 * time.Second
		defaultMaxBytes = 128 * 1024
	case AIPurposeContentAnalysis:
		defaultTimeout = textAIContentAnalysisMaxTimeout
		maxTimeout = textAIContentAnalysisMaxTimeout
		defaultMaxBytes = 256 * 1024
		defaultRespBytes = textAIMaxRespBytes
	default:
		return "", ErrLibraryQueryInvalid
	}
	maxInputBytes := opts.MaxInputBytes
	if maxInputBytes <= 0 || maxInputBytes > defaultMaxBytes {
		maxInputBytes = defaultMaxBytes
	}
	if len(userContent) > maxInputBytes {
		return "", ErrLibraryQueryInvalid
	}
	timeout := clampDuration(opts.Timeout, defaultTimeout, maxTimeout)
	maxRespBytes := clampRespBytes(opts.MaxResponseBytes, defaultRespBytes, textAIMaxRespBytes)
	// 仅批量内容分析允许可选 429 退避，交互式文本用途强制 0 重试。
	allow429Retry := opts.Allow429Retry && purpose == AIPurposeContentAnalysis

	return s.executeChatCompletion(owner, purpose, revision, AICapabilityText, instruction, func(model, sysInstruction string, useJSON bool) map[string]any {
		body := map[string]any{
			"model": model,
			"messages": []map[string]string{
				{"role": "system", "content": sysInstruction},
				{"role": "user", "content": userContent},
			},
		}
		if useJSON {
			body["response_format"] = map[string]string{"type": "json_object"}
		}
		return body
	}, timeout, maxRespBytes, opts.DisableJSONMode, allow429Retry)
}

// CompleteVision 使用 effectiveVision 槽位执行多模态请求（content_analysis 或 video_qa_zoom）。
func (s *TextAIService) CompleteVision(owner context.Context, purpose, revision, instruction string, userParts []map[string]any, opts VisionCompletionOpts) (string, error) {
	if len(userParts) == 0 {
		return "", ErrLibraryQueryInvalid
	}
	var defaultTimeout time.Duration
	maxTimeout := textAIMaxTimeout
	switch purpose {
	case AIPurposeContentAnalysis:
		defaultTimeout = textAIContentAnalysisMaxTimeout
		maxTimeout = textAIContentAnalysisMaxTimeout
	case AIPurposeVideoQAZoom:
		defaultTimeout = 60 * time.Second
	default:
		return "", ErrLibraryQueryInvalid
	}
	timeout := clampDuration(opts.Timeout, defaultTimeout, maxTimeout)
	maxRespBytes := clampRespBytes(opts.MaxResponseBytes, textAIMaxRespBytes, textAIMaxRespBytes)
	allow429Retry := opts.Allow429Retry && purpose == AIPurposeContentAnalysis

	return s.executeChatCompletion(owner, purpose, revision, AICapabilityVision, instruction, func(model, sysInstruction string, useJSON bool) map[string]any {
		body := map[string]any{
			"model": model,
			"messages": []map[string]any{
				{"role": "system", "content": sysInstruction},
				{"role": "user", "content": userParts},
			},
		}
		if useJSON {
			body["response_format"] = map[string]string{"type": "json_object"}
		}
		return body
	}, timeout, maxRespBytes, opts.DisableJSONMode, allow429Retry)
}

func (s *TextAIService) executeChatCompletion(
	owner context.Context,
	purpose, revision string,
	slot AICapabilitySlot,
	instruction string,
	buildBody func(model, sysInstruction string, useJSON bool) map[string]any,
	timeout time.Duration,
	maxRespBytes int64,
	disableJSONMode bool,
	allow429Retry bool,
) (string, error) {
	ctx, cancel := context.WithTimeout(owner, timeout)
	defer cancel()

	s.mu.Lock()
	if err := s.refreshLocked(ctx); err != nil {
		s.mu.Unlock()
		return "", err
	}
	if err := s.validateLocked(purpose, revision); err != nil {
		s.mu.Unlock()
		return "", err
	}
	var resolved ResolvedEndpointConfig
	if slot == AICapabilityVision {
		resolved = s.config.vision
	} else {
		resolved = s.config.text
	}
	outputLang := NormalizeAIOutputLanguage(s.config.outputLanguage)
	generation := s.grants[purpose].generation
	useJSON := !disableJSONMode && !s.noJSONMode[resolved.Fingerprint]
	stop := context.AfterFunc(generation, cancel)
	s.mu.Unlock()
	defer stop()

	effectiveInstruction := instruction
	if purpose != TextAIQueryPurpose {
		effectiveInstruction = strings.TrimSpace(instruction) + "\n\n" + AIOutputLanguageDirective(outputLang)
	}

	if generation.Err() != nil {
		return "", ErrTextAIConfigChanged
	}
	endpoint, _, err := resolvedEndpointURL(resolved)
	if err != nil {
		return "", err
	}

	jsonFallbackAttempted := false
	retries := 0
	for {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		if generation.Err() != nil {
			return "", ErrTextAIConfigChanged
		}
		payload, marshalErr := json.Marshal(buildBody(resolved.Model, effectiveInstruction, useJSON))
		if marshalErr != nil {
			return "", ErrTextAIOutput
		}
		request, reqErr := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
		if reqErr != nil {
			return "", ErrTextAIUnavailable
		}
		request.Header.Set("Content-Type", "application/json")
		if resolved.APIKey != "" {
			request.Header.Set("Authorization", "Bearer "+resolved.APIKey)
		}

		response, doErr := s.client.Do(request)
		if doErr != nil {
			if ctx.Err() != nil {
				return "", ctx.Err()
			}
			return "", ErrTextAIFailed
		}
		raw, readErr := io.ReadAll(io.LimitReader(response.Body, maxRespBytes+1))
		_ = response.Body.Close()
		if readErr != nil {
			if ctx.Err() != nil {
				return "", ctx.Err()
			}
			return "", ErrTextAIFailed
		}

		// 部分兼容网关不支持 response_format=json_object：HTTP 400 且提示 response_format 时
		// 记入进程内存表并无计费降级重试一次。
		if response.StatusCode == http.StatusBadRequest && useJSON && !jsonFallbackAttempted &&
			strings.Contains(strings.ToLower(string(raw)), "response_format") {
			s.mu.Lock()
			if s.noJSONMode == nil {
				s.noJSONMode = map[string]bool{}
			}
			s.noJSONMode[resolved.Fingerprint] = true
			s.mu.Unlock()
			useJSON = false
			jsonFallbackAttempted = true
			if err := s.Validate(ctx, purpose, revision); err != nil {
				return "", err
			}
			continue
		}

		// 仅明确未扣费的 HTTP 429 且调用方显式 opt-in 时做有界退避重试。
		if response.StatusCode == http.StatusTooManyRequests && allow429Retry && retries < textAIMax429Retries {
			retries++
			wait := retryAfterDelay(response.Header.Get("Retry-After"), retries)
			timer := time.NewTimer(wait)
			select {
			case <-ctx.Done():
				timer.Stop()
				return "", ctx.Err()
			case <-timer.C:
			}
			if err := s.Validate(ctx, purpose, revision); err != nil {
				return "", err
			}
			continue
		}

		if response.StatusCode < 200 || response.StatusCode >= 300 {
			return "", ErrTextAIFailed
		}
		if int64(len(raw)) > maxRespBytes {
			return "", ErrTextAIOutput
		}
		var envelope struct {
			Choices []struct {
				FinishReason string `json:"finish_reason"`
				Message      struct {
					Content      string            `json:"content"`
					ToolCalls    []json.RawMessage `json:"tool_calls"`
					FunctionCall json.RawMessage   `json:"function_call"`
				} `json:"message"`
			} `json:"choices"`
		}
		if json.Unmarshal(raw, &envelope) != nil || len(envelope.Choices) != 1 {
			return "", ErrTextAIOutput
		}
		choice := envelope.Choices[0]
		if choice.FinishReason != "" && choice.FinishReason != "stop" ||
			strings.TrimSpace(choice.Message.Content) == "" ||
			len(choice.Message.ToolCalls) != 0 ||
			(len(choice.Message.FunctionCall) != 0 && string(choice.Message.FunctionCall) != "null") {
			return "", ErrTextAIOutput
		}
		if err := ctx.Err(); err != nil {
			return "", err
		}
		if err := s.Validate(ctx, purpose, revision); err != nil {
			return "", err
		}
		return choice.Message.Content, nil
	}
}

func clampDuration(requested, fallback, ceiling time.Duration) time.Duration {
	if requested <= 0 {
		return fallback
	}
	if requested > ceiling {
		return ceiling
	}
	return requested
}

func clampRespBytes(requested, fallback, ceiling int64) int64 {
	if requested <= 0 {
		return fallback
	}
	if requested > ceiling {
		return ceiling
	}
	return requested
}

func retryAfterDelay(header string, attempt int) time.Duration {
	if secs, err := strconv.Atoi(strings.TrimSpace(header)); err == nil && secs > 0 {
		d := time.Duration(secs) * time.Second
		if d > textAIMaxRetryAfter {
			return textAIMaxRetryAfter
		}
		return d
	}
	if attempt == 1 {
		return 2 * time.Second
	}
	return 6 * time.Second
}

// CommitPurpose keeps a purpose grant current through a bounded local commit.
// The callback must not call TextAI methods or make model requests.
func (s *TextAIService) CommitPurpose(ctx context.Context, purpose, revision string, commit func() error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := ctx.Err(); err != nil {
		return err
	}
	if err := s.refreshLocked(ctx); err != nil {
		return err
	}
	if err := s.validateLocked(purpose, revision); err != nil {
		return err
	}
	return commit()
}
