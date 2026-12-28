package services

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"image"
	"image/png"
	"math/bits"
	"os"
	"os/exec"
	"strconv"
	"sync"
	"time"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const perceptualHashDistanceThreshold = 7
const perceptualHashAlgorithmVersion = 2

const perceptualHashFailureWriteTimeout = 2 * time.Second

type PerceptualHashFailure struct {
	VideoID uint   `json:"video_id"`
	Name    string `json:"name"`
	Error   string `json:"error"`
}

type PerceptualHashStatus struct {
	Running        bool                    `json:"running"`
	Cancelled      bool                    `json:"cancelled"`
	Completed      bool                    `json:"completed"`
	Total          int                     `json:"total"`
	Processed      int                     `json:"processed"`
	Succeeded      int                     `json:"succeeded"`
	Skipped        int                     `json:"skipped"`
	Reused         int                     `json:"reused"`
	OutOfScope     int                     `json:"out_of_scope"`
	Failed         int                     `json:"failed"`
	CurrentVideoID uint                    `json:"current_video_id"`
	StartedAt      *time.Time              `json:"started_at" ts_type:"string"`
	UpdatedAt      *time.Time              `json:"updated_at" ts_type:"string"`
	Failures       []PerceptualHashFailure `json:"failures"`
	// Gate 是空闲门状态（D-032）：自动路径被挡住时这里说明原因，显式启动恒为零值。
	Gate TaskGateState `json:"gate"`
}

type perceptualFrame struct {
	Gray          []byte
	Width, Height int
}

type perceptualFrameRunner interface {
	Frames(context.Context, string, float64, videoContentCropRect) ([3]perceptualFrame, error)
}

type ffmpegPerceptualFrameRunner struct{}

func (ffmpegPerceptualFrameRunner) Frames(ctx context.Context, path string, duration float64, crop videoContentCropRect) ([3]perceptualFrame, error) {
	var frames [3]perceptualFrame
	ffmpegBin, err := findThumbnailFFmpeg()
	if err != nil {
		return frames, err
	}
	// Use the decoded display aspect even if the optional probe failed.
	// PNG carries the resulting dimensions alongside the grayscale pixels.
	filter := crop.ffmpegSARCropPrefix() +
		"scale=w='if(gte(dar,1),128,max(16,2*round(64*dar)))':h='if(gte(dar,1),max(18,2*round(64/dar)),128)':flags=area,setsar=1,format=gray"
	for i, second := range perceptualSampleSeconds(duration) {
		frame, err := extractPerceptualFrame(ctx, ffmpegBin, path, filter, second)
		if err != nil {
			return frames, err
		}
		frames[i] = frame
	}
	return frames, nil
}

func extractPerceptualFrame(ctx context.Context, ffmpegBin, path, filter string, second float64) (perceptualFrame, error) {
	// -fflags +discardcorrupt 容忍损坏的 NAL 单元/数据包（老编码器或部分下载的文件常见），
	// 让 ffmpeg 尽量从可解码的 GOP 中恢复出一帧，而不是直接报错退出。
	extract := func(seekArgs ...string) ([]byte, string, error) {
		args := append([]string{"-v", "warning", "-fflags", "+discardcorrupt"}, seekArgs...)
		args = append(args, "-map", "0:V:0", "-frames:v", "1", "-vf", filter, "-c:v", "png", "-threads:v", "1", "-f", "image2pipe", "pipe:1")
		command := exec.CommandContext(ctx, ffmpegBin, args...)
		hideSubprocessWindow(command)
		var stderr bytes.Buffer
		command.Stderr = &stderr
		frame, err := command.Output()
		if err != nil {
			return nil, "", fmt.Errorf("ffmpeg frame extraction failed: %w: %s", err, truncateLogSnippet(stderr.String(), 400))
		}
		return frame, stderr.String(), nil
	}
	ss := strconv.FormatFloat(second, 'f', 3, 64)
	frame, stderrText, err := extract("-ss", ss, "-i", path)
	if err != nil {
		return perceptualFrame{}, err
	}
	if len(frame) == 0 {
		// 快速 seek 取不到帧时，从目标之前开始解码，但仍在原目标时点取帧。
		pre := max(0.0, second-5.0)
		seekArgs := []string{"-i", path, "-ss", ss}
		if pre > 0 {
			delta := second - pre
			seekArgs = []string{"-ss", strconv.FormatFloat(pre, 'f', 3, 64), "-i", path, "-ss", strconv.FormatFloat(delta, 'f', 3, 64)}
		}
		frame, stderrText, err = extract(seekArgs...)
		if err != nil {
			return perceptualFrame{}, err
		}
	}
	if len(frame) == 0 {
		return perceptualFrame{}, fmt.Errorf("ffmpeg returned no grayscale frame: %s", truncateLogSnippet(stderrText, 400))
	}
	decoded, err := png.Decode(bytes.NewReader(frame))
	if err != nil {
		return perceptualFrame{}, fmt.Errorf("decode ffmpeg grayscale frame: %w", err)
	}
	gray, ok := decoded.(*image.Gray)
	if !ok {
		return perceptualFrame{}, fmt.Errorf("ffmpeg frame is not 8-bit grayscale")
	}
	return perceptualFrame{Gray: gray.Pix, Width: gray.Rect.Dx(), Height: gray.Rect.Dy()}, nil
}

