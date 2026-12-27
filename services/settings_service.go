package services

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"video-master/database"
	"video-master/models"

	"gorm.io/gorm"
)

// DefaultShortFeedMaxDurationMinutes is the default max duration (in minutes)
// for videos included in the mobile short-feed and automatic "短视频" tag.
const DefaultShortFeedMaxDurationMinutes = 5

type SettingsService struct{}

// GetSettings 获取设置
func (s *SettingsService) GetSettings() (*models.Settings, error) {
	return s.GetSettingsContext(context.Background())
}

// GetSettingsContext propagates the caller deadline through the existing settings read.
func (s *SettingsService) GetSettingsContext(ctx context.Context) (*models.Settings, error) {
	if database.DB == nil {
		return nil, errors.New("数据库未初始化")
	}
	var settings models.Settings
	err := database.DB.WithContext(ctx).First(&settings).Error
	return &settings, err
}

// UpdateSettings 更新设置
func (s *SettingsService) UpdateSettings(input models.Settings) error {
	return database.Transaction(func(tx *gorm.DB) error {
		var settings models.Settings
		if err := tx.First(&settings).Error; err != nil {
			return err
		}

		settings.ConfirmBeforeDelete = input.ConfirmBeforeDelete
		settings.DeleteOriginalFile = input.DeleteOriginalFile
		settings.VideoExtensions = input.VideoExtensions
		// 图片扩展名与续播口径都是设置页的普通字段（格式分区、自动化分区），此前漏在白名单外：
		// 前端照发，tx.Save 保留旧值，保存「成功」后重开设置页又变回去（m7）。
		// 图片扩展名与视频扩展名同样原样存（空值由使用方回退默认清单）；续播口径存归一化后的生效值。
		settings.ImageExtensions = input.ImageExtensions
		settings.PlaybackResumeMode = normalizePlaybackResumeMode(input.PlaybackResumeMode)
		if input.DesktopPlayer != "" && input.DesktopPlayer != "system" && input.DesktopPlayer != "iina_controlled" {
			return fmt.Errorf("不支持的桌面播放器")
		}
		settings.DesktopPlayer = input.DesktopPlayer
		settings.ScanExcludePaths = normalizeScanExcludePaths(input.ScanExcludePaths)
		settings.ImageScanExcludePaths = normalizeScanExcludePaths(input.ImageScanExcludePaths)
		settings.PlayWeight = input.PlayWeight
		settings.RandomHalfLifeDays = normalizeRandomHalfLifeDays(input.RandomHalfLifeDays)
		settings.AutoScanOnStartup = input.AutoScanOnStartup
		settings.LibraryWatchEnabled = input.LibraryWatchEnabled
		settings.LocalMetadataEnabled = input.LocalMetadataEnabled
		// 扫描后自动任务的开关（下面连着这一串）：前端一直在发，这里此前漏了赋值，
		// tx.Save 于是保留旧值——用户拨了开关、提示保存成功、重开设置页又变回去。
		settings.AutoTechnicalBackfill = input.AutoTechnicalBackfill
		settings.AutoStructureEnabled = input.AutoStructureEnabled
		settings.AutoPerceptualHash = input.AutoPerceptualHash
		settings.AutoCleanupAnalysis = input.AutoCleanupAnalysis
		settings.AutoImageEXIFBackfill = input.AutoImageEXIFBackfill
		settings.AutoImagePerceptualHash = input.AutoImagePerceptualHash
		settings.AutoCollectionSuggestions = input.AutoCollectionSuggestions
		settings.AIQualityEnabled = input.AIQualityEnabled
		settings.ShortFeedMaxDurationMinutes = positiveOrDefault(input.ShortFeedMaxDurationMinutes, DefaultShortFeedMaxDurationMinutes)
		settings.ShortFeedFeedbackSyncEnabled = input.ShortFeedFeedbackSyncEnabled
		if input.DiscoverVideoCount != 0 {
			if input.DiscoverVideoCount < 1 || input.DiscoverVideoCount > DiscoverVideoCountMax {
				return fmt.Errorf("发现页视频数量必须在 1–%d 之间", DiscoverVideoCountMax)
			}
			settings.DiscoverVideoCount = input.DiscoverVideoCount
		}
		settings.Theme = input.Theme
		settings.LogEnabled = input.LogEnabled
		// Older clients may omit this independent switch. Only an explicit
		// choice may replace the persisted preference.
		if input.PerfLogEnabled != nil {
			settings.PerfLogEnabled = input.PerfLogEnabled
		}
		settings.BilingualEnabled = input.BilingualEnabled
		settings.BilingualLang = input.BilingualLang
		// Retired subtitle provider fields remain in historical storage, never drive execution.
		settings.SubtitleTranslationProvider = "apple"
		settings.QueryParseEnabled = input.QueryParseEnabled
		settings.ChapterSummaryEnabled = input.ChapterSummaryEnabled
		settings.AITaggingBaseURL = input.AITaggingBaseURL
		settings.AITaggingAPIKey = input.AITaggingAPIKey
		settings.AITaggingModel = input.AITaggingModel
		settings.SemanticEmbeddingModel = strings.TrimSpace(input.SemanticEmbeddingModel)
		// 能力路由覆盖项与新增 AI 用途开关（13 列全部显式落白名单，不进 tx.Omit）。
		settings.AIVisionBaseURL = strings.TrimSpace(input.AIVisionBaseURL)
		settings.AIVisionAPIKey = strings.TrimSpace(input.AIVisionAPIKey)
		settings.AIVisionModel = strings.TrimSpace(input.AIVisionModel)
		settings.AITextBaseURL = strings.TrimSpace(input.AITextBaseURL)
		settings.AITextAPIKey = strings.TrimSpace(input.AITextAPIKey)
		settings.AITextModel = strings.TrimSpace(input.AITextModel)
		settings.AIEmbeddingBaseURL = strings.TrimSpace(input.AIEmbeddingBaseURL)
		settings.AIEmbeddingAPIKey = strings.TrimSpace(input.AIEmbeddingAPIKey)
		settings.ContentAnalysisEnabled = input.ContentAnalysisEnabled
		settings.VisualChapterEnabled = input.VisualChapterEnabled
		settings.VideoQAEnabled = input.VideoQAEnabled
		settings.AITaggingSuggestNewTags = input.AITaggingSuggestNewTags
		settings.ContentAnalysisQualityTier = NormalizeContentAnalysisQualityTier(input.ContentAnalysisQualityTier)
		settings.AIOutputLanguage = NormalizeAIOutputLanguage(input.AIOutputLanguage)
		settings.AITaggingFrameCount = 0
		settings.AITaggingImagesPerRequest = positiveOrDefault(input.AITaggingImagesPerRequest, defaultAITaggingImagesPerRequest)
		settings.AITaggingSubtitleCharLimit = positiveOrDefault(input.AITaggingSubtitleCharLimit, defaultAITaggingSubtitleCharLimit)
		settings.AITaggingStartupBatchSize = positiveOrDefault(input.AITaggingStartupBatchSize, defaultAITaggingStartupBatchSize)
		settings.AITaggingMaxExtraFrames = normalizeAITaggingMaxExtraFrames(input.AITaggingMaxExtraFrames)
		settings.BackupDirectory = strings.TrimSpace(input.BackupDirectory)
		// 与备份执行层共用同一套归一化，保证存储值等于生效值。
		settings.BackupRetentionCount = normalizedBackupRetention(input.BackupRetentionCount)
		settings.BackupIntervalHours = normalizedBackupInterval(input.BackupIntervalHours)
		// 空闲调度（D-032）：阈值收进 1–120 分钟，时间窗只认 HH:MM，
		// 存进去的就是生效值——门控读设置时不用再猜。
		settings.IdleSchedulingEnabled = input.IdleSchedulingEnabled
		settings.IdleThresholdMinutes = NormalizeIdleThresholdMinutes(input.IdleThresholdMinutes)
		settings.IdleRequireACPower = input.IdleRequireACPower
		settings.IdleWindowStart = NormalizeIdleWindowBound(input.IdleWindowStart)
		settings.IdleWindowEnd = NormalizeIdleWindowBound(input.IdleWindowEnd)
		// 桌面通知（D-013）：开关即时生效，通知中心每次投递前读一次这一列。
		settings.DesktopNotificationsEnabled = input.DesktopNotificationsEnabled
		// 播放代理（D-005、D-006）：上限 0 是"不限"，负数按默认 50 GiB 归一化，
		// 存进去的就是生效值。调低上限不立即淘汰，下一次写入时生效。
		settings.AutoCompatibilityProxy = input.AutoCompatibilityProxy
		settings.ProxyCacheLimitBytes = NormalizeProxyCacheLimitBytes(input.ProxyCacheLimitBytes)
		// 人脸识别（D-016、D-022）：镜像前缀存进去的就是生效值（去空白），
		// 自动开关即时生效——扫描后自动化每次读一次这一列。
		settings.AutoFaceAnalysis = input.AutoFaceAnalysis
		// 清理中心阈值（D-PC36）：<=0 视为默认，存进去的就是生效值。
		settings.CleanupShortSeconds = positiveOrDefault(input.CleanupShortSeconds, database.DefaultCleanupShortSeconds)
		settings.CleanupLowWidth = positiveOrDefault(input.CleanupLowWidth, database.DefaultCleanupLowWidth)
		settings.CleanupLowHeight = positiveOrDefault(input.CleanupLowHeight, database.DefaultCleanupLowHeight)
		// 场景检索（D-MW-SCENES）：存进去的就是生效值。提供方只认 local / external，
		// 切到 external 的披露确认在设置页完成后才会走到这里。
		settings.SceneVisualProvider = NormalizeSceneVisualProvider(input.SceneVisualProvider)
		settings.SceneVisualIntervalSeconds = NormalizeSceneVisualIntervalSeconds(input.SceneVisualIntervalSeconds)
		settings.SceneModelMirrorURL = strings.TrimSpace(input.SceneModelMirrorURL)
		// 帧哈希序列（D-026）：自动开关即时生效，扫描后自动化每次读一次这一列。
		settings.AutoCropDetection = input.AutoCropDetection
		settings.AutoFrameHashSequence = input.AutoFrameHashSequence
		// 浏览器插件桥接（D-B03、D-B05、D-B06）：目录与并发存进去的就是生效值。
		//
		// 令牌**有意不在这里赋值**：它是配对凭据，只由 RegenerateBrowserBridgeToken
		// 生成。走通用设置保存的话，前端任何一次漏带该字段的提交都会把令牌抹成空，
		// 已经配好的插件会在用户毫不知情的情况下断开。
		settings.BrowserBridgeEnabled = input.BrowserBridgeEnabled
		settings.BrowserDownloadDirectory = strings.TrimSpace(input.BrowserDownloadDirectory)
		settings.BrowserDownloadConcurrency = NormalizeBrowserDownloadConcurrency(input.BrowserDownloadConcurrency)
		// 在线资料源（D-WM10）：出网代理与三家凭证，存进去的就是生效值（去空白，
		// 粘贴凭证时带上的空格不该算进 Key 里）。这里是**唯一**的保存路径，漏一行
		// 前端发过来也存不下——见本文件 :39 那条事故记录。
		//
		// 代理地址不在这里校验：设置页要能存下一个当时还没起来的代理，校验属于
		// 出网那一刻（NewWatchlistMetadataHTTPClient）和连接探测。
		settings.MetadataProxyURL = strings.TrimSpace(input.MetadataProxyURL)
		settings.TMDBAPIKey = strings.TrimSpace(input.TMDBAPIKey)
		settings.BangumiAccessToken = strings.TrimSpace(input.BangumiAccessToken)

		// 独立配置可能在读取 settings 后更新，禁止旧快照覆盖其所属字段。
		//
		// 手机端开关与 PIN 哈希（D-PC45）、收藏并集迁移标记（D-PC40）同理：它们各有专用写入
		// 路径（SetShortFeedEnabled / SetShortFeedPIN / migrateUnifyFavorites），整行 Save 若带上
		// 读取时的旧快照，就会把这些路径刚写下的值回滚——尤其是 PIN 哈希，被回滚等于悄悄撤销了
		// 用户刚设的访问控制。
		if err := tx.Omit("JellyfinEnabled", "JellyfinPort", "JellyfinUsername", "JellyfinPasswordHash", "JellyfinServerID",
			"ShortFeedEnabled", "ShortFeedPINHash", "FavoritesUnifiedAt", "MapTilesEnabled").Save(&settings).Error; err != nil {
			return err
		}
		return syncShortVideoTags(tx)
	})
}

