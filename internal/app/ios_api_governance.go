package app

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
	"video-master/models"
	"video-master/services"
)

type desktopCleanupProgressDTO struct {
	Stage   string `json:"stage"`
	Message string `json:"message"`
	Current int    `json:"current"`
	Total   int    `json:"total"`
}

type desktopCleanupMediaItemDTO struct {
	ID             uint     `json:"id"`
	Title          string   `json:"title"`
	Name           string   `json:"name"`
	FolderName     string   `json:"folder_name"`
	Size           int64    `json:"size"`
	Duration       float64  `json:"duration"`
	Width          int      `json:"width"`
	Height         int      `json:"height"`
	Format         string   `json:"format"`
	ThumbPath      string   `json:"thumb_path"`
	CurationScore  int      `json:"curation_score"`
	CurationBadges []string `json:"curation_badges"`
}

type desktopCleanupGroupDTO struct {
	GroupKey                       string                       `json:"group_key"`
	Category                       string                       `json:"category"`
	Reason                         string                       `json:"reason"`
	DefaultSelectCandidates        bool                         `json:"default_select_candidates"`
	CanMergeMetadata               bool                         `json:"can_merge_metadata"`
	SkipPlaybackAndSubtitleOnMerge bool                         `json:"skip_playback_and_subtitle_on_merge"`
	DismissKind                    string                       `json:"dismiss_kind"`
	DismissCategory                string                       `json:"dismiss_category"`
	EstimatedSavings               int64                        `json:"estimated_savings"`
	Keeper                         *desktopCleanupMediaItemDTO  `json:"keeper"`
	Candidates                     []desktopCleanupMediaItemDTO `json:"candidates"`
}

type desktopCleanupScopeStatusDTO struct {
	Running             bool                      `json:"running"`
	Completed           bool                      `json:"completed"`
	Cancelled           bool                      `json:"cancelled"`
	Stale               bool                      `json:"stale"`
	Error               string                    `json:"error"`
	Progress            desktopCleanupProgressDTO `json:"progress"`
	StaleHashCount      int64                     `json:"stale_hash_count"`
	StaleFrameHashCount int64                     `json:"stale_frame_hash_count"`
	SkippedUnavailable  int                       `json:"skipped_unavailable"`
	TotalGroups         int                       `json:"total_groups"`
	TotalSavingsBytes   int64                     `json:"total_savings_bytes"`
	Groups              []desktopCleanupGroupDTO  `json:"groups"`
}

func cleanupBadges(c services.CleanupCuration) []string {
	badges := []string{}
	for _, badge := range []struct {
		show  bool
		label string
	}{
		{c.Favorite, "收藏"}, {c.Liked, "点赞"}, {c.Rating, "评分"}, {c.People, "人物"},
		{c.Tags, "标签"}, {c.Subtitle, "字幕"}, {c.Collections, "作品集"}, {c.Progress, "观看进度"},
	} {
		if badge.show {
			badges = append(badges, badge.label)
		}
	}
	return badges
}

func (d *desktopCleanupScopeStatusDTO) addGroup(g desktopCleanupGroupDTO) {
	if g.EstimatedSavings == 0 {
		for _, item := range g.Candidates {
			g.EstimatedSavings += item.Size
		}
	}
	d.Groups = append(d.Groups, g)
	d.TotalGroups++
	d.TotalSavingsBytes += g.EstimatedSavings
}

// Failed analyses can also include the underlying filesystem error in the progress message.
func cleanupStatusText(text string) string {
	if text == "" {
		return ""
	}
	return services.WithoutAbsolutePaths(errors.New(text)).Error()
}

