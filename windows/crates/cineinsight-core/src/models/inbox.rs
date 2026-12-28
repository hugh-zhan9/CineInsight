use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::detail::AiTagCandidateItem;
use super::{
    de_bool_or_default, de_i32_or_default, de_i64_or_default, de_null_default, de_u64_or_default,
    format_file_size,
};

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct BackgroundTaskItem {
    pub id: String,
    pub key: String,
    pub name: String,
    pub status: String,
    pub progress: f64,
    pub processed: i32,
    pub total: i32,
    pub message: String,
    pub wait_reason: String,
    pub cancellable: bool,
    pub retryable: bool,
}

impl BackgroundTaskItem {
    pub fn display_name(key: &str) -> &str {
        match key {
            "technical" | "technical_backfill" => "技术信息探测",
            "phash" => "视频感知哈希",
            "image_phash" => "图片感知哈希",
            "local_metadata" => "本地元数据补全",
            "semantic" | "semantic_index" => "视频语义索引",
            "content_analysis" => "视频内容分析",
            "ai_tagging" => "AI 视频打标",
            "image_ai_tagging" => "AI 图片打标",
            "face" | "face_analysis" => "人脸识别分析",
            "scene_index" => "场景视觉索引",
            "subtitle" => "字幕识别与翻译",
            "enhancement" => "视频画质超分",
            "backup" => "数据库备份",
            other => other,
        }
    }

    pub fn is_running(&self) -> bool {
        matches!(
            self.status.to_ascii_lowercase().as_str(),
            "running" | "queued" | "waiting" | "active"
        )
    }

    pub fn status_label(&self) -> &str {
        match self.status.to_ascii_lowercase().as_str() {
            "running" | "active" => "运行中",
            "queued" => "排队中",
            "waiting" => "等待空闲",
            "completed" | "done" | "succeeded" => "已完成",
            "failed" | "error" => "失败",
            "cancelled" | "canceled" => "已取消",
            "idle" => "空闲",
            _ => self.status.as_str(),
        }
    }
}

