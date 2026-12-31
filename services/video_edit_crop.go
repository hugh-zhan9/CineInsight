package services

import (
	"context"
	"errors"
	"fmt"
	"math"
	"os"
	"sort"
	"strings"

	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// EditCropRect 是转正、方形像素画布上的固定裁剪框，单位为像素。
type EditCropRect struct {
	X      int `json:"x"`
	Y      int `json:"y"`
	Width  int `json:"width"`
	Height int `json:"height"`
}

// EditCropItem 每个来源单独产出；source_version 绑定用户所预览的文件。
type EditCropItem struct {
	VideoID       uint            `json:"video_id"`
	Rect          *EditCropRect   `json:"rect"`
	SourceVersion string          `json:"source_version"`
	Confirmed     bool            `json:"confirmed"`
	Range         *EditCropRange  `json:"range,omitempty"`
	RemoveRanges  []EditCropRange `json:"remove_ranges,omitempty"`
}

// EditCropRange 表示半开时间区间 [StartMS, EndMS)。
type EditCropRange struct {
	StartMS int64 `json:"start_ms"`
	EndMS   int64 `json:"end_ms"`
}

// EditCropRecipe 是固定黑边裁剪批次。
type EditCropRecipe struct {
	PublishPolicy string         `json:"publish_policy,omitempty"`
	Items         []EditCropItem `json:"items"`
}

// EditCropResult 是自动检测建议；已确认项不覆盖，未识别时保留原框。
type EditCropResult struct {
	VideoID       uint          `json:"video_id"`
	Status        string        `json:"status"`
	Rect          *EditCropRect `json:"rect"`
	Applied       bool          `json:"applied"`
	DisplayWidth  int           `json:"display_width"`
	DisplayHeight int           `json:"display_height"`
	DurationMS    int64         `json:"duration_ms"`
	SourceVersion string        `json:"source_version"`
}

type EditOpenResult struct {
	Project *EditProjectView     `json:"project"`
	Source  *EditPreflightSource `json:"source"`
	Created bool                 `json:"created"`
}

// OpenCrop 在事务外探测媒体。SQLite 写库以 BEGIN IMMEDIATE 开事务，
// PostgreSQL 锁定视频行，使同一视频的草稿查询和创建串行。
func (s *VideoEditService) OpenCrop(ctx context.Context, videoID uint) (*EditOpenResult, error) {
	source, err := s.readCropSource(ctx, videoID)
	if err != nil {
		return nil, err
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	var project models.VideoEditProject
	created := false
	err = db.Transaction(func(tx *gorm.DB) error {
		var v models.Video
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&v, videoID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return editError("source_missing", "视频不存在或已删除")
			}
			return err
		}
		q := tx.Where("kind = ? AND status = ?", models.VideoEditKindCrop, models.VideoEditStatusDraft)
		if tx.Dialector.Name() == "postgres" {
			q = q.Where("jsonb_array_length(recipe_json::jsonb #> '{crop,items}') = 1 AND recipe_json::jsonb #>> '{crop,items,0,video_id}' = ?", fmt.Sprint(videoID))
		} else {
			q = q.Where("json_array_length(recipe_json, '$.crop.items') = 1 AND json_extract(recipe_json, '$.crop.items[0].video_id') = ?", videoID)
		}
		if err := q.Order("updated_at DESC, id DESC").Limit(1).Find(&project).Error; err != nil || project.ID != 0 {
			return err
		}
		recipe, err := defaultEditRecipe(models.VideoEditKindCrop, []uint{videoID})
		if err != nil {
			return err
		}
		recipe.Crop.Items[0].Rect = &EditCropRect{Width: source.DisplayWidth, Height: source.DisplayHeight}
		recipe.Crop.Items[0].SourceVersion = source.SourceVersion
		raw, err := encodeEditRecipe(recipe)
		if err != nil {
			return err
		}
		project = models.VideoEditProject{Kind: models.VideoEditKindCrop, Title: clampEditTitle(editVideoDisplayName(v)), Status: models.VideoEditStatusDraft, Revision: 1, Mode: models.VideoEditModePrecise, RecipeJSON: raw, AcknowledgedJSON: "[]"}
		created = true
		return tx.Create(&project).Error
	})
	if err != nil {
		return nil, err
	}
	if created {
		s.emit(VideoEditStateEvent{ProjectID: project.ID, Status: project.Status})
	}
	return &EditOpenResult{Project: buildEditProjectView(project, nil), Source: source, Created: created}, nil
}

