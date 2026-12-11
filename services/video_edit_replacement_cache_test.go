package services

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"

	"gorm.io/gorm"
)

func TestReplacementCandidateCacheInvalidatesOnChanges(t *testing.T) {
	db := dbtest.OpenRaw(t)
	if err := database.ApplySchema(db); err != nil {
		t.Fatal(err)
	}
	queries := 0
	if err := db.Callback().Query().After("gorm:query").Register("test:replacement_queries", func(tx *gorm.DB) {
		if tx.Statement.Table == "video_edit_items" {
			queries++
		}
	}); err != nil {
		t.Fatal(err)
	}

	dir := t.TempDir()
	path := filepath.Join(dir, "movie.mp4")
	assertPending := func(want bool, wantQueries int) {
		t.Helper()
		pending, err := editReplacementPathPendingError(db, path)
		if err != nil || pending != want || queries != wantQueries {
			t.Fatalf("pending = %v, queries = %d, err = %v; want pending = %v, queries = %d", pending, queries, err, want, wantQueries)
		}
	}
	assertPending(false, 1)
	assertPending(false, 1)

	project := models.VideoEditProject{Kind: models.VideoEditKindCrop}
	if err := db.Create(&project).Error; err != nil {
		t.Fatal(err)
	}
	plan := editPlan{PublishMode: "replace_source", OutputDir: dir, Sources: []editPlanSource{{Path: path}}}
	raw, err := json.Marshal(plan)
	if err != nil {
		t.Fatal(err)
	}
	item := models.VideoEditItem{ProjectID: project.ID, Seq: 1, PlanJSON: string(raw), ErrorCode: "replace_recovery_pending"}
	if err := db.Create(&item).Error; err != nil {
		t.Fatal(err)
	}
	assertPending(true, 2)

	workDir := editWorkdirFor(plan, item.ID)
	if err := os.Mkdir(workDir, 0700); err != nil {
		t.Fatal(err)
	}
	manifest := filepath.Join(workDir, editReplacementManifest)
	if err := os.WriteFile(manifest, []byte("{}"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := db.Model(&item).Updates(map[string]any{"status": models.VideoEditStatusCompleted, "error_code": ""}).Error; err != nil {
		t.Fatal(err)
	}
	assertPending(true, 3)
	if _, ok := loadPendingReplacementPaths(db)[path]; !ok || queries != 3 {
		t.Fatalf("batch lookup: pending = %v, queries = %d", ok, queries)
	}
	if err := os.Remove(manifest); err != nil {
		t.Fatal(err)
	}
	assertPending(false, 3)

	if err := os.WriteFile(manifest, []byte("{}"), 0600); err != nil {
		t.Fatal(err)
	}
	assertPending(true, 3)
	if err := db.Delete(&item).Error; err != nil {
		t.Fatal(err)
	}
	assertPending(false, 4)
}
