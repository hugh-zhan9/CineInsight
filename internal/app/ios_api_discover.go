package app

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"
	"video-master/database"
	"video-master/internal/mobile"
	"video-master/models"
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
	ID          string  `json:"id"`
	EntryID     uint    `json:"entry_id"`
	ItemKey     string  `json:"item_key"`
	ItemID      uint    `json:"item_id"`
	Kind        string  `json:"kind"`
	Title       string  `json:"title"`
	Width       int     `json:"width,omitempty"`
	Height      int     `json:"height,omitempty"`
	Duration    float64 `json:"duration"`
	IsFavorite  bool    `json:"is_favorite"`
	ThumbPath   string  `json:"thumb_path"`
	MediaPath   string  `json:"media_path"`
	Unavailable string  `json:"unavailable_reason,omitempty"`
}

const defaultIOSExploreBatchSize = 24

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

func isIOSExploreFavoritesScope(scope string) bool {
	return strings.EqualFold(strings.TrimSpace(scope), "favorites")
}

func iosWatchedVideoIDSet() map[uint]bool {
	watched := map[uint]bool{}
	if database.DB == nil {
		return watched
	}
	var ids []uint
	if err := database.DB.Model(&models.Video{}).
		Where("videos.is_stale = ? AND (videos.is_watched OR videos.watch_position_seconds > 0)", false).
		Pluck("videos.id", &ids).Error; err != nil || len(ids) == 0 {
		return watched
	}
	for _, id := range ids {
		watched[id] = true
	}
	var groupIDs []uint
	if err := database.DB.Model(&models.VideoVersionMember{}).
		Where("video_id IN ?", ids).
		Distinct().
		Pluck("group_id", &groupIDs).Error; err == nil && len(groupIDs) > 0 {
		var siblingIDs []uint
		if err := database.DB.Model(&models.VideoVersionMember{}).
			Where("group_id IN ?", groupIDs).
			Pluck("video_id", &siblingIDs).Error; err == nil {
			for _, id := range siblingIDs {
				watched[id] = true
			}
		}
	}
	return watched
}

func iosFavoriteMediaSets() (map[uint]bool, map[uint]bool) {
	favVideos := map[uint]bool{}
	favImages := map[uint]bool{}
	if database.DB == nil {
		return favVideos, favImages
	}
	var vIDs []uint
	if err := database.DB.Model(&models.Video{}).
		Where("videos.is_stale = ? AND videos.is_favorite = ?", false, true).
		Pluck("videos.id", &vIDs).Error; err == nil {
		for _, id := range vIDs {
			favVideos[id] = true
		}
	}
	var iIDs []uint
	if err := database.DB.Model(&models.Image{}).
		Where("images.is_favorite = ?", true).
		Pluck("images.id", &iIDs).Error; err == nil {
		for _, id := range iIDs {
			favImages[id] = true
		}
	}
	return favVideos, favImages
}

