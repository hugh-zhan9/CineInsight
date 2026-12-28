package app

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"video-master/database"
	"video-master/internal/mobile"
	"video-master/models"
	"video-master/services"
	"video-master/services/subtitleparser"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// tryHandleDesktopVideoRoute intercepts Desktop/Web subroutes under /api/ios/v1/videos/{id}/...
// Returns true if the route was handled.
func (s *iosHTTPServer) tryHandleDesktopVideoRoute(w http.ResponseWriter, r *http.Request, rest string) bool {
	parts := strings.Split(strings.Trim(rest, "/"), "/")
	if len(parts) != 2 {
		return false
	}
	sub := parts[1]
	if sub != "local-info" && sub != "content-analysis" && sub != "frame" && sub != "open-iina" && sub != "subtitle-generate" && sub != "qa" {
		return false
	}
	videoID, ok := parseIOSUintParam(parts[0])
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的视频 ID")
		return true
	}
	switch sub {
	case "local-info":
		s.handleDesktopVideoLocalInfo(w, r, videoID)
	case "content-analysis":
		s.handleDesktopVideoContentAnalysis(w, r, videoID)
	case "frame":
		s.handleDesktopVideoFrame(w, r, videoID)
	case "open-iina":
		s.handleDesktopVideoOpenIINA(w, r, videoID)
	case "subtitle-generate":
		s.handleDesktopVideoSubtitleGenerate(w, r, videoID)
	case "qa":
		s.handleDesktopVideoQA(w, r, videoID)
	}
	return true
}

func (s *iosHTTPServer) handleDesktopVideoLocalInfo(w http.ResponseWriter, r *http.Request, videoID uint) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if !isDirectLoopbackRequest(r) {
		writeIOSError(w, http.StatusForbidden, "loopback_only", "仅允许本机访问文件路径")
		return
	}
	if database.DB == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "database_unavailable", "数据库未就绪")
		return
	}
	var video models.Video
	if err := database.DB.WithContext(r.Context()).First(&video, videoID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "video_lookup_failed", err.Error())
		return
	}
	_, statErr := os.Stat(video.Path)
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"video_id":  video.ID,
		"path":      video.Path,
		"directory": video.Directory,
		"exists":    statErr == nil,
	})
}

func (s *iosHTTPServer) handleDesktopVideoOpenIINA(w http.ResponseWriter, r *http.Request, videoID uint) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if !isDirectLoopbackRequest(r) {
		writeIOSError(w, http.StatusForbidden, "loopback_only", "仅允许本机调用外部播放器")
		return
	}
	if s.app == nil || s.app.videoService == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "service_unavailable", "播放服务未就绪")
		return
	}
	if err := s.app.videoService.StartControlledPlayback(r.Context(), videoID); err != nil {
		writeIOSError(w, http.StatusConflict, "controlled_iina_unavailable", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true, "video_id": videoID, "mode": "iina_controlled"})
}

