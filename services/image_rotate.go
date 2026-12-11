package services

import (
	"context"
	"errors"
	"image"
	"image/draw"
	"image/jpeg"
	"image/png"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
)

type ImageRotateResult struct {
	ImageID  uint   `json:"image_id"`
	Width    int    `json:"width"`
	Height   int    `json:"height"`
	Size     int64  `json:"size"`
	Version  string `json:"version"`
	Lossless bool   `json:"lossless"`
}

// RotateImageFile stages a clockwise rotation before replacing the original.
func RotateImageFile(ctx context.Context, dataDir string, imageID uint, clockwiseDegrees int) (*ImageRotateResult, error) {
	degrees := ((clockwiseDegrees % 360) + 360) % 360
	if degrees == 0 {
		degrees = 90
	}
	if degrees%90 != 0 {
		return nil, errors.New("rotate_invalid: 旋转角度仅支持 90、180 或 270 度")
	}
	if database.MaintenanceActive() {
		return nil, database.ErrMaintenance
	}
	var img models.Image
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		return db.Where("id = ? AND is_stale = false", imageID).Take(&img).Error
	})
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, errors.New("image_not_found: 图片不存在或已失效")
	}
	if err != nil {
		return nil, err
	}
	srcInfo, err := os.Lstat(img.Path)
	if err != nil {
		return nil, err
	}
	if !srcInfo.Mode().IsRegular() {
		return nil, errors.New("source_not_regular: 原图不是常规文件")
	}
	format := img.Format
	if format == "" {
		format = filepath.Ext(img.Path)
	}
	format = strings.TrimPrefix(strings.ToLower(format), ".")
	switch format {
	case "dng", "cr2", "cr3", "nef", "arw", "orf", "raf", "rw2", "gif":
		return nil, errors.New("rotate_unsupported: 该格式暂不支持直接旋转原文件")
	case "heic", "heif":
		if runtime.GOOS != "darwin" {
			return nil, errors.New("rotate_unsupported: 该图片格式暂不支持直接旋转原文件")
		}
	case "jpg", "jpeg", "jxl", "png":
	default:
		return nil, errors.New("rotate_unsupported: 该图片格式暂不支持直接旋转原文件")
	}
	parent := filepath.Dir(img.Path)
	workDir, err := os.MkdirTemp(parent, ".cineinsight-rotate-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(workDir)
	stagedPath := filepath.Join(workDir, "rotated."+format)
	probeFallback := stagedPath
	var lossless bool
	switch format {
	case "jpg", "jpeg":
		lossless, err = stageRotatedJPEG(ctx, img.Path, stagedPath, degrees)
	case "jxl":
		// The independently reconstructed JPEG also provides dimensions on
		// platforms without a native JPEG XL probe.
		probeFallback = filepath.Join(workDir, "verify.jpg")
		err = stageRotatedJXL(ctx, img.Path, stagedPath, probeFallback, degrees)
		lossless = true
	case "png":
		err = stageRotatedPNG(ctx, img.Path, stagedPath, degrees)
		lossless = true
	case "heic", "heif":
		_, err = runEnhancementCommand(ctx, "sips", []string{"-r", strconv.Itoa(degrees), img.Path, "--out", stagedPath})
	}
	if err != nil {
		return nil, err
	}
	newInfo, err := os.Stat(stagedPath)
	if err != nil {
		return nil, err
	}
	if newInfo.Size() == 0 {
		return nil, errors.New("rotate_failed: 旋转结果为空")
	}
	newExif, _ := ParseImageEXIF(stagedPath)
	newW, newH, err := sipsProbeDimensions(ctx, stagedPath)
	if err != nil {
		file, err := os.Open(probeFallback)
		if err != nil {
			return nil, err
		}
		config, _, err := image.DecodeConfig(file)
		file.Close()
		if err != nil {
			return nil, err
		}
		newW, newH = config.Width, config.Height
		orientation := newExif.ExifOrientation
		if probeFallback != stagedPath {
			exif, _ := ParseImageEXIF(probeFallback)
			orientation = exif.ExifOrientation
		}
		if orientation >= 5 && orientation <= 8 {
			newW, newH = newH, newW
		}
	}
	newModTime := time.Now()
	if !newModTime.After(srcInfo.ModTime()) {
		newModTime = srcInfo.ModTime().Add(time.Second)
	}
	if err := os.Chmod(stagedPath, srcInfo.Mode().Perm()); err != nil {
		return nil, err
	}
	if err := os.Chtimes(stagedPath, newModTime, newModTime); err != nil {
		return nil, err
	}
	if err := fsyncEnhancementFile(stagedPath); err != nil {
		return nil, err
	}

	unlock, err := acquireLibraryPathContext(ctx, imagePathMutationMu.TryLock, imagePathMutationMu.Lock, imagePathMutationMu.Unlock)
	if err != nil {
		return nil, err
	}
	var replaced bool
	defer func() {
		unlock()
		if replaced {
			id := strconv.FormatUint(uint64(img.ID), 10)
			for _, suffix := range []string{".jpg", ".view.jpg"} {
				_ = os.Remove(filepath.Join(dataDir, "image-thumbnails", id+suffix))
			}
		}
	}()
	sourceChanged := errors.New("source_changed: 原图已变化，未执行旋转")
	var syncErr error
	// Once publishing starts, client cancellation must not interrupt the DB update.
	err = database.TransactionWithContext(context.WithoutCancel(ctx), func(tx *gorm.DB) error {
		var active models.Image
		if err := tx.Select("id").Where("id = ? AND path = ? AND is_stale = false", img.ID, img.Path).Take(&active).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return sourceChanged
			}
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		current, err := os.Lstat(img.Path)
		if err != nil || !os.SameFile(srcInfo, current) || current.Size() != srcInfo.Size() ||
			current.ModTime().UnixNano() != srcInfo.ModTime().UnixNano() {
			return sourceChanged
		}
		if err := os.Rename(stagedPath, img.Path); err != nil {
			return err
		}
		replaced = true
		syncErr = syncSubtitleParentDirectory(parent)
		return tx.Model(&active).Updates(map[string]any{
			"width": newW, "height": newH, "size": newInfo.Size(), "exif_orientation": newExif.ExifOrientation,
			"perceptual_hash": "", "hash_source_size": 0, "hash_source_mod_time_ns": 0,
		}).Error
	})
	if err := errors.Join(err, syncErr); err != nil {
		return nil, err
	}
	return &ImageRotateResult{
		ImageID: img.ID, Width: newW, Height: newH, Size: newInfo.Size(),
		Version: strconv.FormatInt(newModTime.UnixNano(), 10), Lossless: lossless,
	}, nil
}

