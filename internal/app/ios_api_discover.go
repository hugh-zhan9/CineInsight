package app

import (
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
	"video-master/internal/mobile"
	"video-master/services"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type iosTonightItem struct {
	Video   iosVideoCard `json:"video"`
	Reasons []string     `json:"reasons"`
}

func (s *iosHTTPServer) handleHome(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if reason := s.app.databaseUnavailableReason(); reason != "" {
		writeIOSError(w, http.StatusServiceUnavailable, "database_unavailable", reason)
		return
	}
	ctx := r.Context()

	continueWatching := []iosVideoCard{}
	if s.app.videoService != nil {
		if page, err := s.app.videoService.ListContinueWatchingWithFilter(services.LibraryFilter{}, "", 0, 12); err == nil && page != nil {
			continueWatching = toIOSVideoCards(ctx, page.Videos, page.VersionGroups)
		}
	}

	tonight := []iosTonightItem{}
	if suggestions, err := s.app.SuggestTonightVideos(services.RandomPlayRequest{}, 9); err == nil {
		tonightVideos := make([]iosVideoCard, 0, len(suggestions))
		modelsList := make([]services.TonightSuggestion, 0, len(suggestions))
		rawVideos := make([]uint, 0, len(suggestions))
		for _, item := range suggestions {
			modelsList = append(modelsList, item)
			rawVideos = append(rawVideos, item.Video.ID)
		}
		meta := loadIOSVideoCardMeta(ctx, rawVideos, nil)
		for _, item := range modelsList {
			card := toIOSVideoCard(item.Video, meta[item.Video.ID])
			tonightVideos = append(tonightVideos, card)
			reasons := item.Reasons
			if reasons == nil {
				reasons = []string{}
			}
			tonight = append(tonight, iosTonightItem{Video: card, Reasons: reasons})
		}
		_ = tonightVideos
	}

	catchUp := []services.CollectionProgress{}
	if s.app.collectionService != nil {
		if progress, err := s.app.collectionService.ListCollectionProgress(services.CollectionProgressRequest{
			ContinueOnly: true,
			Limit:        12,
		}); err == nil && progress != nil {
			catchUp = progress
		}
	}

	recentlyAdded := []iosVideoCard{}
	favorites := []iosVideoCard{}
	if s.app.videoService != nil {
		if page, err := s.app.videoService.SearchLibraryVideoPage(services.LibraryFilter{
			SortMode:         "added_desc",
			CollapseVersions: true,
		}, nil, 16); err == nil && page != nil {
			recentlyAdded = toIOSVideoCards(ctx, page.Videos, page.VersionGroups)
		}
		if page, err := s.app.videoService.SearchLibraryVideoPage(services.LibraryFilter{
			SmartView:        services.LibraryViewFavorites,
			SortMode:         "added_desc",
			CollapseVersions: true,
		}, nil, 12); err == nil && page != nil {
			favorites = toIOSVideoCards(ctx, page.Videos, page.VersionGroups)
		}
	}

	watchlistInLibrary := []services.WatchlistInLibraryItem{}
	if s.app.watchlistService != nil {
		if items, err := s.app.watchlistService.ListInLibrary(12); err == nil && items != nil {
			watchlistInLibrary = items
		}
	}

	anniversaries := []iosImageCard{}
	if s.app.imageLibraryService != nil {
		if page, err := s.app.imageLibraryService.ListImageAnniversariesContext(ctx, services.ImageAnniversaryRequest{Limit: 12}); err == nil && page != nil {
			anniversaries = toIOSImageCards(page.Items)
		}
	}

	var recap *services.RecapResult
	if res, err := s.app.GetRecap(services.RecapRequest{Period: services.RecapPeriodLive}); err == nil {
		recap = res
	}

	var hero *iosVideoCard
	switch {
	case len(tonight) > 0:
		c := tonight[0].Video
		hero = &c
	case len(continueWatching) > 0:
		c := continueWatching[0]
		hero = &c
	case len(recentlyAdded) > 0:
		c := recentlyAdded[0]
		hero = &c
	}

	activeTaskCount := 0
	if s.app.backgroundTasks != nil {
		activeTaskCount = len(s.app.backgroundTasks.Snapshot())
	}

	var statsPayload map[string]any
	if videoStats, err := s.app.GetLibraryInsights(); err == nil && videoStats != nil {
		var imageCount int64
		var totalSize = videoStats.Summary.TotalSize
		if imgStats, imgErr := s.app.GetImageInsights(); imgErr == nil && imgStats != nil {
			imageCount = imgStats.Summary.ImageCount
			totalSize += imgStats.Summary.TotalSize
		}
		statsPayload = map[string]any{
			"video_count":            videoStats.Summary.VideoCount,
			"image_count":            imageCount,
			"watched_count":          videoStats.Summary.WatchedCount,
			"total_size_bytes":       totalSize,
			"total_duration_seconds": videoStats.Summary.TotalDuration,
		}
	}

	writeIOSJSON(w, http.StatusOK, map[string]any{
		"hero":                 hero,
		"continue_watching":    continueWatching,
		"tonight":              tonight,
		"catch_up":             catchUp,
		"recently_added":       recentlyAdded,
		"favorites":            favorites,
		"watchlist_in_library": watchlistInLibrary,
		"anniversaries":        anniversaries,
		"recap":                recap,
		"active_task_count":    activeTaskCount,
		"stats":                statsPayload,
	})
}

func (s *iosHTTPServer) handleHomeTonightRefresh(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		ExcludeIDs []uint `json:"exclude_ids"`
		Limit      int    `json:"limit"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if body.Limit == 0 {
		body.Limit = 9
	}
	suggestions, err := s.app.SuggestTonightVideos(services.RandomPlayRequest{ExcludeIDs: body.ExcludeIDs}, body.Limit)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "tonight_refresh_failed", err.Error())
		return
	}
	ids := make([]uint, 0, len(suggestions))
	for _, item := range suggestions {
		ids = append(ids, item.Video.ID)
	}
	meta := loadIOSVideoCardMeta(r.Context(), ids, nil)
	items := make([]iosTonightItem, 0, len(suggestions))
	for _, item := range suggestions {
		reasons := item.Reasons
		if reasons == nil {
			reasons = []string{}
		}
		items = append(items, iosTonightItem{
			Video:   toIOSVideoCard(item.Video, meta[item.Video.ID]),
			Reasons: reasons,
		})
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{"items": items})
}

func (s *iosHTTPServer) handleRecap(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	period := strings.TrimSpace(r.URL.Query().Get("period"))
	if period == "" {
		period = services.RecapPeriodLive
	}
	req := services.RecapRequest{
		Period: period,
		Year:   parseIOSIntQuery(r, "year", 0),
		Month:  parseIOSIntQuery(r, "month", 0),
	}
	res, err := s.app.GetRecap(req)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "recap_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, res)
}

func (s *iosHTTPServer) handleInsights(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if reason := s.app.databaseUnavailableReason(); reason != "" {
		writeIOSError(w, http.StatusServiceUnavailable, "database_unavailable", reason)
		return
	}
	videoStats, err := s.app.GetLibraryInsights()
	if err != nil {
		writeIOSError(w, http.StatusInternalServerError, "insights_failed", "获取视频洞察失败")
		return
	}
	imageStats, _ := s.app.GetImageInsights()
	storage, _ := s.app.GetStorageReport(services.StorageReportRequest{})
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"video_stats": videoStats,
		"image_stats": imageStats,
		"storage":     storage,
	})
}

func (s *iosHTTPServer) handleAnniversaries(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	date := strings.TrimSpace(r.URL.Query().Get("date"))
	limit := parseIOSIntQuery(r, "limit", 48)
	if limit <= 0 || limit > 200 {
		limit = 48
	}
	page, err := s.app.ListImageAnniversaries(services.ImageAnniversaryRequest{
		Date:  date,
		Limit: limit,
	})
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "anniversaries_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"items": toIOSImageCards(page.Items),
		"total": page.Total,
	})
}

type iosExploreCard struct {
	ID         string  `json:"id"`
	EntryID    uint    `json:"entry_id"`
	ItemKey    string  `json:"item_key"`
	ItemID     uint    `json:"item_id"`
	Kind       string  `json:"kind"`
	Title      string  `json:"title"`
	Duration   float64 `json:"duration"`
	ThumbPath  string  `json:"thumb_path"`
	MediaPath  string  `json:"media_path"`
	Unavailable string `json:"unavailable_reason,omitempty"`
}

func normalizeIOSExploreScope(scope string) string {
	switch strings.TrimSpace(strings.ToLower(scope)) {
	case "video", "videos":
		return "video"
	case "image", "images":
		return "image"
	default:
		return "all"
	}
}

func (s *iosHTTPServer) buildIOSExploreCards(snap *services.ExplorationSnapshot, limit int, excludeKeys map[string]struct{}) []iosExploreCard {
	if snap == nil || len(snap.Entries) == 0 {
		return []iosExploreCard{}
	}
	if limit <= 0 || limit > 48 {
		limit = 48
	}
	entryIDs := make([]uint, 0, len(snap.Entries))
	for _, e := range snap.Entries {
		key := fmt.Sprintf("%s:%d", e.Kind, e.MediaID)
		if _, skip := excludeKeys[key]; skip {
			continue
		}
		entryIDs = append(entryIDs, e.EntryID)
		if len(entryIDs) >= limit {
			break
		}
	}
	if len(entryIDs) == 0 {
		return []iosExploreCard{}
	}
	cardsRes := s.app.GetMediaExplorationItems(services.ExplorationItemsRequest{
		ExplorationContext: snap.ExplorationContext,
		EntryIDs:           entryIDs,
	})
	if cardsRes.Status != "ok" || cardsRes.Data == nil {
		return []iosExploreCard{}
	}
	out := make([]iosExploreCard, 0, len(cardsRes.Data.Items))
	for _, c := range cardsRes.Data.Items {
		if c.UnavailableReason != "" {
			continue
		}
		var durSec float64
		if c.DurationMS != nil && *c.DurationMS > 0 {
			durSec = float64(*c.DurationMS) / 1000.0
		}
		key := fmt.Sprintf("%s:%d", c.Kind, c.MediaID)
		out = append(out, iosExploreCard{
			ID:        key,
			EntryID:   c.EntryID,
			ItemKey:   key,
			ItemID:    c.MediaID,
			Kind:      c.Kind,
			Title:     c.Title,
			Duration:  durSec,
			ThumbPath: fmt.Sprintf("/api/ios/v1/thumb/%s/%d", c.Kind, c.MediaID),
			MediaPath: fmt.Sprintf("/api/ios/v1/media/%s/%d", c.Kind, c.MediaID),
		})
	}
	return out
}

func (s *iosHTTPServer) writeIOSExploreResult(w http.ResponseWriter, res services.ExplorationResult) {
	items := []iosExploreCard{}
	sessionID := ""
	scope := "all"
	var total, remaining int64
	if res.Status == "ok" && res.Data != nil {
		sessionID = res.Data.SceneID
		scope = res.Data.Scope
		total = res.Data.AvailableCount
		remaining = res.Data.RemainingCount
		items = s.buildIOSExploreCards(res.Data, 48, nil)
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"status":     res.Status,
		"data":       res.Data,
		"error":      res.Error,
		"session_id": sessionID,
		"scope":      scope,
		"total":      total,
		"remaining":  remaining,
		"round":      1,
		"items":      items,
	})
}

func (s *iosHTTPServer) handleExploreOpen(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	scope := normalizeIOSExploreScope(r.URL.Query().Get("scope"))
	s.writeIOSExploreResult(w, s.app.OpenMediaExploration(scope))
}

func (s *iosHTTPServer) handleExploreItems(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		DatabaseEpoch string   `json:"database_epoch"`
		Scope         string   `json:"scope"`
		SceneID       string   `json:"scene_id"`
		SessionID     string   `json:"session_id"`
		EntryIDs      []uint   `json:"entry_ids"`
		Count         int      `json:"count"`
		ExcludeKeys   []string `json:"exclude_keys"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	scope := normalizeIOSExploreScope(body.Scope)
	if len(body.EntryIDs) > 0 && body.SceneID != "" {
		res := s.app.GetMediaExplorationItems(services.ExplorationItemsRequest{
			ExplorationContext: services.ExplorationContext{
				DatabaseEpoch: body.DatabaseEpoch,
				Scope:         scope,
				SceneID:       body.SceneID,
			},
			EntryIDs: body.EntryIDs,
		})
		items := []iosExploreCard{}
		if res.Status == "ok" && res.Data != nil {
			for _, c := range res.Data.Items {
				var durSec float64
				if c.DurationMS != nil && *c.DurationMS > 0 {
					durSec = float64(*c.DurationMS) / 1000.0
				}
				key := fmt.Sprintf("%s:%d", c.Kind, c.MediaID)
				items = append(items, iosExploreCard{
					ID:        key,
					EntryID:   c.EntryID,
					ItemKey:   key,
					ItemID:    c.MediaID,
					Kind:      c.Kind,
					Title:     c.Title,
					Duration:  durSec,
					ThumbPath: fmt.Sprintf("/api/ios/v1/thumb/%s/%d", c.Kind, c.MediaID),
					MediaPath: fmt.Sprintf("/api/ios/v1/media/%s/%d", c.Kind, c.MediaID),
				})
			}
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"status":   res.Status,
			"data":     res.Data,
			"error":    res.Error,
			"items":    items,
			"has_more": false,
		})
		return
	}
	opened := s.app.OpenMediaExploration(scope)
	exclude := make(map[string]struct{}, len(body.ExcludeKeys))
	for _, k := range body.ExcludeKeys {
		exclude[k] = struct{}{}
	}
	items := []iosExploreCard{}
	var remaining int64
	if opened.Status == "ok" && opened.Data != nil {
		remaining = opened.Data.RemainingCount
		items = s.buildIOSExploreCards(opened.Data, body.Count, exclude)
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"status":    opened.Status,
		"items":     items,
		"remaining": remaining,
		"has_more":  remaining > 0,
	})
}

