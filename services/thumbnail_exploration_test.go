package services

import (
	"context"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func explorationJPEG(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "original.jpg")
	picture := image.NewRGBA(image.Rect(0, 0, 640, 360))
	for y := 0; y < 360; y++ {
		for x := 0; x < 640; x++ {
			picture.SetRGBA(x, y, color.RGBA{uint8(x % 255), uint8(y % 255), 127, 255})
		}
	}
	file, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := jpeg.Encode(file, picture, nil); err != nil {
		t.Fatal(err)
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestExplorationThumbnailDimensionsReuseAndBudget(t *testing.T) {
	input := explorationJPEG(t)
	c := &explorationThumbnailCache{dir: t.TempDir(), budget: 128 << 20, slot: make(chan struct{}, 1)}
	calls := 0
	load := func() (string, error) { calls++; return input, nil }
	validate := func() error { return nil }
	first, err := c.resolve(context.Background(), "first", 96, load, validate, false)
	if err != nil {
		t.Fatal(err)
	}
	file, err := os.Open(first.Path)
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := jpeg.DecodeConfig(file)
	file.Close()
	if err != nil || cfg.Width != 96 || cfg.Height != 54 {
		t.Fatalf("small tier %+v %v", cfg, err)
	}
	if _, err := c.resolve(context.Background(), "first", 96, load, validate, false); err != nil || calls != 1 {
		t.Fatal("hot cache decoded again", err)
	}
	stat, _ := os.Stat(first.Path)
	c.budget = stat.Size() + 10
	second, err := c.resolve(context.Background(), "second", 96, load, validate, false)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(first.Path); !os.IsNotExist(err) {
		t.Fatal("LRU budget not enforced")
	}
	secondStat, err := os.Stat(second.Path)
	if err != nil {
		t.Fatal(err)
	}
	if len(c.sizes) != 1 || c.sizes[second.Path] != secondStat.Size() || c.totalBytes != secondStat.Size() {
		t.Fatalf("committed size not accounted for: sizes=%v total=%d", c.sizes, c.totalBytes)
	}
	if _, err := os.Stat(input); err != nil {
		t.Fatal("source cache deleted")
	}
	large := resizeExplorationThumbnail(image.NewRGBA(image.Rect(0, 0, 500, 1000)), 256)
	if large.Bounds().Dx() != 128 || large.Bounds().Dy() != 256 {
		t.Fatal("portrait tier distorted")
	}
}

func TestExplorationThumbnailCancellationAndChangedSource(t *testing.T) {
	input := explorationJPEG(t)
	c := &explorationThumbnailCache{dir: t.TempDir(), budget: 128 << 20, slot: make(chan struct{}, 1)}
	c.slot <- struct{}{}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	called := false
	if _, err := c.resolve(ctx, "cancel", 96, func() (string, error) { called = true; return input, nil }, func() error { return nil }, false); !errors.Is(err, context.Canceled) || called {
		t.Fatal("cancelled work started", err)
	}
	<-c.slot
	if _, err := c.resolve(context.Background(), "changed", 96, func() (string, error) { return input, nil }, func() error { return ErrBookmarkSourceChanged }, true); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatal(err)
	}
	entries, _ := os.ReadDir(c.dir)
	if len(entries) != 0 {
		t.Fatal("changed source cached")
	}
	// Waiting for the one cold slot is cancellable, unlike an unbounded decoder queue.
	c.slot <- struct{}{}
	ctx, cancel = context.WithTimeout(context.Background(), 20*time.Millisecond)
	defer cancel()
	if _, err := c.resolve(ctx, "wait", 96, func() (string, error) { called = true; return input, nil }, func() error { return nil }, false); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatal(err)
	}
	<-c.slot
}

