package main

import (
	"fmt"
	"log"
	"os"
	"strings"
	"video-master/models"
	"video-master/services"

	"github.com/wailsapp/wails/v2/pkg/runtime"
)

func homeDirForIINA() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return home
}

// GetIINASyncStatus 返回设置页展示的 IINA 同步状态：是否在监听、监听的目录、
// 最近一次成功同步的时间与最近的失败原因（D-PC47）。
func (a *App) GetIINASyncStatus() services.IINASyncStatus {
	return a.iinaProgress.Status()
}

func (a *App) SelectMigrationSourceDirectory() (string, error) {
	return runtime.OpenDirectoryDialog(a.ctx, runtime.OpenDialogOptions{
		Title: "选择要迁移的文件夹",
	})
}

func (a *App) SelectMigrationDestinationDirectory() (string, error) {
	return runtime.OpenDirectoryDialog(a.ctx, runtime.OpenDialogOptions{
		Title: "选择迁移目标文件夹",
	})
}

func (a *App) SelectFolderToRename() (string, error) {
	return runtime.OpenDirectoryDialog(a.ctx, runtime.OpenDialogOptions{
		Title: "选择要重命名的文件夹",
	})
}

// SyncDirectoryWithProgress runs manual discovery and reconciliation in the backend.
func (a *App) SyncDirectoryWithProgress(dir, requestID string) *services.ScanSyncResult {
	result := a.videoService.SyncDirectoryWithProgress(dir, func(progress services.DirectoryScanProgress) {
		runtime.EventsEmit(a.ctx, "directory-scan-progress", struct {
			services.DirectoryScanProgress
			RequestID string `json:"request_id"`
		}{progress, requestID})
	})
	log.Printf("API SyncDirectoryWithProgress dir=%s added=%d restored=%d deleted=%d stale=%d errors=%d", dir, result.Added, result.Restored, result.Deleted, result.Stale, len(result.Errors))
	if a.cleanupService != nil {
		a.cleanupService.InvalidateAnalysis()
	}
	if result.Added > 0 && a.aiTaggingService != nil {
		go a.triggerAITaggingAuto("scan")
	}
	a.runPostScanAutomation(result)
	a.triggerWatchlistLibraryMatch("scan", result.Added)
	if changed := result.Added + result.Deleted + result.Restored + result.Stale + result.Relocated; changed > 0 {
		a.emitLibraryMediaChanged("video", "sync", result.StaleVideoIDs, changed)
	}
	return result
}

// RelocateVideo 更新视频路径（文件迁移，保留标签等元数据）
// SelectVideoFile 打开系统文件选择框，只列出「视频扩展名」设置里的格式；返回所选路径，取消时为空串。
// 供失效行的「重新定位文件…」使用，选中后再调 RelocateVideo。
func (a *App) SelectVideoFile() (string, error) {
	patterns := make([]string, 0)
	for _, ext := range services.ConfiguredVideoExtensions() {
		patterns = append(patterns, "*"+ext)
	}
	pattern := strings.Join(patterns, ";")
	return runtime.OpenFileDialog(a.ctx, runtime.OpenDialogOptions{
		Title: "选择视频文件的新位置",
		Filters: []runtime.FileFilter{
			{DisplayName: "视频文件", Pattern: pattern},
		},
	})
}

func (a *App) RelocateVideo(id uint, newPath string) error {
	err := a.videoService.RelocateVideo(id, newPath)
	if err == nil {
		a.emitLibraryMediaChanged("video", "relocate", nil, 1)
	}
	log.Printf("API RelocateVideo id=%d newPath=%s err=%v", id, newPath, err)
	return err
}

func (a *App) MoveVideo(id uint, destinationDirectory string) (*services.FileMigrationResult, error) {
	result, err := a.videoService.MoveVideo(id, destinationDirectory)
	if err == nil {
		a.emitLibraryMediaChanged("video", "move", nil, 1)
	}
	log.Printf("API MoveVideo id=%d destination=%s err=%v", id, destinationDirectory, err)
	return result, err
}