type PerceptualHashService struct {
	runner    perceptualFrameRunner
	now       func() time.Time
	mu        sync.Mutex
	stopMu    sync.Mutex
	status    PerceptualHashStatus
	cancel    context.CancelFunc
	worker    sync.WaitGroup
	emitter   func(PerceptualHashStatus)
	stopping  bool
	registry  *BackgroundTaskRegistry
	pauseHook TaskPauseHook
}

func NewPerceptualHashService() *PerceptualHashService {
	return &PerceptualHashService{runner: ffmpegPerceptualFrameRunner{}, now: time.Now}
}

func (s *PerceptualHashService) SetEventEmitter(emitter func(PerceptualHashStatus)) {
	s.mu.Lock()
	s.emitter = emitter
	s.mu.Unlock()
}

// SetBackgroundTaskRegistry 接入后台任务登记表（D-014）。
func (s *PerceptualHashService) SetBackgroundTaskRegistry(registry *BackgroundTaskRegistry) {
	s.mu.Lock()
	s.registry = registry
	s.mu.Unlock()
}

func (s *PerceptualHashService) waitForPauseHook(ctx context.Context) error {
	s.mu.Lock()
	hook := s.pauseHook
	s.mu.Unlock()
	if hook == nil {
		return nil
	}
	// 钩子在服务锁之外调用：它会阻塞很久，持锁等待会连 Status/Cancel 一起冻住。
	return hook.Wait(ctx, s.setGateState)
}

func (s *PerceptualHashService) setGateState(state TaskGateState) {
	s.update(func(status *PerceptualHashStatus) { status.Gate = state })
}

// Start 是显式启动路径：同一把锁下摘掉当前这一轮的项间检查点（D-030）。
func (s *PerceptualHashService) Start(parent context.Context) (PerceptualHashStatus, error) {
	return s.start(parent, nil)
}

// StartWithPauseHook 是自动路径专用：装钩子与翻 Running 在同一把锁里完成；
// 已经在跑的那一轮不补装钩子（它可能是用户显式启动的）。
func (s *PerceptualHashService) StartWithPauseHook(parent context.Context, hook TaskPauseHook) (PerceptualHashStatus, error) {
	return s.start(parent, hook)
}

