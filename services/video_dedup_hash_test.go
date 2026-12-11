package services

import (
	"context"
	"fmt"
	"math/bits"
	"os"
	"path/filepath"
	"testing"
	"video-master/database"
	"video-master/models"
)

func TestVideoDedupReusesPersistedCropForFrameHashAndVerification(t *testing.T) {
	setupCleanupServiceTestDB(t)
	root := t.TempDir()
	marker := filepath.Join(root, "unexpected-probe")
	probe := "#!/bin/sh\nprintf x >> \"$CINEINSIGHT_TEST_CROP_PROBE\"\nexit 1\n"
	if err := os.WriteFile(filepath.Join(root, "ffprobe"), []byte(probe), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", root+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("CINEINSIGHT_TEST_CROP_PROBE", marker)
	left := probedFixtureVideo(t, root, "left.mp4", "one")
	right := probedFixtureVideo(t, root, "right.mp4", "another")
	ctx := context.Background()
	want := videoContentCropRect{X: 20, Y: 30, W: 600, H: 420, DisplayW: 640, DisplayH: 480, Applied: true}
	for _, video := range []models.Video{left, right} {
		seedPerceptualHashRow(t, video, "ec24b8a3907f651d")
		if err := database.DB.Model(&models.VideoPerceptualHash{}).Where("video_id = ?", video.ID).
			Updates(map[string]any{"crop_detected": true, "crop_applied": true, "crop_x": want.X, "crop_y": want.Y,
				"crop_w": want.W, "crop_h": want.H, "crop_display_w": want.DisplayW, "crop_display_h": want.DisplayH}).Error; err != nil {
			t.Fatal(err)
		}
	}
	frames := newTestFrameHashService(t, func(_ context.Context, _ string, crop videoContentCropRect, consume func([]byte)) error {
		if crop != want {
			return fmt.Errorf("frame runner got crop %+v, want %+v", crop, want)
		}
		consume(ascendingGrayscaleFrame())
		return nil
	})
	if err := frames.Refresh(ctx, left); err != nil {
		t.Fatal(err)
	}
	svc := &CleanupService{nearVerify: func(ctx context.Context, a, b models.Video, aSize, aMod, bSize, bMod int64, opts videoVerifyOptions) (bool, error) {
		filters, ok := videoVerifyFilters(ctx, clipSequence{video: a, sourceSize: aSize, sourceMod: aMod},
			clipSequence{video: b, sourceSize: bSize, sourceMod: bMod}, opts.CropMode)
		if !ok || filters != [2]string{want.ffmpegSARCropPrefix(), want.ffmpegSARCropPrefix()} {
			return false, fmt.Errorf("persisted crop not used: %v, comparable=%v", filters, ok)
		}
		return true, nil
	}}
	result, err := svc.AnalyzeCleanupCandidates(CleanupCriteria{})
	if err != nil || len(result.NearDuplicateGroups) != 1 {
		t.Fatalf("cleanup did not verify with persisted crops: %+v, err=%v", result, err)
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatalf("crop detection unexpectedly ran: stat err=%v", err)
	}
	row := frameHashSequenceRow(t, left.ID)
	if err := database.DB.Delete(&models.VideoPerceptualHash{}, "video_id = ?", left.ID).Error; err != nil {
		t.Fatal(err)
	}
	if crop, ok := loadPersistedVideoCropRect(ctx, left.ID, row.SourceSize, row.SourceModTimeNS); !ok || crop != want {
		t.Fatalf("frame hash row did not persist crop: %+v, found=%v", crop, ok)
	}
	if _, ok := loadPersistedVideoCropRect(ctx, left.ID, row.SourceSize, row.SourceModTimeNS+1); ok {
		t.Fatal("stale crop was reused")
	}
}

func TestVideoDedupHashVerticalBitOrder(t *testing.T) {
	gray := make([]byte, 72)
	gray[0], gray[7], gray[7*8+5] = 1, 1, 1
	hash, err := verticalDHashFromGrayscale(gray)
	if err != nil || formatDHashHex(hash) != "8100000000000004" {
		t.Fatalf("hash = %016x, err = %v", hash, err)
	}
	if _, err := verticalDHashFromGrayscale(gray[:71]); err == nil {
		t.Fatal("accepted a truncated grayscale frame")
	}
}

func TestVideoDedupHashMirrorAndFractionalArea(t *testing.T) {
	for _, dims := range [][2]int{{8, 9}, {27, 23}} {
		w, h := dims[0], dims[1]
		gray, flipped := make([]byte, w*h), make([]byte, w*h)
		for y := 0; y < h; y++ {
			for x := 0; x < w; x++ {
				value := byte(192 * (((x/2)*(y/3) + x/3 + y/4) % 2))
				gray[y*w+x], flipped[y*w+w-1-x] = value, value
			}
		}
		original, ok := verticalDHashFromGrayRegion(gray, w, h, 0, 0, w, h)
		reflected, reflectedOK := verticalDHashFromGrayRegion(flipped, w, h, 0, 0, w, h)
		if w == 8 {
			var err error
			original, err = verticalDHashFromGrayscale(gray)
			if err != nil {
				t.Fatal(err)
			}
			reflected, err = verticalDHashFromGrayscale(flipped)
			if err != nil {
				t.Fatal(err)
			}
		}
		if !ok || !reflectedOK || original == 0 || original == reflected || bits.OnesCount64(mirrorVerticalDHash64(original)^reflected) != 0 {
			t.Fatalf("%dx%d: original=%016x, flipped=%016x, mirrored=%016x", w, h, original, reflected, mirrorVerticalDHash64(original))
		}
	}
	// A source pixel straddles two target columns of width 9/8 and must
	// contribute to both. A bright pixel outside the crop must contribute to neither.
	gray := make([]byte, 12*11)
	gray[12+2+1], gray[12+11] = 240, 240
	if hash, ok := verticalDHashFromGrayRegion(gray, 12, 11, 2, 1, 9, 9); !ok || hash != 0xc000000000000000 {
		t.Fatalf("fractional area: hash=%016x, ok=%v", hash, ok)
	}
	if _, ok := verticalDHashFromGrayRegion(gray, 12, 11, 4, 1, 9, 9); ok {
		t.Fatal("accepted out-of-bounds crop")
	}
	if _, ok := verticalDHashFromGrayRegion(gray, 12, 11, 0, 0, 1, 9); ok {
		t.Fatal("accepted a one-pixel-wide crop")
	}
}

func TestVideoDedupHashPerceptualCrops(t *testing.T) {
	if x, y, w, h, ok := centerCropSubRect(80, 50, videoDedupCenterCropRatio); !ok || x != 8 || y != 5 || w != 64 || h != 40 {
		t.Fatalf("center rectangle: %d,%d %dx%d, ok=%v", x, y, w, h, ok)
	}
	if x, y, w, h, ok := portraitCropSubRect(80, 64); !ok || x != 22 || y != 0 || w != 36 || h != 64 {
		t.Fatalf("portrait rectangle: %d,%d %dx%d, ok=%v", x, y, w, h, ok)
	}
	for _, tc := range []struct {
		w, h             int
		center, portrait bool
	}{{80, 64, true, true}, {64, 80, true, false}, {64, 64, true, false}, {15, 12, true, false}, {8, 9, false, false}} {
		gray := make([]byte, tc.w*tc.h)
		for i := range gray {
			gray[i] = byte(255 - i/tc.w)
		}
		full, center, portrait, err := computePerceptualFrameHashes(gray, tc.w, tc.h)
		if err != nil || full != "ffffffffffffffff" ||
			(tc.center && center != full) || (!tc.center && center != "") ||
			(tc.portrait && portrait != full) || (!tc.portrait && portrait != "") {
			t.Fatalf("%dx%d: full=%q center=%q portrait=%q err=%v", tc.w, tc.h, full, center, portrait, err)
		}
	}
}

func TestVideoDedupHashRealFFmpegCrop(t *testing.T) {
	ffmpeg, err := findThumbnailFFmpeg()
	if err != nil {
		t.Skip("ffmpeg unavailable")
	}
	if _, err := findFFProbeBinary(); err != nil {
		t.Skip("ffprobe unavailable")
	}
	dir := t.TempDir()
	source := filepath.Join(dir, "source.mkv")
	dark := filepath.Join(dir, "dark.mkv")
	runFFmpeg(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=12", "-t", "3", "-c:v", "ffv1", source)
	runFFmpeg(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i",
		"color=black:size=320x240:rate=12,geq=lum='25+8*sin(X/7)*cos(Y/11)':cb=128:cr=128",
		"-t", "3", "-c:v", "ffv1", dark)
	ctx := context.Background()
	for _, path := range []string{source, dark} {
		crop, detected := detectVideoContentCrop(ctx, path, 0)
		if !detected || crop.Applied || crop.DisplayW != 320 || crop.DisplayH <= 0 {
			t.Fatalf("%s should retain the display canvas: %+v", filepath.Base(path), crop)
		}
	}
	hashesFor := func(path string) []uint64 {
		t.Helper()
		var hashes []uint64
		crop, _ := detectVideoContentCrop(ctx, path, 0)
		if err := ffmpegFrameHashRawFrames(ctx, path, crop, func(frame []byte) {
			hash, err := verticalDHashFromGrayscale(frame)
			if err != nil {
				t.Fatal(err)
			}
			hashes = append(hashes, hash)
		}); err != nil {
			t.Fatal(err)
		}
		if len(hashes) != 3 {
			t.Fatalf("3-second fixture returned %d hashes", len(hashes))
		}
		return hashes
	}
	want := hashesFor(source)
	for _, tc := range []struct{ name, filter string }{
		{"letterbox", "pad=320:240:0:30"},
		{"anamorphic", "pad=320:240:0:30,scale=160:240:flags=area,setsar=2"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := filepath.Join(dir, tc.name+".mkv")
			runFFmpeg(t, ffmpeg, "-v", "error", "-i", source, "-vf", tc.filter, "-c:v", "ffv1", path)
			crop, detected := detectVideoContentCrop(ctx, path, 3)
			if !detected || !crop.Applied || crop.DisplayW != 320 || crop.DisplayH != 240 ||
				crop.X != 0 || crop.Y != 30 || crop.W != 320 || crop.H != 180 || crop.contentAspect() != 320.0/180 {
				t.Fatalf("incorrect display crop: %+v", crop)
			}
			for i, got := range hashesFor(path) {
				if distance := bits.OnesCount64(got ^ want[i]); distance > 4 {
					t.Fatalf("frame %d hash differs from the original by %d bits", i, distance)
				}
			}
		})
	}
}
