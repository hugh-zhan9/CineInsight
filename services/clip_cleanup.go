package services

import (
	"context"
	"errors"
	"fmt"
	"log"
	"math"
	"math/bits"
	"runtime"
	"sort"
	"sync"
	"sync/atomic"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// CleanupClipGroup 是一对"完整片 + 从它里面截下来的片段"（D-028）。
//
// 建议保留 Full；Clip 才是可清理的那一份，EstimatedSavings 因此等于 Clip 的体积。
// 前端默认不勾选任何一项：截取片段有可能是用户自己剪出来留着用的素材，
// 算法只负责把它摆到眼前。
type CleanupClipGroup struct {
	Full             models.Video `json:"full"`
	Clip             models.Video `json:"clip"`
	OffsetSeconds    float64      `json:"offset_seconds"`
	MatchRate        float64      `json:"match_rate"`
	EstimatedSavings int64        `json:"estimated_savings"`
	// 缓存结果保留计算时的源指纹；读取旧结果时不能拿后来重算的指纹冒充旧版本。
	fullFingerprint mediaProbeFingerprint
	clipFingerprint mediaProbeFingerprint
	mirrored        bool
}

// clipSequence 是一条参与匹配的有效序列：指纹与磁盘上的文件一致、帧数够、能解码。
type clipSequence struct {
	video      models.Video
	hashes     []uint64
	intervalMS int
	sourceSize int64
	sourceMod  int64
	// probe 是这条序列作为片段时的粗筛探针，进入两两比较前一次算好；
	// 为空时（测试里直接构造的序列）evaluateClipPair 现算。
	probe *clipProbe
}

// loadUsableClipSequences 加载本轮磁盘文件完整且帧哈希行有效的序列，并返回待补全帧哈希的视频数。
func loadUsableClipSequences(ctx context.Context, presentVideoIDs map[uint]struct{}, files cleanupFileSnapshots) ([]clipSequence, int64, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	if err := ctx.Err(); err != nil {
		return nil, 0, err
	}
	scope, err := loadCleanupPathScope()
	if err != nil {
		return nil, 0, err
	}
	var sequences []clipSequence
	usable := make(map[uint]struct{})
	var cursor uint
	for {
		var rows []models.VideoFrameHashSequence
		if err := database.DB.WithContext(ctx).
			Select("video_id", "interval_ms", "hashes", "frame_count", "source_size", "source_mod_time_ns", "last_error").
			Preload("Video", func(db *gorm.DB) *gorm.DB {
				return db.Select("id", "name", "path", "directory", "size", "duration", "resolution")
			}).
			Where("video_id > ?", cursor).Order("video_id ASC").Limit(256).Find(&rows).Error; err != nil {
			return nil, 0, err
		}
		for _, row := range rows {
			cursor = row.VideoID
			if err := ctx.Err(); err != nil {
				return nil, 0, err
			}
			if row.Video.ID == 0 || !scope.contains(row.Video.Path) {
				continue
			}
			// 与回填的新鲜判定同一套口径（frameHashSequenceMatchesFile）：带 last_error、
			// 没有帧、或采样间隔不是当前值的行都不参与匹配，等回填重算。间隔不同的两条
			// 序列无法逐帧对齐，留着它只会让"待补全"与"能匹配"两个口径互相打架。
			if !frameHashRowCurrent(row) {
				continue
			}
			size, modTimeNS, regular := files.regularFile(row.Video.ID, row.Video.Path)
			if !regular {
				continue
			}
			if size != row.SourceSize || modTimeNS != row.SourceModTimeNS {
				continue
			}
			hashes := decodeFrameHashes(row.Hashes)
			if len(hashes) == 0 {
				continue
			}
			sequence := clipSequence{
				video:      row.Video,
				hashes:     hashes,
				intervalMS: row.IntervalMS,
				sourceSize: row.SourceSize,
				sourceMod:  row.SourceModTimeNS,
			}
			sequences = append(sequences, sequence)
			usable[row.Video.ID] = struct{}{}
		}
		if len(rows) < 256 {
			break
		}
	}

	staleCount := countVideosWithoutUsableFrameHash(presentVideoIDs, usable)
	return sequences, staleCount, nil
}

// loadCleanupClipGroups 用有效的帧哈希序列找出截取片段候选（D-027、D-028）。
//
// 返回值第二项是"还没有可用序列的视频数"（没回填过的 + 源文件变过失效的），
// 清理面板据此提示可以补全帧哈希。第三项是复核出错而跳过的配对数。
//
// excluded 里是已经被别的类别认领的视频对（精确重复）与用户忽略过的对，
// 它们不再作为截取候选出现。
//
// ctx 是这一轮分析的 ctx：用户取消（D-PC51）或应用退出时在逐对比较之间停下。
//
// files 是首轮 stat 快照（可为 nil，此时逐个现场 stat），见 cleanupFileSnapshots.regularFile。
func (s *CleanupService) loadCleanupClipGroups(ctx context.Context, excluded map[[2]uint]struct{}, presentVideoIDs map[uint]struct{}, files cleanupFileSnapshots) ([]CleanupClipGroup, int64, int, error) {
	sequences, staleCount, err := loadUsableClipSequences(ctx, presentVideoIDs, files)
	if err != nil {
		return nil, 0, 0, err
	}
	groups, skippedVerification, err := s.matchLoadedClipSequences(ctx, sequences, staleCount, excluded)
	if err != nil {
		return nil, 0, 0, err
	}
	return groups, staleCount, skippedVerification, nil
}

// matchLoadedClipSequences 在已加载的有效帧序列上执行截取片段匹配与画面复核，
// 供清理分析与轻剪辑近似重复共用同一份序列读取结果。
func (s *CleanupService) matchLoadedClipSequences(ctx context.Context, sequences []clipSequence, staleCount int64, excluded map[[2]uint]struct{}) ([]CleanupClipGroup, int, error) {
	startedAt := time.Now()
	if len(sequences) < 2 {
		return []CleanupClipGroup{}, 0, nil
	}
	dismissed, err := loadClipDismissals()
	if err != nil {
		return nil, 0, err
	}
	groups, comparedPairs, skippedVerification, err := s.matchClipSequences(ctx, sequences, excluded, dismissed)
	if err != nil {
		return nil, 0, err
	}
	log.Printf("[Cleanup] clip matching sequences=%d pairs_compared=%d groups=%d skipped_verification=%d pending_frame_hash=%d elapsed=%s",
		len(sequences), comparedPairs, len(groups), skippedVerification, staleCount, time.Since(startedAt).Round(time.Millisecond))
	return groups, skippedVerification, nil
}

type clipProbeEntry struct {
	clipIdx  int
	probePos int
}

type clipProbeIndex struct {
	mih     *mihIndex
	entries []clipProbeEntry
}

// matchClipSequences 对有效序列两两匹配、择优并复核，返回按（完整片, 片段）ID 排序的
// 候选、比较过的配对数与复核跳过数。sequences 会被就地排序并挂上探针。
func (s *CleanupService) matchClipSequences(ctx context.Context, sequences []clipSequence, excluded map[[2]uint]struct{}, dismissed map[[2]uint]models.ClipDismissal) ([]CleanupClipGroup, int, int, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	// 按帧数从多到少排序：候选对只可能是"前面的当完整片、后面的当截取片段"，
	// 万级视频下这一步把 O(N²) 的比较压到实际需要比的那部分（见下面的二分）。
	sort.Slice(sequences, func(i, j int) bool {
		if len(sequences[i].hashes) != len(sequences[j].hashes) {
			return len(sequences[i].hashes) > len(sequences[j].hashes)
		}
		if sequences[i].video.Duration != sequences[j].video.Duration {
			return sequences[i].video.Duration > sequences[j].video.Duration
		}
		return sequences[i].video.ID < sequences[j].video.ID
	})

	// 一个截取片段只报一条候选：同一段素材可能同时对上好几个完整片（同一部片的
	// 多个版本），全都报出来会让"可释放空间"把同一个文件算好几遍。留命中率最高的
	// 那一条，命中率相同留更长的完整片（ID 小者优先，结果稳定）。
	//
	// 用 5 段 MIH 倒排索引只索引每条片段前 k = allowMiss - lowInfo + 1（至多 5 个）
	// 信息探针帧：鸽巢原理保证零漏检，同时把万级视频的全对全偏移扫描降到亚线性。
	// 画面复核有界并行，择优仍按原先的（完整片, 片段）顺序回放。
	mihByInterval := make(map[int]*clipProbeIndex)
	for index := range sequences {
		probe := newClipProbe(sequences[index].hashes)
		sequences[index].probe = &probe
		intervalMS := sequences[index].intervalMS
		if intervalMS <= 0 || !clipSequenceMinimumLength(sequences[index]) {
			continue
		}
		if probe.lowInfo > probe.allowMiss || probe.informative <= 0 {
			continue
		}
		idx := mihByInterval[intervalMS]
		if idx == nil {
			idx = &clipProbeIndex{mih: newMIHIndex(len(sequences))}
			mihByInterval[intervalMS] = idx
		}
		k := min(probe.allowMiss-probe.lowInfo+1, probe.informative)
		for p := 0; p < k; p++ {
			entryID := len(idx.entries)
			idx.entries = append(idx.entries, clipProbeEntry{
				clipIdx:  index,
				probePos: probe.positions[p],
			})
			idx.mih.Add(probe.hashes[p], entryID)
		}
	}
	matchCtx, stopMatching := context.WithCancel(ctx)
	matches := startClipMatching(matchCtx, sequences, mihByInterval, excluded, dismissed)
	defer matches.stop(stopMatching)

	best := make(map[uint]CleanupClipGroup)
	comparedPairs := 0
	skipped := 0
	type verifyTask struct {
		full     int
		hits     []clipPairHit
		minRate  float64
		selected CleanupClipGroup
	}
	tasks := make([]verifyTask, 0, videoVerifyBatchSize)
	pendingClips := make(map[int]struct{}, videoVerifyBatchSize)
	flush := func() error {
		results := verifyVideoPairBatch(ctx, len(tasks), func(i int) (bool, float64, error) {
			task := &tasks[i]
			full := sequences[task.full]
			var firstErr error
			for _, hit := range task.hits {
				candidate := hit.candidate
				if candidate.MatchRate <= task.minRate {
					continue
				}
				clip := sequences[hit.clip]
				key := videoVerifyPairCacheKey{
					kind: videoVerifyClip, leftID: full.video.ID, rightID: clip.video.ID,
					leftSize: full.sourceSize, leftMod: full.sourceMod, rightSize: clip.sourceSize, rightMod: clip.sourceMod,
					mirrored: candidate.mirrored, baseOffsetMS: int64(math.Round(candidate.OffsetSeconds * 1000)),
				}
				matched, offset, err := s.verifyVideoPair(ctx, key, func(ctx context.Context) (bool, float64, error) {
					return s.verifyClipPairWithOffset(ctx, full, clip, candidate)
				})
				if matched && err == nil {
					task.selected = candidate
					return true, offset, nil
				}
				if firstErr == nil {
					firstErr = err
				}
			}
			return false, 0, firstErr
		})
		if err := ctx.Err(); err != nil {
			return err
		}
		for i, result := range results {
			if result.err != nil {
				skipped++
				candidate := tasks[i].hits[0].candidate
				log.Printf("[Cleanup] clip verification skipped full=%d clip=%d: %v", candidate.Full.ID, candidate.Clip.ID, result.err)
			} else if result.matched {
				candidate := tasks[i].selected
				if result.refinedOffset >= 0 {
					candidate.OffsetSeconds = result.refinedOffset
				}
				best[candidate.Clip.ID] = candidate
			}
		}
		clear(tasks)
		tasks = tasks[:0]
		clear(pendingClips)
		return nil
	}

	for full := range sequences {
		hits, err := matches.await(ctx, full)
		if err != nil {
			return nil, 0, 0, err
		}
		comparedPairs += len(sequences) - clipCandidateStart(sequences, full)
		for len(hits) > 0 {
			clip := hits[0].clip
			n := 1
			for n < len(hits) && hits[n].clip == clip {
				n++
			}
			// Resolve any earlier full video for this clip before applying the score cutoff.
			if _, pending := pendingClips[clip]; pending || len(tasks) == cap(tasks) {
				if err := flush(); err != nil {
					return nil, 0, 0, err
				}
			}
			minRate := best[sequences[clip].video.ID].MatchRate
			if hits[0].candidate.MatchRate > minRate {
				tasks = append(tasks, verifyTask{full: full, hits: hits[:n], minRate: minRate})
				pendingClips[clip] = struct{}{}
			}
			hits = hits[n:]
		}
	}
	if err := flush(); err != nil {
		return nil, 0, 0, err
	}

	groups := make([]CleanupClipGroup, 0, len(best))
	for _, group := range best {
		groups = append(groups, group)
	}
	sort.Slice(groups, func(i, j int) bool {
		if groups[i].Full.ID != groups[j].Full.ID {
			return groups[i].Full.ID < groups[j].Full.ID
		}
		return groups[i].Clip.ID < groups[j].Clip.ID
	})
	return groups, comparedPairs, skipped, nil
}

// clipPairHit 是一对通过逐帧匹配的配对；clip 是片段在排序后序列中的下标。
type clipPairHit struct {
	clip      int
	candidate CleanupClipGroup
}

// clipMatchWorkers 是截取匹配的并行度：给界面与数据库留两个核，最多 8 个。
func clipMatchWorkers() int {
	return min(8, max(1, runtime.NumCPU()-2))
}

// clipCandidateStart 返回第 full 个完整片要比较的第一个片段下标。序列按帧数降序，
// 第一个满足 len ≤ 0.9·len(A) 的位置之后才可能是候选片段。
func clipCandidateStart(sequences []clipSequence, full int) int {
	maxClipFrames := int(clipMaxDurationRatio*float64(len(sequences[full].hashes))) + 2
	start := sort.Search(len(sequences), func(index int) bool {
		return len(sequences[index].hashes) <= maxClipFrames
	})
	if start <= full {
		start = full + 1
	}
	return start
}

// clipMatchPool 按完整片并行计算候选片段命中；第 i 个完整片的命中按片段下标
// 升序写进 results[i]，写完关闭 done[i]。工作者只读序列、MIH 索引、排除集与忽略表，不碰数据库与磁盘。
type clipMatchPool struct {
	results [][]clipPairHit
	done    []chan struct{}
	wg      sync.WaitGroup
}

type clipMatchScratch struct {
	mih           mihQueryScratch
	clipStamp     []uint32
	stamp         uint32
	hitClips      []int
	offsetsByClip [][]int
}

func newClipMatchScratch(sequenceCount int) *clipMatchScratch {
	return &clipMatchScratch{
		clipStamp:     make([]uint32, sequenceCount*2),
		offsetsByClip: make([][]int, sequenceCount*2),
	}
}

func (s *clipMatchScratch) nextClipStamp() uint32 {
	s.stamp++
	if s.stamp == 0 {
		clear(s.clipStamp)
		s.stamp = 1
	}
	s.hitClips = s.hitClips[:0]
	return s.stamp
}

func startClipMatching(ctx context.Context, sequences []clipSequence, mihByInterval map[int]*clipProbeIndex, excluded map[[2]uint]struct{}, dismissed map[[2]uint]models.ClipDismissal) *clipMatchPool {
	pool := &clipMatchPool{results: make([][]clipPairHit, len(sequences)), done: make([]chan struct{}, len(sequences))}
	for index := range pool.done {
		pool.done[index] = make(chan struct{})
	}
	var next atomic.Int64
	for range clipMatchWorkers() {
		pool.wg.Add(1)
		go func() {
			defer pool.wg.Done()
			scratch := newClipMatchScratch(len(sequences))
			for {
				full := int(next.Add(1) - 1)
				if full >= len(sequences) || ctx.Err() != nil {
					return
				}
				hits, ok := matchClipsForFull(ctx, sequences, full, mihByInterval, excluded, dismissed, scratch)
				if !ok {
					return
				}
				pool.results[full] = hits
				close(pool.done[full])
			}
		}()
	}
	return pool
}

// matchClipsForFull 用 MIH 倒排索引找出一个完整片的全部候选片段命中；取消时返回 false。
func matchClipsForFull(ctx context.Context, sequences []clipSequence, full int, mihByInterval map[int]*clipProbeIndex, excluded map[[2]uint]struct{}, dismissed map[[2]uint]models.ClipDismissal, scratch *clipMatchScratch) ([]clipPairHit, bool) {
	fullSeq := sequences[full]
	start := clipCandidateStart(sequences, full)
	if start >= len(sequences) || fullSeq.intervalMS <= 0 {
		return nil, true
	}
	idx := mihByInterval[fullSeq.intervalMS]
	if idx == nil {
		return nil, true
	}

	stamp := scratch.nextClipStamp()
	fullLen := len(fullSeq.hashes)
	for t, hash := range fullSeq.hashes {
		if t%32 == 0 && ctx.Err() != nil {
			return nil, false
		}
		if !clipHashInformative(hash) {
			continue
		}
		for direction, queryHash := range [...]uint64{hash, mirrorVerticalDHash64(hash)} {
			idx.mih.Query(&scratch.mih, queryHash, clipHammingThreshold, func(_ int, _ uint64, _ int, ids []int) {
				for _, entryID := range ids {
					entry := idx.entries[entryID]
					clipIdx := entry.clipIdx
					if clipIdx < start {
						continue
					}
					offset := t - entry.probePos
					if offset < 0 || offset > fullLen-len(sequences[clipIdx].hashes) {
						continue
					}
					slot := clipIdx*2 + direction
					if scratch.clipStamp[slot] != stamp {
						scratch.clipStamp[slot] = stamp
						scratch.offsetsByClip[slot] = scratch.offsetsByClip[slot][:0]
						scratch.hitClips = append(scratch.hitClips, slot)
					}
					scratch.offsetsByClip[slot] = append(scratch.offsetsByClip[slot], offset)
				}
			})
		}
	}
	if len(scratch.hitClips) == 0 {
		return nil, true
	}

	sort.Ints(scratch.hitClips)
	hits := make([]clipPairHit, 0, len(scratch.hitClips))
	for _, slot := range scratch.hitClips {
		clipIdx, mirrored := slot/2, slot%2 != 0
		if ctx.Err() != nil {
			return nil, false
		}
		clipSeq := sequences[clipIdx]
		if fullSeq.video.ID == clipSeq.video.ID {
			continue
		}
		if _, skip := excluded[cleanupVideoPairKey(fullSeq.video.ID, clipSeq.video.ID)]; skip {
			continue
		}
		if clipDismissalStillApplies(dismissed, fullSeq, clipSeq) {
			continue
		}
		if !clipSequencesComparable(fullSeq, clipSeq) {
			continue
		}
		offsets := scratch.offsetsByClip[slot]
		sort.Ints(offsets)
		bestOffset, bestRate := 0, 0.0
		prevOffset := -1
		for _, offset := range offsets {
			if offset == prevOffset {
				continue
			}
			prevOffset = offset
			if !clipCoarseOffsetMatches(fullSeq.hashes, clipSeq.probe, offset, mirrored) {
				continue
			}
			rate := clipMatchRateAt(fullSeq.hashes, clipSeq.hashes, offset, mirrored, len(clipSeq.hashes) < 8)
			if rate > bestRate {
				bestOffset, bestRate = offset, rate
			}
		}
		if bestRate < clipSequenceMatchThreshold(len(clipSeq.hashes)) {
			continue
		}
		hits = append(hits, clipPairHit{
			clip: clipIdx,
			candidate: CleanupClipGroup{
				Full:             fullSeq.video,
				Clip:             clipSeq.video,
				mirrored:         mirrored,
				OffsetSeconds:    float64(bestOffset) * clipFrameIntervalSeconds(fullSeq.intervalMS),
				MatchRate:        bestRate,
				EstimatedSavings: clipSeq.video.Size,
				fullFingerprint:  mediaProbeFingerprint{size: fullSeq.sourceSize, modTimeNS: fullSeq.sourceMod},
				clipFingerprint:  mediaProbeFingerprint{size: clipSeq.sourceSize, modTimeNS: clipSeq.sourceMod},
			},
		})
	}
	// If both orientations pass, try the better score first, preserving the
	// other orientation in case the first fails the pixel check.
	for i := 1; i < len(hits); i++ {
		if hits[i].clip == hits[i-1].clip {
			a, b := hits[i].candidate, hits[i-1].candidate
			if a.MatchRate > b.MatchRate || a.MatchRate == b.MatchRate && a.OffsetSeconds < b.OffsetSeconds {
				hits[i-1], hits[i] = hits[i], hits[i-1]
			}
		}
	}
	return hits, true
}

func clipCoarseOffsetMatches(full []uint64, probe *clipProbe, offset int, mirrored bool) bool {
	if probe == nil || probe.lowInfo > probe.allowMiss {
		return false
	}
	window := full[offset:]
	misses := probe.lowInfo
	positions := probe.positions[:probe.informative]
	hashes := probe.hashes[:probe.informative]
	for index, position := range positions {
		candidate := window[position]
		if mirrored {
			candidate = mirrorVerticalDHash64(candidate)
		}
		if bits.OnesCount64(candidate^hashes[index]) > clipHammingThreshold || !clipHashInformative(candidate) {
			misses++
			if misses > probe.allowMiss {
				return false
			}
		}
	}
	return true
}

// await 等第 full 个完整片算完；本轮被取消时返回 ctx.Err()。
func (p *clipMatchPool) await(ctx context.Context, full int) ([]clipPairHit, error) {
	select {
	case <-p.done[full]:
		return p.results[full], nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

// stop 取消尚未算完的完整片并等全部工作者退出，函数返回后不留 goroutine。
func (p *clipMatchPool) stop(cancel context.CancelFunc) {
	cancel()
	p.wg.Wait()
}

// evaluateClipPair 判一对是否成候选：排除、间隔一致、逐帧对齐。
func clipSequenceMinimumLength(clip clipSequence) bool {
	if clip.video.Duration > 0 {
		return clip.video.Duration >= clipMinDurationSeconds
	}
	return len(clip.hashes) >= clipMinFrames(clip.intervalMS)
}

func clipSequencesComparable(full, clip clipSequence) bool {
	if full.intervalMS != clip.intervalMS || full.intervalMS <= 0 || len(clip.hashes) > len(full.hashes) {
		return false
	}
	if full.video.Duration > 0 && clip.video.Duration > 0 {
		return clip.video.Duration >= clipMinDurationSeconds && clip.video.Duration <= clipMaxDurationRatio*full.video.Duration
	}
	return clipLengthsComparable(len(full.hashes), len(clip.hashes), full.intervalMS)
}

func evaluateClipPair(full, clip clipSequence, excluded map[[2]uint]struct{}, dismissed map[[2]uint]models.ClipDismissal) (CleanupClipGroup, bool) {
	if full.video.ID == clip.video.ID {
		return CleanupClipGroup{}, false
	}
	// 采样间隔不同的两条序列无法逐帧对齐，跳过而不是硬比（回填会把旧间隔的行重算）。
	if !clipSequencesComparable(full, clip) {
		return CleanupClipGroup{}, false
	}
	// 已经被精确重复认领的对不再作为截取出现。
	if _, skip := excluded[cleanupVideoPairKey(full.video.ID, clip.video.ID)]; skip {
		return CleanupClipGroup{}, false
	}
	if clipDismissalStillApplies(dismissed, full, clip) {
		return CleanupClipGroup{}, false
	}
	probe := clip.probe
	if probe == nil {
		built := newClipProbe(clip.hashes)
		probe = &built
	}
	offset, rate, mirrored, ok := matchClipWithProbe(full.hashes, clip.hashes, probe)
	if !ok {
		return CleanupClipGroup{}, false
	}
	return CleanupClipGroup{
		Full:             full.video,
		Clip:             clip.video,
		mirrored:         mirrored,
		OffsetSeconds:    float64(offset) * clipFrameIntervalSeconds(full.intervalMS),
		MatchRate:        rate,
		EstimatedSavings: clip.video.Size,
		fullFingerprint:  mediaProbeFingerprint{size: full.sourceSize, modTimeNS: full.sourceMod},
		clipFingerprint:  mediaProbeFingerprint{size: clip.sourceSize, modTimeNS: clip.sourceMod},
	}, true
}

// clipDismissalStillApplies 报告这一对是否被用户忽略过且双方文件都没变。
// 任一侧重编码就是一份新素材，忽略随之失效（D-028）。
func clipDismissalStillApplies(dismissed map[[2]uint]models.ClipDismissal, full, clip clipSequence) bool {
	record, exists := dismissed[[2]uint{full.video.ID, clip.video.ID}]
	if !exists {
		return false
	}
	return record.FullSourceSize == full.sourceSize && record.FullSourceModTimeNS == full.sourceMod &&
		record.ClipSourceSize == clip.sourceSize && record.ClipSourceModTimeNS == clip.sourceMod
}

// frameHashRowCurrent 是"这一行序列按当前口径可用"的行内判据（不含与磁盘文件的比对）：
// 没有 last_error、有帧、采样间隔等于当前常量。截取匹配与覆盖率（D-PC50）共用。
func frameHashRowCurrent(row models.VideoFrameHashSequence) bool {
	return row.LastError == "" && row.FrameCount > 0 && row.IntervalMS == clipFrameIntervalMS
}

// countVideosWithoutUsableFrameHash 统计本轮范围内、文件确实读得到、却还没有可用
// 序列的视频数。
//
// 没回填过与失效待重算合成一个数：对用户来说这两种情况的动作完全一样——点一次
// "补全帧哈希"。分开报两个数字只会让面板上多一行没人看的统计。
//
// 只数 presentVideoIDs（用户裁决 2026-09-20）：早先是把扫描根内的视频整个查一遍、
// 一个 os.Stat 都不做，于是外置盘没插时同一个面板会并排出现"123 个没有感知哈希"
// （那一侧按可访问性过滤了）和"1439 个没有帧哈希"。文件读不到是另一回事，由
// SkippedUnavailable 负责报。顺带省掉这里原本整库再读一遍视频表的开销。
func countVideosWithoutUsableFrameHash(presentVideoIDs map[uint]struct{}, usable map[uint]struct{}) int64 {
	var missing int64
	for id := range presentVideoIDs {
		if _, ok := usable[id]; !ok {
			missing++
		}
	}
	return missing
}

func loadClipDismissals() (map[[2]uint]models.ClipDismissal, error) {
	var dismissals []models.ClipDismissal
	if err := database.DB.Find(&dismissals).Error; err != nil {
		return nil, err
	}
	byPair := make(map[[2]uint]models.ClipDismissal, len(dismissals))
	for _, dismissal := range dismissals {
		byPair[[2]uint{dismissal.VideoFullID, dismissal.VideoClipID}] = dismissal
	}
	return byPair, nil
}

// DismissClipCandidate 记下"这一对不是截取片段"，后续分析不再报（D-028）。
//
// 连同双方当时的源指纹一起存：任一侧重编码之后这条忽略自动失效，候选重新出现。
// 指纹取自帧哈希序列行——那一行的指纹已经与磁盘文件核对过，比这里再 stat 一次
// 更能保证"忽略的就是刚才看到的那一对"。
func DismissClipCandidate(fullID, clipID uint) error {
	if fullID == 0 || clipID == 0 {
		return errors.New("忽略截取片段需要完整片与片段的视频 ID")
	}
	if fullID == clipID {
		return errors.New("完整片与截取片段不能是同一个视频")
	}
	full, err := loadFrameHashFingerprint(fullID)
	if err != nil {
		return err
	}
	clip, err := loadFrameHashFingerprint(clipID)
	if err != nil {
		return err
	}
	dismissal := models.ClipDismissal{
		VideoFullID:         fullID,
		VideoClipID:         clipID,
		FullSourceSize:      full.SourceSize,
		FullSourceModTimeNS: full.SourceModTimeNS,
		ClipSourceSize:      clip.SourceSize,
		ClipSourceModTimeNS: clip.SourceModTimeNS,
	}
	// 同一对重复忽略要刷新指纹：上一条可能记的是重编码之前的那两个文件。
	return database.DB.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "video_full_id"}, {Name: "video_clip_id"}},
		DoUpdates: clause.AssignmentColumns([]string{"full_source_size", "full_source_mod_time_ns", "clip_source_size", "clip_source_mod_time_ns", "updated_at"}),
	}).Create(&dismissal).Error
}

