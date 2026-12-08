package mobile

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"log"
	"math"
	"mime"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"gorm.io/gorm"
	"video-master/database"
	"video-master/internal/lan"
	"video-master/services"
	"video-master/services/subtitleparser"
)

const AndroidViewerPort = "18443"

func (s *ShortFeedHTTPServer) startAndroidTLSLocked() {
	s.startAndroidTLSOnPortLocked(AndroidViewerPort)
}

func (s *ShortFeedHTTPServer) startAndroidTLSOnPortLocked(viewerPort string) {
	if s.viewer == nil {
		return
	}
	dir := filepath.Dir(s.viewer.keyFile)
	if _, err := os.Stat(s.viewer.keyFile); os.IsNotExist(err) {
		return
	}
	cert, err := tls.LoadX509KeyPair(filepath.Join(dir, "android-viewer.crt"), filepath.Join(dir, "android-viewer.pem"))
	if err != nil {
		log.Print("Android viewer: pairing certificate unavailable")
		return
	}
	listener, err := net.Listen("tcp4", net.JoinHostPort(s.config.BindAddress, viewerPort))
	if err != nil {
		log.Print("Android viewer: LAN port unavailable")
		return
	}
	server := &http.Server{ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16 << 10, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host, port, err := net.SplitHostPort(r.Host)
		if err != nil || port != viewerPort || !lan.RemoteAllowed(r.RemoteAddr) || !lan.RemoteAllowed(net.JoinHostPort(host, port)) {
			http.Error(w, "LAN only", 403)
			return
		}
		if !s.viewer.paired(r.Header.Get("X-CineInsight-Viewer")) {
			writeShortFeedError(w, 403, "pair_required", "设备未配对")
			return
		}
		if !s.authorize(w, r) {
			return
		}
		switch {
		case r.URL.Path == "/short-api/auth":
			s.handleAuth(w, r)
		case r.URL.Path == "/short-api/auth/status":
			s.handleAuthStatus(w, r)
		case strings.HasPrefix(r.URL.Path, "/short-api/android/v1/"):
			s.handleAndroidViewer(w, r)
		default:
			http.NotFound(w, r)
		}
	})}
	s.androidServer = server
	go func() {
		_ = server.Serve(tls.NewListener(listener, &tls.Config{MinVersion: tls.VersionTLS12, Certificates: []tls.Certificate{cert}}))
	}()
}

func viewerSource(ctx context.Context, kind string, id uint) (string, error) {
	db := database.DB.WithContext(ctx)
	var query *gorm.DB
	var err error
	if kind == "video" {
		query, err = viewerVideos(db)
	} else if kind == "image" {
		query, err = viewerImages(db)
	} else {
		return "", gorm.ErrRecordNotFound
	}
	if err != nil {
		return "", err
	}
	var result struct{ Path string }
	err = query.Select(kind+"s.path").Where(kind+"s.id = ?", id).Take(&result).Error
	return result.Path, err
}

func (s *ShortFeedHTTPServer) androidAsset(w http.ResponseWriter, r *http.Request, route string) {
	parts := strings.Split(route, "/")
	if len(parts) != 3 {
		http.NotFound(w, r)
		return
	}
	ref, ok := parseShortFeedKindAndID(parts[1], parts[2])
	if !ok {
		http.NotFound(w, r)
		return
	}
	source, err := viewerSource(r.Context(), parts[1], ref.ID)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	resolved, err := filepath.EvalSymlinks(source)
	if err != nil || resolved != filepath.Clean(source) {
		http.NotFound(w, r)
		return
	}
	info, err := os.Stat(source)
	if err != nil || !info.Mode().IsRegular() {
		http.NotFound(w, r)
		return
	}
	asset := source
	contentType := mime.TypeByExtension(strings.ToLower(filepath.Ext(source)))
	if ref.Kind == ShortFeedMediaImage {
		if s.viewer.photos == nil {
			http.NotFound(w, r)
			return
		}
		var media *services.ImageMedia
		if parts[0] == "thumb" {
			media, err = s.viewer.photos.ResolveImageThumbnail(r.Context(), ref.ID)
		} else {
			media, err = s.viewer.photos.ResolveImageFeedView(r.Context(), ref.ID, shortFeedInlineImageMaxBytes)
		}
		if err == nil {
			asset, contentType = media.Path, media.MIME
		}
	} else if parts[0] == "thumb" {
		if s.viewer.posters == nil {
			http.NotFound(w, r)
			return
		}
		var poster *services.ThumbnailMedia
		poster, err = s.viewer.posters.ResolveThumbnail(r.Context(), ref.ID)
		if err == nil {
			asset, contentType = poster.Path, "image/jpeg"
		}
	}
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			w.Header().Set("Retry-After", "1")
			http.Error(w, "thumbnail busy", http.StatusServiceUnavailable)
			return
		}
		http.NotFound(w, r)
		return
	}
	file, err := os.Open(asset)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer file.Close()
	current, err := file.Stat()
	if err != nil || !current.Mode().IsRegular() || (source == asset && !os.SameFile(info, current)) {
		http.NotFound(w, r)
		return
	}
	if contentType == "" {
		contentType = "application/octet-stream"
	}
	w.Header().Set("Content-Type", contentType)
	videoMedia := parts[0] == "media" && ref.Kind == ShortFeedMediaVideo
	if videoMedia {
		w.Header().Set("ETag", strconv.Quote(services.VideoSourceVersion(ref.ID, current.Size(), current.ModTime().UnixNano())))
		w.Header().Set("Cache-Control", "private, max-age=60")
	} else {
		w.Header().Set("ETag", strconv.Quote(strconv.FormatInt(current.Size(), 16)+"-"+strconv.FormatInt(current.ModTime().UnixNano(), 16)))
		w.Header().Set("Cache-Control", "private, max-age=300")
	}
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if parts[0] == "media" && r.Method == http.MethodGet {
		s.mu.RLock()
		observer := s.mediaActivity
		s.mu.RUnlock()
		if observer != nil {
			observer(true)
			defer observer(false)
		}
	}
	var content io.ReadSeeker = file
	if videoMedia && r.Method == http.MethodGet {
		content = services.NewBufferedReadSeeker(file)
	}
	http.ServeContent(w, r, "media", current.ModTime(), content)
}

