package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"video-master/internal/appdata"
	"video-master/internal/lan"
)

const (
	windowsServiceName        = "CineInsightDaemon"
	windowsServiceDisplayName = "CineInsight Media Server"
	windowsServiceDescription = "CineInsight local media library and LAN streaming daemon"
	defaultServiceListenAddr  = "127.0.0.1:18090"
)

type serviceInstallOptions struct {
	DataDir    string
	ListenAddr string
	WebDir     string
	IOSPort    int
	StartNow   bool
}

func parseServiceSubcommand(args []string) (string, []string, bool) {
	if len(args) == 0 || strings.TrimSpace(args[0]) != "service" {
		return "", nil, false
	}
	if len(args) == 1 {
		return "", nil, true
	}
	return strings.ToLower(strings.TrimSpace(args[1])), args[2:], true
}

func buildWindowsServiceArgs(opts serviceInstallOptions) []string {
	args := []string{"--service"}
	if dataDir := strings.TrimSpace(opts.DataDir); dataDir != "" {
		args = append(args, "--data-dir", dataDir)
	}
	listen := strings.TrimSpace(opts.ListenAddr)
	if listen == "" {
		listen = defaultServiceListenAddr
	}
	args = append(args, "--listen", listen)
	iosPort := opts.IOSPort
	if iosPort == 0 {
		iosPort = lan.IOSViewerPort
	}
	args = append(args, "--ios-port", strconv.Itoa(iosPort))
	if webDir := strings.TrimSpace(opts.WebDir); webDir != "" {
		args = append(args, "--web-dir", webDir)
	}
	return args
}

func resolveServiceLogPath(dataDir string) (string, error) {
	base := strings.TrimSpace(dataDir)
	if base == "" {
		resolved, err := appdata.Resolve()
		if err != nil {
			return "", err
		}
		base = resolved
	} else {
		abs, err := filepath.Abs(filepath.Clean(base))
		if err != nil {
			return "", fmt.Errorf("解析服务日志目录失败: %w", err)
		}
		base = abs
	}
	return filepath.Join(base, "logs", "cineinsightd.log"), nil
}

func openServiceLogFile(dataDir string) (*os.File, error) {
	logPath, err := resolveServiceLogPath(dataDir)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(filepath.Dir(logPath), 0o755); err != nil {
		return nil, fmt.Errorf("创建服务日志目录失败: %w", err)
	}
	f, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return nil, fmt.Errorf("打开服务日志文件失败: %w", err)
	}
	return f, nil
}
