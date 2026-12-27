package services

import (
	"context"
	"errors"
	"time"
)

// 发布态内容分析的新鲜度四态枚举（01-pipeline-and-data.md §4.4）。
const (
	AnalysisFreshnessFresh             = "fresh"
	AnalysisFreshnessStaleSubtitle     = "stale_subtitle"
	AnalysisFreshnessStaleSource       = "stale_source"
	AnalysisFreshnessSourceUnavailable = "source_unavailable"
)

// 跨服务冻结哨兵错误（01 §5.1/§5.2 与 02 §5.1）。
var (
	ErrContentAnalysisNotFound      = errors.New("content_analysis_not_found")
	ErrContentAnalysisDisabled      = errors.New("content_analysis_disabled")
	ErrContentAnalysisUnavailable   = errors.New("content_analysis_unavailable")
	ErrContentAnalysisConfigChanged = errors.New("content_analysis_config_changed")
	ErrContentAnalysisSourceChanged = errors.New("content_analysis_source_changed")
	ErrContentAnalysisRequestUsed   = errors.New("content_analysis_request_used")
	ErrContentAnalysisBusy          = errors.New("content_analysis_busy")
	ErrContentAnalysisOutputInvalid = errors.New("content_analysis_output_invalid")
	ErrContentAnalysisTimeout       = errors.New("content_analysis_timeout")
	ErrContentAnalysisConflict      = errors.New("content_analysis_conflict")

	ErrChapterAnalysisUnavailable = errors.New("chapter_analysis_unavailable")
	ErrChapterAnalysisStale       = errors.New("chapter_analysis_stale")
	ErrChapterInputUnavailable    = errors.New("chapter_input_unavailable")

	ErrVideoQADisabled       = errors.New("video_qa_disabled")
	ErrVideoQAUnavailable    = errors.New("video_qa_unavailable")
	ErrVideoQARequestUsed    = errors.New("video_qa_request_used")
	ErrVideoQASessionExpired = errors.New("video_qa_session_expired")
	ErrVideoQAInvalid        = errors.New("video_qa_invalid")
	ErrVideoQAZoomInvalid    = errors.New("video_qa_zoom_invalid")
)

// ContentAnalysisReader 是内容分析只读消费契约（由 ContentAnalysisService 实现，
// 供 ChapterService、VideoQAService、AITaggingService、SemanticIndexService 消费）。
type ContentAnalysisReader interface {
	GetAnalysis(ctx context.Context, videoID uint) (*VideoContentAnalysisView, error)
	QueryTimelineEvents(ctx context.Context, query TimelineEventQuery) ([]TimelineEventView, error)
}

// VideoVisualZoomProvider 是独立局部视觉补帧与看图复查契约（由 ContentAnalysisService
// 组合 TextAIService 实现，供 VideoQAService 与 AITaggingService 共用）。
type VideoVisualZoomProvider interface {
	VisionStatus(ctx context.Context) (*VisionRouteStatus, error)
	ValidateVisionGrant(ctx context.Context, purpose, revision string) error
	ExtractZoomFrames(ctx context.Context, req VisualZoomExtractRequest) ([]ZoomFrame, error)
	CompleteZoomVision(ctx context.Context, req VisualZoomVisionRequest) (string, error)
}

type ContentAnalysisPreparation struct {
	VideoID              uint   `json:"video_id"`
	Title                string `json:"title"`
	DurationMS           int64  `json:"duration_ms"`
	SourceVersion        string `json:"source_version"`
	SubtitleFingerprint  string `json:"subtitle_fingerprint"`
	AnalysisMode         string `json:"analysis_mode"` // visual_only | audiovisual_hybrid
	QualityTier          string `json:"quality_tier"`  // economy | balanced | detailed
	OutputLanguage       string `json:"output_language"`
	VisionProvider       string `json:"vision_provider"`
	VisionModel          string `json:"vision_model"`
	TextProvider         string `json:"text_provider"`
	TextModel            string `json:"text_model"`
	PurposeRevision      string `json:"purpose_revision"`
	EstimatedFrames      int    `json:"estimated_frames"`
	EstimatedSheets      int    `json:"estimated_sheets"`
	EstimatedMapRequests int    `json:"estimated_map_requests"`
	EstimatedReduceCalls int    `json:"estimated_reduce_calls"`
	SubtitleChars        int    `json:"subtitle_chars"`
	EstimatedInputTokens int    `json:"estimated_input_tokens"`
	ReusableExisting     bool   `json:"reusable_existing"`
	ReusableAnalysisID   uint   `json:"reusable_analysis_id,omitempty"`
}

