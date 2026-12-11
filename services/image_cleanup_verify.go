package services

import (
	"container/list"
	"context"
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"image"
	"image/color"
	"io"
	"math"
	"os"
	"path/filepath"
	"strings"
)

type imageFullHashCacheKey struct {
	path            string
	size, modTimeNS int64
}

func (s *ImageCleanupService) imageCleanupFullHash(ctx context.Context, state imageCleanupFileState) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	key := imageFullHashCacheKey{state.image.Path, state.size, state.modTimeNS}
	s.mu.Lock()
	hash, cached := s.fullHashCache[key]
	s.mu.Unlock()
	if cached {
		return hash, nil
	}
	hash, err := imageCleanupFullHash(ctx, state)
	if err != nil {
		return "", err
	}
	s.mu.Lock()
	if s.fullHashCache == nil {
		s.fullHashCache = make(map[imageFullHashCacheKey]string)
	} else if len(s.fullHashCache) >= 16384 {
		clear(s.fullHashCache)
	}
	s.fullHashCache[key] = hash
	s.mu.Unlock()
	return hash, nil
}

// imageCleanupFullHash 只对采样命中的文件读完整内容，流式读取且可取消。
func imageCleanupFullHash(ctx context.Context, state imageCleanupFileState) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	f, err := os.Open(state.image.Path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	before, err := f.Stat()
	if err != nil {
		return "", err
	}
	if !imageCleanupFileUnchanged(state, before) {
		return "", fmt.Errorf("图片文件已变化")
	}
	hash := sha256.New()
	buffer := make([]byte, 64*1024)
	for {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		n, readErr := f.Read(buffer)
		if n > 0 {
			_, _ = hash.Write(buffer[:n])
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return "", readErr
		}
	}
	after, err := os.Stat(state.image.Path)
	if err != nil {
		return "", err
	}
	if !imageCleanupFileUnchanged(state, after) || !os.SameFile(before, after) {
		return "", fmt.Errorf("图片文件已变化")
	}
	return fmt.Sprintf("%x", hash.Sum(nil)), nil
}

func imageCleanupFileUnchanged(state imageCleanupFileState, info os.FileInfo) bool {
	return info.Mode().IsRegular() && info.Size() == state.size && info.ModTime().UnixNano() == state.modTimeNS
}

const (
	imageCleanupVerifySide       = 48
	imageCleanupVerifyPixels     = imageCleanupVerifySide * imageCleanupVerifySide
	imageCleanupVerifyFrameBytes = imageCleanupVerifyPixels * 3
	imageCleanupVerifyTileSide   = 6
)

type imageCleanupVisual struct {
	rgb      [imageCleanupVerifyFrameBytes]byte
	aspect   float64
	animated bool
}

type imageCleanupVisualReader func(context.Context, imageCleanupFileState) (*imageCleanupVisual, error)

// 解码、方向、HEIC/RAW 支持和缓存失效仍由图片缩略图服务负责。
func imageCleanupThumbnailReader(thumbnails imagePerceptualHashThumbnailResolver) imageCleanupVisualReader {
	return func(ctx context.Context, state imageCleanupFileState) (*imageCleanupVisual, error) {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if thumbnails == nil {
			return nil, fmt.Errorf("图片缩略图服务不可用")
		}
		before, err := os.Stat(state.image.Path)
		if err != nil {
			return nil, err
		}
		if !imageCleanupFileUnchanged(state, before) {
			return nil, fmt.Errorf("图片文件已变化")
		}
		animated, err := imageCleanupAnimated(ctx, state.image.Path)
		if err != nil {
			return nil, err
		}
		var decoded image.Image
		if !animated {
			resolve := thumbnails.ResolveImageThumbnail
			if resolver, ok := thumbnails.(imagePerceptualHashBackfillResolver); ok {
				resolve = resolver.ResolveImageThumbnailForBackfill
			}
			media, err := resolve(ctx, state.image.ID)
			if err != nil {
				return nil, err
			}
			if media == nil {
				return nil, fmt.Errorf("图片缩略图不可用")
			}
			f, err := os.Open(media.Path)
			if err != nil {
				return nil, err
			}
			defer f.Close()
			if decoded, _, err = image.Decode(f); err != nil {
				return nil, err
			}
		}
		after, err := os.Stat(state.image.Path)
		if err != nil {
			return nil, err
		}
		if !imageCleanupFileUnchanged(state, after) || !os.SameFile(before, after) {
			return nil, fmt.Errorf("图片文件已变化")
		}
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		if animated {
			return &imageCleanupVisual{animated: true}, nil
		}
		return imageCleanupVisualFromImage(decoded), nil
	}
}

