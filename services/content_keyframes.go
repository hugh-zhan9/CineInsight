package services

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	"io"
	"math"
	"math/bits"
	"os/exec"
	"sort"
	"strconv"
	"sync"
	"time"
	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

const (
	contentQualityGrayW        = 96
	contentQualityGrayH        = 54
	contentQualityLapThreshold = 18.0
	contentQualityRetryShiftMS = 1500
	contentDHashStaticHamming  = 6
	contentDHashShotPeakMin    = 14
	contentFrameTimeout        = 10 * time.Second
	contentFrameMaxBytes       = 2 << 20
	contentFramePoolSize       = 2
	contentMediumCutoffMS      = 30 * 60 * 1000
	contentLongHourCutoffMS    = 60 * 60 * 1000
)

// ContentKeyframeBudget 描述自适应采样、拼图与 Zoom-in 预算。
type ContentKeyframeBudget struct {
	Grid                 ContactSheetGridSpec
	QualityTier          string
	TargetFrames         int
	TargetSheets         int
	SheetsPerWindow      int
	EstimatedMapRequests int
	ZoomFrameBudget      int
	MaxStaticGapMS       int64
}

// PlanContentKeyframeBudget 按时长分档 × 质量档位计算自适应采样与拼图预算（01 §2.1.2）。
func PlanContentKeyframeBudget(durationMS int64, aspect float64, qualityTier string) ContentKeyframeBudget {
	tier := NormalizeContentAnalysisQualityTier(qualityTier)
	if durationMS <= 0 {
		durationMS = 1000
	}
	grid := ContactSheetGridSpecFor(durationMS, aspect)
	durSec := float64(durationMS) / 1000.0
	durMin := durSec / 60.0

	var (
		sheets          int
		sheetsPerWindow int
		zoomBudget      int
		maxStaticGapMS  int64
	)

	switch {
	case durationMS < contentShortVideoCutoffMS:
		baseSheets := clampInt(int(math.Ceil(durSec/45.0)), 1, 3)
		switch tier {
		case models.ContentAnalysisTierEconomy:
			sheets = clampInt(int(math.Round(float64(baseSheets)*0.65)), 1, 2)
			zoomBudget = 0
		case models.ContentAnalysisTierDetailed:
			sheets = clampInt(int(math.Ceil(float64(baseSheets)*1.35)), 1, 4)
			zoomBudget = 4
		default:
			sheets = baseSheets
			zoomBudget = 2
		}
		sheetsPerWindow = min(sheets, 3)
		maxStaticGapMS = 30_000

	case durationMS < contentMediumCutoffMS:
		baseSheets := clampInt(int(math.Ceil((10.0+1.3*durMin)/9.0)), 2, 6)
		switch tier {
		case models.ContentAnalysisTierEconomy:
			sheets = clampInt(int(math.Round(float64(baseSheets)*0.65)), 2, 4)
			zoomBudget = 0
		case models.ContentAnalysisTierDetailed:
			sheets = clampInt(int(math.Ceil(float64(baseSheets)*1.35)), 2, 8)
			zoomBudget = 6
		default:
			sheets = baseSheets
			zoomBudget = 4
		}
		sheetsPerWindow = 1
		maxStaticGapMS = 90_000

	default:
		baseSheets := clampInt(6+int(math.Ceil(math.Max(0, durMin-30.0)/25.0)), 6, 12)
		switch tier {
		case models.ContentAnalysisTierEconomy:
			sheets = clampInt(int(math.Round(float64(baseSheets)*0.65)), 4, 8)
			sheetsPerWindow = 2
			zoomBudget = 0
		case models.ContentAnalysisTierDetailed:
			sheets = clampInt(int(math.Ceil(float64(baseSheets)*1.35)), 8, 16)
			sheetsPerWindow = 2
			zoomBudget = 8
		default:
			sheets = baseSheets
			if durationMS > contentLongHourCutoffMS {
				sheetsPerWindow = 2
			} else {
				sheetsPerWindow = 1
			}
			zoomBudget = 4
		}
		maxStaticGapMS = 180_000
	}

	if sheetsPerWindow <= 0 {
		sheetsPerWindow = 1
	}
	mapRequests := (sheets + sheetsPerWindow - 1) / sheetsPerWindow
	return ContentKeyframeBudget{
		Grid:                 grid,
		QualityTier:          tier,
		TargetFrames:         sheets * grid.Capacity(),
		TargetSheets:         sheets,
		SheetsPerWindow:      sheetsPerWindow,
		EstimatedMapRequests: mapRequests,
		ZoomFrameBudget:      zoomBudget,
		MaxStaticGapMS:       maxStaticGapMS,
	}
}

