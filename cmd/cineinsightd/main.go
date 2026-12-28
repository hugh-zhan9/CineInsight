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
	defaultListen := envOrDefault("CINEINSIGHT_LISTEN", "127.0.0.1:18090")
	defaultIOSPort := envIntOrDefault("CINEINSIGHT_IOS_PORT", lan.IOSViewerPort)
	defaultWebDir := envOrDefault("CINEINSIGHT_WEB_DIR", "")
	accessToken := strings.TrimSpace(os.Getenv("CINEINSIGHT_ACCESS_TOKEN"))

	listenAddr := flag.String("listen", defaultListen, "HTTP listen address for Web/Desktop API & SPA (env: CINEINSIGHT_LISTEN)")
	iosPort := flag.Int("ios-port", defaultIOSPort, "TLS port for iOS / MacFleet clients (env: CINEINSIGHT_IOS_PORT; -1 disables)")
	webDir := flag.String("web-dir", defaultWebDir, "Optional directory serving built web/dist static files (env: CINEINSIGHT_WEB_DIR)")
	openBrowser := flag.Bool("open-browser", false, "Open the local Web UI in the default browser on startup")
	flag.Parse()

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	cfg := app.HeadlessConfig{
		ListenAddr:    *listenAddr,
		IOSPort:       *iosPort,
		WebDir:        *webDir,
		EmbeddedWebFS: embeddedWebDistFS(),
		AccessToken:   accessToken,
		OpenBrowser:   *openBrowser,
		Output:        os.Stderr,
	}

	if err := app.RunHeadless(ctx, cfg); err != nil {
		fmt.Fprintf(os.Stderr, "cineinsightd error: %v\n", err)
		os.Exit(1)
	}
}
