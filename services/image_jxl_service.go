package services

import (
	"context"
	"errors"
	"fmt"
	"image/jpeg"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
)

const ImageJXLStateEvent = "image-jxl-state"

var (
	errImageJXLUnavailable = errors.New("image_unavailable: 图片不存在或已失效")
	errImageJXLNoSavings   = errors.New("no_savings: 无进一步压缩空间")
)

type ImageJXLToolStatus struct {
	Available bool   `json:"available"`
	Error     string `json:"error,omitempty"`
}

type ImageJXLPreviewRequest struct {
	Directory      string  `json:"directory"`
	MinSizeMB      float64 `json:"min_size_mb"`
	ImageIDs       []uint  `json:"image_ids"`
	IncludeSubdirs bool    `json:"include_subdirs"`
}

type ImageJXLDirOption struct {
	Directory  string `json:"directory"`
	Name       string `json:"name"`
	Count      int    `json:"count"`
	TotalBytes int64  `json:"total_bytes"`
}

type ImageJXLPreviewResult struct {
	ToolAvailable            bool                `json:"tool_available"`
	ToolError                string              `json:"tool_error,omitempty"`
	CandidateCount           int                 `json:"candidate_count"`
	TotalBytes               int64               `json:"total_bytes"`
	EstimatedSavingsMinBytes int64               `json:"estimated_savings_min_bytes"`
	EstimatedSavingsMaxBytes int64               `json:"estimated_savings_max_bytes"`
	Directories              []ImageJXLDirOption `json:"directories"`
	SampleNames              []string            `json:"sample_names"`
}

type ImageJXLStartRequest struct {
	Directory                                string  `json:"directory"`
	MinSizeMB                                float64 `json:"min_size_mb"`
	ImageIDs                                 []uint  `json:"image_ids"`
	IncludeSubdirs                           bool    `json:"include_subdirs"`
	AllowPermanentDeleteWhenTrashUnavailable bool    `json:"allow_permanent_delete_when_trash_unavailable"`
	Effort                                   int     `json:"effort"`
	RepairCorruptJPEG                        bool    `json:"repair_corrupt_jpeg,omitempty"`
}

type ImageJXLItemFailure struct {
	ImageID uint   `json:"image_id"`
	Name    string `json:"name"`
	Code    string `json:"code"`
	Reason  string `json:"reason"`
}

type ImageJXLStatus struct {
	Running               bool                  `json:"running"`
	Preparing             bool                  `json:"preparing"`
	Finished              bool                  `json:"finished"`
	Cancelled             bool                  `json:"cancelled"`
	ToolAvailable         bool                  `json:"tool_available"`
	ToolError             string                `json:"tool_error,omitempty"`
	Total                 int                   `json:"total"`
	Processed             int                   `json:"processed"`
	Succeeded             int                   `json:"succeeded"`
	Skipped               int                   `json:"skipped"`
	Failed                int                   `json:"failed"`
	TrashUnsupportedCount int                   `json:"trash_unsupported_count"`
	BytesBefore           int64                 `json:"bytes_before"`
	BytesAfter            int64                 `json:"bytes_after"`
	BytesSaved            int64                 `json:"bytes_saved"`
	CurrentName           string                `json:"current_name"`
	StartedAt             *time.Time            `json:"started_at,omitempty" ts_type:"string"`
	FinishedAt            *time.Time            `json:"finished_at,omitempty" ts_type:"string"`
	Failures              []ImageJXLItemFailure `json:"failures"`
}

type ImageJXLSingleResult struct {
	ImageID     uint   `json:"image_id"`
	Name        string `json:"name"`
	BytesBefore int64  `json:"bytes_before"`
	BytesAfter  int64  `json:"bytes_after"`
	BytesSaved  int64  `json:"bytes_saved"`
	Skipped     bool   `json:"skipped"`
	ErrorCode   string `json:"error_code"`
}

type ImageJXLRestoreResult struct {
	ImageID  uint   `json:"image_id"`
	Name     string `json:"name"`
	Path     string `json:"path"`
	Size     int64  `json:"size"`
	Replaced bool   `json:"replaced"`
}

