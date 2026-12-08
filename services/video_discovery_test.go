package services

import (
	"context"
	"errors"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

func TestTonightBudgetScopeAndReadOnly(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	if err := database.DB.Create(&models.ScanDirectory{Path: root}).Error; err != nil {
		t.Fatal(err)
	}
	tag := models.Tag{Name: "目标"}
	person := models.Person{DisplayName: "人物"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&person).Error; err != nil {
		t.Fatal(err)
	}
	var eligible models.Video
	for i, spec := range []struct {
		name                              string
		duration                          float64
		outside, stale, watched, untagged bool
	}{
		{name: "boundary", duration: 5400}, {name: "too-long", duration: 5401}, {name: "unknown"},
		{name: "outside", duration: 20, outside: true}, {name: "stale", duration: 20, stale: true},
		{name: "watched", duration: 20, watched: true}, {name: "untagged", duration: 20, untagged: true},
	} {
		dir := root
		if spec.outside {
			dir = t.TempDir()
		}
		video := models.Video{Name: spec.name, Path: filepath.Join(dir, spec.name+".mp4"), Directory: dir, Duration: spec.duration, IsStale: spec.stale, IsWatched: spec.watched, IsFavorite: true, PlayCount: 4, RandomPlayCount: 2}
		if !spec.untagged {
			video.Tags = []models.Tag{tag}
		}
		if err := database.DB.Create(&video).Error; err != nil {
			t.Fatal(err)
		}
		if err := database.DB.Create(&models.VideoPerson{VideoID: video.ID, PersonID: person.ID}).Error; err != nil {
			t.Fatal(err)
		}
		if i == 0 {
			eligible = video
		}
	}
	request := RandomPlayRequest{Filter: LibraryFilter{TagIDs: []uint{tag.ID}, PersonIDs: []uint{person.ID}}, MaxDurationSeconds: 5400, WatchState: RandomWatchUnwatched, FavoritesOnly: true}
	got, err := (&VideoService{}).SuggestTonight(context.Background(), request, 0)
	if err != nil || len(got) != 1 || got[0].Video.ID != eligible.ID {
		t.Fatalf("unexpected suggestions: %+v, %v", got, err)
	}
	if len(got[0].Video.Tags) != 1 || !strings.Contains(strings.Join(got[0].Reasons, " "), "时间预算") {
		t.Fatalf("missing tags/reasons: %+v", got[0])
	}
	var current models.Video
	if err := database.DB.First(&current, eligible.ID).Error; err != nil {
		t.Fatal(err)
	}
	var events int64
	if err := database.DB.Model(&models.PlayEvent{}).Count(&events).Error; err != nil {
		t.Fatal(err)
	}
	if current.PlayCount != 4 || current.RandomPlayCount != 2 || events != 0 {
		t.Fatalf("recommendation wrote playback history: %+v events=%d", current, events)
	}
	request.ExcludeIDs = []uint{eligible.ID}
	got, err = (&VideoService{}).SuggestTonight(context.Background(), request, 0)
	if err != nil || len(got) != 0 {
		t.Fatalf("recent random exclusion relaxed: %+v %v", got, err)
	}
	request.ExcludeIDs = nil
	request.Filter.TagIDs = []uint{999999}
	got, err = (&VideoService{}).SuggestTonight(context.Background(), request, 0)
	if err != nil || len(got) != 0 {
		t.Fatalf("empty filter relaxed: %+v %v", got, err)
	}
}

func TestTonightDrawsWithoutRepeatsAndKeepsUnknownDurationHonest(t *testing.T) {
	setupVideoServiceTestDB(t)
	rating := 8.5
	rows := []models.Video{
		{Name: "unrated", Path: "/fixture/a", Directory: "/fixture", Duration: 10},
		{Name: "rated", Path: "/fixture/b", Directory: "/fixture", Duration: 10, PersonalRating: &rating, PlayCount: 2, RandomPlayCount: 1},
		{Name: "favorite-watched", Path: "/fixture/c", Directory: "/fixture", Duration: 10, IsFavorite: true, IsWatched: true},
		{Name: "favorite-unwatched-unknown", Path: "/fixture/d", Directory: "/fixture", IsFavorite: true},
	}
	for i := range rows {
		if err := database.DB.Create(&rows[i]).Error; err != nil {
			t.Fatal(err)
		}
	}
	got, err := (&VideoService{}).SuggestTonight(context.Background(), RandomPlayRequest{}, 0)
	if err != nil || len(got) != 4 {
		t.Fatalf("suggestions: %+v %v", got, err)
	}
	seen := map[uint]bool{}
	for _, item := range got {
		if seen[item.Video.ID] {
			t.Fatalf("duplicate candidate %d", item.Video.ID)
		}
		seen[item.Video.ID] = true
		reasons := strings.Join(item.Reasons, " ")
		switch item.Video.ID {
		case rows[3].ID:
			if !strings.Contains(reasons, "时长未记录") {
				t.Fatalf("unknown duration disguised: %v", item.Reasons)
			}
		case rows[1].ID:
			if !strings.Contains(reasons, "个人评分 8.5") || !strings.Contains(reasons, "播放过 3 次") {
				t.Fatalf("rating/play facts: %v", item.Reasons)
			}
		case rows[0].ID:
			if strings.Contains(reasons, "评分") || !strings.Contains(reasons, "还没播放过") {
				t.Fatalf("unrated must not report a rating: %v", item.Reasons)
			}
		}
	}
	got, err = (&VideoService{}).SuggestTonight(context.Background(), RandomPlayRequest{MaxDurationSeconds: 10}, 1)
	if err != nil || len(got) != 1 || got[0].Video.ID == rows[3].ID {
		t.Fatalf("budget/limit: %+v %v", got, err)
	}
}

func TestTonightPrefersUnplayedAndUnwatchedUntilRoundExhausted(t *testing.T) {
	setupVideoServiceTestDB(t)
	now := time.Now()
	rows := []models.Video{
		{Name: "fresh-1"}, {Name: "fresh-2"}, {Name: "fresh-3"},
		{Name: "watched", IsWatched: true},
		{Name: "played", PlayCount: 1},
		{Name: "random-played", RandomPlayCount: 1},
		{Name: "last-played", LastPlayedAt: &now},
		{Name: "progress", WatchPositionSeconds: 12},
		{Name: "event-only"},
	}
	for i := range rows {
		rows[i].Directory = "/fixture"
		rows[i].Path = filepath.Join(rows[i].Directory, rows[i].Name+".mp4")
	}
	if err := database.DB.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&models.PlayEvent{VideoID: rows[8].ID, PlayedAt: now, Source: "inline_view"}).Error; err != nil {
		t.Fatal(err)
	}
	freshIDs := []uint{rows[0].ID, rows[1].ID, rows[2].ID}
	ctx := context.Background()
	svc := &VideoService{}
	for _, tc := range []struct {
		name        string
		request     RandomPlayRequest
		fresh, runs int
	}{
		{name: "fresh only", request: RandomPlayRequest{}, fresh: 3, runs: 30},
		{name: "fresh before fallback", request: RandomPlayRequest{ExcludeIDs: freshIDs[:2]}, fresh: 1, runs: 1},
		{name: "fallback only", request: RandomPlayRequest{ExcludeIDs: freshIDs}, runs: 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			for range tc.runs {
				got, err := svc.SuggestTonight(ctx, tc.request, 3)
				if err != nil || len(got) != 3 {
					t.Fatalf("expected three suggestions, got %+v, %v", got, err)
				}
				seen := map[uint]bool{}
				for i, item := range got {
					id := item.Video.ID
					if seen[id] || slices.Contains(tc.request.ExcludeIDs, id) || slices.Contains(freshIDs, id) != (i < tc.fresh) {
						t.Fatalf("unexpected suggestion at position %d: %s (%d)", i, item.Video.Name, id)
					}
					seen[id] = true
				}
			}
		})
	}
}

