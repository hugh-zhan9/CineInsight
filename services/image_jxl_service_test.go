package services

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
)

func imageJXLTestJPEG(t *testing.T) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, 960, 640))
	for y := range 640 {
		for x := range 960 {
			i := img.PixOffset(x, y)
			grain := (x*97 ^ y*131 ^ x*y) & 15
			img.Pix[i] = byte(x/5 + y/16 + grain)
			img.Pix[i+1] = byte(x/12 + y/4 + grain + 16)
			img.Pix[i+2] = byte(x/7 + y/9 + grain + 22)
			img.Pix[i+3] = 255
		}
	}
	var out bytes.Buffer
	if err := jpeg.Encode(&out, img, &jpeg.Options{Quality: 94}); err != nil {
		t.Fatal(err)
	}
	return out.Bytes()
}

func imageJXLTestWrite(t *testing.T, path string, data []byte) {
	t.Helper()
	if err := os.WriteFile(path, data, 0600); err != nil {
		t.Fatal(err)
	}
}

func imageJXLTestFixture(t *testing.T, format string, content []byte) (*ImageJXLService, models.Image, string, []string) {
	t.Helper()
	setupImageServiceTestDB(t)
	root := t.TempDir()
	name := "camera." + format
	path := filepath.Join(root, name)
	imageJXLTestWrite(t, path, content)
	mtime := time.Unix(1_750_000_000, 235_000_000)
	if err := os.Chtimes(path, mtime, mtime); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	mtime = info.ModTime()
	rating := 8.5
	img := models.Image{
		Name: name, Path: path, Directory: root, Format: format, Size: info.Size(), Width: 960, Height: 640,
		IsFavorite: true, IsLiked: true, FavoritedAt: &mtime, PersonalRating: &rating,
		TakenAt: &mtime, CameraMake: "Camera", CameraModel: "High Resolution", ISO: 800, ExifParsedAt: &mtime,
		PerceptualHash: "0123456789abcdef", HashSourceSize: info.Size(), HashSourceModTimeNS: mtime.UnixNano(),
		Tags: []models.Tag{{Name: "travel"}},
	}
	if err := database.DB.Create(&img).Error; err != nil {
		t.Fatal(err)
	}
	oldFingerprint := fmt.Sprintf("%d-%d", info.Size(), mtime.UnixNano())
	for _, fp := range []string{oldFingerprint, "1-1"} {
		if err := database.DB.Create(&models.FaceObservation{MediaKind: models.FaceMediaKindImage, MediaID: img.ID, SourceFingerprint: fp}).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("image_extensions", ".jpg,.png").Error; err != nil {
		t.Fatal(err)
	}

	dataDir, trashDir := t.TempDir(), t.TempDir()
	cacheDir := filepath.Join(dataDir, "image-thumbnails")
	if err := os.Mkdir(cacheDir, 0700); err != nil {
		t.Fatal(err)
	}
	cached := []string{filepath.Join(cacheDir, fmt.Sprintf("%d.jpg", img.ID)), filepath.Join(cacheDir, fmt.Sprintf("%d.view.jpg", img.ID))}
	for _, path := range cached {
		imageJXLTestWrite(t, path, []byte("cached pixels"))
	}
	return NewImageJXLService(dataDir, NewMediaWorkSlot(), NewTrashService()), img, trashDir, cached
}

func imageJXLTestMockTools(t *testing.T) {
	t.Helper()
	bin := t.TempDir()
	for _, name := range []string{"cjxl", "djxl", "jpegtran"} {
		if err := os.WriteFile(filepath.Join(bin, name), []byte("#!/bin/sh\nexit 99\n"), 0700); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", bin+string(os.PathListSeparator)+os.Getenv("PATH"))
}

func imageJXLTestAssertRecord(t *testing.T, img models.Image, path string, size, mtimeNS int64) {
	t.Helper()
	var got models.Image
	if err := database.DB.Preload("Tags").First(&got, img.ID).Error; err != nil {
		t.Fatal(err)
	}
	ext := strings.TrimPrefix(filepath.Ext(path), ".")
	if got.ID != img.ID || got.Directory != img.Directory || got.Path != path || got.Name != filepath.Base(path) || got.Format != ext || got.Size != size {
		t.Fatalf("wrong image record: %+v", got)
	}
	if !got.IsFavorite || !got.IsLiked || !got.FavoritedAt.Equal(*img.FavoritedAt) ||
		got.PersonalRating == nil || *got.PersonalRating != *img.PersonalRating ||
		len(got.Tags) != 1 || got.Tags[0].ID != img.Tags[0].ID ||
		got.CameraMake != img.CameraMake || got.CameraModel != img.CameraModel || got.ISO != img.ISO ||
		!got.TakenAt.Equal(*img.TakenAt) || !got.ExifParsedAt.Equal(*img.ExifParsedAt) ||
		got.Width != img.Width || got.Height != img.Height || !got.CreatedAt.Equal(img.CreatedAt) ||
		got.PerceptualHash != img.PerceptualHash || got.HashSourceSize != size || got.HashSourceModTimeNS != mtimeNS {
		t.Fatalf("metadata not preserved: %+v", got)
	}
	var fp []string
	if err := database.DB.Model(&models.FaceObservation{}).Where("media_kind = ? AND media_id = ?", models.FaceMediaKindImage, img.ID).
		Order("id").Pluck("source_fingerprint", &fp).Error; err != nil {
		t.Fatal(err)
	}
	if want := []string{fmt.Sprintf("%d-%d", size, mtimeNS), "1-1"}; !slices.Equal(fp, want) {
		t.Fatalf("face fingerprints = %v, want %v", fp, want)
	}
}

func imageJXLTestAbsent(t *testing.T, path string) {
	t.Helper()
	if _, err := os.Lstat(path); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("%s should not exist, lstat: %v", path, err)
	}
}

func TestImageJXLConversion(t *testing.T) {
	jpg := imageJXLTestJPEG(t)
	for _, tc := range []struct {
		name                     string
		mismatch, noSavings      bool
		unsupported, allowDelete bool
		dbFails                  bool
		wantCode                 string
	}{
		{name: "trash and commit"},
		{name: "verification mismatch", mismatch: true, wantCode: "verification_mismatch"},
		{name: "no savings", noSavings: true, wantCode: "no_savings"},
		{name: "trash unsupported", unsupported: true, wantCode: "trash_unsupported"},
		{name: "commit before permanent delete", unsupported: true, allowDelete: true},
		{name: "permanent delete rollback", unsupported: true, allowDelete: true, dbFails: true, wantCode: "db_update_failed"},
		{name: "trash rollback", dbFails: true, wantCode: "db_update_failed"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			imageJXLTestMockTools(t)
			service, img, trashDir, cached := imageJXLTestFixture(t, "jpg", jpg)
			target := filepath.Join(img.Directory, "camera.jxl")
			trashed := filepath.Join(trashDir, img.Name)
			trashCalls, decodeCalls := 0, 0
			p010WithSystemTrash(t, func(path string) (string, error) {
				trashCalls++
				if tc.unsupported {
					return "", ErrTrashUnsupportedVolume
				}
				return trashed, os.Rename(path, trashed)
			})
			staged := []byte("smaller jxl")
			if tc.noSavings {
				staged = jpg
			}
			service.run = func(_ context.Context, binary string, args []string) (string, error) {
				if filepath.Base(binary) == "cjxl" {
					if !slices.Equal(args[:4], []string{"--lossless_jpeg=1", "-e", "7", img.Path}) ||
						filepath.Dir(filepath.Dir(args[4])) != img.Directory || !strings.HasPrefix(filepath.Base(filepath.Dir(args[4])), ".cineinsight-jxl-") {
						t.Fatalf("unexpected encoder command: %q", args)
					}
					return "", os.WriteFile(args[4], staged, 0600)
				}
				decodeCalls++
				decoded := bytes.Clone(jpg)
				if tc.mismatch {
					decoded[len(decoded)-4] ^= 1
				}
				return "", os.WriteFile(args[1], decoded, 0600)
			}
			checkedCommit := false
			err := database.DB.Callback().Update().Before("gorm:update").Register("image_jxl_test_settings_write", func(tx *gorm.DB) {
				if tx.Statement.Table != "settings" {
					return
				}
				checkedCommit = true
				if tc.unsupported {
					if _, err := os.Stat(img.Path); err != nil {
						t.Errorf("source removed before DB commit: %v", err)
					}
				}
				if tc.dbFails {
					_ = tx.AddError(errors.New("injected settings update error"))
				}
			})
			if err != nil {
				t.Fatal(err)
			}
			result, err := service.ConvertSingleImageToJXL(context.Background(), img.ID, tc.allowDelete)
			wantErr := tc.wantCode != "" && !tc.noSavings
			if (err != nil) != wantErr || result == nil || result.ErrorCode != tc.wantCode || result.Skipped != tc.noSavings {
				t.Fatalf("result=%+v err=%v", result, err)
			}
			wantDecode := 1
			if tc.noSavings {
				wantDecode = 0
			}
			wantTrash := 1
			if tc.noSavings || tc.mismatch {
				wantTrash = 0
			}
			wantWrite := !tc.noSavings && !tc.mismatch && (!tc.unsupported || tc.allowDelete)
			if decodeCalls != wantDecode || trashCalls != wantTrash || checkedCommit != wantWrite {
				t.Fatalf("decode=%d trash=%d settings write=%v", decodeCalls, trashCalls, checkedCommit)
			}
			var settings models.Settings
			if err := database.DB.First(&settings).Error; err != nil {
				t.Fatal(err)
			}
			if tc.wantCode == "" {
				if result.ImageID != img.ID || result.BytesBefore != int64(len(jpg)) || result.BytesAfter != int64(len(staged)) ||
					result.BytesSaved != int64(len(jpg)-len(staged)) {
					t.Fatalf("wrong conversion counts: %+v", result)
				}
				imageJXLTestAbsent(t, img.Path)
				if !tc.unsupported {
					if got, err := os.ReadFile(trashed); err != nil || !bytes.Equal(got, jpg) {
						t.Fatalf("original not in trash: %v", err)
					}
				}
				if got, err := os.ReadFile(target); err != nil || !bytes.Equal(got, staged) {
					t.Fatalf("target data incorrect: %v", err)
				}
				info, err := os.Stat(target)
				if err != nil || info.ModTime().UnixNano() != img.HashSourceModTimeNS {
					t.Fatalf("target mtime not preserved: %v %v", info, err)
				}
				imageJXLTestAssertRecord(t, img, target, int64(len(staged)), img.HashSourceModTimeNS)
				if settings.ImageExtensions != ".jpg,.png,.jxl" {
					t.Fatalf("JXL missing from the custom extension list: %q", settings.ImageExtensions)
				}
				for _, path := range cached {
					imageJXLTestAbsent(t, path)
				}
			} else {
				imageJXLTestAbsent(t, target)
				imageJXLTestAbsent(t, trashed)
				if got, err := os.ReadFile(img.Path); err != nil || !bytes.Equal(got, jpg) {
					t.Fatalf("original was not preserved: %v", err)
				}
				imageJXLTestAssertRecord(t, img, img.Path, img.Size, img.HashSourceModTimeNS)
				if settings.ImageExtensions != ".jpg,.png" {
					t.Fatalf("extension list changed on failure: %q", settings.ImageExtensions)
				}
			}
			if dirs, err := filepath.Glob(filepath.Join(img.Directory, ".cineinsight-jxl-*")); err != nil || len(dirs) != 0 {
				t.Fatalf("staging directory left behind: %v %v", dirs, err)
			}
		})
	}
}

