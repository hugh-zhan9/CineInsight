package mobile

import (
	"context"
	"crypto/subtle"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"gorm.io/gorm"
	"video-master/database"
	"video-master/models"
	"video-master/services"
)

type AndroidViewer struct {
	keyFile string
	posters *services.ThumbnailService
	photos  *services.ImageThumbnailService
	queue   func(context.Context, uint) error
}

func (s *ShortFeedHTTPServer) ConfigureAndroidViewer(dataDir string, posters *services.ThumbnailService, photos *services.ImageThumbnailService) {
	s.viewer = &AndroidViewer{keyFile: filepath.Join(dataDir, "android-viewer.key"), posters: posters, photos: photos}
}
func (s *ShortFeedHTTPServer) SetAndroidQueueAction(action func(context.Context, uint) error) {
	s.viewer.queue = action
}

func (v *AndroidViewer) paired(key string) bool {
	if v == nil || len(key) != 64 {
		return false
	}
	info, err := os.Lstat(v.keyFile)
	if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0077 != 0 || info.Size() > 65 {
		return false
	}
	stored, err := os.ReadFile(v.keyFile)
	return err == nil && subtle.ConstantTimeCompare([]byte(strings.TrimSpace(string(stored))), []byte(key)) == 1
}

type androidCard struct {
	ID       uint    `json:"id"`
	Kind     string  `json:"kind"`
	Title    string  `json:"title"`
	Detail   string  `json:"detail,omitempty"`
	Duration float64 `json:"duration,omitempty"`
	Position float64 `json:"position,omitempty"`
	Favorite bool    `json:"favorite,omitempty"`
}

type androidPage struct {
	Title      string        `json:"title"`
	Items      []androidCard `json:"items"`
	More       bool          `json:"more"`
	NextOffset int           `json:"next_offset,omitempty"`
}

