package services

import (
	"errors"
	"fmt"
	"gorm.io/gorm"
	"time"
	"video-master/database"
	"video-master/models"
)

type taskFailureSnapshot struct {
	Claim         string
	Version       string
	SourceVersion string
	Failed        bool
	UpdatedAt     time.Time
}

func aiFailureVersion(updatedAt time.Time, attempts int, status string) string {
	return fmt.Sprintf("%s:%d:%s", updatedAt.UTC().Format(time.RFC3339Nano), attempts, status)
}

// 列表只读取库内状态。预览和认领仍须单独核对磁盘上的源文件。
func (p *TaskFailurePage) loadItemStates(db *gorm.DB, run models.TaskFailureRun, cursor uint) error {
	p.ItemStates = make(map[uint]string, len(p.Items))
	if len(p.Items) == 0 && p.Total == 0 && cursor == 0 {
		return nil
	}
	q, err := applyScanRootScope(db.Model(&models.Video{}))
	if err != nil {
		return err
	}
	var fields, failed string
	versions := "f.state_version, o.updated_at"
	switch run.TaskKey {
	case TaskFailureAI:
		q = q.Joins("LEFT JOIN ai_tagging_states o ON o.video_id = videos.id")
		fields = `COALESCE(o.status, '') AS status, COALESCE(o.skip_reason, '') AS skip_reason,
			COALESCE(o.attempt_count, 0) AS attempt_count`
		failed = "o.status = 'failed'"
		versions += ", COALESCE(o.attempt_count, 0) AS attempt_count"
	case TaskFailureTechnical:
		q = q.Joins("LEFT JOIN video_technical_metadata o ON o.video_id = videos.id")
		fields = `CASE WHEN o.last_error <> '' THEN 'failed' WHEN o.last_error = '' THEN 'ready' ELSE '' END AS status,
			COALESCE(o.failure_retry_claim, '') AS failure_retry_claim,
			o.last_attempt_source_size AS source_size, o.last_attempt_source_mod_time_ns AS source_mod_time_ns`
		failed = "o.last_error <> '' AND o.failure_retry_claim = ''"
	case TaskFailureProxy:
		q = q.Joins("LEFT JOIN video_playback_proxies o ON o.video_id = videos.id")
		fields = `COALESCE(o.status, '') AS status, COALESCE(o.failure_retry_claim, '') AS failure_retry_claim,
			o.source_size, o.source_mod_time_ns`
		failed = "o.status = 'failed' AND o.failure_retry_claim = ''"
	default:
		return fmt.Errorf("task_failure_owner_unknown")
	}
	q = q.Session(&gorm.Session{})
	type ownerState struct {
		ID                                    uint
		IsStale                               bool
		UpdatedAt                             *time.Time
		Status, SkipReason, FailureRetryClaim string
		AttemptCount                          int
		SourceSize, SourceModTimeNS           *int64
	}
	ids := make([]uint, len(p.Items))
	for i, item := range p.Items {
		ids[i] = item.MediaID
	}
	var rows []ownerState
	if len(ids) > 0 {
		if err := q.Select("videos.id, videos.is_stale, o.updated_at, "+fields).
			Where("videos.id IN ?", ids).Find(&rows).Error; err != nil {
			return err
		}
	}
	byVideo := make(map[uint]ownerState, len(rows))
	for _, row := range rows {
		byVideo[row.ID] = row
	}
	sameFailure := func(version string, updatedAt time.Time, attempts int) bool {
		if run.TaskKey == TaskFailureAI {
			return version == aiFailureVersion(updatedAt, attempts, models.AITaggingStateStatusFailed)
		}
		return version == updatedAt.UTC().Format(time.RFC3339Nano)
	}
	for _, item := range p.Items {
		row, visible := byVideo[item.MediaID]
		state := "resolved"
		switch {
		case !visible:
			state = "deleted_or_out_of_scope"
		case row.IsStale:
			state = "offline"
		case row.FailureRetryClaim != "":
			state = "queued"
		case row.Status == "failed":
			state = "failure_changed"
			if row.UpdatedAt != nil && sameFailure(item.StateVersion, *row.UpdatedAt, row.AttemptCount) {
				state = "failed"
			}
		case row.SourceSize != nil && row.SourceModTimeNS != nil &&
			videoSourceVersion(item.MediaID, *row.SourceSize, *row.SourceModTimeNS) != item.SourceVersion:
			state = "source_changed"
		case row.Status == "skipped" && row.SkipReason == "source_changed":
			state = "source_changed"
		case row.Status == "pending" || row.Status == "queued":
			state = "queued"
		case row.Status == "processing" || row.Status == "running":
			state = "running"
		case row.Status == "completed" || row.Status == "ready":
			state = "succeeded"
		}
		p.ItemStates[item.ID] = state
	}
	if cursor == 0 && p.Total == int64(len(p.Items)) {
		for _, state := range p.ItemStates {
			if state == "failed" {
				p.ActiveTotal++
			}
		}
		return nil
	}

	// 流式比对整个区间的候选版本，避免依赖数据库的时间字符串格式。
	candidates, err := q.Select(versions).Joins("JOIN task_failure_items f ON f.media_id = videos.id").
		Where("f.run_id = ? AND videos.is_stale = ?", run.ID, false).Where(failed).Rows()
	if err != nil {
		return err
	}
	defer candidates.Close()
	for candidates.Next() {
		var cand struct {
			StateVersion string
			UpdatedAt    time.Time
			AttemptCount int
		}
		if err := db.ScanRows(candidates, &cand); err != nil {
			return err
		}
		if sameFailure(cand.StateVersion, cand.UpdatedAt, cand.AttemptCount) {
			p.ActiveTotal++
		}
	}
	return candidates.Err()
}

