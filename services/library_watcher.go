package services

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
	"video-master/models"

	"github.com/fsnotify/fsnotify"
)

type LibraryWatchState string

const (
	LibraryWatchStateWatching    LibraryWatchState = "watching"
	LibraryWatchStateUnavailable LibraryWatchState = "unavailable"
	LibraryWatchStateError       LibraryWatchState = "error"
	LibraryWatchStateDisabled    LibraryWatchState = "disabled"
)

type LibraryWatchRootStatus struct {
	DirectoryID uint              `json:"directory_id"`
	State       LibraryWatchState `json:"state"`
	ReasonCode  string            `json:"reason_code"`
	Message     string            `json:"message"`
	WatchCount  int               `json:"watch_count"`
	UpdatedAt   time.Time         `json:"updated_at" ts_type:"string"`
}

type LibraryWatcherStatus struct {
	Running bool                     `json:"running"`
	Roots   []LibraryWatchRootStatus `json:"roots"`
}

type LibraryReconcileSummary struct {
	Scanned           int `json:"scanned"`
	Added             int `json:"added"`
	Relocated         int `json:"relocated"`
	Stale             int `json:"stale"`
	Restored          int `json:"restored"`
	MetadataRefreshed int `json:"metadata_refreshed"`
	Skipped           int `json:"skipped"`
	// SkipBreakdown 是 Skipped 的分项，Skipped 等于各项之和（D-PC09）。
	SkipBreakdown SkipBreakdown `json:"skip_breakdown"`
	ErrorCount    int           `json:"error_count"`
	StaleVideoIDs []uint        `json:"stale_video_ids,omitempty"`
}

type LibraryReconcileEvent struct {
	DirectoryID uint                     `json:"directory_id"`
	Affected    int                      `json:"affected_directories"`
	Result      *LibraryReconcileSummary `json:"result,omitempty"`
	Error       string                   `json:"error,omitempty"`
	CompletedAt time.Time                `json:"completed_at" ts_type:"string"`
}

type libraryWatchBackend interface {
	Add(string) error
	Remove(string) error
	Close() error
	Events() <-chan fsnotify.Event
	Errors() <-chan error
}

type fsnotifyLibraryWatchBackend struct {
	watcher *fsnotify.Watcher
}

func (b *fsnotifyLibraryWatchBackend) Add(path string) error         { return b.watcher.Add(path) }
func (b *fsnotifyLibraryWatchBackend) Remove(path string) error      { return b.watcher.Remove(path) }
func (b *fsnotifyLibraryWatchBackend) Close() error                  { return b.watcher.Close() }
func (b *fsnotifyLibraryWatchBackend) Events() <-chan fsnotify.Event { return b.watcher.Events }
func (b *fsnotifyLibraryWatchBackend) Errors() <-chan error          { return b.watcher.Errors }

type libraryWatchRoot struct {
	directory        models.ScanDirectory
	pendingDirectory *models.ScanDirectory
	watches          map[string]struct{}
	pending          map[string]struct{}
	due              time.Time
	processing       bool
	generation       uint64
	status           LibraryWatchRootStatus
}

type LibraryWatcherService struct {
	lifecycleMu         sync.Mutex
	mu                  sync.Mutex
	videoService        *VideoService
	backend             libraryWatchBackend
	backendFactory      func() (libraryWatchBackend, error)
	rootSupport         func(string) (bool, string, error)
	reconcile           func([]models.ScanDirectory, []string) *ScanSyncResult
	markRootOffline     func(root string)
	offlineNotify       []string
	patrolInterval      time.Duration
	lastPatrol          time.Time
	patrolRunning       bool
	emitStatus          func(LibraryWatcherStatus)
	emitReconcile       func(LibraryReconcileEvent)
	roots               map[uint]*libraryWatchRoot
	watchRefs           map[string]int
	excludedPaths       []string
	ctx                 context.Context
	cancel              context.CancelFunc
	running             bool
	coalesceWindow      time.Duration
	stabilityInterval   time.Duration
	stabilityTimeout    time.Duration
	tickInterval        time.Duration
	nextGeneration      uint64
	lastStatusSignature string
	loopWG              sync.WaitGroup
	workerWG            sync.WaitGroup
}

