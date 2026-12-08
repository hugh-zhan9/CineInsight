package mobile

import (
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func TestShortFeedPINMinimumSixCharactersPLAY01Minor10(t *testing.T) {
	setupVideoServiceTestDB(t)
	svc := NewShortFeedService(&services.VideoService{})
	for _, pin := range []string{"1234", "12345", "abcde"} {
		if err := svc.SetShortFeedPIN(pin); !errors.Is(err, ErrShortFeedPINInvalid) {
			t.Fatalf("%q 少于 6 位应被拒绝: %v", pin, err)
		}
	}
	for _, pin := range []string{"123456", "字字字字字字", strings.Repeat("9", 32)} {
		if err := svc.SetShortFeedPIN(pin); err != nil {
			t.Fatalf("%q 应合法: %v", pin, err)
		}
	}
	if !strings.Contains(ErrShortFeedPINInvalid.Error(), "6 到 32") {
		t.Fatalf("错误文案应说明 6 到 32 个字符: %q", ErrShortFeedPINInvalid.Error())
	}
}

func TestShortFeedDailyFailureCapLocksNewLoginsUntilResetOrExpiryPLAY01Minor10(t *testing.T) {
	svc, handler, _ := newShortFeedAccessFixture(t)
	if err := svc.SetShortFeedPIN("246800"); err != nil {
		t.Fatal(err)
	}
	session := loginShortFeed(t, handler, "246800", "192.168.1.9:1")
	auth := svc.authState()
	base := time.Now()
	for i := 0; i < shortFeedDailyFailureLimit; i++ {
		at := base.Add(time.Duration(i) * 4 * time.Second)
		key := fmt.Sprintf("10.0.%d.%d", i/200, i%200)
		if _, ok := auth.beginAttempt(key, at); !ok {
			t.Fatalf("第 %d 次尝试不应被拦下", i+1)
		}
		if locked, retry := auth.failedAttempt(key, at); locked && retry == shortFeedDailyLockedRetry {
			t.Fatalf("第 %d 次失败不应触发每日上限", i+1)
		}
	}
	last := base.Add(time.Duration(shortFeedDailyFailureLimit) * 4 * time.Second)
	if _, ok := auth.beginAttempt("10.9.9.9", last); !ok {
		t.Fatal("第 201 次尝试本身仍允许进入比对")
	}
	if locked, retry := auth.failedAttempt("10.9.9.9", last); !locked || retry != shortFeedDailyLockedRetry {
		t.Fatalf("超过 200 次失败应触发每日上限: locked=%v retry=%d", locked, retry)
	}
	if retry, ok := auth.beginAttempt("10.8.8.8", last.Add(3*time.Hour)); ok || retry != shortFeedDailyLockedRetry {
		t.Fatalf("每日上限锁定后应拒绝新登录: retry=%d ok=%v", retry, ok)
	}
	rec := shortFeedLoginStatus(handler, "246800", "192.168.50.1:1", nil)
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("每日上限锁定后登录应 429，实际 %d", rec.Code)
	}
	payload := decodeShortFeedBody(t, rec)
	if payload["code"] != "pin_locked" || payload["daily_locked"] != true {
		t.Fatalf("429 应带 pin_locked 与 daily_locked: %v", payload)
	}
	dataReq := shortFeedRequest(http.MethodGet, "/short-api/status", "", "192.168.1.9:1")
	dataReq.AddCookie(session)
	dataRec := httptest.NewRecorder()
	handler.ServeHTTP(dataRec, dataReq)
	if dataRec.Code != http.StatusOK {
		t.Fatalf("已登录会话不应受每日上限影响，实际 %d", dataRec.Code)
	}
	if err := svc.SetShortFeedPIN("135700"); err != nil {
		t.Fatal(err)
	}
	if cookie := loginShortFeed(t, handler, "135700", "192.168.50.1:2"); cookie.Value == "" {
		t.Fatal("修改 PIN 后应能登录")
	}

	for i := 0; i <= shortFeedDailyFailureLimit; i++ {
		at := last.Add(time.Duration(i) * 4 * time.Second)
		key := fmt.Sprintf("10.1.%d.%d", i/200, i%200)
		auth.beginAttempt(key, at)
		auth.failedAttempt(key, at)
	}
	if _, ok := auth.beginAttempt("10.7.7.7", last.Add(time.Hour)); ok {
		t.Fatal("应再次触发每日上限")
	}
	if err := svc.ClearShortFeedPIN(); err != nil {
		t.Fatal(err)
	}
	if _, ok := auth.beginAttempt("10.7.7.7", last.Add(time.Hour)); !ok {
		t.Fatal("清除 PIN 后每日上限应重置")
	}
}

