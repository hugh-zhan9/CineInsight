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
	ErrTextAIDisabled         = errors.New("text_ai_disabled: 此文本用途尚未启用")
	ErrTextAIConfigChanged    = errors.New("text_ai_config_changed: 服务配置已变化，请重新核对发送范围")
	ErrTextAIUnavailable      = errors.New("text_ai_unavailable: 请先配置可用的文本模型地址和模型")
	ErrTextAIFailed           = errors.New("text_ai_failed: 文本模型调用失败，请检查服务配置")
	ErrTextAIToolsUnsupported = errors.New("text_ai_tools_unsupported: 模型接口不支持原生工具调用")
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
	mu          sync.Mutex
	client      *http.Client
	loaded      bool
	config      textAIConfig
	grants      map[string]textAIPurposeGrant
	noJSONMode  map[string]bool
	noToolsMode map[string]bool
}

func NewTextAIService() *TextAIService {
	return &TextAIService{
		client: &http.Client{
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
		},
		noJSONMode:  map[string]bool{},
		noToolsMode: map[string]bool{},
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
	s.noToolsMode = map[string]bool{}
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

// TextAIToolDefinition 描述 OpenAI 兼容的原生 function tool 声明。
type TextAIToolDefinition struct {
	Type     string                `json:"type"`
	Function TextAIToolFunctionDef `json:"function"`
}

type TextAIToolFunctionDef struct {
	Name        string         `json:"name"`
	Description string         `json:"description,omitempty"`
	Parameters  map[string]any `json:"parameters,omitempty"`
}

type TextAIToolCallFunction struct {
	Name      string `json:"name"`
	Arguments string `json:"arguments"`
}

type TextAIToolCall struct {
	ID       string                 `json:"id"`
	Type     string                 `json:"type"`
	Function TextAIToolCallFunction `json:"function"`
}

// TextAIAgentMessage 表示多轮 Agent 对话中的单条消息（user / assistant / tool）。
// ContentParts 仅在经视觉用途授权且 Slot == AICapabilityVision 时允许非空。
type TextAIAgentMessage struct {
	Role         string           `json:"role"`
	Content      string           `json:"content,omitempty"`
	ContentParts []map[string]any `json:"-"`
	ToolCalls    []TextAIToolCall `json:"tool_calls,omitempty"`
	ToolCallID   string           `json:"tool_call_id,omitempty"`
	Name         string           `json:"name,omitempty"`
}

// AgentTurnOpts 控制 CompleteAgentTurn 的能力槽位、超时、体量与工具调用选项。
type AgentTurnOpts struct {
	Slot             AICapabilitySlot
	Timeout          time.Duration
	MaxInputBytes    int
	MaxResponseBytes int64
	DisableJSONMode  bool
	ToolChoice       string
}

type TextAIAgentTurnResult struct {
	Content      string
	ToolCalls    []TextAIToolCall
	FinishReason string
	Model        string
}

const (
	textAIAgentDefaultTextInputBytes   = 192 * 1024
	textAIAgentMaxTextInputBytes       = 256 * 1024
	textAIAgentDefaultVisionInputBytes = 8 * 1024 * 1024
	textAIAgentMaxVisionInputBytes     = 12 * 1024 * 1024
)

func redactSecretsFromString(s string, secrets []string) string {
	if s == "" || len(secrets) == 0 {
		return s
	}
	out := s
	for _, secret := range secrets {
		if secret != "" {
			out = strings.ReplaceAll(out, secret, "[redacted-secret]")
		}
	}
	return out
}

func serializeAgentMessage(msg TextAIAgentMessage, secrets []string) map[string]any {
	out := map[string]any{
		"role": msg.Role,
	}
	if len(msg.ContentParts) > 0 {
		parts := make([]map[string]any, 0, len(msg.ContentParts))
		for _, p := range msg.ContentParts {
			cloned := make(map[string]any, len(p))
			for k, v := range p {
				if k == "text" {
					if str, ok := v.(string); ok {
						cloned[k] = redactSecretsFromString(str, secrets)
						continue
					}
				}
				cloned[k] = v
			}
			parts = append(parts, cloned)
		}
		out["content"] = parts
	} else if msg.Role == "assistant" && len(msg.ToolCalls) > 0 {
		if msg.Content != "" {
			out["content"] = redactSecretsFromString(msg.Content, secrets)
		}
	} else {
		out["content"] = redactSecretsFromString(msg.Content, secrets)
	}
	if len(msg.ToolCalls) > 0 {
		calls := make([]TextAIToolCall, len(msg.ToolCalls))
		for i, c := range msg.ToolCalls {
			calls[i] = TextAIToolCall{
				ID:   c.ID,
				Type: c.Type,
				Function: TextAIToolCallFunction{
					Name:      c.Function.Name,
					Arguments: redactSecretsFromString(c.Function.Arguments, secrets),
				},
			}
		}
		out["tool_calls"] = calls
	}
	if msg.ToolCallID != "" {
		out["tool_call_id"] = msg.ToolCallID
	}
	if msg.Name != "" {
		out["name"] = msg.Name
	}
	return out
}

func extractAgentMessageContent(raw json.RawMessage) string {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
		return ""
	}
	var asString string
	if json.Unmarshal(trimmed, &asString) == nil {
		return asString
	}
	var parts []struct {
		Type string `json:"type"`
		Text string `json:"text"`
	}
	if json.Unmarshal(trimmed, &parts) == nil {
		var b strings.Builder
		for _, p := range parts {
			if p.Text != "" {
				if b.Len() > 0 {
					b.WriteByte('\n')
				}
				b.WriteString(p.Text)
			}
		}
		return b.String()
	}
	return ""
}

// CompleteAgentTurn 执行单轮多轮对话 + 可选原生 OpenAI tools 调用。
// 遵循按用途授权、禁用重定向、响应体硬上限、密钥脱敏与统一输出语言指令；交互用途严格 0 次 429 自动重试。
func (s *TextAIService) CompleteAgentTurn(
	owner context.Context,
	purpose, revision, instruction string,
	messages []TextAIAgentMessage,
	tools []TextAIToolDefinition,
	opts AgentTurnOpts,
) (*TextAIAgentTurnResult, error) {
	if len(messages) == 0 {
		return nil, ErrLibraryQueryInvalid
	}
	slot := opts.Slot
	if slot == "" {
		slot = AICapabilityText
	}
	var (
		defaultTimeout   time.Duration
		defaultMaxInput  int
		ceilingMaxInput  int
		defaultRespBytes int64
	)
	switch slot {
	case AICapabilityText:
		if purpose != AIPurposeVideoQA {
			return nil, ErrLibraryQueryInvalid
		}
		for _, msg := range messages {
			if len(msg.ContentParts) > 0 {
				return nil, ErrLibraryQueryInvalid
			}
		}
		defaultTimeout = 45 * time.Second
		defaultMaxInput = textAIAgentDefaultTextInputBytes
		ceilingMaxInput = textAIAgentMaxTextInputBytes
		defaultRespBytes = textAIDefaultRespBytes
	case AICapabilityVision:
		if purpose != AIPurposeVideoQAZoom {
			return nil, ErrLibraryQueryInvalid
		}
		defaultTimeout = 60 * time.Second
		defaultMaxInput = textAIAgentDefaultVisionInputBytes
		ceilingMaxInput = textAIAgentMaxVisionInputBytes
		defaultRespBytes = textAIMaxRespBytes
	default:
		return nil, ErrLibraryQueryInvalid
	}

	maxInputBytes := opts.MaxInputBytes
	if maxInputBytes <= 0 || maxInputBytes > ceilingMaxInput {
		maxInputBytes = defaultMaxInput
	}
	timeout := clampDuration(opts.Timeout, defaultTimeout, textAIMaxTimeout)
	maxRespBytes := clampRespBytes(opts.MaxResponseBytes, defaultRespBytes, textAIMaxRespBytes)

	ctx, cancel := context.WithTimeout(owner, timeout)
	defer cancel()

	s.mu.Lock()
	if err := s.refreshLocked(ctx); err != nil {
		s.mu.Unlock()
		return nil, err
	}
	if err := s.validateLocked(purpose, revision); err != nil {
		s.mu.Unlock()
		return nil, err
	}
	var resolved ResolvedEndpointConfig
	if slot == AICapabilityVision {
		resolved = s.config.vision
	} else {
		resolved = s.config.text
	}
	secrets := make([]string, 0, 3)
	for _, k := range []string{resolved.APIKey, s.config.text.APIKey, s.config.vision.APIKey} {
		k = strings.TrimSpace(k)
		if k == "" {
			continue
		}
		dup := false
		for _, prev := range secrets {
			if prev == k {
				dup = true
				break
			}
		}
		if !dup {
			secrets = append(secrets, k)
		}
	}
	outputLang := NormalizeAIOutputLanguage(s.config.outputLanguage)
	generation := s.grants[purpose].generation
	toolsUnsupportedCached := len(tools) > 0 && s.noToolsMode[resolved.Fingerprint]
	useJSON := len(tools) == 0 && !opts.DisableJSONMode && !s.noJSONMode[resolved.Fingerprint]
	stop := context.AfterFunc(generation, cancel)
	s.mu.Unlock()
	defer stop()

	if toolsUnsupportedCached {
		return nil, ErrTextAIToolsUnsupported
	}
	if generation.Err() != nil {
		return nil, ErrTextAIConfigChanged
	}
	endpoint, _, err := resolvedEndpointURL(resolved)
	if err != nil {
		return nil, err
	}

	effectiveInstruction := redactSecretsFromString(
		strings.TrimSpace(instruction)+"\n\n"+AIOutputLanguageDirective(outputLang),
		secrets,
	)

	serializedMessages := make([]map[string]any, 0, 1+len(messages))
	defer clear(serializedMessages)
	serializedMessages = append(serializedMessages, map[string]any{
		"role":    "system",
		"content": effectiveInstruction,
	})
	for _, msg := range messages {
		serializedMessages = append(serializedMessages, serializeAgentMessage(msg, secrets))
	}

	jsonFallbackAttempted := false
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if generation.Err() != nil {
			return nil, ErrTextAIConfigChanged
		}
		body := map[string]any{
			"model":    resolved.Model,
			"messages": serializedMessages,
		}
		if len(tools) > 0 {
			body["tools"] = tools
			choice := strings.TrimSpace(opts.ToolChoice)
			if choice == "" {
				choice = "auto"
			}
			body["tool_choice"] = choice
		} else if useJSON {
			body["response_format"] = map[string]string{"type": "json_object"}
		}

		payload, marshalErr := json.Marshal(body)
		if marshalErr != nil {
			return nil, ErrTextAIOutput
		}
		if len(payload) > maxInputBytes {
			clear(payload)
			return nil, ErrLibraryQueryInvalid
		}

		request, reqErr := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
		if reqErr != nil {
			clear(payload)
			return nil, ErrTextAIUnavailable
		}
		request.Header.Set("Content-Type", "application/json")
		if resolved.APIKey != "" {
			request.Header.Set("Authorization", "Bearer "+resolved.APIKey)
		}

		response, doErr := s.client.Do(request)
		clear(payload)
		if doErr != nil {
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			return nil, ErrTextAIFailed
		}
		raw, readErr := io.ReadAll(io.LimitReader(response.Body, maxRespBytes+1))
		_ = response.Body.Close()
		if readErr != nil {
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			return nil, ErrTextAIFailed
		}

		// 上游不支持原生 tools 参数（HTTP 400/422/501）时记录缓存并返回明确降级信号。
		if len(tools) > 0 && (response.StatusCode == http.StatusBadRequest ||
			response.StatusCode == http.StatusUnprocessableEntity ||
			response.StatusCode == http.StatusNotImplemented) {
			s.mu.Lock()
			if s.noToolsMode == nil {
				s.noToolsMode = map[string]bool{}
			}
			s.noToolsMode[resolved.Fingerprint] = true
			s.mu.Unlock()
			return nil, ErrTextAIToolsUnsupported
		}

		if len(tools) == 0 && response.StatusCode == http.StatusBadRequest && useJSON && !jsonFallbackAttempted &&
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
				return nil, err
			}
			continue
		}

		if response.StatusCode < 200 || response.StatusCode >= 300 {
			return nil, ErrTextAIFailed
		}
		if int64(len(raw)) > maxRespBytes {
			return nil, ErrTextAIOutput
		}

		var envelope struct {
			Choices []struct {
				FinishReason string `json:"finish_reason"`
				Message      struct {
					Content   json.RawMessage  `json:"content"`
					ToolCalls []TextAIToolCall `json:"tool_calls"`
				} `json:"message"`
			} `json:"choices"`
		}
		if json.Unmarshal(raw, &envelope) != nil || len(envelope.Choices) != 1 {
			return nil, ErrTextAIOutput
		}
		choice := envelope.Choices[0]
		content := extractAgentMessageContent(choice.Message.Content)

		validCalls := make([]TextAIToolCall, 0, len(choice.Message.ToolCalls))
		for i, call := range choice.Message.ToolCalls {
			name := strings.TrimSpace(call.Function.Name)
			if name == "" {
				continue
			}
			id := strings.TrimSpace(call.ID)
			if id == "" {
				id = "call_" + strconv.Itoa(i+1)
			}
			callType := strings.TrimSpace(call.Type)
			if callType == "" {
				callType = "function"
			}
			validCalls = append(validCalls, TextAIToolCall{
				ID:   id,
				Type: callType,
				Function: TextAIToolCallFunction{
					Name:      name,
					Arguments: call.Function.Arguments,
				},
			})
		}

		if len(validCalls) == 0 {
			if (choice.FinishReason != "" && choice.FinishReason != "stop") || strings.TrimSpace(content) == "" {
				return nil, ErrTextAIOutput
			}
		} else if len(tools) == 0 {
			return nil, ErrTextAIOutput
		}

		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if err := s.Validate(ctx, purpose, revision); err != nil {
			return nil, err
		}
		return &TextAIAgentTurnResult{
			Content:      content,
			ToolCalls:    validCalls,
			FinishReason: choice.FinishReason,
			Model:        resolved.Model,
		}, nil
	}
}
