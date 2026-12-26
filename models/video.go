package models

import (
	"time"
)

// Video 视频文件模型
type Video struct {
	DeletedBy              string         `gorm:"not null;default:''" json:"deleted_by"` // user / scanner；空值为历史未知
	ID                     uint           `gorm:"primarykey" json:"id"`
	Name                   string         `json:"name"`                                               // 文件名
	DisplayTitle           string         `gorm:"size:255;not null;default:''" json:"display_title"`  // 用户维护的显示标题
	OriginalTitle          string         `gorm:"size:255;not null;default:''" json:"original_title"` // 用户维护的原始标题
	TitleSortKey           string         `gorm:"size:512;not null;default:''" json:"-"`              // 片名排序键（UI 二期 §2.3），维护规则见 video_title_sort.go；空串＝待补齐
	Description            string         `gorm:"type:text;not null;default:''" json:"description"`
	PosterPath             string         `gorm:"type:text;not null;default:''" json:"-"`
	FanartPath             string         `gorm:"type:text;not null;default:''" json:"-"`
	PersonalRating         *float64       `gorm:"type:numeric(3,1);check:chk_videos_personal_rating,personal_rating IS NULL OR (personal_rating >= 0 AND personal_rating <= 10 AND personal_rating * 2 = CAST(personal_rating * 2 AS INTEGER))" json:"personal_rating"`
	Year                   *int           `json:"year"`                                                                    // 影片年份（D-MC-01）：空为未知；1870–2100 由服务层校验（SQLite 老库补不了 CHECK）
	Path                   string         `gorm:"uniqueIndex:idx_videos_path_active,where:deleted_at IS NULL" json:"path"` // 完整路径
	Directory              string         `json:"directory"`                                                               // 所在目录
	Size                   int64          `json:"size"`                                                                    // 文件大小（字节）
	Duration               float64        `json:"duration"`                                                                // 时长（秒）
	Resolution             string         `json:"resolution"`                                                              // 分辨率 (如 1920x1080)
	Width                  int            `json:"width"`                                                                   // 宽度
	Height                 int            `json:"height"`                                                                  // 高度
	IsStale                bool           `gorm:"default:false" json:"is_stale"`                                           // 当前路径是否失效/待纠偏
	StaleReason            string         `gorm:"size:24;not null;default:''" json:"stale_reason"`                         // 失效原因（StaleReason* 常量）；is_stale=false 时必须为空，历史失效行为空
	PlayCount              int            `gorm:"default:0" json:"play_count"`                                             // 播放次数
	RandomPlayCount        int            `gorm:"default:0" json:"random_play_count"`                                      // 随机播放次数
	LastPlayedAt           *time.Time     `json:"last_played_at" ts_type:"string"`                                         // 最后播放时间
	IsFavorite             bool           `gorm:"not null;default:false" json:"is_favorite"`                               // 主片库收藏状态
	FavoritedAt            *time.Time     `json:"favorited_at" ts_type:"string"`                                           // 置 is_favorite=true 时写当前时间，置 false 时清空
	IsLiked                bool           `gorm:"not null;default:false;index" json:"is_liked"`                            // 点赞状态（升级后与 is_favorite 同为唯一数据源）
	IsWatched              bool           `gorm:"not null;default:false" json:"is_watched"`                                // 是否已看
	WatchPositionSeconds   float64        `gorm:"not null;default:0" json:"watch_position_seconds"`                        // 内嵌播放器观看位置（秒）
	WatchProgressUpdatedAt *time.Time     `json:"watch_progress_updated_at" ts_type:"string"`                              // 最近一次观看进度更新时间
	WatchedAt              *time.Time     `json:"watched_at" ts_type:"string"`                                             // 最近标记已看的时间
	Tags                   []Tag          `gorm:"many2many:video_tags;" json:"tags"`                                       // 标签（多对多）
	CreatedAt              time.Time      `json:"created_at" ts_type:"string"`
	UpdatedAt              time.Time      `json:"updated_at" ts_type:"string"`
	DeletedAt              SoftDeleteTime `gorm:"index" json:"-"`
}

