package app

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strings"
	"unicode/utf8"
	"video-master/database"
	"video-master/internal/appdata"
	"video-master/internal/mobile"
	"video-master/models"
	"video-master/services"
	"video-master/services/subtitleparser"

	"gorm.io/gorm"
)

type iosVideoQueryRequest struct {
	Keyword          string                       `json:"keyword"`
	SearchMode       string                       `json:"search_mode"`
	SmartView        string                       `json:"smart_view"`
	WatchState       string                       `json:"watch_state"`
	FavoritesOnly    bool                         `json:"favorites_only"`
	SavedViewID      uint                         `json:"saved_view_id"`
	TagIDs           []uint                       `json:"tag_ids"`
	PersonID         uint                         `json:"person_id"`
	PersonIDs        []uint                       `json:"person_ids"`
	CollectionID     uint                         `json:"collection_id"`
	MinRating        *float64                     `json:"min_rating"`
	SortMode         string                       `json:"sort_mode"`
	CollapseVersions *bool                        `json:"collapse_versions"`
	Cursor           *services.LibraryVideoCursor `json:"cursor"`
	Limit            int                          `json:"limit"`
}

func (s *iosHTTPServer) handleVideosQuery(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var req iosVideoQueryRequest
	if !decodeIOSJSON(w, r, &req) {
		return
	}
	if req.Limit <= 0 {
		req.Limit = 48
	}
	if req.Limit > 200 {
		req.Limit = 200
	}

	if req.CollectionID > 0 {
		detail, err := s.app.GetCollectionDetail(req.CollectionID)
		if err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				writeIOSError(w, http.StatusNotFound, "collection_not_found", "作品集不存在")
				return
			}
			writeIOSError(w, http.StatusInternalServerError, "query_failed", err.Error())
			return
		}
		videos := make([]models.Video, 0, len(detail.Videos))
		kw := strings.ToLower(strings.TrimSpace(req.Keyword))
		for _, item := range detail.Videos {
			v := item.Video
			if kw != "" && !strings.Contains(strings.ToLower(v.Name), kw) && !strings.Contains(strings.ToLower(v.DisplayTitle), kw) && !strings.Contains(strings.ToLower(v.OriginalTitle), kw) {
				continue
			}
			if req.MinRating != nil && (v.PersonalRating == nil || *v.PersonalRating < *req.MinRating) {
				continue
			}
			videos = append(videos, v)
		}
		cards := toIOSVideoCards(r.Context(), videos, nil)
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"videos":      cards,
			"total":       int64(len(cards)),
			"next_cursor": nil,
			"has_more":    false,
		})
		return
	}

	filter := services.LibraryFilter{
		SearchMode:       "file",
		SortMode:         "added_desc",
		CollapseVersions: true,
	}
	if req.SavedViewID > 0 && database.DB != nil {
		var saved models.SavedLibraryView
		if err := database.DB.First(&saved, req.SavedViewID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				writeIOSError(w, http.StatusNotFound, "saved_view_not_found", "保存视图不存在")
				return
			}
			writeIOSError(w, http.StatusInternalServerError, "saved_view_failed", err.Error())
			return
		}
		filter.SearchMode = saved.SearchMode
		filter.Keyword = saved.Keyword
		filter.DirectoryKeyword = saved.DirectoryKeyword
		filter.FilenameKeyword = saved.FilenameKeyword
		filter.SmartView = saved.SmartView
		filter.WatchState = saved.WatchState
		filter.FavoritesOnly = saved.FavoritesOnly
		filter.MinDurationSeconds = saved.MinDurationSeconds
		filter.MaxDurationSeconds = saved.MaxDurationSeconds
		filter.MinSize = saved.MinSize
		filter.MaxSize = saved.MaxSize
		filter.MinHeight = saved.MinHeight
		filter.MaxHeight = saved.MaxHeight
		filter.MinRating = saved.MinRating
		filter.MaxRating = saved.MaxRating
		filter.Missing = saved.Missing
		filter.SortMode = saved.SortMode
		if strings.TrimSpace(saved.TagIDsJSON) != "" {
			var ids []uint
			if json.Unmarshal([]byte(saved.TagIDsJSON), &ids) == nil {
				filter.TagIDs = ids
			}
		}
		if strings.TrimSpace(saved.PersonIDsJSON) != "" {
			var ids []uint
			if json.Unmarshal([]byte(saved.PersonIDsJSON), &ids) == nil {
				filter.PersonIDs = ids
			}
		}
	}
	if req.Keyword != "" {
		filter.Keyword = req.Keyword
	}
	if req.SearchMode != "" {
		filter.SearchMode = req.SearchMode
	}
	if req.SmartView != "" {
		filter.SmartView = req.SmartView
	}
	if req.WatchState != "" {
		filter.WatchState = req.WatchState
	}
	if req.FavoritesOnly {
		filter.FavoritesOnly = true
	}
	if len(req.TagIDs) > 0 {
		filter.TagIDs = req.TagIDs
	}
	if len(req.PersonIDs) > 0 {
		filter.PersonIDs = req.PersonIDs
	} else if req.PersonID > 0 {
		filter.PersonIDs = []uint{req.PersonID}
	}
	if req.MinRating != nil {
		filter.MinRating = req.MinRating
	}
	if req.SortMode != "" {
		if req.SortMode == "recent_played" {
			filter.SmartView = services.LibraryViewRecentlyPlayed
			filter.SortMode = services.LibrarySortAddedDesc
		} else {
			filter.SortMode = req.SortMode
		}
	}
	if req.CollapseVersions != nil {
		filter.CollapseVersions = *req.CollapseVersions
	}

	page, err := s.app.videoService.SearchLibraryVideoPage(filter, req.Cursor, req.Limit)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "query_failed", err.Error())
		return
	}
	total, err := s.app.videoService.CountLibraryVideos(filter)
	if err != nil {
		total = int64(len(page.Videos))
	}
	cards := toIOSVideoCards(r.Context(), page.Videos, page.VersionGroups)
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"videos":      cards,
		"total":       total,
		"next_cursor": page.NextCursor,
		"has_more":    page.NextCursor != nil,
	})
}

