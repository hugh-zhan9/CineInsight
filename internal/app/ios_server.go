package app

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"
	"video-master/database"
	"video-master/internal/lan"
	"video-master/internal/mobile"
	"video-master/models"
	"video-master/services"
)

const (
	iosAPIPrefix           = "/api/ios/v1/"
	iosMaxRequestBodyBytes = 2 << 20
	iosImageSearchMaxBytes = 28 << 20

	webAuthMaxFailures   = 5
	webAuthLockout       = 60 * time.Second
	webAuthFailureWindow = 10 * time.Minute
	webAuthFailureCap    = 1024
)

type iosListenerModeKey struct{}

type webTokenSession struct {
	expiresAt time.Time
	tokenTag  string
}

type webAuthFailure struct {
	attempts    int
	lastAttempt time.Time
	lockedUntil time.Time
}

type iosHTTPServer struct {
	app      *App
	identity *lan.IOSIdentity
	port     int

	mu                sync.RWMutex
	server            *http.Server
	listener          net.Listener
	bonjour           *lan.BonjourAdvertiser
	running           bool
	lastErr           string
	sseStop           chan struct{}
	sseOnce           sync.Once
	webAccessToken    string
	webLoopbackBypass bool
	iosTLSDisabled    bool

	webAuthMu   sync.Mutex
	webSessions map[string]webTokenSession
	webFailures map[string]*webAuthFailure
}

func newIOSHTTPServer(app *App, identity *lan.IOSIdentity, port int) *iosHTTPServer {
	if port < 0 {
		port = lan.IOSViewerPort
	}
	return &iosHTTPServer{
		app:               app,
		identity:          identity,
		port:              port,
		sseStop:           make(chan struct{}),
		webLoopbackBypass: true,
		webSessions:       map[string]webTokenSession{},
		webFailures:       map[string]*webAuthFailure{},
	}
}

func (s *iosHTTPServer) SetWebAccessToken(token string) {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.webAccessToken = strings.TrimSpace(token)
	s.mu.Unlock()
}

func (s *iosHTTPServer) SetWebLoopbackBypass(enabled bool) {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.webLoopbackBypass = enabled
	s.mu.Unlock()
}

func (s *iosHTTPServer) webLoopbackBypassEnabled() bool {
	if s == nil {
		return false
	}
	s.mu.RLock()
	enabled := s.webLoopbackBypass
	s.mu.RUnlock()
	return enabled
}

func (s *iosHTTPServer) SetIOSTLSDisabled(disabled bool) {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.iosTLSDisabled = disabled
	s.mu.Unlock()
}

func (s *iosHTTPServer) isIOSTLSDisabled() bool {
	if s == nil {
		return false
	}
	s.mu.RLock()
	disabled := s.iosTLSDisabled
	s.mu.RUnlock()
	return disabled
}

// CloseSSE terminates any active /api/ios/v1/events streams owned by this server instance.
func (s *iosHTTPServer) CloseSSE() {
	if s == nil {
		return
	}
	s.mu.Lock()
	s.sseOnce.Do(func() {
		if s.sseStop != nil {
			close(s.sseStop)
		}
	})
	s.mu.Unlock()
}

func (s *iosHTTPServer) effectiveWebAccessToken() string {
	if s == nil {
		return ""
	}
	s.mu.RLock()
	tok := s.webAccessToken
	id := s.identity
	s.mu.RUnlock()
	if tok != "" {
		return tok
	}
	if id != nil {
		return strings.TrimSpace(id.Key)
	}
	return ""
}

func (s *iosHTTPServer) webAccessTokenValid(provided string) bool {
	provided = strings.TrimSpace(provided)
	if s == nil || provided == "" {
		return false
	}
	s.mu.RLock()
	tok := s.webAccessToken
	id := s.identity
	s.mu.RUnlock()
	if tok != "" && subtle.ConstantTimeCompare([]byte(provided), []byte(tok)) == 1 {
		return true
	}
	if id != nil && id.Key != "" && subtle.ConstantTimeCompare([]byte(provided), []byte(id.Key)) == 1 {
		return true
	}
	return false
}

func (s *iosHTTPServer) webTokenTag() string {
	s.mu.RLock()
	tok := s.webAccessToken
	key := ""
	if s.identity != nil {
		key = s.identity.Key
	}
	s.mu.RUnlock()
	sum := sha256.Sum256([]byte(tok + "\x00" + key))
	return hex.EncodeToString(sum[:8])
}

func webSessionKey(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func (s *iosHTTPServer) newWebSession(now time.Time) (string, error) {
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		return "", err
	}
	token := hex.EncodeToString(raw)
	tag := s.webTokenTag()
	s.webAuthMu.Lock()
	defer s.webAuthMu.Unlock()
	if s.webSessions == nil {
		s.webSessions = map[string]webTokenSession{}
	}
	for k, sess := range s.webSessions {
		if !sess.expiresAt.After(now) {
			delete(s.webSessions, k)
		}
	}
	s.webSessions[webSessionKey(token)] = webTokenSession{
		expiresAt: now.Add(mobile.IOSSessionTTL),
		tokenTag:  tag,
	}
	return token, nil
}

func (s *iosHTTPServer) validWebSession(token string, now time.Time) bool {
	token = strings.TrimSpace(token)
	if s == nil || token == "" {
		return false
	}
	tag := s.webTokenTag()
	key := webSessionKey(token)
	s.webAuthMu.Lock()
	defer s.webAuthMu.Unlock()
	sess, ok := s.webSessions[key]
	if !ok {
		return false
	}
	if !sess.expiresAt.After(now) {
		delete(s.webSessions, key)
		return false
	}
	return subtle.ConstantTimeCompare([]byte(sess.tokenTag), []byte(tag)) == 1
}

func (s *iosHTTPServer) checkWebAuthRateLimit(remoteAddr string, now time.Time) (int, bool) {
	key := lan.ClientKey(remoteAddr)
	s.webAuthMu.Lock()
	defer s.webAuthMu.Unlock()
	f, ok := s.webFailures[key]
	if !ok {
		return 0, true
	}
	if f.lockedUntil.After(now) {
		secs := int(f.lockedUntil.Sub(now).Seconds()) + 1
		if secs < 1 {
			secs = 1
		}
		return secs, false
	}
	return 0, true
}

