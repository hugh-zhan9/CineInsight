package services

import (
	"encoding/binary"
	"math"
	"math/bits"
)

// 截取片段识别的全部阈值集中在这里（D-027）。改动任何一个都会改变清理中心
// "截取片段"类别的判定，clip_match_test.go 的合成序列 fixture 把它们钉住。
const (
	clipFrameIntervalMS    = 1000
	clipMaxDurationRatio   = 0.9
	clipMinDurationSeconds = 6
	// clipHammingThreshold：单帧 dHash 的汉明距离容差。转码、缩放、码率变化会让
	// 同一帧的 dHash 差几位，8 位保留少量转码误差；哈希命中还需画面结构复核。
	clipHammingThreshold = 8
	// clipMatchRateThreshold：整段序列的命中率下限。要求 80% 的帧提供有效证据，
	// 低信息帧不计命中，但仍留在分母，不能靠黑场撑高分数。
	clipMatchRateThreshold = 0.80
	// clipCoarseProbeFrames / clipCoarseProbeHits：粗筛均匀取 B 的最多 16 帧在 A 上找
	// 命中 ≥ 12 帧的偏移，只有这些偏移才做全序列验证。全量对每个偏移都比 len(B)
	// 帧是 O(N·M)，粗筛把常数从"片段长度"降到 16。
	clipCoarseProbeFrames = 16
	clipCoarseProbeHits   = 12
)

func clipMinFrames(intervalMS int) int {
	if intervalMS <= 0 {
		return 0
	}
	return int(math.Ceil(clipMinDurationSeconds / clipFrameIntervalSeconds(intervalMS)))
}

func clipFrameIntervalSeconds(intervalMS int) float64 {
	return float64(intervalMS) / 1000
}

// MatchClip returns the best offset and rate across the two orientations.
func MatchClip(full, clip []uint64, intervalMS int) (int, float64, bool) {
	if !clipLengthsComparable(len(full), len(clip), intervalMS) {
		return 0, 0, false
	}
	probe := newClipProbe(clip)
	offset, rate, _, ok := matchClipWithProbe(full, clip, &probe)
	return offset, rate, ok
}

func matchClipWithProbe(full, clip []uint64, probe *clipProbe) (int, float64, bool, bool) {
	bestOffset, bestRate, mirrored := 0, 0.0, false
	for _, mirror := range [...]bool{false, true} {
		for _, offset := range clipCoarseOffsets(full, clip, probe, mirror) {
			rate := clipMatchRateAt(full, clip, offset, mirror, len(clip) < 8)
			if rate > bestRate || (rate == bestRate && offset < bestOffset) {
				bestOffset, bestRate, mirrored = offset, rate, mirror
			}
		}
	}
	if bestRate < clipSequenceMatchThreshold(len(clip)) {
		return 0, 0, false, false
	}
	return bestOffset, bestRate, mirrored, true
}

func clipLengthsComparable(fullFrames, clipFrames, intervalMS int) bool {
	return intervalMS > 0 && fullFrames > 0 && clipFrames >= clipMinFrames(intervalMS) &&
		float64(clipFrames) <= clipMaxDurationRatio*float64(fullFrames)
}

func clipSequenceMatchThreshold(frames int) float64 {
	if frames < 8 {
		return 0.75
	}
	return clipMatchRateThreshold
}

// clipHashInformative 只把有足够明暗变化的指纹当成证据。全黑、全白和
// 单向渐变可能有完全相同的指纹，不能据此认定两帧相同。
func clipHashInformative(hash uint64) bool {
	ones := bits.OnesCount64(hash)
	return ones >= 8 && ones <= 56
}

func clipFrameMatches(left, right uint64) bool {
	return clipHashInformative(left) && clipHashInformative(right) &&
		bits.OnesCount64(left^right) <= clipHammingThreshold
}

