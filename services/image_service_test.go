package services

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"video-master/database"
	"video-master/internal/dbtest"
	"video-master/models"
)

func TestSyncAffectedImageDirectories(t *testing.T) {
	setupImageServiceTestDB(t)
	service := NewImageService()
	root := t.TempDir()
	dir := imageTestMustAddDirectory(t, service, root)
	dirs := []models.ImageDirectory{*dir}

	changes := filepath.Join(root, "changes")
	deletedPath := filepath.Join(changes, "deleted.jpg")
	gone := filepath.Join(root, "gone")
	gonePath := filepath.Join(gone, "gone.jpg")
	source := filepath.Join(root, "source")
	destination := filepath.Join(root, "renamed")
	movedPath := filepath.Join(source, "move.jpg")
	imageTestWriteFile(t, deletedPath, 10)
	imageTestWriteFile(t, gonePath, 20)
	imageTestWriteFile(t, movedPath, 30)
	imageTestMustSync(t, service)
	var moved, goneImage models.Image
	for path, image := range map[string]*models.Image{movedPath: &moved, gonePath: &goneImage} {
		if err := database.DB.Where("path = ?", path).First(image).Error; err != nil {
			t.Fatal(err)
		}
	}

	if err := os.Remove(deletedPath); err != nil {
		t.Fatal(err)
	}
	if err := os.RemoveAll(gone); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(source, destination); err != nil {
		t.Fatal(err)
	}
	imageTestWriteFile(t, filepath.Join(changes, "new.jpg"), 40)
	imageTestWriteFile(t, filepath.Join(root, "untouched", "untracked.jpg"), 50)

	result := service.SyncAffectedImageDirectories(dirs, []string{changes, gone, source, destination})
	if len(result.Errors) != 0 || result.Added != 1 || result.Removed != 2 || result.Relocated != 1 || imageTestActiveCount(t) != 2 {
		t.Fatalf("unexpected reconciliation result: %+v", result)
	}
	if err := database.DB.First(&moved, moved.ID).Error; err != nil {
		t.Fatal(err)
	}
	if moved.Path != filepath.Join(destination, "move.jpg") {
		t.Fatalf("path changed without preserving the original record: %+v", moved)
	}
	for _, path := range []string{deletedPath, gonePath} {
		var removed models.Image
		if err := database.DB.Unscoped().Where("path = ?", path).First(&removed).Error; err != nil {
			t.Fatal(err)
		}
		if !removed.DeletedAt.IsValid() || !removed.IsStale || removed.DeletedBy != "scanner" {
			t.Fatalf("missing image not soft-deleted by scanner: %+v", removed)
		}
	}

	imageTestWriteFile(t, gonePath, 20)
	result = service.SyncAffectedImageDirectories(dirs, []string{gone})
	if len(result.Errors) != 0 || result.Restored != 1 || result.Added != 0 {
		t.Fatalf("unexpected restoration result: %+v", result)
	}
	if err := database.DB.First(&goneImage, goneImage.ID).Error; err != nil || goneImage.IsStale {
		t.Fatalf("original image not restored: %+v, err=%v", goneImage, err)
	}
}

func TestImageMarkRootOffline(t *testing.T) {
	setupImageServiceTestDB(t)
	service := NewImageService()
	root := t.TempDir()
	nested := filepath.Join(root, "nested")
	imageTestMustAddDirectory(t, service, root)
	imageTestMustAddDirectory(t, service, nested)
	rootImage := filepath.Join(root, "root.jpg")
	nestedImage := filepath.Join(nested, "nested.jpg")
	imageTestWriteFile(t, rootImage, 10)
	imageTestWriteFile(t, nestedImage, 20)
	imageTestMustSync(t, service)

	marked, err := service.MarkRootOffline(root + string(os.PathSeparator))
	if err != nil || marked != 1 {
		t.Fatalf("mark offline: marked=%d err=%v", marked, err)
	}
	for path, wantStale := range map[string]bool{rootImage: true, nestedImage: false} {
		var image models.Image
		if err := database.DB.Where("path = ?", path).First(&image).Error; err != nil || image.IsStale != wantStale {
			t.Fatalf("offline mark path=%q stale=%v want=%v err=%v", path, image.IsStale, wantStale, err)
		}
	}
	if again, err := service.MarkRootOffline(root); err != nil || again != 0 {
		t.Fatalf("offline marking repeated: marked=%d err=%v", again, err)
	}
}

