//go:build !windows

package main

import "context"

func startShutdownEventWatcher(context.CancelFunc, string) (func(), error) {
	return func() {}, nil
}
