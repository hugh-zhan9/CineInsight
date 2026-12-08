package jellyfin

import (
	"log"
	"video-master/models"
	"video-master/services"
)

// PlayEventSourceJellyfinView 是 Jellyfin 客户端的「有效观看」事件来源（D-PC43、详细设计 §8.4）：
// 同一播放会话累计播放首次越过 ViewThreshold，或上报位置判为看完时，记一条。与 inline_view 一样
// 只追加 play_events，不动 videos 上的计数列。
const PlayEventSourceJellyfinView = "jellyfin_view"

// recordJellyfinView 处理 Progress / Stopped 上报的有效观看判定。阈值只调用 services.ViewThreshold，看完
// 只调用 services.IsWatchCompleted；写入复用 services.RecordPlayViewEvent 的会话去重，只因看完成立的另按 scope 的
// 看完窗口去重。写库失败只记日志（不含路径），不影响进度上报本身，下一次上报会再试。
// 调用方持有 s.writes，同一台服务上的判定与写入按到达顺序串行。
func (s *JellyfinServer) recordJellyfinView(video models.Video, keys services.PlaybackViewKeys, position float64, ended bool) {
	now := s.now()
	played := s.viewSessions.Advance(keys.Session, position, now, ended)
	reachedThreshold := played >= services.ViewThreshold(video.Duration)
	if !reachedThreshold && !services.IsWatchCompleted(position, video.Duration) {
		return
	}
	if !reachedThreshold && s.viewSessions.RecordedWithin(keys.Scope, now) {
		return
	}
	recorded, err := services.RecordPlayViewEvent(video.ID, PlayEventSourceJellyfinView, keys.Session, now)
	if err != nil {
		log.Printf("[Jellyfin] 视频 %d 的观看记录写入失败", video.ID)
		return
	}
	if recorded {
		s.viewSessions.NoteRecorded(keys.Scope, now)
	}
}
