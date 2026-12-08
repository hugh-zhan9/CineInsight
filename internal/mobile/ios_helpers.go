package mobile

import (
	"context"
	"net/http"
	"time"

	"golang.org/x/crypto/bcrypt"

	"video-master/internal/lan"
)

const (
	IOSSessionCookieName   = shortFeedSessionCookie
	IOSSessionTTL          = shortFeedSessionTTL
	IOSInlineImageMaxBytes = shortFeedInlineImageMaxBytes
)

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
	ip := lan.ClientKey(remoteAddr)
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

// ResolveVisibleIOSMediaSource resolves an active, in-scope, non-blacklisted media path.
func ResolveVisibleIOSMediaSource(ctx context.Context, kind string, id uint) (string, error) {
	return viewerSource(ctx, kind, id)
}

// IOSParseExcludeRefs parses short-feed exclude query strings ("video:1,image:2").
func IOSParseExcludeRefs(raw string) []ShortFeedMediaRef {
	return parseShortFeedExcludeRefs(raw)
}
