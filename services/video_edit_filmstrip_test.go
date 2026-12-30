package services

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"image/jpeg"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"video-master/models"
)

func TestVideoEditFilmstripVFR(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	path := filepath.Join(t.TempDir(), "vfr.mkv")
	runFixtureCommand(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:d=12", "-vf", "select='eq(n,0)+eq(n,1)+eq(n,4)+eq(n,10)+eq(n,30)+gte(n,50)',setsar=2/1", "-fps_mode", "vfr", "-c:v", "libx264", "-threads", "2", path)
	v := insertEditVideo(t, path)
	otherPath := filepath.Join(t.TempDir(), "other.mkv")
	writeEditTestFile(t, otherPath, "other")
	other := insertEditVideo(t, otherPath)
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := s.slot.Acquire(ctx); err != nil {
		t.Fatal(err)
	}
	defer s.slot.Release()
	for _, tc := range []struct {
		start, end int64
		count      int
		want       []EditFramePosition
	}{
		{0, 1500, 40, []EditFramePosition{{0}, {40}, {160}, {400}, {1200}}},
		{40, 1500, 2, []EditFramePosition{{40}, {1200}}},
		{0, 12000, 2, []EditFramePosition{{0}, {6000}}},
	} {
		got, err := s.Filmstrip(ctx, v.ID, tc.start, tc.end, tc.count, 160)
		if err != nil {
			t.Fatal(err)
		}
		if got.Exact != (tc.end <= 10000) || got.TileHeight != 46 || got.TileWidth != 160 || !slices.Equal(got.Frames, tc.want) {
			t.Fatalf("frames %+v height %d exact %t", got.Frames, got.TileHeight, got.Exact)
		}
		b, err := base64.StdEncoding.DecodeString(got.ImageBase64)
		if err != nil {
			t.Fatal(err)
		}
		img, err := jpeg.Decode(bytes.NewReader(b))
		if err != nil || img.Bounds().Dx() != 160*len(tc.want) || img.Bounds().Dy() != 46 {
			t.Fatalf("JPEG mismatch %v", err)
		}
		if tc.count != 40 {
			continue
		}
		for _, kind := range []string{"crop", "trim_intro", "merge", "hd_replace"} {
			ids := []uint{v.ID}
			if kind == "merge" || kind == "hd_replace" {
				ids = append(ids, other.ID)
			}
			view := mustEditProject(t, s, kind, ids...)
			pos, err := s.NavigateFrame(ctx, EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: got.SourceVersion, AtMS: 40, Direction: 1})
			if err != nil || pos.AtMS != 160 {
				t.Fatalf("%s: %v %v", kind, pos, err)
			}
		}
	}
	if _, err := filmstripPackets("#tb 0: 1/1000000\n0,0,0,40000,1200,0\n", 2000); VideoEditErrorCode(err) != "frame_unavailable" {
		t.Fatalf("unmatched pixels: %v", err)
	}
}

func TestVideoEditFrameCancellationReleasesSlot(t *testing.T) {
	s, m := newFakeEditService(t)
	v := m.addFakeSource(t, t.TempDir(), "sample.mkv", 4000)
	view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	source, err := s.CropSource(ctx, view.ID, v.ID)
	if err != nil {
		t.Fatal(err)
	}
	started := make(chan struct{})
	original := s.runOutput
	s.runOutput = func(ctx context.Context, bin string, args []string) (string, string, error) {
		if strings.Contains(strings.Join(args, " "), "frame=best_effort_timestamp_time") {
			close(started)
			<-ctx.Done()
			return "", "", ctx.Err()
		}
		return original(ctx, bin, args)
	}
	run, stop := context.WithCancel(ctx)
	defer stop()
	done := make(chan error, 1)
	go func() {
		_, err := s.NavigateFrame(run, EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: source.SourceVersion})
		done <- err
	}()
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	wait, abort := context.WithTimeout(ctx, 50*time.Millisecond)
	defer abort()
	if _, err := s.Filmstrip(wait, v.ID, 0, 500, 1, 80); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatal(err)
	}
	stop()
	if err := <-done; !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
	if err := s.cropSourceSlot.Acquire(ctx); err != nil {
		t.Fatal(err)
	}
	s.cropSourceSlot.Release()
}
