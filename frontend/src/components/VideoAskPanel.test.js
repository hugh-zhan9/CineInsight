import { enableAutoUnmount, flushPromises, mount } from '@vue/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const feedback = vi.hoisted(() => ({
  notifyError: vi.fn(),
  notifySuccess: vi.fn()
}));
vi.mock('../utils/feedback.js', () => feedback);

import VideoAskPanel from './VideoAskPanel.vue';

enableAutoUnmount(afterEach);

function makePrep(overrides = {}) {
  return {
    video_id: 42,
    title: '海边日落',
    duration_ms: 120000,
    source_version: 'sv-1',
    can_ask: true,
    context_mode: 'hybrid',
    has_saved_analysis: true,
    analysis_stale: false,
    analysis_id: 5,
    analysis_fingerprint: 'afp-1',
    subtitle_fingerprint: 'sub-1',
    event_count: 12,
    subtitle_segment_count: 34,
    estimated_context_chars: 4200,
    provider: 'https://api.example.com',
    model: 'gpt-text',
    provider_revision: 'qa-rev-1',
    vision_zoom_available: true,
    vision_provider: 'https://api.example.com',
    vision_model: 'gpt-vision',
    vision_revision: 'zoom-rev-1',
    ...overrides
  };
}

function makeAPI(overrides = {}) {
  return {
    prepareQA: vi.fn().mockResolvedValue(makePrep()),
    askVideo: vi.fn().mockResolvedValue({
      request_id: 'req-1',
      session_id: 'sess-1',
      turn_id: 'turn-1',
      video_id: 42,
      source_version: 'sv-1',
      answer: '高潮出现在 00:32 的落日镜头。',
      grounded: true,
      citations: [
        { ref_type: 'event', ref_id: 2, start_ms: 32000, end_ms: 45000, label: '落日入海', frame_url: '/preview/frame/42?ms=32000&w=320&source_version=sv-1' }
      ],
      needs_visual_zoom: true,
      suggested_zoom_ranges: [{ start_ms: 32000, end_ms: 45000, reason: '确认招牌文字' }],
      estimated_zoom_frames: 2,
      used_visual_zoom: false,
      model: 'gpt-text',
      notices: []
    }),
    cancelQA: vi.fn().mockResolvedValue({ request_id: 'req-1', status: 'cancelled' }),
    resolvePoint: vi.fn().mockResolvedValue({ video_id: 42, start_ms: 32000, source_version: 'sv-1' }),
    saveQAToBookmark: vi.fn().mockResolvedValue({ id: 99 }),
    ...overrides
  };
}

beforeEach(() => {
  vi.clearAllMocks();
  window.runtime = { EventsOn: () => () => {} };
});

afterEach(() => {
  delete window.runtime;
});

describe('VideoAskPanel', () => {
  it('shows unavailable guidance with action buttons when QA is disabled or lacks context', async () => {
    const api = makeAPI({
      prepareQA: vi.fn().mockResolvedValue(makePrep({ can_ask: false, unavailable_reason: 'analysis_and_subtitle_missing' }))
    });
    const wrapper = mount(VideoAskPanel, { props: { videoId: 42, api } });
    await flushPromises();

    expect(wrapper.get('[data-test="video-qa-unavailable"]').text()).toContain('本片尚无内容分析结果或同名 SRT 字幕');
    await wrapper.findAll('button').find(b => b.text().includes('先分析视频内容')).trigger('click');
    expect(wrapper.emitted('request-analysis')).toHaveLength(1);
  });

  it('requires first-send disclosure, supports verified citation seek, zoom confirm, and save-to-bookmark', async () => {
    const api = makeAPI();
    const wrapper = mount(VideoAskPanel, {
      props: { videoId: 42, api },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    expect(wrapper.get('[data-test="video-qa-context-bar"]').text()).toContain('默认 0 张图片');
    await wrapper.get('[data-test="video-qa-input"]').setValue('高潮在哪里？');
    await wrapper.get('[data-test="video-qa-submit"]').trigger('click');
    await flushPromises();

    // First send opens disclosure modal and does not call AskVideo until confirmed.
    expect(api.askVideo).not.toHaveBeenCalled();
    await wrapper.get('[data-test="ai-disclosure-confirm-check"]').setValue(true);
    await wrapper.get('[data-test="ai-disclosure-submit"]').trigger('click');
    await flushPromises();

    expect(api.askVideo).toHaveBeenCalledTimes(1);
    expect(api.askVideo.mock.calls[0][0]).toMatchObject({
      video_id: 42,
      provider_revision: 'qa-rev-1',
      question: '高潮在哪里？',
      confirmed_disclosure: true
    });
    expect(wrapper.find('[data-test="video-qa-inline-disclosure"]').exists()).toBe(true);

    // Clicking verified citation seeks player via resolvePoint.
    await wrapper.get('[data-test="video-qa-citation"]').trigger('click');
    await flushPromises();
    expect(api.resolvePoint).toHaveBeenCalledWith({
      video_id: 42,
      analysis_id: 5,
      start_ms: 32000,
      source_version: 'sv-1'
    });
    expect(wrapper.emitted('seek')).toEqual([[{ video_id: 42, start_ms: 32000, source_version: 'sv-1' }]]);

    // Visual zoom requires explicit second disclosure with confirmed_images: true.
    await wrapper.get('[data-test="video-qa-zoom-request"] button').trigger('click');
    await flushPromises();
    expect(api.askVideo).toHaveBeenCalledTimes(1);
    await wrapper.get('[data-test="ai-disclosure-confirm-check"]').setValue(true);
    await wrapper.get('[data-test="ai-disclosure-submit"]').trigger('click');
    await flushPromises();
    expect(api.askVideo).toHaveBeenCalledTimes(2);
    expect(api.askVideo.mock.calls[1][0].visual_zoom).toMatchObject({
      vision_revision: 'zoom-rev-1',
      max_frames: 2,
      confirmed_images: true
    });

    // Save verified citation to bookmark via server-side citation_index.
    await wrapper.get('[data-test="video-qa-save-bookmark"]').trigger('click');
    await flushPromises();
    await wrapper.get('[data-test="video-qa-bookmark-dialog"] .btn--primary').trigger('click');
    await flushPromises();
    expect(api.saveQAToBookmark).toHaveBeenCalledWith(expect.objectContaining({
      session_id: 'sess-1',
      turn_id: 'turn-1',
      citation_index: 0
    }));
    expect(wrapper.emitted('bookmark-saved')).toHaveLength(1);
  });
});
