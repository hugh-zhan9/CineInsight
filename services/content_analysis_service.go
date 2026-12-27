package services

import (
	"context"
	"errors"
	"math"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services/subtitleparser"

	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// ContentAnalysisService 拥有统一的多模态 Map-Reduce 视频内容分析管线、
// 只读消费接口 ContentAnalysisReader 以及按需视觉细查接口 VideoVisualZoomProvider。
type ContentAnalysisService struct {
	textAI       *TextAIService
	mediaSlot    *MediaWorkSlot // 共享重媒体槽：仅在单窗口本地抽帧与拼图期间短暂持有，发 HTTP 前立即释放
	jobSlot      *MediaWorkSlot // 私有容量 1 槽：串行化外部内容分析作业
	extractFrame contentFrameExtractor
	now          func() time.Time

	shortBudget time.Duration
	longBudget  time.Duration

	mu          sync.Mutex
	closed      bool
	active      map[uint]*contentAnalysisRuntime
	workers     sync.WaitGroup
	registry    *BackgroundTaskRegistry
	registryKey BackgroundTaskKey
	emit        func(ContentAnalysisStateEvent)
}

var (
	_ ContentAnalysisReader   = (*ContentAnalysisService)(nil)
	_ VideoVisualZoomProvider = (*ContentAnalysisService)(nil)
)

const (
	contentAnalysisShortBudget = 20 * time.Minute
	contentAnalysisLongBudget  = 40 * time.Minute
	contentAnalysisMaxActive   = 16
)

// NewContentAnalysisService 构造内容分析服务；mediaSlot 传入共享 App.mediaWorkSlot（nil 时自动建私有槽）。
func NewContentAnalysisService(textAI *TextAIService, mediaSlot *MediaWorkSlot) *ContentAnalysisService {
	if mediaSlot == nil {
		mediaSlot = NewMediaWorkSlot()
	}
	return &ContentAnalysisService{
		textAI:       textAI,
		mediaSlot:    mediaSlot,
		jobSlot:      NewMediaWorkSlot(),
		extractFrame: ffmpegExtractSingleFrame,
		now:          time.Now,
		shortBudget:  contentAnalysisShortBudget,
		longBudget:   contentAnalysisLongBudget,
		active:       map[uint]*contentAnalysisRuntime{},
	}
}

// SetBackgroundTaskRegistry 接入后台任务登记表与任务键（M3 传入 BackgroundTaskContentAnalysis）。
func (s *ContentAnalysisService) SetBackgroundTaskRegistry(registry *BackgroundTaskRegistry, key BackgroundTaskKey) {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.registry = registry
	s.registryKey = key
	s.mu.Unlock()
}

// SetEventEmitter 注入无敏感信息的 content-analysis-state 事件推送回调。
func (s *ContentAnalysisService) SetEventEmitter(emit func(ContentAnalysisStateEvent)) {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.emit = emit
	s.mu.Unlock()
}

func (s *ContentAnalysisService) emitState(event ContentAnalysisStateEvent) {
	s.mu.Lock()
	emit := s.emit
	s.mu.Unlock()
	if emit != nil {
		emit(event)
	}
}

func (s *ContentAnalysisService) emitJobState(job models.VideoContentAnalysisJob, isPartial bool) {
	videoID := uint(0)
	if job.VideoID != nil {
		videoID = *job.VideoID
	}
	s.emitState(ContentAnalysisStateEvent{
		JobID:            job.ID,
		VideoID:          videoID,
		Revision:         job.Revision,
		Status:           job.Status,
		Phase:            job.Phase,
		IsPartial:        isPartial,
		CompletedWindows: job.CompletedWindows,
		TotalWindows:     job.TotalWindows,
		FailedWindows:    job.FailedWindows,
		ErrorCode:        job.ErrorCode,
		UpdatedAt:        job.UpdatedAt,
	})
}

// GetAnalysis 实现 ContentAnalysisReader：返回视频当前已发布内容分析快照及实时四态新鲜度。
// 未发布时返回 nil, ErrContentAnalysisNotFound；源文件离线时保留已有文字内容只读，绝不删清旧数据。
// 内部持有 rLockLibraryPathsContext 保障 DB 路径与 os.Stat / 字幕探测原子一致，调用方不得持路径读锁调用。
func (s *ContentAnalysisService) GetAnalysis(ctx context.Context, videoID uint) (*VideoContentAnalysisView, error) {
	if videoID == 0 || videoID > experienceMaxSafeInteger {
		return nil, ErrContentAnalysisNotFound
	}
	unlockPaths, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer unlockPaths()

	var (
		row    models.VideoContentAnalysis
		events []models.VideoTimelineEvent
		facets []models.VideoContentFacet
		video  models.Video
		hasVid bool
	)
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		if err := silent.Where("video_id = ?", videoID).First(&row).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return ErrContentAnalysisNotFound
			}
			return err
		}
		if err := silent.Where("analysis_id = ?", row.ID).Order("event_seq ASC").Find(&events).Error; err != nil {
			return err
		}
		if err := silent.Where("analysis_id = ?", row.ID).Order("id ASC").Find(&facets).Error; err != nil {
			return err
		}
		if vErr := silent.Where("id = ?", videoID).First(&video).Error; vErr == nil {
			hasVid = true
		}
		return nil
	})
	if err != nil {
		return nil, err
	}

	freshness := computeAnalysisFreshness(ctx, video, hasVid, row)
	eventViews := make([]TimelineEventView, 0, len(events))
	highlights := make([]TimelineEventView, 0)
	for _, ev := range events {
		view := timelineEventViewFromModel(ev)
		eventViews = append(eventViews, view)
		if view.IsHighlight {
			highlights = append(highlights, view)
		}
	}
	facetViews := make([]ContentFacetView, 0, len(facets))
	for _, f := range facets {
		facetViews = append(facetViews, ContentFacetView{
			FacetKey:        f.FacetKey,
			Value:           f.Value,
			NormalizedValue: f.NormalizedValue,
			Confidence:      f.Confidence,
			EvidenceSeqs:    mustUnmarshalJSONSlice[int](f.EvidenceSeqsJSON),
		})
	}

	return &VideoContentAnalysisView{
		ID:                  row.ID,
		VideoID:             row.VideoID,
		Revision:            row.Revision,
		Freshness:           freshness,
		SourceVersion:       row.SourceVersion,
		SubtitleFingerprint: row.SubtitleFingerprint,
		AnalysisFingerprint: row.AnalysisFingerprint,
		DurationMS:          row.DurationMS,
		AnalysisMode:        row.AnalysisMode,
		QualityTier:         row.QualityTier,
		PipelineVersion:     row.PipelineVersion,
		VisionModel:         row.VisionModel,
		TextModel:           row.TextModel,
		OneLineSummary:      row.OneLineSummary,
		FullSummary:         row.FullSummary,
		KeyTakeaways:        mustUnmarshalJSONSlice[string](row.KeyTakeawaysJSON),
		Events:              eventViews,
		Highlights:          highlights,
		ChapterSeeds:        mustUnmarshalJSONSlice[ContentChapterSeed](row.ChapterSeedsJSON),
		Facets:              facetViews,
		TagEvidence:         mustUnmarshalJSONSlice[ContentTagEvidence](row.TagEvidenceJSON),
		IsPartial:           row.IsPartial,
		CoverageRatio:       row.CoverageRatio,
		MissingRanges:       mustUnmarshalJSONSlice[TimeIntervalMS](row.MissingRangesJSON),
		Warnings:            mustUnmarshalJSONSlice[string](row.WarningsJSON),
		AnalyzedAt:          row.AnalyzedAt,
	}, nil
}