func (s *iosHTTPServer) handleDesktopVideoSubtitleGenerate(w http.ResponseWriter, r *http.Request, videoID uint) {
	if database.DB == nil || s.app == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "service_unavailable", "服务未就绪")
		return
	}
	var video models.Video
	if err := database.DB.WithContext(r.Context()).First(&video, videoID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "video_lookup_failed", err.Error())
		return
	}

	findActiveTask := func() (string, uint) {
		snap := s.app.GetSubtitleQueueState()
		if snap.ActiveTask != nil && snap.ActiveTask.VideoID == videoID {
			return string(snap.ActiveTask.Status), snap.ActiveTask.TaskID
		}
		for _, qt := range snap.QueuedTasks {
			if qt.VideoID == videoID {
				return string(qt.Status), qt.TaskID
			}
		}
		return "", 0
	}

	switch r.Method {
	case http.MethodGet:
		srtPath := subtitleparser.SRTPathForVideo(video.Path)
		srtInfo, srtErr := os.Stat(srtPath)
		hasSRT := srtErr == nil && srtInfo.Mode().IsRegular() && srtInfo.Size() > 0

		queueStatus, taskID := findActiveTask()
		var lastJob models.SubtitleJob
		lastJobStatus := ""
		lastJobMsg := ""
		if err := database.DB.WithContext(r.Context()).Where("video_id = ?", videoID).Order("id DESC").First(&lastJob).Error; err == nil {
			lastJobStatus = lastJob.Status
			lastJobMsg = lastJob.Message
		}

		appleSupported := runtime.GOOS == "darwin"
		if appleSupported {
			if statuses, err := s.app.GetSubtitleEngineStatuses(); err == nil {
				for _, st := range statuses {
					if st.Engine == services.SubtitleEngineApple {
						appleSupported = st.Available
						break
					}
				}
			}
		}

		resp := map[string]any{
			"video_id":        videoID,
			"has_subtitle":    hasSRT,
			"queue_status":    queueStatus,
			"task_id":         taskID,
			"last_job_status": lastJobStatus,
			"last_job_msg":    lastJobMsg,
			"supported":       runtime.GOOS == "darwin",
			"engine_ready":    appleSupported,
		}
		if isDirectLoopbackRequest(r) && hasSRT {
			resp["srt_path"] = srtPath
		}
		writeIOSJSON(w, http.StatusOK, resp)

	case http.MethodPost:
		var body struct {
			Action     string `json:"action"`
			SourceLang string `json:"source_lang"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		action := strings.TrimSpace(body.Action)
		if action == "" {
			action = "start"
		}

		if action == "cancel" {
			_, taskID := findActiveTask()
			if taskID > 0 {
				_ = s.app.CancelSubtitleTask(taskID)
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true, "cancelled": taskID > 0})
			return
		}

		if runtime.GOOS != "darwin" {
			writeIOSError(w, http.StatusBadRequest, "subtitle_engine_unsupported", "语音转写字幕仅在 macOS 本机引擎可用")
			return
		}

		if st, tid := findActiveTask(); st != "" {
			writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true, "queue_status": st, "task_id": tid})
			return
		}

		lang := strings.TrimSpace(body.SourceLang)
		if lang == "" {
			lang = "auto"
		}
		force := action == "force"
		go func(vid uint, srcLang string, forceGen bool) {
			req := services.SubtitleGenerateRequest{
				VideoID:    vid,
				Engine:     services.SubtitleEngineApple,
				SourceLang: srcLang,
			}
			var err error
			if forceGen {
				_, err = s.app.ForceGenerateSubtitle(req)
			} else {
				_, err = s.app.GenerateSubtitle(req)
			}
			if err == nil {
				services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceDesktop, []uint{vid}, nil)
			}
		}(videoID, lang, force)

		writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true, "queue_status": "queued"})

	default:
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
	}
}

func (s *iosHTTPServer) handleDesktopVideoContentAnalysis(w http.ResponseWriter, r *http.Request, videoID uint) {
	if database.DB == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "database_unavailable", "数据库未就绪")
		return
	}
	var video models.Video
	if err := database.DB.WithContext(r.Context()).Select("id").First(&video, videoID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "video_lookup_failed", err.Error())
		return
	}

	switch r.Method {
	case http.MethodGet:
		var routing *services.AIRoutingStatus
		if res := s.app.GetAIRoutingStatus(); res.Status == "ok" {
			routing = res.Data
		}
		var analysis *services.VideoContentAnalysisView
		if res := s.app.GetVideoContentAnalysis(videoID); res.Status == "ok" {
			analysis = res.Data
		}
		jobs := []models.VideoContentAnalysisJob{}
		if res := s.app.ListContentAnalysisJobs(services.ContentAnalysisJobQuery{
			VideoID: videoID,
			Limit:   20,
		}); res.Status == "ok" && res.Data != nil && res.Data.Items != nil {
			jobs = res.Data.Items
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"routing":  routing,
			"analysis": analysis,
			"jobs":     jobs,
		})
	case http.MethodPost:
		var body struct {
			Action         string `json:"action"`
			QualityTier    string `json:"quality_tier"`
			JobID          uint   `json:"job_id"`
			AllowPartial   bool   `json:"allow_partial"`
			Revision       uint64 `json:"revision"`
			ForceReanalyze bool   `json:"force_reanalyze"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		switch strings.TrimSpace(body.Action) {
		case "start":
			prep := s.app.PrepareContentAnalysis(services.PrepareContentAnalysisRequest{
				VideoID:     videoID,
				QualityTier: strings.TrimSpace(body.QualityTier),
			})
			if prep.Status != "ok" || prep.Data == nil {
				writeExperienceAPIError(w, prep.Error, "content_analysis_prepare_failed")
				return
			}
			start := s.app.StartContentAnalysis(services.StartContentAnalysisRequest{
				RequestID:           uuid.NewString(),
				VideoID:             videoID,
				SourceVersion:       prep.Data.SourceVersion,
				SubtitleFingerprint: prep.Data.SubtitleFingerprint,
				QualityTier:         prep.Data.QualityTier,
				PurposeRevision:     prep.Data.PurposeRevision,
				ConfirmedScope:      true,
				ForceReanalyze:      body.ForceReanalyze || prep.Data.ReusableExisting,
			})
			if start.Status != "ok" || start.Data == nil {
				writeExperienceAPIError(w, start.Error, "content_analysis_start_failed")
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"job_id":   start.Data.JobID,
				"status":   start.Data.Status,
				"revision": start.Data.Revision,
			})
		case "resume":
			if body.JobID == 0 {
				writeIOSError(w, http.StatusBadRequest, "invalid_job_id", "缺少有效的任务 ID")
				return
			}
			purposeRevision := ""
			if routing := s.app.GetAIRoutingStatus(); routing.Status == "ok" && routing.Data != nil {
				if p, ok := routing.Data.Purposes[services.AIPurposeContentAnalysis]; ok {
					purposeRevision = p.Revision
				}
			}
			if purposeRevision == "" {
				writeIOSError(w, http.StatusBadRequest, "content_analysis_unavailable", "内容分析未启用或模型未配置")
				return
			}
			res := s.app.ResumeContentAnalysis(services.ResumeContentAnalysisRequest{
				JobID:           body.JobID,
				RequestID:       uuid.NewString(),
				PurposeRevision: purposeRevision,
				AllowPartial:    body.AllowPartial,
			})
			if res.Status != "ok" || res.Data == nil {
				writeExperienceAPIError(w, res.Error, "content_analysis_resume_failed")
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"job_id":   res.Data.JobID,
				"status":   res.Data.Status,
				"revision": res.Data.Revision,
			})
		case "cancel":
			if body.JobID == 0 {
				writeIOSError(w, http.StatusBadRequest, "invalid_job_id", "缺少有效的任务 ID")
				return
			}
			res := s.app.CancelContentAnalysis(body.JobID, body.Revision)
			if res.Status != "ok" || res.Data == nil {
				writeExperienceAPIError(w, res.Error, "content_analysis_cancel_failed")
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"changed": res.Data.Changed,
			})
		case "delete":
			res := s.app.DeleteVideoContentAnalysis(videoID)
			if res.Status != "ok" || res.Data == nil {
				writeExperienceAPIError(w, res.Error, "content_analysis_delete_failed")
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"changed": res.Data.Changed,
			})
		default:
			writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的内容分析操作")
		}
	default:
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
	}
}