func TestImageJXLRestore(t *testing.T) {
	imageJXLTestMockTools(t)
	service, img, trashDir, cached := imageJXLTestFixture(t, "jxl", []byte("compressed"))
	jpg := imageJXLTestJPEG(t)
	trashed := filepath.Join(trashDir, img.Name)
	p010WithSystemTrash(t, func(path string) (string, error) { return trashed, os.Rename(path, trashed) })
	service.run = func(_ context.Context, binary string, args []string) (string, error) {
		if filepath.Base(binary) != "djxl" || args[0] != img.Path {
			t.Fatalf("unexpected restore command %q %q", binary, args)
		}
		return "Warning: could not decode losslessly to JPEG. Retrying with --pixels_to_jpeg...", os.WriteFile(args[1], jpg, 0600)
	}
	target := filepath.Join(img.Directory, "camera.jpg")
	if _, err := service.RestoreJXLToJPEG(context.Background(), img.ID, true, false); err == nil || !strings.HasPrefix(err.Error(), "restore_failed:") {
		t.Fatalf("lossy fallback was not rejected: %v", err)
	}
	imageJXLTestAbsent(t, target)
	service.run = func(_ context.Context, _ string, args []string) (string, error) {
		return "", os.WriteFile(args[1], jpg, 0600)
	}
	imageJXLTestWrite(t, target, []byte("existing JPEG"))
	copyResult, err := service.RestoreJXLToJPEG(context.Background(), img.ID, false, false)
	if err != nil || copyResult.Replaced || copyResult.Name != "camera (restored).jpg" {
		t.Fatalf("restore a copy: %+v, %v", copyResult, err)
	}
	if got, err := os.ReadFile(copyResult.Path); err != nil || !bytes.Equal(got, jpg) {
		t.Fatalf("restored copy data incorrect: %v", err)
	}
	imageJXLTestAssertRecord(t, img, img.Path, img.Size, img.HashSourceModTimeNS)
	imageJXLTestAbsent(t, trashed)
	if _, err := service.RestoreJXLToJPEG(context.Background(), img.ID, true, false); err == nil || !strings.HasPrefix(err.Error(), "target_exists:") {
		t.Fatalf("existing restore target was not rejected: %v", err)
	}
	if err := os.Remove(target); err != nil {
		t.Fatal(err)
	}
	result, err := service.RestoreJXLToJPEG(context.Background(), img.ID, true, false)
	if err != nil || !result.Replaced || result.ImageID != img.ID || result.Path != target || result.Size != int64(len(jpg)) {
		t.Fatalf("restore: %+v, %v", result, err)
	}
	if got, err := os.ReadFile(target); err != nil || !bytes.Equal(got, jpg) {
		t.Fatalf("restored original data incorrect: %v", err)
	}
	imageJXLTestAbsent(t, img.Path)
	if got, err := os.ReadFile(trashed); err != nil || string(got) != "compressed" {
		t.Fatalf("old JXL not in trash: %v", err)
	}
	imageJXLTestAssertRecord(t, img, target, int64(len(jpg)), img.HashSourceModTimeNS)
	for _, path := range cached {
		imageJXLTestAbsent(t, path)
	}
}