func TestReconcileActiveImagePresence(t *testing.T) {
	setupImageServiceTestDB(t)
	service := NewImageService()
	root := t.TempDir()
	offline := filepath.Join(root, "offline")
	imageTestMustAddDirectory(t, service, root)
	imageTestMustAddDirectory(t, service, offline)
	missing := filepath.Join(root, "missing.jpg")
	returned := filepath.Join(root, "returned.jpg")
	offlinePath := filepath.Join(offline, "offline.jpg")
	imageTestWriteFile(t, missing, 10)
	imageTestWriteFile(t, returned, 20)
	imageTestWriteFile(t, offlinePath, 30)
	imageTestMustSync(t, service)
	if err := database.DB.Model(&models.Image{}).Where("path = ?", returned).Update("is_stale", true).Error; err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(missing); err != nil {
		t.Fatal(err)
	}
	if err := os.RemoveAll(offline); err != nil {
		t.Fatal(err)
	}
	imageTestWriteFile(t, filepath.Join(root, "untracked.jpg"), 40)

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := service.ReconcileActiveImagePresence(ctx); !errors.Is(err, context.Canceled) {
		t.Fatalf("cancelled patrol: %v", err)
	}
	result, err := service.ReconcileActiveImagePresence(context.Background())
	if err != nil || len(result.Errors) != 0 || result.Removed != 1 || result.Restored != 1 || result.Added != 0 {
		t.Fatalf("unexpected presence result: %+v, err=%v", result, err)
	}
	for path, wantRemoved := range map[string]bool{missing: true, returned: false, offlinePath: false} {
		var image models.Image
		if err := database.DB.Unscoped().Where("path = ?", path).First(&image).Error; err != nil ||
			image.IsStale != wantRemoved || image.DeletedAt.IsValid() != wantRemoved {
			t.Fatalf("unexpected presence state path=%q image=%+v err=%v", path, image, err)
		}
	}
	if count := imageTestActiveCount(t); count != 2 {
		t.Fatalf("patrol discovered an untracked image: active count=%d", count)
	}
}

func setupImageServiceTestDB(t *testing.T) {
	t.Helper()
	db := dbtest.Open(t)
	database.DB = db
	if err := db.Create(&models.Settings{VideoExtensions: ".mp4", PlayWeight: 2.0}).Error; err != nil {
		t.Fatalf("初始化设置失败: %v", err)
	}
}

func imageTestMustAddDirectory(t *testing.T, svc *ImageService, path string) *models.ImageDirectory {
	t.Helper()
	dir, err := svc.AddImageDirectory(path, "")
	if err != nil {
		t.Fatalf("添加图片目录失败: %v", err)
	}
	return dir
}

func imageTestMustSync(t *testing.T, svc *ImageService) *ImageScanResult {
	t.Helper()
	result, err := svc.SyncImageDirectories()
	if err != nil {
		t.Fatalf("图片目录对账失败: %v", err)
	}
	return result
}

func imageTestActiveCount(t *testing.T) int64 {
	t.Helper()
	var count int64
	if err := database.DB.Model(&models.Image{}).Count(&count).Error; err != nil {
		t.Fatalf("统计活跃图片失败: %v", err)
	}
	return count
}

func imageTestWriteFile(t *testing.T, path string, size int) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatalf("创建目录失败: %v", err)
	}
	if err := os.WriteFile(path, bytes.Repeat([]byte("x"), size), 0644); err != nil {
		t.Fatalf("创建文件失败: %v", err)
	}
}

func TestImageDirectoryCRUD(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()

	dir, err := svc.AddImageDirectory("/photos/a", "相册A")
	if err != nil {
		t.Fatalf("添加目录失败: %v", err)
	}
	if dir.ID == 0 || dir.Path != "/photos/a" || dir.Alias != "相册A" {
		t.Fatalf("新增目录字段不符: %+v", dir)
	}

	if err := svc.UpdateImageDirectory(dir.ID, "/photos/b", "相册B"); err != nil {
		t.Fatalf("更新目录失败: %v", err)
	}
	dirs, err := svc.GetAllImageDirectories()
	if err != nil || len(dirs) != 1 {
		t.Fatalf("列出目录失败: dirs=%d err=%v", len(dirs), err)
	}
	if dirs[0].Path != "/photos/b" || dirs[0].Alias != "相册B" {
		t.Fatalf("更新后目录字段不符: %+v", dirs[0])
	}

	if err := svc.DeleteImageDirectory(dir.ID); err != nil {
		t.Fatalf("删除目录失败: %v", err)
	}
	dirs, err = svc.GetAllImageDirectories()
	if err != nil || len(dirs) != 0 {
		t.Fatalf("软删除后仍返回目录: dirs=%d err=%v", len(dirs), err)
	}
	var unscopedCount int64
	if err := database.DB.Unscoped().Model(&models.ImageDirectory{}).Count(&unscopedCount).Error; err != nil || unscopedCount != 1 {
		t.Fatalf("软删除应保留行: count=%d err=%v", unscopedCount, err)
	}
}

