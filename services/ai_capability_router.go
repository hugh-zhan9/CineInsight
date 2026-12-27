package services

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// AICapabilitySlot 区分三类外部 OpenAI 兼容模型能力，各自可独立覆盖或留空继承默认网关。
type AICapabilitySlot string

const (
	AICapabilityVision    AICapabilitySlot = "vision"
	AICapabilityText      AICapabilitySlot = "text"
	AICapabilityEmbedding AICapabilitySlot = "embedding"

	envAIVisionBaseURL    = "AI_VISION_BASE_URL"
	envAIVisionAPIKey     = "AI_VISION_API_KEY"
	envAIVisionModel      = "AI_VISION_MODEL"
	envAITextBaseURL      = "AI_TEXT_BASE_URL"
	envAITextAPIKey       = "AI_TEXT_API_KEY"
	envAITextModel        = "AI_TEXT_MODEL"
	envAIEmbeddingBaseURL = "AI_EMBEDDING_BASE_URL"
	envAIEmbeddingAPIKey  = "AI_EMBEDDING_API_KEY"
	envAIEmbeddingModel   = "AI_EMBEDDING_MODEL"

	aiCapabilityProbeResponseLimit = 256 * 1024
)

// ResolvedEndpointConfig 是某能力槽位解析后的生效端点配置。
// APIKey 仅驻留内存，绝不写日志、JSON 响应、事件或错误文案。
type ResolvedEndpointConfig struct {
	Slot                 AICapabilitySlot
	BaseURL              string
	APIKey               string
	Model                string
	InheritedFromDefault bool
	Fingerprint          string
}

type AIRoutingStatus struct {
	Vision         AICapabilitySlotStatus     `json:"vision"`
	Text           AICapabilitySlotStatus     `json:"text"`
	Embedding      AICapabilitySlotStatus     `json:"embedding"`
	OutputLanguage string                     `json:"output_language"`
	Purposes       map[string]AIPurposeStatus `json:"purposes"`
}

type AICapabilitySlotStatus struct {
	Slot                 AICapabilitySlot `json:"slot"`
	Available            bool             `json:"available"`
	Provider             string           `json:"provider"`
	Model                string           `json:"model"`
	InheritedFromDefault bool             `json:"inherited_from_default"`
	Reason               string           `json:"reason"`
}

type AIPurposeStatus struct {
	Enabled  bool   `json:"enabled"`
	Revision string `json:"revision"`
}

type AIConnectionProbeInput struct {
	Slot        AICapabilitySlot `json:"slot"`
	BaseURL     string           `json:"base_url"`
	APIKey      string           `json:"api_key"`
	Model       string           `json:"model"`
	CheckVision bool             `json:"check_vision"`
}

type AIConnectionProbeResult struct {
	OK        bool             `json:"ok"`
	Slot      AICapabilitySlot `json:"slot"`
	Provider  string           `json:"provider"`
	Model     string           `json:"model"`
	LatencyMS int64            `json:"latency_ms"`
	Dimension int              `json:"dimension,omitempty"`
	Reply     string           `json:"reply,omitempty"`
	Message   string           `json:"message"`
}

// NormalizeContentAnalysisQualityTier 将质量档位归一到合法集合；零值或未知值归为 balanced。
func NormalizeContentAnalysisQualityTier(value string) string {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case models.ContentAnalysisTierEconomy:
		return models.ContentAnalysisTierEconomy
	case models.ContentAnalysisTierDetailed:
		return models.ContentAnalysisTierDetailed
	default:
		return models.ContentAnalysisTierBalanced
	}
}

// NormalizeAIOutputLanguage 将 AI 产物目标语言归一到合法集合；零值或未知值默认归为简体中文（zh-CN）。
func NormalizeAIOutputLanguage(value string) string {
	switch strings.ToLower(strings.ReplaceAll(strings.TrimSpace(value), "_", "-")) {
	case "zh-tw", "zh-hk", "zh-mo", "zh-hant":
		return models.AIOutputLanguageZhTW
	case "en", "en-us", "en-gb":
		return models.AIOutputLanguageEn
	case "ja", "ja-jp", "jp":
		return models.AIOutputLanguageJa
	case "ko", "ko-kr", "kr":
		return models.AIOutputLanguageKo
	default:
		return models.AIOutputLanguageZhCN
	}
}

