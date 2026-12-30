package services

import (
	"bytes"
	"context"
	"encoding/base64"
	"image"
	"image/color"
	"image/jpeg"
	"path/filepath"
	"testing"
	"time"
)

func TestVideoEditStillFrameAccuracy(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	path := filepath.Join(t.TempDir(), "pts.mp4")
	// 7 帧逐帧提亮，左两列保持全黑。第 3 帧的 PTS 为 66.733… ms。
	runFixtureCommand(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "nullsrc=s=1280x720:r=30000/1001,geq=lum='if(lt(X,2),16,32+30*N)':cb=128:cr=128", "-frames:v", "7", "-threads", "2", "-c:v", "libx264", "-qp", "0", path)
	v := insertEditVideo(t, path)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := s.slot.Acquire(ctx); err != nil {
		t.Fatal(err)
	}
	defer s.slot.Release()
	open, err := s.OpenCrop(ctx, v.ID)
	if err != nil {
		t.Fatal(err)
	}
	strip, err := s.Filmstrip(ctx, v.ID, 0, open.Source.DurationMS, 7, 160)
	if err != nil {
		t.Fatal(err)
	}
	data, err := base64.StdEncoding.DecodeString(strip.ImageBase64)
	if err != nil {
		t.Fatal(err)
	}
	film, err := jpeg.Decode(bytes.NewReader(data))
	if err != nil {
		t.Fatal(err)
	}
	if len(strip.Frames) != 7 {
		t.Fatal(strip.Frames)
	}
	gray := func(img image.Image, x int) int { return int(color.GrayModel.Convert(img.At(x, 40)).(color.Gray).Y) }
	for _, tc := range []struct {
		ms, at int64
		index  int
	}{
		{33, 33, 1}, {34, 66, 2}, {66, 66, 2}, {67, 100, 3}, {201, 200, 6}, {open.Source.DurationMS, 200, 6},
	} {
		if strip.Frames[tc.index].AtMS != tc.at {
			t.Fatalf("filmstrip: %+v", strip.Frames)
		}
		if tc.ms < open.Source.DurationMS {
			pos, err := s.NavigateFrame(ctx, EditFrameRequest{ProjectID: open.Project.ID, VideoID: v.ID, SourceVersion: open.Source.SourceVersion, AtMS: tc.ms})
			if err != nil || pos.AtMS != tc.at {
				t.Fatalf("%d: %+v %v", tc.ms, pos, err)
			}
		}
		still, err := s.Still(ctx, v.ID, tc.ms, 0)
		if err != nil {
			t.Fatal(err)
		}
		img, err := jpeg.Decode(bytes.NewReader(still.JPEG))
		if err != nil {
			t.Fatal(err)
		}
		if img.Bounds() != image.Rect(0, 0, 1280, 720) || gray(img, 0) > 5 || gray(img, 1) > 5 || gray(img, 2) < 45 {
			t.Fatalf("ms=%d bounds=%v edge=%d,%d,%d", tc.ms, img.Bounds(), gray(img, 0), gray(img, 1), gray(img, 2))
		}
		if delta := gray(img, 80) - gray(film, tc.index*160+80); delta > 5 || delta < -5 {
			t.Fatalf("ms=%d still and tile %d differ by %d", tc.ms, tc.index, delta)
		}
	}
}

func TestVideoEditStillDisplaySize(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	dir := t.TempDir()
	sar, rot := filepath.Join(dir, "wide.mp4"), filepath.Join(dir, "rot.mp4")
	runFixtureCommand(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=5:d=1", "-vf", "setsar=2/1", "-c:v", "libx264", sar)
	runFixtureCommand(t, ffmpeg, "-v", "error", "-display_rotation:v:0", "90", "-i", sar, "-c", "copy", rot)
	wide, portrait := insertEditVideo(t, sar), insertEditVideo(t, rot)
	for _, tc := range []struct {
		id               uint
		w, width, height int
	}{{wide.ID, 0, 320, 90}, {portrait.ID, 0, 90, 320}, {wide.ID, 160, 160, 46}, {portrait.ID, 72, 72, 256}} {
		still, err := s.Still(context.Background(), tc.id, 0, tc.w)
		if err != nil {
			t.Fatal(err)
		}
		cfg, err := jpeg.DecodeConfig(bytes.NewReader(still.JPEG))
		if err != nil || cfg.Width != tc.width || cfg.Height != tc.height || cfg.Width != still.Width || cfg.Height != still.Height {
			t.Fatalf("want %+v got %+v %v", tc, cfg, err)
		}
	}
}