func TestImageSyncBatchIngest(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	mustCreateFile(t, filepath.Join(root, "a.jpg"))
	mustCreateFile(t, filepath.Join(root, "b.PNG"))
	mustCreateFile(t, filepath.Join(root, "sub", "c.heic"))
	mustCreateFile(t, filepath.Join(root, "notes.txt"))
	mustCreateFile(t, filepath.Join(root, "movie.mp4"))
	imageTestMustAddDirectory(t, svc, root)

	result := imageTestMustSync(t, svc)
	if result.Added != 3 || result.Relocated != 0 || result.Removed != 0 || len(result.Errors) != 0 {
		t.Fatalf("批量入库计数不符: %+v", result)
	}

	var image models.Image
	wantPath := filepath.Join(root, "sub", "c.heic")
	if err := database.DB.Where("path = ?", wantPath).First(&image).Error; err != nil {
		t.Fatalf("子目录图片未入库: %v", err)
	}
	if image.Name != "c.heic" || image.Directory != filepath.Join(root, "sub") || image.Size != 1 {
		t.Fatalf("入库字段不符: %+v", image)
	}
	if imageTestActiveCount(t) != 3 {
		t.Fatalf("活跃图片数应为 3, got %d", imageTestActiveCount(t))
	}
}

func TestImageSyncRescanIsIdempotent(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	mustCreateFile(t, filepath.Join(root, "a.jpg"))
	mustCreateFile(t, filepath.Join(root, "b.jpg"))
	imageTestMustAddDirectory(t, svc, root)

	first := imageTestMustSync(t, svc)
	if first.Added != 2 {
		t.Fatalf("首次入库计数不符: %+v", first)
	}
	second := imageTestMustSync(t, svc)
	if second.Added != 0 || second.Relocated != 0 || second.Removed != 0 || second.Skipped != 0 || len(second.Errors) != 0 {
		t.Fatalf("重扫应零变更: %+v", second)
	}
	if imageTestActiveCount(t) != 2 {
		t.Fatalf("重扫后活跃图片数漂移: %d", imageTestActiveCount(t))
	}
}

func TestImageSyncAddsOnlyTheNewFile(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	mustCreateFile(t, filepath.Join(root, "a.jpg"))
	imageTestMustAddDirectory(t, svc, root)
	imageTestMustSync(t, svc)

	mustCreateFile(t, filepath.Join(root, "new.jpg"))
	result := imageTestMustSync(t, svc)
	if result.Added != 1 || result.Relocated != 0 || result.Removed != 0 {
		t.Fatalf("新增单文件应只增一条: %+v", result)
	}
	if imageTestActiveCount(t) != 2 {
		t.Fatalf("活跃图片数应为 2, got %d", imageTestActiveCount(t))
	}
}