// 视频失效原因（videos.stale_reason，D-PC06）。is_stale=true 时写入其一，
// is_stale=false 时必须为空；历史失效行为空，界面显示「原因未记录」。
const (
	StaleReasonOfflineRoot    = "offline_root"
	StaleReasonMissingFile    = "missing_file"
	StaleReasonRemovedRoot    = "removed_root"
	StaleReasonOutsideRoots   = "outside_roots"
	StaleReasonPlayFailed     = "play_failed"
	StaleReasonReadError      = "read_error"
	StaleReasonWatcherMissing = "watcher_missing"
)

// 回收站条目模式（video_trash_entries.mode / image_trash_entries.mode，D-PC01/03）。
const (
	// TrashModeTrash：文件已移入系统废纸篓，trash_path 是系统返回的实际路径。
	TrashModeTrash = "trash"
	// TrashModeLegacyTrash：旧版同目录 trash/ 目录里的文件（file_moved=true 的历史行）。
	TrashModeLegacyTrash = "legacy_trash"
	// TrashModeRecordOnly：只删记录、文件原地保留，按文件身份屏蔽重新收录。
	TrashModeRecordOnly = "record_only"
	// TrashModeMissing：扫描发现文件已不在而软删的记录（deleted_by=scanner）。
	TrashModeMissing = "missing"
)

// TrashStateFileGone 是回收站条目新增的状态：废纸篓里的文件已被外部清除（D-PC01）。
const TrashStateFileGone = "file_gone"

// VideoTrashEntry 记录恢复软删除视频所需的信息。
type VideoTrashEntry struct {
	DeletedBy    string `gorm:"not null;default:''" json:"deleted_by"` // user / scanner；空值为历史未知
	ID           uint   `gorm:"primarykey" json:"id"`
	VideoID      uint   `gorm:"uniqueIndex;not null" json:"video_id"`
	VideoName    string `gorm:"not null" json:"video_name"`
	OriginalPath string `gorm:"not null" json:"original_path"`
	TrashPath    string `gorm:"uniqueIndex:idx_video_trash_entries_trash_path,where:trash_path <> ''" json:"trash_path"`
	FileMoved    bool   `gorm:"not null;default:false" json:"file_moved"`
	FileSize     int64  `gorm:"not null;default:0" json:"file_size"`
	FileModTime  int64  `gorm:"not null;default:0" json:"file_mod_time"`
	FileIdentity string `json:"-"`
	FileSHA256   string `json:"-"`
	State        string `gorm:"not null;default:deleted;index" json:"state"`
	// Mode 取值见 TrashMode*；空串只出现在迁移回填之前。回填只看 file_moved 与 deleted_by。
	Mode string `gorm:"size:16;not null;default:''" json:"mode"`
	// DeleteBatchID 让同一次删除操作的条目共享一个标识（32 位十六进制）；历史行为空。
	DeleteBatchID string    `gorm:"size:32;not null;default:'';index" json:"delete_batch_id"`
	LastError     string    `json:"last_error"`
	CreatedAt     time.Time `gorm:"index" json:"created_at" ts_type:"string"`
	UpdatedAt     time.Time `json:"updated_at" ts_type:"string"`
}

// SubtitleSegment stores searchable SRT segments for fast subtitle lookup.
type SubtitleSegment struct {
	ID              uint      `gorm:"primarykey" json:"id"`
	VideoID         uint      `gorm:"index;uniqueIndex:idx_subtitle_segments_video_index" json:"video_id"`
	Video           Video     `gorm:"constraint:OnDelete:CASCADE;" json:"-"`
	SegmentIndex    int       `gorm:"uniqueIndex:idx_subtitle_segments_video_index" json:"segment_index"`
	StartTimeMs     int64     `json:"start_time_ms"`
	EndTimeMs       int64     `json:"end_time_ms"`
	Text            string    `gorm:"type:text" json:"text"`
	SubtitlePath    string    `json:"subtitle_path"`
	SubtitleModTime int64     `gorm:"index" json:"subtitle_mod_time"`
	CreatedAt       time.Time `json:"created_at" ts_type:"string"`
	UpdatedAt       time.Time `json:"updated_at" ts_type:"string"`
}

