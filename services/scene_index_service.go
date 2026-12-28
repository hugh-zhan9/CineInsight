package services

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"sync"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// 画面索引任务（原生 Apple Vision 以图搜片）：显式启动、单 worker、FIFO、可取消；每项先取
// 共享 MediaWorkSlot，登记表键 scene_index，事件 scene-index-state。没有自动触发；退出时
// StopAndWait 但不阻止退出（派生数据，已完成项已落库）。失败写 failed 状态与抹掉路径的
// 原因，下一轮重试。worker 是每个视频派生行的唯一写者。
const (
	sceneIndexFailureLimit        = 50
	sceneIndexFailureWriteTimeout = 2 * time.Second
	sceneIndexInsertBatch         = 500
	sceneWorkerMaxImages          = 32
	// sceneErrorSourceChanged：建索引途中源文件变了，结果整批丢弃。
	sceneErrorSourceChanged = "source_changed"
)

var (
	// ErrSceneRuntimeUnavailable 表示本地画面特征能力当前不可用。
	ErrSceneRuntimeUnavailable = errors.New("scene_runtime_unavailable")
	// ErrSceneDataDirUnavailable 表示应用数据目录没解析出来；此时一律不在相对路径上动手。
	ErrSceneDataDirUnavailable = errors.New("scene_data_dir_unavailable")
	// ErrSceneIndexNotRunning：当前没有建索引任务可取消。
	ErrSceneIndexNotRunning = errors.New("scene_index_not_running")
	// ErrSceneIndexRunning：建索引进行中，清理旧索引须等它结束。
	ErrSceneIndexRunning = errors.New("scene_index_running")
	// ErrSceneIndexStopping：应用正在退出。
	ErrSceneIndexStopping = errors.New("scene_index_stopping")
	// ErrSceneIndexCancelling：上一轮已取消、尚未收尾，稍后再启动。
	ErrSceneIndexCancelling = errors.New("scene_index_cancelling")
	// errSceneSourceUnreadable：源文件读不到（例如移动硬盘未接），已有索引原样保留。
	errSceneSourceUnreadable = errors.New("source_unreadable")
	errSceneSourceChanged    = errors.New(sceneErrorSourceChanged)
	errSceneNoFrames         = errors.New("scene_no_frames")
)

// SceneIndexRequest 是 StartSceneIndex 的参数：video_ids 非空时只考虑这些视频，否则按
// filter（为空即全库）解析；画面索引统一使用原生 Apple Vision（SceneProviderApple）。
type SceneIndexRequest struct {
	VideoIDs []uint         `json:"video_ids"`
	Filter   *LibraryFilter `json:"filter"`
	Provider string         `json:"provider"`
}

type SceneIndexFailure struct {
	VideoID uint   `json:"video_id"`
	Name    string `json:"name"`
	Error   string `json:"error"`
}

// SceneIndexStatus 是 GetSceneIndexStatus 与 scene-index-state 事件的载荷。
type SceneIndexStatus struct {
	Running          bool                `json:"running"`
	Preparing        bool                `json:"preparing"`
	Cancelled        bool                `json:"cancelled"`
	Completed        bool                `json:"completed"`
	Provider         string              `json:"provider"`
	ModelID          string              `json:"model_id"`
	Total            int                 `json:"total"`
	Processed        int                 `json:"processed"`
	Succeeded        int                 `json:"succeeded"`
	Skipped          int                 `json:"skipped"`
	Failed           int                 `json:"failed"`
	CurrentVideoID   uint                `json:"current_video_id"`
	CurrentVideoName string              `json:"current_video_name"`
	StartedAt        *time.Time          `json:"started_at" ts_type:"string"`
	UpdatedAt        *time.Time          `json:"updated_at" ts_type:"string"`
	Failures         []SceneIndexFailure `json:"failures"`
}

// sceneIndexItem 是队列里的一项：提供方、模型与间隔在入队时定下，整项不变。
type sceneIndexItem struct {
	VideoID    uint
	Name       string
	Provider   string
	ModelID    string
	IntervalMS int64
}

// sceneFrameExtractor 把视频按间隔抽成特征计算用 JPEG，返回按时间排序的帧路径。
type sceneFrameExtractor func(ctx context.Context, sourcePath, dir string, intervalMS int64) ([]string, error)

