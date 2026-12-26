package services

import (
	"context"
	"errors"
	"math/rand"
	"os"
	"path/filepath"
	"testing"
	"time"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
)

// clipFixtureVideo 建一个真实文件 + 一条视频记录。
// 名字要避开 mockFFProbe 里 short.mp4 / small.mp4 两个特例，否则时长与分辨率会被改写。
func clipFixtureVideo(t *testing.T, root, name, content string) models.Video {
	t.Helper()
	path := filepath.Join(root, name)
	mustWriteSizedFile(t, path, []byte(content))
	video := models.Video{
		Name: name, Path: path, Directory: root,
		Size: int64(len(content)), Duration: 12, Width: 1920, Height: 1080,
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}
	return video
}

// seedFrameHashSequence 直接写一条有效序列（指纹取自磁盘上的文件）。
// 回填链路由 frame_hash_service_test.go 覆盖，这里要测的是匹配与清理类别。
func seedFrameHashSequence(t *testing.T, video models.Video, hashes []uint64) {
	t.Helper()
	info, err := os.Stat(video.Path)
	if err != nil {
		t.Fatalf("读取文件信息失败: %v", err)
	}
	if err := database.DB.Model(&video).Updates(map[string]any{"duration": float64(len(hashes)) * clipFrameIntervalSeconds(clipFrameIntervalMS), "resolution": "1920x1080"}).Error; err != nil {
		t.Fatal(err)
	}
	row := models.VideoFrameHashSequence{
		VideoID:         video.ID,
		IntervalMS:      clipFrameIntervalMS,
		Hashes:          encodeFrameHashes(hashes),
		FrameCount:      len(hashes),
		SourceSize:      info.Size(),
		SourceModTimeNS: info.ModTime().UnixNano(),
		ComputedAt:      time.Now(),
	}
	if err := database.DB.Create(&row).Error; err != nil {
		t.Fatalf("写入帧哈希序列失败(%s): %v", dbtest.Backend(), err)
	}
}

func randomFrameHashes(seed int64, count int) []uint64 {
	source := rand.New(rand.NewSource(seed))
	hashes := make([]uint64, count)
	for index := range hashes {
		hashes[index] = source.Uint64()
	}
	return hashes
}

// 已经被精确重复认领的对不再作为截取出现（设计 4.6.4）。
func TestCleanupAnalysisExcludesExactDuplicatePairsFromClips(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	payload := "identical-payload-for-duplicate-detection"
	left := clipFixtureVideo(t, root, "left.mp4", payload)
	right := clipFixtureVideo(t, root, "right.mp4", payload)

	fullHashes := randomFrameHashes(5, 40)
	seedFrameHashSequence(t, left, fullHashes)
	seedFrameHashSequence(t, right, fullHashes[5:25])

	result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil {
		t.Fatalf("分析失败: %v", err)
	}
	if len(result.DuplicateGroups) != 1 {
		t.Fatalf("同内容文件应先被判为精确重复，实际 %d 组", len(result.DuplicateGroups))
	}
	if len(result.ClipGroups) != 0 {
		t.Fatalf("精确重复对不该再报成截取候选: %#v", result.ClipGroups)
	}
}