func stageRotatedJPEG(ctx context.Context, source, staged string, degrees int) (bool, error) {
	exif, err := ParseImageEXIF(source)
	if err != nil {
		return false, err
	}
	orientation := exif.ExifOrientation
	switch orientation {
	case 0, 1, 3, 6, 8:
		if jpegtran, err := findJPEGTran(); err == nil {
			if _, err := runEnhancementCommand(ctx, jpegtran, []string{"-copy", "all", "-perfect", "-rotate", strconv.Itoa(degrees), "-outfile", staged, source}); err == nil {
				return true, nil
			}
		}
	}
	if err := ctx.Err(); err != nil {
		return false, err
	}
	args := []string{"-s", "format", "jpeg", "-s", "formatOptions", "95", "-r", strconv.Itoa(degrees)}
	if runtime.GOOS == "darwin" && orientation <= 1 {
		_, err := runEnhancementCommand(ctx, "sips", append(args, source, "--out", staged))
		return false, err
	}
	file, err := os.Open(source)
	if err != nil {
		return false, err
	}
	defer file.Close()
	src, err := jpeg.Decode(file)
	if err != nil {
		return false, err
	}
	if runtime.GOOS == "darwin" {
		// sips rotates stored pixels but retains their EXIF orientation. Bake
		// it into a lossless intermediate so sips does the only JPEG encode.
		orientedPath := filepath.Join(filepath.Dir(staged), "oriented.png")
		orientedFile, err := os.Create(orientedPath)
		if err != nil {
			return false, err
		}
		encoder := png.Encoder{CompressionLevel: png.BestSpeed}
		if err := errors.Join(encoder.Encode(orientedFile, rotateImagePixels(src, orientation, 0)), orientedFile.Close()); err != nil {
			return false, err
		}
		_, err = runEnhancementCommand(ctx, "sips", append(args, orientedPath, "--out", staged))
		return false, err
	}
	out, err := os.Create(staged)
	if err != nil {
		return false, err
	}
	return false, errors.Join(jpeg.Encode(out, rotateImagePixels(src, orientation, degrees), &jpeg.Options{Quality: 95}), out.Close())
}