// SubtitleIndexState tracks whether a video's SRT file has been indexed.
type SubtitleIndexState struct {
	ID              uint   `gorm:"primarykey" json:"id"`
	VideoID         uint   `gorm:"uniqueIndex" json:"video_id"`
	Video           Video  `gorm:"constraint:OnDelete:CASCADE;" json:"-"`
	SubtitlePath    string `json:"subtitle_path"`
	SubtitleModTime int64  `gorm:"index" json:"subtitle_mod_time"`
	SubtitleSize    int64  `json:"subtitle_size"`
	SegmentCount    int    `json:"segment_count"`
	// HasSidecar：同目录存在 名称.*.{srt,ass,ssa,vtt}（不含同名 .srt 本身）。
	HasSidecar    bool      `gorm:"not null;default:false" json:"has_sidecar"`
	LastCheckedAt time.Time `json:"last_checked_at" ts_type:"string"`
	CreatedAt     time.Time `json:"created_at" ts_type:"string"`
	UpdatedAt     time.Time `json:"updated_at" ts_type:"string"`
}

// Tag 标签模型
type Tag struct {
	PreferenceRevision int64          `gorm:"not null;default:0" json:"-"` // CAS covers absence of a recommendation preference during a reviewed merge.
	ID                 uint           `gorm:"primarykey" json:"id"`
	Name               string         `gorm:"unique" json:"name"` // 标签名称
	Color              string         `json:"color"`              // 标签颜色
	Namespace          string         `gorm:"index" json:"namespace"`
	AutomaticKind      string         `gorm:"uniqueIndex:idx_tags_automatic_kind,where:automatic_kind <> ''" json:"automatic_kind"`
	IsSystem           bool           `gorm:"index;default:false" json:"is_system"`
	IsActive           bool           `gorm:"index;default:true" json:"is_active"`
	ReviewRequired     bool           `gorm:"default:false" json:"review_required"`
	SortOrder          int            `json:"sort_order"`
	Videos             []Video        `gorm:"many2many:video_tags;" json:"-"`
	CreatedAt          time.Time      `json:"created_at" ts_type:"string"`
	UpdatedAt          time.Time      `json:"updated_at" ts_type:"string"`
	DeletedAt          SoftDeleteTime `gorm:"index" json:"-"`
}

