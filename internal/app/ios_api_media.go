package app

import (
	"errors"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"video-master/internal/mobile"
	"video-master/services"

	"gorm.io/gorm"
)

func (s *iosHTTPServer) handleMediaVideo(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	videoID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的视频 ID")
		return
	}
	source, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "video", videoID)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "视频不存在或不可访问")
		return
	}
	linfo, err := os.Lstat(source)
	if err != nil || !linfo.Mode().IsRegular() {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "视频文件不可访问")
		return
	}
	resolvedFile, err := filepath.EvalSymlinks(source)
	resolvedDir, dirErr := filepath.EvalSymlinks(filepath.Dir(source))
	if err != nil || dirErr != nil || resolvedFile != filepath.Join(resolvedDir, filepath.Base(source)) {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "视频不存在或不可访问")
		return
	}
	info, err := os.Stat(resolvedFile)
	if err != nil || !info.Mode().IsRegular() {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "视频文件不可访问")
		return
	}
	file, err := os.Open(resolvedFile)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "无法打开视频文件")
		return
	}
	defer file.Close()

	current, err := file.Stat()
	if err != nil || !current.Mode().IsRegular() {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "视频文件不可访问")
		return
	}

	contentType := mime.TypeByExtension(strings.ToLower(filepath.Ext(source)))
	if contentType == "" {
		contentType = "application/octet-stream"
	}
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("ETag", strconv.Quote(services.IOSVideoSourceVersion(videoID, current.Size(), current.ModTime().UnixNano())))
	w.Header().Set("Cache-Control", "private, max-age=300")

	var content io.ReadSeeker = file
	if r.Method == http.MethodGet {
		content = services.NewIOSBufferedReadSeeker(file)
	}
	http.ServeContent(w, r, filepath.Base(source), current.ModTime(), content)
}

func (s *iosHTTPServer) handleMediaImage(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	imageID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的图片 ID")
		return
	}
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "图片不存在或不可访问")
		return
	}
	media, err := s.app.imageThumbnail.ResolveImageFeedView(r.Context(), imageID, mobile.IOSInlineImageMaxBytes)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) || errors.Is(err, services.ErrImageDecodeUnsupported) || errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "media_not_found", "图片不可用")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "media_unavailable", "读取图片失败")
		return
	}
	serveIOSStaticFile(w, r, media.Path, filepath.Base(media.Path), media.ModTime, media.MIME, "private, max-age=300")
}

func (s *iosHTTPServer) handleThumbVideo(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	videoID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的视频 ID")
		return
	}
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "视频不存在或不可访问")
		return
	}
	kind := strings.TrimSpace(r.URL.Query().Get("kind"))
	if kind == "" {
		kind = "poster"
	}
	switch kind {
	case "poster", "fanart":
		if s.app.localMetadata != nil {
			asset, err := s.app.localMetadata.ResolveVideoArtworkAsset(videoID, kind)
			if err == nil {
				s.serveIOSManagedAsset(w, r, asset.Path, asset.DisplayName, asset.ModTime, asset.MIME, "private, max-age=300")
				return
			}
			if !errors.Is(err, os.ErrNotExist) {
				if errors.Is(err, gorm.ErrRecordNotFound) {
					writeIOSError(w, http.StatusNotFound, "media_not_found", "视频不存在")
					return
				}
				writeIOSError(w, http.StatusInternalServerError, "artwork_unavailable", "读取封面失败")
				return
			}
		}
		if kind == "fanart" {
			writeIOSError(w, http.StatusNotFound, "artwork_not_found", "背景图不存在")
			return
		}
		w.Header().Set("X-Artwork-Fallback", "thumbnail")
		s.serveIOSVideoThumbnail(w, r, videoID)
	case "thumb":
		s.serveIOSVideoThumbnail(w, r, videoID)
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_kind", "不支持的缩略图类型")
	}
}

func (s *iosHTTPServer) serveIOSVideoThumbnail(w http.ResponseWriter, r *http.Request, videoID uint) {
	media, err := s.app.thumbnailService.ResolveThumbnail(r.Context(), videoID)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) || errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "thumbnail_not_found", "缩略图不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "thumbnail_unavailable", "生成缩略图失败")
		return
	}
	s.serveIOSManagedAsset(w, r, media.Path, filepath.Base(media.Path), media.ModTime, "image/jpeg", "private, max-age=300")
}

