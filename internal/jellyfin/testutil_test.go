package jellyfin

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
	"video-master/services"
)

func init() {
	services.SetSystemTrashHooksForTest(fakeJellyfinSystemTrashMove, func(originalPath string) []string {
		return []string{filepath.Join(filepath.Dir(originalPath), ".Trash")}
	})
}

func fakeJellyfinSystemTrashMove(path string) (string, error) {
	dir := filepath.Join(filepath.Dir(path), ".Trash")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	base := filepath.Base(path)
	ext := filepath.Ext(base)
	name := base[:len(base)-len(ext)]
	target := filepath.Join(dir, base)
	for attempt := 2; ; attempt++ {
		if _, err := os.Lstat(target); os.IsNotExist(err) {
			break
		}
		target = filepath.Join(dir, fmt.Sprintf("%s %d%s", name, attempt, ext))
	}
	if err := os.Rename(path, target); err != nil {
		return "", err
	}
	return target, nil
}

func setupVideoServiceTestDB(t *testing.T) {
	t.Helper()
	db := dbtest.Open(t)
	database.DB = db
	if err := db.Create(&models.Settings{VideoExtensions: ".mp4", PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("初始化设置失败: %v", err)
	}
}

func mustCreateFile(t *testing.T, path string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatalf("创建目录失败: %v", err)
	}
	if err := os.WriteFile(path, []byte("x"), 0644); err != nil {
		t.Fatalf("创建文件失败: %v", err)
	}
}

func useFreshViewEventDedup(t *testing.T, capacity int) {
	t.Helper()
	t.Cleanup(services.ResetViewEventDedupForTest(capacity))
}

func p010WithSystemTrash(t *testing.T, mover func(string) (string, error)) {
	t.Helper()
	t.Cleanup(services.SetSystemTrashHooksForTest(mover, nil))
}

func requireEditFFmpeg(t *testing.T) (string, string) {
	t.Helper()
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg 不可用")
	}
	ffprobe, err := exec.LookPath("ffprobe")
	if err != nil {
		t.Skip("ffprobe 不可用")
	}
	return ffmpeg, ffprobe
}

func runFixtureCommand(t *testing.T, name string, args ...string) string {
	t.Helper()
	out, err := exec.Command(name, args...).CombinedOutput()
	if err != nil {
		t.Fatalf("%s 失败: %v\n%s", filepath.Base(name), err, out)
	}
	return string(out)
}
