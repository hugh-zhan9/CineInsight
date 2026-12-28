//go:build windows

package services

import (
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

// IFileOperation works without Explorer UI and is available in the CGO-free daemon.
// Only recycle a single regular file on a local fixed volume. Never request a
// permanent delete, even if Windows has disabled recycling for that volume.
func moveToSystemTrash(path string) (string, error) {
	return recycleWindowsFile(path, recycleShellItem)
}

func recycleWindowsFile(path string, recycle func(*uint16, func() bool) error) (string, error) {
	if !filepath.IsAbs(path) || len(filepath.VolumeName(path)) != 2 || strings.Contains(path[2:], ":") {
		return "", ErrTrashUnsupportedVolume
	}
	root, err := windows.UTF16PtrFromString(filepath.VolumeName(path) + `\`)
	if err != nil || windows.GetDriveType(root) != windows.DRIVE_FIXED {
		return "", ErrTrashUnsupportedVolume
	}
	info, err := os.Lstat(path)
	if err != nil {
		return "", err
	}
	if !info.Mode().IsRegular() || info.Sys().(*syscall.Win32FileAttributeData).FileAttributes&windows.FILE_ATTRIBUTE_REPARSE_POINT != 0 {
		return "", ErrTrashOriginalNotRegular
	}
	ptr, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return "", err
	}
	h, err := windows.CreateFile(ptr, windows.FILE_READ_ATTRIBUTES, windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE|windows.FILE_SHARE_DELETE, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if err != nil {
		return "", err
	}
	file := os.NewFile(uintptr(h), path)
	defer file.Close()
	// File.Stat reads the volume and file index from the open handle. On
	// Windows an Lstat result alone may resolve the name lazily in SameFile.
	source, err := file.Stat()
	if err != nil || !source.Mode().IsRegular() || !os.SameFile(source, info) {
		return "", ErrTrashIdentityMismatch
	}
	original, err := finalTrashFilePath(h)
	if err != nil || !strings.EqualFold(original, filepath.Clean(path)) {
		return "", ErrTrashUnsupportedVolume
	}

	// Keep a second link until the Shell move is verified. A drive with a
	// zero-sized bin or a file larger than its quota must not lose the original.
	guard := filepath.Join(filepath.Dir(path), ".cineinsight-"+newDeleteBatchID()+".tmp")
	if err := os.Link(path, guard); err != nil {
		if errors.Is(err, os.ErrPermission) {
			return "", ErrTrashPermissionDenied
		}
		return "", ErrTrashUnsupportedVolume
	}
	unchanged := func() bool {
		return sameWindowsFile(guard, source) && sameWindowsFile(path, source)
	}
	if !unchanged() {
		return "", keepGuardError(guard)
	}
	opErr := recycle(ptr, unchanged)
	moved, readErr := finalTrashFilePath(h)
	// Finish any pending Windows deletion before a rollback attempts to relink.
	file.Close()
	if readErr == nil && isWindowsRecyclePath(moved) && sameWindowsFile(moved, source) {
		// Once the actual recycle path is known, always persist it, even if
		// cleanup of the temporary safety link failed.
		if err := removeTrashGuard(guard, source); err != nil {
			log.Printf("回收站临时链接清理失败: %v", err)
		}
		return moved, nil
	}
	if _, err := os.Lstat(path); errors.Is(err, os.ErrNotExist) {
		if !sameWindowsFile(guard, source) || os.Link(guard, path) != nil {
			return "", keepGuardError(guard)
		}
	}
	if !sameWindowsFile(path, source) {
		return "", keepGuardError(guard)
	}
	if err := removeTrashGuard(guard, source); err != nil {
		return "", err
	}
	if opErr != nil {
		return "", opErr
	}
	return "", ErrTrashUnsupportedVolume
}

func sameWindowsFile(path string, source os.FileInfo) bool {
	info, err := os.Lstat(path)
	return err == nil && info.Mode().IsRegular() && os.SameFile(source, info)
}

func keepGuardError(guard string) error {
	return fmt.Errorf("未能确认原文件位置，请检查原目录中的保护链接 %s", filepath.Base(guard))
}

// Delete only the verified link by handle, even if a path gets replaced.
func removeTrashGuard(path string, source os.FileInfo) error {
	ptr, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return keepGuardError(path)
	}
	h, err := windows.CreateFile(ptr, windows.DELETE|windows.FILE_READ_ATTRIBUTES, windows.FILE_SHARE_READ|windows.FILE_SHARE_WRITE, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if err != nil {
		return keepGuardError(path)
	}
	f := os.NewFile(uintptr(h), path)
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !os.SameFile(source, info) {
		return keepGuardError(path)
	}
	disposition := byte(1)
	if err := windows.SetFileInformationByHandle(h, windows.FileDispositionInfo, &disposition, 1); err != nil {
		return keepGuardError(path)
	}
	return nil
}

func isWindowsRecyclePath(path string) bool {
	parts := strings.Split(strings.TrimPrefix(path, filepath.VolumeName(path)), `\`)
	return len(parts) == 4 && strings.EqualFold(parts[1], "$Recycle.Bin") && strings.HasPrefix(parts[2], "S-1-") && strings.HasPrefix(parts[3], "$R")
}

func finalTrashFilePath(h windows.Handle) (string, error) {
	buf := make([]uint16, 32768)
	n, err := windows.GetFinalPathNameByHandle(h, &buf[0], uint32(len(buf)), 0)
	if err != nil || n == 0 || int(n) >= len(buf) {
		return "", errTrashLocationUnknown
	}
	return strings.TrimPrefix(windows.UTF16ToString(buf[:n]), `\\?\`), nil
}

// COM vtable slots from shobjidl_core.h (including IUnknown).
const (
	releaseSlot                 = 2
	setOperationFlagsSlot       = 5
	deleteItemSlot              = 18
	performOperationsSlot       = 21
	getAnyOperationsAbortedSlot = 22
)

type shellObject struct{ vtable *[23]uintptr }

func (obj *shellObject) release() {
	syscall.SyscallN(obj.vtable[releaseSlot], uintptr(unsafe.Pointer(obj)))
}

func checkShellResult(hr uintptr) error {
	if int32(hr) >= 0 {
		return nil
	}
	if uint32(hr) == 0x80070005 {
		return ErrTrashPermissionDenied
	}
	return fmt.Errorf("Windows 回收站操作失败 (HRESULT 0x%08X)", uint32(hr))
}

func recycleShellItem(path *uint16, unchanged func() bool) error {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	if err := windows.CoInitializeEx(0, windows.COINIT_APARTMENTTHREADED|windows.COINIT_DISABLE_OLE1DDE); err != nil && err != syscall.Errno(1) {
		return err
	}
	defer windows.CoUninitialize()
	clsid := windows.GUID{Data1: 0x3ad05575, Data2: 0x8857, Data3: 0x4850, Data4: [8]byte{0x92, 0x77, 0x11, 0xb8, 0x5b, 0xdb, 0x8e, 0x09}}
	fileOpID := windows.GUID{Data1: 0x947aab5f, Data2: 0x0a5c, Data3: 0x4c13, Data4: [8]byte{0xb4, 0xd6, 0x4b, 0xf7, 0x83, 0x6f, 0xc9, 0xf8}}
	itemID := windows.GUID{Data1: 0x43826d1e, Data2: 0xe718, Data3: 0x42ee, Data4: [8]byte{0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe}}
	var op, item *shellObject
	hr, _, _ := windows.NewLazySystemDLL("ole32.dll").NewProc("CoCreateInstance").Call(uintptr(unsafe.Pointer(&clsid)), 0, 1, uintptr(unsafe.Pointer(&fileOpID)), uintptr(unsafe.Pointer(&op)))
	if err := checkShellResult(hr); err != nil {
		return err
	}
	defer op.release()
	hr, _, _ = windows.NewLazySystemDLL("shell32.dll").NewProc("SHCreateItemFromParsingName").Call(uintptr(unsafe.Pointer(path)), 0, uintptr(unsafe.Pointer(&itemID)), uintptr(unsafe.Pointer(&item)))
	if err := checkShellResult(hr); err != nil {
		return err
	}
	defer item.release()
	const (
		fofSilent           = 0x0004
		fofNoConfirmation   = 0x0010
		fofNoErrorUI        = 0x0400
		fofxRecycleOnDelete = 0x00080000
		fofxEarlyFailure    = 0x00100000
	)
	self := uintptr(unsafe.Pointer(op))
	hr, _, _ = syscall.SyscallN(op.vtable[setOperationFlagsSlot], self, fofSilent|fofNoConfirmation|fofNoErrorUI|fofxRecycleOnDelete|fofxEarlyFailure)
	if err := checkShellResult(hr); err != nil {
		return err
	}
	if !unchanged() {
		return ErrTrashIdentityMismatch
	}
	hr, _, _ = syscall.SyscallN(op.vtable[deleteItemSlot], self, uintptr(unsafe.Pointer(item)), 0)
	if err := checkShellResult(hr); err != nil {
		return err
	}
	if !unchanged() {
		return ErrTrashIdentityMismatch
	}
	hr, _, _ = syscall.SyscallN(op.vtable[performOperationsSlot], self)
	if err := checkShellResult(hr); err != nil {
		return err
	}
	var aborted int32
	hr, _, _ = syscall.SyscallN(op.vtable[getAnyOperationsAbortedSlot], self, uintptr(unsafe.Pointer(&aborted)))
	if err := checkShellResult(hr); err != nil {
		return err
	}
	if aborted != 0 {
		return ErrTrashUnsupportedVolume
	}
	return nil
}