// SceneIndexService 构建与维护 Apple Vision 以图搜片使用的 scene_visual_segments / scene_image_index_states。
type SceneIndexService struct {
	imageVectors   sceneImageVectorSource
	imageAvailable func() bool
	extractImages  sceneFrameExtractor
	tempRoot       func() string
	slot           *MediaWorkSlot
	now            func() time.Time

	mu       sync.Mutex
	stopMu   sync.Mutex
	status   SceneIndexStatus
	pending  []sceneIndexJob
	queued   map[sceneIndexKey]struct{}
	cancel   context.CancelFunc
	worker   sync.WaitGroup
	emitter  func(SceneIndexStatus)
	registry *BackgroundTaskRegistry
	stopping bool
}

// NewSceneIndexService 构造建索引服务（仅原生 Apple Vision 以图搜片）；dataDir 为空时不写临时文件。
func NewSceneIndexService(dataDir string, slot *MediaWorkSlot) *SceneIndexService {
	apple := appleImageVectors{run: runAppleAI}
	tempDir := ""
	if dataDir != "" {
		tempDir = filepath.Join(dataDir, "scene-tmp")
	}
	return &SceneIndexService{
		imageVectors:   apple,
		imageAvailable: apple.Available,
		extractImages:  ffmpegAppleSceneFrames,
		tempRoot:       func() string { return tempDir },
		slot:           slot,
		now:            time.Now,
		status:         SceneIndexStatus{Failures: []SceneIndexFailure{}},
	}
}

func (s *SceneIndexService) SetEventEmitter(emitter func(SceneIndexStatus)) {
	s.mu.Lock()
	s.emitter = emitter
	s.mu.Unlock()
}

// SetBackgroundTaskRegistry 接入后台任务登记表（键 scene_index）。
func (s *SceneIndexService) SetBackgroundTaskRegistry(registry *BackgroundTaskRegistry) {
	s.mu.Lock()
	s.registry = registry
	s.mu.Unlock()
}

func (s *SceneIndexService) Status() SceneIndexStatus {
	s.mu.Lock()
	defer s.mu.Unlock()
	return cloneSceneIndexStatus(s.status)
}

// resolveProvider 统一解析为原生 Apple Vision 以图搜片能力，确认系统支持可用。
func (s *SceneIndexService) resolveProvider(_ string) (string, string, error) {
	if s.imageAvailable == nil || !s.imageAvailable() {
		return "", "", errors.New("apple_image_unavailable")
	}
	return SceneProviderApple, SceneAppleModelID, nil
}

type sceneIndexKey struct {
	VideoID uint
	ModelID string
}

type sceneIndexJob struct {
	request    SceneIndexRequest
	provider   string
	modelID    string
	intervalMS int64
}

// Start 是唯一的启动入口（没有自动触发）。已有一轮在跑时把这次请求排到队尾（FIFO）。
func (s *SceneIndexService) Start(parent context.Context, request SceneIndexRequest) (SceneIndexStatus, error) {
	if s == nil {
		return SceneIndexStatus{}, ErrSceneRuntimeUnavailable
	}
	if parent == nil {
		parent = context.Background()
	}
	settings, err := loadSceneSettings(parent)
	if err != nil {
		return s.Status(), err
	}
	provider, modelID, err := s.resolveProvider(request.Provider)
	if err != nil {
		return s.Status(), err
	}
	job := sceneIndexJob{request: request, provider: provider, modelID: modelID, intervalMS: settings.IntervalMS}

	s.mu.Lock()
	if s.stopping {
		s.mu.Unlock()
		return SceneIndexStatus{}, ErrSceneIndexStopping
	}
	if s.status.Running && s.status.Cancelled {
		s.mu.Unlock()
		return s.Status(), ErrSceneIndexCancelling
	}
	if s.status.Running {
		s.queueJobLocked(job)
		status, emitter := cloneSceneIndexStatus(s.status), s.emitter
		s.mu.Unlock()
		emitSceneIndexStatus(emitter, status)
		return status, nil
	}
	now := s.now()
	ctx, cancel := context.WithCancel(parent)
	s.cancel = cancel
	s.queued = map[sceneIndexKey]struct{}{}
	s.status = SceneIndexStatus{
		Running: true, Preparing: true, Provider: provider, ModelID: modelID,
		StartedAt: &now, UpdatedAt: &now, Failures: []SceneIndexFailure{},
	}
	s.pending = []sceneIndexJob{job}
	status, emitter, registry := cloneSceneIndexStatus(s.status), s.emitter, s.registry
	s.worker.Add(1)
	s.mu.Unlock()

	registry.Begin(BackgroundTaskSceneIndex)
	emitSceneIndexStatus(emitter, status)
	go func() {
		defer s.worker.Done()
		defer registry.End(BackgroundTaskSceneIndex)
		s.run(ctx)
	}()
	return status, nil
}

