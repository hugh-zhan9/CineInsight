package services

import (
	"context"
	"fmt"
	"math/rand"
	"testing"
)

func imageCleanupScaleStates(count int) []imageCleanupFileState {
	states := make([]imageCleanupFileState, count)
	for i := range states {
		states[i] = imageCleanupHashState(uint(i+1), "copy.jpg", fmt.Sprintf("%016x", uint64(i/2)*0x9e3779b97f4a7c15))
	}
	return states
}

func TestImageCleanupLargeRecallAllocationBudget(t *testing.T) {
	states := imageCleanupScaleStates(4000)
	svc := newImageCleanupTestService()
	var groups []ImageCleanupDuplicateGroup
	allocs := testing.AllocsPerRun(1, func() {
		groups, _ = svc.buildNearDuplicateGroups(context.Background(), states, nil)
	})
	if len(groups) != len(states)/2 {
		t.Fatalf("large recall lost duplicate pairs: got %d groups", len(groups))
	}
	for _, group := range groups {
		if len(group.Candidates) != 1 || group.Candidates[0].ID != group.Original.ID+1 {
			t.Fatalf("unexpected pair: %v", imageCleanupGroupIDs(group))
		}
	}
	// 包含结果对象与画面缓存；候选预算填满后，不应为每张图反复分配整套查找表。
	if allocs > float64(len(states)*25) {
		t.Fatalf("large recall allocated %.0f objects for %d images (budget 25/image)", allocs, len(states))
	}
}

func TestImageCleanupRecallAcross50000RandomHashes(t *testing.T) {
	const fillerCount = 50000
	const baseHash uint64 = 0x123456789abcdef0
	rng := rand.New(rand.NewSource(42))
	states := make([]imageCleanupFileState, 0, fillerCount+3)
	states = append(states, imageCleanupHashState(1, "original.jpg", fmt.Sprintf("%016x", baseHash)))
	for i := range fillerCount {
		states = append(states, imageCleanupHashState(uint(i+2), "filler.jpg", fmt.Sprintf("%016x", rng.Uint64())))
	}
	// 第一对差 7 位；第二对每字节恰好差 1 位，旧的 8 段桶没有任何一段能命中。
	for _, mask := range []uint64{0x0101010101010100, 0x0101010101010101} {
		states = append(states, imageCleanupHashState(uint(len(states)+1), "near.jpg", fmt.Sprintf("%016x", baseHash^mask)))
	}

	groups, _ := newImageCleanupTestService().buildNearDuplicateGroups(context.Background(), states, nil)
	for _, group := range groups {
		if group.Original.ID != 1 {
			continue
		}
		if len(group.Candidates) != 2 || group.Candidates[0].ID != fillerCount+2 ||
			group.Candidates[1].ID != fillerCount+3 || group.MaxHammingDistance != 8 {
			t.Fatalf("两对近似重复都应召回，实际组成员 %v，最大距离 %d", imageCleanupGroupIDs(group), group.MaxHammingDistance)
		}
		return
	}
	t.Fatal("50,000 个随机哈希隔开的两对近似重复均未召回")
}

func BenchmarkImageCleanup100K(b *testing.B) {
	states := imageCleanupScaleStates(100000)
	svc := newImageCleanupTestService()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_, _ = svc.buildNearDuplicateGroups(context.Background(), states, nil)
	}
}
