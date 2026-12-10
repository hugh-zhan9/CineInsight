package services

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
	"video-master/database"
	"video-master/models"
)

// 真实 ffmpeg 的端到端 fixture（TC-08 的"真实视频抽帧只做一次人工"那一半）：
// 合成一段 40 秒的 testsrc，再无损截出第 10 秒起的 15 秒，回填两者的帧哈希序列，
// MatchClip 必须认出这一对并把偏移算到 10 秒附近。
//
// 本机没有 ffmpeg 就跳过：这条用例验证的是"我们给 ffmpeg 的参数是对的"，
// 没有 ffmpeg 时它无从谈起，而不是应该失败。
func TestFrameHashRealFFmpegClipFixture(t *testing.T) {
	ffmpegBin, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skipf("本机没有 ffmpeg，跳过真实抽帧 fixture: %v", err)
	}
	setupVideoServiceTestDB(t)
	root := t.TempDir()
	fullPath := filepath.Join(root, "feature.mp4")
	clipPath := filepath.Join(root, "excerpt.mp4")

	// 片源用逐帧缩放的 mandelbrot，避免 testsrc 的重复指纹掩盖偏移错误。
	//
	// -g 10（每秒一个关键帧）是为了让下面的 -c copy 能从第 10 秒精确切开：
	// 默认关键帧间隔是 250 帧，在 10 fps 下就是 25 秒，无损截取只能从第 0 秒开始。
	runFFmpeg(t, ffmpegBin, "-v", "error", "-f", "lavfi",
		"-i", "mandelbrot=s=320x240:rate=10", "-t", "40",
		"-c:v", "libx264", "-g", "10", "-pix_fmt", "yuv420p", fullPath)
	runFFmpeg(t, ffmpegBin, "-v", "error", "-ss", "10", "-t", "15", "-i", fullPath, "-c", "copy", clipPath)

	full := registerFFmpegFixtureVideo(t, root, "feature.mp4", fullPath, 40)
	clip := registerFFmpegFixtureVideo(t, root, "excerpt.mp4", clipPath, 15)

	service := NewFrameHashService(NewMediaWorkSlot())
	startedAt := time.Now()
	if _, err := service.Start(context.Background()); err != nil {
		t.Fatalf("启动帧哈希回填失败: %v", err)
	}
	status := waitForFrameHashStatus(t, service, func(status FrameHashStatus) bool { return status.Completed && !status.Running })
	service.StopAndWait()
	if status.Succeeded != 2 || status.Failed != 0 {
		t.Fatalf("两个 fixture 都该回填成功: %+v", status)
	}
	t.Logf("真实 ffmpeg 回填 2 个 fixture（40s + 15s）耗时 %s", time.Since(startedAt).Round(time.Millisecond))

	fullRow := frameHashSequenceRow(t, full.ID)
	clipRow := frameHashSequenceRow(t, clip.ID)
	if fullRow.IntervalMS != 1000 || clipRow.IntervalMS != 1000 {
		t.Fatalf("采样间隔应为 1000: full=%d clip=%d", fullRow.IntervalMS, clipRow.IntervalMS)
	}
	// 每秒一帧，尾帧取决于容器时长。
	if fullRow.FrameCount < 39 || fullRow.FrameCount > 41 {
		t.Fatalf("40 秒的片应抽出约 40 帧，实际 %d", fullRow.FrameCount)
	}
	if clipRow.FrameCount < 14 || clipRow.FrameCount > 16 {
		t.Fatalf("15 秒的片段应抽出约 15 帧，实际 %d", clipRow.FrameCount)
	}

	fullHashes := decodeFrameHashes(fullRow.Hashes)
	clipHashes := decodeFrameHashes(clipRow.Hashes)
	offset, rate, ok := MatchClip(fullHashes, clipHashes, fullRow.IntervalMS)
	if !ok {
		t.Fatalf("真实截取片段应被识别出来: offset=%d rate=%.3f full=%d clip=%d 帧",
			offset, rate, len(fullHashes), len(clipHashes))
	}
	offsetSeconds := float64(offset) * clipFrameIntervalSeconds(fullRow.IntervalMS)
	if offsetSeconds < 8 || offsetSeconds > 12 {
		t.Fatalf("对齐偏移应落在 10 秒附近，实际 %.1f 秒（offset=%d 帧，rate=%.3f）", offsetSeconds, offset, rate)
	}
	t.Logf("真实截取片段命中：偏移 %.1f 秒，命中率 %.3f", offsetSeconds, rate)
	sequence := func(video models.Video, row models.VideoFrameHashSequence) clipSequence {
		return clipSequence{video: video, hashes: decodeFrameHashes(row.Hashes), intervalMS: row.IntervalMS, sourceSize: row.SourceSize, sourceMod: row.SourceModTimeNS}
	}
	verify := func(video models.Video, row models.VideoFrameHashSequence) {
		t.Helper()
		fullSequence, clipSequence := sequence(full, fullRow), sequence(video, row)
		candidate, ok := evaluateClipPair(fullSequence, clipSequence, nil, nil)
		if !ok {
			t.Fatal("真实片段未通过哈希筛选")
		}
		verified, err := (&CleanupService{}).verifyClipPair(context.Background(), fullSequence, clipSequence, candidate)
		if err != nil || !verified {
			t.Fatalf("真实片段复核失败: verified=%v err=%v", verified, err)
		}
	}
	verify(clip, clipRow)
	for _, variant := range []struct{ name, filter string }{
		{"scaled", "scale=160:120"},
		{"graded", "eq=brightness=0.08:contrast=1.15:saturation=0.5:gamma=1.2,hue=h=35,scale=160:120"},
		{"monochrome", "hue=s=0,eq=contrast=0.85:brightness=-0.03"},
		{"warm", "colorbalance=rs=0.2:bs=-0.1:gm=0.1,eq=gamma=1.4:saturation=1.3"},
	} {
		t.Run(variant.name, func(t *testing.T) {
			path := filepath.Join(root, variant.name+".mp4")
			runFFmpeg(t, ffmpegBin, "-v", "error", "-i", clipPath, "-vf", variant.filter, "-c:v", "libx264", "-crf", "28", path)
			video := registerFFmpegFixtureVideo(t, root, variant.name+".mp4", path, 15)
			if err := service.Refresh(context.Background(), video); err != nil {
				t.Fatal(err)
			}
			verify(video, frameHashSequenceRow(t, video.ID))
		})
	}
}

func runFFmpeg(t *testing.T, ffmpegBin string, args ...string) {
	t.Helper()
	output, err := exec.Command(ffmpegBin, args...).CombinedOutput()
	if err != nil {
		t.Fatalf("ffmpeg %v 失败: %v: %s", args, err, string(output))
	}
}

func registerFFmpegFixtureVideo(t *testing.T, root, name, path string, duration float64) models.Video {
	t.Helper()
	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("读取 fixture 文件失败: %v", err)
	}
	video := models.Video{Name: name, Path: path, Directory: root, Size: info.Size(), Duration: duration}
	if err := database.DB.Create(&video).Error; err != nil {
		t.Fatalf("创建视频失败: %v", err)
	}
	return video
}
