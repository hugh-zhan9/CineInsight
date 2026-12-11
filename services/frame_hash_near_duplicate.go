package services

import (
	"context"
	"log"
	"math"
	"sort"
	"sync"
	"sync/atomic"
	"video-master/database"
	"video-master/models"
)

const frameNearDupMinDurationSeconds = 4

const frameAlignedNearDuplicateReason = "帧序列对齐与画面结构复核接近，可能是同片不同剪辑或转码（不会默认选中）"

type frameNearDupHit struct {
	right    int
	delta    int
	mirrored bool
}

type frameNearDupPool struct {
	results [][]frameNearDupHit
	done    []chan struct{}
	wg      sync.WaitGroup
}

// findFrameAlignedNearDuplicateGroups 用帧哈希序列对齐找出「轻剪辑版本（时长比 > 0.9）」
// 近似重复组（补齐三帧近似 ±2% 与截取片段 ≤0.9 之间的空档），并执行像素级画面复核与非传递团成组。
func (s *CleanupService) findFrameAlignedNearDuplicateGroups(ctx context.Context, sequences []clipSequence, excluded map[[2]uint]struct{}) ([]CleanupDuplicateGroup, map[[2]uint]struct{}, int, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	if err := ctx.Err(); err != nil {
		return nil, nil, 0, err
	}

	eligible := make([]clipSequence, 0, len(sequences))
	for _, seq := range sequences {
		if seq.intervalMS <= 0 || (seq.video.Duration > 0 && seq.video.Duration < frameNearDupMinDurationSeconds) ||
			(seq.video.Duration <= 0 && len(seq.hashes) < int(math.Ceil(frameNearDupMinDurationSeconds/clipFrameIntervalSeconds(seq.intervalMS)))) {
			continue
		}
		eligible = append(eligible, seq)
	}
	if len(eligible) < 2 {
		return []CleanupDuplicateGroup{}, map[[2]uint]struct{}{}, 0, nil
	}

	sort.Slice(eligible, func(i, j int) bool {
		if len(eligible[i].hashes) != len(eligible[j].hashes) {
			return len(eligible[i].hashes) > len(eligible[j].hashes)
		}
		return eligible[i].video.ID < eligible[j].video.ID
	})

	mihByInterval := make(map[int]*clipProbeIndex)
	for idx, seq := range eligible {
		probeIdx := mihByInterval[seq.intervalMS]
		if probeIdx == nil {
			probeIdx = &clipProbeIndex{mih: newMIHIndex(len(eligible) * 4)}
			mihByInterval[seq.intervalMS] = probeIdx
		}
		count := min(clipCoarseProbeFrames, len(seq.hashes))
		for p := 0; p < count; p++ {
			pos := p * (len(seq.hashes) - 1) / max(1, count-1)
			hash := seq.hashes[pos]
			if !clipHashInformative(hash) {
				continue
			}
			entryID := len(probeIdx.entries)
			probeIdx.entries = append(probeIdx.entries, clipProbeEntry{
				clipIdx:  idx,
				probePos: pos,
			})
			probeIdx.mih.Add(hash, entryID)
		}
	}

	matchCtx, stopMatching := context.WithCancel(ctx)
	pool := startFrameNearDupMatching(matchCtx, eligible, mihByInterval, excluded)
	defer pool.stop(stopMatching)

	matchedPairs := make(map[[2]uint]struct{})
	adjacency := make(map[int]map[int]struct{})
	skipped := 0
	type verifyTask struct {
		left int
		hits []frameNearDupHit
	}
	tasks := make([]verifyTask, 0, videoVerifyBatchSize)
	flush := func() error {
		results := verifyVideoPairBatch(ctx, len(tasks), func(i int) (bool, float64, error) {
			task := tasks[i]
			longer, shorter := eligible[task.left], eligible[task.hits[0].right]
			var firstErr error
			for _, hit := range task.hits {
				delta := hit.delta
				startLonger, startShorter := max(0, delta), max(0, -delta)
				overlap := frameAlignedOverlap(len(longer.hashes), len(shorter.hashes), delta)
				positions := clipVerificationPositions(
					longer.hashes[startLonger:startLonger+overlap],
					shorter.hashes[startShorter:startShorter+overlap],
					0, hit.mirrored,
				)
				if len(positions) < 3 {
					continue
				}
				left, right := longer, shorter
				if delta < 0 {
					left, right = right, left
				}
				baseMS := int64(absInt(delta)) * int64(longer.intervalMS)
				key := videoVerifyPairCacheKey{
					kind: videoVerifyFrameAligned, leftID: left.video.ID, rightID: right.video.ID,
					leftSize: left.sourceSize, leftMod: left.sourceMod, rightSize: right.sourceSize, rightMod: right.sourceMod,
					mirrored: hit.mirrored, baseOffsetMS: baseMS,
				}
				matched, offset, err := s.verifyVideoPair(ctx, key, func(ctx context.Context) (bool, float64, error) {
					return s.verifyAlignedSequenceFramesWithOptions(ctx, left, right, positions, float64(baseMS)/1000, videoVerifyOptions{Mirrored: hit.mirrored})
				})
				if matched && err == nil {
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
			left, right := tasks[i].left, tasks[i].hits[0].right
			leftID, rightID := eligible[left].video.ID, eligible[right].video.ID
			if result.err != nil {
				skipped++
				log.Printf("[Cleanup] frame-aligned verification skipped left=%d right=%d: %v", leftID, rightID, result.err)
			} else if result.matched {
				matchedPairs[cleanupVideoPairKey(leftID, rightID)] = struct{}{}
				if adjacency[left] == nil {
					adjacency[left] = make(map[int]struct{})
				}
				if adjacency[right] == nil {
					adjacency[right] = make(map[int]struct{})
				}
				adjacency[left][right] = struct{}{}
				adjacency[right][left] = struct{}{}
			}
		}
		clear(tasks)
		tasks = tasks[:0]
		return nil
	}

	for left := range eligible {
		hits, err := pool.await(ctx, left)
		if err != nil {
			return nil, nil, 0, err
		}
		// Both orientations of one pair are alternatives, not independent jobs.
		for len(hits) > 0 {
			n := 1
			for n < len(hits) && hits[n].right == hits[0].right {
				n++
			}
			tasks = append(tasks, verifyTask{left, hits[:n]})
			hits = hits[n:]
			if len(tasks) == cap(tasks) {
				if err := flush(); err != nil {
					return nil, nil, 0, err
				}
			}
		}
	}
	if err := flush(); err != nil {
		return nil, nil, 0, err
	}

	groups := buildFrameNearDupCliqueGroups(eligible, adjacency)
	if err := hydrateFrameNearDupGroupVideos(ctx, groups); err != nil {
		return nil, nil, 0, err
	}
	if err := attachCleanupGroupTags(ctx, groups); err != nil {
		return nil, nil, 0, err
	}
	return groups, matchedPairs, skipped, nil
}

// hydrateFrameNearDupGroupVideos 为成组的轻剪辑视频补齐完整视频字段（Width/Height/收藏等），
// 因为 loadUsableClipSequences 只读取匹配所需的窄列。
func hydrateFrameNearDupGroupVideos(ctx context.Context, groups []CleanupDuplicateGroup) error {
	if len(groups) == 0 || database.DB == nil {
		return nil
	}
	ids := make([]uint, 0, len(groups)*2)
	for _, group := range groups {
		ids = append(ids, group.Original.ID)
		ids = append(ids, videoIDsOf(group.Candidates)...)
	}
	byID := make(map[uint]models.Video, len(ids))
	for _, chunk := range chunkUintIDs(uniqueUintIDs(ids), cleanupRankChunkSize) {
		var rows []models.Video
		if err := database.DB.WithContext(ctx).Where("id IN ?", chunk).Find(&rows).Error; err != nil {
			return err
		}
		for _, row := range rows {
			byID[row.ID] = row
		}
	}
	for i := range groups {
		if full, ok := byID[groups[i].Original.ID]; ok {
			groups[i].Original = full
		}
		for j := range groups[i].Candidates {
			if full, ok := byID[groups[i].Candidates[j].ID]; ok {
				groups[i].Candidates[j] = full
			}
		}
	}
	return nil
}

func startFrameNearDupMatching(ctx context.Context, eligible []clipSequence, mihByInterval map[int]*clipProbeIndex, excluded map[[2]uint]struct{}) *frameNearDupPool {
	pool := &frameNearDupPool{
		results: make([][]frameNearDupHit, len(eligible)),
		done:    make([]chan struct{}, len(eligible)),
	}
	for i := range pool.done {
		pool.done[i] = make(chan struct{})
	}
	var next atomic.Int64
	for range clipMatchWorkers() {
		pool.wg.Add(1)
		go func() {
			defer pool.wg.Done()
			scratch := newClipMatchScratch(len(eligible))
			for {
				left := int(next.Add(1) - 1)
				if left >= len(eligible) || ctx.Err() != nil {
					return
				}
				hits, ok := matchFrameNearDupForLeft(ctx, eligible, left, mihByInterval, excluded, scratch)
				if !ok {
					return
				}
				pool.results[left] = hits
				close(pool.done[left])
			}
		}()
	}
	return pool
}

func matchFrameNearDupForLeft(ctx context.Context, eligible []clipSequence, left int, mihByInterval map[int]*clipProbeIndex, excluded map[[2]uint]struct{}, scratch *clipMatchScratch) ([]frameNearDupHit, bool) {
	longer := eligible[left]
	idx := mihByInterval[longer.intervalMS]
	if idx == nil {
		return nil, true
	}

	longerLen := len(longer.hashes)
	intervalSeconds := clipFrameIntervalSeconds(longer.intervalMS)
	maxDelta := max(int(math.Ceil(30/intervalSeconds)), int(0.10*float64(longerLen)))
	minFrames := int(math.Ceil(frameNearDupMinDurationSeconds / intervalSeconds))
	stamp := scratch.nextClipStamp()

	for t, hash := range longer.hashes {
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
					right := entry.clipIdx
					if right <= left {
						continue
					}
					shorter := eligible[right]
					shorterLen := len(shorter.hashes)
					if longer.video.Duration > 0 && shorter.video.Duration > 0 {
						shortDuration, longDuration := min(longer.video.Duration, shorter.video.Duration), max(longer.video.Duration, shorter.video.Duration)
						if shortDuration <= clipMaxDurationRatio*longDuration || shortDuration < frameNearDupMinDurationSeconds {
							continue
						}
					} else if float64(shorterLen) <= clipMaxDurationRatio*float64(longerLen) {
						continue
					}
					delta := t - entry.probePos
					if delta < -maxDelta || delta > maxDelta {
						continue
					}
					overlap := frameAlignedOverlap(longerLen, shorterLen, delta)
					minOverlap := max(minFrames, int(math.Ceil(clipSequenceMatchThreshold(shorterLen)*float64(shorterLen))))
					if overlap < minOverlap {
						continue
					}
					slot := right*2 + direction
					if scratch.clipStamp[slot] != stamp {
						scratch.clipStamp[slot] = stamp
						scratch.offsetsByClip[slot] = scratch.offsetsByClip[slot][:0]
						scratch.hitClips = append(scratch.hitClips, slot)
					}
					scratch.offsetsByClip[slot] = append(scratch.offsetsByClip[slot], delta)
				}
			})
		}
	}
	if len(scratch.hitClips) == 0 {
		return nil, true
	}

	sort.Ints(scratch.hitClips)
	hits := make([]frameNearDupHit, 0, len(scratch.hitClips))
	for _, slot := range scratch.hitClips {
		right, mirrored := slot/2, slot%2 != 0
		if ctx.Err() != nil {
			return nil, false
		}
		shorter := eligible[right]
		if longer.video.ID == shorter.video.ID {
			continue
		}
		if _, skip := excluded[cleanupVideoPairKey(longer.video.ID, shorter.video.ID)]; skip {
			continue
		}
		deltas := scratch.offsetsByClip[slot]
		sort.Ints(deltas)
		bestRate := 0.0
		bestDelta := 0
		hasBest := false
		for i, delta := range deltas {
			if i > 0 && delta == deltas[i-1] {
				continue
			}
			startLonger, startShorter := max(0, delta), max(0, -delta)
			overlap := frameAlignedOverlap(longerLen, len(shorter.hashes), delta)
			rate := clipMatchRateAt(
				longer.hashes[startLonger:startLonger+overlap],
				shorter.hashes[startShorter:startShorter+overlap],
				0, mirrored, len(shorter.hashes) < 8,
			)
			if rate < clipSequenceMatchThreshold(len(shorter.hashes)) {
				continue
			}
			if !hasBest || rate > bestRate || (rate == bestRate && (absInt(delta) < absInt(bestDelta) || (absInt(delta) == absInt(bestDelta) && delta < bestDelta))) {
				bestRate = rate
				bestDelta = delta
				hasBest = true
			}
		}
		if hasBest {
			hits = append(hits, frameNearDupHit{right: right, delta: bestDelta, mirrored: mirrored})
		}
	}
	return hits, true
}

