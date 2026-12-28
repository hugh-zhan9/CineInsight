package services

import (
	"encoding/binary"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode/utf16"
)

const (
	windowsFileTimeEpochOffsetSeconds = 11644473600
	windowsFileTimeTicksPerSecond     = 10_000_000
	windowsRecycleMaxPathChars        = 32768
	windowsDriveTypeFixed             = 3 // Win32 DRIVE_FIXED
)

// isWindowsRecycleSupportedDriveType only allows fixed drives (Win32 DRIVE_FIXED = 3).
// Non-fixed volumes (DRIVE_REMOVABLE USB sticks/SD cards, DRIVE_REMOTE, DRIVE_CDROM, etc.)
// lack a Recycle Bin and SHFileOperationW with FOF_NOCONFIRMATION would permanently delete files.
func isWindowsRecycleSupportedDriveType(driveType uint32) bool {
	return driveType == windowsDriveTypeFixed
}

type windowsRecycleInfo struct {
	Version         uint64
	FileSize        int64
	DeletedFileTime uint64
	OriginalPath    string
}

func timeToWindowsFileTime(t time.Time) uint64 {
	u := t.UTC()
	sec := u.Unix() + windowsFileTimeEpochOffsetSeconds
	if sec < 0 {
		return 0
	}
	return uint64(sec)*windowsFileTimeTicksPerSecond + uint64(u.Nanosecond()/100)
}

// parseWindowsRecycleInfo parses Windows Vista/7 (v1) and Windows 10/11 (v2) $I metadata files.
func parseWindowsRecycleInfo(data []byte) (windowsRecycleInfo, error) {
	if len(data) < 24 {
		return windowsRecycleInfo{}, errors.New("recycle info header too short")
	}
	version := binary.LittleEndian.Uint64(data[0:8])
	fileSize := int64(binary.LittleEndian.Uint64(data[8:16]))
	deletedFT := binary.LittleEndian.Uint64(data[16:24])

	var pathBytes []byte
	switch version {
	case 2:
		if len(data) < 28 {
			return windowsRecycleInfo{}, errors.New("recycle info v2 header too short")
		}
		pathChars := binary.LittleEndian.Uint32(data[24:28])
		if pathChars == 0 || pathChars > windowsRecycleMaxPathChars {
			return windowsRecycleInfo{}, fmt.Errorf("invalid recycle info v2 path length: %d", pathChars)
		}
		byteLen := int(pathChars) * 2
		avail := len(data) - 28
		if byteLen > avail {
			byteLen = avail - (avail % 2)
		}
		pathBytes = data[28 : 28+byteLen]
	case 1:
		avail := len(data) - 24
		byteLen := 520
		if byteLen > avail {
			byteLen = avail - (avail % 2)
		}
		pathBytes = data[24 : 24+byteLen]
	default:
		return windowsRecycleInfo{}, fmt.Errorf("unsupported recycle info version: %d", version)
	}

	units := make([]uint16, 0, len(pathBytes)/2)
	for i := 0; i+1 < len(pathBytes); i += 2 {
		u := binary.LittleEndian.Uint16(pathBytes[i : i+2])
		if u == 0 {
			break
		}
		units = append(units, u)
	}
	origPath := strings.TrimSpace(string(utf16.Decode(units)))
	if origPath == "" {
		return windowsRecycleInfo{}, errors.New("recycle info missing original path")
	}

	return windowsRecycleInfo{
		Version:         version,
		FileSize:        fileSize,
		DeletedFileTime: deletedFT,
		OriginalPath:    origPath,
	}, nil
}

func normalizeWindowsComparePath(raw string) string {
	s := strings.TrimSpace(raw)
	s = strings.ReplaceAll(s, "/", `\`)
	if strings.HasPrefix(s, `\\?\UNC\`) {
		s = `\\` + s[len(`\\?\UNC\`):]
	} else if strings.HasPrefix(s, `\\?\`) {
		s = s[len(`\\?\`):]
	}
	for len(s) > 3 && strings.HasSuffix(s, `\`) {
		s = strings.TrimSuffix(s, `\`)
	}
	return s
}

func windowsPathEqualFold(a, b string) bool {
	na := normalizeWindowsComparePath(a)
	nb := normalizeWindowsComparePath(b)
	return na != "" && strings.EqualFold(na, nb)
}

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

// findWindowsRecycleTarget locates the newest $R* regular file inside recycleDir whose
// companion $I* metadata matches originalPath (and expectedSize if >= 0) with DeletedFileTime >= minFileTime.
func findWindowsRecycleTarget(recycleDir, originalPath string, expectedSize int64, minFileTime uint64) string {
	if strings.TrimSpace(recycleDir) == "" {
		return ""
	}
	entries, err := os.ReadDir(recycleDir)
	if err != nil {
		return ""
	}

	var bestPath string
	var bestFT uint64
	found := false

	for _, entry := range entries {
		name := entry.Name()
		if len(name) <= 2 || name[0] != '$' || (name[1] != 'I' && name[1] != 'i') {
			continue
		}
		infoPath := filepath.Join(recycleDir, name)
		raw, err := os.ReadFile(infoPath)
		if err != nil {
			continue
		}
		meta, err := parseWindowsRecycleInfo(raw)
		if err != nil {
			continue
		}
		if !windowsPathEqualFold(meta.OriginalPath, originalPath) {
			continue
		}
		if expectedSize >= 0 && meta.FileSize != expectedSize {
			continue
		}
		if minFileTime > 0 && meta.DeletedFileTime < minFileTime {
			continue
		}

		dataPath := filepath.Join(recycleDir, "$R"+name[2:])
		stat, err := os.Stat(dataPath)
		if err != nil || !stat.Mode().IsRegular() {
			continue
		}
		if !found || meta.DeletedFileTime >= bestFT {
			bestPath = dataPath
			bestFT = meta.DeletedFileTime
			found = true
		}
	}
	return bestPath
}