// 旧五类的计算路径与结果快照（AC-18）：M1 下线帧哈希序列与截取片段后，
// 精确重复 / 近似重复 / 同源 / 短视频 / 低清的结果与扫描根裁剪保持不变。
func TestCleanupAnalysisLegacyCategoriesSnapshot(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	insideDir := filepath.Join(root, "inside")
	outsideDir := filepath.Join(root, "outside")
	for _, dir := range []string{insideDir, outsideDir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("建目录失败: %v", err)
		}
	}
	// 扫描根只覆盖 inside：outside 那一套素材应当整体不出现在任何类别里。
	if err := database.DB.Create(&models.ScanDirectory{Path: insideDir}).Error; err != nil {
		t.Fatalf("创建扫描目录失败: %v", err)
	}

	// ---- 根内：五类各一份 ----
	duplicatePayload := "exact-duplicate-payload"
	duplicateA := clipFixtureVideo(t, insideDir, "dup-a.mp4", duplicatePayload)
	duplicateB := clipFixtureVideo(t, insideDir, "dup-b.mp4", duplicatePayload)
	nearA := clipFixtureVideo(t, insideDir, "near-a.mp4", "near-a-content")
	nearB := clipFixtureVideo(t, insideDir, "near-b.mp4", "near-b-content-longer")
	sameA := clipFixtureVideo(t, insideDir, "same-a.mp4", "same-a-content")
	sameB := clipFixtureVideo(t, insideDir, "same-b.mp4", "same-b-content-longer")
	short := clipFixtureVideo(t, insideDir, "short.mp4", "short-content")
	small := clipFixtureVideo(t, insideDir, "small.mp4", "small-content")

	seedPerceptualHashRow(t, nearA, "ec24b8a3907f651d")
	seedPerceptualHashRow(t, nearB, "ec24b8a3907f651c")
	if err := database.DB.Create(&models.VideoSameSourceRelation{
		VideoAID: sameA.ID, VideoBID: sameB.ID,
		VideoAFingerprint: "fa", VideoBFingerprint: "fb",
		Status: models.VideoSameSourceStatusDetected, Confidence: "high",
		Reasoning: "画面指纹一致", DetectionVersion: "test",
	}).Error; err != nil {
		t.Fatalf("创建同源关系失败: %v", err)
	}

	// ---- 根外：同样五类各一份，必须全部被裁掉 ----
	outsidePayload := "outside-duplicate-payload"
	outDuplicateA := clipFixtureVideo(t, outsideDir, "out-dup-a.mp4", outsidePayload)
	outDuplicateB := clipFixtureVideo(t, outsideDir, "out-dup-b.mp4", outsidePayload)
	outNearA := clipFixtureVideo(t, outsideDir, "out-near-a.mp4", "out-near-a-content")
	outNearB := clipFixtureVideo(t, outsideDir, "out-near-b.mp4", "out-near-b-content-longer")
	outSameA := clipFixtureVideo(t, outsideDir, "out-same-a.mp4", "out-same-a-content")
	outSameB := clipFixtureVideo(t, outsideDir, "out-same-b.mp4", "out-same-b-content-longer")
	outShort := clipFixtureVideo(t, outsideDir, "short.mp4", "outside-short-content")
	outSmall := clipFixtureVideo(t, outsideDir, "small.mp4", "outside-small-content")

	// 根外这一对的哈希彼此相邻、与根内那一对相距很远：裁剪一旦失效，
	// 近似重复就会变成两组而不是一组，下面的断言当场炸。
	seedPerceptualHashRow(t, outNearA, "ffffffffffffff00")
	seedPerceptualHashRow(t, outNearB, "ffffffffffffff01")
	if err := database.DB.Create(&models.VideoSameSourceRelation{
		VideoAID: outSameA.ID, VideoBID: outSameB.ID,
		VideoAFingerprint: "ofa", VideoBFingerprint: "ofb",
		Status: models.VideoSameSourceStatusDetected, Confidence: "high",
		Reasoning: "根外同源", DetectionVersion: "test",
	}).Error; err != nil {
		t.Fatalf("创建根外同源关系失败: %v", err)
	}

	result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{
		MinDuration: 5 * time.Second, MinWidth: 480, MinHeight: 320,
	})
	if err != nil {
		t.Fatalf("分析失败: %v", err)
	}

	if len(result.DuplicateGroups) != 1 {
		t.Fatalf("精确重复应为 1 组（根外那一组被裁掉），实际 %d", len(result.DuplicateGroups))
	}
	duplicateIDs := append([]uint{result.DuplicateGroups[0].Original.ID}, videoIDs(result.DuplicateGroups[0].Candidates)...)
	if !sameUintSet(duplicateIDs, []uint{duplicateA.ID, duplicateB.ID}) {
		t.Fatalf("精确重复组成员不对: %v", duplicateIDs)
	}
	if result.DuplicateGroups[0].Reason != "文件大小和完整 SHA-256 一致" {
		t.Fatalf("精确重复的说明文案变了: %q", result.DuplicateGroups[0].Reason)
	}

	if len(result.NearDuplicateGroups) != 1 {
		t.Fatalf("近似重复应为 1 组（根外那一组被裁掉），实际 %d", len(result.NearDuplicateGroups))
	}
	nearIDs := append([]uint{result.NearDuplicateGroups[0].Original.ID}, videoIDs(result.NearDuplicateGroups[0].Candidates)...)
	if !sameUintSet(nearIDs, []uint{nearA.ID, nearB.ID}) {
		t.Fatalf("近似重复组成员不对: %v", nearIDs)
	}
	if result.NearDuplicateGroups[0].Reason != "三帧感知哈希接近，可能是同片不同转码（不会默认选中）" {
		t.Fatalf("近似重复的说明文案变了: %q", result.NearDuplicateGroups[0].Reason)
	}

	if len(result.SameSourceGroups) != 1 {
		t.Fatalf("同源应为 1 组（根外那一组被裁掉），实际 %d", len(result.SameSourceGroups))
	}
	sameGroup := result.SameSourceGroups[0]
	if !sameUintSet([]uint{sameGroup.Preferred.ID, sameGroup.Alternative.ID}, []uint{sameA.ID, sameB.ID}) {
		t.Fatalf("同源组成员不对: preferred=%d alternative=%d", sameGroup.Preferred.ID, sameGroup.Alternative.ID)
	}
	if sameGroup.Confidence != "high" || sameGroup.Reason != "画面指纹一致" {
		t.Fatalf("同源组的判断说明变了: %+v", sameGroup)
	}
	if sameGroup.EstimatedSavings != sameGroup.Alternative.Size {
		t.Fatalf("同源可释放空间应等于可替代版本体积: %d != %d", sameGroup.EstimatedSavings, sameGroup.Alternative.Size)
	}

	if !sameUintSet(videoIDs(result.LowDuration), []uint{short.ID}) {
		t.Fatalf("短视频候选不对（根外的 short.mp4 应被裁掉）: %v", videoIDs(result.LowDuration))
	}
	if !sameUintSet(videoIDs(result.LowResolution), []uint{small.ID}) {
		t.Fatalf("低清候选不对（根外的 small.mp4 应被裁掉）: %v", videoIDs(result.LowResolution))
	}
	// 根内八个视频里只有 near-a / near-b 播了感知哈希行，其余六个一行都没有。
	// 口径改为"未回填 + 失效"之后（D-CD04），这六个要如实计入——早先未回填的
	// 一个都不数，界面于是永远显示 0、不给补全入口。
	// 这里同时还钉住扫描根裁剪：根外那八个若漏进来，计数会是 14 而不是 6。
	if result.StaleHashCount != 6 {
		t.Fatalf("感知哈希待补全数应为 6（根内未回填的六个），实际 %d", result.StaleHashCount)
	}

	// 逐个点名：根外的八个视频一个都不许出现在任何类别里。
	outsideIDs := map[uint]string{
		outDuplicateA.ID: "out-dup-a.mp4", outDuplicateB.ID: "out-dup-b.mp4",
		outNearA.ID: "out-near-a.mp4", outNearB.ID: "out-near-b.mp4",
		outSameA.ID: "out-same-a.mp4", outSameB.ID: "out-same-b.mp4",
		outShort.ID: "outside/short.mp4", outSmall.ID: "outside/small.mp4",
	}
	appeared := make([]uint, 0)
	for _, group := range append(append([]CleanupDuplicateGroup(nil), result.DuplicateGroups...), result.NearDuplicateGroups...) {
		appeared = append(appeared, group.Original.ID)
		appeared = append(appeared, videoIDs(group.Candidates)...)
	}
	for _, group := range result.SameSourceGroups {
		appeared = append(appeared, group.Preferred.ID, group.Alternative.ID)
	}
	appeared = append(appeared, videoIDs(result.LowDuration)...)
	appeared = append(appeared, videoIDs(result.LowResolution)...)
	for _, group := range result.ClipGroups {
		appeared = append(appeared, group.Full.ID, group.Clip.ID)
	}
	for _, id := range appeared {
		if name, outside := outsideIDs[id]; outside {
			t.Fatalf("扫描根之外的 %s（id=%d）不该出现在清理候选里", name, id)
		}
	}

	// M1 下线帧哈希序列与截取片段：StaleFrameHashCount 与 ClipGroups 恒为空值。
	if result.StaleFrameHashCount != 0 {
		t.Fatalf("M1 下线帧哈希后待补全帧哈希数应为 0，实际 %d", result.StaleFrameHashCount)
	}
	if len(result.ClipGroups) != 0 {
		t.Fatalf("M1 下线截取片段后不应有截取候选: %#v", result.ClipGroups)
	}
}

