package services

import (
	"cmp"
	"context"
	"crypto/sha256"
	"fmt"
	"math"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"video-master/models"

	"golang.org/x/sync/errgroup"
)

type ShortVideoMergeDiscoveryRequest struct {
	MaxDurationSeconds float64 `json:"max_duration_seconds"`
	MinCount           int     `json:"min_count"`
	Keyword            string  `json:"keyword"`
}

type ShortVideoMergeDirSummary struct {
	Directory               string  `json:"directory"`
	Name                    string  `json:"name"`
	VideoCount              int     `json:"video_count"`
	TotalDurationSeconds    float64 `json:"total_duration_seconds"`
	TotalSizeBytes          int64   `json:"total_size_bytes"`
	LandscapeCount          int     `json:"landscape_count"`
	PortraitCount           int     `json:"portrait_count"`
	SquareCount             int     `json:"square_count"`
	UnknownOrientationCount int     `json:"unknown_orientation_count"`
}

type ShortVideoMergeDiscoveryResult struct {
	MaxDurationSeconds float64                     `json:"max_duration_seconds"`
	MinCount           int                         `json:"min_count"`
	Directories        []ShortVideoMergeDirSummary `json:"directories"`
}

type ShortVideoMergeDirPreviewRequest struct {
	Directory          string  `json:"directory"`
	MaxDurationSeconds float64 `json:"max_duration_seconds"`
	SortBy             string  `json:"sort_by"`
	Descending         bool    `json:"descending"`
	GroupMode          string  `json:"group_mode"`
}

type ShortVideoMergeClipInfo struct {
	VideoID         uint    `json:"video_id"`
	Name            string  `json:"name"`
	DurationSeconds float64 `json:"duration_seconds"`
	SizeBytes       int64   `json:"size_bytes"`
	Width           int     `json:"width"`
	Height          int     `json:"height"`
	DisplayWidth    int     `json:"display_width"`
	DisplayHeight   int     `json:"display_height"`
	Rotation        int     `json:"rotation"`
	Orientation     string  `json:"orientation"`
	Codec           string  `json:"codec"`
	FrameRate       string  `json:"frame_rate"`
	HDR             bool    `json:"hdr"`
	RecordedAt      string  `json:"recorded_at"`
	ModTime         string  `json:"mod_time"`
	ChapterTitle    string  `json:"chapter_title"`
}

type ShortVideoMergeGroupPreview struct {
	GroupKey             string  `json:"group_key"`
	Label                string  `json:"label"`
	SuggestedTitle       string  `json:"suggested_title"`
	SuggestedOutputName  string  `json:"suggested_output_name"`
	SuggestedMode        string  `json:"suggested_mode"`
	Orientation          string  `json:"orientation"`
	HDR                  bool    `json:"hdr"`
	Width                int     `json:"width"`
	Height               int     `json:"height"`
	FrameRate            string  `json:"frame_rate"`
	VideoIDs             []uint  `json:"video_ids"`
	TotalDurationSeconds float64 `json:"total_duration_seconds"`
	TotalSizeBytes       int64   `json:"total_size_bytes"`
	FastEligible         bool    `json:"fast_eligible"`
	FastIneligibleReason string  `json:"fast_ineligible_reason"`
}

type ShortVideoMergeDirPreview struct {
	Directory         string                        `json:"directory"`
	DirName           string                        `json:"dir_name"`
	SortBy            string                        `json:"sort_by"`
	Descending        bool                          `json:"descending"`
	GroupMode         string                        `json:"group_mode"`
	Clips             []ShortVideoMergeClipInfo     `json:"clips"`
	Groups            []ShortVideoMergeGroupPreview `json:"groups"`
	UngroupedVideoIDs []uint                        `json:"ungrouped_video_ids"`
}

type SortEditMergeSourcesRequest struct {
	VideoIDs   []uint `json:"video_ids"`
	SortBy     string `json:"sort_by"`
	Descending bool   `json:"descending"`
}

