package app

import (
	"context"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"runtime"
	"strings"
	"sync"
	"time"
	"video-master/database"
	"video-master/internal/appdata"
	"video-master/internal/lan"
	"video-master/services"
)

// HeadlessConfig configures the standalone cineinsightd headless daemon.
type HeadlessConfig struct {
	ListenAddr    string // HTTP Web/Desktop listen address (default "127.0.0.1:18090")
	IOSPort       int    // TLS iOS/MacFleet port (default 18445; <0 disables TLS listener)
	WebDir        string // Optional filesystem path to web/dist; overrides EmbeddedWebFS
	EmbeddedWebFS fs.FS  // Fallback embedded SPA filesystem
	AccessToken   string // Optional CINEINSIGHT_ACCESS_TOKEN override for LAN Web auth
	OpenBrowser   bool   // Open http://127.0.0.1:<port> on startup
	Output        io.Writer
}

// HeadlessDaemon owns the running headless App, HTTP Web/Desktop server, and TLS iOS server.
type HeadlessDaemon struct {
	App        *App
	API        *iosHTTPServer
	ListenAddr string
	IOSPort    int

	cancelWeb   context.CancelFunc
	webServer   *http.Server
	webListener net.Listener
	closeOnce   sync.Once
}

// StartHeadless initializes the database, headless App services, TLS :18445 server, and HTTP :18090 server.
func StartHeadless(ctx context.Context, cfg HeadlessConfig) (*HeadlessDaemon, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	out := cfg.Output
	if out == nil {
		out = os.Stderr
	}
	listenAddr := strings.TrimSpace(cfg.ListenAddr)
	if listenAddr == "" {
		listenAddr = "127.0.0.1:18090"
	}

	if err := database.Init(); err != nil {
		return nil, fmt.Errorf("数据库初始化失败: %w", err)
	}

	a := NewApp()
	if settings, err := a.settingsService.GetSettings(); err == nil {
		a.setLogEnabled(settings.LogEnabled)
		a.setPerformanceLogEnabled(settings.PerformanceLogsEnabled())
	}
	a.recoverVideoEditBeforeBindings(ctx)
	a.markInterruptedSubtitleJobs()
	if err := a.initializeBTLocal(); err != nil {
		log.Printf("Headless BT local recovery incomplete: %v", err)
	}
	if err := a.initializeFunctionalPolish(); err != nil {
		log.Printf("Headless functional polish init failed: %v", err)
	}
	a.startupHeadless(ctx)

	dataDir, err := appdata.Resolve()
	if err != nil {
		a.shutdown(context.Background())
		database.Close()
		return nil, fmt.Errorf("数据目录不可用: %w", err)
	}
	identity, err := lan.EnsureIOSIdentity(dataDir)
	if err != nil {
		a.shutdown(context.Background())
		database.Close()
		return nil, fmt.Errorf("配对身份初始化失败: %w", err)
	}

	// Start TLS :18445 server on boot only when mobile access is enabled (honors ShouldStart).
	if cfg.IOSPort >= 0 {
		_ = a.withShortFeedLifecycle(func() error {
			a.startIOSServerOnPortLocked(ctx, cfg.IOSPort)
			return nil
		})
	}
	// Dedicated iosHTTPServer instance for :18090 Web/Desktop listener so toggling
	// mobile access (:18445) never closes :18090's SSE stop channel.
	webAPI := newIOSHTTPServer(a, identity, cfg.IOSPort)
	webAPI.SetWebAccessToken(cfg.AccessToken)
	webAPI.SetIOSTLSDisabled(cfg.IOSPort < 0)

	webFS := resolveWebFS(cfg.WebDir, cfg.EmbeddedWebFS)
	ln, err := net.Listen("tcp", listenAddr)
	if err != nil {
		a.shutdown(context.Background())
		database.Close()
		return nil, fmt.Errorf("Web/Desktop 端口 %s 监听失败: %w", listenAddr, err)
	}

	actualAddr := ln.Addr().String()
	webAPI.SetWebLoopbackBypass(isLoopbackListenAddr(actualAddr))

	webCtx, cancelWeb := context.WithCancel(ctx)
	webSrv := &http.Server{
		BaseContext:       func(net.Listener) context.Context { return webCtx },
		Handler:           webAPI.WebHandler(webFS),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    32 << 10,
	}

	iosPort := 0
	if a.iosServer != nil && a.iosServer.isRunning() {
		iosPort = a.iosServer.Port()
	}

	fmt.Fprintf(out, "CineInsight daemon listening on http://%s (iOS TLS port: %d)\n", actualAddr, iosPort)
	if !isLoopbackListenAddr(actualAddr) && (a.shortFeedService == nil || !a.shortFeedService.HasPIN()) {
		if tok := webAPI.effectiveWebAccessToken(); tok != "" {
			fmt.Fprintf(out, "CineInsight LAN Access Token (no PIN configured): %s\n", tok)
		}
	}

	go func() {
		if serveErr := webSrv.Serve(ln); serveErr != nil && !errors.Is(serveErr, http.ErrServerClosed) {
			fmt.Fprintf(out, "Web HTTP server stopped with error: %v\n", serveErr)
		}
	}()

	if cfg.OpenBrowser {
		if _, port, splitErr := net.SplitHostPort(actualAddr); splitErr == nil {
			openBrowserURL(fmt.Sprintf("http://127.0.0.1:%s", port))
		}
	}

	return &HeadlessDaemon{
		App:         a,
		API:         webAPI,
		ListenAddr:  actualAddr,
		IOSPort:     iosPort,
		cancelWeb:   cancelWeb,
		webServer:   webSrv,
		webListener: ln,
	}, nil
}

