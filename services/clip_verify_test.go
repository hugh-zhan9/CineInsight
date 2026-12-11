package services

import (
	"context"
	"errors"
	"math"
	"os"
	"strings"
	"testing"
	"video-master/models"
)

func clipTestRGB(red, green, blue byte) []byte {
	frame := make([]byte, clipVerifyFrameBytes)
	for y := 0; y < clipVerifySide; y++ {
		for x := 0; x < clipVerifySide; x++ {
			index := (y*clipVerifySide + x) * 3
			shade := byte((x*13 + y*23 + x*y*7) % 100)
			frame[index], frame[index+1], frame[index+2] = red/2+shade, green/2+shade, blue/2+shade
		}
	}
	return frame
}

func clipDifferentStructure(frame []byte) []byte {
	result := make([]byte, len(frame))
	for pixel := 0; pixel < len(frame)/3; pixel++ {
		// 保留颜色分布，打乱空间位置。
		source := (pixel*31 + 17) % (len(frame) / 3)
		copy(result[pixel*3:pixel*3+3], frame[source*3:source*3+3])
	}
	return result
}

// 数据库夹具只模拟候选组织和审阅，源文件不是视频；复核算法与真正 ffmpeg
// 读取分别由本文件及 frame_hash_ffmpeg_test.go 覆盖。
func acceptFixtureNearPair(context.Context, models.Video, models.Video, int64, int64, int64, int64, videoVerifyOptions) (bool, error) {
	return true, nil
}

func newClipFixtureCleanupService() *CleanupService {
	return &CleanupService{nearVerify: acceptFixtureNearPair, clipFrame: func(context.Context, string, float64) ([]byte, error) {
		return clipTestRGB(120, 80, 40), nil
	}}
}

func TestClipRGBFramesMatch(t *testing.T) {
	left := clipTestRGB(120, 80, 40)
	for _, test := range []struct {
		name  string
		right []byte
		want  bool
	}{
		{"same", clipTestRGB(120, 80, 40), true},
		{"compression noise", clipTestRGB(127, 76, 46), true},
		{"color grading", clipTestRGB(40, 80, 120), true},
		{"brightness grading", clipTestRGB(160, 120, 80), true},
		{"different structure", clipDifferentStructure(left), false},
		{"flat frames", make([]byte, clipVerifyFrameBytes), false},
		{"incomplete", left[:len(left)-1], false},
	} {
		t.Run(test.name, func(t *testing.T) {
			if got := clipRGBFramesMatch(left, test.right); got != test.want {
				t.Fatalf("got %v, want %v", got, test.want)
			}
		})
	}
	if clipRGBFramesMatch(make([]byte, clipVerifyFrameBytes), make([]byte, clipVerifyFrameBytes)) {
		t.Fatal("two flat frames provide no structural evidence")
	}
	// 大部分画面相同，但四分之一的纹理被纯色块替换；不能只看背景。
	left = clipTestRGB(120, 120, 120)
	right := append([]byte(nil), left...)
	for y := 0; y < 8; y++ {
		for x := 0; x < clipVerifySide; x++ {
			value := byte(60)
			if x >= clipVerifySide/2 {
				value = 180
			}
			for channel := 0; channel < 3; channel++ {
				right[(y*clipVerifySide+x)*3+channel] = value
			}
		}
	}
	if clipRGBFramesMatch(left, right) {
		t.Fatal("different spatial content accepted")
	}
}

func TestClipVerificationPositions(t *testing.T) {
	hashes := randomFrameHashes(803, 40)
	for _, length := range []int{0, 1, 3, 4, 5, 20} {
		positions := clipVerificationPositions(hashes, hashes[10:10+length], 10, false)
		if len(positions) != min(length, clipVerifySamples) {
			t.Fatalf("length=%d positions=%v", length, positions)
		}
		for index, position := range positions {
			if position < 0 || position >= length || (index > 0 && position <= positions[index-1]) {
				t.Fatalf("invalid positions: %v", positions)
			}
		}
		if length > 1 && (positions[0] != 0 || positions[len(positions)-1] != length-1) {
			t.Fatalf("sampling does not span the clip: %v", positions)
		}
	}
}