func NewLibraryWatcherService(videoService *VideoService) *LibraryWatcherService {
	service := &LibraryWatcherService{
		videoService:      videoService,
		roots:             make(map[uint]*libraryWatchRoot),
		watchRefs:         make(map[string]int),
		coalesceWindow:    750 * time.Millisecond,
		stabilityInterval: time.Second,
		stabilityTimeout:  30 * time.Second,
		tickInterval:      100 * time.Millisecond,
		patrolInterval:    time.Minute,
	}
	service.backendFactory = newLibraryWatchBackend
	service.rootSupport = classifyLibraryWatchRoot
	service.reconcile = func(dirs []models.ScanDirectory, affected []string) *ScanSyncResult {
		if service.videoService == nil {
			return &ScanSyncResult{Errors: []ScanSyncError{{Operation: "watch_reconcile", Error: "video service unavailable"}}}
		}
		return service.videoService.SyncAffectedDirectories(dirs, affected)
	}
	service.markRootOffline = func(root string) {
		if service.videoService == nil {
			return
		}
		if _, err := service.videoService.MarkRootOffline(root); err != nil {
			log.Printf("标记离线扫描根失败 root=%s err=%v", root, err)
		}
	}
	return service
}

func NewImageLibraryWatcherService(imageService *ImageService) *LibraryWatcherService {
	service := NewLibraryWatcherService(nil)
	service.reconcile = func(dirs []models.ScanDirectory, affected []string) *ScanSyncResult {
		imageDirs := make([]models.ImageDirectory, 0, len(dirs))
		for _, dir := range dirs {
			imageDirs = append(imageDirs, models.ImageDirectory{ID: dir.ID, Path: dir.Path, Alias: dir.Alias})
		}
		res := imageService.SyncAffectedImageDirectories(imageDirs, affected)
		result := &ScanSyncResult{
			Added:     res.Added,
			Relocated: res.Relocated,
			Restored:  res.Restored,
			Stale:     res.Removed,
			Skipped:   res.Skipped,
			Errors:    make([]ScanSyncError, 0, len(res.Errors)),
		}
		for _, err := range res.Errors {
			result.Errors = append(result.Errors, ScanSyncError(err))
		}
		return result
	}
	service.markRootOffline = func(root string) {
		if _, err := imageService.MarkRootOffline(root); err != nil {
			log.Printf("标记离线图片扫描根失败 root=%s err=%v", root, err)
		}
	}
	return service
}

func (s *LibraryWatcherService) SetEventEmitters(status func(LibraryWatcherStatus), reconcile func(LibraryReconcileEvent)) {
	s.mu.Lock()
	s.emitStatus = status
	s.emitReconcile = reconcile
	s.mu.Unlock()
}

func (s *LibraryWatcherService) Start(parent context.Context, dirs []models.ScanDirectory, excludeRules ...string) error {
	// Serialize against Close: a restart that slips into an in-flight shutdown would be
	// torn down by it, and both would contend for the same wait groups.
	s.lifecycleMu.Lock()
	defer s.lifecycleMu.Unlock()
	s.mu.Lock()
	if s.running {
		s.mu.Unlock()
		return s.Reconfigure(dirs, excludeRules...)
	}
	backend, err := s.backendFactory()
	if err != nil {
		s.mu.Unlock()
		return fmt.Errorf("create library watcher: %w", err)
	}
	if parent == nil {
		parent = context.Background()
	}
	s.ctx, s.cancel = context.WithCancel(parent)
	s.backend = backend
	s.running = true
	s.roots = make(map[uint]*libraryWatchRoot)
	s.watchRefs = make(map[string]int)
	s.loopWG.Add(1)
	go s.eventLoop(s.ctx, backend)
	s.mu.Unlock()

	if err := s.Reconfigure(dirs, excludeRules...); err != nil {
		_ = s.closeLocked()
		return err
	}
	return nil
}