func (s *iosHTTPServer) handleDesktopVideoQA(w http.ResponseWriter, r *http.Request, videoID uint) {
	if database.DB == nil || s.app == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "service_unavailable", "服务未就绪")
		return
	}
	var video models.Video
	if err := database.DB.WithContext(r.Context()).Select("id").First(&video, videoID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "video_lookup_failed", err.Error())
		return
	}

	w.Header().Set("Cache-Control", "no-store")
	switch r.Method {
	case http.MethodGet:
		prep := s.app.PrepareVideoQA(services.PrepareVideoQARequest{VideoID: videoID})
		if prep.Status != "ok" || prep.Data == nil {
			writeExperienceAPIError(w, prep.Error, "video_qa_prepare_failed")
			return
		}
		writeIOSJSON(w, http.StatusOK, prep.Data)

	case http.MethodPost:
		var body struct {
			Action              string `json:"action"`
			Question            string `json:"question"`
			SessionID           string `json:"session_id"`
			RequestID           string `json:"request_id"`
			SourceVersion       string `json:"source_version"`
			ProviderRevision    string `json:"provider_revision"`
			AnalysisFingerprint string `json:"analysis_fingerprint"`
			SubtitleFingerprint string `json:"subtitle_fingerprint"`
			AutoVisualInspect   *bool  `json:"auto_visual_inspect"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		action := strings.TrimSpace(body.Action)
		if action == "cancel" {
			requestID := strings.TrimSpace(body.RequestID)
			if requestID == "" {
				writeIOSError(w, http.StatusBadRequest, "video_qa_invalid", "缺少有效的问答请求 ID")
				return
			}
			res := s.app.CancelVideoQA(requestID)
			if res.Status != "ok" || res.Data == nil {
				writeExperienceAPIError(w, res.Error, "video_qa_cancel_failed")
				return
			}
			writeIOSJSON(w, http.StatusOK, res.Data)
			return
		}
		if action != "" && action != "ask" {
			writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的影片问答操作")
			return
		}

		requestID := strings.TrimSpace(body.RequestID)
		if requestID == "" {
			requestID = uuid.NewString()
		}
		sourceVersion := strings.TrimSpace(body.SourceVersion)
		providerRevision := strings.TrimSpace(body.ProviderRevision)
		analysisFP := strings.TrimSpace(body.AnalysisFingerprint)
		subtitleFP := strings.TrimSpace(body.SubtitleFingerprint)

		if sourceVersion == "" || providerRevision == "" {
			prep := s.app.PrepareVideoQA(services.PrepareVideoQARequest{VideoID: videoID})
			if prep.Status != "ok" || prep.Data == nil {
				writeExperienceAPIError(w, prep.Error, "video_qa_prepare_failed")
				return
			}
			if !prep.Data.CanAsk {
				switch prep.Data.UnavailableReason {
				case "qa_disabled":
					writeIOSError(w, http.StatusBadRequest, "video_qa_disabled", "视频内问答尚未开启，请先在 AI 设置中启用")
				case "source_unavailable":
					writeIOSError(w, http.StatusNotFound, "not_found", "原片不可用或已离开当前范围")
				case "analysis_and_subtitle_missing":
					writeIOSError(w, http.StatusBadRequest, "video_qa_unavailable", "请先为本片生成字幕或运行内容分析")
				default:
					writeIOSError(w, http.StatusBadRequest, "video_qa_unavailable", "请先配置可用的文本模型并准备本片内容分析或字幕")
				}
				return
			}
			if sourceVersion == "" {
				sourceVersion = prep.Data.SourceVersion
			}
			if providerRevision == "" {
				providerRevision = prep.Data.ProviderRevision
			}
			if analysisFP == "" {
				analysisFP = prep.Data.AnalysisFingerprint
			}
			if subtitleFP == "" {
				subtitleFP = prep.Data.SubtitleFingerprint
			}
		}

		autoVisualInspect := true
		if body.AutoVisualInspect != nil {
			autoVisualInspect = *body.AutoVisualInspect
		}

		askReq := services.AskVideoRequest{
			RequestID:                requestID,
			SessionID:                strings.TrimSpace(body.SessionID),
			VideoID:                  videoID,
			SourceVersion:            sourceVersion,
			AnalysisFingerprint:      analysisFP,
			SubtitleFingerprint:      subtitleFP,
			ProviderRevision:         providerRevision,
			Question:                 body.Question,
			ConfirmedDisclosure:      true,
			AutoToolLoop:             true,
			DisableAutoVisualInspect: !autoVisualInspect,
		}

		doneCh := make(chan struct{})
		watcherDone := make(chan struct{})
		go func() {
			defer close(watcherDone)
			select {
			case <-r.Context().Done():
				_ = s.app.CancelVideoQA(requestID)
			case <-doneCh:
			}
		}()
		res := s.app.AskVideo(askReq)
		close(doneCh)
		<-watcherDone

		if res.Status != "ok" || res.Data == nil {
			writeExperienceAPIError(w, res.Error, "video_qa_failed")
			return
		}
		writeIOSJSON(w, http.StatusOK, res.Data)

	default:
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
	}
}

func writeExperienceAPIError(w http.ResponseWriter, expErr *services.ExperienceError, fallbackCode string) {
	if expErr == nil {
		writeIOSError(w, http.StatusBadRequest, fallbackCode, "操作失败")
		return
	}
	code := strings.TrimSpace(expErr.Code)
	if code == "" {
		code = fallbackCode
	}
	msg := strings.TrimSpace(expErr.Message)
	if msg == "" {
		msg = "操作失败"
	}
	status := http.StatusBadRequest
	switch code {
	case "not_found", "content_analysis_not_found":
		status = http.StatusNotFound
	case "conflict", "content_analysis_conflict", "content_analysis_busy", "content_analysis_request_used", "video_qa_request_used", "video_qa_session_expired":
		status = http.StatusConflict
	case "dependency_unavailable", "database_unavailable":
		status = http.StatusServiceUnavailable
	case "dependency_timeout":
		status = http.StatusGatewayTimeout
	}
	writeIOSError(w, status, code, msg)
}

func (s *iosHTTPServer) handleDesktopVideoFrame(w http.ResponseWriter, r *http.Request, videoID uint) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	msRaw := strings.TrimSpace(r.URL.Query().Get("ms"))
	ms, err := strconv.ParseInt(msRaw, 10, 64)
	if err != nil || ms < 0 {
		writeIOSError(w, http.StatusBadRequest, "invalid_ms", "无效的时间戳参数")
		return
	}
	width := 320
	if wRaw := strings.TrimSpace(r.URL.Query().Get("w")); wRaw != "" {
		parsed, parseErr := strconv.Atoi(wRaw)
		if parseErr != nil || parsed < 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_width", "无效的宽度参数")
			return
		}
		if parsed > 0 {
			width = parsed
		}
	}
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	if s.app == nil || s.app.thumbnailService == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "thumbnail_unavailable", "缩略图服务不可用")
		return
	}
	data, modTime, err := s.app.thumbnailService.RenderFrameAt(r.Context(), videoID, ms, width)
	if err != nil {
		switch {
		case errors.Is(err, services.ErrFrameAtOutOfRange), errors.Is(err, os.ErrNotExist), errors.Is(err, gorm.ErrRecordNotFound):
			writeIOSError(w, http.StatusNotFound, "frame_not_found", "无法获取指定时刻的画面")
		default:
			writeIOSError(w, http.StatusInternalServerError, "frame_render_failed", err.Error())
		}
		return
	}
	w.Header().Set("Content-Type", "image/jpeg")
	w.Header().Set("Cache-Control", "private, max-age=300")
	http.ServeContent(w, r, "frame.jpg", modTime, bytes.NewReader(data))
}

func (s *iosHTTPServer) buildDesktopSettingsPayload() (map[string]any, error) {
	settingsObj, err := s.app.GetSettings()
	if err != nil {
		return nil, err
	}
	var routing *services.AIRoutingStatus
	if res := s.app.GetAIRoutingStatus(); res.Status == "ok" {
		routing = res.Data
	}
	pairing, _ := s.app.GetIOSPairingInfo()
	dbStatus := s.app.GetDatabaseBackendStatus()
	backups, err := s.app.ListDatabaseBackups()
	if err != nil || backups == nil {
		backups = []services.BackupFile{}
	}
	return map[string]any{
		"settings": settingsObj,
		"routing":  routing,
		"pairing":  pairing,
		"database": map[string]any{
			"backend": dbStatus.Backend,
			"backups": backups,
		},
	}, nil
}

func (s *iosHTTPServer) handleDesktopSettings(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		w.Header().Set("Cache-Control", "no-store")
		payload, err := s.buildDesktopSettingsPayload()
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "settings_load_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, payload)
	case http.MethodPut:
		w.Header().Set("Cache-Control", "no-store")
		if r.Body == nil {
			writeIOSError(w, http.StatusBadRequest, "invalid_json", "请求体不能为空")
			return
		}
		raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, iosMaxRequestBodyBytes))
		if err != nil {
			var tooLarge *http.MaxBytesError
			if errors.As(err, &tooLarge) {
				writeIOSError(w, http.StatusRequestEntityTooLarge, "body_too_large", "请求体过大")
				return
			}
			writeIOSError(w, http.StatusBadRequest, "invalid_json", "读取请求体失败")
			return
		}
		// Require a JSON object so partial merge-patch semantics are guaranteed.
		var patchKeys map[string]json.RawMessage
		if err := json.Unmarshal(raw, &patchKeys); err != nil || patchKeys == nil {
			writeIOSError(w, http.StatusBadRequest, "invalid_json", "设置更新必须是有效的 JSON 对象")
			return
		}

		current, err := s.app.GetSettings()
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "settings_load_failed", err.Error())
			return
		}
		merged := *current
		if err := json.Unmarshal(raw, &merged); err != nil {
			writeIOSError(w, http.StatusBadRequest, "invalid_json", "设置字段格式无效")
			return
		}
		// Never allow callers to alter primary key or protected non-general columns via merge-patch.
		merged.ID = current.ID
		merged.ShortFeedPINHash = current.ShortFeedPINHash
		merged.ShortFeedEnabled = current.ShortFeedEnabled
		merged.JellyfinPasswordHash = current.JellyfinPasswordHash
		merged.JellyfinServerID = current.JellyfinServerID
		merged.FavoritesUnifiedAt = current.FavoritesUnifiedAt
		merged.AutoStructureInitialCutoffID = current.AutoStructureInitialCutoffID
		if _, hasToken := patchKeys["browser_bridge_token"]; !hasToken {
			merged.BrowserBridgeToken = current.BrowserBridgeToken
		}

		if err := s.app.UpdateSettings(merged); err != nil {
			writeIOSError(w, http.StatusBadRequest, "settings_update_failed", err.Error())
			return
		}
		payload, err := s.buildDesktopSettingsPayload()
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "settings_load_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, payload)
	default:
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
	}
}

func (s *iosHTTPServer) handleDesktopAIProbe(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	var input services.AIConnectionProbeInput
	if !decodeIOSJSON(w, r, &input) {
		return
	}
	result := s.app.TestAICapabilityConnection(input)
	writeIOSJSON(w, http.StatusOK, result)
}

func (s *iosHTTPServer) listDesktopDirectories() ([]models.ScanDirectory, []models.ImageDirectory, error) {
	videoDirs, err := s.app.GetAllDirectories()
	if err != nil {
		return nil, nil, err
	}
	if videoDirs == nil {
		videoDirs = []models.ScanDirectory{}
	}
	imageDirs, err := s.app.GetAllImageDirectories()
	if err != nil {
		return nil, nil, err
	}
	if imageDirs == nil {
		imageDirs = []models.ImageDirectory{}
	}
	return videoDirs, imageDirs, nil
}

func (s *iosHTTPServer) handleDesktopDirectories(w http.ResponseWriter, r *http.Request, route string) {
	if route == "directories" {
		switch r.Method {
		case http.MethodGet:
			videoDirs, imageDirs, err := s.listDesktopDirectories()
			if err != nil {
				writeIOSError(w, http.StatusInternalServerError, "directories_load_failed", err.Error())
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"video_directories": videoDirs,
				"image_directories": imageDirs,
			})
		case http.MethodPost:
			var body struct {
				Kind  string `json:"kind"`
				Path  string `json:"path"`
				Alias string `json:"alias"`
			}
			if !decodeIOSJSON(w, r, &body) {
				return
			}
			dirPath := strings.TrimSpace(body.Path)
			if dirPath == "" {
				writeIOSError(w, http.StatusBadRequest, "invalid_path", "目录路径不能为空")
				return
			}
			alias := strings.TrimSpace(body.Alias)
			kind := strings.TrimSpace(body.Kind)
			if kind == "" {
				kind = "video"
			}
			switch kind {
			case "video":
				if _, err := s.app.AddDirectory(dirPath, alias); err != nil {
					writeIOSError(w, http.StatusBadRequest, "directory_add_failed", err.Error())
					return
				}
			case "image":
				if _, err := s.app.AddImageDirectory(dirPath, alias); err != nil {
					writeIOSError(w, http.StatusBadRequest, "directory_add_failed", err.Error())
					return
				}
			default:
				writeIOSError(w, http.StatusBadRequest, "invalid_kind", "目录类型仅支持 video 或 image")
				return
			}
			videoDirs, imageDirs, err := s.listDesktopDirectories()
			if err != nil {
				writeIOSError(w, http.StatusInternalServerError, "directories_load_failed", err.Error())
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"ok":                true,
				"video_directories": videoDirs,
				"image_directories": imageDirs,
			})
		default:
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		}
		return
	}

	rest := strings.TrimPrefix(route, "directories/")
	if strings.Contains(rest, "/") {
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
		return
	}
	if r.Method != http.MethodDelete {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	id, ok := parseIOSUintParam(rest)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的目录 ID")
		return
	}
	kind := strings.TrimSpace(r.URL.Query().Get("kind"))
	if kind == "" {
		kind = "video"
	}
	switch kind {
	case "video":
		if err := s.app.DeleteDirectory(id); err != nil {
			writeIOSError(w, http.StatusBadRequest, "directory_delete_failed", err.Error())
			return
		}
	case "image":
		if err := s.app.DeleteImageDirectory(id); err != nil {
			writeIOSError(w, http.StatusBadRequest, "directory_delete_failed", err.Error())
			return
		}
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_kind", "目录类型仅支持 video 或 image")
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true})
}

const windowsDrivesSentinel = "__drives__"

type desktopFSBrowseEntry struct {
	Name string `json:"name"`
	Path string `json:"path"`
}

func isASCIIAlpha(b byte) bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
}

// normalizeWindowsDriveBrowsePath normalizes bare drive inputs like "d:" or "d:/" to "D:\".
func normalizeWindowsDriveBrowsePath(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if len(trimmed) == 2 && isASCIIAlpha(trimmed[0]) && trimmed[1] == ':' {
		return strings.ToUpper(trimmed[:1]) + `:\`
	}
	if len(trimmed) == 3 && isASCIIAlpha(trimmed[0]) && trimmed[1] == ':' && (trimmed[2] == '/' || trimmed[2] == '\\') {
		return strings.ToUpper(trimmed[:1]) + `:\`
	}
	return trimmed
}

func parseLogicalDrivesMask(mask uint32) []string {
	drives := make([]string, 0, 8)
	for i := 0; i < 26; i++ {
		if mask&(1<<uint(i)) != 0 {
			drives = append(drives, fmt.Sprintf("%c:\\", 'A'+i))
		}
	}
	return drives
}

func shouldSkipDesktopBrowseEntry(name string, isWindows bool) bool {
	if name == "" || strings.HasPrefix(name, ".") {
		return true
	}
	if isWindows {
		if strings.HasPrefix(name, "$") || strings.EqualFold(name, "System Volume Information") {
			return true
		}
	}
	return false
}

func defaultBrowseDir() string {
	if info, err := os.Stat("/media"); err == nil && info.IsDir() {
		return "/media"
	}
	if home, err := os.UserHomeDir(); err == nil && strings.TrimSpace(home) != "" {
		return home
	}
	return string(os.PathSeparator)
}

func (s *iosHTTPServer) handleDesktopFSBrowse(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	target := strings.TrimSpace(r.URL.Query().Get("path"))
	if isWindowsFSBrowse() && target == windowsDrivesSentinel {
		entries, err := listWindowsLogicalDrives()
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "drives_unreadable", "无法读取系统磁盘列表")
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"current_path": "",
			"parent_path":  "",
			"entries":      entries,
		})
		return
	}
	if target == "" {
		target = defaultBrowseDir()
	}
	target = normalizeBrowseTarget(target)
	abs, err := filepath.Abs(filepath.Clean(target))
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "invalid_path", "无效的路径")
		return
	}
	info, err := os.Stat(abs)
	if err != nil {
		if os.IsNotExist(err) {
			writeIOSError(w, http.StatusNotFound, "path_not_found", "目录不存在")
			return
		}
		writeIOSError(w, http.StatusForbidden, "path_unreadable", "目录不可访问")
		return
	}
	if !info.IsDir() {
		writeIOSError(w, http.StatusBadRequest, "not_a_directory", "目标路径不是目录")
		return
	}
	dirEntries, err := os.ReadDir(abs)
	if err != nil {
		writeIOSError(w, http.StatusForbidden, "path_unreadable", "无法读取目录内容")
		return
	}

	entries := make([]desktopFSBrowseEntry, 0, len(dirEntries))
	for _, entry := range dirEntries {
		name := entry.Name()
		// Skip hidden dotfiles/dotdirs (.ssh, .gnupg, .aws, .CineInsight, etc.)
		if shouldSkipDesktopBrowseEntry(name, isWindowsFSBrowse()) {
			continue
		}
		childPath := filepath.Join(abs, name)
		isDir := entry.IsDir()
		if !isDir && entry.Type()&os.ModeSymlink != 0 {
			if targetInfo, statErr := os.Stat(childPath); statErr == nil && targetInfo.IsDir() {
				isDir = true
			}
		}
		if !isDir {
			continue
		}
		entries = append(entries, desktopFSBrowseEntry{
			Name: name,
			Path: childPath,
		})
	}
	sort.Slice(entries, func(i, j int) bool {
		return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
	})

	parent := parentBrowsePath(abs)
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"current_path": abs,
		"parent_path":  parent,
		"entries":      entries,
	})
}

type desktopInboxAITagItem struct {
	services.AITaggingReviewItem
	VideoTitle string `json:"video_title"`
	ThumbPath  string `json:"thumb_path"`
}

type desktopInboxImageAITagItem struct {
	ID             uint   `json:"id"`
	ImageID        uint   `json:"image_id"`
	ImageName      string `json:"image_name"`
	ThumbPath      string `json:"thumb_path"`
	SuggestedName  string `json:"suggested_name"`
	NormalizedName string `json:"normalized_name"`
	MatchedTagID   *uint  `json:"matched_tag_id,omitempty"`
	Confidence     string `json:"confidence"`
	Reasoning      string `json:"reasoning"`
	SourceSummary  string `json:"source_summary"`
	Status         string `json:"status"`
	CreatedAt      string `json:"created_at"`
}

func (s *iosHTTPServer) handleDesktopInbox(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	items := []desktopInboxAITagItem{}
	var videoPendingTotal, imagePendingTotal int64
	if database.DB != nil {
		_ = database.DB.WithContext(r.Context()).
			Table("ai_tag_candidates").
			Joins("JOIN videos ON videos.id = ai_tag_candidates.video_id AND videos.deleted_at IS NULL").
			Where("ai_tag_candidates.status = ?", models.AITagCandidateStatusPending).
			Count(&videoPendingTotal).Error
		if err := database.DB.WithContext(r.Context()).
			Table("image_ai_tag_candidates").
			Joins("JOIN images ON images.id = image_ai_tag_candidates.image_id AND images.deleted_at IS NULL").
			Where("image_ai_tag_candidates.status = ?", models.AITagCandidateStatusPending).
			Count(&imagePendingTotal).Error; err != nil {
			writeIOSError(w, http.StatusInternalServerError, "inbox_failed", err.Error())
			return
		}
	}
	if s.app != nil && s.app.aiTaggingService != nil {
		page, err := s.app.aiTaggingService.ListCandidatePage(0, "", models.AITagCandidateStatusPending, 0, 100)
		if err == nil && page != nil && len(page.Items) > 0 {
			items = make([]desktopInboxAITagItem, 0, len(page.Items))
			for _, item := range page.Items {
				if item.VideoDeleted {
					continue
				}
				title := ""
				if item.Video != nil {
					title = strings.TrimSpace(item.Video.DisplayTitle)
					if title == "" {
						title = item.Video.Name
					}
				}
				item.Video = nil
				items = append(items, desktopInboxAITagItem{
					AITaggingReviewItem: item,
					VideoTitle:          title,
					ThumbPath:           fmt.Sprintf("/api/ios/v1/thumb/video/%d", item.VideoID),
				})
			}
		}
	}
	if videoPendingTotal < int64(len(items)) {
		videoPendingTotal = int64(len(items))
	}
	imageItems := []desktopInboxImageAITagItem{}
	if imagePendingTotal > 0 {
		page, err := s.app.ListImageAITagCandidatePage(0, "", models.AITagCandidateStatusPending, 0, 100)
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "inbox_failed", err.Error())
			return
		}
		for _, item := range page.Items {
			if item.ImageDeleted {
				continue
			}
			var name string
			if item.Image != nil {
				name = item.Image.Name
			}
			imageItems = append(imageItems, desktopInboxImageAITagItem{
				ID: item.ID, ImageID: item.ImageID, ImageName: name,
				ThumbPath:     fmt.Sprintf("/api/ios/v1/thumb/image/%d", item.ImageID),
				SuggestedName: item.SuggestedName, NormalizedName: item.NormalizedName, MatchedTagID: item.MatchedTagID,
				Confidence: item.Confidence, Reasoning: item.Reasoning, SourceSummary: item.SourceSummary,
				Status: item.Status, CreatedAt: item.CreatedAt,
			})
		}
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"pending_ai_tags":       items,
		"pending_image_ai_tags": imageItems,
		"video_pending_total":   videoPendingTotal,
		"image_pending_total":   imagePendingTotal,
		"pending_total":         videoPendingTotal + imagePendingTotal,
	})
}

func (s *iosHTTPServer) approveDesktopCandidateByID(ctx context.Context, candidateID uint) (uint, error) {
	if database.DB == nil || s.app == nil || s.app.aiTaggingService == nil {
		return 0, errors.New("AI 审阅服务未初始化")
	}
	var candidate models.AITagCandidate
	if err := database.DB.WithContext(ctx).First(&candidate, candidateID).Error; err != nil {
		return 0, err
	}
	if strings.TrimSpace(candidate.CandidateKind) != models.AITagCandidateKindStructuredFacet &&
		candidate.MatchedTagID != nil && *candidate.MatchedTagID > 0 {
		if _, err := s.app.ApproveAITagCandidate(candidate.ID); err != nil {
			return 0, err
		}
		return candidate.VideoID, nil
	}
	if _, err := s.app.ApproveStructuredFacetCandidate(services.ApproveStructuredFacetRequest{CandidateID: candidate.ID}); err != nil {
		return 0, err
	}
	return candidate.VideoID, nil
}

func (s *iosHTTPServer) handleDesktopInboxAITags(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Kind         string `json:"kind"`
		Action       string `json:"action"`
		CandidateID  uint   `json:"candidate_id"`
		CandidateIDs []uint `json:"candidate_ids"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if body.Kind == "" {
		body.Kind = services.MediaStateKindVideo
	}
	if body.Kind != services.MediaStateKindVideo && body.Kind != services.MediaStateKindImage {
		writeIOSError(w, http.StatusBadRequest, "invalid_kind", "不支持的媒体类型")
		return
	}
	image := body.Kind == services.MediaStateKindImage
	if s.app == nil || (image && s.app.imageAITaggingService() == nil) || (!image && s.app.aiTaggingService == nil) {
		writeIOSError(w, http.StatusServiceUnavailable, "ai_review_unavailable", "AI 审阅服务未初始化")
		return
	}
	action := strings.TrimSpace(body.Action)

	var ids []uint
	switch action {
	case "approve", "reject":
		if body.CandidateID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_candidate_id", "无效的候选标签 ID")
			return
		}
		ids = []uint{body.CandidateID}
	case "approve_batch", "reject_batch":
		if len(body.CandidateIDs) == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_candidate_ids", "候选标签 ID 列表不能为空")
			return
		}
		ids = body.CandidateIDs
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的待审标签操作")
		return
	}

	processed := 0
	affected := map[uint]struct{}{}
	approve := action == "approve" || action == "approve_batch"
	var lastErr error
	for _, cid := range ids {
		if cid == 0 {
			continue
		}
		var mediaID uint
		var err error
		switch {
		case image && approve:
			var item *services.ImageAITaggingReviewItem
			item, err = s.app.ApproveImageAITagCandidate(cid)
			if err == nil {
				mediaID = item.ImageID
			}
		case image:
			err = s.app.RejectImageAITagCandidate(cid)
		case approve:
			mediaID, err = s.approveDesktopCandidateByID(r.Context(), cid)
		default:
			err = s.app.RejectAITagCandidate(cid)
		}
		if err != nil {
			lastErr = err
			continue
		}
		processed++
		if mediaID > 0 {
			affected[mediaID] = struct{}{}
		}
	}
	if processed == 0 && lastErr != nil {
		if errors.Is(lastErr, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "candidate_not_found", "待审标签不存在")
			return
		}
		writeIOSError(w, http.StatusBadRequest, "ai_tag_action_failed", lastErr.Error())
		return
	}
	if len(affected) > 0 {
		mediaIDs := make([]uint, 0, len(affected))
		for id := range affected {
			mediaIDs = append(mediaIDs, id)
		}
		services.PublishMediaStateChange(body.Kind, services.MediaStateActionTag, services.MediaStateSourceIOS, mediaIDs, nil)
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ok":        true,
		"processed": processed,
	})
}

