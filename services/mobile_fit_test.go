package services

import (
	"testing"

	"video-master/database"
	"video-master/models"
)

// 手机端直连上限与代理规格一致：长边 >1920 或码率 >8 Mbps 即"重"。
func TestSourceTooHeavyForMobile(t *testing.T) {
	cases := []struct {
		name     string
		video    models.Video
		fileSize int64
		snapshot int64
		heavy    bool
	}{
		{"1080p 低码率", models.Video{Width: 1920, Height: 1080, Duration: 100}, 50_000_000, 0, false},
		{"竖屏 1080p", models.Video{Width: 1080, Height: 1920, Duration: 100}, 50_000_000, 0, false},
		{"4K", models.Video{Width: 3840, Height: 2160, Duration: 100}, 50_000_000, 0, true},
		{"1080p 但按大小估出高码率", models.Video{Width: 1920, Height: 1080, Duration: 100}, 200_000_000, 0, true},
		{"快照码率优先于估算", models.Video{Width: 1920, Height: 1080, Duration: 100}, 200_000_000, 4_000_000, false},
		{"快照码率超标", models.Video{Width: 1280, Height: 720, Duration: 100}, 10, 9_000_000, true},
		{"没有分辨率也没有时长：只能放行", models.Video{}, 900_000_000, 0, false},
	}
	for _, tc := range cases {
		if got := SourceTooHeavyForMobile(tc.video, tc.fileSize, tc.snapshot); got != tc.heavy {
			t.Fatalf("%s: heavy=%v want %v", tc.name, got, tc.heavy)
		}
	}
}

// 扫描后的自动候选：白名单里的 4K mp4 也入队，1080p mp4 仍然不做代理。
func TestPlaybackProxyAutoCandidatesIncludeHeavyWhitelistedVideos(t *testing.T) {
	setupVideoServiceTestDB(t)
	light := createProxyTestVideo(t, "light.mp4", 10)
	heavy := createProxyTestVideo(t, "heavy.mp4", 10)
	if err := database.DB.Model(&models.Video{}).Where("id = ?", heavy.ID).Updates(map[string]interface{}{"width": 3840, "height": 2160}).Error; err != nil {
		t.Fatalf("设置分辩率失败: %v", err)
	}
	candidates, err := filterPlaybackProxyCandidates([]uint{light.ID, heavy.ID})
	if err != nil {
		t.Fatalf("筛选失败: %v", err)
	}
	if len(candidates) != 1 || candidates[0] != heavy.ID {
		t.Fatalf("只有超标的那条该成为候选: %v", candidates)
	}
}