func (s *iosHTTPServer) recordWebAuthFailure(remoteAddr string, now time.Time) (bool, int) {
	key := lan.ClientKey(remoteAddr)
	s.webAuthMu.Lock()
	defer s.webAuthMu.Unlock()
	if s.webFailures == nil {
		s.webFailures = map[string]*webAuthFailure{}
	}
	f, ok := s.webFailures[key]
	if !ok {
		if len(s.webFailures) >= webAuthFailureCap {
			var oldestKey string
			var oldestTime time.Time
			for k, v := range s.webFailures {
				if oldestKey == "" || v.lastAttempt.Before(oldestTime) {
					oldestKey = k
					oldestTime = v.lastAttempt
				}
			}
			if oldestKey != "" {
				delete(s.webFailures, oldestKey)
			}
		}
		f = &webAuthFailure{}
		s.webFailures[key] = f
	}
	if now.Sub(f.lastAttempt) > webAuthFailureWindow {
		f.attempts = 0
	}
	f.attempts++
	f.lastAttempt = now
	if f.attempts >= webAuthMaxFailures {
		f.lockedUntil = now.Add(webAuthLockout)
		f.attempts = 0
		return true, int(webAuthLockout / time.Second)
	}
	return false, 0
}

func (s *iosHTTPServer) clearWebAuthFailure(remoteAddr string) {
	key := lan.ClientKey(remoteAddr)
	s.webAuthMu.Lock()
	delete(s.webFailures, key)
	s.webAuthMu.Unlock()
}

func isLoopbackHostHeader(hostHeader string) bool {
	h := strings.TrimSpace(hostHeader)
	if h == "" {
		return false
	}
	if parsedHost, _, err := net.SplitHostPort(h); err == nil {
		h = parsedHost
	} else {
		h = strings.TrimPrefix(strings.TrimSuffix(h, "]"), "[")
	}
	if strings.EqualFold(h, "localhost") {
		return true
	}
	addr, err := netip.ParseAddr(h)
	if err != nil {
		return false
	}
	return addr.Unmap().IsLoopback()
}

func isDirectLoopbackRequest(r *http.Request) bool {
	if r == nil {
		return false
	}
	if strings.TrimSpace(r.Header.Get("X-Forwarded-For")) != "" ||
		strings.TrimSpace(r.Header.Get("Forwarded")) != "" ||
		strings.TrimSpace(r.Header.Get("X-Real-IP")) != "" {
		return false
	}
	if !isLoopbackHostHeader(r.Host) {
		return false
	}
	host := r.RemoteAddr
	if h, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		host = h
	}
	addr, err := netip.ParseAddr(host)
	if err != nil {
		return false
	}
	return addr.Unmap().IsLoopback()
}

// validateWebMutationGuards blocks browser CSRF / cross-origin simple POSTs on :18090.
// Native clients (URLSession) omit Sec-Fetch-Site/Origin and send application/json.
func validateWebMutationGuards(w http.ResponseWriter, r *http.Request) bool {
	if r.Method == http.MethodGet || r.Method == http.MethodHead || r.Method == http.MethodOptions {
		return true
	}
	if sfs := strings.ToLower(strings.TrimSpace(r.Header.Get("Sec-Fetch-Site"))); sfs != "" {
		if sfs != "same-origin" && sfs != "none" {
			writeIOSError(w, http.StatusForbidden, "forbidden_origin", "拒绝跨站修改请求")
			return false
		}
	}
	if strings.TrimSpace(r.Header.Get("Origin")) != "" || strings.TrimSpace(r.Header.Get("Referer")) != "" {
		if !lan.SameOriginMutation(r) {
			writeIOSError(w, http.StatusForbidden, "forbidden_origin", "请求来源与当前服务地址不匹配")
			return false
		}
	}
	hasBody := r.ContentLength > 0 || len(r.TransferEncoding) > 0
	if hasBody && r.URL.Path != "/api/ios/v1/search/by-image" {
		ct := strings.TrimSpace(r.Header.Get("Content-Type"))
		mediaType, _, err := mime.ParseMediaType(ct)
		if err != nil || !strings.EqualFold(mediaType, "application/json") {
			writeIOSError(w, http.StatusUnsupportedMediaType, "unsupported_media_type", "请求体 Content-Type 必须为 application/json")
			return false
		}
	}
	return true
}

func isWebListenerRequest(r *http.Request) bool {
	if r == nil {
		return false
	}
	v, _ := r.Context().Value(iosListenerModeKey{}).(string)
	return v == "web"
}

func webAccessTokenFromHeader(r *http.Request) string {
	if tok := strings.TrimSpace(r.Header.Get("X-CineInsight-Access-Token")); tok != "" {
		return tok
	}
	authz := strings.TrimSpace(r.Header.Get("Authorization"))
	if len(authz) > 7 && strings.EqualFold(authz[:7], "Bearer ") {
		return strings.TrimSpace(authz[7:])
	}
	return ""
}

func (s *iosHTTPServer) Port() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.port
}

func (s *iosHTTPServer) isRunning() bool {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.running
}

func (s *iosHTTPServer) lastError() string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.lastErr
}

