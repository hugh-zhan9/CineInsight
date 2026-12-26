package services

import (
	"context"
	"errors"
	"fmt"
	"math/rand"
	"os"
	"strings"
	"testing"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
	"video-master/services/subtitleparser"
)

func newTestSceneSearch(available bool) *SceneSearchService {
	return &SceneSearchService{imageAvailable: func() bool { return available }}
}

// writeSceneSRT 在视频旁写一份 200 条的 .srt 并建逐条索引；第 180 条在片尾（01:58:00）。
func writeSceneSRT(t *testing.T, video models.Video, special map[int]string) {
	t.Helper()
	var builder strings.Builder
	for index := 0; index < 200; index++ {
		startMS := int64(index) * 35_400
		if index == 180 {
			startMS = 7_080_000
		}
		endMS := startMS + 3_500
		text := fmt.Sprintf("普通台词 %d", index)
		if value, ok := special[index]; ok {
			text = value
		}
		fmt.Fprintf(&builder, "%d\n%s --> %s\n%s\n\n", index+1, formatSRTTimestamp(startMS), formatSRTTimestamp(endMS), text)
	}
	if err := os.WriteFile(subtitleparser.SRTPathForVideo(video.Path), []byte(builder.String()), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := ensureSubtitleIndexForVideo(video); err != nil {
		t.Fatalf("建字幕索引失败(%s): %v", dbtest.Backend(), err)
	}
}

// TC-17 后半段对白：命中位于片尾的条目，起止时间与上下文正确；%、_、\ 按字面匹配。
func TestSceneDialogueSearchFindsLateLineWithContextAndLiteralLike(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	video := seedSceneVideo(t, "long-film.mp4", []byte("film"), 7200)
	writeSceneSRT(t, video, map[int]string{
		179: "暗号之前",
		180: `最后的100%_答案\在这里`,
		181: "暗号之后",
		20:  "最后的100xx答案在这里", // 只有把 % 和 _ 当通配符时才会命中
	})
	service := newTestSceneSearch(false)
	result, err := service.Search(context.Background(), SceneSearchRequest{Query: `100%_答案\在`, Mode: SceneModeDialogue})
	if err != nil {
		t.Fatalf("检索失败(%s): %v", dbtest.Backend(), err)
	}
	if len(result.Hits) != 1 {
		t.Fatalf("应只命中片尾那一条(%s)，实际 %+v", dbtest.Backend(), result.Hits)
	}
	hit := result.Hits[0]
	if hit.StartMS != 7_080_000 || hit.EndMS != 7_083_500 || hit.Source != SceneSourceDialogue || hit.VideoID != video.ID {
		t.Fatalf("命中区间或来源不对: %+v", hit)
	}
	if hit.ContextBefore != "暗号之前" || hit.ContextAfter != "暗号之后" || hit.Title != "long-film.mp4" {
		t.Fatalf("上下文或标题不对: %+v", hit)
	}
	if result.Coverage.TotalVideos != 1 || result.Coverage.SubtitleIndexed != 1 {
		t.Fatalf("覆盖率不对: %+v", result.Coverage)
	}
	for _, notice := range result.Notices {
		if notice == SceneNoticeRuntimeUnavailable {
			t.Fatal("对白模式不该执行画面部分，也就不该报运行时不可用")
		}
	}
}

func sceneTestVectors(seed int64) (query, near, mid, far []float32) {
	rng := rand.New(rand.NewSource(seed))
	query = unitVector(rng)
	near = blendVector(query, unitVector(rng), 0.1)
	mid = blendVector(query, unitVector(rng), 0.5)
	far = unitVector(rng)
	return
}

// M1 下线 Python CLIP / 旧外部逐帧描述：all 模式照常返回对白命中，并附 scene_runtime_unavailable，绝不调用外部接口。
func TestSceneSearchTextVisualUnavailableNeverCallsExternal(t *testing.T) {
	setupSceneDB(t, SceneProviderExternal)
	video := seedSceneVideo(t, "film.mp4", []byte("film"), 7200)
	writeSceneSRT(t, video, map[int]string{180: "雨夜里的告白"})
	requests := configureSceneExternalEndpoint(t, "vision-x")
	result, err := newTestSceneSearch(true).Search(context.Background(), SceneSearchRequest{Query: "告白", Mode: SceneModeAll})
	if err != nil {
		t.Fatalf("检索失败(%s): %v", dbtest.Backend(), err)
	}
	if !containsString(result.Notices, SceneNoticeRuntimeUnavailable) {
		t.Fatalf("应提示 scene_runtime_unavailable: %v", result.Notices)
	}
	if got := requests(); got != 0 {
		t.Fatalf("绝不能向外部接口发请求: %d", got)
	}
	if len(result.Hits) != 1 || result.Hits[0].Source != SceneSourceDialogue {
		t.Fatalf("对白命中应照常返回: %+v", result.Hits)
	}
}

// all 模式：两路各取 limit 条，按倒数排名融合（k=60）；每条保留来源，不把两种分数相加。
func TestFuseSceneHitsReciprocalRankKeepsSources(t *testing.T) {
	dialogue := []SceneHit{{VideoID: 1, StartMS: 1, Source: SceneSourceDialogue}, {VideoID: 1, StartMS: 2, Source: SceneSourceDialogue}}
	visual := []SceneHit{
		{VideoID: 2, StartMS: 3, Source: SceneSourceVisual, Score: 0.9},
		{VideoID: 2, StartMS: 4, Source: SceneSourceVisual, Score: 0.8},
		{VideoID: 2, StartMS: 5, Source: SceneSourceVisual, Score: 0.7},
	}
	fused := fuseSceneHits(dialogue, visual, 4)
	wantStarts := []int64{1, 3, 2, 4}
	if len(fused) != 4 {
		t.Fatalf("应截到 limit=4: %+v", fused)
	}
	for index, hit := range fused {
		if hit.StartMS != wantStarts[index] {
			t.Fatalf("融合顺序应为 %v: %+v", wantStarts, fused)
		}
	}
	if fused[0].Source != SceneSourceDialogue || fused[1].Source != SceneSourceVisual {
		t.Fatalf("来源应保留: %+v", fused)
	}
	if fused[0].Score != 1.0/61 || fused[3].Score != 1.0/62 {
		t.Fatalf("分数应为 RRF 1/(60+rank): %+v", fused)
	}
}

func TestSceneSearchValidatesRequest(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	service := newTestSceneSearch(false)
	for _, query := range []string{"", "   ", strings.Repeat("长", 201)} {
		if _, err := service.Search(context.Background(), SceneSearchRequest{Query: query}); !errors.Is(err, ErrSceneQueryInvalid) {
			t.Fatalf("查询 %q 应被拒绝: %v", query, err)
		}
	}
	if _, err := service.Search(context.Background(), SceneSearchRequest{Query: "猫", Mode: "smell"}); !errors.Is(err, ErrSceneModeInvalid) {
		t.Fatalf("未知模式应被拒绝: %v", err)
	}
	request, err := normalizeSceneSearchRequest(SceneSearchRequest{Query: strings.Repeat("长", 200), Limit: 999})
	if err != nil || request.Limit != 200 || request.Mode != SceneModeAll {
		t.Fatalf("200 字应合法、limit 夹到 200、模式默认 all: %+v %v", request, err)
	}
	if request, _ := normalizeSceneSearchRequest(SceneSearchRequest{Query: "x"}); request.Limit != 50 {
		t.Fatalf("limit 默认 50: %d", request.Limit)
	}
}

// 覆盖率：范围内总数、有逐条字幕索引、只有其他格式或内嵌字幕、原生 Apple Vision 画面已索引；筛选生效。
func TestSceneCoverageCountsWithinFilter(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	indexed := seedSceneVideo(t, "indexed.mp4", []byte("1"), 10)
	sidecar := seedSceneVideo(t, "sidecar.mp4", []byte("2"), 10)
	embedded := seedSceneVideo(t, "embedded.mp4", []byte("3"), 10)
	seedSceneVideo(t, "bare.mp4", []byte("4"), 10)
	visual := seedSceneVideo(t, "visual.mp4", []byte("5"), 10)
	stale := seedSceneVideo(t, "stale.mp4", []byte("6"), 10)
	rows := []any{
		&models.SubtitleIndexState{VideoID: indexed.ID, SubtitlePath: "/x/indexed.srt", SegmentCount: 3},
		&models.SubtitleIndexState{VideoID: sidecar.ID, SubtitlePath: "", SegmentCount: 0, HasSidecar: true},
		&models.MediaStream{VideoID: embedded.ID, StreamIndex: 2, StreamType: "subtitle"},
	}
	for _, row := range rows {
		if err := database.DB.Create(row).Error; err != nil {
			t.Fatalf("写夹具失败(%s): %v", dbtest.Backend(), err)
		}
	}
	_, near, _, _ := appleImageTestVectors(53)
	seedSceneIndex(t, visual, SceneAppleModelID, 5000, []sceneSegmentFixture{{StartMS: 0, EndMS: 5000, Vector: near}})
	seedSceneIndex(t, stale, SceneAppleModelID, 5000, []sceneSegmentFixture{{StartMS: 0, EndMS: 5000, Vector: near}})
	if err := database.DB.Model(&models.Video{}).Where("id = ?", stale.ID).Updates(map[string]any{"is_stale": true, "stale_reason": models.StaleReasonMissingFile}).Error; err != nil {
		t.Fatal(err)
	}
	service := newTestSceneSearch(true)
	coverage, err := service.GetCoverage(context.Background(), nil)
	if err != nil {
		t.Fatalf("读覆盖率失败(%s): %v", dbtest.Backend(), err)
	}
	want := SceneCoverage{
		TotalVideos: 5, SubtitleIndexed: 1, SubtitleUnindexed: 2,
		VisualIndexed: 1, VisualModelID: SceneAppleModelID, VisualProvider: SceneProviderApple,
		ImageIndexed: 1, ImageAvailable: true,
	}
	if coverage != want {
		t.Fatalf("覆盖率不对(%s):\n got %+v\nwant %+v", dbtest.Backend(), coverage, want)
	}
	staleView, err := service.GetCoverage(context.Background(), &LibraryFilter{SmartView: LibraryViewStale})
	if err != nil || staleView.TotalVideos != 0 {
		t.Fatalf("失效视图下范围应为空: %+v %v", staleView, err)
	}
	scoped, err := service.GetCoverage(context.Background(), &LibraryFilter{PathPrefix: indexed.Directory})
	if err != nil || scoped.TotalVideos != 1 || scoped.SubtitleIndexed != 1 || scoped.VisualIndexed != 0 {
		t.Fatalf("按路径筛选后的覆盖率不对: %+v %v", scoped, err)
	}
}

// 命中多于 limit 时如实标 truncated（截掉了），恰好全部列出时不标。
func TestSceneSearchReportsTruncation(t *testing.T) {
	setupSceneDB(t, SceneProviderLocal)
	video := seedSceneVideo(t, "many-lines.mp4", []byte("lines"), 7200)
	writeSceneSRT(t, video, nil) // 200 条「普通台词 N」
	service := newTestSceneSearch(false)
	for _, tc := range []struct {
		limit     int
		hits      int
		truncated bool
	}{{50, 50, true}, {199, 199, true}, {200, 200, false}} {
		result, err := service.Search(context.Background(), SceneSearchRequest{Query: "普通台词", Mode: SceneModeDialogue, Limit: tc.limit})
		if err != nil {
			t.Fatalf("检索失败(%s): %v", dbtest.Backend(), err)
		}
		if len(result.Hits) != tc.hits || result.Truncated != tc.truncated {
			t.Fatalf("对白 limit=%d：应 %d 条 truncated=%v，实际 %d 条 truncated=%v", tc.limit, tc.hits, tc.truncated, len(result.Hits), result.Truncated)
		}
	}
}