func desktopVideoCleanupStatus(status *services.CleanupStatus) desktopCleanupScopeStatusDTO {
	p := status.Progress
	d := desktopCleanupScopeStatusDTO{
		Running: status.Running, Completed: status.Completed, Cancelled: status.Cancelled, Stale: status.Stale,
		Error:    cleanupStatusText(status.Error),
		Progress: desktopCleanupProgressDTO{Stage: p.Stage, Message: cleanupStatusText(p.Message), Current: p.Current, Total: p.Total},
		Groups:   []desktopCleanupGroupDTO{},
	}
	a := status.Analysis
	if a == nil {
		return d
	}
	d.StaleHashCount, d.StaleFrameHashCount, d.SkippedUnavailable = a.StaleHashCount, a.StaleFrameHashCount, a.SkippedUnavailable
	item := func(v models.Video) desktopCleanupMediaItemDTO {
		title := strings.TrimSpace(v.DisplayTitle)
		if title == "" {
			title = v.Name
		}
		c := a.Curation[v.ID]
		return desktopCleanupMediaItemDTO{
			ID: v.ID, Title: title, Name: v.Name, FolderName: filepath.Base(v.Directory),
			Size: v.Size, Duration: v.Duration, Width: v.Width, Height: v.Height,
			Format:        strings.ToLower(strings.TrimPrefix(filepath.Ext(v.Name), ".")),
			ThumbPath:     fmt.Sprintf("/api/ios/v1/thumb/video/%d", v.ID),
			CurationScore: c.Score(), CurationBadges: cleanupBadges(c),
		}
	}
	addDuplicates := func(groups []services.CleanupDuplicateGroup, category, dismiss string) {
		for _, g := range groups {
			keeper := item(g.Original)
			candidates := make([]desktopCleanupMediaItemDTO, len(g.Candidates))
			for i, v := range g.Candidates {
				candidates[i] = item(v)
			}
			d.addGroup(desktopCleanupGroupDTO{
				GroupKey: fmt.Sprintf("v_%s:%d", category, keeper.ID), Category: category, Reason: g.Reason,
				DefaultSelectCandidates: true, CanMergeMetadata: true, DismissKind: dismiss,
				Keeper: &keeper, Candidates: candidates,
			})
		}
	}
	addDuplicates(a.DuplicateGroups, "exact", "")
	addDuplicates(a.NearDuplicateGroups, "near", "video_near_group")
	for _, g := range a.SameSourceGroups {
		keeper := item(g.Preferred)
		d.addGroup(desktopCleanupGroupDTO{
			GroupKey: fmt.Sprintf("v_same:%d", g.RelationID), Category: "same_source", Reason: cleanupStatusText(g.Reason),
			DefaultSelectCandidates: true, CanMergeMetadata: true, EstimatedSavings: g.EstimatedSavings,
			Keeper: &keeper, Candidates: []desktopCleanupMediaItemDTO{item(g.Alternative)},
		})
	}
	for _, g := range a.ClipGroups {
		full := item(g.Full)
		d.addGroup(desktopCleanupGroupDTO{
			GroupKey: fmt.Sprintf("v_clip:%d:%d", g.Full.ID, g.Clip.ID), Category: "clip",
			Reason:                  fmt.Sprintf("匹配完整片 %.0f%%（起点 %.0fs）", g.MatchRate*100, g.OffsetSeconds),
			DefaultSelectCandidates: false, CanMergeMetadata: true, SkipPlaybackAndSubtitleOnMerge: true,
			Keeper: &full, Candidates: []desktopCleanupMediaItemDTO{item(g.Clip)}, EstimatedSavings: g.EstimatedSavings,
		})
	}
	addSingles := func(videos []models.Video, category, reason string) {
		for _, v := range videos {
			d.addGroup(desktopCleanupGroupDTO{
				GroupKey: fmt.Sprintf("v_%s:%d", category, v.ID), Category: category, Reason: reason,
				DismissKind: "video_single", DismissCategory: category, Candidates: []desktopCleanupMediaItemDTO{item(v)},
			})
		}
	}
	addSingles(a.LowDuration, "short", fmt.Sprintf("时长低于 %d 秒", a.Thresholds.ShortSeconds))
	addSingles(a.LowResolution, "low", fmt.Sprintf("分辨率低于 %d×%d", a.Thresholds.LowWidth, a.Thresholds.LowHeight))
	return d
}

