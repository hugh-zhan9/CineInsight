package app

import (
	"fmt"
	"log"
	"strconv"
	"sync"
	"time"
	"video-master/database"
	"video-master/internal/browserbridge"
	"video-master/internal/bt"
	"video-master/models"
	"video-master/services"
)

// 任务中心（D-PC18、APP-03）。
//
// 这里只做读侧聚合（概要设计图 3.3）：每个后台任务 key 的状态取自登记表、空闲门等待清单
// 与该服务既有的状态接口，App 层不新建状态源，写操作仍走各服务既有的绑定。key → 适配函数
// 的表在 app_tasks.go（taskCenterAdapters），必须覆盖登记表的全部 key，由测试守住。

// TaskCenterItem.State 的三种取值。running 优先：任务跑到一半停在项间检查点上等空闲时，
// State 仍是 running，GateReason 给出它在等什么。
const (
	TaskCenterStateRunning     = "running"
	TaskCenterStateWaitingIdle = "waiting_idle"
	TaskCenterStateIdle        = "idle"
)

// TaskCenterItem.Actions 的取值，每个都对应一个已有的零参绑定（由前端映射）：
//   - start：该 key 的显式启动绑定（例如 StartPerceptualHashBackfill、TriggerAITagging）；
//   - cancel：该 key 的取消绑定（例如 CancelPlaybackProxyTask、CancelSubtitle）；
//   - run_now：RunGatedTaskNow(key)。
//
// 设计里的 retry_failed 目前没有任何 key 有零参的「重试失败项」绑定，因此不会出现。
const (
	TaskCenterActionStart  = "start"
	TaskCenterActionCancel = "cancel"
	TaskCenterActionRunNow = "run_now"
)

// TaskRecentJob.Kind 的取值（D-PC18：内容分析、章节、字幕、超分、下载、播放代理与集中整理另附最近的任务）。
const (
	TaskRecentKindContentAnalysis      = "content_analysis"
	TaskRecentKindSubtitle             = "subtitle"
	TaskRecentKindEnhancement          = "enhancement"
	TaskRecentKindDownload             = "download"
	TaskRecentKindProxy                = "proxy"
	TaskRecentKindCleanupConsolidation = "cleanup_consolidation"
	// TaskRecentKindVideoEdit 是视频工作台的导出项目（id 为项目 ID）；动作 cancel / open_video_edit。
	TaskRecentKindVideoEdit = "video_edit"
)

const (
	// taskCenterChangedEvent 在登记表、空闲门或任一服务状态事件之后合并 taskCenterChangeDelay 再发，
	// 载荷是当时的 TaskCenterSnapshot。
	taskCenterChangedEvent = "task-center-changed"
	// taskCenterFailureLimit / taskCenterFailureMaxRunes 是 LastRun.Failures 的条数与单条长度上限。
	taskCenterFailureLimit    = 50
	taskCenterFailureMaxRunes = 500
	// taskCenterRecentPerKind 是 Recent 里每一类最多列出的已结束任务数（进行中的另计）。
	taskCenterRecentPerKind = 20
)

// TaskProgress 是运行中任务的进度；没有进度语义（或总数还不知道）时整个字段为 nil。
type TaskProgress struct {
	Done  int `json:"done"`
	Total int `json:"total"`
}

// TaskLastRun 是最近一轮的结果。批量任务是上一轮的成功 / 失败计数与失败明细；以单个任务为
// 单位的 key（字幕、超分、下载）是最近结束的那一个任务；视频 AI 打标没有「轮」的概念，
// 给的是按状态累计的完成数与失败数（FinishedAt 为空）。
//
// D-P3-05 补的几项都从各服务现有状态原样取（不改服务的统计口径），让片库页的后台任务状态条
// 能收进任务中心：Cancelled 是这一轮被取消（此前与完成混为一谈）；Skipped 是有「跳过」口径的
// 批量任务都填；Reused / OutOfScope 只有近重复指纹有；NothingToDo 是这一轮总数为 0、没被取消
// 也没有失败（「已是最新」）。
type TaskLastRun struct {
	FinishedAt  *time.Time `json:"finished_at" ts_type:"string"`
	Succeeded   int        `json:"succeeded"`
	Skipped     int        `json:"skipped"`
	Remaining   int        `json:"remaining,omitempty"`
	Failed      int        `json:"failed"`
	Failures    []string   `json:"failures"`
	Cancelled   bool       `json:"cancelled"`
	Reused      int        `json:"reused"`
	OutOfScope  int        `json:"out_of_scope"`
	NothingToDo bool       `json:"nothing_to_do"`
}

