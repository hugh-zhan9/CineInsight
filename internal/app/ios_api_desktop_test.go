package app

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"testing/fstest"
	"time"
	"video-master/database"
	"video-master/internal/mobile"
	"video-master/models"
	"video-master/services"

	"github.com/google/uuid"
)

func newWebTestFS() fstest.MapFS {
	return fstest.MapFS{
		"index.html":        &fstest.MapFile{Data: []byte("<!doctype html><html><body>CineInsight SPA</body></html>")},
		"assets/app.js":     &fstest.MapFile{Data: []byte("console.log('ok');")},
		"assets/style.css":  &fstest.MapFile{Data: []byte("body{background:#0b0c10;}")},
	}
}

func doWebReq(t *testing.T, handler http.Handler, method, target, remoteAddr string, body any, headers map[string]string, cookies []*http.Cookie) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal body: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, target, reader)
	req.RemoteAddr = remoteAddr
	req.Host = "127.0.0.1:18090"
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for k, v := range headers {
		if strings.EqualFold(k, "Host") {
			req.Host = v
			continue
		}
		if v == "" {
			req.Header.Del(k)
		} else {
			req.Header.Set(k, v)
		}
	}
	for _, c := range cookies {
		req.AddCookie(c)
	}
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestWebHandlerSPAAndAuthBoundaries(t *testing.T) {
	h := newIOSTestHarness(t)
	h.server.SetWebAccessToken("custom-lan-secret-token")
	webHandler := h.server.WebHandler(newWebTestFS())

	// 1. Static SPA assets and client-side route fallback work without auth on LAN.
	rec := doWebReq(t, webHandler, http.MethodGet, "/", "192.168.1.50:50000", nil, nil, nil)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "CineInsight SPA") {
		t.Fatalf("SPA index status=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/library/videos/42", "192.168.1.50:50000", nil, nil, nil)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "CineInsight SPA") {
		t.Fatalf("SPA client fallback status=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/assets/app.js", "192.168.1.50:50000", nil, nil, nil)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "console.log") {
		t.Fatalf("SPA asset status=%d", rec.Code)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/unknown", "127.0.0.1:50000", nil, nil, nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("unknown /api path status=%d, want 404", rec.Code)
	}

	// 2. Direct loopback with no PIN: auth/status is immediately authenticated; protected endpoints bypass pairing token.
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/auth/status", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("loopback auth/status=%d body=%s", rec.Code, rec.Body.String())
	}
	var authStatus map[string]any
	decodeTestJSON(t, rec, &authStatus)
	if authStatus["authenticated"] != true || authStatus["pin_required"] != false || authStatus["token_required"] != false || authStatus["server_name"] == "" {
		t.Fatalf("unexpected loopback auth/status: %+v", authStatus)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("loopback /settings status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 3. Loopback WITH proxy forwarding headers MUST NOT be treated as trusted loopback!
	for _, hdr := range []string{"X-Forwarded-For", "Forwarded", "X-Real-IP"} {
		rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "127.0.0.1:51234", nil, map[string]string{hdr: "203.0.113.10"}, nil)
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("proxied loopback with %s status=%d, want 401", hdr, rec.Code)
		}
	}

	// 3b. DNS rebinding guard: loopback RemoteAddr with non-loopback Host MUST NOT bypass auth or access local-info!
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "127.0.0.1:51234", nil, map[string]string{"Host": "evil.example:18090"}, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("DNS rebinding Host=evil.example /settings status=%d, want 401", rec.Code)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, fmt.Sprintf("/api/ios/v1/videos/%d/local-info", h.video.ID), "127.0.0.1:51234", nil, map[string]string{
		"Host":              "evil.example:18090",
		"X-CineInsight-iOS": h.identity.Key,
	}, nil)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("DNS rebinding Host=evil.example /local-info status=%d, want 403", rec.Code)
	}

	// 3c. CSRF guards on loopback mutations: text/plain, cross-site Sec-Fetch-Site, and mismatched Origin must be rejected.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/mobile-access", "127.0.0.1:51234", map[string]any{"enabled": true}, map[string]string{
		"Content-Type": "text/plain",
	}, nil)
	if rec.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("text/plain POST status=%d, want 415", rec.Code)
	}
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/mobile-access", "127.0.0.1:51234", map[string]any{"enabled": true}, map[string]string{
		"Sec-Fetch-Site": "cross-site",
	}, nil)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("cross-site Sec-Fetch-Site POST status=%d, want 403", rec.Code)
	}
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/mobile-access", "127.0.0.1:51234", map[string]any{"enabled": true}, map[string]string{
		"Origin": "https://attacker.invalid",
	}, nil)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("mismatched Origin POST status=%d, want 403", rec.Code)
	}
	// Same-origin browser mutation succeeds.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/mobile-access", "127.0.0.1:51234", map[string]any{"enabled": true}, map[string]string{
		"Origin":         "http://127.0.0.1:18090",
		"Sec-Fetch-Site": "same-origin",
	}, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("same-origin POST status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 3d. When listening on non-loopback (e.g. Docker 0.0.0.0), loopback bypass is disabled so same-host proxies cannot bypass auth.
	h.server.SetWebLoopbackBypass(false)
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("non-loopback listen addr with 127.0.0.1 client status=%d, want 401", rec.Code)
	}
	h.server.SetWebLoopbackBypass(true)

	// 4. Non-loopback LAN without PIN: auth/status reports token_required=true, authenticated=false; /settings blocked.
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/auth/status", "192.168.1.50:50001", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("LAN auth/status=%d", rec.Code)
	}
	decodeTestJSON(t, rec, &authStatus)
	if authStatus["authenticated"] != false || authStatus["token_required"] != true || authStatus["pin_required"] != false {
		t.Fatalf("unexpected LAN auth/status: %+v", authStatus)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "192.168.1.50:50001", nil, nil, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated LAN /settings status=%d, want 401", rec.Code)
	}
	// Empty POST /auth on LAN when token_required=true must be rejected.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/auth", "192.168.1.50:50001", map[string]string{}, nil, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("empty LAN /auth status=%d, want 401", rec.Code)
	}
	// Wrong access_token rejected.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/auth", "192.168.1.50:50001", map[string]string{"access_token": "wrong"}, nil, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("wrong access_token status=%d, want 401", rec.Code)
	}
	// Valid access_token issues HttpOnly cookie and unlocks /settings & /auth/status.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/auth", "192.168.1.50:50001", map[string]string{"access_token": "custom-lan-secret-token"}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("valid access_token status=%d body=%s", rec.Code, rec.Body.String())
	}
	cookies := rec.Result().Cookies()
	var sessCookie *http.Cookie
	for _, c := range cookies {
		if c.Name == mobile.IOSSessionCookieName {
			sessCookie = c
		}
	}
	if sessCookie == nil || !sessCookie.HttpOnly || sessCookie.Value == "" {
		t.Fatalf("expected HttpOnly %s cookie, got %+v", mobile.IOSSessionCookieName, cookies)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "192.168.1.50:50001", nil, nil, cookies)
	if rec.Code != http.StatusOK {
		t.Fatalf("cookie-authenticated LAN /settings status=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/auth/status", "192.168.1.50:50001", nil, nil, cookies)
	decodeTestJSON(t, rec, &authStatus)
	if authStatus["authenticated"] != true {
		t.Fatalf("expected cookie-authenticated /auth/status true, got %+v", authStatus)
	}

	// 5. When PIN is enabled, even direct loopback must authenticate with PIN.
	if err := h.app.shortFeedService.SetShortFeedPIN("654321"); err != nil {
		t.Fatalf("SetShortFeedPIN: %v", err)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("loopback with PIN enabled status=%d, want 401", rec.Code)
	}
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/auth", "127.0.0.1:51234", map[string]string{"pin": "654321"}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("PIN auth status=%d body=%s", rec.Code, rec.Body.String())
	}
	pinCookies := rec.Result().Cookies()
	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/settings", "127.0.0.1:51234", nil, nil, pinCookies)
	if rec.Code != http.StatusOK {
		t.Fatalf("PIN-authenticated loopback /settings status=%d body=%s", rec.Code, rec.Body.String())
	}
}