func (s *iosHTTPServer) handleVideosRandom(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		SmartView     string `json:"smart_view"`
		Mode          string `json:"mode"`
		UnwatchedOnly bool   `json:"unwatched_only"`
		TagIDs        []uint `json:"tag_ids"`
		PersonID      uint   `json:"person_id"`
		PersonIDs     []uint `json:"person_ids"`
		ExcludeIDs    []uint `json:"exclude_ids"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	personIDs := body.PersonIDs
	if len(personIDs) == 0 && body.PersonID > 0 {
		personIDs = []uint{body.PersonID}
	}
	req := services.RandomPlayRequest{
		Filter: services.LibraryFilter{
			SmartView: body.SmartView,
			TagIDs:    body.TagIDs,
			PersonIDs: personIDs,
		},
		ExcludeIDs: body.ExcludeIDs,
	}
	mode := strings.TrimSpace(body.Mode)
	if mode == "" && body.UnwatchedOnly {
		mode = "unwatched"
	}
	switch mode {
	case "", "balanced":
	case "unwatched":
		req.WatchState = services.RandomWatchUnwatched
	case "favorites":
		req.FavoritesOnly = true
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_mode", "不支持的随机模式")
		return
	}
	picked, err := s.app.videoService.PickRandomVideos(req, 1)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "random_failed", err.Error())
		return
	}
	if picked == nil || len(picked.Videos) == 0 {
		writeIOSError(w, http.StatusNotFound, "no_eligible_videos", "当前筛选范围没有可用的视频")
		return
	}
	cards := toIOSVideoCards(r.Context(), picked.Videos[:1], nil)
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"video":  cards[0],
		"reason": picked.SelectionReason,
	})
}

func (s *iosHTTPServer) handleVideoByID(w http.ResponseWriter, r *http.Request, rest string) {
	parts := strings.Split(strings.Trim(rest, "/"), "/")
	if len(parts) == 0 || parts[0] == "" {
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
		return
	}
	videoID, ok := parseIOSUintParam(parts[0])
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的视频 ID")
		return
	}

	if len(parts) == 1 {
		switch r.Method {
		case http.MethodGet:
			s.handleGetVideoDetail(w, r, videoID)
		case http.MethodPatch:
			s.handlePatchVideo(w, r, videoID)
		default:
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		}
		return
	}

	switch parts[1] {
	case "progress":
		if len(parts) != 2 || r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		s.handleVideoProgress(w, r, videoID)
	case "tags":
		s.handleVideoTags(w, r, videoID, parts[2:])
	case "ai-tags":
		if len(parts) != 2 {
			writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
			return
		}
		s.handleVideoAITags(w, r, videoID)
	case "people":
		s.handleVideoPeople(w, r, videoID, parts[2:])
	case "collections":
		s.handleVideoCollections(w, r, videoID, parts[2:])
	case "bookmarks":
		s.handleVideoBookmarks(w, r, videoID, parts[2:])
	case "trash":
		if len(parts) != 2 || r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		s.handleVideoTrash(w, r, videoID)
	case "similar":
		if len(parts) != 2 || r.Method != http.MethodGet {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		s.handleVideoSimilar(w, r, videoID)
	case "subtitle":
		if len(parts) != 2 || r.Method != http.MethodGet {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		s.handleVideoSubtitle(w, r, videoID)
	default:
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
	}
}

func (s *iosHTTPServer) handleGetVideoDetail(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	sourcePath, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	details, err := s.app.GetVideoDetails(videoID)
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "video_detail_failed", err.Error())
		return
	}

	sourceVersion := ""
	if info, statErr := os.Stat(sourcePath); statErr == nil && info.Mode().IsRegular() {
		sourceVersion = services.IOSVideoSourceVersion(videoID, info.Size(), info.ModTime().UnixNano())
	}

	var versionGroup *services.VersionGroupDetail
	if database.DB != nil {
		var member models.VideoVersionMember
		if err := database.DB.WithContext(ctx).Where("video_id = ?", videoID).First(&member).Error; err == nil && member.GroupID > 0 {
			if vg, vgErr := s.app.GetVersionGroup(member.GroupID); vgErr == nil {
				versionGroup = vg
			}
		}
	}

	var chaptersData any
	if chRes := s.app.GetVideoChapterSets(videoID); chRes.Status == "ok" {
		chaptersData = chRes.Data
	}

	var contentAnalysis any
	if caRes := s.app.GetVideoContentAnalysis(videoID); caRes.Status == "ok" && caRes.Data != nil {
		contentAnalysis = caRes.Data
	}

	aiTagCandidates := s.listIOSPendingAITagCandidates(videoID)

	bookmarks := []services.BookmarkDTO{}
	if bmPage, bmErr := s.app.ListVideoBookmarks(services.BookmarkQuery{VideoID: videoID, Limit: 50}); bmErr == nil && bmPage != nil && bmPage.Items != nil {
		bookmarks = bmPage.Items
	}

	diary := []models.ViewingDiaryEntry{}
	if database.DB != nil {
		var rows []models.ViewingDiaryEntry
		if err := database.DB.WithContext(ctx).
			Where("video_id = ?", videoID).
			Order("watched_on DESC, id DESC").
			Limit(50).
			Find(&rows).Error; err == nil && rows != nil {
			diary = rows
		}
	}

	dirRecs := []iosVideoCard{}
	tagRecs := []iosVideoCard{}
	if recs, recErr := s.app.GetVideoRecommendations(videoID); recErr == nil && recs != nil {
		dirModels := make([]models.Video, 0, len(recs.Directory))
		for _, item := range recs.Directory {
			dirModels = append(dirModels, item.Video)
		}
		tagModels := make([]models.Video, 0, len(recs.Tags))
		for _, item := range recs.Tags {
			tagModels = append(tagModels, item.Video)
		}
		dirRecs = toIOSVideoCards(ctx, dirModels, nil)
		tagRecs = toIOSVideoCards(ctx, tagModels, nil)
	}

	peopleRecs := []iosVideoCard{}
	if len(details.People) > 0 {
		if pd, pdErr := s.app.GetPersonDetail(details.People[0].Person.ID, 0, 12); pdErr == nil && pd != nil {
			filtered := make([]models.Video, 0, len(pd.Videos))
			for _, v := range pd.Videos {
				if v.ID != videoID {
					filtered = append(filtered, v)
				}
			}
			peopleRecs = toIOSVideoCards(ctx, filtered, nil)
		}
	}

	similar := []iosVideoCard{}
	if svc := s.app.semanticIndexService(); svc != nil && svc.Status().Available {
		if page, simErr := s.app.FindSimilarVideos(services.SemanticSimilarRequest{VideoID: videoID, Limit: 8}); simErr == nil && page != nil {
			simModels := make([]models.Video, 0, len(page.Hits))
			for _, h := range page.Hits {
				simModels = append(simModels, h.Video)
			}
			similar = toIOSVideoCards(ctx, simModels, nil)
		}
	}

	cards := toIOSVideoCards(ctx, []models.Video{details.Video}, nil)
	card := cards[0]
	if details.ExternalSubtitle != nil && details.ExternalSubtitle.SegmentCount > 0 {
		card.HasSubtitle = true
	}

	writeIOSJSON(w, http.StatusOK, map[string]any{
		"video":              card,
		"description":        details.Video.Description,
		"directory":          details.Video.Directory,
		"source_version":     sourceVersion,
		"streams":            details.Streams,
		"technical_metadata": details.TechnicalMetadata,
		"external_subtitle":  details.ExternalSubtitle,
		"people":             details.People,
		"collections":        details.Collections,
		"version_group":      versionGroup,
		"chapters":           chaptersData,
		"content_analysis":   contentAnalysis,
		"ai_tag_candidates":  aiTagCandidates,
		"bookmarks":          bookmarks,
		"diary":              diary,
		"recommendations": map[string]any{
			"directory": dirRecs,
			"tags":      tagRecs,
			"people":    peopleRecs,
		},
		"similar": similar,
	})
}

func (s *iosHTTPServer) handlePatchVideo(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	var body struct {
		DisplayTitle   *string  `json:"display_title"`
		OriginalTitle  *string  `json:"original_title"`
		Description    *string  `json:"description"`
		Year           *int     `json:"year"`
		ClearYear      bool     `json:"clear_year"`
		PersonalRating *float64 `json:"personal_rating"`
		ClearRating    bool     `json:"clear_rating"`
		Favorite       *bool    `json:"favorite"`
		Liked          *bool    `json:"liked"`
		Watched        *bool    `json:"watched"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}

	hasMetadataEdit := body.DisplayTitle != nil || body.OriginalTitle != nil || body.Description != nil || body.Year != nil || body.ClearYear
	hasRatingEdit := body.PersonalRating != nil || body.ClearRating

	if hasMetadataEdit {
		current, err := s.app.GetVideoDetails(videoID)
		if err != nil {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
			return
		}
		personIDs := make([]uint, 0, len(current.People))
		for _, p := range current.People {
			personIDs = append(personIDs, p.Person.ID)
		}
		collectionIDs := make([]uint, 0, len(current.Collections))
		for _, c := range current.Collections {
			collectionIDs = append(collectionIDs, c.Collection.ID)
		}
		update := services.VideoDetailsUpdate{
			VideoID:        videoID,
			DisplayTitle:   current.Video.DisplayTitle,
			OriginalTitle:  current.Video.OriginalTitle,
			Description:    current.Video.Description,
			PersonalRating: current.Video.PersonalRating,
			Year:           current.Video.Year,
			PersonIDs:      personIDs,
			CollectionIDs:  collectionIDs,
		}
		if body.DisplayTitle != nil {
			update.DisplayTitle = *body.DisplayTitle
		}
		if body.OriginalTitle != nil {
			update.OriginalTitle = *body.OriginalTitle
		}
		if body.Description != nil {
			update.Description = *body.Description
		}
		if body.ClearYear {
			update.Year = nil
		} else if body.Year != nil {
			update.Year = body.Year
		}
		if body.ClearRating {
			update.PersonalRating = nil
		} else if body.PersonalRating != nil {
			update.PersonalRating = body.PersonalRating
		}
		if _, err := s.app.UpdateVideoDetails(update); err != nil {
			writeIOSError(w, http.StatusBadRequest, "update_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceIOS, []uint{videoID}, nil)
	} else if hasRatingEdit {
		var rating *float64
		if !body.ClearRating {
			rating = body.PersonalRating
		}
		if _, err := s.app.UpdateVideoRating(videoID, rating); err != nil {
			writeIOSError(w, http.StatusBadRequest, "rating_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionRating, services.MediaStateSourceIOS, []uint{videoID}, nil)
	}

	if body.Favorite != nil {
		if _, err := s.app.videoService.SetVideoFavorite(videoID, *body.Favorite); err != nil {
			writeIOSError(w, http.StatusBadRequest, "favorite_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionFavorite, services.MediaStateSourceIOS, []uint{videoID}, nil)
	}
	if body.Liked != nil {
		if _, err := s.app.videoService.SetVideoLiked(videoID, *body.Liked); err != nil {
			writeIOSError(w, http.StatusBadRequest, "like_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionLike, services.MediaStateSourceIOS, []uint{videoID}, nil)
	}
	if body.Watched != nil {
		if _, err := s.app.videoService.SetVideoWatched(videoID, *body.Watched); err != nil {
			writeIOSError(w, http.StatusBadRequest, "watched_failed", err.Error())
			return
		}
		if s.app.shortFeedService != nil {
			s.app.shortFeedService.InvalidateCandidates()
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionWatched, services.MediaStateSourceIOS, []uint{videoID}, nil)
	}

	updated, err := s.app.videoService.GetVideo(videoID)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在")
		return
	}
	cards := toIOSVideoCards(ctx, []models.Video{*updated}, nil)
	writeIOSJSON(w, http.StatusOK, map[string]any{"video": cards[0]})
}

func (s *iosHTTPServer) handleVideoProgress(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	var body struct {
		Position  float64 `json:"position"`
		Duration  float64 `json:"duration"`
		Completed bool    `json:"completed"`
		Origin    string  `json:"origin"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	origin := strings.TrimSpace(body.Origin)
	if origin == "" {
		origin = "resume"
	}
	updated, err := s.app.videoService.UpdateVideoWatchProgress(videoID, body.Position, body.Duration, body.Completed, origin)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "progress_failed", err.Error())
		return
	}
	if s.app.shortFeedService != nil {
		s.app.shortFeedService.InvalidateCandidates()
	}
	services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionProgress, services.MediaStateSourceIOS, []uint{videoID}, nil)
	cards := toIOSVideoCards(ctx, []models.Video{*updated}, nil)
	writeIOSJSON(w, http.StatusOK, map[string]any{"video": cards[0]})
}

func (s *iosHTTPServer) handleVideoTags(w http.ResponseWriter, r *http.Request, videoID uint, rest []string) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	if len(rest) == 0 && r.Method == http.MethodPost {
		var body struct {
			TagID uint `json:"tag_id"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		if body.TagID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_tag_id", "无效的标签 ID")
			return
		}
		if err := s.app.videoService.AddTagToVideo(videoID, body.TagID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "tag_add_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionTag, services.MediaStateSourceIOS, []uint{videoID}, nil)
		updated, err := s.app.videoService.GetVideo(videoID)
		if err != nil {
			writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
			return
		}
		cards := toIOSVideoCards(ctx, []models.Video{*updated}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]any{"video": cards[0]})
		return
	}
	if len(rest) == 1 && r.Method == http.MethodDelete {
		tagID, ok := parseIOSUintParam(rest[0])
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_tag_id", "无效的标签 ID")
			return
		}
		if err := s.app.videoService.RemoveTagFromVideo(videoID, tagID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "tag_remove_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionTag, services.MediaStateSourceIOS, []uint{videoID}, nil)
		updated, err := s.app.videoService.GetVideo(videoID)
		if err != nil {
			writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
			return
		}
		cards := toIOSVideoCards(ctx, []models.Video{*updated}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]any{"video": cards[0]})
		return
	}
	writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
}

func (s *iosHTTPServer) listIOSPendingAITagCandidates(videoID uint) []services.AITaggingReviewItem {
	out := []services.AITaggingReviewItem{}
	if s == nil || s.app == nil || s.app.aiTaggingService == nil || videoID == 0 {
		return out
	}
	page, err := s.app.aiTaggingService.ListCandidatePage(videoID, "", models.AITagCandidateStatusPending, 0, 50)
	if err != nil || page == nil || len(page.Items) == 0 {
		return out
	}
	out = make([]services.AITaggingReviewItem, 0, len(page.Items))
	for _, item := range page.Items {
		item.Video = nil
		out = append(out, item)
	}
	return out
}

func (s *iosHTTPServer) approveSingleIOSAITagCandidate(ctx context.Context, videoID uint, candidateID uint) error {
	if database.DB == nil || s.app == nil || s.app.aiTaggingService == nil {
		return errors.New("AI 审阅服务未初始化")
	}
	var candidate models.AITagCandidate
	if err := database.DB.WithContext(ctx).Where("id = ? AND video_id = ?", candidateID, videoID).First(&candidate).Error; err != nil {
		return err
	}
	if candidate.MatchedTagID != nil && *candidate.MatchedTagID > 0 {
		_, err := s.app.ApproveAITagCandidate(candidate.ID)
		return err
	}
	_, err := s.app.ApproveStructuredFacetCandidate(services.ApproveStructuredFacetRequest{CandidateID: candidate.ID})
	return err
}

func (s *iosHTTPServer) handleVideoAITags(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	if r.Method == http.MethodGet {
		writeIOSJSON(w, http.StatusOK, map[string]any{
			"items": s.listIOSPendingAITagCandidates(videoID),
		})
		return
	}
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if s.app == nil || s.app.aiTaggingService == nil {
		writeIOSError(w, http.StatusServiceUnavailable, "ai_review_unavailable", "AI 审阅服务未初始化")
		return
	}
	var body struct {
		Action      string `json:"action"`
		CandidateID uint   `json:"candidate_id"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	approvedCount := 0
	tagsChanged := false
	switch strings.TrimSpace(body.Action) {
	case "approve":
		if body.CandidateID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_candidate_id", "无效的候选标签 ID")
			return
		}
		if err := s.approveSingleIOSAITagCandidate(ctx, videoID, body.CandidateID); err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				writeIOSError(w, http.StatusNotFound, "candidate_not_found", "待审标签不存在")
				return
			}
			writeIOSError(w, http.StatusBadRequest, "ai_tag_approve_failed", err.Error())
			return
		}
		approvedCount = 1
		tagsChanged = true
	case "approve_all":
		pending := s.listIOSPendingAITagCandidates(videoID)
		var lastErr error
		for _, item := range pending {
			if err := s.approveSingleIOSAITagCandidate(ctx, videoID, item.ID); err != nil {
				lastErr = err
				continue
			}
			approvedCount++
		}
		if approvedCount == 0 && lastErr != nil {
			writeIOSError(w, http.StatusBadRequest, "ai_tag_approve_failed", lastErr.Error())
			return
		}
		tagsChanged = approvedCount > 0
	case "reject":
		if body.CandidateID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_candidate_id", "无效的候选标签 ID")
			return
		}
		var candidate models.AITagCandidate
		if err := database.DB.WithContext(ctx).Where("id = ? AND video_id = ?", body.CandidateID, videoID).First(&candidate).Error; err != nil {
			writeIOSError(w, http.StatusNotFound, "candidate_not_found", "待审标签不存在")
			return
		}
		if err := s.app.RejectAITagCandidate(candidate.ID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "ai_tag_reject_failed", err.Error())
			return
		}
	case "reject_all":
		if _, err := s.app.RejectAITagCandidatesByVideo(videoID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "ai_tag_reject_failed", err.Error())
			return
		}
	default:
		writeIOSError(w, http.StatusBadRequest, "invalid_action", "不支持的待审标签操作")
		return
	}

	if tagsChanged {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionTag, services.MediaStateSourceIOS, []uint{videoID}, nil)
	}
	tags := []iosTag{}
	if details, err := s.app.GetVideoDetails(videoID); err == nil && details != nil {
		cards := toIOSVideoCards(ctx, []models.Video{details.Video}, nil)
		if len(cards) > 0 && cards[0].Tags != nil {
			tags = cards[0].Tags
		}
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"approved":          approvedCount,
		"tags":              tags,
		"ai_tag_candidates": s.listIOSPendingAITagCandidates(videoID),
	})
}

func (s *iosHTTPServer) handleVideoPeople(w http.ResponseWriter, r *http.Request, videoID uint, rest []string) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	if len(rest) == 0 && r.Method == http.MethodPost {
		var body struct {
			PersonID uint `json:"person_id"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		if body.PersonID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_person_id", "无效的人物 ID")
			return
		}
		if err := s.app.AddPersonVideo(body.PersonID, videoID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "person_add_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceIOS, []uint{videoID}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}
	if len(rest) == 1 && r.Method == http.MethodDelete {
		personID, ok := parseIOSUintParam(rest[0])
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_person_id", "无效的人物 ID")
			return
		}
		removed, err := s.app.RemovePersonVideo(personID, videoID)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "person_remove_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceIOS, []uint{videoID}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]any{"ok": true, "person_removed": removed})
		return
	}
	writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
}

func (s *iosHTTPServer) handleVideoCollections(w http.ResponseWriter, r *http.Request, videoID uint, rest []string) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	if len(rest) == 0 && r.Method == http.MethodPost {
		var body struct {
			CollectionID uint `json:"collection_id"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		if body.CollectionID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_collection_id", "无效的作品集 ID")
			return
		}
		if err := s.app.AddCollectionVideo(body.CollectionID, videoID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "collection_add_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceIOS, []uint{videoID}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}
	if len(rest) == 1 && r.Method == http.MethodDelete {
		collectionID, ok := parseIOSUintParam(rest[0])
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_collection_id", "无效的作品集 ID")
			return
		}
		if err := s.app.RemoveCollectionVideo(collectionID, videoID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "collection_remove_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceIOS, []uint{videoID}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
		return
	}
	writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
}

func (s *iosHTTPServer) handleVideoBookmarks(w http.ResponseWriter, r *http.Request, videoID uint, rest []string) {
	if len(rest) == 0 && r.Method == http.MethodPost {
		var input services.BookmarkInput
		if !decodeIOSJSON(w, r, &input) {
			return
		}
		input.VideoID = videoID
		if input.ID == 0 && strings.TrimSpace(input.SourceToken) == "" {
			if sourcePath, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "video", videoID); err == nil {
				if info, statErr := os.Stat(sourcePath); statErr == nil && info.Mode().IsRegular() {
					input.SourceToken = services.IOSVideoSourceVersion(videoID, info.Size(), info.ModTime().UnixNano())
				}
			}
		}
		bm, err := s.app.SaveVideoBookmark(input)
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "bookmark_save_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionBookmark, services.MediaStateSourceIOS, []uint{videoID}, nil)
		writeIOSJSON(w, http.StatusOK, bm)
		return
	}
	if len(rest) == 1 && r.Method == http.MethodDelete {
		bmID, ok := parseIOSUintParam(rest[0])
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_bookmark_id", "无效的书签 ID")
			return
		}
		revision := parseIOSUint64Query(r, "revision", 0)
		if err := s.app.DeleteVideoBookmark(bmID, revision); err != nil {
			writeIOSError(w, http.StatusBadRequest, "bookmark_delete_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionBookmark, services.MediaStateSourceIOS, []uint{videoID}, nil)
		writeIOSJSON(w, http.StatusOK, map[string]bool{"deleted": true})
		return
	}
	writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
}

func (s *iosHTTPServer) handleVideoTrash(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	sourcePath, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	var body struct {
		DeleteFile    bool   `json:"delete_file"`
		SourceVersion string `json:"source_version"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if body.SourceVersion != "" {
		info, statErr := os.Stat(sourcePath)
		if statErr != nil || !info.Mode().IsRegular() || services.IOSVideoSourceVersion(videoID, info.Size(), info.ModTime().UnixNano()) != body.SourceVersion {
			writeIOSError(w, http.StatusConflict, "source_changed", "原文件已变化，请刷新后再试")
			return
		}
	}
	// Never permanently delete from iOS: always moves to desktop system trash or removes DB record only.
	result := s.app.DeleteVideosWithResult([]uint{videoID}, body.DeleteFile, "")
	if result.Succeeded > 0 {
		services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionDelete, services.MediaStateSourceIOS, nil, []uint{videoID})
		writeIOSJSON(w, http.StatusOK, result)
		return
	}
	code := "trash_failed"
	msg := "移入回收站失败"
	if len(result.Items) > 0 {
		if result.Items[0].Code != "" {
			code = result.Items[0].Code
		}
		if result.Items[0].Message != "" {
			msg = result.Items[0].Message
		}
	}
	writeIOSError(w, http.StatusConflict, code, msg)
}

func (s *iosHTTPServer) handleVideoSimilar(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	if _, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID); err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	limit := parseIOSIntQuery(r, "limit", 12)
	if limit <= 0 || limit > 50 {
		limit = 12
	}
	page, err := s.app.FindSimilarVideos(services.SemanticSimilarRequest{
		VideoID: videoID,
		Limit:   limit,
	})
	if err != nil {
		if errors.Is(err, services.ErrSemanticIndexUnavailable) {
			writeIOSJSON(w, http.StatusOK, map[string]any{"videos": []iosVideoCard{}})
			return
		}
		writeIOSError(w, http.StatusBadRequest, "similar_failed", err.Error())
		return
	}
	videos := make([]models.Video, 0, len(page.Hits))
	for _, hit := range page.Hits {
		videos = append(videos, hit.Video)
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"videos": toIOSVideoCards(ctx, videos, nil),
	})
}

func (s *iosHTTPServer) handleVideoSubtitle(w http.ResponseWriter, r *http.Request, videoID uint) {
	ctx := r.Context()
	sourcePath, err := mobile.ResolveVisibleIOSMediaSource(ctx, "video", videoID)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "video_not_found", "视频不存在或不可访问")
		return
	}
	version := strings.TrimSpace(r.URL.Query().Get("version"))
	if version == "" {
		info, statErr := os.Stat(sourcePath)
		if statErr != nil || !info.Mode().IsRegular() {
			writeIOSError(w, http.StatusNotFound, "video_not_found", "视频文件不可访问")
			return
		}
		version = services.IOSVideoSourceVersion(videoID, info.Size(), info.ModTime().UnixNano())
	}
	sub, err := s.app.GetPlaybackSubtitle(services.PlaybackSubtitleRequest{
		VideoID:       videoID,
		SourceVersion: version,
	})
	if err != nil {
		if errors.Is(err, services.ErrQueueSourceChanged) {
			writeIOSError(w, http.StatusConflict, "source_changed", "视频源文件已变化")
			return
		}
		writeIOSError(w, http.StatusBadRequest, "subtitle_failed", err.Error())
		return
	}
	format := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("format")))
	if format == "srt" {
		if sub.Status != "ready" {
			writeIOSError(w, http.StatusNotFound, "subtitle_not_found", "没有可用的外挂字幕")
			return
		}
		srtPath := subtitleparser.SRTPathForVideo(sourcePath)
		data, readErr := os.ReadFile(srtPath)
		if readErr != nil || !utf8.Valid(data) {
			writeIOSError(w, http.StatusNotFound, "subtitle_not_found", "字幕文件不可读")
			return
		}
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("Cache-Control", "private, max-age=60")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
		return
	}
	cues := sub.Cues
	if cues == nil {
		cues = []services.PlaybackSubtitleCue{}
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"status":               sub.Status,
		"cues":                 cues,
		"subtitle_token":       sub.SubtitleToken,
		"subtitle_fingerprint": sub.SubtitleFingerprint,
	})
}

