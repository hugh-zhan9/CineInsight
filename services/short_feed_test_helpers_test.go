package services

import (
	"os"
	"path/filepath"
	"testing"

	"video-master/database"
	"video-master/models"
)

func createShortFeedVideo(t *testing.T, root string, name string, duration float64, stale bool, tags ...*models.Tag) models.Video {
	t.Helper()
	path := filepath.Join(root, name)
	if err := os.WriteFile(path, []byte("0123456789abcdef"), 0644); err != nil {
		t.Fatalf("写入视频文件失败: %v", err)
	}
	video := models.Video{
		Name:      name,
		Path:      path,
		Directory: root,
		Size:      16,
		Duration:  duration,
		IsStale:   stale,
	}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}
	if len(tags) > 0 {
		if err := database.DB.Model(&video).Association("Tags").Append(tags); err != nil {
			t.Fatalf("绑定标签失败: %v", err)
		}
	}
	return video
}

func createShortFeedImage(t *testing.T, root string, name string, format string, stale bool) models.Image {
	t.Helper()
	path := filepath.Join(root, name)
	if err := os.WriteFile(path, []byte("0123456789abcdef"), 0644); err != nil {
		t.Fatalf("写入图片文件失败: %v", err)
	}
	img := models.Image{
		Name:      name,
		Path:      path,
		Directory: root,
		Size:      16,
		Format:    format,
		IsStale:   stale,
	}
	if err := database.DB.Create(&img).Error; err != nil {
		t.Fatalf("创建图片失败: %v", err)
	}
	return img
}
