package services

import (
	"bytes"
	"context"
	"fmt"
	"math"
	"os"
	"os/exec"
	"strconv"
	"sync"
	"sync/atomic"
	"time"
	"video-master/database"
	"video-master/models"
)

const (
	clipVerifySide       = 48
	clipVerifyTileSide   = 6
	clipVerifyFrameBytes = clipVerifySide * clipVerifySide * 3
	clipVerifySamples    = 5
	clipVerifyTimeout    = 30 * time.Second
)

type clipFrameReader func(context.Context, string, float64) ([]byte, error)

// verifyClipPair 用画面结构与空间位置复核哈希候选。只读源文件，既不调用 AI，
// 也不保存抽帧。读取失败必须报错，不能把未经复核的配对当作候选。
//
// parent 是本轮分析的 ctx：用户取消分析时，正在进行的抽帧必须随之中断（IMG-12）。
func (s *CleanupService) verifyClipPair(parent context.Context, full, clip clipSequence, candidate CleanupClipGroup) (bool, error) {
	ok, _, err := s.verifyClipPairWithOffset(parent, full, clip, candidate)
	return ok, err
}

type videoVerifyCropMode uint8

const (
	videoVerifyCropNone videoVerifyCropMode = iota
	videoVerifyCropLeftCenter80
	videoVerifyCropRightCenter80
	videoVerifyCropLeftPortrait916
	videoVerifyCropRightPortrait916
)

type videoVerifyOptions struct {
	Mirrored bool
	CropMode videoVerifyCropMode
}

type videoNearPairVerifier func(context.Context, models.Video, models.Video, int64, int64, int64, int64, videoVerifyOptions) (bool, error)

type videoVerifyCropCacheKey struct{}
type videoVerifyCropSource struct {
	id            uint
	size, modTime int64
}

// The context map is shared by one run's verification workers.
var videoVerifyCropMu sync.Mutex

const (
	videoVerifyPerceptual uint8 = iota
	videoVerifyFrameAligned
	videoVerifyClip
	videoVerifyBatchSize = 32
)

type videoVerifyPairCacheKey struct {
	kind                                   uint8
	leftID, rightID                        uint
	leftSize, leftMod, rightSize, rightMod int64
	mirrored                               bool
	cropMode                               videoVerifyCropMode
	baseOffsetMS                           int64
}

type videoVerifyPairCacheValue struct {
	matched       bool
	refinedOffset float64
}

type videoVerifyResult struct {
	videoVerifyPairCacheValue
	err error
}

// Some optional reads are counted as misses without surfacing an error. Their
// result is still usable this run, but cannot be reused as a definitive verdict.
type videoVerifyIncompleteKey struct{}

func (s *CleanupService) verifyVideoPair(ctx context.Context, key videoVerifyPairCacheKey, verify func(context.Context) (bool, float64, error)) (bool, float64, error) {
	if err := ctx.Err(); err != nil {
		return false, 0, err
	}
	s.mu.Lock()
	cached, ok := s.verifyPairCache[key]
	s.mu.Unlock()
	if ok {
		return cached.matched, cached.refinedOffset, nil
	}
	incomplete := false
	matched, offset, err := verify(context.WithValue(ctx, videoVerifyIncompleteKey{}, &incomplete))
	if err == nil && !incomplete && ctx.Err() == nil {
		s.mu.Lock()
		if s.verifyPairCache == nil {
			s.verifyPairCache = make(map[videoVerifyPairCacheKey]videoVerifyPairCacheValue)
		} else if len(s.verifyPairCache) >= 16384 {
			clear(s.verifyPairCache)
		}
		s.verifyPairCache[key] = videoVerifyPairCacheValue{matched, offset}
		s.mu.Unlock()
	}
	return matched, offset, err
}

func verifyVideoPairBatch(ctx context.Context, count int, verify func(int) (bool, float64, error)) []videoVerifyResult {
	results := make([]videoVerifyResult, count)
	var next atomic.Int64
	var workers sync.WaitGroup
	for range min(4, count) {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for ctx.Err() == nil {
				i := int(next.Add(1)) - 1
				if i >= count {
					return
				}
				matched, offset, err := verify(i)
				results[i] = videoVerifyResult{videoVerifyPairCacheValue{matched, offset}, err}
			}
		}()
	}
	workers.Wait()
	return results
}