type VideoContentAnalysisView struct {
	ID                  uint                 `json:"id"`
	VideoID             uint                 `json:"video_id"`
	Revision            uint64               `json:"revision"`
	Freshness           string               `json:"freshness"` // fresh | stale_subtitle | stale_source | source_unavailable
	SourceVersion       string               `json:"source_version"`
	SubtitleFingerprint string               `json:"subtitle_fingerprint"`
	AnalysisFingerprint string               `json:"analysis_fingerprint"`
	DurationMS          int64                `json:"duration_ms"`
	AnalysisMode        string               `json:"analysis_mode"`
	QualityTier         string               `json:"quality_tier"`
	PipelineVersion     string               `json:"pipeline_version"`
	VisionModel         string               `json:"vision_model"`
	TextModel           string               `json:"text_model"`
	OneLineSummary      string               `json:"one_line_summary"`
	FullSummary         string               `json:"full_summary"`
	KeyTakeaways        []string             `json:"key_takeaways"`
	Events              []TimelineEventView  `json:"events"`
	Highlights          []TimelineEventView  `json:"highlights"`
	ChapterSeeds        []ContentChapterSeed `json:"chapter_seeds"`
	Facets              []ContentFacetView   `json:"facets"`
	TagEvidence         []ContentTagEvidence `json:"tag_evidence"`
	IsPartial           bool                 `json:"is_partial"`
	CoverageRatio       float64              `json:"coverage_ratio"`
	MissingRanges       []TimeIntervalMS     `json:"missing_ranges"`
	Warnings            []string             `json:"warnings"`
	AnalyzedAt          time.Time            `json:"analyzed_at" ts_type:"string"`
}

type TimelineEventView struct {
	EventSeq            int      `json:"event_seq"`
	StartMS             int64    `json:"start_ms"`
	EndMS               int64    `json:"end_ms"`
	RepresentativeMS    int64    `json:"representative_ms"`
	Title               string   `json:"title"`
	Description         string   `json:"description"`
	VisualFacts         []string `json:"visual_facts"`
	OCRTexts            []string `json:"ocr_texts"`
	AudioCues           []string `json:"audio_cues"`
	SceneSetting        string   `json:"scene_setting"`
	Mood                string   `json:"mood"`
	Importance          int      `json:"importance"`
	IsHighlight         bool     `json:"is_highlight"`
	HighlightReason     string   `json:"highlight_reason"`
	ChapterBoundaryHint bool     `json:"chapter_boundary_hint"`
	ZoomRefined         bool     `json:"zoom_refined"`
}

type TimelineEventQuery struct {
	VideoID        uint   `json:"video_id"`
	StartMS        *int64 `json:"start_ms,omitempty"`
	EndMS          *int64 `json:"end_ms,omitempty"`
	HighlightsOnly bool   `json:"highlights_only,omitempty"`
	Keyword        string `json:"keyword,omitempty"`
	Limit          int    `json:"limit,omitempty"`
}

type ContentChapterSeed struct {
	Title     string `json:"title"`
	Summary   string `json:"summary"`
	StartMS   int64  `json:"start_ms"`
	EndMS     int64  `json:"end_ms"`
	EventSeqs []int  `json:"event_seqs"`
}

type ContentFacetView struct {
	FacetKey        string `json:"facet_key"` // genre|setting|mood|subject_traits|visual_style|content_highlight
	Value           string `json:"value"`
	NormalizedValue string `json:"normalized_value"`
	Confidence      string `json:"confidence"`
	EvidenceSeqs    []int  `json:"evidence_seqs"`
}

type ContentTagEvidence struct {
	Label        string `json:"label"`
	FacetKey     string `json:"facet_key"`
	Confidence   string `json:"confidence"`
	Reasoning    string `json:"reasoning"`
	EvidenceSeqs []int  `json:"evidence_seqs"`
}

type TimeIntervalMS struct {
	StartMS int64 `json:"start_ms"`
	EndMS   int64 `json:"end_ms"`
}

type VisionRouteStatus struct {
	Available bool   `json:"available"`
	Provider  string `json:"provider"` // 仅 scheme://host
	Model     string `json:"model"`
	Revision  string `json:"revision"` // 对应 AIPurposeVideoQAZoom 的当前 revision
	Reason    string `json:"reason,omitempty"`
}

type VisualZoomExtractRequest struct {
	VideoID       uint
	SourceVersion string
	Intervals     []TimeIntervalMS
	MaxFrames     int // VideoQA <= 4；AITagging 单轮 <= 6
	MaxWidth      int // 默认 768，硬上限 960
}

type ZoomFrame struct {
	Index    int    // 1-based 序号
	AtMS     int64  // 真实采样毫秒，仅内存态传递，绝不持久化
	MimeType string // "image/jpeg"
	JPEG     []byte // 高清帧字节（已印 mm:ss 角标），调用方用完即弃
}

type VisualZoomVisionRequest struct {
	Purpose     string
	Revision    string
	Instruction string
	TextPayload string
	Frames      []ZoomFrame
	TimeoutSec  int // 默认 60，硬上限 90
}

type ResolveAnalysisPointRequest struct {
	VideoID       uint   `json:"video_id"`
	AnalysisID    uint   `json:"analysis_id,omitempty"`
	StartMS       int64  `json:"start_ms"`
	SourceVersion string `json:"source_version"`
}

type ContentAnalysisQuitSnapshot struct {
	Running int      `json:"running"`
	Queued  int      `json:"queued"`
	Names   []string `json:"names"` // 最多 5 个标题，仅内存态，供 beforeClose 退出守卫读取
}
