package services

import (
	"os"
	"path/filepath"
	"testing"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"

	"gorm.io/gorm"
)

func TestSearchSubtitleMatchesFindsVideoBySegmentText(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()
	videoPath := filepath.Join(root, "movie.mp4")
	srtPath := filepath.Join(root, "movie.srt")

	if err := os.WriteFile(videoPath, []byte("fake-video"), 0644); err != nil {
		t.Fatalf("写入视频文件失败: %v", err)
	}
	if err := os.WriteFile(srtPath, []byte("1\n00:00:01,000 --> 00:00:03,000\nhello world\n"), 0644); err != nil {
		t.Fatalf("写入字幕文件失败: %v", err)
	}

	video := models.Video{Name: "movie.mp4", Path: videoPath, Directory: root, Size: 10}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}

	// D-PC23（MEDIA-14）：搜索不再在调用线程里全库同步，先显式同步一轮。
	syncSubtitleIndexForTest(t)
	svc := &SubtitleSearchService{}
	matches, err := svc.SearchSubtitleMatches("world", 10)
	if err != nil {
		t.Fatalf("搜索字幕失败: %v", err)
	}

	if len(matches) != 1 {
		t.Fatalf("期望 1 条命中，实际 %d", len(matches))
	}
	if matches[0].Video.ID != video.ID {
		t.Fatalf("命中视频错误: got=%d want=%d", matches[0].Video.ID, video.ID)
	}
	if matches[0].Segment.Text != "hello world" {
		t.Fatalf("命中字幕文本错误: %q", matches[0].Segment.Text)
	}

	var indexedCount int64
	if err := database.DB.Model(&models.SubtitleSegment{}).Where("video_id = ?", video.ID).Count(&indexedCount).Error; err != nil {
		t.Fatalf("统计字幕索引失败: %v", err)
	}
	if indexedCount != 1 {
		t.Fatalf("期望同步后建立 1 条字幕索引，实际 %d", indexedCount)
	}
}

func TestSearchSubtitleMatchesSkipsVideosWithoutSRT(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()
	videoPath := filepath.Join(root, "nosub.mp4")

	if err := os.WriteFile(videoPath, []byte("fake-video"), 0644); err != nil {
		t.Fatalf("写入视频文件失败: %v", err)
	}

	video := models.Video{Name: "nosub.mp4", Path: videoPath, Directory: root, Size: 10}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}

	svc := &SubtitleSearchService{}
	matches, err := svc.SearchSubtitleMatches("missing", 10)
	if err != nil {
		t.Fatalf("搜索字幕失败: %v", err)
	}
	if len(matches) != 0 {
		t.Fatalf("期望 0 条命中，实际 %d", len(matches))
	}
}

func TestSearchSubtitleMatchesLimitsByUniqueVideos(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()

	videoAPath := filepath.Join(root, "a.mp4")
	videoASrt := filepath.Join(root, "a.srt")
	videoBPath := filepath.Join(root, "b.mp4")
	videoBSrt := filepath.Join(root, "b.srt")

	if err := os.WriteFile(videoAPath, []byte("fake-video-a"), 0644); err != nil {
		t.Fatalf("写入视频A失败: %v", err)
	}
	if err := os.WriteFile(videoASrt, []byte("1\n00:00:01,000 --> 00:00:02,000\nhello world\n\n2\n00:00:03,000 --> 00:00:04,000\nworld again\n"), 0644); err != nil {
		t.Fatalf("写入字幕A失败: %v", err)
	}
	if err := os.WriteFile(videoBPath, []byte("fake-video-b"), 0644); err != nil {
		t.Fatalf("写入视频B失败: %v", err)
	}
	if err := os.WriteFile(videoBSrt, []byte("1\n00:00:01,000 --> 00:00:02,000\nworld in b\n"), 0644); err != nil {
		t.Fatalf("写入字幕B失败: %v", err)
	}

	videoA := models.Video{Name: "a.mp4", Path: videoAPath, Directory: root, Size: 10}
	videoB := models.Video{Name: "b.mp4", Path: videoBPath, Directory: root, Size: 11}
	if err := database.DB.Create(&videoA).Error; err != nil {
		t.Fatalf("创建视频A失败: %v", err)
	}
	if err := database.DB.Create(&videoB).Error; err != nil {
		t.Fatalf("创建视频B失败: %v", err)
	}

	// D-PC23（MEDIA-14）：搜索不再在调用线程里全库同步，先显式同步一轮。
	syncSubtitleIndexForTest(t)
	svc := &SubtitleSearchService{}
	matches, err := svc.SearchSubtitleMatches("world", 2)
	if err != nil {
		t.Fatalf("搜索字幕失败: %v", err)
	}

	if len(matches) != 2 {
		t.Fatalf("期望返回 2 个视频级命中，实际 %d", len(matches))
	}
	if matches[0].Video.ID == matches[1].Video.ID {
		t.Fatalf("期望返回不同视频，实际重复返回同一视频: %d", matches[0].Video.ID)
	}
}