// TaskRunCounts 是运行中这一轮到目前为止的计数，从服务状态原样取；这一轮结束后同样的数在 LastRun 里。
// 只有近重复指纹给：片库页状态条在跑时就列「本轮新生成 / 已有指纹复用 / 处理失败 / 已移出处理范围」，
// 2026-10-14 起任务中心在跑时也列。
type TaskRunCounts struct {
	Succeeded  int `json:"succeeded"`
	Reused     int `json:"reused"`
	Failed     int `json:"failed"`
	OutOfScope int `json:"out_of_scope"`
}

// TaskCenterItem 是任务中心里一个后台任务 key 的状态。Preparing 是运行中、还在统计待处理项
// （总数还不知道，Progress 为 nil）；只有服务状态里本来就有「准备中」的任务会给（D-P3-05）。
// RunCounts 只在运行中、且服务在跑时就有计数的任务（近重复指纹）给出，其余为 nil。
type TaskCenterItem struct {
	Key        string         `json:"key"`
	State      string         `json:"state"`
	GateReason string         `json:"gate_reason"`
	Preparing  bool           `json:"preparing"`
	Progress   *TaskProgress  `json:"progress"`
	RunCounts  *TaskRunCounts `json:"run_counts"`
	LastRun    *TaskLastRun   `json:"last_run"`
	Actions    []string       `json:"actions"`
}

// TaskRecentJob 是字幕、超分、下载、播放代理及集中整理任务的逐条记录（进行中与最近结束的）。
//
// ID 统一为字符串：下载任务是 task_uid，其余三类是十进制的数字 ID（播放代理是视频 ID），
// 调用 CancelSubtitleTask 等数字参数的绑定前由前端转换。Status 是各类任务自己的状态码，
// 文案由前端翻译；Actions 同样按各类任务已有的绑定给出：
//   - subtitle：cancel / force / discard / retry（与 ListSubtitleJobs 同一份）；
//   - enhancement：cancel、retry、reveal_output（OpenDirectory(output_video_id)）、open_output_in_library；
//   - download：cancel、retry、reveal、add_directory_to_scan、reimport；
//   - proxy：retry（CreatePlaybackProxy(video_id)）；
//   - cleanup_consolidation：open_consolidation（按 ID 打开本次结果，不自动清理）。
type TaskRecentJob struct {
	Kind          string     `json:"kind"`
	ID            string     `json:"id"`
	VideoID       uint       `json:"video_id"`
	OutputVideoID uint       `json:"output_video_id,omitempty"`
	Title         string     `json:"title"`
	Status        string     `json:"status"`
	ErrorCode     string     `json:"error_code,omitempty"`
	Message       string     `json:"message"`
	FinishedAt    *time.Time `json:"finished_at" ts_type:"string"`
	Actions       []string   `json:"actions"`
}

// TaskCenterSnapshot 是 GetTaskCenterSnapshot 的结果。Items 恒为登记表的全部 key、按面板顺序；
// Warnings 是读不到的那部分的中文说明（数据库维护或待重启、某类任务记录读取失败），不含原始错误。
type TaskCenterSnapshot struct {
	Items    []TaskCenterItem `json:"items"`
	Recent   []TaskRecentJob  `json:"recent"`
	Warnings []string         `json:"warnings"`
}

