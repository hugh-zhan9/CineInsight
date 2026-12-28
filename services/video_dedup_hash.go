package services

import (
	"context"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"math"
	"math/bits"
	"os/exec"
	"slices"
	"strconv"
	"time"
	"video-master/database"
	"video-master/models"
)

const (
	videoDedupDHashWidth  = 8
	videoDedupDHashHeight = 9
	videoDedupDHashBytes  = videoDedupDHashWidth * videoDedupDHashHeight

	videoDedupCenterCropRatio   = 0.80
	videoDedupPortraitMinAspect = 1.25
	videoDedupPortraitAspect    = 9.0 / 16.0
)

func verticalDHashFromGrayscale(grayscale []byte) (uint64, error) {
	if len(grayscale) != videoDedupDHashBytes {
		return 0, fmt.Errorf("grayscale frame has %d bytes, want %d", len(grayscale), videoDedupDHashBytes)
	}
	var value uint64
	for row := 0; row < videoDedupDHashHeight-1; row++ {
		for col := 0; col < videoDedupDHashWidth; col++ {
			i := row*videoDedupDHashWidth + col
			value <<= 1
			if grayscale[i] > grayscale[i+videoDedupDHashWidth] {
				value |= 1
			}
		}
	}
	return value, nil
}

func formatDHashHex(hash uint64) string {
	var encoded [8]byte
	binary.BigEndian.PutUint64(encoded[:], hash)
	return hex.EncodeToString(encoded[:])
}

func mirrorVerticalDHash64(hash uint64) uint64 {
	var mirrored uint64
	for shift := 0; shift < 64; shift += 8 {
		mirrored |= uint64(bits.Reverse8(byte(hash>>shift))) << shift
	}
	return mirrored
}

func verticalDHashFromGrayRegion(gray []byte, width, height, x0, y0, w, h int) (uint64, bool) {
	if w < 2 || h < 2 || x0 < 0 || y0 < 0 || w > width || h > height ||
		x0 > width-w || y0 > height-h || len(gray) != width*height {
		return 0, false
	}
	var sampled [videoDedupDHashBytes]byte
	// Measure overlap on an integer grid with source pixels 8×9 units wide/high.
	// Every target cell has area w*h on this grid, including at fractional edges.
	const dw, dh = videoDedupDHashWidth, videoDedupDHashHeight
	area := int64(w) * int64(h)
	for r := 0; r < dh; r++ {
		top, bottom := r*h, (r+1)*h
		for c := 0; c < dw; c++ {
			left, right := c*w, (c+1)*w
			var sum int64
			for y := top / dh; y*dh < bottom; y++ {
				yOverlap := min(bottom, (y+1)*dh) - max(top, y*dh)
				row := gray[(y0+y)*width+x0:]
				for x := left / dw; x*dw < right; x++ {
					xOverlap := min(right, (x+1)*dw) - max(left, x*dw)
					sum += int64(row[x]) * int64(xOverlap*yOverlap)
				}
			}
			sampled[r*dw+c] = byte((sum + area/2) / area)
		}
	}
	hash, _ := verticalDHashFromGrayscale(sampled[:])
	return hash, true
}

func centerCropSubRect(width, height int, ratio float64) (x0, y0, w, h int, ok bool) {
	w, h = int(math.Round(float64(width)*ratio)), int(math.Round(float64(height)*ratio))
	return (width - w) / 2, (height - h) / 2, w, h, w >= 2 && h >= 2 && w <= width && h <= height
}

func portraitCropSubRect(width, height int) (x0, y0, w, h int, ok bool) {
	if height < 2 || float64(width)/float64(height) < videoDedupPortraitMinAspect {
		return 0, 0, 0, 0, false
	}
	w = int(math.Round(float64(height) * videoDedupPortraitAspect))
	return (width - w) / 2, 0, w, height, w >= 2
}

func computePerceptualFrameHashes(gray []byte, width, height int) (fullHash, centerHash, portraitHash string, err error) {
	full, ok := verticalDHashFromGrayRegion(gray, width, height, 0, 0, width, height)
	if !ok {
		return "", "", "", fmt.Errorf("invalid %dx%d grayscale frame with %d bytes", width, height, len(gray))
	}
	fullHash = formatDHashHex(full)
	if width >= 10 && height >= 10 {
		x, y, w, h, _ := centerCropSubRect(width, height, videoDedupCenterCropRatio)
		hash, _ := verticalDHashFromGrayRegion(gray, width, height, x, y, w, h)
		centerHash = formatDHashHex(hash)
	}
	if x, y, w, h, ok := portraitCropSubRect(width, height); ok && w >= 8 {
		hash, _ := verticalDHashFromGrayRegion(gray, width, height, x, y, w, h)
		portraitHash = formatDHashHex(hash)
	}
	return fullHash, centerHash, portraitHash, nil
}

type videoContentCropRect struct {
	X, Y, W, H, DisplayW, DisplayH int
	Applied                        bool
}

func cropRectFromPersisted(applied bool, x, y, w, h, displayW, displayH int) videoContentCropRect {
	return videoContentCropRect{X: x, Y: y, W: w, H: h, DisplayW: displayW, DisplayH: displayH, Applied: applied}
}

func loadPersistedVideoCropRect(ctx context.Context, videoID uint, size, modTimeNS int64) (videoContentCropRect, bool) {
	source := videoVerifyCropSource{videoID, size, modTimeNS}
	crop, ok := loadPersistedVideoCropMap(ctx, []videoVerifyCropSource{source})[source]
	return crop, ok
}