func (a *App) BatchMoveVideos(videoIDs []uint, destinationDirectory string) *services.BatchVideoOperationResult {
	result := a.videoService.BatchMoveVideos(videoIDs, destinationDirectory)
	if result.Succeeded > 0 {
		a.emitLibraryMediaChanged("video", "move", nil, result.Succeeded)
	}
	log.Printf("API BatchMoveVideos requested=%d succeeded=%d failed=%d destination=%s", result.Requested, result.Succeeded, result.Failed, destinationDirectory)
	return result
}

func (a *App) MoveDirectory(sourceDirectory, destinationParent string) (*services.FolderMigrationResult, error) {
	result, err := a.videoService.MoveDirectory(sourceDirectory, destinationParent)
	if err == nil {
		// 迁移会连带改写扫描目录与排除规则（rewriteLibraryPathPrefixTx），监听要按新路径重配（D-PC10）。
		a.reconfigureLibraryWatcher()
		a.emitLibraryMediaChanged("video", "move", nil, 1)
	}
	log.Printf("API MoveDirectory source=%s destinationParent=%s result=%+v err=%v", sourceDirectory, destinationParent, result, err)
	return result, err
}

func (a *App) RenameDirectory(sourceDirectory, newName string) (*services.FolderMigrationResult, error) {
	result, err := a.videoService.RenameDirectory(sourceDirectory, newName)
	if err == nil {
		a.reconfigureLibraryWatcher()
		a.emitLibraryMediaChanged("video", "rename", nil, 1)
	}
	log.Printf("API RenameDirectory source=%s newName=%s result=%+v err=%v", sourceDirectory, newName, result, err)
	return result, err
}

// RenameVideo 重命名视频文件及数据库记录
func (a *App) RenameVideo(id uint, newName string) error {
	err := a.videoService.RenameVideo(id, newName)
	if err == nil {
		a.emitLibraryMediaChanged("video", "rename", nil, 1)
	}
	log.Printf("API RenameVideo id=%d newName=%s err=%v", id, newName, err)
	return err
}

// DeleteVideosWithResult 是带单项结果码与 batch_id 的批量删除（详细设计 §2.1）。requestID 可选：
// 非空时逐项发 batch-delete-progress 事件，并可被 CancelBatchDelete 取消。
// 结果码：ok / trash_unsupported / file_missing / permission_denied / volume_offline / error / cancelled。
func (a *App) DeleteVideosWithResult(videoIDs []uint, deleteFile bool, requestID string) *services.BatchResult {
	result := a.videoService.DeleteVideosDetailed(videoIDs, deleteFile, a.batchDeleteOptions(requestID))
	if result.Succeeded > 0 {
		a.cleanupService.InvalidateAnalysis()
		a.emitLibraryMediaChanged("video", "delete", succeededBatchItemIDs(result), result.Succeeded)
	}
	log.Printf("API DeleteVideosWithResult requested=%d succeeded=%d failed=%d cancelled=%d deleteFile=%v", result.Requested, result.Succeeded, result.Failed, result.Cancelled, deleteFile)
	return result
}

// PermanentlyDeleteVideos 永久删除视频文件与记录，只用于 trash_unsupported 之后用户明确选择
// 「永久删除」（二次确认由前端完成）。
func (a *App) PermanentlyDeleteVideos(videoIDs []uint) *services.BatchResult {
	result := a.videoService.PermanentlyDeleteVideos(videoIDs)
	if result.Succeeded > 0 {
		a.cleanupService.InvalidateAnalysis()
		a.emitLibraryMediaChanged("video", "delete", succeededBatchItemIDs(result), result.Succeeded)
	}
	log.Printf("API PermanentlyDeleteVideos requested=%d succeeded=%d failed=%d", result.Requested, result.Succeeded, result.Failed)
	return result
}

// OpenDirectory 打开文件所在目录
func (a *App) OpenDirectory(videoID uint) error {
	return a.videoService.OpenDirectory(videoID)
}

