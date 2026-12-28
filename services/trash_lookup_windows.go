//go:build windows

package services

func platformTrashLookupDirs(originalPath string) []string {
	dir := currentUserRecycleBinDir(originalPath)
	if dir == "" {
		return nil
	}
	return []string{dir}
}