func buildFrameNearDupCliqueGroups(eligible []clipSequence, adjacency map[int]map[int]struct{}) []CleanupDuplicateGroup {
	edges := make([][2]int, 0)
	for left, neighbors := range adjacency {
		for right := range neighbors {
			if left < right {
				edges = append(edges, [2]int{left, right})
			}
		}
	}
	sort.Slice(edges, func(i, j int) bool {
		if edges[i][0] == edges[j][0] {
			return edges[i][1] < edges[j][1]
		}
		return edges[i][0] < edges[j][0]
	})

	covered := make(map[[2]int]struct{})
	assigned := make(map[int]struct{})
	groups := make([]CleanupDuplicateGroup, 0)
	for _, edge := range edges {
		if _, exists := covered[edge]; exists {
			continue
		}
		if _, exists := assigned[edge[0]]; exists {
			continue
		}
		if _, exists := assigned[edge[1]]; exists {
			continue
		}
		members := []int{edge[0], edge[1]}
		memberSet := map[int]struct{}{edge[0]: {}, edge[1]: {}}
		common := make([]int, 0)
		for candidate := range adjacency[edge[0]] {
			if _, ok := adjacency[edge[1]][candidate]; ok {
				common = append(common, candidate)
			}
		}
		sort.Ints(common)
		for _, candidate := range common {
			if _, exists := memberSet[candidate]; exists {
				continue
			}
			if _, exists := assigned[candidate]; exists {
				continue
			}
			matchesAll := true
			for _, member := range members {
				if _, ok := adjacency[candidate][member]; !ok {
					matchesAll = false
					break
				}
			}
			if matchesAll {
				members = append(members, candidate)
				memberSet[candidate] = struct{}{}
			}
		}
		videos := make([]models.Video, 0, len(members))
		for _, member := range members {
			videos = append(videos, eligible[member].video)
			assigned[member] = struct{}{}
		}
		for left := 0; left < len(members); left++ {
			for right := left + 1; right < len(members); right++ {
				pair := [2]int{members[left], members[right]}
				if pair[0] > pair[1] {
					pair[0], pair[1] = pair[1], pair[0]
				}
				covered[pair] = struct{}{}
			}
		}
		sort.Slice(videos, func(i, j int) bool { return isPreferredCleanupVideo(videos[i], videos[j], nil) })
		groups = append(groups, CleanupDuplicateGroup{
			Original:   videos[0],
			Candidates: append([]models.Video(nil), videos[1:]...),
			Reason:     frameAlignedNearDuplicateReason,
		})
	}
	sort.Slice(groups, func(i, j int) bool { return groups[i].Original.ID < groups[j].Original.ID })
	return groups
}

func frameAlignedOverlap(longerLen, shorterLen, delta int) int {
	return min(longerLen-max(0, delta), shorterLen-max(0, -delta))
}

func absInt(v int) int {
	if v < 0 {
		return -v
	}
	return v
}

func (p *frameNearDupPool) await(ctx context.Context, left int) ([]frameNearDupHit, error) {
	select {
	case <-p.done[left]:
		return p.results[left], nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (p *frameNearDupPool) stop(cancel context.CancelFunc) {
	cancel()
	p.wg.Wait()
}