func (s *SceneIndexService) queueJobLocked(job sceneIndexJob) {
	s.pending = append(s.pending, job)
	now := s.now()
	s.status.UpdatedAt = &now
}

// Cancel 取消当前一轮（含排队中的请求）。正在处理的那一项被丢弃，不写库。
func (s *SceneIndexService) Cancel() error {
	s.mu.Lock()
	cancel, running := s.cancel, s.status.Running
	if running && cancel != nil {
		s.status.Cancelled = true
		now := s.now()
		s.status.UpdatedAt = &now
	}
	status, emitter := cloneSceneIndexStatus(s.status), s.emitter
	s.mu.Unlock()
	if !running || cancel == nil {
		return ErrSceneIndexNotRunning
	}
	cancel()
	emitSceneIndexStatus(emitter, status)
	return nil
}

// StopAndWait 在应用退出时取消并等 worker 收尾。
func (s *SceneIndexService) StopAndWait() {
	if s == nil {
		return
	}
	s.stopMu.Lock()
	defer s.stopMu.Unlock()
	s.mu.Lock()
	s.stopping = true
	cancel := s.cancel
	s.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	s.worker.Wait()
	s.mu.Lock()
	s.stopping = false
	s.mu.Unlock()
}

// run 按 FIFO 逐个处理请求；队列空或被取消时在同一把锁里收尾，Start 不会漏掉新请求。
func (s *SceneIndexService) run(ctx context.Context) {
	for {
		job, ok := s.nextJob(ctx)
		if !ok {
			return
		}
		items, err := s.resolveItems(ctx, job)
		if err != nil {
			if ctx.Err() == nil {
				s.recordFailure(sceneIndexItem{Name: "整理候选视频"}, err)
			}
			continue
		}
		s.update(func(status *SceneIndexStatus) {
			status.Preparing = false
			status.Total += len(items)
			status.Provider, status.ModelID = job.provider, job.modelID
		})
		if s.processItems(ctx, items) {
			s.mu.Lock()
			s.pending = nil
			s.mu.Unlock()
		}
	}
}

func (s *SceneIndexService) processItems(ctx context.Context, items []sceneIndexItem) (abort bool) {
	for index, item := range items {
		if ctx.Err() != nil {
			return false
		}
		err := s.processItem(ctx, item)
		switch {
		case err == nil:
		case ctx.Err() != nil:
		case errors.Is(err, errSceneSkipped):
			s.update(func(status *SceneIndexStatus) { status.Processed++; status.Skipped++ })
		case errors.Is(err, ErrSceneRuntimeUnavailable):
			s.recordFailure(item, ErrSceneRuntimeUnavailable)
			s.recordStopped("", "", len(items)-index-1)
			return true
		default:
			s.recordFailure(item, err)
		}
	}
	return false
}

func (s *SceneIndexService) recordStopped(name, code string, count int) {
	s.update(func(status *SceneIndexStatus) {
		status.Processed += count
		status.Skipped += count
		if code != "" && len(status.Failures) < sceneIndexFailureLimit {
			status.Failures = append(status.Failures, SceneIndexFailure{Name: name, Error: code})
		}
	})
}

func (s *SceneIndexService) nextJob(ctx context.Context) (sceneIndexJob, bool) {
	s.mu.Lock()
	if ctx.Err() == nil && len(s.pending) > 0 {
		job := s.pending[0]
		s.pending = s.pending[1:]
		s.status.Preparing = true
		status, emitter := cloneSceneIndexStatus(s.status), s.emitter
		s.mu.Unlock()
		emitSceneIndexStatus(emitter, status)
		return job, true
	}
	cancelled := ctx.Err() != nil
	s.pending, s.queued = nil, nil
	s.status.Running, s.status.Preparing = false, false
	s.status.Cancelled, s.status.Completed = cancelled, !cancelled
	s.status.CurrentVideoID, s.status.CurrentVideoName = 0, ""
	now := s.now()
	s.status.UpdatedAt = &now
	cancel := s.cancel
	s.cancel = nil
	status, emitter := cloneSceneIndexStatus(s.status), s.emitter
	s.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	emitSceneIndexStatus(emitter, status)
	return sceneIndexJob{}, false
}