func desktopImageCleanupItem(m services.ImageCleanupMember) desktopCleanupMediaItemDTO {
	size := m.FileSize
	if size <= 0 {
		size = m.Size
	}
	c := m.Curation
	return desktopCleanupMediaItemDTO{
		ID: m.ID, Title: m.Name, Name: m.Name, FolderName: filepath.Base(m.Directory),
		Size: size, Width: m.Width, Height: m.Height, Format: m.Format,
		ThumbPath: fmt.Sprintf("/api/ios/v1/thumb/image/%d", m.ID), CurationScore: c.Score(),
		CurationBadges: cleanupBadges(services.CleanupCuration{Favorite: c.Favorite, Rating: c.Rating, People: c.People, Tags: c.Tags}),
	}
}

func desktopImageCleanupStatus(status *services.ImageCleanupStatus) desktopCleanupScopeStatusDTO {
	p := status.Progress
	d := desktopCleanupScopeStatusDTO{
		Running: status.Running, Completed: status.Completed, Cancelled: status.Cancelled, Stale: status.Stale,
		Error:    cleanupStatusText(status.Error),
		Progress: desktopCleanupProgressDTO{Stage: p.Stage, Message: cleanupStatusText(p.Message), Current: p.Current, Total: p.Total},
		Groups:   []desktopCleanupGroupDTO{},
	}
	a := status.Analysis
	if a == nil {
		return d
	}
	d.StaleHashCount, d.SkippedUnavailable = a.StaleHashCount, a.SkippedUnavailable
	addDuplicates := func(groups []services.ImageCleanupDuplicateGroup, category, dismiss string) {
		for _, g := range groups {
			keeper := desktopImageCleanupItem(g.Original)
			candidates := make([]desktopCleanupMediaItemDTO, len(g.Candidates))
			for i, m := range g.Candidates {
				candidates[i] = desktopImageCleanupItem(m)
			}
			d.addGroup(desktopCleanupGroupDTO{
				GroupKey: fmt.Sprintf("i_%s:%d", category, keeper.ID), Category: category, Reason: g.Reason,
				DefaultSelectCandidates: true, CanMergeMetadata: true, SkipPlaybackAndSubtitleOnMerge: true,
				DismissKind: dismiss, Keeper: &keeper, Candidates: candidates,
			})
		}
	}
	addDuplicates(a.DuplicateGroups, "exact", "")
	addDuplicates(a.NearDuplicateGroups, "near", "image_near_group")
	return d
}

