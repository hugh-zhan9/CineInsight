//go:build !windows

package editalign

import "os/exec"

func hideSubprocessWindow(*exec.Cmd) {}
