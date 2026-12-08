package services

import (
	"context"
	cryptorand "crypto/rand"
	"encoding/hex"
	"fmt"
	"gorm.io/gorm"
	"log"
	"math"
	"math/rand"
	"sort"
	"strings"
	"sync"
	"time"
	"video-master/database"
	"video-master/models"
)

// 随机条件的观看状态：不限（空串同义）、探索（只抽没看过的）、重温（只抽看过的）。
const (
	RandomWatchAny       = "any"
	RandomWatchUnwatched = "unwatched"
	RandomWatchWatched   = "watched"
)

// randomMaxDurationSeconds 是整片时长上限的最大值（1440 分钟）。
const randomMaxDurationSeconds = 86400

// RandomPlayRequest 是随机播放、随机 N 部与「今晚看什么」共用的抽取条件：在片库筛选之内，
// 再叠加观看状态、仅收藏与整片时长上限，并排除最近随机过的视频。
type RandomPlayRequest struct {
	Filter        LibraryFilter `json:"filter"`
	WatchState    string        `json:"watch_state"`
	FavoritesOnly bool          `json:"favorites_only"`
	// MaxDurationSeconds 为 0 不限；有上限时排除时长未知的视频，不让它冒充符合上限。
	MaxDurationSeconds int64  `json:"max_duration_seconds"`
	ExcludeIDs         []uint `json:"exclude_ids"`
}

// normalizeRandomPlayRequest 校验随机条件；越界或未知取值明确报错，不静默放宽。
func normalizeRandomPlayRequest(request RandomPlayRequest) (RandomPlayRequest, error) {
	// 「缺失某项」不是随机条件（D-MC-03）：片库带着它时随机照样在其余条件里抽。
	request.Filter.Missing = ""
	filter, err := normalizeLibraryFilter(request.Filter)
	if err != nil {
		return RandomPlayRequest{}, err
	}
	request.Filter = filter
	request.ExcludeIDs = uniqueUintIDs(request.ExcludeIDs)
	if len(request.ExcludeIDs) > 100 {
		request.ExcludeIDs = request.ExcludeIDs[len(request.ExcludeIDs)-100:]
	}
	request.WatchState = strings.TrimSpace(request.WatchState)
	if request.WatchState == "" {
		request.WatchState = RandomWatchAny
	}
	if request.WatchState != RandomWatchAny && request.WatchState != RandomWatchUnwatched && request.WatchState != RandomWatchWatched {
		return RandomPlayRequest{}, fmt.Errorf("不支持的观看状态: %s", request.WatchState)
	}
	if filter.WatchState != RandomWatchAny {
		if request.WatchState != RandomWatchAny && request.WatchState != filter.WatchState {
			return RandomPlayRequest{}, fmt.Errorf("invalid_input: 两处观看状态条件矛盾")
		}
		request.WatchState = filter.WatchState
	}
	request.FavoritesOnly = request.FavoritesOnly || filter.FavoritesOnly
	if request.MaxDurationSeconds < 0 || request.MaxDurationSeconds > randomMaxDurationSeconds {
		return RandomPlayRequest{}, fmt.Errorf("可用时间必须在 0–1440 分钟之间")
	}
	if filter.MaxDurationSeconds > 0 && (request.MaxDurationSeconds == 0 || filter.MaxDurationSeconds < request.MaxDurationSeconds) {
		request.MaxDurationSeconds = filter.MaxDurationSeconds
	}
	if request.MaxDurationSeconds > 0 && filter.MinDurationSeconds > request.MaxDurationSeconds {
		return RandomPlayRequest{}, fmt.Errorf("invalid_input: 时长条件没有交集")
	}
	return request, nil
}

type videoScoreRow struct {
	ID              uint
	PlayCount       int
	RandomPlayCount int
	LastPlayedAt    *time.Time
	workScore       *float64
	feedbackFactor  float64
	workWatched     bool
	workInProgress  bool
	workPlayed      bool
}