// Settings 应用设置
type Settings struct {
	AutoStructureEnabled         bool   `json:"auto_structure_enabled"`
	AutoStructureInitialCutoffID *uint  `json:"-"`
	MapTilesEnabled              bool   `gorm:"not null;default:false" json:"map_tiles_enabled"`
	DesktopPlayer                string `json:"desktop_player"` // Empty/system keeps the system player; iina_controlled is explicit.
	// Jellyfin 配置只由独立配置入口维护，不进入通用设置写回。
	JellyfinEnabled       bool    `json:"jellyfin_enabled"`
	JellyfinPort          int     `json:"jellyfin_port"`
	JellyfinUsername      string  `json:"jellyfin_username"`
	JellyfinPasswordHash  string  `json:"-"`
	JellyfinServerID      string  `json:"-"`
	ID                    uint    `gorm:"primarykey" json:"id"`
	ConfirmBeforeDelete   bool    `json:"confirm_before_delete"` // 删除前确认
	DeleteOriginalFile    bool    `json:"delete_original_file"`  // 是否删除原始文件
	VideoExtensions       string  `json:"video_extensions"`      // 支持的视频格式（逗号分隔）
	ImageExtensions       string  `json:"image_extensions"`      // 支持的图片格式（逗号分隔），老库零值由使用方回退默认清单
	ScanExcludePaths      string  `gorm:"type:text" json:"scan_exclude_paths"`
	ImageScanExcludePaths string  `gorm:"type:text" json:"image_scan_exclude_paths"` // 图片扫描黑名单；空值回退共用 scan_exclude_paths（老库行为）
	PlayWeight            float64 `gorm:"default:2.0" json:"play_weight"`            // 播放权重（1次播放 = N次随机播放）
	RandomHalfLifeDays    int     `gorm:"not null;default:90" json:"random_half_life_days"`
	AutoScanOnStartup     bool    `json:"auto_scan_on_startup"`   // 启动时自动增量扫描
	LibraryWatchEnabled   bool    `json:"library_watch_enabled"`  // 实时同步片库
	LocalMetadataEnabled  bool    `json:"local_metadata_enabled"` // 新视频本地元数据自动填空与补全任务
	// 点「播放」时的续播口径。resume=交给播放器自己决定（IINA 会接着上次播），
	// restart=总是从头，restart_watched=已看的从头、没看完的接着播。
	PlaybackResumeMode string `gorm:"type:text;not null;default:'resume'" json:"playback_resume_mode"`

	// 扫描完成后自动接着跑的后台任务。默认全关：这些都吃 CPU/IO，
	// 什么时候跑该由用户决定，不能装完就替他占着机器。
	AutoTechnicalBackfill        bool       `json:"auto_technical_backfill"`    // 补全分辨率/时长等技术元数据
	AutoPerceptualHash           bool       `json:"auto_perceptual_hash"`       // 补全感知哈希（近似重复检测的前提）
	AutoCleanupAnalysis          bool       `json:"auto_cleanup_analysis"`      // 扫描后重算清理候选
	AutoImageEXIFBackfill        bool       `json:"auto_image_exif_backfill"`   // 图片 EXIF/GPS 补全
	AutoImagePerceptualHash      bool       `json:"auto_image_perceptual_hash"` // 图片感知哈希补全（近似重复检测的前提）
	AutoCollectionSuggestions    bool       `json:"auto_collection_suggestions"`
	AIQualityEnabled             bool       `json:"ai_quality_enabled"` // 显示 AI 质量评估入口
	ShortFeedMaxDurationMinutes  int        `gorm:"default:5" json:"short_feed_max_duration_minutes"`
	ShortFeedFeedbackSyncEnabled bool       `gorm:"not null;default:true" json:"short_feed_feedback_sync_enabled"`
	Theme                        string     `gorm:"default:'system'" json:"theme"` // 主题模式: light, dark, system
	LogEnabled                   bool       `json:"log_enabled"`                   // 是否启用日志
	DiscoverVideoCount           int        `gorm:"not null;default:12" json:"discover_video_count"`
	PerfLogEnabled               *bool      `gorm:"not null;default:true" json:"perf_log_enabled"` // 性能诊断日志；nil 表示旧输入没有设置此字段
	BilingualEnabled             bool       `json:"bilingual_enabled"`                             // 是否开启双语字幕
	BilingualLang                string     `gorm:"default:'zh'" json:"bilingual_lang"`            // 双语目标语言代码 (zh/ja/ko/fr/de/es)
	DeepLApiKey                  string     `json:"-"`                                             // Retired subtitle setting retained for historical database compatibility.
	SubtitleTranslationProvider  string     `gorm:"default:'deepl'" json:"-"`                      // Retired subtitle setting retained for historical database compatibility.
	SubtitleTranslationBaseURL   string     `json:"-"`                                             // Retired subtitle setting retained for historical database compatibility.
	SubtitleTranslationAPIKey    string     `json:"-"`                                             // Retired subtitle setting retained for historical database compatibility.
	SubtitleTranslationModel     string     `json:"-"`                                             // Retired subtitle setting retained for historical database compatibility.
	SubtitleWhisperXModel        string     `gorm:"default:'medium'" json:"-"`                     // Retired subtitle setting retained for historical database compatibility.
	SubtitleWhisperXBatchSize    int        `gorm:"default:8" json:"-"`                            // Retired subtitle setting retained for historical database compatibility.
	QueryParseEnabled            bool       `gorm:"not null;default:false" json:"query_parse_enabled"`
	ChapterSummaryEnabled        bool       `gorm:"not null;default:false" json:"chapter_summary_enabled"`
	AITaggingBaseURL             string     `json:"ai_tagging_base_url"` // OpenAI 兼容接口地址
	AITaggingAPIKey              string     `json:"ai_tagging_api_key"`  // AI 标签 API Key
	AITaggingModel               string     `json:"ai_tagging_model"`    // AI 标签模型
	SemanticEmbeddingModel       string     `gorm:"type:text;not null;default:''" json:"semantic_embedding_model"`
	// 能力路由覆盖项（留空继承 AITaggingBaseURL / AITaggingAPIKey / AITaggingModel）
	AIVisionBaseURL    string `gorm:"type:text;not null;default:''" json:"ai_vision_base_url"`
	AIVisionAPIKey     string `gorm:"type:text;not null;default:''" json:"ai_vision_api_key"`
	AIVisionModel      string `gorm:"type:text;not null;default:''" json:"ai_vision_model"`
	AITextBaseURL      string `gorm:"type:text;not null;default:''" json:"ai_text_base_url"`
	AITextAPIKey       string `gorm:"type:text;not null;default:''" json:"ai_text_api_key"`
	AITextModel        string `gorm:"type:text;not null;default:''" json:"ai_text_model"`
	AIEmbeddingBaseURL string `gorm:"type:text;not null;default:''" json:"ai_embedding_base_url"`
	AIEmbeddingAPIKey  string `gorm:"type:text;not null;default:''" json:"ai_embedding_api_key"`
	// 新增外部用途与分类能力独立开关（严格默认 false，升级绝不隐式开启）
	ContentAnalysisEnabled     bool   `gorm:"not null;default:false" json:"content_analysis_enabled"`
	VisualChapterEnabled       bool   `gorm:"not null;default:false" json:"visual_chapter_enabled"`
	VideoQAEnabled             bool   `gorm:"not null;default:false" json:"video_qa_enabled"`
	AITaggingSuggestNewTags    bool   `gorm:"not null;default:false" json:"ai_tagging_suggest_new_tags"`
	ContentAnalysisQualityTier string `gorm:"size:16;not null;default:''" json:"content_analysis_quality_tier"`
	AITaggingFrameCount          int        `gorm:"default:0" json:"ai_tagging_frame_count"` // 兼容旧设置；抽帧现按视频时长自动规划
	AITaggingImagesPerRequest    int        `gorm:"default:10" json:"ai_tagging_images_per_request"`
	AITaggingSubtitleCharLimit   int        `gorm:"default:4000" json:"ai_tagging_subtitle_char_limit"`
	AITaggingStartupBatchSize    int        `gorm:"default:10" json:"ai_tagging_startup_batch_size"`
	AITaggingMaxExtraFrames      int        `gorm:"default:20" json:"ai_tagging_max_extra_frames"`
	BackupDirectory              string     `gorm:"type:text;not null;default:''" json:"backup_directory"`
	BackupRetentionCount         int        `gorm:"not null;default:7" json:"backup_retention_count"`
	BackupIntervalHours          int        `gorm:"not null;default:24" json:"backup_interval_hours"`
	BackupLastAttemptAt          *time.Time `json:"backup_last_attempt_at" ts_type:"string"`
	BackupLastSuccessAt          *time.Time `json:"backup_last_success_at" ts_type:"string"`
	BackupLastError              string     `gorm:"type:text;not null;default:''" json:"backup_last_error"`
	// 后台任务空闲调度（D-032）。只挡自动触发的任务，用户显式启动永远不受影响。
	//
	// 这一列有意不带 gorm default：默认值为 true 的布尔列会被 GORM 的 Create 当成
	// "零值即未设置"跳过，双向迁移器的 Unscoped().Create 会把用户关掉的开关翻回 true。
	// 默认开由两处显式保证：新库在 ApplySchema 里带值插入，老库由
	// database.migrateIdleSchedulingSetting 显式刷成 true。
	IdleSchedulingEnabled bool   `json:"idle_scheduling_enabled"`
	IdleThresholdMinutes  int    `gorm:"not null;default:5" json:"idle_threshold_minutes"`
	IdleRequireACPower    bool   `gorm:"not null;default:false" json:"idle_require_ac_power"`
	IdleWindowStart       string `gorm:"type:text;not null;default:''" json:"idle_window_start"`
	IdleWindowEnd         string `gorm:"type:text;not null;default:''" json:"idle_window_end"`

	// 桌面通知与 Dock 角标（D-013）。仅 macOS 生效，其他平台是空实现。
	//
	// 与 IdleSchedulingEnabled 同理，这一列也不带 gorm default 标签：默认值为 true
	// 的布尔列会被 GORM 的 Create 当成"零值即未设置"跳过，双向迁移器的
	// Unscoped().Create 会把用户关掉的开关翻回 true。默认开由新库在 ApplySchema 里
	// 带值插入、老库由 database.migrateDesktopNotificationsSetting 显式刷成 true。
	DesktopNotificationsEnabled bool `json:"desktop_notifications_enabled"`

	// 兼容性转封装代理（D-005、D-006）。
	//
	// AutoCompatibilityProxy 默认关，零值即默认，不需要迁移。
	// ProxyCacheLimitBytes 默认 50 GiB，但同样**不带 gorm default 标签**：0 在这里
	// 是"不限"这个有意义的取值，带上默认标签之后 GORM 的 Create 会把它当成未设置，
	// 双向迁移器就会把用户设的"不限"翻回 50 GiB。默认值由新库在 ApplySchema 里
	// 带值插入、老库由 database.migrateProxyCacheLimitSetting 显式刷出。
	AutoCompatibilityProxy bool  `json:"auto_compatibility_proxy"`
	ProxyCacheLimitBytes   int64 `json:"proxy_cache_limit_bytes"`

	// 人脸识别（D-016、D-022）。两列的默认值都是零值，因此不需要显式迁移，
	// 也不用（更不能用）gorm default 标签。
	//
	// AutoFaceAnalysis 默认关：人脸分析是重任务，且它产出的是人物候选，
	// 不替用户自动分析。FaceModelMirrorURL 仅保留历史存储，不再用于执行或前端 JSON。
	// 历史行为：为空时用 manifest 里的
	// 官方地址，非空时替换其 URL 前缀（本机直连 GitHub 未必通）。
	AutoFaceAnalysis   bool   `json:"auto_face_analysis"`
	FaceModelMirrorURL string `gorm:"type:text;not null;default:''" json:"-"`

	// 帧哈希序列（D-026）。默认关，零值即默认，不需要显式迁移，也不用（更不能用）
	// gorm default 标签。回填要逐帧抽整部片，是本应用里最吃 CPU 的一类任务，
	// 什么时候跑该由用户决定。
	AutoCropDetection     bool `json:"auto_crop_detection"`
	AutoFrameHashSequence bool `json:"auto_frame_hash_sequence"`

	// 浏览器插件桥接（D-B03、D-B05、D-B06）。
	//
	// BrowserBridgeEnabled 默认关，零值即默认，不需要显式迁移，也不用（更不能用）
	// gorm default 标签：这条通道会让桌面端按外部请求去取任意地址并往磁盘写文件，
	// 该由用户显式打开。
	//
	// BrowserBridgeToken 是配对凭据，由桌面端生成、用户复制进插件；为空时桥接
	// 不启动。BrowserDownloadDirectory 为空时拒绝建任务——不替用户挑落盘目录。
	//
	// BrowserDownloadConcurrency 带 default 是安全的：0 在这里不是"不限"而是非法值，
	// 读取侧还会再归一化一次，因此不存在双向迁移器把用户设的合法值翻掉的情况。
	BrowserBridgeEnabled       bool   `json:"browser_bridge_enabled"`
	BrowserBridgeToken         string `gorm:"type:text;not null;default:''" json:"browser_bridge_token"`
	BrowserDownloadDirectory   string `gorm:"type:text;not null;default:''" json:"browser_download_directory"`
	BrowserDownloadConcurrency int    `gorm:"not null;default:2" json:"browser_download_concurrency"`

	// 在线资料源：想看片单补全的出网配置（D-WM10）。五列都是字符串，
	// AutoMigrate 直接补上，不需要迁移函数。
	//
	// MetadataProxyURL 是**资料源出网代理**，与上面的 AutoCompatibilityProxy /
	// ProxyCacheLimitBytes 无关——那两个是播放用的本地转码缓存代理。两者不要混：
	// 设置页里它们也分属不同分区，标题分别是「资料源出网代理」与「播放代理」。
	// 支持 http / https / socks5 / socks5h；为空即直连，不去读环境里的
	// HTTP_PROXY（那是没人要求过的隐式回退）。
	//
	// 三家凭证沿用 AITaggingAPIKey 的形态：明文列 + 环境变量兜底，且**设置里的
	// 非空值覆盖环境变量**（读取见 services/watchlist_metadata_config.go）。
	// FANZA 退场后它的两列仍留在库里（迁移器不删列，删列会破坏回退），只是程序不再读写。
	//
	// 五列的默认值都是零值，因此不需要显式迁移，也不用（更不能用）带默认值的
	// gorm 布尔标签——参见上面 IdleSchedulingEnabled 的注释。
	MetadataProxyURL   string `gorm:"type:text;not null;default:''" json:"metadata_proxy_url"`
	TMDBAPIKey         string `gorm:"type:text;not null;default:''" json:"tmdb_api_key"`
	BangumiAccessToken string `gorm:"type:text;not null;default:''" json:"bangumi_access_token"`

	// 手机端访问控制（D-PC45）。
	//
	// ShortFeedEnabled 是默认值随「新库/老库」而不同的布尔列（新库 false、老库升级 true），
	// **不带 gorm default 标签**：带上之后 GORM 的 Create 会把 false 当未设置，双向迁移器
	// 会把用户关掉的开关翻回去。新库由 ApplySchema 显式写 false，老库由
	// database.migrateShortFeedEnabledSetting 在「列刚被加入」时写 true。
	//
	// ShortFeedPINHash 是 bcrypt 哈希，为空表示未设 PIN，不进 JSON。
	// 这两列以及 FavoritesUnifiedAt 都有各自的专用写入路径，通用设置保存
	// （SettingsService.UpdateSettings）必须 Omit 它们，否则旧快照会回写。
	ShortFeedEnabled bool   `json:"short_feed_enabled"`
	ShortFeedPINHash string `gorm:"size:100;not null;default:''" json:"-"`

	// 清理中心两类阈值（D-PC36）：极短片段秒数、极低分辨率的宽与高。默认 5 / 480 / 320，
	// 值 <= 0 视为默认。默认值非零，因此**不带 gorm default 标签**（同 ProxyCacheLimitBytes），
	// 由新库 ApplySchema 显式行与 migrateCleanupThresholdSettings 写入。
	CleanupShortSeconds int `json:"cleanup_short_seconds"`
	CleanupLowWidth     int `json:"cleanup_low_width"`
	CleanupLowHeight    int `json:"cleanup_low_height"`

	// 场景检索（D-MW-SCENES）。SceneVisualProvider 取 local（默认，空串同义）或 external，
	// 只有显式选 external 并在界面确认披露后才会外发采样帧。SceneVisualIntervalSeconds
	// 是画面采样间隔（2–30，默认 5），默认非零，因此**不带 gorm default 标签**，由新库
	// ApplySchema 显式行与 migrateSceneSettings 写入。SceneModelMirrorURL 为空时从官方
	// 主机下载模型，非空时替换主机（例如 https://hf-mirror.com）。
	SceneVisualProvider        string `gorm:"size:16;not null;default:''" json:"scene_visual_provider"`
	SceneVisualIntervalSeconds int    `json:"scene_visual_interval_seconds"`
	SceneModelMirrorURL        string `gorm:"type:text;not null;default:''" json:"scene_model_mirror_url"`

	// FavoritesUnifiedAt 是收藏与点赞并集迁移的「只执行一次」标记（D-PC40）：
	// NULL 表示尚未合并。不进 JSON。
	FavoritesUnifiedAt *time.Time `json:"-"`

	UpdatedAt time.Time `json:"updated_at" ts_type:"string"`
}