func TestCleanupClipRequiresStructureVerification(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	mockFFProbe(t, root)
	full := clipFixtureVideo(t, root, "full.mp4", "full content")
	clip := clipFixtureVideo(t, root, "clip.mp4", "clip")
	hashes := randomFrameHashes(801, 40)
	seedFrameHashSequence(t, full, hashes)
	seedFrameHashSequence(t, clip, hashes[8:24])
	// 刻意制造哈希完全相同、实际结构不同的候选；不能展示 100% 命中误导用户。
	svc := &CleanupService{clipFrame: func(_ context.Context, path string, _ float64) ([]byte, error) {
		if path == clip.Path {
			return clipDifferentStructure(clipTestRGB(120, 80, 40)), nil
		}
		return clipTestRGB(120, 80, 40), nil
	}}
	result, err := svc.AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil || len(result.ClipGroups) != 0 {
		t.Fatalf("unrelated structure: %+v, %v", result, err)
	}
	// Use a cold cache to exercise the decoder error for the same source pair.
	svc = &CleanupService{clipFrame: func(context.Context, string, float64) ([]byte, error) {
		return nil, errors.New("decoder error with /private/media/path")
	}}
	result, err = svc.AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil || len(result.ClipGroups) != 0 || result.SkippedClipVerification != 1 {
		t.Fatalf("verification error must skip without unchecked candidates: %+v %v", result, err)
	}
}

func TestVerifyClipPairSamplingAndFailures(t *testing.T) {
	root := t.TempDir()
	makeSequence := func(name string, hashes []uint64) clipSequence {
		path := root + "/" + name
		if err := os.WriteFile(path, []byte(name), 0600); err != nil {
			t.Fatal(err)
		}
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		sequence := clipSequence{hashes: hashes, intervalMS: 2000, sourceSize: info.Size(), sourceMod: info.ModTime().UnixNano()}
		sequence.video.Path = path
		return sequence
	}
	hashes := randomFrameHashes(802, 50)
	full, clip := makeSequence("full", hashes), makeSequence("clip", hashes[10:30])
	for _, test := range []struct {
		name       string
		mismatches int
		want       bool
	}{
		{"all agree", 0, true}, {"one overlay", 1, true}, {"two disagree", 2, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			calls := 0
			var fullSecond float64
			svc := &CleanupService{clipFrame: func(_ context.Context, path string, second float64) ([]byte, error) {
				calls++
				if path == full.video.Path {
					fullSecond = second
				} else if calls <= 10 && second+20 != fullSecond {
					t.Fatalf("inconsistent offset: %.1f %.1f", second, fullSecond)
				}
				if path == clip.video.Path && calls/2 <= test.mismatches {
					return clipDifferentStructure(clipTestRGB(120, 80, 40)), nil
				}
				return clipTestRGB(120, 80, 40), nil
			}}
			got, err := svc.verifyClipPair(context.Background(), full, clip, CleanupClipGroup{OffsetSeconds: 20})
			if err != nil || got != test.want || (test.want && calls != 10) || (!test.want && calls <= 10) {
				t.Fatalf("got %v err=%v calls=%d", got, err, calls)
			}
		})
	}
	t.Run("read errors omit source paths", func(t *testing.T) {
		svc := &CleanupService{clipFrame: func(context.Context, string, float64) ([]byte, error) {
			return nil, errors.New("decoder error with /private/media/path")
		}}
		ok, err := svc.verifyClipPair(context.Background(), full, clip, CleanupClipGroup{OffsetSeconds: 20})
		if ok || err == nil || strings.Contains(err.Error(), "/private/media") {
			t.Fatalf("read error must remain sanitized: %v %v", ok, err)
		}
	})
	t.Run("cancelled", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		svc := &CleanupService{clipFrame: func(ctx context.Context, _ string, _ float64) ([]byte, error) {
			return nil, ctx.Err()
		}}
		ok, err := svc.verifyClipPair(ctx, full, clip, CleanupClipGroup{OffsetSeconds: 20})
		if ok || !errors.Is(err, context.Canceled) {
			t.Fatalf("cancelled: %v %v", ok, err)
		}
	})
	// IMG-12：用户取消本轮分析时，复核用的是分析的 ctx 而不是服务的 ctx，
	// 正在进行的抽帧随之中断，不再读完剩下的采样点。
	t.Run("IMG12 analysis cancel interrupts verification while service ctx is live", func(t *testing.T) {
		analysis, cancel := context.WithCancel(context.Background())
		defer cancel()
		calls := 0
		svc := &CleanupService{ctx: context.Background(), clipFrame: func(ctx context.Context, _ string, _ float64) ([]byte, error) {
			calls++
			cancel()
			return nil, ctx.Err()
		}}
		ok, err := svc.verifyClipPair(analysis, full, clip, CleanupClipGroup{OffsetSeconds: 20})
		if ok || !errors.Is(err, context.Canceled) || calls != 1 {
			t.Fatalf("analysis cancel should stop verification: ok=%v err=%v calls=%d", ok, err, calls)
		}
	})
	t.Run("source changed during verification", func(t *testing.T) {
		svc := newClipFixtureCleanupService()
		svc.clipFrame = func(context.Context, string, float64) ([]byte, error) {
			if err := os.WriteFile(clip.video.Path, []byte("changed content"), 0600); err != nil {
				t.Fatal(err)
			}
			return clipTestRGB(120, 80, 40), nil
		}
		if ok, err := svc.verifyClipPair(context.Background(), full, clip, CleanupClipGroup{OffsetSeconds: 20}); err == nil || ok {
			t.Fatalf("changed source: %v %v", ok, err)
		}
	})
}

