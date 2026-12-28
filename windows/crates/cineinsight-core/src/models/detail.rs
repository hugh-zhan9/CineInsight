use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::settings::AiRoutingStatus;
use super::{
    de_bool_or_default, de_f64_or_default, de_i32_or_default, de_i64_or_default, de_null_default,
    de_u64_or_default, format_duration_ms, MediaTag, NamedRef, VideoCard,
};

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoBookmark {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub note: String,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub start_ms: i64,
    #[serde(default)]
    pub end_ms: Option<i64>,
    #[serde(default = "default_bookmark_color", deserialize_with = "de_null_default")]
    pub color: String,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub revision: u64,
}

fn default_bookmark_color() -> String {
    "#E5A93C".to_string()
}

impl VideoBookmark {
    pub fn start_seconds(&self) -> f64 {
        (self.start_ms as f64) / 1000.0
    }

    pub fn formatted_time(&self) -> String {
        format_duration_ms(self.start_ms)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SaveBookmarkRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub id: Option<u64>,
    pub title: String,
    pub note: String,
    pub start_ms: i64,
    pub source_token: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TimelineEventView {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub event_seq: i32,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub start_ms: i64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub end_ms: i64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub representative_ms: i64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub description: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub scene_setting: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub mood: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub importance: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub is_highlight: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub highlight_reason: String,
}

impl TimelineEventView {
    pub fn frame_ms(&self) -> i64 {
        if self.representative_ms > 0 {
            self.representative_ms
        } else {
            self.start_ms
        }
    }

    pub fn jump_seconds(&self) -> f64 {
        (self.start_ms.max(0) as f64) / 1000.0
    }

    pub fn formatted_start(&self) -> String {
        format_duration_ms(self.start_ms)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ContentFacetView {
    #[serde(default, deserialize_with = "de_null_default")]
    pub facet_key: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub value: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub confidence: String,
}

impl ContentFacetView {
    pub fn key_display_name(&self) -> &str {
        match self.facet_key.as_str() {
            "genre" => "题材",
            "setting" => "场景",
            "mood" => "氛围",
            "subject_traits" => "人物",
            "visual_style" => "影像",
            "content_highlight" => "看点",
            other => other,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct VideoContentAnalysisView {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub revision: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub freshness: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub analysis_mode: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub quality_tier: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub vision_model: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub text_model: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub one_line_summary: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub full_summary: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub key_takeaways: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub events: Vec<TimelineEventView>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub highlights: Vec<TimelineEventView>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub chapter_seeds: Vec<Value>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub facets: Vec<ContentFacetView>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tag_evidence: Vec<Value>,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub is_partial: bool,
    #[serde(default = "default_one_f64", deserialize_with = "de_f64_or_default")]
    pub coverage_ratio: f64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub missing_ranges: Vec<Value>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub warnings: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub analyzed_at: String,
}

fn default_one_f64() -> f64 {
    1.0
}

impl VideoContentAnalysisView {
    pub fn has_content(&self) -> bool {
        !self.one_line_summary.is_empty()
            || !self.full_summary.is_empty()
            || !self.highlights.is_empty()
            || !self.events.is_empty()
            || !self.facets.is_empty()
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ContentAnalysisJob {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub status: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub phase: String,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub revision: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub quality_tier: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub total_windows: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub completed_windows: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub failed_windows: i32,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub allow_partial: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub error_code: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub error_message: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub updated_at: String,
}

impl ContentAnalysisJob {
    pub fn is_active(&self) -> bool {
        self.status == "queued" || self.status == "running"
    }

    pub fn is_resumable(&self) -> bool {
        self.status == "failed" || self.status == "interrupted"
    }

    pub fn progress_ratio(&self) -> f64 {
        if self.total_windows <= 0 {
            0.0
        } else {
            (self.completed_windows as f64 / self.total_windows as f64).clamp(0.0, 1.0)
        }
    }

    pub fn phase_label(&self) -> &'static str {
        match self.phase.as_str() {
            "planning" => "规划分析窗口",
            "extracting" => "提取关键画面",
            "mapping" => "多模态视觉理解",
            "zooming" => "重点细节精读",
            "reducing" => "汇总观影导览",
            "committing" => "写入分析结果",
            _ if self.status == "queued" => "排队等待开始",
            _ => "处理中",
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct VideoContentAnalysisPayload {
    #[serde(default)]
    pub routing: Option<AiRoutingStatus>,
    #[serde(default)]
    pub analysis: Option<VideoContentAnalysisView>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub jobs: Vec<ContentAnalysisJob>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ContentAnalysisActionResponse {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub job_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub status: String,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub revision: u64,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub changed: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AiTagCandidateItem {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub id: u64,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub suggested_name: String,
    #[serde(default)]
    pub matched_tag_id: Option<u64>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub candidate_kind: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub suggested_namespace: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub confidence: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub reasoning: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub video_title: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub thumb_path: String,
}

impl AiTagCandidateItem {
    pub fn is_new_tag(&self) -> bool {
        self.matched_tag_id.unwrap_or(0) == 0
    }

    pub fn display_label(&self) -> String {
        let ns = self.suggested_namespace.trim();
        let name = self.suggested_name.trim();
        if ns.is_empty() {
            name.to_string()
        } else {
            format!("{ns} · {name}")
        }
    }

    pub fn effective_thumb_path(&self) -> String {
        if !self.thumb_path.is_empty() {
            self.thumb_path.clone()
        } else {
            format!("/api/ios/v1/thumb/video/{}", self.video_id)
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoAiTagMutationResponse {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub approved: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tags: Vec<MediaTag>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub ai_tag_candidates: Vec<AiTagCandidateItem>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct VideoDetailResponse {
    pub video: VideoCard,
    #[serde(default, deserialize_with = "de_null_default")]
    pub description: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub directory: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub source_version: String,
    #[serde(default)]
    pub streams: Option<Value>,
    #[serde(default)]
    pub technical_metadata: Option<Value>,
    #[serde(default)]
    pub external_subtitle: Option<Value>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub people: Vec<NamedRef>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub collections: Vec<NamedRef>,
    #[serde(default)]
    pub version_group: Option<Value>,
    #[serde(default)]
    pub chapters: Option<Value>,
    #[serde(default)]
    pub content_analysis: Option<VideoContentAnalysisView>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub ai_tag_candidates: Vec<AiTagCandidateItem>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub bookmarks: Vec<VideoBookmark>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub diary: Vec<Value>,
    #[serde(default)]
    pub recommendations: Option<Value>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub similar: Vec<VideoCard>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoLocalInfo {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub path: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub directory: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub exists: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct SubtitleCue {
    pub index: i32,
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

impl SubtitleCue {
    pub fn start_seconds(&self) -> f64 {
        (self.start_ms.max(0) as f64) / 1000.0
    }

    pub fn end_seconds(&self) -> f64 {
        (self.end_ms.max(0) as f64) / 1000.0
    }
}

impl<'de> Deserialize<'de> for SubtitleCue {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_i32_or_default")]
            index: i32,
            #[serde(default)]
            start_ms: Option<i64>,
            #[serde(default)]
            end_ms: Option<i64>,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            start: f64,
            #[serde(default, deserialize_with = "de_f64_or_default")]
            end: f64,
            #[serde(default, deserialize_with = "de_null_default")]
            text: String,
        }
        let r = Raw::deserialize(deserializer)?;
        let start_ms = r
            .start_ms
            .unwrap_or_else(|| (r.start.max(0.0) * 1000.0).round() as i64);
        let end_ms = r
            .end_ms
            .unwrap_or_else(|| (r.end.max(0.0) * 1000.0).round() as i64);
        Ok(Self {
            index: r.index,
            start_ms,
            end_ms,
            text: r.text,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SubtitleJsonResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub status: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub cues: Vec<SubtitleCue>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub subtitle_token: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub subtitle_fingerprint: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SubtitleGenerationStatus {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_subtitle: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub queue_status: String,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub task_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub last_job_status: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub last_job_msg: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub supported: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub engine_ready: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub srt_path: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoQaPreparation {
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub title: String,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub duration_ms: i64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub source_version: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub can_ask: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub unavailable_reason: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub context_mode: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub has_saved_analysis: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub analysis_stale: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub analysis_fingerprint: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub subtitle_fingerprint: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub event_count: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub subtitle_segment_count: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub provider: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub model: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub provider_revision: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub vision_zoom_available: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub vision_model: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub vision_revision: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoQaCitation {
    #[serde(default, deserialize_with = "de_null_default")]
    pub ref_type: String,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub ref_id: u64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub start_ms: i64,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub end_ms: i64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub label: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub clamped: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub frame_url: String,
}

impl VideoQaCitation {
    pub fn formatted_start(&self) -> String {
        format_duration_ms(self.start_ms)
    }

    pub fn jump_seconds(&self) -> f64 {
        (self.start_ms.max(0) as f64) / 1000.0
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoQaToolStep {
    #[serde(default, deserialize_with = "de_null_default")]
    pub tool: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub summary: String,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub count: i32,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub duration_ms: i64,
}

impl VideoQaToolStep {
    pub fn chip_label(&self) -> String {
        match self.tool.as_str() {
            "search_subtitles" if self.count > 0 => format!("检索字幕 {} 条", self.count),
            "search_subtitles" => "检索字幕".to_string(),
            "list_timeline_events" if self.count > 0 => format!("时间线 {} 幕", self.count),
            "list_timeline_events" => "时间线".to_string(),
            "inspect_video_frames" if self.count > 0 => format!("抽检画面 {} 帧", self.count),
            "inspect_video_frames" => "抽检画面".to_string(),
            "get_video_overview" => "影片概览".to_string(),
            _ if !self.summary.is_empty() => self.summary.clone(),
            _ => self.tool.clone(),
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct VideoQaAnswer {
    #[serde(default, deserialize_with = "de_null_default")]
    pub request_id: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub session_id: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub turn_id: String,
    #[serde(default, deserialize_with = "de_u64_or_default")]
    pub video_id: u64,
    #[serde(default, deserialize_with = "de_null_default")]
    pub source_version: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub answer: String,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub grounded: bool,
    #[serde(default, deserialize_with = "de_null_default")]
    pub citations: Vec<VideoQaCitation>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub tool_steps: Vec<VideoQaToolStep>,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub needs_visual_zoom: bool,
    #[serde(default, deserialize_with = "de_bool_or_default")]
    pub used_visual_zoom: bool,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub visual_frames_sent: i32,
    #[serde(default, deserialize_with = "de_null_default")]
    pub model: String,
    #[serde(default, deserialize_with = "de_null_default")]
    pub notices: Vec<String>,
    #[serde(default, deserialize_with = "de_null_default")]
    pub created_at: String,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct PatchVideoRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub display_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub original_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub year: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clear_year: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub personal_rating: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clear_rating: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub favorite: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub liked: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub watched: Option<bool>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct PatchImageRequest {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub favorite: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub liked: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub personal_rating: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clear_rating: Option<bool>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct SimilarVideosResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub videos: Vec<VideoCard>,
}