// taskCenterSources 是一次快照共用的输入：登记表、空闲门与需要读库的几份任务列表只各读一次，
// Items 与 Recent 看到的是同一份数据。
type taskCenterSources struct {
	// dbUnavailable 非空时数据库此刻不可读（维护围栏、待重启、未初始化），读库的部分一律跳过。
	dbUnavailable string
	warnings      []string
	running       map[string]bool
	waiting       map[string]string

	subtitleQueue  services.SubtitleQueueSnapshot
	subtitleJobs   []services.SubtitleJobItem
	enhancement    []services.EnhancementTaskView
	downloads      []browserbridge.BrowserDownloadTask
	proxy          services.PlaybackProxyStatus
	consolidations []services.CleanupConsolidationSummary
	videoEdits     []services.EditProjectSummary
	btDownloads         []bt.BTTaskSummary
	contentAnalysisJobs []models.VideoContentAnalysisJob
	chapterJobs         []models.ChapterDraftJob
}

func (src *taskCenterSources) warn(message string) {
	for _, existing := range src.warnings {
		if existing == message {
			return
		}
	}
	src.warnings = append(src.warnings, message)
}

// GetTaskCenterSnapshot 返回任务中心快照（D-PC18）。
func (a *App) GetTaskCenterSnapshot() TaskCenterSnapshot {
	src := a.loadTaskCenterSources()
	snapshot := TaskCenterSnapshot{
		Items:  make([]TaskCenterItem, 0, len(services.BackgroundTaskKeys())),
		Recent: a.taskCenterRecent(src),
	}
	for _, key := range services.BackgroundTaskKeys() {
		var state taskCenterKeyState
		if adapter, ok := taskCenterAdapters[services.BackgroundTaskKey(key)]; ok {
			state = adapter(a, src)
		}
		snapshot.Items = append(snapshot.Items, buildTaskCenterItem(key, state, src))
	}
	snapshot.Warnings = append([]string{}, src.warnings...)
	return snapshot
}

func (a *App) loadTaskCenterSources() *taskCenterSources {
	src := &taskCenterSources{
		dbUnavailable: a.databaseUnavailableReason(),
		warnings:      []string{},
		running:       map[string]bool{},
		waiting:       map[string]string{},
	}
	for _, warning := range a.functionalPolishWarnings() {
		src.warn(warning)
	}
	if warning := a.cleanupConsolidationWarning(); warning != "" {
		src.warn(warning)
	}
	for _, key := range a.backgroundTasks.Snapshot() {
		src.running[key] = true
	}
	if a.idleGate != nil {
		for _, waiting := range a.idleGate.GetIdleSchedulerStatus().Waiting {
			src.waiting[waiting.TaskKey] = waiting.Reason
		}
	}
	if a.subtitleService != nil {
		src.subtitleQueue = a.subtitleService.GetSubtitleQueueState()
	}
	src.proxy = a.playbackProxies.Status()
	if src.dbUnavailable != "" {
		src.warn(src.dbUnavailable)
		if a.browserDownloads != nil {
			// 历史行在库里：维护期间只列本次会话内存里的任务。
			src.downloads = a.browserDownloads.ListTasks()
		}
		return src
	}
	if a.contentAnalysis != nil {
		jobs, err := a.contentAnalysis.ListRecentJobsWithOpen(a.backgroundContext(), taskCenterRecentPerKind)
		if err != nil {
			src.warn("视频内容分析任务读取失败")
		} else {
			src.contentAnalysisJobs = jobs
		}
	}
	if a.chapters != nil {
		jobs, err := a.chapters.ListChapterJobsWithOpen(a.backgroundContext(), 100)
		if err != nil {
			src.warn("章节任务读取失败")
		} else {
			src.chapterJobs = jobs
		}
	}
	if a.subtitleService != nil {
		jobs, err := a.subtitleService.ListSubtitleJobsWithOpen(taskCenterRecentPerKind)
		if err != nil {
			log.Printf("API GetTaskCenterSnapshot list subtitle jobs err=%v", err)
			src.warn("字幕任务记录读取失败")
		}
		src.subtitleJobs = jobs
	}
	if a.enhancement != nil {
		tasks, err := a.enhancement.ListTasks(taskCenterRecentPerKind)
		if err != nil {
			log.Printf("API GetTaskCenterSnapshot list enhancement tasks err=%v", err)
			src.warn("超分任务记录读取失败")
		}
		src.enhancement = tasks
	}
	if a.browserDownloads != nil {
		src.downloads = a.browserDownloads.ListDownloadTasks()
	}
	src.videoEdits = a.taskCenterVideoEditProjects(src)
	if a.bt != nil {
		ctx, cancel, err := a.btContext()
		if err == nil {
			src.btDownloads, err = a.bt.service.RecentSummaries(ctx)
			cancel()
		}
		if err != nil {
			src.warn("影视下载任务暂时无法读取")
		}
	}
	if a.cleanupService != nil {
		_, done, err := a.beginCleanupConsolidation()
		if err == nil {
			src.consolidations, err = a.cleanupService.ListConsolidations(taskCenterRecentPerKind)
			done()
		}
		if err != nil {
			log.Printf("API GetTaskCenterSnapshot list consolidation tasks err=%v", err)
			src.warn("集中整理任务记录暂时无法读取")
		}
	}
	return src
}

