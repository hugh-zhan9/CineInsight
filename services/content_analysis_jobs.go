package services

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"sort"
	"strings"
	"time"
	"video-master/database"
	"video-master/models"
	"video-master/services/subtitleparser"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"gorm.io/gorm/logger"
)

type PrepareContentAnalysisRequest struct {
	VideoID     uint   `json:"video_id"`
	QualityTier string `json:"quality_tier,omitempty"`
}

type StartContentAnalysisRequest struct {
	RequestID           string `json:"request_id"`
	VideoID             uint   `json:"video_id"`
	SourceVersion       string `json:"source_version"`
	SubtitleFingerprint string `json:"subtitle_fingerprint"`
	QualityTier         string `json:"quality_tier,omitempty"`
	PurposeRevision     string `json:"purpose_revision"`
	ConfirmedScope      bool   `json:"confirmed_scope"`
	ForceReanalyze      bool   `json:"force_reanalyze,omitempty"`
}

type ResumeContentAnalysisRequest struct {
	JobID           uint   `json:"job_id"`
	RequestID       string `json:"request_id"`
	PurposeRevision string `json:"purpose_revision"`
	AllowPartial    bool   `json:"allow_partial,omitempty"`
}

type ContentAnalysisJobStart struct {
	JobID    uint   `json:"job_id"`
	Status   string `json:"status"`
	Revision uint64 `json:"revision"`
}

type ContentAnalysisJobQuery struct {
	VideoID  uint `json:"video_id"`
	CursorID uint `json:"cursor_id"`
	Limit    int  `json:"limit"`
}

type ContentAnalysisJobPage struct {
	Items      []models.VideoContentAnalysisJob `json:"items"`
	NextCursor uint                             `json:"next_cursor"`
}

// ExperienceResult 信封类型（供 Wails App 绑定层返回，与 experience_contract.go 口径一致）。
type AIRoutingStatusResult struct {
	Status string           `json:"status"`
	Data   *AIRoutingStatus `json:"data"`
	Error  *ExperienceError `json:"error"`
}

type VideoContentAnalysisResult struct {
	Status string                    `json:"status"`
	Data   *VideoContentAnalysisView `json:"data"`
	Error  *ExperienceError          `json:"error"`
}

type ContentAnalysisJobPageResult struct {
	Status string                  `json:"status"`
	Data   *ContentAnalysisJobPage `json:"data"`
	Error  *ExperienceError        `json:"error"`
}

type ContentAnalysisPreparationResult struct {
	Status string                      `json:"status"`
	Data   *ContentAnalysisPreparation `json:"data"`
	Error  *ExperienceError            `json:"error"`
}

type ContentAnalysisJobStartResult struct {
	Status string                   `json:"status"`
	Data   *ContentAnalysisJobStart `json:"data"`
	Error  *ExperienceError         `json:"error"`
}

// ContentAnalysisStateEvent 是 Wails 事件 content-analysis-state 的纯脱敏载荷（不含路径/密钥/正文）。
type ContentAnalysisStateEvent struct {
	JobID            uint      `json:"job_id"`
	VideoID          uint      `json:"video_id"`
	Revision         uint64    `json:"revision"`
	Status           string    `json:"status"`
	Phase            string    `json:"phase"`
	IsPartial        bool      `json:"is_partial"`
	CompletedWindows int       `json:"completed_windows"`
	TotalWindows     int       `json:"total_windows"`
	FailedWindows    int       `json:"failed_windows"`
	ErrorCode        string    `json:"error_code"`
	UpdatedAt        time.Time `json:"updated_at" ts_type:"string"`
}

type contentAnalysisRuntime struct {
	cancel  context.CancelFunc
	db      *gorm.DB
	videoID uint
	title   string
	running bool // false = queued, true = running
}

type contentSourceSnapshot struct {
	video               models.Video
	size                int64
	mtimeNS             int64
	durationMS          int64
	aspect              float64
	cropPrefix          string
	sourceVersion       string
	subtitleFingerprint string
	subtitleEntries     []subtitleparser.EditorSegment
	subtitleChars       int
	analysisMode        string
	reusableExisting    bool
	reusableAnalysisID  uint
}

func contentAnalysisRequestDigest(v any) string {
	raw, _ := json.Marshal(v)
	return fmtDigest(sha256.Sum256(raw))
}

func (s *ContentAnalysisService) readContentSourceSnapshot(ctx context.Context, videoID uint) (*contentSourceSnapshot, error) {
	if videoID == 0 || videoID > experienceMaxSafeInteger {
		return nil, ErrBookmarkSourceUnavailable
	}
	unlockPaths, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, err
	}
	defer unlockPaths()

	snap := &contentSourceSnapshot{}
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		video, info, vErr := bookmarkSourceInScope(silent, videoID)
		if vErr != nil {
			return vErr
		}
		durationMS := chapterDuration(video)
		if durationMS <= 0 {
			return ErrChapterDurationUnknown
		}
		snap.video = video
		snap.size = info.Size()
		snap.mtimeNS = info.ModTime().UnixNano()
		snap.durationMS = durationMS
		snap.sourceVersion = videoSourceVersion(videoID, snap.size, snap.mtimeNS)
		if video.Width > 0 && video.Height > 0 {
			snap.aspect = float64(video.Width) / float64(video.Height)
		}
		if crop, ok := loadPersistedVideoCropRect(ctx, videoID, snap.size, snap.mtimeNS); ok {
			snap.cropPrefix = crop.ffmpegSARCropPrefix()
			if cropAspect := crop.contentAspect(); cropAspect > 0 {
				snap.aspect = cropAspect
			}
		}
		snap.subtitleFingerprint, snap.subtitleEntries, snap.subtitleChars = readOptionalSRTFingerprint(ctx, video.Path)
		if snap.subtitleFingerprint != "" {
			snap.analysisMode = models.ContentAnalysisModeAudiovisualHybrid
		} else {
			snap.analysisMode = models.ContentAnalysisModeVisualOnly
		}

		var existing models.VideoContentAnalysis
		if eErr := silent.Select("id", "source_version", "subtitle_fingerprint").Where("video_id = ?", videoID).First(&existing).Error; eErr == nil {
			if existing.SourceVersion == snap.sourceVersion && existing.SubtitleFingerprint == snap.subtitleFingerprint {
				snap.reusableExisting = true
				snap.reusableAnalysisID = existing.ID
			}
		}

		_, after, aErr := bookmarkSourceInScope(silent, videoID)
		if aErr != nil {
			return aErr
		}
		if after.Size() != snap.size || after.ModTime().UnixNano() != snap.mtimeNS {
			return ErrContentAnalysisSourceChanged
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return snap, nil
}