func (s *iosHTTPServer) handleViews(w http.ResponseWriter, r *http.Request, route string) {
	if route == "views" {
		switch r.Method {
		case http.MethodGet:
			views, err := s.app.ListSavedLibraryViews()
			if err != nil {
				writeIOSError(w, http.StatusInternalServerError, "views_failed", err.Error())
				return
			}
			if views == nil {
				views = []models.SavedLibraryView{}
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{"views": views})
		case http.MethodPost:
			var input services.SavedLibraryViewInput
			if !decodeIOSJSON(w, r, &input) {
				return
			}
			view, err := s.app.SaveLibraryView(input)
			if err != nil {
				writeIOSError(w, http.StatusBadRequest, "view_save_failed", err.Error())
				return
			}
			writeIOSJSON(w, http.StatusOK, view)
		default:
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		}
		return
	}

	if r.Method != http.MethodDelete {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	id, ok := parseIOSUintParam(strings.TrimPrefix(route, "views/"))
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的视图 ID")
		return
	}
	if err := s.app.DeleteSavedLibraryView(id); err != nil {
		writeIOSError(w, http.StatusBadRequest, "view_delete_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]bool{"deleted": true})
}

func (s *iosHTTPServer) handleImagesQuery(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Filter       *services.ImageFilter `json:"filter"`
		Keyword      string                `json:"keyword"`
		Directory    string                `json:"directory"`
		TagIDs       []uint                `json:"tag_ids"`
		PersonIDs    []uint                `json:"person_ids"`
		FavoriteOnly bool                  `json:"favorite_only"`
		MinRating    *float64              `json:"min_rating"`
		SortMode     string                `json:"sort_mode"`
		Cursor       *services.ImageCursor `json:"cursor"`
		Limit        int                   `json:"limit"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	filter := services.ImageFilter{}
	if body.Filter != nil {
		filter = *body.Filter
	} else {
		filter = services.ImageFilter{
			Keyword:      body.Keyword,
			Directory:    body.Directory,
			TagIDs:       body.TagIDs,
			PersonIDs:    body.PersonIDs,
			FavoriteOnly: body.FavoriteOnly,
			MinRating:    body.MinRating,
			SortMode:     body.SortMode,
		}
	}
	switch strings.TrimSpace(filter.SortMode) {
	case "taken_desc":
		filter.SortMode = services.ImageSortTaken
	case "added_desc":
		filter.SortMode = services.ImageSortRecent
	case "rating_desc":
		filter.SortMode = services.ImageSortRating
	case "size_desc":
		filter.SortMode = services.ImageSortSize
	case "name_asc":
		filter.SortMode = services.ImageSortName
	}
	limit := body.Limit
	if limit <= 0 {
		limit = 60
	}
	if limit > 200 {
		limit = 200
	}
	page, err := s.app.SearchImagePage(services.ImagePageRequest{
		Filter: filter,
		Cursor: body.Cursor,
		Limit:  limit,
	})
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "image_query_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"images":      toIOSImageCards(page.Images),
		"next_cursor": page.NextCursor,
		"has_more":    page.NextCursor != nil,
	})
}

func (s *iosHTTPServer) handleImageByID(w http.ResponseWriter, r *http.Request, rest string) {
	parts := strings.Split(strings.Trim(rest, "/"), "/")
	if len(parts) == 0 || parts[0] == "" {
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
		return
	}
	imageID, ok := parseIOSUintParam(parts[0])
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的图片 ID")
		return
	}

	if len(parts) == 1 {
		switch r.Method {
		case http.MethodGet:
			if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
				writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在或不可访问")
				return
			}
			detail, err := s.app.GetImageDetail(imageID)
			if err != nil {
				if errors.Is(err, gorm.ErrRecordNotFound) {
					writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在")
					return
				}
				writeIOSError(w, http.StatusInternalServerError, "image_detail_failed", err.Error())
				return
			}
			writeIOSJSON(w, http.StatusOK, map[string]any{
				"image":  toIOSImageCard(detail.Image),
				"detail": detail,
			})
		case http.MethodPatch:
			s.handlePatchImage(w, r, imageID)
		default:
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		}
		return
	}

	switch parts[1] {
	case "tags":
		s.handleImageTags(w, r, imageID, parts[2:])
	case "rotate":
		if len(parts) != 2 || r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		s.handleRotateImage(w, r, imageID)
	case "trash":
		if len(parts) != 2 || r.Method != http.MethodPost {
			writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
			return
		}
		s.handleImageTrash(w, r, imageID)
	default:
		writeIOSError(w, http.StatusNotFound, "not_found", "接口不存在")
	}
}

func (s *iosHTTPServer) handleRotateImage(w http.ResponseWriter, r *http.Request, imageID uint) {
	var body struct {
		Degrees int `json:"degrees"`
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, iosMaxRequestBodyBytes))
	if err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeIOSError(w, http.StatusRequestEntityTooLarge, "body_too_large", "请求体过大")
			return
		}
		writeIOSError(w, http.StatusBadRequest, "invalid_json", "请求体格式无效")
		return
	}
	if len(bytes.TrimSpace(raw)) != 0 && json.Unmarshal(raw, &body) != nil {
		writeIOSError(w, http.StatusBadRequest, "invalid_json", "请求 JSON 格式无效")
		return
	}
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在或不可访问")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "rotate_failed", services.WithoutAbsolutePaths(err).Error())
		return
	}
	dataDir, err := appdata.Resolve()
	if err != nil {
		writeIOSError(w, http.StatusInternalServerError, "rotate_failed", services.WithoutAbsolutePaths(err).Error())
		return
	}
	result, err := services.RotateImageFile(r.Context(), dataDir, imageID, body.Degrees)
	if err != nil {
		message := services.WithoutAbsolutePaths(err).Error()
		code, reason, _ := strings.Cut(message, ": ")
		var status int
		switch code {
		case "rotate_invalid":
			status = http.StatusBadRequest
		case "image_not_found":
			status = http.StatusNotFound
		case "source_changed":
			status = http.StatusConflict
		case "rotate_unsupported":
			status = http.StatusUnprocessableEntity
		default:
			status, code, reason = http.StatusInternalServerError, "rotate_failed", message
		}
		writeIOSError(w, status, code, reason)
		return
	}
	detail, err := s.app.GetImageDetail(imageID)
	services.PublishMediaStateChange(services.MediaStateKindImage, "rotate", services.MediaStateSourceIOS, []uint{imageID}, nil)
	if err != nil {
		writeIOSError(w, http.StatusInternalServerError, "image_detail_failed", services.WithoutAbsolutePaths(err).Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"image": toIOSImageCard(detail.Image), "width": result.Width, "height": result.Height,
		"size": result.Size, "version": result.Version, "lossless": result.Lossless,
	})
}

func (s *iosHTTPServer) handlePatchImage(w http.ResponseWriter, r *http.Request, imageID uint) {
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
		writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在或不可访问")
		return
	}
	var body struct {
		Favorite       *bool    `json:"favorite"`
		Liked          *bool    `json:"liked"`
		PersonalRating *float64 `json:"personal_rating"`
		ClearRating    bool     `json:"clear_rating"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	if body.Favorite != nil {
		if _, err := s.app.imageLibraryService.SetImageFavorite(imageID, *body.Favorite); err != nil {
			writeIOSError(w, http.StatusBadRequest, "favorite_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionFavorite, services.MediaStateSourceIOS, []uint{imageID}, nil)
	}
	if body.Liked != nil {
		if _, err := s.app.imageLibraryService.SetImageLiked(imageID, *body.Liked); err != nil {
			writeIOSError(w, http.StatusBadRequest, "like_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionLike, services.MediaStateSourceIOS, []uint{imageID}, nil)
	}
	if body.ClearRating || body.PersonalRating != nil {
		var rating *float64
		if !body.ClearRating {
			rating = body.PersonalRating
		}
		if _, err := s.app.imageLibraryService.SetImageRating(imageID, rating); err != nil {
			writeIOSError(w, http.StatusBadRequest, "rating_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionRating, services.MediaStateSourceIOS, []uint{imageID}, nil)
	}
	detail, err := s.app.GetImageDetail(imageID)
	if err != nil {
		writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在")
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{"image": toIOSImageCard(detail.Image)})
}

func (s *iosHTTPServer) handleImageTags(w http.ResponseWriter, r *http.Request, imageID uint, rest []string) {
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
		writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在或不可访问")
		return
	}
	if len(rest) == 0 && r.Method == http.MethodPost {
		var body struct {
			TagID uint `json:"tag_id"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		if body.TagID == 0 {
			writeIOSError(w, http.StatusBadRequest, "invalid_tag_id", "无效的标签 ID")
			return
		}
		if err := s.app.imageLibraryService.AddTagToImage(imageID, body.TagID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "tag_add_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionTag, services.MediaStateSourceIOS, []uint{imageID}, nil)
		detail, err := s.app.GetImageDetail(imageID)
		if err != nil {
			writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"image": toIOSImageCard(detail.Image)})
		return
	}
	if len(rest) == 1 && r.Method == http.MethodDelete {
		tagID, ok := parseIOSUintParam(rest[0])
		if !ok {
			writeIOSError(w, http.StatusBadRequest, "invalid_tag_id", "无效的标签 ID")
			return
		}
		if err := s.app.imageLibraryService.RemoveTagFromImage(imageID, tagID); err != nil {
			writeIOSError(w, http.StatusBadRequest, "tag_remove_failed", err.Error())
			return
		}
		services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionTag, services.MediaStateSourceIOS, []uint{imageID}, nil)
		detail, err := s.app.GetImageDetail(imageID)
		if err != nil {
			writeIOSJSON(w, http.StatusOK, map[string]bool{"ok": true})
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"image": toIOSImageCard(detail.Image)})
		return
	}
	writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
}

func (s *iosHTTPServer) handleImageTrash(w http.ResponseWriter, r *http.Request, imageID uint) {
	if _, err := mobile.ResolveVisibleIOSMediaSource(r.Context(), "image", imageID); err != nil {
		writeIOSError(w, http.StatusNotFound, "image_not_found", "图片不存在或不可访问")
		return
	}
	var body struct {
		DeleteFile bool `json:"delete_file"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	result := s.app.DeleteImagesWithResult([]uint{imageID}, body.DeleteFile, "")
	if result.Succeeded > 0 {
		services.PublishMediaStateChange(services.MediaStateKindImage, services.MediaStateActionDelete, services.MediaStateSourceIOS, nil, []uint{imageID})
		writeIOSJSON(w, http.StatusOK, result)
		return
	}
	code := "trash_failed"
	msg := "移入回收站失败"
	if len(result.Items) > 0 {
		if result.Items[0].Code != "" {
			code = result.Items[0].Code
		}
		if result.Items[0].Message != "" {
			msg = result.Items[0].Message
		}
	}
	writeIOSError(w, http.StatusConflict, code, msg)
}

func (s *iosHTTPServer) handleImagesMap(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var req services.PhotoMapRequest
	if !decodeIOSJSON(w, r, &req) {
		return
	}
	writeIOSJSON(w, http.StatusOK, s.app.QueryPhotoMap(req))
}

func (s *iosHTTPServer) handleImagesMapCluster(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var req services.PhotoMapPageRequest
	if !decodeIOSJSON(w, r, &req) {
		return
	}
	writeIOSJSON(w, http.StatusOK, s.app.ListPhotoMapCluster(req))
}

func (s *iosHTTPServer) handleTags(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		tags, err := s.app.GetAllTags()
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "tags_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"tags": toIOSTags(tags)})
	case http.MethodPost:
		var body struct {
			Name     string `json:"name"`
			Color    string `json:"color"`
			Category string `json:"category"`
		}
		if !decodeIOSJSON(w, r, &body) {
			return
		}
		var (
			tag *models.Tag
			err error
		)
		if strings.TrimSpace(body.Category) != "" {
			tag, err = s.app.CreateTagWithCategory(body.Name, body.Color, body.Category)
		} else {
			tag, err = s.app.CreateTag(body.Name, body.Color)
		}
		if err != nil {
			writeIOSError(w, http.StatusBadRequest, "tag_create_failed", err.Error())
			return
		}
		writeIOSJSON(w, http.StatusOK, toIOSTag(*tag))
	default:
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
	}
}

func (s *iosHTTPServer) handlePeople(w http.ResponseWriter, r *http.Request, route string) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if route == "people" {
		q := r.URL.Query().Get("q")
		sortMode := strings.TrimSpace(r.URL.Query().Get("sort"))
		limit := parseIOSIntQuery(r, "limit", 60)
		cursorName := r.URL.Query().Get("cursor_name")
		cursorID := parseIOSUintQuery(r, "cursor_id", 0)
		cursorCount := parseIOSIntQuery(r, "cursor_count", 0)
		var (
			items []services.PersonListItem
			err   error
		)
		if sortMode == "count" {
			items, err = s.app.ListPeopleByCount(q, cursorCount, cursorName, cursorID, limit)
		} else {
			items, err = s.app.ListPeople(q, cursorName, cursorID, limit)
		}
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "people_failed", err.Error())
			return
		}
		if items == nil {
			items = []services.PersonListItem{}
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"people": items})
		return
	}

	id, ok := parseIOSUintParam(strings.TrimPrefix(route, "people/"))
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的人物 ID")
		return
	}
	cursorVideoID := parseIOSUintQuery(r, "cursor_video_id", 0)
	limit := parseIOSIntQuery(r, "limit", 48)
	detail, err := s.app.GetPersonDetail(id, cursorVideoID, limit)
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "person_not_found", "人物不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "person_detail_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"person":        detail.Person,
		"videos":        toIOSVideoCards(r.Context(), detail.Videos, nil),
		"next_video_id": detail.NextVideoID,
		"images":        toIOSImageCards(detail.Images),
		"next_image_id": detail.NextImageID,
	})
}

func (s *iosHTTPServer) handleCollections(w http.ResponseWriter, r *http.Request, route string) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	if route == "collections" {
		q := r.URL.Query().Get("q")
		cursorName := r.URL.Query().Get("cursor_name")
		cursorID := parseIOSUintQuery(r, "cursor_id", 0)
		limit := parseIOSIntQuery(r, "limit", 60)
		items, err := s.app.ListCollections(q, cursorName, cursorID, limit)
		if err != nil {
			writeIOSError(w, http.StatusInternalServerError, "collections_failed", err.Error())
			return
		}
		if items == nil {
			items = []services.CollectionListItem{}
		}
		writeIOSJSON(w, http.StatusOK, map[string]any{"collections": items})
		return
	}

	id, ok := parseIOSUintParam(strings.TrimPrefix(route, "collections/"))
	if !ok {
		writeIOSError(w, http.StatusBadRequest, "invalid_id", "无效的作品集 ID")
		return
	}
	detail, err := s.app.GetCollectionDetail(id)
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			writeIOSError(w, http.StatusNotFound, "collection_not_found", "作品集不存在")
			return
		}
		writeIOSError(w, http.StatusInternalServerError, "collection_detail_failed", err.Error())
		return
	}
	rawVideos := make([]models.Video, 0, len(detail.Videos))
	for _, item := range detail.Videos {
		rawVideos = append(rawVideos, item.Video)
	}
	cards := toIOSVideoCards(r.Context(), rawVideos, nil)
	type iosCollectionVideo struct {
		Video    iosVideoCard `json:"video"`
		Position int          `json:"position"`
	}
	outVideos := make([]iosCollectionVideo, 0, len(detail.Videos))
	for i, item := range detail.Videos {
		outVideos = append(outVideos, iosCollectionVideo{
			Video:    cards[i],
			Position: item.Position,
		})
	}
	writeIOSJSON(w, http.StatusOK, map[string]any{
		"collection": detail.Collection,
		"videos":     outVideos,
	})
}