func (s *VideoService) getRandomPlayConfigFrom(db *gorm.DB) (float64, int, error) {
	var settings models.Settings
	if err := db.First(&settings).Error; err != nil {
		return 0, 0, fmt.Errorf("获取设置失败: %w", err)
	}
	playWeight := settings.PlayWeight
	if playWeight < 0.1 {
		playWeight = 0.1
	}
	return playWeight, normalizeRandomHalfLifeDays(settings.RandomHalfLifeDays), nil
}

// PlayRandomVideo 智能加权随机发起播放。全库随机没有「换一个」，启动成功即记账；
// 开始前同样先提交上一条未决的筛选内随机，让它的计数进入这一轮的权重。
func (s *VideoService) PlayRandomVideo() (*PlaybackAttemptResult, error) {
	return withFormalPlayback(context.Background(), func(ctx context.Context, db *gorm.DB) (*PlaybackAttemptResult, error) {
		return s.playRandomVideoFrom(db)
	})
}

func (s *VideoService) playRandomVideoFrom(db *gorm.DB) (*PlaybackAttemptResult, error) {
	randomCommits.flush()
	pool, err := s.collectRandomCandidatesFrom(db, RandomPlayRequest{})
	if err != nil {
		return nil, err
	}
	if len(pool.rows) == 0 {
		return &PlaybackAttemptResult{
			DispatchSucceeded: false,
			ReasonCode:        "no_videos",
			UserMessage:       "随机播放失败：当前没有可播放的视频记录。",
		}, nil
	}
	selectedVideo, err := selectPrioritizedRandomVideoFrom(db, pool, time.Now())
	if err != nil {
		return nil, err
	}
	result, err := s.dispatchFormalPlaybackFrom(db, selectedVideo, true)
	if result != nil {
		result.SelectionReason = "按作品均衡权重选择"
	}
	return result, err
}

// randomCandidatePool 是筛选内随机的候选集合，随机播放、随机取样与今晚看什么共用同一份边界、条件和权重配置。
type randomCandidatePool struct {
	request         RandomPlayRequest
	rows            []videoScoreRow
	playWeight      float64
	halfLifeDays    int
	feedbackSummary string
}

// collectRandomCandidatesFrom 按请求的筛选与随机条件组装候选行。
func (s *VideoService) collectRandomCandidatesFrom(db *gorm.DB, request RandomPlayRequest) (*randomCandidatePool, error) {
	request, err := normalizeRandomPlayRequest(request)
	if err != nil {
		return nil, err
	}
	if libraryFilterNeedsSubtitleSync(request.Filter) {
		if err := syncSubtitleIndexesFromFilesystem(); err != nil {
			return nil, err
		}
	}
	var pool *randomCandidatePool
	err = withRandomReadSnapshot(db, func(tx *gorm.DB) error {
		var collectErr error
		pool, collectErr = s.collectRandomWorks(tx, request, time.Now())
		return collectErr
	})
	return pool, err
}

