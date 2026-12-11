package services

import (
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"hash/crc32"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

func rotateTestImage(t *testing.T, path string, width, height int) models.Image {
	t.Helper()
	setupImageServiceTestDB(t)
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	img := models.Image{
		Name: filepath.Base(path), Path: path, Directory: filepath.Dir(path), Size: info.Size(), Width: width, Height: height,
		PerceptualHash: "0123456789abcdef", HashSourceSize: info.Size(), HashSourceModTimeNS: info.ModTime().UnixNano(),
	}
	if err := database.DB.Create(&img).Error; err != nil {
		t.Fatal(err)
	}
	return img
}

func assertRotatedImageRecord(t *testing.T, result *ImageRotateResult, orientation int) {
	t.Helper()
	var stored models.Image
	if err := database.DB.First(&stored, result.ImageID).Error; err != nil {
		t.Fatal(err)
	}
	if stored.Width != result.Width || stored.Height != result.Height || stored.Size != result.Size ||
		stored.ExifOrientation != orientation || stored.PerceptualHash != "" || stored.HashSourceSize != 0 || stored.HashSourceModTimeNS != 0 {
		t.Fatalf("stored image does not match rotation %+v: %+v", result, stored)
	}
}

func TestRotateImagePNG(t *testing.T) {
	src := image.NewNRGBA64(image.Rect(0, 0, 3, 2))
	src.SetNRGBA64(0, 0, color.NRGBA64{R: 0x9324, G: 0x4745, B: 0xfdec, A: 0x7291})
	src.SetNRGBA64(2, 1, color.NRGBA64{R: 0x1001, G: 0x20c0, B: 0x3271, A: 0})
	var buf bytes.Buffer
	if err := png.Encode(&buf, src); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "photo.PNG")
	imageJXLTestWrite(t, path, buf.Bytes())
	future := time.Now().Add(time.Hour).Truncate(time.Second)
	if err := os.Chtimes(path, future, future); err != nil {
		t.Fatal(err)
	}
	img := rotateTestImage(t, path, 3, 2)
	dataDir := t.TempDir()
	cacheDir := filepath.Join(dataDir, "image-thumbnails")
	if err := os.Mkdir(cacheDir, 0700); err != nil {
		t.Fatal(err)
	}
	thumbnails := []string{fmt.Sprintf("%d.jpg", img.ID), fmt.Sprintf("%d.view.jpg", img.ID)}
	for _, name := range thumbnails {
		imageJXLTestWrite(t, filepath.Join(cacheDir, name), []byte("old"))
	}
	result, err := RotateImageFile(context.Background(), dataDir, img.ID, 90)
	if err != nil || !result.Lossless || result.ImageID != img.ID || result.Width != 2 || result.Height != 3 {
		t.Fatalf("rotation = %+v, %v", result, err)
	}
	out, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	rotated, err := png.Decode(bytes.NewReader(out))
	if err != nil {
		t.Fatal(err)
	}
	for y := 0; y < src.Bounds().Dy(); y++ {
		for x := 0; x < src.Bounds().Dx(); x++ {
			if got, want := rotated.At(src.Bounds().Dy()-1-y, x), src.At(x, y); got != want {
				t.Fatalf("pixel (%d, %d): got %v, want %v", x, y, got, want)
			}
		}
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if !info.ModTime().After(future) || result.Version != strconv.FormatInt(info.ModTime().UnixNano(), 10) ||
		info.Size() != result.Size || info.Mode().Perm() != 0600 {
		t.Fatalf("file size=%d mode=%v mtime=%v, result=%+v", info.Size(), info.Mode(), info.ModTime(), result)
	}
	assertRotatedImageRecord(t, result, 0)
	for _, name := range thumbnails {
		if _, err := os.Stat(filepath.Join(cacheDir, name)); !os.IsNotExist(err) {
			t.Fatalf("thumbnail %s was not invalidated: %v", name, err)
		}
	}
}

func TestRotateImageJPEGLossless(t *testing.T) {
	if _, err := findJPEGTran(); err != nil {
		t.Skipf("jpegtran unavailable: %v", err)
	}
	path := filepath.Join(t.TempDir(), "photo.jpg")
	imageJXLTestWrite(t, path, exifFixtureJPEG(t)) // Stored 64×48; EXIF 6 displays 48×64.
	img := rotateTestImage(t, path, 48, 64)
	result, err := RotateImageFile(context.Background(), t.TempDir(), img.ID, 90)
	if err != nil || !result.Lossless || result.Width != 64 || result.Height != 48 {
		t.Fatalf("rotation = %+v, %v", result, err)
	}
	exif, err := ParseImageEXIF(path)
	if err != nil {
		t.Fatal(err)
	}
	assertFixtureEXIF(t, exif)
	assertRotatedImageRecord(t, result, exifFixtureOrientation)
}

func TestRotateImageJPEGMirroredFallback(t *testing.T) {
	// EXIF 5 transposes the stored picture, then 90° CW yields a horizontal flip.
	payload := append(append([]byte{}, exifMagic...), buildTestTIFF([]exifTestEntry{exifTestShort(0x0112, 5)}, nil, nil)...)
	segment := binary.BigEndian.AppendUint16([]byte{0xff, 0xe1}, uint16(len(payload)+2))
	base := exifTestBaseJPEG(t)
	path := filepath.Join(t.TempDir(), "mirrored.jpg")
	imageJXLTestWrite(t, path, bytes.Join([][]byte{base[:2], segment, payload, base[2:]}, nil))
	img := rotateTestImage(t, path, 48, 64)
	result, err := RotateImageFile(context.Background(), t.TempDir(), img.ID, 90)
	if err != nil || result.Lossless || result.Width != 64 || result.Height != 48 {
		t.Fatalf("rotation = %+v, %v", result, err)
	}
	exif, err := ParseImageEXIF(path)
	if err != nil || exif.ExifOrientation > 1 {
		t.Fatalf("orientation not baked: %+v, %v", exif, err)
	}
	encoded, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	rotated, err := jpeg.Decode(bytes.NewReader(encoded))
	if err != nil {
		t.Fatal(err)
	}
	left, _, _, _ := rotated.At(4, 24).RGBA()
	right, _, _, _ := rotated.At(60, 24).RGBA()
	if left <= right {
		t.Fatalf("expected horizontal flip, red channels left=%d right=%d", left, right)
	}
}

func TestRotateImageJXLLossless(t *testing.T) {
	cjxl, cjxlErr := findCJXL()
	djxl, djxlErr := findDJXL()
	jpegtran, jpegtranErr := findJPEGTran()
	if cjxlErr != nil || djxlErr != nil || jpegtranErr != nil {
		t.Skipf("lossless tools unavailable: cjxl=%v djxl=%v jpegtran=%v", cjxlErr, djxlErr, jpegtranErr)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	dir := t.TempDir()
	jpg, path := filepath.Join(dir, "photo.jpg"), filepath.Join(dir, "photo.jxl")
	imageJXLTestWrite(t, jpg, imageJXLTestJPEG(t))
	if output, err := runEnhancementCommand(ctx, cjxl, []string{"--lossless_jpeg=1", "-e", "7", jpg, path}); err != nil {
		t.Fatalf("create JXL: %v\n%s", err, output)
	}
	img := rotateTestImage(t, path, 960, 640)
	result, err := RotateImageFile(ctx, t.TempDir(), img.ID, 90)
	if err != nil || !result.Lossless || result.Width != 640 || result.Height != 960 {
		t.Fatalf("rotation = %+v, %v", result, err)
	}
	expected, restored := filepath.Join(dir, "expected.jpg"), filepath.Join(dir, "restored.jpg")
	if output, err := runEnhancementCommand(ctx, jpegtran, []string{"-copy", "all", "-perfect", "-rotate", "90", "-outfile", expected, jpg}); err != nil {
		t.Fatalf("rotate reference JPEG: %v\n%s", err, output)
	}
	if output, err := runEnhancementCommand(ctx, djxl, []string{path, restored}); err != nil || strings.Contains(output, "could not decode losslessly to JPEG") {
		t.Fatalf("decode rotated JXL: %v\n%s", err, output)
	}
	want, wantErr := os.ReadFile(expected)
	got, gotErr := os.ReadFile(restored)
	if wantErr != nil || gotErr != nil || !bytes.Equal(want, got) {
		t.Fatalf("restored JPEG does not match lossless reference (read errors: %v, %v)", wantErr, gotErr)
	}
	exif, err := ParseImageEXIF(path)
	if err != nil {
		t.Fatal(err)
	}
	assertRotatedImageRecord(t, result, exif.ExifOrientation)
}

func TestRotateImageRejectsRAWAndAPNG(t *testing.T) {
	var still bytes.Buffer
	if err := png.Encode(&still, image.NewNRGBA(image.Rect(0, 0, 3, 2))); err != nil {
		t.Fatal(err)
	}
	actl := binary.BigEndian.AppendUint32(nil, 8)
	actl = append(actl, "acTL"...)
	actl = binary.BigEndian.AppendUint32(actl, 2)
	actl = binary.BigEndian.AppendUint32(actl, 0)
	actl = binary.BigEndian.AppendUint32(actl, crc32.ChecksumIEEE(actl[4:]))
	for name, contents := range map[string][]byte{
		"raw.dng":      exifFixtureTIFF(),
		"animated.png": bytes.Join([][]byte{still.Bytes()[:33], actl, still.Bytes()[33:]}, nil),
	} {
		t.Run(name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), name)
			imageJXLTestWrite(t, path, contents)
			img := rotateTestImage(t, path, 3, 2)
			result, err := RotateImageFile(context.Background(), t.TempDir(), img.ID, 90)
			if err == nil || !strings.HasPrefix(err.Error(), "rotate_unsupported: ") || result != nil {
				t.Fatalf("rotation = %+v, %v", result, err)
			}
			got, err := os.ReadFile(path)
			if err != nil || !bytes.Equal(got, contents) {
				t.Fatalf("source changed: %v", err)
			}
		})
	}
}