func (s *PerceptualHashService) start(parent context.Context, hook TaskPauseHook) (PerceptualHashStatus, error) {
	if parent == nil {
		parent = context.Background()
	}
	s.mu.Lock()
	releasing := clearReplacedPauseHook(&s.pauseHook, hook)
	if s.stopping {
		s.mu.Unlock()
		releaseTaskPauseHook(releasing)
		return PerceptualHashStatus{}, errors.New("感知哈希任务正在停止")
	}
	if s.status.Running {
		status := clonePerceptualHashStatus(s.status)
		s.mu.Unlock()
		releaseTaskPauseHook(releasing)
		return status, nil
	}
	var videos []models.Video
	if err := videoBackfillQuery(parent).Select("id", "name", "path", "duration").Order("id ASC").Find(&videos).Error; err != nil {
		s.mu.Unlock()
		releaseTaskPauseHook(releasing)
		return PerceptualHashStatus{}, err
	}
	s.pauseHook = hook
	now := s.now()
	ctx, cancel := context.WithCancel(parent)
	s.cancel = cancel
	s.status = PerceptualHashStatus{Running: true, Total: len(videos), StartedAt: &now, UpdatedAt: &now, Failures: []PerceptualHashFailure{}}
	status, emitter := clonePerceptualHashStatus(s.status), s.emitter
	registry := s.registry
	s.worker.Add(1)
	s.mu.Unlock()
	releaseTaskPauseHook(releasing)
	registry.Begin(BackgroundTaskPerceptualHash)
	emitPerceptualHashStatus(emitter, status)
	go s.run(ctx, videos, registry)
	return status, nil
}

func (s *PerceptualHashService) Status() PerceptualHashStatus {
	s.mu.Lock()
	defer s.mu.Unlock()
	return clonePerceptualHashStatus(s.status)
}

func (s *PerceptualHashService) Cancel() error {
	s.mu.Lock()
	cancel, running := s.cancel, s.status.Running
	s.mu.Unlock()
	if !running || cancel == nil {
		return errors.New("感知哈希任务未运行")
	}
	cancel()
	return nil
}

func (s *PerceptualHashService) StopAndWait() {
	s.stopMu.Lock()
	defer s.stopMu.Unlock()
	s.mu.Lock()
	s.stopping = true
	cancel := s.cancel
	s.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	s.worker.Wait()
	s.mu.Lock()
	s.stopping = false
	s.mu.Unlock()
}

func (s *PerceptualHashService) run(ctx context.Context, videos []models.Video, registry *BackgroundTaskRegistry) {
	defer s.worker.Done()
	defer registry.End(BackgroundTaskPerceptualHash)
	for _, video := range videos {
		if ctx.Err() != nil {
			break
		}
		if err := s.waitForPauseHook(ctx); err != nil {
			break
		}
		s.update(func(status *PerceptualHashStatus) { status.CurrentVideoID = video.ID })
		// 重读最新路径和范围，排队期间删除、移出范围或加入黑名单的项只跳过。
		var currentVideo models.Video
		err := videoBackfillQuery(ctx).Select("id", "name", "path", "duration").First(&currentVideo, video.ID).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			s.update(func(status *PerceptualHashStatus) { status.Processed++; status.Skipped++; status.OutOfScope++ })
			continue
		}
		if err == nil {
			var current bool
			current, err = perceptualHashCurrent(currentVideo)
			if err == nil && current {
				s.update(func(status *PerceptualHashStatus) { status.Processed++; status.Skipped++; status.Reused++ })
				continue
			}
			if err == nil {
				err = s.Refresh(ctx, currentVideo)
			}
		}
		if err != nil {
			if errors.Is(err, context.Canceled) || ctx.Err() != nil {
				break
			}
			s.update(func(status *PerceptualHashStatus) {
				status.Processed++
				status.Failed++
				if len(status.Failures) < 50 {
					status.Failures = append(status.Failures, PerceptualHashFailure{VideoID: video.ID, Name: video.Name, Error: boundedError(err, 500)})
				}
			})
			continue
		}
		s.update(func(status *PerceptualHashStatus) { status.Processed++; status.Succeeded++ })
	}
	s.finish(ctx.Err() != nil)
}

func perceptualHashCurrent(video models.Video) (bool, error) {
	info, err := os.Stat(video.Path)
	if err != nil || !info.Mode().IsRegular() {
		return false, err
	}
	var row models.VideoPerceptualHash
	if err := database.DB.First(&row, "video_id = ?", video.ID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return false, nil
		}
		return false, err
	}
	return row.SourceSize == info.Size() && row.SourceModTimeNS == info.ModTime().UnixNano() && perceptualHashRowComplete(row), nil
}

