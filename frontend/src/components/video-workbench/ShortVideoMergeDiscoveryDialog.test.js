import { flushPromises, mount } from '@vue/test-utils';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => new Proxy({}, {
  get(target, prop) {
    if (typeof prop === 'symbol' || prop === 'then') return undefined;
    if (!target[prop]) target[prop] = vi.fn(() => Promise.resolve(null));
    return target[prop];
  }
}));
vi.mock('../../../wailsjs/go/app/App', () => api);

import ShortVideoMergeDiscoveryDialog from './ShortVideoMergeDiscoveryDialog.vue';
import { feedbackState, resetFeedback } from '../../utils/feedback.js';

const dirSummary = {
  directory: '/Volumes/Media/Trip',
  name: 'Trip',
  video_count: 5,
  total_duration_seconds: 95,
  total_size_bytes: 50 * 1024 * 1024,
  landscape_count: 4,
  portrait_count: 1,
  square_count: 0,
  unknown_orientation_count: 0
};

const previewFixture = {
  directory: '/Volumes/Media/Trip',
  dir_name: 'Trip',
  sort_by: 'natural',
  descending: false,
  group_mode: 'auto_spec',
  clips: [
    { video_id: 101, name: 'VID_001.mp4', duration_seconds: 20, size_bytes: 10 * 1024 * 1024, display_width: 1920, display_height: 1080, frame_rate: '30/1', chapter_title: 'VID_001' },
    { video_id: 102, name: 'VID_002.mp4', duration_seconds: 25, size_bytes: 12 * 1024 * 1024, display_width: 1920, display_height: 1080, frame_rate: '30/1', chapter_title: 'VID_002' },
    { video_id: 103, name: 'VID_003.mp4', duration_seconds: 30, size_bytes: 14 * 1024 * 1024, display_width: 1920, display_height: 1080, frame_rate: '30/1', chapter_title: 'VID_003' }
  ],
  groups: [
    {
      group_key: 'spec-1080p',
      label: '1920×1080 · 30 fps',
      suggested_title: 'Trip 合集',
      suggested_output_name: 'Trip_1080p_merged',
      suggested_mode: 'fast',
      orientation: 'landscape',
      hdr: false,
      width: 1920,
      height: 1080,
      frame_rate: '30/1',
      video_ids: [101, 102, 103],
      total_duration_seconds: 75,
      total_size_bytes: 36 * 1024 * 1024,
      fast_eligible: true,
      fast_ineligible_reason: ''
    },
    {
      group_key: 'spec-portrait',
      label: '1080×1920 · 60 fps',
      suggested_title: 'Trip 竖屏',
      suggested_output_name: 'Trip_portrait_merged',
      suggested_mode: 'precise',
      orientation: 'portrait',
      hdr: false,
      width: 1080,
      height: 1920,
      frame_rate: '60/1',
      video_ids: [101, 102],
      total_duration_seconds: 45,
      total_size_bytes: 22 * 1024 * 1024,
      fast_eligible: false,
      fast_ineligible_reason: '编码不一致'
    }
  ],
  ungrouped_video_ids: [104]
};

beforeEach(() => {
  vi.clearAllMocks();
  resetFeedback();
  api.DiscoverShortVideoMergeDirs.mockResolvedValue({
    max_duration_seconds: 60,
    min_count: 2,
    directories: [dirSummary]
  });
  api.PreviewShortVideoMergeDirectory.mockResolvedValue(previewFixture);
  api.CreateBatchMergeProjects.mockResolvedValue([{ id: 77, kind: 'merge', title: 'Trip 合集' }]);
});