func computeAnalysisFreshness(ctx context.Context, video models.Video, hasVideo bool, row models.VideoContentAnalysis) string {
	if !hasVideo || video.IsStale || strings.TrimSpace(video.Path) == "" {
		return AnalysisFreshnessSourceUnavailable
	}
	info, err := os.Stat(video.Path)
	if err != nil || !info.Mode().IsRegular() {
		return AnalysisFreshnessSourceUnavailable
	}
	currentSource := videoSourceVersion(video.ID, info.Size(), info.ModTime().UnixNano())
	if currentSource != row.SourceVersion {
		return AnalysisFreshnessStaleSource
	}
	currentSRT, _, _ := readOptionalSRTFingerprint(ctx, video.Path)
	if currentSRT != row.SubtitleFingerprint {
		return AnalysisFreshnessStaleSubtitle
	}
	return AnalysisFreshnessFresh
}

// readOptionalSRTFingerprint 在路径/字幕锁外或锁内只读探测同名严格 UTF-8 .srt；
// 缺失或损坏时温和返回空指纹，不阻断视觉分析。
func readOptionalSRTFingerprint(ctx context.Context, videoPath string) (fingerprint string, entries []subtitleparser.EditorSegment, chars int) {
	srtPath := subtitleparser.SRTPathForVideo(videoPath)
	release, err := lockSubtitleFileContext(ctx, srtPath)
	if err != nil {
		return "", nil, 0
	}
	defer release()
	content, fp, _, err := readSubtitleForEditing(srtPath)
	if err != nil {
		return "", nil, 0
	}
	if err := ensureUTF8SubtitleContent(content); err != nil {
		return "", nil, 0
	}
	parsed, err := subtitleparser.ParseStrict(content)
	if err != nil || len(parsed) == 0 || len(subtitleparser.ValidateEditorSegments(parsed)) != 0 {
		return "", nil, 0
	}
	for _, seg := range parsed {
		chars += len([]rune(strings.TrimSpace(seg.Text)))
	}
	return chapterSubtitleFingerprint(fp), parsed, chars
}