type BatchMergeGroupSpec struct {
	Title              string          `json:"title"`
	OutputBaseName     string          `json:"output_base_name"`
	Mode               string          `json:"mode"`
	VideoIDs           []uint          `json:"video_ids"`
	ChapterTitles      map[uint]string `json:"chapter_titles"`
	SpecSourceVideoID  uint            `json:"spec_source_video_id"`
	WriteChapters      bool            `json:"write_chapters"`
	InheritTags        bool            `json:"inherit_tags"`
	InheritCollections bool            `json:"inherit_collections"`
}

type BatchMergeProjectCreateRequest struct {
	Groups []BatchMergeGroupSpec `json:"groups"`
}

func shortVideoMergeMaxDuration(seconds float64) float64 {
	if seconds == 0 || math.IsNaN(seconds) {
		return 60
	}
	return min(max(seconds, 5), 1800)
}

func shortVideoMergeOrientationLabel(orientation string) string {
	switch orientation {
	case "landscape":
		return "横屏"
	case "portrait":
		return "竖屏"
	case "square":
		return "方形"
	case "mixed":
		return "混合方向"
	default:
		return "未知方向"
	}
}

func shortVideoMergeOrientation(w, h int) string {
	switch {
	case w > h:
		return "landscape"
	case h > w:
		return "portrait"
	case w > 0:
		return "square"
	default:
		return "unknown"
	}
}

