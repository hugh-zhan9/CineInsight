//! STARVEIL Media Browsing Views:
//! - [`home`]: Full-bleed Hero Carousel, empty onboarding hero, and 5 stacked cinema shelves.
//! - [`library`]: Videos (`片库`) + Photos (`图库`) filterable grids, cursor pagination, tag editor & trash confirm.
//! - [`photo_viewer`]: Full-stage black-canvas photo lightbox with lossless 90° rotate & keyboard controls.
//! - [`video_detail`]: Hero, action deck, 5-star half-step rating, tags + pending AI tags,
//!   Humanized Film Guide, Interactive Video QA, bookmarks, synopsis, people/collections, similar rail.
//! - [`explore`]: Gallery discovery (`画廊发现`) + Short Feed (`随心连播`).

pub mod explore;
pub mod home;
pub mod image_store;
pub mod library;
pub mod photo_viewer;
pub mod video_detail;

pub use explore::{
    ExploreMessage, ExploreModeTab, ExploreScopeOption, ExploreState, ShortFeedHistory,
    SHORT_FEED_MAX_EXCLUDE,
};
pub use home::{build_hero_slides, HomeMessage, HomeState};
pub use image_store::ImageStore;
pub use library::{
    smart_view_for_pill, LibraryMediaTab, LibraryMessage, LibraryState, TagPickerOption,
    VideoSortOption, PRIMARY_VIDEO_FILTERS,
};
pub use photo_viewer::{PhotoViewerMessage, PhotoViewerState, PhotoViewerUpdate};
pub use video_detail::{
    next_half_step_rating, AnalysisQualityTier, VideoDetailMessage, VideoDetailState,
    VideoQaTurnItem,
};