// GetPreviewSession 获取视频预览 session
func (a *App) GetPreviewSession(videoID uint) (*services.PreviewSession, error) {
	session, err := a.videoService.GetPreviewSession(videoID)
	if err != nil {
		log.Printf("API GetPreviewSession id=%d err=%v", videoID, err)
		return nil, err
	}
	log.Printf("API GetPreviewSession id=%d mode=%s", videoID, session.Mode)
	return session, nil
}

// PreviewExternally 使用系统播放器执行统计中立的外部预览
func (a *App) PreviewExternally(videoID uint) error {
	err := a.videoService.PreviewExternally(videoID)
	log.Printf("API PreviewExternally id=%d err=%v", videoID, err)
	return err
}

// PlayVideo 发起正式播放
func (a *App) PlayVideo(videoID uint) (*services.PlaybackAttemptResult, error) {
	result, err := a.videoService.PlayVideo(videoID)
	if result != nil {
		log.Printf("API PlayVideo id=%d dispatch=%v reason=%s err=%v", videoID, result.DispatchSucceeded, result.ReasonCode, err)
	} else {
		log.Printf("API PlayVideo id=%d dispatch=false reason=<nil> err=%v", videoID, err)
	}
	return result, err
}

// PlayRandomVideoWithFilter 在当前片库筛选范围内发起随机播放。启动成功时结果带 30 秒内有效的
// reroll_token；统计在 30 秒后、下一次随机或应用关闭时才写入（D-PC43、D-PC44）。
func (a *App) PlayRandomVideoWithFilter(request services.RandomPlayRequest) (*services.PlaybackAttemptResult, error) {
	result, err := a.videoService.PlayRandomVideoWithFilter(request)
	if result != nil {
		log.Printf("API PlayRandomVideoWithFilter %s dispatch=%v reason=%s err=%v", randomConditionsLog(request), result.DispatchSucceeded, result.ReasonCode, err)
	} else {
		log.Printf("API PlayRandomVideoWithFilter %s result=nil err=%v", randomConditionsLog(request), err)
	}
	return result, err
}

// randomConditionsLog 只记随机条件本身，不记关键词等筛选内容。
func randomConditionsLog(request services.RandomPlayRequest) string {
	return fmt.Sprintf("watch=%s favorites=%v max_duration=%d exclude=%d", request.WatchState, request.FavoritesOnly, request.MaxDurationSeconds, len(request.ExcludeIDs))
}

// GetVideosByIDs 按给定顺序刷新这些视频的最新记录，查不到的条目会被跳过。
func (a *App) GetVideosByIDs(ids []uint) ([]models.Video, error) {
	return a.videoService.GetVideosByIDs(ids)
}

// AddTagToVideo 为视频添加标签
func (a *App) AddTagToVideo(videoID uint, tagID uint) error {
	err := a.videoService.AddTagToVideo(videoID, tagID)
	log.Printf("API AddTagToVideo videoID=%d tagID=%d err=%v", videoID, tagID, err)
	if err == nil {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionTag, services.MediaStateSourceDesktop, []uint{videoID}, nil)
	}
	return err
}

func (a *App) BatchAddTagToVideos(videoIDs []uint, tagID uint) *services.BatchVideoOperationResult {
	result := a.videoService.BatchAddTagToVideos(videoIDs, tagID)
	log.Printf("API BatchAddTagToVideos requested=%d succeeded=%d failed=%d tagID=%d", result.Requested, result.Succeeded, result.Failed, tagID)
	return result
}

// RemoveTagFromVideo 移除视频标签
func (a *App) RemoveTagFromVideo(videoID uint, tagID uint) error {
	err := a.videoService.RemoveTagFromVideo(videoID, tagID)
	log.Printf("API RemoveTagFromVideo videoID=%d tagID=%d err=%v", videoID, tagID, err)
	if err == nil {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionTag, services.MediaStateSourceDesktop, []uint{videoID}, nil)
	}
	return err
}

// SetVideoFavorite 更新主片库收藏状态。
func (a *App) SetVideoFavorite(videoID uint, favorite bool) (*models.Video, error) {
	video, err := a.videoService.SetVideoFavorite(videoID, favorite)
	log.Printf("API SetVideoFavorite video_id=%d favorite=%v err=%v", videoID, favorite, err)
	if err == nil {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionFavorite, services.MediaStateSourceDesktop, []uint{videoID}, nil)
	}
	return video, err
}

