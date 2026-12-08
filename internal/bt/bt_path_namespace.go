package bt

import (
	"context"
	"errors"
	"os"
	"path/filepath"

	"gorm.io/gorm"
	"video-master/services"
)

var ErrBTPathNotInLibrary = errors.New("path_not_in_library: 下载位置不在片库扫描范围内，请配置扫描目录")

// ValidateBTDownloadRoot checks the planned namespace, not its parent. It shares
// the importer's lexical AND physical authorization and blacklist policy.
func ValidateBTDownloadRoot(ctx context.Context, downloadRoot string) error {
	if !filepath.IsAbs(downloadRoot) {
		return ErrBTPath
	}
	info, err := os.Stat(downloadRoot)
	if err != nil || !info.IsDir() {
		return ErrBTPath
	}
	planned := filepath.Join(downloadRoot, services.BTNamespaceDirectory)
	real, err := services.BTCanonicalIncludingMissing(planned)
	if err != nil {
		return ErrBTPath
	}
	return btTaskOperation(ctx, func(db *gorm.DB) error {
		_, allowed, err := services.BTAuthorizedScanPath(db, planned, real)
		if err != nil {
			return ErrBTTask
		}
		if !allowed {
			return ErrBTPathNotInLibrary
		}
		return nil
	})
}
func btRootValidationError(err error) error {
	if errors.Is(err, ErrBTPathNotInLibrary) {
		return ErrBTPathNotInLibrary
	}
	return ErrBTPath
}