// collectRandomWorks uses one read snapshot for identities, accessible history and eligible files.
func (s *VideoService) collectRandomWorks(db *gorm.DB, request RandomPlayRequest, now time.Time) (*randomCandidatePool, error) {
	playWeight, halfLifeDays, err := s.getRandomPlayConfigFrom(db)
	if err != nil {
		return nil, err
	}
	query := db.Model(&models.Video{}).Select("videos.id, videos.play_count, videos.random_play_count, videos.last_played_at").Where("videos.is_stale = ?", false)
	fileFilter := request.Filter
	// The shared field is a file condition in ordinary searches; random selection
	// applies the normalized watch condition to the entire work after aggregation.
	fileFilter.WatchState = RandomWatchAny
	if fileFilter.SmartView == LibraryViewUnwatched || fileFilter.SmartView == LibraryViewWatched {
		fileFilter.SmartView = ""
	}
	query, err = applyLibraryFilter(query, fileFilter, now)
	if err != nil {
		return nil, err
	}
	if request.FavoritesOnly {
		query = query.Where("videos.is_favorite = ?", true)
	}
	if request.MaxDurationSeconds > 0 {
		query = query.Where("videos.duration > 0 AND videos.duration <= ?", request.MaxDurationSeconds)
	}
	var eligible []videoScoreRow
	if err := query.Find(&eligible).Error; err != nil {
		return nil, err
	}
	historyQuery, err := applyScanScope(db.Model(&models.Video{}).Select("videos.id, videos.is_watched, videos.play_count, videos.random_play_count, videos.last_played_at, videos.watch_position_seconds"), true)
	if err != nil {
		return nil, err
	}
	var history []struct {
		ID                   uint
		IsWatched            bool
		PlayCount            int
		RandomPlayCount      int
		LastPlayedAt         *time.Time
		WatchPositionSeconds float64
	}
	if err := historyQuery.Find(&history).Error; err != nil {
		return nil, err
	}
	var playedEventIDs []uint
	if err := db.Model(&models.PlayEvent{}).Where("video_id IN (?)", historyQuery.Select("videos.id")).Distinct("video_id").Pluck("video_id", &playedEventIDs).Error; err != nil {
		return nil, err
	}
	hasPlayEvent := make(map[uint]bool, len(playedEventIDs))
	for _, id := range playedEventIDs {
		hasPlayEvent[id] = true
	}
	var members []models.VideoVersionMember
	memberQuery := db.Select("video_id, group_id, position").Where("video_id IN (?)", historyQuery.Select("videos.id"))
	if len(request.ExcludeIDs) > 0 {
		memberQuery = memberQuery.Or("video_id IN ?", request.ExcludeIDs)
	}
	if err := memberQuery.Find(&members).Error; err != nil {
		return nil, err
	}
	membership := make(map[uint]models.VideoVersionMember, len(members))
	for _, member := range members {
		membership[member.VideoID] = member
	}
	type workKey struct {
		group bool
		id    uint
	}
	key := func(id uint) workKey {
		if member, ok := membership[id]; ok {
			return workKey{true, member.GroupID}
		}
		return workKey{false, id}
	}
	watched := map[workKey]bool{}
	hasProgress := map[workKey]bool{}
	played := map[workKey]bool{}
	scores := map[workKey]float64{}
	for _, video := range history {
		k := key(video.ID)
		watched[k] = watched[k] || video.IsWatched
		hasProgress[k] = hasProgress[k] || video.WatchPositionSeconds > 0
		played[k] = played[k] || video.PlayCount > 0 || video.RandomPlayCount > 0 || video.LastPlayedAt != nil || video.WatchPositionSeconds > 0 || hasPlayEvent[video.ID]
		score := decayedPlayScore(videoScoreRow{ID: video.ID, PlayCount: video.PlayCount, RandomPlayCount: video.RandomPlayCount, LastPlayedAt: video.LastPlayedAt}, playWeight, halfLifeDays, now)
		if score > scores[k] {
			scores[k] = score
		}
	}
	var feedback []models.RecommendationFeedback
	feedbackQuery, err := recommendationTargetScope(db.Model(&models.RecommendationFeedback{}), db)
	if err != nil {
		return nil, err
	}
	if err := feedbackQuery.Where("expires_at IS NULL OR expires_at > ?", now).Find(&feedback).Error; err != nil {
		return nil, err
	}
	downTags := []uint{}
	boostTags := []uint{}
	snoozed := map[workKey]bool{}
	for _, item := range feedback {
		switch item.TargetKind {
		case "work_group":
			snoozed[workKey{true, item.TargetID}] = true
		case "work_video":
			snoozed[key(item.TargetID)] = true
		case "tag":
			if item.Effect == "boost" {
				boostTags = append(boostTags, item.TargetID)
			} else if item.Effect == "downweight" {
				downTags = append(downTags, item.TargetID)
			}
		}
	}
	downWorks := map[workKey]bool{}
	boostWorks := map[workKey]bool{}
	if len(boostTags) > 0 {
		var tagged []uint
		if err := db.Table("video_tags").Where("tag_id IN ?", boostTags).Where("video_id IN (?)", historyQuery.Select("videos.id")).Distinct("video_id").Pluck("video_id", &tagged).Error; err != nil {
			return nil, err
		}
		for _, id := range tagged {
			boostWorks[key(id)] = true
		}
	}
	if len(downTags) > 0 {
		var tagged []uint
		if err := db.Table("video_tags").Where("tag_id IN ?", downTags).Where("video_id IN (?)", historyQuery.Select("videos.id")).Distinct("video_id").Pluck("video_id", &tagged).Error; err != nil {
			return nil, err
		}
		for _, id := range tagged {
			downWorks[key(id)] = true
		}
	}
	excluded := map[workKey]bool{}
	for _, id := range request.ExcludeIDs {
		excluded[key(id)] = true
	}
	sort.Slice(eligible, func(i, j int) bool {
		pi, pj := membership[eligible[i].ID].Position, membership[eligible[j].ID].Position
		if pi != pj {
			return pi < pj
		}
		return eligible[i].ID < eligible[j].ID
	})
	seen := map[workKey]bool{}
	suppressed := map[workKey]bool{}
	downweighted := 0
	boosted := 0
	rows := make([]videoScoreRow, 0, len(eligible))
	for _, video := range eligible {
		k := key(video.ID)
		if seen[k] || excluded[k] {
			continue
		}
		if request.WatchState == RandomWatchUnwatched && (watched[k] || hasProgress[k]) || request.WatchState == RandomWatchWatched && !watched[k] {
			continue
		}
		// Smart views remain hard conditions, including contradictions with explicit work state.
		if request.Filter.SmartView == LibraryViewUnwatched && (watched[k] || hasProgress[k]) || request.Filter.SmartView == LibraryViewWatched && !watched[k] {
			continue
		}
		if snoozed[k] {
			suppressed[k] = true
			continue
		}
		seen[k] = true
		factor := 1.0
		if downWorks[k] {
			factor = 0.5
			downweighted++
		} else if boostWorks[k] {
			factor = 1.5
			boosted++
		}
		score := scores[k]
		rows = append(rows, videoScoreRow{ID: video.ID, PlayCount: video.PlayCount, RandomPlayCount: video.RandomPlayCount, LastPlayedAt: video.LastPlayedAt, workScore: &score, feedbackFactor: factor, workWatched: watched[k], workInProgress: !watched[k] && hasProgress[k], workPlayed: played[k]})
	}
	summary := ""
	if len(suppressed) > 0 || downweighted > 0 {
		summary = fmt.Sprintf("当前范围已暂避 %d 部作品，%d 部候选因所选标签减少推荐；可在今晚看什么中管理推荐反馈", len(suppressed), downweighted)
	}
	if boosted > 0 {
		summary += fmt.Sprintf("；%d 部候选因标签偏好增加推荐", boosted)
	}
	return &randomCandidatePool{request: request, rows: rows, playWeight: playWeight, halfLifeDays: halfLifeDays, feedbackSummary: summary}, nil
}