func TestTonightExcludesPlayedVersionGroupFromFreshTier(t *testing.T) {
	setupVideoServiceTestDB(t)
	rows := []models.Video{
		{Name: "primary", Path: "/fixture/primary", Directory: "/fixture"},
		{Name: "alternate", Path: "/fixture/alternate", Directory: "/fixture"},
		{Name: "untouched", Path: "/fixture/untouched", Directory: "/fixture"},
	}
	if err := database.DB.Create(&rows).Error; err != nil {
		t.Fatal(err)
	}
	group := models.VideoVersionGroup{Title: "work", Revision: 1}
	if err := database.DB.Create(&group).Error; err != nil {
		t.Fatal(err)
	}
	members := []models.VideoVersionMember{
		{VideoID: rows[0].ID, GroupID: group.ID, Position: 1},
		{VideoID: rows[1].ID, GroupID: group.ID, Position: 2},
	}
	if err := database.DB.Create(&members).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&models.PlayEvent{VideoID: rows[1].ID, PlayedAt: time.Now(), Source: "inline_view"}).Error; err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	svc := &VideoService{}
	for range 30 {
		got, err := svc.SuggestTonight(ctx, RandomPlayRequest{}, 1)
		if err != nil || len(got) != 1 || got[0].Video.ID != rows[2].ID {
			t.Fatalf("expected only the untouched standalone video, got %+v, %v", got, err)
		}
	}
}

