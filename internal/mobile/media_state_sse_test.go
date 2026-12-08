package mobile

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
	"time"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

func TestMediaStateShortFeedMutations(t *testing.T) {
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	svc := NewShortFeedService(&services.VideoService{})
	video := createShortFeedVideo(t, root, "bus.mp4", 20, false)
	ref := ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: video.ID}

	tag := models.Tag{Name: "bus-tag"}
	if err := database.DB.Create(&tag).Error; err != nil {
		t.Fatalf("create tag failed: %v", err)
	}

	ch, unsub, ok := services.SubscribeMediaStateEvents(64)
	if !ok {
		t.Fatal("subscribe failed")
	}
	defer unsub()

	readEvent := func(wantAction string, wantIDs, wantRemoved []uint) {
		t.Helper()
		select {
		case ev := <-ch:
			if ev.Kind != services.MediaStateKindVideo || ev.Action != wantAction || ev.Source != services.MediaStateSourceMobileFeed {
				t.Fatalf("unexpected event: %+v (want action=%s)", ev, wantAction)
			}
			if !reflect.DeepEqual(ev.IDs, wantIDs) || !reflect.DeepEqual(ev.RemovedIDs, wantRemoved) {
				t.Fatalf("unexpected ids for %s: got ids=%v removed=%v, want ids=%v removed=%v", wantAction, ev.IDs, ev.RemovedIDs, wantIDs, wantRemoved)
			}
		case <-time.After(2 * time.Second):
			t.Fatalf("timed out waiting for event action=%s", wantAction)
		}
	}

	if _, err := svc.RecordPlayback(ref); err != nil {
		t.Fatalf("RecordPlayback failed: %v", err)
	}
	readEvent(services.MediaStateActionView, []uint{video.ID}, nil)

	if _, err := svc.SetLiked(ref, true); err != nil {
		t.Fatalf("SetLiked failed: %v", err)
	}
	readEvent(services.MediaStateActionLike, []uint{video.ID}, nil)

	if _, err := svc.SetFavorited(ref, true); err != nil {
		t.Fatalf("SetFavorited failed: %v", err)
	}
	readEvent(services.MediaStateActionFavorite, []uint{video.ID}, nil)

	if _, err := svc.SetWatched(ref, true); err != nil {
		t.Fatalf("SetWatched failed: %v", err)
	}
	readEvent(services.MediaStateActionWatched, []uint{video.ID}, nil)

	rating := 8.5
	if _, err := svc.SetRating(ref, &rating); err != nil {
		t.Fatalf("SetRating failed: %v", err)
	}
	readEvent(services.MediaStateActionRating, []uint{video.ID}, nil)

	if _, err := svc.SetItemTag(ref, tag.ID, true); err != nil {
		t.Fatalf("SetItemTag failed: %v", err)
	}
	readEvent(services.MediaStateActionTag, []uint{video.ID}, nil)

	if err := svc.DeleteItem(ref); err != nil {
		t.Fatalf("DeleteItem failed: %v", err)
	}
	readEvent(services.MediaStateActionDelete, nil, []uint{video.ID})

	if err := svc.RestoreDeleted(ref); err != nil {
		t.Fatalf("RestoreDeleted failed: %v", err)
	}
	readEvent(services.MediaStateActionRestore, []uint{video.ID}, nil)

	// Failed mutations must NOT publish events.
	badRating := 99.0
	_, _ = svc.SetRating(ref, &badRating)
	_, _ = svc.SetLiked(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: 999999}, true)
	_, _ = svc.SetWatched(ShortFeedMediaRef{Kind: ShortFeedMediaImage, ID: 1}, true)
	_ = svc.RestoreDeleted(ShortFeedMediaRef{Kind: ShortFeedMediaVideo, ID: 999999})

	select {
	case ev := <-ch:
		t.Fatalf("unexpected event after failed writes: %+v", ev)
	default:
	}
}

func readNextSSEEvent(t *testing.T, reader *bufio.Reader, timeout time.Duration) (string, services.MediaStateChange) {
	t.Helper()
	type result struct {
		eventName string
		change    services.MediaStateChange
		err       error
	}
	done := make(chan result, 1)
	go func() {
		var evName, dataLine string
		for {
			line, err := reader.ReadString('\n')
			if err != nil {
				done <- result{err: err}
				return
			}
			line = strings.TrimRight(line, "\r\n")
			if line == "" {
				if dataLine != "" {
					var change services.MediaStateChange
					if err := json.Unmarshal([]byte(dataLine), &change); err != nil {
						done <- result{err: err}
						return
					}
					done <- result{eventName: evName, change: change}
					return
				}
				continue
			}
			if strings.HasPrefix(line, ":") {
				continue
			}
			if strings.HasPrefix(line, "event: ") {
				evName = strings.TrimPrefix(line, "event: ")
			} else if strings.HasPrefix(line, "data: ") {
				dataLine = strings.TrimPrefix(line, "data: ")
			}
		}
	}()

	select {
	case res := <-done:
		if res.err != nil {
			t.Fatalf("read SSE event failed: %v", res.err)
		}
		return res.eventName, res.change
	case <-time.After(timeout):
		t.Fatal("timed out waiting for SSE event")
		return "", services.MediaStateChange{}
	}
}