func TestImageSyncRelocationPreservesUserState(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	oldPath := filepath.Join(root, "keep.jpg")
	imageTestWriteFile(t, oldPath, 7)
	imageTestMustAddDirectory(t, svc, root)
	imageTestMustSync(t, svc)

	var image models.Image
	if err := database.DB.Where("path = ?", oldPath).First(&image).Error; err != nil {
		t.Fatalf("入库图片缺失: %v", err)
	}
	tag := models.Tag{Name: "旅行"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatalf("创建标签失败: %v", err)
	}
	if err := database.DB.Model(&image).Association("Tags").Append(&tag); err != nil {
		t.Fatalf("打标失败: %v", err)
	}
	rating := 8.5
	if err := database.DB.Model(&image).Updates(map[string]interface{}{
		"is_favorite":     true,
		"personal_rating": rating,
	}).Error; err != nil {
		t.Fatalf("写入收藏/评分失败: %v", err)
	}

	newPath := filepath.Join(root, "moved", "keep.jpg")
	if err := os.MkdirAll(filepath.Dir(newPath), 0755); err != nil {
		t.Fatalf("创建迁移目录失败: %v", err)
	}
	if err := os.Rename(oldPath, newPath); err != nil {
		t.Fatalf("移动文件失败: %v", err)
	}

	result := imageTestMustSync(t, svc)
	if result.Relocated != 1 || result.Added != 0 || result.Removed != 0 {
		t.Fatalf("迁移计数不符: %+v", result)
	}

	var relocated models.Image
	if err := database.DB.Preload("Tags").First(&relocated, image.ID).Error; err != nil {
		t.Fatalf("迁移后记录缺失: %v", err)
	}
	if relocated.Path != newPath || relocated.Directory != filepath.Join(root, "moved") {
		t.Fatalf("迁移后路径不符: %+v", relocated)
	}
	if !relocated.IsFavorite || relocated.PersonalRating == nil || *relocated.PersonalRating != rating {
		t.Fatalf("迁移应保留收藏/评分: %+v", relocated)
	}
	if len(relocated.Tags) != 1 || relocated.Tags[0].Name != "旅行" {
		t.Fatalf("迁移应保留标签: %+v", relocated.Tags)
	}
	if imageTestActiveCount(t) != 1 {
		t.Fatalf("迁移后活跃图片数应为 1, got %d", imageTestActiveCount(t))
	}
}

func TestImageSyncAmbiguousMigrationFallsBackToAddAndRemove(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	pathA := filepath.Join(root, "a", "dup.jpg")
	pathB := filepath.Join(root, "b", "dup.jpg")
	imageTestWriteFile(t, pathA, 5)
	imageTestWriteFile(t, pathB, 5)
	imageTestMustAddDirectory(t, svc, root)
	imageTestMustSync(t, svc)

	var oldIDs []uint
	if err := database.DB.Model(&models.Image{}).Order("id").Pluck("id", &oldIDs).Error; err != nil || len(oldIDs) != 2 {
		t.Fatalf("初始入库不符: ids=%v err=%v", oldIDs, err)
	}

	for _, move := range [][2]string{
		{pathA, filepath.Join(root, "c", "dup.jpg")},
		{pathB, filepath.Join(root, "d", "dup.jpg")},
	} {
		if err := os.MkdirAll(filepath.Dir(move[1]), 0755); err != nil {
			t.Fatalf("创建目录失败: %v", err)
		}
		if err := os.Rename(move[0], move[1]); err != nil {
			t.Fatalf("移动文件失败: %v", err)
		}
	}

	result := imageTestMustSync(t, svc)
	if result.Relocated != 0 {
		t.Fatalf("双向唯一不满足时不得猜测迁移: %+v", result)
	}
	if result.Added != 2 || result.Removed != 2 {
		t.Fatalf("歧义迁移应按新增+失踪处理: %+v", result)
	}
	for _, id := range oldIDs {
		var old models.Image
		if err := database.DB.Unscoped().First(&old, id).Error; err != nil {
			t.Fatalf("旧记录应保留（软删除）: %v", err)
		}
		if !old.DeletedAt.IsValid() {
			t.Fatalf("旧记录应为软删除态: id=%d", id)
		}
	}
	if imageTestActiveCount(t) != 2 {
		t.Fatalf("歧义迁移后活跃图片数应为 2, got %d", imageTestActiveCount(t))
	}
}