// QueryTimelineEvents 实现 ContentAnalysisReader：按时间区间、高光或关键词有界读取事件（默认 60，硬上限 200）。
func (s *ContentAnalysisService) QueryTimelineEvents(ctx context.Context, query TimelineEventQuery) ([]TimelineEventView, error) {
	if query.VideoID == 0 || query.VideoID > experienceMaxSafeInteger {
		return nil, ErrContentAnalysisNotFound
	}
	limit := query.Limit
	if limit <= 0 {
		limit = 60
	}
	if limit > 200 {
		limit = 200
	}
	var rows []models.VideoTimelineEvent
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		var analysis models.VideoContentAnalysis
		if err := silent.Select("id").Where("video_id = ?", query.VideoID).First(&analysis).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return ErrContentAnalysisNotFound
			}
			return err
		}
		q := silent.Where("analysis_id = ?", analysis.ID)
		if query.StartMS != nil {
			q = q.Where("end_ms > ?", *query.StartMS)
		}
		if query.EndMS != nil {
			q = q.Where("start_ms < ?", *query.EndMS)
		}
		if query.HighlightsOnly {
			q = q.Where("is_highlight = ?", true)
		}
		if kw := strings.TrimSpace(query.Keyword); kw != "" {
			pattern := "%" + strings.ToLower(escapeSQLLike(kw)) + "%"
			q = q.Where(
				`LOWER(title) LIKE ? ESCAPE '\' OR LOWER(description) LIKE ? ESCAPE '\' OR LOWER(visual_facts_json) LIKE ? ESCAPE '\' OR LOWER(ocr_texts_json) LIKE ? ESCAPE '\' OR LOWER(audio_cues_json) LIKE ? ESCAPE '\'`,
				pattern, pattern, pattern, pattern, pattern,
			)
		}
		return q.Order("event_seq ASC").Limit(limit).Find(&rows).Error
	})
	if err != nil {
		return nil, err
	}
	out := make([]TimelineEventView, 0, len(rows))
	for _, row := range rows {
		out = append(out, timelineEventViewFromModel(row))
	}
	return out, nil
}

// VisionStatus 实现 VideoVisualZoomProvider：返回有效视觉槽位状态及 video_qa_zoom 当前授权代次。
func (s *ContentAnalysisService) VisionStatus(ctx context.Context) (*VisionRouteStatus, error) {
	if s.textAI == nil {
		return &VisionRouteStatus{Reason: "视觉路由尚未初始化"}, nil
	}
	routing, err := s.textAI.RoutingStatus(ctx)
	if err != nil {
		return nil, err
	}
	return &VisionRouteStatus{
		Available: routing.Vision.Available,
		Provider:  routing.Vision.Provider,
		Model:     routing.Vision.Model,
		Revision:  routing.Purposes[AIPurposeVideoQAZoom].Revision,
		Reason:    routing.Vision.Reason,
	}, nil
}

// ValidateVisionGrant 实现 VideoVisualZoomProvider：校验指定视觉用途授权代次。
func (s *ContentAnalysisService) ValidateVisionGrant(ctx context.Context, purpose, revision string) error {
	if s.textAI == nil {
		return ErrTextAIUnavailable
	}
	return s.textAI.Validate(ctx, purpose, revision)
}

