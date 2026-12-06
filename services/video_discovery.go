package services

import (
	"context"
	"fmt"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
)

// 「今晚看什么」单次候选数：请求 0 取默认 6 条，最多 36 条，越界明确报错。
const (
	tonightDefaultLimit   = 6
	DiscoverVideoCountMax = 36
)

type TonightSuggestion struct {
	Video   models.Video `json:"video"`
	Reasons []string     `json:"reasons"`
}

// SuggestTonight 用随机播放的同一套条件与均衡加权，不放回地抽 limit 部候选并附上事实理由。
// 非重温模式先抽未看且未播放过的作品，不足时才从其余候选补齐。
// 与随机播放共用候选边界（片库筛选、观看状态、仅收藏、时长上限、最近随机排除），
// 但只读：不启动播放、不写计数或事件。整个读取在维护闸门内、带调用方的 context。
func (s *VideoService) SuggestTonight(ctx context.Context, request RandomPlayRequest, limit int) ([]TonightSuggestion, error) {
	if limit < 0 || limit > DiscoverVideoCountMax {
		return nil, fmt.Errorf("推荐数量必须在 1–%d 之间", DiscoverVideoCountMax)
	}
	if limit == 0 {
		limit = tonightDefaultLimit
	}
	result := make([]TonightSuggestion, 0, limit)
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		pool, videos, err := s.sampleTonightVideosFrom(db, request, limit)
		if err != nil {
			return err
		}
		for _, video := range videos {
			result = append(result, TonightSuggestion{Video: video, Reasons: tonightWorkReasons(video, pool)})
		}
		return nil
	})
	return result, err
}

func sampleWeightedIDs(rows []videoScoreRow, playWeight float64, halfLifeDays int, now time.Time, count int) []uint {
	weights, totalWeight := randomSelectionWeights(rows, playWeight, halfLifeDays, now)
	indexes := weightedSampleWithoutReplacement(weights, totalWeight, count)
	ids := make([]uint, 0, len(indexes))
	for _, index := range indexes {
		ids = append(ids, rows[index].ID)
	}
	return ids
}

func (s *VideoService) sampleTonightVideosFrom(db *gorm.DB, request RandomPlayRequest, count int) (*randomCandidatePool, []models.Video, error) {
	pool, err := s.collectRandomCandidatesFrom(db, request)
	if err != nil {
		return nil, nil, err
	}
	if len(pool.rows) == 0 {
		return pool, []models.Video{}, nil
	}
	now := time.Now()
	var ids []uint
	if pool.request.WatchState == RandomWatchWatched {
		ids = sampleWeightedIDs(pool.rows, pool.playWeight, pool.halfLifeDays, now, count)
	} else {
		var fresh, fallback []videoScoreRow
		for _, row := range pool.rows {
			if !row.workWatched && !row.workPlayed {
				fresh = append(fresh, row)
			} else {
				fallback = append(fallback, row)
			}
		}
		ids = sampleWeightedIDs(fresh, pool.playWeight, pool.halfLifeDays, now, count)
		if len(ids) < count && len(fallback) > 0 {
			ids = append(ids, sampleWeightedIDs(fallback, pool.playWeight, pool.halfLifeDays, now, count-len(ids))...)
		}
	}
	videos, err := getVideosByIDsFrom(db, ids)
	if err != nil {
		return nil, nil, fmt.Errorf("查询随机取样结果失败: %w", err)
	}
	return pool, videos, nil
}

// tonightReasons 只引用真实字段：满足的条件、收藏、观看状态、已有的个人评分与播放次数。
func tonightReasons(video models.Video, request RandomPlayRequest) []string {
	reasons := []string{"符合当前片库筛选"}
	if request.MaxDurationSeconds > 0 {
		reasons = append(reasons, "整片时长符合本次时间预算")
	} else if video.Duration <= 0 {
		reasons = append(reasons, "时长未记录")
	}
	if video.IsFavorite {
		reasons = append(reasons, "已收藏")
	}
	if !video.IsWatched {
		reasons = append(reasons, "尚未标记已看")
	} else if request.WatchState == RandomWatchWatched {
		reasons = append(reasons, "看过，适合重温")
	}
	if video.PersonalRating != nil {
		reasons = append(reasons, fmt.Sprintf("个人评分 %.1f", *video.PersonalRating))
	}
	if plays := video.PlayCount + video.RandomPlayCount; plays == 0 {
		reasons = append(reasons, "还没播放过")
	} else {
		reasons = append(reasons, fmt.Sprintf("播放过 %d 次", plays))
	}
	return reasons
}

// tonightWorkReasons distinguishes the selected file's metadata from work-level viewing history.
func tonightWorkReasons(video models.Video, pool *randomCandidatePool) []string {
	for _, row := range pool.rows {
		if row.ID == video.ID {
			video.IsWatched = row.workWatched
			reasons := tonightReasons(video, pool.request)
			if row.feedbackFactor == 0.5 {
				reasons = append(reasons, "命中已选择的减少推荐标签，权重减半")
			}
			return reasons
		}
	}
	return tonightReasons(video, pool.request)
}