func (s *iosHTTPServer) handleDesktopCleanup(w http.ResponseWriter, r *http.Request, route string) {
	if route == "cleanup/status" {
		if r.Method != http.MethodGet {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"video": desktopVideoCleanupStatus(s.app.GetCleanupStatus()),
			"image": desktopImageCleanupStatus(s.app.GetImageCleanupStatus()),
		})
		return
	}
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var err error
	switch route {
	case "cleanup/execute":
		s.handleDesktopCleanupExecute(w, r)
		return
	case "cleanup/dismiss":
		var body struct {
			DismissKind string `json:"dismiss_kind"`
			IDs         []uint `json:"ids"`
			MemberID    uint   `json:"member_id"`
			Category    string `json:"category"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		switch body.DismissKind {
		case "video_near_group":
			err = s.app.DismissNearDuplicateGroup(body.IDs)
		case "video_near_member":
			err = s.app.DismissNearDuplicateMember(body.IDs, body.MemberID)
		case "video_single":
			if body.MemberID == 0 && len(body.IDs) > 0 {
				body.MemberID = body.IDs[0]
			}
			err = s.app.DismissCleanupVideo(body.MemberID, body.Category)
		case "image_near_group":
			err = s.app.DismissImageNearDuplicateGroup(body.IDs)
		case "image_near_member":
			err = s.app.DismissImageNearDuplicateMember(body.IDs, body.MemberID)
		default:
			writeIOSError(w, http.StatusBadRequest, "invalid_dismiss_kind", "不支持的忽略类型")
			return
		}
		if err == nil && strings.HasPrefix(body.DismissKind, "video_") {
			s.app.invalidateCleanupAnalysisFor(false)
		}
	case "cleanup/start", "cleanup/cancel":
		var body struct {
			Kind string `json:"kind"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		if body.Kind != "video" && body.Kind != "image" {
			writeIOSError(w, http.StatusBadRequest, "invalid_kind", "不支持的媒体类型")
			return
		}
		if route == "cleanup/cancel" {
			if body.Kind == "video" {
				err = s.app.CancelCleanupAnalysis()
			} else {
				err = s.app.CancelImageCleanupAnalysis()
			}
			break
		}

		var video *services.CleanupStatus
		var image *services.ImageCleanupStatus
		if body.Kind == "video" {
			video, err = s.app.StartCleanupAnalysisFromSettings()
			if err != nil {
				break
			}
			image = s.app.GetImageCleanupStatus()
		} else {
			image, err = s.app.StartImageCleanupAnalysis()
			if err != nil {
				break
			}
			video = s.app.GetCleanupStatus()
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"ok": true, "video": desktopVideoCleanupStatus(video), "image": desktopImageCleanupStatus(image),
		})
		return
	}
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "cleanup_failed", services.WithoutAbsolutePaths(err).Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *iosHTTPServer) handleDesktopCleanupExecute(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Kind       string `json:"kind"`
		DeleteFile bool   `json:"delete_file"`
		Merges     []struct {
			KeeperID          uint   `json:"keeper_id"`
			SourceIDs         []uint `json:"source_ids"`
			SkipPlaybackState bool   `json:"skip_playback_state"`
			SkipSubtitle      bool   `json:"skip_subtitle"`
		} `json:"merges"`
		DeleteIDs []uint `json:"delete_ids"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if body.Kind != "video" && body.Kind != "image" {
		writeIOSError(w, http.StatusBadRequest, "invalid_kind", "不支持的媒体类型")
		return
	}
	ids := make([]uint, 0, len(body.DeleteIDs))
	seen := make(map[uint]bool, len(body.DeleteIDs))
	for _, id := range body.DeleteIDs {
		if id != 0 && !seen[id] {
			ids = append(ids, id)
			seen[id] = true
		}
	}
	if len(ids) == 0 {
		writeIOSError(w, http.StatusBadRequest, "invalid_delete_ids", "请选择要删除的媒体")
		return
	}

	// Each merge commits independently. Never start deletion if any merge failed.
	merged := 0
	for _, m := range body.Merges {
		if m.KeeperID == 0 || len(m.SourceIDs) == 0 {
			continue
		}
		_, err := s.app.MergeMediaMetadata(body.Kind, m.KeeperID, m.SourceIDs, services.MediaMetadataMergeOptions{
			SkipPlaybackState: m.SkipPlaybackState, SkipSubtitle: m.SkipSubtitle,
		})
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "merge_failed", services.WithoutAbsolutePaths(err).Error())
			return
		}
		merged++
	}
	var result *services.BatchResult
	if body.Kind == "image" {
		result = s.app.DeleteImagesWithResult(ids, body.DeleteFile, "")
	} else {
		result = s.app.DeleteVideosWithResult(ids, body.DeleteFile, "")
	}
	unsupported := []uint{}
	removed := []uint{}
	for _, item := range result.Items {
		switch item.Code {
		case services.TrashResultTrashUnsupported:
			unsupported = append(unsupported, item.ID)
		case services.TrashResultOK, services.TrashResultFileMissing:
			removed = append(removed, item.ID)
		}
	}
	if result.Succeeded > 0 {
		services.PublishMediaStateChange(body.Kind, services.MediaStateActionDelete, services.MediaStateSourceIOS, nil, removed)
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ok": true, "merged_groups": merged, "requested": result.Requested, "succeeded": result.Succeeded,
		"failed": result.Failed, "removed_ids": removed, "trash_unsupported_ids": unsupported, "batch_id": result.BatchID,
	})
}

func (s *iosHTTPServer) handleDesktopLossless(w http.ResponseWriter, r *http.Request, route string) {
	if route == "images/lossless/status" {
		if r.Method != http.MethodGet {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"jxl": s.app.GetImageJXLStatus()})
		return
	}
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var response any
	var err error
	switch route {
	case "images/lossless/preview":
		var req services.ImageJXLPreviewRequest
		if !decodeIOSJSON(w, r, &req) {
			return
		}
		// Preview sets each display name to filepath.Base and keeps the directory for selection.
		response, err = s.app.PreviewImageJXLBatch(req)
	case "images/lossless/start":
		var req services.ImageJXLStartRequest
		if !decodeIOSJSON(w, r, &req) {
			return
		}
		if req.Effort <= 0 {
			req.Effort = 7
		}
		var status *services.ImageJXLStatus
		status, err = s.app.StartImageJXLBatch(req)
		response = map[string]any{"jxl": status}
	case "images/lossless/cancel":
		err = s.app.CancelImageJXLBatch()
		response = map[string]bool{"ok": true}
	case "images/lossless/single":
		var body struct {
			ImageID              uint   `json:"image_id"`
			Action               string `json:"action"`
			AllowPermanentDelete bool   `json:"allow_permanent_delete"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		switch body.Action {
		case "to_jxl", "repair_to_jxl", "restore_jpeg":
			response, err = s.desktopSingleJXL(body.ImageID, body.Action, body.AllowPermanentDelete)
		case "optimize_copy":
			response, err = s.desktopOptimizeCopy(r.Context(), body.ImageID)
		default:
			writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的无损处理操作")
			return
		}
	}
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "lossless_failed", services.WithoutAbsolutePaths(err).Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, response)
}

