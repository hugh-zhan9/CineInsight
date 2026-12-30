package services

import (
	"context"
	"fmt"
	"math"
	"os"
	"slices"
	"sort"
	"strconv"
	"strings"
)

// EditFrameRequest 按项目来源与指纹定位真实相邻帧；direction 为 -1/0/1。
type EditFrameRequest struct {
	ProjectID     uint   `json:"project_id"`
	VideoID       uint   `json:"video_id"`
	SourceVersion string `json:"source_version"`
	AtMS          int64  `json:"at_ms"`
	Direction     int    `json:"direction"`
}

// EditFramePosition 返回可供单帧预览及配方使用的毫秒时间。
type EditFramePosition struct {
	AtMS int64 `json:"at_ms"`
}

// EditFrameWindow 供原生端连续走帧，窗口以请求时间为中心。
type EditFrameWindow struct {
	EditFramePosition
	WindowStartMS int64   `json:"window_start_ms"`
	WindowEndMS   int64   `json:"window_end_ms"`
	FrameTimesMS  []int64 `json:"frame_times_ms"`
}

// NavigateFrame 保持 Wails 的单帧返回结构。
func (s *VideoEditService) NavigateFrame(ctx context.Context, request EditFrameRequest) (*EditFramePosition, error) {
	window, err := s.NavigateFrameWindow(ctx, request)
	if err != nil {
		return nil, err
	}
	return &window.EditFramePosition, nil
}

// NavigateFrameWindow 使用同一次局部 PTS 探测定位目标帧并截取连续帧时间。
func (s *VideoEditService) NavigateFrameWindow(ctx context.Context, request EditFrameRequest) (*EditFrameWindow, error) {
	if request.AtMS < 0 || request.Direction < -1 || request.Direction > 1 || request.SourceVersion == "" {
		return nil, editError("frame_invalid", "帧定位参数无效")
	}
	project, err := loadEditProject(ctx, request.ProjectID)
	if err != nil {
		return nil, err
	}
	recipe, err := parseEditRecipe(project.RecipeJSON)
	if err != nil {
		return nil, err
	}
	if !slices.Contains(editRecipeVideoIDs(recipe), request.VideoID) {
		return nil, editError("frame_invalid", "来源不属于当前项目")
	}
	if err := s.cropSourceSlot.Acquire(ctx); err != nil {
		return nil, err
	}
	defer s.cropSourceSlot.Release()
	sc, err := s.editFrameSource(ctx, request.VideoID)
	if err != nil {
		return nil, err
	}
	if request.SourceVersion != editCropSourceVersion(sc.size, sc.modTimeNS) {
		return nil, editError("source_changed", "来源已变化，请重新读取画面")
	}
	if request.AtMS >= sc.probe.DurationMS {
		return nil, editError("frame_invalid", "时间点超出视频时长")
	}
	times, err := s.readEditFrameTimes(ctx, sc, request.AtMS)
	if err != nil {
		return nil, err
	}
	start := max(request.AtMS-10_000, 0)
	end := min(request.AtMS+10_000, sc.probe.DurationMS)
	index := sort.Search(len(times), func(i int) bool { return times[i] >= request.AtMS })
	if index == len(times) {
		if end < sc.probe.DurationMS {
			return nil, editError("frame_unavailable", "局部窗口未读到目标帧，请重新选择时间点")
		}
		index = len(times) - 1
	}
	target := index + request.Direction
	if (target < 0 && start > 0) || (target >= len(times) && end < sc.probe.DurationMS) {
		return nil, editError("frame_unavailable", "局部窗口未读到相邻帧，请调整时间点后重试")
	}
	index = max(0, min(len(times)-1, target))
	// 探测范围前后各 10 秒，返回范围各留 1 秒余量，避开关键帧定位和 B 帧重排的边缘。
	windowStart := max(request.AtMS-9_000, 0)
	windowEnd := min(request.AtMS+9_000, sc.probe.DurationMS)
	lo := sort.Search(len(times), func(i int) bool { return times[i] >= windowStart })
	hi := sort.Search(len(times), func(i int) bool { return times[i] > windowEnd })
	return &EditFrameWindow{
		EditFramePosition: EditFramePosition{AtMS: times[index]},
		WindowStartMS:     windowStart, WindowEndMS: windowEnd, FrameTimesMS: times[lo:hi],
	}, nil
}