// PlayRandomVideoWithFilter 在当前筛选范围内执行加权随机播放（D-PC43、R10）。
//
// 播放器启动成功后不立即写统计，而是登记为全应用唯一的未决提交：30 秒后、下一次随机播放之前或
// 应用关闭时，才在同一个事务里写入 random_play_count、last_played_at 与 desktop_random 事件；
// 30 秒内用返回的 reroll_token 调用 RerollRandom 则整次丢弃。启动失败不登记，统计仍只在成功后写。
func (s *VideoService) PlayRandomVideoWithFilter(request RandomPlayRequest) (*PlaybackAttemptResult, error) {
	return withFormalPlayback(context.Background(), func(ctx context.Context, db *gorm.DB) (*PlaybackAttemptResult, error) {
		return s.playRandomVideoWithFilterFrom(db, request)
	})
}

func (s *VideoService) playRandomVideoWithFilterFrom(db *gorm.DB, request RandomPlayRequest) (*PlaybackAttemptResult, error) {
	// 用户没有「换一个」就又随机了一次，上一条就是真的播了。先提交再抽，
	// 它的计数才会进入这一轮的权重，与启动即记账时的抽取分布一致。
	randomCommits.flush()
	pool, err := s.collectRandomCandidatesFrom(db, request)
	if err != nil {
		return nil, err
	}
	reason := randomPoolReason(pool)
	if len(pool.rows) == 0 {
		return &PlaybackAttemptResult{
			DispatchSucceeded: false,
			ReasonCode:        "no_filtered_videos",
			UserMessage:       "随机播放失败：当前筛选范围没有可播放的视频。",
			SelectionReason:   reason,
		}, nil
	}
	// 令牌在启动播放器之前生成：生成失败时什么都还没发生，直接报错即可。
	token, err := newRandomRerollToken()
	if err != nil {
		return nil, err
	}
	video, err := selectPrioritizedRandomVideoFrom(db, pool, time.Now())
	if err != nil {
		return nil, err
	}
	if failure := s.launchFormalPlaybackFrom(db, video); failure != nil {
		failure.SelectionReason = reason
		return failure, nil
	}
	randomCommits.register(&pendingRandomCommit{token: token, videoID: video.ID, at: time.Now(), request: request})
	// 返回的视频是库里的现值：计数与 last_played_at 要等提交后才变。
	return &PlaybackAttemptResult{Video: video, DispatchSucceeded: true, SelectionReason: reason, RerollToken: token}, nil
}