func (s *iosHTTPServer) handleDesktopMobileAccess(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	var body struct {
		Enabled  *bool  `json:"enabled"`
		PIN      string `json:"pin"`
		ClearPIN bool   `json:"clear_pin"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}

	if body.ClearPIN {
		if err := s.app.ClearShortFeedPIN(); err != nil {
			writeIOSError(w, http.StatusBadRequest, "clear_pin_failed", err.Error())
			return
		}
	} else if len(body.PIN) > 0 {
		if len(body.PIN) < 4 {
			writeIOSError(w, http.StatusBadRequest, "invalid_pin", "PIN 长度不足")
			return
		}
		if err := s.app.SetShortFeedPIN(body.PIN); err != nil {
			writeIOSError(w, http.StatusBadRequest, "invalid_pin", err.Error())
			return
		}
	}

	if body.Enabled != nil {
		if assets != nil {
			if err := s.app.SetShortFeedEnabled(*body.Enabled); err != nil {
				writeIOSError(w, http.StatusBadRequest, "mobile_access_update_failed", err.Error())
				return
			}
		} else {
			// Headless mode (no embedded Wails frontend assets): toggle persistent flag and manage iOS TLS server directly.
			err := s.app.withShortFeedLifecycle(func() error {
				if err := s.app.shortFeedService.SetShortFeedEnabled(*body.Enabled); err != nil {
					return err
				}
				if *body.Enabled {
					if !s.isIOSTLSDisabled() {
						s.app.startIOSServerOnPortLocked(s.app.backgroundContext(), s.Port())
					}
				} else {
					s.app.stopIOSServerLocked()
				}
				return nil
			})
			if err != nil {
				writeIOSError(w, http.StatusBadRequest, "mobile_access_update_failed", err.Error())
				return
			}
		}
	}

	info, err := s.app.GetIOSPairingInfo()
	if err != nil {
		writeIOSError(w, http.StatusInternalServerError, "pairing_info_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, info)
}

func (s *iosHTTPServer) handleDesktopBackups(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Action string `json:"action"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if strings.TrimSpace(body.Action) != "create" {
		writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的备份操作")
		return
	}
	if _, err := s.app.CreateDatabaseBackup(); err != nil {
		writeIOSError(w, http.StatusInternalServerError, "backup_create_failed", err.Error())
		return
	}
	backups, err := s.app.ListDatabaseBackups()
	if err != nil || backups == nil {
		backups = []services.BackupFile{}
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"backups": backups,
	})
}