type imageVerifyPairCacheKey struct {
	lowID, highID                      uint
	lowSize, lowMod, highSize, highMod int64
}

func (s *ImageCleanupService) verifyImagePair(ctx context.Context, visuals *imageCleanupVisualCache, a, b imageCleanupFileState) bool {
	key := imageVerifyPairCacheKey{a.image.ID, b.image.ID, a.size, a.modTimeNS, b.size, b.modTimeNS}
	if a.image.ID > b.image.ID {
		key = imageVerifyPairCacheKey{b.image.ID, a.image.ID, b.size, b.modTimeNS, a.size, a.modTimeNS}
	}
	s.mu.Lock()
	matched, cached := s.verifyPairCache[key]
	s.mu.Unlock()
	if cached {
		return matched
	}
	matched = visuals.matches(ctx, a, b)
	_, leftFailed := visuals.failed[a.image.ID]
	_, rightFailed := visuals.failed[b.image.ID]
	if !leftFailed && !rightFailed && ctx.Err() == nil {
		s.mu.Lock()
		if s.verifyPairCache == nil {
			s.verifyPairCache = make(map[imageVerifyPairCacheKey]bool)
		} else if len(s.verifyPairCache) >= 32768 {
			clear(s.verifyPairCache)
		}
		s.verifyPairCache[key] = matched
		s.mu.Unlock()
	}
	return matched
}

func imageCleanupVisualFromImage(img image.Image) *imageCleanupVisual {
	bounds := img.Bounds()
	if bounds.Empty() {
		return nil
	}
	visual := &imageCleanupVisual{aspect: float64(bounds.Dx()) / float64(bounds.Dy())}
	// JPEG 缩略图解码出来几乎都是 *image.YCbCr：直接按平面取样，换算仍走
	// color.YCbCr.RGBA()，与经 img.At 的通用路径逐字节相同，只省掉接口调用与装箱。
	pixel := func(px, py int) (uint32, uint32, uint32) {
		r, g, b, _ := img.At(px, py).RGBA()
		return r, g, b
	}
	if planes, ok := img.(*image.YCbCr); ok {
		pixel = func(px, py int) (uint32, uint32, uint32) {
			yi, ci := planes.YOffset(px, py), planes.COffset(px, py)
			r, g, b, _ := color.YCbCr{Y: planes.Y[yi], Cb: planes.Cb[ci], Cr: planes.Cr[ci]}.RGBA()
			return r, g, b
		}
	}
	for y := 0; y < imageCleanupVerifySide; y++ {
		for x := 0; x < imageCleanupVerifySide; x++ {
			x0, y0 := bounds.Min.X+x*bounds.Dx()/imageCleanupVerifySide, bounds.Min.Y+y*bounds.Dy()/imageCleanupVerifySide
			x1 := max(x0+1, bounds.Min.X+(x+1)*bounds.Dx()/imageCleanupVerifySide)
			y1 := max(y0+1, bounds.Min.Y+(y+1)*bounds.Dy()/imageCleanupVerifySide)
			var red, green, blue, count uint64
			for py := y0; py < y1; py++ {
				for px := x0; px < x1; px++ {
					r, g, b := pixel(px, py)
					red += uint64(r)
					green += uint64(g)
					blue += uint64(b)
					count++
				}
			}
			offset := (y*imageCleanupVerifySide + x) * 3
			visual.rgb[offset] = byte(red / count >> 8)
			visual.rgb[offset+1] = byte(green / count >> 8)
			visual.rgb[offset+2] = byte(blue / count >> 8)
		}
	}
	return visual
}