// RerollRandom 是随机结果条上的「换一个」：令牌仍未决时丢弃那次随机的统计（计数与事件都不写），
// 再用原来的筛选、模式与排除表（加上被换掉的这一部）抽下一条，新结果带新的令牌。
// 令牌已提交、已被换掉或不认识时返回 reason_code=reroll_expired，不抽取、不写任何东西。
func (s *VideoService) RerollRandom(token string) (*PlaybackAttemptResult, error) {
	return withFormalPlayback(context.Background(), func(ctx context.Context, db *gorm.DB) (*PlaybackAttemptResult, error) {
		return s.rerollRandomFrom(db, token)
	})
}

func (s *VideoService) rerollRandomFrom(db *gorm.DB, token string) (*PlaybackAttemptResult, error) {
	discarded, ok := randomCommits.discard(strings.TrimSpace(token))
	if !ok {
		return &PlaybackAttemptResult{
			DispatchSucceeded: false,
			ReasonCode:        "reroll_expired",
			UserMessage:       "「换一个」已失效：上一次随机播放已计入统计，请重新随机。",
		}, nil
	}
	request := discarded.request
	request.ExcludeIDs = append(append([]uint(nil), discarded.request.ExcludeIDs...), discarded.videoID)
	return s.playRandomVideoWithFilterFrom(db, request)
}

// randomRerollWindow 是随机播放启动后允许「换一个」的时长，也是统计延迟提交的时长（R10）。
const randomRerollWindow = 30 * time.Second

// pendingRandomCommit 是一次已启动、尚未记账的筛选内随机播放。at 是播放器启动的时刻，
// 提交时写进 last_played_at 与事件；request 留给「换一个」按同一范围再抽。
type pendingRandomCommit struct {
	token   string
	videoID uint
	at      time.Time
	request RandomPlayRequest
	timer   stoppableTimer
}

type stoppableTimer interface{ Stop() bool }