func normalizeRandomHalfLifeDays(value int) int {
	if value < 0 {
		return 90
	}
	if value > 3650 {
		return 3650
	}
	return value
}

func normalizeScanExcludePaths(raw string) string {
	return strings.Join(parseScanExcludePaths(raw), "\n")
}

func ParseScanExcludePaths(raw string) []string {
	return parseScanExcludePaths(raw)
}

func IsScanPathExcluded(path string, excludedPaths []string) bool {
	return isScanPathExcluded(path, excludedPaths)
}

func parseScanExcludePaths(raw string) []string {
	paths := make([]string, 0)
	seen := make(map[string]struct{})
	for _, line := range strings.FieldsFunc(raw, func(r rune) bool { return r == '\n' || r == '\r' }) {
		path := filepath.Clean(strings.TrimSpace(line))
		if path == "" || path == "." {
			continue
		}
		key := strings.ToLower(path)
		if _, exists := seen[key]; exists {
			continue
		}
		seen[key] = struct{}{}
		paths = append(paths, path)
	}
	return paths
}

func isScanPathExcluded(path string, excludedPaths []string) bool {
	for _, excluded := range excludedPaths {
		if pathIsEqualOrInside(path, excluded) {
			return true
		}
	}
	return false
}

func positiveOrDefault(value int, fallback int) int {
	if value > 0 {
		return value
	}
	return fallback
}

// NormalizeBrowserDownloadConcurrency 与设置页同口径：非正取默认 2，超过 4 收到 4。
// 上限压得低是有意的：这些任务在跑 ffmpeg，同时开太多只会互相抢带宽。
func NormalizeBrowserDownloadConcurrency(value int) int {
	if value <= 0 {
		return 2
	}
	if value > 4 {
		return 4
	}
	return value
}

// RememberDeleteFileChoice updates only the last confirmed deletion choice.
func (s *SettingsService) RememberDeleteFileChoice(deleteOriginal bool) error {
	return database.Transaction(func(tx *gorm.DB) error {
		var settings models.Settings
		if err := tx.Select("id").First(&settings).Error; err != nil {
			return err
		}
		return tx.Model(&settings).Update("delete_original_file", deleteOriginal).Error
	})
}
