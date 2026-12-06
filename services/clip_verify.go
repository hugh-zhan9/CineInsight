package services

import (
	"bytes"
	"context"
	"fmt"
	"math"
	"os"
	"os/exec"
	"strconv"
	"time"
)

const (
	clipVerifySide       = 32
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

func (s *CleanupService) verifyClipPairWithOffset(parent context.Context, full, clip clipSequence, candidate CleanupClipGroup) (bool, float64, error) {
	offset := int(math.Round(candidate.OffsetSeconds / clipFrameIntervalSeconds(clip.intervalMS)))
	positions := clipVerificationPositions(full.hashes, clip.hashes, offset)
	return s.verifyAlignedSequenceFrames(parent, full, clip, positions, candidate.OffsetSeconds)
}

// verifyAlignedSequenceFrames 对 full 与 clip 在给定采样位置做 32×32 RGB 结构复核，
// 支持 ±0.5s / ±1.0s 亚网格恒定相位微调，并返回对齐后的偏移秒数。
func (s *CleanupService) verifyAlignedSequenceFrames(parent context.Context, full, clip clipSequence, positions []int, baseOffsetSeconds float64) (bool, float64, error) {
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
	reader := s.clipFrame
	if reader == nil {
		reader = readClipRGBFrame
	}
	if err := checkClipVerificationSources(full, clip); err != nil {
		return false, baseOffsetSeconds, err
	}
	if len(positions) < 3 {
		return false, baseOffsetSeconds, nil
	}
	intervalSeconds := clipFrameIntervalSeconds(clip.intervalMS)
	rightFrames := make([][]byte, len(positions))
	seconds := make([]float64, len(positions))
	hits := 0
	for i, position := range positions {
		// 使用同一采样网格的时点；末帧不能再加半个间隔，以免落到 EOF。
		second := float64(position) * intervalSeconds
		seconds[i] = second
		left, err := reader(ctx, full.video.Path, second+baseOffsetSeconds)
		if err != nil {
			return false, baseOffsetSeconds, clipVerificationReadError(ctx, full.video.ID)
		}
		right, err := reader(ctx, clip.video.Path, second)
		if err != nil {
			return false, baseOffsetSeconds, clipVerificationReadError(ctx, clip.video.ID)
		}
		if len(left) != clipVerifyFrameBytes || len(right) != clipVerifyFrameBytes {
			return false, baseOffsetSeconds, fmt.Errorf("截取片段画面复核失败：视频 %d/%d 抽帧数据不完整", full.video.ID, clip.video.ID)
		}
		rightFrames[i] = right
		if clipRGBFramesMatch(left, right) {
			hits++
		}
	}
	if err := ctx.Err(); err != nil {
		return false, baseOffsetSeconds, err
	}
	if hits*5 >= len(positions)*4 {
		if err := checkClipVerificationSources(full, clip); err != nil {
			return false, baseOffsetSeconds, err
		}
		return true, baseOffsetSeconds, nil
	}
	// 半数以上命中说明网格已经对齐，只是画面内容本身不符，不盲目试偏移。
	if hits > len(positions)/2 {
		if err := checkClipVerificationSources(full, clip); err != nil {
			return false, baseOffsetSeconds, err
		}
		return false, baseOffsetSeconds, nil
	}
	for _, shift := range []float64{-1.0, 1.0, -0.5, 0.5} {
		if math.Abs(shift) > intervalSeconds/2 {
			continue
		}
		target0 := seconds[0] + baseOffsetSeconds + shift
		if target0 < 0 || (full.video.Duration > 0 && target0 >= full.video.Duration) {
			continue
		}
		left0, err := reader(ctx, full.video.Path, target0)
		if err != nil {
			if ctx.Err() != nil {
				return false, baseOffsetSeconds, clipVerificationReadError(ctx, full.video.ID)
			}
			// phaseShift=0 已验证文件可读；边缘相位偏移触发 EOF 等读帧失败时跳过该偏移。
			continue
		}
		if len(left0) != clipVerifyFrameBytes {
			continue
		}
		if !clipRGBFramesMatch(left0, rightFrames[0]) {
			continue
		}
		shiftHits := 1
		shiftAborted := false
		for i := 1; i < len(positions); i++ {
			target := seconds[i] + baseOffsetSeconds + shift
			if target < 0 || (full.video.Duration > 0 && target >= full.video.Duration) {
				shiftAborted = true
				break
			}
			left, err := reader(ctx, full.video.Path, target)
			if err != nil {
				if ctx.Err() != nil {
					return false, baseOffsetSeconds, clipVerificationReadError(ctx, full.video.ID)
				}
				shiftAborted = true
				break
			}
			if len(left) != clipVerifyFrameBytes {
				shiftAborted = true
				break
			}
			if clipRGBFramesMatch(left, rightFrames[i]) {
				shiftHits++
			}
		}
		if err := ctx.Err(); err != nil {
			return false, baseOffsetSeconds, err
		}
		if !shiftAborted && shiftHits*5 >= len(positions)*4 {
			if err := checkClipVerificationSources(full, clip); err != nil {
				return false, baseOffsetSeconds, err
			}
			return true, baseOffsetSeconds + shift, nil
		}
	}
	if err := ctx.Err(); err != nil {
		return false, baseOffsetSeconds, err
	}
	if err := checkClipVerificationSources(full, clip); err != nil {
		return false, baseOffsetSeconds, err
	}
	return false, baseOffsetSeconds, nil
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
func clipVerificationPositions(full, clip []uint64, offset int) []int {
	if offset < 0 || offset+len(clip) > len(full) {
		return nil
	}
	matched := make([]int, 0, len(clip))
	for index, hash := range clip {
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

// clipRGBFramesMatch 比较归一化亮度结构，不把调色差异直接当成不同内容。
// 全图相关性约束构图，分块相关性约束主体细节；平坦块不提供证据。
// 去均值与归一化方差允许亮度/对比度改变，RGB 抽样转亮度允许保留调色素材。
func clipRGBFramesMatch(left, right []byte) bool {
	if len(left) != clipVerifyFrameBytes || len(right) != clipVerifyFrameBytes {
		return false
	}
	const tileSide = 4
	const tilesPerRow = clipVerifySide / tileSide
	var total clipStructureStats
	var tiles [tilesPerRow * tilesPerRow]clipStructureStats
	for pixel := 0; pixel < clipVerifySide*clipVerifySide; pixel++ {
		index := pixel * 3
		luminance := func(frame []byte) float64 {
			return (77*float64(frame[index]) + 150*float64(frame[index+1]) + 29*float64(frame[index+2])) / 256
		}
		a, b := luminance(left), luminance(right)
		total.add(a, b)
		tile := (pixel/clipVerifySide/tileSide)*tilesPerRow + (pixel%clipVerifySide)/tileSide
		tiles[tile].add(a, b)
	}
	if total.correlation() < 0.90 {
		return false
	}
	informative, matched := 0, 0
	for _, tile := range tiles {
		// 任一侧有结构就必须核对；两边都平坦的背景不撑高命中数。
		if tile.varianceLeft() < 9 && tile.varianceRight() < 9 {
			continue
		}
		informative++
		if tile.correlation() >= 0.80 {
			matched++
		}
	}
	return informative >= 8 && matched*5 >= informative*4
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
func readClipRGBFrame(ctx context.Context, path string, second float64) ([]byte, error) {
	ffmpegBin, err := findThumbnailFFmpeg()
	if err != nil {
		return nil, err
	}
	command := exec.CommandContext(ctx, ffmpegBin,
		"-v", "error", "-nostdin", "-ss", strconv.FormatFloat(second, 'f', 3, 64),
		"-i", path, "-map", "0:V:0", "-frames:v", "1",
		"-vf", fmt.Sprintf("scale=%d:%d:flags=area", clipVerifySide, clipVerifySide),
		"-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1")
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