// PrepareContentAnalysis 核验授权、读取源/字幕指纹、计算自适应抽帧与费用预览（零外部网络调用）。
func (s *ContentAnalysisService) PrepareContentAnalysis(ctx context.Context, req PrepareContentAnalysisRequest) (*ContentAnalysisPreparation, error) {
	if s.textAI == nil {
		return nil, ErrContentAnalysisUnavailable
	}
	routing, err := s.textAI.RoutingStatus(ctx)
	if err != nil {
		return nil, err
	}
	purpose := routing.Purposes[AIPurposeContentAnalysis]
	if !purpose.Enabled {
		return nil, ErrContentAnalysisDisabled
	}
	if !routing.Vision.Available || !routing.Text.Available {
		return nil, ErrContentAnalysisUnavailable
	}

	var defaultTier string
	_ = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		var settings models.Settings
		if err := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).Select("content_analysis_quality_tier").First(&settings).Error; err == nil {
			defaultTier = settings.ContentAnalysisQualityTier
		}
		return nil
	})
	tier := req.QualityTier
	if strings.TrimSpace(tier) == "" {
		tier = defaultTier
	}
	tier = NormalizeContentAnalysisQualityTier(tier)

	snap, err := s.readContentSourceSnapshot(ctx, req.VideoID)
	if err != nil {
		return nil, err
	}
	budget := PlanContentKeyframeBudget(snap.durationMS, snap.aspect, tier)
	return &ContentAnalysisPreparation{
		VideoID:              req.VideoID,
		Title:                sanitizeTitleForPrompt(snap.video),
		DurationMS:           snap.durationMS,
		SourceVersion:        snap.sourceVersion,
		SubtitleFingerprint:  snap.subtitleFingerprint,
		AnalysisMode:         snap.analysisMode,
		QualityTier:          tier,
		OutputLanguage:       NormalizeAIOutputLanguage(routing.OutputLanguage),
		VisionProvider:       routing.Vision.Provider,
		VisionModel:          routing.Vision.Model,
		TextProvider:         routing.Text.Provider,
		TextModel:            routing.Text.Model,
		PurposeRevision:      purpose.Revision,
		EstimatedFrames:      budget.TargetFrames,
		EstimatedSheets:      budget.TargetSheets,
		EstimatedMapRequests: budget.EstimatedMapRequests,
		EstimatedReduceCalls: 2,
		SubtitleChars:        snap.subtitleChars,
		EstimatedInputTokens: estimateAnalysisInputTokens(budget, snap.subtitleChars),
		ReusableExisting:     snap.reusableExisting,
		ReusableAnalysisID:   snap.reusableAnalysisID,
	}, nil
}

func (s *ContentAnalysisService) checkOpenAndCapacity() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return ErrPlaybackQuiesced
	}
	if len(s.active) >= contentAnalysisMaxActive {
		return ErrContentAnalysisBusy
	}
	return nil
}

// StartContentAnalysis 幂等创建分析作业（UUID + SHA256 Digest + ON CONFLICT DO NOTHING）并在后台执行 Map-Reduce。
// 所有磁盘/锁/数据库操作均在 s.mu 外完成，确保 beforeClose 的纯内存 ActiveQuitSnapshot 永不阻塞于 I/O。
func (s *ContentAnalysisService) StartContentAnalysis(ctx context.Context, req StartContentAnalysisRequest) (*ContentAnalysisJobStart, error) {
	if !validLibraryQueryRequestID(req.RequestID) || !req.ConfirmedScope || req.VideoID == 0 || req.VideoID > experienceMaxSafeInteger {
		return nil, ErrLibraryQueryInvalid
	}
	tier := NormalizeContentAnalysisQualityTier(req.QualityTier)
	digest := contentAnalysisRequestDigest(req)

	var existing models.VideoContentAnalysisJob
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		return db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).Where("request_id = ?", req.RequestID).First(&existing).Error
	})
	if err == nil {
		return existingContentAnalysisStart(existing, digest)
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	if err := s.checkOpenAndCapacity(); err != nil {
		return nil, err
	}
	if s.textAI == nil {
		return nil, ErrContentAnalysisUnavailable
	}
	if err := mapTextAIGrantError(s.textAI.Validate(ctx, AIPurposeContentAnalysis, req.PurposeRevision)); err != nil {
		return nil, err
	}
	routing, err := s.textAI.RoutingStatus(ctx)
	if err != nil {
		return nil, err
	}
	if routing.Purposes[AIPurposeContentAnalysis].Revision != req.PurposeRevision {
		return nil, ErrContentAnalysisConfigChanged
	}

	snap, err := s.readContentSourceSnapshot(ctx, req.VideoID)
	if err != nil {
		return nil, err
	}
	if snap.sourceVersion != req.SourceVersion || snap.subtitleFingerprint != req.SubtitleFingerprint {
		return nil, ErrContentAnalysisSourceChanged
	}

	budget := PlanContentKeyframeBudget(snap.durationMS, snap.aspect, tier)
	videoID := req.VideoID
	title := sanitizeTitleForPrompt(snap.video)
	job := models.VideoContentAnalysisJob{
		RequestID:           req.RequestID,
		RequestDigest:       digest,
		VideoID:             &videoID,
		TitleSnapshot:       title,
		Status:              models.ContentAnalysisJobQueued,
		Phase:               "planning",
		Revision:            1,
		Attempt:             1,
		SourceSize:          snap.size,
		SourceModTimeNS:     snap.mtimeNS,
		SourceVersion:       snap.sourceVersion,
		SubtitleFingerprint: snap.subtitleFingerprint,
		AnalysisMode:        snap.analysisMode,
		QualityTier:         tier,
		PipelineVersion:     contentAnalysisPipelineVersion,
		PurposeRevision:     req.PurposeRevision,
		VisionModel:         routing.Vision.Model,
		TextModel:           routing.Text.Model,
		PlannedFrames:       budget.TargetFrames,
		PlannedSheets:       budget.TargetSheets,
		TotalWindows:        budget.EstimatedMapRequests,
		DurationMS:          0,
	}

	created := false
	var jobDB *gorm.DB
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		jobDB = database.DB
		res := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).
			Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "request_id"}}, DoNothing: true}).
			Create(&job)
		if res.Error != nil {
			return res.Error
		}
		created = res.RowsAffected == 1
		if !created {
			return db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).
				Where("request_id = ?", req.RequestID).First(&existing).Error
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if !created {
		return existingContentAnalysisStart(existing, digest)
	}

	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		s.finalizeJobTerminal(jobDB, &job, models.ContentAnalysisJobInterrupted, "interrupted", ErrPlaybackQuiesced, 0, 0, 0, 0, 0)
		return nil, ErrPlaybackQuiesced
	}
	if len(s.active) >= contentAnalysisMaxActive {
		s.mu.Unlock()
		s.finalizeJobTerminal(jobDB, &job, models.ContentAnalysisJobCancelled, "content_analysis_busy", ErrContentAnalysisBusy, 0, 0, 0, 0, 0)
		return nil, ErrContentAnalysisBusy
	}
	s.spawnWorkerLocked(jobDB, job, snap, budget, nil)
	s.mu.Unlock()
	return &ContentAnalysisJobStart{JobID: job.ID, Status: job.Status, Revision: job.Revision}, nil
}