// randomCommitSlot 保存全应用唯一的一条未决随机提交。
//
// 一把互斥锁同时覆盖「取出未决项」与「写库」：到期、换一个、新的随机、应用关闭四条路径
// 无论怎样并发，每条未决项都恰好被提交或丢弃一次；flush 返回时也不会还有提交在写库。
// 定时器回调只按令牌认领，已被取走的项再触发也是空操作。这把锁只在进程内，不是数据库锁。
type randomCommitSlot struct {
	mu        sync.Mutex
	pending   *pendingRandomCommit
	afterFunc func(time.Duration, func()) stoppableTimer
	commit    func(videoID uint, playedAt time.Time) error
}

func newRandomCommitSlot() *randomCommitSlot {
	return &randomCommitSlot{
		afterFunc: func(d time.Duration, f func()) stoppableTimer { return time.AfterFunc(d, f) },
		commit:    recordDeferredRandomPlaybackStats,
	}
}

var randomCommits = newRandomCommitSlot()

// FlushPendingRandomCommit 立即提交未决的随机播放统计。接线项：App.shutdown 在关闭数据库之前调用，
// 让 30 秒窗口内退出的那一次随机照样计数。
func FlushPendingRandomCommit() {
	randomCommits.flush()
}

// register 登记新的未决项；已有未决项时先提交它（每个应用只有一条）。
func (s *randomCommitSlot) register(pending *pendingRandomCommit) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.commitLocked()
	token := pending.token
	pending.timer = s.afterFunc(randomRerollWindow, func() { s.expire(token) })
	s.pending = pending
}

// expire 是定时器回调：令牌仍是当前未决项时提交它。
func (s *randomCommitSlot) expire(token string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.pending != nil && s.pending.token == token {
		s.commitLocked()
	}
}

// discard 在令牌仍未决时取走并丢弃它，返回被丢弃的项。
func (s *randomCommitSlot) discard(token string) (*pendingRandomCommit, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	pending := s.pending
	if pending == nil || token == "" || pending.token != token {
		return nil, false
	}
	s.pending = nil
	pending.timer.Stop()
	return pending, true
}

func (s *randomCommitSlot) flush() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.commitLocked()
}

// commitLocked 取走并提交当前未决项。写失败沿用正式播放的语义：只记一行日志，
// 计数与事件在同一事务里一起回滚，两者仍然一致。
func (s *randomCommitSlot) commitLocked() {
	pending := s.pending
	if pending == nil {
		return
	}
	s.pending = nil
	pending.timer.Stop()
	if err := s.commit(pending.videoID, pending.at); err != nil {
		log.Printf("提交随机播放统计失败 id=%d err=%v", pending.videoID, err)
	}
}

// newRandomRerollToken 生成 32 位十六进制的「换一个」令牌（G-1：随机标识不用 uuid）。
func newRandomRerollToken() (string, error) {
	var buffer [16]byte
	if _, err := cryptorand.Read(buffer[:]); err != nil {
		return "", fmt.Errorf("生成随机播放令牌失败: %w", err)
	}
	return hex.EncodeToString(buffer[:]), nil
}

// RandomPickMaxCount 限制单次随机取样的条数，避免把过大的结果集一次性加载进内存。
const RandomPickMaxCount = 50

// RandomPickResult 是「随机 N 部」的取样结果。取样只挑视频、不派发播放，因此不写播放统计。
type RandomPickResult struct {
	Videos          []models.Video `json:"videos"`
	SelectionReason string         `json:"selection_reason"`
	ReasonCode      string         `json:"reason_code"`
	UserMessage     string         `json:"user_message"`
}

// PickRandomVideos 用与随机播放完全相同的候选边界和加权规则，抽取 count 条互不重复的视频。
func (s *VideoService) PickRandomVideos(request RandomPlayRequest, count int) (*RandomPickResult, error) {
	if count <= 0 {
		return nil, fmt.Errorf("随机取样条数必须大于 0")
	}
	if count > RandomPickMaxCount {
		return nil, fmt.Errorf("随机取样条数不能超过 %d", RandomPickMaxCount)
	}
	pool, videos, err := s.sampleRandomVideosFrom(database.DB, request, count)
	if err != nil {
		return nil, err
	}
	reason := randomPoolReason(pool)
	if len(videos) == 0 {
		return &RandomPickResult{
			Videos:          []models.Video{},
			SelectionReason: reason,
			ReasonCode:      "no_filtered_videos",
			UserMessage:     "随机取样失败：当前筛选范围没有可用的视频。",
		}, nil
	}
	return &RandomPickResult{Videos: videos, SelectionReason: reason}, nil
}