func (s *iosHTTPServer) handleExploreUpdate(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		services.ExplorationRequest
		ItemKey   string `json:"item_key"`
		ItemID    uint   `json:"item_id"`
		Kind      string `json:"kind"`
		SessionID string `json:"session_id"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	req := body.ExplorationRequest
	req.Scope = normalizeIOSExploreScope(req.Scope)
	if req.DatabaseEpoch == "" || req.RequestID == "" || req.RoundID == "" || req.ExpectedRevision == 0 {
		opened := s.app.OpenMediaExploration(req.Scope)
		if opened.Status != "ok" || opened.Data == nil {
			s.writeIOSExploreResult(w, opened)
			return
		}
		snap := opened.Data
		req.DatabaseEpoch = snap.DatabaseEpoch
		req.SceneID = snap.SceneID
		req.RoundID = snap.RoundID
		req.ExpectedRevision = snap.Revision
		req.RequestID = fmt.Sprintf("%d:%s", snap.Revision, uuid.NewString())
		if req.Action == "present" && len(req.EntryIDs) == 0 && body.ItemID > 0 {
			for _, e := range snap.Entries {
				if e.MediaID == body.ItemID && (body.Kind == "" || e.Kind == body.Kind) {
					req.EntryIDs = []uint{e.EntryID}
					break
				}
			}
			if len(req.EntryIDs) == 0 {
				s.writeIOSExploreResult(w, opened)
				return
			}
		}
	}
	s.writeIOSExploreResult(w, s.app.UpdateMediaExploration(req))
}

func (s *iosHTTPServer) handleShortFeedScopes(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	scopes, err := s.app.shortFeedService.ScopeCountsFiltered(r.URL.Query().Get("media"))
	if err != nil {
		if errors.Is(err, mobile.ErrShortFeedInvalidMediaFilter) {
			writeIOSError(w, http.StatusBadRequest, "invalid_media", "不支持的资源类型")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "scopes_failed", "获取播放范围失败")
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{"scopes": scopes})
}

func (s *iosHTTPServer) handleShortFeedNext(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	dto, err := s.app.shortFeedService.NextItemFiltered(
		mobile.IOSParseExcludeRefs(r.URL.Query().Get("exclude")),
		r.URL.Query().Get("scope"),
		r.URL.Query().Get("media"),
	)
	if err != nil {
		switch {
		case errors.Is(err, mobile.ErrShortFeedNoEligibleVideos):
			writeIOSError(w, http.StatusNotFound, "no_eligible_videos", "没有可播放的内容")
		case strings.HasPrefix(err.Error(), "不支持的播放范围"):
			writeIOSError(w, http.StatusBadRequest, "invalid_scope", "不支持的播放范围")
		case errors.Is(err, mobile.ErrShortFeedInvalidMediaFilter):
			writeIOSError(w, http.StatusBadRequest, "invalid_media", "不支持的资源类型")
		default:
			writeIOSError(w, http.StatusInternalServerError, "next_failed", "获取内容失败")
		}
		return
	}
	writeIOSJSON(w, http.StatusOK, dto)
}

func (s *iosHTTPServer) handleWatchlist(w http.ResponseWriter, r *http.Request, route string) {
	if route == "watchlist" {
		switch r.Method {
		case http.MethodGet:
			q := r.URL.Query().Get("q")
			cursor := parseIOSUintQuery(r, "cursor", 0)
			limit := parseIOSIntQuery(r, "limit", 50)
			page, err := s.app.ListWatchlist(q, cursor, limit)
			if err != nil {
				writeIOSError(w, http.StatusInternalServerError, "watchlist_failed", err.Error())
				return
			}
			writeIOSJSON(w, http.StatusOK, page)
		case http.MethodPost:
			var body struct {
				Title string `json:"title"`
				Kind  string `json:"kind"`
			}
			if !decodeIOSJSON(w, r, &body) {
				return
			}
			entry, err := s.app.CreateWatchlistEntry(body.Title, body.Kind)
			if err != nil {
				writeIOSError(w, http.StatusBadRequest, "watchlist_create_failed", err.Error())
				return
			}
			writeIOSJSON(w, http.StatusOK, entry)
		default:
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		}
		return
	}

	if r.Method != http.MethodDelete {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	id, ok := parseIOSUintParam(strings.TrimPrefix(route, "watchlist/"))
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的想看条目 ID")
		return
	}
	if err := s.app.DeleteWatchlistEntry(id); err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "not_found", "想看条目不存在")
			return
		}
		writeIOSError(w, http.StatusBadRequest, "watchlist_delete_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]bool{"deleted": true})
}

func (s *iosHTTPServer) handleCharts(w http.ResponseWriter, r *http.Request, route string) {
	if route == "charts" {
		if r.Method != http.MethodGet {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		year := parseIOSIntQuery(r, "year", 0)
		if year == 0 {
			year = time.Now().Year()
		}
		sortMode := strings.TrimSpace(r.URL.Query().Get("sort"))
		if sortMode == "" {
			sortMode = "release"
		}
		pageNum := parseIOSIntQuery(r, "page", 1)
		if pageNum <= 0 {
			pageNum = 1
		}
		showMarked := r.URL.Query().Get("show_marked") == "true" || r.URL.Query().Get("show_marked") == "1"
		page, err := s.app.ListMovieChart(year, sortMode, pageNum, showMarked)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "charts_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, page)
		return
	}

	rest := strings.TrimPrefix(route, "charts/")
	parts := strings.Split(rest, "/")
	if len(parts) != 2 || parts[1] != "mark" || parts[0] == "" {
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
		return
	}
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Mark string `json:"mark"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	doubanID := parts[0]
	if body.Mark == "clear" {
		if err := s.app.ClearMovieChartMark(doubanID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "chart_mark_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]bool{"cleared": true})
		return
	}
	res, err := s.app.MarkMovieChartEntry(doubanID, body.Mark)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "chart_mark_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, res)
}

func (s *iosHTTPServer) handleWatched(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	movies := []services.WatchedMovieYearGroup{}
	if list, err := s.app.ListWatchedMovies(); err == nil && list != nil {
		movies = list
	}
	diary, err := s.app.ListViewingDiary(services.DiaryQuery{Limit: 100})
	if err != nil {
		writeIOSError(w, http.StatusInternalServerError, "watched_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"movies": movies,
		"diary":  diary,
	})
}

func (s *iosHTTPServer) handleDiary(w http.ResponseWriter, r *http.Request, route string) {
	if route == "diary" {
		if r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		var input services.DiaryInput
		if !decodeIOSJSON(w, r, &input) {
			return
		}
		entry, err := s.app.SaveViewingDiary(input)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "diary_save_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, entry)
		return
	}

	if r.Method != http.MethodDelete {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	id, ok := parseIOSUintParam(strings.TrimPrefix(route, "diary/"))
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的观影日记 ID")
		return
	}
	revision := parseIOSUint64Query(r, "revision", 0)
	if err := s.app.DeleteViewingDiary(id, revision); err != nil {
		writeIOSError(w, http.StatusBadRequest, "diary_delete_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]bool{"deleted": true})
}
