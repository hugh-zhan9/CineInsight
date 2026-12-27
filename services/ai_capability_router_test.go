package services

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"image/jpeg"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"video-master/database"
	"video-master/models"
)

func TestAICapabilityRoutingPrecedenceAndCrossHostSecretIsolation(t *testing.T) {
	t.Setenv(envAITaggingBaseURL, "https://env-default.example.com/v1/")
	t.Setenv(envAITaggingAPIKey, "env-default-key")
	t.Setenv(envAITaggingModel, "env-default-model")
	t.Setenv(envAIVisionBaseURL, "")
	t.Setenv(envAIVisionAPIKey, "")
	t.Setenv(envAIVisionModel, "")
	t.Setenv(envAITextBaseURL, "")
	t.Setenv(envAITextAPIKey, "")
	t.Setenv(envAITextModel, "")
	t.Setenv(envAIEmbeddingBaseURL, "")
	t.Setenv(envAIEmbeddingAPIKey, "")
	t.Setenv(envAIEmbeddingModel, "")

	// 1. 全空 settings 回退到默认 Env，且去除尾斜杠。
	vision := ResolveCapabilityConfig(&models.Settings{}, AICapabilityVision)
	if vision.BaseURL != "https://env-default.example.com/v1" || vision.APIKey != "env-default-key" || vision.Model != "env-default-model" || !vision.InheritedFromDefault {
		t.Fatalf("vision fallback mismatch: %+v", vision)
	}

	// 2. 同主机不同路径/显式默认端口：允许继承默认 Key；换模型时 InheritedFromDefault=false。
	sameHostSettings := &models.Settings{
		AITaggingBaseURL: "https://Gateway.Example.com:443/v1/",
		AITaggingAPIKey:  "default-secret",
		AITaggingModel:   "default-model",
		AITextBaseURL:    "https://gateway.example.com/custom/v1",
		AITextModel:      "text-fast",
	}
	textSameHost := ResolveCapabilityConfig(sameHostSettings, AICapabilityText)
	if textSameHost.BaseURL != "https://gateway.example.com/custom/v1" || textSameHost.APIKey != "default-secret" || textSameHost.Model != "text-fast" || textSameHost.InheritedFromDefault {
		t.Fatalf("same-host key inheritance failed: %+v", textSameHost)
	}

	// 3. 跨主机严格隔离：指向本机 Ollama 且未填专属 Key 时，严禁继承默认云端 Key。
	crossHostSettings := &models.Settings{
		AITaggingBaseURL:       "https://cloud.example.com/v1",
		AITaggingAPIKey:        "cloud-secret-do-not-leak",
		AITaggingModel:         "cloud-vlm",
		AITextBaseURL:          "http://127.0.0.1:11434/v1",
		AITextModel:            "qwen3:14b",
		AIEmbeddingBaseURL:     "http://127.0.0.1:11434/v1",
		AIEmbeddingAPIKey:      "local-embed-key",
		SemanticEmbeddingModel: "bge-m3",
	}
	textCross := ResolveCapabilityConfig(crossHostSettings, AICapabilityText)
	if textCross.APIKey != "" {
		t.Fatalf("cross-host leaked default API key: %q", textCross.APIKey)
	}
	if textCross.BaseURL != "http://127.0.0.1:11434/v1" || textCross.Model != "qwen3:14b" || textCross.InheritedFromDefault {
		t.Fatalf("cross-host text config mismatch: %+v", textCross)
	}
	embedCross := ResolveCapabilityConfig(crossHostSettings, AICapabilityEmbedding)
	if embedCross.APIKey != "local-embed-key" || embedCross.Model != "bge-m3" || embedCross.InheritedFromDefault {
		t.Fatalf("explicit cross-host embedding key mismatch: %+v", embedCross)
	}

	// 4. 槽位 Env 优先于默认 Settings，但槽位 Settings 优先于槽位 Env。
	t.Setenv(envAIVisionModel, "env-vision-model")
	t.Setenv(envAIEmbeddingModel, "env-embed-model")
	envSlot := ResolveCapabilityConfig(&models.Settings{
		AITaggingBaseURL: "https://cloud.example.com/v1",
		AITaggingModel:   "default-model",
	}, AICapabilityVision)
	if envSlot.Model != "env-vision-model" || envSlot.InheritedFromDefault {
		t.Fatalf("slot env should override default settings: %+v", envSlot)
	}
	settingsSlot := ResolveCapabilityConfig(&models.Settings{
		AITaggingBaseURL: "https://cloud.example.com/v1",
		AITaggingModel:   "default-model",
		AIVisionModel:    "db-vision-model",
	}, AICapabilityVision)
	if settingsSlot.Model != "db-vision-model" {
		t.Fatalf("slot settings should override slot env: %+v", settingsSlot)
	}
	embedEnv := ResolveCapabilityConfig(&models.Settings{
		AITaggingBaseURL: "https://cloud.example.com/v1",
		AITaggingModel:   "default-model",
	}, AICapabilityEmbedding)
	if embedEnv.Model != "env-embed-model" {
		t.Fatalf("embedding env fallback failed: %+v", embedEnv)
	}

	// 5. SettingsAITaggingConfigProvider 通过 vision 槽位解析，100% 兼容旧配置并在设置 AIVision* 时生效。
	setupVideoServiceTestDB(t)
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url": "https://default.example.com/v1",
		"ai_tagging_api_key":  "default-key",
		"ai_tagging_model":    "default-model",
		"ai_vision_base_url":  "https://vision.example.com/v1",
		"ai_vision_api_key":   "vision-key",
		"ai_vision_model":     "vision-pro",
	}).Error; err != nil {
		t.Fatal(err)
	}
	loaded, err := (SettingsAITaggingConfigProvider{}).Load()
	if err != nil {
		t.Fatalf("SettingsAITaggingConfigProvider.Load failed: %v", err)
	}
	if loaded.BaseURL != "https://vision.example.com/v1" || loaded.APIKey != "vision-key" || loaded.Model != "vision-pro" {
		t.Fatalf("expected vision override in SettingsAITaggingConfigProvider: %+v", loaded)
	}

	// 6. 质量档位与 AI 产物语言归一化。
	for raw, want := range map[string]string{
		"":           models.ContentAnalysisTierBalanced,
		"economy":    models.ContentAnalysisTierEconomy,
		" DETAILED ": models.ContentAnalysisTierDetailed,
		"balanced":   models.ContentAnalysisTierBalanced,
		"invalid":    models.ContentAnalysisTierBalanced,
	} {
		if got := NormalizeContentAnalysisQualityTier(raw); got != want {
			t.Fatalf("NormalizeContentAnalysisQualityTier(%q)=%q want %q", raw, got, want)
		}
	}
	for raw, want := range map[string]string{
		"":        models.AIOutputLanguageZhCN,
		"zh":      models.AIOutputLanguageZhCN,
		"zh_cn":   models.AIOutputLanguageZhCN,
		" ZH-TW ": models.AIOutputLanguageZhTW,
		"zh-hant": models.AIOutputLanguageZhTW,
		"en":      models.AIOutputLanguageEn,
		"EN-US":   models.AIOutputLanguageEn,
		"ja-jp":   models.AIOutputLanguageJa,
		"ko":      models.AIOutputLanguageKo,
		"unknown": models.AIOutputLanguageZhCN,
	} {
		if got := NormalizeAIOutputLanguage(raw); got != want {
			t.Fatalf("NormalizeAIOutputLanguage(%q)=%q want %q", raw, got, want)
		}
	}
}

