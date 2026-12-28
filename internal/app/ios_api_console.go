package app

import (
	"context"
	"encoding/hex"
	"net/http"
	"strconv"
	"strings"
	"video-master/internal/browserbridge"
	"video-master/internal/bt"
	"video-master/models"
	"video-master/services"
)

func (s *iosHTTPServer) handleTasks(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"snapshot":               s.app.GetTaskCenterSnapshot(),
		"idle":                   s.app.GetIdleSchedulerStatus(),
		"enhancement_capability": s.app.GetEnhancementCapability(),
	})
}

func (s *iosHTTPServer) handleTasksAction(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Action       string            `json:"action"`
		TaskKey      string            `json:"task_key"`
		TaskID       uint              `json:"task_id"`
		VideoID      uint              `json:"video_id"`
		Scope        string            `json:"scope"`
		Engine       string            `json:"engine"`
		SourceLang   string            `json:"source_lang"`
		TargetLang   string            `json:"target_lang"`
		Mode         string            `json:"mode"`
		Profile      string            `json:"profile"`
		CopyMetadata bool              `json:"copy_metadata"`
		Rebuild      bool              `json:"rebuild"`
		Params       map[string]string `json:"params"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if len(body.Params) > 0 {
		if body.VideoID == 0 {
			if raw := strings.TrimSpace(body.Params["video_id"]); raw != "" {
				if v, err := strconv.ParseUint(raw, 10, 64); err == nil {
					body.VideoID = uint(v)
				}
			}
		}
		if body.TaskID == 0 {
			if raw := strings.TrimSpace(body.Params["task_id"]); raw != "" {
				if v, err := strconv.ParseUint(raw, 10, 64); err == nil {
					body.TaskID = uint(v)
				}
			}
		}
		if body.Scope == "" {
			body.Scope = strings.TrimSpace(body.Params["scope"])
		}
		if body.Engine == "" {
			body.Engine = strings.TrimSpace(body.Params["engine"])
		}
		if body.SourceLang == "" {
			body.SourceLang = strings.TrimSpace(body.Params["source_lang"])
		}
		if body.TargetLang == "" {
			body.TargetLang = strings.TrimSpace(body.Params["target_lang"])
		}
		if body.Mode == "" {
			body.Mode = strings.TrimSpace(body.Params["mode"])
		}
		if body.Profile == "" {
			body.Profile = strings.TrimSpace(body.Params["profile"])
		}
		if !body.Rebuild && strings.EqualFold(strings.TrimSpace(body.Params["rebuild"]), "true") {
			body.Rebuild = true
		}
	}

	switch strings.TrimSpace(body.Action) {
	case "scan_videos":
		res, err := s.app.SyncScanDirectories(services.ScanTriggerManual)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "scan_images":
		res, err := s.app.SyncImageDirectories()
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "technical_backfill":
		res, err := s.app.StartTechnicalBackfill()
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "ai_tagging", string(services.BackgroundTaskContentAnalysis):
		triggered := s.app.TriggerAITagging()
		writeIOSJSON(w, http.StatusOK, map[string]bool{"triggered": triggered})
	case "image_ai_tagging":
		res, err := s.app.StartImageAITagging()
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "face_analysis":
		scope := strings.TrimSpace(body.Scope)
		if scope == "" {
			scope = services.FaceAnalysisScopeAll
		}
		res, err := s.app.StartFaceAnalysis(scope)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "semantic_index":
		res, err := s.app.StartSemanticIndex(services.SemanticIndexBuildRequest{Rebuild: body.Rebuild})
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "scene_index":
		res, err := s.app.StartSceneIndex(services.SceneIndexRequest{})
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "local_metadata":
		res, err := s.app.StartLocalMetadataBackfill()
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "phash":
		res, err := s.app.StartPerceptualHashBackfill()
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case string(services.BackgroundTaskImagePerceptualHash):
		res, err := s.app.StartImagePerceptualHashBackfill()
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "run_gated_now":
		if strings.TrimSpace(body.TaskKey) == "" {
			writeIOSError(w, http.StatusBadRequest, "task_key_required", "需要指定 task_key")
			return
		}
		if err := s.app.RunGatedTaskNow(body.TaskKey); err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
	case "generate_subtitle":
		if body.VideoID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_video_id", "需要指定 video_id")
			return
		}
		engine := services.SubtitleEngine(strings.TrimSpace(body.Engine))
		if engine == "" {
			engine = services.SubtitleEngineApple
		}
		res, err := s.app.GenerateSubtitle(services.SubtitleGenerateRequest{
			VideoID:    body.VideoID,
			Engine:     engine,
			SourceLang: body.SourceLang,
		})
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "translate_subtitle":
		if body.VideoID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_video_id", "需要指定 video_id")
			return
		}
		targetLang := strings.TrimSpace(body.TargetLang)
		if targetLang == "" {
			targetLang = "zh"
		}
		mode := services.SubtitleTranslateMode(strings.TrimSpace(body.Mode))
		if mode == "" {
			mode = services.SubtitleTranslateModeBilingual
		}
		res, err := s.app.TranslateSubtitle(services.SubtitleTranslateRequest{
			VideoID:    body.VideoID,
			SourceLang: body.SourceLang,
			TargetLang: targetLang,
			Mode:       mode,
		})
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "enhance_video":
		if body.VideoID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_video_id", "需要指定 video_id")
			return
		}
		profile := strings.TrimSpace(body.Profile)
		if profile == "" {
			profile = models.EnhancementProfileGeneral
		}
		res, err := s.app.CreateEnhancementTask(services.EnhancementCreateRequest{
			VideoID:      body.VideoID,
			Profile:      profile,
			CopyMetadata: body.CopyMetadata,
		})
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "task_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "cancel":
		s.handleCancelTaskAction(w, body.TaskKey, body.TaskID)
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的任务操作")
	}
}

func (s *iosHTTPServer) handleCancelTaskAction(w http.ResponseWriter, taskKey string, taskID uint) {
	var err error
	switch strings.TrimSpace(taskKey) {
	case string(services.BackgroundTaskTechnical), "technical_backfill":
		err = s.app.CancelTechnicalBackfill()
	case string(services.BackgroundTaskPerceptualHash):
		err = s.app.CancelPerceptualHashBackfill()
	case string(services.BackgroundTaskLocalMetadata):
		err = s.app.CancelLocalMetadataBackfill()
		if err != nil {
			if exportErr := s.app.CancelLocalMetadataExport(); exportErr == nil {
				err = nil
			}
		}
	case "local_metadata_export":
		err = s.app.CancelLocalMetadataExport()
	case string(services.BackgroundTaskSemantic), "semantic_index":
		err = s.app.CancelSemanticIndex()
	case string(services.BackgroundTaskContentAnalysis):
		res := s.app.CancelAllContentAnalyses()
		if res.Error != nil {
			writeIOSError(w, http.StatusBadRequest, "cancel_failed", res.Error.Message)
			return
		}
	case string(services.BackgroundTaskImageAITagging):
		err = s.app.CancelImageAITagging()
	case string(services.BackgroundTaskFace), "face_analysis":
		err = s.app.CancelFaceAnalysis()
	case string(services.BackgroundTaskSceneIndex):
		err = s.app.CancelSceneIndex()
	case string(services.BackgroundTaskProxy):
		err = s.app.CancelPlaybackProxyTask()
	case string(services.BackgroundTaskImagePerceptualHash):
		err = s.app.CancelImagePerceptualHashBackfill()
	case string(services.BackgroundTaskImageJXL):
		err = s.app.CancelImageJXLBatch()
	case string(services.BackgroundTaskCleanup), "video_cleanup":
		err = s.app.CancelCleanupAnalysis()
	case "image_cleanup":
		err = s.app.CancelImageCleanupAnalysis()
	case string(services.BackgroundTaskSubtitle):
		if taskID > 0 {
			err = s.app.CancelSubtitleTask(taskID)
		} else {
			s.app.CancelSubtitle()
		}
	case string(services.BackgroundTaskEnhancement):
		if taskID == 0 {
			writeIOSError(w, http.StatusBadRequest, "task_id_required", "取消超分任务需要 task_id")
			return
		}
		err = s.app.CancelEnhancementTask(taskID)
	case "movie_chart":
		err = s.app.CancelMovieChartRefresh()
	case "collection_suggest":
		err = s.app.CancelCollectionSuggestionAnalysis()
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_task_key", "不支持取消的任务类型")
		return
	}
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "cancel_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]bool{"cancelled": true})
}

func (s *iosHTTPServer) handleQueue(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	limit := parseIOSIntQuery(r, "limit", 100)
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	queue, _ := s.app.GetPlaybackQueue(services.QueueQuery{Limit: limit})
	controlled, ctrlErr := s.app.GetControlledPlaybackState()
	var controlledPayload any
	if ctrlErr == nil {
		controlledPayload = controlled
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"queue":      queue,
		"controlled": controlledPayload,
	})
}

func (s *iosHTTPServer) handleQueueEdit(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		services.QueueEdit
		Revision uint64 `json:"revision"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	edit := body.QueueEdit
	if edit.Action == "append" {
		edit.Action = "append_videos"
	}
	if edit.ExpectedRevision == 0 && body.Revision > 0 {
		edit.ExpectedRevision = body.Revision
	}
	if edit.ExpectedRevision == 0 {
		if current, err := s.app.GetPlaybackQueue(services.QueueQuery{Limit: 1}); err == nil && current != nil {
			edit.ExpectedRevision = current.State.Revision
		}
	}
	if err := s.app.EditPlaybackQueue(edit); err != nil {
		writeIOSError(w, http.StatusBadRequest, "queue_edit_failed", err.Error())
		return
	}
	queue, _ := s.app.GetPlaybackQueue(services.QueueQuery{Limit: 100})
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ok":    true,
		"queue": queue,
	})
}