// sampleRandomVideosFrom 按随机播放的候选边界与权重不放回地抽 count 条，按抽中顺序返回带标签的完整记录。
// 随机 N 部与「今晚看什么」共用它；只读，不写任何播放统计。没有候选时返回空切片。
func (s *VideoService) sampleRandomVideosFrom(db *gorm.DB, request RandomPlayRequest, count int) (*randomCandidatePool, []models.Video, error) {
	pool, err := s.collectRandomCandidatesFrom(db, request)
	if err != nil {
		return nil, nil, err
	}
	if len(pool.rows) == 0 {
		return pool, []models.Video{}, nil
	}
	ids := samplePrioritizedRandomIDs(pool.rows, pool.request.WatchState, pool.playWeight, pool.halfLifeDays, time.Now(), count)
	videos, err := getVideosByIDsFrom(db, ids)
	if err != nil {
		return nil, nil, fmt.Errorf("查询随机取样结果失败: %w", err)
	}
	return pool, videos, nil
}

// weightedSampleWithoutReplacement 连续做加权抽取：每轮只在尚未抽中的候选里按权重选一个，
// 再把它的权重从剩余总量里扣掉，保证抽出的下标互不重复且单次抽取的分布与随机播放一致。
func weightedSampleWithoutReplacement(weights []float64, totalWeight float64, count int) []int {
	if count > len(weights) {
		count = len(weights)
	}
	taken := make([]bool, len(weights))
	picked := make([]int, 0, count)
	remaining := totalWeight
	for len(picked) < count {
		target := rand.Float64() * remaining
		selected := -1
		cumulative := 0.0
		for index, weight := range weights {
			if taken[index] {
				continue
			}
			cumulative += weight
			if target <= cumulative {
				selected = index
				break
			}
		}
		if selected < 0 {
			// 防御浮点精度：累计和可能略小于 remaining，退回最后一个还没抽中的候选。
			for index := len(weights) - 1; index >= 0; index-- {
				if !taken[index] {
					selected = index
					break
				}
			}
		}
		if selected < 0 {
			break
		}
		taken[selected] = true
		remaining -= weights[selected]
		picked = append(picked, selected)
	}
	return picked
}

func randomPoolReason(pool *randomCandidatePool) string {
	reason := randomSelectionReason(pool.request)
	if pool.feedbackSummary != "" {
		reason += "；" + pool.feedbackSummary
	}
	return reason
}

// randomSelectionReason 用一句话说明这次随机的条件；request 须已经过 normalizeRandomPlayRequest。
func randomSelectionReason(request RandomPlayRequest) string {
	var conditions []string
	switch request.WatchState {
	case RandomWatchUnwatched:
		conditions = append(conditions, "只抽没看过的")
	case RandomWatchWatched:
		conditions = append(conditions, "只抽看过的")
	}
	if request.FavoritesOnly {
		conditions = append(conditions, "仅收藏")
	}
	if request.MaxDurationSeconds > 0 {
		conditions = append(conditions, "整片不超过"+formatRandomDuration(request.MaxDurationSeconds))
	}
	reason := "在当前筛选范围内按播放次数均衡选择"
	if len(conditions) > 0 {
		reason += "：" + strings.Join(conditions, "、")
	}
	return reason
}

func formatRandomDuration(seconds int64) string {
	if seconds%60 == 0 {
		return fmt.Sprintf(" %d 分钟", seconds/60)
	}
	return fmt.Sprintf(" %d 秒", seconds)
}

