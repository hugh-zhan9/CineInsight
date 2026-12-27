package models

import "time"

const (
	ContentAnalysisModeVisualOnly        = "visual_only"
	ContentAnalysisModeAudiovisualHybrid = "audiovisual_hybrid"

	ContentAnalysisTierEconomy  = "economy"
	ContentAnalysisTierBalanced = "balanced"
	ContentAnalysisTierDetailed = "detailed"

	AIOutputLanguageZhCN = "zh-CN"
	AIOutputLanguageZhTW = "zh-TW"
	AIOutputLanguageEn   = "en"
	AIOutputLanguageJa   = "ja"
	AIOutputLanguageKo   = "ko"

	ContentAnalysisJobQueued      = "queued"
	ContentAnalysisJobRunning     = "running"
	ContentAnalysisJobReady       = "ready"
	ContentAnalysisJobFailed      = "failed"
	ContentAnalysisJobCancelled   = "cancelled"
	ContentAnalysisJobObsolete    = "obsolete"
	ContentAnalysisJobInterrupted = "interrupted"

	ContentAnalysisWindowPending   = "pending"
	ContentAnalysisWindowCompleted = "completed"
	ContentAnalysisWindowFailed    = "failed"
)

// VideoContentAnalysisJob 拥有请求幂等身份、执行进度与断点恢复元数据。
// 遵循 ChapterDraftJob 契约：VideoID 为逻辑可空引用（无外键），压缩后永久保留 RequestID + RequestDigest 占位，
// 跨删除、备份恢复与双库迁移后仍杜绝重复计费。绝不持久化原始帧、完整字幕或密钥。
type VideoContentAnalysisJob struct {
	ID                  uint   `gorm:"primarykey" json:"id"`
	RequestID           string `gorm:"size:36;not null;uniqueIndex:idx_vca_job_request_id" json:"-"`
	RequestDigest       string `gorm:"size:64;not null" json:"-"`
	VideoID             *uint  `gorm:"index:idx_vca_job_video_created,priority:1" json:"video_id"`
	TitleSnapshot       string `gorm:"type:text;not null;default:''" json:"title_snapshot"`
	Status              string `gorm:"size:24;not null;index:idx_vca_job_status" json:"status"`
	Phase               string `gorm:"size:24;not null;default:''" json:"phase"` // planning|extracting|mapping|zooming|reducing|committing
	Revision            uint64 `gorm:"not null" json:"revision"`                 // 代码初始化为 1，无非零 default
	Attempt             uint64 `gorm:"not null;default:0" json:"attempt"`
	SourceSize          int64  `gorm:"not null;default:0" json:"-"`
	SourceModTimeNS     int64  `gorm:"not null;default:0" json:"-"`
	SourceVersion       string `gorm:"size:64;not null;default:''" json:"source_version"`
	SubtitleFingerprint string `gorm:"size:64;not null;default:''" json:"-"`
	AnalysisMode        string `gorm:"size:24;not null;default:''" json:"analysis_mode"`
	QualityTier         string `gorm:"size:16;not null;default:''" json:"quality_tier"`
	PipelineVersion     string `gorm:"size:64;not null;default:''" json:"pipeline_version"`
	PurposeRevision     string `gorm:"size:36;not null;default:''" json:"-"`
	VisionModel         string `gorm:"size:255;not null;default:''" json:"vision_model"`
	TextModel           string `gorm:"size:255;not null;default:''" json:"text_model"`
	PlannedFrames       int    `gorm:"not null;default:0" json:"planned_frames"`
	PlannedSheets       int    `gorm:"not null;default:0" json:"planned_sheets"`
	TotalWindows        int    `gorm:"not null;default:0" json:"total_windows"`
	CompletedWindows    int    `gorm:"not null;default:0" json:"completed_windows"`
	FailedWindows       int    `gorm:"not null;default:0" json:"failed_windows"`
	ZoomFramesUsed      int    `gorm:"not null;default:0" json:"zoom_frames_used"`
	RequestCount        int    `gorm:"not null;default:0" json:"request_count"`
	DurationMS          int64  `gorm:"not null;default:0" json:"duration_ms"`
	AllowPartial        bool   `gorm:"not null;default:false" json:"allow_partial"`
	ErrorCode           string `gorm:"size:64;not null;default:''" json:"error_code"`
	// ErrorMessage 落库前必经 redactFrameHashErrorPaths(boundedError(err, 500)) 脱敏，不含路径/密钥/正文。
	ErrorMessage string     `gorm:"type:text;not null;default:''" json:"error_message"`
	Compacted    bool       `gorm:"not null;default:false;index:idx_vca_job_compacted" json:"compacted"`
	CompletedAt  *time.Time `json:"completed_at,omitempty" ts_type:"string"`
	CreatedAt    time.Time  `gorm:"index:idx_vca_job_video_created,priority:2" json:"created_at" ts_type:"string"`
	UpdatedAt    time.Time  `json:"updated_at" ts_type:"string"`
}

func (VideoContentAnalysisJob) TableName() string { return "video_content_analysis_jobs" }