func (s *iosHTTPServer) handleRemotePlay(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		VideoID       uint   `json:"video_id"`
		QueueEntryID  uint   `json:"queue_entry_id"`
		QueueRevision uint64 `json:"queue_revision"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if body.QueueEntryID > 0 {
		if err := s.app.PlayPlaybackQueue(body.QueueEntryID, body.QueueRevision); err != nil {
			writeIOSError(w, http.StatusBadRequest, "remote_play_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}
	if body.VideoID > 0 {
		res, err := s.app.PlayVideo(body.VideoID)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "remote_play_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
		return
	}
	writeIOSError(w, http.StatusBadRequest, "invalid_request", "需要指定 video_id 或 queue_entry_id")
}

func (s *iosHTTPServer) handleRemoteControl(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Action   string `json:"action"`
		Token    string `json:"token"`
		Revision uint64 `json:"revision"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	var err error
	switch strings.TrimSpace(body.Action) {
	case "stop":
		if strings.TrimSpace(body.Token) != "" {
			err = s.app.StopPlaybackQueue(body.Token)
		} else {
			err = s.app.StopControlledPlayback()
		}
	case "next":
		err = s.app.NextPlaybackQueue(body.Token, body.Revision)
	case "pause", "resume", "toggle":
		err = s.app.ControlPlaybackQueue(body.Token, body.Action)
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的遥控操作")
		return
	}
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "remote_control_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *iosHTTPServer) handleBTStatus(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	conn, err := s.app.GetBTConnection()
	if err != nil {
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"ready":      false,
			"connection": nil,
			"indexers":   []bt.BTIndexerView{},
			"error":      err.Error(),
		})
		return
	}
	indexers, _ := s.app.ListBTIndexers()
	if indexers == nil {
		indexers = []bt.BTIndexerView{}
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ready":      true,
		"connection": conn,
		"indexers":   indexers,
	})
}