func TestSearchSubtitleMatchesWithFiltersAppliesTagAndMediaBounds(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()

	tag := models.Tag{Name: "舞台", Color: "#60a5fa"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatalf("创建标签失败: %v", err)
	}

	stagePath := filepath.Join(root, "stage.mp4")
	stageSRT := filepath.Join(root, "stage.srt")
	plainPath := filepath.Join(root, "plain.mp4")
	plainSRT := filepath.Join(root, "plain.srt")
	for path, content := range map[string]string{
		stagePath: "fake-video-stage",
		plainPath: "fake-video-plain",
		stageSRT:  "1\n00:00:01,000 --> 00:00:02,000\nneedle phrase on stage\n",
		plainSRT:  "1\n00:00:01,000 --> 00:00:02,000\nneedle phrase elsewhere\n",
	} {
		if err := os.WriteFile(path, []byte(content), 0644); err != nil {
			t.Fatalf("写入测试文件失败 %s: %v", path, err)
		}
	}

	stageVideo := models.Video{Name: "stage.mp4", Path: stagePath, Directory: root, Size: 400, Height: 1080}
	plainVideo := models.Video{Name: "plain.mp4", Path: plainPath, Directory: root, Size: 40, Height: 360}
	if err := database.DB.Create(&stageVideo).Error; err != nil {
		t.Fatalf("创建舞台视频失败: %v", err)
	}
	if err := database.DB.Create(&plainVideo).Error; err != nil {
		t.Fatalf("创建普通视频失败: %v", err)
	}
	if err := database.DB.Model(&stageVideo).Association("Tags").Append(&tag); err != nil {
		t.Fatalf("绑定标签失败: %v", err)
	}

	// D-PC23（MEDIA-14）：搜索不再在调用线程里全库同步，先显式同步一轮。
	syncSubtitleIndexForTest(t)
	matches, err := (&SubtitleSearchService{}).SearchSubtitleMatchesWithFilters("needle phrase", SubtitleSearchFilters{
		TagIDs:    []uint{tag.ID},
		MinSize:   100,
		MinHeight: 720,
		Limit:     10,
	})
	if err != nil {
		t.Fatalf("带过滤搜索字幕失败: %v", err)
	}
	if len(matches) != 1 {
		t.Fatalf("期望只命中 1 条，实际 %d", len(matches))
	}
	if matches[0].Video.ID != stageVideo.ID {
		t.Fatalf("过滤后命中视频错误 got=%d want=%d", matches[0].Video.ID, stageVideo.ID)
	}
}

func TestSearchSubtitleMatchesWithFiltersIgnoresZeroTagIDs(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()
	videoPath := filepath.Join(root, "zero-tag.mp4")
	srtPath := filepath.Join(root, "zero-tag.srt")
	if err := os.WriteFile(videoPath, []byte("fake-video"), 0644); err != nil {
		t.Fatalf("写入视频文件失败: %v", err)
	}
	if err := os.WriteFile(srtPath, []byte("1\n00:00:01,000 --> 00:00:02,000\nzero tag needle\n"), 0644); err != nil {
		t.Fatalf("写入字幕文件失败: %v", err)
	}
	video := models.Video{Name: "zero-tag.mp4", Path: videoPath, Directory: root, Size: 10}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}

	// D-PC23（MEDIA-14）：搜索不再在调用线程里全库同步，先显式同步一轮。
	syncSubtitleIndexForTest(t)
	matches, err := (&SubtitleSearchService{}).SearchSubtitleMatchesWithFilters("zero tag needle", SubtitleSearchFilters{
		TagIDs: []uint{0, 0},
		Limit:  10,
	})
	if err != nil {
		t.Fatalf("零标签 ID 搜索失败: %v", err)
	}
	if len(matches) != 1 || matches[0].Video.ID != video.ID {
		t.Fatalf("零标签 ID 应被忽略，实际 matches=%#v", matches)
	}
}