// excludeRules uses the same newline-separated paths as Settings.ScanExcludePaths.
func (s *LibraryWatcherService) Reconfigure(dirs []models.ScanDirectory, excludeRules ...string) error {
	s.mu.Lock()
	if !s.running || s.backend == nil {
		s.mu.Unlock()
		return fmt.Errorf("library watcher is not running")
	}
	excluded := parseScanExcludePaths(strings.Join(excludeRules, "\n"))
	sort.Strings(excluded)
	exclusionsChanged := !slices.Equal(s.excludedPaths, excluded)
	s.excludedPaths = excluded
	if exclusionsChanged {
		// Exclusions must take effect even if registering the replacement fails.
		for _, root := range s.roots {
			for path := range root.watches {
				if isScanPathExcluded(path, excluded) {
					s.removeWatchRefLocked(path)
					delete(root.watches, path)
				}
			}
			root.status.WatchCount = len(root.watches)
		}
	}
	desired := make(map[uint]models.ScanDirectory, len(dirs))
	for _, dir := range dirs {
		if dir.ID == 0 {
			continue
		}
		dir.Path = filepath.Clean(strings.TrimSpace(dir.Path))
		desired[dir.ID] = dir
	}
	for id, root := range s.roots {
		if _, exists := desired[id]; !exists {
			root.generation = s.newGenerationLocked()
			s.removeRootWatchesLocked(root)
			delete(s.roots, id)
		}
	}
	for id, dir := range desired {
		if current := s.roots[id]; current != nil && dir.Path == current.directory.Path && !exclusionsChanged {
			current.directory = dir
			if current.pendingDirectory != nil {
				current.pendingDirectory = nil
				current.status.State = LibraryWatchStateWatching
				current.status.ReasonCode = "watching"
				current.status.Message = "实时同步中"
				current.status.WatchCount = len(current.watches)
				current.status.UpdatedAt = time.Now()
			}
			continue
		}
		candidate := &libraryWatchRoot{
			directory:  dir,
			watches:    make(map[string]struct{}),
			pending:    make(map[string]struct{}),
			generation: s.newGenerationLocked(),
			status: LibraryWatchRootStatus{
				DirectoryID: id, State: LibraryWatchStateError, ReasonCode: "not_registered",
				Message: "目录尚未注册监听", UpdatedAt: time.Now(),
			},
		}
		if current := s.roots[id]; current != nil {
			current.generation = s.newGenerationLocked()
			current.processing = false
			current.pending = make(map[string]struct{})
			current.due = time.Time{}
			if err := s.registerRootLocked(candidate); err != nil {
				if dir.Path == current.directory.Path {
					current.status = candidate.status
					current.status.WatchCount = len(current.watches)
				} else {
					pending := dir
					current.pendingDirectory = &pending
					s.setRootErrorLocked(current, "path_update_failed", "新目录监听注册失败，仍保留原目录监听")
				}
				continue
			}
			s.roots[id] = candidate
			s.removeRootWatchesLocked(current)
			continue
		}
		s.roots[id] = candidate
		_ = s.registerRootLocked(candidate)
	}
	snapshot, emitter := s.statusEmitLocked()
	offline := s.takeOfflineRootsLocked()
	s.mu.Unlock()
	if emitter != nil {
		emitter(snapshot)
	}
	s.notifyOfflineRoots(offline)
	return nil
}

func (s *LibraryWatcherService) RetryRoot(directoryID uint) (LibraryWatchRootStatus, error) {
	s.mu.Lock()
	root := s.roots[directoryID]
	if root == nil {
		s.mu.Unlock()
		return LibraryWatchRootStatus{}, fmt.Errorf("watch root %d not found", directoryID)
	}
	root.generation = s.newGenerationLocked()
	root.pending = make(map[string]struct{})
	root.due = time.Time{}
	root.processing = false
	wasUnavailable := root.status.State == LibraryWatchStateUnavailable
	target := root.directory
	if root.pendingDirectory != nil {
		target = *root.pendingDirectory
	}
	// Register the replacement first; watch refs are counted, so re-adding the same
	// paths is safe and a failed retry must never leave the root with zero watches.
	candidate := &libraryWatchRoot{
		directory:  target,
		watches:    make(map[string]struct{}),
		pending:    make(map[string]struct{}),
		generation: s.newGenerationLocked(),
	}
	err := s.registerRootLocked(candidate)
	if err == nil {
		if wasUnavailable {
			// 根从不可用回到可用：排队一次窄对账，清掉这段时间写下的 offline_root（D-PC08）。
			candidate.pending[filepath.Clean(candidate.directory.Path)] = struct{}{}
			candidate.due = time.Now()
		}
		s.roots[directoryID] = candidate
		s.removeRootWatchesLocked(root)
	} else if root.pendingDirectory != nil {
		s.setRootErrorLocked(root, "path_update_failed", "新目录监听注册失败，仍保留原目录监听")
	} else {
		root.status = candidate.status
		root.status.WatchCount = len(root.watches)
	}
	status := s.roots[directoryID].status
	snapshot, emitter := s.statusEmitLocked()
	offline := s.takeOfflineRootsLocked()
	s.mu.Unlock()
	if emitter != nil {
		emitter(snapshot)
	}
	s.notifyOfflineRoots(offline)
	return status, err
}

// takeOfflineRootsLocked 取走待通知的离线根；调用方在释放 s.mu 之后交给 notifyOfflineRoots，
// 因为标记要写数据库，不能在持锁时做。
func (s *LibraryWatcherService) takeOfflineRootsLocked() []string {
	roots := s.offlineNotify
	s.offlineNotify = nil
	return roots
}

// notifyOfflineRoots 在工作 goroutine 里标记离线根：标记要拿库的写锁，不能卡住监听事件循环（Minor 12）。
// goroutine 计入 workerWG，Close 会等它结束；服务已停止时不再标记。
func (s *LibraryWatcherService) notifyOfflineRoots(roots []string) {
	if s.markRootOffline == nil || len(roots) == 0 {
		return
	}
	s.mu.Lock()
	if !s.running {
		s.mu.Unlock()
		return
	}
	s.workerWG.Add(1)
	mark := s.markRootOffline
	s.mu.Unlock()
	go func() {
		defer s.workerWG.Done()
		for _, root := range roots {
			mark(root)
		}
	}()
}