type ImageJXLService struct {
	dataDir  string
	slot     *MediaWorkSlot
	trash    *TrashService
	run      func(context.Context, string, []string) (string, error)
	registry *BackgroundTaskRegistry

	mu     sync.Mutex
	status ImageJXLStatus
	emit   func(ImageJXLStatus)
	cancel context.CancelFunc
	done   chan struct{}
}

func NewImageJXLService(dataDir string, slot *MediaWorkSlot, trash *TrashService) *ImageJXLService {
	tools := imageJXLToolStatus()
	return &ImageJXLService{
		dataDir: dataDir, slot: slot, trash: trash, run: runEnhancementCommand,
		status: ImageJXLStatus{ToolAvailable: tools.Available, ToolError: tools.Error, Failures: []ImageJXLItemFailure{}},
	}
}

func (s *ImageJXLService) SetBackgroundTaskRegistry(registry *BackgroundTaskRegistry) {
	s.registry = registry
}

func (s *ImageJXLService) SetEventEmitter(emit func(ImageJXLStatus)) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.emit = emit
}

func imageJXLToolStatus() ImageJXLToolStatus {
	if _, err := findCJXL(); err != nil {
		return ImageJXLToolStatus{Error: err.Error()}
	}
	if _, err := findDJXL(); err != nil {
		return ImageJXLToolStatus{Error: err.Error()}
	}
	return ImageJXLToolStatus{Available: true}
}

// The base query is also used for the directory dropdown, without the selected directory filter.
func imageJXLCandidates(db *gorm.DB, req ImageJXLPreviewRequest) (*gorm.DB, error) {
	query := db.Model(&models.Image{}).Where("is_stale = ?", false).
		Where("(LOWER(format) IN ? OR (format = '' AND (LOWER(path) LIKE '%.jpg' OR LOWER(path) LIKE '%.jpeg')))", []string{"jpg", "jpeg"})
	if len(req.ImageIDs) > 0 {
		query = query.Where("id IN ?", req.ImageIDs)
	} else {
		roots, err := activeImageRoots(db)
		if err != nil {
			return nil, err
		}
		if len(roots) == 0 {
			return query.Where("1 = 0"), nil
		}
		scope := db.Session(&gorm.Session{NewDB: true})
		for _, root := range roots {
			scope = scope.Or(`path LIKE ? ESCAPE '\'`, escapeSQLLikePrefix(scanRootChildPrefix(root))+"%")
		}
		excluded, err := imageScanExcludedPaths(db)
		if err != nil {
			return nil, err
		}
		query = applyImageExclusions(query.Where(scope), excluded)
	}
	if bytes := req.MinSizeMB * (1024 * 1024); bytes >= 1<<63 {
		query = query.Where("1 = 0")
	} else if bytes > 0 {
		query = query.Where("size >= ?", int64(bytes))
	}
	return query, nil
}

func imageJXLDirectoryFilter(query *gorm.DB, req ImageJXLPreviewRequest) *gorm.DB {
	if req.Directory == "" {
		return query
	}
	if req.IncludeSubdirs {
		return query.Where(`(directory = ? OR directory LIKE ? ESCAPE '\')`, req.Directory, escapeSQLLikePrefix(scanRootChildPrefix(req.Directory))+"%")
	}
	return query.Where("directory = ?", req.Directory)
}

func (s *ImageJXLService) Preview(ctx context.Context, req ImageJXLPreviewRequest) (*ImageJXLPreviewResult, error) {
	tools := imageJXLToolStatus()
	result := &ImageJXLPreviewResult{
		ToolAvailable: tools.Available, ToolError: tools.Error,
		Directories: []ImageJXLDirOption{}, SampleNames: []string{},
	}
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		query, err := imageJXLCandidates(db, req)
		if err != nil {
			return err
		}
		if err := query.Session(&gorm.Session{}).
			Select("directory, COUNT(*) AS count, SUM(size) AS total_bytes").
			Group("directory").Order("total_bytes DESC, directory ASC").Scan(&result.Directories).Error; err != nil {
			return err
		}
		for i := range result.Directories {
			result.Directories[i].Name = filepath.Base(result.Directories[i].Directory)
		}
		selected := imageJXLDirectoryFilter(query.Session(&gorm.Session{}), req).Session(&gorm.Session{})
		var totals struct {
			CandidateCount int
			TotalBytes     int64
		}
		if err := selected.Select("COUNT(*) AS candidate_count, COALESCE(SUM(size), 0) AS total_bytes").Scan(&totals).Error; err != nil {
			return err
		}
		result.CandidateCount, result.TotalBytes = totals.CandidateCount, totals.TotalBytes
		return selected.Order("size DESC, id ASC").Limit(8).Pluck("name", &result.SampleNames).Error
	})
	if err != nil {
		return nil, err
	}
	result.EstimatedSavingsMinBytes = result.TotalBytes * 18 / 100
	result.EstimatedSavingsMaxBytes = result.TotalBytes * 25 / 100
	return result, nil
}

