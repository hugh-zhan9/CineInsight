package services

import (
	"os"
	"strings"
)

// windowsRecycleCompanionInfoPath maps "<dir>\$R<id><ext>" inside a "$Recycle.Bin" directory
// to its companion metadata file "<dir>\$I<id><ext>". Returns "" for non-Recycle-Bin paths.
func windowsRecycleCompanionInfoPath(trashPath string) string {
	trimmed := strings.TrimSpace(trashPath)
	if trimmed == "" || !strings.Contains(strings.ToLower(trimmed), "$recycle.bin") {
		return ""
	}
	sepIdx := strings.LastIndexAny(trimmed, `\/`)
	if sepIdx < 0 || sepIdx+1 >= len(trimmed) {
		return ""
	}
	base := trimmed[sepIdx+1:]
	if len(base) <= 2 || base[0] != '$' || (base[1] != 'R' && base[1] != 'r') {
		return ""
	}
	return trimmed[:sepIdx+1] + "$I" + base[2:]
}

func cleanupWindowsRecycleInfoCompanion(trashPath string) {
	if infoPath := windowsRecycleCompanionInfoPath(trashPath); infoPath != "" {
		_ = os.Remove(infoPath)
	}
}