// patrolUnavailableRoots 巡检不可用的根：目录存在且卷已挂载就 RetryRoot（D-PC08）。
// 只处理 root_unavailable；不支持的文件系统等原因重试也没用。now 距上次巡检不足
// patrolInterval 时直接返回；传零值表示强制巡检并同步执行（测试用）。
func (s *LibraryWatcherService) patrolUnavailableRoots(now time.Time) {
	s.mu.Lock()
	if !now.IsZero() && s.lastPatrol.IsZero() {
		// 第一次心跳只记起点：刚启动时不可用的根已经由启动流程处理过，一个巡检周期之后再查。
		s.lastPatrol = now
		s.mu.Unlock()
		return
	}
	if !s.running || s.patrolRunning || (!now.IsZero() && now.Sub(s.lastPatrol) < s.patrolInterval) {
		s.mu.Unlock()
		return
	}
	if !now.IsZero() {
		s.lastPatrol = now
	}
	type candidate struct {
		id   uint
		path string
	}
	candidates := make([]candidate, 0)
	for id, root := range s.roots {
		if root.status.State == LibraryWatchStateUnavailable && root.status.ReasonCode == "root_unavailable" {
			candidates = append(candidates, candidate{id: id, path: root.directory.Path})
		}
	}
	if len(candidates) == 0 {
		s.mu.Unlock()
		return
	}
	s.patrolRunning = true
	s.workerWG.Add(1)
	s.mu.Unlock()

	run := func() {
		defer s.workerWG.Done()
		defer func() {
			s.mu.Lock()
			s.patrolRunning = false
			s.mu.Unlock()
		}()
		for _, item := range candidates {
			// Stat 卸载的网络盘可能卡住，所以正常巡检在独立 goroutine 里做。
			if scanRootOnline(filepath.Clean(item.path)) {
				_, _ = s.RetryRoot(item.id)
			}
		}
	}
	if now.IsZero() {
		run()
		return
	}
	go run()
}

func (s *LibraryWatcherService) Snapshot() LibraryWatcherStatus {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.snapshotLocked()
}

func (s *LibraryWatcherService) Close() error {
	s.lifecycleMu.Lock()
	defer s.lifecycleMu.Unlock()
	return s.closeLocked()
}

// closeLocked runs the shutdown sequence; callers must hold lifecycleMu.
func (s *LibraryWatcherService) closeLocked() error {
	s.mu.Lock()
	if !s.running {
		s.mu.Unlock()
		return nil
	}
	s.running = false
	if s.cancel != nil {
		s.cancel()
	}
	backend := s.backend
	for _, root := range s.roots {
		root.pending = make(map[string]struct{})
		root.due = time.Time{}
		root.status.State = LibraryWatchStateDisabled
		root.status.ReasonCode = "disabled"
		root.status.Message = "实时同步已停止"
		root.status.UpdatedAt = time.Now()
	}
	s.mu.Unlock()

	var closeErr error
	if backend != nil {
		closeErr = backend.Close()
	}
	s.loopWG.Wait()
	s.workerWG.Wait()
	s.mu.Lock()
	s.backend = nil
	s.watchRefs = make(map[string]int)
	s.mu.Unlock()
	return closeErr
}

