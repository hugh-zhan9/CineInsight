package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"video-master/internal/app"
	"video-master/internal/appdata"
	"video-master/internal/lan"
)

func envOrDefault(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func envIntOrDefault(key string, fallback int) int {
	raw := strings.TrimSpace(os.Getenv(key))
	if raw == "" {
		return fallback
	}
	v, err := strconv.Atoi(raw)
	if err != nil {
		return fallback
	}
	return v
}

func main() {
	if subcmd, rest, ok := parseServiceSubcommand(os.Args[1:]); ok {
		if err := runServiceSubcommand(subcmd, rest); err != nil {
			fmt.Fprintf(os.Stderr, "cineinsightd service %s error: %v\n", subcmd, err)
			os.Exit(1)
		}
		return
	}

	defaultListen := envOrDefault("CINEINSIGHT_LISTEN", defaultServiceListenAddr)
	defaultIOSPort := envIntOrDefault("CINEINSIGHT_IOS_PORT", lan.IOSViewerPort)
	defaultWebDir := envOrDefault("CINEINSIGHT_WEB_DIR", "")
	defaultDataDir := envOrDefault(appdata.EnvDataDir, "")
	accessToken := strings.TrimSpace(os.Getenv("CINEINSIGHT_ACCESS_TOKEN"))

	listenAddr := flag.String("listen", defaultListen, "HTTP listen address for Web/Desktop API & SPA (env: CINEINSIGHT_LISTEN)")
	iosPort := flag.Int("ios-port", defaultIOSPort, "TLS port for iOS / MacFleet clients (env: CINEINSIGHT_IOS_PORT; -1 disables)")
	webDir := flag.String("web-dir", defaultWebDir, "Optional directory serving built web/dist static files (env: CINEINSIGHT_WEB_DIR)")
	dataDir := flag.String("data-dir", defaultDataDir, "Override data directory for DB, thumbnails, and TLS identity (env: CINEINSIGHT_DATA_DIR)")
	openBrowser := flag.Bool("open-browser", false, "Open the local Web UI in the default browser on startup")
	serviceMode := flag.Bool("service", false, "Run as a Windows Service via Service Control Manager")
	shutdownEvent := flag.String("shutdown-event", "", "Windows named Win32 Event triggering graceful shutdown")
	flag.Parse()

	resolvedDataDir := strings.TrimSpace(*dataDir)
	if resolvedDataDir != "" {
		if err := os.Setenv(appdata.EnvDataDir, resolvedDataDir); err != nil {
			fmt.Fprintf(os.Stderr, "cineinsightd error: failed to set %s: %v\n", appdata.EnvDataDir, err)
			os.Exit(1)
		}
	}

	cfg := app.HeadlessConfig{
		ListenAddr:    *listenAddr,
		IOSPort:       *iosPort,
		WebDir:        *webDir,
		EmbeddedWebFS: embeddedWebDistFS(),
		AccessToken:   accessToken,
		OpenBrowser:   *openBrowser,
		Output:        os.Stderr,
	}

	isSvc, err := isWindowsServiceProcess()
	if err != nil {
		fmt.Fprintf(os.Stderr, "cineinsightd service detection warning: %v\n", err)
	}
	if *serviceMode || isSvc {
		cfg.OpenBrowser = false
		if err := runAsWindowsService(cfg, resolvedDataDir); err != nil {
			fmt.Fprintf(os.Stderr, "cineinsightd service error: %v\n", err)
			os.Exit(1)
		}
		return
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	if eventName := strings.TrimSpace(*shutdownEvent); eventName != "" {
		cleanupEvent, err := startShutdownEventWatcher(stop, eventName)
		if err != nil {
			fmt.Fprintf(os.Stderr, "cineinsightd shutdown-event error: %v\n", err)
			os.Exit(1)
		}
		defer cleanupEvent()
	}

	if err := app.RunHeadless(ctx, cfg); err != nil {
		fmt.Fprintf(os.Stderr, "cineinsightd error: %v\n", err)
		os.Exit(1)
	}
}
