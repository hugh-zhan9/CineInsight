package services

import (
	"context"
	"math/bits"
	"path/filepath"
	"testing"
)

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
		crop := detectVideoContentCrop(ctx, path, 0)
		if crop.Applied || crop.DisplayW != 320 || crop.DisplayH <= 0 {
			t.Fatalf("%s should retain the display canvas: %+v", filepath.Base(path), crop)
		}
	}
	hashesFor := func(path string) []uint64 {
		t.Helper()
		var hashes []uint64
		if err := ffmpegFrameHashRawFrames(ctx, path, func(frame []byte) {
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
			crop := detectVideoContentCrop(ctx, path, 3)
			if !crop.Applied || crop.DisplayW != 320 || crop.DisplayH != 240 ||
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