func (s *LibraryWatcherService) registerRootLocked(root *libraryWatchRoot) error {
	path := filepath.Clean(root.directory.Path)
	if isScanPathExcluded(path, s.excludedPaths) {
		root.status = LibraryWatchRootStatus{
			DirectoryID: root.directory.ID, State: LibraryWatchStateDisabled,
			ReasonCode: "excluded", Message: "目录已加入扫描黑名单", UpdatedAt: time.Now(),
		}
		return nil
	}
	info, err := os.Stat(path)
	if err != nil {
		s.setRootUnavailableLocked(root, "root_unavailable", "扫描目录当前不可用")
		return err
	}
	if !info.IsDir() {
		err := fmt.Errorf("scan root is not a directory")
		s.setRootErrorLocked(root, "root_not_directory", "扫描根路径不是目录")
		return err
	}
	if s.rootSupport != nil {
		supported, reason, probeErr := s.rootSupport(path)
		if probeErr != nil {
			s.setRootErrorLocked(root, "filesystem_probe_failed", "无法识别扫描目录的文件系统")
			return probeErr
		}
		if !supported {
			if strings.TrimSpace(reason) == "" {
				reason = "此文件系统不支持可靠的实时监听"
			}
			s.setRootUnavailableLocked(root, "unsupported_filesystem", reason)
			return fmt.Errorf("unsupported filesystem")
		}
	}
	added := make([]string, 0)
	register := func(current string) error {
		if err := s.addWatchRefLocked(current); err != nil {
			return err
		}
		root.watches[current] = struct{}{}
		added = append(added, current)
		return nil
	}
	if libraryBackendRecursive(s.backend) {
		err = register(path)
	} else {
		err = filepath.WalkDir(path, func(current string, entry fs.DirEntry, walkErr error) error {
			if isScanPathExcluded(current, s.excludedPaths) {
				if entry != nil && !entry.IsDir() {
					return nil
				}
				return filepath.SkipDir
			}
			if walkErr != nil {
				return walkErr
			}
			if entry.Type()&os.ModeSymlink != 0 {
				if entry.IsDir() {
					return filepath.SkipDir
				}
				return nil
			}
			if !entry.IsDir() {
				return nil
			}
			if current != path && (strings.HasPrefix(entry.Name(), ".") || isTrashDir(current)) {
				return filepath.SkipDir
			}
			current = filepath.Clean(current)
			return register(current)
		})
	}
	if err != nil {
		for _, current := range added {
			s.removeWatchRefLocked(current)
			delete(root.watches, current)
		}
		s.setRootErrorLocked(root, "watch_add_failed", fmt.Sprintf("目录监听注册失败：%s", libraryWatchReason(err)))
		return err
	}
	root.status = LibraryWatchRootStatus{
		DirectoryID: root.directory.ID,
		State:       LibraryWatchStateWatching,
		ReasonCode:  "watching",
		Message:     "实时同步中",
		WatchCount:  len(root.watches),
		UpdatedAt:   time.Now(),
	}
	return nil
}

func (s *LibraryWatcherService) registerCreatedSubtreeLocked(root *libraryWatchRoot, path string) error {
	if libraryBackendRecursive(s.backend) {
		return nil // The root stream already covers future subdirectories.
	}
	path = filepath.Clean(path)
	return filepath.WalkDir(path, func(current string, entry fs.DirEntry, walkErr error) error {
		if isScanPathExcluded(current, s.excludedPaths) {
			if entry != nil && !entry.IsDir() {
				return nil
			}
			return filepath.SkipDir
		}
		if walkErr != nil {
			return walkErr
		}
		if entry.Type()&os.ModeSymlink != 0 {
			if entry.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if !entry.IsDir() {
			return nil
		}
		if current != path && (strings.HasPrefix(entry.Name(), ".") || isTrashDir(current)) {
			return filepath.SkipDir
		}
		current = filepath.Clean(current)
		if _, exists := root.watches[current]; exists {
			return nil
		}
		if err := s.addWatchRefLocked(current); err != nil {
			return err
		}
		root.watches[current] = struct{}{}
		root.status.WatchCount = len(root.watches)
		root.status.UpdatedAt = time.Now()
		return nil
	})
}

func (s *LibraryWatcherService) removeRootWatchesLocked(root *libraryWatchRoot) {
	for path := range root.watches {
		s.removeWatchRefLocked(path)
	}
	root.watches = make(map[string]struct{})
	root.status.WatchCount = 0
}

func (s *LibraryWatcherService) removeSubtreeWatchesLocked(root *libraryWatchRoot, path string) {
	for watched := range root.watches {
		if pathBelongsToAny(watched, []string{path}) {
			s.removeWatchRefLocked(watched)
			delete(root.watches, watched)
		}
	}
	root.status.WatchCount = len(root.watches)
}

func (s *LibraryWatcherService) addWatchRefLocked(path string) error {
	if s.watchRefs[path] == 0 {
		if err := s.backend.Add(path); err != nil {
			return err
		}
	}
	s.watchRefs[path]++
	return nil
}

func (s *LibraryWatcherService) removeWatchRefLocked(path string) {
	count := s.watchRefs[path]
	if count <= 1 {
		delete(s.watchRefs, path)
		_ = s.backend.Remove(path)
		return
	}
	s.watchRefs[path] = count - 1
}

func (s *LibraryWatcherService) eventLoop(ctx context.Context, backend libraryWatchBackend) {
	defer s.loopWG.Done()
	ticker := time.NewTicker(s.tickInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case event, ok := <-backend.Events():
			if !ok {
				return
			}
			s.handleEvent(event)
		case err, ok := <-backend.Errors():
			if !ok {
				return
			}
			s.handleBackendError(err)
		case now := <-ticker.C:
			s.dispatchDueBatches(now)
			s.patrolUnavailableRoots(now)
		}
	}
}