func clampInt(v, low, high int) int {
	if v < low {
		return low
	}
	if v > high {
		return high
	}
	return v
}

// contentWindowPlan 描述单个 Map 窗口的时间范围与待抽候选时间戳。
type contentWindowPlan struct {
	WindowIndex int
	StartMS     int64
	EndMS       int64
	TargetCount int
	SheetCount  int
	Candidates  []int64
}

// PlanContentWindowPlans 为全片规划 Map 窗口与候选采样点：
// 优先复用已有新鲜 VideoStructureSegment / VideoFrameHashSequence（若存在），
// 否则按嵌入章节边界 + 3% 边缘避让均匀过采样（15% 冗余供去黑/去糊/实时 dHash 去重）。
func PlanContentWindowPlans(ctx context.Context, db *gorm.DB, video models.Video, size, mtimeNS, durationMS int64, budget ContentKeyframeBudget) ([]contentWindowPlan, bool) {
	if durationMS <= 0 {
		durationMS = 1000
	}
	sourceVer := videoSourceVersion(video.ID, size, mtimeNS)
	frameHashes, frameIntervalMS := loadFreshFrameHashSequence(ctx, db, video.ID, size, mtimeNS)
	usedPrecomputedDedup := len(frameHashes) > 0 && frameIntervalMS > 0

	var candidates []int64
	if segs := loadFreshStructureSegments(ctx, db, video.ID, sourceVer, durationMS); len(segs) > 0 {
		candidates = pickFromStructureSegments(segs, durationMS, budget.TargetFrames)
		if usedPrecomputedDedup {
			candidates = dedupWithPrecomputedDHashes(candidates, frameHashes, frameIntervalMS, durationMS, budget.TargetFrames, budget.MaxStaticGapMS)
		}
	} else if usedPrecomputedDedup {
		candidates = pickFromFrameHashes(frameHashes, frameIntervalMS, durationMS, budget.TargetFrames, budget.MaxStaticGapMS)
	} else {
		embedded := loadFreshEmbeddedChapterStarts(ctx, db, video.ID, size, mtimeNS, durationMS)
		oversampled := max(budget.TargetFrames, int(math.Ceil(float64(budget.TargetFrames)*1.15)))
		candidates = planUniformFallbackTimestamps(durationMS, oversampled, embedded)
	}

	candidates = normalizeCandidateTimestamps(candidates, durationMS)
	if len(candidates) == 0 {
		candidates = []int64{min(durationMS/2, max(int64(0), durationMS-1))}
	}
	return partitionWindowPlans(candidates, durationMS, budget), !usedPrecomputedDedup
}

func loadFreshStructureSegments(ctx context.Context, db *gorm.DB, videoID uint, sourceVersion string, durationMS int64) []models.VideoStructureSegment {
	if db == nil {
		return nil
	}
	silent := db.WithContext(ctx).Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
	var state models.VideoStructureState
	if err := silent.Where("video_id = ?", videoID).First(&state).Error; err != nil {
		return nil
	}
	if state.PublishedGeneration == nil || state.PublishedSourceVersion != sourceVersion {
		return nil
	}
	var segs []models.VideoStructureSegment
	if err := silent.Where("state_id = ? AND generation = ?", state.ID, *state.PublishedGeneration).
		Order("position ASC").Find(&segs).Error; err != nil || !validStructureSegments(segs, durationMS) {
		return nil
	}
	return segs
}

