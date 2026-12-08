import { describe, expect, it } from 'vitest';
import { isWatchCompleted, resumable, resumePosition, unwatched, watchCompletionTail } from './watchState.js';

// 与 services/p020_watch_state_test.go 的 TestWatchCompletionSamplesPLAY11 逐条对应（同名、同值）。
// 任何一边改了样例或公式，另一边必须一起改。
const COMPLETION_SAMPLES = [
  { name: '两小时片停在 1:57:30', position: 7050, duration: 7200, tail: 180, want: true },
  { name: '两小时片片尾区间边界', position: 7020, duration: 7200, tail: 180, want: true },
  { name: '两小时片差 181 秒', position: 7019, duration: 7200, tail: 180, want: false },
  { name: '一小时片区间正好 180 秒', position: 3420, duration: 3600, tail: 180, want: true },
  { name: '二十八秒片 5%', position: 26.6, duration: 28, tail: 1.4, want: true },
  { name: '二十八秒片出区间', position: 26.5, duration: 28, tail: 1.4, want: false },
  { name: '亚秒片位置 0 不算', position: 0, duration: 0.8, tail: 0.04, want: false },
  { name: '时长未知不算', position: 9999, duration: 0, tail: 0, want: false },
  { name: '位置为 0 不算', position: 0, duration: 7200, tail: 180, want: false }
];

describe('PLAY-11 看完判定（对齐 Go TestWatchCompletionSamplesPLAY11）', () => {
  for (const sample of COMPLETION_SAMPLES) {
    it(`PLAY-11 ${sample.name}`, () => {
      if (sample.duration > 0) {
        expect(watchCompletionTail(sample.duration)).toBeCloseTo(sample.tail, 9);
      }
      expect(isWatchCompleted(sample.position, sample.duration)).toBe(sample.want);
    });
  }
});

// 与 TestResumableMatchesResumableSQLPLAY10 逐条对应：已看优先，重看到一半仍归已看、不进继续观看。
const base = '2026-09-30T12:00:00+08:00';
const before = '2026-09-30T11:00:00+08:00';
const after = '2026-09-30T13:00:00+08:00';
const RESUMABLE_SAMPLES = [
  { name: '没有断点', video: {}, want: false },
  { name: '没看完有断点', video: { watch_position_seconds: 10 }, want: true },
  { name: '已看但不知道何时标的', video: { watch_position_seconds: 10, is_watched: true }, want: false },
  { name: '标已看之前留下的断点', video: { watch_position_seconds: 10, is_watched: true, watched_at: base, watch_progress_updated_at: before }, want: false },
  { name: '标已看之后重看也不进继续观看', video: { watch_position_seconds: 10, is_watched: true, watched_at: base, watch_progress_updated_at: after }, want: false },
  { name: '已看且没有进度时间', video: { watch_position_seconds: 10, is_watched: true, watched_at: base }, want: false },
  { name: '已看且断点为 0', video: { is_watched: true, watched_at: base, watch_progress_updated_at: after }, want: false },
  { name: '同一时刻写入仍归已看', video: { watch_position_seconds: 10, is_watched: true, watched_at: base, watch_progress_updated_at: base }, want: false }
];

describe('PLAY-10 断点可续与三态互斥判定（对齐 Go TestResumableMatchesResumableSQLPLAY10）', () => {
  for (const sample of RESUMABLE_SAMPLES) {
    it(`PLAY-10 ${sample.name}`, () => {
      expect(resumable({ watch_position_seconds: 0, is_watched: false, ...sample.video })).toBe(sample.want);
    });
  }

  it('已看片无论 watched_at / watch_progress_updated_at 如何均不可续播', () => {
    expect(resumable(null)).toBe(false);
    expect(unwatched(null)).toBe(false);
    expect(resumable(undefined)).toBe(false);
    expect(unwatched(undefined)).toBe(false);
    expect(resumable({ watch_position_seconds: 10, is_watched: true, watched_at: '' })).toBe(false);
    expect(resumable({ watch_position_seconds: 10, is_watched: true, watched_at: base, watch_progress_updated_at: 'not-a-time' })).toBe(false);
    expect(resumable({ watch_position_seconds: 10, is_watched: true, watched_at: '2026-09-30T12:00:00.123400+08:00', watch_progress_updated_at: '2026-09-30T12:00:00.1235+08:00' })).toBe(false);
    expect(resumable({ watch_position_seconds: 10, is_watched: true, watched_at: '2026-09-30T12:00:00.123400+08:00', watch_progress_updated_at: '2026-09-30T04:00:00.123401Z' })).toBe(false);
  });

  it('底层三态（is_watched / resumable / unwatched）覆盖全集且两两互斥', () => {
    const cases = [
      { video: { is_watched: false, watch_position_seconds: 0 }, state: 'unwatched' },
      { video: { is_watched: false, watch_position_seconds: -5 }, state: 'unwatched' },
      { video: { is_watched: false, watch_position_seconds: undefined }, state: 'unwatched' },
      { video: { is_watched: false, watch_position_seconds: null }, state: 'unwatched' },
      { video: { is_watched: false, watch_position_seconds: 10 }, state: 'resumable' },
      { video: { is_watched: false, watch_position_seconds: 7050, duration: 7200 }, state: 'resumable' },
      { video: { is_watched: true, watch_position_seconds: 0 }, state: 'watched' },
      { video: { is_watched: true, watch_position_seconds: 10 }, state: 'watched' },
      { video: { is_watched: true, watch_position_seconds: 10, watched_at: base, watch_progress_updated_at: before }, state: 'watched' },
      { video: { is_watched: true, watch_position_seconds: 10, watched_at: base, watch_progress_updated_at: after }, state: 'watched' }
    ];
    for (const { video, state } of cases) {
      const flags = {
        watched: Boolean(video.is_watched),
        resumable: resumable(video),
        unwatched: unwatched(video)
      };
      const active = Object.entries(flags).filter(([, value]) => value).map(([key]) => key);
      expect(active).toEqual([state]);
    }
  });
});

describe('续播位置（resumePositionFor 与行进度条共用）', () => {
  it('PLAY-11 落进片尾区间就从头播：两小时片停在 1:57:30 不再续播', () => {
    expect(resumePosition({ duration: 7200, watch_position_seconds: 7050 })).toBe(0);
    expect(resumePosition({ duration: 7200, watch_position_seconds: 7019 })).toBe(7019);
  });

  it('PLAY-10 已看片一律不续播，无论断点时间早于或晚于标已看时间', () => {
    expect(resumePosition({ duration: 7200, watch_position_seconds: 600, is_watched: true, watched_at: base, watch_progress_updated_at: after })).toBe(0);
    expect(resumePosition({ duration: 7200, watch_position_seconds: 600, is_watched: true, watched_at: base, watch_progress_updated_at: before })).toBe(0);
    expect(resumePosition({ duration: 7200, watch_position_seconds: 600, is_watched: true })).toBe(0);
  });

  it('时长未知时有断点就续播', () => {
    expect(resumePosition({ duration: 0, watch_position_seconds: 42 })).toBe(42);
  });
});