func (s *LibraryWatcherService) handleEvent(event fsnotify.Event) {
	if event.Op == 0 || event.Op == fsnotify.Chmod {
		return
	}
	path := filepath.Clean(event.Name)
	base := filepath.Base(path)
	if strings.HasPrefix(base, ".") || isTrashPath(path) {
		return
	}
	s.mu.Lock()
	if !s.running || isScanPathExcluded(path, s.excludedPaths) {
		s.mu.Unlock()
		return
	}
	// Stat once per event rather than once per root, after checking exclusions.
	createdDirectory := false
	if event.Op&fsnotify.Create != 0 {
		if info, err := os.Stat(path); err == nil && info.IsDir() {
			createdDirectory = true
		}
	}
	now := time.Now()
	for _, root := range s.roots {
		if !pathBelongsToAny(path, []string{root.directory.Path}) {
			continue
		}
		if len(root.watches) == 0 || root.status.State == LibraryWatchStateDisabled || root.status.State == LibraryWatchStateUnavailable ||
			libraryWatchHiddenDescendant(path, root.directory.Path) {
			continue
		}
		if path == filepath.Clean(root.directory.Path) && event.Op&(fsnotify.Remove|fsnotify.Rename) != 0 {
			root.generation = s.newGenerationLocked()
			root.processing = false
			root.pending = make(map[string]struct{})
			root.due = time.Time{}
			s.removeRootWatchesLocked(root)
			s.setRootUnavailableLocked(root, "root_unavailable", "扫描目录当前不可用")
			continue
		}
		affected := filepath.Dir(path)
		if event.Op&libraryWatchRescan != 0 || path == filepath.Clean(root.directory.Path) {
			affected = path
		}
		if createdDirectory {
			if err := s.registerCreatedSubtreeLocked(root, path); err != nil {
				s.setRootErrorLocked(root, "watch_add_failed", fmt.Sprintf("新目录监听注册失败：%s", libraryWatchReason(err)))
			}
			affected = path
		}
		if event.Op&(fsnotify.Remove|fsnotify.Rename) != 0 {
			if _, watched := root.watches[path]; watched {
				s.removeSubtreeWatchesLocked(root, path)
			}
		}
		root.pending[affected] = struct{}{}
		root.due = now.Add(s.coalesceWindow)
	}
	snapshot, emitter := s.statusEmitLocked()
	offline := s.takeOfflineRootsLocked()
	s.mu.Unlock()
	if emitter != nil {
		emitter(snapshot)
	}
	s.notifyOfflineRoots(offline)
}

func (s *LibraryWatcherService) handleBackendError(err error) {
	s.mu.Lock()
	for _, root := range s.roots {
		if len(root.watches) == 0 || root.status.State == LibraryWatchStateDisabled || root.status.State == LibraryWatchStateUnavailable {
			continue
		}
		s.setRootErrorLocked(root, "watch_backend_error", fmt.Sprintf("文件监听错误：%v", err))
		if errors.Is(err, errLibraryWatchOverflow) {
			root.pending[root.directory.Path] = struct{}{}
			root.due = time.Now().Add(s.coalesceWindow)
		}
	}
	snapshot, emitter := s.statusEmitLocked()
	s.mu.Unlock()
	if emitter != nil {
		emitter(snapshot)
	}
}

// Native recursive backends don't require walking/registering every directory.
func libraryBackendRecursive(backend libraryWatchBackend) bool {
	capability, ok := backend.(interface{ Recursive() bool })
	return ok && capability.Recursive()
}

const libraryWatchRescan fsnotify.Op = 1 << 16

var errLibraryWatchOverflow = errors.New("监听事件有遗漏，正在重新核对扫描目录")

func libraryWatchHiddenDescendant(path, root string) bool {
	rel, err := filepath.Rel(root, path)
	if err != nil || rel == "." {
		return false
	}
	current := filepath.Clean(root)
	for _, part := range strings.Split(rel, string(filepath.Separator)) {
		current = filepath.Join(current, part)
		if strings.HasPrefix(part, ".") || isTrashDir(current) {
			return true
		}
	}
	return false
}

func (s *LibraryWatcherService) dispatchDueBatches(now time.Time) {
	type batch struct {
		rootID     uint
		generation uint64
		affected   []string
		dirs       []models.ScanDirectory
	}
	batches := make([]batch, 0)
	s.mu.Lock()
	if !s.running {
		s.mu.Unlock()
		return
	}
	dirs := s.configuredDirectoriesLocked()
	for id, root := range s.roots {
		if root.processing || len(root.pending) == 0 || root.due.IsZero() || now.Before(root.due) {
			continue
		}
		affected := make([]string, 0, len(root.pending))
		for path := range root.pending {
			affected = append(affected, path)
		}
		sort.Strings(affected)
		root.pending = make(map[string]struct{})
		root.due = time.Time{}
		root.processing = true
		batches = append(batches, batch{rootID: id, generation: root.generation, affected: affected, dirs: dirs})
	}
	for _, item := range batches {
		s.workerWG.Add(1)
		go s.processBatch(item.rootID, item.generation, item.dirs, item.affected, s.excludedPaths)
	}
	s.mu.Unlock()
}

