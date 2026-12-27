import { mount, flushPromises } from '@vue/test-utils';
import { beforeEach, afterEach, expect, it, vi } from 'vitest';
const api=vi.hoisted(()=>({ListTaskFailureRuns:vi.fn(),ListTaskFailures:vi.fn(),PreviewTaskFailureRetry:vi.fn(),ConfirmTaskFailureRetry:vi.fn(),GetTaskFailureRetryResults:vi.fn(),CancelTaskFailureRetry:vi.fn()}));
vi.mock('../../wailsjs/go/app/App',()=>api);
import TaskFailureDetails from './TaskFailureDetails.vue';
let wrapper;
beforeEach(()=>{vi.clearAllMocks();api.ListTaskFailureRuns.mockResolvedValue({runs:[{id:1,state:'completed',started_at:'2026-01-01T00:00:00Z'}],warning:''});api.ListTaskFailures.mockImplementation(({cursor_id})=>Promise.resolve({items:Array.from({length:cursor_id?23:50},(_,i)=>({id:i+1+(cursor_id?50:0),media_id:i+1+(cursor_id?50:0),error_summary:'失败',failed_at:'2026-01-01T00:00:00Z'})),total:73,next_cursor:cursor_id?0:50,records_complete:true}));api.PreviewTaskFailureRetry.mockResolvedValue({token:'frozen',eligible_count:1,skipped_count:0});api.ConfirmTaskFailureRetry.mockResolvedValue('operation');api.GetTaskFailureRetryResults.mockResolvedValue({state:'completed',accepted:1,skipped:0,failed:0,total:1,items:[],next_offset:0});});
afterEach(()=>wrapper?.unmount());
const button=(text)=>wrapper.findAll('button').find(b=>b.text()===text);
it('reaches the 51st failure and freezes only selected IDs',async()=>{wrapper=mount(TaskFailureDetails,{props:{taskKey:'technical'}});await button('查看完整失败记录').trigger('click');await flushPromises();expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(50);await button('加载更多失败').trigger('click');await flushPromises();expect(wrapper.findAll('input[type=checkbox]')).toHaveLength(73);await wrapper.findAll('input[type=checkbox]')[50].setValue(true);await button('重试所选（1）').trigger('click');await flushPromises();expect(api.PreviewTaskFailureRetry).toHaveBeenCalledWith({run_id:1,item_ids:[51]});await button('确认重试').trigger('click');await flushPromises();expect(api.ConfirmTaskFailureRetry).toHaveBeenCalledTimes(1);expect(wrapper.text()).toContain('不代表处理成功');});
it('omits item_ids for all and blocks incomplete runs',async()=>{wrapper=mount(TaskFailureDetails,{props:{taskKey:'proxy'}});await button('查看完整失败记录').trigger('click');await flushPromises();await button('重试本次全部失败').trigger('click');await flushPromises();expect(api.PreviewTaskFailureRetry).toHaveBeenCalledWith({run_id:1});wrapper.unmount();api.ListTaskFailures.mockResolvedValue({items:[{id:1,media_id:1}],total:73,next_cursor:0,records_complete:false});wrapper=mount(TaskFailureDetails,{props:{taskKey:'proxy'}});await button('查看完整失败记录').trigger('click');await flushPromises();expect(button('重试本次全部失败').attributes('disabled')).toBeDefined();});

it('discards a late page after changing diagnostic run', async () => {
  let resolveOld;
  api.ListTaskFailureRuns.mockResolvedValue({ runs: [{ id: 1 }, { id: 2 }], warning: '' });
  api.ListTaskFailures.mockImplementationOnce(() => new Promise(resolve => { resolveOld = resolve; }))
    .mockResolvedValue({ items: [{ id: 2, media_id: 2, error_summary: 'new failure' }], total: 1, next_cursor: 0, records_complete: true });
  wrapper = mount(TaskFailureDetails, { props: { taskKey: 'technical' } });
  await button('查看完整失败记录').trigger('click');
  await flushPromises();
  await wrapper.find('select').setValue(2);
  await flushPromises();
  resolveOld({ items: [{ id: 1, media_id: 1, error_summary: 'old failure' }], total: 1, next_cursor: 0, records_complete: true });
  await flushPromises();
  expect(wrapper.text()).toContain('new failure');
  expect(wrapper.text()).not.toContain('old failure');
});

