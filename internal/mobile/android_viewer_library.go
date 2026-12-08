package mobile

import (
	"context"
	"fmt"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"video-master/database"
	"video-master/models"
	"video-master/services"
)

type androidNamed struct {
	ID   uint   `json:"id"`
	Name string `json:"name"`
}

func (s *ShortFeedHTTPServer) androidHomeSection(ctx context.Context, filter string, offset int) (androidPage, error) {
	page := androidPage{Items: []androidCard{}}
	db := database.DB.WithContext(ctx)
	visible, err := viewerVideos(db)
	if err != nil {
		return page, err
	}
	ids := []uint{}
	if filter == "month" {
		now := time.Now()
		report, err := services.NewRecapService().GetRecap(ctx, services.RecapRequest{Period: services.RecapPeriodMonth, Year: now.Year(), Month: int(now.Month())})
		if err != nil {
			return page, err
		}
		page.Title = "本月常看人物 · 回顾亮点"
		var allowed []uint
		for _, rank := range report.TopPeople {
			ids = append(ids, rank.Entity.ID)
		}
		if len(ids) > 0 {
			if err = db.Model(&models.VideoPerson{}).Distinct("person_id").Where("person_id IN ? AND video_id IN (?)", ids, visible.Select("videos.id")).Pluck("person_id", &allowed).Error; err != nil {
				return page, err
			}
		}
		for _, rank := range report.TopPeople {
			for _, id := range allowed {
				if rank.Entity.ID == id {
					page.Items = append(page.Items, androidCard{ID: id, Kind: "person", Title: rank.Entity.Name})
				}
			}
		}
		page.Items = append(page.Items, androidCard{Kind: "note", Title: "本月回顾", Detail: fmt.Sprintf("%d 次播放 · %d 部视频", report.Overview.Plays, report.Overview.Videos)})
		return page, nil
	}
	if filter == "progress" {
		page.Title = "追到哪了 · 下一部"
		rows, err := (&services.CollectionService{}).ListCollectionProgressPage(services.CollectionProgressRequest{ContinueOnly: true, Offset: offset, Limit: androidPageSize})
		if err != nil {
			return page, err
		}
		for _, row := range rows.Items {
			if row.Next != nil {
				ids = append(ids, row.Next.VideoID)
			}
		}
		page.More = rows.HasMore
		page.NextOffset = offset + len(rows.Items)
	} else {
		page.Title = "想看的片片库里已有"
		rows, err := (&services.WatchlistService{}).ListInLibraryPage(offset, androidPageSize)
		if err != nil {
			return page, err
		}
		for _, row := range rows.Items {
			ids = append(ids, row.VideoID)
		}
		page.More = rows.HasMore
		page.NextOffset = offset + len(rows.Items)
	}
	if len(ids) > 0 {
		var rows []androidCard
		if err = visible.Select("videos.id,"+viewerVideoTitle+" AS title,videos.duration,videos.watch_position_seconds AS position,videos.is_favorite AS favorite").Where("videos.id IN ?", ids).Scan(&rows).Error; err != nil {
			return page, err
		}
		byID := map[uint]androidCard{}
		for _, row := range rows {
			row.Kind = "video"
			byID[row.ID] = row
		}
		for _, id := range ids {
			if row, ok := byID[id]; ok {
				page.Items = append(page.Items, row)
			}
		}
	}
	return page, nil
}