// VideoContentAnalysisWindow 保存单个 Map 窗口的断点检查点（仅结构化输出 JSON，绝不存拼图 JPEG 或原始字幕）。
// 随父作业删除或终态压缩时清除，仅服务运行中与失败续跑。
type VideoContentAnalysisWindow struct {
	ID          uint                    `gorm:"primarykey" json:"id"`
	JobID       uint                    `gorm:"not null;uniqueIndex:idx_vca_window_job_seq,priority:1" json:"job_id"`
	Job         VideoContentAnalysisJob `gorm:"foreignKey:JobID;constraint:OnDelete:CASCADE;" json:"-"`
	WindowIndex int                     `gorm:"not null;uniqueIndex:idx_vca_window_job_seq,priority:2" json:"window_index"`
	StartMS     int64                   `gorm:"not null;check:chk_vca_window_range,start_ms >= 0 AND end_ms > start_ms" json:"start_ms"`
	EndMS       int64                   `gorm:"not null" json:"end_ms"`
	FrameCount  int                     `gorm:"not null;default:0" json:"frame_count"`
	SheetCount  int                     `gorm:"not null;default:0" json:"sheet_count"`
	Status      string                  `gorm:"size:24;not null;index:idx_vca_window_status" json:"status"`
	// ResultJSON 存储经严格校验后的 ContentMapOutput JSON（含 Zoom-in 合并后的事件）；不含图片与原始字幕。
	ResultJSON   string    `gorm:"type:text;not null;default:''" json:"-"`
	ErrorCode    string    `gorm:"size:64;not null;default:''" json:"error_code"`
	RequestCount int       `gorm:"not null;default:0" json:"request_count"`
	DurationMS   int64     `gorm:"not null;default:0" json:"duration_ms"`
	UpdatedAt    time.Time `json:"updated_at" ts_type:"string"`
}

func (VideoContentAnalysisWindow) TableName() string { return "video_content_analysis_windows" }

// VideoContentAnalysis 是单个视频当前生效的已发布全片内容分析快照（1:1 绑定 Video，级联删除）。
// 重跑任务未提交前不影响此处已发布快照；OriginJobID 为逻辑引用（无外键）以免作业压缩影响已发布产物。
type VideoContentAnalysis struct {
	ID                  uint      `gorm:"primarykey" json:"id"`
	VideoID             uint      `gorm:"not null;uniqueIndex:idx_vca_video" json:"video_id"`
	Video               Video     `gorm:"foreignKey:VideoID;constraint:OnDelete:CASCADE;" json:"-"`
	OriginJobID         *uint     `json:"origin_job_id,omitempty"`
	Revision            uint64    `gorm:"not null" json:"revision"` // 每次重新发布单调递增，代码从 1 起写
	SourceSize          int64     `gorm:"not null;default:0" json:"-"`
	SourceModTimeNS     int64     `gorm:"not null;default:0" json:"-"`
	SourceVersion       string    `gorm:"size:64;not null;default:''" json:"source_version"`
	SubtitleFingerprint string    `gorm:"size:64;not null;default:''" json:"subtitle_fingerprint"`
	AnalysisFingerprint string    `gorm:"size:64;not null;default:''" json:"analysis_fingerprint"` // 发布态内容规范化 SHA-256，供章节/问答/打标/语义索引精准复用与失效检测
	DurationMS          int64     `gorm:"not null;default:0" json:"duration_ms"`                   // 发布时源片有效时长毫秒，供离线/缓存引用边界校验
	AnalysisMode        string    `gorm:"size:24;not null;default:''" json:"analysis_mode"`
	QualityTier         string    `gorm:"size:16;not null;default:''" json:"quality_tier"`
	PipelineVersion     string    `gorm:"size:64;not null;default:''" json:"pipeline_version"`
	VisionModel         string    `gorm:"size:255;not null;default:''" json:"vision_model"`
	TextModel           string    `gorm:"size:255;not null;default:''" json:"text_model"`
	OneLineSummary      string    `gorm:"type:text;not null;default:''" json:"one_line_summary"`
	FullSummary         string    `gorm:"type:text;not null;default:''" json:"full_summary"`
	KeyTakeawaysJSON    string    `gorm:"type:text;not null;default:'[]'" json:"-"` // []string
	ChapterSeedsJSON    string    `gorm:"type:text;not null;default:'[]'" json:"-"` // []ContentChapterSeed（供视觉/混合章节消费）
	TagEvidenceJSON     string    `gorm:"type:text;not null;default:'[]'" json:"-"` // []ContentTagEvidence（供 AI 打标复用）
	MissingRangesJSON   string    `gorm:"type:text;not null;default:'[]'" json:"-"` // 部分汇总时缺失时段 [{start_ms,end_ms}]
	WarningsJSON        string    `gorm:"type:text;not null;default:'[]'" json:"-"` // 脱敏告警码数组
	IsPartial           bool      `gorm:"not null;default:false" json:"is_partial"`
	CoverageRatio       float64   `gorm:"not null;default:0" json:"coverage_ratio"` // 0..1，全覆盖为 1.0
	EventCount          int       `gorm:"not null;default:0" json:"event_count"`
	HighlightCount      int       `gorm:"not null;default:0" json:"highlight_count"`
	AnalyzedAt          time.Time `gorm:"not null;index:idx_vca_analyzed_at" json:"analyzed_at" ts_type:"string"`
	CreatedAt           time.Time `json:"created_at" ts_type:"string"`
	UpdatedAt           time.Time `json:"updated_at" ts_type:"string"`
}

