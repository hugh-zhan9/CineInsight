package services

import (
	"context"
	"encoding/base64"
	"fmt"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

// I-2：源文件读不到（移动硬盘拔了）时保留已有的有效索引，只在没有状态时记一条不删数据的失败。
func TestSceneIndexUnreadableSourceKeepsExistingIndex(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	_, near, _, _ := appleImageTestVectors(89)
	indexed := seedSceneVideo(t, "offline.mp4", []byte("offline"), 30)
	seedSceneIndex(t, indexed, SceneAppleModelID, 5000, []sceneSegmentFixture{
		{StartMS: 0, EndMS: 5000, Vector: near}, {StartMS: 5000, EndMS: 10000, Vector: near},
	})
	fresh := seedSceneVideo(t, "never-indexed.mp4", []byte("never"), 30)
	for _, video := range []models.Video{indexed, fresh} {
		if err := os.Remove(video.Path); err != nil {
			t.Fatal(err)
		}
	}
	extracted := 0
	extract := func(ctx context.Context, path, dir string, interval int64) ([]string, error) {
		extracted++
		return fakeSceneExtractor(1)(ctx, path, dir, interval)
	}
	service := newTestSceneIndex(t, &fakeSceneVectors{}, extract, true)
	if _, err := service.Start(context.Background(), SceneIndexRequest{}); err != nil {
		t.Fatal(err)
	}
	status := waitSceneIndex(t, service, sceneIndexDone)
	state, segments, found := loadSceneRows(t, indexed.ID)
	if !found || state.Status != models.SceneIndexStatusIndexed || len(segments) != 2 {
		t.Fatalf("读不到源文件时不得删除已有索引: state=%+v segments=%d", state, len(segments))
	}
	missing, _, found := loadSceneRows(t, fresh.ID)
	if !found || missing.Status != models.SceneIndexStatusFailed || !strings.Contains(missing.LastError, "source_unreadable") {
		t.Fatalf("没有状态的视频应记一条 source_unreadable: %+v", missing)
	}
	if extracted != 0 || status.Failed != 2 {
		t.Fatalf("读不到的源不该抽帧，两项都按失败计: extract=%d status=%+v", extracted, status)
	}
}

// M-2：改了采样间隔之后，旧间隔建的段不再参与以图搜片与覆盖率。
func TestSceneImageSearchIgnoresSegmentsFromOldInterval(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	query, near, _, _ := appleImageTestVectors(97)
	video := seedSceneVideo(t, "interval.mp4", []byte("interval"), 30)
	seedSceneIndex(t, video, SceneAppleModelID, 5000, []sceneSegmentFixture{{StartMS: 0, EndMS: 5000, Vector: near}})
	vectors := &fakeSceneVectors{image: func(string) []float32 { return query }}
	search := newTestAppleImageSearch(vectors, true)
	encoded := base64.StdEncoding.EncodeToString(scenePNG(t))
	if result, err := search.SearchByImage(context.Background(), SceneImageSearchRequest{ImageBase64: encoded}); err != nil || len(result.Hits) != 1 {
		t.Fatalf("间隔一致时应命中: %+v %v", result, err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id = ?", 1).Update("scene_visual_interval_seconds", 10).Error; err != nil {
		t.Fatal(err)
	}
	result, err := search.SearchByImage(context.Background(), SceneImageSearchRequest{ImageBase64: encoded})
	if err != nil || len(result.Hits) != 0 || result.Coverage.VisualIndexed != 0 || !containsString(result.Notices, SceneNoticeVisualIndexEmpty) {
		t.Fatalf("间隔改为 10 秒后旧段不该参与检索与覆盖率: %+v %v", result, err)
	}
}

// M-3：取消后紧接着启动，不能静默丢掉新请求：要么跑，要么明确报错。
func TestSceneIndexStartRightAfterCancelIsNotSilentlyDropped(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	vector, _, _, _ := appleImageTestVectors(101)
	first := seedSceneVideo(t, "first.mp4", []byte("first"), 10)
	second := seedSceneVideo(t, "second.mp4", []byte("second"), 10)
	release := make(chan struct{})
	entered := make(chan struct{})
	var enteredOnce sync.Once
	vectors := &fakeSceneVectors{image: func(string) []float32 { return vector }}
	vectors.onImages = func() {
		enteredOnce.Do(func() { close(entered) })
		<-release
	}
	service := newTestSceneIndex(t, vectors, fakeSceneExtractor(1), true)
	if _, err := service.Start(context.Background(), SceneIndexRequest{VideoIDs: []uint{first.ID}}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-entered:
	case <-time.After(10 * time.Second):
		t.Fatal("worker 没有进入取向量阶段")
	}
	if err := service.Cancel(); err != nil {
		t.Fatal(err)
	}
	_, err := service.Start(context.Background(), SceneIndexRequest{VideoIDs: []uint{second.ID}})
	if err == nil || !strings.Contains(err.Error(), "scene_index_cancelling") {
		t.Fatalf("取消尚未收尾时启动应明确返回 scene_index_cancelling，实际 %v", err)
	}
	close(release)
	waitSceneIndex(t, service, sceneIndexDone)
	if _, err := service.Start(context.Background(), SceneIndexRequest{VideoIDs: []uint{second.ID}}); err != nil {
		t.Fatalf("取消收尾后应能重新启动: %v", err)
	}
	if status := waitSceneIndex(t, service, sceneIndexDone); status.Succeeded != 1 {
		t.Fatalf("重新启动的请求应被处理: %+v", status)
	}
}

// M-4：原生图像能力不可用时整轮停止，不再逐个视频抽帧。
func TestSceneIndexAbortsWholeRunWhenRuntimeIsGone(t *testing.T) {
	for name, setup := range map[string]func(*SceneIndexService, *fakeSceneVectors){
		"worker_reports_unavailable": func(_ *SceneIndexService, vectors *fakeSceneVectors) {
			vectors.imageErr = ErrSceneRuntimeUnavailable
		},
		"runtime_gone_after_start": func(service *SceneIndexService, _ *fakeSceneVectors) {
			calls := 0
			service.imageAvailable = func() bool { calls++; return calls == 1 }
		},
	} {
		t.Run(name, func(t *testing.T) {
			setupSceneDB(t, SceneProviderLocal)
			for index := 0; index < 3; index++ {
				seedSceneVideo(t, fmt.Sprintf("abort-%d.mp4", index), []byte("abort"), 10)
			}
			extracted := 0
			extract := func(ctx context.Context, path, dir string, interval int64) ([]string, error) {
				extracted++
				return fakeSceneExtractor(1)(ctx, path, dir, interval)
			}
			vectors := &fakeSceneVectors{image: func(string) []float32 { return make([]float32, appleImageDims) }}
			service := newTestSceneIndex(t, vectors, extract, true)
			setup(service, vectors)
			if _, err := service.Start(context.Background(), SceneIndexRequest{}); err != nil {
				t.Fatal(err)
			}
			status := waitSceneIndex(t, service, sceneIndexDone)
			if extracted > 1 || status.Failed != 1 || status.Skipped != 2 || status.Failures[0].Error != "scene_runtime_unavailable" {
				t.Fatalf("能力不可用应整轮停止: extract=%d status=%+v", extracted, status)
			}
			var states int64
			database.DB.Model(&models.SceneImageIndexState{}).Count(&states)
			if states != 0 {
				t.Fatalf("运行时问题不是视频的错，不该写失败状态: %d", states)
			}
		})
	}
}
