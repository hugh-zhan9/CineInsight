package services

import (
	"context"
	"errors"
	"math"
	"os"
	"path/filepath"
	"testing"
	"video-master/database"
	"video-master/models"
)

func makeNearDupTestSequence(t *testing.T, root string, id uint, name string, hashes []uint64) clipSequence {
	t.Helper()
	path := filepath.Join(root, name)
	if err := os.WriteFile(path, []byte(name), 0o600); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	return clipSequence{
		video: models.Video{
			ID:       id,
			Name:     name,
			Path:     path,
			Size:     info.Size() + int64(id)*100,
			Width:    1920,
			Height:   1080,
			Duration: float64(len(hashes)) * clipFrameIntervalSeconds(clipFrameIntervalMS),
		},
		hashes:     hashes,
		intervalMS: clipFrameIntervalMS,
		sourceSize: info.Size(),
		sourceMod:  info.ModTime().UnixNano(),
	}
}

func informativeFrameHashes(seed int64, count int) []uint64 {
	hashes := randomFrameHashes(seed, count)
	for i, h := range hashes {
		if !clipHashInformative(h) {
			hashes[i] = 0x55aa55aa55aa55aa ^ uint64(i+1)
		}
	}
	return hashes
}

func TestFrameHashAlignedVerificationRetriesIncompleteVerdicts(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	hashes := informativeFrameHashes(901, 30)
	full := makeNearDupTestSequence(t, root, 1, "full.mp4", hashes)
	trimmed := makeNearDupTestSequence(t, root, 2, "trimmed.mp4", hashes[:29])
	same := clipTestRGB(120, 80, 40)
	different := clipDifferentStructure(same)
	failShift, reads := true, 0
	svc := &CleanupService{clipFrame: func(_ context.Context, path string, second float64) ([]byte, error) {
		reads++
		if path == trimmed.video.Path {
			return same, nil
		}
		if math.Mod(second, 1) != 0 {
			if failShift {
				return nil, os.ErrPermission
			}
			return same, nil
		}
		return different, nil
	}}
	run := func(wantGroups int, wantReads bool) {
		t.Helper()
		reads = 0
		groups, _, skipped, err := svc.findFrameAlignedNearDuplicateGroups(context.Background(), []clipSequence{full, trimmed}, nil)
		if err != nil || skipped != 0 || len(groups) != wantGroups || (reads > 0) != wantReads {
			t.Fatalf("groups=%+v skipped=%d reads=%d err=%v", groups, skipped, reads, err)
		}
	}
	run(0, true) // Optional shifted read errors preserve the non-match for this run only.
	failShift = false
	run(1, true)
	run(1, false)
}