func loadFreshFrameHashSequence(ctx context.Context, db *gorm.DB, videoID uint, size, mtimeNS int64) ([]uint64, int64) {
	if db == nil {
		return nil, 0
	}
	silent := db.WithContext(ctx).Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
	var row models.VideoFrameHashSequence
	if err := silent.Where("video_id = ?", videoID).First(&row).Error; err != nil {
		return nil, 0
	}
	if row.LastError != "" || row.FrameCount <= 0 || row.IntervalMS <= 0 || row.SourceSize != size || row.SourceModTimeNS != mtimeNS {
		return nil, 0
	}
	hashes := decodeFrameHashes(row.Hashes)
	if len(hashes) == 0 {
		return nil, 0
	}
	return hashes, int64(row.IntervalMS)
}

func loadFreshEmbeddedChapterStarts(ctx context.Context, db *gorm.DB, videoID uint, size, mtimeNS, durationMS int64) []int64 {
	if db == nil {
		return nil
	}
	silent := db.WithContext(ctx).Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)})
	var meta models.VideoTechnicalMetadata
	if err := silent.Select("chapters_json", "successful_source_size", "successful_source_mod_time_ns").
		Where("video_id = ?", videoID).First(&meta).Error; err != nil || meta.ChaptersJSON == nil {
		return nil
	}
	if meta.SuccessfulSourceSize == nil || meta.SuccessfulSourceModTimeNS == nil ||
		*meta.SuccessfulSourceSize != size || *meta.SuccessfulSourceModTimeNS != mtimeNS {
		return nil
	}
	var raw []struct {
		StartMS int64 `json:"start_ms"`
		EndMS   int64 `json:"end_ms"`
	}
	if json.Unmarshal([]byte(*meta.ChaptersJSON), &raw) != nil {
		return nil
	}
	out := make([]int64, 0, len(raw))
	for _, ch := range raw {
		if ch.StartMS >= 0 && ch.StartMS < durationMS {
			// 取章节起播后 1.5s（不越界）避开纯黑切场。
			pt := min(ch.StartMS+1500, max(ch.StartMS, durationMS-1))
			if ch.EndMS > ch.StartMS && pt >= ch.EndMS {
				pt = ch.StartMS + (ch.EndMS-ch.StartMS)/2
			}
			out = append(out, pt)
		}
	}
	return out
}

func pickFromStructureSegments(segs []models.VideoStructureSegment, durationMS int64, target int) []int64 {
	if target <= 0 || len(segs) == 0 {
		return nil
	}
	weight := func(s models.VideoStructureSegment) float64 {
		switch s.Basis {
		case "embedded":
			return 2.0
		case "change":
			return max(0.2, s.Score)
		default:
			return 0.1
		}
	}
	chosen := make([]int64, 0, target)
	if len(segs) <= target {
		for _, seg := range segs {
			chosen = append(chosen, seg.RepresentativeMS)
		}
		// 段数不足目标数时在最长段落内部细分补点。
		for len(chosen) < target {
			chosen = append(chosen, largestGapMidpoint(chosen, durationMS))
		}
		return chosen
	}
	// 分层时间桶配额：B = min(target, 12)，每桶先保底 1 个最高权重段。
	buckets := min(target, 12)
	pickedIdx := make([]bool, len(segs))
	for b := 0; b < buckets; b++ {
		bStart := int64(b) * durationMS / int64(buckets)
		bEnd := int64(b+1) * durationMS / int64(buckets)
		bestIdx := -1
		bestW := -1.0
		for i, seg := range segs {
			if pickedIdx[i] {
				continue
			}
			if seg.RepresentativeMS >= bStart && (seg.RepresentativeMS < bEnd || (b == buckets-1 && seg.RepresentativeMS <= bEnd)) {
				if w := weight(seg); w > bestW {
					bestW, bestIdx = w, i
				}
			}
		}
		if bestIdx >= 0 {
			pickedIdx[bestIdx] = true
			chosen = append(chosen, segs[bestIdx].RepresentativeMS)
		}
	}
	// 剩余配额按权重降序补齐。
	remaining := make([]int, 0, len(segs))
	for i := range segs {
		if !pickedIdx[i] {
			remaining = append(remaining, i)
		}
	}
	sort.SliceStable(remaining, func(i, j int) bool {
		return weight(segs[remaining[i]]) > weight(segs[remaining[j]])
	})
	for _, idx := range remaining {
		if len(chosen) >= target {
			break
		}
		chosen = append(chosen, segs[idx].RepresentativeMS)
	}
	return chosen
}