func (s *CleanupService) verifyClipPairWithOffset(parent context.Context, full, clip clipSequence, candidate CleanupClipGroup) (bool, float64, error) {
	offset := int(math.Round(candidate.OffsetSeconds / clipFrameIntervalSeconds(clip.intervalMS)))
	positions := clipVerificationPositions(full.hashes, clip.hashes, offset, candidate.mirrored)
	return s.verifyAlignedSequenceFramesWithOptions(parent, full, clip, positions, candidate.OffsetSeconds, videoVerifyOptions{Mirrored: candidate.mirrored})
}

func (s *CleanupService) verifyAlignedSequenceFramesWithOptions(parent context.Context, full, clip clipSequence, positions []int, baseOffsetSeconds float64, opts videoVerifyOptions) (bool, float64, error) {
	if parent == nil {
		parent = s.ctx
	}
	if parent == nil {
		parent = context.Background()
	}
	timeout := s.clipTimeout
	if timeout <= 0 {
		timeout = clipVerifyTimeout
	}
	ctx, cancel := context.WithTimeout(parent, timeout)
	defer cancel()

	intervalSeconds := clipFrameIntervalSeconds(clip.intervalMS)
	seconds := make([]float64, len(positions))
	for i, position := range positions {
		seconds[i] = float64(position) * intervalSeconds
	}
	shifts := []float64{-0.25, 0.25, -0.5, 0.5}
	if intervalSeconds > 1 {
		shifts = append(shifts, -1, 1)
	}
	return verifyVideoSamples(ctx, full, clip, seconds, shifts, baseOffsetSeconds, opts, s.clipFrame)
}

func verifyPerceptualNearDuplicatePair(parent context.Context, left, right models.Video, leftSize, leftMod, rightSize, rightMod int64, opts videoVerifyOptions) (bool, error) {
	ctx, cancel := context.WithTimeout(parent, clipVerifyTimeout)
	defer cancel()
	seconds := []float64{0, 1, 2}
	if duration := min(left.Duration, right.Duration); duration > 0 {
		seconds = []float64{duration * 0.15, duration * 0.325, duration * 0.5, duration * 0.675, duration * 0.85}
	}
	ok, _, err := verifyVideoSamples(ctx,
		clipSequence{video: left, sourceSize: leftSize, sourceMod: leftMod},
		clipSequence{video: right, sourceSize: rightSize, sourceMod: rightMod},
		seconds, []float64{-0.25, 0.25, -0.5, 0.5}, 0, opts, nil)
	return ok, err
}

func clipVerifyRequiredHits(n int) int {
	switch {
	case n <= 3:
		return n
	case n == 4:
		return 3
	default:
		return (n*4 + 4) / 5
	}
}