// readEditFrameTimes 为逐帧定位有界读取局部实际PTS。
func (s *VideoEditService) readEditFrameTimes(ctx context.Context, sc *editSourceCtx, atMS int64) ([]int64, error) {
	binary, err := s.findFFprobe()
	if err != nil {
		return nil, err
	}
	// 时间窗口和输出均有界；不扫描整片，也不在失败时猜测相邻帧。
	start := max(atMS-10_000, 0)
	end := min(atMS+10_000, sc.probe.DurationMS)
	interval := fmt.Sprintf("%.6f%%%.6f", sc.probe.StartSeconds+float64(start)/1000, sc.probe.StartSeconds+float64(end)/1000)
	probeCtx, cancel := context.WithTimeout(ctx, videoEditProbeTimeout)
	defer cancel()
	stdout, _, err := s.runOutput(probeCtx, binary, []string{"-v", "error", "-threads", "2", "-select_streams", "V:0", "-show_entries", "frame=best_effort_timestamp_time", "-read_intervals", interval, "-of", "csv=p=0", sc.path})
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if err != nil {
		return nil, editError("frame_unavailable", "逐帧定位失败，请重新选择时间点")
	}
	size, modified, err := editFileFingerprint(sc.path)
	if err != nil || size != sc.size || modified != sc.modTimeNS {
		return nil, editError("source_changed", "帧定位期间来源发生变化")
	}
	times := editFrameTimes(stdout, sc.probe.StartSeconds, sc.probe.DurationMS)
	if len(times) == 0 {
		return nil, editError("frame_unavailable", "没有读到实际帧时间，请重新选择时间点")
	}
	return times, nil
}

func editFrameTimes(raw string, startSeconds float64, durationMS int64) []int64 {
	times := []int64{}
	for _, line := range strings.Split(raw, "\n") {
		value, err := strconv.ParseFloat(strings.TrimSpace(strings.Split(line, ",")[0]), 64)
		if err != nil || math.IsNaN(value) || math.IsInf(value, 0) {
			continue
		}
		value -= startSeconds
		if value < -0.0005 {
			continue
		}
		ms := int64(math.Floor(max(0, value)*1000 + 1e-6))
		if ms < durationMS {
			times = append(times, ms)
		}
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	unique := times[:0]
	for _, ms := range times {
		if len(unique) == 0 || unique[len(unique)-1] != ms {
			unique = append(unique, ms)
		}
	}
	return unique
}

func (s *VideoEditService) editFrameSource(ctx context.Context, id uint) (*editSourceCtx, error) {
	pre := &EditPreflight{}
	sources, err := s.collectEditSources(ctx, pre, []uint{id})
	if err != nil {
		return nil, err
	}
	if len(pre.Errors) > 0 {
		return nil, editError(pre.Errors[0].Code, "%s", pre.Errors[0].Message)
	}
	return sources[id], nil
}

type EditStill struct {
	Width, Height int
	JPEG          []byte
}

// Still 按容器起点准确 seek，保留原帧的亮度边界。width 为 0 时使用显示画布原尺寸。
func (s *VideoEditService) Still(ctx context.Context, videoID uint, ms int64, width int) (*EditStill, error) {
	if ms < 0 || (width != 0 && width < 64) {
		return nil, editError("frame_invalid", "静帧参数无效")
	}
	if err := s.cropSourceSlot.Acquire(ctx); err != nil {
		return nil, err
	}
	defer s.cropSourceSlot.Release()
	sc, err := s.editFrameSource(ctx, videoID)
	if err != nil {
		return nil, err
	}
	w, h := editDisplaySize(sc.probe.Video)
	if ms > sc.probe.DurationMS || w == 0 || width > w {
		return nil, editError("frame_invalid", "静帧时间或宽度超出范围")
	}
	if width != 0 {
		h = max(2, 2*int(math.Round(float64(width*h)/float64(2*w))))
		w = width
	}
	binary, err := s.findFFmpeg()
	if err != nil {
		return nil, err
	}
	decode := func(at int64) (string, error) {
		raw, _, err := s.runOutput(ctx, binary, []string{"-nostdin", "-v", "error", "-threads", "2", "-filter_threads", "1",
			"-ss", editSeconds(at), "-i", sc.path, "-map", fmt.Sprintf("0:%d", sc.probe.Video.Index),
			"-vf", fmt.Sprintf("scale=%d:%d:flags=lanczos,setsar=1", w, h),
			"-frames:v", "1", "-threads", "1", "-c:v", "mjpeg", "-q:v", "1", "-pix_fmt", "yuvj444p", "-f", "mjpeg", "pipe:1"})
		if ctx.Err() != nil {
			return "", ctx.Err()
		}
		if err != nil {
			return "", editError("frame_unavailable", "无法读取静帧")
		}
		return raw, nil
	}
	var raw string
	if ms < sc.probe.DurationMS {
		raw, err = decode(ms)
		if err != nil {
			return nil, err
		}
	}
	if raw == "" {
		// 时间点位于末帧之后，按与逐帧定位相同的向下取整规则定位末帧。
		times, err := s.readEditFrameTimes(ctx, sc, sc.probe.DurationMS)
		if err != nil {
			return nil, err
		}
		raw, err = decode(times[len(times)-1])
		if err != nil {
			return nil, err
		}
		if raw == "" {
			return nil, editError("frame_unavailable", "无法读取最后一帧")
		}
	}
	current, err := editSourceFileInfo(sc.path)
	if err != nil || !os.SameFile(current, sc.fileInfo) || current.Size() != sc.size || current.ModTime().UnixNano() != sc.modTimeNS {
		return nil, editError("source_changed", "静帧读取期间来源发生变化")
	}
	return &EditStill{Width: w, Height: h, JPEG: []byte(raw)}, nil
}