// SetVideoLiked 更新点赞状态（D-PC40），返回带标签的完整行，与 SetVideoFavorite 同构。
func (a *App) SetVideoLiked(videoID uint, liked bool) (*models.Video, error) {
	video, err := a.videoService.SetVideoLiked(videoID, liked)
	log.Printf("API SetVideoLiked video_id=%d liked=%v err=%v", videoID, liked, err)
	if err == nil {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionLike, services.MediaStateSourceDesktop, []uint{videoID}, nil)
	}
	return video, err
}

// SetVideoWatched 更新主片库已看状态。
func (a *App) SetVideoWatched(videoID uint, watched bool) (*models.Video, error) {
	video, err := a.videoService.SetVideoWatched(videoID, watched)
	log.Printf("API SetVideoWatched video_id=%d watched=%v err=%v", videoID, watched, err)
	if err == nil {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionWatched, services.MediaStateSourceDesktop, []uint{videoID}, nil)
	}
	return video, err
}

// UpdateVideoWatchProgress 保存内嵌播放器观看位置。durationSeconds 是播放器报的时长（未知传 0），
// origin 是起播来源：resume（从断点）/ start（从片头）/ jump（字幕命中或手动指定时间，只允许前进）。
func (a *App) UpdateVideoWatchProgress(videoID uint, positionSeconds float64, durationSeconds float64, completed bool, origin string) (*models.Video, error) {
	video, err := a.videoService.UpdateVideoWatchProgress(videoID, positionSeconds, durationSeconds, completed, origin)
	log.Printf("API UpdateVideoWatchProgress video_id=%d completed=%v origin=%s err=%v", videoID, completed, origin, err)
	if err == nil {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionProgress, services.MediaStateSourceDesktop, []uint{videoID}, nil)
	}
	return video, err
}

// ListContinueWatchingWithFilter 是「继续观看」视图的默认排序：按进度更新时间倒序的键集分页。
// 游标取上一页最后一行的 watch_progress_updated_at（为空时传空串）与 id，首页都传零值。
func (a *App) ListContinueWatchingWithFilter(filter services.LibraryFilter, cursorProgressUpdatedAt string, cursorID uint, limit int) (*services.LibraryVideoPage, error) {
	page, err := a.videoService.ListContinueWatchingWithFilter(filter, cursorProgressUpdatedAt, cursorID, limit)
	count := 0
	if page != nil {
		count = len(page.Videos)
	}
	log.Printf("API ListContinueWatchingWithFilter cursorProgressUpdatedAt=%q cursorID=%d count=%d err=%v", cursorProgressUpdatedAt, cursorID, count, err)
	return page, err
}

func (a *App) BatchRemoveTagFromVideos(videoIDs []uint, tagID uint) *services.BatchVideoOperationResult {
	result := a.videoService.BatchRemoveTagFromVideos(videoIDs, tagID)
	log.Printf("API BatchRemoveTagFromVideos requested=%d succeeded=%d failed=%d tagID=%d", result.Requested, result.Succeeded, result.Failed, tagID)
	return result
}

// ===== 兼容性转封装代理（D-001..D-006）=====

// CreatePlaybackProxy 为一个视频生成播放代理（详情抽屉与行菜单入口）。
func (a *App) CreatePlaybackProxy(videoID uint) (services.PlaybackProxyStatus, error) {
	status, err := a.playbackProxies.CreatePlaybackProxy(a.backgroundContext(), videoID)
	log.Printf("API CreatePlaybackProxy video_id=%d queued=%d err=%v", videoID, status.Queued, err)
	return status, err
}

// BatchCreatePlaybackProxies 批量生成代理（批量操作栏入口）。单 worker FIFO，逐项出结果。
func (a *App) BatchCreatePlaybackProxies(videoIDs []uint) (services.PlaybackProxyStatus, error) {
	status, err := a.playbackProxies.BatchCreatePlaybackProxies(a.backgroundContext(), videoIDs)
	log.Printf("API BatchCreatePlaybackProxies requested=%d total=%d err=%v", len(videoIDs), status.Total, err)
	return status, err
}