func TestDesktopVideoLocalInfoAndFrameAndContentAnalysis(t *testing.T) {
	h := newIOSTestHarness(t)
	webHandler := h.server.WebHandler(newWebTestFS())

	// local-info: loopback succeeds
	urlPath := fmt.Sprintf("/api/ios/v1/videos/%d/local-info", h.video.ID)
	rec := doWebReq(t, webHandler, http.MethodGet, urlPath, "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("local-info loopback status=%d body=%s", rec.Code, rec.Body.String())
	}
	var localInfo struct {
		VideoID   uint   `json:"video_id"`
		Path      string `json:"path"`
		Directory string `json:"directory"`
		Exists    bool   `json:"exists"`
	}
	decodeTestJSON(t, rec, &localInfo)
	if localInfo.VideoID != h.video.ID || localInfo.Path != h.video.Path || localInfo.Directory != h.video.Directory || !localInfo.Exists {
		t.Fatalf("unexpected local-info: %+v", localInfo)
	}

	// local-info: non-loopback MUST return 403 even when authenticated via pairing token!
	rec = doWebReq(t, webHandler, http.MethodGet, urlPath, "192.168.1.99:51234", nil, map[string]string{"X-CineInsight-iOS": h.identity.Key}, nil)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("local-info LAN status=%d, want 403", rec.Code)
	}
	// local-info: proxied loopback MUST also return 403!
	rec = doWebReq(t, webHandler, http.MethodGet, urlPath, "127.0.0.1:51234", nil, map[string]string{
		"X-CineInsight-iOS": h.identity.Key,
		"X-Forwarded-For":   "192.168.1.99",
	}, nil)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("local-info proxied status=%d, want 403", rec.Code)
	}

	// GET content-analysis returns routing, analysis (null initially), jobs (array)
	caPath := fmt.Sprintf("/api/ios/v1/videos/%d/content-analysis", h.video.ID)
	rec = doWebReq(t, webHandler, http.MethodGet, caPath, "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET content-analysis status=%d body=%s", rec.Code, rec.Body.String())
	}
	var caResp map[string]any
	decodeTestJSON(t, rec, &caResp)
	if _, ok := caResp["routing"]; !ok {
		t.Fatalf("missing routing in content-analysis response: %+v", caResp)
	}
	if _, ok := caResp["jobs"].([]any); !ok {
		t.Fatalf("jobs must be JSON array: %+v", caResp)
	}

	// POST content-analysis delete -> 200 {"changed": false}
	rec = doWebReq(t, webHandler, http.MethodPost, caPath, "127.0.0.1:51234", map[string]any{"action": "delete"}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST content-analysis delete status=%d body=%s", rec.Code, rec.Body.String())
	}
	// POST content-analysis start when disabled -> 400 with structured error
	rec = doWebReq(t, webHandler, http.MethodPost, caPath, "127.0.0.1:51234", map[string]any{"action": "start", "quality_tier": "balanced"}, nil, nil)
	if rec.Code < 400 || rec.Code >= 500 {
		t.Fatalf("POST content-analysis start when disabled status=%d body=%s", rec.Code, rec.Body.String())
	}

	// GET frame validation
	framePath := fmt.Sprintf("/api/ios/v1/videos/%d/frame", h.video.ID)
	rec = doWebReq(t, webHandler, http.MethodGet, framePath+"?ms=-5", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("negative ms status=%d, want 400", rec.Code)
	}
	rec = doWebReq(t, webHandler, http.MethodGet, framePath+"?ms=999999999&w=320", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("out-of-range ms status=%d, want 404 (body=%s)", rec.Code, rec.Body.String())
	}
}