// AIOutputLanguageLabel 返回目标语言的可读名称，供提示词与披露说明使用。
func AIOutputLanguageLabel(value string) string {
	switch NormalizeAIOutputLanguage(value) {
	case models.AIOutputLanguageZhTW:
		return "繁體中文"
	case models.AIOutputLanguageEn:
		return "English"
	case models.AIOutputLanguageJa:
		return "日本語"
	case models.AIOutputLanguageKo:
		return "한국어"
	default:
		return "简体中文"
	}
}

// AIOutputLanguageDirective 返回追加至系统提示词的统一输出语言约束（保留原始屏幕 OCR 与已命中的闭集标签原名）。
func AIOutputLanguageDirective(value string) string {
	switch NormalizeAIOutputLanguage(value) {
	case models.AIOutputLanguageZhTW:
		return "輸出語言要求：所有生成的自然語言文字（摘要、標題、描述、看點、章節、回答、分析依據及新建標籤詞；畫面原始外文 OCR 與命中既有閉集標籤原名除外）必須統一使用繁體中文。"
	case models.AIOutputLanguageEn:
		return "Output Language Requirement: All generated natural-language text (summaries, titles, descriptions, highlights, chapters, answers, reasoning, and newly suggested tag labels; excluding verbatim on-screen OCR text and matched closed-vocabulary tag names) MUST be written in English."
	case models.AIOutputLanguageJa:
		return "出力言語要件：生成するすべての自然言語テキスト（要約、タイトル、説明、見どころ、チャプター、回答、根拠、および新規提案タグ名。画面上の原文OCRおよび既存タグライブラリの完全一致名を除く）は必ず日本語で記述してください。"
	case models.AIOutputLanguageKo:
		return "출력 언어 요구사항: 생성되는 모든 자연어 텍스트(요약, 제목, 설명, 하이라이트, 챕터, 답변, 근거 및 신규 제안 태그명; 화면 원본 OCR 및 기존 태그 라이브러리의 일치 항목 제외)는 반드시 한국어로 작성해야 합니다."
	default:
		return "输出语言要求：所有生成的自然语言文本（摘要、标题、描述、看点、章节、回答、分析依据及新建标签词；画面原始外文 OCR 与命中已有闭集标签原名除外）必须统一使用简体中文。"
	}
}

func settingOrEnvValue(settingValue, envKey string) string {
	if value := strings.TrimSpace(settingValue); value != "" {
		return value
	}
	return strings.TrimSpace(os.Getenv(envKey))
}

func trimBaseURL(raw string) string {
	return strings.TrimRight(strings.TrimSpace(raw), "/")
}

// normalizedEndpointOrigin 返回规范化后的 scheme://host（小写、归一化默认端口），
// 用于跨主机 API Key 隔离比对。解析失败或非 http(s) 时返回空串。
func normalizedEndpointOrigin(rawURL string) string {
	trimmed := strings.TrimSpace(rawURL)
	if trimmed == "" {
		return ""
	}
	parsed, err := url.Parse(trimmed)
	if err != nil || parsed.Host == "" {
		return ""
	}
	scheme := strings.ToLower(parsed.Scheme)
	if scheme != "http" && scheme != "https" {
		return ""
	}
	host := strings.ToLower(parsed.Hostname())
	if host == "" {
		return ""
	}
	port := parsed.Port()
	if (scheme == "http" && port == "80") || (scheme == "https" && port == "443") {
		port = ""
	}
	if port != "" {
		return scheme + "://" + net.JoinHostPort(host, port)
	}
	if strings.Contains(host, ":") {
		return scheme + "://[" + host + "]"
	}
	return scheme + "://" + host
}

func sameEndpointHost(leftURL, rightURL string) bool {
	left := normalizedEndpointOrigin(leftURL)
	right := normalizedEndpointOrigin(rightURL)
	return left != "" && left == right
}

func capabilityFingerprint(slot AICapabilitySlot, baseURL, model, apiKey string) string {
	sum := sha256.Sum256([]byte(string(slot) + "\x00" + baseURL + "\x00" + model + "\x00" + apiKey))
	return hex.EncodeToString(sum[:])
}

