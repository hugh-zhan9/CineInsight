pub mod components;
pub mod formatting;
pub mod icons;
pub mod intent;
pub mod theme;

pub use components::{
    empty_state, horizontal_rail, modal_overlay, photo_card, popover_overlay, qr_code_box,
    qr_code_box_styled, qr_code_data, rail_scroll_left, rail_scroll_right, remote_image_box,
    section_header, tag_chip, toast_overlay, trash_confirm_dialog, video_poster_card,
    video_tag_editor_sheet, EmptyStateAction, EmptyStateProps, HorizontalRailProps,
    PhotoCardCallbacks, PhotoCardProps, PopoverAnchor, RemoteImageProps, SectionHeaderAction,
    TagChipProps, ToastProps, TrashDialogProps, VideoCardAspect, VideoCardCallbacks,
    VideoCardProps, VideoCardTag, VideoTagEditorCallbacks, VideoTagEditorProps, RAIL_SCROLL_STEP,
};
pub use formatting::{
    clean_display_tag_items, clean_display_tags, clean_title, detect_av_code, format_bytes,
    format_duration, format_duration_ms, format_resume_subtitle, format_speed, format_timecode,
    is_4k_plus, is_hd_plus, resolution_badge, short_date,
};
pub use icons::{icon, icon_native, Icon};
pub use intent::{
    AppIntent, AppSection, DaemonServiceAction, DirectoryKind, OverlayKind, PlayerLaunchRequest,
    ToastLevel, VideoFilterPill,
};
pub use theme::{
    canvas_container, capsule_text_input_style, card_bottom_scrim, card_container,
    coral_cta_button, coral_gradient, coral_pill_button, danger_button, default_font,
    elevated_container, font_bold, font_medium, font_mono, font_regular, font_semibold,
    frosted_hero_button, ghost_icon_button, hairline_rule, hero_bottom_gradient,
    hero_leading_gradient, hero_top_vignette, meta_badge_container, modal_container,
    parse_hex_color, pill_button, popover_container, primary_cta_button, progress_bar_style,
    rating_badge_container, rgb_hex, rgba_hex, scrollable_style, sidebar_container, slider_style,
    subtle_button, surface_container, text_input_style, window_caption_button, with_alpha,
    CinemaPalette, BODY_SIZE, CAPTION_SIZE, CARD_TITLE_SIZE, DETAIL_TITLE_SIZE,
    HERO_EMPTY_TITLE_SIZE, HERO_TITLE_SIZE, METADATA_SIZE, RADIUS_LG, RADIUS_MD, RADIUS_PILL,
    RADIUS_SM, RADIUS_XL, SECTION_TITLE_SIZE, SHEET_TITLE_SIZE, TOP_BAR_HEIGHT,
    WINDOW_DEFAULT_HEIGHT, WINDOW_DEFAULT_WIDTH, WINDOW_MIN_HEIGHT, WINDOW_MIN_WIDTH,
};