// CropSource 只读取当前裁剪素材的显示信息，不依赖黑边分析或导出预检。
func (s *VideoEditService) CropSource(ctx context.Context, projectID, videoID uint) (*EditPreflightSource, error) {
	project, err := loadEditProject(ctx, projectID)
	if err != nil {
		return nil, editCropSourceReadError(err)
	}
	recipe, err := parseEditRecipe(project.RecipeJSON)
	if err != nil {
		return nil, err
	}
	member := false
	if project.Kind == models.VideoEditKindCrop && recipe.Crop != nil {
		for _, item := range recipe.Crop.Items {
			if item.VideoID == videoID {
				member = true
				break
			}
		}
	}
	if !member {
		return nil, editError("crop_invalid", "来源不属于当前裁剪项目")
	}
	return s.readCropSource(ctx, videoID)
}

func (s *VideoEditService) readCropSource(ctx context.Context, videoID uint) (*EditPreflightSource, error) {
	if err := ctx.Err(); err != nil {
		return nil, editCropSourceReadError(err)
	}
	// Reading stream metadata is independent of long-running FFmpeg jobs.
	// Only one interactive metadata probe can run at a time.
	if err := s.cropSourceSlot.Acquire(ctx); err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return nil, editError("crop_source_busy", "另一个素材仍在读取画面尺寸，请稍后重试。")
		}
		return nil, err
	}
	defer s.cropSourceSlot.Release()
	pre := &EditPreflight{}
	sources, err := s.collectEditSources(ctx, pre, []uint{videoID})
	if err != nil {
		return nil, editCropSourceReadError(err)
	}
	sc := sources[videoID]
	if errors.Is(sc.probeErr, context.DeadlineExceeded) {
		return nil, editCropSourceReadError(sc.probeErr)
	}
	if len(pre.Errors) > 0 {
		return nil, editError(pre.Errors[0].Code, "%s", pre.Errors[0].Message)
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, editCropSourceReadError(err)
	}
	pending, err := editReplacementPathPendingError(db, sc.path)
	if err != nil {
		return nil, editCropSourceReadError(err)
	}
	if pending {
		return nil, replacementPending()
	}
	// A replacement can preserve size and mtime while switching the file.
	// Interactive probes don't share the encoder's slot, so verify identity too.
	current, err := editSourceFileInfo(sc.path)
	if ctx.Err() != nil {
		return nil, editCropSourceReadError(ctx.Err())
	}
	if err != nil || !os.SameFile(sc.fileInfo, current) || current.Size() != sc.size || current.ModTime().UnixNano() != sc.modTimeNS {
		return nil, editError("source_changed", "读取期间来源发生变化，请重新读取画面")
	}
	info := pre.Sources[0]
	if info.DisplayWidth < 2 || info.DisplayHeight < 2 {
		return nil, editError("crop_invalid", "无法确定画面尺寸")
	}
	return &info, nil
}

func editCropSourceReadError(err error) error {
	if errors.Is(err, context.DeadlineExceeded) {
		return editError("crop_source_timeout", "素材读取超时。请确认原文件能正常打开；如果在外接硬盘或网络盘上，确认磁盘已连接后重试。")
	}
	return err
}

func validateCropStructure(crop *EditCropRecipe) error {
	if crop == nil || len(crop.Items) < 1 || len(crop.Items) > videoEditTrimMaxItems {
		return editError("recipe_invalid", "画面裁剪需要 1–%d 项", videoEditTrimMaxItems)
	}
	if crop.PublishPolicy != "" && crop.PublishPolicy != "replace_full" && crop.PublishPolicy != "save_copy" {
		return editError("recipe_invalid", "裁剪发布策略无效")
	}
	seen := map[uint]bool{}
	for i := range crop.Items {
		item := &crop.Items[i]
		if item.VideoID == 0 || seen[item.VideoID] {
			return editError("recipe_invalid", "裁剪来源为空或重复")
		}
		seen[item.VideoID] = true
		if len(item.SourceVersion) > 80 {
			return editError("recipe_invalid", "裁剪来源版本无效")
		}
		if item.Range != nil && len(item.RemoveRanges) > 0 {
			return editError("recipe_invalid", "保留区间与移除区间不能同时设置")
		}
		if item.Range != nil && (item.Range.StartMS < 0 || item.Range.EndMS <= item.Range.StartMS) {
			return editError("range_invalid", "裁剪保留区间无效（起点须非负且早于终点）")
		}
		merged, err := mergeEditRanges(item.RemoveRanges)
		if err != nil {
			return err
		}
		item.RemoveRanges = merged
	}
	return nil
}