// ResolveCapabilityConfig 按 Settings > Env 两层回退解析指定能力槽位的生效配置，
// 并强制执行跨主机 API Key 隔离：槽位指向不同主机且未填专属 Key 时，绝不继承默认 Key。
func ResolveCapabilityConfig(settings *models.Settings, slot AICapabilitySlot) ResolvedEndpointConfig {
	var (
		defaultBaseSetting, defaultKeySetting, defaultModelSetting string
		slotBaseSetting, slotKeySetting, slotModelSetting          string
		slotBaseEnv, slotKeyEnv, slotModelEnv                      string
	)
	if settings != nil {
		defaultBaseSetting = settings.AITaggingBaseURL
		defaultKeySetting = settings.AITaggingAPIKey
		defaultModelSetting = settings.AITaggingModel
		switch slot {
		case AICapabilityVision:
			slotBaseSetting = settings.AIVisionBaseURL
			slotKeySetting = settings.AIVisionAPIKey
			slotModelSetting = settings.AIVisionModel
		case AICapabilityText:
			slotBaseSetting = settings.AITextBaseURL
			slotKeySetting = settings.AITextAPIKey
			slotModelSetting = settings.AITextModel
		case AICapabilityEmbedding:
			slotBaseSetting = settings.AIEmbeddingBaseURL
			slotKeySetting = settings.AIEmbeddingAPIKey
			slotModelSetting = settings.SemanticEmbeddingModel
		}
	}
	switch slot {
	case AICapabilityVision:
		slotBaseEnv, slotKeyEnv, slotModelEnv = envAIVisionBaseURL, envAIVisionAPIKey, envAIVisionModel
	case AICapabilityText:
		slotBaseEnv, slotKeyEnv, slotModelEnv = envAITextBaseURL, envAITextAPIKey, envAITextModel
	case AICapabilityEmbedding:
		slotBaseEnv, slotKeyEnv, slotModelEnv = envAIEmbeddingBaseURL, envAIEmbeddingAPIKey, envAIEmbeddingModel
	}

	defaultBase := trimBaseURL(settingOrEnvValue(defaultBaseSetting, envAITaggingBaseURL))
	defaultKey := settingOrEnvValue(defaultKeySetting, envAITaggingAPIKey)
	defaultModel := settingOrEnvValue(defaultModelSetting, envAITaggingModel)

	slotBase := trimBaseURL(settingOrEnvValue(slotBaseSetting, slotBaseEnv))
	slotKey := settingOrEnvValue(slotKeySetting, slotKeyEnv)
	slotModel := settingOrEnvValue(slotModelSetting, slotModelEnv)

	baseURL := slotBase
	if baseURL == "" {
		baseURL = defaultBase
	}
	model := slotModel
	if model == "" {
		model = defaultModel
	}

	apiKey := slotKey
	if apiKey == "" {
		if slotBase == "" || sameEndpointHost(slotBase, defaultBase) {
			apiKey = defaultKey
		}
	}

	inherited := slotBase == "" && slotKey == "" && slotModel == ""
	return ResolvedEndpointConfig{
		Slot:                 slot,
		BaseURL:              baseURL,
		APIKey:               apiKey,
		Model:                model,
		InheritedFromDefault: inherited,
		Fingerprint:          capabilityFingerprint(slot, baseURL, model, apiKey),
	}
}

func isValidAICapabilitySlot(slot AICapabilitySlot) bool {
	switch slot {
	case AICapabilityVision, AICapabilityText, AICapabilityEmbedding:
		return true
	default:
		return false
	}
}

func resolvedEndpointURL(config ResolvedEndpointConfig) (endpoint string, provider string, err error) {
	if strings.TrimSpace(config.BaseURL) == "" || strings.TrimSpace(config.Model) == "" {
		return "", "", ErrTextAIUnavailable
	}
	if config.Slot == AICapabilityEmbedding {
		endpoint = openAIEmbeddingsURL(config.BaseURL)
	} else {
		endpoint = openAIChatCompletionsURL(config.BaseURL)
	}
	parsed, parseErr := url.Parse(endpoint)
	if parseErr != nil || parsed.Host == "" || (parsed.Scheme != "http" && parsed.Scheme != "https") ||
		parsed.User != nil || parsed.RawQuery != "" || parsed.Fragment != "" {
		return "", "", ErrTextAIUnavailable
	}
	return endpoint, parsed.Scheme + "://" + parsed.Host, nil
}