func (s *iosHTTPServer) Start(ctx context.Context) error {
	if s == nil || s.identity == nil {
		return errors.New("iOS 服务器配置无效")
	}
	cert, err := tls.LoadX509KeyPair(s.identity.CertPath, s.identity.KeyPath)
	if err != nil {
		return fmt.Errorf("加载 iOS TLS 证书失败: %w", err)
	}

	s.mu.Lock()
	if s.server != nil {
		s.mu.Unlock()
		return nil
	}
	addr := net.JoinHostPort("0.0.0.0", strconv.Itoa(s.port))
	rawListener, err := net.Listen("tcp4", addr)
	if err != nil {
		s.lastErr = fmt.Sprintf("iOS 服务端口 %d 不可用: %v", s.port, err)
		s.mu.Unlock()
		return errors.New(s.lastErr)
	}
	if tcpAddr, ok := rawListener.Addr().(*net.TCPAddr); ok {
		s.port = tcpAddr.Port
	}
	tlsListener := tls.NewListener(rawListener, &tls.Config{
		MinVersion:   tls.VersionTLS12,
		Certificates: []tls.Certificate{cert},
	})
	srv := &http.Server{
		Handler:           s.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    32 << 10,
	}
	stopCh := make(chan struct{})
	s.listener = tlsListener
	s.server = srv
	s.running = true
	s.lastErr = ""
	s.sseStop = stopCh
	s.sseOnce = sync.Once{}
	port := s.port
	s.mu.Unlock()

	if ctx != nil && ctx.Done() != nil {
		go func() {
			select {
			case <-ctx.Done():
				shutdownCtx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
				defer cancel()
				_ = s.Stop(shutdownCtx)
			case <-stopCh:
			}
		}()
	}

	go func() {
		if err := srv.Serve(tlsListener); err != nil && !errors.Is(err, http.ErrServerClosed) {
			s.mu.Lock()
			if s.server != srv {
				s.mu.Unlock()
				return
			}
			adv := s.bonjour
			s.bonjour = nil
			s.running = false
			s.lastErr = err.Error()
			s.mu.Unlock()
			_ = adv.Close()
		}
	}()

	go func() {
		txt, err := lan.BuildIOSBonjourTXTRecord(s.identity.FingerprintSHA256)
		if err != nil {
			log.Printf("iOS Bonjour TXT record failed: %v", err)
			return
		}
		adv, err := lan.StartBonjourAdvertise(iosServerName(), lan.IOSBonjourServiceType, port, txt)
		if err != nil {
			log.Printf("iOS Bonjour registration failed: %v", err)
			return
		}
		// Stop or a restart may have overtaken the DNS-SD registration.
		s.mu.Lock()
		if !s.running || s.server != srv {
			s.mu.Unlock()
			_ = adv.Close()
			return
		}
		s.bonjour = adv
		s.mu.Unlock()
	}()
	return nil
}

func (s *iosHTTPServer) Stop(ctx context.Context) error {
	if s == nil {
		return nil
	}
	s.mu.Lock()
	srv := s.server
	adv := s.bonjour
	s.bonjour = nil
	s.server = nil
	s.listener = nil
	s.running = false
	s.sseOnce.Do(func() {
		if s.sseStop != nil {
			close(s.sseStop)
		}
	})
	s.mu.Unlock()
	_ = adv.Close()
	if srv == nil {
		return nil
	}
	if err := srv.Shutdown(ctx); err != nil {
		_ = srv.Close()
		return err
	}
	return nil
}

func (s *iosHTTPServer) Handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if rejectRemoteVideoEdit(w, r) {
			return
		}
		if !lan.RemoteAllowed(r.RemoteAddr) && !lan.TailnetRemoteAllowed(r.RemoteAddr) {
			writeIOSError(w, http.StatusForbidden, "lan_only", "仅允许局域网访问")
			return
		}
		if !s.pairedTokenValid(r.Header.Get("X-CineInsight-iOS")) {
			writeIOSError(w, http.StatusForbidden, "pair_required", "设备未配对，请重新扫描桌面二维码")
			return
		}
		if !iosPINExemptPath(r.URL) {
			if !s.authorizePIN(w, r) {
				return
			}
		}
		s.dispatch(w, r)
	})
}

// WebHandler returns the HTTP handler for the :18090 Web/Desktop listener.
// Non-/api/ paths serve static SPA assets with index.html fallback.
// Direct loopback requests without proxy forwarding headers bypass pairing token checks
// (still enforcing PIN when configured). Non-loopback requests require PIN or Access Token auth.
func (s *iosHTTPServer) WebHandler(webFS fs.FS) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.URL.Path, "/api/") {
			serveWebSPA(w, r, webFS)
			return
		}
		if !strings.HasPrefix(r.URL.Path, iosAPIPrefix) {
			writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
			return
		}
		r = r.WithContext(context.WithValue(r.Context(), iosListenerModeKey{}, "web"))
		if !validateWebMutationGuards(w, r) || rejectRemoteVideoEdit(w, r) {
			return
		}
		if iosPINExemptPath(r.URL) {
			s.dispatch(w, r)
			return
		}
		if s.webLoopbackBypassEnabled() && isDirectLoopbackRequest(r) {
			if !s.authorizeWebLoopback(w, r) {
				return
			}
			s.dispatch(w, r)
			return
		}
		if !s.authorizeWebRemote(w, r) {
			return
		}
		s.dispatch(w, r)
	})
}

func (s *iosHTTPServer) authorizeWebLoopback(w http.ResponseWriter, r *http.Request) bool {
	if s.validWebSession(iosSessionTokenFromRequest(r), time.Now()) {
		return true
	}
	return s.authorizePIN(w, r)
}

func (s *iosHTTPServer) authorizeWebRemote(w http.ResponseWriter, r *http.Request) bool {
	tok := iosSessionTokenFromRequest(r)
	if s.validWebSession(tok, time.Now()) {
		return true
	}
	pinRequired := false
	pinAuth := false
	if s.app != nil && s.app.shortFeedService != nil {
		req, auth, _, _, err := s.app.shortFeedService.IOSPINStatus(tok)
		if err != nil {
			w.Header().Set("Cache-Control", "no-store")
			writeIOSError(w, http.StatusServiceUnavailable, "auth_unavailable", "暂时无法校验访问权限")
			return false
		}
		pinRequired = req
		pinAuth = auth
	}
	if pinRequired {
		if pinAuth {
			return true
		}
		w.Header().Set("Cache-Control", "no-store")
		writeIOSError(w, http.StatusUnauthorized, "pin_required", "需要输入访问 PIN")
		return false
	}
	if s.pairedTokenValid(r.Header.Get("X-CineInsight-iOS")) || s.webAccessTokenValid(webAccessTokenFromHeader(r)) {
		return true
	}
	w.Header().Set("Cache-Control", "no-store")
	writeIOSError(w, http.StatusUnauthorized, "token_required", "需要输入访问令牌")
	return false
}

