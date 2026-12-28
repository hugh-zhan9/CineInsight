//go:build windows

package services

import (
	"os/exec"
	"syscall"
)

// hideSubprocessWindow prevents background media tools (ffmpeg/ffprobe) from flashing console windows on Windows.
func hideSubprocessWindow(cmd *exec.Cmd) {
	if cmd == nil {
		return
	}
	if cmd.SysProcAttr == nil {
		cmd.SysProcAttr = &syscall.SysProcAttr{}
	}
	cmd.SysProcAttr.HideWindow = true
}