func mergeEditRanges(ranges []EditCropRange) ([]EditCropRange, error) {
	sort.Slice(ranges, func(i, j int) bool { return ranges[i].StartMS < ranges[j].StartMS })
	merged := ranges[:0]
	for _, r := range ranges {
		if r.StartMS < 0 || r.EndMS <= r.StartMS {
			return nil, editError("recipe_invalid", "移除区间起点须非负且早于终点")
		}
		if n := len(merged); n > 0 && r.StartMS <= merged[n-1].EndMS {
			merged[n-1].EndMS = max(merged[n-1].EndMS, r.EndMS)
		} else {
			merged = append(merged, r)
		}
	}
	return merged, nil
}

// 结构校验已合并移除区间。旧 range 只限定保留窗口，不改写草稿。
func keptEditRanges(duration int64, keep *EditCropRange, removed []EditCropRange) []EditCropRange {
	start, end := int64(0), duration
	if keep != nil {
		start, end = keep.StartMS, keep.EndMS
	}
	if end > duration {
		return nil
	}
	var kept []EditCropRange
	for _, r := range removed {
		if r.EndMS > end {
			return nil
		}
		if start < r.StartMS {
			kept = append(kept, EditCropRange{start, r.StartMS})
		}
		start = r.EndMS
	}
	if start < end {
		kept = append(kept, EditCropRange{start, end})
	}
	return kept
}

func editCropSourceVersion(size, modTime int64) string { return fmt.Sprintf("%d:%d", size, modTime) }

// editDisplaySize 与 FFmpeg 自动转正后的归一化画布一致，旧三类计划不使用它。
func editDisplaySize(video *editStream) (int, int) {
	if video == nil {
		return 0, 0
	}
	sar := editFrameRateValue(strings.ReplaceAll(video.SampleAspectRatio, ":", "/"))
	if sar <= 0 || math.IsNaN(sar) || math.IsInf(sar, 0) {
		sar = 1
	}
	w, h := float64(video.Width)*sar, float64(video.Height)
	if math.Abs(math.Mod(video.Rotation, 180)) == 90 {
		w, h = h, w
	}
	if math.IsNaN(w) || math.IsInf(w, 0) || w < 2 || h < 2 || w > 32768 || h > 32768 {
		return 0, 0
	}
	return int(math.Round(w)) &^ 1, int(math.Round(h)) &^ 1
}

func editCropValid(r *EditCropRect, width, height int) bool {
	return r != nil && width >= 2 && height >= 2 && r.X >= 0 && r.Y >= 0 && r.Width >= 2 && r.Height >= 2 &&
		r.X <= width && r.Y <= height && r.Width <= width-r.X && r.Height <= height-r.Y &&
		r.X%2 == 0 && r.Y%2 == 0 && r.Width%2 == 0 && r.Height%2 == 0
}