func (s *iosHTTPServer) buildIOSExploreCards(
	snap *services.ExplorationSnapshot,
	limit int,
	excludeKeys map[string]struct{},
	onlyFavorites bool,
) ([]iosExploreCard, int) {
	if snap == nil || len(snap.Entries) == 0 {
		return []iosExploreCard{}, 0
	}
	if limit <= 0 || limit > 48 {
		limit = defaultIOSExploreBatchSize
	}

	watchedVideos := iosWatchedVideoIDSet()
	favVideos, favImages := iosFavoriteMediaSets()

	eligibleEntryIDs := make([]uint, 0, len(snap.Entries))
	for _, e := range snap.Entries {
		if e.Presented {
			continue
		}
		if e.Kind == "video" && watchedVideos[e.MediaID] {
			continue
		}
		if onlyFavorites {
			if e.Kind == "video" && !favVideos[e.MediaID] {
				continue
			}
			if e.Kind == "image" && !favImages[e.MediaID] {
				continue
			}
		}
		key := fmt.Sprintf("%s:%d", e.Kind, e.MediaID)
		if _, skip := excludeKeys[key]; skip {
			continue
		}
		eligibleEntryIDs = append(eligibleEntryIDs, e.EntryID)
	}
	eligibleTotal := len(eligibleEntryIDs)
	if eligibleTotal == 0 {
		return []iosExploreCard{}, 0
	}

	requestIDs := eligibleEntryIDs
	if len(requestIDs) > limit {
		requestIDs = requestIDs[:limit]
	}

	cardsRes := s.app.GetMediaExplorationItems(services.ExplorationItemsRequest{
		ExplorationContext: snap.ExplorationContext,
		EntryIDs:           requestIDs,
	})
	if cardsRes.Status != "ok" || cardsRes.Data == nil {
		return []iosExploreCard{}, eligibleTotal
	}
	type dim struct {
		ID     uint
		Width  int
		Height int
	}
	videoIDs := make([]uint, 0, len(cardsRes.Data.Items))
	imageIDs := make([]uint, 0, len(cardsRes.Data.Items))
	for _, c := range cardsRes.Data.Items {
		if c.UnavailableReason != "" {
			continue
		}
		if c.Kind == "image" {
			imageIDs = append(imageIDs, c.MediaID)
		} else {
			videoIDs = append(videoIDs, c.MediaID)
		}
	}
	videoDims := make(map[uint][2]int, len(videoIDs))
	if len(videoIDs) > 0 && database.DB != nil {
		var rows []dim
		if err := database.DB.Model(&models.Video{}).Select("id, width, height").Where("id IN ?", videoIDs).Scan(&rows).Error; err == nil {
			for _, r := range rows {
				videoDims[r.ID] = [2]int{r.Width, r.Height}
			}
		}
	}
	imageDims := make(map[uint][2]int, len(imageIDs))
	if len(imageIDs) > 0 && database.DB != nil {
		var rows []dim
		if err := database.DB.Model(&models.Image{}).Select("id, width, height").Where("id IN ?", imageIDs).Scan(&rows).Error; err == nil {
			for _, r := range rows {
				imageDims[r.ID] = [2]int{r.Width, r.Height}
			}
		}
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
		isFav := (c.Kind == "video" && favVideos[c.MediaID]) || (c.Kind == "image" && favImages[c.MediaID])
		var dims [2]int
		if c.Kind == "image" {
			dims = imageDims[c.MediaID]
		} else {
			dims = videoDims[c.MediaID]
		}
		out = append(out, iosExploreCard{
			ID:         key,
			EntryID:    c.EntryID,
			ItemKey:    key,
			ItemID:     c.MediaID,
			Kind:       c.Kind,
			Title:      c.Title,
			Width:      dims[0],
			Height:     dims[1],
			Duration:   durSec,
			IsFavorite: isFav,
			ThumbPath:  fmt.Sprintf("/api/ios/v1/thumb/%s/%d", c.Kind, c.MediaID),
			MediaPath:  fmt.Sprintf("/api/ios/v1/media/%s/%d", c.Kind, c.MediaID),
		})
	}
	return out, eligibleTotal
}

func (s *iosHTTPServer) runIOSExploreAction(snap *services.ExplorationSnapshot, action string, entryIDs []uint) services.ExplorationResult {
	req := services.ExplorationRequest{
		ExplorationContext: snap.ExplorationContext,
		RoundID:            snap.RoundID,
		ExpectedRevision:   snap.Revision,
		RequestID:          fmt.Sprintf("%d:%s", snap.Revision, uuid.NewString()),
		Action:             action,
		EntryIDs:           entryIDs,
	}
	return s.app.UpdateMediaExploration(req)
}