func (s *iosHTTPServer) handleSearch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	limit := parseIOSIntQuery(r, "limit", 10)
	if limit <= 0 || limit > 50 {
		limit = 10
	}
	ctx := r.Context()

	videos := []iosVideoCard{}
	people := []services.PersonListItem{}
	collections := []services.CollectionListItem{}
	dialogueHits := []services.SceneHit{}
	visualHits := []services.SceneHit{}
	type iosSemanticHit struct {
		Video iosVideoCard `json:"video"`
		Score float64      `json:"score"`
	}
	semanticHits := []iosSemanticHit{}
	notices := []string{}

	if q != "" {
		if page, err := s.app.videoService.SearchLibraryVideoPage(services.LibraryFilter{
			Keyword:          q,
			SearchMode:       "file",
			SortMode:         "added_desc",
			CollapseVersions: true,
		}, nil, limit); err == nil && page != nil {
			videos = toIOSVideoCards(ctx, page.Videos, page.VersionGroups)
		}
		if list, err := s.app.ListPeople(q, "", 0, limit); err == nil && list != nil {
			people = list
		}
		if list, err := s.app.ListCollections(q, "", 0, limit); err == nil && list != nil {
			collections = list
		}
		if s.app.sceneSearch != nil {
			if res, err := s.app.SearchScenes(services.SceneSearchRequest{
				Query: q,
				Mode:  "both",
				Limit: limit * 2,
			}); err == nil {
				for _, hit := range res.Hits {
					switch hit.Source {
					case "dialogue":
						if len(dialogueHits) < limit {
							dialogueHits = append(dialogueHits, hit)
						}
					case "visual":
						if len(visualHits) < limit {
							visualHits = append(visualHits, hit)
						}
					}
				}
				notices = append(notices, res.Notices...)
			}
		}
		if svc := s.app.semanticIndexService(); svc != nil && svc.Status().Available {
			if page, err := s.app.SearchSemanticVideos(services.SemanticSearchRequest{
				Query: q,
				Limit: limit,
			}); err == nil && page != nil {
				hitVideos := make([]models.Video, 0, len(page.Hits))
				for _, hit := range page.Hits {
					hitVideos = append(hitVideos, hit.Video)
				}
				cards := toIOSVideoCards(ctx, hitVideos, nil)
				for i, hit := range page.Hits {
					semanticHits = append(semanticHits, iosSemanticHit{
						Video: cards[i],
						Score: hit.Score,
					})
				}
			}
		}
	}

	writeIOSJSON(w, http.StatusOK, map[string]any{
		"videos":        videos,
		"people":        people,
		"collections":   collections,
		"dialogue_hits": dialogueHits,
		"visual_hits":   visualHits,
		"semantic_hits": semanticHits,
		"notices":       notices,
	})
}