func (s *PerceptualHashService) Refresh(ctx context.Context, video models.Video) error {
	info, err := os.Stat(video.Path)
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errors.New("视频路径不是普通文件")
	}
	crop, detected := loadPersistedVideoCropRect(ctx, video.ID, info.Size(), info.ModTime().UnixNano())
	if !detected {
		crop, detected = detectVideoContentCrop(ctx, video.Path, video.Duration)
	}
	frames, err := s.runner.Frames(ctx, video.Path, video.Duration, crop)
	if err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		s.recordFailure(ctx, video.ID, info, err)
		return err
	}
	var full, center, portrait [3]string
	for i, frame := range frames {
		full[i], center[i], portrait[i], err = computePerceptualFrameHashes(frame.Gray, frame.Width, frame.Height)
		if err != nil {
			s.recordFailure(ctx, video.ID, info, err)
			return err
		}
	}
	row := models.VideoPerceptualHash{
		VideoID: video.ID, SourceSize: info.Size(), SourceModTimeNS: info.ModTime().UnixNano(), ComputedAt: s.now(),
		AlgorithmVersion: perceptualHashAlgorithmVersion,
		HashEarly:        full[0], HashMiddle: full[1], HashLate: full[2],
		CenterHashEarly: center[0], CenterHashMiddle: center[1], CenterHashLate: center[2],
		PortraitHashEarly: portrait[0], PortraitHashMiddle: portrait[1], PortraitHashLate: portrait[2],
		CropDetected: detected && ctx.Err() == nil, CropApplied: crop.Applied,
		CropX: crop.X, CropY: crop.Y, CropW: crop.W, CropH: crop.H,
		CropDisplayW: crop.DisplayW, CropDisplayH: crop.DisplayH,
	}
	return database.DB.WithContext(ctx).Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "video_id"}}, UpdateAll: true,
	}).Create(&row).Error
}

func (s *PerceptualHashService) recordFailure(parent context.Context, videoID uint, info os.FileInfo, operationErr error) {
	message := boundedError(operationErr, 1000)
	row := models.VideoPerceptualHash{VideoID: videoID, SourceSize: info.Size(), SourceModTimeNS: info.ModTime().UnixNano(), ComputedAt: s.now(), LastError: message}
	ctx, cancel := context.WithTimeout(parent, perceptualHashFailureWriteTimeout)
	defer cancel()
	_ = database.DB.WithContext(ctx).Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "video_id"}}, UpdateAll: true}).Create(&row).Error
}

func perceptualSampleSeconds(duration float64) [3]float64 {
	if duration <= 0 {
		return [3]float64{0, 1, 2}
	}
	return [3]float64{duration * 0.15, duration * 0.5, duration * 0.85}
}

func perceptualDifferenceHash(grayscale []byte) (string, error) {
	hash, err := verticalDHashFromGrayscale(grayscale)
	if err != nil {
		return "", err
	}
	return formatDHashHex(hash), nil
}

func parsePerceptualHashUint64(raw string) (uint64, bool) {
	if len(raw) != 16 {
		return 0, false
	}
	hash, err := strconv.ParseUint(raw, 16, 64)
	return hash, err == nil
}

func perceptualHashDistance(left, right string) (int, error) {
	a, ok := parsePerceptualHashUint64(left)
	if !ok {
		return 0, errors.New("invalid perceptual hash")
	}
	b, ok := parsePerceptualHashUint64(right)
	if !ok {
		return 0, errors.New("invalid perceptual hash")
	}
	return bits.OnesCount64(a ^ b), nil
}

// Each geometry contains the early, middle, and late frame hashes.
type perceptualProbes [3][3]uint64

var perceptualProbePairs = [...]struct {
	left, right int
	crop        videoVerifyCropMode
}{
	{0, 0, videoVerifyCropNone},
	{1, 0, videoVerifyCropLeftCenter80},
	{0, 1, videoVerifyCropRightCenter80},
	{2, 0, videoVerifyCropLeftPortrait916},
	{0, 2, videoVerifyCropRightPortrait916},
}