func verifyVideoSamples(ctx context.Context, left, right clipSequence, seconds, shifts []float64, base float64, opts videoVerifyOptions, reader clipFrameReader) (bool, float64, error) {
	if err := checkClipVerificationSources(left, right); err != nil {
		return false, base, err
	}
	if err := ctx.Err(); err != nil {
		return false, base, err
	}
	if len(seconds) < 3 {
		return false, base, nil
	}

	readers := [2]clipFrameReader{reader, reader}
	if reader == nil {
		filters, comparable := videoVerifyFilters(ctx, left, right, opts.CropMode)
		if err := ctx.Err(); err != nil {
			return false, base, err
		}
		if !comparable {
			return false, base, nil
		}
		for side, filter := range filters {
			readers[side] = func(ctx context.Context, path string, second float64) ([]byte, error) {
				return readClipRGBFrame(ctx, path, second, filter)
			}
		}
	}

	rightFrames := make([][]byte, len(seconds))
	required := clipVerifyRequiredHits(len(seconds))
	hits, offset := 0, base
	for i, second := range seconds {
		a, err := readers[0](ctx, left.video.Path, second+base)
		if err != nil || len(a) != clipVerifyFrameBytes {
			return false, base, clipVerificationReadError(ctx, left.video.ID)
		}
		b, err := readers[1](ctx, right.video.Path, second)
		if err != nil || len(b) != clipVerifyFrameBytes {
			return false, base, clipVerificationReadError(ctx, right.video.ID)
		}
		if opts.Mirrored {
			mirrored := make([]byte, len(b))
			for y := 0; y < clipVerifySide; y++ {
				for x := 0; x < clipVerifySide; x++ {
					dst, src := 3*(y*clipVerifySide+x), 3*(y*clipVerifySide+clipVerifySide-1-x)
					copy(mirrored[dst:dst+3], b[src:src+3])
				}
			}
			b = mirrored
		}
		rightFrames[i] = b
		if clipRGBFramesMatch(a, b) {
			hits++
		}
	}
	if hits < required {
		for _, shift := range shifts {
			shiftMisses := 0
			for i, second := range seconds {
				target := second + base + shift
				if target < 0 || (left.video.Duration > 0 && target >= left.video.Duration) {
					shiftMisses++
				} else {
					frame, err := readers[0](ctx, left.video.Path, target)
					if ctx.Err() != nil {
						return false, base, clipVerificationReadError(ctx, left.video.ID)
					}
					// shift=0 已确认文件完整可读；边缘相位偏移触发 EOF 等读帧失败只记该点失配，
					// 不把正常不匹配的候选误报为复核 I/O 跳过。
					if err != nil || len(frame) != clipVerifyFrameBytes {
						if incomplete, ok := ctx.Value(videoVerifyIncompleteKey{}).(*bool); ok {
							*incomplete = true
						}
						shiftMisses++
					} else if !clipRGBFramesMatch(frame, rightFrames[i]) {
						shiftMisses++
					}
				}
				if shiftMisses > len(seconds)-required {
					break
				}
			}
			if shiftMisses <= len(seconds)-required {
				hits, offset = len(seconds)-shiftMisses, base+shift
				break
			}
		}
	}
	if err := ctx.Err(); err != nil {
		return false, base, err
	}
	if err := checkClipVerificationSources(left, right); err != nil {
		return false, base, err
	}
	if hits < required {
		return false, base, nil
	}
	return true, offset, nil
}

func videoVerifyFilters(ctx context.Context, left, right clipSequence, mode videoVerifyCropMode) ([2]string, bool) {
	cache, _ := ctx.Value(videoVerifyCropCacheKey{}).(map[videoVerifyCropSource]videoContentCropRect)
	var crops [2]videoContentCropRect
	var aspects [2]float64
	var filters [2]string
	for side, seq := range [...]clipSequence{left, right} {
		key := videoVerifyCropSource{seq.video.ID, seq.sourceSize, seq.sourceMod}
		videoVerifyCropMu.Lock()
		crop, cached := cache[key]
		videoVerifyCropMu.Unlock()
		if !cached && cache == nil && database.DB != nil {
			crop, cached = loadPersistedVideoCropRect(ctx, key.id, key.size, key.modTime)
		}
		if !cached {
			var detected bool
			crop, detected = detectVideoContentCrop(ctx, seq.video.Path, seq.video.Duration)
			if cache != nil && detected {
				videoVerifyCropMu.Lock()
				cache[key] = crop
				videoVerifyCropMu.Unlock()
			}
			if !detected {
				if incomplete, ok := ctx.Value(videoVerifyIncompleteKey{}).(*bool); ok {
					*incomplete = true
				}
			}
		}
		crops[side], aspects[side], filters[side] = crop, crop.contentAspect(), crop.ffmpegSARCropPrefix()
	}
	difference := func(a, b float64) float64 { return math.Abs(a-b) / max(a, b) }
	if mode == videoVerifyCropNone {
		return filters, aspects[0] <= 0 || aspects[1] <= 0 || difference(aspects[0], aspects[1]) <= 0.08
	}
	side := 0
	if mode == videoVerifyCropRightCenter80 || mode == videoVerifyCropRightPortrait916 {
		side = 1
	}
	if crop := crops[side]; !crop.Applied && crop.DisplayW > 0 && crop.DisplayH > 0 {
		filters[side] = fmt.Sprintf("scale=%d:%d:flags=area,setsar=1,", crop.DisplayW, crop.DisplayH)
	}
	w, h := crops[side].DisplayW, crops[side].DisplayH
	if crops[side].Applied {
		w, h = crops[side].W, crops[side].H
	}
	target := aspects[1-side]
	if mode == videoVerifyCropLeftPortrait916 || mode == videoVerifyCropRightPortrait916 {
		if target <= 0 {
			target = videoDedupPortraitAspect
		}
	} else if aspects[side] <= 0 || target <= 0 || difference(aspects[side], target) <= 0.08 {
		filters[side] += "crop=round(iw*0.8):round(ih*0.8):exact=1,"
		return filters, w <= 0 || h <= 0 || target <= 0 ||
			difference(math.Round(float64(w)*videoDedupCenterCropRatio)/math.Round(float64(h)*videoDedupCenterCropRatio), target) <= 0.12
	}
	filters[side] += fmt.Sprintf("crop='min(iw,round(ih*%.9f))':'min(ih,round(iw/%.9f))':exact=1,", target, target)
	if w > 0 && h > 0 && aspects[1-side] > 0 {
		cropped := min(float64(w), math.Round(float64(h)*target)) / min(float64(h), math.Round(float64(w)/target))
		return filters, difference(cropped, aspects[1-side]) <= 0.12
	}
	return filters, true
}