var errSceneSkipped = errors.New("scene_index_skipped")

type sceneVideoRow struct {
	ID       uint
	Name     string
	Path     string
	Size     int64
	Duration float64
}

// sceneScopeQuery 返回"活跃、非失效、在扫描范围内"并满足筛选条件的视频查询。
func sceneScopeQuery(ctx context.Context, filter *LibraryFilter) (*gorm.DB, error) {
	if database.DB == nil {
		return nil, errSceneDatabaseUnavailable
	}
	scoped := LibraryFilter{}
	if filter != nil {
		scoped = *filter
	}
	scoped.SortMode = ""
	query, err := applyLibraryFilter(database.DB.WithContext(ctx).Model(&models.Video{}), scoped, time.Now())
	if err != nil {
		return nil, err
	}
	return query.Where("videos.is_stale = ?", false), nil
}

func (s *SceneIndexService) resolveItems(ctx context.Context, job sceneIndexJob) ([]sceneIndexItem, error) {
	var query *gorm.DB
	if ids := uniqueUintIDs(job.request.VideoIDs); len(ids) > 0 {
		query = videoBackfillQuery(ctx).Where("videos.id IN ?", ids)
	} else {
		scoped, err := sceneScopeQuery(ctx, job.request.Filter)
		if err != nil {
			return nil, err
		}
		query = scoped
	}
	var rows []sceneVideoRow
	if err := query.Select("videos.id", "videos.name", "videos.path", "videos.size", "videos.duration").
		Order("videos.id ASC").Scan(&rows).Error; err != nil {
		return nil, fmt.Errorf("读取视频范围失败: %w", err)
	}
	states, err := loadSceneIndexStates(ctx, rows, job.modelID)
	if err != nil {
		return nil, err
	}
	stale := make([]sceneVideoRow, 0, len(rows))
	for _, row := range rows {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if state, ok := states[row.ID]; ok && sceneStateIsFresh(state, job.modelID, job.intervalMS, row.Path) {
			continue
		}
		stale = append(stale, row)
	}
	items := make([]sceneIndexItem, 0, len(stale))
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, row := range stale {
		if _, seen := s.queued[sceneIndexKey{VideoID: row.ID, ModelID: job.modelID}]; seen {
			continue
		}
		s.queued[sceneIndexKey{VideoID: row.ID, ModelID: job.modelID}] = struct{}{}
		items = append(items, sceneIndexItem{
			VideoID: row.ID, Name: row.Name, Provider: job.provider, ModelID: job.modelID,
			IntervalMS: job.intervalMS,
		})
	}
	return items, nil
}

func loadSceneIndexStates(ctx context.Context, rows []sceneVideoRow, modelID string) (map[uint]models.SceneIndexState, error) {
	states := make(map[uint]models.SceneIndexState, len(rows))
	ids := make([]uint, 0, len(rows))
	for _, row := range rows {
		ids = append(ids, row.ID)
	}
	for start := 0; start < len(ids); start += 1000 {
		end := min(start+1000, len(ids))
		var batch []models.SceneIndexState
		if err := database.DB.WithContext(ctx).Table(sceneStateTable(modelID)).Where("video_id IN ?", ids[start:end]).Find(&batch).Error; err != nil {
			return nil, fmt.Errorf("读取画面索引状态失败: %w", err)
		}
		for _, state := range batch {
			states[state.VideoID] = state
		}
	}
	return states, nil
}

func sceneStateIsFresh(state models.SceneIndexState, modelID string, intervalMS int64, path string) bool {
	if state.Status != models.SceneIndexStatusIndexed || state.ModelID != modelID || int64(state.IntervalMS) != intervalMS {
		return false
	}
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() {
		return false
	}
	return info.Size() == state.SourceSize && info.ModTime().UnixNano() == state.SourceMtimeNS
}