func stageRotatedJXL(ctx context.Context, source, staged, verifyJPEG string, degrees int) error {
	djxl, err := findDJXL()
	if err != nil {
		return errors.New("rotate_unsupported: JPEG XL 无损旋转组件不可用")
	}
	jpegtran, err := findJPEGTran()
	if err != nil {
		return errors.New("rotate_unsupported: JPEG XL 无损旋转组件不可用")
	}
	cjxl, err := findCJXL()
	if err != nil {
		return errors.New("rotate_unsupported: JPEG XL 无损旋转组件不可用")
	}
	workDir := filepath.Dir(staged)
	sourceJPEG, rotatedJPEG := filepath.Join(workDir, "source.jpg"), filepath.Join(workDir, "rotated.jpg")
	output, err := runEnhancementCommand(ctx, djxl, []string{source, sourceJPEG})
	if strings.Contains(output, "could not decode losslessly to JPEG") {
		return errors.New("rotate_unsupported: 该 JXL 文件不含无损 JPEG 还原数据，暂不支持无损旋转")
	}
	if err != nil {
		return err
	}
	exif, err := ParseImageEXIF(sourceJPEG)
	if err != nil {
		return err
	}
	switch exif.ExifOrientation {
	case 2, 4, 5, 7:
		return errors.New("rotate_unsupported: 带镜像方向的 JXL 文件暂不支持无损旋转")
	}
	if _, err := runEnhancementCommand(ctx, jpegtran, []string{"-copy", "all", "-perfect", "-rotate", strconv.Itoa(degrees), "-outfile", rotatedJPEG, sourceJPEG}); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return errors.New("rotate_unsupported: 该 JXL 文件无法完整无损旋转")
	}
	if _, err := runEnhancementCommand(ctx, cjxl, []string{"--lossless_jpeg=1", "-e", "7", rotatedJPEG, staged}); err != nil {
		return err
	}
	output, err = runEnhancementCommand(ctx, djxl, []string{staged, verifyJPEG})
	if err != nil {
		return err
	}
	want, err := sha256File(rotatedJPEG)
	if err != nil {
		return err
	}
	got, err := sha256File(verifyJPEG)
	if err != nil {
		return err
	}
	if got != want || strings.Contains(output, "could not decode losslessly to JPEG") {
		return errors.New("rotate_failed: JPEG XL 无损还原校验失败")
	}
	return nil
}

func stageRotatedPNG(ctx context.Context, source, staged string, degrees int) error {
	animated, err := imageCleanupAnimated(ctx, source)
	if err != nil {
		return err
	}
	if animated {
		return errors.New("rotate_unsupported: 动图 PNG 暂不支持直接旋转原文件")
	}
	file, err := os.Open(source)
	if err != nil {
		return err
	}
	defer file.Close()
	src, err := png.Decode(file)
	if err != nil {
		return err
	}
	out, err := os.Create(staged)
	if err != nil {
		return err
	}
	encoder := png.Encoder{CompressionLevel: png.BestCompression}
	return errors.Join(encoder.Encode(out, rotateImagePixels(src, 1, degrees)), out.Close())
}

func rotateImagePixels(src image.Image, orientation, degrees int) image.Image {
	bounds := src.Bounds()
	w, h := bounds.Dx(), bounds.Dy()
	ow, oh := w, h
	if orientation >= 5 && orientation <= 8 {
		ow, oh = h, w
	}
	dstBounds := image.Rect(0, 0, ow, oh)
	if degrees == 90 || degrees == 270 {
		dstBounds = image.Rect(0, 0, oh, ow)
	}
	var dst draw.Image
	switch src.(type) {
	case *image.Gray16, *image.NRGBA64, *image.RGBA64:
		dst = image.NewNRGBA64(dstBounds)
	default:
		dst = image.NewNRGBA(dstBounds)
	}
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			dx, dy := x, y
			switch orientation {
			case 2:
				dx = w - 1 - x
			case 3:
				dx, dy = w-1-x, h-1-y
			case 4:
				dy = h - 1 - y
			case 5:
				dx, dy = y, x
			case 6:
				dx, dy = h-1-y, x
			case 7:
				dx, dy = h-1-y, w-1-x
			case 8:
				dx, dy = y, w-1-x
			}
			switch degrees {
			case 90:
				dx, dy = oh-1-dy, dx
			case 180:
				dx, dy = ow-1-dx, oh-1-dy
			case 270:
				dx, dy = dy, ow-1-dx
			}
			dst.Set(dx, dy, src.At(bounds.Min.X+x, bounds.Min.Y+y))
		}
	}
	return dst
}