func (s *ImageJXLService) Status() ImageJXLStatus {
	s.mu.Lock()
	defer s.mu.Unlock()
	status := s.status
	status.Failures = slices.Clone(status.Failures)
	return status
}

func (s *ImageJXLService) Cancel() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.cancel != nil {
		s.cancel()
	}
	return nil
}

func (s *ImageJXLService) StopAndWait() {
	s.mu.Lock()
	done := s.done
	if done != nil {
		s.cancel()
	}
	s.mu.Unlock()
	if done != nil {
		<-done
	}
}

func (s *ImageJXLService) begin(ctx context.Context, batch *ImageJXLStatus) (context.Context, func(), error) {
	s.mu.Lock()
	if err := ctx.Err(); err != nil {
		s.mu.Unlock()
		return nil, nil, err
	}
	if database.MaintenanceActive() {
		s.mu.Unlock()
		return nil, nil, database.ErrMaintenance
	}
	if s.done != nil {
		s.mu.Unlock()
		return nil, nil, errors.New("jxl_busy: JPEG XL 任务正在运行")
	}
	ctx, cancel := context.WithCancel(ctx)
	s.cancel, s.done = cancel, make(chan struct{})
	if batch != nil {
		s.status = *batch
	}
	s.mu.Unlock()
	s.registry.Begin(BackgroundTaskImageJXL)
	return ctx, func() {
		cancel()
		s.registry.End(BackgroundTaskImageJXL)
		s.mu.Lock()
		close(s.done)
		s.cancel, s.done = nil, nil
		s.mu.Unlock()
	}, nil
}

func (s *ImageJXLService) Start(ctx context.Context, req ImageJXLStartRequest) (*ImageJXLStatus, error) {
	cjxl, err := findCJXL()
	if err != nil {
		return nil, err
	}
	djxl, err := findDJXL()
	if err != nil {
		return nil, err
	}
	if req.Effort == 0 {
		req.Effort = 7
	}
	req.Effort = max(1, min(9, req.Effort))
	now := time.Now()
	status := ImageJXLStatus{Running: true, Preparing: true, ToolAvailable: true, StartedAt: &now, Failures: []ImageJXLItemFailure{}}
	ctx, done, err := s.begin(ctx, &status)
	if err != nil {
		return nil, err
	}
	go func() {
		defer done()
		s.runBatch(ctx, req, cjxl, djxl)
	}()
	return &status, nil
}