// ResumeContentAnalysis 从失败/中断作业的已完成窗口检查点续跑（跳过已完成窗口，或按 allow_partial 直接汇总）。
func (s *ContentAnalysisService) ResumeContentAnalysis(ctx context.Context, req ResumeContentAnalysisRequest) (*ContentAnalysisJobStart, error) {
	if !validLibraryQueryRequestID(req.RequestID) || req.JobID == 0 || req.JobID > experienceMaxSafeInteger {
		return nil, ErrLibraryQueryInvalid
	}
	digest := contentAnalysisRequestDigest(req)

	var existing models.VideoContentAnalysisJob
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		return db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).Where("request_id = ?", req.RequestID).First(&existing).Error
	})
	if err == nil {
		return existingContentAnalysisStart(existing, digest)
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	if err := s.checkOpenAndCapacity(); err != nil {
		return nil, err
	}
	if s.textAI == nil {
		return nil, ErrContentAnalysisUnavailable
	}
	if err := mapTextAIGrantError(s.textAI.Validate(ctx, AIPurposeContentAnalysis, req.PurposeRevision)); err != nil {
		return nil, err
	}
	routing, err := s.textAI.RoutingStatus(ctx)
	if err != nil {
		return nil, err
	}
	if routing.Purposes[AIPurposeContentAnalysis].Revision != req.PurposeRevision {
		return nil, ErrContentAnalysisConfigChanged
	}

	var prevJob models.VideoContentAnalysisJob
	var prevWindows []models.VideoContentAnalysisWindow
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		if err := silent.First(&prevJob, req.JobID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return ErrContentAnalysisNotFound
			}
			return err
		}
		if prevJob.Compacted || prevJob.VideoID == nil ||
			(prevJob.Status != models.ContentAnalysisJobFailed && prevJob.Status != models.ContentAnalysisJobInterrupted) {
			return ErrContentAnalysisConflict
		}
		return silent.Where("job_id = ?", prevJob.ID).Order("window_index ASC").Find(&prevWindows).Error
	})
	if err != nil {
		return nil, err
	}

	snap, err := s.readContentSourceSnapshot(ctx, *prevJob.VideoID)
	if err != nil {
		return nil, err
	}
	if snap.sourceVersion != prevJob.SourceVersion || snap.subtitleFingerprint != prevJob.SubtitleFingerprint || routing.Vision.Model != prevJob.VisionModel {
		// 源片、字幕或视觉模型已变化：将旧检查点作业标为 obsolete 并拒绝续跑。
		_ = database.WithOperationContext(ctx, func(db *gorm.DB) error {
			return db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).
				Model(&models.VideoContentAnalysisJob{}).
				Where("id = ? AND status IN ?", prevJob.ID, []string{models.ContentAnalysisJobFailed, models.ContentAnalysisJobInterrupted}).
				Updates(map[string]any{"status": models.ContentAnalysisJobObsolete, "error_code": "content_analysis_source_changed", "revision": gorm.Expr("revision + 1"), "updated_at": s.now()}).Error
		})
		return nil, ErrContentAnalysisSourceChanged
	}

	completedMap := map[int]models.VideoContentAnalysisWindow{}
	for _, w := range prevWindows {
		if w.Status == models.ContentAnalysisWindowCompleted && strings.TrimSpace(w.ResultJSON) != "" {
			completedMap[w.WindowIndex] = w
		}
	}
	totalWindows := max(prevJob.TotalWindows, len(prevWindows))
	if req.AllowPartial {
		minRequired := int(math.Ceil(float64(totalWindows) * 0.8))
		if totalWindows == 0 || len(completedMap) < minRequired {
			return nil, ErrContentAnalysisConflict
		}
	}

	tier := NormalizeContentAnalysisQualityTier(prevJob.QualityTier)
	budget := PlanContentKeyframeBudget(snap.durationMS, snap.aspect, tier)
	videoID := *prevJob.VideoID
	resumedJob := models.VideoContentAnalysisJob{
		RequestID:           req.RequestID,
		RequestDigest:       digest,
		VideoID:             &videoID,
		TitleSnapshot:       sanitizeTitleForPrompt(snap.video),
		Status:              models.ContentAnalysisJobQueued,
		Phase:               "planning",
		Revision:            1,
		Attempt:             prevJob.Attempt + 1,
		SourceSize:          snap.size,
		SourceModTimeNS:     snap.mtimeNS,
		SourceVersion:       snap.sourceVersion,
		SubtitleFingerprint: snap.subtitleFingerprint,
		AnalysisMode:        snap.analysisMode,
		QualityTier:         tier,
		PipelineVersion:     contentAnalysisPipelineVersion,
		PurposeRevision:     req.PurposeRevision,
		VisionModel:         routing.Vision.Model,
		TextModel:           routing.Text.Model,
		PlannedFrames:       budget.TargetFrames,
		PlannedSheets:       budget.TargetSheets,
		TotalWindows:        budget.EstimatedMapRequests,
		CompletedWindows:    len(completedMap),
		DurationMS:          0,
		AllowPartial:        req.AllowPartial,
	}

	created := false
	var jobDB *gorm.DB
	err = database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		jobDB = database.DB
		silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		res := silent.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "request_id"}}, DoNothing: true}).Create(&resumedJob)
		if res.Error != nil {
			return res.Error
		}
		created = res.RowsAffected == 1
		if !created {
			return silent.Where("request_id = ?", req.RequestID).First(&existing).Error
		}
		// 复制已完成窗口检查点到新作业，保留原作业的 RequestID 墓碑不动。
		for _, w := range completedMap {
			clone := models.VideoContentAnalysisWindow{
				JobID:        resumedJob.ID,
				WindowIndex:  w.WindowIndex,
				StartMS:      w.StartMS,
				EndMS:        w.EndMS,
				FrameCount:   w.FrameCount,
				SheetCount:   w.SheetCount,
				Status:       models.ContentAnalysisWindowCompleted,
				ResultJSON:   w.ResultJSON,
				RequestCount: w.RequestCount,
				DurationMS:   w.DurationMS,
				UpdatedAt:    s.now(),
			}
			if cErr := silent.Create(&clone).Error; cErr != nil {
				return cErr
			}
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if !created {
		return existingContentAnalysisStart(existing, digest)
	}

	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		s.finalizeJobTerminal(jobDB, &resumedJob, models.ContentAnalysisJobInterrupted, "interrupted", ErrPlaybackQuiesced, len(completedMap), 0, 0, 0, 0)
		return nil, ErrPlaybackQuiesced
	}
	if len(s.active) >= contentAnalysisMaxActive {
		s.mu.Unlock()
		s.finalizeJobTerminal(jobDB, &resumedJob, models.ContentAnalysisJobCancelled, "content_analysis_busy", ErrContentAnalysisBusy, len(completedMap), 0, 0, 0, 0)
		return nil, ErrContentAnalysisBusy
	}
	s.spawnWorkerLocked(jobDB, resumedJob, snap, budget, completedMap)
	s.mu.Unlock()
	return &ContentAnalysisJobStart{JobID: resumedJob.ID, Status: resumedJob.Status, Revision: resumedJob.Revision}, nil
}

func existingContentAnalysisStart(job models.VideoContentAnalysisJob, digest string) (*ContentAnalysisJobStart, error) {
	if job.RequestDigest != digest {
		return nil, ErrContentAnalysisRequestUsed
	}
	status := job.Status
	if job.Compacted {
		status = "job_compacted"
	}
	return &ContentAnalysisJobStart{JobID: job.ID, Status: status, Revision: job.Revision}, nil
}

func mapTextAIGrantError(err error) error {
	if err == nil {
		return nil
	}
	switch {
	case errors.Is(err, ErrTextAIDisabled):
		return ErrContentAnalysisDisabled
	case errors.Is(err, ErrTextAIConfigChanged):
		return ErrContentAnalysisConfigChanged
	case errors.Is(err, ErrTextAIUnavailable):
		return ErrContentAnalysisUnavailable
	default:
		return err
	}
}

func (s *ContentAnalysisService) spawnWorkerLocked(
	jobDB *gorm.DB,
	job models.VideoContentAnalysisJob,
	snap *contentSourceSnapshot,
	budget ContentKeyframeBudget,
	preCompleted map[int]models.VideoContentAnalysisWindow,
) {
	budgetDur := s.shortBudget
	if snap.durationMS > contentLongHourCutoffMS {
		budgetDur = s.longBudget
	}
	if budgetDur <= 0 {
		budgetDur = contentAnalysisShortBudget
	}
	deadline := job.CreatedAt.Add(budgetDur)
	if deadline.IsZero() || deadline.Before(s.now()) {
		deadline = s.now().Add(budgetDur)
	}
	runCtx, cancel := context.WithDeadline(context.Background(), deadline)
	videoID := uint(0)
	if job.VideoID != nil {
		videoID = *job.VideoID
	}
	s.active[job.ID] = &contentAnalysisRuntime{
		cancel:  cancel,
		db:      jobDB,
		videoID: videoID,
		title:   job.TitleSnapshot,
		running: false,
	}
	s.workers.Add(1)
	registry, key := s.registry, s.registryKey
	go func() {
		if registry != nil && key != "" {
			registry.Begin(key)
			defer registry.End(key)
		}
		defer s.workers.Done()
		defer cancel()
		defer func() {
			s.mu.Lock()
			delete(s.active, job.ID)
			s.mu.Unlock()
		}()
		s.runContentAnalysisJob(runCtx, jobDB, job, snap, budget, preCompleted)
	}()
}

