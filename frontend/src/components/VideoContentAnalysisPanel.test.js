import { enableAutoUnmount, flushPromises, mount } from '@vue/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const feedback = vi.hoisted(() => ({
  confirmAction: vi.fn(() => Promise.resolve(true)),
  notifyError: vi.fn(),
  notifySuccess: vi.fn()
}));
vi.mock('../utils/feedback.js', () => feedback);

import VideoContentAnalysisPanel from './VideoContentAnalysisPanel.vue';

enableAutoUnmount(afterEach);

function makeRouting(overrides = {}) {
  return {
    vision: { slot: 'vision', available: true, provider: 'https://api.example.com', model: 'gpt-vision' },
    text: { slot: 'text', available: true, provider: 'https://api.example.com', model: 'gpt-text' },
    embedding: { slot: 'embedding', available: false, provider: '', model: '' },
    purposes: {
      content_analysis: { enabled: true, revision: 'rev-1' },
      visual_chapter: { enabled: true, revision: 'rev-2' },
      video_qa: { enabled: true, revision: 'rev-3' }
    },
    ...overrides
  };
}

function makeAPI(overrides = {}) {
  const notFound = Object.assign(new Error('not found'), { code: 'content_analysis_not_found' });
  return {
    routingStatus: vi.fn().mockResolvedValue(makeRouting()),
    getAnalysis: vi.fn().mockRejectedValue(notFound),
    listJobs: vi.fn().mockResolvedValue({ items: [], next_cursor: 0 }),
    prepareAnalysis: vi.fn().mockResolvedValue({
      video_id: 42,
      title: '海边日落',
      duration_ms: 120000,
      source_version: 'sv-1',
      subtitle_fingerprint: 'sub-1',
      analysis_mode: 'audiovisual_hybrid',
      quality_tier: 'balanced',
      vision_provider: 'https://api.example.com',
      vision_model: 'gpt-vision',
      text_provider: 'https://api.example.com',
      text_model: 'gpt-text',
      purpose_revision: 'rev-1',
      estimated_frames: 18,
      estimated_sheets: 2,
      estimated_map_requests: 2,
      estimated_reduce_calls: 1,
      subtitle_chars: 1200,
      estimated_input_tokens: 4500,
      reusable_existing: false
    }),
    startAnalysis: vi.fn().mockResolvedValue({ job_id: 9, status: 'queued', revision: 1 }),
    resumeAnalysis: vi.fn().mockResolvedValue({ job_id: 10, status: 'queued', revision: 2 }),
    cancelAnalysis: vi.fn().mockResolvedValue({ changed: true }),
    deleteAnalysis: vi.fn().mockResolvedValue({ changed: true }),
    resolvePoint: vi.fn().mockResolvedValue({ video_id: 42, start_ms: 32000, source_version: 'sv-1' }),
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

describe('VideoContentAnalysisPanel', () => {
  it('opens disclosure dialog, allows tier switch, and starts analysis only after checkbox confirm', async () => {
    const api = makeAPI();
    const wrapper = mount(VideoContentAnalysisPanel, {
      props: { videoId: 42, layout: 'page', api },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    await wrapper.get('[data-test="content-analysis-prepare"]').trigger('click');
    await flushPromises();
    expect(api.prepareAnalysis).toHaveBeenCalledWith({ video_id: 42, quality_tier: 'balanced' });
    expect(wrapper.get('[data-test="ai-disclosure-submit"]').attributes('disabled')).toBeDefined();

    await wrapper.get('[data-test="ai-disclosure-tier-select"]').setValue('detailed');
    await flushPromises();
    expect(api.prepareAnalysis).toHaveBeenLastCalledWith({ video_id: 42, quality_tier: 'detailed' });

    await wrapper.get('[data-test="ai-disclosure-confirm-check"]').setValue(true);
    await wrapper.get('[data-test="ai-disclosure-submit"]').trigger('click');
    await flushPromises();

    expect(api.startAnalysis).toHaveBeenCalledTimes(1);
    expect(api.startAnalysis.mock.calls[0][0]).toMatchObject({
      video_id: 42,
      source_version: 'sv-1',
      purpose_revision: 'rev-1',
      confirmed_scope: true
    });
  });

  it('renders ready summary, highlights, timeline, and resolves point on seek click', async () => {
    const api = makeAPI({
      getAnalysis: vi.fn().mockResolvedValue({
        id: 5,
        video_id: 42,
        revision: 1,
        freshness: 'fresh',
        source_version: 'sv-1',
        analysis_fingerprint: 'afp-1',
        analysis_mode: 'visual_only',
        quality_tier: 'balanced',
        vision_model: 'gpt-vision',
        text_model: 'gpt-text',
        one_line_summary: '海边日落航拍短片',
        full_summary: '完整展示从黄昏到夜幕降临的海岸景色变化。',
        key_takeaways: ['金色落日', '潮汐退潮'],
        facets: [{ facet_key: 'setting', value: '海边', confidence: 'high' }],
        highlights: [
          { event_seq: 2, start_ms: 32000, end_ms: 45000, representative_ms: 35000, title: '落日入海', highlight_reason: '光线最佳', is_highlight: true, zoom_refined: true }
        ],
        events: [
          { event_seq: 1, start_ms: 0, end_ms: 32000, representative_ms: 10000, title: '开场航拍', description: '海岸线全景', ocr_texts: ['DAY 1'], is_highlight: false },
          { event_seq: 2, start_ms: 32000, end_ms: 45000, representative_ms: 35000, title: '落日入海', description: '海面反光', is_highlight: true }
        ],
        is_partial: false,
        coverage_ratio: 1
      })
    });
    const wrapper = mount(VideoContentAnalysisPanel, {
      props: { videoId: 42, layout: 'page', api },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    expect(wrapper.get('[data-test="content-analysis-summary"]').text()).toContain('海边日落航拍短片');
    expect(wrapper.get('[data-test="content-analysis-summary"]').text()).toContain('场景：海边');

    await wrapper.get('[data-test="content-analysis-highlight"]').trigger('click');
    await flushPromises();
    expect(api.resolvePoint).toHaveBeenCalledWith({
      video_id: 42,
      analysis_id: 5,
      start_ms: 32000,
      source_version: 'sv-1'
    });
    expect(wrapper.emitted('seek')).toEqual([[{ video_id: 42, start_ms: 32000, source_version: 'sv-1' }]]);
  });

  it('disables seeks on stale_source and shows read-only warning', async () => {
    const api = makeAPI({
      getAnalysis: vi.fn().mockResolvedValue({
        id: 5,
        video_id: 42,
        freshness: 'stale_source',
        source_version: 'old',
        one_line_summary: '旧摘要',
        highlights: [{ event_seq: 1, start_ms: 1000, end_ms: 5000, representative_ms: 2000, title: '旧看点', is_highlight: true }],
        events: []
      })
    });
    const wrapper = mount(VideoContentAnalysisPanel, { props: { videoId: 42, layout: 'drawer', api } });
    await flushPromises();

    expect(wrapper.find('[data-test="content-analysis-stale-source"]').exists()).toBe(true);
    expect(wrapper.get('[data-test="content-analysis-highlight"]').attributes('disabled')).toBeDefined();
    expect(api.resolvePoint).not.toHaveBeenCalled();
  });

  it('shows active job progress and cancels with job id and revision', async () => {
    const api = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [{ id: 18, video_id: 42, status: 'running', phase: 'mapping', completed_windows: 2, total_windows: 5, revision: 4 }],
        next_cursor: 0
      })
    });
    const wrapper = mount(VideoContentAnalysisPanel, { props: { videoId: 42, api } });
    await flushPromises();

    expect(wrapper.get('[data-test="content-analysis-progress"]').text()).toContain('视觉分片理解');
    expect(wrapper.get('[data-test="content-analysis-progress"]').text()).toContain('已完成 2 / 5 个时间窗');

    await wrapper.get('[data-test="content-analysis-cancel"]').trigger('click');
    await flushPromises();
    expect(api.cancelAnalysis).toHaveBeenCalledWith(18, 4);
  });

  it('hides resumable banner when latest job is ready, compacted, or cancelled', async () => {
    const readyAfterFail = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [
          { id: 22, video_id: 42, status: 'ready', completed_windows: 5, total_windows: 5 },
          { id: 21, video_id: 42, status: 'failed', completed_windows: 3, total_windows: 5 }
        ],
        next_cursor: 0
      })
    });
    const w1 = mount(VideoContentAnalysisPanel, { props: { videoId: 42, api: readyAfterFail } });
    await flushPromises();
    expect(w1.find('[data-test="content-analysis-resumable"]').exists()).toBe(false);

    const cancelledLatest = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [{ id: 23, video_id: 42, status: 'cancelled', completed_windows: 2, total_windows: 5 }],
        next_cursor: 0
      })
    });
    const w2 = mount(VideoContentAnalysisPanel, { props: { videoId: 42, api: cancelledLatest } });
    await flushPromises();
    expect(w2.find('[data-test="content-analysis-resumable"]').exists()).toBe(false);

    const compactedLatest = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [{ id: 24, video_id: 42, status: 'failed', compacted: true, completed_windows: 2, total_windows: 5 }],
        next_cursor: 0
      })
    });
    const w3 = mount(VideoContentAnalysisPanel, { props: { videoId: 42, api: compactedLatest } });
    await flushPromises();
    expect(w3.find('[data-test="content-analysis-resumable"]').exists()).toBe(false);
  });

  it('formats resumable title without duplicate wording and blocks submit when resume prepare fails', async () => {
    const api = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [{ id: 30, video_id: 42, status: 'failed', completed_windows: 2, total_windows: 5, quality_tier: 'balanced' }],
        next_cursor: 0
      }),
      prepareAnalysis: vi.fn().mockRejectedValue(Object.assign(new Error('offline'), { code: 'content_analysis_unavailable' }))
    });
    const wrapper = mount(VideoContentAnalysisPanel, {
      props: { videoId: 42, api },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    const bannerText = wrapper.get('[data-test="content-analysis-resumable"]').text();
    expect(bannerText).toContain('上次分析失败（已完成 2 / 5 个时间窗）');
    expect(bannerText).not.toContain('分析分析');

    await wrapper.get('[data-test="content-analysis-resume"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('[data-test="ai-disclosure-confirm-check"]').attributes('disabled')).toBeDefined();
    expect(wrapper.get('[data-test="ai-disclosure-submit"]').attributes('disabled')).toBeDefined();
    await wrapper.get('[data-test="ai-disclosure-submit"]').trigger('click');
    await flushPromises();
    expect(api.resumeAnalysis).not.toHaveBeenCalled();
  });

  it('surfaces zero-checkpoint failed job error banner instead of silently reverting to idle hint', async () => {
    const api = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [
          {
            id: 31,
            video_id: 42,
            status: 'failed',
            phase: 'mapping',
            completed_windows: 0,
            total_windows: 6,
            failed_windows: 1,
            error_code: 'content_analysis_timeout'
          }
        ],
        next_cursor: 0
      })
    });
    const wrapper = mount(VideoContentAnalysisPanel, {
      props: { videoId: 42, layout: 'page', api },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    expect(wrapper.find('[data-test="content-analysis-resumable"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="content-analysis-ready-hint"]').exists()).toBe(false);
    const failedBanner = wrapper.get('[data-test="content-analysis-failed"]');
    expect(failedBanner.text()).toContain('上次分析未完成');
    expect(failedBanner.text()).toContain('外部模型响应超时');

    await wrapper.get('[data-test="content-analysis-retry"]').trigger('click');
    await flushPromises();
    expect(api.prepareAnalysis).toHaveBeenCalledWith({ video_id: 42, quality_tier: 'balanced' });
  });

  it('offers direct full re-reduce (allow_partial=false, 0 extra vision calls) when all windows completed before reduce failed', async () => {
    const api = makeAPI({
      listJobs: vi.fn().mockResolvedValue({
        items: [
          {
            id: 32,
            video_id: 42,
            status: 'failed',
            phase: 'reducing',
            completed_windows: 6,
            total_windows: 6,
            failed_windows: 0,
            quality_tier: 'detailed',
            error_code: 'content_analysis_output_invalid'
          }
        ],
        next_cursor: 0
      })
    });
    const wrapper = mount(VideoContentAnalysisPanel, {
      props: { videoId: 42, layout: 'page', api },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    expect(wrapper.find('[data-test="content-analysis-resume-partial"]').exists()).toBe(false);
    const resumeBtn = wrapper.get('[data-test="content-analysis-resume"]');
    expect(resumeBtn.text()).toContain('重新汇总已完成 6 个时间窗…');

    await resumeBtn.trigger('click');
    await flushPromises();
    await wrapper.get('[data-test="ai-disclosure-confirm-check"]').setValue(true);
    await wrapper.get('[data-test="ai-disclosure-submit"]').trigger('click');
    await flushPromises();

    expect(api.resumeAnalysis).toHaveBeenCalledWith(expect.objectContaining({
      job_id: 32,
      allow_partial: false
    }));
  });

  it('shows empty guidance and inline pending AI tag candidates with approve and reject actions', async () => {
    const api = makeAPI();
    const tagApi = {
      listPage: vi.fn()
        .mockResolvedValueOnce({
          items: [
            { id: 101, video_id: 42, suggested_name: '卧室场景', suggested_namespace: '场景', matched_tag_id: null, confidence: 'high', reasoning: '多帧呈现卧室床铺与室内灯光' },
            { id: 102, video_id: 42, suggested_name: '特写', suggested_namespace: '画质', matched_tag_id: 8, confidence: 'medium', reasoning: '包含多处近景镜头' }
          ],
          next_id: 0
        })
        .mockResolvedValue({ items: [], next_id: 0 }),
      approve: vi.fn().mockResolvedValue({ id: 102 }),
      approveFacet: vi.fn().mockResolvedValue({ id: 101, suggested_name: '卧室场景' }),
      reject: vi.fn().mockResolvedValue()
    };
    const wrapper = mount(VideoContentAnalysisPanel, {
      props: { videoId: 42, layout: 'page', api, tagApi },
      global: { stubs: { teleport: true } }
    });
    await flushPromises();

    expect(wrapper.get('[data-test="content-analysis-ready-hint"]').text()).toContain('点击右上角「分析内容…」');
    expect(wrapper.get('[data-test="video-ai-tag-candidates"]').text()).toContain('AI 标签建议（待审核 2 项）');
    expect(wrapper.get('[data-test="video-ai-tag-candidate-101"]').text()).toContain('场景 · 卧室场景');
    expect(wrapper.get('[data-test="video-ai-tag-candidate-101"]').text()).toContain('多帧呈现卧室床铺与室内灯光');

    await wrapper.get('[data-test="video-ai-tag-approve-101"]').trigger('click');
    await flushPromises();
    expect(tagApi.approveFacet).toHaveBeenCalledWith({ candidate_id: 101 });
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
    expect(wrapper.find('[data-test="video-ai-tag-candidate-101"]').exists()).toBe(false);

    await wrapper.get('[data-test="video-ai-tag-reject-102"]').trigger('click');
    await flushPromises();
    expect(tagApi.reject).toHaveBeenCalledWith(102);
    expect(wrapper.find('[data-test="video-ai-tag-candidates"]').exists()).toBe(false);
  });
});
