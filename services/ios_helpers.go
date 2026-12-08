package services

import (
	"context"
	"io"
	"net"
	"net/http"
	"os"
	"sync/atomic"
	"time"
	"video-master/models"

	"golang.org/x/crypto/bcrypt"
)

const (
	MediaStateSourceIOS    = "ios"
	IOSSessionCookieName   = shortFeedSessionCookie
	IOSSessionTTL          = shortFeedSessionTTL
	IOSInlineImageMaxBytes = shortFeedInlineImageMaxBytes
)

// MediaStateEvent aliases MediaStateChange for additive SSE subscribers.
type MediaStateEvent = MediaStateChange

var iosMediaSubscriberSeq atomic.Uint64

// LANIPv4Hosts returns non-loopback private/link-local IPv4 addresses on
// physical interfaces, with the default-route outbound address first.
func LANIPv4Hosts() []string {
	interfaces := collectLANInterfaces()
	primary := primaryOutboundIPv4()
	hosts := make([]string, 0, len(interfaces))
	seen := make(map[string]struct{})
	var primaryHost string

	for _, iface := range interfaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 || iface.Flags&net.FlagPointToPoint != 0 {
			continue
		}
		if isVirtualInterfaceName(iface.Name) {
			continue
		}
		for _, ip := range iface.Addrs {
			if !ip.Is4() || !(ip.IsPrivate() || ip.IsLinkLocalUnicast()) {
				continue
			}
			host := ip.String()
			if _, exists := seen[host]; exists {
				continue
			}
			seen[host] = struct{}{}
			if primary.IsValid() && ip == primary {
				primaryHost = host
				continue
			}
			hosts = append(hosts, host)
		}
	}
	if primaryHost != "" {
		hosts = append([]string{primaryHost}, hosts...)
	}
	return hosts
}

// IsLANRemoteAddr checks whether addr is a loopback, private LAN, or link-local address.
func IsLANRemoteAddr(addr string) bool {
	return shortFeedRemoteAllowed(addr)
}

// HasPIN reports whether a mobile access PIN hash is configured.
func (s *ShortFeedService) HasPIN() bool {
	if s == nil {
		return false
	}
	hash, err := s.pinHash()
	return err == nil && hash != ""
}

// IOSPINStatus returns PIN configuration and login lock state for the iOS auth endpoints.
func (s *ShortFeedService) IOSPINStatus(sessionToken string) (pinRequired bool, authenticated bool, loginLocked bool, lockedUntil string, err error) {
	if s == nil {
		return false, true, false, "", nil
	}
	hash, err := s.pinHash()
	if err != nil {
		return false, false, false, "", err
	}
	pinRequired = hash != ""
	now := s.clock()
	if !pinRequired {
		authenticated = true
	} else {
		authenticated = s.authState().validSession(sessionToken, hash, now)
	}
	if locked, until := s.authState().loginLockStatus(now); locked {
		loginLocked = true
		lockedUntil = until.UTC().Format(time.RFC3339)
	}
	return pinRequired, authenticated, loginLocked, lockedUntil, nil
}

// AuthenticateIOSPIN validates a PIN using ShortFeedService's existing bcrypt,
// rate-limiting, lockout, and session store primitives.
func (s *ShortFeedService) AuthenticateIOSPIN(remoteAddr, pin string) (token string, status int, code string, msg string) {
	if s == nil {
		return "", http.StatusServiceUnavailable, "auth_unavailable", "暂时无法校验访问权限"
	}
	hash, err := s.pinHash()
	if err != nil {
		return "", http.StatusServiceUnavailable, "auth_unavailable", "暂时无法校验访问权限"
	}
	if hash == "" {
		return "", http.StatusOK, "", ""
	}

	auth := s.authState()
	ip := shortFeedClientKey(remoteAddr)
	now := s.clock()
	if retryAfter, allowed := auth.beginAttempt(ip, now); !allowed {
		if retryAfter == shortFeedDailyLockedRetry {
			return "", http.StatusTooManyRequests, "pin_locked", "PIN 错误次数过多，手机端登录已暂停：请在电脑上解除锁定，或 24 小时后再试"
		}
		return "", http.StatusTooManyRequests, "pin_locked", "尝试次数过多，请稍后再试"
	}
	if bcrypt.CompareHashAndPassword([]byte(hash), []byte(pin)) != nil {
		failedAt := s.clock()
		if locked, retryAfter := auth.failedAttempt(ip, failedAt); locked {
			if retryAfter == shortFeedDailyLockedRetry {
				return "", http.StatusTooManyRequests, "pin_locked", "PIN 错误次数过多，手机端登录已暂停：请在电脑上解除锁定，或 24 小时后再试"
			}
			return "", http.StatusTooManyRequests, "pin_locked", "尝试次数过多，请稍后再试"
		}
		return "", http.StatusUnauthorized, "pin_invalid", "PIN 不正确"
	}

	sessionToken, err := auth.newSession(hash, s.clock())
	if err != nil {
		return "", http.StatusInternalServerError, "session_failed", "登录失败，请重试"
	}
	auth.succeeded(ip)
	return sessionToken, http.StatusOK, "", ""
}

// ValidateIOSSession validates an iOS session token against the current PIN hash.
func (s *ShortFeedService) ValidateIOSSession(token string) bool {
	if s == nil {
		return false
	}
	hash, err := s.pinHash()
	if err != nil {
		return false
	}
	if hash == "" {
		return true
	}
	return s.authState().validSession(token, hash, s.clock())
}

// IOSVideoSourceVersion delegates to videoSourceVersion.
func IOSVideoSourceVersion(id uint, size int64, modNano int64) string {
	return videoSourceVersion(id, size, modNano)
}

// NewIOSBufferedReadSeeker wraps a video file with a 256 KiB read-ahead buffer.
func NewIOSBufferedReadSeeker(file *os.File) io.ReadSeeker {
	return newBufferedReadSeeker(file)
}

// ResolveVisibleIOSMediaSource resolves an active, in-scope, non-blacklisted media path.
func ResolveVisibleIOSMediaSource(ctx context.Context, kind string, id uint) (string, error) {
	return viewerSource(ctx, kind, id)
}

// IOSVideoResumable delegates to the canonical resumable predicate.
func IOSVideoResumable(v *models.Video) bool {
	return resumable(v)
}

// IOSParseExcludeRefs parses short-feed exclude query strings ("video:1,image:2").
func IOSParseExcludeRefs(raw string) []ShortFeedMediaRef {
	return parseShortFeedExcludeRefs(raw)
}

// AddMediaStateSubscriber registers an additive SSE subscriber on the shared
// media-state bus without affecting SetMediaStateListener.
func AddMediaStateSubscriber() (id uint64, ch <-chan MediaStateEvent, cancel func()) {
	stream, unsub, ok := SubscribeMediaStateEvents(32)
	if !ok {
		return 0, nil, func() {}
	}
	return iosMediaSubscriberSeq.Add(1), stream, unsub
}