func (s *ContentAnalysisService) runContentAnalysisJob(
	ctx context.Context,
	jobDB *gorm.DB,
	job models.VideoContentAnalysisJob,
	snap *contentSourceSnapshot,
	budget ContentKeyframeBudget,
	preCompleted map[int]models.VideoContentAnalysisWindow,
) {
	started := s.now()
	completedCount := 0
	failedCount := 0
	requestCount := 0
	zoomUsed := 0
	var visionSecret, textSecret string
	finishTerminal := func(status, errCode string, cause error) {
		s.finalizeJobTerminal(jobDB, &job, status, errCode, cause, completedCount, failedCount, zoomUsed, requestCount, s.now().Sub(started).Milliseconds(), visionSecret, textSecret)
	}
	if err := s.jobSlot.Acquire(ctx); err != nil {
		finishTerminal(terminalStatusForCtx(ctx), "cancelled", err)
		return
	}
	defer s.jobSlot.Release()

	s.mu.Lock()
	if rt, ok := s.active[job.ID]; ok {
		rt.running = true
	}
	s.mu.Unlock()

	var (
		windowPlans         []contentWindowPlan
		enableRealtimeDedup bool
		plannedJob          models.VideoContentAnalysisJob
	)
	if err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		if database.DB != jobDB {
			return ErrContentAnalysisConfigChanged
		}
		windowPlans, enableRealtimeDedup = PlanContentWindowPlans(ctx, db, snap.video, snap.size, snap.mtimeNS, snap.durationMS, budget)
		jobCopy := job
		if err := s.transitionJob(db, &jobCopy, []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning}, map[string]any{
			"status":        models.ContentAnalysisJobRunning,
			"phase":         "planning",
			"total_windows": len(windowPlans),
		}); err != nil {
			return err
		}
		plannedJob = jobCopy
		return nil
	}); err != nil {
		finishTerminal(terminalStatusForCtx(ctx), contentErrorCode(err), err)
		return
	}
	job = plannedJob

	// 读取生效 APIKey（仅用于发前脱敏与报错清洗，绝不记录或落盘）。
	visionResolved, _ := s.textAI.ResolveCapability(ctx, AICapabilityVision)
	textResolved, _ := s.textAI.ResolveCapability(ctx, AICapabilityText)
	visionSecret = visionResolved.APIKey
	textSecret = textResolved.APIKey

	completedPayloads := make([]windowCheckpointPayload, 0, len(windowPlans))
	missingRanges := make([]TimeIntervalMS, 0)
	warnings := make([]string, 0)

	for _, win := range windowPlans {
		if ctx.Err() != nil {
			finishTerminal(terminalStatusForCtx(ctx), contentErrorCode(ctx.Err()), ctx.Err())
			return
		}
		if err := mapTextAIGrantError(s.textAI.Validate(ctx, AIPurposeContentAnalysis, job.PurposeRevision)); err != nil {
			finishTerminal(models.ContentAnalysisJobCancelled, contentErrorCode(err), err)
			return
		}

		// 若续跑时该窗口已有已完成检查点，直接跳过（零重复抽帧/零重复扣费）。
		if prevWin, ok := preCompleted[win.WindowIndex]; ok {
			var payload windowCheckpointPayload
			if json.Unmarshal([]byte(prevWin.ResultJSON), &payload) == nil {
				completedPayloads = append(completedPayloads, payload)
				completedCount++
				continue
			}
		}

		// AllowPartial 模式：仅汇总已完成窗口，不执行剩余窗口，记录缺失时段。
		if job.AllowPartial {
			missingRanges = append(missingRanges, TimeIntervalMS{StartMS: win.StartMS, EndMS: win.EndMS})
			failedCount++
			continue
		}

		// 1. 阶段：extracting — 短暂持有共享 mediaSlot + rLockLibraryPathsContext，完成后立即释放！
		_ = s.updateJobPhase(ctx, jobDB, &job, "extracting", completedCount, failedCount, requestCount)
		sheets, frameCount, extractErr := s.extractWindowSheetsLocked(ctx, snap, budget, win, enableRealtimeDedup)
		if extractErr != nil {
			s.recordWindowFailure(jobDB, job.ID, win, contentErrorCode(extractErr))
			failedCount++
			if errors.Is(extractErr, ErrContentAnalysisSourceChanged) {
				finishTerminal(models.ContentAnalysisJobObsolete, "content_analysis_source_changed", extractErr)
				return
			}
			finishTerminal(terminalStatusForCtx(ctx), contentErrorCode(extractErr), extractErr)
			return
		}

		// 2. 阶段：mapping — 零锁状态下发起 Vision HTTP 请求！
		_ = s.updateJobPhase(ctx, jobDB, &job, "mapping", completedCount, failedCount, requestCount)
		subCues, subSampled := sliceWindowSubtitles(snap.subtitleEntries, win.StartMS, win.EndMS, contentMapSubtitleMaxRunes)
		userParts, validCells, buildErr := buildMapUserParts(snap.video, snap.durationMS, snap.analysisMode, win, sheets, subCues, subSampled, visionResolved.APIKey)
		// 拼图字节已完成 base64 组装，立即释放源字节引用。
		sheetCount := len(sheets)
		clearBuiltSheetBytes(sheets)
		if buildErr != nil {
			finishTerminal(models.ContentAnalysisJobFailed, contentErrorCode(buildErr), buildErr)
			return
		}

		winStart := s.now()
		requestCount++
		rawReply, callErr := s.textAI.CompleteVision(ctx, AIPurposeContentAnalysis, job.PurposeRevision, contentMapInstruction, userParts, VisionCompletionOpts{
			Timeout:          textAIContentAnalysisMaxTimeout,
			MaxResponseBytes: 2 << 20,
			Allow429Retry:    true,
		})
		// 立即清空内存中的 base64 图片切片引用。
		for i := range userParts {
			userParts[i] = nil
		}
		winDurMS := s.now().Sub(winStart).Milliseconds()
		if callErr != nil {
			s.recordWindowFailure(jobDB, job.ID, win, contentErrorCode(callErr))
			failedCount++
			finishTerminal(terminalStatusForError(ctx, callErr), contentErrorCode(callErr), callErr)
			return
		}

		parsedMap, parseErr := parseAndValidateMapOutput(rawReply, win.StartMS, win.EndMS, snap.durationMS, validCells, snap.analysisMode == models.ContentAnalysisModeVisualOnly)
		if parseErr != nil {
			s.recordWindowFailure(jobDB, job.ID, win, contentErrorCode(parseErr))
			failedCount++
			finishTerminal(models.ContentAnalysisJobFailed, contentErrorCode(parseErr), parseErr)
			return
		}

		ckpt := windowCheckpointPayload{
			WindowIndex:    win.WindowIndex,
			StartMS:        win.StartMS,
			EndMS:          win.EndMS,
			CellTimestamps: validCells,
			MapOutput:      *parsedMap,
		}
		ckptJSON, _ := json.Marshal(ckpt)
		nextCompleted := completedCount + 1
		var updatedWinJob models.VideoContentAnalysisJob
		if err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
			if database.DB != jobDB {
				return ErrContentAnalysisConfigChanged
			}
			silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
			winRow := models.VideoContentAnalysisWindow{
				JobID:        job.ID,
				WindowIndex:  win.WindowIndex,
				StartMS:      win.StartMS,
				EndMS:        win.EndMS,
				FrameCount:   frameCount,
				SheetCount:   sheetCount,
				Status:       models.ContentAnalysisWindowCompleted,
				ResultJSON:   string(ckptJSON),
				RequestCount: 1,
				DurationMS:   winDurMS,
				UpdatedAt:    s.now(),
			}
			if err := silent.Clauses(clause.OnConflict{
				Columns:   []clause.Column{{Name: "job_id"}, {Name: "window_index"}},
				UpdateAll: true,
			}).Create(&winRow).Error; err != nil {
				return err
			}
			jobCopy := job
			if err := s.transitionJob(silent, &jobCopy, []string{models.ContentAnalysisJobRunning}, map[string]any{
				"completed_windows": nextCompleted,
				"failed_windows":    failedCount,
				"request_count":     requestCount,
			}); err != nil {
				return err
			}
			updatedWinJob = jobCopy
			return nil
		}); err != nil {
			finishTerminal(terminalStatusForError(ctx, err), contentErrorCode(err), err)
			return
		}
		completedCount = nextCompleted
		job = updatedWinJob
		completedPayloads = append(completedPayloads, ckpt)
	}

	// 3. 全局合并并规范化时间线事件（<=5s 中点切分、>5s 拒绝、RepresentativeMS < EndMS）。
	mergedEvents, normErr := normalizeMergedTimelineEvents(completedPayloads, snap.durationMS)
	if normErr != nil {
		finishTerminal(models.ContentAnalysisJobFailed, contentErrorCode(normErr), normErr)
		return
	}

	// 4. 阶段：zooming（可选二阶段高清复查，受档位预算封顶）。
	if !job.AllowPartial && budget.ZoomFrameBudget > 0 {
		if intervals := collectZoomIntervals(completedPayloads, snap.durationMS, budget.ZoomFrameBudget); len(intervals) > 0 {
			_ = s.updateJobPhase(ctx, jobDB, &job, "zooming", completedCount, failedCount, requestCount)
			frames, zErr := s.ExtractZoomFrames(ctx, VisualZoomExtractRequest{
				VideoID:       snap.video.ID,
				SourceVersion: snap.sourceVersion,
				Intervals:     intervals,
				MaxFrames:     budget.ZoomFrameBudget,
				MaxWidth:      contentZoomFrameDefaultW,
			})
			if zErr != nil {
				if errors.Is(zErr, ErrContentAnalysisSourceChanged) {
					finishTerminal(models.ContentAnalysisJobObsolete, "content_analysis_source_changed", zErr)
					return
				}
				if ctx.Err() != nil {
					finishTerminal(terminalStatusForCtx(ctx), contentErrorCode(ctx.Err()), ctx.Err())
					return
				}
				warnings = append(warnings, "zoom_refine_skipped")
			} else if len(frames) > 0 {
				zoomUsed = len(frames)
				requestCount++
				zoomPayload := buildPipelineZoomTextPayload(mergedEvents, frames)
				zoomReply, zCallErr := s.CompleteZoomVision(ctx, VisualZoomVisionRequest{
					Purpose:     AIPurposeContentAnalysis,
					Revision:    job.PurposeRevision,
					Instruction: contentZoomInstruction,
					TextPayload: zoomPayload,
					Frames:      frames,
					TimeoutSec:  180,
				})
				clearZoomFrameBytes(frames)
				if zCallErr != nil {
					if ctx.Err() != nil || errors.Is(zCallErr, ErrTextAIConfigChanged) || errors.Is(zCallErr, ErrTextAIDisabled) {
						finishTerminal(terminalStatusForError(ctx, zCallErr), contentErrorCode(zCallErr), zCallErr)
						return
					}
					warnings = append(warnings, "zoom_refine_skipped")
				} else if _, applyErr := applyZoomUpdates(zoomReply, mergedEvents); applyErr != nil {
					warnings = append(warnings, "zoom_refine_skipped")
				}
			}
		}
	}

	// 5a. 阶段：reducing — 结构化事实归约（Text LLM，>24k runes 自动分层归约，锚定 event_id/章节/标签）。
	_ = s.updateJobPhase(ctx, jobDB, &job, "reducing", completedCount, failedCount, requestCount)
	reduceRaw, reduceCalls, reduceErr := s.runReduceWithHierarchy(ctx, job.PurposeRevision, snap.video, snap.durationMS, snap.analysisMode, mergedEvents, textResolved.APIKey)
	requestCount += reduceCalls
	if reduceErr != nil {
		finishTerminal(terminalStatusForError(ctx, reduceErr), contentErrorCode(reduceErr), reduceErr)
		return
	}
	reduced, valErr := parseAndValidateReduceOutput(reduceRaw, mergedEvents, snap.durationMS, snap.sourceVersion, snap.subtitleFingerprint)
	if valErr != nil {
		finishTerminal(models.ContentAnalysisJobFailed, contentErrorCode(valErr), valErr)
		return
	}

	// 5b. 阶段：reducing — 独立纯文本直白摘要（DisableJSONMode，免嵌套 Schema 税，直说“谁在做什么”）；
	// 取消或授权失效按致命错误处理，其余错误或非标输出优雅保留 Step 5a 基线摘要。
	if !job.AllowPartial && len(reduced.Events) > 0 {
		if ctx.Err() != nil {
			finishTerminal(terminalStatusForCtx(ctx), contentErrorCode(ctx.Err()), ctx.Err())
			return
		}
		if err := mapTextAIGrantError(s.textAI.Validate(ctx, AIPurposeContentAnalysis, job.PurposeRevision)); err != nil {
			finishTerminal(terminalStatusForError(ctx, err), contentErrorCode(err), err)
			return
		}
		summaryInput := buildDirectSummaryUserPayload(snap.video, snap.durationMS, snap.analysisMode, reduced, textSecret, visionSecret)
		if summaryInput != "" {
			requestCount++
			summaryRaw, sumErr := s.textAI.CompleteText(ctx, AIPurposeContentAnalysis, job.PurposeRevision, contentDirectSummaryInstruction, summaryInput, TextCompletionOpts{
				Timeout:          textAIContentAnalysisMaxTimeout,
				MaxResponseBytes: 2 << 20,
				DisableJSONMode:  true,
				Allow429Retry:    true,
			})
			if sumErr != nil {
				if ctx.Err() != nil || errors.Is(sumErr, ErrTextAIConfigChanged) || errors.Is(sumErr, ErrTextAIDisabled) {
					finishTerminal(terminalStatusForError(ctx, sumErr), contentErrorCode(sumErr), sumErr)
					return
				}
				warnings = append(warnings, "direct_summary_skipped")
			} else if direct, ok := parseDirectSummaryOutput(summaryRaw); ok {
				reduced.OneLineSummary = direct.OneLineSummary
				reduced.FullSummary = direct.FullSummary
				if len(direct.KeyTakeaways) > 0 {
					reduced.KeyTakeaways = direct.KeyTakeaways
				}
				reduced.AnalysisFingerprint = computeAnalysisFingerprint(
					snap.sourceVersion,
					snap.subtitleFingerprint,
					contentAnalysisPipelineVersion,
					reduced.OneLineSummary,
					reduced.FullSummary,
					reduced.Events,
					reduced.ChapterSeeds,
					reduced.Facets,
				)
			} else {
				warnings = append(warnings, "direct_summary_skipped")
			}
		}
	}

	// 6. 阶段：committing — rLockLibraryPathsContext + os.Stat/字幕指纹复核 + CommitPurpose 单事务原子发布！
	_ = s.updateJobPhase(ctx, jobDB, &job, "committing", completedCount, failedCount, requestCount)
	unlockPaths, lockErr := rLockLibraryPathsContext(ctx)
	if lockErr != nil {
		finishTerminal(terminalStatusForError(ctx, lockErr), contentErrorCode(lockErr), lockErr)
		return
	}

	// 在路径读锁内、SQLite 写事务外复核字幕指纹，确保中途改动的字幕不会被发布为 fresh。
	currentSRT, _, _ := readOptionalSRTFingerprint(ctx, snap.video.Path)
	if currentSRT != snap.subtitleFingerprint {
		unlockPaths()
		finishTerminal(models.ContentAnalysisJobObsolete, "content_analysis_source_changed", ErrContentAnalysisSourceChanged)
		return
	}

	isPartial := len(missingRanges) > 0
	coverageRatio := 1.0
	if len(windowPlans) > 0 && isPartial {
		coverageRatio = float64(completedCount) / float64(len(windowPlans))
	}
	now := s.now()
	totalDurMS := now.Sub(started).Milliseconds()

	var committedJob models.VideoContentAnalysisJob
	commitErr := s.textAI.CommitPurpose(ctx, AIPurposeContentAnalysis, job.PurposeRevision, func() error {
		return database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
			if database.DB != jobDB {
				return ErrContentAnalysisConfigChanged
			}
			silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
			currentVideo, info, srcErr := bookmarkSourceInScope(silent, snap.video.ID)
			if srcErr != nil {
				return ErrContentAnalysisSourceChanged
			}
			if currentVideo.Path != snap.video.Path || videoSourceVersion(snap.video.ID, info.Size(), info.ModTime().UnixNano()) != snap.sourceVersion {
				return ErrContentAnalysisSourceChanged
			}

			// 确认作业仍处于 running（未被并发取消）。
			var currentJob models.VideoContentAnalysisJob
			if err := silent.First(&currentJob, job.ID).Error; err != nil {
				return err
			}
			if currentJob.Status != models.ContentAnalysisJobRunning {
				return ErrContentAnalysisConflict
			}

			// 原子替换发布态 3 表（VideoContentAnalysis + VideoTimelineEvent + VideoContentFacet）。
			var existing models.VideoContentAnalysis
			nextRevision := uint64(1)
			if err := silent.Where("video_id = ?", snap.video.ID).First(&existing).Error; err == nil {
				nextRevision = existing.Revision + 1
				if err := silent.Where("id = ?", existing.ID).Delete(&models.VideoContentAnalysis{}).Error; err != nil {
					return err
				}
			} else if !errors.Is(err, gorm.ErrRecordNotFound) {
				return err
			}

			originJobID := job.ID
			analysisRow := models.VideoContentAnalysis{
				VideoID:             snap.video.ID,
				OriginJobID:         &originJobID,
				Revision:            nextRevision,
				SourceSize:          snap.size,
				SourceModTimeNS:     snap.mtimeNS,
				SourceVersion:       snap.sourceVersion,
				SubtitleFingerprint: snap.subtitleFingerprint,
				AnalysisFingerprint: reduced.AnalysisFingerprint,
				DurationMS:          snap.durationMS,
				AnalysisMode:        snap.analysisMode,
				QualityTier:         job.QualityTier,
				PipelineVersion:     contentAnalysisPipelineVersion,
				VisionModel:         job.VisionModel,
				TextModel:           job.TextModel,
				OneLineSummary:      reduced.OneLineSummary,
				FullSummary:         reduced.FullSummary,
				KeyTakeawaysJSON:    marshalJSONSliceOrEmpty(reduced.KeyTakeaways),
				ChapterSeedsJSON:    marshalJSONSliceOrEmpty(reduced.ChapterSeeds),
				TagEvidenceJSON:     marshalJSONSliceOrEmpty(reduced.TagEvidence),
				MissingRangesJSON:   marshalJSONSliceOrEmpty(missingRanges),
				WarningsJSON:        marshalJSONSliceOrEmpty(warnings),
				IsPartial:           isPartial,
				CoverageRatio:       coverageRatio,
				EventCount:          len(reduced.Events),
				HighlightCount:      reduced.HighlightCount,
				AnalyzedAt:          now,
			}
			if err := silent.Create(&analysisRow).Error; err != nil {
				return err
			}
			eventRows := writeNormalizedEventRows(reduced.Events, analysisRow.ID, snap.video.ID)
			if len(eventRows) > 0 {
				if err := silent.Create(&eventRows).Error; err != nil {
					return err
				}
			}
			facetRows := writeFacetRows(reduced.Facets, analysisRow.ID, snap.video.ID)
			if len(facetRows) > 0 {
				if err := silent.Create(&facetRows).Error; err != nil {
					return err
				}
			}

			jobCopy := job
			if err := s.transitionJob(silent, &jobCopy, []string{models.ContentAnalysisJobRunning}, map[string]any{
				"status":            models.ContentAnalysisJobReady,
				"phase":             "committing",
				"completed_windows": completedCount,
				"failed_windows":    failedCount,
				"zoom_frames_used":  zoomUsed,
				"request_count":     requestCount,
				"duration_ms":       totalDurMS,
				"error_code":        "",
				"error_message":     "",
				"completed_at":      &now,
			}); err != nil {
				return err
			}
			if err := compactContentAnalysisJobs(silent); err != nil {
				return err
			}
			committedJob = jobCopy
			return nil
		})
	})
	unlockPaths()
	if commitErr != nil {
		if errors.Is(commitErr, ErrContentAnalysisSourceChanged) {
			finishTerminal(models.ContentAnalysisJobObsolete, "content_analysis_source_changed", commitErr)
			return
		}
		if !errors.Is(commitErr, ErrContentAnalysisConflict) {
			finishTerminal(terminalStatusForError(ctx, commitErr), contentErrorCode(commitErr), commitErr)
		}
		return
	}
	job = committedJob
	s.emitJobState(job, isPartial)
}