func TestImageSyncMissingFileRemovesRecordOnly(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	gonePath := filepath.Join(root, "gone.jpg")
	keptPath := filepath.Join(root, "kept.jpg")
	mustCreateFile(t, gonePath)
	mustCreateFile(t, keptPath)
	imageTestMustAddDirectory(t, svc, root)
	imageTestMustSync(t, svc)
	var original models.Image
	if err := database.DB.Where("path = ?", gonePath).First(&original).Error; err != nil {
		t.Fatalf("读取待失踪图片失败: %v", err)
	}
	tag := models.Tag{Name: "保留标签"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatalf("创建标签失败: %v", err)
	}
	if err := database.DB.Model(&original).Association("Tags").Append(&tag); err != nil {
		t.Fatalf("添加标签失败: %v", err)
	}
	rating := 8.5
	if err := database.DB.Model(&original).Updates(map[string]interface{}{"is_favorite": true, "personal_rating": rating}).Error; err != nil {
		t.Fatalf("写入收藏评分失败: %v", err)
	}

	if err := os.Remove(gonePath); err != nil {
		t.Fatalf("删除文件失败: %v", err)
	}
	result := imageTestMustSync(t, svc)
	if result.Removed != 1 || result.Added != 0 || result.Relocated != 0 {
		t.Fatalf("失踪对账计数不符: %+v", result)
	}

	var gone models.Image
	if err := database.DB.Unscoped().Where("path = ?", gonePath).First(&gone).Error; err != nil {
		t.Fatalf("失踪记录应软删除保留: %v", err)
	}
	if !gone.DeletedAt.IsValid() {
		t.Fatalf("失踪记录应为软删除态: %+v", gone)
	}
	var trashCount int64
	if err := database.DB.Model(&models.ImageTrashEntry{}).Count(&trashCount).Error; err != nil || trashCount != 0 {
		t.Fatalf("失踪对账不得创建回收站条目: count=%d err=%v", trashCount, err)
	}
	if _, err := os.Stat(keptPath); err != nil {
		t.Fatalf("对账不得移动磁盘文件: %v", err)
	}
	if imageTestActiveCount(t) != 1 {
		t.Fatalf("失踪后活跃图片数应为 1, got %d", imageTestActiveCount(t))
	}

	// 移动盘重新挂载、原路径上的文件回来时，扫描应恢复原记录而不是
	// 新建一条丢失标签/评分的图片。
	imageTestWriteFile(t, gonePath, 1)
	result = imageTestMustSync(t, svc)
	if result.Restored != 1 || result.Added != 0 || result.Removed != 0 {
		t.Fatalf("文件恢复后应复活原记录: %+v", result)
	}
	var restored models.Image
	if err := database.DB.Preload("Tags").Where("path = ?", gonePath).First(&restored).Error; err != nil {
		t.Fatalf("恢复后的图片记录缺失: %v", err)
	}
	if restored.DeletedAt.IsValid() || restored.IsStale {
		t.Fatalf("恢复后的图片仍是失效态: %+v", restored)
	}
	if restored.ID != original.ID || !restored.IsFavorite || restored.PersonalRating == nil || *restored.PersonalRating != rating || len(restored.Tags) != 1 || restored.Tags[0].ID != tag.ID {
		t.Fatalf("恢复没有保留原记录数据: original=%+v restored=%+v", original, restored)
	}
}

func TestImageSyncDoesNotRestoreIntentionalRecordDeletion(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	path := filepath.Join(root, "keep-on-disk.jpg")
	mustCreateFile(t, path)
	imageTestMustAddDirectory(t, svc, root)
	imageTestMustSync(t, svc)

	var image models.Image
	if err := database.DB.Where("path = ?", path).First(&image).Error; err != nil {
		t.Fatalf("读取图片失败: %v", err)
	}
	if err := svc.DeleteImage(image.ID, false); err != nil {
		t.Fatalf("仅删除记录失败: %v", err)
	}

	result := imageTestMustSync(t, svc)
	if result.Restored != 0 || imageTestActiveCount(t) != 0 {
		t.Fatalf("用户主动删除的记录不得被扫描恢复: result=%+v active=%d", result, imageTestActiveCount(t))
	}
}

func TestImageSyncRespectsScanExcludePaths(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	excluded := filepath.Join(root, "private")
	mustCreateFile(t, filepath.Join(root, "public.jpg"))
	mustCreateFile(t, filepath.Join(excluded, "secret.jpg"))
	if err := database.DB.Model(&models.Settings{}).Where("1 = 1").
		Update("scan_exclude_paths", excluded).Error; err != nil {
		t.Fatalf("写入排除路径失败: %v", err)
	}
	imageTestMustAddDirectory(t, svc, root)

	result := imageTestMustSync(t, svc)
	if result.Added != 1 {
		t.Fatalf("排除路径应生效: %+v", result)
	}
	var count int64
	if err := database.DB.Model(&models.Image{}).Where("path LIKE ?", excluded+"%").Count(&count).Error; err != nil || count != 0 {
		t.Fatalf("排除路径内文件不得入库: count=%d err=%v", count, err)
	}
}

