//go:build windows

package services

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/sys/windows"
)

const (
	winFODelete          = 0x0003
	winFOFSilent         = 0x0004
	winFOFNoConfirmation = 0x0010
	winFOFAllowUndo      = 0x0040
	winFOFNoErrorUI      = 0x0400
	winSHOpAccessDenied  = 0x0078
	winSHOpInvalidFiles  = 0x007C
	winSHOpDestSameTree  = 0x0075
	winSHOpInvalidSource = 0x0076
	winSHOpPathTooDeep   = 0x0077
	winSHOpPathTooLong   = 0x007A
	winSHOpNoSource      = 0x0402
)

var (
	modShell32          = windows.NewLazySystemDLL("shell32.dll")
	procSHFileOperation = modShell32.NewProc("SHFileOperationW")
)

// shFileOpStructW matches Win64 SHFILEOPSTRUCTW layout (8-byte natural alignment on amd64).
type shFileOpStructW struct {
	hwnd                  uintptr
	wFunc                 uint32
	pFrom                 *uint16
	pTo                   *uint16
	fFlags                uint16
	fAnyOperationsAborted int32
	hNameMappings         uintptr
	lpszProgressTitle     *uint16
}

func currentUserRecycleBinDir(originalPath string) string {
	vol := filepath.VolumeName(filepath.Clean(originalPath))
	if vol == "" || strings.HasPrefix(vol, `\\`) {
		return ""
	}
	tok := windows.GetCurrentProcessToken()
	user, err := tok.GetTokenUser()
	if err != nil || user == nil || user.User.Sid == nil {
		return ""
	}
	return filepath.Join(vol+`\`, "$Recycle.Bin", user.User.Sid.String())
}

func isWindowsRecycleUnsupportedPath(absPath string) bool {
	if strings.HasPrefix(absPath, `\\`) {
		return true
	}
	vol := filepath.VolumeName(absPath)
	if vol == "" {
		return true
	}
	rootPtr, err := windows.UTF16PtrFromString(vol + `\`)
	if err != nil {
		return true
	}
	return !isWindowsRecycleSupportedDriveType(windows.GetDriveType(rootPtr))
}

func moveToSystemTrash(path string) (string, error) {
	absPath, err := filepath.Abs(filepath.Clean(strings.TrimSpace(path)))
	if err != nil {
		return "", fmt.Errorf("解析待删除路径失败: %w", err)
	}
	if isWindowsRecycleUnsupportedPath(absPath) {
		return "", ErrTrashUnsupportedVolume
	}
	info, err := os.Stat(absPath)
	if err != nil {
		return "", err
	}
	if info.IsDir() {
		return "", fmt.Errorf("不支持移动目录到回收站: %s", absPath)
	}

	minFileTime := timeToWindowsFileTime(time.Now().Add(-5 * time.Second))

	fromUTF16 := append(utf16.Encode([]rune(absPath)), 0, 0)
	op := shFileOpStructW{
		wFunc:  winFODelete,
		pFrom:  &fromUTF16[0],
		fFlags: winFOFAllowUndo | winFOFNoConfirmation | winFOFNoErrorUI | winFOFSilent,
	}

	r1, _, _ := procSHFileOperation.Call(uintptr(unsafe.Pointer(&op)))
	runtime.KeepAlive(fromUTF16)

	if r1 != 0 {
		return "", mapWindowsTrashError(r1)
	}
	if op.fAnyOperationsAborted != 0 {
		return "", ErrTrashUnsupportedVolume
	}

	recycleDir := currentUserRecycleBinDir(absPath)
	if target := findWindowsRecycleTarget(recycleDir, absPath, info.Size(), minFileTime); target != "" {
		return target, nil
	}
	return "", errTrashLocationUnknown
}

func mapWindowsTrashError(code uintptr) error {
	switch code {
	case uintptr(windows.ERROR_FILE_NOT_FOUND), uintptr(windows.ERROR_PATH_NOT_FOUND), winSHOpInvalidFiles, winSHOpNoSource:
		return fmt.Errorf("文件不存在: %w", os.ErrNotExist)
	case uintptr(windows.ERROR_ACCESS_DENIED), winSHOpAccessDenied:
		return ErrTrashPermissionDenied
	case winSHOpDestSameTree, winSHOpInvalidSource, winSHOpPathTooDeep, winSHOpPathTooLong:
		return ErrTrashUnsupportedVolume
	default:
		return fmt.Errorf("移到回收站失败 (code=0x%x)", code)
	}
}