func (s *SceneIndexService) processItem(ctx context.Context, item sceneIndexItem) error {
	if err := s.checkProvider(ctx, item); err != nil {
		return err
	}
	if s.slot != nil {
		if err := s.slot.Acquire(ctx); err != nil {
			return err
		}
		defer s.slot.Release()
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	s.update(func(status *SceneIndexStatus) {
		status.CurrentVideoID, status.CurrentVideoName = item.VideoID, item.Name
	})
	var video sceneVideoRow
	err := videoBackfillQuery(ctx).Select("videos.id", "videos.name", "videos.path", "videos.size", "videos.duration").
		Where("videos.id = ?", item.VideoID).Take(&video).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return errSceneSkipped
	}
	if err != nil {
		return fmt.Errorf("重读视频记录失败: %w", err)
	}
	before, err := os.Stat(video.Path)
	if err != nil || !before.Mode().IsRegular() {
		s.recordUnreadableSource(ctx, item)
		return errSceneSourceUnreadable
	}
	var state models.SceneIndexState
	if err := database.DB.WithContext(ctx).Table(sceneStateTable(item.ModelID)).Where("video_id = ?", item.VideoID).Take(&state).Error; err == nil &&
		sceneStateIsFresh(state, item.ModelID, item.IntervalMS, video.Path) {
		return errSceneSkipped
	}
	drafts, err := s.buildDrafts(ctx, item, video)
	if err != nil {
		switch {
		case ctx.Err() != nil:
			return ctx.Err()
		case errors.Is(err, ErrSceneRuntimeUnavailable):
			return ErrSceneRuntimeUnavailable
		}
		if _, statErr := os.Stat(video.Path); statErr != nil {
			s.recordUnreadableSource(ctx, item)
			return errSceneSourceUnreadable
		}
		s.recordStateFailure(ctx, item, before.Size(), before.ModTime().UnixNano(), err)
		return err
	}
	after, err := os.Stat(video.Path)
	if err != nil {
		s.recordUnreadableSource(ctx, item)
		return errSceneSourceUnreadable
	}
	if after.Size() != before.Size() || !after.ModTime().Equal(before.ModTime()) {
		s.recordStateFailure(ctx, item, before.Size(), before.ModTime().UnixNano(), errSceneSourceChanged)
		return errSceneSourceChanged
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if err := s.replaceVideoSegments(ctx, item, before, drafts); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return err
	}
	s.update(func(status *SceneIndexStatus) { status.Processed++; status.Succeeded++ })
	return nil
}

func (s *SceneIndexService) buildDrafts(ctx context.Context, item sceneIndexItem, video sceneVideoRow) ([]sceneSegmentDraft, error) {
	root := ""
	if s.tempRoot != nil {
		root = s.tempRoot()
	}
	if root == "" {
		return nil, ErrSceneDataDirUnavailable
	}
	dir := filepath.Join(root, strconv.FormatUint(uint64(video.ID), 10))
	_ = os.RemoveAll(dir)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	defer os.RemoveAll(dir)
	frames, err := s.extractImages(ctx, video.Path, dir, item.IntervalMS)
	if err != nil {
		return nil, err
	}
	if len(frames) == 0 {
		return nil, errSceneNoFrames
	}
	durationMS := int64(video.Duration * 1000)
	vectors, err := embedSceneFrames(ctx, s.imageVectors, frames)
	if err != nil {
		return nil, err
	}
	drafts := make([]sceneSegmentDraft, len(vectors))
	for i, v := range vectors {
		at := int64(i) * item.IntervalMS
		drafts[i] = sceneSegmentDraft{StartMS: at, EndMS: sceneSegmentEnd(at, at+item.IntervalMS, durationMS), Vector: v}
	}
	return drafts, nil
}

func embedSceneFrames(ctx context.Context, source sceneImageVectorSource, frames []string) ([][]float32, error) {
	if source == nil {
		return nil, ErrSceneRuntimeUnavailable
	}
	vectors := make([][]float32, 0, len(frames))
	for start := 0; start < len(frames); start += sceneWorkerMaxImages {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		end := min(start+sceneWorkerMaxImages, len(frames))
		batch, err := source.EmbedImages(ctx, frames[start:end])
		if err != nil {
			return nil, err
		}
		if len(batch) != end-start {
			return nil, fmt.Errorf("scene_worker_error: expected %d embeddings, got %d", end-start, len(batch))
		}
		vectors = append(vectors, batch...)
	}
	return vectors, nil
}