func TestProbeCapabilityTextVisionEmbeddingAndSecurity(t *testing.T) {
	setupVideoServiceTestDB(t)
	var visionChecked atomic.Bool
	var embedChecked atomic.Bool
	var textChecked atomic.Bool
	var redirectTargetCalls atomic.Int64

	redirectTarget := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		redirectTargetCalls.Add(1)
		w.WriteHeader(http.StatusOK)
	}))
	defer redirectTarget.Close()

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/embeddings":
			if r.Header.Get("Authorization") != "Bearer embed-secret" {
				t.Errorf("wrong embedding auth: %q", r.Header.Get("Authorization"))
			}
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			if body["input"] != "ping" || body["model"] != "embed-v1" {
				t.Errorf("unexpected embedding body: %+v", body)
			}
			embedChecked.Store(true)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []any{map[string]any{"embedding": []float64{0.1, 0.2, 0.3, 0.4}}},
			})
		case "/v1/chat/completions":
			var body struct {
				Model    string `json:"model"`
				Messages []struct {
					Role    string          `json:"role"`
					Content json.RawMessage `json:"content"`
				} `json:"messages"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			if body.Model == "vision-v1" {
				var parts []map[string]any
				if err := json.Unmarshal(body.Messages[0].Content, &parts); err != nil || len(parts) != 2 {
					t.Errorf("expected multipart vision payload, got %s", string(body.Messages[0].Content))
				} else {
					imgObj, _ := parts[1]["image_url"].(map[string]any)
					dataURL, _ := imgObj["url"].(string)
					if !strings.HasPrefix(dataURL, "data:image/jpeg;base64,") {
						t.Errorf("expected jpeg data URL, got %q", dataURL)
					} else {
						raw, decErr := base64.StdEncoding.DecodeString(strings.TrimPrefix(dataURL, "data:image/jpeg;base64,"))
						if decErr != nil {
							t.Errorf("invalid base64 jpeg: %v", decErr)
						} else if cfg, cfgErr := jpeg.DecodeConfig(bytes.NewReader(raw)); cfgErr != nil || cfg.Width != 16 || cfg.Height != 16 {
							t.Errorf("expected 16x16 synthetic jpeg, got %+v err=%v", cfg, cfgErr)
						}
					}
				}
				visionChecked.Store(true)
			} else {
				textChecked.Store(true)
			}
			textAIReply(w, "OK")
		case "/redirect/v1/chat/completions":
			http.Redirect(w, r, redirectTarget.URL, http.StatusTemporaryRedirect)
		case "/oversized/v1/chat/completions":
			_, _ = io.WriteString(w, strings.Repeat("a", aiCapabilityProbeResponseLimit+16))
		case "/crosshost/v1/chat/completions":
			if auth := r.Header.Get("Authorization"); auth != "" {
				t.Errorf("cross-host probe leaked saved Authorization header: %q", auth)
			}
			textAIReply(w, "OK")
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	// Seed a different saved host with a secret to verify cross-host probe isolation.
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_tagging_base_url": "https://saved-cloud.example.com/v1",
		"ai_tagging_api_key":  "super-secret-cloud-key",
		"ai_tagging_model":    "saved-model",
	}).Error; err != nil {
		t.Fatal(err)
	}

	svc := NewTextAIService()

	// 1. Text probe
	textRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
		Slot: AICapabilityText, BaseURL: server.URL + "/v1", APIKey: "text-key", Model: "text-v1",
	})
	if !textRes.OK || !textChecked.Load() || textRes.Provider != server.URL || textRes.Reply != "OK" {
		t.Fatalf("text probe failed: %+v", textRes)
	}

	// 2. Vision probe with 16x16 JPEG
	visionRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
		Slot: AICapabilityVision, BaseURL: server.URL + "/v1", APIKey: "vision-key", Model: "vision-v1", CheckVision: true,
	})
	if !visionRes.OK || !visionChecked.Load() {
		t.Fatalf("vision probe failed: %+v", visionRes)
	}

	// 3. Embedding probe
	embedRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
		Slot: AICapabilityEmbedding, BaseURL: server.URL + "/v1", APIKey: "embed-secret", Model: "embed-v1",
	})
	if !embedRes.OK || !embedChecked.Load() || embedRes.Dimension != 4 {
		t.Fatalf("embedding probe failed: %+v", embedRes)
	}

	// 4. Cross-host form override with empty APIKey MUST NOT leak saved cloud key
	crossRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
		Slot: AICapabilityText, BaseURL: server.URL + "/crosshost/v1", Model: "local-llm",
	})
	if !crossRes.OK {
		t.Fatalf("cross-host probe failed: %+v", crossRes)
	}

	// 5. Redirect blocked
	redirRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
		Slot: AICapabilityText, BaseURL: server.URL + "/redirect/v1", Model: "m",
	})
	if redirRes.OK || redirectTargetCalls.Load() != 0 {
		t.Fatalf("redirect should be refused: %+v targetCalls=%d", redirRes, redirectTargetCalls.Load())
	}

	// 6. Oversized response rejected
	bigRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
		Slot: AICapabilityText, BaseURL: server.URL + "/oversized/v1", Model: "m",
	})
	if bigRes.OK {
		t.Fatalf("oversized probe response should fail: %+v", bigRes)
	}

	// 7. Userinfo/query in URL rejected
	for _, bad := range []string{"https://user:pass@example.com/v1", "https://example.com/v1?key=1", "ftp://example.com/v1"} {
		badRes := svc.ProbeCapability(context.Background(), AIConnectionProbeInput{
			Slot: AICapabilityText, BaseURL: bad, Model: "m",
		})
		if badRes.OK {
			t.Fatalf("bad URL %q should be rejected: %+v", bad, badRes)
		}
	}
}

func TestUpdateSettingsPersistsAll13ContentAnalysisAndRoutingFields(t *testing.T) {
	setupVideoServiceTestDB(t)
	// 先通过独立路径开启 MapTilesEnabled，验证 UpdateSettings 不会覆盖 tx.Omit 独立列。
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("map_tiles_enabled", true).Error; err != nil {
		t.Fatal(err)
	}

	svc := &SettingsService{}
	err := svc.UpdateSettings(models.Settings{
		VideoExtensions:            ".mp4",
		PlayWeight:                 2,
		AIVisionBaseURL:            "  https://vision.example.com/v1  ",
		AIVisionAPIKey:             "  vk  ",
		AIVisionModel:              "  v-model  ",
		AITextBaseURL:              "  https://text.example.com/v1  ",
		AITextAPIKey:               "  tk  ",
		AITextModel:                "  t-model  ",
		AIEmbeddingBaseURL:         "  https://embed.example.com/v1  ",
		AIEmbeddingAPIKey:          "  ek  ",
		ContentAnalysisEnabled:     true,
		VisualChapterEnabled:       true,
		VideoQAEnabled:             true,
		AITaggingSuggestNewTags:    true,
		ContentAnalysisQualityTier: "  ECONOMY ",
		AIOutputLanguage:           " EN-US ",
		MapTilesEnabled:            false, // 应被 Omit 保护
	})
	if err != nil {
		t.Fatalf("UpdateSettings failed: %v", err)
	}

	saved, err := svc.GetSettings()
	if err != nil {
		t.Fatal(err)
	}
	if saved.AIVisionBaseURL != "https://vision.example.com/v1" || saved.AIVisionAPIKey != "vk" || saved.AIVisionModel != "v-model" ||
		saved.AITextBaseURL != "https://text.example.com/v1" || saved.AITextAPIKey != "tk" || saved.AITextModel != "t-model" ||
		saved.AIEmbeddingBaseURL != "https://embed.example.com/v1" || saved.AIEmbeddingAPIKey != "ek" ||
		!saved.ContentAnalysisEnabled || !saved.VisualChapterEnabled || !saved.VideoQAEnabled || !saved.AITaggingSuggestNewTags ||
		saved.ContentAnalysisQualityTier != models.ContentAnalysisTierEconomy ||
		saved.AIOutputLanguage != models.AIOutputLanguageEn {
		t.Fatalf("AI settings columns were not persisted/normalized cleanly: %+v", saved)
	}
	if !saved.MapTilesEnabled {
		t.Fatal("UpdateSettings must not overwrite independent omitted column map_tiles_enabled")
	}

	// 未知档位/未知语言与关闭全部 4 个开关均应生效。
	err = svc.UpdateSettings(models.Settings{
		VideoExtensions:            ".mp4",
		PlayWeight:                 2,
		ContentAnalysisQualityTier: "invalid-tier",
		AIOutputLanguage:           "invalid-lang",
	})
	if err != nil {
		t.Fatal(err)
	}
	saved, err = svc.GetSettings()
	if err != nil {
		t.Fatal(err)
	}
	if saved.ContentAnalysisEnabled || saved.VisualChapterEnabled || saved.VideoQAEnabled || saved.AITaggingSuggestNewTags ||
		saved.ContentAnalysisQualityTier != models.ContentAnalysisTierBalanced ||
		saved.AIOutputLanguage != models.AIOutputLanguageZhCN {
		t.Fatalf("disabling switches or normalizing unknown tier/lang failed: %+v", saved)
	}
}

func TestTextAIOutputLanguageDirectiveAndGrantRotation(t *testing.T) {
	setupVideoServiceTestDB(t)
	var lastSystemPrompt atomic.Value
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body struct {
			Messages []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(raw, &body)
		if len(body.Messages) > 0 {
			lastSystemPrompt.Store(body.Messages[0].Content)
		}
		textAIReply(w, `{"ok":true}`)
	}))
	defer srv.Close()

	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Updates(map[string]any{
		"ai_vision_base_url":       srv.URL + "/v1",
		"ai_vision_model":          "v-model",
		"ai_text_base_url":         srv.URL + "/v1",
		"ai_text_model":            "t-model",
		"content_analysis_enabled": true,
		"query_parse_enabled":      true,
		"ai_output_language":       models.AIOutputLanguageZhCN,
	}).Error; err != nil {
		t.Fatal(err)
	}

	svc := NewTextAIService()
	t.Cleanup(svc.Invalidate)
	r1, err := svc.RoutingStatus(context.Background())
	if err != nil || r1.OutputLanguage != models.AIOutputLanguageZhCN {
		t.Fatalf("expected default zh-CN output_language, got %+v err=%v", r1, err)
	}
	if _, err := svc.CompleteText(context.Background(), AIPurposeContentAnalysis, r1.Purposes[AIPurposeContentAnalysis].Revision, "base-inst", "events", TextCompletionOpts{}); err != nil {
		t.Fatal(err)
	}
	if sys, _ := lastSystemPrompt.Load().(string); !strings.Contains(sys, "简体中文") {
		t.Fatalf("expected zh-CN directive in system prompt, got %q", sys)
	}

	// 切换为 English：content_analysis 授权代次旋转，query_parse 代次保持不变，系统提示词注入 English 约束。
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("ai_output_language", models.AIOutputLanguageEn).Error; err != nil {
		t.Fatal(err)
	}
	r2, err := svc.RoutingStatus(context.Background())
	if err != nil || r2.OutputLanguage != models.AIOutputLanguageEn {
		t.Fatalf("expected en output_language, got %+v err=%v", r2, err)
	}
	if r2.Purposes[AIPurposeContentAnalysis].Revision == r1.Purposes[AIPurposeContentAnalysis].Revision {
		t.Fatal("changing ai_output_language must rotate content_analysis grant revision")
	}
	if r2.Purposes[TextAIQueryPurpose].Revision != r1.Purposes[TextAIQueryPurpose].Revision {
		t.Fatal("changing ai_output_language must not rotate query_parse grant revision")
	}
	if _, err := svc.CompleteText(context.Background(), AIPurposeContentAnalysis, r2.Purposes[AIPurposeContentAnalysis].Revision, "base-inst", "events", TextCompletionOpts{}); err != nil {
		t.Fatal(err)
	}
	if sys, _ := lastSystemPrompt.Load().(string); !strings.Contains(sys, "MUST be written in English") {
		t.Fatalf("expected English directive in system prompt, got %q", sys)
	}
}