// extractWindowSheetsLocked 严格在单窗口本地抽帧与拼图期间持有 mediaSlot + rLockLibraryPathsContext，
// 返回前即刻释放两把锁，确保后续网络 HTTP 请求零占锁。
func (s *ContentAnalysisService) extractWindowSheetsLocked(
	ctx context.Context,
	snap *contentSourceSnapshot,
	budget ContentKeyframeBudget,
	win contentWindowPlan,
	enableRealtimeDedup bool,
) ([]BuiltContactSheet, int, error) {
	if err := s.mediaSlot.Acquire(ctx); err != nil {
		return nil, 0, err
	}
	defer s.mediaSlot.Release()

	unlockPaths, err := rLockLibraryPathsContext(ctx)
	if err != nil {
		return nil, 0, err
	}
	defer unlockPaths()

	before, err := os.Stat(snap.video.Path)
	if err != nil || !before.Mode().IsRegular() || before.Size() != snap.size || before.ModTime().UnixNano() != snap.mtimeNS {
		return nil, 0, ErrContentAnalysisSourceChanged
	}
	sheets, frameCount, err := extractAndBuildWindowSheets(ctx, s.extractFrame, snap.video.Path, snap.cropPrefix, snap.durationMS, budget, win, enableRealtimeDedup)
	if err != nil {
		return nil, 0, err
	}
	after, err := os.Stat(snap.video.Path)
	if err != nil || !after.Mode().IsRegular() || after.Size() != snap.size || after.ModTime().UnixNano() != snap.mtimeNS {
		clearBuiltSheetBytes(sheets)
		return nil, 0, ErrContentAnalysisSourceChanged
	}
	return sheets, frameCount, nil
}

