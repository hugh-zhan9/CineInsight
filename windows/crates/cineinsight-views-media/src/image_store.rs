use std::collections::{HashMap, HashSet};

use cineinsight_core::models::{MediaTag, VideoCard};
use cineinsight_core::ApiClient;
use cineinsight_ui::components::{VideoCardAspect, VideoCardProps, VideoCardTag};
use cineinsight_ui::intent::{AppIntent, OverlayKind, ToastLevel};
use iced::widget::image;
use iced::Task;

/// Per-view decoded Iced image handle store with in-flight deduplication and negative caching.
/// Backing bytes are shared with `cineinsight_core::ImageCache` via `ApiClient::load_image`.
#[derive(Default)]
pub struct ImageStore {
    handles: HashMap<String, image::Handle>,
    in_flight: HashSet<String>,
    failed: HashSet<String>,
}

impl ImageStore {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn get(&self, path: &str) -> Option<image::Handle> {
        self.handles.get(path).cloned()
    }

    /// Requests an authenticated remote image if not already cached, in-flight, or failed.
    pub fn request<M: Send + 'static>(
        &mut self,
        api: &ApiClient,
        path: String,
        map: fn(String, Option<image::Handle>) -> M,
    ) -> Task<M> {
        if path.is_empty()
            || self.handles.contains_key(&path)
            || self.in_flight.contains(&path)
            || self.failed.contains(&path)
        {
            return Task::none();
        }
        self.in_flight.insert(path.clone());
        let api = api.clone();
        Task::perform(
            async move {
                let handle = api
                    .load_image(&path)
                    .await
                    .map(|img| image::Handle::from_rgba(img.width, img.height, img.rgba));
                (path, handle)
            },
            move |(path, handle)| map(path, handle),
        )
    }

    /// Batches multiple remote image fetch requests with deduplication.
    pub fn request_many<M: Send + 'static>(
        &mut self,
        api: &ApiClient,
        paths: impl IntoIterator<Item = String>,
        map: fn(String, Option<image::Handle>) -> M,
    ) -> Task<M> {
        let mut tasks = Vec::new();
        for path in paths {
            if !path.is_empty()
                && !self.handles.contains_key(&path)
                && !self.in_flight.contains(&path)
                && !self.failed.contains(&path)
            {
                tasks.push(self.request(api, path, map));
            }
        }
        if tasks.is_empty() {
            Task::none()
        } else {
            Task::batch(tasks)
        }
    }

    /// Records the completion of a remote image fetch.
    pub fn on_loaded(&mut self, path: String, handle: Option<image::Handle>) {
        self.in_flight.remove(&path);
        match handle {
            Some(h) => {
                self.failed.remove(&path);
                self.handles.insert(path, h);
            }
            None => {
                self.failed.insert(path);
            }
        }
    }

    /// Evicts any cached/in-flight/failed entries whose path contains `needle` (e.g. after image rotate).
    pub fn evict_matching(&mut self, needle: &str) {
        self.handles.retain(|k, _| !k.contains(needle));
        self.in_flight.retain(|k| !k.contains(needle));
        self.failed.retain(|k| !k.contains(needle));
    }

    /// Clears all handles and negative-cache entries (e.g. on server profile switch).
    pub fn clear(&mut self) {
        self.handles.clear();
        self.in_flight.clear();
        self.failed.clear();
    }
}

/// Converts a `cineinsight_core::models::VideoCard` into self-contained `VideoCardProps`.
pub fn video_card_to_props(
    video: &VideoCard,
    images: &ImageStore,
    card_width: f32,
    is_local: bool,
    hovered: bool,
    menu_open: bool,
    custom_subtitle: Option<String>,
) -> VideoCardProps {
    let thumb_path = video.landscape_thumb_path();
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
        custom_subtitle,
        thumb: images.get(&thumb_path),
        aspect: VideoCardAspect::Landscape16x9,
        card_width,
        is_local,
        hovered,
        menu_open,
    }
}

/// Converts `MediaTag` slices into `cineinsight_ui::TagChipProps`.
pub fn media_tag_to_chip_props(tag: &MediaTag, removable: bool) -> cineinsight_ui::TagChipProps {
    cineinsight_ui::TagChipProps {
        id: tag.id,
        name: tag.name.clone(),
        color_hex: (!tag.color.is_empty()).then(|| tag.color.clone()),
        removable,
    }
}

/// Maps an `ApiError` into the appropriate `AppIntent` (AuthGate sheet vs error toast).
pub fn error_to_intents(err: &cineinsight_core::ApiError) -> Vec<AppIntent> {
    if err.is_auth_required() {
        vec![AppIntent::OpenOverlay(OverlayKind::AuthGate)]
    } else {
        vec![AppIntent::ShowToast {
            text: err.to_string(),
            level: ToastLevel::Error,
        }]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn image_store_handles_caching_negative_cache_and_eviction() {
        let mut store = ImageStore::new();
        let h = image::Handle::from_rgba(1, 1, vec![255, 255, 255, 255]);
        store.on_loaded("/api/ios/v1/thumb/image/42".to_string(), Some(h));
        store.on_loaded("/api/ios/v1/thumb/image/99".to_string(), None);

        assert!(store.get("/api/ios/v1/thumb/image/42").is_some());
        assert!(store.get("/api/ios/v1/thumb/image/99").is_none());
        assert!(store.failed.contains("/api/ios/v1/thumb/image/99"));

        store.evict_matching("/image/42");
        assert!(store.get("/api/ios/v1/thumb/image/42").is_none());

        store.clear();
        assert!(store.failed.is_empty());
    }
}