func pickFromFrameHashes(hashes []uint64, intervalMS, durationMS int64, target int, maxStaticGapMS int64) []int64 {
	if len(hashes) == 0 || intervalMS <= 0 || target <= 0 {
		return nil
	}
	minGapMS := max(int64(2000), durationMS/int64(max(target*2, 1)))
	type peak struct {
		ms   int64
		dist int
	}
	peaks := make([]peak, 0)
	var lastPeakMS int64 = -minGapMS
	for i := 1; i < len(hashes); i++ {
		if !clipHashInformative(hashes[i]) || !clipHashInformative(hashes[i-1]) {
			continue
		}
		d := bits.OnesCount64(hashes[i] ^ hashes[i-1])
		ms := min(int64(i+1)*intervalMS, max(int64(0), durationMS-1))
		if d >= contentDHashShotPeakMin && ms-lastPeakMS >= minGapMS {
			peaks = append(peaks, peak{ms: ms, dist: d})
			lastPeakMS = ms
		}
	}
	chosen := make([]int64, 0, target)
	buckets := min(target, 12)
	usedPeak := make([]bool, len(peaks))
	for b := 0; b < buckets; b++ {
		bStart := int64(b) * durationMS / int64(buckets)
		bEnd := int64(b+1) * durationMS / int64(buckets)
		best := -1
		for i, p := range peaks {
			if usedPeak[i] {
				continue
			}
			if p.ms >= bStart && (p.ms < bEnd || (b == buckets-1 && p.ms <= bEnd)) {
				if best < 0 || p.dist > peaks[best].dist {
					best = i
				}
			}
		}
		if best >= 0 {
			usedPeak[best] = true
			chosen = append(chosen, peaks[best].ms)
		}
	}
	sort.SliceStable(peaks, func(i, j int) bool { return peaks[i].dist > peaks[j].dist })
	for _, p := range peaks {
		if len(chosen) >= target {
			break
		}
		if !containsCloseTimestamp(chosen, p.ms, minGapMS/2) {
			chosen = append(chosen, p.ms)
		}
	}
	for len(chosen) < target {
		chosen = append(chosen, largestGapMidpoint(chosen, durationMS))
	}
	return dedupWithPrecomputedDHashes(chosen, hashes, intervalMS, durationMS, target, maxStaticGapMS)
}

func dedupWithPrecomputedDHashes(candidates []int64, hashes []uint64, intervalMS, durationMS int64, target int, maxStaticGapMS int64) []int64 {
	if len(candidates) <= 1 || len(hashes) == 0 || intervalMS <= 0 {
		return candidates
	}
	sorted := normalizeCandidateTimestamps(candidates, durationMS)
	kept := make([]int64, 0, len(sorted))
	hashAt := func(ms int64) (uint64, bool) {
		idx := int(ms / intervalMS)
		if idx < 0 {
			idx = 0
		}
		if idx >= len(hashes) {
			idx = len(hashes) - 1
		}
		return hashes[idx], clipHashInformative(hashes[idx])
	}
	for _, ms := range sorted {
		if len(kept) > 0 && ms-kept[len(kept)-1] < maxStaticGapMS {
			prevH, prevOK := hashAt(kept[len(kept)-1])
			currH, currOK := hashAt(ms)
			if prevOK && currOK && bits.OnesCount64(prevH^currH) <= contentDHashStaticHamming {
				continue
			}
		}
		kept = append(kept, ms)
	}
	for len(kept) < target {
		mid := largestGapMidpoint(kept, durationMS)
		if containsCloseTimestamp(kept, mid, 500) {
			break
		}
		kept = append(kept, mid)
		sort.Slice(kept, func(i, j int) bool { return kept[i] < kept[j] })
	}
	return kept
}

