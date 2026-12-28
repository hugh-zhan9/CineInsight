//go:build windows

package services

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Use only our own fixtures, never empty the user's recycle bin.
func TestWindowsRecycleRoundTrip(t *testing.T) {
	dir := t.TempDir()
	for _, name := range []string{"测试 影片 & (1).mp4", "照片 #1.jpg"} {
		path := filepath.Join(dir, name)
		data := []byte("CineInsight recycle fixture " + name)
		if err := os.WriteFile(path, data, 0600); err != nil {
			t.Fatal(err)
		}
		before, err := os.Stat(path)
		if err != nil {
			t.Fatal(err)
		}
		trashed, err := moveToSystemTrash(path)
		if err != nil {
			t.Fatalf("recycle: %v", err)
		}
		if !isTrashPath(trashed) || !isWindowsRecyclePath(trashed) {
			t.Fatalf("unexpected return path %q", trashed)
		}
		if _, err := os.Lstat(path); !errors.Is(err, os.ErrNotExist) {
			t.Fatalf("original still present: %v", err)
		}
		got, err := os.ReadFile(trashed)
		if err != nil || !bytes.Equal(got, data) {
			t.Fatalf("recycled content: %v", err)
		}
		if err := NewTrashService().RestoreFromTrashVerified(trashed, path, trashFileIDOf(before)); err != nil {
			t.Fatalf("restore: %v", err)
		}
		if got, err = os.ReadFile(path); err != nil || !bytes.Equal(got, data) {
			t.Fatalf("restored content: %v", err)
		}
	}
	if entries, err := os.ReadDir(dir); err != nil || len(entries) != 2 {
		t.Fatalf("temporary links left behind: %v %v", entries, err)
	}
}
func TestWindowsRecycleRefusesUnsafeTargets(t *testing.T) {
	for _, p := range []string{`relative.mp4`, `\\server\share\file.mp4`, `C:\folder\sample.mp4:stream`} {
		if _, err := moveToSystemTrash(p); !errors.Is(err, ErrTrashUnsupportedVolume) {
			t.Errorf("unsupported path %q: %v", p, err)
		}
	}
	dir := t.TempDir()
	if _, err := moveToSystemTrash(dir); !errors.Is(err, ErrTrashOriginalNotRegular) {
		t.Fatalf("directory: %v", err)
	}
	if _, err := moveToSystemTrash(filepath.Join(dir, "absent.jpg")); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("missing: %v", err)
	}
	if !isTrashDir(`C:\$RECYCLE.BIN`) || isTrashDir(`C:\Recycle Bin`) || isTrashDir(`C:\media\$Recycle.Bin`) {
		t.Fatal("wrong scan exclusions")
	}
}

func TestWindowsRecycleRollback(t *testing.T) {
	for _, collision := range []bool{false, true} {
		dir := t.TempDir()
		path := filepath.Join(dir, "original.mp4")
		if err := os.WriteFile(path, []byte("original"), 0600); err != nil {
			t.Fatal(err)
		}
		_, err := recycleWindowsFile(path, func(*uint16, func() bool) error {
			// Simulate a shell that unlinks instead of recycling this disposable fixture.
			if err := os.Remove(path); err != nil {
				t.Fatal(err)
			}
			if collision {
				if err := os.WriteFile(path, []byte("occupant"), 0600); err != nil {
					t.Fatal(err)
				}
			}
			return nil
		})
		if err == nil || errors.Is(err, errTrashLocationUnknown) {
			t.Fatalf("unexpected success or indeterminate move: %v", err)
		}
		links, _ := filepath.Glob(filepath.Join(dir, ".cineinsight-*.tmp"))
		got, readErr := os.ReadFile(path)
		if readErr != nil {
			t.Fatal(readErr)
		}
		if !collision {
			if string(got) != "original" || len(links) != 0 {
				t.Fatalf("rollback: %q %v", got, links)
			}
		} else {
			if string(got) != "occupant" || len(links) != 1 || !strings.Contains(err.Error(), filepath.Base(links[0])) {
				t.Fatalf("collision: %q %v %v", got, links, err)
			}
			if data, err := os.ReadFile(links[0]); err != nil || string(data) != "original" {
				t.Fatal("lost original")
			}
		}
	}
}

func TestWindowsRecycleConflictingRestore(t *testing.T) {
	dir := t.TempDir()
	original, trashed := filepath.Join(dir, "file.jpg"), filepath.Join(dir, "trashed.jpg")
	for _, path := range []string{original, trashed} {
		if err := os.WriteFile(path, []byte("same"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	current, err := os.Stat(original)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(trashed, current.ModTime(), current.ModTime()); err != nil {
		t.Fatal(err)
	}
	if err := checkPutBackIdentity(trashFileIDOf(current), current, trashed); !errors.Is(err, ErrTrashPathOccupied) {
		t.Fatalf("distinct matching file: %v", err)
	}
}

func TestWindowsRecycleSourceReplaced(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "before.jpg")
	if err := os.WriteFile(path, []byte("old"), 0600); err != nil {
		t.Fatal(err)
	}
	_, err := recycleWindowsFile(path, func(_ *uint16, unchanged func() bool) error {
		if err := os.Rename(path, filepath.Join(dir, "other.jpg")); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte("new"), 0600); err != nil {
			t.Fatal(err)
		}
		if unchanged() {
			t.Fatal("replacement was accepted as original")
		}
		return ErrTrashIdentityMismatch
	})
	if err == nil || errors.Is(err, errTrashLocationUnknown) {
		t.Fatalf("replacement should fail: %v", err)
	}
	if got, err := os.ReadFile(path); err != nil || string(got) != "new" {
		t.Fatal("replacement changed")
	}
	if len(defaultTrashLookupDirs(path)) != 0 {
		t.Fatal("must not guess a Windows recycle path by size and time")
	}
}