func (s *ShortFeedHTTPServer) androidDetails(w http.ResponseWriter, r *http.Request, raw string) {
	id, err := strconv.ParseUint(raw, 10, 32)
	if err != nil || id == 0 {
		http.NotFound(w, r)
		return
	}
	db := database.DB.WithContext(r.Context())
	visible, err := viewerVideos(db)
	if err != nil {
		w.WriteHeader(503)
		return
	}
	var video models.Video
	if err = visible.Session(&gorm.Session{}).Preload("Tags").Where("videos.id = ?", id).First(&video).Error; err != nil {
		http.NotFound(w, r)
		return
	}
	if r.URL.Query().Has("tag_search") {
		keyword := strings.TrimSpace(r.URL.Query().Get("tag_search"))
		if utf8.RuneCountInString(keyword) > 80 {
			w.WriteHeader(400)
			return
		}
		var rows []androidNamed
		query := db.Model(&models.Tag{}).Where("COALESCE(automatic_kind,'') = ''")
		if err := viewerSearch(query, "tags.name", keyword).Select("id,name").Order("name,id").Limit(61).Scan(&rows).Error; err != nil {
			w.WriteHeader(503)
			return
		}
		more := len(rows) > 60
		if more {
			rows = rows[:60]
		}
		writeShortFeedJSON(w, 200, map[string]any{"items": rows, "more": more})
		return
	}
	var people, collections []androidNamed
	if err = db.Model(&models.Person{}).Joins("JOIN video_people vp ON vp.person_id=people.id").Where("vp.video_id = ?", id).Order("people.display_name").Select("people.id,people.display_name AS name").Scan(&people).Error; err != nil {
		w.WriteHeader(503)
		return
	}
	if err = db.Model(&models.MediaCollection{}).Joins("JOIN collection_videos cv ON cv.collection_id=media_collections.id").Where("cv.video_id = ?", id).Order("media_collections.name").Select("media_collections.id,media_collections.name").Scan(&collections).Error; err != nil {
		w.WriteHeader(503)
		return
	}
	var tags []ShortFeedTagDTO
	for _, tag := range video.Tags {
		tags = append(tags, ShortFeedTagDTO{ID: tag.ID, Name: tag.Name, Color: tag.Color, Automatic: tag.AutomaticKind != ""})
	}
	info, err := os.Lstat(video.Path)
	version := ""
	if err == nil && info.Mode().IsRegular() {
		version = services.VideoSourceVersion(video.ID, info.Size(), info.ModTime().UnixNano())
	}
	position := 0.0
	if services.Resumable(&video) {
		position = video.WatchPositionSeconds
	}
	data := map[string]any{"title": defaultViewerParam(video.DisplayTitle, video.Name), "original_title": video.OriginalTitle, "description": video.Description, "duration": video.Duration, "width": video.Width, "height": video.Height, "size": video.Size, "year": video.Year, "people": people, "collections": collections, "tags": tags, "version": version, "position": position, "favorite": video.IsFavorite, "watched": video.IsWatched, "rating": video.PersonalRating, "plays": video.PlayCount, "queue_available": s.viewer.queue != nil}
	data["display_title"] = video.DisplayTitle
	var history []models.PlayEvent
	if db.Select("played_at").Where("video_id=?", id).Order("played_at DESC").Limit(15).Find(&history).Error == nil {
		times := []string{}
		for _, row := range history {
			times = append(times, row.PlayedAt.Local().Format("2006-01-02 15:04"))
		}
		data["history"] = times
	}
	type marker struct {
		Title   string `json:"title"`
		Start   int64  `json:"start_ms"`
		Current bool   `json:"current"`
	}
	marks := []marker{}
	var bookmarks []models.VideoBookmark
	if db.Where("video_id=?", id).Order("start_ms,id").Limit(251).Find(&bookmarks).Error == nil {
		data["more_bookmarks"] = len(bookmarks) > 250
		if len(bookmarks) > 250 {
			bookmarks = bookmarks[:250]
		}
		for _, row := range bookmarks {
			marks = append(marks, marker{row.Title, row.StartMS, version != "" && version == services.VideoSourceVersion(video.ID, row.SourceSize, row.SourceModTimeNS)})
		}
		data["bookmarks"] = marks
	}
	if version != "" {
		if sets, e := services.NewChapterService(nil).GetVideoChapterSets(r.Context(), video.ID); e == nil {
			chapters := []marker{}
			for _, set := range []*services.ChapterSetView{sets.Manual, sets.Embedded} {
				if set != nil {
					for _, row := range set.Chapters {
						chapters = append(chapters, marker{row.Title, row.StartMS, set.SourceVersion == version})
					}
				}
			}
			if len(chapters) == 0 && sets.Automatic != nil {
				for _, row := range sets.Automatic.Segments {
					chapters = append(chapters, marker{row.Title, row.StartMS, sets.Automatic.SourceVersion == version})
				}
			}
			data["chapters"] = chapters
		}
	}
	loadCards := func(ids []uint) []androidCard {
		cards := []androidCard{}
		if len(ids) > 0 {
			visible.Session(&gorm.Session{}).Select("videos.id,"+viewerVideoTitle+" AS title,videos.duration,videos.watch_position_seconds AS position,videos.is_favorite AS favorite").Where("videos.id IN ?", ids).Order("videos.id").Scan(&cards)
			for index := range cards {
				cards[index].Kind = "video"
			}
		}
		return cards
	}
	var versions []uint
	db.Model(&models.VideoVersionMember{}).Where("group_id IN (SELECT group_id FROM video_version_members WHERE video_id=?) AND video_id<>?", id, id).Order("position").Limit(80).Pluck("video_id", &versions)
	data["versions"] = loadCards(versions)
	if related, e := s.feed.videoService.GetVideoRecommendations(video.ID); e == nil {
		ids := []uint{}
		for _, row := range append(related.Tags, related.Directory...) {
			ids = append(ids, row.Video.ID)
		}
		data["related"] = loadCards(ids)
	}
	writeShortFeedJSON(w, 200, data)
}