func TestFrameAlignedNearDuplicateDetection(t *testing.T) {
	setupCleanupServiceTestDB(t)

	t.Run("trimmed_outro_95_percent", func(t *testing.T) {
		root := t.TempDir()
		base := informativeFrameHashes(901, 300)
		full := makeNearDupTestSequence(t, root, 1, "full_5m.mp4", base)
		trimmed := makeNearDupTestSequence(t, root, 2, "trimmed_4m45s.mp4", base[:285])

		groups, pairs, skipped, err := newClipFixtureCleanupService().findFrameAlignedNearDuplicateGroups(context.Background(), []clipSequence{full, trimmed}, nil)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if skipped != 0 || len(groups) != 1 {
			t.Fatalf("expected 1 group and 0 skipped, got groups=%d skipped=%d", len(groups), skipped)
		}
		if groups[0].Reason != frameAlignedNearDuplicateReason {
			t.Fatalf("unexpected reason: %q", groups[0].Reason)
		}
		ids := append([]uint{groups[0].Original.ID}, videoIDs(groups[0].Candidates)...)
		if !sameUintSet(ids, []uint{1, 2}) {
			t.Fatalf("unexpected group members: %v", ids)
		}
		if _, ok := pairs[cleanupVideoPairKey(1, 2)]; !ok {
			t.Fatalf("missing pair (1,2) in matchedPairs: %+v", pairs)
		}
	})

	t.Run("extra_intro_10s", func(t *testing.T) {
		root := t.TempDir()
		base := informativeFrameHashes(902, 300)
		intro := informativeFrameHashes(903, 10)
		withIntro := append(append([]uint64(nil), intro...), base...)
		seqA := makeNearDupTestSequence(t, root, 10, "with_intro.mp4", withIntro)
		seqB := makeNearDupTestSequence(t, root, 11, "plain.mp4", base)

		groups, _, skipped, err := newClipFixtureCleanupService().findFrameAlignedNearDuplicateGroups(context.Background(), []clipSequence{seqA, seqB}, nil)
		if err != nil || skipped != 0 || len(groups) != 1 {
			t.Fatalf("expected 1 group, got groups=%d skipped=%d err=%v", len(groups), skipped, err)
		}
		ids := append([]uint{groups[0].Original.ID}, videoIDs(groups[0].Candidates)...)
		if !sameUintSet(ids, []uint{10, 11}) {
			t.Fatalf("unexpected group members: %v", ids)
		}
	})

	t.Run("equal_length_swapped_intro_outro_shifted", func(t *testing.T) {
		root := t.TempDir()
		mainBody := informativeFrameHashes(904, 290)
		intro := informativeFrameHashes(905, 10)
		outro := informativeFrameHashes(906, 10)
		verA := append(append([]uint64(nil), intro...), mainBody...)
		verB := append(append([]uint64(nil), mainBody...), outro...)
		seqA := makeNearDupTestSequence(t, root, 20, "ver_a.mp4", verA)
		seqB := makeNearDupTestSequence(t, root, 21, "ver_b.mp4", verB)

		groups, _, skipped, err := newClipFixtureCleanupService().findFrameAlignedNearDuplicateGroups(context.Background(), []clipSequence{seqA, seqB}, nil)
		if err != nil || skipped != 0 || len(groups) != 1 {
			t.Fatalf("expected 1 group for equal-length shifted versions, got groups=%d skipped=%d err=%v", len(groups), skipped, err)
		}
	})

	t.Run("subgrid_phase_offset_passes_verification", func(t *testing.T) {
		root := t.TempDir()
		base := informativeFrameHashes(907, 300)
		seqA := makeNearDupTestSequence(t, root, 30, "phase_a.mp4", base)
		seqB := makeNearDupTestSequence(t, root, 31, "phase_b.mp4", base[:285])
		same := clipTestRGB(120, 80, 40)
		different := clipDifferentStructure(same)
		svc := &CleanupService{clipFrame: func(_ context.Context, path string, second float64) ([]byte, error) {
			if path == seqB.video.Path {
				return same, nil
			}
			if math.Abs((second-0.5)-math.Round(second-0.5)) < 1e-6 {
				return same, nil
			}
			return different, nil
		}}
		groups, _, skipped, err := svc.findFrameAlignedNearDuplicateGroups(context.Background(), []clipSequence{seqA, seqB}, nil)
		if err != nil || skipped != 0 || len(groups) != 1 {
			t.Fatalf("expected 1 group with +0.5s phase shift, got groups=%d skipped=%d err=%v", len(groups), skipped, err)
		}
	})

	t.Run("rejects_unrelated_lowinfo_excluded_and_clip_ratio", func(t *testing.T) {
		root := t.TempDir()
		base := informativeFrameHashes(908, 300)
		baseClip := informativeFrameHashes(918, 300)
		unrelated := informativeFrameHashes(909, 290)
		lowInfo := make([]uint64, 300) // 全黑低信息帧
		excludedA := makeNearDupTestSequence(t, root, 40, "exc_a.mp4", base)
		excludedB := makeNearDupTestSequence(t, root, 41, "exc_b.mp4", base[:285])
		seqUnrelated := makeNearDupTestSequence(t, root, 42, "unrelated.mp4", unrelated)
		seqLowInfo := makeNearDupTestSequence(t, root, 43, "lowinfo.mp4", lowInfo)
		seqClipFull := makeNearDupTestSequence(t, root, 44, "clip_full.mp4", baseClip)
		seqShortClip := makeNearDupTestSequence(t, root, 45, "clip_90pct.mp4", baseClip[:270]) // 270/300 == 0.9，属于截取片段而非 >0.9

		excluded := map[[2]uint]struct{}{
			cleanupVideoPairKey(40, 41): {},
		}
		groups, pairs, skipped, err := newClipFixtureCleanupService().findFrameAlignedNearDuplicateGroups(
			context.Background(),
			[]clipSequence{excludedA, excludedB, seqUnrelated, seqLowInfo, seqClipFull, seqShortClip},
			excluded,
		)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if len(groups) != 0 || len(pairs) != 0 || skipped != 0 {
			t.Fatalf("expected no groups/pairs, got groups=%+v pairs=%+v skipped=%d", groups, pairs, skipped)
		}
	})

	t.Run("non_transitive_clique_does_not_merge", func(t *testing.T) {
		root := t.TempDir()
		// A (300 frames): [head 55][mid 190][tail 55]
		// B (250 frames? 250/300=0.833 < 0.9, so use lengths > 0.9!)
		// Let A = 300 frames, B = 285 frames (matches A, shifted +0), C = 280 frames?
		// Wait: to keep >0.9 ratio and >0.8 overlap with B while <0.8 with A:
		// Let A = [X(40), M(230), Y(30)] (300 frames)
		// Let B = [M(230), Y(30), Z(20)] (280 frames: overlaps A on M+Y = 260/280 = 92.8% at delta=+40? maxDelta=30!)
		// With maxDelta = 30:
		// Let A = [X(25), M(245), Y(30)] (300 frames) -> wait: M+Y = 275.
		// Easier: A = [M1(125), M2(125), X(50)] (300 frames)
		//         B = [M1(125), M2(125), Z(25)] (275 frames: 275/300 = 0.916 > 0.9! overlaps A on 250/275 = 90.9% >= 80%, delta=0)
		//         C = [W(25), M2(125), Z(25), Z2(100)]? No, let B have 280 frames and C have 272 frames:
		// Even simpler: use Hamming noise!
		// A matches B (5% frames noisy -> 95% match), B matches C (10% more frames noisy -> 90% match to B),
		// while A and C differ on 25% of frames (75% match < 80% threshold)!
		base := informativeFrameHashes(910, 300)
		seqAHashes := append([]uint64(nil), base...)
		seqBHashes := append([]uint64(nil), base...)
		seqCHashes := append([]uint64(nil), base...)
		// 均匀打散修改：每隔 10 帧改 B 的 1 帧（10% 差异 => A-B 90% 匹配）；
		// 在另外 15% 的位置改 C（与 B 差 15% => B-C 85% 匹配；与 A 差 25% => A-C 75% < 80% 不匹配）。
		for i := 0; i < len(base); i++ {
			if i%10 == 0 {
				seqBHashes[i] = ^base[i]
			} else if i%7 == 0 {
				seqCHashes[i] = ^base[i]
			}
			// 让 C 在 B 改动的地方也保持与 B 一致，这样 B-C 只差 i%7 的 ~13%！
			if i%10 == 0 {
				seqCHashes[i] = seqBHashes[i]
			}
		}
		// 此时 A-B 差 30/300=10% (90% >= 80%)，B-C 差 ~39/300=13% (87% >= 80%)，
		// A-C 差 30+39=69/300=23% (77% < 80%)！
		seqA := makeNearDupTestSequence(t, root, 50, "a.mp4", seqAHashes)
		seqB := makeNearDupTestSequence(t, root, 51, "b.mp4", seqBHashes)
		seqC := makeNearDupTestSequence(t, root, 52, "c.mp4", seqCHashes)

		groups, _, skipped, err := newClipFixtureCleanupService().findFrameAlignedNearDuplicateGroups(
			context.Background(),
			[]clipSequence{seqA, seqB, seqC},
			nil,
		)
		if err != nil || skipped != 0 {
			t.Fatalf("unexpected err=%v skipped=%d", err, skipped)
		}
		if len(groups) != 1 {
			t.Fatalf("expected exactly 1 pair group (not merging non-transitive triplet), got %d: %+v", len(groups), groups)
		}
		members := append([]uint{groups[0].Original.ID}, videoIDs(groups[0].Candidates)...)
		if len(members) != 2 {
			t.Fatalf("non-transitive triplet must NOT merge into 3-member group, got %v", members)
		}
	})

	t.Run("verification_error_skips_pair_without_aborting", func(t *testing.T) {
		root := t.TempDir()
		base1 := informativeFrameHashes(911, 300)
		base2 := informativeFrameHashes(912, 300)
		badA := makeNearDupTestSequence(t, root, 60, "bad_a.mp4", base1)
		badB := makeNearDupTestSequence(t, root, 61, "bad_b.mp4", base1[:285])
		goodA := makeNearDupTestSequence(t, root, 62, "good_a.mp4", base2)
		goodB := makeNearDupTestSequence(t, root, 63, "good_b.mp4", base2[:285])

		same := clipTestRGB(120, 80, 40)
		svc := &CleanupService{clipFrame: func(_ context.Context, path string, _ float64) ([]byte, error) {
			if path == badA.video.Path {
				return nil, errors.New("decoder error")
			}
			return same, nil
		}}
		groups, pairs, skipped, err := svc.findFrameAlignedNearDuplicateGroups(
			context.Background(),
			[]clipSequence{badA, badB, goodA, goodB},
			nil,
		)
		if err != nil {
			t.Fatalf("verification failure should not abort: %v", err)
		}
		if skipped != 1 || len(groups) != 1 || len(pairs) != 1 {
			t.Fatalf("expected 1 group, 1 pair, 1 skipped, got groups=%d pairs=%d skipped=%d", len(groups), len(pairs), skipped)
		}
		if _, ok := pairs[cleanupVideoPairKey(62, 63)]; !ok {
			t.Fatalf("expected good pair (62,63), got %+v", pairs)
		}
	})

	t.Run("end_to_end_analyze_hydrates_and_ranks_light_edit_in_near_duplicates", func(t *testing.T) {
		setupCleanupServiceTestDB(t)
		root := t.TempDir()
		mockFFProbe(t, root)
		lowPath := filepath.Join(root, "trimmed_720p.mp4")
		highPath := filepath.Join(root, "full_1080p.mp4")
		mustWriteSizedFile(t, lowPath, []byte("trimmed-720p-content"))
		mustWriteSizedFile(t, highPath, []byte("full-1080p-longer-content"))
		low := models.Video{Name: "trimmed_720p.mp4", Path: lowPath, Directory: root, Size: 20, Duration: 570, Width: 1280, Height: 720, Resolution: "1280x720"}
		high := models.Video{Name: "full_1080p.mp4", Path: highPath, Directory: root, Size: 25, Duration: 600, Width: 1920, Height: 1080, Resolution: "1920x1080"}
		if err := database.DB.Create(&low).Error; err != nil {
			t.Fatal(err)
		}
		if err := database.DB.Create(&high).Error; err != nil {
			t.Fatal(err)
		}
		base := informativeFrameHashes(950, 300)
		seedFrameHashSequence(t, high, base)
		seedFrameHashSequence(t, low, base[:285])

		result, err := newClipFixtureCleanupService().AnalyzeCleanupCandidates(CleanupCriteria{})
		if err != nil {
			t.Fatalf("AnalyzeCleanupCandidates failed: %v", err)
		}
		if len(result.ClipGroups) != 0 {
			t.Fatalf("95%% light edit must not enter ClipGroups: %+v", result.ClipGroups)
		}
		if len(result.NearDuplicateGroups) != 1 {
			t.Fatalf("expected 1 light-edit NearDuplicateGroup, got %d", len(result.NearDuplicateGroups))
		}
		group := result.NearDuplicateGroups[0]
		if group.Original.ID != high.ID || group.Original.Width != 1920 || len(group.Candidates) != 1 || group.Candidates[0].ID != low.ID {
			t.Fatalf("expected hydrated 1080p keeper %d and 720p candidate %d, got original=%+v candidates=%+v", high.ID, low.ID, group.Original, group.Candidates)
		}
	})
}