func (s *iosHTTPServer) handleBTSearch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	var indexerIDs []int
	if raw := strings.TrimSpace(r.URL.Query().Get("indexer_ids")); raw != "" {
		for _, part := range strings.Split(raw, ",") {
			if n, err := strconv.Atoi(strings.TrimSpace(part)); err == nil && n > 0 {
				indexerIDs = append(indexerIDs, n)
			}
		}
	}
	res, err := s.app.SearchBTResources(q, indexerIDs)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "bt_search_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, res)
}

func (s *iosHTTPServer) handleBTDetail(w http.ResponseWriter, r *http.Request, token string) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	detail, err := s.app.GetBTResourceDetail(token)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "bt_detail_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, detail)
}

func (s *iosHTTPServer) handleBTPoster(w http.ResponseWriter, r *http.Request, token string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	_, tokenErr := hex.DecodeString(strings.TrimPrefix(token, "ci-bt-"))
	if len(token) != 54 || !strings.HasPrefix(token, "ci-bt-") || tokenErr != nil {
		writeIOSError(w, http.StatusNotFound, "bt_poster_not_found", "海报不存在")
		return
	}
	ctx, cancel, err := s.app.btContext()
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "bt_poster_not_found", "海报不可用")
		return
	}
	defer cancel()
	stop := context.AfterFunc(r.Context(), cancel)
	defer stop()
	data, mimeType, err := s.app.bt.service.Poster(ctx, token)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "bt_poster_not_found", "海报不存在")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Type", mimeType)
	w.WriteHeader(http.StatusOK)
	if r.Method == http.MethodGet {
		_, _ = w.Write(data)
	}
}

