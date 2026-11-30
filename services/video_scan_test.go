package services

import (
	"context"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"video-master/database"
	"video-master/models"
)

func TestSyncAffectedDirectoriesMissingSubtree(t *testing.T) {
	for _, tt := range []struct {
		name       string
		nestedRoot bool
		excluded   bool
		wantStale  int
	}{
		{name: "deleted subdirectory", wantStale: 1},
		{name: "deleted configured root", nestedRoot: true},
		{name: "deleted excluded directory", excluded: true},
	} {
		t.Run(tt.name, func(t *testing.T) {
			setupVideoServiceTestDB(t)
			root := t.TempDir()
			target := filepath.Join(root, "movies")
			path := filepath.Join(target, "movie.mp4")
			mustCreateFile(t, path)
			video := models.Video{Name: filepath.Base(path), Directory: target, Path: path, Size: 1}
			if err := database.DB.Create(&video).Error; err != nil {
				t.Fatal(err)
			}
			dirs := []models.ScanDirectory{{Path: root}}
			if tt.nestedRoot {
				dirs = append(dirs, models.ScanDirectory{Path: target})
			}
			if tt.excluded {
				if err := database.DB.Model(&models.Settings{}).Where("1 = 1").Update("scan_exclude_paths", target).Error; err != nil {
					t.Fatal(err)
				}
			}
			if err := os.RemoveAll(target); err != nil {
				t.Fatal(err)
			}

			result := (&VideoService{}).SyncAffectedDirectories(dirs, []string{target})
			if result.Stale != tt.wantStale || result.Deleted != 0 || len(result.Errors) != 1-tt.wantStale {
				t.Fatalf("unexpected reconciliation result: %+v", result)
			}
			if len(result.StaleVideoIDs) != tt.wantStale || (tt.wantStale == 1 && result.StaleVideoIDs[0] != video.ID) {
				t.Fatalf("unexpected stale video IDs: %v", result.StaleVideoIDs)
			}
			stored := previewStatsSnapshot(t, video.ID)
			if tt.wantStale == 1 {
				if !stored.IsStale || stored.StaleReason != models.StaleReasonMissingFile {
					t.Fatalf("missing file not marked stale: %+v", stored)
				}
			} else if stored.IsStale || stored.StaleReason != "" {
				t.Fatalf("record should not be marked stale: %+v", stored)
			}
		})
	}
}

func TestReconcileActiveVideoPresence(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	offline := filepath.Join(root, "offline")
	for _, dir := range []models.ScanDirectory{{Path: root}, {Path: offline}} {
		if err := database.DB.Create(&dir).Error; err != nil {
			t.Fatal(err)
		}
	}
	missingPath := filepath.Join(root, "missing.mp4")
	videos := []models.Video{
		{Name: "missing.mp4", Path: missingPath, Directory: root, Size: 1},
		{Name: "offline.mp4", Path: filepath.Join(offline, "offline.mp4"), Directory: offline, Size: 1},
		{Name: "removed.mp4", Path: filepath.Join(root, "removed.mp4"), Directory: root, Size: 1, IsStale: true, StaleReason: models.StaleReasonRemovedRoot},
	}
	mustCreateFile(t, missingPath)
	mustCreateFile(t, videos[2].Path)
	mustCreateFile(t, filepath.Join(root, "untracked.mp4"))
	if err := database.DB.Create(&videos).Error; err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(missingPath); err != nil {
		t.Fatal(err)
	}

	service := &VideoService{}
	result := service.ReconcileActiveVideoPresence(context.Background())
	if len(result.Errors) != 0 || result.Stale != 1 || !slices.Equal(result.StaleVideoIDs, []uint{videos[0].ID}) ||
		result.Added != 0 || result.Deleted != 0 || result.Restored != 0 {
		t.Fatalf("unexpected presence result: %+v", result)
	}
	if stored := previewStatsSnapshot(t, videos[0].ID); !stored.IsStale || stored.StaleReason != models.StaleReasonMissingFile {
		t.Fatalf("missing video not marked stale: %+v", stored)
	}
	if stored := previewStatsSnapshot(t, videos[1].ID); stored.IsStale {
		t.Fatalf("offline root video changed: %+v", stored)
	}
	if repeated := service.ReconcileActiveVideoPresence(nil); repeated.Stale != 0 || len(repeated.StaleVideoIDs) != 0 || len(repeated.Errors) != 0 {
		t.Fatalf("already stale video counted again: %+v", repeated)
	}

	mustCreateFile(t, missingPath)
	result = service.ReconcileActiveVideoPresence(context.Background())
	if len(result.Errors) != 0 || result.Restored != 1 || result.Added != 0 {
		t.Fatalf("unexpected restoration result: %+v", result)
	}
	if stored := previewStatsSnapshot(t, videos[0].ID); stored.IsStale || stored.StaleReason != "" {
		t.Fatalf("returning video stayed stale: %+v", stored)
	}
	if stored := previewStatsSnapshot(t, videos[2].ID); !stored.IsStale || stored.StaleReason != models.StaleReasonRemovedRoot {
		t.Fatalf("removed-root video was incorrectly restored: %+v", stored)
	}
}
