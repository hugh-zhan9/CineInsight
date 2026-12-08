package mobile

import (
	"context"
	"errors"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"gorm.io/gorm"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func TestShortFeedImageViewAppendsDedupedViewEvent(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	svc := NewShortFeedService(&services.VideoService{})
	svc.SetImageThumbnailService(services.NewImageThumbnailService(t.TempDir()))
	img := createShortFeedImage(t, root, "feed.jpg", "jpg", false)
	clock := time.Date(2026, 10, 11, 20, 0, 0, 0, time.Local)
	svc.now = func() time.Time { return clock }
	for _, offset := range []time.Duration{0, 10 * time.Minute, 31 * time.Minute} {
		clock = time.Date(2026, 10, 11, 20, 0, 0, 0, time.Local).Add(offset)
		if _, err := svc.RecordPlayback(imageRef(img.ID)); err != nil {
			t.Fatalf("手机端记录图片浏览失败: %v", err)
		}
	}
	var interaction models.ShortFeedImageInteraction
	if err := database.DB.Where("image_id = ?", img.ID).First(&interaction).Error; err != nil {
		t.Fatal(err)
	}
	if interaction.ViewCount != 3 {
		t.Fatalf("互动表浏览次数应保持每次递增，实际 %d", interaction.ViewCount)
	}
	var events []models.ImageViewEvent
	if err := database.DB.Where("image_id = ?", img.ID).Order("viewed_at ASC").Find(&events).Error; err != nil {
		t.Fatal(err)
	}
	if len(events) != 2 || events[0].Source != models.ImageViewSourceMobileFeed {
		t.Fatalf("应记 2 条 mobile_feed 事件（第二次落在 30 分钟内）: %+v", events)
	}
	var reloaded models.Image
	if err := database.DB.First(&reloaded, img.ID).Error; err != nil || reloaded.ViewCount != 2 {
		t.Fatalf("images.view_count 应与事件一致: %d %v", reloaded.ViewCount, err)
	}
}

func TestShortFeedRecordPlaybackWritesMobileFeedEvent(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	video := createShortFeedVideo(t, root, "feed.mp4", 120, false)

	if _, err := NewShortFeedService(&services.VideoService{}).RecordPlayback(videoRef(video.ID)); err != nil {
		t.Fatalf("记录手机端播放失败: %v", err)
	}

	var events []models.PlayEvent
	if err := database.DB.Order("id ASC").Find(&events).Error; err != nil {
		t.Fatalf("读取播放事件失败: %v", err)
	}
	if len(events) != 1 || events[0].VideoID != video.ID || events[0].Source != models.PlayEventSourceMobileFeed {
		t.Fatalf("手机端播放事件错误: %+v", events)
	}
	var current models.Video
	if err := database.DB.First(&current, video.ID).Error; err != nil {
		t.Fatalf("读取视频失败: %v", err)
	}
	if current.RandomPlayCount != 1 {
		t.Fatalf("手机端计数未同步: %+v", current)
	}
}

func TestMapTileRouteIsAbsentFromAuthenticatedLANServers(t *testing.T) {
	svc, handler, server := newShortFeedAccessFixture(t)
	if err := svc.SetShortFeedEnabled(true); err != nil {
		t.Fatal(err)
	}
	for _, route := range server.routes() {
		if strings.Contains(route.pattern, "map-tile") {
			t.Fatal("map route registered on phone server")
		}
	}
	request := shortFeedRequest("GET", "/preview/map-tile/osm/0/0/0.png?generation=x", "", "192.168.1.2:1234")
	out := httptest.NewRecorder()
	handler.ServeHTTP(out, request)
	if out.Header().Get("Content-Type") == "image/png" {
		t.Fatal("phone exposed desktop tile data")
	}
}

func TestMobileWhitelistUnaffectedByDesktopDirectPlay(t *testing.T) {
	mov := models.Video{Path: "/v/a.mov"}
	eac3 := services.PlaybackProxySnapshot{FormatName: "mov,mp4,m4a,3gp,3g2,mj2", HasVideo: true, VideoCodec: "h264", HasAudio: true, AudioCodec: "eac3"}
	if mimeType, ok := mobileInlineMIME(mov, &eac3); ok {
		t.Fatalf("手机端不该因桌面判定而认 eac3: %s", mimeType)
	}
	mp4 := models.Video{Path: "/v/b.mp4"}
	mpeg4 := services.PlaybackProxySnapshot{FormatName: "mov,mp4,m4a,3gp,3g2,mj2", HasVideo: true, VideoCodec: "mpeg4", HasAudio: true, AudioCodec: "aac"}
	if mimeType, ok := mobileInlineMIME(mp4, &mpeg4); !ok || mimeType != "video/mp4" {
		t.Fatalf("手机端仍按扩展名白名单直连 mp4: %s ok=%t", mimeType, ok)
	}
}

func TestViewingDiaryMobileRollbackAndSessionDedup(t *testing.T) {
	video, _ := notesFixture(t)
	fail := errors.New("diary write failed")
	if err := database.DB.Callback().Create().Before("gorm:create").Register("test:fail_diary_mobile", func(tx *gorm.DB) {
		if tx.Statement.Table == "viewing_diary_entries" {
			tx.AddError(fail)
		}
	}); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { database.DB.Callback().Create().Remove("test:fail_diary_mobile") })

	mobileSvc := NewShortFeedService(&services.VideoService{})
	if _, err := mobileSvc.RecordPlaybackSession(videoRef(video.ID), "mobile"); !errors.Is(err, fail) {
		t.Fatal(err)
	}
	var current models.Video
	database.DB.First(&current, video.ID)
	if current.RandomPlayCount != 0 {
		t.Fatal("failed diary changed count")
	}
	mustNoteCount(t, &models.PlayEvent{}, 0)
	database.DB.Callback().Create().Remove("test:fail_diary_mobile")

	for i := 0; i < 3; i++ {
		if _, err := mobileSvc.RecordPlaybackSession(videoRef(video.ID), "mobile"); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := mobileSvc.RecordPlaybackSession(videoRef(video.ID), "rewatch"); err != nil {
		t.Fatal(err)
	}
	if _, err := mobileSvc.RecordPlayback(videoRef(video.ID)); err != nil {
		t.Fatal(err)
	}
	database.DB.First(&current, video.ID)
	if current.RandomPlayCount != 3 {
		t.Fatalf("duplicate counters %+v", current)
	}
	mustNoteCount(t, &models.ViewingDiaryEntry{}, 2)
	mustNoteCount(t, &models.PlayEvent{}, 3)
	history, err := (&services.ViewingDiaryService{}).History(context.Background(), services.HistoryQuery{Limit: 1})
	if err != nil || len(history.Items) != 1 || history.HasMore || history.Items[0].Source != models.PlayEventSourceMobileFeed || history.Items[0].Title != video.Name {
		t.Fatalf("uncertain history %+v %v", history, err)
	}
}

func TestViewingDiaryConcurrentMobileClaims(t *testing.T) {
	video, _ := notesFixture(t)
	mobileSvc := NewShortFeedService(&services.VideoService{})
	var wg sync.WaitGroup
	errs := make(chan error, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := mobileSvc.RecordPlaybackSession(videoRef(video.ID), "same-mobile")
			errs <- err
		}()
	}
	wg.Wait()
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatal(err)
		}
	}
	mustNoteCount(t, &models.PlayEvent{}, 1)
	mustNoteCount(t, &models.ViewingDiaryEntry{}, 1)
	var current models.Video
	if err := database.DB.First(&current, video.ID).Error; err != nil {
		t.Fatal(err)
	}
	if current.RandomPlayCount != 1 {
		t.Fatalf("mobile duplicate increased count: %d", current.RandomPlayCount)
	}
}