func seedPerceptualHashRow(t *testing.T, video models.Video, hash string) {
	t.Helper()
	info, err := os.Stat(video.Path)
	if err != nil {
		t.Fatalf("读取文件信息失败: %v", err)
	}
	row := models.VideoPerceptualHash{
		VideoID: video.ID, SourceSize: info.Size(), SourceModTimeNS: info.ModTime().UnixNano(),
		AlgorithmVersion: perceptualHashAlgorithmVersion,
		HashEarly:        hash, HashMiddle: hash, HashLate: hash, ComputedAt: time.Now(),
	}
	if err := database.DB.Create(&row).Error; err != nil {
		t.Fatalf("写入感知哈希失败: %v", err)
	}
}

func videoIDs(videos []models.Video) []uint {
	ids := make([]uint, 0, len(videos))
	for _, video := range videos {
		ids = append(ids, video.ID)
	}
	return ids
}

func sameUintSet(left, right []uint) bool {
	if len(left) != len(right) {
		return false
	}
	counts := make(map[uint]int, len(left))
	for _, value := range left {
		counts[value]++
	}
	for _, value := range right {
		counts[value]--
		if counts[value] < 0 {
			return false
		}
	}
	return true
}

// 文件读不到的视频不计入任何"待补全"数（用户裁决 2026-09-20）。
//
// 外置盘没插时这个差别很大：感知哈希那一侧本来就只数 os.Stat 过得去的视频，帧哈希
// 这一侧早先一个都不过滤，于是同一个面板会并排出现"123 个没有感知哈希"和"1439 个
// 没有帧哈希"。文件读不到是另一回事，由 SkippedUnavailable 负责报。
func TestCleanupAnalysisExcludesUnavailableVideosFromStaleCounts(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	_ = clipFixtureVideo(t, root, "present.mp4", "present-content")
	missing := clipFixtureVideo(t, root, "missing.mp4", "missing-content")
	// 模拟外置盘没挂载：库里有行，文件没了。
	if err := os.Remove(missing.Path); err != nil {
		t.Fatalf("删除文件失败: %v", err)
	}

	result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil {
		t.Fatalf("分析失败: %v", err)
	}
	if result.SkippedUnavailable != 1 {
		t.Fatalf("读不到的那个应计入本轮跳过，实际 %d", result.SkippedUnavailable)
	}
	if result.StaleFrameHashCount != 0 {
		t.Fatalf("M1 下线帧哈希后待补全帧哈希数应为 0，实际 %d", result.StaleFrameHashCount)
	}
	if result.StaleHashCount != 1 {
		t.Fatalf("待补全感知哈希数应只数读得到的那个，实际 %d", result.StaleHashCount)
	}
}

func TestCleanupClipVerificationParentCancellationStopsAnalysis(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	full := clipFixtureVideo(t, root, "full.mp4", "full-content")
	clip := clipFixtureVideo(t, root, "cut.mp4", "cut")
	hashes := randomFrameHashes(72, 40)
	seedFrameHashSequence(t, full, hashes)
	seedFrameHashSequence(t, clip, hashes[10:25])
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	reads := 0
	svc := &CleanupService{ctx: ctx, clipFrame: func(ctx context.Context, _ string, _ float64) ([]byte, error) {
		reads++
		cancel()
		return nil, ctx.Err()
	}}
	groups, _, _, err := svc.loadCleanupClipGroups(ctx, nil, nil, nil)
	if !errors.Is(err, context.Canceled) || groups != nil || reads != 1 {
		t.Fatalf("父上下文取消必须终止: groups=%+v reads=%d err=%v", groups, reads, err)
	}
	// 已取消时也不能继续逐对比较/抽帧。
	_, _, _, err = svc.loadCleanupClipGroups(ctx, nil, nil, nil)
	if !errors.Is(err, context.Canceled) || reads != 1 {
		t.Fatalf("取消后仍读取: reads=%d err=%v", reads, err)
	}
}