func planUniformFallbackTimestamps(durationMS int64, count int, embedded []int64) []int64 {
	if durationMS <= 0 || count <= 0 {
		return nil
	}
	startMS := int64(float64(durationMS) * 0.03)
	endMS := int64(float64(durationMS) * 0.97)
	if endMS <= startMS {
		startMS = 0
		endMS = max(int64(0), durationMS-1)
	}
	out := make([]int64, 0, count+len(embedded))
	minGap := max(int64(1000), (endMS-startMS)/int64(max(count*2, 1)))
	for _, pt := range embedded {
		if pt >= 0 && pt < durationMS && !containsCloseTimestamp(out, pt, minGap) {
			out = append(out, pt)
			if len(out) >= count/2 {
				break
			}
		}
	}
	need := count - len(out)
	if need > 0 {
		if need == 1 {
			out = append(out, startMS+(endMS-startMS)/2)
		} else {
			span := endMS - startMS
			for i := 0; i < need; i++ {
				pt := startMS + (span*int64(i))/int64(need-1)
				out = append(out, pt)
			}
		}
	}
	return normalizeCandidateTimestamps(out, durationMS)
}

func normalizeCandidateTimestamps(points []int64, durationMS int64) []int64 {
	if len(points) == 0 || durationMS <= 0 {
		return nil
	}
	maxMS := max(int64(0), durationMS-1)
	cp := make([]int64, 0, len(points))
	for _, p := range points {
		if p < 0 {
			p = 0
		}
		if p > maxMS {
			p = maxMS
		}
		cp = append(cp, p)
	}
	sort.Slice(cp, func(i, j int) bool { return cp[i] < cp[j] })
	out := cp[:0]
	for _, p := range cp {
		if len(out) == 0 || p > out[len(out)-1] {
			out = append(out, p)
		}
	}
	return out
}

func largestGapMidpoint(points []int64, durationMS int64) int64 {
	if durationMS <= 1 {
		return 0
	}
	sorted := normalizeCandidateTimestamps(points, durationMS)
	if len(sorted) == 0 {
		return durationMS / 2
	}
	bestStart := int64(0)
	bestEnd := sorted[0]
	bestGap := bestEnd - bestStart
	for i := 1; i < len(sorted); i++ {
		if gap := sorted[i] - sorted[i-1]; gap > bestGap {
			bestGap = gap
			bestStart = sorted[i-1]
			bestEnd = sorted[i]
		}
	}
	if tailGap := (durationMS - 1) - sorted[len(sorted)-1]; tailGap > bestGap {
		bestStart = sorted[len(sorted)-1]
		bestEnd = durationMS - 1
	}
	mid := bestStart + (bestEnd-bestStart)/2
	if mid >= durationMS {
		mid = durationMS - 1
	}
	return mid
}

func containsCloseTimestamp(points []int64, target, tol int64) bool {
	for _, p := range points {
		diff := p - target
		if diff < 0 {
			diff = -diff
		}
		if diff <= tol {
			return true
		}
	}
	return false
}

func partitionWindowPlans(candidates []int64, durationMS int64, budget ContentKeyframeBudget) []contentWindowPlan {
	totalWindows := max(1, budget.EstimatedMapRequests)
	if durationMS < int64(totalWindows) {
		totalWindows = 1
	}
	plans := make([]contentWindowPlan, 0, totalWindows)
	capPerSheet := budget.Grid.Capacity()
	for w := 0; w < totalWindows; w++ {
		wStart := int64(w) * durationMS / int64(totalWindows)
		wEnd := int64(w+1) * durationMS / int64(totalWindows)
		if wEnd <= wStart {
			wEnd = min(durationMS, wStart+1)
		}
		sheetsInWin := budget.SheetsPerWindow
		if w == totalWindows-1 {
			used := w * budget.SheetsPerWindow
			if rem := budget.TargetSheets - used; rem > 0 && rem < sheetsInWin {
				sheetsInWin = rem
			}
		}
		targetCount := sheetsInWin * capPerSheet
		winCands := make([]int64, 0, targetCount+2)
		for _, pt := range candidates {
			if pt >= wStart && (pt < wEnd || (w == totalWindows-1 && pt <= wEnd)) {
				winCands = append(winCands, pt)
			}
		}
		if len(winCands) == 0 {
			winCands = append(winCands, wStart+(wEnd-wStart)/2)
		}
		plans = append(plans, contentWindowPlan{
			WindowIndex: w,
			StartMS:     wStart,
			EndMS:       wEnd,
			TargetCount: targetCount,
			SheetCount:  sheetsInWin,
			Candidates:  winCands,
		})
	}
	return plans
}