// ExtractZoomFrames 实现 VideoVisualZoomProvider：短暂持有共享 MediaWorkSlot + 路径读锁，
// 抽帧前后双检 source_version，返回带 mm:ss 角标的高清内存帧；返回时两把锁均已释放。
func (s *ContentAnalysisService) ExtractZoomFrames(ctx context.Context, req VisualZoomExtractRequest) ([]ZoomFrame, error) {
	if req.VideoID == 0 || req.VideoID > experienceMaxSafeInteger || len(req.Intervals) == 0 {
		return nil, ErrVideoQAZoomInvalid
	}
	maxFrames := req.MaxFrames
	if maxFrames <= 0 {
		maxFrames = 4
	}
	if maxFrames > 8 {
		maxFrames = 8
	}
	maxWidth := req.MaxWidth
	if maxWidth <= 0 {
		maxWidth = contentZoomFrameDefaultW
	}
	if maxWidth > contentZoomFrameMaxW {
		maxWidth = contentZoomFrameMaxW
	}

	if err := s.mediaSlot.Acquire(ctx); err != nil {
		return nil, err
	}
	defer s.mediaSlot.Release()

	unlockPaths, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer unlockPaths()

	var (
		video      models.Video
		size       int64
		mtimeNS    int64
		durationMS int64
		cropPrefix string
	)
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		v, info, vErr := bookmarkSourceInScope(silent, req.VideoID)
		if vErr != nil {
			return vErr
		}
		video = v
		size = info.Size()
		mtimeNS = info.ModTime().UnixNano()
		if req.SourceVersion != "" && videoSourceVersion(req.VideoID, size, mtimeNS) != req.SourceVersion {
			return ErrContentAnalysisSourceChanged
		}
		durationMS = chapterDuration(video)
		if durationMS <= 0 {
			return ErrChapterDurationUnknown
		}
		if crop, ok := loadPersistedVideoCropRect(ctx, req.VideoID, size, mtimeNS); ok {
			cropPrefix = crop.ffmpegSARCropPrefix()
		}
		return nil
	})
	if err != nil {
		return nil, err
	}

	samplePoints := planZoomSampleTimestamps(req.Intervals, durationMS, maxFrames)
	if len(samplePoints) == 0 {
		return nil, ErrVideoQAZoomInvalid
	}

	longVideo := durationMS >= 3600*1000
	frames := make([]ZoomFrame, 0, len(samplePoints))
	for _, atMS := range samplePoints {
		if ctx.Err() != nil {
			clearZoomFrameBytes(frames)
			return nil, ctx.Err()
		}
		img, extErr := s.extractFrame(ctx, video.Path, atMS, cropPrefix, maxWidth, maxWidth)
		if extErr != nil {
			continue
		}
		jpegBytes, encErr := encodeZoomFrameJPEG(img, atMS, longVideo, maxWidth)
		if encErr != nil {
			continue
		}
		frames = append(frames, ZoomFrame{
			Index:    len(frames) + 1,
			AtMS:     atMS,
			MimeType: "image/jpeg",
			JPEG:     jpegBytes,
		})
	}
	if len(frames) == 0 {
		return nil, ErrContentAnalysisOutputInvalid
	}

	after, statErr := os.Stat(video.Path)
	if statErr != nil || !after.Mode().IsRegular() || after.Size() != size || after.ModTime().UnixNano() != mtimeNS {
		clearZoomFrameBytes(frames)
		return nil, ErrContentAnalysisSourceChanged
	}
	return frames, nil
}

func planZoomSampleTimestamps(intervals []TimeIntervalMS, durationMS int64, maxFrames int) []int64 {
	if durationMS <= 0 || maxFrames <= 0 {
		return nil
	}
	clamped := make([]TimeIntervalMS, 0, len(intervals))
	for _, iv := range intervals {
		s := max(int64(0), iv.StartMS)
		e := min(durationMS, iv.EndMS)
		if e > s {
			clamped = append(clamped, TimeIntervalMS{StartMS: s, EndMS: e})
		}
	}
	if len(clamped) == 0 {
		return nil
	}
	sort.Slice(clamped, func(i, j int) bool { return clamped[i].StartMS < clamped[j].StartMS })

	// 每个区间先配 1 帧中点；有余量时按区间长度分配至多 2 点（1/3 与 2/3）。
	perInterval := make([]int, len(clamped))
	used := 0
	for i := range clamped {
		if used >= maxFrames {
			break
		}
		perInterval[i] = 1
		used++
	}
	for used < maxFrames {
		added := false
		for i, iv := range clamped {
			if used >= maxFrames {
				break
			}
			if iv.EndMS-iv.StartMS >= 6000 && perInterval[i] < 2 {
				perInterval[i]++
				used++
				added = true
			}
		}
		if !added {
			break
		}
	}

	points := make([]int64, 0, used)
	for i, iv := range clamped {
		n := perInterval[i]
		if n <= 0 {
			continue
		}
		span := iv.EndMS - iv.StartMS
		if n == 1 {
			points = append(points, min(durationMS-1, iv.StartMS+span/2))
		} else {
			for k := 1; k <= n; k++ {
				pt := iv.StartMS + int64(math.Round(float64(span)*float64(k)/float64(n+1)))
				points = append(points, min(durationMS-1, max(int64(0), pt)))
			}
		}
	}
	return normalizeCandidateTimestamps(points, durationMS)
}

