//go:build !windows

package services

import "os/exec"

func hideSubprocessWindow(*exec.Cmd) {}
