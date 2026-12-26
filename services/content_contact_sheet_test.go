package services

import (
	"bytes"
	"context"
	"encoding/binary"
	"image"
	"image/color"
	"image/jpeg"
	"math/bits"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

func syntheticTexturedFrame(w, h, seed int) *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			// 高频棋盘+梯度纹理，保证拉普拉斯锐度高且不同 seed 的 dHash 差异大。
			stripe := ((x/8 + y/8 + seed) % 2) * 180
			grad := ((x*3 + seed*47) % 70)
			v := uint8(min(255, stripe+grad))
			r := uint8((int(v) + seed*31) % 256)
			g := uint8((int(v) + (y*2+seed*17)%120) % 256)
			b := uint8((int(v) + (x*2+seed*53)%120) % 256)
			if seed%2 == 1 {
				// 反转垂直亮度梯度，让奇偶 seed 的垂直 dHash 汉明距离很大。
				if y > h/2 {
					r, g, b = 255-r, 255-g, 255-b
				}
			}
			img.SetRGBA(x, y, color.RGBA{R: r, G: g, B: b, A: 255})
		}
	}
	return img
}

func syntheticSolidFrame(w, h int, c color.RGBA) *image.RGBA {
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.SetRGBA(x, y, c)
		}
	}
	return img
}

func TestContactSheetGridDimensionsTileBoundsAndBadges(t *testing.T) {
	cases := []struct {
		name         string
		durationMS   int64
		aspect       float64
		wantCols     int
		wantRows     int
		wantW        int
		wantH        int
		wantTokens   int
		wantPortrait bool
	}{
		{"short landscape 2x2", 90_000, 16.0 / 9.0, 2, 2, 910, 512, 425, false},
		{"short portrait 2x2", 90_000, 9.0 / 16.0, 2, 2, 512, 910, 425, true},
		{"medium landscape 3x3", 20 * 60_000, 16.0 / 9.0, 3, 3, 1024, 574, 765, false},
		{"long portrait 3x3", 120 * 60_000, 9.0 / 16.0, 3, 3, 574, 1024, 765, true},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			spec := ContactSheetGridSpecFor(tc.durationMS, tc.aspect)
			if spec.Cols != tc.wantCols || spec.Rows != tc.wantRows || spec.CanvasW != tc.wantW || spec.CanvasH != tc.wantH || spec.Portrait != tc.wantPortrait {
				t.Fatalf("grid spec mismatch: got %+v", spec)
			}
			if got := spec.EstimatedOpenAIVisionTokens(); got != tc.wantTokens {
				t.Fatalf("token estimate got=%d want=%d", got, tc.wantTokens)
			}

			// 仅填 3 帧测试尾部 EMPTY 单元格处理（不包含在 Cells 元数据中）。
			cells := []ContactSheetCell{
				{CellIndex: 1, AtMS: 15_000, Image: syntheticTexturedFrame(320, 180, 1)},
				{CellIndex: 2, AtMS: 45_000, Image: syntheticTexturedFrame(320, 180, 2)},
				{CellIndex: 3, AtMS: 75_000, Image: syntheticTexturedFrame(320, 180, 3)},
			}
			sheet, err := BuildContactSheet(spec, cells, tc.durationMS >= 3600_000)
			if err != nil {
				t.Fatalf("BuildContactSheet failed: %v", err)
			}
			if len(sheet.Cells) != 3 {
				t.Fatalf("EMPTY cells must not appear in metadata: %+v", sheet.Cells)
			}
			if len(sheet.JPEG) == 0 || len(sheet.JPEG) > contentSheetHardMaxBytes {
				t.Fatalf("JPEG size %d outside (0, %d]", len(sheet.JPEG), contentSheetHardMaxBytes)
			}
			decoded, err := jpeg.Decode(bytes.NewReader(sheet.JPEG))
			if err != nil {
				t.Fatalf("contact sheet JPEG not decodable: %v", err)
			}
			if decoded.Bounds().Dx() != tc.wantW || decoded.Bounds().Dy() != tc.wantH {
				t.Fatalf("decoded canvas %dx%d != %dx%d", decoded.Bounds().Dx(), decoded.Bounds().Dy(), tc.wantW, tc.wantH)
			}
			// 验证第 1 格左上角角标区域存在高对比度白色文字像素。
			brightPixels := 0
			for y := 4; y < 32; y++ {
				for x := 4; x < 100; x++ {
					r, g, b, _ := decoded.At(x, y).RGBA()
					if r>>8 > 210 && g>>8 > 210 && b>>8 > 210 {
						brightPixels++
					}
				}
			}
			if brightPixels < 20 {
				t.Fatalf("expected high-contrast timestamp badge pixels in cell 1, got %d", brightPixels)
			}
		})
	}
}