it('keeps expanded result pages while polling progress', async () => {
  vi.useFakeTimers();
  try {
    api.GetTaskFailureRetryResults.mockImplementation((_id, offset) => Promise.resolve({
      state: 'running', total: 73, accepted: 73, skipped: 0, failed: 0,
      items: [{ item_id: offset + 1, media_id: offset + 1, status: 'accepted', reason: 'queued' }],
      next_offset: offset ? 0 : 50
    }));
    wrapper = mount(TaskFailureDetails, { props: { taskKey: 'technical' } });
    await button('查看完整失败记录').trigger('click');
    await flushPromises();
    await button('重试本次全部失败').trigger('click');
    await flushPromises();
    await button('确认重试').trigger('click');
    await flushPromises();
    await button('更多提交结果').trigger('click');
    await flushPromises();
    await vi.advanceTimersByTimeAsync(500);
    expect(wrapper.text()).toContain('视频 #51 · 已接受');
    expect(wrapper.text()).toContain('视频 #1 · 已接受');
  } finally { vi.useRealTimers(); }
});

it('refreshes retry eligibility after submission and keeps the submission result', async () => {
  const page = {
    items: [{ id: 7, media_id: 1586, error_summary: 'AI 请求超时', failed_at: '2026-01-01T00:00:00Z' }],
    total: 1, next_cursor: 0, records_complete: true
  };
  api.ListTaskFailures
    .mockResolvedValueOnce({ ...page, item_states: { 7: 'failed' }, active_total: 1 })
    .mockResolvedValueOnce({ ...page, item_states: { 7: 'queued' }, active_total: 0 })
    .mockResolvedValueOnce({ ...page, item_states: { 7: 'succeeded' }, active_total: 0 });
  wrapper = mount(TaskFailureDetails, { props: { taskKey: 'ai_tagging' } });
  await button('查看完整失败记录').trigger('click');
  await flushPromises();
  expect(wrapper.text()).toContain('视频 #1586 · AI 请求超时');
  await wrapper.get('input').setValue(true);
  await button('重试所选（1）').trigger('click');
  await flushPromises();
  await button('确认重试').trigger('click');
  await flushPromises();

  expect(wrapper.emitted('retry-settled')).toHaveLength(1);
  expect(api.ListTaskFailures).toHaveBeenCalledTimes(2);
  expect(wrapper.text()).toContain('共 1 条历史失败记录，当前仍失败 0 条');
  expect(wrapper.text()).toContain('[已排队待重试] 原失败：AI 请求超时');
  expect(wrapper.get('input').element.disabled).toBe(true);
  expect(wrapper.get('input').element.checked).toBe(false);
  expect(button('重试所选（0）').element.disabled).toBe(true);
  expect(button('重试本次全部失败').element.disabled).toBe(true);

  await wrapper.setProps({ refreshKey: 'idle|1|0|0' });
  await flushPromises();
  expect(wrapper.text()).toContain('[已恢复成功]');
  expect(wrapper.get('input').element.disabled).toBe(true);
  expect(wrapper.text()).toContain('重试提交：已接受 1');
});

it.each([73, 223])('refreshes the total and cursor after loading %i failures', async loaded => {
  let total = loaded;
  api.ListTaskFailureRuns.mockResolvedValue({ runs: [{ id: 1, state: 'running', started_at: '2026-01-01T00:00:00Z' }] });
  api.ListTaskFailures.mockImplementation(async ({ cursor_id, limit }) => {
    const end = Math.min(cursor_id + limit, total);
    const items = Array.from({ length: end - cursor_id }, (_, index) => ({
      id: cursor_id + index + 1, media_id: cursor_id + index + 1,
      error_summary: 'AI 请求超时', failed_at: '2026-01-01T00:01:00Z'
    }));
    return {
      items, item_states: Object.fromEntries(items.map(item => [item.id, 'failed'])),
      total, active_total: total, next_cursor: end < total ? end : 0, records_complete: true
    };
  });
  wrapper = mount(TaskFailureDetails, { props: { taskKey: 'ai_tagging' } });
  await button('查看完整失败记录').trigger('click');
  await flushPromises();
  for (let offset = 50; offset < loaded; offset += 50) {
    await button('加载更多失败').trigger('click');
    await flushPromises();
  }
  expect(wrapper.findAll('input')).toHaveLength(loaded);
  expect(button('加载更多失败')).toBeUndefined();

  total += 2;
  await wrapper.setProps({ refreshKey: `running|0|${total}` });
  await flushPromises();
  expect(wrapper.text()).toContain(`共 ${total} 条失败记录。`);
  expect(wrapper.findAll('input')).toHaveLength(loaded);
  await button('加载更多失败').trigger('click');
  await flushPromises();
  expect(wrapper.findAll('input')).toHaveLength(total);
  expect(wrapper.text()).toContain(`视频 #${total}`);
});