// 同属回退候选时仍用均衡加权：播放越少越容易被抽到。
func TestTonightFavorsLessPlayedVideos(t *testing.T) {
	setupVideoServiceTestDB(t)
	fresh := models.Video{Name: "fresh", Path: "/fixture/fresh", Directory: "/fixture", Duration: 10, PlayCount: 1}
	worn := models.Video{Name: "worn", Path: "/fixture/worn", Directory: "/fixture", Duration: 10, PlayCount: 50, IsFavorite: true}
	for _, video := range []*models.Video{&fresh, &worn} {
		if err := database.DB.Create(video).Error; err != nil {
			t.Fatal(err)
		}
	}
	freshFirst := 0
	for range 200 {
		got, err := (&VideoService{}).SuggestTonight(context.Background(), RandomPlayRequest{}, 1)
		if err != nil || len(got) != 1 {
			t.Fatalf("draw: %+v %v", got, err)
		}
		if got[0].Video.ID == fresh.ID {
			freshFirst++
		}
	}
	// 权重约 34:1，期望约 194 次；等概率或「收藏优先」排序都会远低于下限。
	if freshFirst < 170 {
		t.Fatalf("less-played video drawn only %d/200 times", freshFirst)
	}
}

func TestTonightRejectsInvalidAndCancelledRequests(t *testing.T) {
	setupVideoServiceTestDB(t)
	for _, request := range []RandomPlayRequest{{MaxDurationSeconds: -1}, {MaxDurationSeconds: 86401}, {WatchState: "later"}, {Filter: LibraryFilter{SearchMode: "semantic"}}} {
		if _, err := (&VideoService{}).SuggestTonight(context.Background(), request, 0); err == nil {
			t.Fatalf("accepted invalid %+v", request)
		}
	}
	for _, limit := range []int{-1, DiscoverVideoCountMax + 1} {
		if _, err := (&VideoService{}).SuggestTonight(context.Background(), RandomPlayRequest{}, limit); err == nil {
			t.Fatalf("accepted invalid limit %d", limit)
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := (&VideoService{}).SuggestTonight(ctx, RandomPlayRequest{}, 0); !errors.Is(err, context.Canceled) {
		t.Fatalf("cancelled read: %v", err)
	}
}

func TestTonightScopeReadUsesCallerDeadline(t *testing.T) {
	setupVideoServiceTestDB(t)
	pool, err := database.DB.DB()
	if err != nil {
		t.Fatal(err)
	}
	pool.SetMaxOpenConns(1)
	held, err := pool.Conn(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	defer held.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Millisecond)
	defer cancel()
	done := make(chan error, 1)
	go func() { _, err := (&VideoService{}).SuggestTonight(ctx, RandomPlayRequest{}, 0); done <- err }()
	select {
	case err := <-done:
		if !errors.Is(err, context.DeadlineExceeded) {
			t.Fatalf("deadline: %v", err)
		}
	case <-time.After(time.Second):
		_ = held.Close()
		<-done
		t.Fatal("scope lookup waited without the caller deadline")
	}
}

func TestTonightWatchedOnlyForRewatching(t *testing.T) {
	setupVideoServiceTestDB(t)
	rows := []models.Video{
		{Name: "watched", Path: "/fixture/w", Directory: "/fixture", Duration: 10, IsWatched: true},
		{Name: "unwatched", Path: "/fixture/u", Directory: "/fixture", Duration: 10},
	}
	for i := range rows {
		if err := database.DB.Create(&rows[i]).Error; err != nil {
			t.Fatal(err)
		}
	}
	got, err := (&VideoService{}).SuggestTonight(context.Background(), RandomPlayRequest{WatchState: RandomWatchWatched}, 0)
	if err != nil || len(got) != 1 || got[0].Video.ID != rows[0].ID {
		t.Fatalf("watched state should keep only watched videos: %+v %v", got, err)
	}
	if !strings.Contains(strings.Join(got[0].Reasons, " "), "看过，适合重温") {
		t.Fatalf("missing rewatch reason: %+v", got[0].Reasons)
	}
	got, err = (&VideoService{}).SuggestTonight(context.Background(), RandomPlayRequest{WatchState: RandomWatchUnwatched}, 0)
	if err != nil || len(got) != 1 || got[0].Video.ID != rows[1].ID {
		t.Fatalf("unwatched state should filter out watched videos: %+v %v", got, err)
	}
}

func TestTonightThreeTierPriorityAndInProgressReasons(t *testing.T) {
	setupVideoServiceTestDB(t)
	fresh := models.Video{Name: "fresh.mp4", Path: "/fixture/fresh.mp4", Directory: "/fixture", Duration: 10}
	unwatchedPlayed := models.Video{Name: "unwatched-played.mp4", Path: "/fixture/unwatched-played.mp4", Directory: "/fixture", Duration: 10, PlayCount: 2}
	inProgress := models.Video{Name: "in-progress.mp4", Path: "/fixture/in-progress.mp4", Directory: "/fixture", Duration: 10, WatchPositionSeconds: 4}
	watched := models.Video{Name: "watched.mp4", Path: "/fixture/watched.mp4", Directory: "/fixture", Duration: 10, IsWatched: true}
	groupPrimary := models.Video{Name: "group-primary.mp4", Path: "/fixture/group-primary.mp4", Directory: "/fixture", Duration: 10}
	groupAlt := models.Video{Name: "group-alt.mp4", Path: "/fixture/group-alt.mp4", Directory: "/fixture", Duration: 10, WatchPositionSeconds: 5}
	for _, video := range []*models.Video{&fresh, &unwatchedPlayed, &inProgress, &watched, &groupPrimary, &groupAlt} {
		if err := database.DB.Create(video).Error; err != nil {
			t.Fatal(err)
		}
	}
	group := models.VideoVersionGroup{Title: "work-in-progress", Revision: 1}
	if err := database.DB.Create(&group).Error; err != nil {
		t.Fatal(err)
	}
	for _, member := range []models.VideoVersionMember{
		{VideoID: groupPrimary.ID, GroupID: group.ID, Position: 1},
		{VideoID: groupAlt.ID, GroupID: group.ID, Position: 2},
	} {
		if err := database.DB.Create(&member).Error; err != nil {
			t.Fatal(err)
		}
	}

	svc := &VideoService{}
	ctx := context.Background()
	for range 20 {
		got, err := svc.SuggestTonight(ctx, RandomPlayRequest{}, 5)
		if err != nil || len(got) != 5 {
			t.Fatalf("expected 5 suggestions, got %+v err=%v", got, err)
		}
		if got[0].Video.ID != fresh.ID || got[1].Video.ID != unwatchedPlayed.ID {
			t.Fatalf("expected fresh then unwatchedPlayed first, got %d, %d", got[0].Video.ID, got[1].Video.ID)
		}
		for _, item := range got {
			reasons := strings.Join(item.Reasons, " ")
			switch item.Video.ID {
			case fresh.ID, unwatchedPlayed.ID:
				if !strings.Contains(reasons, "尚未标记已看") || strings.Contains(reasons, "正在继续观看") {
					t.Fatalf("unwatched reasons mismatch for %s: %v", item.Video.Name, item.Reasons)
				}
			case inProgress.ID, groupPrimary.ID:
				if !strings.Contains(reasons, "正在继续观看") || strings.Contains(reasons, "尚未标记已看") {
					t.Fatalf("in-progress reasons mismatch for %s: %v", item.Video.Name, item.Reasons)
				}
			case watched.ID:
				if strings.Contains(reasons, "正在继续观看") || strings.Contains(reasons, "尚未标记已看") {
					t.Fatalf("watched reasons mismatch: %v", item.Reasons)
				}
			default:
				t.Fatalf("unexpected video %d", item.Video.ID)
			}
		}
	}

	unwatchedOnly, err := svc.SuggestTonight(ctx, RandomPlayRequest{WatchState: RandomWatchUnwatched}, 10)
	if err != nil || len(unwatchedOnly) != 2 {
		t.Fatalf("unwatched mode should exclude watched and in-progress works: %+v err=%v", unwatchedOnly, err)
	}
	if unwatchedOnly[0].Video.ID != fresh.ID || unwatchedOnly[1].Video.ID != unwatchedPlayed.ID {
		t.Fatalf("unwatched mode ordering mismatch: %+v", unwatchedOnly)
	}
}
