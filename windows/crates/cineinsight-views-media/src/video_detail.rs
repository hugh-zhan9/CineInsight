use std::fmt;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use cineinsight_core::models::{
    ContentAnalysisActionResponse, ContentAnalysisJob, MediaTag, PatchVideoRequest,
    SaveBookmarkRequest, TimelineEventView, VideoAiTagMutationResponse, VideoBookmark, VideoCard,
    VideoContentAnalysisPayload, VideoContentAnalysisView, VideoDetailResponse, VideoQaAnswer,
    VideoQaPreparation,
};
use cineinsight_core::{ApiClient, ApiError};
use cineinsight_ui::components::{
    empty_state, horizontal_rail, modal_overlay, rail_scroll_left, rail_scroll_right,
    remote_image_box, section_header, tag_chip, trash_confirm_dialog, video_poster_card,
    video_tag_editor_sheet, EmptyStateAction, EmptyStateProps, HorizontalRailProps,
    RemoteImageProps, SectionHeaderAction, TrashDialogProps, VideoCardCallbacks,
    VideoTagEditorCallbacks, VideoTagEditorProps, RAIL_SCROLL_STEP,
};
use cineinsight_ui::formatting::format_duration;
use cineinsight_ui::icons::{icon, Icon};
use cineinsight_ui::intent::{AppIntent, PlayerLaunchRequest, ToastLevel};
use cineinsight_ui::theme::{
    canvas_container, card_bottom_scrim, card_container, coral_cta_button, danger_button,
    elevated_container, font_bold, font_medium, font_semibold, hero_bottom_gradient,
    hero_leading_gradient, meta_badge_container, modal_container, pill_button, progress_bar_style,
    scrollable_style, text_input_style, with_alpha, CinemaPalette, CAPTION_SIZE, CARD_TITLE_SIZE,
    DETAIL_TITLE_SIZE, METADATA_SIZE, RADIUS_LG, RADIUS_MD, RADIUS_PILL, RADIUS_SM,
    SECTION_TITLE_SIZE, SHEET_TITLE_SIZE,
};
use iced::border::Border;
use iced::task;
use iced::widget::{
    button, column, container, image, pick_list, progress_bar, row, scrollable, space, stack, text,
    text_input, Id,
};
use iced::{Alignment, Background, Color, ContentFit, Element, Length, Padding, Subscription, Task};
use serde_json::json;

use crate::image_store::{
    error_to_intents, media_tag_to_chip_props, video_card_to_props, ImageStore,
};
use crate::library::{starveil_menu_style, starveil_pick_list_style};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub enum AnalysisQualityTier {
    Economy,
    #[default]
    Balanced,
    Detailed,
}

impl AnalysisQualityTier {
    pub const ALL: &'static [AnalysisQualityTier] = &[
        AnalysisQualityTier::Economy,
        AnalysisQualityTier::Balanced,
        AnalysisQualityTier::Detailed,
    ];

    pub fn api_value(self) -> &'static str {
        match self {
            Self::Economy => "economy",
            Self::Balanced => "balanced",
            Self::Detailed => "detailed",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Economy => "省流模式",
            Self::Balanced => "均衡模式",
            Self::Detailed => "精细模式",
        }
    }
}

impl fmt::Display for AnalysisQualityTier {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.label())
    }
}

/// Computes the next personal rating on the 0..=10 scale when clicking star `star_index` (1..=5).
/// Clicking a star sets `full = 2 * star`; clicking the already-full star toggles to `half = 2 * star - 1`.
pub fn next_half_step_rating(current: f64, star_index: u8) -> f64 {
    let clamped = star_index.clamp(1, 5);
    let full = (clamped as f64) * 2.0;
    let half = full - 1.0;
    if (current - full).abs() < 0.01 {
        half
    } else {
        full
    }
}

#[derive(Debug, Clone)]
pub struct VideoQaTurnItem {
    pub id: String,
    pub question: String,
    pub answer: VideoQaAnswer,
}

#[derive(Debug, Clone)]
struct EditMetadataModal {
    title: String,
    original_title: String,
    year: String,
    description: String,
    is_saving: bool,
}

#[derive(Debug, Clone)]
struct AddBookmarkModal {
    title: String,
    seconds: String,
    note: String,
    is_saving: bool,
}

#[derive(Debug, Clone)]
pub enum VideoDetailMessage {
    Reload { silent: bool },
    DetailLoaded {
        session_seq: u64,
        result: Result<Box<VideoDetailResponse>, ApiError>,
    },
    AnalysisLoaded {
        session_seq: u64,
        result: Result<Box<VideoContentAnalysisPayload>, ApiError>,
    },
    QaPrepLoaded {
        session_seq: u64,
        result: Result<Box<VideoQaPreparation>, ApiError>,
    },
    PollActiveAnalysis,
    PlayAt { start_seconds: f64, force_embedded: bool },
    OpenExternal,
    RevealInExplorer,
    ToggleFavorite,
    FavoriteFinished {
        session_seq: u64,
        result: Result<bool, ApiError>,
    },
    ToggleWatched,
    WatchedFinished {
        session_seq: u64,
        result: Result<bool, ApiError>,
    },
    ClickStar(u8),
    ClearRating,
    RatingFinished {
        session_seq: u64,
        result: Result<f64, ApiError>,
    },

    // Tags & Pending AI Tags
    TapTag(u64),
    RemoveTag(u64),
    RemoveTagFinished {
        session_seq: u64,
        result: Result<u64, ApiError>,
    },
    OpenTagEditor,
    AllTagsLoaded(Result<Vec<MediaTag>, ApiError>),
    TagEditorNewNameChanged(String),
    TagEditorFilterChanged(String),
    TagEditorCreateAndAttach,
    TagEditorToggle { tag_id: u64, currently_assigned: bool },
    TagEditorMutated {
        session_seq: u64,
        result: Result<(Vec<MediaTag>, Option<MediaTag>), ApiError>,
    },
    CloseTagEditor,
    MutateAiTag {
        action: String,
        candidate_id: Option<u64>,
        busy_key: String,
    },
    AiTagMutated {
        session_seq: u64,
        result: Result<VideoAiTagMutationResponse, ApiError>,
    },

    // Content Analysis (Film Guide)
    SelectQualityTier(AnalysisQualityTier),
    StartAnalysis,
    ResumeAnalysis { job_id: u64, allow_partial: bool },
    CancelAnalysis { job_id: u64, revision: u64 },
    DeleteAnalysis,
    AnalysisActionFinished {
        session_seq: u64,
        toast: String,
        clear_cached: bool,
        result: Result<ContentAnalysisActionResponse, ApiError>,
    },
    ToggleTimeline,

    // Interactive Video QA
    EnableVideoQa,
    EnableVideoQaFinished {
        session_seq: u64,
        result: Result<(), ApiError>,
    },
    QaInputChanged(String),
    SubmitQa,
    CancelQa,
    ClearQa,
    QaAnswerFinished {
        session_seq: u64,
        request_id: String,
        question: String,
        result: Result<Box<VideoQaAnswer>, ApiError>,
    },

    // Bookmarks
    OpenAddBookmark,
    BookmarkTitleChanged(String),
    BookmarkSecondsChanged(String),
    BookmarkNoteChanged(String),
    SubmitBookmark,
    BookmarkSaved {
        session_seq: u64,
        result: Result<VideoBookmark, ApiError>,
    },
    CloseAddBookmark,
    DeleteBookmark { id: u64, revision: u64 },
    BookmarkDeleted {
        session_seq: u64,
        result: Result<u64, ApiError>,
    },

    // Metadata Edit & Trash
    OpenEditMetadata,
    EditTitleChanged(String),
    EditOriginalTitleChanged(String),
    EditYearChanged(String),
    EditDescriptionChanged(String),
    SaveMetadata,
    MetadataSaved {
        session_seq: u64,
        result: Result<(), ApiError>,
    },
    CloseEditMetadata,
    OpenTrashConfirm,
    DismissTrashConfirm,
    ConfirmTrash { delete_file: bool },
    TrashFinished {
        session_seq: u64,
        result: Result<bool, ApiError>,
    },

    // Similar rail & images
    SimilarRailScrollLeft,
    SimilarRailScrollRight,
    SimilarHover(Option<u64>),
    OpenSimilarDetail(u64),
    PlaySimilar(u64),
    ImageLoaded(String, Option<image::Handle>),
}

pub struct VideoDetailState {
    pub video_id: u64,
    session_seq: u64,
    pub detail: Option<VideoDetailResponse>,
    pub analysis_payload: Option<VideoContentAnalysisPayload>,
    pub is_loading: bool,
    pub error_message: Option<String>,

    pub selected_tier: AnalysisQualityTier,
    pub is_starting_analysis: bool,
    pub show_timeline: bool,
    pub ai_tag_busy_key: Option<String>,

    pub qa_prep: Option<VideoQaPreparation>,
    pub qa_turns: Vec<VideoQaTurnItem>,
    pub qa_session_id: String,
    pub qa_input: String,
    pub is_asking_qa: bool,
    pub is_enabling_qa: bool,
    pub qa_error: Option<String>,
    qa_active_request_id: Option<String>,
    qa_abort_handle: Option<task::Handle>,
    qa_req_counter: u64,

    pub draft_rating: f64,
    all_tags_cache: Vec<MediaTag>,
    tag_editor: Option<VideoTagEditorProps>,
    edit_metadata: Option<EditMetadataModal>,
    add_bookmark: Option<AddBookmarkModal>,
    show_trash_confirm: bool,
    trash_busy: bool,

    hovered_similar_id: Option<u64>,
    similar_rail_id: Id,
    images: ImageStore,
}

impl VideoDetailState {
    pub fn new(video_id: u64) -> Self {
        Self {
            video_id,
            session_seq: 0,
            detail: None,
            analysis_payload: None,
            is_loading: video_id > 0,
            error_message: None,
            selected_tier: AnalysisQualityTier::Balanced,
            is_starting_analysis: false,
            show_timeline: false,
            ai_tag_busy_key: None,
            qa_prep: None,
            qa_turns: Vec::new(),
            qa_session_id: String::new(),
            qa_input: String::new(),
            is_asking_qa: false,
            is_enabling_qa: false,
            qa_error: None,
            qa_active_request_id: None,
            qa_abort_handle: None,
            qa_req_counter: 0,
            draft_rating: 0.0,
            all_tags_cache: Vec::new(),
            tag_editor: None,
            edit_metadata: None,
            add_bookmark: None,
            show_trash_confirm: false,
            trash_busy: false,
            hovered_similar_id: None,
            similar_rail_id: Id::new("video_detail_similar_rail"),
            images: ImageStore::new(),
        }
    }

    fn reset_video_session_fields(&mut self) {
        self.detail = None;
        self.analysis_payload = None;
        self.error_message = None;
        self.is_starting_analysis = false;
        self.show_timeline = false;
        self.ai_tag_busy_key = None;
        self.qa_prep = None;
        self.qa_turns.clear();
        self.qa_session_id.clear();
        self.qa_input.clear();
        self.is_enabling_qa = false;
        self.qa_error = None;
        self.draft_rating = 0.0;
        self.tag_editor = None;
        self.edit_metadata = None;
        self.add_bookmark = None;
        self.show_trash_confirm = false;
        self.trash_busy = false;
        self.hovered_similar_id = None;
    }

    pub fn open_video(&mut self, video_id: u64, api: &ApiClient) -> Task<VideoDetailMessage> {
        let cancel_task = self.cancel_qa_local(api);
        self.session_seq = self.session_seq.wrapping_add(1);
        self.video_id = video_id;
        self.reset_video_session_fields();
        self.is_loading = video_id > 0;
        Task::batch([cancel_task, self.load_all(api, false)])
    }

    /// Closes the active detail session: aborts & cancels any in-flight Video QA request,
    /// invalidates all in-flight async responses via `session_seq`, and clears
    /// `analysis_payload` so 2-second polling (`has_active_job()`) stops immediately.
    pub fn close(&mut self, api: &ApiClient) -> Task<VideoDetailMessage> {
        let cancel_task = self.cancel_qa_local(api);
        self.session_seq = self.session_seq.wrapping_add(1);
        self.video_id = 0;
        self.is_loading = false;
        self.reset_video_session_fields();
        cancel_task
    }