func (s *ShortFeedHTTPServer) androidSubtitle(w http.ResponseWriter, r *http.Request, rawID string) {
	id, err := strconv.ParseUint(rawID, 10, 32)
	if err != nil || id == 0 {
		http.NotFound(w, r)
		return
	}
	source, err := viewerSource(r.Context(), "video", uint(id))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	resolved, err := filepath.EvalSymlinks(source)
	if err != nil || resolved != filepath.Clean(source) {
		http.NotFound(w, r)
		return
	}
	version := r.URL.Query().Get("version")
	if len(version) != 64 {
		w.WriteHeader(400)
		return
	}
	sidecar := subtitleparser.SRTPathForVideo(source)
	if info, e := os.Lstat(sidecar); e == nil && (!info.Mode().IsRegular() || info.Size() > 4<<20) {
		writeShortFeedError(w, 422, "subtitle_unsupported", "字幕不是普通 SRT 文件或超过大小限制")
		return
	}
	result, err := services.NewSubtitleWorkbenchService(nil).GetPlaybackSubtitle(r.Context(), services.PlaybackSubtitleRequest{VideoID: uint(id), SourceVersion: version})
	if errors.Is(err, services.ErrQueueSourceChanged) {
		w.WriteHeader(412)
		return
	}
	if err != nil {
		writeShortFeedError(w, 422, "subtitle_unavailable", "同名字幕无法读取，请在桌面字幕工作台检查")
		return
	}
	writeShortFeedJSON(w, 200, map[string]any{"status": result.Status, "cues": result.Cues})
}

func (s *ShortFeedHTTPServer) androidMutation(w http.ResponseWriter, r *http.Request, route string) {
	parts := strings.Split(route, "/")
	if len(parts) != 4 || !lan.SameOriginMutation(r) {
		http.NotFound(w, r)
		return
	}
	ref, ok := parseShortFeedKindAndID(parts[1], parts[2])
	if !ok {
		http.NotFound(w, r)
		return
	}
	if _, err := viewerSource(r.Context(), parts[1], ref.ID); err != nil {
		http.NotFound(w, r)
		return
	}
	var err error
	switch parts[3] {
	case "tag", "watched", "rating", "queue", "bookmark", "metadata":
		if ref.Kind != ShortFeedMediaVideo {
			http.NotFound(w, r)
			return
		}
		s.androidDetailAction(w, r, ref.ID, parts[3])
		return
	case "trash":
		if ref.Kind != ShortFeedMediaVideo {
			http.NotFound(w, r)
			return
		}
		s.androidTrash(w, r, ref.ID)
		return
	case "favorite":
		var body struct {
			Favorite *bool `json:"favorite"`
		}
		if !decodeShortFeedMutationLimit(w, r, &body, 1024) {
			return
		}
		if body.Favorite == nil {
			w.WriteHeader(400)
			return
		}
		if ref.Kind == ShortFeedMediaVideo {
			_, err = s.feed.videoService.SetVideoFavorite(ref.ID, *body.Favorite)
		} else {
			_, err = (&services.ImageLibraryService{}).SetImageFavorite(ref.ID, *body.Favorite)
		}
	case "progress":
		if ref.Kind != ShortFeedMediaVideo {
			http.NotFound(w, r)
			return
		}
		var body struct {
			Position  *float64 `json:"position"`
			Duration  float64  `json:"duration"`
			Completed bool     `json:"completed"`
		}
		if !decodeShortFeedMutationLimit(w, r, &body, 1024) {
			return
		}
		if body.Position == nil || *body.Position < 0 || math.IsNaN(*body.Position) || body.Duration < 0 {
			w.WriteHeader(400)
			return
		}
		_, err = s.feed.videoService.UpdateVideoWatchProgressContext(r.Context(), ref.ID, *body.Position, body.Duration, body.Completed, "resume")
	default:
		http.NotFound(w, r)
		return
	}
	if errors.Is(err, gorm.ErrRecordNotFound) {
		http.NotFound(w, r)
		return
	}
	if err != nil {
		writeShortFeedError(w, 503, "update_failed", "更新失败")
		return
	}
	switch parts[3] {
	case "favorite":
		services.PublishMediaStateChange(string(ref.Kind), services.MediaStateActionFavorite, services.MediaStateSourceAndroidViewer, []uint{ref.ID}, nil)
	case "progress":
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionProgress, services.MediaStateSourceAndroidViewer, []uint{ref.ID}, nil)
	}
	writeShortFeedJSON(w, 200, map[string]string{"updated": strconv.FormatUint(uint64(ref.ID), 10)})
}