func (s *SceneIndexService) replaceVideoSegments(ctx context.Context, item sceneIndexItem, source os.FileInfo, drafts []sceneSegmentDraft) error {
	rows := make([]models.SceneVisualSegment, 0, len(drafts))
	for _, draft := range drafts {
		blob, err := encodeAppleImageVector(draft.Vector)
		if err != nil {
			return err
		}
		rows = append(rows, models.SceneVisualSegment{
			VideoID:   item.VideoID,
			ModelID:   item.ModelID,
			StartMS:   draft.StartMS,
			EndMS:     draft.EndMS,
			Embedding: blob,
		})
	}
	now := s.now()
	state := models.SceneIndexState{
		VideoID: item.VideoID, ModelID: item.ModelID, Provider: item.Provider,
		SourceSize: source.Size(), SourceMtimeNS: source.ModTime().UnixNano(), IntervalMS: int(item.IntervalMS),
		SegmentCount: len(rows), Status: models.SceneIndexStatusIndexed, LastError: "", IndexedAt: &now, UpdatedAt: now,
	}
	return database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		if err := sceneSegmentsForProvider(tx, item).Delete(&models.SceneVisualSegment{}).Error; err != nil {
			return err
		}
		if len(rows) > 0 {
			if err := tx.CreateInBatches(&rows, sceneIndexInsertBatch).Error; err != nil {
				return err
			}
		}
		return tx.Table(sceneStateTable(item.ModelID)).Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "video_id"}}, UpdateAll: true}).Create(&state).Error
	})
}

func (s *SceneIndexService) recordStateFailure(parent context.Context, item sceneIndexItem, size, mtimeNS int64, cause error) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(parent), sceneIndexFailureWriteTimeout)
	defer cancel()
	state := models.SceneIndexState{
		VideoID: item.VideoID, ModelID: item.ModelID, Provider: item.Provider, SourceSize: size, SourceMtimeNS: mtimeNS,
		IntervalMS: int(item.IntervalMS), SegmentCount: 0, Status: models.SceneIndexStatusFailed,
		LastError: redactFrameHashErrorPaths(boundedError(cause, 500)), UpdatedAt: s.now(),
	}
	_ = database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		if err := sceneSegmentsForProvider(tx, item).Delete(&models.SceneVisualSegment{}).Error; err != nil {
			return err
		}
		return tx.Table(sceneStateTable(item.ModelID)).Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "video_id"}}, UpdateAll: true}).Create(&state).Error
	})
}

func (s *SceneIndexService) recordFailure(item sceneIndexItem, err error) {
	message := redactFrameHashErrorPaths(boundedError(err, 300))
	s.update(func(status *SceneIndexStatus) {
		status.Processed++
		status.Failed++
		if len(status.Failures) < sceneIndexFailureLimit {
			status.Failures = append(status.Failures, SceneIndexFailure{VideoID: item.VideoID, Name: item.Name, Error: message})
		}
	})
}

func (s *SceneIndexService) update(mutate func(*SceneIndexStatus)) {
	s.mu.Lock()
	mutate(&s.status)
	now := s.now()
	s.status.UpdatedAt = &now
	status, emitter := cloneSceneIndexStatus(s.status), s.emitter
	s.mu.Unlock()
	emitSceneIndexStatus(emitter, status)
}

func cloneSceneIndexStatus(status SceneIndexStatus) SceneIndexStatus {
	status.Failures = append([]SceneIndexFailure{}, status.Failures...)
	return status
}

func emitSceneIndexStatus(emitter func(SceneIndexStatus), status SceneIndexStatus) {
	if emitter != nil {
		emitter(status)
	}
}

// SceneIndexCleanupResult 是"清理旧索引"的结果。
type SceneIndexCleanupResult struct {
	DeletedSegments int64  `json:"deleted_segments"`
	DeletedStates   int64  `json:"deleted_states"`
	ModelID         string `json:"model_id"`
}