    pub fn load_all(&mut self, api: &ApiClient, silent: bool) -> Task<VideoDetailMessage> {
        if self.video_id == 0 {
            self.is_loading = false;
            return Task::none();
        }
        if !silent {
            self.is_loading = true;
        }
        let id = self.video_id;
        let seq = self.session_seq;
        let api1 = api.clone();
        let api2 = api.clone();
        let api3 = api.clone();
        Task::batch([
            Task::perform(
                async move { api1.fetch_video_detail(id).await.map(Box::new) },
                move |result| VideoDetailMessage::DetailLoaded {
                    session_seq: seq,
                    result,
                },
            ),
            Task::perform(
                async move { api2.fetch_content_analysis(id).await.map(Box::new) },
                move |result| VideoDetailMessage::AnalysisLoaded {
                    session_seq: seq,
                    result,
                },
            ),
            Task::perform(
                async move { api3.fetch_video_qa_preparation(id).await.map(Box::new) },
                move |result| VideoDetailMessage::QaPrepLoaded {
                    session_seq: seq,
                    result,
                },
            ),
        ])
    }

    pub fn refresh_on_media_state(&mut self, api: &ApiClient) -> Task<VideoDetailMessage> {
        if self.video_id > 0 {
            self.load_all(api, true)
        } else {
            Task::none()
        }
    }

    pub fn clear_for_profile_switch(&mut self) {
        if let Some(h) = self.qa_abort_handle.take() {
            h.abort();
        }
        self.qa_active_request_id = None;
        self.is_asking_qa = false;
        self.session_seq = self.session_seq.wrapping_add(1);
        self.video_id = 0;
        self.is_loading = false;
        self.reset_video_session_fields();
        self.all_tags_cache.clear();
        self.images.clear();
    }

    pub fn active_analysis(&self) -> Option<&VideoContentAnalysisView> {
        self.analysis_payload
            .as_ref()
            .and_then(|p| p.analysis.as_ref())
            .or_else(|| {
                self.detail
                    .as_ref()
                    .and_then(|d| d.content_analysis.as_ref())
            })
    }

    pub fn latest_job(&self) -> Option<&ContentAnalysisJob> {
        self.analysis_payload.as_ref().and_then(|p| p.jobs.first())
    }

    pub fn has_active_job(&self) -> bool {
        self.latest_job().is_some_and(ContentAnalysisJob::is_active)
    }

    /// 2-second polling subscription while a Content Analysis job is `queued` or `running`.
    pub fn subscription(&self) -> Subscription<VideoDetailMessage> {
        if self.has_active_job() {
            iced::time::every(Duration::from_secs(2))
                .map(|_| VideoDetailMessage::PollActiveAnalysis)
        } else {
            Subscription::none()
        }
    }

    fn cancel_qa_local(&mut self, api: &ApiClient) -> Task<VideoDetailMessage> {
        if let Some(h) = self.qa_abort_handle.take() {
            h.abort();
        }
        self.is_asking_qa = false;
        let Some(req_id) = self.qa_active_request_id.take() else {
            return Task::none();
        };
        let vid = self.video_id;
        if vid == 0 {
            return Task::none();
        }
        let api = api.clone();
        Task::future(async move {
            let _ = api.cancel_video_qa(vid, &req_id).await;
        })
        .discard()
    }

    fn request_detail_images(&mut self, api: &ApiClient) -> Task<VideoDetailMessage> {
        let mut paths = Vec::new();
        if let Some(detail) = &self.detail {
            paths.push(detail.video.landscape_thumb_path());
            paths.push(detail.video.hd_frame_path());
            for person in &detail.people {
                paths.push(format!("/api/ios/v1/thumb/person/{}", person.id));
            }
            for sim in &detail.similar {
                paths.push(sim.landscape_thumb_path());
            }
        }
        if let Some(analysis) = self.active_analysis() {
            let vid = self.video_id;
            for hl in &analysis.highlights {
                paths.push(format!(
                    "/api/ios/v1/videos/{vid}/frame?ms={}&w=320",
                    hl.frame_ms().max(0)
                ));
            }
        }
        self.images
            .request_many(api, paths, VideoDetailMessage::ImageLoaded)
    }

