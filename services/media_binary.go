package services

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

// resolveMediaBinary locates media CLI tools (ffmpeg, ffprobe, etc.) in priority order:
//  1. explicit extraDirs (e.g. SubtitleService.BinDir)
//  2. executable-adjacent directories (<exeDir> and <exeDir>/bin) — BEFORE PATH
//  3. system PATH (exec.LookPath)
//  4. common macOS Homebrew paths on darwin
func resolveMediaBinary(name string, extraDirs ...string) (string, bool) {
	exeDir := ""
	if exePath, err := os.Executable(); err == nil && strings.TrimSpace(exePath) != "" {
		exeDir = filepath.Dir(exePath)
	}
	return resolveMediaBinaryIn(name, runtime.GOOS, exeDir, extraDirs, exec.LookPath)
}

func resolveMediaBinaryIn(
	name string,
	goos string,
	exeDir string,
	extraDirs []string,
	lookPath func(string) (string, error),
) (string, bool) {
	fileName := strings.TrimSpace(name)
	if fileName == "" {
		return "", false
	}
	if goos == "windows" && !strings.HasSuffix(strings.ToLower(fileName), ".exe") {
		fileName += ".exe"
	}

	searchDirs := make([]string, 0, len(extraDirs)+2)
	for _, dir := range extraDirs {
		if trimmed := strings.TrimSpace(dir); trimmed != "" {
			searchDirs = append(searchDirs, trimmed)
		}
	}
	if trimmed := strings.TrimSpace(exeDir); trimmed != "" {
		searchDirs = append(searchDirs, trimmed, filepath.Join(trimmed, "bin"))
	}

	for _, dir := range searchDirs {
		candidate := filepath.Join(dir, fileName)
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			return candidate, true
		}
	}

	if lookPath != nil {
		if found, err := lookPath(fileName); err == nil && strings.TrimSpace(found) != "" {
			return found, true
		}
		if fileName != name {
			if found, err := lookPath(name); err == nil && strings.TrimSpace(found) != "" {
				return found, true
			}
		}
	}

	if goos == "darwin" {
		for _, candidate := range []string{
			filepath.Join("/opt/homebrew/bin", fileName),
			filepath.Join("/usr/local/bin", fileName),
		} {
			if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
				return candidate, true
			}
		}
	}

	return "", false
}
