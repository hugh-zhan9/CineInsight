package mobile

import (
	"context"
	"log"
	"os"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

const (
	shortFeedMobileMaxLongSide = services.ShortFeedMobileMaxLongSide
	shortFeedMobileMaxBitRate  = services.ShortFeedMobileMaxBitRate
	// 判定结果按源指纹缓存：Safari 一次播放会发很多个 Range 请求，每次都查两张快照表没有意义。
	shortFeedHeavyVerdictTTL = 10 * time.Minute
	// 同一条视频的自动代理请求最多十分钟提一次：代理生成要几分钟，期间的每个 Range 请求都会走到这里。
	shortFeedAutoProxyInterval = 10 * time.Minute
)

type shortFeedHeavyVerdict struct {
	fingerprint services.PlaybackProxyFingerprint
	heavy       bool
	at          time.Time
}

// sourceBitRateForMobile 估算源文件码率：委托给 services.SourceBitRateForMobile。
func sourceBitRateForMobile(video models.Video, fileSize int64, snapshotBitRate int64) int64 {
	return services.SourceBitRateForMobile(video, fileSize, snapshotBitRate)
}

// sourceTooHeavyForMobile 判定源文件是否超出手机端直连上限：委托给 services.SourceTooHeavyForMobile。
func sourceTooHeavyForMobile(video models.Video, fileSize int64, snapshotBitRate int64) bool {
	return services.SourceTooHeavyForMobile(video, fileSize, snapshotBitRate)
}

// sourceTooHeavyForMobileCached 带缓存的判定：同一源指纹十分钟内只算一次。
func (s *ShortFeedService) sourceTooHeavyForMobileCached(video models.Video, info os.FileInfo) bool {
	fingerprint := services.PlaybackProxyFingerprintOf(info)
	now := s.now()
	s.mobileFitMu.Lock()
	if verdict, ok := s.heavyVerdicts[video.ID]; ok && verdict.fingerprint.Matches(fingerprint) && now.Sub(verdict.at) < shortFeedHeavyVerdictTTL {
		s.mobileFitMu.Unlock()
		return verdict.heavy
	}
	s.mobileFitMu.Unlock()

	var snapshotBitRate int64
	if snapshot, ok, err := services.LoadPlaybackProxySnapshot(video); err == nil && ok {
		snapshotBitRate = snapshot.TotalBitRate
	}
	heavy := services.SourceTooHeavyForMobile(video, info.Size(), snapshotBitRate)

	s.mobileFitMu.Lock()
	if s.heavyVerdicts == nil {
		s.heavyVerdicts = make(map[uint]shortFeedHeavyVerdict)
	}
	s.heavyVerdicts[video.ID] = shortFeedHeavyVerdict{fingerprint: fingerprint, heavy: heavy, at: now}
	s.mobileFitMu.Unlock()
	return heavy
}

// requestMobileFitProxy 在手机端实际播到一条超标源文件、而代理还没有时，请求后台生成一份。
// 受「自动生成播放代理」开关约束（关掉就只发源文件），每条视频十分钟最多提一次，
// 入队本身是非阻塞的：这次请求照发源文件，下次就能换上代理。
func (s *ShortFeedService) requestMobileFitProxy(proxies *services.PlaybackProxyService, videoID uint) {
	if proxies == nil || videoID == 0 {
		return
	}
	now := s.now()
	s.mobileFitMu.Lock()
	if last, ok := s.autoProxyRequestedAt[videoID]; ok && now.Sub(last) < shortFeedAutoProxyInterval {
		s.mobileFitMu.Unlock()
		return
	}
	if s.autoProxyRequestedAt == nil {
		s.autoProxyRequestedAt = make(map[uint]time.Time)
	}
	s.autoProxyRequestedAt[videoID] = now
	s.mobileFitMu.Unlock()

	var settings models.Settings
	if err := database.DB.Select("auto_compatibility_proxy").First(&settings).Error; err != nil || !settings.AutoCompatibilityProxy {
		return
	}
	if _, err := proxies.EnqueueMobileFitCandidates(context.Background(), []uint{videoID}); err != nil {
		log.Printf("[ShortFeed] 请求生成手机端代理失败 video_id=%d err=%v", videoID, err)
	}
}
