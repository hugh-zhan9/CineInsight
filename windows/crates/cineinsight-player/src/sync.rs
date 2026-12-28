//! Pure, deterministic playback progress-sync, HUD auto-hide, and subtitle-generation polling
//! state machines matching `macos/CineInsightMac/Player/EmbeddedPlayerViews.swift` & #10 Section 4.

use std::time::{Duration, Instant};

use cineinsight_core::models::detail::SubtitleGenerationStatus;

pub const TELEMETRY_POLL_INTERVAL: Duration = Duration::from_millis(350);
pub const PERIODIC_REPORT_INTERVAL: Duration = Duration::from_secs(10);
pub const SUBGEN_POLL_INTERVAL: Duration = Duration::from_millis(2500);
pub const HUD_AUTO_HIDE_DURATION: Duration = Duration::from_millis(3200);

pub const MIN_PERIODIC_DELTA_SECS: f64 = 2.0;
pub const COMPLETED_RATIO_THRESHOLD: f64 = 0.94;
pub const COMPLETED_MIN_DURATION_SECS: f64 = 10.0;
pub const MIN_CLOSE_SYNC_POSITION_SECS: f64 = 1.0;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProgressReport {
    pub video_id: u64,
    pub position: f64,
    pub duration: f64,
    pub completed: bool,
}

/// Computes watched completion flag: `eof || (duration > 10.0 && pos / duration >= 0.94)`.
pub fn compute_completed(position: f64, duration: f64, eof_reached: bool) -> bool {
    if eof_reached {
        return true;
    }
    if duration > COMPLETED_MIN_DURATION_SECS && position.is_finite() && duration.is_finite() {
        (position.max(0.0) / duration) >= COMPLETED_RATIO_THRESHOLD
    } else {
        false
    }
}

/// Matches `EmbeddedPlayerViews.swift:981`: refresh subtitle/audio track lists on tick 3 and
/// every 8th 350ms telemetry tick thereafter.
pub const fn should_refresh_tracks(tick: u64) -> bool {
    tick == 3 || (tick > 0 && tick.is_multiple_of(8))
}

/// Matches `EmbeddedPlayerViews.swift:999`: auto-hide HUD after 3.2s idle unless paused,
/// scrubbing, or any popover is open.
pub fn should_auto_hide_hud(
    hud_visible: bool,
    is_paused: bool,
    is_scrubbing: bool,
    popover_open: bool,
    elapsed_since_interaction: Duration,
) -> bool {
    hud_visible
        && !is_paused
        && !is_scrubbing
        && !popover_open
        && elapsed_since_interaction >= HUD_AUTO_HIDE_DURATION
}

/// Tracks playback watch-progress reporting cadence for an active player session.
#[derive(Debug, Clone)]
pub struct ProgressSyncTracker {
    video_id: u64,
    fallback_duration: f64,
    is_prepared: bool,
    last_reported_pos: f64,
    last_reported_at: Option<Instant>,
    was_paused: bool,
    eof_reported: bool,
}

impl ProgressSyncTracker {
    pub fn new(video_id: u64, fallback_duration: f64) -> Self {
        Self {
            video_id,
            fallback_duration: if fallback_duration.is_finite() && fallback_duration > 0.0 {
                fallback_duration
            } else {
                0.0
            },
            is_prepared: false,
            last_reported_pos: -1.0,
            last_reported_at: None,
            was_paused: false,
            eof_reported: false,
        }
    }

    pub fn mark_prepared(&mut self) {
        self.is_prepared = true;
    }

    pub fn is_prepared(&self) -> bool {
        self.is_prepared
    }

    /// Synchronizes tracked pause state after an immediate UI pause/resume action so the next
    /// 350ms telemetry tick does not emit a duplicate pause-edge sync.
    pub fn set_paused_state(&mut self, paused: bool) {
        self.was_paused = paused;
    }

    /// Evaluates a 350ms telemetry tick and returns a `ProgressReport` if an immediate (pause /
    /// EOF) or periodic (every 10s with `|pos - last| >= 2.0s`) sync should fire.
    pub fn evaluate_tick(
        &mut self,
        now: Instant,
        position: f64,
        duration: f64,
        paused: bool,
        eof_reached: bool,
    ) -> Option<ProgressReport> {
        let just_paused = !self.was_paused && paused;
        self.was_paused = paused;

        if eof_reached && !self.eof_reported {
            self.eof_reported = true;
            return self.build_report(now, position, duration, true, true);
        }
        if !eof_reached {
            self.eof_reported = false;
        }
        if just_paused {
            return self.build_report(now, position, duration, false, true);
        }

        let due = self
            .last_reported_at
            .is_none_or(|last| now.saturating_duration_since(last) >= PERIODIC_REPORT_INTERVAL);
        if due {
            return self.build_report(now, position, duration, false, false);
        }
        None
    }