func (s *ShortFeedHTTPServer) androidDetailAction(w http.ResponseWriter, r *http.Request, id uint, action string) {
	if action == "metadata" {
		s.androidEditField(w, r, id)
		return
	}
	var body struct {
		TagID    uint     `json:"tag_id"`
		Name     string   `json:"name"`
		Attached *bool    `json:"attached"`
		Watched  *bool    `json:"watched"`
		Rating   *float64 `json:"rating"`
		Clear    bool     `json:"clear"`
		Version  string   `json:"version"`
		Start    *int64   `json:"start_ms"`
		Title    string   `json:"title"`
	}
	if !decodeShortFeedMutationLimit(w, r, &body, 4096) {
		return
	}
	var err error
	switch action {
	case "tag":
		if body.Attached == nil || (body.Name == "") == (body.TagID == 0) || body.Name != "" && !*body.Attached {
			w.WriteHeader(400)
			return
		}
		if body.Name != "" {
			var tag ShortFeedTagDTO
			tag, err = s.feed.CreateFeedTag(body.Name)
			body.TagID = tag.ID
		}
		if err == nil {
			var tag models.Tag
			if database.DB.WithContext(r.Context()).Select("id,automatic_kind").First(&tag, body.TagID).Error != nil || tag.AutomaticKind != "" {
				w.WriteHeader(400)
				return
			}
			if *body.Attached {
				err = s.feed.videoService.AddTagToVideo(id, body.TagID)
			} else {
				err = s.feed.videoService.RemoveTagFromVideo(id, body.TagID)
			}
		}
	case "rating":
		if (body.Rating == nil) != body.Clear || services.ValidateRatingValue(body.Rating) != nil {
			w.WriteHeader(400)
			return
		}
		_, err = (&services.VideoDetailService{}).UpdateVideoRating(id, body.Rating)
	case "watched":
		if body.Watched == nil {
			w.WriteHeader(400)
			return
		}
		_, err = s.feed.videoService.SetVideoWatched(id, *body.Watched)
	case "queue":
		if s.viewer.queue == nil {
			w.WriteHeader(503)
			return
		}
		err = s.viewer.queue(r.Context(), id)
	case "bookmark":
		if body.Start == nil || *body.Start < 0 || len(body.Version) != 64 {
			w.WriteHeader(400)
			return
		}
		_, err = (&services.BookmarkService{}).Save(r.Context(), services.BookmarkInput{VideoID: id, StartMS: *body.Start, Title: body.Title, SourceToken: body.Version})
	}
	if err != nil {
		writeShortFeedError(w, 409, "detail_change_failed", "未保存，请重新核对资料后重试")
		return
	}
	if action != "queue" {
		services.PublishMediaStateChange(services.MediaStateKindVideo, action, services.MediaStateSourceAndroidViewer, []uint{id}, nil)
	}
	writeShortFeedJSON(w, 200, map[string]bool{"updated": true})
}

