package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestHotAssetByteCacheServesFromMemoryAndEvictsLRU(t *testing.T) {
	dir := t.TempDir()
	filePath := filepath.Join(dir, "thumb.jpg")
	if err := os.WriteFile(filePath, []byte("jpeg-bytes-v1"), 0644); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(filePath)
	if err != nil {
		t.Fatal(err)
	}

	cache := newHotAssetByteCache(32)
	rec1 := httptest.NewRecorder()
	req1 := httptest.NewRequest(http.MethodGet, "/preview/thumbnail/1", nil)
	if err := cache.serveFile(rec1, req1, filePath, "thumb.jpg", info.ModTime(), "image/jpeg", "private, max-age=300"); err != nil {
		t.Fatalf("first serve failed: %v", err)
	}
	if rec1.Body.String() != "jpeg-bytes-v1" {
		t.Fatalf("unexpected first body: %q", rec1.Body.String())
	}

	// Remove backing file to prove second request hits memory directly.
	if err := os.Remove(filePath); err != nil {
		t.Fatal(err)
	}
	rec2 := httptest.NewRecorder()
	req2 := httptest.NewRequest(http.MethodGet, "/preview/thumbnail/1", nil)
	if err := cache.serveFile(rec2, req2, filePath, "thumb.jpg", info.ModTime(), "image/jpeg", "private, max-age=300"); err != nil {
		t.Fatalf("cached serve failed: %v", err)
	}
	if rec2.Body.String() != "jpeg-bytes-v1" {
		t.Fatalf("unexpected cached body: %q", rec2.Body.String())
	}

	// ModTime change misses cache cleanly.
	if _, ok := cache.Get(filePath, info.ModTime().Add(time.Second)); ok {
		t.Fatalf("stale modTime should miss cache")
	}

	// Evict via larger entry exceeding 32-byte budget.
	cache.Put("/other.jpg", time.Now(), []byte("12345678901234567890123456"))
	if _, ok := cache.Get(filePath, info.ModTime()); ok {
		t.Fatalf("old entry should have been evicted by LRU budget")
	}
}

func TestHotAssetByteCacheCustomEntryLimit(t *testing.T) {
	cache := newHotAssetByteCacheWithLimit(20, 12)
	dir := t.TempDir()
	modTime := time.Now()
	serve := func(name, contents string) string {
		t.Helper()
		path := filepath.Join(dir, name)
		if err := os.WriteFile(path, []byte(contents), 0600); err != nil {
			t.Fatal(err)
		}
		rec := httptest.NewRecorder()
		if err := cache.serveFile(rec, httptest.NewRequest(http.MethodGet, "/", nil), path, name, modTime, "image/png", ""); err != nil {
			t.Fatal(err)
		}
		if rec.Code != http.StatusOK || rec.Body.String() != contents {
			t.Fatalf("serve %s: status=%d body=%q", name, rec.Code, rec.Body.String())
		}
		return path
	}
	first := serve("first.png", "012345678901")
	if data, ok := cache.Get(first, modTime); !ok || string(data) != "012345678901" {
		t.Fatal("entry at limit did not hit")
	}
	oversized := serve("oversized.png", "0123456789012")
	if _, ok := cache.Get(oversized, modTime); ok {
		t.Fatal("oversized entry was cached")
	}
	second := serve("second.png", "abcdefghijkl")
	if _, ok := cache.Get(first, modTime); ok {
		t.Fatal("old entry survived total byte limit")
	}
	if _, ok := cache.Get(second, modTime); !ok {
		t.Fatal("new entry was not retained")
	}
}