    /// Produces an explicit forced progress report (used on scrub end, external player handoff).
    pub fn force_report(
        &mut self,
        now: Instant,
        position: f64,
        duration: f64,
        eof_reached: bool,
    ) -> Option<ProgressReport> {
        self.build_report(now, position, duration, eof_reached, true)
    }

    /// Produces the final progress sync payload when closing the player (`pos >= 1.0`).
    pub fn build_close_report(&self, position: f64, duration: f64) -> Option<ProgressReport> {
        if !self.is_prepared {
            return None;
        }
        let pos = if position.is_finite() {
            position.max(0.0)
        } else {
            0.0
        };
        let dur = self.effective_duration(duration);
        if dur <= 0.0 || pos < MIN_CLOSE_SYNC_POSITION_SECS {
            return None;
        }
        Some(ProgressReport {
            video_id: self.video_id,
            position: pos,
            duration: dur,
            completed: compute_completed(pos, dur, false),
        })
    }

    fn effective_duration(&self, live_duration: f64) -> f64 {
        let live = if live_duration.is_finite() && live_duration > 0.0 {
            live_duration
        } else {
            0.0
        };
        live.max(self.fallback_duration)
    }

    fn build_report(
        &mut self,
        now: Instant,
        position: f64,
        duration: f64,
        eof_reached: bool,
        force: bool,
    ) -> Option<ProgressReport> {
        if !self.is_prepared {
            return None;
        }
        let pos = if position.is_finite() {
            position.max(0.0)
        } else {
            0.0
        };
        let dur = self.effective_duration(duration);
        if dur <= 0.0 {
            return None;
        }
        if !force && self.last_reported_pos >= 0.0 && (pos - self.last_reported_pos).abs() < MIN_PERIODIC_DELTA_SECS {
            return None;
        }

        self.last_reported_pos = pos;
        self.last_reported_at = Some(now);

        Some(ProgressReport {
            video_id: self.video_id,
            position: pos,
            duration: dur,
            completed: compute_completed(pos, dur, eof_reached),
        })
    }
}

/// Action returned when applying a fetched `SubtitleGenerationStatus`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SubGenHotLoadAction {
    None,
    HotLoadLocalPath { path: String, show_toast: bool },
    DownloadRemoteSrt { show_toast: bool },
}

/// Tracks 1-click quick subtitle generation state (hides button when `supported == false`).
#[derive(Debug, Clone)]
pub struct SubGenPollState {
    pub lang: String,
    pub queue_status: String,
    pub supported: bool,
    pub last_error: String,
    pub did_hot_load: bool,
}

impl Default for SubGenPollState {
    fn default() -> Self {
        Self {
            lang: "auto".to_string(),
            queue_status: String::new(),
            supported: false,
            last_error: String::new(),
            did_hot_load: false,
        }
    }
}

impl SubGenPollState {
    pub fn is_generating(&self) -> bool {
        matches!(self.queue_status.as_str(), "running" | "queued")
    }

