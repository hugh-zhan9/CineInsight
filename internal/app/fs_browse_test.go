package app

import (
	"reflect"
	"testing"
)

func TestNormalizeWindowsDriveBrowsePath(t *testing.T) {
	cases := map[string]string{
		"d:":             `D:\`,
		"D:":             `D:\`,
		" c: ":           `C:\`,
		"e:/":            `E:\`,
		`f:\`:            `F:\`,
		`D:\Media\Films`: `D:\Media\Films`,
		`/media/movies`:  `/media/movies`,
		"":               "",
	}
	for in, want := range cases {
		if got := normalizeWindowsDriveBrowsePath(in); got != want {
			t.Errorf("normalizeWindowsDriveBrowsePath(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestParseLogicalDrivesMask(t *testing.T) {
	// Bits 2 (C), 3 (D), 25 (Z)
	mask := uint32((1 << 2) | (1 << 3) | (1 << 25))
	got := parseLogicalDrivesMask(mask)
	want := []string{`C:\`, `D:\`, `Z:\`}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("parseLogicalDrivesMask(0x%x) = %#v, want %#v", mask, got, want)
	}
	if empty := parseLogicalDrivesMask(0); len(empty) != 0 {
		t.Fatalf("parseLogicalDrivesMask(0) = %#v, want empty", empty)
	}
}

func TestShouldSkipDesktopBrowseEntry(t *testing.T) {
	if !shouldSkipDesktopBrowseEntry(".ssh", false) || !shouldSkipDesktopBrowseEntry(".git", true) {
		t.Fatal("expected dot-prefixed entries to be skipped on all platforms")
	}
	if !shouldSkipDesktopBrowseEntry("$RECYCLE.BIN", true) {
		t.Fatal("expected $RECYCLE.BIN to be skipped on Windows")
	}
	if !shouldSkipDesktopBrowseEntry("System Volume Information", true) {
		t.Fatal("expected System Volume Information to be skipped on Windows")
	}
	if shouldSkipDesktopBrowseEntry("Movies", true) {
		t.Fatal("did not expect Movies to be skipped on Windows")
	}
}
