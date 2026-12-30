package services

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"video-master/models"
)

func TestVideoEditNavigateFrame(t *testing.T) {
	s, media := newFakeEditService(t)
	v := media.addFakeSource(t, t.TempDir(), "vfr.mkv", 4000)
	view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
	pre, _ := s.PreflightProject(context.Background(), view.ID)
	request := EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: pre.Sources[0].SourceVersion}
	original := s.runOutput
	s.runOutput = func(ctx context.Context, name string, args []string) (string, string, error) {
		if strings.Contains(strings.Join(args, " "), "frame=best_effort_timestamp_time") {
			return "0.000000\n0.040000\n0.120500\n1.500000\n3.960000\n", "", nil
		}
		return original(ctx, name, args)
	}
	for _, tc := range []struct {
		at        int64
		direction int
		want      int64
	}{
		{40, 1, 120}, {120, -1, 40}, {50, 0, 120}, {0, -1, 0}, {3960, 1, 3960}, {1999, -1, 1500},
	} {
		request.AtMS, request.Direction = tc.at, tc.direction
		got, err := s.NavigateFrame(context.Background(), request)
		if err != nil || got.AtMS != tc.want {
			t.Fatalf("%+v => %+v %v", tc, got, err)
		}
	}
	request.VideoID++
	if _, err := s.NavigateFrame(context.Background(), request); err == nil {
		t.Fatal("foreign source accepted")
	}
	request.VideoID = v.ID
	request.SourceVersion = "stale"
	if _, err := s.NavigateFrame(context.Background(), request); err == nil || !strings.HasPrefix(err.Error(), "source_changed:") {
		t.Fatalf("stale source: %v", err)
	}
	request.SourceVersion = pre.Sources[0].SourceVersion
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := s.NavigateFrame(ctx, request); err == nil {
		t.Fatal("cancelled request accepted")
	}
	s.runOutput = func(ctx context.Context, name string, args []string) (string, string, error) {
		if strings.Contains(strings.Join(args, " "), "frame=best_effort_timestamp_time") {
			return "", "", errors.New("timeout")
		}
		return original(ctx, name, args)
	}
	if _, err := s.NavigateFrame(context.Background(), request); err == nil || !strings.HasPrefix(err.Error(), "frame_unavailable:") {
		t.Fatalf("failed read: %v", err)
	}
}

func TestVideoEditNavigateFrameWindowIsNotMediaEnd(t *testing.T) {
	s, media := newFakeEditService(t)
	v := media.addFakeSource(t, t.TempDir(), "sparse.mkv", 60000)
	view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
	pre, _ := s.PreflightProject(context.Background(), view.ID)
	original := s.runOutput
	raw := "20.000000\n"
	s.runOutput = func(ctx context.Context, name string, args []string) (string, string, error) {
		if strings.Contains(strings.Join(args, " "), "frame=best_effort_timestamp_time") {
			return raw, "", nil
		}
		return original(ctx, name, args)
	}
	for _, direction := range []int{-1, 1} {
		_, err := s.NavigateFrame(context.Background(), EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: pre.Sources[0].SourceVersion, AtMS: 20000, Direction: direction})
		if err == nil || !strings.HasPrefix(err.Error(), "frame_unavailable:") {
			t.Fatalf("window edge reported as media edge: %v", err)
		}
	}
	raw = "0.000000\n"
	_, err := s.NavigateFrame(context.Background(), EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: pre.Sources[0].SourceVersion, AtMS: 0, Direction: 1})
	if err == nil {
		t.Fatal("sparse next frame silently clamped")
	}
}

func TestVideoEditNavigateFrameChecksAfterRead(t *testing.T) {
	s, media := newFakeEditService(t)
	v := media.addFakeSource(t, t.TempDir(), "change.mkv", 4000)
	view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
	pre, _ := s.PreflightProject(context.Background(), view.ID)
	original := s.runOutput
	s.runOutput = func(ctx context.Context, name string, args []string) (string, string, error) {
		if strings.Contains(strings.Join(args, " "), "frame=best_effort_timestamp_time") {
			if err := os.WriteFile(v.Path, []byte("modified while probing"), 0600); err != nil {
				t.Fatal(err)
			}
			return "0\n0.04\n", "", nil
		}
		return original(ctx, name, args)
	}
	_, err := s.NavigateFrame(context.Background(), EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: pre.Sources[0].SourceVersion, Direction: 1})
	if err == nil || !strings.HasPrefix(err.Error(), "source_changed:") {
		t.Fatalf("source change ignored: %v", err)
	}
}

