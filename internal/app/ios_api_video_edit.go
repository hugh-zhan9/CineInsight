package app

import (
	"context"
	"errors"
	"net/http"
	"slices"
	"strconv"
	"strings"
	"time"

	"gorm.io/gorm"
	"video-master/internal/mobile"
	"video-master/models"
	"video-master/services"
)

func videoEditLocal(r *http.Request) bool {
	return isWebListenerRequest(r) && isDirectLoopbackRequest(r)
}

// 两个监听器均在认证前拒绝非本机编辑请求，避免返回要求登录的 401。
func rejectRemoteVideoEdit(w http.ResponseWriter, r *http.Request) bool {
	if !strings.HasPrefix(r.URL.Path, iosAPIPrefix+"video-edit/") || videoEditLocal(r) {
		return false
	}
	writeIOSError(w, http.StatusForbidden, "video_edit_local_only", "剪辑仅限本机访问")
	return true
}

func writeVideoEditError(w http.ResponseWriter, err error) {
	code := services.VideoEditErrorCode(err)
	status := http.StatusBadRequest
	switch {
	case errors.Is(err, context.DeadlineExceeded):
		writeIOSError(w, http.StatusGatewayTimeout, "video_edit_timeout", "视频编辑请求超时")
		return
	case code == "edit_project_not_found" || code == "source_missing" || code == "video_not_found" || code == "merge_directory_not_found":
		status = http.StatusNotFound
	case code == "edit_project_conflict":
		status = http.StatusConflict
	case code == "video_edit_unavailable":
		status = http.StatusServiceUnavailable
	case code == "":
		writeIOSError(w, http.StatusInternalServerError, "internal_error", "视频编辑请求失败")
		return
	}
	writeIOSError(w, status, code, editPublicText(strings.TrimPrefix(services.WithoutAbsolutePaths(err).Error(), code+": ")))
}

// 旧草稿标题和存量错误文案也可能含有本机绝对路径。
func editPublicText(text string) string {
	// 默认项目标题和预检文案也可能把路径紧接在中文标点后。
	text = strings.ReplaceAll(text, "：/", "： /")
	text = strings.ReplaceAll(text, "《/", "《 /")
	return services.WithoutAbsolutePaths(errors.New(text)).Error()
}

func scrubEditProject(view *services.EditProjectView) {
	view.Title = editPublicText(view.Title)
	if view.Recipe.Merge != nil {
		view.Recipe.Merge.OutputBaseName = editPublicText(view.Recipe.Merge.OutputBaseName)
		scrubMergeSources(view.Recipe.Merge.Sources)
	}
	view.ErrorMessage = editPublicText(view.ErrorMessage)
	if view.Analysis != nil {
		view.Analysis.Error = editPublicText(view.Analysis.Error)
	}
	for i := range view.Items {
		view.Items[i].OutputName = editPublicText(view.Items[i].OutputName)
		view.Items[i].ErrorMessage = editPublicText(view.Items[i].ErrorMessage)
	}
}

func scrubEditPreflight(pre *services.EditPreflight) {
	for _, issues := range [][]services.EditIssue{pre.Errors, pre.Warnings} {
		for i := range issues {
			issues[i].Message = editPublicText(issues[i].Message)
		}
	}
	for i := range pre.Sources {
		source := &pre.Sources[i]
		source.Name, source.Error = editPublicText(source.Name), editPublicText(source.Error)
		if source.Video != nil {
			source.Video.Title = editPublicText(source.Video.Title)
		}
		for _, streams := range [][]services.EditStreamInfo{source.Audio, source.Subtitles} {
			for j := range streams {
				streams[j].Title = editPublicText(streams[j].Title)
			}
		}
	}
	for _, conflict := range pre.Conflicts {
		for i := range conflict.Candidates {
			conflict.Candidates[i].Title = editPublicText(conflict.Candidates[i].Title)
		}
	}
	for _, out := range pre.Outputs {
		for _, tracks := range [][]services.EditOutputTrack{out.AudioTracks, out.SubtitleTracks} {
			for i := range tracks {
				tracks[i].Title = editPublicText(tracks[i].Title)
			}
		}
	}
}