func TestShortFeedDeleteMapsOfflineAndPermissionTo409PLAY01Minor11(t *testing.T) {
	cases := []struct {
		err     error
		code    string
		message string
	}{
		{services.ErrTrashVolumeOffline, "volume_offline", "文件所在磁盘当前未连接，未做任何改动"},
		{services.ErrTrashPermissionDenied, "permission_denied", "没有权限把文件移到废纸篓，请在桌面端处理"},
		{fmt.Errorf("继续上次删除失败: %w", services.ErrTrashVolumeOffline), "volume_offline", "文件所在磁盘当前未连接，未做任何改动"},
	}
	for _, tc := range cases {
		svc, handler, _ := newShortFeedAccessFixture(t)
		deleteErr := tc.err
		svc.deleteVideoFn = func(uint, bool) error { return deleteErr }
		video := createShortFeedVideo(t, t.TempDir(), "offline.mp4", 30, false)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, shortFeedRequest(http.MethodPost, "/short-api/items/video/"+strconvUint(video.ID)+"/delete", `{"confirm_move_to_trash":true}`, "127.0.0.1:5000"))
		if rec.Code != http.StatusConflict {
			t.Fatalf("%v 应返回 409，实际 %d body=%s", tc.err, rec.Code, rec.Body.String())
		}
		payload := decodeShortFeedBody(t, rec)
		if payload["code"] != tc.code || payload["message"] != tc.message {
			t.Fatalf("409 响应不符: %v", payload)
		}
	}
}

func TestShortFeedAllowedAccessTextUnavailableOnReadErrorPLAY14Minor12(t *testing.T) {
	_, _, server := newShortFeedAccessFixture(t)
	if err := database.DB.Unscoped().Where("1 = 1").Delete(&models.Settings{}).Error; err != nil {
		t.Fatal(err)
	}
	got := server.Status().AllowedAccess
	if got != shortFeedAccessUnavailable || strings.Contains(got, "no PIN") {
		t.Fatalf("读不到 PIN 状态时应说明状态不可用，而不是没设 PIN: %q", got)
	}
}

func reviewDFail(t *testing.T, auth *shortFeedAuth, key string, at time.Time) (bool, int) {
	t.Helper()
	if _, ok := auth.beginAttempt(key, at); !ok {
		t.Fatalf("%s 的尝试不应被拦下", key)
	}
	return auth.failedAttempt(key, at)
}

func TestShortFeedDailyLockAutoReleases24hAfterLastFailurePLAY01M5(t *testing.T) {
	auth := newShortFeedAuth()
	base := time.Date(2026, 9, 1, 8, 0, 0, 0, time.UTC)
	var last time.Time
	for i := 0; i <= shortFeedDailyFailureLimit; i++ {
		last = base.Add(time.Duration(i) * 4 * time.Second)
		locked, retry := reviewDFail(t, auth, fmt.Sprintf("10.0.%d.%d", i/200, i%200), last)
		if i < shortFeedDailyFailureLimit && locked && retry == shortFeedDailyLockedRetry {
			t.Fatalf("第 %d 次失败不应触发每日上限", i+1)
		}
		if i == shortFeedDailyFailureLimit && (!locked || retry != shortFeedDailyLockedRetry) {
			t.Fatalf("第 %d 次失败应触发每日上限", i+1)
		}
	}
	if until := auth.dailyLockedUntilAt(last); !until.Equal(last.Add(24 * time.Hour)) {
		t.Fatalf("解除时刻应为最后一次失败之后 24 小时: %v", until)
	}
	for _, offset := range []time.Duration{time.Hour, 10 * time.Hour, 23*time.Hour + 59*time.Minute} {
		if retry, ok := auth.beginAttempt("10.9.9.9", last.Add(offset)); ok || retry != shortFeedDailyLockedRetry {
			t.Fatalf("锁定期间（+%v）应拒绝新登录: retry=%d ok=%v", offset, retry, ok)
		}
	}
	if retry, ok := auth.beginAttempt("10.9.9.9", last.Add(24*time.Hour-time.Second)); ok || retry != shortFeedDailyLockedRetry {
		t.Fatal("差一秒满 24 小时仍应锁定")
	}
	release := last.Add(24 * time.Hour)
	if _, ok := auth.beginAttempt("10.8.8.8", release); !ok {
		t.Fatal("最后一次失败之后满 24 小时应自动解除")
	}
	if locked, _ := auth.loginLockStatus(release); locked {
		t.Fatal("自动解除后状态应为未锁定")
	}
	for i := 0; i <= shortFeedDailyFailureLimit; i++ {
		at := release.Add(time.Duration(i+1) * 4 * time.Second)
		locked, retry := reviewDFail(t, auth, fmt.Sprintf("10.1.%d.%d", i/200, i%200), at)
		if i < shortFeedDailyFailureLimit && locked && retry == shortFeedDailyLockedRetry {
			t.Fatalf("解除后第 %d 次失败不应触发每日上限", i+1)
		}
		if i == shortFeedDailyFailureLimit && (!locked || retry != shortFeedDailyLockedRetry) {
			t.Fatal("解除后超过 200 次失败应再次锁定")
		}
	}
}