func (VideoContentAnalysis) TableName() string { return "video_content_analyses" }

// VideoTimelineEvent 是规范化的时间线事件与高光表，支撑详情页时间轴跳播、视频内问答有界上下文检索与章节接地。
// 仅保留指向 VideoContentAnalysis 的级联外键（Analysis 已级联指向 Video），避免 SQLite/PG 菱形级联。
type VideoTimelineEvent struct {
	ID                  uint                 `gorm:"primarykey" json:"id"`
	AnalysisID          uint                 `gorm:"not null;uniqueIndex:idx_vte_analysis_seq,priority:1;index:idx_vte_analysis_highlight,priority:1" json:"analysis_id"`
	Analysis            VideoContentAnalysis `gorm:"foreignKey:AnalysisID;constraint:OnDelete:CASCADE;" json:"-"`
	VideoID             uint                 `gorm:"not null;index:idx_vte_video_time,priority:1" json:"video_id"`          // 非外键冗余索引列，随 Analysis 原子维护
	EventSeq            int                  `gorm:"not null;uniqueIndex:idx_vte_analysis_seq,priority:2" json:"event_seq"` // 1..M，与 Reduce event_id 精确对应
	StartMS             int64                `gorm:"not null;index:idx_vte_video_time,priority:2;check:chk_vte_range,start_ms >= 0 AND end_ms > start_ms" json:"start_ms"`
	EndMS               int64                `gorm:"not null" json:"end_ms"`
	RepresentativeMS    int64                `gorm:"not null;check:chk_vte_rep,representative_ms >= start_ms AND representative_ms < end_ms" json:"representative_ms"`
	Title               string               `gorm:"size:255;not null;default:''" json:"title"`
	Description         string               `gorm:"type:text;not null;default:''" json:"description"`
	VisualFactsJSON     string               `gorm:"type:text;not null;default:'[]'" json:"-"` // []string
	OCRTextsJSON        string               `gorm:"type:text;not null;default:'[]'" json:"-"` // []string
	AudioCuesJSON       string               `gorm:"type:text;not null;default:'[]'" json:"-"` // []string
	SceneSetting        string               `gorm:"size:64;not null;default:''" json:"scene_setting"`
	Mood                string               `gorm:"size:64;not null;default:''" json:"mood"`
	Importance          int                  `gorm:"not null;default:0" json:"importance"` // 1..5，代码赋值，无非零 default
	IsHighlight         bool                 `gorm:"not null;default:false;index:idx_vte_analysis_highlight,priority:2" json:"is_highlight"`
	HighlightReason     string               `gorm:"type:text;not null;default:''" json:"highlight_reason"`
	ChapterBoundaryHint bool                 `gorm:"not null;default:false" json:"chapter_boundary_hint"`
	ZoomRefined         bool                 `gorm:"not null;default:false" json:"zoom_refined"`
}

func (VideoTimelineEvent) TableName() string { return "video_timeline_events" }

// VideoContentFacet 是规范化的结构化分类维度表（题材/场景/氛围/人物特征/画质特征/内容看点），
// 定位为只读 AI 内容线索（刻意不设 status 列；审阅批准/拒绝状态唯一归属 ai_tag_candidates 与正式 video_tags）。
type VideoContentFacet struct {
	ID               uint                 `gorm:"primarykey" json:"id"`
	AnalysisID       uint                 `gorm:"not null;uniqueIndex:idx_vcf_analysis_key_val,priority:1" json:"analysis_id"`
	Analysis         VideoContentAnalysis `gorm:"foreignKey:AnalysisID;constraint:OnDelete:CASCADE;" json:"-"`
	VideoID          uint                 `gorm:"not null;index:idx_vcf_video" json:"video_id"`
	FacetKey         string               `gorm:"size:32;not null;uniqueIndex:idx_vcf_analysis_key_val,priority:2;index:idx_vcf_key_norm,priority:1" json:"facet_key"` // genre|setting|mood|subject_traits|visual_style|content_highlight
	Value            string               `gorm:"size:128;not null" json:"value"`
	NormalizedValue  string               `gorm:"size:128;not null;uniqueIndex:idx_vcf_analysis_key_val,priority:3;index:idx_vcf_key_norm,priority:2" json:"normalized_value"`
	Confidence       string               `gorm:"size:16;not null;default:''" json:"confidence"` // high|medium
	EvidenceSeqsJSON string               `gorm:"type:text;not null;default:'[]'" json:"-"`      // []int 指向 VideoTimelineEvent.EventSeq
}

func (VideoContentFacet) TableName() string { return "video_content_facets" }