func (s *ImageJXLService) runBatch(ctx context.Context, req ImageJXLStartRequest, cjxl, djxl string) {
	var lastEmit time.Time
	update := func(force bool, change func(*ImageJXLStatus)) {
		s.mu.Lock()
		if change != nil {
			change(&s.status)
		}
		emit := s.emit
		if emit == nil || (!force && time.Since(lastEmit) < 200*time.Millisecond) {
			s.mu.Unlock()
			return
		}
		lastEmit = time.Now()
		snapshot := s.status
		snapshot.Failures = slices.Clone(snapshot.Failures)
		s.mu.Unlock()
		emit(snapshot)
	}

	update(true, nil)
	cancelled := false
	defer func() {
		update(true, func(status *ImageJXLStatus) {
			now := time.Now()
			status.Running, status.Preparing, status.Finished = false, false, true
			status.Cancelled = cancelled
			status.CurrentName, status.FinishedAt = "", &now
		})
	}()

	var images []models.Image
	filters := ImageJXLPreviewRequest{Directory: req.Directory, MinSizeMB: req.MinSizeMB, ImageIDs: req.ImageIDs, IncludeSubdirs: req.IncludeSubdirs}
	err := database.WithOperationContext(ctx, func(db *gorm.DB) error {
		query, err := imageJXLCandidates(db, filters)
		if err != nil {
			return err
		}
		return imageJXLDirectoryFilter(query, filters).Select("id", "path", "name").
			Order("size DESC, id ASC").Find(&images).Error
	})
	if err != nil {
		cancelled = ctx.Err() != nil || errors.Is(err, database.ErrMaintenance)
		if !cancelled {
			update(false, func(status *ImageJXLStatus) {
				status.Failed++
				status.Failures = append(status.Failures, ImageJXLItemFailure{Code: "query_failed", Reason: WithoutAbsolutePaths(err).Error()})
			})
		}
		return
	}

	update(true, func(status *ImageJXLStatus) {
		status.Preparing, status.Total = false, len(images)
	})
	for _, img := range images {
		if err := s.slot.Acquire(ctx); err != nil {
			cancelled = true
			return
		}
		update(false, func(status *ImageJXLStatus) { status.CurrentName = img.Name })
		item, err := s.convertOneImage(ctx, img, req.Effort, req.AllowPermanentDeleteWhenTrashUnavailable, req.RepairCorruptJPEG, cjxl, djxl)
		s.slot.Release()
		if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) || errors.Is(err, database.ErrMaintenance) {
			cancelled = true
			return
		}
		update(false, func(status *ImageJXLStatus) {
			status.Processed++
			switch {
			case item.Skipped:
				status.Skipped++
			case err != nil:
				status.Failed++
				code, reason := imageJXLErrorDetails(err)
				if code == "trash_unsupported" {
					status.TrashUnsupportedCount++
				}
				status.Failures = append(status.Failures, ImageJXLItemFailure{img.ID, img.Name, code, reason})
			default:
				status.Succeeded++
				status.BytesBefore += item.BytesBefore
				status.BytesAfter += item.BytesAfter
				status.BytesSaved += item.BytesSaved
			}
		})
	}
}

func imageJXLErrorDetails(err error) (string, string) {
	message := WithoutAbsolutePaths(err).Error()
	if code, reason, ok := strings.Cut(message, ": "); ok && !strings.ContainsAny(code, " \n") {
		return code, reason
	}
	return "jxl_failed", message
}

func imageJXLToolError(code, prefix, output string, err error) error {
	detail := imageJXLToolDiagnostic(output)
	if detail == "" {
		if err == nil {
			return fmt.Errorf("%s: %s", code, prefix)
		}
		return fmt.Errorf("%s: %s: %w", code, prefix, err)
	}
	lower := strings.ToLower(detail)
	switch {
	case strings.Contains(lower, "error while decoding the jpeg image"):
		if code == "encode_failed" {
			code = "corrupt_jpeg"
		}
		return fmt.Errorf("%s: %s：原图 JPEG 数据损坏、被截断或格式不支持（如 CMYK），无法严格无损转码（%s）", code, prefix, detail)
	case strings.Contains(lower, "could not decode losslessly to jpeg"):
		return fmt.Errorf("%s: %s：该 JXL 不含可无损还原原始 JPEG 的数据（%s）", code, prefix, detail)
	default:
		return fmt.Errorf("%s: %s: %s", code, prefix, detail)
	}
}

func imageJXLToolDiagnostic(output string) string {
	var lines []string
	for _, raw := range strings.Split(strings.ReplaceAll(output, "\r\n", "\n"), "\n") {
		line := strings.TrimSpace(raw)
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "JPEG XL encoder ") ||
			strings.HasPrefix(line, "JPEG XL decoder ") ||
			strings.HasPrefix(line, "Encoding [") ||
			strings.HasPrefix(line, "Read JPEG image ") ||
			line == "EncodeImageJXL() failed." ||
			line == "DecodeImageJXL() failed." {
			continue
		}
		lines = append(lines, line)
	}
	if len(lines) == 0 {
		return ""
	}
	cleaned := strings.TrimSpace(WithoutAbsolutePaths(errors.New(strings.Join(lines, "; "))).Error())
	runes := []rune(cleaned)
	if len(runes) > 240 {
		return string(runes[:240]) + "…"
	}
	return cleaned
}