// contentFrameQualityMetrics 保存 Go 原生 96x54 灰度质量分析指标与实时 dHash。
type contentFrameQualityMetrics struct {
	BlackFrame bool
	WhiteFlash bool
	LapEnergy  float64
	DHash      uint64
	DHashOK    bool
}

func (m contentFrameQualityMetrics) isLowQuality() bool {
	return m.BlackFrame || m.WhiteFlash || m.LapEnergy < contentQualityLapThreshold
}

// evaluateContentFrameQuality 在 Go 内存中计算 96x54 灰度图的黑场/白闪/拉普拉斯清晰度与 dHash。
func evaluateContentFrameQuality(img image.Image) contentFrameQualityMetrics {
	if img == nil {
		return contentFrameQualityMetrics{BlackFrame: true}
	}
	scaled := scaleImageBilinear(img, contentQualityGrayW, contentQualityGrayH)
	gray := make([]byte, contentQualityGrayW*contentQualityGrayH)
	blackCount, whiteCount := 0, 0
	for y := 0; y < contentQualityGrayH; y++ {
		row := y * scaled.Stride
		for x := 0; x < contentQualityGrayW; x++ {
			i := row + x*4
			// ITU-R BT.601 近似亮度
			luma := byte((299*int(scaled.Pix[i+0]) + 587*int(scaled.Pix[i+1]) + 114*int(scaled.Pix[i+2]) + 500) / 1000)
			gray[y*contentQualityGrayW+x] = luma
			if luma < 14 {
				blackCount++
			}
			if luma > 245 {
				whiteCount++
			}
		}
	}
	totalPixels := float64(len(gray))
	var energy float64
	innerPixels := float64((contentQualityGrayW - 2) * (contentQualityGrayH - 2))
	for y := 1; y < contentQualityGrayH-1; y++ {
		for x := 1; x < contentQualityGrayW-1; x++ {
			idx := y*contentQualityGrayW + x
			v := int(gray[idx])
			lap := float64(4*v - int(gray[idx-1]) - int(gray[idx+1]) - int(gray[idx-contentQualityGrayW]) - int(gray[idx+contentQualityGrayW]))
			energy += lap * lap
		}
	}
	hash, ok := verticalDHashFromGrayRegion(gray, contentQualityGrayW, contentQualityGrayH, 0, 0, contentQualityGrayW, contentQualityGrayH)
	return contentFrameQualityMetrics{
		BlackFrame: float64(blackCount)/totalPixels > 0.92,
		WhiteFlash: float64(whiteCount)/totalPixels > 0.95,
		LapEnergy:  energy / innerPixels,
		DHash:      hash,
		DHashOK:    ok && clipHashInformative(hash),
	}
}

// contentFrameExtractor 是单帧抽取函数注入点（生产走 fast-seek ffmpeg，单测可注入合成图）。
type contentFrameExtractor func(ctx context.Context, srcPath string, atMS int64, cropPrefix string, maxW, maxH int) (image.Image, error)

