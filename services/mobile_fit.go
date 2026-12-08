package services

import (
	"context"

	"video-master/database"
	"video-master/models"
)

// 手机端直连上限（用户裁决 2026-09-07），刻意与播放代理的产物规格一致：长边 ≤1920、
// 总码率 ≤8 Mbps。超过任一项的源文件，就算容器在内嵌白名单里（mp4 / webm），在 Wi-Fi 上
// 也会卡——2.4G 实际吞吐只有二三十 Mbps，安卓浏览器还可能解不了 4K。这类文件有代理就发代理。
const (
	ShortFeedMobileMaxLongSide       = 1920
	ShortFeedMobileMaxBitRate  int64 = 8_000_000
)

// SourceBitRateForMobile 估算源文件码率：优先技术快照的总码率，快照缺失或不新鲜时用
// 大小 × 8 / 时长；时长未知则给 0（只能靠分辨率判定）。
func SourceBitRateForMobile(video models.Video, fileSize int64, snapshotBitRate int64) int64 {
	if snapshotBitRate > 0 {
		return snapshotBitRate
	}
	if video.Duration <= 0 || fileSize <= 0 {
		return 0
	}
	return int64(float64(fileSize) * 8 / video.Duration)
}

// SourceTooHeavyForMobile 判定源文件是否超出手机端直连上限。
func SourceTooHeavyForMobile(video models.Video, fileSize int64, snapshotBitRate int64) bool {
	longSide := video.Width
	if video.Height > longSide {
		longSide = video.Height
	}
	if longSide > ShortFeedMobileMaxLongSide {
		return true
	}
	return SourceBitRateForMobile(video, fileSize, snapshotBitRate) > ShortFeedMobileMaxBitRate
}

// EnqueueMobileFitCandidates 是手机端按需路径的入口：源文件已在白名单里但超出直连上限，
// 所以不走 filterPlaybackProxyCandidates 的白名单筛选，只确认视频仍然活跃。
func (s *PlaybackProxyService) EnqueueMobileFitCandidates(parent context.Context, videoIDs []uint) (PlaybackProxyStatus, error) {
	if s == nil {
		return PlaybackProxyStatus{}, errPlaybackProxyServiceMissing
	}
	if len(videoIDs) == 0 || database.DB == nil {
		return s.Status(), nil
	}
	var active []uint
	if err := database.DB.Model(&models.Video{}).Where("id IN ?", videoIDs).Pluck("id", &active).Error; err != nil {
		return s.Status(), err
	}
	if len(active) == 0 {
		return s.Status(), nil
	}
	return s.enqueue(parent, active)
}