describe('ShortVideoMergeDiscoveryDialog', () => {
  it('挂载即发现同目录短视频并加载首个目录预览；支持切换排序、倒序与分组模式', async () => {
    const wrapper = mount(ShortVideoMergeDiscoveryDialog);
    await flushPromises();

    expect(api.DiscoverShortVideoMergeDirs).toHaveBeenCalledWith({
      max_duration_seconds: 60,
      min_count: 2,
      keyword: ''
    });
    expect(api.PreviewShortVideoMergeDirectory).toHaveBeenCalledWith({
      directory: '/Volumes/Media/Trip',
      max_duration_seconds: 60,
      sort_by: 'natural',
      descending: false,
      group_mode: 'auto_spec'
    });
    expect(wrapper.get('[data-test="short-merge-dir-Trip"]').text()).toContain('5 段');
    expect(wrapper.get('[data-test="short-merge-dir-Trip"]').text()).toContain('横屏 4 · 竖屏 1');
    expect(wrapper.get('[data-test="short-merge-ungrouped-note"]').text()).toContain('另有 1 个独立规格/方向片段未成组');

    await wrapper.get('[data-test="short-merge-preset-120"]').trigger('click');
    await flushPromises();
    expect(api.DiscoverShortVideoMergeDirs).toHaveBeenLastCalledWith({
      max_duration_seconds: 120,
      min_count: 2,
      keyword: ''
    });

    await wrapper.get('[data-test="short-merge-sort-by"]').setValue('recorded_at');
    await flushPromises();
    await wrapper.get('[data-test="short-merge-descending"]').trigger('click');
    await flushPromises();
    await wrapper.get('[data-test="short-merge-group-mode"]').setValue('orientation');
    await flushPromises();

    expect(api.PreviewShortVideoMergeDirectory).toHaveBeenLastCalledWith({
      directory: '/Volumes/Media/Trip',
      max_duration_seconds: 120,
      sort_by: 'recorded_at',
      descending: true,
      group_mode: 'orientation'
    });
    wrapper.unmount();
  });

  it('支持组内手动调序/取消勾选片段、改输出名、排除组，并提交准确的 CreateBatchMergeProjects 载荷', async () => {
    const wrapper = mount(ShortVideoMergeDiscoveryDialog);
    await flushPromises();

    // 第二组只保留 1 个片段时不够 2 个，自动给出警告并无法创建该组；直接取消勾选第二组
    await wrapper.get('[data-test="short-merge-group-include-spec-portrait"]').setValue(false);

    // 第一组：把第 3 个片段 (103) 上移到第 2 位，把第 2 个片段 (102) 取消勾选
    await wrapper.get('[data-test="short-merge-clip-up-spec-1080p-103"]').trigger('click');
    await wrapper.get('[data-test="short-merge-clip-check-spec-1080p-102"]').setValue(false);
    await wrapper.get('[data-test="short-merge-group-output-spec-1080p"]').setValue('Custom_Trip_Output');
    await wrapper.get('[data-test="short-merge-inherit-tags"]').setValue(false);

    await wrapper.get('[data-test="short-merge-create"]').trigger('click');
    await flushPromises();

    expect(api.CreateBatchMergeProjects).toHaveBeenCalledTimes(1);
    expect(api.CreateBatchMergeProjects).toHaveBeenCalledWith({
      groups: [
        {
          title: 'Trip 合集',
          output_base_name: 'Custom_Trip_Output',
          mode: 'fast',
          video_ids: [101, 103],
          chapter_titles: { 101: 'VID_001', 103: 'VID_003' },
          spec_source_video_id: 0,
          write_chapters: true,
          inherit_tags: false,
          inherit_collections: true
        }
      ]
    });
    expect(wrapper.emitted('created')).toEqual([[[{ id: 77, kind: 'merge', title: 'Trip 合集' }]]]);
    expect(feedbackState.toasts.some(t => t.message.includes('1 个合并草稿'))).toBe(true);
    wrapper.unmount();
  });

  it('组内剩余已选片段少于 2 个时提示警告并禁用创建按钮', async () => {
    const wrapper = mount(ShortVideoMergeDiscoveryDialog);
    await flushPromises();

    await wrapper.get('[data-test="short-merge-group-include-spec-portrait"]').setValue(false);
    await wrapper.get('[data-test="short-merge-clip-check-spec-1080p-101"]').setValue(false);
    await wrapper.get('[data-test="short-merge-clip-check-spec-1080p-102"]').setValue(false);

    expect(wrapper.get('[data-test="short-merge-group-warn-spec-1080p"]').text()).toContain('至少保留 2 个');
    expect(wrapper.get('[data-test="short-merge-create"]').attributes('disabled')).toBeDefined();
    wrapper.unmount();
  });

  it('组内支持拖拽调序', async () => {
    const wrapper = mount(ShortVideoMergeDiscoveryDialog);
    await flushPromises();

    await wrapper.get('[data-test="short-merge-group-include-spec-portrait"]').setValue(false);
    const firstClip = wrapper.get('[data-test="short-merge-clip-spec-1080p-101"]');
    const thirdClip = wrapper.get('[data-test="short-merge-clip-spec-1080p-103"]');
    await firstClip.trigger('dragstart');
    await thirdClip.trigger('dragover');
    await thirdClip.trigger('drop');

    await wrapper.get('[data-test="short-merge-create"]').trigger('click');
    await flushPromises();

    expect(api.CreateBatchMergeProjects.mock.calls[0][0].groups[0].video_ids).toEqual([102, 103, 101]);
    wrapper.unmount();
  });
});
