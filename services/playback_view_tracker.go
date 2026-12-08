package services

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"math"
	"sync"
	"time"
)

// playbackViewTrackerCapacity 限制同时跟踪的播放会话数；超出时丢掉最久没有上报的会话。
// 别名表与看完窗口表用同一个上限。
const playbackViewTrackerCapacity = 256

// playbackViewCompletionWindow 是「看完」捷径的去重窗口（B-m2）：同一「条目 + 设备 / 登录会话」
// 在这段时间内记过一条有效观看之后，只因位置落在片尾区间而成立的看完不再另记——客户端
// 中途换了 PlaySessionId（切换音轨、重新协商播放）再报片尾位置，仍是同一次观看。累计播放越过
// 阈值的照记：那是真的又看了一遍。
const playbackViewCompletionWindow = 10 * time.Minute

type playbackPlayState struct {
	position float64
	at       time.Time
	played   float64
}

// playbackViewAlias 是某个「条目 + 设备 / 登录会话」最近上报过的 PlaySessionId 对应的会话键。
type playbackViewAlias struct {
	session string
	at      time.Time
}

// PlaybackViewKeys 是一次上报的两把键：Session 是累计与去重用的播放会话键，Scope 是
// 「条目 + 设备 / 登录会话」，看完窗口按它计。
type PlaybackViewKeys struct {
	Session string
	Scope   string
}

// PlaybackViewTracker 按会话累计播放时长。只在内存里：重启后正在进行的会话
// 从下一次上报重新累计，去重仍由 viewEvents 负责。零值可直接使用。
type PlaybackViewTracker struct {
	mu      sync.Mutex
	entries map[string]*playbackPlayState
	// aliases：同一 scope 见过 PlaySessionId 之后，不带 PlaySessionId 的上报（常见于 Stopped）
	// 沿用它的会话键（B-m2），不会另起一个会话把同一次播放记两遍。新的 PlaySessionId 覆盖旧的。
	aliases map[string]playbackViewAlias
	// recorded：每个 scope 最近一次记下有效观看的时间，供看完窗口判定。
	recorded map[string]time.Time
}

// NewPlaybackViewTracker 构造一个新的播放时长跟踪器。
func NewPlaybackViewTracker() *PlaybackViewTracker {
	return &PlaybackViewTracker{}
}

// Keys 算出一次上报的会话键与 scope：优先用客户端上报的 PlaySessionId；缺失时沿用同一 scope 最近
// 见过的 PlaySessionId；都没有时就用 scope（条目 + 设备标识，设备标识也没有时用登录会话，
// 详细设计 §8.4）。客户端给的字符串只经哈希进入内存表，长度固定。
func (t *PlaybackViewTracker) Keys(videoID uint, playSessionID, deviceID string, token [32]byte, now time.Time) PlaybackViewKeys {
	scope := playbackViewKey(fmt.Sprintf("login\x00%d\x00%x", videoID, token))
	if deviceID != "" {
		scope = playbackViewKey(fmt.Sprintf("device\x00%d\x00%s", videoID, deviceID))
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.aliases == nil {
		t.aliases = make(map[string]playbackViewAlias)
	}
	if playSessionID != "" {
		session := playbackViewKey(fmt.Sprintf("play\x00%d\x00%s", videoID, playSessionID))
		if _, ok := t.aliases[scope]; !ok && len(t.aliases) >= playbackViewTrackerCapacity {
			evictOldestPlaybackAliasLocked(t.aliases)
		}
		t.aliases[scope] = playbackViewAlias{session: session, at: now}
		return PlaybackViewKeys{Session: session, Scope: scope}
	}
	if alias, ok := t.aliases[scope]; ok {
		t.aliases[scope] = playbackViewAlias{session: alias.session, at: now}
		return PlaybackViewKeys{Session: alias.session, Scope: scope}
	}
	return PlaybackViewKeys{Session: scope, Scope: scope}
}

func playbackViewKey(material string) string {
	sum := sha256.Sum256([]byte(material))
	return hex.EncodeToString(sum[:16])
}

func evictOldestPlaybackAliasLocked(aliases map[string]playbackViewAlias) {
	oldestKey := ""
	var oldest time.Time
	for key, alias := range aliases {
		if oldestKey == "" || alias.at.Before(oldest) {
			oldestKey, oldest = key, alias.at
		}
	}
	delete(aliases, oldestKey)
}

// Advance 记下本次上报的位置并返回会话累计播放秒数。只累计向前走的部分，且每一段不超过两次上报之间
// 的墙钟时间：往前拖进度条不算播放，暂停时位置不动也不算。ended=true（停止上报）时会话随之结束。
func (t *PlaybackViewTracker) Advance(key string, position float64, now time.Time, ended bool) float64 {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.entries == nil {
		t.entries = make(map[string]*playbackPlayState)
	}
	state, ok := t.entries[key]
	if !ok {
		if len(t.entries) >= playbackViewTrackerCapacity {
			t.evictOldestLocked()
		}
		state = &playbackPlayState{position: position, at: now}
		t.entries[key] = state
	} else {
		if delta := position - state.position; delta > 0 {
			if elapsed := now.Sub(state.at).Seconds(); elapsed > 0 {
				state.played += math.Min(delta, elapsed)
			}
		}
		state.position, state.at = position, now
	}
	played := state.played
	if ended {
		delete(t.entries, key)
	}
	return played
}

// Forget 忘记指定播放会话的累计进度。
func (t *PlaybackViewTracker) Forget(key string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	delete(t.entries, key)
}

func (t *PlaybackViewTracker) evictOldestLocked() {
	oldestKey := ""
	var oldest time.Time
	for key, state := range t.entries {
		if oldestKey == "" || state.at.Before(oldest) {
			oldestKey, oldest = key, state.at
		}
	}
	delete(t.entries, oldestKey)
}

// RecordedWithin 报告 scope 在窗口内是否记过有效观看。
func (t *PlaybackViewTracker) RecordedWithin(scope string, now time.Time) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	at, ok := t.recorded[scope]
	return ok && now.Sub(at) < playbackViewCompletionWindow
}

// NoteRecorded 记下 scope 刚记过一条有效观看。表满时先丢出了窗口的，仍满时丢最早的一条。
func (t *PlaybackViewTracker) NoteRecorded(scope string, now time.Time) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.recorded == nil {
		t.recorded = make(map[string]time.Time)
	}
	if _, ok := t.recorded[scope]; !ok && len(t.recorded) >= playbackViewTrackerCapacity {
		oldestKey := ""
		var oldest time.Time
		for key, at := range t.recorded {
			if now.Sub(at) >= playbackViewCompletionWindow {
				delete(t.recorded, key)
				continue
			}
			if oldestKey == "" || at.Before(oldest) {
				oldestKey, oldest = key, at
			}
		}
		if len(t.recorded) >= playbackViewTrackerCapacity {
			delete(t.recorded, oldestKey)
		}
	}
	t.recorded[scope] = now
}