func loadFrameHashFingerprint(videoID uint) (models.VideoFrameHashSequence, error) {
	var row models.VideoFrameHashSequence
	err := database.DB.Select("video_id", "interval_ms", "frame_count", "source_size", "source_mod_time_ns", "last_error").
		First(&row, "video_id = ?", videoID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return models.VideoFrameHashSequence{}, fmt.Errorf("视频 %d 还没有帧哈希序列，无法记录忽略", videoID)
	}
	if err != nil {
		return models.VideoFrameHashSequence{}, err
	}
	return row, nil
}

// cleanupExactDuplicatePairs 把精确重复组摊成两两配对，供截取候选排除使用。
//
// 只看精确重复：近似重复与同源是"同一部片的不同版本"，与"A 里截了一段成了 B"
// 是不同的判断，那两类未否决的候选不参与排除；用户否决另由调用方合并进排除集。
func cleanupExactDuplicatePairs(groups []CleanupDuplicateGroup) map[[2]uint]struct{} {
	pairs := make(map[[2]uint]struct{})
	for _, group := range groups {
		members := append([]models.Video{group.Original}, group.Candidates...)
		for i := 0; i < len(members); i++ {
			for j := i + 1; j < len(members); j++ {
				pairs[cleanupVideoPairKey(members[i].ID, members[j].ID)] = struct{}{}
			}
		}
	}
	return pairs
}
