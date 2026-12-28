//go:build windows

package app

import (
	"bytes"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"testing"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

// Use a private profile and disposable fixture files. Exercise the same authenticated
// endpoints as the phone, including the real Windows Shell move and app restore.
func TestIOSWindowsRecycle(t *testing.T) {
	t.Setenv("USERPROFILE", t.TempDir())
	t.Setenv("CINEINSIGHT_TEST_PG_DSN", "")
	h := newIOSTestHarness(t)
	if err := database.DB.Create(&models.ImageDirectory{Path: h.scanDir}).Error; err != nil {
		t.Fatal(err)
	}
	image := models.Image{Name: "photo.jpg", Path: filepath.Join(h.scanDir, "photo.jpg"), Directory: h.scanDir, Format: "jpg", Size: int64(len(h.videoRaw))}
	if err := os.WriteFile(image.Path, h.videoRaw, 0600); err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Create(&image).Error; err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		kind, path string
		id         uint
	}{{"video", h.video.Path, h.video.ID}, {"image", image.Path, image.ID}} {
		t.Run(tc.kind, func(t *testing.T) {
			post := fmt.Sprintf("/api/ios/v1/%ss/%d/trash", tc.kind, tc.id)
			response := h.do(http.MethodPost, post, map[string]any{"delete_file": true}, nil)
			if response.Code != http.StatusOK {
				t.Fatalf("trash: %d %s", response.Code, response.Body)
			}
			if _, err := os.Stat(tc.path); !os.IsNotExist(err) {
				t.Fatalf("original path after move: %v", err)
			}
			response = h.do(http.MethodGet, "/api/ios/v1/trash?kind="+tc.kind, nil, nil)
			var page services.TrashPage
			decodeTestJSON(t, response, &page)
			if len(page.Items) != 1 || page.Items[0].EntityID != tc.id || page.Items[0].Mode != models.TrashModeTrash {
				t.Fatalf("unexpected trash page: %+v", page)
			}
			response = h.do(http.MethodPost, "/api/ios/v1/trash/restore", map[string]any{"kind": tc.kind, "ids": []uint{page.Items[0].ID}}, nil)
			var restored services.BatchResult
			decodeTestJSON(t, response, &restored)
			if response.Code != http.StatusOK || restored.Succeeded != 1 {
				t.Fatalf("restore: %d %s", response.Code, response.Body)
			}
			if data, err := os.ReadFile(tc.path); err != nil || !bytes.Equal(data, h.videoRaw) {
				t.Fatalf("original bytes not restored: %v", err)
			}
		})
	}
}