// databaseUnavailableReason 报告数据库此刻是否可读；可读时返回空串。不可读的状态：切换后端
// 成功或只改配置成功后的「待重启」终态、恢复成功后的终态（围栏一直保持到退出）、恢复或切换
// 进行中的维护围栏、数据库未初始化。这时任何读库都会得到英文的底层错误，调用方据此跳过读库，
// 改为给出这里的中文说明。
func (a *App) databaseUnavailableReason() string {
	if a.databaseSwitchService != nil && a.databaseSwitchService.RelaunchPending() {
		return "数据库后端已切换，请重启应用后再查看"
	}
	if database.MaintenanceActive() {
		// 恢复与切换全程持有 restoreMu；拿得到锁说明已经不在进行中，终态标志可以读。
		if a.restoreMu.TryLock() {
			terminal := a.restoreTerminal
			a.restoreMu.Unlock()
			if terminal {
				return "数据库已恢复，应用即将退出，请重新打开后再查看"
			}
		}
		return "数据库正在恢复或切换，暂时无法读取"
	}
	if database.DB == nil {
		return "数据库未初始化"
	}
	return ""
}

func buildTaskCenterItem(key string, state taskCenterKeyState, src *taskCenterSources) TaskCenterItem {
	running := src.running[key] || state.running
	reason, waiting := src.waiting[key]
	item := TaskCenterItem{
		Key:        key,
		State:      TaskCenterStateIdle,
		GateReason: reason,
		LastRun:    state.lastRun,
		Actions:    []string{},
	}
	switch {
	case running:
		item.State = TaskCenterStateRunning
		item.Preparing = state.preparing
		item.Progress = state.progress
		item.RunCounts = state.runCounts
	case waiting:
		item.State = TaskCenterStateWaitingIdle
	}
	if running && state.canCancel {
		item.Actions = append(item.Actions, TaskCenterActionCancel)
	}
	if waiting && !state.strictIdle {
		item.Actions = append(item.Actions, TaskCenterActionRunNow)
	}
	if !running && !waiting && state.canStart {
		item.Actions = append(item.Actions, TaskCenterActionStart)
	}
	return item
}

// ===== 最近任务（Recent）=====