func imageCleanupVisualsMatch(a, b *imageCleanupVisual) bool {
	if a == nil || b == nil || a.animated || b.animated || a.aspect <= 0 || b.aspect <= 0 {
		return false
	}
	if math.Abs(a.aspect-b.aspect)/math.Max(a.aspect, b.aspect) > 0.02 {
		return false
	}
	// 只补偿轻微的全局亮度或色温偏移。
	var sumR, sumG, sumB, rawDifference float64
	for i := 0; i < imageCleanupVerifyFrameBytes; i += 3 {
		dr := float64(b.rgb[i]) - float64(a.rgb[i])
		dg := float64(b.rgb[i+1]) - float64(a.rgb[i+1])
		db := float64(b.rgb[i+2]) - float64(a.rgb[i+2])
		sumR += dr
		sumG += dg
		sumB += db
		rawDifference += math.Abs(dr) + math.Abs(dg) + math.Abs(db)
	}
	biasR, biasG, biasB := sumR/imageCleanupVerifyPixels, sumG/imageCleanupVerifyPixels, sumB/imageCleanupVerifyPixels
	absR, absG, absB := math.Abs(biasR), math.Abs(biasG), math.Abs(biasB)
	rawMAE := rawDifference / imageCleanupVerifyFrameBytes
	if max(absR, absG, absB) > 24 || (absR+absG+absB)/3 > 16 || rawMAE > 16 {
		return false
	}

	const tilesPerRow = imageCleanupVerifySide / imageCleanupVerifyTileSide
	const tilePixels = imageCleanupVerifyTileSide * imageCleanupVerifyTileSide
	var total clipStructureStats
	var tiles [tilesPerRow * tilesPerRow]struct {
		structure clipStructureStats
		residual  float64
	}
	var residual float64
	outliers := 0
	for pixel := range imageCleanupVerifyPixels {
		i := pixel * 3
		ar, ag, ab := float64(a.rgb[i]), float64(a.rgb[i+1]), float64(a.rgb[i+2])
		br, bg, bb := float64(b.rgb[i]), float64(b.rgb[i+1]), float64(b.rgb[i+2])
		resR := math.Abs(br - ar - biasR)
		resG := math.Abs(bg - ag - biasG)
		resB := math.Abs(bb - ab - biasB)
		if max(resR, resG, resB) > 28 {
			outliers++
		}
		pixelResidual := resR + resG + resB
		residual += pixelResidual
		tileY := pixel / imageCleanupVerifySide / imageCleanupVerifyTileSide
		tileX := pixel % imageCleanupVerifySide / imageCleanupVerifyTileSide
		tile := &tiles[tileY*tilesPerRow+tileX]
		tile.residual += pixelResidual
		leftY, rightY := (77*ar+150*ag+29*ab)/256, (77*br+150*bg+29*bb)/256
		total.add(leftY, rightY)
		tile.structure.add(leftY, rightY)
	}
	resMAE := residual / imageCleanupVerifyFrameBytes
	if resMAE > 7 || outliers*40 > imageCleanupVerifyPixels || total.correlation() < 0.95 {
		return false
	}

	badTiles, informative, matched := 0, 0, 0
	for _, tile := range tiles {
		tileResMAE := tile.residual / (tilePixels * 3)
		if tileResMAE > 22 {
			return false
		}
		if tileResMAE > 14 {
			badTiles++
		}
		if tile.structure.varianceLeft() < 9 && tile.structure.varianceRight() < 9 {
			continue
		}
		informative++
		if tile.structure.correlation() >= 0.85 {
			matched++
		}
	}
	return badTiles <= 2 && informative >= 8 && matched*20 >= informative*19
}

