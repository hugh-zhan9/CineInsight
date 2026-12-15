import { flushPromises, mount } from '@vue/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => ({
  PreviewImageJXLBatch: vi.fn(),
  StartImageJXLBatch: vi.fn(),
  GetImageJXLStatus: vi.fn(),
  CancelImageJXLBatch: vi.fn(),
  RepairAndConvertSingleImageToJXL: vi.fn(),
  LogFrontend: vi.fn()
}));
vi.mock('../../wailsjs/go/app/App', () => api);

import ImageJXLBatchDialog from './ImageJXLBatchDialog.vue';
import { resetFeedback } from '../utils/feedback.js';

let runtimeHandlers;
const wrappers = [];

function mountDialog(props = {}) {
  const wrapper = mount(ImageJXLBatchDialog, {
    props,
    global: { stubs: { teleport: true } }
  });
  wrappers.push(wrapper);
  return wrapper;
}

function makePreview(overrides = {}) {
  return {
    tool_available: true,
    tool_error: '',
    candidate_count: 12,
    total_bytes: 120 * 1024 * 1024,
    estimated_savings_min_bytes: 21 * 1024 * 1024,
    estimated_savings_max_bytes: 30 * 1024 * 1024,
    directories: [
      { directory: '/photos/travel', name: 'travel', count: 8, total_bytes: 80 * 1024 * 1024 },
      { directory: '/photos/studio', name: 'studio', count: 4, total_bytes: 40 * 1024 * 1024 }
    ],
    sample_names: ['IMG_001.jpg', 'IMG_002.jpeg'],
    ...overrides
  };
}

function makeStatus(overrides = {}) {
  return {
    running: false,
    preparing: false,
    finished: false,
    cancelled: false,
    tool_available: true,
    tool_error: '',
    total: 0,
    processed: 0,
    succeeded: 0,
    skipped: 0,
    failed: 0,
    trash_unsupported_count: 0,
    bytes_before: 0,
    bytes_after: 0,
    bytes_saved: 0,
    current_name: '',
    started_at: '',
    finished_at: '',
    failures: [],
    ...overrides
  };
}

beforeEach(() => {
  vi.clearAllMocks();
  resetFeedback();
  runtimeHandlers = {};
  window.runtime = {
    EventsOn: (event, handler) => {
      runtimeHandlers[event] = handler;
      return () => { delete runtimeHandlers[event]; };
    }
  };
  api.GetImageJXLStatus.mockResolvedValue(makeStatus());
  api.PreviewImageJXLBatch.mockResolvedValue(makePreview());
  api.StartImageJXLBatch.mockResolvedValue(makeStatus({ running: true, preparing: true }));
  api.CancelImageJXLBatch.mockResolvedValue(undefined);
});

afterEach(() => {
  while (wrappers.length) wrappers.pop().unmount();
  delete window.runtime;
});