func serveWebSPA(w http.ResponseWriter, r *http.Request, webFS fs.FS) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "Method Not Allowed", http.StatusMethodNotAllowed)
		return
	}
	if webFS == nil {
		http.NotFound(w, r)
		return
	}
	cleaned := path.Clean("/" + r.URL.Path)
	rel := strings.TrimPrefix(cleaned, "/")
	if rel != "" && !strings.Contains(rel, "..") {
		if info, err := fs.Stat(webFS, rel); err == nil && !info.IsDir() {
			if strings.HasPrefix(rel, "assets/") {
				w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
			}
			http.ServeFileFS(w, r, webFS, rel)
			return
		}
	}
	// SPA client-route fallback to index.html
	if _, err := fs.Stat(webFS, "index.html"); err != nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Cache-Control", "no-cache")
	http.ServeFileFS(w, r, webFS, "index.html")
}

func (s *iosHTTPServer) pairedTokenValid(provided string) bool {
	if s == nil || s.identity == nil || s.identity.Key == "" || provided == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(provided), []byte(s.identity.Key)) == 1
}

func iosPINExemptPath(u *url.URL) bool {
	if u == nil || u.RawPath != "" {
		return false
	}
	p := u.Path
	if strings.ContainsAny(p, "%\\") {
		return false
	}
	cleaned := path.Clean("/" + p)
	if p != cleaned {
		return false
	}
	switch cleaned {
	case "/api/ios/v1/ping", "/api/ios/v1/auth", "/api/ios/v1/auth/status":
		return true
	}
	return false
}

func iosSessionTokenFromRequest(r *http.Request) string {
	if token := strings.TrimSpace(r.Header.Get("X-CineInsight-Session")); token != "" {
		return token
	}
	if cookie, err := r.Cookie(mobile.IOSSessionCookieName); err == nil {
		return strings.TrimSpace(cookie.Value)
	}
	return ""
}

func (s *iosHTTPServer) authorizePIN(w http.ResponseWriter, r *http.Request) bool {
	if s.app == nil || s.app.shortFeedService == nil {
		return true
	}
	pinRequired, authenticated, _, _, err := s.app.shortFeedService.IOSPINStatus(iosSessionTokenFromRequest(r))
	if err != nil {
		w.Header().Set("Cache-Control", "no-store")
		writeIOSError(w, http.StatusServiceUnavailable, "auth_unavailable", "暂时无法校验访问权限")
		return false
	}
	if !pinRequired || authenticated {
		return true
	}
	w.Header().Set("Cache-Control", "no-store")
	writeIOSError(w, http.StatusUnauthorized, "pin_required", "需要输入访问 PIN")
	return false
}