func (s *VideoEditService) buildCropPlans(ctx context.Context, pre *EditPreflight, mode string, recipe EditRecipe, sources map[uint]*editSourceCtx, completed map[int]bool) []editPlan {
	plans := []editPlan{}
	for index, item := range recipe.Crop.Items {
		seq := index + 1
		if completed[seq] {
			continue
		}
		sc := sources[item.VideoID]
		if sc == nil || !sc.ok {
			continue
		}
		width, height := editDisplaySize(sc.probe.Video)
		key := fmt.Sprint(seq)
		kept := keptEditRanges(sc.probe.DurationMS, item.Range, item.RemoveRanges)
		if len(kept) == 0 {
			pre.addError("range_invalid", "range_invalid:"+key, item.VideoID, seq, "第 %d 项的保留区间无效或超出视频时长", seq)
			continue
		}
		if !editCropValid(item.Rect, width, height) {
			pre.addError("crop_invalid", "crop_invalid:"+key, item.VideoID, seq, "第 %d 项请设置画布内的有效裁剪框（坐标和宽高须为偶数，宽高至少 2 像素）", seq)
			continue
		}
		if item.SourceVersion != editCropSourceVersion(sc.size, sc.modTimeNS) {
			pre.addError("source_changed", "source_changed:"+key, item.VideoID, seq, "第 %d 项的来源已变化，请重新预览并设置裁剪框", seq)
		}
		timed := item.Range != nil || len(item.RemoveRanges) > 0
		if timed && !s.checkKeptFrames(ctx, pre, sc, seq, kept) {
			continue
		}

		b := newEditPlanBuilder(seq, models.VideoEditKindCrop, mode)
		b.plan.Video = s.planVideoSpec(sc, mode)
		rect := *item.Rect
		full := rect.X == 0 && rect.Y == 0 && rect.Width == width && rect.Height == height
		if !timed || !full || sc.probe.Video.Rotation != 0 || editNormalizedSAR(sc.probe.Video.SampleAspectRatio) != "1:1" {
			b.plan.Video.Crop, b.plan.Video.CanvasWidth, b.plan.Video.CanvasHeight = &rect, width, height
			b.plan.Video.Width, b.plan.Video.Height = rect.Width, rect.Height
		}
		audio := mapEditTracks(pre, seq, editTrackAudio, item.VideoID, "source", sc.probe.Audio, nil, cropTrackChoices(recipe.Tracks.Audio, item.VideoID), mode)
		subs := mapEditTracks(pre, seq, editTrackSubtitle, item.VideoID, "source", sc.probe.Subtitles, nil, cropTrackChoices(recipe.Tracks.Subtitle, item.VideoID), mode)
		source := b.source(sc)
		var out int64
		for _, r := range kept {
			start, end := r.StartMS, r.EndMS
			b.plan.Segments = append(b.plan.Segments, editPlanSegment{VideoSource: source, VideoStream: sc.probe.Video.Index,
				OutMS: out, InMS: start, RequestedInMS: start, DurMS: end - start,
				Audio: audio.segmentRefs(item.VideoID, source, start), Subtitles: subs.segmentRefs(item.VideoID, source, start), SidecarSource: source, SidecarInMS: start})
			out += end - start
		}
		s.completeEditPlan(pre, b, []*editSourceCtx{sc}, sc, " (裁剪)", audio, subs)
		if recipe.Crop.PublishPolicy == "replace_full" && !timed {
			s.fullCropTrackConflicts(pre, b.plan, sc, audio, subs)
			if err := s.configureFullCrop(&b.plan, sc); err != nil {
				pre.addError(VideoEditErrorCode(err), "container:"+key, item.VideoID, seq, "%s", err.Error())
			}
		}
		if len(sc.probe.Subtitles) > 0 && !full {
			pre.addWarning("crop_subtitle_position", "crop_subtitle_position:"+key, item.VideoID, seq, "《%s》含内嵌字幕，裁剪后字幕定位可能受影响，请检查成品", sc.video.Name)
		}
		plans = append(plans, b.plan)
	}
	return plans
}

func (s *VideoEditService) checkKeptFrames(ctx context.Context, pre *EditPreflight, sc *editSourceCtx, seq int, kept []EditCropRange) bool {
	key := fmt.Sprint(seq)
	for _, r := range kept {
		hasFrame, err := s.cropRangeHasFrame(ctx, sc, r.StartMS, r.EndMS)
		if err != nil {
			code := VideoEditErrorCode(err)
			pre.addError(code, code+":"+key, sc.video.ID, seq, "第 %d 项无法核实保留区间的画面：%s", seq, err.Error())
			return false
		}
		if !hasFrame {
			pre.addError("range_invalid", "range_invalid:"+key, sc.video.ID, seq, "第 %d 项的区间内没有实际画面帧，请用逐帧按钮重新设置入点和出点", seq)
			return false
		}
	}
	return true
}

// cropRangeHasFrame 与成品准确 seek 使用同一保留区间，只解码首帧，避免扫描长选区。
func (s *VideoEditService) cropRangeHasFrame(ctx context.Context, sc *editSourceCtx, start, end int64) (bool, error) {
	binary, err := s.findFFmpeg()
	if err != nil {
		return false, err
	}
	runCtx, cancel := context.WithTimeout(ctx, videoEditProbeTimeout)
	defer cancel()
	stdout, _, err := s.runOutput(runCtx, binary, []string{"-nostdin", "-v", "error", "-threads", "2", "-filter_threads", "1", "-ss", editSeconds(start), "-i", sc.path, "-map", fmt.Sprintf("0:%d", sc.probe.Video.Index), "-an", "-sn", "-dn", "-frames:v", "1", "-fps_mode", "passthrough", "-t", editSeconds(end - start), "-f", "framecrc", "-"})
	if err != nil {
		return false, editError("frame_unavailable", "无法核实保留区间画面")
	}
	size, modified, err := editFileFingerprint(sc.path)
	if err != nil || size != sc.size || modified != sc.modTimeNS {
		return false, editError("source_changed", "核实保留区间期间来源发生变化")
	}
	for _, line := range strings.Split(stdout, "\n") {
		line = strings.TrimSpace(line)
		if line != "" && !strings.HasPrefix(line, "#") && len(strings.Split(line, ",")) >= 6 {
			return true, nil
		}
	}
	return false, nil
}