func (s *iosHTTPServer) ensureFreshIOSExploreBatch(
	res services.ExplorationResult,
	limit int,
	excludeKeys map[string]struct{},
	onlyFavorites bool,
) (services.ExplorationResult, []iosExploreCard) {
	if res.Status != "ok" || res.Data == nil {
		return res, []iosExploreCard{}
	}
	items, _ := s.buildIOSExploreCards(res.Data, limit, excludeKeys, onlyFavorites)
	if len(items) > 0 || res.Data.AvailableCount == 0 {
		return res, items
	}

	// Current scene has no remaining unpresented unwatched entries; advance to next scene.
	nextRes := s.runIOSExploreAction(res.Data, "next", nil)
	if nextRes.Status == "ok" && nextRes.Data != nil {
		res = nextRes
		items, _ = s.buildIOSExploreCards(res.Data, limit, excludeKeys, onlyFavorites)
		if len(items) > 0 {
			return res, items
		}
	}

	// Entire round exhausted; start a fresh shuffled round automatically.
	if res.Data != nil {
		reshuffleRes := s.runIOSExploreAction(res.Data, "reshuffle", nil)
		if reshuffleRes.Status == "ok" && reshuffleRes.Data != nil {
			res = reshuffleRes
			items, _ = s.buildIOSExploreCards(res.Data, limit, excludeKeys, onlyFavorites)
		}
	}
	return res, items
}

func (s *iosHTTPServer) writeIOSExplorePayload(w http.ResponseWriter, res services.ExplorationResult, items []iosExploreCard, rawScope string) {
	sessionID := ""
	scope := rawScope
	if strings.TrimSpace(scope) == "" {
		scope = "all"
	}
	var total, remaining int64
	if res.Status == "ok" && res.Data != nil {
		sessionID = res.Data.SceneID
		if !isIOSExploreFavoritesScope(scope) {
			scope = res.Data.Scope
		}
		total = res.Data.AvailableCount
		remaining = res.Data.RemainingCount
	}
	if items == nil {
		items = []iosExploreCard{}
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
	rawScope := strings.TrimSpace(r.URL.Query().Get("scope"))
	onlyFavorites := isIOSExploreFavoritesScope(rawScope)
	scope := normalizeIOSExploreScope(rawScope)

	opened := s.app.OpenMediaExploration(scope)
	res, items := s.ensureFreshIOSExploreBatch(opened, defaultIOSExploreBatchSize, nil, onlyFavorites)
	s.writeIOSExplorePayload(w, res, items, rawScope)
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
	onlyFavorites := isIOSExploreFavoritesScope(body.Scope)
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
	limit := body.Count
	if limit <= 0 {
		limit = defaultIOSExploreBatchSize
	}
	res, items := s.ensureFreshIOSExploreBatch(opened, limit, exclude, onlyFavorites)
	var remaining int64
	if res.Status == "ok" && res.Data != nil {
		remaining = res.Data.RemainingCount
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"status":    res.Status,
		"items":     items,
		"remaining": remaining,
		"has_more":  remaining > int64(len(items)),
	})
}

func resolveIOSSceneEntryIDs(snap *services.ExplorationSnapshot, requestedEntryIDs []uint, itemKeys []string, singleItemID uint, singleKind string) []uint {
	if snap == nil || len(snap.Entries) == 0 {
		return nil
	}
	validEntry := make(map[uint]bool, len(snap.Entries))
	byKey := make(map[string]uint, len(snap.Entries))
	for _, e := range snap.Entries {
		validEntry[e.EntryID] = true
		byKey[fmt.Sprintf("%s:%d", e.Kind, e.MediaID)] = e.EntryID
	}

	seen := map[uint]bool{}
	out := make([]uint, 0, len(requestedEntryIDs)+len(itemKeys)+1)
	addID := func(id uint) {
		if id == 0 || !validEntry[id] || seen[id] {
			return
		}
		seen[id] = true
		out = append(out, id)
	}
	for _, id := range requestedEntryIDs {
		addID(id)
	}
	for _, k := range itemKeys {
		if id := byKey[strings.TrimSpace(k)]; id != 0 {
			addID(id)
		}
	}
	if len(out) == 0 && singleItemID > 0 {
		for _, e := range snap.Entries {
			if e.MediaID == singleItemID && (singleKind == "" || e.Kind == singleKind) {
				addID(e.EntryID)
				break
			}
		}
	}
	return out
}

