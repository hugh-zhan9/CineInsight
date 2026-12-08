package bt

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"gorm.io/gorm"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
	"video-master/services"
)

func setupBTTestDB(t *testing.T) {
	t.Helper()
	db := dbtest.Open(t)
	database.DB = db
	if err := db.Create(&models.Settings{VideoExtensions: ".mp4", PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("初始化设置失败: %v", err)
	}
}

func btImportFixture(t *testing.T) (*services.VideoService, *services.BTPathPolicy, models.BTTask, models.BTFile, string) {
	t.Helper()
	setupBTTestDB(t)
	namespace, err := services.WriteBTNamespaceMarker(t.TempDir(), "instance")
	if err != nil {
		t.Fatal(err)
	}
	root := filepath.Join(namespace, "task")
	if err = os.Mkdir(root, 0700); err != nil {
		t.Fatal(err)
	}
	connection := models.BTConnection{ID: "instance", Slot: "active", Revision: 1, DownloadRoot: filepath.Dir(namespace)}
	if err = database.DB.Create(&connection).Error; err != nil {
		t.Fatal(err)
	}
	task := models.BTTask{ID: "task", ConnectionID: connection.ID, Revision: 1, AttemptGeneration: 1, IntentKey: "intent", OwnerTag: "owner", SaveRoot: root, CanonicalRoot: root, RootKey: "root", Stage: "active", RemoteState: "uploading"}
	if err = database.DB.Create(&task).Error; err != nil {
		t.Fatal(err)
	}
	key := strings.Repeat("a", 64)
	index := 0
	file := models.BTFile{TaskID: task.ID, ManifestFileID: key, PathKey: &key, RelativePath: "film.mp4", Size: 1, Selected: true, Selectable: true, Progress: 1, EligibilityRevision: 1, ImportState: "pending", QBFileIndex: &index}
	if err = database.DB.Create(&file).Error; err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(root, file.RelativePath)
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("x"), 0644); err != nil {
		t.Fatal(err)
	}
	ts := time.Now().Add(-time.Hour)
	if err := os.Chtimes(path, ts, ts); err != nil {
		t.Fatal(err)
	}
	if err = database.DB.Create(&models.ScanDirectory{Path: filepath.Dir(namespace)}).Error; err != nil {
		t.Fatal(err)
	}
	policy := services.NewBTPathPolicy(func(ctx context.Context) (*gorm.DB, error) { return database.DB.WithContext(ctx), nil })
	svc := &services.VideoService{}
	svc.SetBTPathPolicy(policy)
	return svc, policy, task, file, path
}

func findTestFFmpeg() (string, error) {
	if binary, err := exec.LookPath("ffmpeg"); err == nil {
		return binary, nil
	}
	if runtime.GOOS == "darwin" {
		for _, path := range []string{"/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"} {
			if info, err := os.Stat(path); err == nil && !info.IsDir() {
				return path, nil
			}
		}
	}
	return "", os.ErrNotExist
}