func TestSearchSubtitleMatchesRefreshesStaleIndex(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()
	videoPath := filepath.Join(root, "movie.mp4")
	srtPath := filepath.Join(root, "movie.srt")

	if err := os.WriteFile(videoPath, []byte("fake-video"), 0644); err != nil {
		t.Fatalf("写入视频文件失败: %v", err)
	}
	if err := os.WriteFile(srtPath, []byte("1\n00:00:01,000 --> 00:00:03,000\nold keyword\n"), 0644); err != nil {
		t.Fatalf("写入字幕文件失败: %v", err)
	}

	video := models.Video{Name: "movie.mp4", Path: videoPath, Directory: root, Size: 10}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}

	// D-PC23（MEDIA-14）：搜索不再在调用线程里全库同步，先显式同步一轮。
	syncSubtitleIndexForTest(t)
	svc := &SubtitleSearchService{}
	if matches, err := svc.SearchSubtitleMatches("old", 10); err != nil || len(matches) != 1 {
		t.Fatalf("首次搜索失败 matches=%d err=%v", len(matches), err)
	}

	if err := os.WriteFile(srtPath, []byte("1\n00:00:02,000 --> 00:00:04,000\nnew keyword\n"), 0644); err != nil {
		t.Fatalf("改写字幕文件失败: %v", err)
	}

	// 10 分钟节流内不做全库同步，但命中的视频字幕改过会就地重建：旧词命中过期索引、刷新后不再命中。
	if matches, err := svc.SearchSubtitleMatches("old", 10); err != nil || len(matches) != 0 {
		t.Fatalf("命中过期索引应就地刷新，旧词不再命中 matches=%d err=%v", len(matches), err)
	}
	matches, err := svc.SearchSubtitleMatches("new", 10)
	if err != nil {
		t.Fatalf("刷新后搜索失败: %v", err)
	}
	if len(matches) != 1 {
		t.Fatalf("期望刷新后命中新字幕，实际 %d", len(matches))
	}
	if matches[0].Segment.Text != "new keyword" {
		t.Fatalf("期望命中新字幕文本，实际 %q", matches[0].Segment.Text)
	}
}

func setupSubtitleSearchTestDB(t *testing.T) {
	t.Helper()
	db := dbtest.Open(t)
	database.DB = db
}

func TestSubtitleIndexSyncSkipsUnchangedMissingSRTWrites(t *testing.T) {
	setupSubtitleSearchTestDB(t)
	root := t.TempDir()
	videos := []models.Video{
		{Name: "movie.mp4", Path: filepath.Join(root, "movie.mp4"), Directory: root},
		{Name: "other.mp4", Path: filepath.Join(root, "other.mp4"), Directory: root},
	}
	db := database.DB
	if err := db.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	svc := &SubtitleSearchService{}
	syncNow := func() {
		t.Helper()
		if _, err := svc.SyncSubtitleIndexNow(); err != nil {
			t.Fatal(err)
		}
		waitSubtitleIndexSyncIdle(t)
		if status := svc.GetSubtitleIndexSyncStatus(); status.Error != "" || status.Checked != len(videos) {
			t.Fatalf("unexpected sync status: %+v", status)
		}
	}
	syncNow()

	writes := 0
	countWrite := func(tx *gorm.DB) {
		if tx.Statement.Table == "subtitle_index_states" || tx.Statement.Table == "subtitle_segments" {
			writes++
		}
	}
	for _, err := range []error{
		db.Callback().Create().Before("gorm:create").Register("test:subtitle_writes", countWrite),
		db.Callback().Update().Before("gorm:update").Register("test:subtitle_writes", countWrite),
		db.Callback().Delete().Before("gorm:delete").Register("test:subtitle_writes", countWrite),
	} {
		if err != nil {
			t.Fatal(err)
		}
	}
	syncNow()
	if writes != 0 {
		t.Fatalf("repeated sync performed %d subtitle writes, want 0", writes)
	}

	srt := filepath.Join(root, "movie.srt")
	ass := filepath.Join(root, "movie.en.ass")
	if err := os.WriteFile(srt, []byte("1\n00:00:01,000 --> 00:00:02,000\nnew subtitle\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(ass, []byte("[Script Info]\n"), 0644); err != nil {
		t.Fatal(err)
	}
	syncNow()
	var state models.SubtitleIndexState
	if err := db.First(&state, "video_id = ?", videos[0].ID).Error; err != nil {
		t.Fatal(err)
	}
	if state.SegmentCount != 1 || !state.HasSidecar {
		t.Fatalf("added SRT and ASS were not indexed: %+v", state)
	}

	for _, path := range []string{srt, ass} {
		if err := os.Remove(path); err != nil {
			t.Fatal(err)
		}
	}
	syncNow()
	if err := db.First(&state, state.ID).Error; err != nil {
		t.Fatal(err)
	}
	var segments int64
	if err := db.Model(&models.SubtitleSegment{}).Where("video_id = ?", videos[0].ID).Count(&segments).Error; err != nil {
		t.Fatal(err)
	}
	if state.SegmentCount != 0 || state.HasSidecar || segments != 0 {
		t.Fatalf("removed SRT and ASS were not cleared: state=%+v segments=%d", state, segments)
	}
}