func TestShortFeedLoginKeepsDailyCountAndUnlockKeepsSessionsPLAY01M5(t *testing.T) {
	svc, handler, _ := newShortFeedAccessFixture(t)
	if err := svc.SetShortFeedPIN("246800"); err != nil {
		t.Fatal(err)
	}
	auth := svc.authState()
	early := time.Now().Add(-2 * time.Hour)
	for i := 0; i < 150; i++ {
		if locked, retry := reviewDFail(t, auth, fmt.Sprintf("10.2.0.%d", i), early.Add(time.Duration(i)*4*time.Second)); locked && retry == shortFeedDailyLockedRetry {
			t.Fatalf("第 %d 次失败不应触发每日上限", i+1)
		}
	}
	session := loginShortFeed(t, handler, "246800", "192.168.1.9:1")
	later := time.Now().Add(-time.Hour)
	for i := 0; i < 50; i++ {
		if locked, retry := reviewDFail(t, auth, fmt.Sprintf("10.3.0.%d", i), later.Add(time.Duration(i)*4*time.Second)); locked && retry == shortFeedDailyLockedRetry {
			t.Fatalf("成功登录后第 %d 次失败不应触发（合计未超过 200）", 150+i+1)
		}
	}
	lastAt := later.Add(50 * 4 * time.Second)
	if locked, retry := reviewDFail(t, auth, "10.3.1.1", lastAt); !locked || retry != shortFeedDailyLockedRetry {
		t.Fatal("成功登录不清每日计数：合计第 201 次失败应触发每日上限")
	}
	rec := shortFeedLoginStatus(handler, "246800", "192.168.50.1:1", nil)
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("每日锁定后登录应 429，实际 %d", rec.Code)
	}
	payload := decodeShortFeedBody(t, rec)
	if payload["code"] != "pin_locked" || payload["daily_locked"] != true || payload["retry_after"] == nil || payload["locked_until"] == nil {
		t.Fatalf("429 应带 pin_locked、daily_locked、retry_after 与 locked_until: %v", payload)
	}
	if rec.Header().Get("Retry-After") == "" {
		t.Fatal("每日锁定的 429 应带 Retry-After")
	}
	status, err := svc.AccessStatus()
	if err != nil || !status.LoginLocked || status.LockedUntil == nil || !status.LockedUntil.Equal(lastAt.Add(24*time.Hour)) {
		t.Fatalf("状态应报告锁定与解除时刻: %+v err=%v", status, err)
	}

	svc.UnlockShortFeedLogin()
	if status, err = svc.AccessStatus(); err != nil || status.LoginLocked || status.LockedUntil != nil || !status.PINSet {
		t.Fatalf("解除后状态应为未锁定、PIN 仍在: %+v err=%v", status, err)
	}
	if cookie := loginShortFeed(t, handler, "246800", "192.168.50.1:2"); cookie.Value == "" {
		t.Fatal("解除后应能用原 PIN 登录")
	}
	dataReq := shortFeedRequest(http.MethodGet, "/short-api/status", "", "192.168.1.9:1")
	dataReq.AddCookie(session)
	dataRec := httptest.NewRecorder()
	handler.ServeHTTP(dataRec, dataReq)
	if dataRec.Code != http.StatusOK {
		t.Fatalf("解除锁定不得撤销已有会话，实际 %d", dataRec.Code)
	}
}