func (s *iosHTTPServer) handleBTDetailImage(w http.ResponseWriter, r *http.Request, rest string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	parts := strings.Split(rest, "/")
	if len(parts) != 3 {
		writeIOSError(w, http.StatusNotFound, "bt_image_not_found", "图片不存在")
		return
	}
	token := parts[0]
	detailOrder, orderErr := strconv.ParseUint(parts[1], 10, 64)
	_, tokenErr := hex.DecodeString(strings.TrimPrefix(token, "ci-bt-"))
	index, idxErr := strconv.Atoi(parts[2])
	if len(token) != 54 || !strings.HasPrefix(token, "ci-bt-") || tokenErr != nil || orderErr != nil || idxErr != nil || detailOrder == 0 || index < 0 || index >= 16 {
		writeIOSError(w, http.StatusNotFound, "bt_image_not_found", "图片不存在")
		return
	}
	ctx, cancel, err := s.app.btContext()
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "bt_image_not_found", "图片不可用")
		return
	}
	defer cancel()
	stop := context.AfterFunc(r.Context(), cancel)
	defer stop()
	data, mimeType, err := s.app.bt.service.DetailImage(ctx, token, detailOrder, index)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "bt_image_not_found", "图片不存在")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Type", mimeType)
	w.WriteHeader(http.StatusOK)
	if r.Method == http.MethodGet {
		_, _ = w.Write(data)
	}
}

func (s *iosHTTPServer) handleBTPreview(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Token string `json:"token"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	view, err := s.app.PreviewBTResource(body.Token)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "bt_preview_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, view)
}

func (s *iosHTTPServer) handleBTSubmit(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		bt.BTSubmitRequest
		Token               string `json:"token"`
		SelectedFileIndexes []int  `json:"selected_file_indexes"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	req := body.BTSubmitRequest
	if strings.TrimSpace(req.DraftID) == "" && strings.TrimSpace(body.Token) != "" {
		preview, err := s.app.PreviewBTResource(strings.TrimSpace(body.Token))
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "bt_preview_failed", err.Error())
			return
		}
		req.DraftID = preview.ID
		req.ExpectedRevision = preview.Revision
		if len(req.SelectedFileIDs) == 0 {
			if len(body.SelectedFileIndexes) > 0 {
				for _, idx := range body.SelectedFileIndexes {
					if idx >= 0 && idx < len(preview.Files) && preview.Files[idx].Selectable {
						req.SelectedFileIDs = append(req.SelectedFileIDs, preview.Files[idx].ID)
					}
				}
			}
			if len(req.SelectedFileIDs) == 0 {
				for _, f := range preview.Files {
					if f.Selectable {
						req.SelectedFileIDs = append(req.SelectedFileIDs, f.ID)
					}
				}
			}
		}
	}
	view, err := s.app.SubmitBTDownload(req)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "bt_submit_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, view)
}

func (s *iosHTTPServer) handleBTControl(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		bt.BTControlRequest
		Revision    uint64 `json:"revision"`
		DeleteFiles *bool  `json:"delete_files"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	req := body.BTControlRequest
	if req.ExpectedRevision == 0 && body.Revision > 0 {
		req.ExpectedRevision = body.Revision
	}
	switch strings.TrimSpace(req.Action) {
	case "pause":
		req.Action = "stop"
	case "resume":
		req.Action = "start"
	case "delete":
		if body.DeleteFiles != nil && *body.DeleteFiles {
			req.Action = "cancel_delete"
		} else {
			req.Action = "cancel_stop"
		}
		req.Confirmed = true
	}
	view, err := s.app.ControlBTTask(req)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "bt_control_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, view)
}

func (s *iosHTTPServer) handleDownloads(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	btTasks, err := s.app.ListBTTasks("", 100)
	if err != nil || btTasks == nil {
		btTasks = []bt.BTTaskView{}
	}
	browserTasks := s.app.ListDownloadTasks()
	if browserTasks == nil {
		browserTasks = []browserbridge.BrowserDownloadTask{}
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"bt_tasks":      btTasks,
		"browser_tasks": browserTasks,
	})
}

func (s *iosHTTPServer) handleBrowserDownloadAction(w http.ResponseWriter, r *http.Request, rest string) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	parts := strings.Split(strings.Trim(rest, "/"), "/")
	if len(parts) != 2 || parts[1] != "action" || parts[0] == "" {
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
		return
	}
	taskID := parts[0]
	var body struct {
		Action  string `json:"action"`
		VideoID uint   `json:"video_id"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	switch strings.TrimSpace(body.Action) {
	case "cancel":
		if err := s.app.CancelBrowserDownloadTask(taskID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "download_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
	case "retry":
		res, err := s.app.RetryDownload(taskID)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "download_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "reimport":
		res, err := s.app.ReimportDownload(taskID)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "download_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "dismiss_duplicate":
		res, err := s.app.DismissDownloadDuplicate(taskID, body.VideoID)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "download_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	case "clear_duplicate":
		res, err := s.app.ClearDownloadDuplicate(taskID, body.VideoID)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "download_action_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, res)
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的下载操作")
	}
}