func (a *App) taskCenterRecent(src *taskCenterSources) []TaskRecentJob {
	recent := make([]TaskRecentJob, 0)
	for _, job := range src.contentAnalysisJobs {
		recent = append(recent, contentAnalysisRecentJob(job))
	}
	for _, job := range src.chapterJobs {
		id := uint(0)
		if job.VideoID != nil {
			id = *job.VideoID
		}
		modeLabel := chapterModeLabel(job.InputMode)
		recent = append(recent, TaskRecentJob{Kind: "chapter_summary", ID: strconv.FormatUint(uint64(job.ID), 10), VideoID: id, Title: job.TitleSnapshot, Status: job.Status, ErrorCode: job.ErrorCode, Message: fmt.Sprintf("%s %.3f–%.3f 秒；%d/%d 段", modeLabel, float64(job.ScopeStartMS)/1000, float64(job.ScopeEndMS)/1000, job.CompletedChunks, job.TotalChunks), FinishedAt: &job.UpdatedAt, Actions: []string{"open_chapters"}})
	}
	for _, task := range src.btDownloads {
		recent = append(recent, TaskRecentJob{Kind: "bt_download", ID: task.ID, Title: task.Title, Status: task.Status, ErrorCode: task.ErrorCode, Message: task.Message, Actions: []string{"open_bt_downloads"}})
	}
	for _, job := range src.subtitleJobs {
		recent = append(recent, TaskRecentJob{
			Kind:       TaskRecentKindSubtitle,
			ID:         strconv.FormatUint(uint64(job.ID), 10),
			VideoID:    job.VideoID,
			Title:      job.VideoName,
			Status:     string(job.Status),
			ErrorCode:  job.ErrorCode,
			Message:    job.Message,
			FinishedAt: job.FinishedAt,
			Actions:    append([]string{}, job.Actions...),
		})
	}
	for _, task := range src.enhancement {
		recent = append(recent, enhancementRecentJob(task))
	}
	for index, task := range src.downloads {
		if index >= taskCenterRecentPerKind && !browserDownloadActive(task.State) {
			continue
		}
		recent = append(recent, downloadRecentJob(task))
	}
	for _, task := range src.consolidations {
		recent = append(recent, TaskRecentJob{
			Kind:  TaskRecentKindCleanupConsolidation,
			ID:    strconv.FormatUint(uint64(task.ID), 10),
			Title: "视频集中整理", Status: task.Status, Message: task.Error,
			FinishedAt: task.FinishedAt, Actions: []string{"open_consolidation"},
		})
	}
	for _, project := range src.videoEdits {
		recent = append(recent, videoEditRecentJob(project))
	}
	return append(recent, proxyRecentJobs(src.proxy)...)
}

func contentAnalysisPhaseLabel(phase string) string {
	switch phase {
	case "planning":
		return "规划采样"
	case "extracting":
		return "抽帧拼图"
	case "mapping":
		return "画面分析"
	case "zooming":
		return "局部补帧"
	case "reducing":
		return "汇总摘要"
	case "committing":
		return "写入结果"
	default:
		return "准备中"
	}
}

func chapterModeLabel(mode string) string {
	switch mode {
	case services.ChapterInputModeVisual:
		return "画面范围"
	case services.ChapterInputModeHybrid:
		return "音画混合"
	default:
		return "字幕范围"
	}
}