// BatchCreatePlaybackProxiesForFilter 为当前筛选命中的视频生成代理（结果条管理菜单入口）。
// 与「当前筛选写出 NFO」同一套路：筛选在后端解析成 ID 列表，不把上万个 ID 搬过绑定。
func (a *App) BatchCreatePlaybackProxiesForFilter(filter services.LibraryFilter) (services.PlaybackProxyStatus, error) {
	status, err := a.playbackProxies.BatchCreatePlaybackProxiesForFilter(a.backgroundContext(), filter)
	log.Printf("API BatchCreatePlaybackProxiesForFilter total=%d err=%v", status.Total, err)
	return status, err
}

// RequestPreviewProxy 为 owner（一个预览宿主实例）正在预览、不能直放的视频请求自动播放代理
// （2026-10-13「直接播 + 自动代理」）。同一视频可有多个 owner；同时在等的自动代理最多 2 部。
func (a *App) RequestPreviewProxy(videoID uint, owner string) (services.PlaybackProxyStatus, error) {
	status, err := a.playbackProxies.EnqueueAuto(a.backgroundContext(), videoID, owner)
	log.Printf("API RequestPreviewProxy video_id=%d queued=%d err=%v", videoID, status.Queued, err)
	return status, err
}

// CancelPreviewProxy 在 owner 关闭预览或换片时撤销它的请求；没有别的 owner 时才取消这一项。手动生成的不受影响。
func (a *App) CancelPreviewProxy(videoID uint, owner string) bool {
	cancelled := a.playbackProxies.CancelAuto(videoID, owner)
	log.Printf("API CancelPreviewProxy video_id=%d cancelled=%t", videoID, cancelled)
	return cancelled
}

// CancelPlaybackProxyTask 取消当前这一轮代理任务。
func (a *App) CancelPlaybackProxyTask() error {
	err := a.playbackProxies.CancelPlaybackProxyTask()
	log.Printf("API CancelPlaybackProxyTask err=%v", err)
	return err
}

// GetPlaybackProxyStatus 返回代理任务状态（playback-proxy-state 事件推同一份）。
func (a *App) GetPlaybackProxyStatus() services.PlaybackProxyStatus {
	return a.playbackProxies.Status()
}

// GetPlaybackProxy 返回单个视频当前的代理元数据；没有则为 nil。
func (a *App) GetPlaybackProxy(videoID uint) (*services.PlaybackProxyView, error) {
	return a.playbackProxies.GetPlaybackProxy(videoID)
}

// DeletePlaybackProxy 删除一个视频的代理（详情抽屉「删除此代理」）。
func (a *App) DeletePlaybackProxy(videoID uint) error {
	err := a.playbackProxies.DeletePlaybackProxy(videoID)
	log.Printf("API DeletePlaybackProxy video_id=%d err=%v", videoID, err)
	return err
}

// ClearPlaybackProxies 清空全部代理（设置页「清空全部」）。
func (a *App) ClearPlaybackProxies() (services.PlaybackProxyUsage, error) {
	usage, err := a.playbackProxies.ClearPlaybackProxies()
	log.Printf("API ClearPlaybackProxies err=%v", err)
	return usage, err
}

// EnforcePlaybackProxyLimit 立即按上限做一次 LRU 整理（设置页「立即整理」）。
func (a *App) EnforcePlaybackProxyLimit() (services.PlaybackProxyUsage, error) {
	usage, err := a.playbackProxies.EnforcePlaybackProxyLimit()
	log.Printf("API EnforcePlaybackProxyLimit total_bytes=%d count=%d err=%v", usage.TotalBytes, usage.Count, err)
	return usage, err
}

// GetPlaybackProxyUsage 返回代理占用、数量与上限（上限 0 表示不限）。
func (a *App) GetPlaybackProxyUsage() (services.PlaybackProxyUsage, error) {
	return a.playbackProxies.GetPlaybackProxyUsage()
}