describe('ImageJXLBatchDialog', () => {
  it('displays preview summary, directory options, and defaults to 5 MB in library mode', async () => {
    const wrapper = mountDialog();
    await flushPromises();

    expect(api.GetImageJXLStatus).toHaveBeenCalledTimes(1);
    expect(api.PreviewImageJXLBatch).toHaveBeenCalledWith({
      directory: '',
      min_size_mb: 5,
      image_ids: [],
      include_subdirs: false
    });
    expect(wrapper.get('[data-test="jxl-candidate-count"]').text()).toBe('12 张');
    expect(wrapper.get('[data-test="jxl-total-bytes"]').text()).toBe('120.0 MB');
    expect(wrapper.get('[data-test="jxl-estimated-savings"]').text()).toBe('21.0 MB ~ 30.0 MB');
    expect(wrapper.get('[data-test="jxl-sample-names"]').text()).toContain('IMG_001.jpg、IMG_002.jpeg');

    const options = wrapper.findAll('[data-test="jxl-directory-select"] option').map(o => o.text());
    expect(options[0]).toBe('全部扫描目录');
    expect(options[1]).toContain('travel (8 张 · 80.0 MB)');

    await wrapper.get('[data-test="jxl-directory-select"]').setValue('/photos/travel');
    await flushPromises();
    expect(wrapper.find('[data-test="jxl-include-subdirs"]').exists()).toBe(true);
    expect(api.PreviewImageJXLBatch).toHaveBeenLastCalledWith({
      directory: '/photos/travel',
      min_size_mb: 5,
      image_ids: [],
      include_subdirs: true
    });
  });

  it('locks to initialImageIds with 0 MB default and supports switching to all-library mode', async () => {
    const wrapper = mountDialog({ initialImageIds: [11, 22] });
    await flushPromises();

    expect(api.PreviewImageJXLBatch).toHaveBeenCalledWith({
      directory: '',
      min_size_mb: 0,
      image_ids: [11, 22],
      include_subdirs: false
    });
    expect(wrapper.get('[data-test="jxl-selection-scope"]').text()).toContain('已针对选中的 2 张图片筛选 JPG');
    expect(wrapper.find('[data-test="jxl-directory-select"]').exists()).toBe(false);

    await wrapper.get('[data-test="jxl-switch-all"]').trigger('click');
    await flushPromises();
    expect(wrapper.find('[data-test="jxl-directory-select"]').exists()).toBe(true);
    expect(api.PreviewImageJXLBatch).toHaveBeenLastCalledWith({
      directory: '',
      min_size_mb: 5,
      image_ids: [],
      include_subdirs: false
    });
  });

  it('forwards permanent-delete checkbox and calls StartImageJXLBatch / CancelImageJXLBatch', async () => {
    const wrapper = mountDialog();
    await flushPromises();

    const checkbox = wrapper.get('[data-test="jxl-permanent-delete"]');
    expect(checkbox.element.checked).toBe(false);
    expect(wrapper.find('[data-test="jxl-permanent-delete-warning"]').exists()).toBe(false);

    await checkbox.setValue(true);
    expect(wrapper.find('[data-test="jxl-permanent-delete-warning"]').exists()).toBe(true);

    await wrapper.get('[data-test="jxl-batch-start"]').trigger('click');
    await flushPromises();

    expect(api.StartImageJXLBatch).toHaveBeenCalledWith({
      directory: '',
      min_size_mb: 5,
      image_ids: [],
      include_subdirs: false,
      allow_permanent_delete_when_trash_unavailable: true,
      effort: 7
    });

    await wrapper.get('[data-test="jxl-batch-cancel"]').trigger('click');
    await flushPromises();
    expect(api.CancelImageJXLBatch).toHaveBeenCalledTimes(1);
  });

  it('tracks image-jxl-state progress, emits changed on completion with succeeded > 0, and shows trash_unsupported_count warning', async () => {
    const wrapper = mountDialog();
    await flushPromises();

    runtimeHandlers['image-jxl-state'](makeStatus({
      running: true,
      preparing: false,
      total: 4,
      processed: 2,
      succeeded: 2,
      bytes_saved: 5 * 1024 * 1024,
      current_name: 'IMG_003.jpg'
    }));
    await flushPromises();

    expect(wrapper.get('[data-test="jxl-status-panel"]').text()).toContain('IMG_003.jpg');
    expect(wrapper.get('[data-test="jxl-bytes-saved"]').text()).toContain('5.0 MB');
    expect(wrapper.emitted('changed')).toBeUndefined();

    runtimeHandlers['image-jxl-state'](makeStatus({
      running: false,
      finished: true,
      total: 4,
      processed: 4,
      succeeded: 2,
      skipped: 1,
      failed: 1,
      trash_unsupported_count: 1,
      bytes_saved: 6 * 1024 * 1024,
      finished_at: '2026-12-11T15:00:00Z',
      failures: [{ image_id: 99, name: 'nas.jpg', code: 'trash_unsupported', reason: '磁盘不支持废纸篓' }]
    }));
    await flushPromises();

    expect(wrapper.emitted('changed')).toHaveLength(1);
    expect(wrapper.get('[data-test="jxl-trash-unsupported-banner"]').text()).toContain('有 1 张图片所在卷不支持废纸篓');

    await wrapper.get('[data-test="jxl-failures-toggle"]').trigger('click');
    expect(wrapper.get('[data-test="jxl-failures-list"]').text()).toContain('nas.jpg');
    expect(wrapper.get('[data-test="jxl-failures-list"]').text()).toContain('trash_unsupported');
  });

  it('disables start button and shows error banner when JXL tools are unavailable', async () => {
    api.PreviewImageJXLBatch.mockResolvedValue(makePreview({
      tool_available: false,
      tool_error: 'cjxl not found'
    }));
    const wrapper = mountDialog();
    await flushPromises();

    expect(wrapper.get('[data-test="jxl-tool-error"]').text()).toContain('cjxl not found');
    expect(wrapper.get('[data-test="jxl-batch-start"]').attributes('disabled')).toBeDefined();
  });

  it('offers a batch repair only for failed corrupt JPEG image IDs', async () => {
    api.GetImageJXLStatus.mockResolvedValue(makeStatus({
      finished: true,
      failures: [
        { image_id: 7, name: 'corrupt.jpg', code: 'corrupt_jpeg' },
        { image_id: 8, name: 'truncated.jpg', code: 'corrupt_jpeg' },
        { image_id: 9, name: 'unreadable.jpg', code: 'encode_failed' },
        { image_id: 0, code: 'corrupt_jpeg' }
      ]
    }));
    const wrapper = mountDialog({ initialDirectory: '/photos/travel' });
    await flushPromises();

    expect(wrapper.get('[data-test="jxl-corrupt-jpeg-banner"]').text()).toContain('有 2 张 JPG 因码流损坏');
    await wrapper.get('[data-test="jxl-permanent-delete"]').setValue(true);
    await wrapper.get('[data-test="jxl-repair-corrupt-batch"]').trigger('click');
    await flushPromises();

    expect(api.StartImageJXLBatch).toHaveBeenCalledWith({
      directory: '',
      min_size_mb: 0,
      image_ids: [7, 8],
      include_subdirs: false,
      allow_permanent_delete_when_trash_unavailable: true,
      effort: 7,
      repair_corrupt_jpeg: true
    });
    expect(wrapper.find('[data-test="jxl-corrupt-jpeg-banner"]').exists()).toBe(false);
  });

  it.each([
    { skipped: false, bytesSaved: 2048, label: '已清理并转为 JXL · 省 2.0 KB' },
    { skipped: true, bytesSaved: 0, label: '清理后无压缩空间，已保留原图' }
  ])('updates the failure row after single repair (skipped=$skipped)', async ({ skipped, bytesSaved, label }) => {
    const result = { image_id: 7, skipped, bytes_saved: bytesSaved };
    api.RepairAndConvertSingleImageToJXL.mockResolvedValue(result);
    api.GetImageJXLStatus.mockResolvedValue(makeStatus({
      finished: true,
      failures: [{ image_id: 7, name: 'corrupt.jpg', code: 'corrupt_jpeg' }]
    }));
    const wrapper = mountDialog();
    await flushPromises();

    await wrapper.get('[data-test="jxl-failures-toggle"]').trigger('click');
    await wrapper.get('[data-test="jxl-repair-single"]').trigger('click');
    await flushPromises();

    expect(api.RepairAndConvertSingleImageToJXL).toHaveBeenCalledWith(7, false);
    expect(wrapper.get('[data-test="jxl-failures-list"]').text()).toContain(label);
    expect(wrapper.find('[data-test="jxl-repair-single"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="jxl-corrupt-jpeg-banner"]').exists()).toBe(false);
    expect(wrapper.emitted('changed')).toEqual(skipped ? undefined : [[result]]);
    expect(api.PreviewImageJXLBatch).toHaveBeenCalledTimes(skipped ? 1 : 2);
  });

  it('does not offer repair for encode failures or unsupported trash', async () => {
    api.GetImageJXLStatus.mockResolvedValue(makeStatus({
      finished: true,
      trash_unsupported_count: 1,
      failures: [
        { image_id: 7, name: 'unreadable.jpg', code: 'encode_failed' },
        { image_id: 8, name: 'nas.jpg', code: 'trash_unsupported' }
      ]
    }));
    const wrapper = mountDialog();
    await flushPromises();
    await wrapper.get('[data-test="jxl-failures-toggle"]').trigger('click');

    expect(wrapper.find('[data-test="jxl-trash-unsupported-banner"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="jxl-corrupt-jpeg-banner"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="jxl-repair-single"]').exists()).toBe(false);
  });
});