func (s *iosHTTPServer) desktopSingleJXL(id uint, action string, allowPermanentDelete bool) (map[string]any, error) {
	var before, after, saved int64
	var name, message string
	var skipped bool
	if action == "restore_jpeg" {
		res, err := s.app.RestoreImageJXLToJPEG(id, allowPermanentDelete)
		if err != nil {
			return nil, err
		}
		after, name, message = res.Size, res.Name, "已逐字节无损还原为原 JPG"
	} else {
		convert := s.app.ConvertSingleImageToJXL
		if action == "repair_to_jxl" {
			convert = s.app.RepairAndConvertSingleImageToJXL
		}
		res, err := convert(id, allowPermanentDelete)
		// Single-image conversion clears the error for skipped files and keeps its code.
		if (err == nil && res.ErrorCode == "no_savings") || (err != nil && strings.HasPrefix(err.Error(), "no_savings:")) {
			return map[string]any{
				"ok": true, "action": action, "skipped": true, "not_smaller": true,
				"bytes_before": res.BytesBefore, "bytes_after": res.BytesAfter, "bytes_saved": 0,
				"message": "已达最优无损体积，原文件保持不变",
			}, nil
		}
		if err != nil {
			if strings.HasPrefix(err.Error(), "corrupt_jpeg:") {
				return map[string]any{"ok": false, "action": action, "corrupt_jpeg_repairable": true, "message": err.Error()}, nil
			}
			return nil, err
		}
		before, after, saved, skipped, name = res.BytesBefore, res.BytesAfter, res.BytesSaved, res.Skipped, res.Name
		message = fmt.Sprintf("已无损转为 JXL，节省 %s", formatBytesShort(saved))
	}
	detail, _ := s.app.GetImageDetail(id)
	var card any
	if detail != nil {
		card = toIOSImageCard(detail.Image)
	}
	services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionMetadata, services.MediaStateSourceIOS, []uint{id}, nil)
	return map[string]any{
		"ok": true, "action": action, "skipped": skipped, "not_smaller": false, "corrupt_jpeg_repairable": false,
		"bytes_before": before, "bytes_after": after, "bytes_saved": saved,
		"saved_name": name, "message": message, "image": card,
	}, nil
}

