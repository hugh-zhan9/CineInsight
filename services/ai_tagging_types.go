package services

import (
	"context"
	"video-master/models"
)

type AITaggingReviewItem struct {
	ID                   uint          `json:"id"`
	VideoID              uint          `json:"video_id"`
	Video                *models.Video `json:"video,omitempty"`
	VideoDeleted         bool          `json:"video_deleted"`
	SuggestedName        string        `json:"suggested_name"`
	NormalizedName       string        `json:"normalized_name"`
	MatchedTagID         *uint         `json:"matched_tag_id,omitempty"`
	MatchedTag           *models.Tag   `json:"matched_tag,omitempty"`
	CandidateKind        string        `json:"candidate_kind"`
	SuggestedNamespace   string        `json:"suggested_namespace,omitempty"`
	EvidenceTimestampsMS []int64       `json:"evidence_timestamps_ms,omitempty"`
	AnalysisReused       bool          `json:"analysis_reused,omitempty"`
	Confidence           string        `json:"confidence"`
	Reasoning            string        `json:"reasoning"`
	SourceSummary        string        `json:"source_summary"`
	Status               string        `json:"status"`
	CreatedAt            string        `json:"created_at"`
	UpdatedAt            string        `json:"updated_at"`
}

// AITagCandidatePage 是审阅工作台的一页候选。NextID 只在这一页满员时给出，
// 与 PersonImagePage.NextImageID 同一套游标约定。
type AITagCandidatePage struct {
	Items  []AITaggingReviewItem `json:"items"`
	NextID uint                  `json:"next_id"`
}

type AITaggingStatusSummary struct {
	ConfigAvailable  bool  `json:"config_available"`
	Pending          int64 `json:"pending"`
	SameSourceUnread int64 `json:"same_source_unread"`
	Processing       int64 `json:"processing"`
	Completed        int64 `json:"completed"`
	Skipped          int64 `json:"skipped"`
	Failed           int64 `json:"failed"`
}

type AITagSuggestion struct {
	Label                string  `json:"label"`
	Confidence           string  `json:"confidence"`
	MatchType            string  `json:"match_type"`
	MatchedExistingName  string  `json:"matched_existing_name"`
	FacetKey             string  `json:"facet_key,omitempty"`
	SuggestedNamespace   string  `json:"suggested_namespace,omitempty"`
	EvidenceSeqs         []int   `json:"evidence_seqs,omitempty"`
	EvidenceTimestampsMS []int64 `json:"evidence_timestamps_ms,omitempty"`
	Reasoning            string  `json:"reasoning"`
}

type AITaggingRequest struct {
	Video          models.Video
	ExistingTags   []models.Tag
	Evidence       AITaggingEvidence
	SuggestNewTags bool
	OutputLanguage string
	BatchIndex     int
	BatchCount     int
	TotalFrames    int
}

type AITagZoomInterval struct {
	StartMS int64  `json:"start_ms"`
	EndMS   int64  `json:"end_ms"`
	Reason  string `json:"reason,omitempty"`
}

type AITagAgentDecision struct {
	Action              string              `json:"action"`
	RequestedFrameCount int                 `json:"requested_frame_count"`
	TargetIntervals     []AITagZoomInterval `json:"target_intervals,omitempty"`
	Reasoning           string              `json:"reasoning"`
}

type AITagAgentObservation struct {
	Tool           string `json:"tool"`
	Status         string `json:"status"`
	Code           string `json:"code"`
	RequestedCount int    `json:"requested_count,omitempty"`
	ActualCount    int    `json:"actual_count,omitempty"`
}

type AITagAgentDecisionRequest struct {
	Video                models.Video
	ExistingTags         []models.Tag
	Evidence             AITaggingEvidence
	Observations         []AITagAgentObservation
	Round                int
	MaxRounds            int
	RemainingExtraFrames int
	TranscriptUsed       bool
	SameSourceUsed       bool
}

// AITaggingStatefulSessionClient optionally carries evidence turns into AnalyzeTags.
type AITaggingStatefulSessionClient interface {
	StartTaggingSession(req AITaggingSessionStartRequest) AITaggingStatefulSession
}

