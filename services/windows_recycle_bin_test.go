package services

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"testing"
	"time"
	"unicode/utf16"
)

func buildTestRecycleInfoV2(fileSize int64, deletedFT uint64, origPath string) []byte {
	units := append(utf16.Encode([]rune(origPath)), 0)
	buf := make([]byte, 28+len(units)*2)
	binary.LittleEndian.PutUint64(buf[0:8], 2)
	binary.LittleEndian.PutUint64(buf[8:16], uint64(fileSize))
	binary.LittleEndian.PutUint64(buf[16:24], deletedFT)
	binary.LittleEndian.PutUint32(buf[24:28], uint32(len(units)))
	for i, u := range units {
		binary.LittleEndian.PutUint16(buf[28+i*2:28+i*2+2], u)
	}
	return buf
}

func buildTestRecycleInfoV1(fileSize int64, deletedFT uint64, origPath string) []byte {
	units := append(utf16.Encode([]rune(origPath)), 0)
	buf := make([]byte, 24+520)
	binary.LittleEndian.PutUint64(buf[0:8], 1)
	binary.LittleEndian.PutUint64(buf[8:16], uint64(fileSize))
	binary.LittleEndian.PutUint64(buf[16:24], deletedFT)
	for i, u := range units {
		if i >= 260 {
			break
		}
		binary.LittleEndian.PutUint16(buf[24+i*2:24+i*2+2], u)
	}
	return buf
}

func TestParseWindowsRecycleInfoV2AndV1(t *testing.T) {
	orig := `D:\电影\我的 影片 2026.mkv`
	ft := timeToWindowsFileTime(time.Date(2026, 12, 28, 12, 0, 0, 0, time.UTC))

	v2 := buildTestRecycleInfoV2(123456789, ft, orig)
	got, err := parseWindowsRecycleInfo(v2)
	if err != nil {
		t.Fatalf("parse v2 failed: %v", err)
	}
	if got.Version != 2 || got.FileSize != 123456789 || got.DeletedFileTime != ft || got.OriginalPath != orig {
		t.Fatalf("unexpected v2 meta: %+v", got)
	}

	v1 := buildTestRecycleInfoV1(4096, ft, orig)
	gotV1, err := parseWindowsRecycleInfo(v1)
	if err != nil {
		t.Fatalf("parse v1 failed: %v", err)
	}
	if gotV1.Version != 1 || gotV1.FileSize != 4096 || gotV1.OriginalPath != orig {
		t.Fatalf("unexpected v1 meta: %+v", gotV1)
	}

	if _, err := parseWindowsRecycleInfo([]byte{1, 2, 3}); err == nil {
		t.Fatal("expected error for truncated header")
	}
	badVer := make([]byte, 32)
	binary.LittleEndian.PutUint64(badVer[0:8], 99)
	if _, err := parseWindowsRecycleInfo(badVer); err == nil {
		t.Fatal("expected error for unsupported version")
	}
}

func TestFindWindowsRecycleTargetSelectsNewestMatchingCompanion(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "$Recycle.Bin", "S-1-5-21-1001")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	orig := `C:\Videos\sample.mp4`
	olderFT := timeToWindowsFileTime(time.Date(2026, 12, 28, 10, 0, 0, 0, time.UTC))
	newerFT := timeToWindowsFileTime(time.Date(2026, 12, 28, 11, 0, 0, 0, time.UTC))

	if err := os.WriteFile(filepath.Join(dir, "$IOLD001.mp4"), buildTestRecycleInfoV2(5, olderFT, orig), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "$ROLD001.mp4"), []byte("12345"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "$INEW002.mp4"), buildTestRecycleInfoV2(5, newerFT, orig), 0o644); err != nil {
		t.Fatal(err)
	}
	wantR := filepath.Join(dir, "$RNEW002.mp4")
	if err := os.WriteFile(wantR, []byte("12345"), 0o644); err != nil {
		t.Fatal(err)
	}
	// Another file with a newer timestamp but different original path must not match.
	otherFT := timeToWindowsFileTime(time.Date(2026, 12, 28, 12, 0, 0, 0, time.UTC))
	if err := os.WriteFile(filepath.Join(dir, "$IOTH003.mp4"), buildTestRecycleInfoV2(5, otherFT, `C:\Videos\other.mp4`), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "$ROTH003.mp4"), []byte("12345"), 0o644); err != nil {
		t.Fatal(err)
	}

	got := findWindowsRecycleTarget(dir, `c:/videos/sample.mp4`, 5, olderFT)
	if got != wantR {
		t.Fatalf("findWindowsRecycleTarget() = %q, want %q", got, wantR)
	}
}

func TestWindowsRecycleCompanionInfoPathAndCleanup(t *testing.T) {
	if got := windowsRecycleCompanionInfoPath(`C:\$Recycle.Bin\S-1-5-21-100\$RABC123.mkv`); got != `C:\$Recycle.Bin\S-1-5-21-100\$IABC123.mkv` {
		t.Fatalf("companion path = %q", got)
	}
	if got := windowsRecycleCompanionInfoPath(`/Users/demo/.Trash/movie.mkv`); got != "" {
		t.Fatalf("expected empty companion path for non-recycle path, got %q", got)
	}

	dir := filepath.Join(t.TempDir(), "$Recycle.Bin", "S-1-5-21-100")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	rPath := filepath.Join(dir, "$RXYZ999.mp4")
	iPath := filepath.Join(dir, "$IXYZ999.mp4")
	if err := os.WriteFile(iPath, []byte("meta"), 0o644); err != nil {
		t.Fatal(err)
	}
	cleanupWindowsRecycleInfoCompanion(rPath)
	if _, err := os.Stat(iPath); !os.IsNotExist(err) {
		t.Fatalf("expected companion $I file to be removed, err=%v", err)
	}
}

func TestIsWindowsRecycleSupportedDriveType(t *testing.T) {
	if !isWindowsRecycleSupportedDriveType(3) {
		t.Fatal("expected DRIVE_FIXED (3) to be supported")
	}
	for _, unsupported := range []uint32{0, 1, 2, 4, 5, 6} {
		if isWindowsRecycleSupportedDriveType(unsupported) {
			t.Fatalf("expected non-fixed drive type %d to be rejected", unsupported)
		}
	}
}