func (s *ContentAnalysisService) updateJobPhase(ctx context.Context, jobDB *gorm.DB, job *models.VideoContentAnalysisJob, phase string, completed, failed, requests int) error {
	var nextJob models.VideoContentAnalysisJob
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		if database.DB != jobDB {
			return ErrContentAnalysisConfigChanged
		}
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		jobCopy := *job
		if err := s.transitionJob(silent, &jobCopy, []string{models.ContentAnalysisJobRunning}, map[string]any{
			"phase":             phase,
			"completed_windows": completed,
			"failed_windows":    failed,
			"request_count":     requests,
		}); err != nil {
			return err
		}
		nextJob = jobCopy
		return nil
	})
	if err == nil {
		*job = nextJob
		s.emitJobState(*job, job.AllowPartial)
	}
	return err
}

func (s *ContentAnalysisService) recordWindowFailure(jobDB *gorm.DB, jobID uint, win contentWindowPlan, errCode string) {
	writeCtx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	_ = database.WithOperationContext(writeCtx, func(db *gorm.DB) error {
		if database.DB != jobDB {
			return nil
		}
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		row := models.VideoContentAnalysisWindow{
			JobID:       jobID,
			WindowIndex: win.WindowIndex,
			StartMS:     win.StartMS,
			EndMS:       win.EndMS,
			Status:      models.ContentAnalysisWindowFailed,
			ErrorCode:   truncateRunes(errCode, 64),
			UpdatedAt:   s.now(),
		}
		return silent.Clauses(clause.OnConflict{
			Columns:   []clause.Column{{Name: "job_id"}, {Name: "window_index"}},
			UpdateAll: true,
		}).Create(&row).Error
	})
}