func (s *iosHTTPServer) desktopOptimizeCopy(ctx context.Context, id uint) (map[string]any, error) {
	inspect, err := s.app.StartMediaProcessing(services.MediaProcessingRequest{Kind: "image", MediaID: id, Operation: "inspect"})
	if err != nil {
		return nil, err
	}
	defer s.app.ReleaseMediaProcessing(inspect.ID)
	view, err := s.app.StartMediaProcessing(services.MediaProcessingRequest{Kind: "image", MediaID: id, Operation: "compress", ParentID: inspect.ID})
	if err != nil {
		return nil, err
	}
	defer s.app.ReleaseMediaProcessing(view.ID)

	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	timeout := time.NewTimer(90 * time.Second)
	defer timeout.Stop()
	for view.State == "queued" || view.State == "running" {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-timeout.C:
			return nil, errors.New("无损压缩超时")
		case <-ticker.C:
			view, err = s.app.GetMediaProcessing(view.ID)
			if err != nil {
				return nil, err
			}
		}
	}
	if view.State == "not_smaller" {
		return map[string]any{
			"ok": true, "action": "optimize_copy", "skipped": true, "not_smaller": true,
			"bytes_before": view.SourceBytes, "bytes_after": view.SourceBytes, "bytes_saved": 0,
			"message": "没有进一步无损压缩空间，原图保持不变",
		}, nil
	}
	if view.State != "ready" {
		return nil, errors.New(view.Error)
	}
	svc := s.app.currentMediaProcessing()
	if svc == nil {
		return nil, errors.New("processing_expired: 处理会话已关闭")
	}
	dir, err := svc.ExportDirectory(view.ID)
	if err != nil {
		return nil, err
	}
	stem := strings.TrimSuffix(filepath.Base(view.Name), filepath.Ext(view.Name))
	for i := 1; i <= 99; i++ {
		name := stem + ".optimized"
		if i > 1 {
			name += fmt.Sprintf("-%d", i)
		}
		target := filepath.Join(dir, name+"."+view.Format)
		if _, err := os.Lstat(target); err == nil {
			continue
		} else if !os.IsNotExist(err) {
			return nil, err
		}
		if err := svc.Save(ctx, view.ID, target); err != nil {
			return nil, err
		}
		go func() { _, _ = s.app.SyncImageDirectories() }()
		saved := view.SourceBytes - view.OutputBytes
		return map[string]any{
			"ok": true, "action": "optimize_copy", "skipped": false, "not_smaller": false, "corrupt_jpeg_repairable": false,
			"bytes_before": view.SourceBytes, "bytes_after": view.OutputBytes, "bytes_saved": saved,
			"saved_name": filepath.Base(target), "message": fmt.Sprintf("已另存无损优化副本 %s（节省 %s）", filepath.Base(target), formatBytesShort(saved)),
		}, nil
	}
	return nil, errors.New("无可用的优化副本文件名")
}

func formatBytesShort(n int64) string {
	if n < 1024 {
		return fmt.Sprintf("%d B", n)
	}
	if n < 1<<20 {
		return fmt.Sprintf("%.1f KB", float64(n)/1024)
	}
	if n < 1<<30 {
		return fmt.Sprintf("%.1f MB", float64(n)/(1<<20))
	}
	return fmt.Sprintf("%.1f GB", float64(n)/(1<<30))
}
