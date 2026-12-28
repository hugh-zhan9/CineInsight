//go:build windows

package services

import "syscall"

// revealSysProcAttr 用原始命令行绕开 Go 的参数转义，让 explorer 能认出 /select 开关。
func revealSysProcAttr(cmdLine string) *syscall.SysProcAttr {
	return &syscall.SysProcAttr{CmdLine: "explorer " + cmdLine}
}

// isIgnorableRevealExitError 放行 Windows explorer.exe /select 常见但表示已成功打开的退出码 1。
func isIgnorableRevealExitError(err error) bool {
	return isIgnorableRevealExitErrorForOS("windows", err)
}