// tryHandleDesktopPeopleRoute handles POST /api/ios/v1/people and PATCH /api/ios/v1/people/{id}.
func (s *iosHTTPServer) tryHandleDesktopPeopleRoute(w http.ResponseWriter, r *http.Request, route string) bool {
	if route == "people" && r.Method == http.MethodPost {
		var body struct {
			DisplayName  string `json:"display_name"`
			OriginalName string `json:"original_name"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return true
		}
		person, err := s.app.CreatePerson(body.DisplayName, body.OriginalName)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "person_create_failed", err.Error())
			return true
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"person": person})
		return true
	}
	if strings.HasPrefix(route, "people/") && r.Method == http.MethodPatch {
		rest := strings.TrimPrefix(route, "people/")
		if strings.Contains(rest, "/") {
			return false
		}
		id, ok := parseIOSUintParam(rest)
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的人物 ID")
			return true
		}
		var body struct {
			DisplayName  string `json:"display_name"`
			OriginalName string `json:"original_name"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return true
		}
		person, err := s.app.UpdatePerson(id, body.DisplayName, body.OriginalName)
		if err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				writeIOSError(w, http.StatusNotFound, "person_not_found", "人物不存在")
				return true
			}
			writeIOSError(w, http.StatusBadRequest, "person_update_failed", err.Error())
			return true
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"person": person})
		return true
	}
	return false
}