    pub fn apply_status(
        &mut self,
        status: &SubtitleGenerationStatus,
        is_local_file: bool,
        hot_load_if_ready: bool,
    ) -> SubGenHotLoadAction {
        let was_running = self.is_generating();
        self.queue_status = status.queue_status.clone();
        self.supported = status.supported;
        if status.last_job_status == "failed" || status.last_job_status == "needs_confirmation" {
            self.last_error = status.last_job_msg.clone();
        } else {
            self.last_error.clear();
        }

        if hot_load_if_ready && status.has_subtitle && (was_running || !self.did_hot_load) {
            self.did_hot_load = true;
            if !status.srt_path.is_empty() && std::path::Path::new(&status.srt_path).is_file() {
                return SubGenHotLoadAction::HotLoadLocalPath {
                    path: status.srt_path.clone(),
                    show_toast: was_running,
                };
            }
            if !is_local_file {
                return SubGenHotLoadAction::DownloadRemoteSrt {
                    show_toast: was_running,
                };
            }
        }

        SubGenHotLoadAction::None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn completed_threshold_matches_94_percent_and_eof() {
        assert!(!compute_completed(9.3, 10.0, false)); // duration must be > 10.0
        assert!(!compute_completed(93.9, 100.0, false));
        assert!(compute_completed(94.0, 100.0, false));
        assert!(compute_completed(5.0, 100.0, true)); // EOF always completes
    }

    #[test]
    fn periodic_and_forced_progress_sync_rules() {
        let t0 = Instant::now();
        let mut tracker = ProgressSyncTracker::new(42, 600.0);
        // Nothing reports until media is prepared
        assert_eq!(tracker.evaluate_tick(t0, 15.0, 600.0, false, false), None);

        tracker.mark_prepared();
        // First periodic report fires immediately (no previous report timestamp)
        let first = tracker
            .evaluate_tick(t0, 5.0, 600.0, false, false)
            .expect("initial report");
        assert_eq!(first.video_id, 42);
        assert_eq!(first.position, 5.0);
        assert!(!first.completed);

        // 5s later (<10s) -> suppressed
        let t5 = t0 + Duration::from_secs(5);
        assert_eq!(tracker.evaluate_tick(t5, 10.0, 600.0, false, false), None);

        // 10s later but delta < 2.0s -> suppressed
        let t10 = t0 + Duration::from_secs(10);
        assert_eq!(tracker.evaluate_tick(t10, 6.5, 600.0, false, false), None);

        // 10s later and delta >= 2.0s -> fires
        let second = tracker
            .evaluate_tick(t10, 15.0, 600.0, false, false)
            .expect("10s periodic report");
        assert_eq!(second.position, 15.0);

        // Pause transition forces immediate report even with tiny delta & <10s elapsed
        let t11 = t0 + Duration::from_secs(11);
        let pause_rep = tracker
            .evaluate_tick(t11, 15.3, 600.0, true, false)
            .expect("pause force report");
        assert_eq!(pause_rep.position, 15.3);

        // Remaining paused does NOT re-spam
        assert_eq!(tracker.evaluate_tick(t11, 15.3, 600.0, true, false), None);

        // EOF fires once with completed=true
        let eof_rep = tracker
            .evaluate_tick(t11, 599.0, 600.0, true, true)
            .expect("eof report");
        assert!(eof_rep.completed);
        assert_eq!(tracker.evaluate_tick(t11, 599.0, 600.0, true, true), None);
    }

    #[test]
    fn close_report_requires_prepared_and_position_ge_1s() {
        let mut tracker = ProgressSyncTracker::new(7, 120.0);
        assert_eq!(tracker.build_close_report(50.0, 120.0), None);
        tracker.mark_prepared();
        assert_eq!(tracker.build_close_report(0.9, 120.0), None);
        let rep = tracker.build_close_report(114.0, 120.0).unwrap();
        assert!(rep.completed);
    }

    #[test]
    fn track_refresh_and_hud_auto_hide_rules() {
        assert!(!should_refresh_tracks(1));
        assert!(should_refresh_tracks(3));
        assert!(!should_refresh_tracks(7));
        assert!(should_refresh_tracks(8));
        assert!(should_refresh_tracks(16));

        assert!(!should_auto_hide_hud(true, false, false, false, Duration::from_secs(3)));
        assert!(should_auto_hide_hud(true, false, false, false, Duration::from_millis(3200)));
        assert!(!should_auto_hide_hud(true, true, false, false, Duration::from_secs(10)));
        assert!(!should_auto_hide_hud(true, false, true, false, Duration::from_secs(10)));
        assert!(!should_auto_hide_hud(true, false, false, true, Duration::from_secs(10)));
    }

    #[test]
    fn subgen_hides_when_unsupported_and_triggers_remote_hotload_on_finish() {
        let mut st = SubGenPollState::default();
        assert!(!st.supported);
        assert!(!st.is_generating());

        let running = SubtitleGenerationStatus {
            video_id: 1,
            has_subtitle: false,
            queue_status: "running".to_string(),
            task_id: 9,
            last_job_status: String::new(),
            last_job_msg: String::new(),
            supported: true,
            engine_ready: true,
            srt_path: String::new(),
        };
        assert_eq!(st.apply_status(&running, false, true), SubGenHotLoadAction::None);
        assert!(st.supported);
        assert!(st.is_generating());

        let done = SubtitleGenerationStatus {
            has_subtitle: true,
            queue_status: String::new(),
            ..running
        };
        assert_eq!(
            st.apply_status(&done, false, true),
            SubGenHotLoadAction::DownloadRemoteSrt { show_toast: true }
        );
        assert!(!st.is_generating());
    }
}