func (s *iosHTTPServer) handleSearchByImage(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		ImageBase64 string `json:"image_base64"`
		VideoID     uint   `json:"video_id"`
		AtMS        int64  `json:"at_ms"`
		Limit       int    `json:"limit"`
	}
	if !decodeIOSJSONLimit(w, r, &body, iosImageSearchMaxBytes) {
		return
	}
	res, err := s.app.SearchScenesByImage(services.SceneImageSearchRequest{
		ImageBase64: body.ImageBase64,
		VideoID:     body.VideoID,
		AtMS:        body.AtMS,
		Limit:       body.Limit,
	})
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "image_search_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, res)
}

func (s *iosHTTPServer) handleTrashList(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	kind := strings.TrimSpace(r.URL.Query().Get("kind"))
	if kind == "" {
		kind = "video"
	}
	limit := parseIOSIntQuery(r, "limit", 50)
	cursor := parseIOSUintQuery(r, "cursor", 0)
	page, err := s.app.ListTrashEntries(services.TrashFilter{
		Kind:     kind,
		Mode:     strings.TrimSpace(r.URL.Query().Get("mode")),
		Query:    strings.TrimSpace(r.URL.Query().Get("q")),
		CursorID: cursor,
		Limit:    limit,
	})
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "trash_list_failed", err.Error())
		return
	}
	writeIOSJSON(w, http.StatusOK, page)
}

func (s *iosHTTPServer) handleTrashRestore(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeIOSError(w, http.StatusMethodNotAllowed, "method_not_allowed", "不支持的请求方法")
		return
	}
	var body struct {
		Kind string `json:"kind"`
		IDs  []uint `json:"ids"`
	}
	if !decodeIOSJSON(w, r, &body) {
		return
	}
	result, err := s.app.RestoreTrashEntries(body.Kind, body.IDs)
	if err != nil {
		writeIOSError(w, http.StatusBadRequest, "trash_restore_failed", err.Error())
		return
	}
	if result != nil && result.Succeeded > 0 {
		kind := services.MediaStateKindVideo
		if body.Kind == "image" {
			kind = services.MediaStateKindImage
		}
		services.PublishMediaStateChange(kind, services.MediaStateActionRestore, services.MediaStateSourceIOS, body.IDs, nil)
	}
	writeIOSJSON(w, http.StatusOK, result)
}
