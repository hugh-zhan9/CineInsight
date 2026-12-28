//go:build windows

package main

import (
	"context"
	"errors"
	"fmt"
	"sync"

	"golang.org/x/sys/windows"
)

// startShutdownEventWatcher waits on a named Win32 Event and invokes cancel when signaled.
// It uses a companion anonymous abort event so the watcher goroutine exits cleanly on normal shutdown.
func startShutdownEventWatcher(cancel context.CancelFunc, eventName string) (func(), error) {
	namePtr, err := windows.UTF16PtrFromString(eventName)
	if err != nil {
		return nil, fmt.Errorf("invalid shutdown event name: %w", err)
	}
	stopHandle, err := windows.CreateEvent(nil, 1, 0, namePtr)
	if err != nil && !errors.Is(err, windows.ERROR_ALREADY_EXISTS) {
		return nil, fmt.Errorf("CreateEvent(%q): %w", eventName, err)
	}
	abortHandle, err := windows.CreateEvent(nil, 1, 0, nil)
	if err != nil {
		_ = windows.CloseHandle(stopHandle)
		return nil, fmt.Errorf("CreateEvent(abort): %w", err)
	}

	done := make(chan struct{})
	go func() {
		defer close(done)
		handles := []windows.Handle{stopHandle, abortHandle}
		ev, waitErr := windows.WaitForMultipleObjects(handles, false, windows.INFINITE)
		if waitErr == nil && ev == windows.WAIT_OBJECT_0 {
			cancel()
		}
	}()

	var once sync.Once
	cleanup := func() {
		once.Do(func() {
			_ = windows.SetEvent(abortHandle)
			<-done
			_ = windows.CloseHandle(stopHandle)
			_ = windows.CloseHandle(abortHandle)
		})
	}
	return cleanup, nil
}