func TestKeyframeBudgetAdaptiveTiersAndLongVideoCap(t *testing.T) {
	shortBal := PlanContentKeyframeBudget(90_000, 16.0/9.0, models.ContentAnalysisTierBalanced)
	if shortBal.TargetFrames != 8 || shortBal.TargetSheets != 2 || shortBal.EstimatedMapRequests != 1 || shortBal.ZoomFrameBudget != 2 {
		t.Fatalf("90s balanced budget mismatch: %+v", shortBal)
	}
	medBal := PlanContentKeyframeBudget(20*60_000, 16.0/9.0, models.ContentAnalysisTierBalanced)
	if medBal.TargetFrames != 36 || medBal.TargetSheets != 4 || medBal.EstimatedMapRequests != 4 || medBal.ZoomFrameBudget != 4 {
		t.Fatalf("20m balanced budget mismatch: %+v", medBal)
	}
	longBal := PlanContentKeyframeBudget(120*60_000, 16.0/9.0, models.ContentAnalysisTierBalanced)
	if longBal.TargetFrames != 90 || longBal.TargetSheets != 10 || longBal.EstimatedMapRequests != 5 || longBal.ZoomFrameBudget != 4 {
		t.Fatalf("120m balanced budget mismatch: %+v", longBal)
	}
	// 极长视频（4 小时）硬封顶：balanced <= 108 帧，detailed <= 144 帧，economy Zoom=0。
	ultraBal := PlanContentKeyframeBudget(240*60_000, 16.0/9.0, models.ContentAnalysisTierBalanced)
	if ultraBal.TargetFrames > 108 {
		t.Fatalf("240m balanced must cap at 108 frames, got %d", ultraBal.TargetFrames)
	}
	ultraDet := PlanContentKeyframeBudget(240*60_000, 16.0/9.0, models.ContentAnalysisTierDetailed)
	if ultraDet.TargetFrames > 144 || ultraDet.ZoomFrameBudget != 8 {
		t.Fatalf("240m detailed cap mismatch: %+v", ultraDet)
	}
	ultraEco := PlanContentKeyframeBudget(240*60_000, 16.0/9.0, models.ContentAnalysisTierEconomy)
	if ultraEco.TargetFrames > 72 || ultraEco.ZoomFrameBudget != 0 {
		t.Fatalf("240m economy cap mismatch: %+v", ultraEco)
	}
}

func TestKeyframeQualityFilterRetryAndRealtimeDHashDedup(t *testing.T) {
	// 1. 黑场与白闪识别 + 锐利纹理通过
	blackQ := evaluateContentFrameQuality(syntheticSolidFrame(160, 90, color.RGBA{R: 2, G: 2, B: 2, A: 255}))
	if !blackQ.BlackFrame || !blackQ.isLowQuality() {
		t.Fatalf("black frame should be flagged low quality: %+v", blackQ)
	}
	whiteQ := evaluateContentFrameQuality(syntheticSolidFrame(160, 90, color.RGBA{R: 252, G: 252, B: 252, A: 255}))
	if !whiteQ.WhiteFlash || !whiteQ.isLowQuality() {
		t.Fatalf("white flash should be flagged low quality: %+v", whiteQ)
	}
	sharp1 := syntheticTexturedFrame(160, 90, 1)
	sharp2 := syntheticTexturedFrame(160, 90, 2)
	q1 := evaluateContentFrameQuality(sharp1)
	q2 := evaluateContentFrameQuality(sharp2)
	if q1.isLowQuality() || !q1.DHashOK || !q2.DHashOK {
		t.Fatalf("textured frames should be high quality with informative dHash: q1=%+v q2=%+v", q1, q2)
	}
	if dist := bits.OnesCount64(q1.DHash ^ q2.DHash); dist <= contentDHashStaticHamming {
		t.Fatalf("distinct frames should have dHash distance > %d, got %d", contentDHashStaticHamming, dist)
	}

	// 2. 窗口抽帧：黑场在 t=5000 触发 +1500ms 单次重试换成清晰帧；完全相同的静态帧被实时 dHash 去重。
	var retryHit bool
	extractor := func(_ context.Context, _ string, atMS int64, _ string, _, _ int) (image.Image, error) {
		switch atMS {
		case 5000:
			return syntheticSolidFrame(160, 90, color.RGBA{R: 0, G: 0, B: 0, A: 255}), nil
		case 6500:
			retryHit = true
			return sharp1, nil
		case 10000:
			return sharp1, nil // 与 6500 相同，应被实时 dHash 去重
		default:
			return sharp2, nil
		}
	}
	budget := PlanContentKeyframeBudget(60_000, 16.0/9.0, models.ContentAnalysisTierBalanced)
	win := contentWindowPlan{
		WindowIndex: 0,
		StartMS:     0,
		EndMS:       60_000,
		TargetCount: 4,
		SheetCount:  1,
		Candidates:  []int64{5000, 10000, 20000},
	}
	sheets, frameCount, err := extractAndBuildWindowSheets(context.Background(), extractor, "/unused.mp4", "", 60_000, budget, win, true)
	if err != nil {
		t.Fatalf("extractAndBuildWindowSheets failed: %v", err)
	}
	if !retryHit {
		t.Fatal("black frame at 5000ms should trigger +1500ms retry")
	}
	if frameCount != 2 || len(sheets) != 1 || len(sheets[0].Cells) != 2 {
		t.Fatalf("duplicate static frame at 10000ms should be deduped leaving 2 frames: count=%d cells=%+v", frameCount, sheets[0].Cells)
	}
	if sheets[0].Cells[0].MS != 6500 || sheets[0].Cells[1].MS != 20000 {
		t.Fatalf("expected shifted 6500ms and distinct 20000ms, got %+v", sheets[0].Cells)
	}
}

