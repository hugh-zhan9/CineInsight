package services

import (
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

func TestRandomWorksUseGroupHistoryAndEligibleRepresentative(t *testing.T) {
	setupVideoServiceTestDB(t)
	if err := database.DB.AutoMigrate(&models.RecommendationFeedback{}); err != nil {
		t.Fatal(err)
	}
	rows := []models.Video{
		{Name: "primary", Path: "/fixture/a", Directory: "/fixture", IsWatched: true, IsStale: true, PlayCount: 10},
		{Name: "alternate", Path: "/fixture/b", Directory: "/fixture", IsFavorite: true},
		{Name: "third", Path: "/fixture/c", Directory: "/fixture", IsFavorite: true},
	}
	for i := range rows {
		if err := database.DB.Create(&rows[i]).Error; err != nil {
			t.Fatal(err)
		}
	}
	group := models.VideoVersionGroup{Title: "work", Revision: 1}
	if err := database.DB.Create(&group).Error; err != nil {
		t.Fatal(err)
	}
	for i := range rows {
		if err := database.DB.Create(&models.VideoVersionMember{VideoID: rows[i].ID, GroupID: group.ID, Position: i + 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	svc := &VideoService{}
	pool, err := svc.collectRandomCandidatesFrom(database.DB, RandomPlayRequest{FavoritesOnly: true})
	if err != nil {
		t.Fatal(err)
	}
	if len(pool.rows) != 1 || pool.rows[0].ID != rows[1].ID {
		t.Fatalf("expected one work with first eligible version, got %+v", pool.rows)
	}
	if score := decayedPlayScore(pool.rows[0], pool.playWeight, pool.halfLifeDays, time.Now()); score != 20 {
		t.Fatalf("offline history lost: %v", score)
	}
	pool, err = svc.collectRandomCandidatesFrom(database.DB, RandomPlayRequest{WatchState: RandomWatchUnwatched})
	if err != nil || len(pool.rows) != 0 {
		t.Fatalf("watched offline member must exclude work: %+v %v", pool, err)
	}
	pool, err = svc.collectRandomCandidatesFrom(database.DB, RandomPlayRequest{ExcludeIDs: []uint{rows[0].ID}})
	if err != nil || len(pool.rows) != 0 {
		t.Fatalf("excluded version must exclude work: %+v %v", pool, err)
	}
	pool, err = svc.collectRandomCandidatesFrom(database.DB, RandomPlayRequest{WatchState: RandomWatchWatched, Filter: LibraryFilter{SmartView: LibraryViewUnwatched}})
	if err != nil || len(pool.rows) != 0 {
		t.Fatalf("contradictory hard conditions relaxed: %+v %v", pool, err)
	}
}

func TestRandomWorksUnwatchedExcludesInProgressAndVersionGroupProgress(t *testing.T) {
	setupVideoServiceTestDB(t)
	unwatchedSolo := models.Video{Name: "unwatched.mp4", Path: "/fixture/unwatched.mp4", Directory: "/fixture"}
	inProgressSolo := models.Video{Name: "in-progress.mp4", Path: "/fixture/in-progress.mp4", Directory: "/fixture", WatchPositionSeconds: 120}
	groupPrimary := models.Video{Name: "group-primary.mp4", Path: "/fixture/group-primary.mp4", Directory: "/fixture"}
	groupAlternate := models.Video{Name: "group-alt.mp4", Path: "/fixture/group-alt.mp4", Directory: "/fixture", IsStale: true, WatchPositionSeconds: 90}
	watchedGroupPrimary := models.Video{Name: "watched-group-primary.mp4", Path: "/fixture/watched-group-primary.mp4", Directory: "/fixture", IsWatched: true}
	watchedGroupAlt := models.Video{Name: "watched-group-alt.mp4", Path: "/fixture/watched-group-alt.mp4", Directory: "/fixture", WatchPositionSeconds: 60}
	for _, video := range []*models.Video{&unwatchedSolo, &inProgressSolo, &groupPrimary, &groupAlternate, &watchedGroupPrimary, &watchedGroupAlt} {
		if err := database.DB.Create(video).Error; err != nil {
			t.Fatal(err)
		}
	}
	inProgressGroup := models.VideoVersionGroup{Title: "in-progress-work", Revision: 1}
	watchedGroup := models.VideoVersionGroup{Title: "watched-work", Revision: 1}
	for _, g := range []*models.VideoVersionGroup{&inProgressGroup, &watchedGroup} {
		if err := database.DB.Create(g).Error; err != nil {
			t.Fatal(err)
		}
	}
	for _, member := range []models.VideoVersionMember{
		{VideoID: groupPrimary.ID, GroupID: inProgressGroup.ID, Position: 1},
		{VideoID: groupAlternate.ID, GroupID: inProgressGroup.ID, Position: 2},
		{VideoID: watchedGroupPrimary.ID, GroupID: watchedGroup.ID, Position: 1},
		{VideoID: watchedGroupAlt.ID, GroupID: watchedGroup.ID, Position: 2},
	} {
		if err := database.DB.Create(&member).Error; err != nil {
			t.Fatal(err)
		}
	}

	svc := &VideoService{}
	for _, req := range []RandomPlayRequest{
		{WatchState: RandomWatchUnwatched},
		{Filter: LibraryFilter{SmartView: LibraryViewUnwatched}},
	} {
		pool, err := svc.collectRandomCandidatesFrom(database.DB, req)
		if err != nil {
			t.Fatal(err)
		}
		if len(pool.rows) != 1 || pool.rows[0].ID != unwatchedSolo.ID {
			t.Fatalf("unwatched filter must exclude in-progress solo and group works, req=%+v got=%+v", req, pool.rows)
		}
	}

	allPool, err := svc.collectRandomCandidatesFrom(database.DB, RandomPlayRequest{})
	if err != nil {
		t.Fatal(err)
	}
	byID := map[uint]videoScoreRow{}
	for _, row := range allPool.rows {
		byID[row.ID] = row
	}
	if len(byID) != 4 {
		t.Fatalf("expected 4 works, got %+v", allPool.rows)
	}
	if byID[unwatchedSolo.ID].workWatched || byID[unwatchedSolo.ID].workInProgress {
		t.Fatalf("unwatchedSolo flags wrong: %+v", byID[unwatchedSolo.ID])
	}
	if byID[inProgressSolo.ID].workWatched || !byID[inProgressSolo.ID].workInProgress {
		t.Fatalf("inProgressSolo flags wrong: %+v", byID[inProgressSolo.ID])
	}
	if byID[groupPrimary.ID].workWatched || !byID[groupPrimary.ID].workInProgress {
		t.Fatalf("groupPrimary should inherit in-progress state from member: %+v", byID[groupPrimary.ID])
	}
	if !byID[watchedGroupPrimary.ID].workWatched || byID[watchedGroupPrimary.ID].workInProgress {
		t.Fatalf("watched takes precedence over progress in version group: %+v", byID[watchedGroupPrimary.ID])
	}
}

func TestRandomPlayAndPickPrioritizeUnwatchedAndFallback(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	stubSuccessfulPlaybackLaunch(t)
	useManualRandomCommitClock(t)

	makeVideo := func(name string, mutate func(*models.Video)) models.Video {
		t.Helper()
		path := root + "/" + name
		mustCreateFile(t, path)
		video := models.Video{Name: name, Path: path, Directory: root}
		if mutate != nil {
			mutate(&video)
		}
		if err := database.DB.Create(&video).Error; err != nil {
			t.Fatal(err)
		}
		return video
	}
	fresh := makeVideo("fresh.mp4", nil)
	unwatchedPlayed := makeVideo("unwatched-played.mp4", func(v *models.Video) { v.PlayCount = 3 })
	inProgress := makeVideo("in-progress.mp4", func(v *models.Video) { v.WatchPositionSeconds = 240 })
	watched := makeVideo("watched.mp4", func(v *models.Video) { v.IsWatched = true })

	svc := &VideoService{}

	// 1. PlayRandomVideoWithFilter: 优先 fresh，排除后选 unwatchedPlayed，全排除后才回退到已看/继续观看。
	for range 20 {
		res, err := svc.PlayRandomVideoWithFilter(RandomPlayRequest{})
		if err != nil || !res.DispatchSucceeded || res.Video == nil || res.Video.ID != fresh.ID {
			t.Fatalf("expected fresh video first, got %+v err=%v", res, err)
		}
		randomCommits.discard(res.RerollToken)
	}
	for range 20 {
		res, err := svc.PlayRandomVideoWithFilter(RandomPlayRequest{ExcludeIDs: []uint{fresh.ID}})
		if err != nil || !res.DispatchSucceeded || res.Video == nil || res.Video.ID != unwatchedPlayed.ID {
			t.Fatalf("expected unwatchedPlayed before fallback, got %+v err=%v", res, err)
		}
		randomCommits.discard(res.RerollToken)
	}
	fallbackSeen := map[uint]bool{}
	for range 30 {
		res, err := svc.PlayRandomVideoWithFilter(RandomPlayRequest{ExcludeIDs: []uint{fresh.ID, unwatchedPlayed.ID}})
		if err != nil || !res.DispatchSucceeded || res.Video == nil {
			t.Fatalf("expected fallback video, got %+v err=%v", res, err)
		}
		if res.Video.ID != inProgress.ID && res.Video.ID != watched.ID {
			t.Fatalf("unexpected fallback video id=%d", res.Video.ID)
		}
		fallbackSeen[res.Video.ID] = true
		randomCommits.discard(res.RerollToken)
	}
	if !fallbackSeen[inProgress.ID] || !fallbackSeen[watched.ID] {
		t.Fatalf("fallback should cover both inProgress and watched, got %+v", fallbackSeen)
	}

	// 2. PickRandomVideos: 批量抽样先放未看（fresh -> unwatchedPlayed），不足 count 时再从已看/继续观看补满。
	for range 20 {
		picked, err := svc.PickRandomVideos(RandomPlayRequest{}, 4)
		if err != nil || len(picked.Videos) != 4 {
			t.Fatalf("expected 4 picked videos, got %+v err=%v", picked, err)
		}
		if picked.Videos[0].ID != fresh.ID || picked.Videos[1].ID != unwatchedPlayed.ID {
			t.Fatalf("expected [fresh, unwatchedPlayed] first, got [%d, %d]", picked.Videos[0].ID, picked.Videos[1].ID)
		}
		tail := map[uint]bool{picked.Videos[2].ID: true, picked.Videos[3].ID: true}
		if !tail[inProgress.ID] || !tail[watched.ID] {
			t.Fatalf("expected fallback tail to contain inProgress and watched, got %+v", tail)
		}
	}
	for range 20 {
		picked, err := svc.PickRandomVideos(RandomPlayRequest{}, 2)
		if err != nil || len(picked.Videos) != 2 {
			t.Fatalf("expected 2 picked videos, got %+v err=%v", picked, err)
		}
		if picked.Videos[0].ID != fresh.ID || picked.Videos[1].ID != unwatchedPlayed.ID {
			t.Fatalf("count=2 should only draw unwatched tiers, got %+v", picked.Videos)
		}
	}
	pickedWatched, err := svc.PickRandomVideos(RandomPlayRequest{WatchState: RandomWatchWatched}, 4)
	if err != nil || len(pickedWatched.Videos) != 1 || pickedWatched.Videos[0].ID != watched.ID {
		t.Fatalf("watched-only pick should return only watched video, got %+v err=%v", pickedWatched, err)
	}

	// 3. PlayRandomVideo（全库随机）同样走未看优先。
	res, err := svc.PlayRandomVideo()
	if err != nil || !res.DispatchSucceeded || res.Video == nil || res.Video.ID != fresh.ID {
		t.Fatalf("PlayRandomVideo should prioritize fresh unwatched video, got %+v err=%v", res, err)
	}
}