func TestMediaStateSSE(t *testing.T) {
	svc, _, _ := newShortFeedAccessFixture(t)
	if err := svc.SetShortFeedPIN("246800"); err != nil {
		t.Fatalf("SetShortFeedPIN failed: %v", err)
	}
	server := NewShortFeedHTTPServer(svc, nil, ShortFeedHTTPServerConfig{
		BindAddress: "127.0.0.1",
		PortStart:   1,
		PortEnd:     65535,
	})

	// 1. Unauthenticated request returns 401 when PIN is set.
	rec := httptest.NewRecorder()
	server.Handler().ServeHTTP(rec, shortFeedRequest(http.MethodGet, "/short-api/events", "", "127.0.0.1:5000"))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 without cookie, got %d", rec.Code)
	}

	cookie := loginShortFeed(t, server.Handler(), "246800", "127.0.0.1:5000")

	ts := httptest.NewServer(server.Handler())
	defer ts.Close()

	// 2. Authenticated SSE stream receives events and exits on context cancel.
	ctx, cancel := context.WithCancel(context.Background())
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, ts.URL+"/short-api/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.AddCookie(cookie)

	resp, err := ts.Client().Do(req)
	if err != nil {
		t.Fatalf("SSE request failed: %v", err)
	}
	if resp.StatusCode != http.StatusOK {
		resp.Body.Close()
		t.Fatalf("expected 200, got %d", resp.StatusCode)
	}
	if ct := resp.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/event-stream") {
		resp.Body.Close()
		t.Fatalf("unexpected content-type: %s", ct)
	}

	reader := bufio.NewReader(resp.Body)
	line, err := reader.ReadString('\n')
	if err != nil || !strings.HasPrefix(line, ": connected") {
		resp.Body.Close()
		t.Fatalf("expected : connected, got %q err=%v", line, err)
	}

	services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionFavorite, services.MediaStateSourceDesktop, []uint{42}, nil)
	evName, change := readNextSSEEvent(t, reader, 2*time.Second)
	if evName != "media-state-changed" || change.Action != services.MediaStateActionFavorite || !reflect.DeepEqual(change.IDs, []uint{42}) {
		resp.Body.Close()
		t.Fatalf("unexpected SSE event name=%q change=%+v", evName, change)
	}

	cancel()
	resp.Body.Close()

	// 3. Server.Stop() closes open SSE streams immediately.
	realServer := NewShortFeedHTTPServer(svc, nil, ShortFeedHTTPServerConfig{
		BindAddress: "127.0.0.1",
		PortStart:   18950,
		PortEnd:     18999,
	})
	runCtx, runCancel := context.WithCancel(context.Background())
	defer runCancel()
	realServer.Start(runCtx)
	status := realServer.Status()
	if !status.Running || status.Port == 0 {
		t.Fatalf("realServer failed to start: %+v", status)
	}

	streamReq, err := http.NewRequest(http.MethodGet, fmt.Sprintf("http://127.0.0.1:%d/short-api/events", status.Port), nil)
	if err != nil {
		t.Fatal(err)
	}
	streamReq.AddCookie(cookie)
	streamResp, err := (&http.Client{}).Do(streamReq)
	if err != nil {
		t.Fatalf("connect realServer SSE failed: %v", err)
	}
	defer streamResp.Body.Close()
	streamReader := bufio.NewReader(streamResp.Body)
	if line, err := streamReader.ReadString('\n'); err != nil || !strings.HasPrefix(line, ": connected") {
		t.Fatalf("expected : connected from realServer, got %q err=%v", line, err)
	}

	stopCtx, stopCancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer stopCancel()
	if err := realServer.Stop(stopCtx); err != nil {
		t.Fatalf("realServer.Stop failed: %v", err)
	}
}

func TestMediaStateAndroidSSE(t *testing.T) {
	baseServer, key, _ := androidFixture(t)
	server := NewShortFeedHTTPServer(baseServer.feed, baseServer.assets, ShortFeedHTTPServerConfig{
		BindAddress: "127.0.0.1",
		PortStart:   1,
		PortEnd:     65535,
	})
	server.viewer = baseServer.viewer

	// 1. Unpaired request returns 403.
	rec := httptest.NewRecorder()
	req := shortFeedRequest(http.MethodGet, "/short-api/android/v1/events", "", "127.0.0.1:5000")
	server.Handler().ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 when unpaired/non-TLS, got %d", rec.Code)
	}

	// 2. Paired TLS stream receives events.
	ts := httptest.NewTLSServer(server.Handler())
	defer ts.Close()

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	sseReq, err := http.NewRequestWithContext(ctx, http.MethodGet, ts.URL+"/short-api/android/v1/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	sseReq.Header.Set("X-CineInsight-Viewer", key)

	resp, err := ts.Client().Do(sseReq)
	if err != nil {
		t.Fatalf("Android SSE TLS request failed: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200, got %d", resp.StatusCode)
	}

	reader := bufio.NewReader(resp.Body)
	if line, err := reader.ReadString('\n'); err != nil || !strings.HasPrefix(line, ": connected") {
		t.Fatalf("expected : connected, got %q err=%v", line, err)
	}

	services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionLike, services.MediaStateSourceAndroidViewer, []uint{7}, nil)
	evName, change := readNextSSEEvent(t, reader, 2*time.Second)
	if evName != "media-state-changed" || change.Kind != services.MediaStateKindImage || change.Action != services.MediaStateActionLike || !reflect.DeepEqual(change.IDs, []uint{7}) {
		t.Fatalf("unexpected Android SSE event name=%q change=%+v", evName, change)
	}
}
