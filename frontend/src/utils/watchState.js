// 看完与观看三态的唯一前端判定（D-PC41、D-PC42）。与后端 Go 的
// watchCompletionTail / isWatchCompleted / resumable / unwatched 逐字对应，样例与 Go 测试
// TestWatchCompletionSamplesPLAY11、TestResumableMatchesResumableSQLPLAY10 共用（见 watchState.test.js）。
// 改其中任何一边，另一边与两组样例要一起改。
//
// 底层三态严格互斥（已看优先）：
// - 已看：Boolean(video?.is_watched)（重看到一半仍归已看、不进继续观看）
// - 继续观看（resumable）：!!video && !video.is_watched && Number(video.watch_position_seconds) > 0
// - 未看（unwatched）：!!video && !video.is_watched && !(Number(video.watch_position_seconds) > 0)

// 片尾区间：时长的 5%，最多 180 秒。
export function watchCompletionTail(duration) {
  return Math.min(Number(duration) * 0.05, 180);
}

// 「算看完」：位置必须真的往前走过，时长未知时一律不算看完。
export function isWatchCompleted(position, duration) {
  const pos = Number(position);
  const dur = Number(duration);
  return dur > 0 && pos > 0 && pos >= dur - watchCompletionTail(dur);
}

// 继续观看（断点有效、可以续播）：未标已看且有正断点。
export function resumable(video) {
  return !!video && !video.is_watched && Number(video.watch_position_seconds) > 0;
}

// 未看：未标已看且没有正断点（与已看、继续观看两两互斥）。
export function unwatched(video) {
  return !!video && !video.is_watched && !(Number(video.watch_position_seconds) > 0);
}

// 续播位置：断点有效且还没落进片尾区间才续播，否则从头播。行组件的进度条与抽屉的起播位置共用它。
export function resumePosition(video) {
  if (!resumable(video)) return 0;
  const position = Number(video.watch_position_seconds);
  if (!Number.isFinite(position) || position <= 0) return 0;
  if (isWatchCompleted(position, video.duration)) return 0;
  return position;
}