func TestImageJXLPreview(t *testing.T) {
	setupImageServiceTestDB(t)
	root := t.TempDir()
	exact := filepath.Join(root, "photo_%")
	nested := filepath.Join(exact, "sub")
	other := filepath.Join(root, "photo_xy")
	excluded := filepath.Join(root, "excluded")
	if err := database.DB.Create(&models.ImageDirectory{Path: root}).Error; err != nil {
		t.Fatal(err)
	}
	if err := database.DB.Model(&models.Settings{}).Where("id > 0").Update("scan_exclude_paths", excluded).Error; err != nil {
		t.Fatal(err)
	}
	add := func(dir, name, format string, size int64, stale bool) uint {
		t.Helper()
		img := models.Image{Directory: dir, Name: name, Path: filepath.Join(dir, name), Format: format, Size: size, IsStale: stale}
		if err := database.DB.Create(&img).Error; err != nil {
			t.Fatal(err)
		}
		return img.ID
	}
	const mib = 1 << 20
	for i := 1; i <= 9; i++ {
		add(exact, fmt.Sprintf("image-%d.JPG", i), "JPG", int64(i)*mib, false)
	}
	add(nested, "nested.JPEG", "", 10*mib, false)
	add(other, "other.jpg", "jpeg", 12*mib, false)
	excludedID := add(excluded, "excluded.jpg", "jpg", 900*mib, false)
	outsideID := add(t.TempDir(), "outside.jpg", "jpg", 900*mib, false)
	staleID := add(exact, "stale.jpg", "jpg", 900*mib, true)
	deletedID := add(exact, "deleted.jpg", "jpg", 900*mib, false)
	if err := database.DB.Delete(&models.Image{}, deletedID).Error; err != nil {
		t.Fatal(err)
	}
	add(exact, "small.jpg", "jpg", mib-1, false)
	add(exact, "not-jpg.jpg", "png", 900*mib, false)

	service := NewImageJXLService(t.TempDir(), NewMediaWorkSlot(), NewTrashService())
	req := ImageJXLPreviewRequest{Directory: exact, MinSizeMB: 1}
	preview, err := service.Preview(context.Background(), req)
	if err != nil {
		t.Fatal(err)
	}
	if preview.CandidateCount != 9 || preview.TotalBytes != 45*mib ||
		preview.EstimatedSavingsMinBytes != 45*mib*18/100 || preview.EstimatedSavingsMaxBytes != 45*mib*25/100 ||
		len(preview.Directories) != 3 || preview.Directories[0].Directory != exact ||
		preview.Directories[1].Directory != other || preview.Directories[2].Directory != nested ||
		len(preview.SampleNames) != 8 || preview.SampleNames[0] != "image-9.JPG" || preview.SampleNames[7] != "image-2.JPG" {
		t.Fatalf("unexpected exact preview: %+v", preview)
	}
	req.IncludeSubdirs = true
	preview, err = service.Preview(context.Background(), req)
	if err != nil || preview.CandidateCount != 10 || preview.TotalBytes != 55*mib || preview.SampleNames[0] != "nested.JPEG" {
		t.Fatalf("unexpected subdir preview: %+v, %v", preview, err)
	}
	preview, err = service.Preview(context.Background(), ImageJXLPreviewRequest{ImageIDs: []uint{excludedID, outsideID, staleID, deletedID}})
	if err != nil || preview.CandidateCount != 2 || !slices.Equal(preview.SampleNames, []string{"excluded.jpg", "outside.jpg"}) {
		t.Fatalf("unexpected explicit ID preview: %+v, %v", preview, err)
	}
}