func slotStatusFromResolved(config ResolvedEndpointConfig) AICapabilitySlotStatus {
	status := AICapabilitySlotStatus{
		Slot:                 config.Slot,
		Model:                config.Model,
		InheritedFromDefault: config.InheritedFromDefault,
	}
	_, provider, err := resolvedEndpointURL(config)
	if err != nil {
		status.Reason = "请先在 AI 设置中填写接口地址与模型"
		return status
	}
	status.Provider = provider
	status.Available = true
	return status
}

var (
	probeVisionJPEGOnce    sync.Once
	probeVisionJPEGDataURL string
)

func syntheticProbeVisionDataURL() string {
	probeVisionJPEGOnce.Do(func() {
		img := image.NewRGBA(image.Rect(0, 0, 16, 16))
		fill := color.RGBA{R: 28, G: 112, B: 184, A: 255}
		for y := 0; y < 16; y++ {
			for x := 0; x < 16; x++ {
				img.SetRGBA(x, y, fill)
			}
		}
		var buf bytes.Buffer
		_ = jpeg.Encode(&buf, img, &jpeg.Options{Quality: 75})
		probeVisionJPEGDataURL = "data:image/jpeg;base64," + base64.StdEncoding.EncodeToString(buf.Bytes())
	})
	return probeVisionJPEGDataURL
}