func findActiveImageJXL(db *gorm.DB, imageID uint) (models.Image, error) {
	var img models.Image
	err := db.Where("id = ? AND is_stale = ?", imageID, false).Take(&img).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		err = errImageJXLUnavailable
	}
	return img, err
}

func (s *ImageJXLService) ConvertSingleImageToJXL(ctx context.Context, imageID uint, allowPermanentDelete bool) (*ImageJXLSingleResult, error) {
	return s.convertSingleImageToJXL(ctx, imageID, allowPermanentDelete, false)
}

func (s *ImageJXLService) RepairAndConvertSingleImageToJXL(ctx context.Context, imageID uint, allowPermanentDelete bool) (*ImageJXLSingleResult, error) {
	return s.convertSingleImageToJXL(ctx, imageID, allowPermanentDelete, true)
}

func (s *ImageJXLService) convertSingleImageToJXL(ctx context.Context, imageID uint, allowPermanentDelete, repairCorruptJPEG bool) (*ImageJXLSingleResult, error) {
	cjxl, err := findCJXL()
	if err != nil {
		return nil, err
	}
	djxl, err := findDJXL()
	if err != nil {
		return nil, err
	}
	ctx, done, err := s.begin(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer done()
	var img models.Image
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		var err error
		img, err = findActiveImageJXL(db, imageID)
		return err
	})
	if err != nil {
		return nil, err
	}
	format := strings.ToLower(img.Format)
	if format == "" {
		format = strings.ToLower(strings.TrimPrefix(filepath.Ext(img.Path), "."))
	}
	if format != "jpg" && format != "jpeg" {
		return nil, errors.New("not_jpeg: 只能将 JPEG 图片无损转换为 JPEG XL")
	}
	if err := s.slot.Acquire(ctx); err != nil {
		return nil, err
	}
	defer s.slot.Release()
	result, err := s.convertOneImage(ctx, img, 7, allowPermanentDelete, repairCorruptJPEG, cjxl, djxl)
	if err != nil {
		result.ErrorCode, _ = imageJXLErrorDetails(err)
	}
	if result.Skipped {
		err = nil
	}
	return &result, err
}