type AITaggingSessionStartRequest struct {
	Video                models.Video
	ExistingTags         []models.Tag
	Evidence             AITaggingEvidence
	MaxRounds            int
	RemainingExtraFrames int
	SuggestNewTags       bool
	OutputLanguage       string
}

type AITaggingToolResult struct {
	Observation          AITagAgentObservation
	NewFrames            []AITaggingFrame
	SubtitleText         string
	SameSource           string
	Warnings             []string
	RemainingExtraFrames int
	TranscriptUsed       bool
	SameSourceUsed       bool
	Round                int
	MaxRounds            int
}

type AITaggingStatefulSession interface {
	DecideNextAction(ctx context.Context, req AITagAgentDecisionRequest) (AITagAgentDecision, error)
	RecordToolResult(result AITaggingToolResult)
	Close()
}

type TemporaryTranscriptEvidence struct {
	Text         string
	DetectedLang string
	Engine       string
}

type TemporaryTranscriptProvider interface {
	GenerateTemporaryTranscript(ctx context.Context, video models.Video, charLimit int) (TemporaryTranscriptEvidence, error)
}

type AISameSourceCandidate struct {
	Video              models.Video
	LocalScore         int
	ReferenceFrames    []AITaggingFrame
	CandidateFrames    []AITaggingFrame
	ContentFingerprint string
}

type AISameSourceComparisonRequest struct {
	Video     models.Video
	Candidate models.Video
	Left      []AITaggingFrame
	Right     []AITaggingFrame
}

type AISameSourceComparison struct {
	SameSource bool   `json:"same_source"`
	Confidence string `json:"confidence"`
	Reasoning  string `json:"reasoning"`
}

type AISameSourceEvidence struct {
	Relations []VideoSameSourceReviewItem
	Summary   string
}

type AISameSourceProvider interface {
	FindSameSource(ctx context.Context, video models.Video, client AITaggingAIClient) (AISameSourceEvidence, error)
}

type VideoSameSourceReviewItem struct {
	ID            uint          `json:"id"`
	VideoAID      uint          `json:"video_a_id"`
	VideoA        *models.Video `json:"video_a,omitempty"`
	VideoADeleted bool          `json:"video_a_deleted"`
	VideoBID      uint          `json:"video_b_id"`
	VideoB        *models.Video `json:"video_b,omitempty"`
	VideoBDeleted bool          `json:"video_b_deleted"`
	Status        string        `json:"status"`
	Confidence    string        `json:"confidence"`
	Reasoning     string        `json:"reasoning"`
	IsUnread      bool          `json:"is_unread"`
	CreatedAt     string        `json:"created_at"`
	UpdatedAt     string        `json:"updated_at"`
}

type AITagLibraryInput struct {
	ID             uint   `json:"id"`
	Namespace      string `json:"namespace"`
	Name           string `json:"name"`
	Color          string `json:"color"`
	ReviewRequired bool   `json:"review_required"`
	IsActive       bool   `json:"is_active"`
}

// AITagBatchItemResult 是批量批准中一条候选的结果。
type AITagBatchItemResult struct {
	ID uint `json:"id"`
	OK bool `json:"ok"`
	// Superseded 表示该候选已失效（同标签候选已批准、已手动添加、标签变化或重新分析等，原因见 Message），不算失败。
	Superseded bool                 `json:"superseded,omitempty"`
	Message    string               `json:"message,omitempty"`
	Item       *AITaggingReviewItem `json:"item,omitempty"`
}

// AITagBatchResult 是 ApproveAITagCandidates* 的逐项结果（D-PC29）。
// 与批准单条的事务语义一致：某一条失败不影响其余，前端据 Results 局部更新。
type AITagBatchResult struct {
	Requested int `json:"requested"`
	Succeeded int `json:"succeeded"`
	Failed    int `json:"failed"`
	// Superseded 是已失效候选的条数（原因各异，见逐项 Message），与 Failed 互斥。
	Superseded int                    `json:"superseded"`
	Results    []AITagBatchItemResult `json:"results"`
}

// AITagCandidateFilter 是「批准筛选结果」的服务端筛选条件：TagID 必填，Confidence
// 可省略，两项都是与列表查询一致的精确匹配。
type AITagCandidateFilter struct {
	TagID      uint   `json:"tag_id"`
	Confidence string `json:"confidence,omitempty"`
}