func (s *iosHTTPServer) dispatch(w http.ResponseWriter, r *http.Request) {
	if !strings.HasPrefix(r.URL.Path, iosAPIPrefix) {
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
		return
	}
	route := strings.TrimPrefix(r.URL.Path, iosAPIPrefix)

	switch {
	case route == "ping":
		s.handlePing(w, r)
	case route == "auth/status":
		s.handleAuthStatus(w, r)
	case route == "auth":
		s.handleAuth(w, r)
	case strings.HasPrefix(route, "video-edit/"):
		s.handleVideoEdit(w, r, strings.TrimPrefix(route, "video-edit/"))
	case route == "events":
		s.handleEventsSSE(w, r)

	// Discover routes (ios_api_discover.go)
	case route == "home":
		s.handleHome(w, r)
	case route == "home/tonight/refresh":
		s.handleHomeTonightRefresh(w, r)
	case route == "recap":
		s.handleRecap(w, r)
	case route == "insights":
		s.handleInsights(w, r)
	case route == "anniversaries":
		s.handleAnniversaries(w, r)
	case route == "explore/open":
		s.handleExploreOpen(w, r)
	case route == "explore/items":
		s.handleExploreItems(w, r)
	case route == "explore/update":
		s.handleExploreUpdate(w, r)
	case route == "short-feed/scopes":
		s.handleShortFeedScopes(w, r)
	case route == "short-feed/next":
		s.handleShortFeedNext(w, r)
	case route == "watchlist" || strings.HasPrefix(route, "watchlist/"):
		s.handleWatchlist(w, r, route)
	case route == "charts" || strings.HasPrefix(route, "charts/"):
		s.handleCharts(w, r, route)
	case route == "watched":
		s.handleWatched(w, r)
	case route == "diary" || strings.HasPrefix(route, "diary/"):
		s.handleDiary(w, r, route)

	// Library routes (ios_api_library.go)
	case route == "videos/query":
		s.handleVideosQuery(w, r)
	case route == "videos/random":
		s.handleVideosRandom(w, r)
	case strings.HasPrefix(route, "videos/"):
		if s.tryHandleDesktopVideoRoute(w, r, strings.TrimPrefix(route, "videos/")) {
			return
		}
		s.handleVideoByID(w, r, strings.TrimPrefix(route, "videos/"))
	case route == "views" || strings.HasPrefix(route, "views/"):
		s.handleViews(w, r, route)
	case route == "images/query":
		s.handleImagesQuery(w, r)
	case route == "images/map":
		s.handleImagesMap(w, r)
	case route == "images/map/cluster":
		s.handleImagesMapCluster(w, r)
	case route == "cleanup/status", route == "cleanup/start", route == "cleanup/cancel", route == "cleanup/dismiss", route == "cleanup/execute":
		s.handleDesktopCleanup(w, r, route)
	case route == "images/lossless/status", route == "images/lossless/preview", route == "images/lossless/start",
		route == "images/lossless/cancel", route == "images/lossless/single":
		s.handleDesktopLossless(w, r, route)
	case strings.HasPrefix(route, "images/"):
		s.handleImageByID(w, r, strings.TrimPrefix(route, "images/"))
	case route == "tags":
		s.handleTags(w, r)
	case route == "people" || strings.HasPrefix(route, "people/"):
		if s.tryHandleDesktopPeopleRoute(w, r, route) {
			return
		}
		s.handlePeople(w, r, route)
	case route == "collections" || strings.HasPrefix(route, "collections/"):
		if s.tryHandleDesktopCollectionsRoute(w, r, route) {
			return
		}
		s.handleCollections(w, r, route)
	case route == "search":
		s.handleSearch(w, r)
	case route == "search/by-image":
		s.handleSearchByImage(w, r)
	case route == "trash":
		s.handleTrashList(w, r)
	case route == "trash/restore":
		s.handleTrashRestore(w, r)

	// Media routes (ios_api_media.go)
	case strings.HasPrefix(route, "media/video/"):
		s.handleMediaVideo(w, r, strings.TrimPrefix(route, "media/video/"))
	case strings.HasPrefix(route, "media/image/"):
		s.handleMediaImage(w, r, strings.TrimPrefix(route, "media/image/"))
	case strings.HasPrefix(route, "thumb/video/"):
		s.handleThumbVideo(w, r, strings.TrimPrefix(route, "thumb/video/"))
	case strings.HasPrefix(route, "thumb/image/"):
		s.handleThumbImage(w, r, strings.TrimPrefix(route, "thumb/image/"))
	case strings.HasPrefix(route, "thumb/person/"):
		s.handleThumbPerson(w, r, strings.TrimPrefix(route, "thumb/person/"))
	case strings.HasPrefix(route, "thumb/collection/"):
		s.handleThumbCollection(w, r, strings.TrimPrefix(route, "thumb/collection/"))
	case strings.HasPrefix(route, "thumb/chart/"):
		s.handleThumbChart(w, r, strings.TrimPrefix(route, "thumb/chart/"))
	case strings.HasPrefix(route, "thumb/watchlist/"):
		s.handleThumbWatchlist(w, r, strings.TrimPrefix(route, "thumb/watchlist/"))

	// Console routes (ios_api_console.go)
	case route == "tasks":
		s.handleTasks(w, r)
	case route == "tasks/action":
		s.handleTasksAction(w, r)
	case route == "queue":
		s.handleQueue(w, r)
	case route == "queue/edit":
		s.handleQueueEdit(w, r)
	case route == "remote/play":
		s.handleRemotePlay(w, r)
	case route == "remote/control":
		s.handleRemoteControl(w, r)
	case route == "bt/status":
		s.handleBTStatus(w, r)
	case route == "bt/search":
		s.handleBTSearch(w, r)
	case strings.HasPrefix(route, "bt/detail/"):
		s.handleBTDetail(w, r, strings.TrimPrefix(route, "bt/detail/"))
	case strings.HasPrefix(route, "bt/poster/"):
		s.handleBTPoster(w, r, strings.TrimPrefix(route, "bt/poster/"))
	case strings.HasPrefix(route, "bt/detail-image/"):
		s.handleBTDetailImage(w, r, strings.TrimPrefix(route, "bt/detail-image/"))
	case route == "bt/preview":
		s.handleBTPreview(w, r)
	case route == "bt/submit":
		s.handleBTSubmit(w, r)
	case route == "bt/control":
		s.handleBTControl(w, r)
	case route == "downloads":
		s.handleDownloads(w, r)
	case strings.HasPrefix(route, "downloads/browser/"):
		s.handleBrowserDownloadAction(w, r, strings.TrimPrefix(route, "downloads/browser/"))

	// Desktop & Web extension routes (ios_api_desktop.go)
	case route == "settings":
		s.handleDesktopSettings(w, r)
	case route == "ai/probe":
		s.handleDesktopAIProbe(w, r)
	case route == "directories" || strings.HasPrefix(route, "directories/"):
		s.handleDesktopDirectories(w, r, route)
	case route == "fs/browse":
		s.handleDesktopFSBrowse(w, r)
	case route == "inbox":
		s.handleDesktopInbox(w, r)
	case route == "inbox/ai-tags":
		s.handleDesktopInboxAITags(w, r)
	case route == "mobile-access":
		s.handleDesktopMobileAccess(w, r)
	case route == "backups":
		s.handleDesktopBackups(w, r)

	default:
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
	}
}

func (s *iosHTTPServer) iosCapabilities(r *http.Request) map[string]bool {
	semanticAvailable := false
	sceneAvailable := false
	btEnabled := false
	enhancementAvailable := false
	videoEditAvailable := false
	if s.app != nil {
		if videoEditLocal(r) {
			_, err := s.app.videoEditService()
			videoEditAvailable = err == nil
		}
		if svc := s.app.semanticIndexService(); svc != nil {
			semanticAvailable = svc.Status().Available
		}
		if s.app.sceneSearch != nil {
			sceneAvailable = s.app.sceneSearch.ImageAvailable()
		}
		if s.app.bt != nil {
			if conn, err := s.app.GetBTConnection(); err == nil {
				btEnabled = conn.Enabled
			}
		}
		if s.app.enhancement != nil {
			enhancementAvailable = s.app.enhancement.Capability().Available
		}
	}
	return map[string]bool{
		"semantic_search":       semanticAvailable,
		"scene_search":          sceneAvailable,
		"bt_enabled":            btEnabled,
		"enhancement_available": enhancementAvailable,
		"video_edit":            videoEditAvailable,
	}
}