func (s *ContentAnalysisService) finalizeJobTerminal(jobDB *gorm.DB, job *models.VideoContentAnalysisJob, status, errCode string, cause error, completed, failed, zoomUsed, requests int, durationMS int64, secrets ...string) {
	writeCtx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	now := s.now()
	sanitizedErr := sanitizeContentErrorMessage(cause, secrets...)
	var finalJob models.VideoContentAnalysisJob
	transitioned := false
	txErr := database.TransactionWithContext(writeCtx, func(tx *gorm.DB) error {
		if database.DB != jobDB {
			return nil
		}
		silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		// 按活跃状态做终态收口（对齐 chapter_draft_jobs.go），避免前序事务回滚造成内存 revision 漂移后卡死在 running。
		res := silent.Model(&models.VideoContentAnalysisJob{}).
			Where("id = ? AND status IN ?", job.ID, []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning}).
			Updates(map[string]any{
				"status":            status,
				"completed_windows": completed,
				"failed_windows":    failed,
				"zoom_frames_used":  zoomUsed,
				"request_count":     requests,
				"duration_ms":       durationMS,
				"error_code":        truncateRunes(errCode, 64),
				"error_message":     sanitizedErr,
				"completed_at":      &now,
				"revision":          gorm.Expr("revision + 1"),
				"updated_at":        now,
			})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected != 1 {
			return nil
		}
		var reloaded models.VideoContentAnalysisJob
		if err := silent.First(&reloaded, job.ID).Error; err != nil {
			return err
		}
		if err := compactContentAnalysisJobs(silent); err != nil {
			return err
		}
		finalJob = reloaded
		transitioned = true
		return nil
	})
	if txErr == nil && transitioned {
		*job = finalJob
		s.emitJobState(finalJob, finalJob.AllowPartial)
	}
}

func (s *ContentAnalysisService) transitionJob(db *gorm.DB, job *models.VideoContentAnalysisJob, allowedStatuses []string, updates map[string]any) error {
	now := s.now()
	updates["revision"] = gorm.Expr("revision + 1")
	updates["updated_at"] = now
	res := db.Model(&models.VideoContentAnalysisJob{}).
		Where("id = ? AND revision = ? AND status IN ?", job.ID, job.Revision, allowedStatuses).
		Updates(updates)
	if res.Error != nil {
		return res.Error
	}
	if res.RowsAffected != 1 {
		return ErrContentAnalysisConflict
	}
	job.Revision++
	job.UpdatedAt = now
	if st, ok := updates["status"].(string); ok {
		job.Status = st
	}
	if ph, ok := updates["phase"].(string); ok {
		job.Phase = ph
	}
	if c, ok := updates["completed_windows"].(int); ok {
		job.CompletedWindows = c
	}
	if f, ok := updates["failed_windows"].(int); ok {
		job.FailedWindows = f
	}
	if tw, ok := updates["total_windows"].(int); ok {
		job.TotalWindows = tw
	}
	if ec, ok := updates["error_code"].(string); ok {
		job.ErrorCode = ec
	}
	return nil
}

func terminalStatusForCtx(ctx context.Context) string {
	if errors.Is(ctx.Err(), context.Canceled) {
		return models.ContentAnalysisJobCancelled
	}
	return models.ContentAnalysisJobFailed
}

func terminalStatusForError(ctx context.Context, err error) string {
	if errors.Is(ctx.Err(), context.Canceled) ||
		errors.Is(err, context.Canceled) ||
		errors.Is(err, ErrTextAIConfigChanged) ||
		errors.Is(err, ErrTextAIDisabled) ||
		errors.Is(err, ErrContentAnalysisConfigChanged) ||
		errors.Is(err, ErrContentAnalysisDisabled) {
		return models.ContentAnalysisJobCancelled
	}
	return models.ContentAnalysisJobFailed
}

func contentErrorCode(err error) string {
	if err == nil {
		return ""
	}
	switch {
	case errors.Is(err, context.DeadlineExceeded), errors.Is(err, ErrContentAnalysisTimeout):
		return "content_analysis_timeout"
	case errors.Is(err, context.Canceled):
		return "cancelled"
	case errors.Is(err, ErrContentAnalysisDisabled), errors.Is(err, ErrTextAIDisabled):
		return "content_analysis_disabled"
	case errors.Is(err, ErrContentAnalysisConfigChanged), errors.Is(err, ErrTextAIConfigChanged):
		return "content_analysis_config_changed"
	case errors.Is(err, ErrContentAnalysisUnavailable), errors.Is(err, ErrTextAIUnavailable):
		return "content_analysis_unavailable"
	case errors.Is(err, ErrContentAnalysisSourceChanged), errors.Is(err, ErrBookmarkSourceChanged):
		return "content_analysis_source_changed"
	case errors.Is(err, ErrContentAnalysisOutputInvalid), errors.Is(err, ErrTextAIOutput):
		return "content_analysis_output_invalid"
	default:
		return "content_analysis_failed"
	}
}

// CancelContentAnalysis 取消内容分析作业：
// expectedRevision == 0 仅允许取消处于 queued/running 活跃态的作业（供任务中心 Recent 行无 revision 取消）；
// expectedRevision > 0 执行严格 revision CAS，不匹配返回 ErrContentAnalysisConflict。
func (s *ContentAnalysisService) CancelContentAnalysis(ctx context.Context, jobID uint, expectedRevision uint64) (bool, error) {
	if jobID == 0 || jobID > experienceMaxSafeInteger || expectedRevision >= experienceMaxSafeInteger {
		return false, ErrLibraryQueryInvalid
	}
	var updatedJob models.VideoContentAnalysisJob
	var changed bool
	err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		now := s.now()
		q := silent.Model(&models.VideoContentAnalysisJob{}).
			Where("id = ? AND status IN ?", jobID, []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning})
		if expectedRevision > 0 {
			q = q.Where("revision = ?", expectedRevision)
		}
		res := q.Updates(map[string]any{
			"status":       models.ContentAnalysisJobCancelled,
			"error_code":   "cancelled",
			"revision":     gorm.Expr("revision + 1"),
			"completed_at": &now,
			"updated_at":   now,
		})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected != 1 {
			if expectedRevision > 0 {
				return ErrContentAnalysisConflict
			}
			return nil
		}
		changed = true
		if err := silent.First(&updatedJob, jobID).Error; err != nil {
			return err
		}
		return compactContentAnalysisJobs(silent)
	})
	if err != nil {
		return false, err
	}
	if changed {
		s.mu.Lock()
		rt := s.active[jobID]
		s.mu.Unlock()
		if rt != nil {
			rt.cancel()
		}
		s.emitJobState(updatedJob, updatedJob.AllowPartial)
	}
	return changed, nil
}