func TestVerifyClipPairSubGridPhaseTolerance(t *testing.T) {
	root := t.TempDir()
	makeSequence := func(id uint, name string, hashes []uint64) clipSequence {
		path := root + "/" + name
		if err := os.WriteFile(path, []byte(name), 0600); err != nil {
			t.Fatal(err)
		}
		info, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		return clipSequence{
			video:      models.Video{ID: id, Name: name, Path: path, Size: info.Size()},
			hashes:     hashes,
			intervalMS: clipFrameIntervalMS,
			sourceSize: info.Size(),
			sourceMod:  info.ModTime().UnixNano(),
		}
	}

	hashes := randomFrameHashes(809, 50)
	full := makeSequence(1, "full.mp4", hashes)
	clip := makeSequence(2, "clip.mp4", hashes[20:40])
	same := clipTestRGB(120, 80, 40)
	different := clipDifferentStructure(same)

	for _, shift := range []float64{-0.25, 0.25} {
		t.Run("aligned_with_shift", func(t *testing.T) {
			reads := 0
			svc := &CleanupService{clipFrame: func(_ context.Context, path string, second float64) ([]byte, error) {
				reads++
				if path == clip.video.Path {
					return same, nil
				}
				// full 仅在真实剪辑偏移 20.0 + shift 处与 clip 同帧结构，0s 网格对齐处不同。
				if math.Abs((second-shift)-math.Round(second-shift)) < 1e-6 && second >= 20+shift-1e-6 {
					return same, nil
				}
				return different, nil
			}}
			ok, alignedOffset, err := svc.verifyClipPairWithOffset(context.Background(), full, clip, CleanupClipGroup{OffsetSeconds: 20})
			if err != nil || !ok {
				t.Fatalf("shift %.2f should verify: ok=%v err=%v", shift, ok, err)
			}
			if math.Abs(alignedOffset-(20+shift)) > 1e-6 {
				t.Fatalf("aligned offset got %.2f, want %.2f", alignedOffset, 20+shift)
			}
			// 通过 matchClipSequences 同样能修正 OffsetSeconds。
			groups, _, skipped, err := svc.matchClipSequences(context.Background(), []clipSequence{full, clip}, nil, nil)
			if err != nil || skipped != 0 || len(groups) != 1 {
				t.Fatalf("matchClipSequences shift %.2f failed: groups=%+v skipped=%d err=%v", shift, groups, skipped, err)
			}
			if math.Abs(groups[0].OffsetSeconds-(20+shift)) > 1e-6 {
				t.Fatalf("matchClipSequences offset got %.2f, want %.2f", groups[0].OffsetSeconds, 20+shift)
			}
			reads = 0
			cached, _, skipped, err := svc.matchClipSequences(context.Background(), []clipSequence{full, clip}, nil, nil)
			if err != nil || skipped != 0 || len(cached) != 1 || cached[0].OffsetSeconds != groups[0].OffsetSeconds || reads != 0 {
				t.Fatalf("cached clip offset: groups=%+v skipped=%d reads=%d err=%v", cached, skipped, reads, err)
			}
		})
	}

	t.Run("unrelated_structure_rejected_across_all_shifts", func(t *testing.T) {
		svc := &CleanupService{clipFrame: func(_ context.Context, path string, _ float64) ([]byte, error) {
			if path == clip.video.Path {
				return same, nil
			}
			return different, nil
		}}
		ok, alignedOffset, err := svc.verifyClipPairWithOffset(context.Background(), full, clip, CleanupClipGroup{OffsetSeconds: 20})
		if err != nil || ok || alignedOffset != 20 {
			t.Fatalf("unrelated structure must be rejected: ok=%v offset=%.1f err=%v", ok, alignedOffset, err)
		}
	})
}

