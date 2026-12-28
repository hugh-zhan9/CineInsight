//go:build windows

package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"video-master/internal/app"
	"video-master/internal/appdata"
	"video-master/internal/lan"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
)

func isWindowsServiceProcess() (bool, error) {
	return svc.IsWindowsService()
}

type cineinsightServiceHandler struct {
	cfg app.HeadlessConfig
}

func (h *cineinsightServiceHandler) Execute(_ []string, r <-chan svc.ChangeRequest, changes chan<- svc.Status) (bool, uint32) {
	const accepted = svc.AcceptStop | svc.AcceptShutdown
	changes <- svc.Status{State: svc.StartPending}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	daemon, err := app.StartHeadless(ctx, h.cfg)
	if err != nil {
		if h.cfg.Output != nil {
			fmt.Fprintf(h.cfg.Output, "cineinsightd service start failed: %v\n", err)
		}
		log.Printf("cineinsightd service start failed: %v", err)
		return false, 1
	}

	changes <- svc.Status{State: svc.Running, Accepts: accepted}

	for req := range r {
		switch req.Cmd {
		case svc.Interrogate:
			changes <- req.CurrentStatus
		case svc.Stop, svc.Shutdown:
			changes <- svc.Status{State: svc.StopPending}
			cancel()
			shutdownCtx, scancel := context.WithTimeout(context.Background(), 10*time.Second)
			err := daemon.Shutdown(shutdownCtx)
			scancel()
			if err != nil && h.cfg.Output != nil {
				fmt.Fprintf(h.cfg.Output, "cineinsightd service shutdown warning: %v\n", err)
			}
			return false, 0
		}
	}

	changes <- svc.Status{State: svc.StopPending}
	cancel()
	shutdownCtx, scancel := context.WithTimeout(context.Background(), 10*time.Second)
	_ = daemon.Shutdown(shutdownCtx)
	scancel()
	return false, 0
}

func runAsWindowsService(cfg app.HeadlessConfig, dataDir string) error {
	logFile, err := openServiceLogFile(dataDir)
	if err == nil {
		defer logFile.Close()
		cfg.Output = logFile
		log.SetOutput(logFile)
	}
	return svc.Run(windowsServiceName, &cineinsightServiceHandler{cfg: cfg})
}

func runServiceSubcommand(subcmd string, args []string) error {
	switch subcmd {
	case "install":
		return runServiceInstall(args)
	case "uninstall":
		return runServiceUninstall()
	case "start":
		return runServiceStart()
	case "stop":
		return runServiceStop()
	case "status":
		return runServiceStatus()
	default:
		return fmt.Errorf("unknown service subcommand %q (expected install|uninstall|start|stop|status)", subcmd)
	}
}

func formatWindowsServiceCommandLine(exePath string, args []string) string {
	parts := make([]string, 0, len(args)+1)
	parts = append(parts, syscall.EscapeArg(exePath))
	for _, arg := range args {
		parts = append(parts, syscall.EscapeArg(arg))
	}
	return strings.Join(parts, " ")
}

func runServiceInstall(args []string) error {
	fs := flag.NewFlagSet("service install", flag.ContinueOnError)
	defaultDataDir := envOrDefault(appdata.EnvDataDir, "")
	if defaultDataDir == "" {
		if resolved, err := appdata.Resolve(); err == nil {
			defaultDataDir = resolved
		}
	}
	dataDir := fs.String("data-dir", defaultDataDir, "Data directory for the Windows Service")
	listenAddr := fs.String("listen", envOrDefault("CINEINSIGHT_LISTEN", defaultServiceListenAddr), "HTTP listen address")
	iosPort := fs.Int("ios-port", envIntOrDefault("CINEINSIGHT_IOS_PORT", lan.IOSViewerPort), "TLS iOS/MacFleet port (-1 disables)")
	webDir := fs.String("web-dir", envOrDefault("CINEINSIGHT_WEB_DIR", ""), "Optional external web/dist directory")
	startNow := fs.Bool("start", false, "Start the service immediately after installation")
	if err := fs.Parse(args); err != nil {
		return err
	}

	resolvedDataDir := strings.TrimSpace(*dataDir)
	if resolvedDataDir != "" {
		abs, err := filepath.Abs(filepath.Clean(resolvedDataDir))
		if err != nil {
			return fmt.Errorf("invalid --data-dir: %w", err)
		}
		resolvedDataDir = abs
	}

	exePath, err := os.Executable()
	if err != nil {
		return fmt.Errorf("resolve executable path: %w", err)
	}
	exePath, err = filepath.Abs(exePath)
	if err != nil {
		return fmt.Errorf("resolve absolute executable path: %w", err)
	}

	svcArgs := buildWindowsServiceArgs(serviceInstallOptions{
		DataDir:    resolvedDataDir,
		ListenAddr: *listenAddr,
		WebDir:     *webDir,
		IOSPort:    *iosPort,
		StartNow:   *startNow,
	})

	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("connect SCM: %w", err)
	}
	defer m.Disconnect()

	svcCfg := mgr.Config{
		ServiceType:  windows.SERVICE_WIN32_OWN_PROCESS,
		StartType:    mgr.StartAutomatic,
		ErrorControl: mgr.ErrorNormal,
		DisplayName:  windowsServiceDisplayName,
		Description:  windowsServiceDescription,
	}

	s, err := m.OpenService(windowsServiceName)
	if err == nil {
		svcCfg.BinaryPathName = formatWindowsServiceCommandLine(exePath, svcArgs)
		if updErr := s.UpdateConfig(svcCfg); updErr != nil {
			_ = s.Close()
			return fmt.Errorf("update existing service config: %w", updErr)
		}
	} else {
		s, err = m.CreateService(windowsServiceName, exePath, svcCfg, svcArgs...)
		if err != nil {
			return fmt.Errorf("create service %s: %w", windowsServiceName, err)
		}
	}
	defer s.Close()

	recoveryActions := []mgr.RecoveryAction{
		{Type: mgr.ServiceRestart, Delay: 5 * time.Second},
		{Type: mgr.ServiceRestart, Delay: 15 * time.Second},
		{Type: mgr.ServiceRestart, Delay: 60 * time.Second},
	}
	if err := s.SetRecoveryActions(recoveryActions, 86400); err != nil {
		return fmt.Errorf("configure recovery actions: %w", err)
	}

	if *startNow {
		if err := startAndWaitService(s, 20*time.Second); err != nil {
			return err
		}
	}
	return nil
}