func ffmpegExtractSingleFrame(ctx context.Context, srcPath string, atMS int64, cropPrefix string, maxW, maxH int) (image.Image, error) {
	binary, err := findThumbnailFFmpeg()
	if err != nil {
		return nil, err
	}
	frameCtx, cancel := context.WithTimeout(ctx, contentFrameTimeout)
	defer cancel()
	if atMS < 0 {
		atMS = 0
	}
	vf := fmt.Sprintf("%sscale=%d:%d:force_original_aspect_ratio=decrease:flags=bicubic", cropPrefix, maxW, maxH)
	cmd := exec.CommandContext(frameCtx, binary,
		"-nostdin", "-hide_banner", "-v", "error",
		"-fflags", "+discardcorrupt",
		"-ss", strconv.FormatFloat(float64(atMS)/1000.0, 'f', 3, 64),
		"-i", srcPath,
		"-map", "0:V:0", "-an", "-sn", "-dn",
		"-frames:v", "1",
		"-threads:v", "2",
		"-vf", vf,
		"-f", "image2", "-c:v", "mjpeg", "-q:v", "4",
		"pipe:1",
	)
	applyEnhancementProcessGroup(cmd)
	cmd.Cancel = func() error {
		killEnhancementProcessGroup(cmd)
		return nil
	}
	cmd.WaitDelay = 3 * time.Second

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	var stderrBuf bytes.Buffer
	cmd.Stderr = &limitedBuffer{buf: &stderrBuf, limit: 1024}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	raw, readErr := io.ReadAll(io.LimitReader(stdout, contentFrameMaxBytes+1))
	waitErr := cmd.Wait()
	if frameCtx.Err() != nil {
		return nil, frameCtx.Err()
	}
	if readErr != nil {
		return nil, readErr
	}
	if waitErr != nil {
		return nil, fmt.Errorf("ffmpeg extract frame failed: %w", waitErr)
	}
	if len(raw) == 0 || len(raw) > contentFrameMaxBytes {
		return nil, errors.New("ffmpeg extracted invalid frame size")
	}
	img, err := jpeg.Decode(bytes.NewReader(raw))
	if err != nil {
		return nil, err
	}
	return img, nil
}

type limitedBuffer struct {
	buf   *bytes.Buffer
	limit int
}

func (l *limitedBuffer) Write(p []byte) (int, error) {
	if l.buf.Len() < l.limit {
		remain := l.limit - l.buf.Len()
		if len(p) > remain {
			_, _ = l.buf.Write(p[:remain])
		} else {
			_, _ = l.buf.Write(p)
		}
	}
	return len(p), nil
}

type extractedContentFrame struct {
	AtMS    int64
	Image   image.Image
	Quality contentFrameQualityMetrics
}

