package services

import (
	"context"
	"fmt"
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"
	"testing"
)

func TestVideoDedupRealFFmpeg(t *testing.T) {
	ffmpeg, err := findThumbnailFFmpeg()
	if err != nil {
		t.Skip("ffmpeg unavailable")
	}
	if _, err := findFFProbeBinary(); err != nil {
		t.Skip("ffprobe unavailable")
	}
	setupCleanupServiceTestDB(t)
	root, ctx := t.TempDir(), context.Background()
	ctx = context.WithValue(ctx, videoVerifyCropCacheKey{}, make(map[videoVerifyCropSource]videoContentCropRect))
	source := filepath.Join(root, "source.mkv")
	colors := filepath.Join(root, "different-colors.mkv")
	writeDedupFixture(t, ffmpeg, source, 15, false)
	writeDedupFixture(t, ffmpeg, colors, 7, true)
	variant := func(name string, start, duration float64, filter string, reencode bool) string {
		t.Helper()
		path := filepath.Join(root, name+".mkv")
		args := []string{"-v", "error", "-ss", fmt.Sprint(start), "-i", source, "-t", fmt.Sprint(duration), "-vf", filter}
		if reencode {
			args = append(args, "-c:v", "mpeg4", "-q:v", "7")
		} else {
			args = append(args, "-c:v", "ffv1")
		}
		runFFmpeg(t, ffmpeg, append(args, path)...)
		return path
	}
	frameService := NewFrameHashService(NewMediaWorkSlot())
	newSeq := func(path string, duration float64) clipSequence {
		t.Helper()
		video := registerFFmpegFixtureVideo(t, root, filepath.Base(path), path, duration)
		if err := frameService.Refresh(ctx, video); err != nil {
			t.Fatal(err)
		}
		row := frameHashSequenceRow(t, video.ID)
		return clipSequence{video: video, hashes: decodeFrameHashes(row.Hashes), intervalMS: row.IntervalMS, sourceSize: row.SourceSize, sourceMod: row.SourceModTimeNS}
	}
	full := newSeq(source, 15)
	five := newSeq(variant("five", 0, 5, "null", false), 5)
	seven := newSeq(variant("seven", 0, 7, "null", false), 7)
	svc := &CleanupService{}
	assertFramePair := func(left, right clipSequence, want bool) {
		t.Helper()
		groups, _, skipped, err := svc.findFrameAlignedNearDuplicateGroups(ctx, []clipSequence{left, right}, nil)
		if err != nil || skipped != 0 || (len(groups) == 1) != want {
			t.Fatalf("%s vs %s: groups=%d skipped=%d err=%v wantMatch=%v", left.video.Name, right.video.Name, len(groups), skipped, err, want)
		}
	}
	for _, short := range []clipSequence{five, seven} {
		shifted := newSeq(variant(fmt.Sprintf("shifted-%.0f", short.video.Duration), 0.4, short.video.Duration, "scale=192:108", true), short.video.Duration)
		assertFramePair(short, shifted, true)
	}
	dark := filepath.Join(root, "dark.mkv")
	runFFmpeg(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "color=0x151721:size=256x144:rate=20", "-t", "5", "-c:v", "ffv1", dark)
	assertFramePair(five, newSeq(dark, 5), false)
	different := newSeq(colors, 7)
	assertFramePair(seven, different, false)
	colorProbe := newClipProbe(different.hashes)
	if _, rate, _, ok := matchClipWithProbe(seven.hashes, different.hashes, &colorProbe); !ok || rate < 0.80 {
		t.Fatalf("color-only negative fixture did not reach pixel verification: rate=%v", rate)
	}

	near := make(map[uint]struct{})
	near[seven.video.ID] = struct{}{}
	partners := make(map[string]clipSequence)
	perceptualSequences := []clipSequence{seven, different}
	for _, tc := range []struct{ name, filter string }{
		{"letterbox", "pad=256:192:0:24"}, {"pillarbox", "pad=320:144:32:0"},
		{"mirrored", "hflip"}, {"center", "crop=204:116"}, {"portrait", "crop=82:144"},
		{"monochrome", "hue=s=0"}, {"warm", "lutyuv=u=val-16:v=val+20"},
	} {
		partner := newSeq(variant(tc.name, 0, 7, tc.filter, false), 7)
		partners[tc.name], near[partner.video.ID] = partner, struct{}{}
		perceptualSequences = append(perceptualSequences, partner)
		if tc.name == "letterbox" || tc.name == "pillarbox" || tc.name == "mirrored" {
			assertFramePair(seven, partner, true)
		}
	}
	for _, tc := range []struct {
		name, filter string
		mirrored     bool
	}{
		{"non-integer-excerpt", "hue=h=180:enable='lt(t,0.6)'", false}, {"mirrored-excerpt", "hflip", true},
	} {
		clip := newSeq(variant(tc.name, 5.4, 7, tc.filter, false), 7)
		groups, _, skipped, err := svc.matchClipSequences(ctx, []clipSequence{full, clip}, nil, nil)
		if err != nil || skipped != 0 || len(groups) != 1 {
			t.Fatalf("%s: groups=%d skipped=%d err=%v", tc.name, len(groups), skipped, err)
		}
		if math.Abs(groups[0].OffsetSeconds-5.4) > 0.2 || groups[0].mirrored != tc.mirrored {
			t.Fatalf("%s: offset=%.2fs mirrored=%v", tc.name, groups[0].OffsetSeconds, groups[0].mirrored)
		}
		if !tc.mirrored {
			pos := clipVerificationPositions(full.hashes, clip.hashes, 5, false)
			a, leftErr := readClipRGBFrame(ctx, full.video.Path, groups[0].OffsetSeconds, "")
			b, rightErr := readClipRGBFrame(ctx, clip.video.Path, 0, "")
			if len(pos) != 5 || pos[0] != 0 || leftErr != nil || rightErr != nil || clipRGBFramesMatch(a, b) {
				t.Fatalf("expected the first of five samples to miss: positions=%v reads=%v/%v", pos, leftErr, rightErr)
			}
		}
		t.Logf("%s verified at %.2fs", tc.name, groups[0].OffsetSeconds)
	}
	perceptual := NewPerceptualHashService()
	near[different.video.ID] = struct{}{}
	for _, seq := range perceptualSequences {
		if err := perceptual.Refresh(ctx, seq.video); err != nil {
			t.Fatal(err)
		}
	}
	// This regression cares about each variant's relation to the source, not
	// about scoring every possible pairing of transformed variants.
	excluded := make(map[[2]uint]struct{})
	for i := 1; i < len(perceptualSequences); i++ {
		for _, other := range perceptualSequences[i+1:] {
			excluded[cleanupVideoPairKey(perceptualSequences[i].video.ID, other.video.ID)] = struct{}{}
		}
	}
	_, pairs, stale, skipped, err := svc.loadCleanupNearDuplicateGroups(ctx, excluded, near, nil)
	if err != nil || skipped != 0 || stale != 0 {
		t.Fatalf("perceptual: stale=%d skipped=%d err=%v", stale, skipped, err)
	}
	for name, partner := range partners {
		if _, matched := pairs[cleanupVideoPairKey(seven.video.ID, partner.video.ID)]; !matched {
			t.Errorf("perceptual did not verify %s", name)
		}
	}
	if _, matched := pairs[cleanupVideoPairKey(seven.video.ID, different.video.ID)]; matched {
		t.Error("perceptual accepted different spatial color with the same luminance")
	}
	// Download checking starts with the cropped video, so it exercises the
	// reverse probe orientation and the same real pixel verifier.
	portrait := partners["portrait"].video
	result, err := (&DownloadDuplicateChecker{PerceptualHash: perceptual}).Check(ctx, portrait.Path, portrait.ID)
	if err != nil || result.VersionError != "" {
		t.Fatalf("download comparison failed: %s, %v", result.VersionError, err)
	}
	found := false
	for _, match := range result.Matches {
		found = found || match.VideoID == seven.video.ID && match.Kind == DownloadDuplicateVersion
	}
	if !found {
		t.Fatalf("download comparison missed the original: %+v", result.Matches)
	}
}