// IMG-13（并入 LIB-14）之后，图片扫描与视频扫描同一套按路径的回收站判定：旧版 trash/（父目录下有
// 旧版时间段内无条目的软删图片、文件名对得上）与隐藏路径照常跳过；用户自己叫 Trash 的目录照常收录。
// 原断言「trash/ 与 Trash/ 一律按目录名跳过」随之修正。
func TestImageSyncSkipsTrashAndHiddenPaths(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	mustCreateFile(t, filepath.Join(root, "visible.jpg"))
	mustCreateFile(t, filepath.Join(root, "trash", "deleted.jpg"))
	mustCreateFile(t, filepath.Join(root, "albums", "Trash", "deleted2.jpg"))
	mustCreateFile(t, filepath.Join(root, ".cache", "hidden-dir.jpg"))
	mustCreateFile(t, filepath.Join(root, ".hidden.jpg"))
	mustCreateFile(t, filepath.Join(root, ".Trash", "system.jpg"))
	// 旧版应用删除 deleted.jpg 时把它移进了 root/trash/，库里只剩旧版时间段内、没有条目的软删行。
	legacy := models.Image{Name: "deleted.jpg", Path: filepath.Join(root, "deleted.jpg"), Directory: root, Size: 1}
	if err := database.DB.Create(&legacy).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Delete(&legacy).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Unscoped().Model(&models.Image{}).Where("id = ?", legacy.ID).Update("deleted_at", p010LegacyEraDeletedAt).Error; err != nil {
		t.Fatal(err)
	}
	imageTestMustAddDirectory(t, svc, root)

	result := imageTestMustSync(t, svc)
	if result.Added != 2 {
		t.Fatalf("旧版 trash/ 与隐藏路径应被过滤、用户的 Trash 目录照常收录: %+v", result)
	}
	var images []models.Image
	if err := database.DB.Order("name").Find(&images).Error; err != nil || len(images) != 2 ||
		images[0].Name != "deleted2.jpg" || images[1].Name != "visible.jpg" {
		t.Fatalf("入库结果不符: images=%+v err=%v", images, err)
	}
}

func TestImageSyncExtensionFallbackAndOverride(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	mustCreateFile(t, filepath.Join(root, "a.jpg"))
	mustCreateFile(t, filepath.Join(root, "b.png"))
	mustCreateFile(t, filepath.Join(root, "c.nef"))
	imageTestMustAddDirectory(t, svc, root)

	// 空值回退默认清单：jpg/png/nef 均命中。
	result := imageTestMustSync(t, svc)
	if result.Added != 3 {
		t.Fatalf("默认扩展名清单应命中 3 个文件: %+v", result)
	}

	// 收窄扩展名只限制收录；原文件仍存在，不能把 jpg/nef 当成丢失删除。
	if err := database.DB.Model(&models.Settings{}).Where("1 = 1").
		Update("image_extensions", ".png").Error; err != nil {
		t.Fatalf("更新扩展名设置失败: %v", err)
	}
	result = imageTestMustSync(t, svc)
	if result.Removed != 0 || result.Added != 0 {
		t.Fatalf("收窄扩展名后对账不符: %+v", result)
	}
	var images []models.Image
	if err := database.DB.Find(&images).Error; err != nil || len(images) != 3 {
		t.Fatalf("收窄后仍须保留所有现存文件记录: images=%+v err=%v", images, err)
	}
}

func TestImageSyncUnavailableDirectoryDoesNotAbortOthers(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	goodRoot := t.TempDir()
	mustCreateFile(t, filepath.Join(goodRoot, "ok.jpg"))
	missingRoot := filepath.Join(t.TempDir(), "does-not-exist")
	imageTestMustAddDirectory(t, svc, missingRoot)
	imageTestMustAddDirectory(t, svc, goodRoot)

	result := imageTestMustSync(t, svc)
	if result.Added != 1 {
		t.Fatalf("失败目录不得中断其他目录: %+v", result)
	}
	if len(result.Errors) != 1 || result.Errors[0].Operation != "scan" || result.Errors[0].Directory != missingRoot {
		t.Fatalf("失败目录应计入结果错误: %+v", result.Errors)
	}
}