func (s *LibraryWatcherService) processBatch(rootID uint, generation uint64, dirs []models.ScanDirectory, affected []string, excluded []string) {
	defer s.workerWG.Done()
	if !s.batchIsCurrent(rootID, generation) {
		return
	}
	err := waitForStableDirectories(s.ctx, affected, s.stabilityInterval, s.stabilityTimeout, excluded...)
	var result *ScanSyncResult
	if err == nil && s.batchIsCurrent(rootID, generation) {
		result = s.reconcile(dirs, affected)
		if result != nil && len(result.Errors) > 0 {
			err = fmt.Errorf("reconciliation completed with %d errors", len(result.Errors))
		}
	}

	s.mu.Lock()
	root := s.roots[rootID]
	current := root != nil && root.generation == generation
	if current {
		root.processing = false
		if err != nil && !errors.Is(err, context.Canceled) {
			reason := "reconcile_failed"
			if errors.Is(err, errLibraryWatchStabilityTimeout) {
				reason = "stability_timeout"
			}
			s.setRootErrorLocked(root, reason, libraryWatchReason(err))
		} else if err == nil {
			root.status.State = LibraryWatchStateWatching
			root.status.ReasonCode = "watching"
			root.status.Message = "实时同步中"
			root.status.UpdatedAt = time.Now()
		}
	}
	snapshot, statusEmitter := s.statusEmitLocked()
	reconcileEmitter := s.emitReconcile
	s.mu.Unlock()
	if statusEmitter != nil {
		statusEmitter(snapshot)
	}
	if reconcileEmitter != nil && current && !errors.Is(err, context.Canceled) {
		event := LibraryReconcileEvent{DirectoryID: rootID, Affected: len(affected), Result: summarizeLibraryReconciliation(result), CompletedAt: time.Now()}
		if err != nil {
			event.Error = libraryWatchReason(err)
		}
		reconcileEmitter(event)
	}
}

// libraryWatchReason keeps filesystem failures readable without putting library paths
// into WebView status messages or reconcile events.
func libraryWatchReason(err error) string {
	if err == nil {
		return ""
	}
	var pathErr *fs.PathError
	if errors.As(err, &pathErr) {
		return fmt.Sprintf("%s: %v", pathErr.Op, pathErr.Err)
	}
	var linkErr *os.LinkError
	if errors.As(err, &linkErr) {
		return fmt.Sprintf("%s: %v", linkErr.Op, linkErr.Err)
	}
	return err.Error()
}

func (s *LibraryWatcherService) batchIsCurrent(rootID uint, generation uint64) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	root := s.roots[rootID]
	return s.running && root != nil && root.processing && root.generation == generation
}

// SummarizeScanResult 把扫描结果压成事件载荷用的摘要（含 skip_breakdown）。
func SummarizeScanResult(result *ScanSyncResult) *LibraryReconcileSummary {
	return summarizeLibraryReconciliation(result)
}

func summarizeLibraryReconciliation(result *ScanSyncResult) *LibraryReconcileSummary {
	if result == nil {
		return nil
	}
	return &LibraryReconcileSummary{
		Scanned:           result.Scanned,
		Added:             result.Added,
		Relocated:         result.Relocated,
		Stale:             result.Stale,
		Restored:          result.Restored,
		MetadataRefreshed: result.MetadataRefreshed,
		Skipped:           result.Skipped,
		SkipBreakdown:     result.SkipBreakdown,
		ErrorCount:        len(result.Errors),
		StaleVideoIDs:     slices.Clone(result.StaleVideoIDs),
	}
}

func (s *LibraryWatcherService) configuredDirectoriesLocked() []models.ScanDirectory {
	dirs := make([]models.ScanDirectory, 0, len(s.roots))
	for _, root := range s.roots {
		dirs = append(dirs, root.directory)
	}
	sort.Slice(dirs, func(i, j int) bool { return dirs[i].ID < dirs[j].ID })
	return dirs
}

func (s *LibraryWatcherService) setRootErrorLocked(root *libraryWatchRoot, code, message string) {
	root.status = LibraryWatchRootStatus{
		DirectoryID: root.directory.ID,
		State:       LibraryWatchStateError,
		ReasonCode:  code,
		Message:     message,
		WatchCount:  len(root.watches),
		UpdatedAt:   time.Now(),
	}
}

func (s *LibraryWatcherService) setRootUnavailableLocked(root *libraryWatchRoot, code, message string) {
	if code == "root_unavailable" {
		s.offlineNotify = append(s.offlineNotify, filepath.Clean(root.directory.Path))
	}
	root.status = LibraryWatchRootStatus{
		DirectoryID: root.directory.ID,
		State:       LibraryWatchStateUnavailable,
		ReasonCode:  code,
		Message:     message,
		WatchCount:  len(root.watches),
		UpdatedAt:   time.Now(),
	}
}

