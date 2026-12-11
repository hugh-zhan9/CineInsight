package services

import (
	"bytes"
	"context"
	"crypto/sha256"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"io"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	explorationThumbnailBudget int64 = 128 << 20
	explorationThumbnailSlots        = 4
)

// Both media types share one bounded derivative cache and cold-generation limit.
// Original thumbnail caches and exploration history remain untouched.
type explorationThumbnailCache struct {
	mu         sync.Mutex
	indexed    bool
	sizes      map[string]int64
	totalBytes int64
	accessed   map[string]time.Time
	dir        string
	budget     int64
	slot       chan struct{}
}

// ResolveExplorationThumbnail adds small size tiers without changing old routes.
func (s *ThumbnailService) ResolveExplorationThumbnail(ctx context.Context, kind string, id uint, edge int, images *ImageThumbnailService) (*ThumbnailMedia, error) {
	attempt := func(ctx context.Context, admitted bool) (*ThumbnailMedia, error) {
		release, err := rLockLibraryPathsContext(ctx)
		if err != nil {
			return nil, err
		}
		defer release()
		return s.resolveExplorationThumbnailUnderPathRead(ctx, kind, id, edge, images, admitted)
	}
	if kind == "video" {
		return resolveBoundedPoster(ctx, s, true, attempt)
	}
	return attempt(ctx, false)
}
func (s *ThumbnailService) resolveExplorationThumbnailUnderPathRead(ctx context.Context, kind string, id uint, edge int, images *ImageThumbnailService, admitted bool) (*ThumbnailMedia, error) {
	if edge != 96 && edge != 256 || id == 0 {
		return nil, ErrExplorationInvalid
	}
	var sourcePath string
	var load func() (string, error)
	switch kind {
	case "video":
		video, err := s.videoService.GetVideo(id)
		if err != nil {
			return nil, err
		}
		sourcePath = video.Path
		load = func() (string, error) {
			media, err := s.resolveThumbnailUnderPathRead(ctx, id, admitted)
			if err != nil {
				return "", err
			}
			return media.Path, nil
		}
	case "image":
		if images == nil {
			return nil, ErrExplorationUnavailable
		}
		photo, err := loadImageForAsset(id)
		if err != nil {
			return nil, err
		}
		sourcePath = photo.Path
		load = func() (string, error) {
			media, err := images.ResolveImageThumbnail(ctx, id)
			if err != nil {
				return "", err
			}
			return media.Path, nil
		}
	default:
		return nil, ErrExplorationInvalid
	}
	before, err := os.Stat(sourcePath)
	if err != nil {
		return nil, err
	}
	if !before.Mode().IsRegular() {
		return nil, ErrExplorationUnavailable
	}
	s.explorationOnce.Do(func() {
		s.explorationCache = &explorationThumbnailCache{dir: filepath.Join(s.cacheDir, "exploration"), budget: explorationThumbnailBudget, slot: make(chan struct{}, explorationThumbnailSlots)}
	})
	key := fmt.Sprintf("%s:%d:%d:%d:%d", kind, id, before.Size(), before.ModTime().UnixNano(), edge)
	return s.explorationCache.resolve(ctx, key, edge, load, func() error {
		after, err := os.Stat(sourcePath)
		if err != nil {
			return err
		}
		if !os.SameFile(before, after) || !playbackProxyFingerprintOf(before).matches(playbackProxyFingerprintOf(after)) {
			return ErrBookmarkSourceChanged
		}
		return nil
	}, IsExternalOrRemotePath(sourcePath))
}