// Shutdown gracefully stops HTTP/TLS listeners, App background services, and closes the database.
func (d *HeadlessDaemon) Shutdown(ctx context.Context) error {
	if d == nil {
		return nil
	}
	var shutdownErr error
	d.closeOnce.Do(func() {
		if ctx == nil {
			var cancel context.CancelFunc
			// Go's net/http.Server.Shutdown waits >5 integer Unix seconds (up to ~6s)
			// before closing StateNew preconnect sockets (Go issue 22682).
			ctx, cancel = context.WithTimeout(context.Background(), 8*time.Second)
			defer cancel()
		}
		if d.API != nil {
			d.API.CloseSSE()
		}
		if d.cancelWeb != nil {
			d.cancelWeb()
		}
		if d.webServer != nil {
			if err := d.webServer.Shutdown(ctx); err != nil {
				_ = d.webServer.Close()
				shutdownErr = err
			}
		}
		if d.App != nil {
			d.App.shutdown(ctx)
		}
		database.Close()
	})
	return shutdownErr
}

// RunHeadless starts the daemon and blocks until ctx is canceled, then shuts down cleanly.
func RunHeadless(ctx context.Context, cfg HeadlessConfig) error {
	daemon, err := StartHeadless(ctx, cfg)
	if err != nil {
		return err
	}
	<-ctx.Done()
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return daemon.Shutdown(shutdownCtx)
}

// startupHeadless initializes App services without requiring a Wails runtime context.
// Keeping a.ctx == nil ensures no Wails runtime.EventsEmit call can panic in headless mode.
func (a *App) startupHeadless(ctx context.Context) {
	if a.startupError != "" {
		return
	}
	backupCtx, backupCancel := context.WithCancel(ctx)
	a.backupCancel = backupCancel

	a.backupWG.Add(1)
	go func() {
		defer a.backupWG.Done()
		if backupCtx.Err() != nil {
			return
		}
		if err := a.videoService.ReconcileTrashEntries(); err != nil {
			log.Printf("Headless startup trash reconciliation failed err=%v", err)
		}
		if backupCtx.Err() != nil {
			return
		}
		if err := a.imageService.ReconcileImageTrashEntries(); err != nil {
			log.Printf("Headless startup image trash reconciliation failed err=%v", err)
		}
	}()
	emit := func(event string, data any) {}
	a.wireFunctionalPolish(emit)
	a.wireStartupHooks(emit)
	a.startDataCare(ctx, emit)
	a.startBT(ctx, emit)
	a.playbackQueueEmit = func(sequence uint64) {}
	if err := a.startPlaybackQueue(); err != nil {
		log.Printf("Headless playback queue startup failed: %v", services.WithoutAbsolutePaths(err))
	}
	a.resetSemanticIndexService()
	a.resetImageAITaggingService()
	a.rebuildMovieChartService()

	go func() {
		a.enhancement.RecoverOnStartup(ctx)
		if _, err := a.enhancement.SweepOrphanWorkdirs(ctx); err != nil {
			log.Printf("Headless enhancement workdir sweep failed err=%v", err)
		}
	}()
	go a.recoverVideoEdit(ctx)
	go func() {
		if !a.iinaProgress.Available() {
			return
		}
		if _, err := a.iinaProgress.Sync(); err != nil {
			log.Printf("Headless IINA progress sync failed err=%v", err)
		}
		if err := a.iinaProgress.StartWatching(); err != nil {
			log.Printf("Headless IINA progress watch failed err=%v", err)
		}
	}()
	a.enableCleanupConsolidationStart()
	a.startCleanupConsolidationRecovery()
	if _, err := a.tagService.SyncShortVideoTags(); err != nil {
		log.Printf("Headless short-video tag sync failed err=%v", err)
	}
	a.startDiagnosticOwner(ctx)
	a.watchlistService.StartEnrichment(ctx)
	services.StartVideoTitleSortKeyReconcile(ctx)
	services.SetLibraryMatchInputListener(a.watchlistService.TriggerLibraryMatchSoon)
	a.watchlistService.TriggerLibraryMatch("startup")
	a.jellyfinServer.Start()
	a.startBrowserBridge(ctx)

	if settings, err := a.settingsService.GetSettings(); err == nil {
		if settings.LibraryWatchEnabled {
			go func() {
				if backupCtx.Err() != nil {
					return
				}
				if err := a.configureLibraryWatcher(true); err != nil {
					log.Printf("Headless library watcher configuration failed err=%v", err)
				}
			}()
		}
		a.configureLocalMetadata(settings.LocalMetadataEnabled)
		a.backupWG.Add(1)
		go func() {
			defer a.backupWG.Done()
			if _, err := a.backupService.MaybeBackup(backupCtx); err != nil && backupCtx.Err() == nil {
				log.Printf("Headless automatic database backup failed err=%v", err)
			}
		}()
		a.backupWG.Add(1)
		go func() {
			defer a.backupWG.Done()
			a.backupService.StartPeriodic(backupCtx)
		}()
	}
	go a.triggerMediaPresenceCheck("startup")
	if _, err := a.subtitleSearchService.SyncSubtitleIndexNow(); err != nil {
		log.Printf("Headless subtitle index sync not scheduled err=%v", err)
	}
}

func resolveWebFS(webDir string, embedded fs.FS) fs.FS {
	webDir = strings.TrimSpace(webDir)
	if webDir != "" {
		if info, err := os.Stat(webDir); err == nil && info.IsDir() {
			return os.DirFS(webDir)
		}
	}
	return embedded
}

func isLoopbackListenAddr(addr string) bool {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		host = addr
	}
	host = strings.TrimSpace(host)
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		return false
	}
	return ip.Unmap().IsLoopback()
}

func openBrowserURL(target string) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", target)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", target)
	default:
		cmd = exec.Command("xdg-open", target)
	}
	_ = cmd.Start()
}
