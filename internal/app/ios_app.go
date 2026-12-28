package app

import (
	"context"
	"fmt"
	"log"
	"os"
	"strings"
	"time"
	"video-master/internal/appdata"
	"video-master/internal/lan"
	"video-master/services"
)

func iosServerName() string {
	host, err := os.Hostname()
	if err != nil {
		return "CineInsight"
	}
	host = strings.TrimSpace(strings.TrimSuffix(host, ".local"))
	if host == "" {
		return "CineInsight"
	}
	return host
}

// startIOSServerLocked starts the dedicated iOS HTTPS server on port 18445.
// Caller must hold shortFeedLifecycleMu (via withShortFeedLifecycle).
func (a *App) startIOSServerLocked(ctx context.Context) {
	a.startIOSServerOnPortLocked(ctx, lan.IOSViewerPort, false)
}

// startIOSServerOnPortLocked starts the dedicated iOS HTTPS server on the given port.
// When force is true (headless daemon startup), it starts even before mobile access is toggled on.
// Caller must hold shortFeedLifecycleMu (via withShortFeedLifecycle).
func (a *App) startIOSServerOnPortLocked(ctx context.Context, port int, force bool) {
	if !force && (a.shortFeedService == nil || !a.shortFeedService.ShouldStart()) {
		a.iosStartupError = ""
		return
	}
	if a.iosServer != nil && a.iosServer.isRunning() {
		return
	}
	dataDir, err := appdata.Resolve()
	if err != nil {
		a.iosStartupError = fmt.Sprintf("iOS 服务数据目录不可用: %v", err)
		log.Printf("iOS server not started: %s", a.iosStartupError)
		return
	}
	identity, err := lan.EnsureIOSIdentity(dataDir)
	if err != nil {
		a.iosStartupError = fmt.Sprintf("iOS 配对身份初始化失败: %v", err)
		log.Printf("iOS server not started: %s", a.iosStartupError)
		return
	}
	if ctx == nil {
		ctx = context.Background()
	}
	srv := newIOSHTTPServer(a, identity, port)
	if err := srv.Start(ctx); err != nil {
		a.iosStartupError = err.Error()
		log.Printf("iOS server startup failed: %s", a.iosStartupError)
		return
	}
	a.iosServer = srv
	a.iosStartupError = ""
	log.Printf("iOS server running port=%d", srv.Port())
}

// stopIOSServerLocked stops the running iOS HTTPS server if present.
// Caller must hold shortFeedLifecycleMu (via withShortFeedLifecycle).
func (a *App) stopIOSServerLocked() {
	srv := a.iosServer
	a.iosServer = nil
	a.iosStartupError = ""
	if srv == nil {
		return
	}
	stopCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := srv.Stop(stopCtx); err != nil {
		log.Printf("iOS server shutdown failed: %v", err)
	}
}

func (a *App) buildIOSPairingInfoLocked(enabled bool, identity *lan.IOSIdentity) services.IOSPairingInfo {
	lanHosts := lan.LANIPv4Hosts()
	if lanHosts == nil {
		lanHosts = []string{}
	}
	host := ""
	if len(lanHosts) > 0 {
		host = lanHosts[0]
	}
	port := lan.IOSViewerPort
	running := false
	errText := a.iosStartupError
	if a.iosServer != nil {
		running = a.iosServer.isRunning()
		if p := a.iosServer.Port(); p > 0 {
			port = p
		}
		if e := a.iosServer.lastError(); e != "" && errText == "" {
			errText = e
		}
	}
	serverName := iosServerName()
	pinSet := a.shortFeedService != nil && a.shortFeedService.HasPIN()
	info := services.IOSPairingInfo{
		Enabled:    enabled,
		Running:    running,
		Port:       port,
		Host:       host,
		LANHosts:   lanHosts,
		ServerName: serverName,
		PINSet:     pinSet,
		Error:      errText,
	}
	if !enabled || identity == nil {
		return info
	}
	info.Fingerprint = identity.FingerprintSHA256
	if host != "" {
		uri := lan.BuildIOSPairingURI(host, port, identity.Key, identity.FingerprintSHA256, serverName)
		info.PairingURI = uri
		if qr, err := lan.IOSPairingQRCodeDataURL(uri); err == nil {
			info.QRCode = qr
		}
	}
	return info
}

// GetIOSPairingInfo returns the iOS pairing state, ensuring credentials exist
// and starting the dedicated iOS HTTPS server when mobile access is enabled.
func (a *App) GetIOSPairingInfo() (services.IOSPairingInfo, error) {
	var info services.IOSPairingInfo
	err := a.withShortFeedLifecycle(func() error {
		enabled := a.shortFeedService != nil && a.shortFeedService.ShouldStart()
		if !enabled {
			info = a.buildIOSPairingInfoLocked(false, nil)
			return nil
		}
		dataDir, err := appdata.Resolve()
		if err != nil {
			return err
		}
		identity, err := lan.EnsureIOSIdentity(dataDir)
		if err != nil {
			return err
		}
		if a.iosServer == nil || !a.iosServer.isRunning() {
			a.startIOSServerLocked(a.backgroundContext())
		}
		if a.iosServer != nil && a.iosServer.identity != nil {
			identity = a.iosServer.identity
		}
		info = a.buildIOSPairingInfoLocked(true, identity)
		return nil
	})
	return info, err
}

// ResetIOSPairing rotates the iOS pairing token and self-signed TLS certificate,
// restarting the iOS HTTPS server if mobile access is enabled.
func (a *App) ResetIOSPairing() (services.IOSPairingInfo, error) {
	var info services.IOSPairingInfo
	err := a.withShortFeedLifecycle(func() error {
		dataDir, err := appdata.Resolve()
		if err != nil {
			return err
		}
		identity, err := lan.ResetIOSIdentity(dataDir)
		if err != nil {
			return err
		}
		a.stopIOSServerLocked()
		enabled := a.shortFeedService != nil && a.shortFeedService.ShouldStart()
		if enabled {
			a.startIOSServerLocked(a.backgroundContext())
			if a.iosServer != nil && a.iosServer.identity != nil {
				identity = a.iosServer.identity
			}
		}
		info = a.buildIOSPairingInfoLocked(enabled, identity)
		return nil
	})
	return info, err
}
