package services

import (
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"gorm.io/gorm"
	"video-master/models"
	"video-master/services/editalign"
)

type EditCutSuggestions struct {
	SourceVersion string              `json:"source_version"`
	Suggestions   []EditCutSuggestion `json:"suggestions"`
}

type EditCutSuggestion struct {
	Kind        string `json:"kind"`
	StartMS     int64  `json:"start_ms"`
	EndMS       int64  `json:"end_ms"`
	Source      string `json:"source"`
	MatchedWith int    `json:"matched_with"`
}

func (s *VideoEditService) CutSuggestions(ctx context.Context, videoID uint) (*EditCutSuggestions, error) {
	sc, err := s.editFrameSource(ctx, videoID)
	if err != nil {
		return nil, err
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	chapters, err := s.cutChapters(ctx, db, sc)
	if err != nil {
		return nil, err
	}
	found := map[string]EditCutSuggestion{}
	d := sc.probe.DurationMS
	for _, ch := range chapters {
		if ch.StartMS < 0 || ch.EndMS <= ch.StartMS || ch.EndMS > d {
			continue
		}
		var kind string
		switch strings.ToLower(strings.TrimSpace(ch.Title)) {
		case "op", "intro", "opening", "opening credits", "opening theme", "片头", "片頭", "片头曲", "片頭曲", "オープニング":
			if ch.StartMS*10 >= d*3 {
				continue
			}
			kind = "intro"
		case "ed", "outro", "ending", "credits", "end credits", "closing credits", "ending theme", "片尾", "片尾曲", "エンディング":
			if ch.StartMS*10 < d*7 {
				continue
			}
			kind = "outro"
		default:
			continue
		}
		if _, ok := found[kind]; !ok {
			found[kind] = EditCutSuggestion{Kind: kind, StartMS: ch.StartMS, EndMS: ch.EndMS, Source: "chapter"}
		}
	}
	if len(found) < 2 {
		neighbors, err := cutNeighbors(db, sc)
		if err != nil {
			return nil, err
		}
		if len(neighbors) > 0 {
			hasChapter := len(found) > 0
			err = s.compareCutWindows(ctx, sc, neighbors, found)
			if ctx.Err() != nil {
				err = ctx.Err()
			}
			if errors.Is(err, context.Canceled) || (err != nil && !hasChapter) {
				return nil, err
			}
		}
	}
	info, err := editSourceFileInfo(sc.path)
	if err != nil || !os.SameFile(info, sc.fileInfo) || info.Size() != sc.size || info.ModTime().UnixNano() != sc.modTimeNS {
		return nil, editError("source_changed", "识别期间来源发生变化")
	}
	result := &EditCutSuggestions{SourceVersion: editCropSourceVersion(sc.size, sc.modTimeNS), Suggestions: []EditCutSuggestion{}}
	for _, kind := range []string{"intro", "outro"} {
		if v, ok := found[kind]; ok {
			result.Suggestions = append(result.Suggestions, v)
		}
	}
	return result, nil
}

func (s *VideoEditService) cutChapters(ctx context.Context, db *gorm.DB, sc *editSourceCtx) ([]ChapterInput, error) {
	var meta models.VideoTechnicalMetadata
	err := db.First(&meta, sc.video.ID).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	var chapters []ChapterInput
	if meta.ChaptersJSON != nil && meta.ChaptersError == "" && NewMediaProbeFingerprint(sc.size, sc.modTimeNS).MatchesSnapshot(meta) && json.Unmarshal([]byte(*meta.ChaptersJSON), &chapters) == nil {
		return chapters, nil
	}
	bin, err := s.findFFprobe()
	if err != nil {
		return nil, err
	}
	raw, _, err := s.runOutput(ctx, bin, []string{"-v", "error", "-show_chapters", "-of", "json", sc.path})
	var probe struct {
		Chapters []mediaProbeChapter `json:"chapters"`
	}
	if err != nil || json.Unmarshal([]byte(raw), &probe) != nil {
		return nil, editError("probe_failed", "无法读取文件章节")
	}
	encoded, err := parseProbeChapters(&probe.Chapters, nil)
	if err != nil {
		return nil, editError("probe_failed", "文件章节无效")
	}
	err = json.Unmarshal([]byte(*encoded), &chapters)
	return chapters, err
}

func cutNeighbors(db *gorm.DB, sc *editSourceCtx) ([]models.Video, error) {
	var ids []uint
	if err := db.Model(&models.MediaCollection{}).Joins("JOIN collection_videos cv ON cv.collection_id = media_collections.id").Where("cv.video_id = ?", sc.video.ID).Pluck("media_collections.id", &ids).Error; err != nil {
		return nil, err
	}
	d := float64(sc.probe.DurationMS) / 1000
	q := db.Model(&models.Video{}).Where("videos.id <> ? AND is_stale = ? AND (duration = 0 OR duration BETWEEN ? AND ?)", sc.video.ID, false, d*.75, d*1.25)
	parse := func(path string) ParsedEpisode {
		return ParseEpisodeFromFileName(strings.TrimSuffix(filepath.Base(path), filepath.Ext(path)))
	}
	target := parse(sc.path)
	if len(ids) > 0 {
		// 同属多个作品集时，每个视频只取一次，按最近的作品集内距离排序。
		q = q.Joins("JOIN collection_videos peer ON peer.video_id = videos.id").
			Joins("JOIN collection_videos origin ON origin.collection_id = peer.collection_id AND origin.video_id = ?", sc.video.ID).
			Where("peer.collection_id IN ?", ids).Group("videos.id, videos.path").
			Order("MIN(ABS(peer.position - origin.position))")
	} else {
		if !target.OK {
			return nil, nil
		}
		q = q.Where("directory = ?", filepath.Dir(sc.path))
	}
	var candidates []models.Video
	if err := q.Select("videos.id", "videos.path").Order("videos.id").Find(&candidates).Error; err != nil {
		return nil, err
	}
	type neighbor struct {
		video           models.Video
		group, distance int
	}
	ranked := make([]neighbor, 0, len(candidates))
	for _, v := range candidates {
		ep := parse(v.Path)
		if len(ids) == 0 && (!ep.OK || ep.NormalizedSeries != target.NormalizedSeries) {
			continue
		}
		entry := neighbor{video: v}
		if target.OK && ep.OK {
			differentSeason := target.Season != nil && ep.Season != nil && *target.Season != *ep.Season
			if !differentSeason && *target.Episode == *ep.Episode {
				continue
			}
			if differentSeason {
				entry.group = 1
			}
			entry.distance = absInt(*target.Episode - *ep.Episode)
		} else {
			// 未知集数沿用查询得到的作品集顺序。
			entry.group = 2
		}
		ranked = append(ranked, entry)
	}
	slices.SortStableFunc(ranked, func(a, b neighbor) int {
		if a.group != b.group {
			return cmp.Compare(a.group, b.group)
		}
		return cmp.Compare(a.distance, b.distance)
	})
	var result []models.Video
	for _, entry := range ranked[:min(len(ranked), 4)] {
		result = append(result, entry.video)
	}
	return result, nil
}

func (s *VideoEditService) compareCutWindows(ctx context.Context, sc *editSourceCtx, neighbors []models.Video, found map[string]EditCutSuggestion) error {
	if err := s.slot.Acquire(ctx); err != nil {
		return err
	}
	defer s.slot.Release()
	bin, err := s.findFFmpeg()
	if err != nil {
		return err
	}
	videos := []models.Video{sc.video}
	durations := []int64{sc.probe.DurationMS}
	for _, v := range neighbors {
		probe, err := s.probeEditSource(ctx, v.Path)
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if err != nil || probe.Video == nil {
			continue
		}
		if probe.DurationMS*4 >= durations[0]*3 && probe.DurationMS*4 <= durations[0]*5 {
			videos = append(videos, v)
			durations = append(durations, probe.DurationMS)
		}
	}
	if len(videos) < 2 {
		return nil
	}
	for _, kind := range []string{"intro", "outro"} {
		if _, ok := found[kind]; ok {
			continue
		}
		sources := make([]editalign.Source, 0, len(videos))
		var failedNeighbor uint
		for i, v := range videos {
			d := durations[i]
			start, window := int64(0), min(d, 600000)
			if kind == "outro" {
				window = min(d, 300000)
				start = d - window
			}
			seq, err := s.readHashes(ctx, bin, v.Path, start, window, editAnalysisStepMS)
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if err != nil {
				if i != 0 {
					continue
				}
				if errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled) {
					return err
				}
				return editError("analysis_failed", "读取画面指纹失败")
			}
			seq.StartMS = start
			read := s.grayReader(bin, v.Path, 32)
			source := editalign.Source{ID: v.ID, DurationMS: d, Hashes: seq, Frames: read}
			if i != 0 {
				source.Frames = func(ctx context.Context, start, duration int64) ([]editalign.GrayFrame, error) {
					frames, err := read(ctx, start, duration)
					if err != nil {
						failedNeighbor = v.ID
					}
					return frames, err
				}
			}
			sources = append(sources, source)
		}
		// 指纹读完后参照文件仍可能离线。细化切点失败时剔除该参照，只比较余下的来源。
		var matches []editalign.IntroResult
		for len(sources) >= 2 {
			failedNeighbor = 0
			matches, err = s.detectIntros(ctx, sources, editalign.IntroOptions{})
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if err == nil {
				break
			}
			if errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled) {
				return err
			}
			if failedNeighbor == 0 {
				return editError("analysis_failed", "片头片尾比对失败")
			}
			sources = slices.DeleteFunc(sources, func(v editalign.Source) bool { return v.ID == failedNeighbor })
			matches = nil
		}
		for _, m := range matches {
			if m.SourceID != sc.video.ID || m.Status != editalign.IntroDetected || m.EndMS <= m.StartMS {
				continue
			}
			// 短片的首尾窗口可能重叠，同一段不能同时建议为片头和片尾。
			if m.StartMS >= durations[0]-300000 && m.EndMS <= 600000 && (kind == "intro") != (m.StartMS+m.EndMS < durations[0]) {
				continue
			}
			found[kind] = EditCutSuggestion{Kind: kind, StartMS: m.StartMS, EndMS: m.EndMS, Source: "episodes", MatchedWith: m.MatchedWith}
		}
	}
	return ctx.Err()
}
