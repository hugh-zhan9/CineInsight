package services

import (
	"context"
	"fmt"
	"math"
	"time"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
	"video-master/models"
)

type EditOpenProjectResult struct {
	Project *EditProjectView `json:"project"`
	Created bool             `json:"created"`
}

// ValidateEditOpenSources 在 HTTP 可见性查询之前拒绝数量或类型不符的请求。
func ValidateEditOpenSources(kind string, ids []uint) error {
	switch kind {
	case models.VideoEditKindTrimIntro:
		if len(ids) < 2 || len(ids) > videoEditTrimMaxItems {
			return editError("recipe_invalid", "整季识别需要 2–%d 个来源", videoEditTrimMaxItems)
		}
	case models.VideoEditKindMerge:
		if len(ids) < videoEditMergeMinSources || len(ids) > videoEditMergeMaxSources {
			return editError("recipe_invalid", "顺序合并需要 %d–%d 个来源", videoEditMergeMinSources, videoEditMergeMaxSources)
		}
	case models.VideoEditKindHDReplace:
		if len(ids) != 2 || ids[0] == ids[1] {
			return editError("recipe_invalid", "高清替换需要两个不同的视频")
		}
	default:
		return editError("recipe_invalid", "未知的编辑类型")
	}
	return nil
}

// OpenProject 和 OpenCrop 使用相同的写事务。按 ID 顺序锁定来源，反向选择也只创建一个草稿。
func (s *VideoEditService) OpenProject(ctx context.Context, kind string, ids []uint) (*EditOpenProjectResult, error) {
	if err := ValidateEditOpenSources(kind, ids); err != nil {
		return nil, err
	}
	recipe, err := defaultEditRecipe(kind, ids)
	if err != nil {
		return nil, err
	}
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	var project models.VideoEditProject
	created := false
	err = db.Transaction(func(tx *gorm.DB) error {
		var rows []models.Video
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Where("id IN ?", ids).Order("id").Find(&rows).Error; err != nil {
			return err
		}
		if len(rows) != len(ids) {
			return editError("source_missing", "视频不存在或已删除")
		}
		q := tx.Where("kind = ? AND status IN ?", kind, []string{models.VideoEditStatusDraft, models.VideoEditStatusAnalyzing})
		if kind == models.VideoEditKindHDReplace {
			if tx.Dialector.Name() == "postgres" {
				q = q.Where("recipe_json::jsonb #>> '{hd_replace,long_video_id}' = ? AND recipe_json::jsonb #>> '{hd_replace,hd_video_id}' = ?", fmt.Sprint(ids[0]), fmt.Sprint(ids[1]))
			} else {
				q = q.Where("json_extract(recipe_json,'$.hd_replace.long_video_id') = ? AND json_extract(recipe_json,'$.hd_replace.hd_video_id') = ?", ids[0], ids[1])
			}
		} else {
			// 配方结构校验保证来源不重复，长度相同且无集合外成员即相等。
			key := "items"
			if kind == models.VideoEditKindMerge {
				key = "sources"
			} else if tx.Dialector.Name() == "postgres" {
				q = q.Where("recipe_json::jsonb #>> '{trim_intro,targets,0}' IS NOT NULL")
			} else {
				q = q.Where("json_array_length(recipe_json, '$.trim_intro.targets') > 0")
			}
			if tx.Dialector.Name() == "postgres" {
				q = q.Where("jsonb_array_length(recipe_json::jsonb -> ? -> ?) = ? AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(recipe_json::jsonb -> ? -> ?) v WHERE (v->>'video_id')::bigint NOT IN ?)", kind, key, len(ids), kind, key, ids)
			} else {
				path := "$." + kind + "." + key
				q = q.Where("json_array_length(recipe_json, ?) = ? AND NOT EXISTS (SELECT 1 FROM json_each(recipe_json, ?) v WHERE json_extract(v.value,'$.video_id') NOT IN ?)", path, len(ids), path, ids)
			}
		}
		if err := q.Order("updated_at DESC, id DESC").Limit(1).Find(&project).Error; err != nil || project.ID != 0 {
			return err
		}
		videos := make(map[uint]models.Video, len(rows))
		for _, v := range rows {
			v.DisplayTitle = scrubAbsolutePaths(v.DisplayTitle)
			v.Name = scrubAbsolutePaths(v.Name)
			videos[v.ID] = v
		}
		var sorted []EditMergeSource
		if recipe.TrimIntro != nil || recipe.Merge != nil {
			sorted, err = s.sortMergeSources(ctx, SortEditMergeSourcesRequest{VideoIDs: ids, SortBy: "natural"}, videos)
			if err != nil {
				return err
			}
		}
		if trim := recipe.TrimIntro; trim != nil {
			for i, source := range sorted {
				trim.Items[i].VideoID = source.VideoID
			}
			trim.Targets = []string{"intro", "outro"}
			if err := validateTrimStructure(trim); err != nil {
				return err
			}
		}
		if merge := recipe.Merge; merge != nil {
			merge.Sources = sorted
			merge.WriteChapters, merge.InheritTags, merge.InheritCollections = true, true, true
			if err := validateMergeStructure(merge); err != nil {
				return err
			}
		}
		var title string
		if recipe.TrimIntro != nil {
			title = editVideoDisplayName(videos[sorted[0].VideoID])
		} else {
			title = defaultEditTitle(kind, recipe.VideoIDs(), videos)
		}
		raw, err := encodeEditRecipe(recipe)
		if err != nil {
			return err
		}
		project = models.VideoEditProject{Kind: kind, Title: clampEditTitle(title), Status: models.VideoEditStatusDraft, Revision: 1, Mode: models.VideoEditModePrecise, RecipeJSON: raw, AcknowledgedJSON: "[]"}
		created = true
		return tx.Create(&project).Error
	})
	if err != nil {
		return nil, err
	}
	if created {
		s.emit(VideoEditStateEvent{ProjectID: project.ID, Status: project.Status})
	}
	return &EditOpenProjectResult{Project: buildEditProjectView(project, nil), Created: created}, nil
}