func (s *ShortFeedHTTPServer) handleAndroidViewer(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if r.TLS == nil || !s.viewer.paired(r.Header.Get("X-CineInsight-Viewer")) {
		writeShortFeedError(w, 403, "pair_required", "请使用安装脚本与这台电脑配对")
		return
	}
	route := strings.TrimPrefix(r.URL.Path, "/short-api/android/v1/")
	if r.Method == http.MethodPost && strings.HasPrefix(route, "item/") {
		s.androidMutation(w, r, route)
		return
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.WriteHeader(405)
		return
	}
	if route == "events" {
		s.serveMediaStateSSE(w, r)
		return
	}
	if strings.HasPrefix(route, "media/") || strings.HasPrefix(route, "thumb/") {
		s.androidAsset(w, r, route)
		return
	}
	if strings.HasPrefix(route, "subtitle/video/") {
		s.androidSubtitle(w, r, strings.TrimPrefix(route, "subtitle/video/"))
		return
	}
	if strings.HasPrefix(route, "details/video/") {
		s.androidDetails(w, r, strings.TrimPrefix(route, "details/video/"))
		return
	}
	if route != "browse" {
		http.NotFound(w, r)
		return
	}
	query := r.URL.Query()
	offset, err := strconv.Atoi(defaultViewerParam(query.Get("offset"), "0"))
	id, idErr := strconv.ParseUint(defaultViewerParam(query.Get("parent"), "0"), 10, 32)
	if err != nil || idErr != nil || offset < 0 || offset > 10000000 || utf8.RuneCountInString(query.Get("q")) > 128 {
		writeShortFeedError(w, 400, "invalid_query", "查询参数无效")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	page, err := s.androidBrowse(ctx, query.Get("tab"), query.Get("filter"), strings.TrimSpace(query.Get("q")), uint(id), offset)
	if errors.Is(err, errViewerQuery) {
		writeShortFeedError(w, 400, "invalid_query", "不支持的浏览条件")
		return
	}
	if err != nil {
		writeShortFeedError(w, 503, "library_unavailable", "片库暂不可用，请稍后重试")
		return
	}
	writeShortFeedJSON(w, 200, page)
}

var errViewerQuery = errors.New("invalid viewer query")

const androidPageSize = 36

func defaultViewerParam(value, fallback string) string {
	if value == "" {
		return fallback
	}
	return value
}

func viewerVideos(db *gorm.DB) (*gorm.DB, error) {
	return services.ApplyLibraryFilterWithRootPolicy(db.Model(&models.Video{}), services.LibraryFilter{}, time.Now(), true)
}

func viewerImages(db *gorm.DB) (*gorm.DB, error) {
	var dirs []models.ImageDirectory
	if err := db.Select("path").Find(&dirs).Error; err != nil {
		return nil, err
	}
	query := services.ApplyImageVisibility(db.Model(&models.Image{}), db)
	roots := db.Session(&gorm.Session{NewDB: true}).Where("1=0")
	for _, dir := range dirs {
		if filepath.IsAbs(dir.Path) {
			roots = roots.Or(`images.path LIKE ? ESCAPE '\'`, services.EscapeSQLLikePrefix(services.ScanRootChildPrefix(filepath.Clean(dir.Path)))+"%")
		}
	}
	return query.Where(roots), nil
}

func viewerSearch(query *gorm.DB, column, term string) *gorm.DB {
	if term == "" {
		return query
	}
	return query.Where(`LOWER(`+column+`) LIKE LOWER(?) ESCAPE '\'`, "%"+services.EscapeSQLLikePrefix(term)+"%")
}

const viewerVideoTitle = "COALESCE(NULLIF(videos.display_title,''),videos.name)"

func viewerExploreVideos(db *gorm.DB, limit int) ([]androidCard, error) {
	columns := "videos.id," + viewerVideoTitle + " AS title, videos.description AS detail,videos.duration,CASE WHEN videos.is_watched THEN 0 ELSE videos.watch_position_seconds END AS position,videos.is_favorite AS favorite"
	query, err := viewerVideos(db)
	if err != nil {
		return nil, err
	}
	var rows []androidCard
	if err := query.Where(services.UnwatchedSQL).Select(columns).Order("RANDOM()").Limit(limit).Scan(&rows).Error; err != nil {
		return nil, err
	}
	if len(rows) < limit {
		fallback, err := viewerVideos(db)
		if err != nil {
			return nil, err
		}
		var more []androidCard
		if err := fallback.Where("NOT " + services.UnwatchedSQL).Select(columns).Order("RANDOM()").Limit(limit - len(rows)).Scan(&more).Error; err != nil {
			return nil, err
		}
		rows = append(rows, more...)
	}
	for index := range rows {
		rows[index].Kind = "video"
	}
	return rows, nil
}

func viewerMediaPage(db *gorm.DB, kind, filter, term string, parent uint, offset, limit int, order string) ([]androidCard, error) {
	var query *gorm.DB
	var err error
	var title, columns string
	if kind == "video" {
		query, err = viewerVideos(db)
		title = viewerVideoTitle
		columns = "videos.id," + title + " AS title, videos.description AS detail,videos.duration,videos.watch_position_seconds AS position,videos.is_favorite AS favorite"
	} else {
		query, err = viewerImages(db)
		title = "images.name"
		columns = "images.id,images.name AS title,images.is_favorite AS favorite"
	}
	if err != nil {
		return nil, err
	}
	table := kind + "s"
	switch filter {
	case "", "all":
	case "favorite":
		query = query.Where(table+".is_favorite = ?", true)
	case "resume":
		if kind != "video" {
			return nil, errViewerQuery
		}
		query = query.Where(services.ResumableSQL)
		order = "videos.watch_progress_updated_at DESC, videos.id DESC"
	case "recent":
		if kind != "video" {
			return nil, errViewerQuery
		}
		query = query.Where("videos.created_at >= ?", time.Now().Add(-services.RecentlyAddedWindow))
		order = "videos.created_at DESC, videos.id DESC"
	case "person":
		query = query.Where(table+".id IN (SELECT "+kind+"_id FROM "+kind+"_people WHERE person_id = ?)", parent)
	case "tag":
		if kind != "video" || parent == 0 {
			return nil, errViewerQuery
		}
		query = query.Where("videos.id IN (SELECT video_id FROM video_tags JOIN tags ON tags.id=video_tags.tag_id AND tags.deleted_at IS NULL WHERE tag_id=?)", parent)
	case "collection":
		if kind != "video" {
			return nil, errViewerQuery
		}
		query = query.Joins("JOIN collection_videos cv ON cv.video_id=videos.id JOIN media_collections mc ON mc.id=cv.collection_id AND mc.deleted_at IS NULL").Where("cv.collection_id=?", parent)
		order = "cv.position, videos.id"
	default:
		return nil, errViewerQuery
	}
	if order == "" {
		order = table + ".id DESC"
	}
	var rows []androidCard
	err = viewerSearch(query, title, term).Select(columns).Order(order).Offset(offset).Limit(limit).Scan(&rows).Error
	for index := range rows {
		rows[index].Kind = kind
	}
	return rows, err
}

func (s *ShortFeedHTTPServer) androidBrowse(ctx context.Context, tab, filter, term string, parent uint, offset int) (androidPage, error) {
	page := androidPage{Items: []androidCard{}}
	db := database.DB.WithContext(ctx)
	var err error
	switch tab {
	case "videos", "images":
		kind := strings.TrimSuffix(tab, "s")
		page.Items, err = viewerMediaPage(db, kind, filter, term, parent, offset, androidPageSize+1, "")
	case "home":
		switch filter {
		case "", "resume", "recent":
			page.Title = map[string]string{"": "全部视频", "resume": "继续观看", "recent": "最近 30 天添加"}[filter]
			page.Items, err = viewerMediaPage(db, "video", filter, "", 0, offset, androidPageSize+1, "")
		case "tonight":
			return s.androidBrowse(ctx, "discover", "home", "", 0, 0)
		case "progress", "watchlist", "month":
			return s.androidHomeSection(ctx, filter, offset)
		default:
			return page, errViewerQuery
		}
	case "discover":
		page.Title = "为你推荐 · 今晚看什么"
		limit := 12
		if filter == "home" {
			limit = 9
		}
		picks, e := s.feed.videoService.SuggestTonight(ctx, services.RandomPlayRequest{}, limit)
		if e != nil {
			return page, e
		}
		query, e := viewerVideos(db)
		if e != nil {
			return page, e
		}
		ids := make([]uint, 0, len(picks))
		for _, pick := range picks {
			ids = append(ids, pick.Video.ID)
		}
		var visible []uint
		if e = query.Where("videos.id IN ?", ids).Pluck("videos.id", &visible).Error; e != nil {
			return page, e
		}
		allow := map[uint]bool{}
		for _, id := range visible {
			allow[id] = true
		}
		for _, pick := range picks {
			video := pick.Video
			if allow[video.ID] {
				position := 0.0
				if services.Resumable(&video) {
					position = video.WatchPositionSeconds
				}
				page.Items = append(page.Items, androidCard{ID: video.ID, Kind: "video", Title: defaultViewerParam(video.DisplayTitle, video.Name), Detail: strings.Join(pick.Reasons, " · "), Duration: video.Duration, Position: position, Favorite: video.IsFavorite})
			}
		}
	case "explore":
		page.Title = "随机画廊 · 媒体墙"
		for _, kind := range []string{"video", "image"} {
			if filter != "" && filter != "all" && filter != kind {
				continue
			}
			var rows []androidCard
			var e error
			if kind == "video" {
				rows, e = viewerExploreVideos(db, 12)
			} else {
				rows, e = viewerMediaPage(db, kind, "", "", 0, 0, 12, "RANDOM()")
			}
			if e != nil {
				return page, e
			}
			page.Items = append(page.Items, rows...)
		}
	case "people", "collections", "lists":
		var query *gorm.DB
		var columns, title, kind, order string
		switch tab {
		case "people", "collections":
			videos, e := viewerVideos(db)
			if e != nil {
				return page, e
			}
			videos = videos.Select("videos.id")
			if tab == "people" {
				images, e := viewerImages(db)
				if e != nil {
					return page, e
				}
				query = db.Model(&models.Person{}).Where("EXISTS (SELECT 1 FROM video_people vp WHERE vp.person_id=people.id AND vp.video_id IN (?)) OR EXISTS (SELECT 1 FROM image_people ip WHERE ip.person_id=people.id AND ip.image_id IN (?))", videos, images.Select("images.id"))
				columns = "id,display_name AS title,original_name AS detail"
				title = "display_name"
				kind = "person"
			} else {
				query = db.Model(&models.MediaCollection{}).Where("EXISTS (SELECT 1 FROM collection_videos cv WHERE cv.collection_id=media_collections.id AND cv.video_id IN (?))", videos)
				columns = "id,name AS title,description AS detail"
				title = "name"
				kind = "collection"
			}
			order = title + ", id"
		case "lists":
			title = "title"
			kind = "note"
			order = "id DESC"
			switch filter {
			case "", "want":
				query = db.Model(&models.WatchlistEntry{})
				columns = "id,title,overview AS detail"
				page.Title = "想看"
			case "chart":
				query = db.Model(&models.MovieChartEntry{})
				columns = "id,title,card_subtitle AS detail"
				page.Title = "已缓存电影榜单"
				order = "year DESC, rating DESC, id"
			case "diary":
				query = db.Model(&models.ViewingDiaryEntry{})
				columns = "id,title,watched_on || ' · ' || note AS detail"
				page.Title = "观影记录"
				order = "watched_on DESC, id DESC"
			case "bookmarks":
				videos, e := viewerVideos(db)
				if e != nil {
					return page, e
				}
				query = db.Model(&models.VideoBookmark{}).Where("video_id IN (?)", videos.Select("videos.id"))
				columns = "video_id AS id,title,note AS detail,start_ms / 1000.0 AS position"
				kind = "video"
				page.Title = "观看书签"
			default:
				return page, errViewerQuery
			}
		}
		err = viewerSearch(query, title, term).Select(columns).Order(order).Offset(offset).Limit(androidPageSize + 1).Scan(&page.Items).Error
		for index := range page.Items {
			page.Items[index].Kind = kind
		}
	case "recap":
		now := time.Now()
		req := services.RecapRequest{Period: services.RecapPeriodLive}
		if filter != "" && filter != "live" {
			layout := "2006-01"
			req.Period = services.RecapPeriodMonth
			if len(filter) == 4 {
				layout = "2006"
				req.Period = services.RecapPeriodYear
			}
			stamp, e := time.Parse(layout, filter)
			if e != nil || stamp.Year() > now.Year() || stamp.Year() < 1900 {
				return page, errViewerQuery
			}
			req.Year = stamp.Year()
			req.Month = int(stamp.Month())
		}
		report, e := services.NewRecapService().GetRecap(ctx, req)
		if e != nil {
			return page, e
		}
		overview := report.Overview
		page.Title = report.Label
		page.Items = append(page.Items, androidCard{Kind: "note", Title: fmt.Sprintf("%d 次播放 · %d 部视频", overview.Plays, overview.Videos), Detail: fmt.Sprintf("查看图片 %d 次 · 活跃 %d 天 · 最长连续 %d 天", overview.ImageViews, overview.ActiveDays, overview.LongestStreak)})
		for _, award := range report.Titles {
			page.Items = append(page.Items, androidCard{Kind: "note", Title: award.Name, Detail: award.Detail})
		}
	default:
		return page, errViewerQuery
	}
	if len(page.Items) > androidPageSize {
		page.More = true
		page.Items = page.Items[:androidPageSize]
	}
	if page.Items == nil {
		page.Items = []androidCard{}
	}
	return page, err
}