func TestKeyframePlannerRespectsDynamicFrameHashIntervalAndEmbeddedChapters(t *testing.T) {
	setupVideoServiceTestDB(t)
	video := models.Video{Name: "plan.mp4", Path: "/tmp/plan.mp4", Directory: "/tmp", Duration: 180, Size: 2048}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	budget := PlanContentKeyframeBudget(180_000, 16.0/9.0, models.ContentAnalysisTierBalanced)

	// 1. 仅存在嵌入章节时走兜底均匀+嵌入章界采样，并开启实时去重。
	chapters := `[{"start_ms":10000,"end_ms":60000},{"start_ms":90000,"end_ms":150000}]`
	srcSize := int64(2048)
	srcMtime := int64(99)
	if err := database.DB.Create(&models.VideoTechnicalMetadata{
		VideoID: video.ID, ChaptersJSON: &chapters, SuccessfulSourceSize: &srcSize, SuccessfulSourceModTimeNS: &srcMtime,
	}).Error; err != nil {
		t.Fatal(err)
	}
	plans, realtimeDedup := PlanContentWindowPlans(context.Background(), database.DB, video, 2048, 99, 180_000, budget)
	if !realtimeDedup || len(plans) != budget.EstimatedMapRequests {
		t.Fatalf("fallback planner mismatch: realtime=%v windows=%d", realtimeDedup, len(plans))
	}

	// 2. 若存在新鲜 VideoFrameHashSequence（自定义 IntervalMS=2000），动态读取 IntervalMS 且无需实时去重。
	hashes := make([]byte, 90*8)
	for i := 0; i < 90; i++ {
		var h uint64 = 0x0F0F0F0F0F0F0F0F
		if i%15 >= 7 {
			h = 0xF0F0F0F0F0F0F0F0
		}
		binary.BigEndian.PutUint64(hashes[i*8:(i+1)*8], h)
	}
	if err := database.DB.Create(&models.VideoFrameHashSequence{
		VideoID: video.ID, SourceSize: 2048, SourceModTimeNS: 99, IntervalMS: 2000, FrameCount: 90, Hashes: hashes, ComputedAt: time.Now(),
	}).Error; err != nil {
		t.Fatal(err)
	}
	plans2, realtimeDedup2 := PlanContentWindowPlans(context.Background(), database.DB, video, 2048, 99, 180_000, budget)
	if realtimeDedup2 || len(plans2) != budget.EstimatedMapRequests {
		t.Fatalf("precomputed frame hash planner mismatch: realtime=%v windows=%d", realtimeDedup2, len(plans2))
	}
}

func TestKeyframeQualityRetryReordersAndDedupesTimestamps(t *testing.T) {
	// 场景：候选点为 [1000, 2000, 2500, 4000]；1000ms 为黑场，触发 +1500ms 重试变为 2500ms，
	// 既越过 2000ms 又与原 2500ms 碰撞。输出格位必须严格按 AtMS 升序且无重复时间戳。
	extractor := func(_ context.Context, _ string, atMS int64, _ string, w, h int) (image.Image, error) {
		switch atMS {
		case 1000:
			return syntheticSolidFrame(w, h, color.RGBA{0, 0, 0, 255}), nil
		case 2000:
			return syntheticTexturedFrame(w, h, 2), nil
		case 2500:
			return syntheticTexturedFrame(w, h, 7), nil
		default:
			return syntheticTexturedFrame(w, h, 19), nil
		}
	}
	budget := PlanContentKeyframeBudget(60_000, 16.0/9.0, models.ContentAnalysisTierBalanced)
	win := contentWindowPlan{
		WindowIndex: 0,
		StartMS:     0,
		EndMS:       60_000,
		TargetCount: 4,
		SheetCount:  1,
		Candidates:  []int64{1000, 2000, 2500, 4000},
	}
	sheets, frameCount, err := extractAndBuildWindowSheets(context.Background(), extractor, "/unused.mp4", "", 60_000, budget, win, false)
	if err != nil {
		t.Fatalf("extractAndBuildWindowSheets failed: %v", err)
	}
	if frameCount != 3 || len(sheets) != 1 || len(sheets[0].Cells) != 3 {
		t.Fatalf("expected 3 strictly sorted deduped cells, got count=%d cells=%+v", frameCount, sheets[0].Cells)
	}
	wantMS := []int64{2000, 2500, 4000}
	for i, want := range wantMS {
		if sheets[0].Cells[i].MS != want {
			t.Fatalf("cell[%d] expected %dms, got %+v", i, want, sheets[0].Cells)
		}
	}
}