func contentAnalysisRecentJob(job models.VideoContentAnalysisJob) TaskRecentJob {
	videoID := uint(0)
	if job.VideoID != nil {
		videoID = *job.VideoID
	}
	finishedAt := job.CompletedAt
	if finishedAt == nil {
		ts := job.UpdatedAt
		finishedAt = &ts
	}
	var message string
	switch job.Status {
	case models.ContentAnalysisJobQueued:
		message = "排队等待分析"
	case models.ContentAnalysisJobRunning:
		if job.TotalWindows > 0 {
			message = fmt.Sprintf("%s · %d/%d 个时间窗", contentAnalysisPhaseLabel(job.Phase), job.CompletedWindows, job.TotalWindows)
		} else {
			message = contentAnalysisPhaseLabel(job.Phase)
		}
	case models.ContentAnalysisJobReady:
		if job.FailedWindows > 0 && job.TotalWindows > 0 {
			message = fmt.Sprintf("部分完成（已完成 %d/%d 个时间窗）", job.CompletedWindows, job.TotalWindows)
		} else if job.TotalWindows > 0 {
			message = fmt.Sprintf("已完成 %d/%d 个时间窗", job.CompletedWindows, job.TotalWindows)
		}
	default:
		message = job.ErrorMessage
		if message == "" && job.TotalWindows > 0 {
			message = fmt.Sprintf("已完成 %d/%d 个时间窗", job.CompletedWindows, job.TotalWindows)
		}
	}
	// 付费任务刻意不提供 retry，失败/中断由用户回详情页经披露确认后手动续跑。
	actions := make([]string, 0, 2)
	if job.Status == models.ContentAnalysisJobQueued || job.Status == models.ContentAnalysisJobRunning {
		actions = append(actions, "cancel")
	}
	if videoID != 0 {
		actions = append(actions, "open_analysis")
	}
	return TaskRecentJob{
		Kind:       TaskRecentKindContentAnalysis,
		ID:         strconv.FormatUint(uint64(job.ID), 10),
		VideoID:    videoID,
		Title:      job.TitleSnapshot,
		Status:     job.Status,
		ErrorCode:  job.ErrorCode,
		Message:    message,
		FinishedAt: finishedAt,
		Actions:    actions,
	}
}

func enhancementRecentJob(task services.EnhancementTaskView) TaskRecentJob {
	job := TaskRecentJob{
		Kind:       TaskRecentKindEnhancement,
		ID:         strconv.FormatUint(uint64(task.ID), 10),
		VideoID:    task.VideoID,
		Title:      task.VideoName,
		Status:     task.Status,
		ErrorCode:  task.ErrorCode,
		Message:    task.ErrorSummary,
		FinishedAt: task.FinishedAt,
		Actions:    []string{},
	}
	switch task.Status {
	case models.EnhancementStatusQueued, models.EnhancementStatusRunning:
		job.Actions = append(job.Actions, "cancel")
	case models.EnhancementStatusFailed, models.EnhancementStatusCancelled:
		job.Actions = append(job.Actions, "retry")
	case models.EnhancementStatusCompleted:
		if task.OutputVideoID != nil && *task.OutputVideoID != 0 {
			job.OutputVideoID = *task.OutputVideoID
			job.Actions = append(job.Actions, "reveal_output", "open_output_in_library")
		}
	}
	return job
}

// 浏览器下载任务的状态字面量（services 包里的常量未导出，取值见 browser_download_service.go）。
const (
	browserDownloadQueued    = "queued"
	browserDownloadRunning   = "running"
	browserDownloadImporting = "importing"
	browserDownloadDone      = "done"
	browserDownloadFailed    = "failed"
)

func browserDownloadActive(state string) bool {
	return state == browserDownloadQueued || state == browserDownloadRunning || state == browserDownloadImporting
}

func downloadRecentJob(task browserbridge.BrowserDownloadTask) TaskRecentJob {
	title := task.Title
	if title == "" {
		title = task.Filename
	}
	job := TaskRecentJob{
		Kind:       TaskRecentKindDownload,
		ID:         task.ID,
		VideoID:    task.VideoID,
		Title:      title,
		Status:     task.State,
		Message:    task.Error,
		FinishedAt: unixMilliTime(task.FinishedAt),
		Actions:    []string{},
	}
	if task.ImportStatus != "" && task.ImportStatus != browserbridge.BrowserDownloadImportImported {
		job.ErrorCode = task.ImportStatus
		if job.Message == "" {
			job.Message = task.ImportError
		}
	}
	if browserDownloadActive(task.State) {
		job.Actions = append(job.Actions, "cancel")
	}
	if task.Retryable {
		job.Actions = append(job.Actions, "retry")
	}
	if task.State == browserDownloadDone {
		job.Actions = append(job.Actions, "reveal")
	}
	switch task.ImportStatus {
	case browserbridge.BrowserDownloadImportNotInScanRoots:
		job.Actions = append(job.Actions, "add_directory_to_scan", "reimport")
	case browserbridge.BrowserDownloadImportFailed:
		job.Actions = append(job.Actions, "reimport")
	}
	return job
}

