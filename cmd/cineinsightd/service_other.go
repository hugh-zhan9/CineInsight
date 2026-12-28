//go:build !windows

package main

import (
	"errors"
	"video-master/internal/app"
)

func isWindowsServiceProcess() (bool, error) {
	return false, nil
}

func runAsWindowsService(app.HeadlessConfig, string) error {
	return errors.New("Windows service mode is only supported on Windows")
}

func runServiceSubcommand(string, []string) error {
	return errors.New("Windows service management is only supported on Windows")
}