func readTaskFailureSnapshot(db *gorm.DB, key string, videoID uint, checkFile bool) (taskFailureSnapshot, error) {
	out := taskFailureSnapshot{}
	switch key {
	case TaskFailureAI:
		var row models.AITaggingState
		if err := db.Where("video_id = ?", videoID).First(&row).Error; err != nil {
			return out, err
		}
		out.Failed = row.Status == models.AITaggingStateStatusFailed
		out.UpdatedAt = row.UpdatedAt
		out.Version = aiFailureVersion(row.UpdatedAt, row.AttemptCount, row.Status)
	case TaskFailureTechnical:
		var row models.VideoTechnicalMetadata
		if err := db.Where("video_id = ?", videoID).First(&row).Error; err != nil {
			return out, err
		}
		out.Failed = row.LastError != ""
		out.Claim = row.FailureRetryClaim
		out.UpdatedAt = row.UpdatedAt
		out.Version = row.UpdatedAt.UTC().Format(time.RFC3339Nano)
		if row.LastAttemptSourceSize != nil && row.LastAttemptSourceModTimeNS != nil {
			out.SourceVersion = videoSourceVersion(videoID, *row.LastAttemptSourceSize, *row.LastAttemptSourceModTimeNS)
		}
	case TaskFailureProxy:
		var row models.VideoPlaybackProxy
		if err := db.Where("video_id = ?", videoID).First(&row).Error; err != nil {
			return out, err
		}
		out.Failed = row.Status == models.PlaybackProxyStatusFailed
		out.Claim = row.FailureRetryClaim
		out.UpdatedAt = row.UpdatedAt
		out.Version = row.UpdatedAt.UTC().Format(time.RFC3339Nano)
		out.SourceVersion = videoSourceVersion(videoID, row.SourceSize, row.SourceModTimeNS)
	default:
		return out, fmt.Errorf("task_failure_owner_unknown")
	}
	if checkFile || out.SourceVersion == "" {
		var v models.Video
		if err := db.Select("id", "path", "is_stale").First(&v, videoID).Error; err != nil {
			return out, err
		}
		if checkFile && v.IsStale {
			return out, fmt.Errorf("offline")
		}
		fp, err := mediaProbeStat(v.Path)
		if err != nil {
			if checkFile {
				return out, fmt.Errorf("offline")
			}
		} else {
			out.SourceVersion = videoSourceVersion(videoID, fp.size, fp.modTimeNS)
		}
	}
	return out, nil
}
func taskFailureEligibility(db *gorm.DB, key string, item models.TaskFailureItem) (string, error) {
	reason, _, err := taskFailureEligibilitySnapshot(db, key, item)
	return reason, err
}
func taskFailureEligibilitySnapshot(db *gorm.DB, key string, item models.TaskFailureItem) (string, taskFailureSnapshot, error) {
	var empty taskFailureSnapshot
	var video models.Video
	q, err := applyScanRootScope(db.Model(&models.Video{}))
	if err != nil {
		return "", empty, err
	}
	err = q.Select("videos.id", "videos.is_stale").First(&video, item.MediaID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return "deleted_or_out_of_scope", empty, nil
	}
	if err != nil {
		return "", empty, err
	}
	if video.IsStale {
		return "offline", empty, nil
	}
	snapshot, err := readTaskFailureSnapshot(db, key, item.MediaID, true)
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return "failure_no_longer_current", empty, nil
	}
	if err != nil {
		if err.Error() == "offline" {
			return "offline", empty, nil
		}
		return "", empty, err
	}
	if snapshot.Claim != "" {
		return "already_queued", empty, nil
	}
	if !snapshot.Failed {
		return "succeeded_or_queued", empty, nil
	}
	if snapshot.Version != item.StateVersion {
		return "failure_changed", empty, nil
	}
	if item.SourceVersion == "" || snapshot.SourceVersion != item.SourceVersion {
		return "source_changed", empty, nil
	}
	return "", snapshot, nil
}
func taskFailureResult(item taskFailureFrozen, status, reason string) TaskFailureRetryItemResult {
	return TaskFailureRetryItemResult{ItemID: item.Item.ID, MediaID: item.Item.MediaID, Status: status, Reason: reason}
}

// releaseTaskFailureClaims only releases the original failed attempt's own lease.
func releaseTaskFailureClaims(key, claimID string, items []taskFailureFrozen) {
	for _, item := range items {
		snapshot, err := readTaskFailureSnapshot(database.DB, key, item.Item.MediaID, false)
		if err != nil || snapshot.Version != item.Item.StateVersion {
			continue
		}
		switch key {
		case TaskFailureTechnical:
			database.DB.Model(&models.VideoTechnicalMetadata{}).Where("video_id = ? AND failure_retry_claim = ? AND updated_at = ?", item.Item.MediaID, claimID, snapshot.UpdatedAt).UpdateColumn("failure_retry_claim", "")
		case TaskFailureProxy:
			database.DB.Model(&models.VideoPlaybackProxy{}).Where("video_id = ? AND failure_retry_claim = ? AND updated_at = ?", item.Item.MediaID, claimID, snapshot.UpdatedAt).UpdateColumn("failure_retry_claim", "")
		}
	}
}
