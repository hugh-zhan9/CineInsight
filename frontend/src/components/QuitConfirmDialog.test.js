import { flushPromises, mount } from '@vue/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => ({ ConfirmQuit: vi.fn(), LogFrontend: vi.fn() }));
vi.mock('../../wailsjs/go/app/App', () => api);

import QuitConfirmDialog from './QuitConfirmDialog.vue';
import { feedbackState, resetFeedback } from '../utils/feedback.js';

let handlers;
const wrappers = [];

// 退出确认打开时 teleport 到 body 末尾（层级按打开先后，见 tokens.css「层级」与 layering.test.js）：用 teleport 桩留在子树里查。
function mountDialog() {
  const wrapper = mount(QuitConfirmDialog, { global: { stubs: { teleport: true } } });
  wrappers.push(wrapper);
  return wrapper;
}

beforeEach(() => {
  vi.clearAllMocks();
  resetFeedback();
  handlers = {};
  window.runtime = { EventsOn: (event, handler) => { handlers[event] = handler; return () => { delete handlers[event]; }; } };
  api.ConfirmQuit.mockResolvedValue(undefined);
});

afterEach(() => {
  while (wrappers.length) wrappers.pop().unmount();
  delete window.runtime;
});

const REQUEST = {
  tasks: [
    { key: 'subtitle', running: 1, queued: 2, names: ['海边.mp4', '山谷.mp4', '城市.mp4'] },
    { key: 'enhancement', running: 1, queued: 0, names: [] },
    { key: 'browser_download', running: 2, queued: 5, names: ['预告片'] }
  ]
};

describe('退出确认（MEDIA-10）', () => {
  it('MEDIA-10 收到 quit-confirm-required 才出现，列出被中断的任务、个数与名字', async () => {
    const wrapper = mountDialog();
    expect(wrapper.find('[data-test="quit-confirm"]').exists()).toBe(false);

    handlers['quit-confirm-required'](REQUEST);
    await flushPromises();

    expect(wrapper.get('[data-test="quit-task-subtitle"]').text()).toContain('字幕生成');
    expect(wrapper.get('[data-test="quit-task-subtitle"]').text()).toContain('进行中 1 · 排队 2');
    expect(wrapper.get('[data-test="quit-task-subtitle"]').text()).toContain('海边.mp4、山谷.mp4、城市.mp4');
    expect(wrapper.get('[data-test="quit-task-enhancement"]').text()).toContain('视频超分');
    expect(wrapper.get('[data-test="quit-task-browser_download"]').text()).toContain('预告片 等 7 个');
    const text = wrapper.text();
    expect(text).toContain('上次中断');
    expect(text).toContain('需要回到浏览器重新推送');
  });

  it('MEDIA-10 只说与本次任务有关的后果', async () => {
    const wrapper = mountDialog();
    handlers['quit-confirm-required']({ tasks: [{ key: 'proxy', running: 1, queued: 3, names: ['旧格式.avi'] }] });
    await flushPromises();

    expect(wrapper.get('[data-test="quit-task-proxy"]').text()).toContain('播放代理');
    expect(wrapper.text()).not.toContain('上次中断');
    expect(wrapper.text()).not.toContain('重新推送');
  });

  it('P-008 视频工作台的导出有中文名，并提示下次可继续未完成项', async () => {
    const wrapper = mountDialog();
    handlers['quit-confirm-required']({ tasks: [{ key: 'video_edit', running: 1, queued: 2, names: [] }] });
    await flushPromises();

    expect(wrapper.get('[data-test="quit-task-video_edit"]').text()).toContain('视频工作台');
    expect(wrapper.get('[data-test="quit-task-video_edit"]').text()).toContain('进行中 1 · 排队 2');
    expect(wrapper.text()).toContain('「继续」未完成项');
    expect(wrapper.text()).not.toContain('重新推送');
  });

  it('不常驻任务中心的瞬时/交互退出拦截任务仍显示明确中文名', async () => {
    const wrapper = mountDialog();
    handlers['quit-confirm-required']({
      tasks: [
        { key: 'media_processing', running: 1, queued: 0, names: ['IMG_1.JPG'] },
        { key: 'ai_review', running: 1, queued: 0, names: [] }
      ]
    });
    await flushPromises();

    expect(wrapper.get('[data-test="quit-task-media_processing"]').text()).toContain('图片编辑与试处理');
    expect(wrapper.get('[data-test="quit-task-ai_review"]').text()).toContain('视频标签批量审阅');
    expect(wrapper.text()).toContain('尚未导出的图片修改和临时试处理结果不会保留');
  });

  it('视频内容分析进行中退出时提示已中断并保留检查点，不会自动继续外发', async () => {
    const wrapper = mountDialog();
    handlers['quit-confirm-required']({
      tasks: [{ key: 'content_analysis', running: 1, queued: 1, names: ['纪录片.mp4'] }]
    });
    await flushPromises();

    expect(wrapper.get('[data-test="quit-task-content_analysis"]').text()).toContain('视频内容分析');
    expect(wrapper.get('[data-test="quit-task-content_analysis"]').text()).toContain('进行中 1 · 排队 1');
    expect(wrapper.text()).toContain('保留已完成时间窗检查点');
    expect(wrapper.text()).toContain('不会自动继续外部请求');
  });

  it('MEDIA-10 「仍然退出」调用 ConfirmQuit，退出过程中按钮置灰', async () => {
    let finish;
    api.ConfirmQuit.mockReturnValue(new Promise(resolve => { finish = resolve; }));
    const wrapper = mountDialog();
    handlers['quit-confirm-required'](REQUEST);
    await flushPromises();

    await wrapper.get('[data-test="quit-confirm-button"]').trigger('click');
    expect(api.ConfirmQuit).toHaveBeenCalledTimes(1);
    expect(wrapper.get('[data-test="quit-confirm-button"]').text()).toBe('正在退出…');
    expect(wrapper.get('[data-test="quit-cancel"]').attributes('disabled')).toBeDefined();
    finish();
  });

  it('MEDIA-10 「继续运行」关闭确认框、不退出', async () => {
    const wrapper = mountDialog();
    handlers['quit-confirm-required'](REQUEST);
    await flushPromises();

    await wrapper.get('[data-test="quit-cancel"]').trigger('click');
    expect(api.ConfirmQuit).not.toHaveBeenCalled();
    expect(wrapper.find('[data-test="quit-confirm"]').exists()).toBe(false);
  });

  it('MEDIA-10 ConfirmQuit 失败时提示原因并恢复按钮', async () => {
    api.ConfirmQuit.mockRejectedValue('应用尚未就绪，无法退出');
    const wrapper = mountDialog();
    handlers['quit-confirm-required'](REQUEST);
    await flushPromises();

    await wrapper.get('[data-test="quit-confirm-button"]').trigger('click');
    await flushPromises();
    expect(feedbackState.toasts.map(toast => toast.message)).toContain('退出失败：应用尚未就绪，无法退出');
    expect(wrapper.get('[data-test="quit-confirm-button"]').attributes('disabled')).toBeUndefined();
  });
});