// ClearStaleIndex 删除非原生 Apple Vision 模型的全部旧段与状态（含历史 Python CLIP / 外部描述遗留）。
// 建索引进行中拒绝执行：worker 是派生行的唯一写者。
func (s *SceneIndexService) ClearStaleIndex(ctx context.Context) (SceneIndexCleanupResult, error) {
	s.mu.Lock()
	running := s.status.Running
	s.mu.Unlock()
	if running {
		return SceneIndexCleanupResult{}, ErrSceneIndexRunning
	}
	if database.DB == nil {
		return SceneIndexCleanupResult{}, errSceneDatabaseUnavailable
	}
	result := SceneIndexCleanupResult{ModelID: SceneAppleModelID}
	err := database.TransactionWithContext(ctx, func(tx *gorm.DB) error {
		segments := tx.Where("model_id <> ?", SceneAppleModelID).Delete(&models.SceneVisualSegment{})
		if segments.Error != nil {
			return segments.Error
		}
		states := tx.Where("1 = 1").Delete(&models.SceneIndexState{})
		if states.Error != nil {
			return states.Error
		}
		imageStates := tx.Where("model_id <> ?", SceneAppleModelID).Delete(&models.SceneImageIndexState{})
		if imageStates.Error != nil {
			return imageStates.Error
		}
		result.DeletedSegments, result.DeletedStates = segments.RowsAffected, states.RowsAffected+imageStates.RowsAffected
		return nil
	})
	return result, err
}

func ffmpegAppleSceneFrames(ctx context.Context, sourcePath, dir string, intervalMS int64) ([]string, error) {
	return ffmpegSceneFramesScaled(ctx, sourcePath, dir, intervalMS, "scale=640:640:force_original_aspect_ratio=decrease:flags=bicubic")
}

func ffmpegSceneFramesScaled(ctx context.Context, sourcePath, dir string, intervalMS int64, scale string) ([]string, error) {
	binary, err := findThumbnailFFmpeg()
	if err != nil {
		return nil, errors.New("ffmpeg_unavailable")
	}
	seconds := max(intervalMS/1000, 1)
	command := exec.CommandContext(ctx, binary,
		"-v", "error", "-nostdin",
		"-i", sourcePath,
		"-map", "0:V:0",
		"-vf", fmt.Sprintf("fps=1/%d,%s", seconds, scale),
		"-q:v", "3",
		filepath.Join(dir, "f_%06d.jpg"),
	)
	hideSubprocessWindow(command)
	output, runErr := command.CombinedOutput()
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if runErr != nil {
		return nil, fmt.Errorf("ffmpeg 抽帧失败: %v: %s", runErr, truncateLogSnippet(string(output), 300))
	}
	frames, err := filepath.Glob(filepath.Join(dir, "f_*.jpg"))
	if err != nil {
		return nil, err
	}
	sort.Strings(frames)
	return frames, nil
}

func (s *SceneIndexService) checkProvider(_ context.Context, _ sceneIndexItem) error {
	if s.imageAvailable == nil || !s.imageAvailable() {
		return ErrSceneRuntimeUnavailable
	}
	return nil
}

func (s *SceneIndexService) recordUnreadableSource(parent context.Context, item sceneIndexItem) {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(parent), sceneIndexFailureWriteTimeout)
	defer cancel()
	var existing models.SceneIndexState
	err := database.DB.WithContext(ctx).Table(sceneStateTable(item.ModelID)).Where("video_id = ?", item.VideoID).Limit(1).Find(&existing).Error
	if err != nil || (existing.VideoID != 0 && existing.Status == models.SceneIndexStatusIndexed) {
		return
	}
	state := models.SceneIndexState{
		VideoID: item.VideoID, ModelID: item.ModelID, Provider: item.Provider, IntervalMS: int(item.IntervalMS),
		Status: models.SceneIndexStatusFailed, LastError: errSceneSourceUnreadable.Error(), UpdatedAt: s.now(),
	}
	_ = database.DB.WithContext(ctx).Table(sceneStateTable(item.ModelID)).Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "video_id"}}, UpdateAll: true}).Create(&state).Error
}

func sceneSegmentsForProvider(tx *gorm.DB, item sceneIndexItem) *gorm.DB {
	q := tx.Where("video_id = ?", item.VideoID)
	if item.Provider == SceneProviderApple {
		return q.Where("model_id = ?", SceneAppleModelID)
	}
	return q.Where("model_id <> ?", SceneAppleModelID)
}