func (c *explorationThumbnailCache) resolve(ctx context.Context, key string, edge int, load func() (string, error), validate func() error, external bool) (*ThumbnailMedia, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	hash := sha256.Sum256([]byte(key))
	path := filepath.Join(c.dir, fmt.Sprintf("%x.jpg", hash))
	if stat, err := os.Stat(path); err == nil && stat.Mode().IsRegular() && stat.Size() > 0 {
		if !external {
			if err := validate(); err != nil {
				return nil, err
			}
		}
		c.touch(path)
		return &ThumbnailMedia{Path: path, ModTime: stat.ModTime()}, nil
	}
	c.mu.Lock()
	if c.slot == nil {
		c.slot = make(chan struct{}, explorationThumbnailSlots)
	}
	slot := c.slot
	c.mu.Unlock()
	select {
	case slot <- struct{}{}:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	defer func() { <-slot }()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if stat, err := os.Stat(path); err == nil && stat.Mode().IsRegular() && stat.Size() > 0 {
		if !external {
			if err := validate(); err != nil {
				return nil, err
			}
		}
		c.touch(path)
		return &ThumbnailMedia{Path: path, ModTime: stat.ModTime()}, nil
	}
	input, err := load()
	if err != nil {
		return nil, err
	}
	file, err := os.Open(input)
	if err != nil {
		return nil, err
	}
	data, err := io.ReadAll(io.LimitReader(file, 8<<20+1))
	_ = file.Close()
	if err != nil {
		return nil, err
	}
	if len(data) > 8<<20 {
		return nil, ErrExplorationUnavailable
	}
	config, _, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return nil, err
	}
	if config.Width < 1 || config.Height < 1 || config.Width > 4096 || config.Height > 4096 {
		return nil, ErrExplorationUnavailable
	}
	if err := os.MkdirAll(c.dir, 0700); err != nil {
		return nil, err
	}
	tmp, err := os.CreateTemp(c.dir, ".thumbnail-*")
	if err != nil {
		return nil, err
	}
	tmpPath := tmp.Name()
	defer os.Remove(tmpPath)
	if err := tmp.Close(); err != nil {
		return nil, err
	}
	if err := nativeFastImageThumbnail(ctx, input, tmpPath, edge); err != nil {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		decoded, _, err := image.Decode(bytes.NewReader(data))
		if err != nil {
			return nil, err
		}
		resized := resizeExplorationThumbnail(decoded, edge)
		var output bytes.Buffer
		if err := jpeg.Encode(&output, resized, &jpeg.Options{Quality: 80}); err != nil {
			return nil, err
		}
		if err := os.WriteFile(tmpPath, output.Bytes(), 0600); err != nil {
			return nil, err
		}
	}
	stat, err := os.Stat(tmpPath)
	if err != nil {
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if err := validate(); err != nil {
		return nil, err
	}
	// Eviction and publication share the lock so concurrent misses cannot spend the same room.
	c.mu.Lock()
	defer c.mu.Unlock()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if err := c.makeRoom(stat.Size()); err != nil {
		return nil, err
	}
	if err := os.Rename(tmpPath, path); err != nil {
		return nil, err
	}
	c.record(path, stat.Size(), stat.ModTime())
	return &ThumbnailMedia{Path: path, ModTime: stat.ModTime()}, nil
}

func (c *explorationThumbnailCache) touch(path string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.accessed == nil {
		c.accessed = make(map[string]time.Time)
	}
	c.accessed[path] = time.Now()
}

func (c *explorationThumbnailCache) ensureIndexedLocked() error {
	if c.indexed {
		return nil
	}
	entries, err := os.ReadDir(c.dir)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	sizes := make(map[string]int64)
	var total int64
	if c.accessed == nil {
		c.accessed = make(map[string]time.Time)
	}
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".jpg") {
			continue
		}
		info, err := entry.Info()
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return err
		}
		path := filepath.Join(c.dir, entry.Name())
		sizes[path] = info.Size()
		total += info.Size()
		if _, ok := c.accessed[path]; !ok {
			c.accessed[path] = info.ModTime()
		}
	}
	c.sizes, c.totalBytes, c.indexed = sizes, total, true
	return nil
}

// makeRoom and record run under c.mu with the rename between them.
func (c *explorationThumbnailCache) makeRoom(incoming int64) error {
	if incoming > c.budget {
		return ErrExplorationUnavailable
	}
	if err := c.ensureIndexedLocked(); err != nil {
		return err
	}
	if c.totalBytes+incoming <= c.budget && len(c.sizes)+1 <= 4096 {
		return nil
	}
	files := make([]string, 0, len(c.sizes))
	for path := range c.sizes {
		files = append(files, path)
	}
	sort.Slice(files, func(i, j int) bool { return c.accessed[files[i]].Before(c.accessed[files[j]]) })
	targetBytes := c.budget * 9 / 10
	for _, path := range files {
		if c.totalBytes+incoming <= targetBytes && len(c.sizes)+1 <= 4096 {
			break
		}
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return err
		}
		c.totalBytes -= c.sizes[path]
		delete(c.sizes, path)
		delete(c.accessed, path)
	}
	return nil
}

func (c *explorationThumbnailCache) record(path string, size int64, modTime time.Time) {
	c.totalBytes += size - c.sizes[path]
	c.sizes[path] = size
	c.accessed[path] = modTime
}

// Bilinear sampling bounds decoded output pixels, including large-DPR displays.
func resizeExplorationThumbnail(src image.Image, edge int) *image.RGBA {
	b := src.Bounds()
	ratio := math.Min(1, float64(edge)/float64(max(b.Dx(), b.Dy())))
	w, h := max(1, int(math.Round(float64(b.Dx())*ratio))), max(1, int(math.Round(float64(b.Dy())*ratio)))
	out := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			sx := math.Max(0, (float64(x)+.5)*float64(b.Dx())/float64(w)-.5)
			sy := math.Max(0, (float64(y)+.5)*float64(b.Dy())/float64(h)-.5)
			x0, y0 := int(sx), int(sy)
			dx, dy := sx-float64(x0), sy-float64(y0)
			coords := [4]image.Point{{x0, y0}, {min(x0+1, b.Dx()-1), y0}, {x0, min(y0+1, b.Dy()-1)}, {min(x0+1, b.Dx()-1), min(y0+1, b.Dy()-1)}}
			weights := [4]float64{(1 - dx) * (1 - dy), dx * (1 - dy), (1 - dx) * dy, dx * dy}
			var red, green, blue float64
			for i, p := range coords {
				r, g, bl, _ := src.At(b.Min.X+p.X, b.Min.Y+p.Y).RGBA()
				red += float64(r) * weights[i]
				green += float64(g) * weights[i]
				blue += float64(bl) * weights[i]
			}
			out.SetRGBA(x, y, color.RGBA{uint8(red / 257), uint8(green / 257), uint8(blue / 257), 255})
		}
	}
	return out
}