func (s *iosHTTPServer) handlePing(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	pinRequired := false
	pinAuthenticated := true
	if s.app != nil && s.app.shortFeedService != nil {
		if req, auth, _, _, err := s.app.shortFeedService.IOSPINStatus(iosSessionTokenFromRequest(r)); err == nil {
			pinRequired = req
			pinAuthenticated = auth
		}
	}
	lanHosts := lan.LANIPv4Hosts()
	if lanHosts == nil {
		lanHosts = []string{}
	}
	port := s.Port()
	if port == 0 {
		port = lan.IOSViewerPort
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ok":                true,
		"server_name":       iosServerName(),
		"version":           "1.0",
		"port":              port,
		"pin_required":      pinRequired,
		"pin_authenticated": pinAuthenticated,
		"local_host":        lan.LocalHostname(),
		"lan_hosts":         lanHosts,
		"tailnet_hosts":     lan.TailnetIPv4Hosts(),
		"server_time":       time.Now().UTC().Format(time.RFC3339),
		"capabilities":      s.iosCapabilities(r),
	})
}

func (s *iosHTTPServer) handleAuthStatus(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	tok := iosSessionTokenFromRequest(r)
	isWeb := isWebListenerRequest(r)
	directLoopback := s.webLoopbackBypassEnabled() && isDirectLoopbackRequest(r)

	pinRequired := false
	pinAuth := true
	loginLocked := false
	lockedUntil := ""
	if s.app != nil && s.app.shortFeedService != nil {
		req, auth, locked, until, err := s.app.shortFeedService.IOSPINStatus(tok)
		if err != nil {
			writeIOSError(w, http.StatusServiceUnavailable, "auth_unavailable", "暂时无法校验访问权限")
			return
		}
		pinRequired = req
		pinAuth = auth
		loginLocked = locked
		lockedUntil = until
	}

	tokenRequired := isWeb && !directLoopback && !pinRequired
	webSessOK := s.validWebSession(tok, time.Now())
	var authenticated bool
	switch {
	case !isWeb:
		authenticated = pinAuth
	case directLoopback:
		authenticated = !pinRequired || pinAuth || webSessOK
	case pinRequired:
		authenticated = pinAuth || webSessOK
	default:
		authenticated = webSessOK || s.pairedTokenValid(r.Header.Get("X-CineInsight-iOS")) || s.webAccessTokenValid(webAccessTokenFromHeader(r))
	}

	writeIOSJSON(w, http.StatusOK, map[string]any{
		"pin_required":   pinRequired,
		"token_required": tokenRequired,
		"authenticated":  authenticated,
		"login_locked":   loginLocked,
		"locked_until":   lockedUntil,
		"server_name":    iosServerName(),
		"capabilities":   s.iosCapabilities(r),
	})
}