func TestImageSyncDoesNotTouchVideoLibrary(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	videoPath := filepath.Join(root, "movie.mp4")
	mustCreateFile(t, videoPath)
	mustCreateFile(t, filepath.Join(root, "photo.jpg"))
	video := models.Video{Name: "movie.mp4", Path: videoPath, Directory: root, Size: 1}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频记录失败: %v", err)
	}
	if err := database.DB.Create(&models.ScanDirectory{Path: root}).Error; err != nil {
		t.Fatalf("创建视频扫描目录失败: %v", err)
	}
	imageTestMustAddDirectory(t, svc, root)

	result := imageTestMustSync(t, svc)
	if result.Added != 1 {
		t.Fatalf("图片对账计数不符: %+v", result)
	}
	var videoCount int64
	if err := database.DB.Model(&models.Video{}).Count(&videoCount).Error; err != nil || videoCount != 1 {
		t.Fatalf("图片对账不得影响视频记录: count=%d err=%v", videoCount, err)
	}
	var reloaded models.Video
	if err := database.DB.First(&reloaded, video.ID).Error; err != nil || reloaded.Path != videoPath {
		t.Fatalf("视频记录被改动: video=%+v err=%v", reloaded, err)
	}
	var mp4Images int64
	if err := database.DB.Model(&models.Image{}).Where("path = ?", videoPath).Count(&mp4Images).Error; err != nil || mp4Images != 0 {
		t.Fatalf("视频文件不得进入图片库: count=%d err=%v", mp4Images, err)
	}
}

func TestImageAddImageRejectsDuplicatePath(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	path := filepath.Join(root, "one.jpg")
	mustCreateFile(t, path)

	if _, err := svc.addImage(path); err != nil {
		t.Fatalf("首次入库失败: %v", err)
	}
	if _, err := svc.addImage(path); !errors.Is(err, ErrImageExists) {
		t.Fatalf("重复路径应返回 ErrImageExists, got %v", err)
	}
	if imageTestActiveCount(t) != 1 {
		t.Fatalf("重复入库不得产生第二条记录: %d", imageTestActiveCount(t))
	}
}

// 文件夹视图里的"删除文件夹"：只清掉这个目录直属的图片，子目录不受影响，
// 磁盘上的目录本身留着（用户删的是库里的内容，不是目录结构）。
func TestBatchDeleteImagesInDirectoryOnlyTouchesItsOwnImages(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()
	root := t.TempDir()
	folder := filepath.Join(root, "folder")
	nested := filepath.Join(folder, "nested")
	for _, dir := range []string{folder, nested} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("建目录失败: %v", err)
		}
	}
	images := []models.Image{
		{Name: "a.jpg", Path: filepath.Join(folder, "a.jpg"), Directory: folder},
		{Name: "b.jpg", Path: filepath.Join(folder, "b.jpg"), Directory: folder},
		{Name: "c.jpg", Path: filepath.Join(nested, "c.jpg"), Directory: nested},
	}
	for i := range images {
		if err := os.WriteFile(images[i].Path, []byte("x"), 0o644); err != nil {
			t.Fatalf("写文件失败: %v", err)
		}
	}
	if err := database.DB.Create(&images).Error; err != nil {
		t.Fatalf("创建图片失败: %v", err)
	}

	result, err := svc.BatchDeleteImagesInDirectory(folder, false)
	if err != nil {
		t.Fatalf("按目录删除失败: %v", err)
	}
	if result.Requested != 2 || result.Succeeded != 2 || result.Failed != 0 {
		t.Fatalf("只应删掉直属的两张: %+v", result)
	}

	var remaining []models.Image
	if err := database.DB.Find(&remaining).Error; err != nil {
		t.Fatalf("查询剩余图片失败: %v", err)
	}
	if len(remaining) != 1 || remaining[0].Directory != nested {
		t.Fatalf("子目录里的图片不该被牵连: %+v", remaining)
	}
	if _, err := os.Stat(folder); err != nil {
		t.Fatalf("磁盘上的目录本身必须留着: %v", err)
	}
}

func TestBatchDeleteImagesInDirectoryRejectsUnknownDirectory(t *testing.T) {
	setupImageServiceTestDB(t)
	svc := NewImageService()

	if _, err := svc.BatchDeleteImagesInDirectory(filepath.Join(t.TempDir(), "empty"), false); err == nil {
		t.Fatalf("目录里没有图片时应当报错而不是静默成功")
	}
	if _, err := svc.BatchDeleteImagesInDirectory("   ", false); err == nil {
		t.Fatalf("空目录名应当被拒绝")
	}
}