func TestExplorationThumbnailHotAccessDoesNotInvalidateInflightRead(t *testing.T) {
	input := explorationJPEG(t)
	c := &explorationThumbnailCache{dir: t.TempDir(), budget: 128 << 20, slot: make(chan struct{}, 1)}
	load := func() (string, error) { return input, nil }
	validate := func() error { return nil }
	first, err := c.resolve(context.Background(), "shared", 96, load, validate, false)
	if err != nil {
		t.Fatal(err)
	}
	past := time.Unix(1600000000, 0)
	if err := os.Chtimes(first.Path, past, past); err != nil {
		t.Fatal(err)
	}
	source, err := os.Open(input)
	if err != nil {
		t.Fatal(err)
	}
	defer source.Close()
	sourceInfo, _ := source.Stat()
	delivery, err := os.Open(first.Path)
	if err != nil {
		t.Fatal(err)
	}
	defer delivery.Close()
	deliveryInfo, _ := delivery.Stat()
	reader := &explorationAssetReader{reader: delivery, ctx: context.Background(), source: source, sourcePath: input, sourceInfo: sourceInfo, delivery: delivery, deliveryInfo: deliveryInfo}
	changed := func() error { return ErrBookmarkSourceChanged }
	if _, err := c.resolve(context.Background(), "shared", 96, load, changed, false); !errors.Is(err, ErrBookmarkSourceChanged) {
		t.Fatalf("local hit must still validate: %v", err)
	}
	if _, err := c.resolve(context.Background(), "shared", 96, load, changed, true); err != nil {
		t.Fatalf("external hit must skip the second source stat: %v", err)
	}
	if _, err := reader.Read(make([]byte, 10)); err != nil {
		t.Fatal("hot access changed content identity", err)
	}
}

func TestExplorationThumbnailIndexesOnceAndEvictsToTarget(t *testing.T) {
	c := &explorationThumbnailCache{dir: t.TempDir(), budget: 100}
	touched := filepath.Join(c.dir, "touched.jpg")
	removed := filepath.Join(c.dir, "removed.jpg")
	newest := filepath.Join(c.dir, "newest.jpg")
	for i, path := range []string{touched, removed, newest} {
		size := 20
		if path == newest {
			size = 40
		}
		if err := os.WriteFile(path, make([]byte, size), 0600); err != nil {
			t.Fatal(err)
		}
		mtime := time.Unix(1600000000+int64(i), 0)
		if err := os.Chtimes(path, mtime, mtime); err != nil {
			t.Fatal(err)
		}
	}
	c.touch(touched) // A hot hit before the first miss takes precedence over mtime.
	c.mu.Lock()
	defer c.mu.Unlock()
	if err := c.makeRoom(10); err != nil {
		t.Fatal(err)
	}
	if !c.indexed || c.totalBytes != 80 || len(c.sizes) != 3 {
		t.Fatalf("incorrect initial index: sizes=%v total=%d", c.sizes, c.totalBytes)
	}
	if err := os.Remove(removed); err != nil {
		t.Fatal(err)
	}
	if err := c.makeRoom(10); err != nil || c.totalBytes != 80 || len(c.sizes) != 3 {
		t.Fatalf("under-budget miss refreshed the index: sizes=%v total=%d err=%v", c.sizes, c.totalBytes, err)
	}
	if err := c.makeRoom(40); err != nil {
		t.Fatal(err)
	}
	if c.totalBytes != 20 || len(c.sizes) != 1 || c.sizes[touched] != 20 || len(c.accessed) != 1 {
		t.Fatalf("eviction did not deduct missing files and trim to target: sizes=%v total=%d accessed=%v", c.sizes, c.totalBytes, c.accessed)
	}
	if _, err := os.Stat(newest); !os.IsNotExist(err) {
		t.Fatalf("eviction stopped at the hard budget instead of the target: %v", err)
	}
}

func TestExplorationThumbnailConcurrentMissesShareBudget(t *testing.T) {
	input := explorationJPEG(t)
	c := &explorationThumbnailCache{dir: t.TempDir(), budget: explorationThumbnailBudget}
	validate := func() error { return nil }
	first, err := c.resolve(context.Background(), "first", 96, func() (string, error) { return input, nil }, validate, false)
	if err != nil {
		t.Fatal(err)
	}
	c.budget = c.sizes[first.Path] + 10
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	started := make(chan struct{}, 4)
	release := make(chan struct{})
	results := make(chan error, 4)
	for i := range 4 {
		go func() {
			_, err := c.resolve(ctx, fmt.Sprint(i), 96, func() (string, error) {
				started <- struct{}{}
				select {
				case <-release:
					return input, nil
				case <-ctx.Done():
					return "", ctx.Err()
				}
			}, validate, false)
			results <- err
		}()
	}
	for range 4 {
		select {
		case <-started:
		case <-ctx.Done():
			t.Fatal("four cold generations were not admitted")
		}
	}
	close(release)
	for range 4 {
		if err := <-results; err != nil {
			t.Fatal(err)
		}
	}
	entries, err := os.ReadDir(c.dir)
	if err != nil || len(entries) != 1 || len(c.sizes) != 1 || c.totalBytes > c.budget {
		t.Fatalf("concurrent commits exceeded budget: entries=%v sizes=%v total=%d err=%v", entries, c.sizes, c.totalBytes, err)
	}
}