// PerformanceLogsEnabled supplies the product default when an older caller omitted the field.
func (s Settings) PerformanceLogsEnabled() bool {
	return s.PerfLogEnabled == nil || *s.PerfLogEnabled
}

// ScanDirectory 扫描目录配置
type ScanDirectory struct {
	ID        uint           `gorm:"primarykey" json:"id"`
	Path      string         `json:"path"`  // 目录路径
	Alias     string         `json:"alias"` // 目录别名
	CreatedAt time.Time      `json:"created_at" ts_type:"string"`
	UpdatedAt time.Time      `json:"updated_at" ts_type:"string"`
	DeletedAt SoftDeleteTime `gorm:"index" json:"-"`
}

// SavedLibraryView 保存用户命名的片库筛选条件。
type SavedLibraryView struct {
	WatchState         string `gorm:"not null;default:any" json:"watch_state"`
	FavoritesOnly      bool   `gorm:"not null;default:false" json:"favorites_only"`
	MinDurationSeconds int64  `gorm:"not null;default:0" json:"min_duration_seconds"`
	MaxDurationSeconds int64  `gorm:"not null;default:0" json:"max_duration_seconds"`
	ID                 uint   `gorm:"primarykey" json:"id"`
	Name               string `gorm:"not null;uniqueIndex:idx_saved_library_views_name_active,where:deleted_at IS NULL" json:"name"`
	SearchMode         string `gorm:"not null;default:'file'" json:"search_mode"`
	Keyword            string `json:"keyword"`
	DirectoryKeyword   string `gorm:"type:text" json:"directory_keyword"`
	FilenameKeyword    string `gorm:"type:text" json:"filename_keyword"`
	SmartView          string `gorm:"index" json:"smart_view"`
	TagIDsJSON         string `gorm:"type:text;not null;default:'[]'" json:"tag_ids_json"`
	// PersonIDsJSON 是保存视图里的人物筛选（D-PC33），JSON 数组，空为 []。
	PersonIDsJSON string         `gorm:"type:text;not null;default:'[]'" json:"person_ids_json"`
	MinSize       int64          `json:"min_size"`
	MaxSize       int64          `json:"max_size"`
	MinHeight     int            `json:"min_height"`
	MaxHeight     int            `json:"max_height"`
	MinRating     *float64       `gorm:"type:numeric(3,1)" json:"min_rating"`
	MaxRating     *float64       `gorm:"type:numeric(3,1)" json:"max_rating"`
	Missing       string         `gorm:"size:16;not null;default:''" json:"missing"` // 「缺失某项」筛选（D-MC-03），空串不筛
	SortMode      string         `gorm:"not null;default:'balanced'" json:"sort_mode"`
	CreatedAt     time.Time      `json:"created_at" ts_type:"string"`
	UpdatedAt     time.Time      `json:"updated_at" ts_type:"string"`
	DeletedAt     SoftDeleteTime `gorm:"index" json:"-"`
}