func parsePerceptualProbes(row models.VideoPerceptualHash) (perceptualProbes, bool) {
	var probes perceptualProbes
	for geometry, hashes := range [...][3]string{
		{row.HashEarly, row.HashMiddle, row.HashLate},
		{row.CenterHashEarly, row.CenterHashMiddle, row.CenterHashLate},
		{row.PortraitHashEarly, row.PortraitHashMiddle, row.PortraitHashLate},
	} {
		for frame, raw := range hashes {
			hash, ok := parsePerceptualHashUint64(raw)
			if geometry == 0 && !ok {
				return perceptualProbes{}, false
			}
			probes[geometry][frame] = hash
		}
	}
	return probes, true
}

func perceptualRowsMatch(left, right models.VideoPerceptualHash) bool {
	a, ok := parsePerceptualProbes(left)
	b, rightOK := parsePerceptualProbes(right)
	return ok && rightOK && len(perceptualMatchOptions(a, b)) > 0
}

func perceptualMatchOptions(left, right perceptualProbes) []videoVerifyOptions {
	var options []videoVerifyOptions
	for _, pair := range perceptualProbePairs {
		a, b := left[pair.left], right[pair.right]
		for _, mirrored := range [...]bool{false, true} {
			if mirrored {
				for i, hash := range b {
					b[i] = mirrorVerticalDHash64(hash)
				}
			}
			if perceptualRowsMatchUint64(a, b) {
				options = append(options, videoVerifyOptions{Mirrored: mirrored, CropMode: pair.crop})
			}
		}
	}
	return options
}

func perceptualRowsMatchUint64(a, b [3]uint64) bool {
	valid, total, largest := 0, 0, 0
	for frame := range a {
		if !clipHashInformative(a[frame]) || !clipHashInformative(b[frame]) {
			continue
		}
		distance := bits.OnesCount64(a[frame] ^ b[frame])
		valid++
		total += distance
		largest = max(largest, distance)
	}
	return valid == 3 && largest <= 14 && total <= 21 || valid == 2 && largest <= 9 && total <= 14
}

func verifyPerceptualMatchOptions(ctx context.Context, verify videoNearPairVerifier, left, right models.VideoPerceptualHash, options []videoVerifyOptions) (bool, error) {
	var firstErr error
	for _, opts := range options {
		ok, err := verify(ctx, left.Video, right.Video, left.SourceSize, left.SourceModTimeNS, right.SourceSize, right.SourceModTimeNS, opts)
		if ctx.Err() != nil {
			return false, ctx.Err()
		}
		if err == nil && ok {
			return true, nil
		}
		if firstErr == nil {
			firstErr = err
		}
	}
	return false, firstErr
}

func (s *PerceptualHashService) update(update func(*PerceptualHashStatus)) {
	s.mu.Lock()
	update(&s.status)
	now := s.now()
	s.status.UpdatedAt = &now
	status, emitter := clonePerceptualHashStatus(s.status), s.emitter
	s.mu.Unlock()
	emitPerceptualHashStatus(emitter, status)
}

func (s *PerceptualHashService) finish(cancelled bool) {
	s.mu.Lock()
	s.status.Running = false
	s.status.Cancelled = cancelled
	s.status.Completed = true
	s.status.CurrentVideoID = 0
	s.status.Gate = TaskGateState{}
	now := s.now()
	s.status.UpdatedAt = &now
	s.cancel = nil
	status, emitter := clonePerceptualHashStatus(s.status), s.emitter
	s.mu.Unlock()
	emitPerceptualHashStatus(emitter, status)
}

func clonePerceptualHashStatus(status PerceptualHashStatus) PerceptualHashStatus {
	status.Failures = append([]PerceptualHashFailure(nil), status.Failures...)
	return status
}

func emitPerceptualHashStatus(emitter func(PerceptualHashStatus), status PerceptualHashStatus) {
	if emitter != nil {
		emitter(status)
	}
}

func boundedError(err error, limit int) string {
	if err == nil {
		return ""
	}
	message := err.Error()
	if len(message) > limit {
		return message[:limit]
	}
	return message
}