func clipVerificationReadError(ctx context.Context, videoID uint) error {
	if err := ctx.Err(); err != nil {
		return fmt.Errorf("截取片段画面复核中止（视频 %d）：%w", videoID, err)
	}
	return fmt.Errorf("截取片段画面复核失败：无法读取视频 %d 的对应画面，请检查文件与 ffmpeg", videoID)
}

func checkClipVerificationSources(sequences ...clipSequence) error {
	for _, sequence := range sequences {
		info, err := os.Stat(sequence.video.Path)
		if err != nil || !info.Mode().IsRegular() {
			return fmt.Errorf("截取片段画面复核失败：视频 %d 的文件不可用", sequence.video.ID)
		}
		if info.Size() != sequence.sourceSize || info.ModTime().UnixNano() != sequence.sourceMod {
			return fmt.Errorf("截取片段画面复核失败：视频 %d 已变化，请补全帧哈希后重新分析", sequence.video.ID)
		}
	}
	return nil
}

// clipVerificationPositions 从已命中的位置均匀取样，不能只验证共同片头。
func clipVerificationPositions(full, clip []uint64, offset int, mirrored bool) []int {
	if offset < 0 || offset+len(clip) > len(full) {
		return nil
	}
	matched := make([]int, 0, len(clip))
	for index, hash := range clip {
		if mirrored {
			hash = mirrorVerticalDHash64(hash)
		}
		if clipFrameMatches(full[offset+index], hash) {
			matched = append(matched, index)
		}
	}
	count := min(clipVerifySamples, len(matched))
	positions := make([]int, count)
	for index := range positions {
		positions[index] = matched[index*(len(matched)-1)/max(1, count-1)]
	}
	return positions
}

