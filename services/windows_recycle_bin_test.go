package services

import (
	"os"
	"path/filepath"
	"testing"
)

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