func writeDedupFixture(t *testing.T, ffmpeg, path string, duration int, reverseChroma bool) {
	t.Helper()
	const width, height, fps = 256, 144, 20
	raw, err := os.CreateTemp(filepath.Dir(path), "rgb-*.raw")
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(raw.Name())
	defer raw.Close()
	rng := rand.New(rand.NewPCG(42, 2026))
	pixels := make([]byte, width*height*3)
	for second := 0; second < duration; second++ {
		var luma [9][8]int
		for y := range luma {
			for x := range luma[y] {
				luma[y][x] = rng.IntN(10)*12 + 70
			}
		}
		// Change spatial chroma a quarter-second into each shot without
		// moving the luminance structure used for the 1 Hz hash recall.
		for phase, repeat := range [...]int{fps / 4, fps * 3 / 4} {
			for y := 0; y < height; y++ {
				for x := 0; x < width; x++ {
					i := (y*width + x) * 3
					l := luma[y/16][x/32] + (x*3+y*5)%9
					sign := 1 - 2*((x/16+y/12+phase*(x/32))%2)
					if reverseChroma {
						sign = -sign
					}
					pixels[i], pixels[i+1], pixels[i+2] = byte(l+60*sign), byte(l-30*sign), byte(l-5*sign)
				}
			}
			for range repeat {
				if _, err := raw.Write(pixels); err != nil {
					t.Fatal(err)
				}
			}
		}
	}
	if err := raw.Close(); err != nil {
		t.Fatal(err)
	}
	runFFmpeg(t, ffmpeg, "-v", "error", "-f", "rawvideo", "-pixel_format", "rgb24", "-video_size", "256x144", "-framerate", "20", "-i", raw.Name(),
		"-pix_fmt", "yuv420p", "-c:v", "ffv1", path)
}