func TestImageJXLBatchLifecycle(t *testing.T) {
	imageJXLTestMockTools(t)
	service, img, _, _ := imageJXLTestFixture(t, "jpg", []byte("original jpeg"))
	registry := NewBackgroundTaskRegistry()
	service.SetBackgroundTaskRegistry(registry)
	events := make(chan ImageJXLStatus, 8)
	service.SetEventEmitter(func(status ImageJXLStatus) { events <- status })
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := service.slot.Acquire(ctx); err != nil {
		t.Fatal(err)
	}
	defer service.slot.Release()
	service.run = func(context.Context, string, []string) (string, error) {
		t.Error("command ran while the shared slot was occupied")
		return "", errors.New("unexpected command")
	}
	req := ImageJXLStartRequest{ImageIDs: []uint{img.ID}}
	initial, err := service.Start(ctx, req)
	if err != nil || !initial.Running || !initial.Preparing || !slices.Equal(registry.Snapshot(), []string{"image_jxl"}) {
		t.Fatalf("batch not registered: %+v, %v, %v", initial, err, registry.Snapshot())
	}
	if _, err := service.Start(ctx, req); err == nil || !strings.HasPrefix(err.Error(), "jxl_busy:") {
		t.Fatalf("second start: %v", err)
	}
	select {
	case status := <-events:
		if !status.Preparing {
			t.Fatalf("first event not preparing: %+v", status)
		}
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	select {
	case status := <-events:
		if status.Preparing || status.Total != 1 {
			t.Fatalf("batch did not finish preparing: %+v", status)
		}
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if err := service.Cancel(); err != nil {
		t.Fatal(err)
	}
	service.StopAndWait()
	if status := <-events; status.Running || !status.Finished || !status.Cancelled || status.Processed != 0 || status.Failed != 0 {
		t.Fatalf("unexpected final event: %+v", status)
	}
	if len(registry.Snapshot()) != 0 {
		t.Fatalf("batch not deregistered: %v", registry.Snapshot())
	}
}

func TestImageJXLRealTools(t *testing.T) {
	cjxl, cjxlErr := findCJXL()
	djxl, djxlErr := findDJXL()
	if cjxlErr != nil || djxlErr != nil {
		t.Skipf("JPEG XL tools unavailable: cjxl=%v djxl=%v", cjxlErr, djxlErr)
	}
	service, img, trashDir, _ := imageJXLTestFixture(t, "jpg", imageJXLTestJPEG(t))
	p010WithSystemTrash(t, func(path string) (string, error) {
		target := filepath.Join(trashDir, filepath.Base(path))
		return target, os.Rename(path, target)
	})
	before, err := sha256File(img.Path)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	finished := make(chan ImageJXLStatus, 1)
	service.SetEventEmitter(func(status ImageJXLStatus) {
		if status.Finished {
			finished <- status
		}
	})
	if _, err := service.Start(ctx, ImageJXLStartRequest{ImageIDs: []uint{img.ID}}); err != nil {
		t.Fatal(err)
	}
	defer service.StopAndWait()
	var result ImageJXLStatus
	select {
	case result = <-finished:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	service.StopAndWait()
	if result.Total != 1 || result.Processed != 1 || result.Succeeded != 1 || result.BytesSaved <= 0 {
		t.Fatalf("real conversion via %s and %s: %+v", cjxl, djxl, result)
	}
	restored, err := service.RestoreJXLToJPEG(ctx, img.ID, true, false)
	if err != nil || !restored.Replaced {
		t.Fatalf("real restore: %+v, %v", restored, err)
	}
	after, err := sha256File(restored.Path)
	if err != nil || after != before {
		t.Fatalf("round trip SHA-256 mismatch: before=%s after=%s err=%v", before, after, err)
	}
	t.Logf("bit-exact round trip, %d → %d bytes (saved %d)", result.BytesBefore, result.BytesAfter, result.BytesSaved)
}

func TestImageJXLToolErrorDiagnostic(t *testing.T) {
	imageJXLTestMockTools(t)
	jpg := imageJXLTestJPEG(t)
	service, img, _, _ := imageJXLTestFixture(t, "jpg", jpg)
	service.run = func(_ context.Context, binary string, _ []string) (string, error) {
		if filepath.Base(binary) != "cjxl" {
			t.Fatalf("unexpected binary %q", binary)
		}
		output := strings.Join([]string{
			"JPEG XL encoder v0.11.2 [NEON]",
			"Encoding [JPEG, lossless transcode, effort: 7]",
			"Error while decoding the JPEG image. It may be corrupt (e.g. truncated) or of an unsupported type (e.g. CMYK).",
			"EncodeImageJXL() failed.",
		}, "\n")
		return output, errors.New("cjxl: exit status 1")
	}

	_, err := service.ConvertSingleImageToJXL(context.Background(), img.ID, false)
	if err == nil {
		t.Fatal("expected encode error")
	}
	code, reason := imageJXLErrorDetails(err)
	if code != "corrupt_jpeg" {
		t.Fatalf("unexpected code %q (err=%v)", code, err)
	}
	if got, err := os.ReadFile(img.Path); err != nil || !bytes.Equal(got, jpg) {
		t.Fatalf("original was not preserved: %v", err)
	}
	if !strings.Contains(reason, "原图 JPEG 数据损坏、被截断或格式不支持") {
		t.Fatalf("expected human-readable cause, got %q", reason)
	}
	if !strings.Contains(reason, "Error while decoding the JPEG image.") {
		t.Fatalf("expected original diagnostic detail, got %q", reason)
	}
	if strings.Contains(reason, "JPEG XL encoder") || strings.Contains(reason, "EncodeImageJXL() failed.") {
		t.Fatalf("expected banner noise to be filtered, got %q", reason)
	}

	generic := imageJXLToolError("encode_failed", "JPEG XL 无损压缩失败", "Failed to read /Users/secret/a.jpg: permission denied", errors.New("cjxl: exit status 1"))
	_, genericReason := imageJXLErrorDetails(generic)
	if strings.Contains(genericReason, "/Users/secret/") || !strings.Contains(genericReason, "permission denied") {
		t.Fatalf("unexpected sanitized diagnostic: %q", genericReason)
	}

	fallback := imageJXLToolError("encode_failed", "JPEG XL 无损压缩失败", "JPEG XL encoder v0.11.2\nEncodeImageJXL() failed.\n", errors.New("cjxl: exit status 1"))
	if !strings.Contains(fallback.Error(), "cjxl: exit status 1") {
		t.Fatalf("expected fallback to underlying err, got %v", fallback)
	}
}

func TestImageJXLRepairCorruptJPEG(t *testing.T) {
	for _, tc := range []struct {
		name     string
		batch    bool
		noOutput bool
	}{
		{name: "single warning exit with repaired output"},
		{name: "batch warning exit with repaired output", batch: true},
		{name: "no repaired output", noOutput: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			imageJXLTestMockTools(t)
			original := []byte("original jpeg with corrupt bytes")
			repaired := []byte("clean jpeg")
			staged := []byte("reversible jxl data")
			service, img, trashDir, _ := imageJXLTestFixture(t, "jpg", original)
			target := filepath.Join(img.Directory, "camera.jxl")
			trashed := filepath.Join(trashDir, img.Name)
			p010WithSystemTrash(t, func(path string) (string, error) {
				return trashed, os.Rename(path, trashed)
			})
			var calls []string
			service.run = func(_ context.Context, binary string, args []string) (string, error) {
				tool := filepath.Base(binary)
				calls = append(calls, tool)
				switch tool {
				case "cjxl":
					if args[3] == img.Path {
						return "Error while decoding the JPEG image.", errors.New("exit status 1")
					}
					if !slices.Equal(args[:4], []string{"--lossless_jpeg=1", "-e", "7", filepath.Join(filepath.Dir(args[4]), "repaired.jpg")}) {
						t.Errorf("unexpected retry command: %q", args)
					}
					if data, err := os.ReadFile(args[3]); err != nil || !bytes.Equal(data, repaired) {
						t.Errorf("retry did not use repaired JPEG: %v", err)
					}
					return "", os.WriteFile(args[4], staged, 0600)
				case "jpegtran":
					if !slices.Equal(args, []string{"-copy", "all", "-outfile", filepath.Join(filepath.Dir(args[3]), "repaired.jpg"), img.Path}) {
						t.Errorf("unexpected repair command: %q", args)
					}
					if tc.noOutput {
						return "", nil
					}
					if err := os.WriteFile(args[3], repaired, 0600); err != nil {
						return "", err
					}
					return "Corrupt JPEG data", errors.New("exit status 2")
				case "djxl":
					return "", os.WriteFile(args[1], repaired, 0600)
				default:
					return "", fmt.Errorf("unexpected tool %q", tool)
				}
			}

			if tc.batch {
				finished := make(chan ImageJXLStatus, 1)
				service.SetEventEmitter(func(status ImageJXLStatus) {
					if status.Finished {
						finished <- status
					}
				})
				ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
				defer cancel()
				defer service.StopAndWait()
				if _, err := service.Start(ctx, ImageJXLStartRequest{ImageIDs: []uint{img.ID}, RepairCorruptJPEG: true}); err != nil {
					t.Fatal(err)
				}
				select {
				case status := <-finished:
					if status.Succeeded != 1 || status.Failed != 0 || status.BytesSaved != int64(len(original)-len(staged)) {
						t.Fatalf("unexpected batch result: %+v", status)
					}
				case <-ctx.Done():
					t.Fatal(ctx.Err())
				}
			} else {
				result, err := service.RepairAndConvertSingleImageToJXL(context.Background(), img.ID, false)
				if tc.noOutput {
					if err == nil || result.ErrorCode != "repair_failed" || err.Error() != "repair_failed: 无法清理损坏的 JPEG 字节" {
						t.Fatalf("unexpected repair failure: %+v, %v", result, err)
					}
				} else if err != nil || result.Skipped || result.BytesSaved != int64(len(original)-len(staged)) {
					t.Fatalf("unexpected single result: %+v, %v", result, err)
				}
			}

			if tc.noOutput {
				if !slices.Equal(calls, []string{"cjxl", "jpegtran"}) {
					t.Fatalf("unexpected tool sequence: %v", calls)
				}
				if got, err := os.ReadFile(img.Path); err != nil || !bytes.Equal(got, original) {
					t.Fatalf("original was not preserved: %v", err)
				}
				imageJXLTestAbsent(t, target)
				imageJXLTestAbsent(t, trashed)
				imageJXLTestAssertRecord(t, img, img.Path, img.Size, img.HashSourceModTimeNS)
				return
			}
			if !slices.Equal(calls, []string{"cjxl", "jpegtran", "cjxl", "djxl"}) {
				t.Fatalf("unexpected tool sequence: %v", calls)
			}
			imageJXLTestAbsent(t, img.Path)
			if got, err := os.ReadFile(trashed); err != nil || !bytes.Equal(got, original) {
				t.Fatalf("original not in trash: %v", err)
			}
			if got, err := os.ReadFile(target); err != nil || !bytes.Equal(got, staged) {
				t.Fatalf("JXL not placed: %v", err)
			}
			imageJXLTestAssertRecord(t, img, target, int64(len(staged)), img.HashSourceModTimeNS)
		})
	}
}