func TestVerifyClipPhaseAllowsFirstMissAndRetriesAfterThreeHits(t *testing.T) {
	full, clip := makeNearDupTestSequence(t, t.TempDir(), 1, "full", randomFrameHashes(202, 12)),
		makeNearDupTestSequence(t, t.TempDir(), 2, "clip", randomFrameHashes(203, 5))
	same := clipTestRGB(120, 80, 40)
	different := clipDifferentStructure(same)
	svc := &CleanupService{clipFrame: func(_ context.Context, path string, second float64) ([]byte, error) {
		if path == clip.video.Path || second == 2 || second == 3 || second == 4 ||
			(second >= 3.25 && second <= 6.25 && math.Mod(second, 1) == 0.25) {
			return same, nil
		}
		return different, nil
	}}
	ok, offset, err := svc.verifyAlignedSequenceFramesWithOptions(context.Background(), full, clip, []int{0, 1, 2, 3, 4}, 2, videoVerifyOptions{})
	if err != nil || !ok || offset != 2.25 {
		t.Fatalf("phase with four hits after the first miss: ok=%v, offset=%v, err=%v", ok, offset, err)
	}
	// shift=0 完整可读但画面不匹配，边缘相位偏移触发 EOF 时只返回不匹配，不误报复核错误。
	eofSvc := &CleanupService{clipFrame: func(_ context.Context, path string, second float64) ([]byte, error) {
		if path == clip.video.Path {
			return same, nil
		}
		if math.Mod(second, 1) != 0 {
			return nil, errors.New("eof on shifted read")
		}
		return different, nil
	}}
	if ok, _, err := eofSvc.verifyAlignedSequenceFramesWithOptions(context.Background(), full, clip, []int{0, 1, 2, 3, 4}, 2, videoVerifyOptions{}); err != nil || ok {
		t.Fatalf("shifted EOF should not become verification error: ok=%v err=%v", ok, err)
	}
}