func (s *iosHTTPServer) handleAuth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	var body struct {
		PIN         string `json:"pin"`
		AccessToken string `json:"access_token"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}

	if strings.TrimSpace(body.AccessToken) != "" {
		now := time.Now()
		if retryAfter, allowed := s.checkWebAuthRateLimit(r.RemoteAddr, now); !allowed {
			w.Header().Set("Retry-After", strconv.Itoa(retryAfter))
			writeIOSError(w, http.StatusTooManyRequests, "token_locked", "尝试次数过多，请稍后再试")
			return
		}
		if !s.webAccessTokenValid(body.AccessToken) {
			if locked, retryAfter := s.recordWebAuthFailure(r.RemoteAddr, now); locked {
				w.Header().Set("Retry-After", strconv.Itoa(retryAfter))
				writeIOSError(w, http.StatusTooManyRequests, "token_locked", "尝试次数过多，请稍后再试")
				return
			}
			writeIOSError(w, http.StatusUnauthorized, "token_invalid", "访问令牌不正确")
			return
		}
		s.clearWebAuthFailure(r.RemoteAddr)
		token, err := s.newWebSession(now)
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "session_failed", "登录失败，请重试")
			return
		}
		http.SetCookie(w, &http.Cookie{
			Name:     mobile.IOSSessionCookieName,
			Value:    token,
			Path:     "/",
			MaxAge:   int(mobile.IOSSessionTTL / time.Second),
			HttpOnly: true,
			Secure:   r.TLS != nil,
			SameSite: http.SameSiteStrictMode,
		})
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"ok":            true,
			"authenticated": true,
			"session_token": token,
			"capabilities":  s.iosCapabilities(r),
		})
		return
	}

	if isWebListenerRequest(r) && !(s.webLoopbackBypassEnabled() && isDirectLoopbackRequest(r)) {
		hasPIN := s.app != nil && s.app.shortFeedService != nil && s.app.shortFeedService.HasPIN()
		if !hasPIN {
			writeIOSError(w, http.StatusUnauthorized, "token_required", "需要输入访问令牌")
			return
		}
	}

	if s.app == nil || s.app.shortFeedService == nil {
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"ok":            true,
			"authenticated": true,
			"session_token": "",
			"capabilities":  s.iosCapabilities(r),
		})
		return
	}
	token, status, code, msg := s.app.shortFeedService.AuthenticateIOSPIN(r.RemoteAddr, body.PIN)
	if status != http.StatusOK {
		writeIOSError(w, status, code, msg)
		return
	}
	if token != "" {
		http.SetCookie(w, &http.Cookie{
			Name:     mobile.IOSSessionCookieName,
			Value:    token,
			Path:     "/",
			MaxAge:   int(mobile.IOSSessionTTL / time.Second),
			HttpOnly: true,
			Secure:   r.TLS != nil,
			SameSite: http.SameSiteStrictMode,
		})
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"ok":            true,
		"authenticated": true,
		"session_token": token,
		"capabilities":  s.iosCapabilities(r),
	})
}

func (s *iosHTTPServer) handleEventsSSE(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeIOSError(w, http.StatusInternalServerError, "sse_unsupported", "不支持事件流")
		return
	}
	_, ch, cancel := services.AddMediaStateSubscriber()
	if ch == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "too_many_subscribers", "实时事件连接数已满")
		return
	}
	defer cancel()

	var edit videoEditSubscriber
	if s.app != nil && videoEditLocal(r) {
		defer s.app.subscribeVideoEdit(&edit)()
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)

	writeSSE := func(event string, payload any) bool {
		raw, err := json.Marshal(payload)
		if err != nil {
			return false
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", event, raw); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	lastTaskCount := -1
	if s.app != nil && s.app.backgroundTasks != nil {
		running := s.app.backgroundTasks.Snapshot()
		lastTaskCount = len(running)
		if !writeSSE("tasks", map[string]any{"active_count": lastTaskCount, "running": running}) {
			return
		}
	} else {
		if !writeSSE("heartbeat", map[string]any{"ts": time.Now().UTC().Format(time.RFC3339)}) {
			return
		}
	}

	s.mu.RLock()
	stopCh := s.sseStop
	s.mu.RUnlock()

	heartbeat := time.NewTicker(20 * time.Second)
	defer heartbeat.Stop()
	taskCheck := time.NewTicker(2 * time.Second)
	defer taskCheck.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-stopCh:
			return
		case <-edit.ready:
			if !writeSSE("video_edit_state", s.app.nextVideoEdit(&edit)) {
				return
			}
		case ev, open := <-ch:
			if !open {
				return
			}
			if !writeSSE("media_state", ev) {
				return
			}
		case <-heartbeat.C:
			if !writeSSE("heartbeat", map[string]any{"ts": time.Now().UTC().Format(time.RFC3339)}) {
				return
			}
		case <-taskCheck.C:
			if s.app == nil || s.app.backgroundTasks == nil {
				continue
			}
			running := s.app.backgroundTasks.Snapshot()
			if len(running) != lastTaskCount {
				lastTaskCount = len(running)
				if !writeSSE("tasks", map[string]any{"active_count": lastTaskCount, "running": running}) {
					return
				}
			}
		}
	}
}

// ===== Shared DTOs and Helpers =====

type iosTag struct {
	ID       uint   `json:"id"`
	Name     string `json:"name"`
	Color    string `json:"color"`
	Category string `json:"category"`
	IsAuto   bool   `json:"is_auto"`
}

type iosVideoCard struct {
	ID             uint       `json:"id"`
	Title          string     `json:"title"`
	OriginalTitle  string     `json:"original_title"`
	Name           string     `json:"name"`
	Duration       float64    `json:"duration"`
	Width          int        `json:"width"`
	Height         int        `json:"height"`
	Size           int64      `json:"size"`
	Year           *int       `json:"year"`
	Rating         *float64   `json:"rating"`
	Watched        bool       `json:"watched"`
	Favorite       bool       `json:"favorite"`
	Liked          bool       `json:"liked"`
	WatchPosition  float64    `json:"watch_position"`
	Resumable      bool       `json:"resumable"`
	PlayCount      int        `json:"play_count"`
	HasSubtitle    bool       `json:"has_subtitle"`
	HasFanart      bool       `json:"has_fanart"`
	VersionCount   int        `json:"version_count"`
	VersionGroupID uint       `json:"version_group_id"`
	Tags           []iosTag   `json:"tags"`
	CreatedAt      time.Time  `json:"created_at"`
	LastPlayedAt   *time.Time `json:"last_played_at,omitempty"`
}

type iosImageCard struct {
	ID        uint       `json:"id"`
	Name      string     `json:"name"`
	Width     int        `json:"width"`
	Height    int        `json:"height"`
	Size      int64      `json:"size"`
	Favorite  bool       `json:"favorite"`
	Liked     bool       `json:"liked"`
	Rating    *float64   `json:"rating"`
	TakenAt   *time.Time `json:"taken_at"`
	Latitude  *float64   `json:"latitude"`
	Longitude *float64   `json:"longitude"`
	Tags      []iosTag   `json:"tags"`
}

func toIOSTag(t models.Tag) iosTag {
	return iosTag{
		ID:       t.ID,
		Name:     t.Name,
		Color:    t.Color,
		Category: t.Namespace,
		IsAuto:   t.AutomaticKind != "",
	}
}

func toIOSTags(tags []models.Tag) []iosTag {
	out := make([]iosTag, 0, len(tags))
	for _, t := range tags {
		out = append(out, toIOSTag(t))
	}
	return out
}

func toIOSImageCard(img models.Image) iosImageCard {
	return iosImageCard{
		ID:        img.ID,
		Name:      img.Name,
		Width:     img.Width,
		Height:    img.Height,
		Size:      img.Size,
		Favorite:  img.IsFavorite,
		Liked:     img.IsLiked,
		Rating:    img.PersonalRating,
		TakenAt:   img.TakenAt,
		Latitude:  img.GPSLatitude,
		Longitude: img.GPSLongitude,
		Tags:      toIOSTags(img.Tags),
	}
}

func toIOSImageCards(images []models.Image) []iosImageCard {
	out := make([]iosImageCard, 0, len(images))
	for _, img := range images {
		out = append(out, toIOSImageCard(img))
	}
	return out
}

type iosVideoCardMeta struct {
	hasSubtitle    bool
	versionCount   int
	versionGroupID uint
}

func loadIOSVideoCardMeta(ctx context.Context, videoIDs []uint, knownGroups map[uint]services.VersionGroupSummary) map[uint]iosVideoCardMeta {
	meta := make(map[uint]iosVideoCardMeta, len(videoIDs))
	if len(videoIDs) == 0 || database.DB == nil {
		return meta
	}
	seen := make(map[uint]struct{}, len(videoIDs))
	ids := make([]uint, 0, len(videoIDs))
	for _, id := range videoIDs {
		if id == 0 {
			continue
		}
		if _, ok := seen[id]; !ok {
			seen[id] = struct{}{}
			ids = append(ids, id)
		}
	}
	if len(ids) == 0 {
		return meta
	}
	db := database.DB.WithContext(ctx)

	var subStates []struct {
		VideoID uint
	}
	if err := db.Model(&models.SubtitleIndexState{}).
		Select("video_id").
		Where("video_id IN ? AND (segment_count > 0 OR has_sidecar = ?)", ids, true).
		Find(&subStates).Error; err == nil {
		for _, row := range subStates {
			m := meta[row.VideoID]
			m.hasSubtitle = true
			meta[row.VideoID] = m
		}
	}
	var embeddedSubs []struct {
		VideoID uint
	}
	if err := db.Model(&models.MediaStream{}).
		Distinct("video_id").
		Where("video_id IN ? AND stream_type = ?", ids, "subtitle").
		Find(&embeddedSubs).Error; err == nil {
		for _, row := range embeddedSubs {
			m := meta[row.VideoID]
			m.hasSubtitle = true
			meta[row.VideoID] = m
		}
	}

	if len(knownGroups) > 0 {
		for vid, summary := range knownGroups {
			m := meta[vid]
			m.versionGroupID = summary.GroupID
			m.versionCount = summary.MemberCount
			meta[vid] = m
		}
	}
	needGroupIDs := make([]uint, 0, len(ids))
	for _, id := range ids {
		if meta[id].versionGroupID == 0 {
			needGroupIDs = append(needGroupIDs, id)
		}
	}
	if len(needGroupIDs) > 0 {
		var members []models.VideoVersionMember
		if err := db.Where("video_id IN ?", needGroupIDs).Find(&members).Error; err == nil && len(members) > 0 {
			groupIDs := make([]uint, 0, len(members))
			groupSeen := make(map[uint]struct{}, len(members))
			for _, mem := range members {
				if _, ok := groupSeen[mem.GroupID]; !ok {
					groupSeen[mem.GroupID] = struct{}{}
					groupIDs = append(groupIDs, mem.GroupID)
				}
			}
			var counts []struct {
				GroupID uint
				Count   int
			}
			if err := db.Table("video_version_members").
				Select("video_version_members.group_id AS group_id, COUNT(*) AS count").
				Joins("JOIN videos ON videos.id = video_version_members.video_id AND videos.deleted_at IS NULL").
				Where("video_version_members.group_id IN ?", groupIDs).
				Group("video_version_members.group_id").
				Scan(&counts).Error; err == nil {
				countByGroup := make(map[uint]int, len(counts))
				for _, c := range counts {
					countByGroup[c.GroupID] = c.Count
				}
				for _, mem := range members {
					if cnt := countByGroup[mem.GroupID]; cnt >= 2 {
						m := meta[mem.VideoID]
						m.versionGroupID = mem.GroupID
						m.versionCount = cnt
						meta[mem.VideoID] = m
					}
				}
			}
		}
	}
	return meta
}

func toIOSVideoCard(v models.Video, m iosVideoCardMeta) iosVideoCard {
	title := strings.TrimSpace(v.DisplayTitle)
	if title == "" {
		title = v.Name
	}
	return iosVideoCard{
		ID:             v.ID,
		Title:          title,
		OriginalTitle:  v.OriginalTitle,
		Name:           v.Name,
		Duration:       v.Duration,
		Width:          v.Width,
		Height:         v.Height,
		Size:           v.Size,
		Year:           v.Year,
		Rating:         v.PersonalRating,
		Watched:        v.IsWatched,
		Favorite:       v.IsFavorite,
		Liked:          v.IsLiked,
		WatchPosition:  v.WatchPositionSeconds,
		Resumable:      services.IOSVideoResumable(&v),
		PlayCount:      v.PlayCount,
		HasSubtitle:    m.hasSubtitle,
		HasFanart:      v.FanartPath != "",
		VersionCount:   m.versionCount,
		VersionGroupID: m.versionGroupID,
		Tags:           toIOSTags(v.Tags),
		CreatedAt:      v.CreatedAt,
		LastPlayedAt:   v.LastPlayedAt,
	}
}

func toIOSVideoCards(ctx context.Context, videos []models.Video, knownGroups map[uint]services.VersionGroupSummary) []iosVideoCard {
	ids := make([]uint, 0, len(videos))
	for _, v := range videos {
		ids = append(ids, v.ID)
	}
	meta := loadIOSVideoCardMeta(ctx, ids, knownGroups)
	out := make([]iosVideoCard, 0, len(videos))
	for _, v := range videos {
		out = append(out, toIOSVideoCard(v, meta[v.ID]))
	}
	return out
}

func writeIOSJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeIOSError(w http.ResponseWriter, status int, code, message string) {
	writeIOSJSON(w, status, map[string]string{
		"code":    code,
		"message": message,
	})
}

func decodeIOSJSON(w http.ResponseWriter, r *http.Request, dst any) bool {
	return decodeIOSJSONLimit(w, r, dst, iosMaxRequestBodyBytes)
}

func decodeIOSJSONLimit(w http.ResponseWriter, r *http.Request, dst any, limit int64) bool {
	if r.Body == nil {
		writeIOSError(w, http.StatusBadRequest, "invalid_json", "请求体不能为空")
		return false
	}
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	if err := dec.Decode(dst); err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeIOSError(w, http.StatusRequestEntityTooLarge, "body_too_large", "请求体过大")
			return false
		}
		writeIOSError(w, http.StatusBadRequest, "invalid_json", "请求 JSON 格式无效")
		return false
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		writeIOSError(w, http.StatusBadRequest, "invalid_json", "请求体格式无效")
		return false
	}
	return true
}

func parseIOSUintParam(raw string) (uint, bool) {
	v, err := strconv.ParseUint(strings.TrimSpace(raw), 10, 64)
	if err != nil || v == 0 {
		return 0, false
	}
	return uint(v), true
}

func parseIOSIntQuery(r *http.Request, key string, fallback int) int {
	raw := strings.TrimSpace(r.URL.Query().Get(key))
	if raw == "" {
		return fallback
	}
	v, err := strconv.Atoi(raw)
	if err != nil {
		return fallback
	}
	return v
}

func parseIOSUintQuery(r *http.Request, key string, fallback uint) uint {
	raw := strings.TrimSpace(r.URL.Query().Get(key))
	if raw == "" {
		return fallback
	}
	v, err := strconv.ParseUint(raw, 10, 64)
	if err != nil {
		return fallback
	}
	return uint(v)
}

func parseIOSUint64Query(r *http.Request, key string, fallback uint64) uint64 {
	raw := strings.TrimSpace(r.URL.Query().Get(key))
	if raw == "" {
		return fallback
	}
	v, err := strconv.ParseUint(raw, 10, 64)
	if err != nil {
		return fallback
	}
	return v
}