func (s *iosHTTPServer) handleThumbImage(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	imageID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的图片 ID")
		return
	}
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
		writeIOSError(w, http.StatusNotFound, "media_not_found", "图片不存在或不可访问")
		return
	}
	media, err := s.app.imageThumbnail.ResolveImageThumbnail(r.Context(), imageID)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) || errors.Is(err, services.ErrImageDecodeUnsupported) || errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "thumbnail_not_found", "图片缩略图不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "thumbnail_unavailable", "读取图片缩略图失败")
		return
	}
	s.serveIOSManagedAsset(w, r, media.Path, filepath.Base(media.Path), media.ModTime, "image/jpeg", "private, max-age=300")
}

func (s *iosHTTPServer) handleThumbPerson(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	personID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的人物 ID")
		return
	}
	asset, err := s.app.personService.ResolvePersonAvatar(personID)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeIOSError(w, http.StatusNotFound, "avatar_not_found", "人物头像不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "avatar_unavailable", "读取人物头像失败")
		return
	}
	s.serveIOSManagedAsset(w, r, asset.Path, asset.DisplayName, asset.ModTime, asset.MIME, "private, max-age=300")
}

func (s *iosHTTPServer) handleThumbCollection(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	collectionID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的作品集 ID")
		return
	}
	asset, err := s.app.collectionService.ResolveCollectionCover(collectionID)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeIOSError(w, http.StatusNotFound, "cover_not_found", "作品集封面不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "cover_unavailable", "读取作品集封面失败")
		return
	}
	s.serveIOSManagedAsset(w, r, asset.Path, asset.DisplayName, asset.ModTime, asset.MIME, "private, max-age=300")
}

func (s *iosHTTPServer) handleThumbChart(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	doubanID := strings.TrimSpace(rawID)
	if doubanID == "" || len(doubanID) > 16 {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的榜单条目 ID")
		return
	}
	for i := 0; i < len(doubanID); i++ {
		if doubanID[i] < '0' || doubanID[i] > '9' {
			writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的榜单条目 ID")
			return
		}
	}
	svc := s.app.movieChartService()
	if svc == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "chart_unavailable", "榜单服务不可用")
		return
	}
	asset, err := svc.ResolveChartPoster(doubanID)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeIOSError(w, http.StatusNotFound, "poster_not_found", "海报尚未缓存")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "poster_unavailable", "读取海报失败")
		return
	}
	w.Header().Set("X-Content-Type-Options", "nosniff")
	s.serveIOSManagedAsset(w, r, asset.Path, asset.DisplayName, asset.ModTime, asset.MIME, "no-store")
}

func (s *iosHTTPServer) handleThumbWatchlist(w http.ResponseWriter, r *http.Request, rawID string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	entryID, ok := parseIOSUintParam(rawID)
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的想看条目 ID")
		return
	}
	if s.app.watchlistService == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "watchlist_unavailable", "片单服务不可用")
		return
	}
	asset, err := s.app.watchlistService.ResolveWatchlistPoster(entryID)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeIOSError(w, http.StatusNotFound, "poster_not_found", "海报不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "poster_unavailable", "读取海报失败")
		return
	}
	s.serveIOSManagedAsset(w, r, asset.Path, asset.DisplayName, asset.ModTime, asset.MIME, "private, max-age=300")
}

func (s *iosHTTPServer) serveIOSManagedAsset(w http.ResponseWriter, r *http.Request, filePath, displayName string, modTime time.Time, mimeType, cacheControl string) {
	if s.app != nil && s.app.hotAssetCache != nil {
		if modTime.IsZero() {
			info, err := os.Stat(filePath)
			if err != nil {
				writeIOSError(w, http.StatusNotFound, "asset_not_found", "资源不存在")
				return
			}
			modTime = info.ModTime()
		}
		if err := s.app.hotAssetCache.serveFile(w, r, filePath, displayName, modTime, mimeType, cacheControl); err != nil {
			writeIOSError(w, http.StatusNotFound, "asset_not_found", "资源不存在")
		}
		return
	}
	serveIOSStaticFile(w, r, filePath, displayName, modTime, mimeType, cacheControl)
}

func serveIOSStaticFile(w http.ResponseWriter, r *http.Request, filePath, displayName string, modTime time.Time, mimeType, cacheControl string) {
	file, err := os.Open(filePath)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "asset_not_found", "资源不存在")
		return
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		writeIOSError(w, http.StatusNotFound, "asset_not_found", "资源不存在")
		return
	}
	if modTime.IsZero() {
		modTime = info.ModTime()
	}
	if mimeType != "" {
		w.Header().Set("Content-Type", mimeType)
	}
	if cacheControl != "" {
		w.Header().Set("Cache-Control", cacheControl)
	}
	http.ServeContent(w, r, displayName, modTime, file)
}