func runServiceUninstall() error {
	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("connect SCM: %w", err)
	}
	defer m.Disconnect()

	s, err := m.OpenService(windowsServiceName)
	if err != nil {
		if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
			return nil
		}
		return fmt.Errorf("open service %s: %w", windowsServiceName, err)
	}
	defer s.Close()

	_ = stopAndWaitService(s, 15*time.Second)
	if err := s.Delete(); err != nil {
		return fmt.Errorf("delete service %s: %w", windowsServiceName, err)
	}
	return nil
}

func runServiceStart() error {
	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("connect SCM: %w", err)
	}
	defer m.Disconnect()

	s, err := m.OpenService(windowsServiceName)
	if err != nil {
		return fmt.Errorf("open service %s: %w", windowsServiceName, err)
	}
	defer s.Close()

	return startAndWaitService(s, 20*time.Second)
}

func runServiceStop() error {
	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("connect SCM: %w", err)
	}
	defer m.Disconnect()

	s, err := m.OpenService(windowsServiceName)
	if err != nil {
		if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
			return nil
		}
		return fmt.Errorf("open service %s: %w", windowsServiceName, err)
	}
	defer s.Close()

	return stopAndWaitService(s, 15*time.Second)
}

func startAndWaitService(s *mgr.Service, timeout time.Duration) error {
	st, err := s.Query()
	if err == nil && st.State == svc.Running {
		return nil
	}
	if err := s.Start(); err != nil {
		if !errors.Is(err, windows.ERROR_SERVICE_ALREADY_RUNNING) {
			return fmt.Errorf("start service %s: %w", windowsServiceName, err)
		}
		return nil
	}
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		st, err := s.Query()
		if err != nil {
			return fmt.Errorf("query service %s: %w", windowsServiceName, err)
		}
		if st.State == svc.Running {
			return nil
		}
		if st.State == svc.Stopped {
			return fmt.Errorf("service %s stopped immediately after start (exit=%d)", windowsServiceName, st.Win32ExitCode)
		}
		time.Sleep(250 * time.Millisecond)
	}
	return fmt.Errorf("timed out waiting for service %s to start", windowsServiceName)
}

func stopAndWaitService(s *mgr.Service, timeout time.Duration) error {
	st, err := s.Query()
	if err != nil {
		return fmt.Errorf("query service %s: %w", windowsServiceName, err)
	}
	if st.State == svc.Stopped {
		return nil
	}
	if st.State != svc.StopPending {
		if _, err := s.Control(svc.Stop); err != nil {
			if errors.Is(err, windows.ERROR_SERVICE_NOT_ACTIVE) {
				return nil
			}
			return fmt.Errorf("stop service %s: %w", windowsServiceName, err)
		}
	}
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		st, err := s.Query()
		if err != nil {
			return fmt.Errorf("query service %s: %w", windowsServiceName, err)
		}
		if st.State == svc.Stopped {
			return nil
		}
		time.Sleep(250 * time.Millisecond)
	}
	return fmt.Errorf("timed out waiting for service %s to stop", windowsServiceName)
}

func runServiceStatus() error {
	// Read-only SCM query works without UAC elevation.
	scmHandle, err := windows.OpenSCManager(nil, nil, windows.SC_MANAGER_CONNECT)
	if err != nil {
		return fmt.Errorf("open SCM: %w", err)
	}
	defer windows.CloseServiceHandle(scmHandle)

	namePtr, err := windows.UTF16PtrFromString(windowsServiceName)
	if err != nil {
		return err
	}
	svcHandle, err := windows.OpenService(scmHandle, namePtr, windows.SERVICE_QUERY_STATUS)
	if err != nil {
		if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
			fmt.Println("not_installed")
			return nil
		}
		return fmt.Errorf("open service %s: %w", windowsServiceName, err)
	}
	defer windows.CloseServiceHandle(svcHandle)

	var status windows.SERVICE_STATUS
	if err := windows.QueryServiceStatus(svcHandle, &status); err != nil {
		return fmt.Errorf("query service status: %w", err)
	}
	fmt.Println(windowsServiceStateLabel(svc.State(status.CurrentState)))
	return nil
}

func windowsServiceStateLabel(state svc.State) string {
	switch state {
	case svc.Stopped:
		return "stopped"
	case svc.StartPending:
		return "start_pending"
	case svc.StopPending:
		return "stop_pending"
	case svc.Running:
		return "running"
	case svc.ContinuePending:
		return "continue_pending"
	case svc.PausePending:
		return "pause_pending"
	case svc.Paused:
		return "paused"
	default:
		return "unknown"
	}
}