func TestDesktopVideoQAEndpointsAndCancel(t *testing.T) {
	h := newIOSTestHarness(t)
	webHandler := h.server.WebHandler(newWebTestFS())

	var llmCalls atomic.Int64
	aiServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		if llmCalls.Add(1) == 1 {
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []any{map[string]any{
					"finish_reason": "tool_calls",
					"message": map[string]any{
						"role":    "assistant",
						"content": nil,
						"tool_calls": []any{map[string]any{
							"id":   "call_1",
							"type": "function",
							"function": map[string]any{
								"name":      "search_subtitles",
								"arguments": `{"query":"CineInsight"}`,
							},
						}},
					},
				}},
			})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []any{map[string]any{
				"finish_reason": "stop",
				"message": map[string]any{
					"content": `{"answer":"字幕第 1 条说了 Hello CineInsight。","grounded":true,"citations":[{"ref_type":"cue","ref_id":1,"start_ms":1000,"end_ms":3000,"label":"开场问候"}],"needs_visual_zoom":false,"suggested_zoom_ranges":[]}`,
				},
			}},
		})
	}))
	defer aiServer.Close()

	// 1. Unknown video returns 404.
	rec := doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/videos/999999/qa", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("unknown video QA status=%d, want 404", rec.Code)
	}

	qaPath := fmt.Sprintf("/api/ios/v1/videos/%d/qa", h.video.ID)

	// 2. Initially disabled: GET returns can_ask=false/qa_disabled, POST returns 400 video_qa_disabled.
	rec = doWebReq(t, webHandler, http.MethodGet, qaPath, "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET QA disabled status=%d body=%s", rec.Code, rec.Body.String())
	}
	var prep services.VideoQAPreparation
	decodeTestJSON(t, rec, &prep)
	if prep.CanAsk || prep.UnavailableReason != "qa_disabled" {
		t.Fatalf("expected qa_disabled prep, got %+v", prep)
	}
	rec = doWebReq(t, webHandler, http.MethodPost, qaPath, "127.0.0.1:51234", map[string]any{
		"question": "片头说了什么？",
	}, nil, nil)
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "video_qa_disabled") {
		t.Fatalf("expected 400 video_qa_disabled, got status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 3. Enable VideoQA + configure text endpoint via PUT /settings merge-patch.
	rec = doWebReq(t, webHandler, http.MethodPut, "/api/ios/v1/settings", "127.0.0.1:51234", map[string]any{
		"ai_tagging_base_url": aiServer.URL + "/v1",
		"ai_tagging_model":    "qa-http-model",
		"ai_tagging_api_key":  "qa-http-secret",
		"video_qa_enabled":    true,
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("PUT settings status=%d body=%s", rec.Code, rec.Body.String())
	}

	rec = doWebReq(t, webHandler, http.MethodGet, qaPath, "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET QA enabled status=%d body=%s", rec.Code, rec.Body.String())
	}
	decodeTestJSON(t, rec, &prep)
	if !prep.CanAsk || prep.ProviderRevision == "" || prep.SourceVersion == "" || prep.SubtitleSegmentCount != 1 {
		t.Fatalf("expected ready QA prep, got %+v", prep)
	}

	// 4. Lightweight POST omitting source_version/provider_revision auto-populates & runs agent loop.
	rec = doWebReq(t, webHandler, http.MethodPost, qaPath, "127.0.0.1:51234", map[string]any{
		"question": "字幕说了什么？",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST QA ask status=%d body=%s", rec.Code, rec.Body.String())
	}
	var ans services.VideoQAAnswer
	decodeTestJSON(t, rec, &ans)
	if ans.SessionID == "" || !ans.Grounded || len(ans.Citations) != 1 || len(ans.ToolSteps) != 1 || ans.ToolSteps[0].Tool != "search_subtitles" {
		t.Fatalf("unexpected QA HTTP answer: %+v", ans)
	}
	if llmCalls.Load() != 2 {
		t.Fatalf("expected 2 LLM calls (tool round + answer), got %d", llmCalls.Load())
	}

	// 5. Cancel action pre-cancels request_id so subsequent ask with that ID does not reach LLM.
	preCancelID := uuid.NewString()
	rec = doWebReq(t, webHandler, http.MethodPost, qaPath, "127.0.0.1:51234", map[string]any{
		"action":     "cancel",
		"request_id": preCancelID,
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST QA cancel status=%d body=%s", rec.Code, rec.Body.String())
	}
	callsBefore := llmCalls.Load()
	rec = doWebReq(t, webHandler, http.MethodPost, qaPath, "127.0.0.1:51234", map[string]any{
		"request_id": preCancelID,
		"question":   "已取消的问题",
	}, nil, nil)
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "cancelled") {
		t.Fatalf("expected cancelled error for pre-cancelled request_id, got status=%d body=%s", rec.Code, rec.Body.String())
	}
	if llmCalls.Load() != callsBefore {
		t.Fatalf("pre-cancelled HTTP QA must not invoke LLM")
	}
}

func TestDesktopSettingsMergePatchPreservesOmittedFields(t *testing.T) {
	h := newIOSTestHarness(t)
	webHandler := h.server.WebHandler(newWebTestFS())

	// Seed sensitive / non-patched columns that must survive partial PUT.
	if err := database.DB.Model(&models.Settings{}).Where("1 = 1").Updates(map[string]any{
		"ai_tagging_base_url":  "https://example.invalid/v1",
		"ai_tagging_api_key":   "sk-keep-me",
		"ai_tagging_model":     "gpt-test",
		"play_weight":          3.5,
		"browser_bridge_token": "bridge-secret-xyz",
	}).Error; err != nil {
		t.Fatalf("seed settings: %v", err)
	}
	if err := h.app.shortFeedService.SetShortFeedPIN("123456"); err != nil {
		t.Fatalf("SetShortFeedPIN: %v", err)
	}
	rec := doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/auth", "127.0.0.1:51234", map[string]string{"pin": "123456"}, nil, nil)
	cookies := rec.Result().Cookies()

	// Partial merge-patch: ONLY change ai_output_language and content_analysis_enabled.
	rec = doWebReq(t, webHandler, http.MethodPut, "/api/ios/v1/settings", "127.0.0.1:51234", map[string]any{
		"ai_output_language":       "en",
		"content_analysis_enabled": true,
	}, nil, cookies)
	if rec.Code != http.StatusOK {
		t.Fatalf("PUT /settings status=%d body=%s", rec.Code, rec.Body.String())
	}
	var resp struct {
		Settings models.Settings `json:"settings"`
		Database struct {
			Backend string                `json:"backend"`
			Backups []services.BackupFile `json:"backups"`
		} `json:"database"`
	}
	decodeTestJSON(t, rec, &resp)
	if resp.Settings.AIOutputLanguage != "en" || !resp.Settings.ContentAnalysisEnabled {
		t.Fatalf("patched fields did not update: %+v", resp.Settings)
	}
	if resp.Settings.AITaggingBaseURL != "https://example.invalid/v1" ||
		resp.Settings.AITaggingAPIKey != "sk-keep-me" ||
		resp.Settings.PlayWeight != 3.5 {
		t.Fatalf("omitted fields were wiped! got base=%q key=%q weight=%v",
			resp.Settings.AITaggingBaseURL, resp.Settings.AITaggingAPIKey, resp.Settings.PlayWeight)
	}
	if resp.Database.Backend == "" || resp.Database.Backups == nil {
		t.Fatalf("unexpected database payload: %+v", resp.Database)
	}

	// Verify DB columns like ShortFeedPINHash and BrowserBridgeToken remained intact.
	var stored models.Settings
	if err := database.DB.First(&stored).Error; err != nil {
		t.Fatalf("reload settings: %v", err)
	}
	if stored.ShortFeedPINHash == "" {
		t.Fatalf("ShortFeedPINHash was wiped by PUT /settings")
	}
	if stored.BrowserBridgeToken != "bridge-secret-xyz" {
		t.Fatalf("BrowserBridgeToken=%q, want bridge-secret-xyz", stored.BrowserBridgeToken)
	}

	// AI probe endpoint returns structured result without leaking API key.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/ai/probe", "127.0.0.1:51234", map[string]any{
		"slot":     "text",
		"base_url": "",
		"api_key":  "sk-secret-never-echo",
		"model":    "",
	}, nil, cookies)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /ai/probe status=%d body=%s", rec.Code, rec.Body.String())
	}
	if strings.Contains(rec.Body.String(), "sk-secret-never-echo") {
		t.Fatalf("POST /ai/probe leaked api key in response: %s", rec.Body.String())
	}
}