func (s *LibraryWatcherService) newGenerationLocked() uint64 {
	s.nextGeneration++
	return s.nextGeneration
}

// statusEmitLocked returns the snapshot plus the emitter to invoke after releasing s.mu.
// The emitter is nil when the reported status is unchanged, so an event burst (copying
// thousands of files) cannot flood the frontend with identical snapshots.
func (s *LibraryWatcherService) statusEmitLocked() (LibraryWatcherStatus, func(LibraryWatcherStatus)) {
	snapshot := s.snapshotLocked()
	signature := libraryWatchStatusSignature(snapshot)
	if signature == s.lastStatusSignature {
		return snapshot, nil
	}
	s.lastStatusSignature = signature
	return snapshot, s.emitStatus
}

func libraryWatchStatusSignature(status LibraryWatcherStatus) string {
	var builder strings.Builder
	fmt.Fprintf(&builder, "%t", status.Running)
	for _, root := range status.Roots {
		fmt.Fprintf(&builder, "\x00%d|%s|%s|%s|%d|%d",
			root.DirectoryID, root.State, root.ReasonCode, root.Message, root.WatchCount, root.UpdatedAt.UnixNano())
	}
	return builder.String()
}

func (s *LibraryWatcherService) snapshotLocked() LibraryWatcherStatus {
	status := LibraryWatcherStatus{Running: s.running, Roots: make([]LibraryWatchRootStatus, 0, len(s.roots))}
	for _, root := range s.roots {
		status.Roots = append(status.Roots, root.status)
	}
	sort.Slice(status.Roots, func(i, j int) bool { return status.Roots[i].DirectoryID < status.Roots[j].DirectoryID })
	return status
}

var errLibraryWatchStabilityTimeout = errors.New("files did not stabilize before timeout")

type libraryWatchFileSnapshot struct {
	Size      int64
	ModTimeNS int64
}

func waitForStableDirectories(ctx context.Context, directories []string, interval, timeout time.Duration, excluded ...string) error {
	if interval <= 0 {
		interval = time.Second
	}
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	deadline := time.NewTimer(timeout)
	defer deadline.Stop()
	previous, err := snapshotWatchDirectories(directories, excluded...)
	if err != nil {
		return err
	}
	for {
		timer := time.NewTimer(interval)
		select {
		case <-ctx.Done():
			timer.Stop()
			return ctx.Err()
		case <-deadline.C:
			timer.Stop()
			return errLibraryWatchStabilityTimeout
		case <-timer.C:
		}
		current, err := snapshotWatchDirectories(directories, excluded...)
		if err != nil {
			return err
		}
		if watchSnapshotsEqual(previous, current) {
			return nil
		}
		previous = current
	}
}

func snapshotWatchDirectories(directories []string, excluded ...string) (map[string]libraryWatchFileSnapshot, error) {
	snapshot := make(map[string]libraryWatchFileSnapshot)
	for _, directory := range directories {
		directory = filepath.Clean(directory)
		err := filepath.WalkDir(directory, func(path string, entry fs.DirEntry, walkErr error) error {
			if isScanPathExcluded(path, excluded) {
				if entry != nil && !entry.IsDir() {
					return nil
				}
				return filepath.SkipDir
			}
			if walkErr != nil {
				return walkErr
			}
			if entry.Type()&os.ModeSymlink != 0 {
				if entry.IsDir() {
					return filepath.SkipDir
				}
				return nil
			}
			if entry.IsDir() {
				if path != directory && (strings.HasPrefix(entry.Name(), ".") || isTrashDir(path)) {
					return filepath.SkipDir
				}
				return nil
			}
			if strings.HasPrefix(entry.Name(), ".") || isTrashPath(path) {
				return nil
			}
			info, err := entry.Info()
			if err != nil {
				return err
			}
			if info.Mode().IsRegular() {
				snapshot[filepath.Clean(path)] = libraryWatchFileSnapshot{Size: info.Size(), ModTimeNS: info.ModTime().UnixNano()}
			}
			return nil
		})
		if err != nil {
			if errors.Is(err, os.ErrNotExist) {
				snapshot["!missing:"+directory] = libraryWatchFileSnapshot{Size: -1}
				continue
			}
			return nil, err
		}
	}
	return snapshot, nil
}

func watchSnapshotsEqual(left, right map[string]libraryWatchFileSnapshot) bool {
	if len(left) != len(right) {
		return false
	}
	for path, value := range left {
		if right[path] != value {
			return false
		}
	}
	return true
}
