package services

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func TestResolveMediaBinaryPrefersExecutableAdjacentBeforePath(t *testing.T) {
	exeDir := t.TempDir()
	binDir := filepath.Join(exeDir, "bin")
	if err := os.MkdirAll(binDir, 0o755); err != nil {
		t.Fatal(err)
	}

	// 1. <exeDir>/bin/ffmpeg.exe takes precedence over PATH on Windows.
	binFFmpeg := filepath.Join(binDir, "ffmpeg.exe")
	if err := os.WriteFile(binFFmpeg, []byte("bin"), 0o755); err != nil {
		t.Fatal(err)
	}
	lookPathCalled := false
	got, ok := resolveMediaBinaryIn("ffmpeg", "windows", exeDir, nil, func(string) (string, error) {
		lookPathCalled = true
		return `C:\Windows\System32\ffmpeg.exe`, nil
	})
	if !ok || got != binFFmpeg {
		t.Fatalf("got (%q, %v), want (%q, true)", got, ok, binFFmpeg)
	}
	if lookPathCalled {
		t.Fatal("expected exeDir/bin binary to win before PATH lookup")
	}

	// 2. <exeDir>/ffmpeg.exe takes precedence over <exeDir>/bin/ffmpeg.exe.
	rootFFmpeg := filepath.Join(exeDir, "ffmpeg.exe")
	if err := os.WriteFile(rootFFmpeg, []byte("root"), 0o755); err != nil {
		t.Fatal(err)
	}
	got, ok = resolveMediaBinaryIn("ffmpeg", "windows", exeDir, nil, nil)
	if !ok || got != rootFFmpeg {
		t.Fatalf("got (%q, %v), want (%q, true)", got, ok, rootFFmpeg)
	}

	// 3. Explicit extraDir takes precedence over <exeDir>.
	extraDir := t.TempDir()
	extraFFmpeg := filepath.Join(extraDir, "ffmpeg.exe")
	if err := os.WriteFile(extraFFmpeg, []byte("extra"), 0o755); err != nil {
		t.Fatal(err)
	}
	got, ok = resolveMediaBinaryIn("ffmpeg", "windows", exeDir, []string{extraDir}, nil)
	if !ok || got != extraFFmpeg {
		t.Fatalf("got (%q, %v), want (%q, true)", got, ok, extraFFmpeg)
	}

	// 4. Falls back to PATH when not present next to executable.
	got, ok = resolveMediaBinaryIn("ffprobe", "windows", exeDir, nil, func(name string) (string, error) {
		if name == "ffprobe.exe" {
			return `C:\Tools\ffprobe.exe`, nil
		}
		return "", errors.New("not found")
	})
	if !ok || got != `C:\Tools\ffprobe.exe` {
		t.Fatalf("PATH fallback got (%q, %v), want (C:\\Tools\\ffprobe.exe, true)", got, ok)
	}
}