func sampleWeightedIDs(rows []videoScoreRow, playWeight float64, halfLifeDays int, now time.Time, count int) []uint {
	if count <= 0 || len(rows) == 0 {
		return []uint{}
	}
	weights, totalWeight := randomSelectionWeights(rows, playWeight, halfLifeDays, now)
	indexes := weightedSampleWithoutReplacement(weights, totalWeight, count)
	ids := make([]uint, 0, len(indexes))
	for _, index := range indexes {
		ids = append(ids, rows[index].ID)
	}
	return ids
}

// samplePrioritizedRandomIDs 按三态优先分层无放回抽取：
// 非重温模式下先从未看且未播（fresh）抽取，再从未看但有播放记录无断点（unwatchedPlayed）抽取，
// 不足 count 时才从已看与继续观看（fallback）补齐；每层内沿用原均衡权重。
func samplePrioritizedRandomIDs(rows []videoScoreRow, watchState string, playWeight float64, halfLifeDays int, now time.Time, count int) []uint {
	if count <= 0 || len(rows) == 0 {
		return []uint{}
	}
	if watchState == RandomWatchWatched {
		return sampleWeightedIDs(rows, playWeight, halfLifeDays, now, count)
	}
	var fresh, unwatchedPlayed, fallback []videoScoreRow
	for _, row := range rows {
		switch {
		case row.workWatched || row.workInProgress:
			fallback = append(fallback, row)
		case !row.workPlayed:
			fresh = append(fresh, row)
		default:
			unwatchedPlayed = append(unwatchedPlayed, row)
		}
	}
	ids := make([]uint, 0, min(count, len(rows)))
	for _, tier := range [][]videoScoreRow{fresh, unwatchedPlayed, fallback} {
		if len(ids) >= count {
			break
		}
		if len(tier) == 0 {
			continue
		}
		ids = append(ids, sampleWeightedIDs(tier, playWeight, halfLifeDays, now, count-len(ids))...)
	}
	return ids
}

func selectPrioritizedRandomVideoFrom(db *gorm.DB, pool *randomCandidatePool, now time.Time) (*models.Video, error) {
	ids := samplePrioritizedRandomIDs(pool.rows, pool.request.WatchState, pool.playWeight, pool.halfLifeDays, now, 1)
	if len(ids) == 0 {
		return nil, gorm.ErrRecordNotFound
	}
	var selectedVideo models.Video
	if err := db.Preload("Tags").First(&selectedVideo, ids[0]).Error; err != nil {
		return nil, fmt.Errorf("查询选中视频失败: %w", err)
	}
	return &selectedVideo, nil
}

func randomSelectionWeights(rows []videoScoreRow, playWeight float64, halfLifeDays int, now time.Time) ([]float64, float64) {
	scores := make([]float64, len(rows))
	maxScore := 0.0
	for index, row := range rows {
		scores[index] = decayedPlayScore(row, playWeight, halfLifeDays, now)
		if scores[index] > maxScore {
			maxScore = scores[index]
		}
	}
	weights := make([]float64, len(rows))
	totalWeight := 0.0
	for index, score := range scores {
		weights[index] = maxScore - score + 1.0
		if rows[index].feedbackFactor > 0 {
			weights[index] *= rows[index].feedbackFactor
		}
		totalWeight += weights[index]
	}
	return weights, totalWeight
}

func decayedPlayScore(row videoScoreRow, playWeight float64, halfLifeDays int, now time.Time) float64 {
	if row.workScore != nil {
		return *row.workScore
	}
	base := float64(row.PlayCount)*playWeight + float64(row.RandomPlayCount)
	if halfLifeDays <= 0 || row.LastPlayedAt == nil || !now.After(*row.LastPlayedAt) {
		return base
	}
	ageDays := now.Sub(*row.LastPlayedAt).Hours() / 24
	return base * math.Exp(-math.Ln2*ageDays/float64(halfLifeDays))
}