func scrubMergeSources(sources []services.EditMergeSource) {
	for i := range sources {
		sources[i].ChapterTitle = editPublicText(sources[i].ChapterTitle)
	}
}

type mergeDirectory struct {
	DirID                   string  `json:"dir_id"`
	Name                    string  `json:"name"`
	VideoCount              int     `json:"video_count"`
	TotalDurationSeconds    float64 `json:"total_duration_seconds"`
	TotalSizeBytes          int64   `json:"total_size_bytes"`
	LandscapeCount          int     `json:"landscape_count"`
	PortraitCount           int     `json:"portrait_count"`
	SquareCount             int     `json:"square_count"`
	UnknownOrientationCount int     `json:"unknown_orientation_count"`
}

func (s *iosHTTPServer) handleVideoEdit(w http.ResponseWriter, r *http.Request, route string) {
	w.Header().Set("Cache-Control", "no-store")
	if s.app == nil {
		writeIOSError(w, 503, "video_edit_unavailable", "视频工作台未初始化")
		return
	}
	svc, err := s.app.videoEditService()
	if err != nil {
		writeIOSError(w, http.StatusServiceUnavailable, "video_edit_unavailable", strings.TrimPrefix(services.WithoutAbsolutePaths(err).Error(), "video_edit_unavailable: "))
		return
	}
	parts := strings.Split(route, "/")
	var id uint
	if len(parts) > 1 && parts[0] != "merge" {
		var ok bool
		id, ok = parseIOSUintParam(parts[1])
		if !ok || len(parts) > 3 || (len(parts) == 2 && parts[0] != "projects") || (len(parts) == 3 && parts[2] == "") {
			writeIOSError(w, 404, "not_found", "接口不存在")
			return
		}
		parts[1] = "{id}"
		route = strings.Join(parts, "/")
	}
	timeout := videoEditCallTimeout
	switch route {
	case "status":
		timeout = 5 * time.Second
	case "projects/{id}/sources", "merge/sort", "merge/preview", "projects/{id}/preflight", "projects/{id}/queue", "projects/{id}/requeue", "items/{id}/recover":
		timeout = videoEditPreflightTimeout
	case "videos/{id}/cut-suggestions":
		timeout = 120 * time.Second
	}
	ctx, cancel := context.WithTimeout(r.Context(), timeout)
	defer cancel()
	reply := func(value any, err error) {
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			err = ctx.Err()
		}
		if err != nil {
			writeVideoEditError(w, err)
			return
		}
		switch v := value.(type) {
		case *services.EditOpenProjectResult:
			scrubEditProject(v.Project)
		case *services.EditOpenResult:
			scrubEditProject(v.Project)
		case *services.EditProjectView:
			scrubEditProject(v)
		case *services.EditPreflight:
			scrubEditPreflight(v)
		case *services.EditQueueResult:
			scrubEditPreflight(v.Preflight)
			if v.Project != nil {
				scrubEditProject(v.Project)
			}
		}
		writeIOSJSON(w, http.StatusOK, value)
	}
	visible := func(ids ...uint) bool {
		for _, videoID := range ids {
			if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
				if errors.Is(err, gorm.ErrRecordNotFound) {
					writeIOSError(w, 404, "video_not_found", "视频不存在或不可访问")
				} else {
					reply(nil, err)
				}
				return false
			}
		}
		return true
	}
	ok := map[string]bool{"ok": true}
	switch r.Method + " " + route {
	case "POST open-project":
		var req struct {
			Kind     string `json:"kind"`
			VideoIDs []uint `json:"video_ids"`
		}
		if !decodeIOSJSON(w, r, &req) {
			return
		}
		if err := services.ValidateEditOpenSources(req.Kind, req.VideoIDs); err != nil {
			reply(nil, err)
			return
		}
		if visible(req.VideoIDs...) {
			reply(svc.OpenProject(ctx, req.Kind, req.VideoIDs))
		}
	case "GET projects/{id}/sources":
		sources, err := svc.ProjectSources(ctx, id)
		reply(map[string]any{"sources": sources}, err)
	case "POST projects/{id}/version-group":
		project, err := svc.GetProject(ctx, id)
		if err != nil {
			reply(nil, err)
			return
		}
		reply(services.NewVersionGroupService().LinkEditOutputs(ctx, project))
	case "POST merge/sort":
		var req services.SortEditMergeSourcesRequest
		if !decodeIOSJSON(w, r, &req) || !visible(req.VideoIDs...) {
			return
		}
		if !slices.Contains([]string{"natural", "duration", "recorded_at", "mtime"}, req.SortBy) {
			writeIOSError(w, 400, "recipe_invalid", "排序方式无效")
			return
		}
		sources, err := svc.SortEditMergeSources(ctx, req)
		scrubMergeSources(sources)
		reply(map[string]any{"sources": sources}, err)
	case "POST merge/discover":
		var req struct {
			MaxDurationSeconds float64 `json:"max_duration_seconds"`
			MinCount           int     `json:"min_count"`
		}
		if !decodeIOSJSON(w, r, &req) {
			return
		}
		got, err := svc.DiscoverShortVideoMergeDirs(ctx, services.ShortVideoMergeDiscoveryRequest{MaxDurationSeconds: req.MaxDurationSeconds, MinCount: req.MinCount})
		if err != nil {
			reply(nil, err)
			return
		}
		dirs := make([]mergeDirectory, len(got.Directories))
		for i, d := range got.Directories {
			dirs[i] = mergeDirectory{
				DirID: services.MergeDirectoryID(d.Directory), Name: editPublicText(d.Name), VideoCount: d.VideoCount,
				TotalDurationSeconds: d.TotalDurationSeconds, TotalSizeBytes: d.TotalSizeBytes,
				LandscapeCount: d.LandscapeCount, PortraitCount: d.PortraitCount,
				SquareCount: d.SquareCount, UnknownOrientationCount: d.UnknownOrientationCount,
			}
		}
		reply(map[string]any{"directories": dirs}, nil)
	case "POST merge/preview":
		var req struct {
			DirID              string  `json:"dir_id"`
			MaxDurationSeconds float64 `json:"max_duration_seconds"`
			SortBy             string  `json:"sort_by"`
			GroupMode          string  `json:"group_mode"`
		}
		if !decodeIOSJSON(w, r, &req) {
			return
		}
		preview, err := svc.PreviewMergeDirectory(ctx, req.DirID, services.ShortVideoMergeDirPreviewRequest{MaxDurationSeconds: req.MaxDurationSeconds, SortBy: req.SortBy, GroupMode: req.GroupMode})
		if err != nil {
			reply(nil, err)
			return
		}
		for i := range preview.Clips {
			c := &preview.Clips[i]
			c.Name, c.ChapterTitle = editPublicText(c.Name), editPublicText(c.ChapterTitle)
		}
		reply(map[string]any{
			"dir_id": req.DirID, "dir_name": editPublicText(preview.DirName), "sort_by": preview.SortBy,
			"descending": preview.Descending, "group_mode": preview.GroupMode, "clips": preview.Clips,
			"groups": preview.Groups, "ungrouped_video_ids": preview.UngroupedVideoIDs,
		}, nil)
	case "POST merge/create":
		var req services.BatchMergeProjectCreateRequest
		if !decodeIOSJSON(w, r, &req) {
			return
		}
		for i := range req.Groups {
			group := &req.Groups[i]
			if !visible(group.VideoIDs...) {
				return
			}
			group.Title = editPublicText(group.Title)
			group.OutputBaseName = editPublicText(group.OutputBaseName)
			for id, title := range group.ChapterTitles {
				group.ChapterTitles[id] = editPublicText(title)
			}
		}
		projects, err := svc.CreateBatchMergeProjects(ctx, req)
		for i := range projects {
			scrubEditProject(&projects[i])
		}
		reply(map[string]any{"projects": projects}, err)
	case "POST open":
		var req struct {
			VideoID uint `json:"video_id"`
		}
		if decodeIOSJSON(w, r, &req) && visible(req.VideoID) {
			reply(svc.OpenCrop(ctx, req.VideoID))
		}
	case "GET status":
		reply(svc.Status(ctx), nil)
	case "GET projects":
		list, err := svc.ListProjectsBefore(ctx, parseIOSUintQuery(r, "before_id", 0), parseIOSIntQuery(r, "limit", 0))
		for i := range list {
			list[i].Title = editPublicText(list[i].Title)
			list[i].HDTitle = editPublicText(list[i].HDTitle)
			list[i].ErrorMessage = editPublicText(list[i].ErrorMessage)
		}
		reply(map[string]any{"projects": list}, err)
	case "GET projects/{id}":
		reply(svc.GetProject(ctx, id))
	case "DELETE projects/{id}":
		reply(ok, svc.DeleteProject(ctx, id))
	case "PUT projects/{id}/recipe":
		var req services.EditRecipeUpdateRequest
		if !decodeIOSJSON(w, r, &req) || !visible(req.Recipe.VideoIDs()...) {
			return
		}
		req.ProjectID = id
		req.Title = editPublicText(req.Title)
		if req.Recipe.Merge != nil {
			scrubMergeSources(req.Recipe.Merge.Sources)
			req.Recipe.Merge.OutputBaseName = editPublicText(req.Recipe.Merge.OutputBaseName)
		}
		reply(svc.UpdateRecipe(ctx, req))
	case "POST projects/{id}/duplicate":
		reply(svc.DuplicateProject(ctx, id))
	case "POST projects/{id}/frame-position":
		var req services.EditFrameRequest
		if !decodeIOSJSON(w, r, &req) || !visible(req.VideoID) {
			return
		}
		req.ProjectID = id
		reply(svc.NavigateFrameWindow(ctx, req))
	case "POST projects/{id}/cancel":
		if svc.MemoryStatus().AnalyzingProjectID == id {
			reply(ok, svc.CancelAnalysis(ctx, id))
		} else {
			reply(ok, svc.CancelProject(ctx, id))
		}
	case "POST projects/{id}/analyze", "POST projects/{id}/detect-crop", "POST projects/{id}/preflight", "POST projects/{id}/queue", "POST projects/{id}/requeue":
		project, err := svc.GetProject(ctx, id)
		if err != nil {
			reply(nil, err)
			return
		}
		ids := project.Recipe.VideoIDs()
		if parts[2] != "analyze" && parts[2] != "detect-crop" {
			// 全跳过的集和续做时已完成的集都不参与本次导出。
			completed := map[int]bool{}
			if project.Status == models.VideoEditStatusPartial || project.Status == models.VideoEditStatusInterrupted || project.Status == models.VideoEditStatusFailed {
				for _, item := range project.Items {
					if item.Status == models.VideoEditStatusCompleted {
						completed[item.Seq] = true
					}
				}
			}
			ids = project.Recipe.PreflightVideoIDs(completed)
		}
		// 整季识别由服务逐集检查可见性，不可见的集记为 unreadable。
		season := parts[2] == "analyze" && project.Kind == models.VideoEditKindTrimIntro && len(project.Recipe.TrimIntro.Targets) > 0
		if !season && !visible(ids...) {
			return
		}
		switch parts[2] {
		case "analyze", "detect-crop":
			if parts[2] == "detect-crop" && project.Kind != models.VideoEditKindCrop {
				writeIOSError(w, 400, "analysis_not_applicable", "仅裁剪项目可检测画面")
				return
			}
			var req services.EditAnalyzeRequest
			if !decodeIOSJSON(w, r, &req) {
				return
			}
			req.ProjectID = id
			reply(svc.AnalyzeProject(ctx, req))
		case "preflight":
			reply(svc.PreflightProject(ctx, id))
		case "queue", "requeue":
			var req services.EditQueueRequest
			if !decodeIOSJSON(w, r, &req) {
				return
			}
			req.ProjectID = id
			if parts[2] == "queue" {
				reply(svc.QueueProject(ctx, req))
			} else {
				reply(svc.RequeueProject(ctx, req))
			}
		}
	case "POST items/{id}/recover":
		reply(svc.RetryReplacementRecovery(ctx, id))
	case "GET videos/{id}/still":
		if !visible(id) {
			return
		}
		q := r.URL.Query()
		ms, err := strconv.ParseInt(q.Get("ms"), 10, 64)
		var width int
		if err == nil && q.Has("w") {
			width, err = strconv.Atoi(q.Get("w"))
		}
		if err != nil || (q.Has("w") && width == 0) {
			writeIOSError(w, http.StatusBadRequest, "frame_invalid", "静帧参数无效")
			return
		}
		frame, err := svc.Still(ctx, id, ms, width)
		if err != nil {
			reply(nil, err)
			return
		}
		w.Header().Set("Content-Type", "image/jpeg")
		w.Header().Set("X-Frame-Width", strconv.Itoa(frame.Width))
		w.Header().Set("X-Frame-Height", strconv.Itoa(frame.Height))
		w.Write(frame.JPEG)
	case "GET videos/{id}/filmstrip":
		if !visible(id) {
			return
		}
		q := r.URL.Query()
		start, e1 := strconv.ParseInt(q.Get("start_ms"), 10, 64)
		end, e2 := strconv.ParseInt(q.Get("end_ms"), 10, 64)
		count, e3 := strconv.Atoi(q.Get("count"))
		width, e4 := strconv.Atoi(q.Get("w"))
		if e1 != nil || e2 != nil || e3 != nil || e4 != nil {
			writeIOSError(w, 400, "invalid_filmstrip", "胶片参数无效")
			return
		}
		reply(svc.Filmstrip(ctx, id, start, end, count, width))
	case "GET videos/{id}/cut-suggestions":
		if visible(id) {
			result, err := svc.CutSuggestions(ctx, id)
			if err != nil {
				reply(nil, err)
				return
			}
			// 比对用尽时限时，服务仍可返回已确认的章节。
			writeIOSJSON(w, http.StatusOK, result)
		}
	default:
		writeIOSError(w, 404, "not_found", "接口不存在")
	}
}

