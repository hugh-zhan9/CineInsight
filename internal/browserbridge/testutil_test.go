package browserbridge

import (
	"os"
	"path/filepath"
	"testing"

	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
)

func setupVideoServiceTestDB(t *testing.T) {
	t.Helper()
	db := dbtest.Open(t)
	database.DB = db
	if err := db.Create(&models.Settings{VideoExtensions: ".mp4", PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("初始化设置失败: %v", err)
	}
}

func downloadTestVideo(t *testing.T, dir, name string, content []byte, width, height int, duration float64) models.Video {
	t.Helper()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, content, 0o644); err != nil {
		t.Fatal(err)
	}
	video := models.Video{Name: name, Path: path, Directory: dir, Size: int64(len(content)), Width: width, Height: height, Duration: duration}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatal(err)
	}
	return video
}