// 只读容器控制块，不解码第二条图片管线。APNG 的 acTL 必须早于 IDAT；
// WebP 扩展头 VP8X 的 0x02 表示动画。依据 PNG 3 / WebP RIFF 规范。
func imageCleanupAnimated(ctx context.Context, path string) (bool, error) {
	if err := ctx.Err(); err != nil {
		return false, err
	}
	f, err := os.Open(path)
	if err != nil {
		return false, err
	}
	defer f.Close()
	var header [12]byte
	if _, err := io.ReadFull(f, header[:]); err != nil {
		return false, err
	}
	if string(header[:6]) == "GIF87a" || string(header[:6]) == "GIF89a" {
		return true, nil
	}
	if string(header[:8]) == "\x89PNG\r\n\x1a\n" {
		if _, err := f.Seek(8, io.SeekStart); err != nil {
			return false, err
		}
		for {
			if err := ctx.Err(); err != nil {
				return false, err
			}
			var chunk [8]byte
			if _, err := io.ReadFull(f, chunk[:]); err != nil {
				return false, err
			}
			switch string(chunk[4:]) {
			case "acTL":
				return true, nil
			case "IDAT", "IEND":
				return false, nil
			}
			// 跳过内容与 CRC，元数据再大也不把它加载到内存。
			if _, err := f.Seek(int64(binary.BigEndian.Uint32(chunk[:4]))+4, io.SeekCurrent); err != nil {
				return false, err
			}
		}
	}
	if string(header[:4]) == "RIFF" && string(header[8:]) == "WEBP" {
		var chunk [9]byte
		if _, err := io.ReadFull(f, chunk[:]); err != nil {
			return false, err
		}
		return (string(chunk[:4]) == "VP8X" && chunk[8]&0x02 != 0) || string(chunk[:4]) == "ANIM" || string(chunk[:4]) == "ANMF", nil
	}
	return false, nil
}

// imageCleanupVisualCacheCapacity 是每轮在内存里保留的画面证据上限（48×48 RGB 约 6.75 KiB 一张，
// 4096 张约 27 MiB）。容量只决定被挤出后要不要重读，不影响判定。
const imageCleanupVisualCacheCapacity = 4096

// 每轮最多缓存 capacity 张 48×48 RGB 证据（LRU）；错误只记 ID，避免坏文件被重复解码。
type imageCleanupVisualCache struct {
	read     imageCleanupVisualReader
	capacity int
	items    map[uint]*list.Element
	order    *list.List
	failed   map[uint]struct{}
	// prefetchReads 为真时，复核期间按卷有界并行预取（见 imageCleanupVisualPrefetch）；
	// prefetch 是复核进行中的预取器，未命中时先取它已成功读到的结果。
	prefetchReads bool
	prefetch      *imageCleanupVisualPrefetch
}

type imageCleanupCachedVisual struct {
	id     uint
	visual *imageCleanupVisual
}

func newImageCleanupVisualCache(read imageCleanupVisualReader) *imageCleanupVisualCache {
	return &imageCleanupVisualCache{read: read, capacity: imageCleanupVisualCacheCapacity, items: make(map[uint]*list.Element), order: list.New(), failed: make(map[uint]struct{})}
}

func (c *imageCleanupVisualCache) get(ctx context.Context, state imageCleanupFileState) *imageCleanupVisual {
	id := state.image.ID
	if _, failed := c.failed[id]; failed {
		return nil
	}
	if cached := c.items[id]; cached != nil {
		c.order.MoveToFront(cached)
		return cached.Value.(imageCleanupCachedVisual).visual
	}
	visual, prefetched := c.prefetch.take(ctx, id)
	var err error
	if !prefetched {
		visual, err = c.read(ctx, state)
	}
	if err != nil || visual == nil {
		if ctx.Err() == nil {
			c.failed[id] = struct{}{}
		}
		return nil
	}
	c.items[id] = c.order.PushFront(imageCleanupCachedVisual{id, visual})
	if c.order.Len() > c.capacity {
		oldest := c.order.Back()
		delete(c.items, oldest.Value.(imageCleanupCachedVisual).id)
		c.order.Remove(oldest)
	}
	return visual
}

func (c *imageCleanupVisualCache) matches(ctx context.Context, a, b imageCleanupFileState) bool {
	// 缩略图只含首帧，不能据此判整个 GIF 的内容重复。
	if imageCleanupFirstFrameOnly(a) || imageCleanupFirstFrameOnly(b) {
		return false
	}
	left := c.get(ctx, a)
	if left == nil {
		return false
	}
	return imageCleanupVisualsMatch(left, c.get(ctx, b))
}

// imageCleanupFirstFrameOnly 报告这张图的缩略图是否只代表首帧（GIF），不能拿来判近似重复。
func imageCleanupFirstFrameOnly(state imageCleanupFileState) bool {
	return strings.EqualFold(state.image.Format, "gif") || strings.EqualFold(filepath.Ext(state.image.Path), ".gif")
}