// CompleteZoomVision 实现 VideoVisualZoomProvider：在零锁状态下通过 effectiveVision 发送局部高清帧复查。
func (s *ContentAnalysisService) CompleteZoomVision(ctx context.Context, req VisualZoomVisionRequest) (string, error) {
	if s.textAI == nil {
		return "", ErrTextAIUnavailable
	}
	if len(req.Frames) == 0 {
		return "", ErrVideoQAZoomInvalid
	}
	maxZoomTimeout := 90 * time.Second
	if req.Purpose == AIPurposeContentAnalysis {
		maxZoomTimeout = 180 * time.Second
	}
	timeout := 60 * time.Second
	if req.TimeoutSec > 0 {
		timeout = clampDuration(time.Duration(req.TimeoutSec)*time.Second, 60*time.Second, maxZoomTimeout)
	}
	resolved, _ := s.textAI.ResolveCapability(ctx, AICapabilityVision)
	parts := buildZoomVisionParts(req.TextPayload, req.Frames, resolved.APIKey)
	reply, err := s.textAI.CompleteVision(ctx, req.Purpose, req.Revision, req.Instruction, parts, VisionCompletionOpts{
		Timeout:          timeout,
		MaxResponseBytes: 2 << 20,
		Allow429Retry:    false,
	})
	// 立即释放请求体内的 base64 帧引用。
	for i := range parts {
		parts[i] = nil
	}
	return reply, err
}

// ResolveContentAnalysisPoint 校验视频可见性、源版本并将 StartMS 钳制到 [0, duration_ms-1]，复用 ChapterResolution 返回。
func (s *ContentAnalysisService) ResolveContentAnalysisPoint(ctx context.Context, req ResolveAnalysisPointRequest) (*ChapterResolution, error) {
	if req.VideoID == 0 || req.VideoID > experienceMaxSafeInteger || req.StartMS < 0 || req.StartMS > experienceMaxSafeInteger {
		return nil, ErrContentAnalysisSourceChanged
	}
	unlockPaths, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer unlockPaths()

	var resolution *ChapterResolution
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		video, info, vErr := bookmarkSourceInScope(silent, req.VideoID)
		if vErr != nil {
			return vErr
		}
		currentSource := videoSourceVersion(req.VideoID, info.Size(), info.ModTime().UnixNano())
		if req.SourceVersion != "" && req.SourceVersion != currentSource {
			return ErrContentAnalysisSourceChanged
		}
		if req.AnalysisID > 0 {
			var analysis models.VideoContentAnalysis
			if aErr := silent.Select("id", "source_version").Where("id = ? AND video_id = ?", req.AnalysisID, req.VideoID).First(&analysis).Error; aErr != nil {
				if errors.Is(aErr, gorm.ErrRecordNotFound) {
					return ErrContentAnalysisNotFound
				}
				return aErr
			}
			if analysis.SourceVersion != currentSource {
				return ErrContentAnalysisSourceChanged
			}
		}
		durationMS := chapterDuration(video)
		if durationMS <= 0 {
			return ErrChapterDurationUnknown
		}
		clamped := req.StartMS
		if clamped >= durationMS {
			clamped = durationMS - 1
		}
		resolution = &ChapterResolution{
			VideoID:       req.VideoID,
			StartMS:       clamped,
			SourceVersion: currentSource,
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return resolution, nil
}

// DeleteVideoContentAnalysis 删除单部视频的派生内容分析（级联删 events/facets），
// 不触碰原片、人工章节、已批准正式标签或作业幂等墓碑。
func (s *ContentAnalysisService) DeleteVideoContentAnalysis(ctx context.Context, videoID uint) (bool, error) {
	if videoID == 0 || videoID > experienceMaxSafeInteger {
		return false, nil
	}
	var deleted bool
	err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		res := silent.Where("video_id = ?", videoID).Delete(&models.VideoContentAnalysis{})
		if res.Error != nil {
			return res.Error
		}
		deleted = res.RowsAffected > 0
		return nil
	})
	return deleted, err
}