func (s *ImageJXLService) convertOneImage(ctx context.Context, img models.Image, effort int, allowPermanentDelete, repairCorruptJPEG bool, cjxl, djxl string) (ImageJXLSingleResult, error) {
	result := ImageJXLSingleResult{ImageID: img.ID, Name: img.Name}
	srcInfo, err := os.Lstat(img.Path)
	if err != nil {
		return result, fmt.Errorf("source_unavailable: 无法读取原图: %w", err)
	}
	if !srcInfo.Mode().IsRegular() {
		return result, errors.New("source_not_regular: 原图不是常规文件")
	}
	result.BytesBefore, result.BytesAfter = srcInfo.Size(), srcInfo.Size()
	origHash, err := sha256File(img.Path)
	if err != nil {
		return result, fmt.Errorf("source_unavailable: 无法读取原图: %w", err)
	}

	workDir, err := os.MkdirTemp(filepath.Dir(img.Path), ".cineinsight-jxl-")
	if err != nil {
		return result, fmt.Errorf("stage_failed: 无法创建临时工作目录: %w", err)
	}
	defer os.RemoveAll(workDir)
	stagedJXL, verifyJPG := filepath.Join(workDir, "candidate.jxl"), filepath.Join(workDir, "verify.jpg")
	verifyTargetHash := origHash
	if output, err := s.run(ctx, cjxl, []string{"--lossless_jpeg=1", "-e", strconv.Itoa(effort), img.Path, stagedJXL}); err != nil {
		if ctx.Err() != nil {
			return result, ctx.Err()
		}
		encodeErr := imageJXLToolError("encode_failed", "JPEG XL 无损压缩失败", output, err)
		if !repairCorruptJPEG || !strings.HasPrefix(encodeErr.Error(), "corrupt_jpeg:") {
			return result, encodeErr
		}
		jpegtran, findErr := findJPEGTran()
		if findErr != nil {
			return result, errors.New("repair_tool_unavailable: 缺少 JPEG 修复组件（jpegtran），无法清理损坏字节")
		}
		repairedJPG := filepath.Join(workDir, "repaired.jpg")
		repairOutput, repairErr := s.run(ctx, jpegtran, []string{"-copy", "all", "-outfile", repairedJPG, img.Path})
		if ctx.Err() != nil {
			return result, ctx.Err()
		}
		// jpegtran can write a repaired JPEG and still exit with warning status 2.
		if repairedInfo, statErr := os.Stat(repairedJPG); statErr != nil || repairedInfo.Size() == 0 {
			return result, imageJXLToolError("repair_failed", "无法清理损坏的 JPEG 字节", repairOutput, repairErr)
		}
		verifyTargetHash, err = sha256File(repairedJPG)
		if err != nil {
			return result, fmt.Errorf("repair_failed: 无法读取清理后的 JPEG: %w", err)
		}
		if retryOut, retryErr := s.run(ctx, cjxl, []string{"--lossless_jpeg=1", "-e", strconv.Itoa(effort), repairedJPG, stagedJXL}); retryErr != nil {
			if ctx.Err() != nil {
				return result, ctx.Err()
			}
			return result, imageJXLToolError("repair_failed", "清理损坏字节后仍无法转为 JPEG XL", retryOut, retryErr)
		}
	}
	stagedInfo, err := os.Stat(stagedJXL)
	if err != nil {
		return result, fmt.Errorf("encode_failed: 无法读取 JPEG XL 压缩结果: %w", err)
	}
	if stagedInfo.Size() >= srcInfo.Size() {
		result.Skipped = true
		return result, errImageJXLNoSavings
	}
	if output, err := s.run(ctx, djxl, []string{stagedJXL, verifyJPG}); err != nil {
		if ctx.Err() != nil {
			return result, ctx.Err()
		}
		return result, imageJXLToolError("verification_failed", "无法还原 JPEG 进行校验", output, err)
	}
	verifyHash, err := sha256File(verifyJPG)
	if err != nil {
		return result, fmt.Errorf("verification_failed: 无法读取还原后的 JPEG: %w", err)
	}
	if verifyHash != verifyTargetHash {
		return result, errors.New("verification_mismatch: 字节级还原校验未通过，已保留原图")
	}
	_, _, err = s.placeImageJXL(ctx, img, srcInfo, stagedJXL, "jxl", true, allowPermanentDelete)
	if err == nil {
		result.BytesAfter = stagedInfo.Size()
		result.BytesSaved = result.BytesBefore - result.BytesAfter
	}
	return result, err
}

func (s *ImageJXLService) RestoreJXLToJPEG(ctx context.Context, imageID uint, replaceInPlace bool, allowPermanentDelete bool) (*ImageJXLRestoreResult, error) {
	djxl, err := findDJXL()
	if err != nil {
		return nil, err
	}
	ctx, done, err := s.begin(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer done()
	var img models.Image
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		var err error
		img, err = findActiveImageJXL(db, imageID)
		return err
	})
	if err != nil {
		return nil, err
	}
	if !strings.EqualFold(filepath.Ext(img.Path), ".jxl") {
		return nil, errors.New("not_jxl: 只能从 JPEG XL 图片还原 JPEG")
	}
	if err := s.slot.Acquire(ctx); err != nil {
		return nil, err
	}
	defer s.slot.Release()
	srcInfo, err := os.Lstat(img.Path)
	if err != nil {
		return nil, fmt.Errorf("source_unavailable: 无法读取原图: %w", err)
	}
	if !srcInfo.Mode().IsRegular() {
		return nil, errors.New("source_not_regular: 原图不是常规文件")
	}
	workDir, err := os.MkdirTemp(filepath.Dir(img.Path), ".cineinsight-jxl-")
	if err != nil {
		return nil, fmt.Errorf("stage_failed: 无法创建临时工作目录: %w", err)
	}
	defer os.RemoveAll(workDir)
	stagedJPG := filepath.Join(workDir, "restored.jpg")
	output, err := s.run(ctx, djxl, []string{img.Path, stagedJPG})
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, imageJXLToolError("restore_failed", "JPEG XL 无法无损还原为 JPEG", output, err)
	}
	// Some djxl builds successfully re-encode pixels when JPEG reconstruction
	// fails. A valid JPEG header alone cannot distinguish that lossy fallback.
	if strings.Contains(output, "could not decode losslessly to JPEG") {
		return nil, errors.New("restore_failed: JPEG XL 无法无损还原为 JPEG")
	}
	file, err := os.Open(stagedJPG)
	if err != nil {
		return nil, fmt.Errorf("restore_failed: 无法读取还原后的 JPEG: %w", err)
	}
	_, decodeErr := jpeg.DecodeConfig(file)
	info, statErr := file.Stat()
	file.Close()
	if decodeErr != nil {
		return nil, fmt.Errorf("invalid_jpeg: 还原结果不是有效的 JPEG: %w", decodeErr)
	}
	if statErr != nil {
		return nil, fmt.Errorf("restore_failed: 无法读取还原后的 JPEG: %w", statErr)
	}
	path, replaced, err := s.placeImageJXL(ctx, img, srcInfo, stagedJPG, "jpg", replaceInPlace, allowPermanentDelete)
	if err != nil && !replaced {
		return nil, err
	}
	return &ImageJXLRestoreResult{ImageID: imageID, Name: filepath.Base(path), Path: path, Size: info.Size(), Replaced: replaced}, err
}

