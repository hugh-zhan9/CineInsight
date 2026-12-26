package services

import (
	"context"
	"errors"
	"os"
	"testing"
	"video-master/database"
	"video-master/models"
)

func TestSceneAppleIndexWritesPerFrameSegmentsWithoutLegacyOverlap(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	video := seedSceneVideo(t, "v.mp4", []byte("video"), 10)
	text, _, _, _ := sceneTestVectors(1)
	const legacyModel = "cn-clip-vit-b16-q8@1"
	seedSceneIndex(t, video, legacyModel, 5000, []sceneSegmentFixture{{StartMS: 0, EndMS: 5000, Vector: text}})
	query, _, _, _ := appleImageTestVectors(0)
	vectors := &fakeSceneVectors{image: func(string) []float32 { return query }}
	index := newTestSceneIndex(t, vectors, func(context.Context, string, string, int64) ([]string, error) {
		return []string{"frame1", "frame2"}, nil
	}, true)
	if _, err := index.Start(context.Background(), SceneIndexRequest{VideoIDs: []uint{video.ID}, Provider: SceneProviderApple}); err != nil {
		t.Fatal(err)
	}
	status := waitSceneIndex(t, index, func(s SceneIndexStatus) bool { return !s.Running })
	if status.Succeeded != 1 {
		t.Fatal(status)
	}
	if countFaceRows(t, &models.SceneVisualSegment{}, "model_id = ?", legacyModel) != 1 {
		t.Fatal("Apple build deleted legacy segments unexpectedly")
	}
	search := NewSceneSearchService(index)
	coverage, err := search.GetCoverage(context.Background(), nil)
	if err != nil || coverage.VisualIndexed != 1 || coverage.ImageIndexed != 1 {
		t.Fatal(coverage, err)
	}
	before := countFaceRows(t, &models.SceneVisualSegment{}, "model_id = ?", SceneAppleModelID)
	if before != 2 {
		t.Fatal("Apple frames must not use CLIP merging threshold", before)
	}
	info, _ := os.Stat(video.Path)
	item := sceneIndexItem{VideoID: video.ID, Provider: SceneProviderApple, ModelID: SceneAppleModelID, IntervalMS: 5000}
	index.recordStateFailure(context.Background(), item, video.Size, info.ModTime().UnixNano(), errors.New("test"))
	if countFaceRows(t, &models.SceneVisualSegment{}, "model_id = ?", legacyModel) != 1 {
		t.Fatal("Apple failure deleted legacy segments")
	}
	var imageState models.SceneImageIndexState
	if err := database.DB.First(&imageState, video.ID).Error; err != nil || imageState.Status != models.SceneIndexStatusFailed {
		t.Fatalf("expected failed Apple image state, got %+v err=%v", imageState, err)
	}
}

func TestSceneAppleEuclideanAndInvalidVectors(t *testing.T) {
	query := make([]float32, appleImageDims)
	near := make([]float32, appleImageDims)
	far := make([]float32, appleImageDims)
	query[0] = 2
	near[0] = 2.1
	far[0] = 4
	a, _ := encodeAppleImageVector(near)
	b, _ := encodeAppleImageVector(far)
	sa, ok := appleImageSimilarity(query, a)
	sb, _ := appleImageSimilarity(query, b)
	if !ok || sa <= sb {
		t.Fatal("must rank by Euclidean distance, not dot product", sa, sb)
	}
	if _, ok := appleImageSimilarity(query, make([]byte, sceneQuantizedBytes)); ok {
		t.Fatal("accepted CLIP bytes")
	}
}