// ProbeAICapabilityConnection 验证指定能力槽位的连通性（text / vision 多模态 / embedding）。
// 禁用重定向、响应体有界（256 KiB）、30 秒超时、零重试、不回传 API Key 或含凭据 URL。
func ProbeAICapabilityConnection(ctx context.Context, input AIConnectionProbeInput) AIConnectionProbeResult {
	slot := input.Slot
	if slot == "" {
		slot = AICapabilityVision
	}
	if !isValidAICapabilitySlot(slot) {
		return AIConnectionProbeResult{
			Slot:    slot,
			Message: "不支持的能力槽位",
		}
	}

	var settings *models.Settings
	if database.DB != nil {
		var row models.Settings
		if database.WithOperationContext(ctx, func(db *gorm.DB) error {
			return db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).First(&row).Error
		}) == nil {
			settings = &row
		}
	}

	resolved := ResolveCapabilityConfig(settings, slot)
	baseURL := resolved.BaseURL
	apiKey := resolved.APIKey
	model := resolved.Model
	if value := trimBaseURL(input.BaseURL); value != "" {
		if strings.TrimSpace(input.APIKey) == "" && !sameEndpointHost(value, resolved.BaseURL) {
			apiKey = ""
		}
		baseURL = value
	}
	if value := strings.TrimSpace(input.APIKey); value != "" {
		apiKey = value
	}
	if value := strings.TrimSpace(input.Model); value != "" {
		model = value
	}

	effective := ResolvedEndpointConfig{Slot: slot, BaseURL: baseURL, APIKey: apiKey, Model: model}
	result := AIConnectionProbeResult{Slot: slot, Model: model}
	if baseURL == "" || model == "" {
		result.Message = "接口地址与模型不能为空"
		return result
	}
	endpoint, provider, err := resolvedEndpointURL(effective)
	if err != nil {
		result.Message = "接口地址不是合法的 http(s) URL（不能包含用户名密码、查询参数或锚点）"
		return result
	}
	result.Provider = provider

	var reqBody map[string]any
	if slot == AICapabilityEmbedding {
		reqBody = map[string]any{
			"model": model,
			"input": "ping",
		}
	} else if slot == AICapabilityVision && input.CheckVision {
		reqBody = map[string]any{
			"model": model,
			"messages": []map[string]any{
				{
					"role": "user",
					"content": []map[string]any{
						{"type": "text", "text": "请只回复 OK"},
						{"type": "image_url", "image_url": map[string]any{"url": syntheticProbeVisionDataURL()}},
					},
				},
			},
			"max_tokens":  8,
			"temperature": 0,
		}
	} else {
		reqBody = map[string]any{
			"model":       model,
			"messages":    []map[string]any{{"role": "user", "content": "请只回复 OK"}},
			"max_tokens":  8,
			"temperature": 0,
		}
	}

	payload, err := json.Marshal(reqBody)
	if err != nil {
		result.Message = "构造探测请求失败"
		return result
	}

	probeCtx, cancel := context.WithTimeout(ctx, aiTaggingConnectionTestTimeout)
	defer cancel()
	client := &http.Client{
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	req, err := http.NewRequestWithContext(probeCtx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		result.Message = "构造探测请求失败"
		return result
	}
	req.Header.Set("Content-Type", "application/json")
	if apiKey != "" {
		req.Header.Set("Authorization", "Bearer "+apiKey)
	}

	started := time.Now()
	resp, err := client.Do(req)
	result.LatencyMS = time.Since(started).Milliseconds()
	if err != nil {
		result.Message = describeProbeNetworkError(err)
		return result
	}
	defer resp.Body.Close()

	raw, err := io.ReadAll(io.LimitReader(resp.Body, aiCapabilityProbeResponseLimit+1))
	if err != nil {
		result.Message = describeProbeNetworkError(err)
		return result
	}
	if resp.StatusCode >= 300 && resp.StatusCode < 400 {
		result.Message = fmt.Sprintf("接口返回重定向（HTTP %d），出于安全策略禁止跟随重定向", resp.StatusCode)
		return result
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		result.Message = describeProbeStatusError(resp.StatusCode)
		return result
	}
	if len(raw) > aiCapabilityProbeResponseLimit {
		result.Message = "接口响应体积超过探测上限"
		return result
	}

	if slot == AICapabilityEmbedding {
		var decoded struct {
			Data []struct {
				Embedding []float64 `json:"embedding"`
			} `json:"data"`
		}
		if json.Unmarshal(raw, &decoded) != nil || len(decoded.Data) == 0 || len(decoded.Data[0].Embedding) == 0 {
			result.Message = "返回内容不是 OpenAI 兼容的 embeddings 格式或向量为空"
			return result
		}
		if err := validateSemanticEmbedding(decoded.Data[0].Embedding); err != nil {
			result.Message = "返回的向量数据无效"
			return result
		}
		result.OK = true
		result.Dimension = len(decoded.Data[0].Embedding)
		result.Message = fmt.Sprintf("向量接口正常，维度 %d（%d ms）", result.Dimension, result.LatencyMS)
		return result
	}

	var chatResp struct {
		Choices []struct {
			Message struct {
				Content string `json:"content"`
			} `json:"message"`
		} `json:"choices"`
	}
	if json.Unmarshal(raw, &chatResp) != nil || len(chatResp.Choices) == 0 {
		result.Message = "返回内容不是 OpenAI 兼容的 chat/completions 格式"
		return result
	}
	reply := strings.TrimSpace(chatResp.Choices[0].Message.Content)
	if reply == "" {
		result.Message = "接口已响应但没有返回内容，检查模型名是否正确"
		return result
	}
	result.OK = true
	result.Reply = truncateRunes(reply, 80)
	if slot == AICapabilityVision && input.CheckVision {
		result.Message = fmt.Sprintf("视觉多模态连通正常，模型已响应（%d ms）", result.LatencyMS)
	} else {
		result.Message = fmt.Sprintf("连接正常，模型已响应（%d ms）", result.LatencyMS)
	}
	return result
}

func describeProbeStatusError(status int) string {
	switch {
	case status == http.StatusUnauthorized || status == http.StatusForbidden:
		return fmt.Sprintf("API Key 无效或没有权限（HTTP %d）", status)
	case status == http.StatusNotFound:
		return fmt.Sprintf("接口地址或模型不存在（HTTP %d）", status)
	case status == http.StatusTooManyRequests:
		return fmt.Sprintf("请求被限流（HTTP %d），稍后再试", status)
	case status >= 500:
		return fmt.Sprintf("服务端错误（HTTP %d）", status)
	default:
		return fmt.Sprintf("接口拒绝了请求（HTTP %d）", status)
	}
}

func describeProbeNetworkError(err error) string {
	if errors.Is(err, context.DeadlineExceeded) {
		return fmt.Sprintf("连接超时：%d 秒内没有响应，检查地址、端口或网络", int(aiTaggingConnectionTestTimeout/time.Second))
	}
	if errors.Is(err, context.Canceled) {
		return "连接探测已取消"
	}
	return "无法连接目标服务，请检查地址、端口或网络"
}