    pub fn update(
        &mut self,
        msg: VideoDetailMessage,
        api: &ApiClient,
    ) -> (Task<VideoDetailMessage>, Vec<AppIntent>) {
        match msg {
            VideoDetailMessage::Reload { silent } => (self.load_all(api, silent), Vec::new()),
            VideoDetailMessage::DetailLoaded {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return (Task::none(), Vec::new());
                }
                self.is_loading = false;
                match result {
                    Ok(fetched) => {
                        let fetched = *fetched;
                        self.draft_rating = fetched.video.rating;
                        self.detail = Some(fetched);
                        self.error_message = None;
                        (self.request_detail_images(api), Vec::new())
                    }
                    Err(err) => {
                        self.error_message = Some(err.to_string());
                        (Task::none(), error_to_intents(&err))
                    }
                }
            }
            VideoDetailMessage::AnalysisLoaded {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return (Task::none(), Vec::new());
                }
                let was_active = self.has_active_job();
                if let Ok(payload) = result {
                    self.analysis_payload = Some(*payload);
                }
                let is_now_active = self.has_active_job();
                let mut tasks = vec![self.request_detail_images(api)];
                if was_active && !is_now_active {
                    let id = self.video_id;
                    let seq = self.session_seq;
                    let api1 = api.clone();
                    let api2 = api.clone();
                    tasks.push(Task::perform(
                        async move { api1.fetch_video_detail(id).await.map(Box::new) },
                        move |result| VideoDetailMessage::DetailLoaded {
                            session_seq: seq,
                            result,
                        },
                    ));
                    tasks.push(Task::perform(
                        async move { api2.fetch_video_qa_preparation(id).await.map(Box::new) },
                        move |result| VideoDetailMessage::QaPrepLoaded {
                            session_seq: seq,
                            result,
                        },
                    ));
                }
                (Task::batch(tasks), Vec::new())
            }
            VideoDetailMessage::QaPrepLoaded {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return (Task::none(), Vec::new());
                }
                if let Ok(prep) = result {
                    self.qa_prep = Some(*prep);
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::PollActiveAnalysis => {
                if self.video_id == 0 || !self.has_active_job() {
                    return (Task::none(), Vec::new());
                }
                let id = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.fetch_content_analysis(id).await.map(Box::new) },
                        move |result| VideoDetailMessage::AnalysisLoaded {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::PlayAt {
                start_seconds,
                force_embedded,
            } => {
                let Some(detail) = &self.detail else {
                    return (Task::none(), Vec::new());
                };
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: detail.video.id,
                        title: detail.video.effective_title(),
                        start_seconds: start_seconds.max(0.0),
                        duration: detail.video.duration,
                        source_version: detail.source_version.clone(),
                        force_embedded,
                    })],
                )
            }
            VideoDetailMessage::OpenExternal => {
                let Some(detail) = &self.detail else {
                    return (Task::none(), Vec::new());
                };
                (
                    Task::none(),
                    vec![AppIntent::OpenExternalPlayer {
                        video_id: detail.video.id,
                        start_seconds: detail
                            .video
                            .is_resumable()
                            .then_some(detail.video.watch_position),
                    }],
                )
            }
            VideoDetailMessage::RevealInExplorer => (
                Task::none(),
                vec![AppIntent::RevealInExplorer(self.video_id)],
            ),
            VideoDetailMessage::ToggleFavorite => {
                let Some(detail) = self.detail.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let next = !detail.video.favorite;
                detail.video.favorite = next;
                let id = detail.video.id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move {
                            let patch = PatchVideoRequest {
                                favorite: Some(next),
                                ..Default::default()
                            };
                            api.patch_video(id, &patch).await.map(|()| next)
                        },
                        move |result| VideoDetailMessage::FavoriteFinished {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::FavoriteFinished {
                session_seq,
                result,
            } => match result {
                Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                Err(err) => {
                    if session_seq == self.session_seq {
                        if let Some(detail) = self.detail.as_mut() {
                            detail.video.favorite = !detail.video.favorite;
                        }
                    }
                    (Task::none(), error_to_intents(&err))
                }
            },
            VideoDetailMessage::ToggleWatched => {
                let Some(detail) = self.detail.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let next = !detail.video.watched;
                detail.video.watched = next;
                let id = detail.video.id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move {
                            let patch = PatchVideoRequest {
                                watched: Some(next),
                                ..Default::default()
                            };
                            api.patch_video(id, &patch).await.map(|()| next)
                        },
                        move |result| VideoDetailMessage::WatchedFinished {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::WatchedFinished {
                session_seq,
                result,
            } => match result {
                Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                Err(err) => {
                    if session_seq == self.session_seq {
                        if let Some(detail) = self.detail.as_mut() {
                            detail.video.watched = !detail.video.watched;
                        }
                    }
                    (Task::none(), error_to_intents(&err))
                }
            },
            VideoDetailMessage::ClickStar(star) => {
                let target = next_half_step_rating(self.draft_rating, star);
                self.commit_rating(target, api)
            }
            VideoDetailMessage::ClearRating => self.commit_rating(0.0, api),
            VideoDetailMessage::RatingFinished {
                session_seq,
                result,
            } => match result {
                Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                Err(err) => {
                    let task = if session_seq == self.session_seq {
                        self.load_all(api, true)
                    } else {
                        Task::none()
                    };
                    (task, error_to_intents(&err))
                }
            },

            // Tags & Pending AI Tags
            VideoDetailMessage::TapTag(tag_id) => (
                Task::none(),
                vec![
                    AppIntent::CloseVideoDetail,
                    AppIntent::OpenLibraryWithTag(tag_id),
                ],
            ),
            VideoDetailMessage::RemoveTag(tag_id) => {
                if let Some(detail) = self.detail.as_mut() {
                    detail.video.tags.retain(|t| t.id != tag_id);
                }
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.remove_video_tag(vid, tag_id).await.map(|()| tag_id) },
                        move |result| VideoDetailMessage::RemoveTagFinished {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::RemoveTagFinished {
                session_seq,
                result,
            } => match result {
                Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                Err(err) => {
                    let task = if session_seq == self.session_seq {
                        self.load_all(api, true)
                    } else {
                        Task::none()
                    };
                    (task, error_to_intents(&err))
                }
            },
            VideoDetailMessage::OpenTagEditor => {
                if let Some(detail) = &self.detail {
                    self.tag_editor = Some(VideoTagEditorProps {
                        video_id: detail.video.id,
                        video_title: detail.video.effective_title(),
                        all_tags: self
                            .all_tags_cache
                            .iter()
                            .map(|t| media_tag_to_chip_props(t, false))
                            .collect(),
                        assigned_tag_ids: detail.video.tags.iter().map(|t| t.id).collect(),
                        new_tag_name: String::new(),
                        filter_text: String::new(),
                        is_busy: false,
                    });
                }
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.fetch_tags().await },
                        VideoDetailMessage::AllTagsLoaded,
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::AllTagsLoaded(res) => {
                if let Ok(tags) = res {
                    if let Some(ed) = self.tag_editor.as_mut() {
                        ed.all_tags = tags
                            .iter()
                            .map(|t| media_tag_to_chip_props(t, false))
                            .collect();
                    }
                    self.all_tags_cache = tags;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::TagEditorNewNameChanged(val) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.new_tag_name = val;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::TagEditorFilterChanged(val) => {
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.filter_text = val;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::TagEditorCreateAndAttach => {
                let (Some(ed), Some(detail)) = (self.tag_editor.as_mut(), self.detail.as_ref())
                else {
                    return (Task::none(), Vec::new());
                };
                let name = ed.new_tag_name.trim().to_string();
                if name.is_empty() || ed.is_busy {
                    return (Task::none(), Vec::new());
                }
                ed.is_busy = true;
                let vid = detail.video.id;
                let seq = self.session_seq;
                let mut assigned = detail.video.tags.clone();
                let api = api.clone();
                (
                    Task::perform(
                        async move {
                            let created = api.create_tag(&name, "#F43F5E", "").await?;
                            api.add_video_tag(vid, created.id).await?;
                            if !assigned.iter().any(|t| t.id == created.id) {
                                assigned.push(created.clone());
                            }
                            Ok((assigned, Some(created)))
                        },
                        move |result| VideoDetailMessage::TagEditorMutated {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::TagEditorToggle {
                tag_id,
                currently_assigned,
            } => {
                let (Some(ed), Some(detail)) = (self.tag_editor.as_mut(), self.detail.as_ref())
                else {
                    return (Task::none(), Vec::new());
                };
                if ed.is_busy {
                    return (Task::none(), Vec::new());
                }
                ed.is_busy = true;
                let vid = detail.video.id;
                let seq = self.session_seq;
                let mut assigned = detail.video.tags.clone();
                let maybe_tag = self
                    .all_tags_cache
                    .iter()
                    .find(|t| t.id == tag_id)
                    .cloned();
                let api = api.clone();
                (
                    Task::perform(
                        async move {
                            if currently_assigned {
                                api.remove_video_tag(vid, tag_id).await?;
                                assigned.retain(|t| t.id != tag_id);
                            } else {
                                api.add_video_tag(vid, tag_id).await?;
                                if let Some(tag) = maybe_tag {
                                    if !assigned.iter().any(|t| t.id == tag.id) {
                                        assigned.push(tag);
                                    }
                                }
                            }
                            Ok((assigned, None))
                        },
                        move |result| VideoDetailMessage::TagEditorMutated {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::TagEditorMutated {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return match result {
                        Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                        Err(err) => (Task::none(), error_to_intents(&err)),
                    };
                }
                if let Some(ed) = self.tag_editor.as_mut() {
                    ed.is_busy = false;
                }
                match result {
                    Ok((assigned, created)) => {
                        if let Some(detail) = self.detail.as_mut() {
                            detail.video.tags = assigned.clone();
                        }
                        if let Some(tag) = created {
                            if !self.all_tags_cache.iter().any(|t| t.id == tag.id) {
                                self.all_tags_cache.insert(0, tag.clone());
                            }
                            if let Some(ed) = self.tag_editor.as_mut() {
                                ed.new_tag_name.clear();
                                if !ed.all_tags.iter().any(|t| t.id == tag.id) {
                                    ed.all_tags.insert(0, media_tag_to_chip_props(&tag, false));
                                }
                            }
                        }
                        if let Some(ed) = self.tag_editor.as_mut() {
                            ed.assigned_tag_ids = assigned.iter().map(|t| t.id).collect();
                        }
                        (Task::none(), vec![AppIntent::RefreshLibrary])
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            VideoDetailMessage::CloseTagEditor => {
                self.tag_editor = None;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::MutateAiTag {
                action,
                candidate_id,
                busy_key,
            } => {
                if self.ai_tag_busy_key.is_some() {
                    return (Task::none(), Vec::new());
                }
                self.ai_tag_busy_key = Some(busy_key);
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.mutate_video_ai_tags(vid, &action, candidate_id).await },
                        move |result| VideoDetailMessage::AiTagMutated {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::AiTagMutated {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return match result {
                        Ok(_) => (
                            Task::none(),
                            vec![AppIntent::RefreshLibrary, AppIntent::RefreshBadges],
                        ),
                        Err(err) => (Task::none(), error_to_intents(&err)),
                    };
                }
                self.ai_tag_busy_key = None;
                match result {
                    Ok(mutated) => {
                        if let Some(detail) = self.detail.as_mut() {
                            detail.video.tags = mutated.tags;
                            detail.ai_tag_candidates = mutated.ai_tag_candidates;
                        }
                        (
                            Task::none(),
                            vec![AppIntent::RefreshLibrary, AppIntent::RefreshBadges],
                        )
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }

            // Content Analysis (Humanized Film Guide)
            VideoDetailMessage::SelectQualityTier(tier) => {
                self.selected_tier = tier;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::StartAnalysis => {
                if self.is_starting_analysis || self.has_active_job() {
                    return (Task::none(), Vec::new());
                }
                self.is_starting_analysis = true;
                let vid = self.video_id;
                let seq = self.session_seq;
                let tier = self.selected_tier.api_value().to_string();
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.start_content_analysis(vid, &tier).await },
                        move |result| VideoDetailMessage::AnalysisActionFinished {
                            session_seq: seq,
                            toast: "已开始分析视频内容".to_string(),
                            clear_cached: false,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::ResumeAnalysis {
                job_id,
                allow_partial,
            } => {
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                let toast = if allow_partial {
                    "正在按已完成窗口汇总…".to_string()
                } else {
                    "已从检查点继续分析".to_string()
                };
                (
                    Task::perform(
                        async move {
                            api.resume_content_analysis(vid, job_id, allow_partial)
                                .await
                        },
                        move |result| VideoDetailMessage::AnalysisActionFinished {
                            session_seq: seq,
                            toast,
                            clear_cached: false,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::CancelAnalysis { job_id, revision } => {
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.cancel_content_analysis(vid, job_id, revision).await },
                        move |result| VideoDetailMessage::AnalysisActionFinished {
                            session_seq: seq,
                            toast: "已取消当前分析任务".to_string(),
                            clear_cached: false,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::DeleteAnalysis => {
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.delete_content_analysis(vid).await },
                        move |result| VideoDetailMessage::AnalysisActionFinished {
                            session_seq: seq,
                            toast: "已清除本片内容导览".to_string(),
                            clear_cached: true,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::AnalysisActionFinished {
                session_seq,
                toast,
                clear_cached,
                result,
            } => {
                if session_seq != self.session_seq {
                    return (Task::none(), Vec::new());
                }
                self.is_starting_analysis = false;
                match result {
                    Ok(_) => {
                        if clear_cached {
                            if let Some(detail) = self.detail.as_mut() {
                                detail.content_analysis = None;
                            }
                            if let Some(payload) = self.analysis_payload.as_mut() {
                                payload.analysis = None;
                            }
                        }
                        let vid = self.video_id;
                        let seq = self.session_seq;
                        let api = api.clone();
                        (
                            Task::perform(
                                async move { api.fetch_content_analysis(vid).await.map(Box::new) },
                                move |result| VideoDetailMessage::AnalysisLoaded {
                                    session_seq: seq,
                                    result,
                                },
                            ),
                            vec![
                                AppIntent::ShowToast {
                                    text: toast,
                                    level: ToastLevel::Success,
                                },
                                AppIntent::RefreshTasks,
                            ],
                        )
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            VideoDetailMessage::ToggleTimeline => {
                self.show_timeline = !self.show_timeline;
                (Task::none(), Vec::new())
            }

            // Interactive Video QA
            VideoDetailMessage::EnableVideoQa => {
                if self.is_enabling_qa {
                    return (Task::none(), Vec::new());
                }
                self.is_enabling_qa = true;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move {
                            let patch = json!({ "video_qa_enabled": true });
                            api.update_settings_patch(&patch).await.map(|_| ())
                        },
                        move |result| VideoDetailMessage::EnableVideoQaFinished {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::EnableVideoQaFinished {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return (Task::none(), Vec::new());
                }
                self.is_enabling_qa = false;
                match result {
                    Ok(()) => {
                        let vid = self.video_id;
                        let seq = self.session_seq;
                        let api = api.clone();
                        (
                            Task::perform(
                                async move {
                                    api.fetch_video_qa_preparation(vid).await.map(Box::new)
                                },
                                move |result| VideoDetailMessage::QaPrepLoaded {
                                    session_seq: seq,
                                    result,
                                },
                            ),
                            Vec::new(),
                        )
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            VideoDetailMessage::QaInputChanged(val) => {
                self.qa_input = val;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::SubmitQa => {
                let question = self.qa_input.trim().to_string();
                if question.is_empty() || self.is_asking_qa || self.video_id == 0 {
                    return (Task::none(), Vec::new());
                }
                self.qa_input.clear();
                self.qa_error = None;
                self.is_asking_qa = true;
                self.qa_req_counter = self.qa_req_counter.wrapping_add(1);
                let ts = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_millis())
                    .unwrap_or(0);
                let req_id = format!("qa-{}-{}-{}", self.video_id, ts, self.qa_req_counter);
                self.qa_active_request_id = Some(req_id.clone());

                let vid = self.video_id;
                let seq = self.session_seq;
                let session_id = self.qa_session_id.clone();
                let q_clone = question.clone();
                let req_clone = req_id.clone();
                let api = api.clone();
                let (task, handle) = Task::perform(
                    async move {
                        api.ask_video_qa(
                            vid,
                            &q_clone,
                            (!session_id.is_empty()).then_some(session_id.as_str()),
                            &req_clone,
                            true,
                        )
                        .await
                        .map(Box::new)
                    },
                    move |result| VideoDetailMessage::QaAnswerFinished {
                        session_seq: seq,
                        request_id: req_id,
                        question,
                        result,
                    },
                )
                .abortable();
                self.qa_abort_handle = Some(handle.abort_on_drop());
                (task, Vec::new())
            }
            VideoDetailMessage::CancelQa => (self.cancel_qa_local(api), Vec::new()),
            VideoDetailMessage::ClearQa => {
                let cancel_task = self.cancel_qa_local(api);
                self.qa_turns.clear();
                self.qa_session_id.clear();
                self.qa_error = None;
                (cancel_task, Vec::new())
            }
            VideoDetailMessage::QaAnswerFinished {
                session_seq,
                request_id,
                question,
                result,
            } => {
                if session_seq != self.session_seq
                    || self.qa_active_request_id.as_deref() != Some(request_id.as_str())
                {
                    return (Task::none(), Vec::new());
                }
                self.qa_active_request_id = None;
                self.qa_abort_handle = None;
                self.is_asking_qa = false;

                match result {
                    Ok(answer) => {
                        let answer = *answer;
                        self.qa_session_id = answer.session_id.clone();
                        let turn_id = if !answer.turn_id.is_empty() {
                            answer.turn_id.clone()
                        } else {
                            request_id
                        };
                        self.qa_turns.push(VideoQaTurnItem {
                            id: turn_id,
                            question,
                            answer,
                        });
                        (Task::none(), Vec::new())
                    }
                    Err(err) => {
                        if let ApiError::HttpStatus {
                            status: 409,
                            ref code,
                            ..
                        } = err
                        {
                            if code == "video_qa_session_expired" {
                                self.qa_session_id.clear();
                            }
                        }
                        self.qa_error = Some(err.to_string());
                        if err.is_auth_required() {
                            (Task::none(), error_to_intents(&err))
                        } else {
                            (Task::none(), Vec::new())
                        }
                    }
                }
            }

            // Bookmarks
            VideoDetailMessage::OpenAddBookmark => {
                let default_sec = self
                    .detail
                    .as_ref()
                    .map(|d| d.video.watch_position.floor().max(0.0) as u64)
                    .unwrap_or(0);
                self.add_bookmark = Some(AddBookmarkModal {
                    title: String::new(),
                    seconds: default_sec.to_string(),
                    note: String::new(),
                    is_saving: false,
                });
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::BookmarkTitleChanged(val) => {
                if let Some(m) = self.add_bookmark.as_mut() {
                    m.title = val;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::BookmarkSecondsChanged(val) => {
                if let Some(m) = self.add_bookmark.as_mut() {
                    m.seconds = val;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::BookmarkNoteChanged(val) => {
                if let Some(m) = self.add_bookmark.as_mut() {
                    m.note = val;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::SubmitBookmark => {
                let Some(m) = self.add_bookmark.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                let title = m.title.trim().to_string();
                if title.is_empty() || m.is_saving {
                    return (Task::none(), Vec::new());
                }
                m.is_saving = true;
                let secs = m.seconds.trim().parse::<f64>().unwrap_or(0.0).max(0.0);
                let req = SaveBookmarkRequest {
                    id: None,
                    title,
                    note: m.note.trim().to_string(),
                    start_ms: (secs * 1000.0) as i64,
                    source_token: self
                        .detail
                        .as_ref()
                        .map(|d| d.source_version.clone())
                        .unwrap_or_default(),
                };
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.save_bookmark(vid, &req).await },
                        move |result| VideoDetailMessage::BookmarkSaved {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::BookmarkSaved {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return (Task::none(), Vec::new());
                }
                self.add_bookmark = None;
                match result {
                    Ok(bm) => {
                        if let Some(detail) = self.detail.as_mut() {
                            detail.bookmarks.push(bm);
                            detail.bookmarks.sort_by_key(|b| b.start_ms);
                        }
                        (
                            Task::none(),
                            vec![AppIntent::ShowToast {
                                text: "已添加书签".to_string(),
                                level: ToastLevel::Success,
                            }],
                        )
                    }
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            VideoDetailMessage::CloseAddBookmark => {
                self.add_bookmark = None;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::DeleteBookmark { id, revision } => {
                if let Some(detail) = self.detail.as_mut() {
                    detail.bookmarks.retain(|b| b.id != id);
                }
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.delete_bookmark(vid, id, revision).await.map(|()| id) },
                        move |result| VideoDetailMessage::BookmarkDeleted {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::BookmarkDeleted {
                session_seq,
                result,
            } => match result {
                Ok(_) => (Task::none(), Vec::new()),
                Err(err) => {
                    let task = if session_seq == self.session_seq {
                        self.load_all(api, true)
                    } else {
                        Task::none()
                    };
                    (task, error_to_intents(&err))
                }
            },

            // Edit Metadata & Trash
            VideoDetailMessage::OpenEditMetadata => {
                if let Some(detail) = &self.detail {
                    self.edit_metadata = Some(EditMetadataModal {
                        title: detail.video.effective_title(),
                        original_title: detail.video.original_title.clone(),
                        year: if detail.video.year > 0 {
                            detail.video.year.to_string()
                        } else {
                            String::new()
                        },
                        description: detail.description.clone(),
                        is_saving: false,
                    });
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::EditTitleChanged(v) => {
                if let Some(m) = self.edit_metadata.as_mut() {
                    m.title = v;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::EditOriginalTitleChanged(v) => {
                if let Some(m) = self.edit_metadata.as_mut() {
                    m.original_title = v;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::EditYearChanged(v) => {
                if let Some(m) = self.edit_metadata.as_mut() {
                    m.year = v;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::EditDescriptionChanged(v) => {
                if let Some(m) = self.edit_metadata.as_mut() {
                    m.description = v;
                }
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::SaveMetadata => {
                let Some(m) = self.edit_metadata.as_mut() else {
                    return (Task::none(), Vec::new());
                };
                if m.is_saving {
                    return (Task::none(), Vec::new());
                }
                m.is_saving = true;
                let year_int = m.year.trim().parse::<i32>().ok().filter(|&y| y > 0);
                let patch = PatchVideoRequest {
                    display_title: Some(m.title.trim().to_string()),
                    original_title: Some(m.original_title.trim().to_string()),
                    description: Some(m.description.clone()),
                    year: year_int,
                    clear_year: Some(year_int.is_none()),
                    ..Default::default()
                };
                let vid = self.video_id;
                let seq = self.session_seq;
                let api = api.clone();
                (
                    Task::perform(
                        async move { api.patch_video(vid, &patch).await },
                        move |result| VideoDetailMessage::MetadataSaved {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::MetadataSaved {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return match result {
                        Ok(()) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                        Err(err) => (Task::none(), error_to_intents(&err)),
                    };
                }
                self.edit_metadata = None;
                match result {
                    Ok(()) => (
                        self.load_all(api, true),
                        vec![
                            AppIntent::ShowToast {
                                text: "资料已保存".to_string(),
                                level: ToastLevel::Success,
                            },
                            AppIntent::RefreshLibrary,
                        ],
                    ),
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }
            VideoDetailMessage::CloseEditMetadata => {
                self.edit_metadata = None;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::OpenTrashConfirm => {
                self.show_trash_confirm = true;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::DismissTrashConfirm => {
                self.show_trash_confirm = false;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::ConfirmTrash { delete_file } => {
                self.trash_busy = true;
                let vid = self.video_id;
                let seq = self.session_seq;
                let sv = self
                    .detail
                    .as_ref()
                    .map(|d| d.source_version.clone())
                    .unwrap_or_default();
                let api = api.clone();
                (
                    Task::perform(
                        async move {
                            api.trash_video(vid, delete_file, &sv)
                                .await
                                .map(|()| delete_file)
                        },
                        move |result| VideoDetailMessage::TrashFinished {
                            session_seq: seq,
                            result,
                        },
                    ),
                    Vec::new(),
                )
            }
            VideoDetailMessage::TrashFinished {
                session_seq,
                result,
            } => {
                if session_seq != self.session_seq {
                    return match result {
                        Ok(_) => (Task::none(), vec![AppIntent::RefreshLibrary]),
                        Err(err) => (Task::none(), error_to_intents(&err)),
                    };
                }
                self.trash_busy = false;
                self.show_trash_confirm = false;
                match result {
                    Ok(delete_file) => (
                        Task::none(),
                        vec![
                            AppIntent::ShowToast {
                                text: if delete_file {
                                    "已移入废纸篓".to_string()
                                } else {
                                    "已从片库移除记录".to_string()
                                },
                                level: ToastLevel::Success,
                            },
                            AppIntent::RefreshLibrary,
                            AppIntent::CloseVideoDetail,
                        ],
                    ),
                    Err(err) => (Task::none(), error_to_intents(&err)),
                }
            }

            // Similar rail & images
            VideoDetailMessage::SimilarRailScrollLeft => (
                rail_scroll_left(self.similar_rail_id.clone(), RAIL_SCROLL_STEP),
                Vec::new(),
            ),
            VideoDetailMessage::SimilarRailScrollRight => (
                rail_scroll_right(self.similar_rail_id.clone(), RAIL_SCROLL_STEP),
                Vec::new(),
            ),
            VideoDetailMessage::SimilarHover(id) => {
                self.hovered_similar_id = id;
                (Task::none(), Vec::new())
            }
            VideoDetailMessage::OpenSimilarDetail(id) => {
                (Task::none(), vec![AppIntent::OpenVideoDetail(id)])
            }
            VideoDetailMessage::PlaySimilar(id) => {
                let Some(v) = self
                    .detail
                    .as_ref()
                    .and_then(|d| d.similar.iter().find(|s| s.id == id))
                else {
                    return (Task::none(), Vec::new());
                };
                (
                    Task::none(),
                    vec![AppIntent::PlayVideo(PlayerLaunchRequest {
                        video_id: v.id,
                        title: v.effective_title(),
                        start_seconds: if v.is_resumable() {
                            v.watch_position
                        } else {
                            0.0
                        },
                        duration: v.duration,
                        source_version: String::new(),
                        force_embedded: false,
                    })],
                )
            }
            VideoDetailMessage::ImageLoaded(path, handle) => {
                self.images.on_loaded(path, handle);
                (Task::none(), Vec::new())
            }
        }
    }

    fn commit_rating(
        &mut self,
        value: f64,
        api: &ApiClient,
    ) -> (Task<VideoDetailMessage>, Vec<AppIntent>) {
        self.draft_rating = value;
        if let Some(detail) = self.detail.as_mut() {
            detail.video.rating = value;
        }
        let vid = self.video_id;
        let seq = self.session_seq;
        let api = api.clone();
        let patch = if value <= 0.0 {
            PatchVideoRequest {
                clear_rating: Some(true),
                ..Default::default()
            }
        } else {
            PatchVideoRequest {
                personal_rating: Some(value),
                ..Default::default()
            }
        };
        (
            Task::perform(
                async move { api.patch_video(vid, &patch).await.map(|()| value) },
                move |result| VideoDetailMessage::RatingFinished {
                    session_seq: seq,
                    result,
                },
            ),
            Vec::new(),
        )
    }

    // MARK: - View Composition

    pub fn view(&self, palette: CinemaPalette, is_local: bool) -> Element<'_, VideoDetailMessage> {
        let base: Element<'_, VideoDetailMessage> = if self.is_loading && self.detail.is_none() {
            container(text("正在加载影片详情…").size(13.5).color(palette.ink_secondary))
                .width(Length::Fill)
                .height(Length::Fill)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .style(canvas_container(palette))
                .into()
        } else if let Some(detail) = &self.detail {
            let mut body = column![
                self.view_hero_stage(palette, detail),
                self.view_primary_action_deck(palette, detail, is_local),
                self.view_tags_and_ai_candidates(palette, detail),
                self.view_content_analysis_guide(palette),
                self.view_video_qa_section(palette),
                self.view_bookmarks_section(palette, detail),
            ]
            .spacing(26)
            .padding([22, 28])
            .width(Length::Fill);

            if !detail.description.trim().is_empty() {
                body = body.push(self.view_synopsis_card(palette, detail));
            }
            if !detail.people.is_empty() || !detail.collections.is_empty() {
                body = body.push(self.view_people_and_collections(palette, detail));
            }
            if !detail.similar.is_empty() {
                body = body.push(self.view_similar_rail(palette, &detail.similar, is_local));
            }

            container(
                scrollable(body)
                    .width(Length::Fill)
                    .height(Length::Fill)
                    .style(scrollable_style(palette)),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .style(canvas_container(palette))
            .into()
        } else {
            let props = EmptyStateProps::new(Icon::Film, "未能加载影片详情")
                .message(self.error_message.clone().unwrap_or_default())
                .action(
                    EmptyStateAction::primary("重试", VideoDetailMessage::Reload { silent: false })
                        .with_icon(Icon::Refresh),
                );
            container(empty_state(palette, props))
                .width(Length::Fill)
                .height(Length::Fill)
                .style(canvas_container(palette))
                .into()
        };

        // Modals
        if let Some(ed) = &self.tag_editor {
            let sheet = video_tag_editor_sheet(
                palette,
                ed,
                VideoTagEditorCallbacks {
                    on_new_tag_changed: Box::new(VideoDetailMessage::TagEditorNewNameChanged),
                    on_create_and_attach: VideoDetailMessage::TagEditorCreateAndAttach,
                    on_filter_changed: Box::new(VideoDetailMessage::TagEditorFilterChanged),
                    on_toggle_tag: Box::new(|tag_id, currently_assigned| {
                        VideoDetailMessage::TagEditorToggle {
                            tag_id,
                            currently_assigned,
                        }
                    }),
                    on_close: VideoDetailMessage::CloseTagEditor,
                },
            );
            return modal_overlay(base, sheet, VideoDetailMessage::CloseTagEditor);
        }

        if let Some(m) = &self.edit_metadata {
            return modal_overlay(
                base,
                self.view_edit_metadata_modal(palette, m),
                VideoDetailMessage::CloseEditMetadata,
            );
        }

        if let Some(m) = &self.add_bookmark {
            return modal_overlay(
                base,
                self.view_add_bookmark_modal(palette, m),
                VideoDetailMessage::CloseAddBookmark,
            );
        }

        if self.show_trash_confirm {
            let title = self
                .detail
                .as_ref()
                .map(|d| d.video.effective_title())
                .unwrap_or_default();
            let dialog = trash_confirm_dialog(
                palette,
                &TrashDialogProps::new(title).busy(self.trash_busy),
                VideoDetailMessage::ConfirmTrash { delete_file: false },
                VideoDetailMessage::ConfirmTrash { delete_file: true },
                VideoDetailMessage::DismissTrashConfirm,
            );
            return modal_overlay(base, dialog, VideoDetailMessage::DismissTrashConfirm);
        }

        base
    }

    fn view_hero_stage<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a VideoDetailResponse,
    ) -> Element<'a, VideoDetailMessage> {
        let video = &detail.video;
        let handle = self
            .images
            .get(&video.hd_frame_path())
            .or_else(|| self.images.get(&video.landscape_thumb_path()));

        let backdrop = remote_image_box(
            palette,
            RemoteImageProps::new(handle)
                .width(Length::Fill)
                .height(Length::Fixed(300.0))
                .border_radius(RADIUS_LG)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::Film, 34.0),
        );

        let leading = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(300.0))
            .style(|_| container::Style {
                background: Some(Background::Gradient(hero_leading_gradient())),
                border: Border {
                    radius: RADIUS_LG.into(),
                    ..Default::default()
                },
                ..Default::default()
            });

        let bottom = container(space::horizontal())
            .width(Length::Fill)
            .height(Length::Fixed(300.0))
            .style(move |_| container::Style {
                background: Some(Background::Gradient(hero_bottom_gradient(palette))),
                border: Border {
                    radius: RADIUS_LG.into(),
                    ..Default::default()
                },
                ..Default::default()
            });

        let mut badges = row![].spacing(8).align_y(Alignment::Center);
        let res_badge = video.resolution_badge();
        if !res_badge.is_empty() {
            badges = badges.push(
                container(text(res_badge).size(10.5).font(font_semibold()))
                    .padding([3, 8])
                    .style(meta_badge_container(true)),
            );
        }
        if video.year > 0 {
            badges = badges.push(
                container(text(video.year.to_string()).size(10.5).font(font_semibold()))
                    .padding([3, 8])
                    .style(meta_badge_container(false)),
            );
        }
        if video.duration > 0.0 {
            badges = badges.push(
                container(
                    text(video.formatted_duration())
                        .size(10.5)
                        .font(font_semibold()),
                )
                .padding([3, 8])
                .style(meta_badge_container(false)),
            );
        }
        if video.size > 0 {
            badges = badges.push(
                container(text(video.formatted_size()).size(10.5).font(font_semibold()))
                    .padding([3, 8])
                    .style(meta_badge_container(false)),
            );
        }
        if video.play_count > 0 {
            badges = badges.push(
                container(
                    text(format!("观看 {} 次", video.play_count))
                        .size(10.5)
                        .font(font_semibold()),
                )
                .padding([3, 8])
                .style(meta_badge_container(false)),
            );
        }

        let mut copy = column![
            badges,
            text(video.effective_title())
                .size(DETAIL_TITLE_SIZE)
                .font(font_bold())
                .color(Color::WHITE),
        ]
        .spacing(10);

        if !video.original_title.is_empty() && video.original_title != video.effective_title() {
            copy = copy.push(
                text(&video.original_title)
                    .size(13.5)
                    .font(font_medium())
                    .color(Color::from_rgba(1.0, 1.0, 1.0, 0.78)),
            );
        }

        if video.progress_ratio() > 0.01 && !video.watched {
            copy = copy.push(
                row![
                    progress_bar(0.0..=1.0, video.progress_ratio() as f32)
                        .girth(3.5)
                        .length(Length::Fixed(220.0))
                        .style(progress_bar_style(palette)),
                    text(format!(
                        "已观看至 {}",
                        format_duration(video.watch_position)
                    ))
                    .size(CAPTION_SIZE)
                    .color(Color::from_rgba(1.0, 1.0, 1.0, 0.80)),
                ]
                .spacing(10)
                .align_y(Alignment::Center),
            );
        }

        let fg = column![space::vertical(), container(copy).padding(26)]
            .width(Length::Fill)
            .height(Length::Fixed(300.0));

        container(stack![backdrop, leading, bottom, fg])
            .width(Length::Fill)
            .height(Length::Fixed(300.0))
            .clip(true)
            .style(move |_| container::Style {
                border: Border {
                    color: palette.hairline_bright,
                    width: 1.0,
                    radius: RADIUS_LG.into(),
                },
                ..Default::default()
            })
            .into()
    }

    fn view_primary_action_deck<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a VideoDetailResponse,
        is_local: bool,
    ) -> Element<'a, VideoDetailMessage> {
        let video = &detail.video;
        let is_resumable = !video.watched && video.watch_position > 2.0;
        let start_sec = if is_resumable {
            video.watch_position
        } else {
            0.0
        };

        let play_label = if is_resumable {
            format!("继续播放 ({})", format_duration(video.watch_position))
        } else {
            "播放".to_string()
        };

        let play_btn = button(
            row![
                icon(Icon::Play, 13.0, Color::WHITE),
                text(play_label).size(14.0).font(font_bold()),
            ]
            .spacing(7)
            .align_y(Alignment::Center),
        )
        .padding([10, 20])
        .style(coral_cta_button(palette))
        .on_press(VideoDetailMessage::PlayAt {
            start_seconds: start_sec,
            force_embedded: true,
        });

        let mut actions = row![
            play_btn,
            action_pill(
                palette,
                Icon::ExternalPlayer,
                "外部播放器",
                palette.ink_primary,
                VideoDetailMessage::OpenExternal,
            ),
        ]
        .spacing(10)
        .align_y(Alignment::Center);

        if is_local {
            actions = actions.push(action_pill(
                palette,
                Icon::Folder,
                "在资源管理器中显示",
                palette.ink_primary,
                VideoDetailMessage::RevealInExplorer,
            ));
        }

        actions = actions.push(action_pill(
            palette,
            if video.favorite {
                Icon::HeartFilled
            } else {
                Icon::Heart
            },
            if video.favorite { "已收藏" } else { "收藏" },
            if video.favorite {
                palette.crimson
            } else {
                palette.ink_primary
            },
            VideoDetailMessage::ToggleFavorite,
        ));

        actions = actions.push(action_pill(
            palette,
            Icon::CheckCircle,
            if video.watched { "已看" } else { "标为已看" },
            if video.watched {
                palette.emerald
            } else {
                palette.ink_primary
            },
            VideoDetailMessage::ToggleWatched,
        ));

        actions = actions.push(action_pill(
            palette,
            Icon::Edit,
            "编辑资料",
            palette.ink_primary,
            VideoDetailMessage::OpenEditMetadata,
        ));

        actions = actions.push(space::horizontal());

        actions = actions.push(
            button(
                row![
                    icon(Icon::Trash, 12.5, palette.crimson),
                    text("移入废纸篓").size(12.5).font(font_medium()),
                ]
                .spacing(6)
                .align_y(Alignment::Center),
            )
            .padding([8, 12])
            .style(danger_button(palette))
            .on_press(VideoDetailMessage::OpenTrashConfirm),
        );

        // 5-star half-step rating bar (0..10)
        let mut stars = row![].spacing(4).align_y(Alignment::Center);
        for star in 1u8..=5 {
            let full = (star as f64) * 2.0;
            let half = full - 1.0;
            let (glyph, tint) = if self.draft_rating >= full - 0.01 {
                (Icon::StarFilled, palette.coral_bright)
            } else if self.draft_rating >= half - 0.01 {
                (Icon::StarHalf, palette.coral_bright)
            } else {
                (Icon::Star, palette.ink_muted)
            };
            stars = stars.push(
                button(icon(glyph, 17.0, tint))
                    .padding(3)
                    .style(|_, _| button::Style::default())
                    .on_press(VideoDetailMessage::ClickStar(star)),
            );
        }

        let mut rating_row = row![
            text("个人评分")
                .size(13.0)
                .font(font_semibold())
                .color(palette.ink_secondary),
            stars,
        ]
        .spacing(12)
        .align_y(Alignment::Center);

        if self.draft_rating > 0.0 {
            rating_row = rating_row.push(
                text(format!("{:.1} / 10", self.draft_rating))
                    .size(13.0)
                    .font(font_medium())
                    .color(palette.coral_bright),
            );
            rating_row = rating_row.push(
                button(text("清除").size(11.5).color(palette.ink_muted))
                    .padding([2, 6])
                    .style(|_, _| button::Style::default())
                    .on_press(VideoDetailMessage::ClearRating),
            );
        }

        let rating_card = container(rating_row)
            .padding([10, 14])
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false));

        column![actions, rating_card]
            .spacing(14)
            .width(Length::Fill)
            .into()
    }

    fn view_tags_and_ai_candidates<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a VideoDetailResponse,
    ) -> Element<'a, VideoDetailMessage> {
        let header = section_header(
            palette,
            "标签",
            None,
            Some(SectionHeaderAction {
                label: "管理标签".to_string(),
                icon: Some(Icon::Plus),
                on_press: VideoDetailMessage::OpenTagEditor,
            }),
        );

        let tags_body: Element<'a, VideoDetailMessage> = if detail.video.tags.is_empty() {
            text(if detail.ai_tag_candidates.is_empty() {
                "暂无标签"
            } else {
                "暂无已采纳标签"
            })
            .size(12.5)
            .color(palette.ink_muted)
            .into()
        } else {
            let chips: Vec<Element<'a, VideoDetailMessage>> = detail
                .video
                .tags
                .iter()
                .map(|t| {
                    let props = media_tag_to_chip_props(t, true);
                    tag_chip(
                        palette,
                        &props,
                        Some(VideoDetailMessage::TapTag(t.id)),
                        Some(VideoDetailMessage::RemoveTag(t.id)),
                    )
                })
                .collect();
            row(chips).spacing(8).wrap().vertical_spacing(8).into()
        };

        let mut col = column![header, tags_body].spacing(12).width(Length::Fill);

        if !detail.ai_tag_candidates.is_empty() {
            let busy = self.ai_tag_busy_key.is_some();
            let mut reject_all = button(
                text("全部忽略")
                    .size(12.0)
                    .font(font_medium())
                    .color(palette.ink_secondary),
            )
            .padding([5, 10])
            .style(pill_button(palette, false));
            if !busy {
                reject_all = reject_all.on_press(VideoDetailMessage::MutateAiTag {
                    action: "reject_all".to_string(),
                    candidate_id: None,
                    busy_key: "reject_all".to_string(),
                });
            }

            let approve_label = if self.ai_tag_busy_key.as_deref() == Some("approve_all") {
                "采纳中…"
            } else {
                "全部采纳"
            };
            let mut approve_all = button(text(approve_label).size(12.0).font(font_bold()))
                .padding([5, 12])
                .style(coral_cta_button(palette));
            if !busy {
                approve_all = approve_all.on_press(VideoDetailMessage::MutateAiTag {
                    action: "approve_all".to_string(),
                    candidate_id: None,
                    busy_key: "approve_all".to_string(),
                });
            }

            let mut ai_box = column![row![
                icon(Icon::Sparkles, 13.5, palette.coral_bright),
                text(format!("待审 AI 标签（{}）", detail.ai_tag_candidates.len()))
                    .size(13.5)
                    .font(font_semibold())
                    .color(palette.coral_bright),
                space::horizontal(),
                reject_all,
                approve_all,
            ]
            .spacing(8)
            .align_y(Alignment::Center)]
            .spacing(10);

            for cand in &detail.ai_tag_candidates {
                let kind_label = if cand.is_new_tag() { "新标签" } else { "已有" };
                let kind_color = if cand.is_new_tag() {
                    palette.coral_bright
                } else {
                    palette.ink_secondary
                };

                let mut info = column![row![
                    text(cand.display_label())
                        .size(13.0)
                        .font(font_semibold())
                        .color(palette.ink_primary),
                    container(text(kind_label).size(10.5).font(font_semibold()).color(kind_color))
                        .padding([2, 6])
                        .style(move |_| container::Style {
                            background: Some(Background::Color(palette.surface_highlight)),
                            border: Border {
                                radius: RADIUS_PILL.into(),
                                ..Default::default()
                            },
                            ..Default::default()
                        }),
                ]
                .spacing(6)
                .align_y(Alignment::Center)]
                .spacing(3)
                .width(Length::Fill);

                if !cand.reasoning.is_empty() {
                    info = info.push(
                        text(&cand.reasoning)
                            .size(CAPTION_SIZE)
                            .color(palette.ink_secondary),
                    );
                }

                let mut btn_approve = button(
                    text("采纳")
                        .size(12.0)
                        .font(font_semibold())
                        .color(palette.coral_bright),
                )
                .padding([5, 11])
                .style(move |_, _| button::Style {
                    background: Some(Background::Color(with_alpha(palette.coral, 0.15))),
                    text_color: palette.coral_bright,
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                });
                if !busy {
                    btn_approve = btn_approve.on_press(VideoDetailMessage::MutateAiTag {
                        action: "approve".to_string(),
                        candidate_id: Some(cand.id),
                        busy_key: format!("a_{}", cand.id),
                    });
                }

                let mut btn_reject = button(
                    text("忽略")
                        .size(12.0)
                        .font(font_medium())
                        .color(palette.ink_muted),
                )
                .padding([5, 8])
                .style(|_, _| button::Style::default());
                if !busy {
                    btn_reject = btn_reject.on_press(VideoDetailMessage::MutateAiTag {
                        action: "reject".to_string(),
                        candidate_id: Some(cand.id),
                        busy_key: format!("r_{}", cand.id),
                    });
                }

                let cand_row = container(
                    row![info, btn_approve, btn_reject]
                        .spacing(10)
                        .align_y(Alignment::Center),
                )
                .padding(10)
                .width(Length::Fill)
                .style(elevated_container(palette, 10.0));

                ai_box = ai_box.push(cand_row);
            }

            col = col.push(
                container(ai_box)
                    .padding(14)
                    .width(Length::Fill)
                    .style(card_container(palette, RADIUS_MD, false)),
            );
        }

        col.into()
    }

    fn view_content_analysis_guide(
        &self,
        palette: CinemaPalette,
    ) -> Element<'_, VideoDetailMessage> {
        let active_analysis = self.active_analysis();
        let has_active_job = self.has_active_job();

        let accent_bar = container(space::horizontal())
            .width(Length::Fixed(3.0))
            .height(Length::Fixed(18.0))
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.coral)),
                border: Border {
                    radius: 2.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            });

        let mut header_row = row![
            accent_bar,
            text("人文观影导览")
                .size(SECTION_TITLE_SIZE)
                .font(font_bold())
                .color(palette.ink_primary),
        ]
        .spacing(10)
        .align_y(Alignment::Center);

        if let Some(analysis) = active_analysis {
            if analysis.is_partial {
                header_row = header_row.push(
                    container(text("部分汇总").size(10.5).font(font_semibold()))
                        .padding([3, 7])
                        .style(meta_badge_container(true)),
                );
            } else if analysis.freshness == "stale_source"
                || analysis.freshness == "stale_subtitle"
            {
                header_row = header_row.push(
                    container(text("源文件已更新").size(10.5).font(font_semibold()))
                        .padding([3, 7])
                        .style(meta_badge_container(true)),
                );
            }
        }

        header_row = header_row.push(space::horizontal());

        header_row = header_row.push(
            pick_list(
                AnalysisQualityTier::ALL,
                Some(self.selected_tier),
                VideoDetailMessage::SelectQualityTier,
            )
            .text_size(12.0)
            .padding([5, 11])
            .style(starveil_pick_list_style(palette))
            .menu_style(starveil_menu_style(palette)),
        );

        if active_analysis.is_some() && !has_active_job {
            header_row = header_row.push(
                button(
                    row![
                        icon(Icon::Trash, 11.5, palette.crimson),
                        text("清除当前导览").size(12.0).font(font_medium()),
                    ]
                    .spacing(5)
                    .align_y(Alignment::Center),
                )
                .padding([6, 11])
                .style(danger_button(palette))
                .on_press(VideoDetailMessage::DeleteAnalysis),
            );
        }

        let start_label = if self.is_starting_analysis {
            "启动中…"
        } else if active_analysis.is_some() {
            "重新分析"
        } else {
            "分析内容"
        };
        let mut start_btn = button(
            row![
                icon(Icon::Sparkles, 12.0, Color::WHITE),
                text(start_label).size(12.5).font(font_bold()),
            ]
            .spacing(5)
            .align_y(Alignment::Center),
        )
        .padding([7, 14])
        .style(coral_cta_button(palette));
        if !self.is_starting_analysis && !has_active_job {
            start_btn = start_btn.on_press(VideoDetailMessage::StartAnalysis);
        }
        header_row = header_row.push(start_btn);

        let mut col = column![header_row].spacing(14).width(Length::Fill);

        // Live active job or resumable failure banner
        if let Some(job) = self.latest_job() {
            if job.is_active() {
                let mut job_top = row![
                    icon(Icon::Sparkles, 13.0, palette.coral_bright),
                    text(job.phase_label())
                        .size(13.0)
                        .font(font_semibold())
                        .color(palette.ink_primary),
                    space::horizontal(),
                ]
                .spacing(8)
                .align_y(Alignment::Center);

                if job.total_windows > 0 {
                    job_top = job_top.push(
                        text(format!("{} / {} 窗口", job.completed_windows, job.total_windows))
                            .size(METADATA_SIZE)
                            .font(font_medium())
                            .color(palette.coral_bright),
                    );
                }
                job_top = job_top.push(
                    button(
                        text("取消")
                            .size(12.0)
                            .font(font_semibold())
                            .color(palette.crimson),
                    )
                    .padding([4, 8])
                    .style(|_, _| button::Style::default())
                    .on_press(VideoDetailMessage::CancelAnalysis {
                        job_id: job.id,
                        revision: job.revision,
                    }),
                );

                let ratio = if job.total_windows > 0 {
                    job.progress_ratio() as f32
                } else {
                    0.08
                };
                col = col.push(
                    container(
                        column![
                            job_top,
                            progress_bar(0.0..=1.0, ratio)
                                .girth(4.0)
                                .length(Length::Fill)
                                .style(progress_bar_style(palette)),
                        ]
                        .spacing(8),
                    )
                    .padding(14)
                    .width(Length::Fill)
                    .style(elevated_container(palette, RADIUS_MD)),
                );
            } else if job.is_resumable() {
                let err_text = if job.error_message.is_empty() {
                    format!("内容分析未完成（{}）", job.error_code)
                } else {
                    job.error_message.clone()
                };
                let mut btns = row![button(text("续跑未完成窗口").size(12.5).font(font_semibold()))
                    .padding([6, 14])
                    .style(coral_cta_button(palette))
                    .on_press(VideoDetailMessage::ResumeAnalysis {
                        job_id: job.id,
                        allow_partial: false,
                    })]
                .spacing(10)
                .align_y(Alignment::Center);

                if job.completed_windows > 0 && job.total_windows > 0 {
                    btns = btns.push(
                        button(
                            text(format!(
                                "按已完成 {}/{} 重新汇总",
                                job.completed_windows, job.total_windows
                            ))
                            .size(12.5)
                            .font(font_medium()),
                        )
                        .padding([6, 14])
                        .style(pill_button(palette, false))
                        .on_press(VideoDetailMessage::ResumeAnalysis {
                            job_id: job.id,
                            allow_partial: true,
                        }),
                    );
                }

                col = col.push(
                    container(
                        column![
                            row![
                                icon(Icon::AlertTriangle, 14.0, palette.crimson),
                                text(err_text).size(13.0).color(palette.ink_primary),
                            ]
                            .spacing(8)
                            .align_y(Alignment::Center),
                            btns,
                        ]
                        .spacing(10),
                    )
                    .padding(14)
                    .width(Length::Fill)
                    .style(move |_| container::Style {
                        background: Some(Background::Color(with_alpha(palette.crimson, 0.10))),
                        border: Border {
                            color: with_alpha(palette.crimson, 0.32),
                            width: 1.0,
                            radius: RADIUS_MD.into(),
                        },
                        ..Default::default()
                    }),
                );
            }
        }

        if let Some(analysis) = active_analysis.filter(|a| a.has_content()) {
            // Editorial summary card
            let mut editorial = column![].spacing(12).width(Length::Fill);
            if !analysis.one_line_summary.is_empty() {
                editorial = editorial.push(
                    text(&analysis.one_line_summary)
                        .size(18.0)
                        .font(font_bold())
                        .color(palette.coral_bright),
                );
            }
            if !analysis.full_summary.is_empty() {
                editorial = editorial.push(
                    text(&analysis.full_summary)
                        .size(14.0)
                        .color(with_alpha(palette.ink_primary, 0.92)),
                );
            }
            if !analysis.key_takeaways.is_empty() {
                let mut bullets = column![].spacing(6);
                for point in &analysis.key_takeaways {
                    let dot = container(space::horizontal())
                        .width(Length::Fixed(5.0))
                        .height(Length::Fixed(5.0))
                        .style(move |_| container::Style {
                            background: Some(Background::Color(palette.coral)),
                            border: Border {
                                radius: RADIUS_PILL.into(),
                                ..Default::default()
                            },
                            ..Default::default()
                        });
                    bullets = bullets.push(
                        row![
                            container(dot).padding(Padding {
                                top: 6.0,
                                ..Padding::ZERO
                            }),
                            text(point).size(13.0).color(palette.ink_secondary),
                        ]
                        .spacing(8)
                        .align_y(Alignment::Start),
                    );
                }
                editorial = editorial.push(bullets);
            }
            col = col.push(
                container(editorial)
                    .padding(18)
                    .width(Length::Fill)
                    .style(card_container(palette, RADIUS_MD, false)),
            );

            // Facet chips
            if !analysis.facets.is_empty() {
                let chips: Vec<Element<'_, VideoDetailMessage>> = analysis
                    .facets
                    .iter()
                    .map(|facet| {
                        container(
                            row![
                                text(facet.key_display_name())
                                    .size(10.5)
                                    .font(font_semibold())
                                    .color(palette.coral_bright),
                                text(&facet.value)
                                    .size(12.0)
                                    .font(font_medium())
                                    .color(palette.ink_primary),
                            ]
                            .spacing(5)
                            .align_y(Alignment::Center),
                        )
                        .padding([5, 10])
                        .style(elevated_container(palette, RADIUS_PILL))
                        .into()
                    })
                    .collect();
                col = col.push(row(chips).spacing(8).wrap().vertical_spacing(8));
            }

            // Visual Highlights grid (高能看点)
            if !analysis.highlights.is_empty() {
                let cards: Vec<Element<'_, VideoDetailMessage>> = analysis
                    .highlights
                    .iter()
                    .map(|item| self.view_highlight_card(palette, item))
                    .collect();
                col = col.push(
                    column![
                        text("高能看点")
                            .size(14.5)
                            .font(font_semibold())
                            .color(palette.ink_primary),
                        row(cards).spacing(14).wrap().vertical_spacing(14),
                    ]
                    .spacing(10)
                    .width(Length::Fill),
                );
            }

            // Collapsible full timeline (完整时间线)
            if !analysis.events.is_empty() {
                let toggle_bar = button(
                    row![
                        text(format!("完整时间线（{} 幕）", analysis.events.len()))
                            .size(14.0)
                            .font(font_semibold())
                            .color(palette.ink_primary),
                        space::horizontal(),
                        icon(
                            if self.show_timeline {
                                Icon::ChevronUp
                            } else {
                                Icon::ChevronDown
                            },
                            13.0,
                            palette.ink_secondary,
                        ),
                    ]
                    .align_y(Alignment::Center)
                    .width(Length::Fill),
                )
                .width(Length::Fill)
                .padding([10, 14])
                .style(move |_, _| button::Style {
                    background: Some(Background::Color(palette.surface)),
                    text_color: palette.ink_primary,
                    border: Border {
                        color: palette.hairline,
                        width: 1.0,
                        radius: RADIUS_MD.into(),
                    },
                    ..Default::default()
                })
                .on_press(VideoDetailMessage::ToggleTimeline);

                let mut tl_col = column![toggle_bar].spacing(10).width(Length::Fill);
                if self.show_timeline {
                    let mut rows = column![].spacing(8).width(Length::Fill);
                    for ev in &analysis.events {
                        rows = rows.push(self.view_timeline_row(palette, ev));
                    }
                    tl_col = tl_col.push(rows);
                }
                col = col.push(tl_col);
            }
        } else if !has_active_job {
            col = col.push(
                container(
                    row![
                        icon(Icon::Sparkles, 15.0, palette.ink_muted),
                        text("暂无内容分析").size(13.0).color(palette.ink_muted),
                        space::horizontal(),
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center),
                )
                .padding(14)
                .width(Length::Fill)
                .style(card_container(palette, RADIUS_MD, false)),
            );
        }

        col.into()
    }

    fn view_highlight_card<'a>(
        &'a self,
        palette: CinemaPalette,
        item: &'a TimelineEventView,
    ) -> Element<'a, VideoDetailMessage> {
        let frame_path = format!(
            "/api/ios/v1/videos/{}/frame?ms={}&w=320",
            self.video_id,
            item.frame_ms().max(0)
        );
        let img = remote_image_box(
            palette,
            RemoteImageProps::new(self.images.get(&frame_path))
                .width(Length::Fixed(288.0))
                .height(Length::Fixed(162.0))
                .border_radius(RADIUS_SM)
                .content_fit(ContentFit::Cover)
                .placeholder_icon(Icon::Sparkles, 20.0),
        );
        let scrim = container(space::horizontal())
            .width(Length::Fixed(288.0))
            .height(Length::Fixed(162.0))
            .style(|_| container::Style {
                background: Some(Background::Gradient(card_bottom_scrim())),
                border: Border {
                    radius: RADIUS_SM.into(),
                    ..Default::default()
                },
                ..Default::default()
            });

        let overlay = column![
            space::vertical(),
            row![
                container(
                    text(item.formatted_start())
                        .size(11.0)
                        .font(font_bold())
                        .color(Color::WHITE),
                )
                .padding([3, 7])
                .style(move |_| container::Style {
                    background: Some(Background::Color(palette.coral)),
                    border: Border {
                        radius: 5.0.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
                space::horizontal(),
                icon(Icon::Play, 15.0, Color::from_rgba(1.0, 1.0, 1.0, 0.92)),
            ]
            .align_y(Alignment::Center)
            .padding(8),
        ]
        .width(Length::Fixed(288.0))
        .height(Length::Fixed(162.0));

        let heading = if item.title.is_empty() {
            &item.description
        } else {
            &item.title
        };
        let caption = if !item.highlight_reason.is_empty() {
            &item.highlight_reason
        } else {
            &item.description
        };

        let mut text_col = column![text(heading)
            .size(13.0)
            .font(font_semibold())
            .color(palette.ink_primary)
            .wrapping(text::Wrapping::None)]
        .spacing(3)
        .padding([0, 4]);
        if !caption.is_empty() {
            text_col = text_col.push(
                text(caption)
                    .size(CAPTION_SIZE)
                    .color(palette.ink_secondary),
            );
        }

        button(
            column![stack![img, scrim, overlay], text_col]
                .spacing(8)
                .width(Length::Fixed(288.0)),
        )
        .padding(8)
        .style(move |_, status| button::Style {
            background: Some(Background::Color(palette.surface)),
            text_color: palette.ink_primary,
            border: Border {
                color: if matches!(status, button::Status::Hovered) {
                    palette.hairline_bright
                } else {
                    palette.hairline
                },
                width: 1.0,
                radius: RADIUS_MD.into(),
            },
            ..Default::default()
        })
        .on_press(VideoDetailMessage::PlayAt {
            start_seconds: item.jump_seconds(),
            force_embedded: true,
        })
        .into()
    }

    fn view_timeline_row<'a>(
        &'a self,
        palette: CinemaPalette,
        ev: &'a TimelineEventView,
    ) -> Element<'a, VideoDetailMessage> {
        let title = if ev.title.is_empty() {
            format!("场景 #{}", ev.event_seq)
        } else {
            ev.title.clone()
        };
        let mut title_row = row![text(title)
            .size(13.0)
            .font(font_semibold())
            .color(palette.ink_primary)]
        .spacing(6)
        .align_y(Alignment::Center);

        if !ev.mood.is_empty() {
            title_row = title_row.push(
                container(
                    text(&ev.mood)
                        .size(10.5)
                        .color(palette.ink_secondary),
                )
                .padding([2, 6])
                .style(move |_| container::Style {
                    background: Some(Background::Color(palette.surface_highlight)),
                    border: Border {
                        radius: RADIUS_PILL.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }),
            );
        }

        let mut center = column![title_row].spacing(3).width(Length::Fill);
        if !ev.description.is_empty() {
            center = center.push(text(&ev.description).size(12.0).color(palette.ink_secondary));
        }

        button(
            row![
                container(
                    text(ev.formatted_start())
                        .size(METADATA_SIZE)
                        .font(font_medium())
                        .color(palette.coral_bright),
                )
                .width(Length::Fixed(58.0)),
                center,
                icon(Icon::Play, 13.0, palette.ink_muted),
            ]
            .spacing(12)
            .align_y(Alignment::Start)
            .width(Length::Fill),
        )
        .width(Length::Fill)
        .padding(12)
        .style(move |_, status| button::Style {
            background: Some(Background::Color(
                if matches!(status, button::Status::Hovered) {
                    palette.surface_elevated
                } else {
                    palette.surface
                },
            )),
            text_color: palette.ink_primary,
            border: Border {
                color: palette.hairline,
                width: 1.0,
                radius: RADIUS_SM.into(),
            },
            ..Default::default()
        })
        .on_press(VideoDetailMessage::PlayAt {
            start_seconds: ev.jump_seconds(),
            force_embedded: true,
        })
        .into()
    }

    fn view_video_qa_section(&self, palette: CinemaPalette) -> Element<'_, VideoDetailMessage> {
        let accent_bar = container(space::horizontal())
            .width(Length::Fixed(3.0))
            .height(Length::Fixed(18.0))
            .style(move |_| container::Style {
                background: Some(Background::Color(palette.coral)),
                border: Border {
                    radius: 2.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            });

        let mut header = row![
            accent_bar,
            text("影片问答")
                .size(SECTION_TITLE_SIZE)
                .font(font_bold())
                .color(palette.ink_primary),
            space::horizontal(),
        ]
        .spacing(10)
        .align_y(Alignment::Center);

        if !self.qa_turns.is_empty() {
            header = header.push(
                button(
                    text("清空")
                        .size(12.0)
                        .font(font_medium())
                        .color(palette.ink_secondary),
                )
                .padding([4, 10])
                .style(pill_button(palette, false))
                .on_press(VideoDetailMessage::ClearQa),
            );
        }

        let card_body: Element<'_, VideoDetailMessage> = if let Some(prep) =
            self.qa_prep.as_ref().filter(|p| !p.can_ask)
        {
            let mut banner = row![
                icon(Icon::Sparkles, 14.0, palette.ink_muted),
                text(qa_unavailable_label(&prep.unavailable_reason))
                    .size(13.0)
                    .color(palette.ink_secondary),
                space::horizontal(),
            ]
            .spacing(10)
            .align_y(Alignment::Center);

            if prep.unavailable_reason == "qa_disabled" {
                let mut enable_btn = button(
                    text(if self.is_enabling_qa {
                        "开启中…"
                    } else {
                        "开启影片问答"
                    })
                    .size(12.0)
                    .font(font_bold()),
                )
                .padding([6, 12])
                .style(coral_cta_button(palette));
                if !self.is_enabling_qa {
                    enable_btn = enable_btn.on_press(VideoDetailMessage::EnableVideoQa);
                }
                banner = banner.push(enable_btn);
            }
            banner.into()
        } else {
            let mut inner = column![].spacing(12).width(Length::Fill);

            for turn in &self.qa_turns {
                inner = inner.push(self.view_qa_turn(palette, turn));
            }

            if let Some(err) = self.qa_error.as_deref().filter(|s| !s.is_empty()) {
                inner = inner.push(text(err).size(12.0).color(palette.crimson));
            }

            let can_send = !self.qa_input.trim().is_empty() && !self.is_asking_qa;
            let mut input = text_input("提问本片内容、台词或画面细节…", &self.qa_input)
                .padding([8, 12])
                .size(13.5)
                .style(text_input_style(palette));
            if !self.is_asking_qa {
                input = input.on_input(VideoDetailMessage::QaInputChanged);
                if can_send {
                    input = input.on_submit(VideoDetailMessage::SubmitQa);
                }
            }

            let mut composer = row![input].spacing(8).align_y(Alignment::Center);
            if self.is_asking_qa {
                composer = composer.push(
                    text("思考中…")
                        .size(12.0)
                        .color(palette.coral_bright),
                );
                composer = composer.push(
                    button(text("停止").size(12.5).font(font_semibold()))
                        .padding([7, 12])
                        .style(danger_button(palette))
                        .on_press(VideoDetailMessage::CancelQa),
                );
            } else {
                let mut send_btn = button(
                    row![
                        icon(
                            Icon::Send,
                            11.5,
                            if can_send {
                                Color::WHITE
                            } else {
                                palette.ink_muted
                            },
                        ),
                        text("发送").size(12.5).font(font_bold()),
                    ]
                    .spacing(5)
                    .align_y(Alignment::Center),
                )
                .padding([7, 14])
                .style(coral_cta_button(palette));
                if can_send {
                    send_btn = send_btn.on_press(VideoDetailMessage::SubmitQa);
                }
                composer = composer.push(send_btn);
            }
            inner = inner.push(composer);
            inner.into()
        };

        column![
            header,
            container(card_body)
                .padding(14)
                .width(Length::Fill)
                .style(card_container(palette, RADIUS_MD, false)),
        ]
        .spacing(12)
        .width(Length::Fill)
        .into()
    }

    fn view_qa_turn<'a>(
        &'a self,
        palette: CinemaPalette,
        turn: &'a VideoQaTurnItem,
    ) -> Element<'a, VideoDetailMessage> {
        let mut turn_col = column![text(&turn.question)
            .size(13.0)
            .font(font_semibold())
            .color(palette.ink_primary)]
        .spacing(8)
        .width(Length::Fill);

        if !turn.answer.tool_steps.is_empty() {
            let steps: Vec<Element<'a, VideoDetailMessage>> = turn
                .answer
                .tool_steps
                .iter()
                .map(|step| {
                    let glyph = match step.tool.as_str() {
                        "search_subtitles" => Icon::Search,
                        "list_timeline_events" => Icon::Layers,
                        "inspect_video_frames" => Icon::Eye,
                        _ => Icon::Sparkles,
                    };
                    container(
                        row![
                            icon(glyph, 10.5, palette.ink_muted),
                            text(step.chip_label())
                                .size(11.0)
                                .color(palette.ink_secondary),
                        ]
                        .spacing(4)
                        .align_y(Alignment::Center),
                    )
                    .padding([3, 8])
                    .style(elevated_container(palette, RADIUS_PILL))
                    .into()
                })
                .collect();
            turn_col = turn_col.push(row(steps).spacing(6).wrap().vertical_spacing(6));
        }

        turn_col = turn_col.push(
            text(&turn.answer.answer)
                .size(13.5)
                .color(with_alpha(palette.ink_primary, 0.92)),
        );

        if !turn.answer.citations.is_empty() {
            let cites: Vec<Element<'a, VideoDetailMessage>> = turn
                .answer
                .citations
                .iter()
                .map(|cit| {
                    let mut cit_row = row![
                        icon(Icon::Play, 9.0, palette.coral_bright),
                        text(cit.formatted_start())
                            .size(11.5)
                            .font(font_semibold())
                            .color(palette.coral_bright),
                    ]
                    .spacing(5)
                    .align_y(Alignment::Center);
                    if !cit.label.is_empty() {
                        cit_row = cit_row.push(
                            text(&cit.label)
                                .size(11.0)
                                .color(palette.ink_secondary)
                                .wrapping(text::Wrapping::None),
                        );
                    }
                    button(cit_row)
                        .padding([4, 9])
                        .style(move |_, status| {
                            let alpha = if matches!(status, button::Status::Hovered) {
                                0.20
                            } else {
                                0.11
                            };
                            button::Style {
                                background: Some(Background::Color(with_alpha(
                                    palette.coral,
                                    alpha,
                                ))),
                                text_color: palette.coral_bright,
                                border: Border {
                                    color: with_alpha(palette.coral, 0.32),
                                    width: 0.8,
                                    radius: RADIUS_PILL.into(),
                                },
                                ..Default::default()
                            }
                        })
                        .on_press(VideoDetailMessage::PlayAt {
                            start_seconds: cit.jump_seconds(),
                            force_embedded: true,
                        })
                        .into()
                })
                .collect();
            turn_col = turn_col.push(row(cites).spacing(6).wrap().vertical_spacing(6));
        }

        container(turn_col)
            .padding(12)
            .width(Length::Fill)
            .style(elevated_container(palette, RADIUS_SM))
            .into()
    }

    fn view_bookmarks_section<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a VideoDetailResponse,
    ) -> Element<'a, VideoDetailMessage> {
        let header = section_header(
            palette,
            "片段书签",
            None,
            Some(SectionHeaderAction {
                label: "新建书签".to_string(),
                icon: Some(Icon::Bookmark),
                on_press: VideoDetailMessage::OpenAddBookmark,
            }),
        );

        let body: Element<'a, VideoDetailMessage> = if detail.bookmarks.is_empty() {
            text("暂无片段书签")
                .size(12.5)
                .color(palette.ink_muted)
                .into()
        } else {
            let mut list = column![].spacing(8).width(Length::Fill);
            for bm in &detail.bookmarks {
                let mut bm_text = column![text(&bm.title)
                    .size(13.0)
                    .font(font_semibold())
                    .color(palette.ink_primary)]
                .spacing(2)
                .width(Length::Fill);
                if !bm.note.is_empty() {
                    bm_text = bm_text.push(
                        text(&bm.note)
                            .size(CAPTION_SIZE)
                            .color(palette.ink_secondary),
                    );
                }

                let jump = button(
                    row![
                        container(
                            text(bm.formatted_time())
                                .size(METADATA_SIZE)
                                .font(font_medium())
                                .color(palette.coral_bright),
                        )
                        .width(Length::Fixed(58.0)),
                        bm_text,
                    ]
                    .spacing(10)
                    .align_y(Alignment::Center)
                    .width(Length::Fill),
                )
                .width(Length::Fill)
                .padding(0)
                .style(|_, _| button::Style::default())
                .on_press(VideoDetailMessage::PlayAt {
                    start_seconds: bm.start_seconds(),
                    force_embedded: true,
                });

                let del = button(icon(Icon::Trash, 13.0, palette.ink_muted))
                    .padding(6)
                    .style(|_, _| button::Style::default())
                    .on_press(VideoDetailMessage::DeleteBookmark {
                        id: bm.id,
                        revision: bm.revision,
                    });

                list = list.push(
                    container(row![jump, del].spacing(10).align_y(Alignment::Center))
                        .padding(11)
                        .width(Length::Fill)
                        .style(card_container(palette, RADIUS_SM, false)),
                );
            }
            list.into()
        };

        column![header, body].spacing(12).width(Length::Fill).into()
    }

    fn view_synopsis_card<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a VideoDetailResponse,
    ) -> Element<'a, VideoDetailMessage> {
        column![
            section_header::<VideoDetailMessage>(palette, "影片简介", None, None),
            container(
                text(&detail.description)
                    .size(13.5)
                    .color(palette.ink_secondary),
            )
            .padding(16)
            .width(Length::Fill)
            .style(card_container(palette, RADIUS_MD, false)),
        ]
        .spacing(10)
        .width(Length::Fill)
        .into()
    }

    fn view_people_and_collections<'a>(
        &'a self,
        palette: CinemaPalette,
        detail: &'a VideoDetailResponse,
    ) -> Element<'a, VideoDetailMessage> {
        let mut chips: Vec<Element<'a, VideoDetailMessage>> = Vec::new();
        for person in &detail.people {
            let avatar_path = format!("/api/ios/v1/thumb/person/{}", person.id);
            let avatar = remote_image_box(
                palette,
                RemoteImageProps::new(self.images.get(&avatar_path))
                    .width(Length::Fixed(24.0))
                    .height(Length::Fixed(24.0))
                    .border_radius(RADIUS_PILL)
                    .content_fit(ContentFit::Cover)
                    .placeholder_icon(Icon::User, 12.0),
            );
            chips.push(
                container(
                    row![
                        avatar,
                        text(&person.name)
                            .size(12.5)
                            .font(font_medium())
                            .color(palette.ink_primary),
                    ]
                    .spacing(8)
                    .align_y(Alignment::Center),
                )
                .padding([6, 10])
                .style(elevated_container(palette, 20.0))
                .into(),
            );
        }
        for col_item in &detail.collections {
            chips.push(
                container(
                    row![
                        icon(Icon::Layers, 12.0, palette.coral_bright),
                        text(&col_item.name)
                            .size(12.5)
                            .font(font_medium())
                            .color(palette.ink_primary),
                    ]
                    .spacing(6)
                    .align_y(Alignment::Center),
                )
                .padding([6, 12])
                .style(elevated_container(palette, 20.0))
                .into(),
            );
        }

        column![
            section_header::<VideoDetailMessage>(palette, "人物与合集", None, None),
            row(chips).spacing(10).wrap().vertical_spacing(10),
        ]
        .spacing(12)
        .width(Length::Fill)
        .into()
    }

    fn view_similar_rail<'a>(
        &'a self,
        palette: CinemaPalette,
        similar: &'a [VideoCard],
        is_local: bool,
    ) -> Element<'a, VideoDetailMessage> {
        let cards = similar
            .iter()
            .map(|item| {
                let hovered = self.hovered_similar_id == Some(item.id);
                let props = video_card_to_props(
                    item,
                    &self.images,
                    224.0,
                    is_local,
                    hovered,
                    false,
                    None,
                );
                video_poster_card(
                    palette,
                    &props,
                    VideoCardCallbacks {
                        on_open_detail: Some(VideoDetailMessage::OpenSimilarDetail(item.id)),
                        on_play: Some(VideoDetailMessage::PlaySimilar(item.id)),
                        on_hover_enter: Some(VideoDetailMessage::SimilarHover(Some(item.id))),
                        on_hover_exit: Some(VideoDetailMessage::SimilarHover(None)),
                        ..Default::default()
                    },
                )
            })
            .collect();

        horizontal_rail(
            palette,
            HorizontalRailProps::new(self.similar_rail_id.clone(), "相似影片").paddles(
                VideoDetailMessage::SimilarRailScrollLeft,
                VideoDetailMessage::SimilarRailScrollRight,
            ),
            cards,
        )
    }

    fn view_edit_metadata_modal<'a>(
        &'a self,
        palette: CinemaPalette,
        m: &'a EditMetadataModal,
    ) -> Element<'a, VideoDetailMessage> {
        let mut save_btn = button(
            text(if m.is_saving { "保存中…" } else { "保存" })
                .size(13.0)
                .font(font_semibold()),
        )
        .padding([7, 16])
        .style(coral_cta_button(palette));
        if !m.is_saving {
            save_btn = save_btn.on_press(VideoDetailMessage::SaveMetadata);
        }

        container(
            column![
                text("编辑影片资料")
                    .size(SHEET_TITLE_SIZE)
                    .font(font_bold())
                    .color(palette.ink_primary),
                text_input("片名", &m.title)
                    .on_input(VideoDetailMessage::EditTitleChanged)
                    .padding([8, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                text_input("原名（可选）", &m.original_title)
                    .on_input(VideoDetailMessage::EditOriginalTitleChanged)
                    .padding([8, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                text_input("年份（例如 2024）", &m.year)
                    .on_input(VideoDetailMessage::EditYearChanged)
                    .padding([8, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                text_input("影片简介（可选）", &m.description)
                    .on_input(VideoDetailMessage::EditDescriptionChanged)
                    .padding([10, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                row![
                    space::horizontal(),
                    button(text("取消").size(13.0).font(font_medium()))
                        .padding([7, 14])
                        .style(pill_button(palette, false))
                        .on_press(VideoDetailMessage::CloseEditMetadata),
                    save_btn,
                ]
                .spacing(10)
                .align_y(Alignment::Center),
            ]
            .spacing(12)
            .width(Length::Fill),
        )
        .width(Length::Fixed(460.0))
        .padding(22)
        .style(modal_container(palette))
        .into()
    }

    fn view_add_bookmark_modal<'a>(
        &'a self,
        palette: CinemaPalette,
        m: &'a AddBookmarkModal,
    ) -> Element<'a, VideoDetailMessage> {
        let can_add = !m.title.trim().is_empty() && !m.is_saving;
        let mut add_btn = button(
            text(if m.is_saving { "添加中…" } else { "添加" })
                .size(13.0)
                .font(font_semibold()),
        )
        .padding([7, 16])
        .style(coral_cta_button(palette));
        if can_add {
            add_btn = add_btn.on_press(VideoDetailMessage::SubmitBookmark);
        }

        container(
            column![
                text("新建片段书签")
                    .size(SHEET_TITLE_SIZE)
                    .font(font_bold())
                    .color(palette.ink_primary),
                text_input("书签标题", &m.title)
                    .on_input(VideoDetailMessage::BookmarkTitleChanged)
                    .padding([8, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                text_input("起始秒数（例如 125）", &m.seconds)
                    .on_input(VideoDetailMessage::BookmarkSecondsChanged)
                    .padding([8, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                text_input("备注（可选）", &m.note)
                    .on_input(VideoDetailMessage::BookmarkNoteChanged)
                    .padding([8, 12])
                    .size(13.0)
                    .style(text_input_style(palette)),
                row![
                    space::horizontal(),
                    button(text("取消").size(13.0).font(font_medium()))
                        .padding([7, 14])
                        .style(pill_button(palette, false))
                        .on_press(VideoDetailMessage::CloseAddBookmark),
                    add_btn,
                ]
                .spacing(10)
                .align_y(Alignment::Center),
            ]
            .spacing(12)
            .width(Length::Fill),
        )
        .width(Length::Fixed(400.0))
        .padding(22)
        .style(modal_container(palette))
        .into()
    }
}

fn action_pill<'a>(
    palette: CinemaPalette,
    glyph: Icon,
    label: &'a str,
    tint: Color,
    msg: VideoDetailMessage,
) -> Element<'a, VideoDetailMessage> {
    button(
        row![
            icon(glyph, 13.0, tint),
            text(label)
                .size(CARD_TITLE_SIZE - 1.0)
                .font(font_semibold())
                .color(palette.ink_primary),
        ]
        .spacing(6)
        .align_y(Alignment::Center),
    )
    .padding([9, 13])
    .style(pill_button(palette, false))
    .on_press(msg)
    .into()
}

fn qa_unavailable_label(reason: &str) -> &'static str {
    match reason {
        "qa_disabled" => "影片问答未开启",
        "analysis_and_subtitle_missing" => "需先生成字幕或运行内容分析",
        "source_unavailable" => "原片暂不可访问",
        _ => "需先在设置中配置 AI 模型",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn five_star_half_step_rating_math_matches_macos() {
        // Fresh click on star 1..=5 sets full score (2, 4, 6, 8, 10)
        assert_eq!(next_half_step_rating(0.0, 1), 2.0);
        assert_eq!(next_half_step_rating(0.0, 3), 6.0);
        assert_eq!(next_half_step_rating(0.0, 4), 8.0);
        assert_eq!(next_half_step_rating(0.0, 5), 10.0);

        // Clicking an already-full star toggles to its half-step (full - 1)
        assert_eq!(next_half_step_rating(8.0, 4), 7.0);
        assert_eq!(next_half_step_rating(10.0, 5), 9.0);
        assert_eq!(next_half_step_rating(2.0, 1), 1.0);

        // Clicking a half-step star again restores full
        assert_eq!(next_half_step_rating(7.0, 4), 8.0);
        assert_eq!(next_half_step_rating(9.0, 5), 10.0);

        // Switching to a different star sets full
        assert_eq!(next_half_step_rating(7.0, 5), 10.0);
    }

    #[test]
    fn qa_session_expired_409_clears_session_id() {
        let mut st = VideoDetailState::new(9);
        st.qa_session_id = "sess-old".to_string();
        st.qa_active_request_id = Some("req-1".to_string());
        st.is_asking_qa = true;
        let vault = std::sync::Arc::new(cineinsight_core::vault::InMemoryVault::new());
        let api = ApiClient::new(cineinsight_core::config::ServerProfile::local_default(), vault)
            .expect("api client");

        let (_task, intents) = st.update(
            VideoDetailMessage::QaAnswerFinished {
                session_seq: st.session_seq,
                request_id: "req-1".to_string(),
                question: "who is talking?".to_string(),
                result: Err(ApiError::HttpStatus {
                    status: 409,
                    code: "video_qa_session_expired".to_string(),
                    message: "会话已过期".to_string(),
                }),
            },
            &api,
        );
        assert!(st.qa_session_id.is_empty());
        assert!(!st.is_asking_qa);
        assert_eq!(st.qa_error.as_deref(), Some("会话已过期"));
        assert!(intents.is_empty());
    }

    #[test]
    fn stale_cross_video_responses_are_ignored_and_do_not_revive_polling() {
        let vault = std::sync::Arc::new(cineinsight_core::vault::InMemoryVault::new());
        let api = ApiClient::new(cineinsight_core::config::ServerProfile::local_default(), vault)
            .expect("api client");

        let mut st = VideoDetailState::new(0);
        let _ = st.open_video(10, &api);
        let seq_a = st.session_seq;

        // Navigate to video B while video A's async loads / polls are still in flight.
        let _ = st.open_video(20, &api);
        assert_eq!(st.video_id, 20);
        assert_ne!(st.session_seq, seq_a);

        // Stale DetailLoaded from video A must not overwrite video B.
        let mut detail_a = VideoDetailResponse::default();
        detail_a.video.id = 10;
        detail_a.video.name = "Video A".to_string();
        let (_t, intents) = st.update(
            VideoDetailMessage::DetailLoaded {
                session_seq: seq_a,
                result: Ok(Box::new(detail_a)),
            },
            &api,
        );
        assert!(st.detail.is_none());
        assert!(st.is_loading);
        assert!(intents.is_empty());

        // Stale AnalysisLoaded with a running job from video A must not revive 2s polling.
        let running_payload = VideoContentAnalysisPayload {
            analysis: None,
            jobs: vec![ContentAnalysisJob {
                id: 77,
                video_id: 10,
                status: "running".to_string(),
                ..Default::default()
            }],
            ..Default::default()
        };
        let (_t, intents) = st.update(
            VideoDetailMessage::AnalysisLoaded {
                session_seq: seq_a,
                result: Ok(Box::new(running_payload)),
            },
            &api,
        );
        assert!(st.analysis_payload.is_none());
        assert!(!st.has_active_job());
        assert!(intents.is_empty());

        // Stale QaPrepLoaded & AnalysisActionFinished & TrashFinished must not corrupt video B.
        let (_t, intents) = st.update(
            VideoDetailMessage::QaPrepLoaded {
                session_seq: seq_a,
                result: Ok(Box::new(VideoQaPreparation {
                    video_id: 10,
                    can_ask: true,
                    ..Default::default()
                })),
            },
            &api,
        );
        assert!(st.qa_prep.is_none());
        assert!(intents.is_empty());

        let (_t, intents) = st.update(
            VideoDetailMessage::AnalysisActionFinished {
                session_seq: seq_a,
                toast: "stale".to_string(),
                clear_cached: false,
                result: Ok(ContentAnalysisActionResponse::default()),
            },
            &api,
        );
        assert!(intents.is_empty());

        let (_t, intents) = st.update(
            VideoDetailMessage::TrashFinished {
                session_seq: seq_a,
                result: Ok(true),
            },
            &api,
        );
        assert!(!intents
            .iter()
            .any(|i| matches!(i, AppIntent::CloseVideoDetail)));
    }

    #[test]
    fn close_tears_down_polling_cancels_qa_and_rejects_late_responses() {
        let vault = std::sync::Arc::new(cineinsight_core::vault::InMemoryVault::new());
        let api = ApiClient::new(cineinsight_core::config::ServerProfile::local_default(), vault)
            .expect("api client");

        let mut st = VideoDetailState::new(0);
        let _ = st.open_video(42, &api);
        let active_seq = st.session_seq;

        // Populate an active running job and submit an in-flight QA question.
        let running_payload = VideoContentAnalysisPayload {
            analysis: None,
            jobs: vec![ContentAnalysisJob {
                id: 88,
                video_id: 42,
                status: "running".to_string(),
                ..Default::default()
            }],
            ..Default::default()
        };
        let _ = st.update(
            VideoDetailMessage::AnalysisLoaded {
                session_seq: active_seq,
                result: Ok(Box::new(running_payload.clone())),
            },
            &api,
        );
        assert!(st.has_active_job());

        st.qa_input = "这个场景发生了什么？".to_string();
        let (_qa_task, _) = st.update(VideoDetailMessage::SubmitQa, &api);
        assert!(st.is_asking_qa);
        assert!(st.qa_active_request_id.is_some());
        assert!(st.qa_abort_handle.is_some());
        assert!(!st.qa_abort_handle.as_ref().unwrap().is_aborted());

        // Closing cancels QA, stops polling, and bumps session_seq.
        let _cancel_task = st.close(&api);
        assert_eq!(st.video_id, 0);
        assert!(!st.has_active_job());
        assert!(st.analysis_payload.is_none());
        assert!(!st.is_asking_qa);
        assert!(st.qa_active_request_id.is_none());
        assert!(st.qa_abort_handle.is_none());
        assert_ne!(st.session_seq, active_seq);

        // Late-arriving analysis response from the closed session cannot revive polling.
        let _ = st.update(
            VideoDetailMessage::AnalysisLoaded {
                session_seq: active_seq,
                result: Ok(Box::new(running_payload)),
            },
            &api,
        );
        assert!(!st.has_active_job());
        assert!(st.analysis_payload.is_none());
    }
}