func (s *VideoEditService) analyzeCrops(ctx context.Context, projectID uint, recipe *EditRecipe, result *EditAnalysisResult) error {
	ffmpeg, err := s.findFFmpeg()
	if err != nil {
		return editError("analysis_failed", "找不到 ffmpeg")
	}
	ids := []uint{}
	for _, item := range recipe.Crop.Items {
		if !item.Confirmed {
			ids = append(ids, item.VideoID)
		}
	}
	pre := &EditPreflight{}
	sources, err := s.collectEditSources(ctx, pre, ids)
	if err != nil {
		return err
	}
	if len(pre.Errors) > 0 {
		return editError(pre.Errors[0].Code, "%s", pre.Errors[0].Message)
	}
	for index := range recipe.Crop.Items {
		item := &recipe.Crop.Items[index]
		if item.Confirmed {
			result.Crops = append(result.Crops, EditCropResult{VideoID: item.VideoID, Status: "confirmed"})
			continue
		}
		detection, err := s.detectCropSource(ctx, ffmpeg, sources[item.VideoID], func(progress float64) {
			s.setAnalysisProgress(projectID, (float64(index)+progress)/float64(len(recipe.Crop.Items)))
		})
		if err != nil {
			return err
		}
		if detection.Applied {
			item.Rect, item.SourceVersion, item.Confirmed = detection.Rect, detection.SourceVersion, false
		}

		result.Crops = append(result.Crops, detection)
	}
	return ctx.Err()
}

// cropTrackChoices只把当前素材的显式选择交给通用映射器；不改变其他编辑类型的全局轨道合同。
// 历史crop的无作用域选择原来未生效，继续忽略，不能因升级把它应用到整批原片。
func cropTrackChoices(choices []EditTrackChoice, videoID uint) []EditTrackChoice {
	result := []EditTrackChoice{}
	for _, choice := range choices {
		if choice.ScopeVideoID == videoID {
			result = append(result, choice)
		}
	}
	return result
}

// detectCropSource is the shared fixed-border algorithm; it does not own any project state.
func (s *VideoEditService) detectCropSource(ctx context.Context, ffmpeg string, sc *editSourceCtx, progress func(float64)) (EditCropResult, error) {
	width, height := editDisplaySize(sc.probe.Video)
	if width < 2 || height < 2 {
		return EditCropResult{}, editError("analysis_failed", "无法确定画面尺寸")
	}
	sampleW, sampleH := editCropSampleSize(width, height)
	observations := make([]editCropWindowObservation, 0, editCropSampleWindows)
	for sample := 0; sample < editCropSampleWindows; sample++ {
		if err := ctx.Err(); err != nil {
			return EditCropResult{}, err
		}
		at := sc.probe.DurationMS * (80 + int64(sample)*84) / 1000
		runCtx, cancel := context.WithTimeout(ctx, videoEditProbeTimeout)
		raw, _, runErr := s.runOutput(runCtx, ffmpeg, []string{"-nostdin", "-hide_banner", "-v", "error", "-threads", "2", "-filter_threads", "1", "-ss", editSeconds(at), "-i", sc.path,
			"-map", fmt.Sprintf("0:%d", sc.probe.Video.Index), "-an", "-sn", "-vf", fmt.Sprintf("scale=%d:%d:flags=area:out_range=full,setsar=1,format=yuv420p", sampleW, sampleH),
			"-frames:v", fmt.Sprint(editCropSampleFrames), "-t", "2", "-fps_mode", "passthrough", "-threads:v", "1", "-f", "rawvideo", "pipe:1"})
		cancel()
		if runErr != nil {
			return EditCropResult{}, editError("analysis_failed", "《%s》检测黑边失败：%s", sc.video.Name, scrubEditPaths(runErr.Error(), sc.path))
		}
		if obs := editCropWindowObs(raw, sampleW, sampleH); obs != nil {
			observations = append(observations, *obs)
		}
		if progress != nil {
			progress(float64(sample+1) / editCropSampleWindows)
		}
	}
	size, modTime, err := editFileFingerprint(sc.path)
	if err != nil || size != sc.size || modTime != sc.modTimeNS {
		return EditCropResult{}, editError("source_changed", "《%s》检测期间来源发生变化", sc.video.Name)
	}
	// 检测已核实的画布同时供手动编辑使用，不依赖另一轮导出预检是否成功。
	status, rect := editCropResolve(observations, sampleW, sampleH, width, height)
	detection := EditCropResult{VideoID: sc.video.ID, Status: status, Rect: rect, Applied: status == "detected" || status == "no_borders",
		DisplayWidth: width, DisplayHeight: height, DurationMS: sc.probe.DurationMS,
		SourceVersion: editCropSourceVersion(size, modTime)}
	return detection, ctx.Err()
}