// CancelAllContentAnalyses 取消全部处于 queued/running 态的作业（任务中心 key 层与命令面板零参取消）。
func (s *ContentAnalysisService) CancelAllContentAnalyses(ctx context.Context) (bool, error) {
	var cancelledJobs []models.VideoContentAnalysisJob
	err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		if err := silent.Where("status IN ?", []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning}).
			Find(&cancelledJobs).Error; err != nil {
			return err
		}
		if len(cancelledJobs) == 0 {
			return nil
		}
		now := s.now()
		ids := make([]uint, 0, len(cancelledJobs))
		for i := range cancelledJobs {
			ids = append(ids, cancelledJobs[i].ID)
			cancelledJobs[i].Status = models.ContentAnalysisJobCancelled
			cancelledJobs[i].ErrorCode = "cancelled"
			cancelledJobs[i].Revision++
			cancelledJobs[i].UpdatedAt = now
		}
		if err := silent.Model(&models.VideoContentAnalysisJob{}).Where("id IN ?", ids).Updates(map[string]any{
			"status":       models.ContentAnalysisJobCancelled,
			"error_code":   "cancelled",
			"revision":     gorm.Expr("revision + 1"),
			"completed_at": &now,
			"updated_at":   now,
		}).Error; err != nil {
			return err
		}
		return compactContentAnalysisJobs(silent)
	})
	if err != nil {
		return false, err
	}
	s.mu.Lock()
	cancels := make([]context.CancelFunc, 0, len(s.active))
	for _, rt := range s.active {
		cancels = append(cancels, rt.cancel)
	}
	s.mu.Unlock()
	for _, cancel := range cancels {
		cancel()
	}
	for _, j := range cancelledJobs {
		s.emitJobState(j, j.AllowPartial)
	}
	return len(cancelledJobs) > 0 || len(cancels) > 0, nil
}

// ListContentAnalysisJobs 按游标分页列出未压缩的内容分析作业（静默 SQL）。
func (s *ContentAnalysisService) ListContentAnalysisJobs(ctx context.Context, query ContentAnalysisJobQuery) (*ContentAnalysisJobPage, error) {
	limit := query.Limit
	if limit <= 0 {
		limit = 20
	}
	if limit > 100 {
		limit = 100
	}
	page := &ContentAnalysisJobPage{Items: []models.VideoContentAnalysisJob{}}
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		q := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).Where("compacted = ?", false)
		if query.VideoID != 0 {
			q = q.Where("video_id = ?", query.VideoID)
		}
		if query.CursorID != 0 {
			q = q.Where("id < ?", query.CursorID)
		}
		if err := q.Order("id DESC").Limit(limit + 1).Find(&page.Items).Error; err != nil {
			return err
		}
		if len(page.Items) > limit {
			page.Items = page.Items[:limit]
			page.NextCursor = page.Items[len(page.Items)-1].ID
		}
		return nil
	})
	return page, err
}

// ListRecentJobsWithOpen 镜像 ChapterService.ListChapterJobsWithOpen：返回全部活跃作业 + 最近 N 条终态。
func (s *ContentAnalysisService) ListRecentJobsWithOpen(ctx context.Context, recent int) ([]models.VideoContentAnalysisJob, error) {
	recent = min(100, max(1, recent))
	items := []models.VideoContentAnalysisJob{}
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		silent := db.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		open := []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning}
		history := silent.Model(&models.VideoContentAnalysisJob{}).Select("id").
			Where("compacted = ? AND status NOT IN ?", false, open).Order("id DESC").Limit(recent)
		return silent.Where("compacted = ? AND (status IN ? OR id IN (?))", false, open, history).
			Order("id DESC").Find(&items).Error
	})
	return items, err
}

// ActiveQuitSnapshot 返回纯内存只读活跃快照（绝不触碰数据库），供 beforeClose 退出守卫使用。
func (s *ContentAnalysisService) ActiveQuitSnapshot() ContentAnalysisQuitSnapshot {
	snap := ContentAnalysisQuitSnapshot{Names: []string{}}
	if s == nil {
		return snap
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.active) == 0 {
		return snap
	}
	ids := make([]uint, 0, len(s.active))
	for id := range s.active {
		ids = append(ids, id)
	}
	sort.Slice(ids, func(i, j int) bool { return ids[i] < ids[j] })
	for _, id := range ids {
		rt := s.active[id]
		if rt.running {
			snap.Running++
		} else {
			snap.Queued++
		}
		if len(snap.Names) < 5 && strings.TrimSpace(rt.title) != "" {
			snap.Names = append(snap.Names, rt.title)
		}
	}
	return snap
}

// StopAndWait 停机与进入数据库恢复维护时调用：拒绝新提交、取消全部在途任务并等待 worker 完整退出。
func (s *ContentAnalysisService) StopAndWait() {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.closed = true
	for _, rt := range s.active {
		rt.cancel()
	}
	s.mu.Unlock()
	s.workers.Wait()
}

// RecoverInterrupted 启动恢复：把进程中断残留的 queued/running 作业翻为 interrupted（绝不自动重新发起付费调用）。
func (s *ContentAnalysisService) RecoverInterrupted(ctx context.Context) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.active) != 0 {
		return fmt.Errorf("content analysis owner still active")
	}
	s.closed = true
	now := s.now()
	err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
		if err := silent.Model(&models.VideoContentAnalysisJob{}).
			Where("status IN ?", []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning}).
			Updates(map[string]any{
				"status":       models.ContentAnalysisJobInterrupted,
				"error_code":   "interrupted",
				"revision":     gorm.Expr("revision + 1"),
				"completed_at": &now,
				"updated_at":   now,
			}).Error; err != nil {
			return err
		}
		return compactContentAnalysisJobs(silent)
	})
	if err == nil {
		s.closed = false
	}
	return err
}

// compactContentAnalysisJobs 保留最近 20 条终态作业元数据及每视频最近 1 条可续跑（failed/interrupted）检查点；
// 超出部分删除窗口子行、清空敏感与非身份字段，永久保留 (request_id, request_digest) 防重放墓碑。
func compactContentAnalysisJobs(tx *gorm.DB) error {
	silent := tx.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
	var terminal []models.VideoContentAnalysisJob
	if err := silent.Select("id", "video_id", "status").
		Where("compacted = ? AND status NOT IN ?", false, []string{models.ContentAnalysisJobQueued, models.ContentAnalysisJobRunning}).
		Order("id DESC").
		Find(&terminal).Error; err != nil {
		return err
	}
	keepIDs := map[uint]bool{}
	resumableKeptByVideo := map[uint]bool{}
	for idx, row := range terminal {
		if idx < 20 {
			keepIDs[row.ID] = true
		}
		if row.VideoID != nil && (row.Status == models.ContentAnalysisJobFailed || row.Status == models.ContentAnalysisJobInterrupted) {
			if !resumableKeptByVideo[*row.VideoID] {
				resumableKeptByVideo[*row.VideoID] = true
				keepIDs[row.ID] = true
			}
		}
	}
	compactIDs := make([]uint, 0)
	for _, row := range terminal {
		if !keepIDs[row.ID] {
			compactIDs = append(compactIDs, row.ID)
		}
	}
	if len(compactIDs) == 0 {
		return nil
	}
	if err := silent.Where("job_id IN ?", compactIDs).Delete(&models.VideoContentAnalysisWindow{}).Error; err != nil {
		return err
	}
	return silent.Model(&models.VideoContentAnalysisJob{}).Where("id IN ?", compactIDs).Updates(map[string]any{
		"video_id":             nil,
		"title_snapshot":       "",
		"source_size":          0,
		"source_mod_time_ns":   0,
		"source_version":       "",
		"subtitle_fingerprint": "",
		"purpose_revision":     "",
		"vision_model":         "",
		"text_model":           "",
		"error_code":           "",
		"error_message":        "",
		"compacted":            true,
	}).Error
}