// 每条连接只排有限个事件。ready 只通知队列非空，网络写入在锁外完成。
type videoEditSubscriber struct {
	ready chan struct{}
	queue []services.VideoEditStateEvent
}

func (a *App) subscribeVideoEdit(sub *videoEditSubscriber) func() {
	a.videoEditEventsMu.Lock()
	defer a.videoEditEventsMu.Unlock()
	sub.ready = make(chan struct{}, 1)
	sub.queue = make([]services.VideoEditStateEvent, 0, 32)
	if a.editSubscribers == nil {
		a.editSubscribers = make(map[*videoEditSubscriber]struct{})
	}
	a.editSubscribers[sub] = struct{}{}
	return func() {
		a.videoEditEventsMu.Lock()
		delete(a.editSubscribers, sub)
		a.videoEditEventsMu.Unlock()
	}
}

func videoEditProgress(e services.VideoEditStateEvent) bool {
	return e.Status == models.VideoEditStatusAnalyzing || e.Status == models.VideoEditStatusRunning && (e.ItemStatus == "" || e.ItemStatus == models.VideoEditStatusRunning)
}

func (a *App) publishVideoEdit(event services.VideoEditStateEvent) {
	a.videoEditEventsMu.Lock()
	defer a.videoEditEventsMu.Unlock()
	for sub := range a.editSubscribers {
		if len(sub.queue) == cap(sub.queue) {
			i := slices.IndexFunc(sub.queue, videoEditProgress)
			if i < 0 {
				if videoEditProgress(event) {
					continue
				}
				i = 0
			}
			sub.queue = slices.Delete(sub.queue, i, i+1)
		}
		sub.queue = append(sub.queue, event)
		if len(sub.queue) == 1 {
			sub.ready <- struct{}{}
		}
	}
}

func (a *App) nextVideoEdit(sub *videoEditSubscriber) services.VideoEditStateEvent {
	a.videoEditEventsMu.Lock()
	defer a.videoEditEventsMu.Unlock()
	event := sub.queue[0]
	sub.queue = slices.Delete(sub.queue, 0, 1)
	if len(sub.queue) > 0 {
		sub.ready <- struct{}{}
	}
	return event
}