func TestVideoEditNavigateRealVFRFrames(t *testing.T) {
	ffmpeg, _ := requireEditFFmpeg(t)
	s := newRealEditService(t)
	path := filepath.Join(t.TempDir(), "vfr.mkv")
	runFixtureCommand(t, ffmpeg, "-v", "error", "-threads", "2", "-filter_threads", "1", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=25:d=2", "-vf", "select='eq(n,0)+eq(n,1)+eq(n,4)+eq(n,10)+eq(n,30)'", "-fps_mode", "vfr", "-c:v", "libx264", "-threads", "2", path)
	v := insertEditVideo(t, path)
	view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
	pre, err := s.PreflightProject(context.Background(), view.ID)
	if err != nil {
		t.Fatal(err)
	}
	req := EditFrameRequest{ProjectID: view.ID, VideoID: v.ID, SourceVersion: pre.Sources[0].SourceVersion, AtMS: 40, Direction: 1}
	got, err := s.NavigateFrame(context.Background(), req)
	if err != nil || got.AtMS != 160 {
		t.Fatalf("actual VFR next: %+v %v", got, err)
	}
	req.AtMS = 160
	req.Direction = -1
	got, err = s.NavigateFrame(context.Background(), req)
	if err != nil || got.AtMS != 40 {
		t.Fatalf("actual VFR previous: %+v %v", got, err)
	}
}

func TestVideoEditFrameWindowMatchesFullProbe(t *testing.T) {
	ffmpeg, ffprobe := requireEditFFmpeg(t)
	s := newRealEditService(t)
	ctx := context.Background()
	for _, tc := range []struct{ name, rate, filter string }{
		{"long-gop", "25", "null"},
		{"vfr", "30000/1001", "select='not(mod(n,3))+eq(mod(n,9),1)'"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "window.mp4")
			runFixtureCommand(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "testsrc2=s=160x90:r="+tc.rate+":d=36",
				"-vf", tc.filter, "-fps_mode", "vfr", "-c:v", "libx264", "-threads", "2", "-g", "250", "-bf", "3", "-x264-params", "scenecut=0:b-adapt=0", "-video_track_timescale", "90000", path)
			// 以全片解码的整数 PTS 作基准，不使用局部探测和浮点解析逻辑。
			raw := runFixtureCommand(t, ffprobe, "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=best_effort_timestamp,pict_type,key_frame:stream=time_base", "-of", "json", path)
			var full struct {
				Streams []struct {
					Base string `json:"time_base"`
				} `json:"streams"`
				Frames []struct {
					PTS  int64  `json:"best_effort_timestamp"`
					Type string `json:"pict_type"`
					Key  int    `json:"key_frame"`
				} `json:"frames"`
			}
			if err := json.Unmarshal([]byte(raw), &full); err != nil {
				t.Fatal(err)
			}
			if len(full.Streams) != 1 || full.Streams[0].Base != "1/90000" {
				t.Fatalf("unexpected time base: %+v", full.Streams)
			}
			var all []int64
			var hasB, variable bool
			lastKey, maxGOP := 0, 0
			for i, f := range full.Frames {
				hasB = hasB || f.Type == "B"
				if f.Key == 1 {
					maxGOP = max(maxGOP, i-lastKey)
					lastKey = i
				}
				if i > 1 && f.PTS-full.Frames[i-1].PTS != full.Frames[1].PTS-full.Frames[0].PTS {
					variable = true
				}
				all = append(all, f.PTS/90)
			}
			if !hasB || maxGOP < 200 || variable != (tc.name == "vfr") {
				t.Fatalf("fixture B=%v GOP=%d variable=%v", hasB, maxGOP, variable)
			}
			v := insertEditVideo(t, path)
			open, err := s.OpenCrop(ctx, v.ID)
			if err != nil {
				t.Fatal(err)
			}
			d := open.Source.DurationMS
			for _, test := range []struct {
				at, start, end int64
				direction      int
			}{
				{0, 0, 9000, -1},
				{16000, 7000, 25000, 1},
				{22200, 13200, 31200, -1},
				{d - 1, d - 9001, d, 0},
			} {
				req := EditFrameRequest{ProjectID: open.Project.ID, VideoID: v.ID, SourceVersion: open.Source.SourceVersion, AtMS: test.at, Direction: test.direction}
				got, err := s.NavigateFrameWindow(ctx, req)
				if err != nil {
					t.Fatalf("at %d: %v", test.at, err)
				}
				if got.WindowStartMS != test.start || got.WindowEndMS != test.end {
					t.Fatalf("at %d: window [%d,%d]", test.at, got.WindowStartMS, got.WindowEndMS)
				}
				var want []int64
				for _, ms := range all {
					if ms >= test.start && ms <= test.end {
						want = append(want, ms)
					}
				}
				if !slices.Equal(got.FrameTimesMS, want) {
					t.Fatalf("at %d: got %d timestamps, expected exact full-probe subset (%d)", test.at, len(got.FrameTimesMS), len(want))
				}
				if tc.name == "long-gop" && test.at == 16000 && got.AtMS != 16040 {
					t.Fatalf("direction +1 at 16000: %d", got.AtMS)
				}
			}
		})
	}
}