func (s *ImageJXLService) placeImageJXL(ctx context.Context, img models.Image, srcInfo os.FileInfo, stagedPath, format string, replace, allowPermanentDelete bool) (path string, replaced bool, err error) {
	if err := os.Chtimes(stagedPath, srcInfo.ModTime(), srcInfo.ModTime()); err != nil {
		return "", false, fmt.Errorf("stage_failed: 无法保留原图修改时间: %w", err)
	}
	if err := fsyncEnhancementFile(stagedPath); err != nil {
		return "", false, fmt.Errorf("stage_failed: 无法同步处理结果: %w", err)
	}
	stagedInfo, err := os.Stat(stagedPath)
	if err != nil {
		return "", false, fmt.Errorf("stage_failed: 无法读取处理结果: %w", err)
	}
	unlock, err := acquireLibraryPathContext(ctx, imagePathMutationMu.TryLock, imagePathMutationMu.Lock, imagePathMutationMu.Unlock)
	if err != nil {
		return "", false, err
	}
	defer func() {
		unlock()
		if replaced {
			for _, ext := range []string{".jpg", ".view.jpg"} {
				_ = os.Remove(filepath.Join(s.dataDir, "image-thumbnails", strconv.FormatUint(uint64(img.ID), 10)+ext))
			}
		}
	}()
	current, err := os.Lstat(img.Path)
	if err != nil || !current.Mode().IsRegular() || !os.SameFile(srcInfo, current) ||
		current.Size() != srcInfo.Size() || current.ModTime().UnixNano() != srcInfo.ModTime().UnixNano() {
		return "", false, errors.New("source_changed: 原图已变更，未替换")
	}

	stem := strings.TrimSuffix(img.Path, filepath.Ext(img.Path))
	target, occupiedErr := stem+"."+format, fmt.Errorf("target_exists: 目标 .%s 文件已存在", format)
	err = database.WithOperationContext(ctx, func(db *gorm.DB) error {
		active, err := findActiveImageJXL(db, img.ID)
		if err != nil {
			if errors.Is(err, errImageJXLUnavailable) {
				return errors.New("source_changed: 原图记录已变更，未替换")
			}
			return err
		}
		if active.Path != img.Path {
			return errors.New("source_changed: 原图记录已变更，未替换")
		}
		img = active

		for suffix := 0; ; suffix++ {
			_, statErr := os.Lstat(target)
			if statErr != nil && !errors.Is(statErr, os.ErrNotExist) {
				return fmt.Errorf("target_unavailable: 无法检查目标文件: %w", statErr)
			}
			if errors.Is(statErr, os.ErrNotExist) {
				var conflicts int64
				if err := db.Model(&models.Image{}).Where("path = ? AND id <> ?", target, img.ID).Count(&conflicts).Error; err != nil {
					return err
				}
				if conflicts == 0 {
					return nil
				}
			}
			if replace {
				return occupiedErr
			}
			if suffix == 0 {
				target = stem + " (restored).jpg"
			} else {
				target = fmt.Sprintf("%s (restored %d).jpg", stem, suffix+1)
			}
		}
	})
	if err != nil {
		return "", false, err
	}
	if err := ctx.Err(); err != nil {
		return "", false, err
	}

	// Use exclusive rename on volumes without hard links. A regular rename could
	// overwrite a file placed by another process even while the library is locked.
	if err := os.Link(stagedPath, target); err != nil {
		if errors.Is(err, os.ErrExist) {
			return "", false, occupiedErr
		}
		if err := publishConsolidationNoReplace(stagedPath, target); err != nil {
			if errors.Is(err, os.ErrExist) {
				return "", false, occupiedErr
			}
			return "", false, fmt.Errorf("publish_failed: 无法发布处理结果: %w", err)
		}
	}
	undoPublish := func(err error) error {
		if removeErr := os.Remove(target); removeErr != nil {
			return errors.Join(err, fmt.Errorf("无法移除未提交的处理结果: %w", removeErr))
		}
		return err
	}
	if err := syncSubtitleParentDirectory(filepath.Dir(target)); err != nil {
		return "", false, undoPublish(fmt.Errorf("publish_failed: 无法同步目标目录: %w", err))
	}
	if !replace {
		return target, false, nil
	}

	trashPath, trashErr := s.trash.MoveToTrash(img.Path)
	permanent := errors.Is(trashErr, ErrTrashUnsupportedVolume)
	switch {
	case permanent && !allowPermanentDelete:
		return "", false, undoPublish(errors.New("trash_unsupported: 当前磁盘不支持系统废纸篓，已保留原图；可在确认后开启「校验通过即删除原图」"))
	case trashErr != nil && !permanent:
		return "", false, undoPublish(fmt.Errorf("trash_failed: 无法将原图移到废纸篓: %w", trashErr))
	}

	// Once trashing starts, finish the commit or rollback while still holding the path lock.
	if err := updateImageJXLRecord(img, srcInfo, stagedInfo, target, format); err != nil {
		err = fmt.Errorf("db_update_failed: 无法更新图片记录: %w", err)
		if !permanent {
			if restoreErr := s.trash.RestoreFromTrash(trashPath, img.Path); restoreErr != nil {
				err = errors.Join(err, fmt.Errorf("无法从废纸篓放回原图: %w", restoreErr))
			}
		}
		return "", false, undoPublish(err)
	}
	if permanent {
		if err := os.Remove(img.Path); err != nil {
			return target, true, fmt.Errorf("delete_failed: 图片记录已更新，但无法删除原图: %w", err)
		}
	}
	return target, true, nil
}

