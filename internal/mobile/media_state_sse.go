package mobile

import (
	"encoding/json"
	"fmt"
	"net/http"
	"time"

	"video-master/services"
)

var mediaStateSSEKeepalive = 25 * time.Second

func (s *ShortFeedHTTPServer) sseStopChan() <-chan struct{} {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.sseStop == nil {
		s.sseStop = make(chan struct{})
		if s.sseStopped {
			close(s.sseStop)
		}
	}
	return s.sseStop
}

func (s *ShortFeedHTTPServer) serveMediaStateSSE(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeShortFeedError(w, http.StatusInternalServerError, "streaming_unsupported", "当前连接不支持实时推送")
		return
	}
	ch, unsubscribe, ok := services.SubscribeMediaStateEvents(32)
	if !ok {
		writeShortFeedError(w, http.StatusServiceUnavailable, "too_many_streams", "实时连接数已达上限")
		return
	}
	defer unsubscribe()

	stopCh := s.sseStopChan()

	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache, no-store")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)

	if _, err := fmt.Fprint(w, ": connected\n\n"); err != nil {
		return
	}
	flusher.Flush()

	ticker := time.NewTicker(mediaStateSSEKeepalive)
	defer ticker.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-stopCh:
			return
		case event, open := <-ch:
			if !open {
				return
			}
			payload, err := json.Marshal(event)
			if err != nil {
				continue
			}
			if _, err := fmt.Fprintf(w, "id: %d\nevent: media-state-changed\ndata: %s\n\n", event.Seq, payload); err != nil {
				return
			}
			flusher.Flush()
		case <-ticker.C:
			if _, err := fmt.Fprint(w, ": keepalive\n\n"); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}
