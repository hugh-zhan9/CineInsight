package services

import (
	"context"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"video-master/models"
)

func TestVideoEditCropRemoveRanges(t *testing.T) {
	s, m := newFakeEditService(t)
	v := m.addFakeSource(t, t.TempDir(), "cuts.mkv", 4000)
	ctx := context.Background()
	view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
	source, err := s.CropSource(ctx, view.ID, v.ID)
	if err != nil {
		t.Fatal(err)
	}
	legacy := EditCropRange{100, 2100}
	view = mustUpdateRecipe(t, s, view, func(r *EditRecipe) {
		r.Crop.Items[0] = EditCropItem{VideoID: v.ID, Rect: &EditCropRect{Width: 320, Height: 180}, SourceVersion: source.SourceVersion, Range: &legacy}
	})
	view, err = s.GetProject(ctx, view.ID)
	if err != nil || view.Recipe.Crop.Items[0].Range == nil || *view.Recipe.Crop.Items[0].Range != legacy || view.Recipe.Crop.Items[0].RemoveRanges != nil {
		t.Fatalf("legacy: %+v %v", view, err)
	}
	for _, invalid := range []EditCropRange{{0, 500}, {-1, 10}, {10, 10}, {10, 9}} {
		r := view.Recipe
		if invalid.StartMS != 0 {
			r.Crop.Items[0].Range = nil
		}
		r.Crop.Items[0].RemoveRanges = []EditCropRange{invalid}
		if _, err := s.UpdateRecipe(ctx, EditRecipeUpdateRequest{ProjectID: view.ID, ExpectedRevision: view.Revision, Recipe: r}); VideoEditErrorCode(err) != "recipe_invalid" {
			t.Fatalf("%v: %v", invalid, err)
		}
	}
	for _, removed := range [][]EditCropRange{{{0, 2000}, {2000, 4000}}, {{3000, 4001}}} {
		view = mustUpdateRecipe(t, s, view, func(r *EditRecipe) { r.Crop.Items[0].Range = nil; r.Crop.Items[0].RemoveRanges = removed })
		pre, err := s.PreflightProject(ctx, view.ID)
		if err != nil || pre.Ready || !editIssueCodes(pre.Errors)["range_invalid"] {
			t.Fatalf("cuts %v: %+v %v", removed, pre, err)
		}
	}
	view = mustUpdateRecipe(t, s, view, func(r *EditRecipe) {
		r.Crop.Items[0].RemoveRanges = []EditCropRange{{3000, 4000}, {200, 400}, {0, 200}, {300, 600}}
	})
	if !slices.Equal(view.Recipe.Crop.Items[0].RemoveRanges, []EditCropRange{{0, 600}, {3000, 4000}}) {
		t.Fatal(view.Recipe.Crop.Items)
	}
}

func TestVideoEditCropRemoveRangesEndToEnd(t *testing.T) {
	ffmpeg, ffprobe := requireEditFFmpeg(t)
	s := newRealEditService(t)
	dir := t.TempDir()
	path := filepath.Join(dir, "cuts.mp4")
	runFixtureCommand(t, ffmpeg, "-v", "error", "-f", "lavfi", "-i", "color=black:s=160x90:r=25:d=6", "-f", "lavfi", "-i", "sine=sample_rate=48000:duration=6", "-vf", "drawbox=c=white:t=fill:enable='between(t,1,1.99)',drawbox=c=gray:t=fill:enable='between(t,4,4.99)'", "-c:v", "libx264", "-threads", "2", "-g", "25", "-bf", "0", "-c:a", "aac", path)
	writeEditTestFile(t, filepath.Join(dir, "cuts.srt"), trimSidecarFixture)
	hash := sha256OfFile(t, path)
	v := insertEditVideo(t, path)
	ctx := context.Background()
	for _, mode := range []string{"precise", "fast"} {
		t.Run(mode, func(t *testing.T) {
			view := mustEditProject(t, s, models.VideoEditKindCrop, v.ID)
			source, err := s.CropSource(ctx, view.ID, v.ID)
			if err != nil {
				t.Fatal(err)
			}
			rect := EditCropRect{X: 20, Width: 120, Height: 90}
			if mode == "fast" {
				rect = EditCropRect{Width: 160, Height: 90}
			}
			view = mustUpdateRecipe(t, s, view, func(r *EditRecipe) {
				r.Crop.Items[0] = EditCropItem{VideoID: v.ID, Rect: &rect, SourceVersion: source.SourceVersion, RemoveRanges: []EditCropRange{{1000, 5999}}}
			})
			pre, err := s.PreflightProject(ctx, view.ID)
			if err != nil || pre.Ready || !editIssueCodes(pre.Errors)["range_invalid"] {
				t.Fatalf("empty last segment: %+v %v", pre, err)
			}
			r := view.Recipe
			r.Crop.Items[0].RemoveRanges = []EditCropRange{{0, 1000}, {2000, 4000}, {5000, 6000}}
			view, err = s.UpdateRecipe(ctx, EditRecipeUpdateRequest{ProjectID: view.ID, ExpectedRevision: view.Revision, Recipe: r, Mode: mode})
			if err != nil {
				t.Fatal(err)
			}
			pre, err = s.PreflightProject(ctx, view.ID)
			if err != nil || !pre.Ready || pre.Fast.Available != (mode == "fast") || pre.Outputs[0].PublishMode != "save_copy" {
				t.Fatalf("preflight: %+v %v", pre, err)
			}
			queueAllAcknowledged(t, s, view.ID)
			done := waitEditProject(t, s, view.ID, 30*time.Second, models.VideoEditStatusCompleted, models.VideoEditStatusFailed)
			if done.Status != models.VideoEditStatusCompleted {
				t.Fatalf("export: %+v", done.Items)
			}
			_, out := outputPathOf(t, done, 1)
			if out == path || sha256OfFile(t, path) != hash {
				t.Fatal("original replaced")
			}
			p := probeOutputFile(t, ffprobe, out)
			if p.durationMS < 1900 || p.durationMS > 2100 || len(p.audio) != 1 || p.width != rect.Width {
				t.Fatalf("output: %+v", p)
			}
			pcm := runFixtureCommand(t, ffmpeg, "-v", "error", "-i", out, "-map", "0:a:0", "-ar", "48000", "-ac", "1", "-f", "s16le", "-")
			if ms := len(pcm) / 96; ms < 1900 || ms > 2100 {
				t.Fatalf("audio: %d ms", ms)
			}
			if before, after := grayFrame(t, ffmpeg, out, .90)[0], grayFrame(t, ffmpeg, out, 1.10)[0]; before < 230 || after < 110 || after > 150 {
				t.Fatalf("seam: %d %d", before, after)
			}
			sub := readFileString(t, strings.TrimSuffix(out, filepath.Ext(out))+".srt")
			if !strings.Contains(sub, "00:00:00,000 --> 00:00:00,500\n片头前") || !strings.Contains(sub, "00:00:01,000 --> 00:00:01,600\n跨切点") || strings.Contains(sub, "片头中") || strings.Contains(sub, "片头后") {
				t.Fatal(sub)
			}
		})
	}
}
