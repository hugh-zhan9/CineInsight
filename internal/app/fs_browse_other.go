//go:build !windows

package app

import "path/filepath"

func isWindowsFSBrowse() bool {
	return false
}

func normalizeBrowseTarget(raw string) string {
	return raw
}

func parentBrowsePath(abs string) string {
	parent := filepath.Dir(abs)
	if parent == abs {
		return ""
	}
	return parent
}

func listWindowsLogicalDrives() ([]desktopFSBrowseEntry, error) {
	return []desktopFSBrowseEntry{}, nil
}
