use std::collections::{HashMap, HashSet, VecDeque};

use cineinsight_core::models::VideoCard;
use cineinsight_core::ApiClient;
use cineinsight_ui::{VideoCardAspect, VideoCardProps, VideoCardTag};
use iced::widget::image;
use iced::Task;

const MAX_LOCAL_HANDLES: usize = 420;

/// Lightweight view-local store bridging `ApiClient::load_image` -> `iced::widget::image::Handle`
/// with in-flight deduplication and bounded eviction.
#[derive(Debug, Default)]
pub struct ImageStore {
    handles: HashMap<String, image::Handle>,
    order: VecDeque<String>,
    in_flight: HashSet<String>,
}

impl ImageStore {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn get(&self, path: &str) -> Option<image::Handle> {
        self.handles.get(path).cloned()
    }

    pub fn clear(&mut self) {
        self.handles.clear();
        self.order.clear();
        self.in_flight.clear();
    }

    pub fn on_loaded(&mut self, path: String, handle: Option<image::Handle>) {
        self.in_flight.remove(&path);
        if let Some(h) = handle {
            if !self.handles.contains_key(&path) {
                self.order.push_back(path.clone());
            }
            self.handles.insert(path, h);
            while self.handles.len() > MAX_LOCAL_HANDLES {
                if let Some(oldest) = self.order.pop_front() {
                    self.handles.remove(&oldest);
                } else {
                    break;
                }
            }
        }
    }

    /// Schedules asynchronous authenticated fetches for every uncached, non-in-flight path.
    pub fn request_paths<M: Send + 'static>(
        &mut self,
        api: &ApiClient,
        paths: impl IntoIterator<Item = String>,
        map_msg: fn(String, Option<image::Handle>) -> M,
    ) -> Task<M> {
        let mut tasks = Vec::new();
        for path in paths {
            if path.is_empty() || self.handles.contains_key(&path) || !self.in_flight.insert(path.clone()) {
                continue;
            }
            let client = api.clone();
            tasks.push(Task::perform(
                async move {
                    let decoded = client.load_image(&path).await;
                    let handle =
                        decoded.map(|d| image::Handle::from_rgba(d.width, d.height, d.rgba));
                    (path, handle)
                },
                move |(p, h)| map_msg(p, h),
            ));
        }
        Task::batch(tasks)
    }
}

/// Converts a `cineinsight_core::models::VideoCard` into self-contained `cineinsight_ui::VideoCardProps`.
pub fn video_card_to_props(
    video: &VideoCard,
    thumb: Option<image::Handle>,
    card_width: f32,
    is_local: bool,
    hovered: bool,
    menu_open: bool,
) -> VideoCardProps {
    VideoCardProps {
        id: video.id,
        title: video.effective_title(),
        year: (video.year > 0).then_some(video.year as u32),
        duration: video.duration,
        watch_position: video.watch_position,
        width: video.width.max(0) as u32,
        height: video.height.max(0) as u32,
        size_bytes: video.size.max(0) as u64,
        rating: video.rating,
        is_watched: video.watched,
        is_favorite: video.favorite,
        resumable: video.resumable,
        tags: video
            .tags
            .iter()
            .map(|t| VideoCardTag {
                name: t.name.clone(),
                color: (!t.color.is_empty()).then(|| t.color.clone()),
            })
            .collect(),
        custom_subtitle: None,
        thumb,
        aspect: VideoCardAspect::Landscape16x9,
        card_width,
        is_local,
        hovered,
        menu_open,
    }
}
