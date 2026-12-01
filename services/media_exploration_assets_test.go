package services

import (
	"bytes"
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

func TestMediaExplorationAssetPinsSourceAndRechecksVisibility(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	path := filepath.Join(root, "movie.mp4")
	if err := os.WriteFile(path, []byte("original fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	video := models.Video{Name: "movie", Path: path, Directory: root, Duration: 100}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	s := NewMediaExplorationService()
	state, err := s.Open(context.Background(), "video")
	if err != nil {
		t.Fatal(err)
	}
	info, _ := os.Stat(path)
	r := explorationRequest(state, "sample")
	r.EntryID = state.Entries[0].EntryID
	r.SourceVersion = videoSourceVersion(video.ID, info.Size(), info.ModTime().UnixNano())
	state = explorationUpdate(t, s, r)
	assetContext := ExplorationAssetContext{ExplorationContext: state.ExplorationContext, EntryID: r.EntryID, SourceVersion: r.SourceVersion}
	vs := NewVideoService(nil)
	asset, err := s.ResolveAsset(context.Background(), assetContext, "video", video.ID, "media", 0, 0, nil, nil, vs)
	if err != nil {
		t.Fatal(err)
	}
	defer asset.Close()
	data, err := io.ReadAll(asset.Reader)
	if err != nil || string(data) != "original fixture" {
		t.Fatal("wrong source", err)
	}
	if err := os.Rename(path, path+".old"); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("new fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := asset.Reader.Seek(0, io.SeekStart); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatal("seek accepted replaced source", err)
	}
	if _, err := asset.Reader.Read(make([]byte, 4)); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatal("body kept reading after replacement", err)
	}
	if _, err := s.ResolveAsset(context.Background(), assetContext, "video", video.ID, "media", 0, 0, nil, nil, vs); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatal("next Range reopened new source", err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("scan_exclude_paths", root).Error; err != nil {
		t.Fatal(err)
	}
	if _, err := s.ResolveAsset(context.Background(), assetContext, "video", video.ID, "media", 0, 0, nil, nil, vs); !errors.Is(err, ErrExplorationUnavailable) {
		t.Fatal("blacklist bypass", err)
	}
}

func TestMediaExplorationAssetRejectsForgedSceneAndCancelledRead(t *testing.T) {
	setupImageServiceTestDB(t)
	path := explorationJPEG(t)
	photo := models.Image{Name: "photo", Path: path, Directory: filepath.Dir(path), Format: "jpg"}
	if err := database.DB.Create(&photo).Error; err != nil {
		t.Fatal(err)
	}
	s := NewMediaExplorationService()
	state, err := s.Open(context.Background(), "image")
	if err != nil {
		t.Fatal(err)
	}
	r := ExplorationAssetContext{ExplorationContext: state.ExplorationContext, EntryID: state.Entries[0].EntryID}
	images := NewImageThumbnailService(t.TempDir())
	bad := r
	bad.SceneID = "forged"
	if _, err := s.ResolveAsset(context.Background(), bad, "image", photo.ID, "image", 0, 0, nil, images, nil); !errors.Is(err, ErrExplorationScene) {
		t.Fatal("forged scene", err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	asset, err := s.ResolveAsset(ctx, r, "image", photo.ID, "image", 0, 0, nil, images, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer asset.Close()
	if _, err := asset.Reader.Read(make([]byte, 10)); err != nil {
		t.Fatal(err)
	}
	cancel()
	if _, err := asset.Reader.Read(make([]byte, 10)); !errors.Is(err, context.Canceled) {
		t.Fatal("late image read after cancellation", err)
	}
}

func TestMediaExplorationAssetOriginalPhotoRetainsExactBytesAndSourceGuard(t *testing.T) {
	setupImageServiceTestDB(t)
	path := explorationJPEG(t)
	expected, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	photo := models.Image{Name: "photo", Path: path, Directory: filepath.Dir(path), Format: "jpg"}
	if err := database.DB.Create(&photo).Error; err != nil {
		t.Fatal(err)
	}
	service := NewMediaExplorationService()
	state, err := service.Open(context.Background(), "image")
	if err != nil {
		t.Fatal(err)
	}
	r := ExplorationAssetContext{ExplorationContext: state.ExplorationContext, EntryID: state.Entries[0].EntryID}
	asset, err := service.ResolveAsset(context.Background(), r, "image", photo.ID, "image", 0, 0, nil, NewImageThumbnailService(t.TempDir()), nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(asset.Close)
	bytesRead, err := io.ReadAll(asset.Reader)
	if err != nil || !bytes.Equal(bytesRead, expected) {
		t.Fatalf("image did not use original bytes (err=%v)", err)
	}
	if err := os.Rename(path, path+".old"); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, expected, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := asset.Reader.Seek(0, io.SeekStart); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatalf("seek accepted replaced source: %v", err)
	}
	if _, err := asset.Reader.Read(make([]byte, 4)); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatalf("source replacement was not rejected: %v", err)
	}
}

func TestMediaExplorationReaderChecksFirstReadAndReadThresholds(t *testing.T) {
	for _, trigger := range []string{"first read", "256 KiB", "200 ms"} {
		t.Run(trigger, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "source")
			if err := os.WriteFile(path, make([]byte, 512<<10), 0600); err != nil {
				t.Fatal(err)
			}
			file, err := os.Open(path)
			if err != nil {
				t.Fatal(err)
			}
			defer file.Close()
			info, err := file.Stat()
			if err != nil {
				t.Fatal(err)
			}
			r := &explorationAssetReader{reader: file, ctx: context.Background(), source: file, sourcePath: path, sourceInfo: info}
			if _, err := r.Seek(0, io.SeekStart); err != nil {
				t.Fatal(err)
			}
			p := make([]byte, 32<<10)
			if trigger != "first read" {
				if _, err := io.ReadFull(r, p); err != nil {
					t.Fatal(err)
				}
			}
			if err := os.Rename(path, path+".old"); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(path, []byte("replacement"), 0600); err != nil {
				t.Fatal(err)
			}
			switch trigger {
			case "256 KiB":
				// Isolate the byte threshold from elapsed wall time.
				r.lastCheck = time.Now().Add(time.Hour)
				for i := 0; i < 7; i++ {
					if _, err := io.ReadFull(r, p); err != nil {
						t.Fatalf("read %d checked before byte threshold: %v", i, err)
					}
				}
			case "200 ms":
				r.lastCheck = time.Now().Add(-200 * time.Millisecond)
			}
			if _, err := r.Read(p); !errors.Is(err, ErrBookmarkSourceChanged) {
				t.Fatalf("read accepted replaced source: %v", err)
			}
		})
	}
}