impl<'de> Deserialize<'de> for BackgroundTaskItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            id: String,
            #[serde(default, deserialize_with = "de_null_default")]
            key: String,
            #[serde(default, deserialize_with = "de_null_default")]
            task_key: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            status: String,
            #[serde(default, deserialize_with = "de_null_default")]
            state: String,
            #[serde(default)]
            progress: Option<Value>,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            processed: i32,
            #[serde(default, deserialize_with = "de_i32_or_default")]
            total: i32,
            #[serde(default, deserialize_with = "de_null_default")]
            message: String,
            #[serde(default, deserialize_with = "de_null_default")]
            wait_reason: String,
            #[serde(default, deserialize_with = "de_null_default")]
            gate_reason: String,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            cancellable: bool,
            #[serde(default, deserialize_with = "de_bool_or_default")]
            retryable: bool,
            #[serde(default, deserialize_with = "de_null_default")]
            actions: Vec<String>,
        }
        let r = Raw::deserialize(deserializer)?;
        let key = if !r.key.is_empty() {
            r.key
        } else if !r.task_key.is_empty() {
            r.task_key
        } else {
            r.id.clone()
        };
        let id = if !r.id.is_empty() { r.id } else { key.clone() };
        let name = if !r.name.is_empty() {
            r.name
        } else if !r.title.is_empty() {
            r.title
        } else {
            Self::display_name(&key).to_string()
        };
        let status = if !r.status.is_empty() {
            r.status
        } else if !r.state.is_empty() {
            r.state
        } else {
            "idle".to_string()
        };

        let mut processed = r.processed;
        let mut total = r.total;
        let mut progress = 0.0;
        if let Some(p) = r.progress {
            match p {
                Value::Object(map) => {
                    processed = map.get("done").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                    total = map.get("total").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                    if total > 0 {
                        progress = (processed as f64 / total as f64).clamp(0.0, 1.0);
                    }
                }
                Value::Number(n) => {
                    progress = n.as_f64().unwrap_or(0.0).clamp(0.0, 1.0);
                }
                _ => {}
            }
        }
        let wait_reason = if !r.wait_reason.is_empty() {
            r.wait_reason
        } else {
            r.gate_reason
        };
        let cancellable = r.cancellable || r.actions.iter().any(|a| a == "cancel");
        let retryable = r.retryable
            || r.actions
                .iter()
                .any(|a| a == "run_now" || a == "retry");
        Ok(Self {
            id,
            key,
            name,
            status,
            progress,
            processed,
            total,
            message: r.message,
            wait_reason,
            cancellable,
            retryable,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct TasksResponse {
    pub active_count: usize,
    pub tasks: Vec<BackgroundTaskItem>,
}

impl<'de> Deserialize<'de> for TasksResponse {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Snapshot {
            #[serde(default, deserialize_with = "de_null_default")]
            items: Vec<BackgroundTaskItem>,
        }
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_null_default")]
            tasks: Vec<BackgroundTaskItem>,
            #[serde(default, deserialize_with = "de_null_default")]
            items: Vec<BackgroundTaskItem>,
            #[serde(default)]
            snapshot: Option<Snapshot>,
            #[serde(default)]
            active_count: Option<i64>,
        }
        let r = Raw::deserialize(deserializer)?;
        let tasks = if !r.tasks.is_empty() {
            r.tasks
        } else if !r.items.is_empty() {
            r.items
        } else if let Some(s) = r.snapshot {
            s.items
        } else {
            Vec::new()
        };
        let active_count = r
            .active_count
            .filter(|&c| c >= 0)
            .map(|c| c as usize)
            .unwrap_or_else(|| tasks.iter().filter(|t| t.is_running()).count());
        Ok(Self {
            active_count,
            tasks,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct InboxResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub pending_ai_tags: Vec<AiTagCandidateItem>,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub pending_total: i64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct TrashItem {
    pub id: u64,
    pub kind: String,
    pub title: String,
    pub path: String,
    pub size: i64,
    pub deleted_at: String,
}

impl<'de> Deserialize<'de> for TrashItem {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            #[serde(default, deserialize_with = "de_u64_or_default")]
            id: u64,
            #[serde(default, deserialize_with = "de_null_default")]
            kind: String,
            #[serde(default, deserialize_with = "de_null_default")]
            title: String,
            #[serde(default, deserialize_with = "de_null_default")]
            name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            video_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            image_name: String,
            #[serde(default, deserialize_with = "de_null_default")]
            path: String,
            #[serde(default, deserialize_with = "de_null_default")]
            original_path: String,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            size: i64,
            #[serde(default, deserialize_with = "de_i64_or_default")]
            file_size: i64,
            #[serde(default, deserialize_with = "de_null_default")]
            deleted_at: String,
            #[serde(default, deserialize_with = "de_null_default")]
            created_at: String,
        }
        let r = Raw::deserialize(deserializer)?;
        let title = [r.title, r.name, r.video_name, r.image_name]
            .into_iter()
            .find(|s| !s.is_empty())
            .unwrap_or_default();
        Ok(Self {
            id: r.id,
            kind: if r.kind.is_empty() {
                "video".to_string()
            } else {
                r.kind
            },
            title,
            path: if !r.path.is_empty() {
                r.path
            } else {
                r.original_path
            },
            size: if r.size > 0 { r.size } else { r.file_size },
            deleted_at: if !r.deleted_at.is_empty() {
                r.deleted_at
            } else {
                r.created_at
            },
        })
    }
}

impl TrashItem {
    pub fn formatted_size(&self) -> String {
        format_file_size(self.size)
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrashResponse {
    #[serde(default, deserialize_with = "de_null_default")]
    pub items: Vec<TrashItem>,
    #[serde(default, deserialize_with = "de_i64_or_default")]
    pub total: i64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrashRestoreResponse {
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub succeeded: i32,
    #[serde(default, deserialize_with = "de_i32_or_default")]
    pub failed: i32,
}