func TestDesktopDirectoriesFSBrowseInboxMobileAccessBackupsAndPeopleCollections(t *testing.T) {
	h := newIOSTestHarness(t)
	webHandler := h.server.WebHandler(newWebTestFS())

	// 1. Directories GET / POST / DELETE
	newVidDir := t.TempDir()
	newImgDir := t.TempDir()
	rec := doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/directories", "127.0.0.1:51234", map[string]string{
		"kind":  "video",
		"path":  newVidDir,
		"alias": "Anime",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST video dir status=%d body=%s", rec.Code, rec.Body.String())
	}
	var dirResp struct {
		OK               bool                   `json:"ok"`
		VideoDirectories []models.ScanDirectory `json:"video_directories"`
		ImageDirectories []models.ImageDirectory `json:"image_directories"`
	}
	decodeTestJSON(t, rec, &dirResp)
	var addedVidID uint
	for _, d := range dirResp.VideoDirectories {
		if d.Path == newVidDir && d.Alias == "Anime" {
			addedVidID = d.ID
		}
	}
	if !dirResp.OK || addedVidID == 0 {
		t.Fatalf("expected added video dir with alias, got %+v", dirResp)
	}

	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/directories", "127.0.0.1:51234", map[string]string{
		"kind":  "image",
		"path":  newImgDir,
		"alias": "Photos",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST image dir status=%d body=%s", rec.Code, rec.Body.String())
	}
	decodeTestJSON(t, rec, &dirResp)
	var addedImgID uint
	for _, d := range dirResp.ImageDirectories {
		if d.Path == newImgDir {
			addedImgID = d.ID
		}
	}
	if addedImgID == 0 {
		t.Fatalf("expected added image dir, got %+v", dirResp)
	}

	rec = doWebReq(t, webHandler, http.MethodDelete, fmt.Sprintf("/api/ios/v1/directories/%d?kind=video", addedVidID), "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("DELETE video dir status=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = doWebReq(t, webHandler, http.MethodDelete, fmt.Sprintf("/api/ios/v1/directories/%d?kind=image", addedImgID), "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("DELETE image dir status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 2. FS Browse: lists ONLY non-hidden subdirectories, never files or dotdirs.
	browseRoot := t.TempDir()
	_ = os.Mkdir(filepath.Join(browseRoot, "Movies"), 0755)
	_ = os.Mkdir(filepath.Join(browseRoot, "Anime"), 0755)
	_ = os.Mkdir(filepath.Join(browseRoot, ".ssh"), 0700)
	_ = os.WriteFile(filepath.Join(browseRoot, "secret.txt"), []byte("nope"), 0600)

	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/fs/browse?path="+browseRoot, "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("fs/browse status=%d body=%s", rec.Code, rec.Body.String())
	}
	var browseResp struct {
		CurrentPath string                 `json:"current_path"`
		ParentPath  string                 `json:"parent_path"`
		Entries     []desktopFSBrowseEntry `json:"entries"`
	}
	decodeTestJSON(t, rec, &browseResp)
	if len(browseResp.Entries) != 2 || browseResp.Entries[0].Name != "Anime" || browseResp.Entries[1].Name != "Movies" {
		t.Fatalf("expected only [Anime, Movies], got %+v", browseResp.Entries)
	}

	// 3. Inbox & AI Tags approval/rejection
	tag := models.Tag{Name: "Sci-Fi", Color: "#E5A93C"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatalf("create tag: %v", err)
	}
	c1 := models.AITagCandidate{
		VideoID:        h.video.ID,
		SuggestedName:  "Sci-Fi",
		NormalizedName: "sci-fi",
		MatchedTagID:   &tag.ID,
		CandidateKind:  models.AITagCandidateKindExisting,
		Confidence:     models.AITagConfidenceHigh,
		Status:         models.AITagCandidateStatusPending,
	}
	c2 := models.AITagCandidate{
		VideoID:            h.video.ID,
		SuggestedName:      "Neo-Noir",
		NormalizedName:     "neo-noir",
		CandidateKind:      models.AITagCandidateKindStructuredFacet,
		SuggestedNamespace: "氛围",
		Confidence:         models.AITagConfidenceMedium,
		Status:             models.AITagCandidateStatusPending,
	}
	c3 := models.AITagCandidate{
		VideoID:        h.video.ID,
		SuggestedName:  "NoiseTag",
		NormalizedName: "noisetag",
		CandidateKind:  models.AITagCandidateKindStructuredFacet,
		Confidence:     models.AITagConfidenceLow,
		Status:         models.AITagCandidateStatusPending,
	}
	if err := database.DB.Create(&c1).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&c2).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&c3).Error; err != nil {
		t.Fatal(err)
	}

	rec = doWebReq(t, webHandler, http.MethodGet, "/api/ios/v1/inbox", "127.0.0.1:51234", nil, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /inbox status=%d body=%s", rec.Code, rec.Body.String())
	}
	var inboxResp struct {
		PendingAITags []desktopInboxAITagItem `json:"pending_ai_tags"`
		PendingTotal  int64                   `json:"pending_total"`
	}
	decodeTestJSON(t, rec, &inboxResp)
	if inboxResp.PendingTotal != 3 || len(inboxResp.PendingAITags) != 3 {
		t.Fatalf("expected 3 pending tags, got total=%d len=%d", inboxResp.PendingTotal, len(inboxResp.PendingAITags))
	}
	if inboxResp.PendingAITags[0].VideoTitle != "Sample Movie" ||
		inboxResp.PendingAITags[0].ThumbPath != fmt.Sprintf("/api/ios/v1/thumb/video/%d", h.video.ID) {
		t.Fatalf("unexpected enriched inbox item: %+v", inboxResp.PendingAITags[0])
	}

	// approve_batch for matched tag + structured_facet
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/inbox/ai-tags", "127.0.0.1:51234", map[string]any{
		"action":        "approve_batch",
		"candidate_ids": []uint{c1.ID, c2.ID},
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("approve_batch status=%d body=%s", rec.Code, rec.Body.String())
	}
	var actionResp struct {
		OK        bool `json:"ok"`
		Processed int  `json:"processed"`
	}
	decodeTestJSON(t, rec, &actionResp)
	if !actionResp.OK || actionResp.Processed != 2 {
		t.Fatalf("unexpected approve_batch response: %+v", actionResp)
	}

	// reject single candidate
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/inbox/ai-tags", "127.0.0.1:51234", map[string]any{
		"action":       "reject",
		"candidate_id": c3.ID,
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("reject status=%d body=%s", rec.Code, rec.Body.String())
	}

	// 4. Mobile access (set PIN, clear PIN, disable/enable)
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/mobile-access", "127.0.0.1:51234", map[string]any{
		"enabled": true,
		"pin":     "789012",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /mobile-access status=%d body=%s", rec.Code, rec.Body.String())
	}
	var pairing services.IOSPairingInfo
	decodeTestJSON(t, rec, &pairing)
	if !pairing.Enabled || !pairing.PINSet {
		t.Fatalf("expected enabled=true pin_set=true, got %+v", pairing)
	}
	// Authenticate with the new PIN before clearing it.
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/auth", "127.0.0.1:51234", map[string]string{"pin": "789012"}, nil, nil)
	pinCookies := rec.Result().Cookies()
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/mobile-access", "127.0.0.1:51234", map[string]any{
		"clear_pin": true,
	}, nil, pinCookies)
	if rec.Code != http.StatusOK {
		t.Fatalf("clear_pin status=%d body=%s", rec.Code, rec.Body.String())
	}
	decodeTestJSON(t, rec, &pairing)
	if pairing.PINSet {
		t.Fatalf("expected pin_set=false after clear_pin")
	}

	// 5. Backups POST
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/backups", "127.0.0.1:51234", map[string]string{"action": "create"}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /backups status=%d body=%s", rec.Code, rec.Body.String())
	}
	var backupResp struct {
		OK      bool                  `json:"ok"`
		Backups []services.BackupFile `json:"backups"`
	}
	decodeTestJSON(t, rec, &backupResp)
	if !backupResp.OK || len(backupResp.Backups) == 0 {
		t.Fatalf("expected at least 1 backup, got %+v", backupResp)
	}

	// 6. People & Collections POST / PATCH
	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/people", "127.0.0.1:51234", map[string]string{
		"display_name":  "Akira Kurosawa",
		"original_name": "黒澤明",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /people status=%d body=%s", rec.Code, rec.Body.String())
	}
	var personResp struct {
		Person models.Person `json:"person"`
	}
	decodeTestJSON(t, rec, &personResp)
	if personResp.Person.ID == 0 || personResp.Person.DisplayName != "Akira Kurosawa" {
		t.Fatalf("unexpected person create: %+v", personResp)
	}
	rec = doWebReq(t, webHandler, http.MethodPatch, fmt.Sprintf("/api/ios/v1/people/%d", personResp.Person.ID), "127.0.0.1:51234", map[string]string{
		"display_name":  "Kurosawa Akira",
		"original_name": "黒澤明",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("PATCH /people/{id} status=%d body=%s", rec.Code, rec.Body.String())
	}

	rec = doWebReq(t, webHandler, http.MethodPost, "/api/ios/v1/collections", "127.0.0.1:51234", map[string]string{
		"name":        "Criterion Picks",
		"description": "Classics",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /collections status=%d body=%s", rec.Code, rec.Body.String())
	}
	var colResp struct {
		Collection models.MediaCollection `json:"collection"`
	}
	decodeTestJSON(t, rec, &colResp)
	if colResp.Collection.ID == 0 || colResp.Collection.Name != "Criterion Picks" {
		t.Fatalf("unexpected collection create: %+v", colResp)
	}
	rec = doWebReq(t, webHandler, http.MethodPatch, fmt.Sprintf("/api/ios/v1/collections/%d", colResp.Collection.ID), "127.0.0.1:51234", map[string]string{
		"name":        "Criterion Favorites",
		"description": "Updated",
	}, nil, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("PATCH /collections/{id} status=%d body=%s", rec.Code, rec.Body.String())
	}
}

func TestHeadlessDaemonStartAndGracefulShutdown(t *testing.T) {
	homeDir := t.TempDir()
	t.Setenv("HOME", homeDir)
	t.Setenv("DB_BACKEND", "sqlite")
	t.Setenv("SQLITE_PATH", filepath.Join(homeDir, ".CineInsight", "headless_test.db"))

	var out bytes.Buffer
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	daemon, err := StartHeadless(ctx, HeadlessConfig{
		ListenAddr:    "127.0.0.1:0",
		IOSPort:       0,
		EmbeddedWebFS: newWebTestFS(),
		Output:        &out,
	})
	if err != nil {
		t.Fatalf("StartHeadless: %v", err)
	}
	client := &http.Client{Transport: &http.Transport{}}
	defer func() {
		client.CloseIdleConnections()
		shutdownCtx, shutdownCancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer shutdownCancel()
		if err := daemon.Shutdown(shutdownCtx); err != nil {
			t.Errorf("Shutdown: %v", err)
		}
	}()

	// HTTP :18090 loopback ping & SPA index
	resp, err := client.Get("http://" + daemon.ListenAddr + "/api/ios/v1/ping")
	if err != nil {
		t.Fatalf("HTTP ping: %v", err)
	}
	_, _ = io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("HTTP ping status=%d", resp.StatusCode)
	}
	resp, err = client.Get("http://" + daemon.ListenAddr + "/")
	if err != nil {
		t.Fatalf("HTTP SPA: %v", err)
	}
	bodyBytes, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.Contains(string(bodyBytes), "CineInsight SPA") {
		t.Fatalf("HTTP SPA status=%d body=%s", resp.StatusCode, string(bodyBytes))
	}

	// On a fresh DB (ShortFeedEnabled=false), :18445 TLS must NOT start on boot (honors ShouldStart).
	if daemon.IOSPort != 0 {
		t.Fatalf("expected TLS iOS server not started when mobile access is disabled, got port=%d", daemon.IOSPort)
	}

	// Enabling mobile access dynamically starts the TLS iOS server on an ephemeral port.
	enableReq, _ := http.NewRequest(http.MethodPost, "http://"+daemon.ListenAddr+"/api/ios/v1/mobile-access", strings.NewReader(`{"enabled":true}`))
	enableReq.Header.Set("Content-Type", "application/json")
	enableResp, err := client.Do(enableReq)
	if err != nil {
		t.Fatalf("enable mobile-access: %v", err)
	}
	var pairingInfo services.IOSPairingInfo
	if err := json.NewDecoder(enableResp.Body).Decode(&pairingInfo); err != nil {
		enableResp.Body.Close()
		t.Fatalf("decode pairing info: %v", err)
	}
	enableResp.Body.Close()
	if enableResp.StatusCode != http.StatusOK || !pairingInfo.Enabled || !pairingInfo.Running || pairingInfo.Port == 0 {
		t.Fatalf("expected dynamic TLS start, status=%d info=%+v", enableResp.StatusCode, pairingInfo)
	}

	// HTTPS TLS ping with pairing key succeeds on dynamically started port.
	tlsClient := &http.Client{
		Transport: &http.Transport{
			TLSClientConfig: &tls.Config{InsecureSkipVerify: true},
		},
	}
	defer tlsClient.CloseIdleConnections()
	req, _ := http.NewRequest(http.MethodGet, fmt.Sprintf("https://127.0.0.1:%d/api/ios/v1/ping", pairingInfo.Port), nil)
	req.Header.Set("X-CineInsight-iOS", daemon.API.identity.Key)
	resp, err = tlsClient.Do(req)
	if err != nil {
		t.Fatalf("HTTPS ping: %v", err)
	}
	_, _ = io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("HTTPS ping status=%d", resp.StatusCode)
	}

	// Disabling mobile access (:18445) MUST NOT kill :18090 SSE stream!
	disableReq, _ := http.NewRequest(http.MethodPost, "http://"+daemon.ListenAddr+"/api/ios/v1/mobile-access", strings.NewReader(`{"enabled":false}`))
	disableReq.Header.Set("Content-Type", "application/json")
	disableResp, err := client.Do(disableReq)
	if err != nil {
		t.Fatalf("disable mobile-access: %v", err)
	}
	_, _ = io.Copy(io.Discard, disableResp.Body)
	disableResp.Body.Close()
	if disableResp.StatusCode != http.StatusOK {
		t.Fatalf("disable mobile-access status=%d", disableResp.StatusCode)
	}

	sseCtx, sseCancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer sseCancel()
	sseReq, _ := http.NewRequestWithContext(sseCtx, http.MethodGet, "http://"+daemon.ListenAddr+"/api/ios/v1/events", nil)
	sseResp, err := client.Do(sseReq)
	if err != nil {
		t.Fatalf("GET /events after disabling mobile access: %v", err)
	}
	defer sseResp.Body.Close()
	if sseResp.StatusCode != http.StatusOK {
		t.Fatalf("SSE status=%d, want 200", sseResp.StatusCode)
	}
	buf := make([]byte, 512)
	n, readErr := sseResp.Body.Read(buf)
	if readErr != nil || !strings.Contains(string(buf[:n]), "event:") {
		t.Fatalf("expected initial SSE frame, got n=%d err=%v body=%q", n, readErr, string(buf[:n]))
	}
	// Verify stream stays open (ignore any normal background SSE frames; only fail on premature EOF/error).
	eofCh := make(chan error, 1)
	go func() {
		drainBuf := make([]byte, 256)
		for {
			_, err := sseResp.Body.Read(drainBuf)
			if err != nil {
				eofCh <- err
				return
			}
		}
	}()
	select {
	case err := <-eofCh:
		t.Fatalf("SSE stream closed prematurely after disabling mobile access: %v", err)
	case <-time.After(150 * time.Millisecond):
		// Stream remained open as expected; cancel and wait for reader goroutine before Close().
		sseCancel()
		<-eofCh
	}
}