func (s *VideoEditService) DiscoverShortVideoMergeDirs(ctx context.Context, req ShortVideoMergeDiscoveryRequest) (*ShortVideoMergeDiscoveryResult, error) {
	result := &ShortVideoMergeDiscoveryResult{
		MaxDurationSeconds: shortVideoMergeMaxDuration(req.MaxDurationSeconds),
		MinCount:           min(max(req.MinCount, videoEditMergeMinSources), videoEditMergeMaxSources),
		Directories:        []ShortVideoMergeDirSummary{},
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	query := db.Model(&models.Video{}).Where("videos.duration > 0 AND videos.duration <= ?", result.MaxDurationSeconds)
	query, err = applyLibraryFilterWithRootPolicy(query, LibraryFilter{Keyword: req.Keyword}, s.now(), true)
	if err != nil {
		return nil, err
	}
	var videos []models.Video
	if err := query.Select("directory", "duration", "size", "width", "height").Find(&videos).Error; err != nil {
		return nil, err
	}
	dirs := make(map[string]*ShortVideoMergeDirSummary)
	for _, video := range videos {
		dir := dirs[video.Directory]
		if dir == nil {
			dir = &ShortVideoMergeDirSummary{Directory: video.Directory, Name: filepath.Base(video.Directory)}
			dirs[video.Directory] = dir
		}
		dir.VideoCount++
		dir.TotalDurationSeconds += video.Duration
		dir.TotalSizeBytes += video.Size
		switch shortVideoMergeOrientation(video.Width, video.Height) {
		case "landscape":
			dir.LandscapeCount++
		case "portrait":
			dir.PortraitCount++
		case "square":
			dir.SquareCount++
		case "unknown":
			dir.UnknownOrientationCount++
		}
	}
	for _, dir := range dirs {
		if dir.VideoCount >= result.MinCount {
			result.Directories = append(result.Directories, *dir)
		}
	}
	slices.SortFunc(result.Directories, func(a, b ShortVideoMergeDirSummary) int {
		if rank := cmp.Compare(b.VideoCount, a.VideoCount); rank != 0 {
			return rank
		}
		if rank := cmp.Compare(b.TotalDurationSeconds, a.TotalDurationSeconds); rank != 0 {
			return rank
		}
		return strings.Compare(a.Directory, b.Directory)
	})
	return result, nil
}

func (s *VideoEditService) PreviewShortVideoMergeDirectory(ctx context.Context, req ShortVideoMergeDirPreviewRequest) (*ShortVideoMergeDirPreview, error) {
	if !filepath.IsAbs(req.Directory) {
		return nil, editError("recipe_invalid", "目录必须是绝对路径")
	}
	directory := filepath.Clean(req.Directory)
	if !oneOf(req.SortBy, "natural", "recorded_at", "mtime", "duration") {
		req.SortBy = "natural"
	}
	if !oneOf(req.GroupMode, "auto_spec", "orientation", "single") {
		req.GroupMode = "auto_spec"
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	query := db.Model(&models.Video{}).Where("videos.directory = ? AND videos.duration > 0 AND videos.duration <= ?",
		directory, shortVideoMergeMaxDuration(req.MaxDurationSeconds))
	query, err = applyLibraryFilterWithRootPolicy(query, LibraryFilter{}, s.now(), true)
	if err != nil {
		return nil, err
	}
	var videos []models.Video
	if err := query.Find(&videos).Error; err != nil {
		return nil, err
	}
	clips, probes, err := s.probeMergeClips(ctx, videos)
	if err != nil {
		return nil, err
	}
	sortMergeClips(clips, req.SortBy, req.Descending)
	preview := &ShortVideoMergeDirPreview{
		Directory: directory, DirName: filepath.Base(directory),
		SortBy: req.SortBy, Descending: req.Descending, GroupMode: req.GroupMode,
		Clips: clips, Groups: []ShortVideoMergeGroupPreview{}, UngroupedVideoIDs: []uint{},
	}
	groupMergeClips(preview, probes)
	return preview, nil
}

func (s *VideoEditService) probeMergeClips(ctx context.Context, videos []models.Video) ([]ShortVideoMergeClipInfo, map[uint]editProbe, error) {
	clips := make([]ShortVideoMergeClipInfo, len(videos))
	probes := make([]editProbe, len(videos))
	group, probeCtx := errgroup.WithContext(ctx)
	group.SetLimit(videoEditProbeWorkers)
	for i, video := range videos {
		if probeCtx.Err() != nil {
			break
		}
		group.Go(func() error {
			if err := probeCtx.Err(); err != nil {
				return err
			}
			info, err := editSourceFileInfo(video.Path)
			if err != nil {
				return editError("source_missing", "《%s》的文件不可访问", video.Name)
			}
			probe, err := s.probeEditSource(probeCtx, video.Path)
			if err != nil {
				return editError("probe_failed", "《%s》探测失败：%s", video.Name, scrubEditPaths(err.Error(), video.Path))
			}
			if probe.Video == nil || probe.DurationMS <= 0 {
				return editError("probe_failed", "《%s》没有有效的视频流或时长", video.Name)
			}
			v := probe.Video
			dw, dh := editStreamDisplaySize(v)
			clips[i] = ShortVideoMergeClipInfo{
				VideoID: video.ID, Name: video.Name, DurationSeconds: float64(probe.DurationMS) / 1000, SizeBytes: info.Size(),
				Width: v.Width, Height: v.Height, DisplayWidth: dw, DisplayHeight: dh, Rotation: int(math.Round(v.Rotation)),
				Orientation: shortVideoMergeOrientation(dw, dh), Codec: v.Codec, FrameRate: v.FrameRate, HDR: editStreamHDR(v),
				RecordedAt: probe.CreationTime, ModTime: info.ModTime().Format(time.RFC3339Nano),
				ChapterTitle: strings.TrimSuffix(video.Name, filepath.Ext(video.Name)),
			}
			probes[i] = probe
			return nil
		})
	}
	if err := group.Wait(); err != nil {
		return nil, nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, nil, err
	}
	byID := make(map[uint]editProbe, len(videos))
	for i, video := range videos {
		byID[video.ID] = probes[i]
	}
	return clips, byID, nil
}

func sortMergeClips(clips []ShortVideoMergeClipInfo, sortBy string, descending bool) {
	slices.SortStableFunc(clips, func(a, b ShortVideoMergeClipInfo) int {
		order := 0
		switch sortBy {
		case "recorded_at", "mtime":
			at, bt := a.ModTime, b.ModTime
			if sortBy == "recorded_at" {
				if a.RecordedAt != "" {
					at = a.RecordedAt
				}
				if b.RecordedAt != "" {
					bt = b.RecordedAt
				}
			}
			ta, _ := time.Parse(time.RFC3339, at)
			tb, _ := time.Parse(time.RFC3339, bt)
			order = ta.Compare(tb)
		case "duration":
			order = cmp.Compare(a.DurationSeconds, b.DurationSeconds)
		}
		if order == 0 {
			switch {
			case naturalSuggestionLess(a.Name, b.Name):
				order = -1
			case naturalSuggestionLess(b.Name, a.Name):
				order = 1
			default:
				order = cmp.Compare(a.VideoID, b.VideoID)
			}
		}
		if descending {
			return -order
		}
		return order
	})
}

func mergeClipFastKey(clip ShortVideoMergeClipInfo, probe editProbe) string {
	v := probe.Video
	// Keep both the rounded FPS and the stream's exact rate/time base: fast concat requires both streams to match.
	var key strings.Builder
	fmt.Fprintf(&key, "%s/%t/%q/%q/%dx%d/%g/%q/%q/%.2f/%q/%q", clip.Orientation, clip.HDR, v.Codec, v.Profile,
		v.Width, v.Height, v.Rotation, editNormalizedSAR(v.SampleAspectRatio), v.PixFmt, editFrameRateValue(v.FrameRate), v.FrameRate, v.TimeBase)
	for _, tracks := range [][]editStream{probe.Audio, probe.Subtitles} {
		key.WriteByte('|')
		for _, track := range tracks {
			fmt.Fprintf(&key, "/%q:%q:%d:%d", normalizeEditLanguage(track.Language), track.Codec, track.SampleRate, track.Channels)
		}
	}
	return key.String()
}

func groupMergeClips(preview *ShortVideoMergeDirPreview, probes map[uint]editProbe) {
	fastKeys := make(map[uint]string, len(preview.Clips))
	fastCounts := make(map[string]int)
	for _, clip := range preview.Clips {
		key := mergeClipFastKey(clip, probes[clip.VideoID])
		fastKeys[clip.VideoID] = key
		fastCounts[key]++
	}
	buckets := make(map[string][]ShortVideoMergeClipInfo)
	var keys []string
	for _, clip := range preview.Clips {
		fastKey := fastKeys[clip.VideoID]
		key := fmt.Sprintf("orientation/%s/%t", clip.Orientation, clip.HDR)
		switch preview.GroupMode {
		case "auto_spec":
			if fastCounts[fastKey] >= videoEditMergeMinSources {
				key = "spec/" + fastKey
			}
		case "single":
			key = fmt.Sprintf("single/%t", clip.HDR)
		}
		if _, ok := buckets[key]; !ok {
			keys = append(keys, key)
		}
		buckets[key] = append(buckets[key], clip)
	}
	grouped := make(map[uint]bool, len(preview.Clips))
	for _, key := range keys {
		bucket := buckets[key]
		part := 0
		for clips := range slices.Chunk(bucket, videoEditMergeMaxSources) {
			part++
			if len(clips) < videoEditMergeMinSources {
				continue
			}
			first := clips[0]
			g := ShortVideoMergeGroupPreview{
				GroupKey: key, Orientation: first.Orientation, HDR: first.HDR,
				Width: first.DisplayWidth, Height: first.DisplayHeight, FrameRate: first.FrameRate,
				FastEligible: true, SuggestedMode: models.VideoEditModeFast,
			}
			for _, clip := range clips {
				g.VideoIDs = append(g.VideoIDs, clip.VideoID)
				grouped[clip.VideoID] = true
				g.TotalDurationSeconds += clip.DurationSeconds
				g.TotalSizeBytes += clip.SizeBytes
				if clip.Orientation != first.Orientation {
					g.Orientation = "mixed"
				}
				g.FastEligible = g.FastEligible && fastKeys[clip.VideoID] == fastKeys[first.VideoID]
			}
			if !g.FastEligible {
				g.SuggestedMode = models.VideoEditModePrecise
				g.FastIneligibleReason = "来源视频或轨道规格不一致"
			}
			rangeLabel := "SDR"
			if g.HDR {
				rangeLabel = "HDR"
			}
			g.Label = fmt.Sprintf("%s %s · %d×%d", shortVideoMergeOrientationLabel(g.Orientation), rangeLabel, g.Width, g.Height)
			if len(bucket) > videoEditMergeMaxSources {
				g.GroupKey = fmt.Sprintf("%s/part/%d", key, part)
				g.Label += fmt.Sprintf(" · Part %d", part)
			}
			title := fmt.Sprintf("%s %s", preview.DirName, g.Label)
			// auto_spec 中未凑成同规格的素材仍按方向分组，不能用第一段的帧率代表整组。
			if strings.HasPrefix(key, "spec/") && editFrameRateValue(g.FrameRate) > 0 {
				title += " · " + formatEditFrameRate(g.FrameRate)
			}
			g.SuggestedTitle = clampEditTitle(title)
			// Numbered prefixes keep group names unique even after sanitizing or truncating a long directory name.
			g.SuggestedOutputName = sanitizeEditBaseName(fmt.Sprintf("%d - %s (合并)", len(preview.Groups)+1, preview.DirName))
			preview.Groups = append(preview.Groups, g)
		}
	}
	for _, clip := range preview.Clips {
		if !grouped[clip.VideoID] {
			preview.UngroupedVideoIDs = append(preview.UngroupedVideoIDs, clip.VideoID)
		}
	}
}

func (s *VideoEditService) SortEditMergeSources(ctx context.Context, req SortEditMergeSourcesRequest) ([]EditMergeSource, error) {
	if len(req.VideoIDs) > videoEditMergeMaxSources {
		return nil, editError("recipe_invalid", "最多可排序 %d 个来源", videoEditMergeMaxSources)
	}
	byID, err := loadEditVideos(ctx, req.VideoIDs)
	if err != nil {
		return nil, err
	}
	return s.sortMergeSources(ctx, req, byID)
}

func (s *VideoEditService) sortMergeSources(ctx context.Context, req SortEditMergeSourcesRequest, byID map[uint]models.Video) ([]EditMergeSource, error) {
	videos := make([]models.Video, 0, len(req.VideoIDs))
	for _, id := range req.VideoIDs {
		videos = append(videos, byID[id])
	}
	clips := make([]ShortVideoMergeClipInfo, 0, len(videos))
	if req.SortBy == "recorded_at" {
		var err error
		clips, _, err = s.probeMergeClips(ctx, videos)
		if err != nil {
			return nil, err
		}
	} else {
		modTimes := map[uint]string{}
		if req.SortBy == "mtime" && len(videos) > 0 {
			db, err := editDB(ctx)
			if err != nil {
				return nil, err
			}
			var snapshots []models.VideoTechnicalMetadata
			if err := db.Select("video_id", "last_attempt_source_mod_time_ns", "successful_source_mod_time_ns").
				Where("video_id IN ?", req.VideoIDs).Find(&snapshots).Error; err != nil {
				return nil, err
			}
			for _, snapshot := range snapshots {
				ns := snapshot.LastAttemptSourceModTimeNS
				if ns == nil {
					ns = snapshot.SuccessfulSourceModTimeNS
				}
				if ns != nil {
					modTimes[snapshot.VideoID] = time.Unix(0, *ns).Format(time.RFC3339Nano)
				}
			}
		}
		for _, video := range videos {
			modTime := modTimes[video.ID]
			if req.SortBy == "mtime" && modTime == "" {
				if info, statErr := editSourceFileInfo(video.Path); statErr == nil {
					modTime = info.ModTime().Format(time.RFC3339Nano)
				}
			}
			clips = append(clips, ShortVideoMergeClipInfo{VideoID: video.ID, Name: video.Name, DurationSeconds: video.Duration,
				ModTime: modTime, ChapterTitle: strings.TrimSuffix(video.Name, filepath.Ext(video.Name))})
		}
	}
	sortMergeClips(clips, req.SortBy, req.Descending)
	sources := make([]EditMergeSource, 0, len(clips))
	for _, clip := range clips {
		sources = append(sources, EditMergeSource{VideoID: clip.VideoID, ChapterTitle: clip.ChapterTitle})
	}
	return sources, nil
}

func (s *VideoEditService) CreateBatchMergeProjects(ctx context.Context, req BatchMergeProjectCreateRequest) ([]EditProjectView, error) {
	views := make([]EditProjectView, 0, len(req.Groups))
	if len(req.Groups) == 0 {
		return views, nil
	}
	const kind = models.VideoEditKindMerge
	projects := make([]models.VideoEditProject, 0, len(req.Groups))
	for _, group := range req.Groups {
		if group.Mode == "" {
			group.Mode = models.VideoEditModePrecise
		}
		if !oneOf(group.Mode, models.VideoEditModePrecise, models.VideoEditModeFast) {
			return nil, editError("recipe_invalid", "导出模式只能是 precise 或 fast")
		}
		merge := &EditMergeRecipe{
			SpecSourceVideoID: group.SpecSourceVideoID, OutputBaseName: group.OutputBaseName,
			WriteChapters: group.WriteChapters, InheritTags: group.InheritTags, InheritCollections: group.InheritCollections,
		}
		for _, id := range group.VideoIDs {
			merge.Sources = append(merge.Sources, EditMergeSource{VideoID: id, ChapterTitle: group.ChapterTitles[id]})
		}
		if err := validateMergeStructure(merge); err != nil {
			return nil, err
		}
		videos, err := loadEditVideos(ctx, group.VideoIDs)
		if err != nil {
			return nil, err
		}
		raw, err := encodeEditRecipe(EditRecipe{Merge: merge})
		if err != nil {
			return nil, err
		}
		title := clampEditTitle(group.Title)
		if title == "" {
			title = clampEditTitle(defaultEditTitle(kind, group.VideoIDs, videos))
		}
		projects = append(projects, models.VideoEditProject{
			Kind: kind, Title: title, Status: models.VideoEditStatusDraft, Revision: 1,
			Mode: group.Mode, RecipeJSON: raw, AcknowledgedJSON: "[]",
		})
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	if err := db.CreateInBatches(&projects, 50).Error; err != nil {
		return nil, err
	}
	for _, project := range projects {
		s.emit(VideoEditStateEvent{ProjectID: project.ID, Status: project.Status})
		views = append(views, *buildEditProjectView(project, nil))
	}
	return views, nil
}

// HTTP 只公开目录标识。预览重新校验当前片库范围，不保存目录映射。
func MergeDirectoryID(directory string) string {
	return fmt.Sprintf("%x", sha256.Sum256([]byte(directory)))
}

func (s *VideoEditService) PreviewMergeDirectory(ctx context.Context, id string, req ShortVideoMergeDirPreviewRequest) (*ShortVideoMergeDirPreview, error) {
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	q, err := applyLibraryFilterWithRootPolicy(db.Model(&models.Video{}), LibraryFilter{}, s.now(), true)
	if err != nil {
		return nil, err
	}
	var dirs []string
	if err := q.Distinct("videos.directory").Pluck("videos.directory", &dirs).Error; err != nil {
		return nil, err
	}
	for _, dir := range dirs {
		if MergeDirectoryID(dir) == id {
			req.Directory = dir
			return s.PreviewShortVideoMergeDirectory(ctx, req)
		}
	}
	return nil, editError("merge_directory_not_found", "目录不存在或不可访问")
}