func (s *ShortFeedHTTPServer) androidEditField(w http.ResponseWriter, r *http.Request, id uint) {
	var body struct {
		Field  string  `json:"field"`
		Before *string `json:"before"`
		Value  *string `json:"value"`
	}
	if !decodeShortFeedMutationLimit(w, r, &body, 192<<10) {
		return
	}
	if body.Before == nil || body.Value == nil {
		w.WriteHeader(400)
		return
	}
	value := strings.TrimSpace(*body.Value)
	err := database.DB.WithContext(r.Context()).Transaction(func(tx *gorm.DB) error {
		var video models.Video
		visible, err := viewerVideos(tx)
		if err != nil {
			return err
		}
		if err = visible.Clauses(clause.Locking{Strength: "UPDATE"}).Where("videos.id=?", id).First(&video).Error; err != nil {
			return err
		}
		input := services.VideoDetailsUpdate{VideoID: id}
		old := ""
		var next any = value
		switch body.Field {
		case "display_title":
			old = video.DisplayTitle
			input.DisplayTitle = value
		case "original_title":
			old = video.OriginalTitle
			input.OriginalTitle = value
		case "description":
			old = video.Description
			input.Description = value
		case "year":
			if video.Year != nil {
				old = strconv.Itoa(*video.Year)
			}
			next = nil
			if value != "" {
				year, e := strconv.Atoi(value)
				if e != nil {
					return errViewerQuery
				}
				input.Year = &year
				next = year
			}
		default:
			return errViewerQuery
		}
		if old != *body.Before {
			return fmt.Errorf("field changed")
		}
		if _, err = services.ValidateVideoDetailInput(input); err != nil {
			return errViewerQuery
		}
		return services.UpdateVideoTitleFields(tx.Model(&video), id, map[string]any{body.Field: next}).Error
	})
	if err == errViewerQuery {
		w.WriteHeader(400)
		return
	}
	if err != nil {
		writeShortFeedError(w, 409, "metadata_conflict", "未更新：请重新读取资料后重试")
		return
	}
	services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionMetadata, services.MediaStateSourceAndroidViewer, []uint{id}, nil)
	writeShortFeedJSON(w, 200, map[string]bool{"updated": true})
}

func (s *ShortFeedHTTPServer) androidTrash(w http.ResponseWriter, r *http.Request, id uint) {
	var body struct {
		Mode    string `json:"mode"`
		Version string `json:"version"`
	}
	if !decodeShortFeedMutationLimit(w, r, &body, 1024) {
		return
	}
	if (body.Mode != "record" && body.Mode != "trash") || len(body.Version) != 64 {
		w.WriteHeader(400)
		return
	}
	unlock, err := services.LockLibraryPathsContext(r.Context())
	if err != nil {
		w.WriteHeader(503)
		return
	}
	defer unlock()
	path, err := viewerSource(r.Context(), "video", id)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	resolved, err := filepath.EvalSymlinks(path)
	if err != nil || resolved != filepath.Clean(path) {
		w.WriteHeader(412)
		return
	}
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() || body.Version != services.VideoSourceVersion(id, info.Size(), info.ModTime().UnixNano()) {
		w.WriteHeader(412)
		return
	}
	if err = s.feed.videoService.DeleteVideoWithPathLockHeld(id, body.Mode == "trash"); err != nil {
		writeShortFeedError(w, 409, "trash_failed", "未删除，请在桌面回收站检查；不会改为永久删除")
		return
	}
	services.PublishMediaStateChange(services.MediaStateKindVideo, services.MediaStateActionDelete, services.MediaStateSourceAndroidViewer, nil, []uint{id})
	writeShortFeedJSON(w, 200, map[string]bool{"removed": true})
}