type EditSourceInfo struct {
	VideoID       uint   `json:"video_id"`
	Name          string `json:"name"`
	Title         string `json:"title"`
	DurationMS    int64  `json:"duration_ms"`
	DisplayWidth  int    `json:"display_width"`
	DisplayHeight int    `json:"display_height"`
	FrameRate     string `json:"frame_rate"`
	HDR           bool   `json:"hdr"`
	SizeBytes     int64  `json:"size_bytes"`
	SourceVersion string `json:"source_version"`
	ErrorCode     string `json:"error_code"`
	ErrorMessage  string `json:"error_message"`
}

// 仅返回当前片库范围内的来源，缺失与不可见均不进入文件探测。
func visibleEditVideos(db *gorm.DB, ids []uint, now time.Time) (map[uint]models.Video, error) {
	q, err := applyLibraryFilterWithRootPolicy(db.Model(&models.Video{}).Where("videos.id IN ?", ids), LibraryFilter{}, now, true)
	if err != nil {
		return nil, err
	}
	var rows []models.Video
	if err := q.Find(&rows).Error; err != nil {
		return nil, err
	}
	byID := make(map[uint]models.Video, len(rows))
	for _, v := range rows {
		byID[v.ID] = v
	}
	return byID, nil
}

func (s *VideoEditService) visibleEditSources(ctx context.Context, db *gorm.DB, ids []uint) (map[uint]*editSourceCtx, error) {
	byID, err := visibleEditVideos(db, ids, s.now())
	if err != nil {
		return nil, err
	}
	return s.inspectEditSources(ctx, &EditPreflight{}, ids, byID)
}

// ProjectSources 仅探测可见来源。已离线或不再可见的项仍占原来的位置。
func (s *VideoEditService) ProjectSources(ctx context.Context, projectID uint) ([]EditSourceInfo, error) {
	p, err := loadEditProject(ctx, projectID)
	if err != nil {
		return nil, err
	}
	recipe, err := parseEditRecipe(p.RecipeJSON)
	if err != nil {
		return nil, err
	}
	ids := recipe.VideoIDs()
	db, err := editDB(ctx)
	if err != nil {
		return nil, err
	}
	sources, err := s.visibleEditSources(ctx, db, ids)
	if err != nil {
		return nil, err
	}
	out := make([]EditSourceInfo, len(ids))
	for i, id := range ids {
		sc := sources[id]
		v := sc.video
		info := EditSourceInfo{
			VideoID: id, Name: scrubAbsolutePaths(v.Name), Title: scrubAbsolutePaths(editVideoDisplayName(v)),
			DurationMS: int64(math.Round(v.Duration * 1000)), SizeBytes: sc.size,
		}
		switch {
		case sc.ok:
			info.DisplayWidth, info.DisplayHeight = editDisplaySize(sc.probe.Video)
			info.DurationMS, info.FrameRate, info.HDR = sc.probe.DurationMS, sc.probe.Video.FrameRate, editStreamHDR(sc.probe.Video)
			info.SourceVersion = editCropSourceVersion(sc.size, sc.modTimeNS)
		case sc.probeErr != nil:
			info.ErrorCode, info.ErrorMessage = "probe_failed", "无法探测视频"
		default:
			info.ErrorCode, info.ErrorMessage = "source_missing", "来源不存在或不可访问"
		}
		out[i] = info
	}
	return out, nil
}