// clipProbe 是片段的粗筛探针：在片段上均匀取最多 16 帧，偏移处命中 ≥ required
// 帧才进入全序列验证。位置与所需命中数只依赖片段自身，预先算好可省掉每个偏移
// 上的整数除法，同一片段与多个完整片比较时也能复用。
//
// 低信息探针帧（clipHashInformative 为假）在任何偏移上都不命中，因此不进逐偏移
// 循环，直接计作必然失配 lowInfo；只有信息帧留在 positions/hashes 里。
type clipProbe struct {
	positions [clipCoarseProbeFrames]int
	hashes    [clipCoarseProbeFrames]uint64
	// informative 是 positions/hashes 中有效的前缀长度。
	informative int
	// lowInfo 是低信息探针帧数；allowMiss 是允许的最多失配数（探针数 − required）。
	lowInfo   int
	allowMiss int
}

func newClipProbe(clip []uint64) clipProbe {
	var probe clipProbe
	count := min(clipCoarseProbeFrames, len(clip))
	required := int(math.Ceil(float64(count) * float64(clipCoarseProbeHits) / float64(clipCoarseProbeFrames)))
	probe.allowMiss = count - required
	for index := 0; index < count; index++ {
		position := index * (len(clip) - 1) / max(1, count-1)
		if !clipHashInformative(clip[position]) {
			probe.lowInfo++
			continue
		}
		probe.positions[probe.informative] = position
		probe.hashes[probe.informative] = clip[position]
		probe.informative++
	}
	return probe
}

// clipCoarseOffsets 均匀检查整段，避免只凭共用片头进入全量比较。
//
// 命中 ≥ required 等价于失配 ≤ allowMiss：失配一旦超过 allowMiss，这个偏移再怎么
// 也凑不够命中，立即换下一个偏移。低信息探针帧已多于 allowMiss 时任何偏移都不可能
// 通过，整对直接没有候选偏移（MatchClip 随之给出否定结论）。
func clipCoarseOffsets(full, clip []uint64, probe *clipProbe, mirrored bool) []int {
	offsets := make([]int, 0, 8)
	for offset := 0; offset <= len(full)-len(clip); offset++ {
		if clipCoarseOffsetMatches(full, probe, offset, mirrored) {
			offsets = append(offsets, offset)
		}
	}
	return offsets
}

// clipMatchRateAt 要求证据分布在全段，并包含不同画面；一个静态背景重复
// 一千次也不等于一千份独立证据。三个代表指纹各自至少相差 9 位。
func clipMatchRateAt(full, clip []uint64, offset int, mirrored, short bool) float64 {
	if offset < 0 || offset+len(clip) > len(full) || len(clip) == 0 {
		return 0
	}
	hits := 0
	var sectionHits, sectionCounts [4]int
	representatives := make([]uint64, 0, 3)
	sections := 4
	if short {
		sections = 2
	}
	for index, hash := range clip {
		section := index * sections / len(clip)
		if mirrored {
			hash = mirrorVerticalDHash64(hash)
		}
		sectionCounts[section]++
		if !clipFrameMatches(full[offset+index], hash) {
			continue
		}
		hits++
		sectionHits[section]++
		if len(representatives) < 3 {
			distinct := true
			for _, existing := range representatives {
				if bits.OnesCount64(existing^hash) <= clipHammingThreshold {
					distinct = false
					break
				}
			}
			if distinct {
				representatives = append(representatives, hash)
			}
		}
	}
	if len(representatives) < 3 {
		return 0
	}
	for section, count := range sectionCounts {
		if sectionHits[section]*2 < count {
			return 0
		}
	}
	return float64(hits) / float64(len(clip))
}

// encodeFrameHashes 把序列打成连续的 uint64 大端字节流（D-026 的存储格式）。
func encodeFrameHashes(hashes []uint64) []byte {
	encoded := make([]byte, len(hashes)*8)
	for index, hash := range hashes {
		binary.BigEndian.PutUint64(encoded[index*8:], hash)
	}
	return encoded
}

// decodeFrameHashes 读回序列。长度不是 8 的整数倍说明这一行被截断了，
// 与其猜哪一半是好的，不如当成没有序列（调用方按"待重算"处理）。
func decodeFrameHashes(encoded []byte) []uint64 {
	if len(encoded) == 0 || len(encoded)%8 != 0 {
		return nil
	}
	hashes := make([]uint64, len(encoded)/8)
	for index := range hashes {
		hashes[index] = binary.BigEndian.Uint64(encoded[index*8:])
	}
	return hashes
}
