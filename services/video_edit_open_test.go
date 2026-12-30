package services

import (
	"context"
	"testing"
	"video-master/database"
	"video-master/models"
)

func TestVideoEditOpenCropConcurrent(t *testing.T) {
	s, m := newFakeEditService(t)
	v := m.addFakeSource(t, t.TempDir(), "film.mkv", 4000)
	second := NewVideoEditService(nil, nil, t.TempDir())
	second.runOutput, second.findFFprobe = m.output, s.findFFprobe
	defer second.StopAndWait()
	ctx := context.Background()
	type answer struct {
		result *EditOpenResult
		err    error
	}
	answers := make(chan answer, 2)
	for _, svc := range []*VideoEditService{s, second} {
		go func() { r, err := svc.OpenCrop(ctx, v.ID); answers <- answer{r, err} }()
	}
	first, next := <-answers, <-answers
	if first.err != nil || next.err != nil {
		t.Fatalf("%v %v", first.err, next.err)
	}
	a, b := first.result, next.result
	if a.Project.ID != b.Project.ID || a.Created == b.Created || a.Project.Revision != 1 {
		t.Fatalf("open: %+v %+v", a, b)
	}
	var n int64
	if err := database.DB.Model(&models.VideoEditProject{}).Count(&n).Error; err != nil || n != 1 {
		t.Fatalf("drafts %d %v", n, err)
	}
	item := a.Project.Recipe.Crop.Items[0]
	if item.SourceVersion == "" || item.SourceVersion != a.Source.SourceVersion || *item.Rect != (EditCropRect{Width: 320, Height: 180}) {
		t.Fatalf("%+v", item)
	}
	newer, err := s.DuplicateProject(ctx, a.Project.ID)
	if err != nil {
		t.Fatal(err)
	}
	newer = mustUpdateRecipe(t, s, newer, func(r *EditRecipe) { r.Crop.Items[0].Rect.Width = 100 })
	opened, err := s.OpenCrop(ctx, v.ID)
	if err != nil || opened.Created || opened.Project.ID != newer.ID || opened.Project.Recipe.Crop.Items[0].Rect.Width != 100 {
		t.Fatalf("existing: %+v %v", opened, err)
	}
}