// tryHandleDesktopCollectionsRoute handles POST /api/ios/v1/collections and PATCH /api/ios/v1/collections/{id}.
func (s *iosHTTPServer) tryHandleDesktopCollectionsRoute(w http.ResponseWriter, r *http.Request, route string) bool {
	if route == "collections" && r.Method == http.MethodPost {
		var body struct {
			Name        string `json:"name"`
			Description string `json:"description"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return true
		}
		col, err := s.app.CreateCollection(body.Name, body.Description)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "collection_create_failed", err.Error())
			return true
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"collection": col})
		return true
	}
	if strings.HasPrefix(route, "collections/") && r.Method == http.MethodPatch {
		rest := strings.TrimPrefix(route, "collections/")
		if strings.Contains(rest, "/") {
			return false
		}
		id, ok := parseIOSUintParam(rest)
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的作品集 ID")
			return true
		}
		var body struct {
			Name        string `json:"name"`
			Description string `json:"description"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return true
		}
		col, err := s.app.UpdateCollection(id, body.Name, body.Description)
		if err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				writeIOSError(w, http.StatusNotFound, "collection_not_found", "作品集不存在")
				return true
			}
			writeIOSError(w, http.StatusBadRequest, "collection_update_failed", err.Error())
			return true
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"collection": col})
		return true
	}
	return false
}