func unixMilliTime(milli int64) *time.Time {
	if milli <= 0 {
		return nil
	}
	value := time.UnixMilli(milli)
	return &value
}

// proxyRecentJobs 列出播放代理这一轮正在处理的一项与最近的逐项结果（新的在前）。逐项结果只有
// 这一轮的，没有单独的结束时间；本轮已结束时统一用本轮的结束时间。
func proxyRecentJobs(status services.PlaybackProxyStatus) []TaskRecentJob {
	jobs := make([]TaskRecentJob, 0, taskCenterRecentPerKind+1)
	if status.Running && status.CurrentVideoID != 0 {
		jobs = append(jobs, TaskRecentJob{
			Kind:    TaskRecentKindProxy,
			ID:      strconv.FormatUint(uint64(status.CurrentVideoID), 10),
			VideoID: status.CurrentVideoID,
			Title:   status.CurrentVideoName,
			Status:  TaskCenterStateRunning,
			Actions: []string{},
		})
	}
	var finishedAt *time.Time
	if !status.Running {
		finishedAt = status.UpdatedAt
	}
	for index := len(status.Results) - 1; index >= 0 && len(jobs) < taskCenterRecentPerKind+1; index-- {
		result := status.Results[index]
		job := TaskRecentJob{
			Kind:       TaskRecentKindProxy,
			ID:         strconv.FormatUint(uint64(result.VideoID), 10),
			VideoID:    result.VideoID,
			Title:      result.Name,
			Status:     result.Code,
			Message:    result.Message,
			FinishedAt: finishedAt,
			Actions:    []string{},
		}
		if playbackProxyResultFailed(result.Code) && result.Code != services.PlaybackProxyCodeFileMissing {
			job.Actions = append(job.Actions, "retry")
		}
		jobs = append(jobs, job)
	}
	return jobs
}

// playbackProxyResultFailed 与 PlaybackProxyService 的计数口径一致：created 算成功，
// already_exists / in_progress / cancelled 算跳过，其余都是失败。
func playbackProxyResultFailed(code string) bool {
	switch code {
	case services.PlaybackProxyCodeCreated, services.PlaybackProxyCodeAlreadyExists,
		services.PlaybackProxyCodeInProgress, services.PlaybackProxyCodeCancelled, services.PlaybackProxyCodeRetrySourceChanged:
		return false
	}
	return true
}

// ===== task-center-changed 事件合并（D-PC18）=====
//
// 状态放在包级而不是 App 字段里（本批次不给 App 加字段），与 appQuitGuard 同理。

type taskCenterChangeNotifier struct {
	mu      sync.Mutex
	pending bool
}

var (
	taskCenterChanges     taskCenterChangeNotifier
	taskCenterChangeDelay = 500 * time.Millisecond
)

// notifyTaskCenterChanged 登记「任务中心的输入变了」，合并 taskCenterChangeDelay 内的多次变化后
// 发一次 task-center-changed（载荷为当时的快照）。接线项：startup 里 background-tasks、
// idle-scheduler-state 与各服务状态事件的回调都调用它。
func (a *App) notifyTaskCenterChanged() {
	if a.ctx == nil {
		return
	}
	taskCenterChanges.mu.Lock()
	if taskCenterChanges.pending {
		taskCenterChanges.mu.Unlock()
		return
	}
	taskCenterChanges.pending = true
	delay := taskCenterChangeDelay
	taskCenterChanges.mu.Unlock()
	time.AfterFunc(delay, func() {
		// 先清标记再取快照：取快照期间发生的变化会排下一次，不会被这一次吞掉。
		taskCenterChanges.mu.Lock()
		taskCenterChanges.pending = false
		taskCenterChanges.mu.Unlock()
		if a.ctx.Err() != nil {
			return
		}
		emitRuntimeEvent(a.ctx, taskCenterChangedEvent, a.GetTaskCenterSnapshot())
	})
}
