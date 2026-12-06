package services

import "math/bits"

// 5 段精确多索引哈希（Multi-Index Hashing，Norouzi et al.）：
// 将 64 位 dHash 切成 13+13+13+13+12 位五段，使用定长数组分桶，不做桶截断。
//
// 鸽巢原理保证零漏召回：
//   - maxDistance <= 7：前 3 段搜半径 1、后 2 段搜半径 0（44 次查表），逃逸至少需 2+2+2+1+1 = 8 位差；
//   - maxDistance == 8：前 4 段搜半径 1、末段搜半径 0（57 次查表），逃逸至少需 2+2+2+2+1 = 9 位差；
//   - maxDistance == 9：全部 5 段搜半径 1（69 次查表），逃逸至少需 2×5 = 10 位差。
//
// 索引按唯一 64 位哈希聚组，多个同哈希条目在桶中只占一项；查表时先做 uint64 异或+popcount
// 过滤掉非真近邻，再交给调用方处理。构建完成后索引只读，配合每协程独立的 mihQueryScratch
// 可无锁并发查询。
const (
	mihBand0Shift = 0
	mihBand1Shift = 13
	mihBand2Shift = 26
	mihBand3Shift = 39
	mihBand4Shift = 52
	mihBand13Mask = (1 << 13) - 1
	mihBand12Mask = (1 << 12) - 1
)

type mihHashGroup struct {
	hash uint64
	ids  []int
}

type mihIndex struct {
	band0  [1 << 13][]int
	band1  [1 << 13][]int
	band2  [1 << 13][]int
	band3  [1 << 13][]int
	band4  [1 << 12][]int
	byHash map[uint64]int
	groups []mihHashGroup
}

type mihQueryScratch struct {
	seenStamp []uint32
	stamp     uint32
}

func newMIHIndex(expectedUnique int) *mihIndex {
	if expectedUnique < 0 {
		expectedUnique = 0
	}
	return &mihIndex{
		byHash: make(map[uint64]int, expectedUnique),
		groups: make([]mihHashGroup, 0, expectedUnique),
	}
}

// Add 将 (hash, id) 加入索引，返回其对应的唯一哈希组 ID，以及是否为新创建的哈希组。
func (m *mihIndex) Add(hash uint64, id int) (int, bool) {
	if gid, exists := m.byHash[hash]; exists {
		m.groups[gid].ids = append(m.groups[gid].ids, id)
		return gid, false
	}
	gid := len(m.groups)
	m.byHash[hash] = gid
	m.groups = append(m.groups, mihHashGroup{hash: hash, ids: []int{id}})

	k0 := (hash >> mihBand0Shift) & mihBand13Mask
	k1 := (hash >> mihBand1Shift) & mihBand13Mask
	k2 := (hash >> mihBand2Shift) & mihBand13Mask
	k3 := (hash >> mihBand3Shift) & mihBand13Mask
	k4 := (hash >> mihBand4Shift) & mihBand12Mask

	m.band0[k0] = append(m.band0[k0], gid)
	m.band1[k1] = append(m.band1[k1], gid)
	m.band2[k2] = append(m.band2[k2], gid)
	m.band3[k3] = append(m.band3[k3], gid)
	m.band4[k4] = append(m.band4[k4], gid)
	return gid, true
}

func (s *mihQueryScratch) nextStamp(groupCount int) uint32 {
	if len(s.seenStamp) < groupCount {
		size := max(groupCount, len(s.seenStamp)*2, 64)
		next := make([]uint32, size)
		copy(next, s.seenStamp)
		s.seenStamp = next
	}
	s.stamp++
	if s.stamp == 0 {
		clear(s.seenStamp)
		s.stamp = 1
	}
	return s.stamp
}

// Query 回调所有与 hash 的汉明距离 <= maxDistance（支持 0..9）的唯一哈希组，每个命中组只回调一次。
func (m *mihIndex) Query(scratch *mihQueryScratch, hash uint64, maxDistance int, visit func(gid int, groupHash uint64, dist int, ids []int)) {
	if len(m.groups) == 0 || maxDistance < 0 {
		return
	}
	if maxDistance > 9 {
		for gid := range m.groups {
			g := &m.groups[gid]
			if d := bits.OnesCount64(g.hash ^ hash); d <= maxDistance {
				visit(gid, g.hash, d, g.ids)
			}
		}
		return
	}

	stamp := scratch.nextStamp(len(m.groups))
	seen := scratch.seenStamp
	groups := m.groups

	probe := func(bucket []int) {
		for _, gid := range bucket {
			g := &groups[gid]
			if d := bits.OnesCount64(g.hash ^ hash); d <= maxDistance {
				if seen[gid] != stamp {
					seen[gid] = stamp
					visit(gid, g.hash, d, g.ids)
				}
			}
		}
	}

	k0 := (hash >> mihBand0Shift) & mihBand13Mask
	k1 := (hash >> mihBand1Shift) & mihBand13Mask
	k2 := (hash >> mihBand2Shift) & mihBand13Mask
	k3 := (hash >> mihBand3Shift) & mihBand13Mask
	k4 := (hash >> mihBand4Shift) & mihBand12Mask

	probe13 := func(band *[1 << 13][]int, key uint64, radius1 bool) {
		probe(band[key])
		if !radius1 {
			return
		}
		for bit := 0; bit < 13; bit++ {
			probe(band[key^(1<<bit)])
		}
	}

	if maxDistance <= 4 {
		// <= 4 位差在 5 段中必然至少有一段为 0 位差（5 次查表即可）。
		probe(m.band0[k0])
		probe(m.band1[k1])
		probe(m.band2[k2])
		probe(m.band3[k3])
		probe(m.band4[k4])
		return
	}

	probe13(&m.band0, k0, true)
	probe13(&m.band1, k1, maxDistance >= 6)
	probe13(&m.band2, k2, maxDistance >= 7)
	probe13(&m.band3, k3, maxDistance >= 8)

	probe(m.band4[k4])
	if maxDistance >= 9 {
		for bit := 0; bit < 12; bit++ {
			probe(m.band4[k4^(1<<bit)])
		}
	}
}