// clipRGBFramesMatch compares brightness structure and, for normally colored
// frames, spatial color differences after removing the global bias.
func clipRGBFramesMatch(left, right []byte) bool {
	if len(left) != clipVerifyFrameBytes || len(right) != clipVerifyFrameBytes {
		return false
	}
	const pixels = clipVerifySide * clipVerifySide
	const tilesPerRow = clipVerifySide / clipVerifyTileSide
	var total clipStructureStats
	var tiles [tilesPerRow * tilesPerRow]clipStructureStats
	var biasSum [3]int
	var chromaLeft, chromaRight int
	for pixel := 0; pixel < pixels; pixel++ {
		i := pixel * 3
		ar, ag, ab := int(left[i]), int(left[i+1]), int(left[i+2])
		br, bg, bb := int(right[i]), int(right[i+1]), int(right[i+2])
		a, b := float64(77*ar+150*ag+29*ab)/256, float64(77*br+150*bg+29*bb)/256
		total.add(a, b)
		tile := (pixel/clipVerifySide/clipVerifyTileSide)*tilesPerRow + (pixel%clipVerifySide)/clipVerifyTileSide
		tiles[tile].add(a, b)
		chromaLeft += absInt(ar-ag) + absInt(ag-ab) + absInt(ab-ar)
		chromaRight += absInt(br-bg) + absInt(bg-bb) + absInt(bb-br)
		biasSum[0] += ar - br
		biasSum[1] += ag - bg
		biasSum[2] += ab - bb
	}
	totalCorr := total.correlation()
	if totalCorr < 0.92 {
		return false
	}
	informative, matched := 0, 0
	for _, tile := range tiles {
		if tile.varianceLeft() < 9 && tile.varianceRight() < 9 {
			continue
		}
		informative++
		if tile.correlation() >= 0.82 {
			matched++
		}
	}
	if informative < 10 || matched*100 < informative*80 {
		return false
	}
	lo, hi := min(chromaLeft, chromaRight), max(chromaLeft, chromaRight)
	biasRange := max(biasSum[0], biasSum[1], biasSum[2]) - min(biasSum[0], biasSum[1], biasSum[2])
	if lo < 6*3*pixels || hi*10 > lo*22 || biasRange > 14*pixels {
		return totalCorr >= 0.93 && matched*100 >= informative*82
	}
	var residualSum int64
	outliers := 0
	for i := 0; i < len(left); i += 3 {
		maxResidual := 0
		for c, bias := range biasSum {
			residual := absInt((int(left[i+c])-int(right[i+c]))*pixels - bias)
			residualSum += int64(residual)
			maxResidual = max(maxResidual, residual)
		}
		if maxResidual > 42*pixels {
			outliers++
		}
	}
	return residualSum <= 22*3*pixels*pixels && outliers*100 <= pixels*15
}

type clipStructureStats struct {
	count, left, right, leftSquare, rightSquare, product float64
}

func (s *clipStructureStats) add(left, right float64) {
	s.count++
	s.left += left
	s.right += right
	s.leftSquare += left * left
	s.rightSquare += right * right
	s.product += left * right
}

func (s clipStructureStats) varianceLeft() float64 {
	return s.leftSquare/s.count - (s.left/s.count)*(s.left/s.count)
}
func (s clipStructureStats) varianceRight() float64 {
	return s.rightSquare/s.count - (s.right/s.count)*(s.right/s.count)
}
func (s clipStructureStats) correlation() float64 {
	left, right := s.varianceLeft(), s.varianceRight()
	if left < 9 || right < 9 {
		return 0
	}
	covariance := s.product/s.count - (s.left/s.count)*(s.right/s.count)
	return covariance / math.Sqrt(left*right)
}

// readClipRGBFrame 精确读取指定时点。不能复用近重复抽帧的“回退到更早
// 位置”，因为这里核对的是同一时间偏移下的画面。
func readClipRGBFrame(ctx context.Context, path string, second float64, filter string) ([]byte, error) {
	ffmpegBin, err := findThumbnailFFmpeg()
	if err != nil {
		return nil, err
	}
	command := exec.CommandContext(ctx, ffmpegBin,
		"-v", "error", "-nostdin", "-ss", strconv.FormatFloat(second, 'f', 3, 64),
		"-i", path, "-map", "0:V:0", "-frames:v", "1",
		"-vf", filter+fmt.Sprintf("scale=%d:%d:flags=area", clipVerifySide, clipVerifySide),
		"-pix_fmt", "rgb24", "-threads:v", "1", "-f", "rawvideo", "pipe:1")
	hideSubprocessWindow(command)
	var output bytes.Buffer
	command.Stdout = &output
	if err := command.Run(); err != nil {
		return nil, err
	}
	if output.Len() != clipVerifyFrameBytes {
		return nil, fmt.Errorf("抽帧字节数 %d，期望 %d", output.Len(), clipVerifyFrameBytes)
	}
	return output.Bytes(), nil
}