func (s *iosHTTPServer) handleExploreUpdate(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		services.ExplorationRequest
		ItemKey   string   `json:"item_key"`
		ItemKeys  []string `json:"item_keys"`
		ItemID    uint     `json:"item_id"`
		Kind      string   `json:"kind"`
		SessionID string   `json:"session_id"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	req := body.ExplorationRequest
	rawScope := strings.TrimSpace(req.Scope)
	onlyFavorites := isIOSExploreFavoritesScope(rawScope)
	req.Scope = normalizeIOSExploreScope(rawScope)

	// Normalize iOS friendly action aliases ("advance" / "next_round").
	switch strings.TrimSpace(strings.ToLower(req.Action)) {
	case "advance":
		opened := s.app.OpenMediaExploration(req.Scope)
		if opened.Status != "ok" || opened.Data == nil {
			s.writeIOSExplorePayload(w, opened, nil, rawScope)
			return
		}
		current := opened
		presentIDs := resolveIOSSceneEntryIDs(current.Data, req.EntryIDs, body.ItemKeys, body.ItemID, body.Kind)
		if len(presentIDs) > 0 {
			for start := 0; start < len(presentIDs); start += 100 {
				end := start + 100
				if end > len(presentIDs) {
					end = len(presentIDs)
				}
				updated := s.runIOSExploreAction(current.Data, "present", presentIDs[start:end])
				if updated.Status == "ok" && updated.Data != nil {
					current = updated
				}
			}
		} else {
			nextRes := s.runIOSExploreAction(current.Data, "next", nil)
			if nextRes.Status == "ok" && nextRes.Data != nil {
				current = nextRes
			}
		}
		res, items := s.ensureFreshIOSExploreBatch(current, defaultIOSExploreBatchSize, nil, onlyFavorites)
		s.writeIOSExplorePayload(w, res, items, rawScope)
		return

	case "next_round", "reshuffle":
		opened := s.app.OpenMediaExploration(req.Scope)
		if opened.Status != "ok" || opened.Data == nil {
			s.writeIOSExplorePayload(w, opened, nil, rawScope)
			return
		}
		reshuffled := s.runIOSExploreAction(opened.Data, "reshuffle", nil)
		res, items := s.ensureFreshIOSExploreBatch(reshuffled, defaultIOSExploreBatchSize, nil, onlyFavorites)
		s.writeIOSExplorePayload(w, res, items, rawScope)
		return
	}

	if req.DatabaseEpoch == "" || req.RequestID == "" || req.RoundID == "" || req.ExpectedRevision == 0 {
		opened := s.app.OpenMediaExploration(req.Scope)
		if opened.Status != "ok" || opened.Data == nil {
			s.writeIOSExplorePayload(w, opened, nil, rawScope)
			return
		}
		snap := opened.Data
		req.DatabaseEpoch = snap.DatabaseEpoch
		req.SceneID = snap.SceneID
		req.RoundID = snap.RoundID
		req.ExpectedRevision = snap.Revision
		req.RequestID = fmt.Sprintf("%d:%s", snap.Revision, uuid.NewString())
		if req.Action == "present" {
			req.EntryIDs = resolveIOSSceneEntryIDs(snap, req.EntryIDs, body.ItemKeys, body.ItemID, body.Kind)
			if len(req.EntryIDs) == 0 {
				res, items := s.ensureFreshIOSExploreBatch(opened, defaultIOSExploreBatchSize, nil, onlyFavorites)
				s.writeIOSExplorePayload(w, res, items, rawScope)
				return
			}
		}
	}
	updated := s.app.UpdateMediaExploration(req)
	res, items := s.ensureFreshIOSExploreBatch(updated, defaultIOSExploreBatchSize, nil, onlyFavorites)
	s.writeIOSExplorePayload(w, res, items, rawScope)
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

type iosWatchlistEntryView struct {
	models.WatchlistEntry
	HasPoster     bool   `json:"has_poster"`
	Origin        string `json:"origin"`
	InLibrary     bool   `json:"in_library"`
	LinkedVideoID *uint  `json:"linked_video_id,omitempty"`
}

func (s *iosHTTPServer) handleWatchlist(w http.ResponseWriter, r *http.Request, route string) {
	if route == "watchlist" {
		switch r.Method {
		case http.MethodGet:
			q := r.URL.Query().Get("q")
			cursor := parseIOSUintQuery(r, "cursor", 0)
			limit := parseIOSIntQuery(r, "limit", 80)
			page, err := s.app.ListWatchlist(q, cursor, limit)
			if err != nil {
				writeIOSError(w, http.StatusInternalServerError, "watchlist_failed", err.Error())
				return
			}
			ids := make([]uint, 0, len(page.Entries))
			for _, e := range page.Entries {
				ids = append(ids, e.ID)
			}
			var libStates map[uint]services.WatchlistLibraryState
			if len(ids) > 0 && len(ids) <= 200 {
				libStates, _ = s.app.ListWatchlistLibraryState(ids)
			}
			views := make([]iosWatchlistEntryView, 0, len(page.Entries))
			for _, e := range page.Entries {
				v := iosWatchlistEntryView{
					WatchlistEntry: e,
					HasPoster:      strings.TrimSpace(e.PosterPath) != "",
					Origin:         page.Origins[e.ID],
				}
				if st, ok := libStates[e.ID]; ok && len(st.Linked) > 0 {
					v.InLibrary = true
					vid := st.Linked[0].VideoID
					v.LinkedVideoID = &vid
				}
				views = append(views, v)
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"entries": views,
				"items":   views,
				"next_id": page.NextID,
				"origins": page.Origins,
				"total":   len(views),
			})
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

	restWL := strings.TrimPrefix(route, "watchlist/")
	if strings.HasSuffix(restWL, "/retry") && r.Method == http.MethodPost {
		id, ok := parseIOSUintParam(strings.TrimSuffix(restWL, "/retry"))
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的想看条目 ID")
			return
		}
		if err := s.app.RetryWatchlistEnrichment(id); err != nil {
			writeIOSError(w, http.StatusBadRequest, "watchlist_retry_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}

	if r.Method != http.MethodDelete {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	id, ok := parseIOSUintParam(restWL)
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
		if openParam := r.URL.Query().Get("open"); openParam == "1" || openParam == "true" {
			_, _ = s.app.OpenMovieChartYear(year)
		}
		page, err := s.app.ListMovieChart(year, sortMode, pageNum, showMarked)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "charts_failed", err.Error())
			return
		}
		years, _ := s.app.ListMovieChartYears()
		if len(years) == 0 {
			cur := time.Now().Year()
			for y := cur + 1; y >= cur-5; y-- {
				years = append(years, y)
			}
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"year":            page.Year,
			"available_years": years,
			"sort":            page.Sort,
			"page":            page.Page,
			"page_size":       page.PageSize,
			"total":           page.Total,
			"has_more":        int64(page.Page*page.PageSize) < page.Total,
			"items":           page.Items,
			"cache":           page.Cache,
			"backfill":        page.Backfill,
		})
		return
	}

	if route == "charts/refresh" {
		if r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		var body struct {
			Year int `json:"year"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Year == 0 {
			body.Year = time.Now().Year()
		}
		if err := s.app.RefreshMovieChart(body.Year); err != nil {
			writeIOSError(w, http.StatusBadRequest, "charts_refresh_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true, "year": body.Year})
		return
	}

	if route == "charts/cancel" {
		if r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		if err := s.app.CancelMovieChartRefresh(); err != nil {
			writeIOSError(w, http.StatusBadRequest, "charts_cancel_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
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
