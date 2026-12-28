//go:build windows

package app

import (
	"os"
	"path/filepath"

	"golang.org/x/sys/windows"
)

func isWindowsFSBrowse() bool {
	return true
}

func normalizeBrowseTarget(raw string) string {
	return normalizeWindowsDriveBrowsePath(raw)
}

func parentBrowsePath(abs string) string {
	parent := filepath.Dir(abs)
	if parent == abs {
		return windowsDrivesSentinel
	}
	return parent
}

func listWindowsLogicalDrives() ([]desktopFSBrowseEntry, error) {
	mask, err := windows.GetLogicalDrives()
	if err != nil {
		return nil, err
	}
	candidates := parseLogicalDrivesMask(mask)
	entries := make([]desktopFSBrowseEntry, 0, len(candidates))
	for _, root := range candidates {
		if info, statErr := os.Stat(root); statErr == nil && info.IsDir() {
			entries = append(entries, desktopFSBrowseEntry{
				Name: root,
				Path: root,
			})
		}
	}
	return entries, nil
}