// extractAndBuildWindowSheets 抽取单窗口候选帧（2 协程受控并发），执行去黑/去糊单次 +1500ms 重试
// 与实时 dHash 去重，并合成单窗口 Contact Sheet 列表（全内存）。
func extractAndBuildWindowSheets(
	ctx context.Context,
	extractor contentFrameExtractor,
	srcPath, cropPrefix string,
	durationMS int64,
	budget ContentKeyframeBudget,
	win contentWindowPlan,
	enableRealtimeDedup bool,
) ([]BuiltContactSheet, int, error) {
	if len(win.Candidates) == 0 {
		return nil, 0, errors.New("window has no frame candidates")
	}
	results := make([]extractedContentFrame, len(win.Candidates))
	errs := make([]error, len(win.Candidates))

	sem := make(chan struct{}, contentFramePoolSize)
	var wg sync.WaitGroup
	for idx, atMS := range win.Candidates {
		if ctx.Err() != nil {
			break
		}
		wg.Add(1)
		go func(i int, ts int64) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-ctx.Done():
				errs[i] = ctx.Err()
				return
			}
			img, err := extractor(ctx, srcPath, ts, cropPrefix, budget.Grid.CellW, budget.Grid.CellH)
			if err != nil {
				errs[i] = err
				return
			}
			q := evaluateContentFrameQuality(img)
			chosenTS, chosenImg, chosenQ := ts, img, q
			// 黑场/白闪/极模糊时单次偏移 +1500ms 重抽，保留清晰度更高者（每点至多重试 1 次）。
			if q.isLowQuality() {
				shifted := ts + contentQualityRetryShiftMS
				if shifted < min(win.EndMS, durationMS) && shifted > ts {
					if retryImg, retryErr := extractor(ctx, srcPath, shifted, cropPrefix, budget.Grid.CellW, budget.Grid.CellH); retryErr == nil {
						retryQ := evaluateContentFrameQuality(retryImg)
						if (!retryQ.isLowQuality() && q.isLowQuality()) || retryQ.LapEnergy > q.LapEnergy {
							chosenTS, chosenImg, chosenQ = shifted, retryImg, retryQ
						}
					}
				}
			}
			results[i] = extractedContentFrame{AtMS: chosenTS, Image: chosenImg, Quality: chosenQ}
		}(idx, atMS)
	}
	wg.Wait()
	if ctx.Err() != nil {
		return nil, 0, ctx.Err()
	}

	valid := make([]extractedContentFrame, 0, len(results))
	for i, frame := range results {
		if errs[i] == nil && frame.Image != nil {
			valid = append(valid, frame)
		}
	}
	if len(valid) == 0 {
		for _, err := range errs {
			if err != nil {
				return nil, 0, err
			}
		}
		return nil, 0, errors.New("no frames extracted for window")
	}

	// +1500ms 质量重试可能使帧时间戳越过后续点，先按 AtMS 严格升序排序并合并同毫秒碰撞帧（保留清晰度更高者）。
	sort.SliceStable(valid, func(i, j int) bool {
		return valid[i].AtMS < valid[j].AtMS
	})
	ordered := make([]extractedContentFrame, 0, len(valid))
	for _, frame := range valid {
		if len(ordered) > 0 && ordered[len(ordered)-1].AtMS == frame.AtMS {
			prev := ordered[len(ordered)-1]
			if (!frame.Quality.isLowQuality() && prev.Quality.isLowQuality()) || frame.Quality.LapEnergy > prev.Quality.LapEnergy {
				ordered[len(ordered)-1] = frame
			}
			continue
		}
		ordered = append(ordered, frame)
	}
	valid = ordered

	// 过滤实时 dHash 静态重复帧（仅当有富余帧或非唯一帧时丢弃）。
	deduped := make([]extractedContentFrame, 0, len(valid))
	for _, frame := range valid {
		if enableRealtimeDedup && len(deduped) > 0 && frame.AtMS-deduped[len(deduped)-1].AtMS < budget.MaxStaticGapMS {
			prev := deduped[len(deduped)-1]
			if prev.Quality.DHashOK && frame.Quality.DHashOK &&
				bits.OnesCount64(prev.Quality.DHash^frame.Quality.DHash) <= contentDHashStaticHamming {
				continue
			}
		}
		deduped = append(deduped, frame)
	}
	if len(deduped) == 0 {
		deduped = valid[:1]
	}

	// 若去重后仍多于本窗口目标帧数，按均匀步长下采样到 TargetCount。
	if win.TargetCount > 0 && len(deduped) > win.TargetCount {
		selected := make([]extractedContentFrame, 0, win.TargetCount)
		for i := 0; i < win.TargetCount; i++ {
			pos := int(math.Round(float64(i) * float64(len(deduped)-1) / float64(max(1, win.TargetCount-1))))
			selected = append(selected, deduped[pos])
		}
		deduped = selected
	}

	capPerSheet := budget.Grid.Capacity()
	longVideo := durationMS >= 3600*1000
	sheets := make([]BuiltContactSheet, 0, (len(deduped)+capPerSheet-1)/capPerSheet)
	globalCell := 1
	for start := 0; start < len(deduped); start += capPerSheet {
		end := min(start+capPerSheet, len(deduped))
		cells := make([]ContactSheetCell, 0, end-start)
		for _, f := range deduped[start:end] {
			cells = append(cells, ContactSheetCell{CellIndex: globalCell, AtMS: f.AtMS, Image: f.Image})
			globalCell++
		}
		built, err := BuildContactSheet(budget.Grid, cells, longVideo)
		if err != nil {
			return nil, 0, err
		}
		sheets = append(sheets, built)
	}
	return sheets, len(deduped), nil
}