func loadPersistedVideoCropMap(ctx context.Context, sources []videoVerifyCropSource) map[videoVerifyCropSource]videoContentCropRect {
	crops := make(map[videoVerifyCropSource]videoContentCropRect)
	for batch := range slices.Chunk(sources, 256) {
		if ctx.Err() != nil {
			break
		}
		wanted := make(map[videoVerifyCropSource]struct{}, len(batch))
		ids := make([]uint, 0, len(batch))
		for _, source := range batch {
			wanted[source] = struct{}{}
			ids = append(ids, source.id)
		}
		for _, model := range []any{&models.VideoPerceptualHash{}, &models.VideoFrameHashSequence{}} {
			// Both tables share these columns. Do not load the frame hash BLOB.
			var rows []models.VideoPerceptualHash
			if err := database.DB.WithContext(ctx).Model(model).
				Select("video_id", "source_size", "source_mod_time_ns", "crop_applied", "crop_x", "crop_y", "crop_w", "crop_h", "crop_display_w", "crop_display_h").
				Where("video_id IN ? AND crop_detected = ?", ids, true).Find(&rows).Error; err != nil {
				continue
			}
			for _, row := range rows {
				source := videoVerifyCropSource{row.VideoID, row.SourceSize, row.SourceModTimeNS}
				if _, ok := wanted[source]; ok {
					crops[source] = cropRectFromPersisted(row.CropApplied, row.CropX, row.CropY, row.CropW, row.CropH, row.CropDisplayW, row.CropDisplayH)
					delete(wanted, source)
				}
			}
			if len(wanted) == 0 {
				break
			}
			ids = ids[:0]
			for source := range wanted {
				ids = append(ids, source.id)
			}
		}
	}
	return crops
}

func (r videoContentCropRect) contentAspect() float64 {
	if r.Applied && r.W > 0 && r.H > 0 {
		return float64(r.W) / float64(r.H)
	}
	if r.DisplayW > 0 && r.DisplayH > 0 {
		return float64(r.DisplayW) / float64(r.DisplayH)
	}
	return 0
}

func (r videoContentCropRect) ffmpegCropPrefix() string {
	if r.Applied && r.W > 0 && r.H > 0 {
		return fmt.Sprintf("crop=%d:%d:%d:%d,", r.W, r.H, r.X, r.Y)
	}
	return ""
}

func (r videoContentCropRect) ffmpegSARCropPrefix() string {
	if crop := r.ffmpegCropPrefix(); crop != "" {
		// FFmpeg autorotates before filters. Normalize to the same display canvas
		// used by the probe; scale is a no-op when the dimensions already match.
		return fmt.Sprintf("scale=%d:%d:flags=area,setsar=1,%s", r.DisplayW, r.DisplayH, crop)
	}
	return ""
}

func detectVideoContentCrop(ctx context.Context, path string, duration float64) (videoContentCropRect, bool) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	var crop videoContentCropRect
	ffprobe, err := findFFProbeBinary()
	if err != nil {
		return crop, false
	}
	cmd := exec.CommandContext(ctx, ffprobe, "-v", "error", "-show_streams", "-show_format", "-of", "json", path)
	hideSubprocessWindow(cmd)
	stdout := &boundedCapture{limit: mediaProbeMaxOutputBytes}
	cmd.Stdout = stdout
	if err := cmd.Run(); err != nil || stdout.overflow {
		return crop, false
	}
	probe, err := parseEditProbe(stdout.buf.Bytes())
	if err != nil {
		return crop, false
	}
	crop.DisplayW, crop.DisplayH = editDisplaySize(probe.Video)
	if duration <= 0 {
		duration = float64(probe.DurationMS) / 1000
	}
	if crop.DisplayW == 0 || crop.DisplayH == 0 || duration <= 0 {
		return crop, false
	}
	ffmpeg, err := findThumbnailFFmpeg()
	if err != nil {
		return crop, false
	}
	scale := min(1.0, 320.0/float64(max(crop.DisplayW, crop.DisplayH)))
	sw := max(64, int(math.Round(float64(crop.DisplayW)*scale/2))*2)
	sh := max(64, int(math.Round(float64(crop.DisplayH)*scale/2))*2)
	filter := fmt.Sprintf("scale=%d:%d:flags=area:out_range=full,setsar=1,format=yuv420p", sw, sh)
	observations := make([]editCropWindowObservation, 0, 5)
	samplesRead := 0
	for _, percent := range [...]int{12, 31, 50, 69, 88} {
		second := strconv.FormatFloat(duration*float64(percent)/100, 'f', 6, 64)
		sampleCmd := exec.CommandContext(ctx, ffmpeg, "-nostdin", "-hide_banner", "-v", "error", "-ss", second, "-i", path,
			"-map", fmt.Sprintf("0:%d", probe.Video.Index), "-an", "-sn", "-vf", filter,
			"-frames:v", "1", "-threads:v", "1", "-f", "rawvideo", "pipe:1")
		hideSubprocessWindow(sampleCmd)
		raw, err := sampleCmd.Output()
		if err != nil {
			if ctx.Err() != nil {
				return crop, false
			}
			continue
		}
		if len(raw) != sw*sh*3/2 {
			continue
		}
		samplesRead++
		if obs := editCropWindowObs(string(raw), sw, sh); obs != nil {
			observations = append(observations, *obs)
		}
	}
	// Resolve already maps outward onto the display canvas and enforces even edges.
	if status, rect := editCropResolve(observations, sw, sh, crop.DisplayW, crop.DisplayH); status == "detected" {
		crop.X, crop.Y, crop.W, crop.H, crop.Applied = rect.X, rect.Y, rect.Width, rect.Height, true
	}
	// A decoded dark frame can be uninformative without making the read fail.
	return crop, ctx.Err() == nil && samplesRead >= 4
}