func updateImageJXLRecord(img models.Image, srcInfo, newInfo os.FileInfo, target, format string) error {
	newSize, newModTimeNS := newInfo.Size(), newInfo.ModTime().UnixNano()
	return database.Transaction(func(tx *gorm.DB) error {
		updates := map[string]any{"path": target, "name": filepath.Base(target), "format": format, "size": newSize}
		if img.PerceptualHash != "" && img.HashSourceSize == srcInfo.Size() {
			updates["hash_source_size"] = newSize
			updates["hash_source_mod_time_ns"] = newModTimeNS
		}
		updated := tx.Model(&img).Where("path = ? AND is_stale = ?", img.Path, false).Updates(updates)
		if updated.Error != nil {
			return updated.Error
		}
		if updated.RowsAffected != 1 {
			return errImageJXLUnavailable
		}
		oldFP := fmt.Sprintf("%d-%d", srcInfo.Size(), srcInfo.ModTime().UnixNano())
		newFP := fmt.Sprintf("%d-%d", newSize, newModTimeNS)
		if err := tx.Model(&models.FaceObservation{}).
			Where("media_kind = ? AND media_id = ? AND source_fingerprint = ?", models.FaceMediaKindImage, img.ID, oldFP).
			Update("source_fingerprint", newFP).Error; err != nil {
			return err
		}
		if format == "jxl" {
			var settings models.Settings
			err := tx.Select("id", "image_extensions").First(&settings).Error
			if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
				return err
			}
			if strings.TrimSpace(settings.ImageExtensions) != "" && !slices.Contains(parseImageExtensions(settings.ImageExtensions), ".jxl") {
				return tx.Model(&settings).Update("image_extensions", settings.ImageExtensions+",.jxl").Error
			}
		}
		return nil
	})
}
