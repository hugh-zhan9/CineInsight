//go:build !windows

package services

import (
	"os"
	"path/filepath"
	"strconv"
)

func platformTrashLookupDirs(originalPath string) []string {
	dirs := make([]string, 0, 2)
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		dirs = append(dirs, filepath.Join(home, ".Trash"))
	}
	if root := volumeRootOf(originalPath); root != "" && root != string(os.PathSeparator) {
		dirs = append(dirs, filepath.Join(root, ".Trashes", strconv.Itoa(os.Getuid())))
	}
	return dirs
}
