import { flushPromises, mount } from '@vue/test-utils';

// 应用内确认框取代了失效的 window.confirm：默认答"确定"，需要"取消"的用例单独覆盖。
const feedback = vi.hoisted(() => ({
  confirmAction: vi.fn(() => Promise.resolve(true)),
  notify: vi.fn(),
  notifyError: vi.fn(),
  notifySuccess: vi.fn()
}));
vi.mock('../utils/feedback.js', async (importOriginal) => ({
  ...(await importOriginal()),
  ...feedback
}));
import { beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => ({
  CreateTagWithCategory: vi.fn(),
  MergeTags: vi.fn(),
  PreviewTagMergePreferences: vi.fn(),
  MergeTagsFromPreferencePreview: vi.fn(),
  UpdateTagWithCategory: vi.fn(),
  GetAITagLibrary: vi.fn(),
  TriggerAITagging: vi.fn(),
  CreateTagCategory: vi.fn(),
  RenameTagCategory: vi.fn(),
  DeleteTagCategory: vi.fn(),
  PreviewTagPersonConversion: vi.fn(),
  ConvertTagToPerson: vi.fn(),
  GetTagUsageCounts: vi.fn(),
  ListTagPersonConversions: vi.fn(),
  UndoTagPersonConversion: vi.fn()
}));

vi.mock('../../wailsjs/go/main/App', () => api);

import TagManagerDialog from './TagManagerDialog.vue';
import { clearToasts, feedbackState, runToastAction } from '../utils/feedback.js';
import * as recentOperations from '../utils/recentOperations.js';

const tags = [
  { id: 1, name: '旅行', color: '#111111', is_system: false, automatic_kind: '' },
  { id: 2, name: '旅游', color: '#222222', is_system: false, automatic_kind: '' },
  { id: 3, name: '动作', color: '#333333', is_system: true, automatic_kind: '' },
  { id: 4, name: '激烈动作', color: '#444444', is_system: true, automatic_kind: '' },
  { id: 5, name: '短视频', color: '#555555', is_system: false, automatic_kind: 'short_video' }
];

beforeEach(() => {
  vi.clearAllMocks();
  api.MergeTags.mockResolvedValue({ target_tag_id: 1, merged_tag_count: 1 });
  api.PreviewTagMergePreferences.mockResolvedValue({status:'ok',data:{has_feedback:false,token:'',effect:''}});
  api.MergeTagsFromPreferencePreview.mockResolvedValue({status:'ok',data:{target_tag_id:1,merged_tag_count:1}});
  api.GetAITagLibrary.mockResolvedValue([]);
  api.TriggerAITagging.mockResolvedValue(false);
  api.PreviewTagPersonConversion.mockResolvedValue({ tag_id: 1, tag_name: '旅行', video_count: 2, image_count: 1, people: [] });
  api.ConvertTagToPerson.mockResolvedValue({ person: { id: 7, display_name: '旅行' }, video_count: 2, image_count: 1 });
  feedback.confirmAction.mockResolvedValue(true);
  api.GetTagUsageCounts.mockResolvedValue({});
  api.ListTagPersonConversions.mockResolvedValue([]);
});

it('shows the reviewed merged preference and submits only its token', async () => {
  api.PreviewTagMergePreferences.mockResolvedValue({status:'ok',data:{has_feedback:true,token:'frozen',effect:'downweight'}});
  const wrapper = mount(TagManagerDialog, { props: { tags, visible: true }, global: { stubs: { Teleport: true } } });
  await flushPromises();
  wrapper.vm.mergeTargetId = 1; wrapper.vm.mergeSourceIds = [2]; await wrapper.vm.$nextTick();
  await wrapper.vm.handleMergeTags(); await flushPromises();
  expect(feedback.confirmAction.mock.calls.at(-1)[0].message).toContain('合并后的标签将减少推荐');
  expect(api.MergeTagsFromPreferencePreview).toHaveBeenCalledWith('frozen');
  expect(api.MergeTags).not.toHaveBeenCalled(); wrapper.unmount();
});

describe('标签转为人物入口', () => {
  const personTags = tags.map(tag => ({ ...tag, namespace: tag.id === 1 ? '人物' : '' }));

  it('人物分类标签可转换，成功后局部移除并通知宿主刷新媒体', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: personTags } });
    const rows = wrapper.findAll('.tag-edit-row');
    expect(rows[4].text()).not.toContain('转为人物');
    await rows[0].findAll('button').find(button => button.text() === '转为人物').trigger('click');
    await flushPromises();
    expect(wrapper.get('.tag-person-conversion').text()).toContain('2 部视频、1 张图片');
    await wrapper.get('.tag-person-conversion .btn--primary').trigger('click');
    await flushPromises();
    expect(wrapper.find('.tag-person-conversion').exists()).toBe(false);
    expect(wrapper.findAll('.tag-edit-row')).toHaveLength(tags.length - 1);
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
    expect(wrapper.emitted('person-converted')[0][0]).toMatchObject({ tag_id: 1, person: { id: 7 } });
    wrapper.unmount();
  });

  it('未保存的标签修改必须先保存，返回转换页只回标签管理', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: personTags } });
    const row = wrapper.findAll('.tag-edit-row')[0];
    await row.get('input[type="text"]').setValue('改名未保存');
    await row.findAll('button').find(button => button.text() === '转为人物').trigger('click');
    expect(api.PreviewTagPersonConversion).not.toHaveBeenCalled();
    expect(feedback.notifyError).toHaveBeenCalledWith(expect.stringContaining('先保存'));
    await row.get('input[type="text"]').setValue('旅行');
    await row.findAll('button').find(button => button.text() === '转为人物').trigger('click');
    await flushPromises();
    await wrapper.get('.tag-person-conversion .btn--secondary').trigger('click');
    expect(wrapper.emitted('close')).toBeUndefined();
    expect(wrapper.find('.tag-list-container').exists()).toBe(true);
    wrapper.unmount();
  });

  it('所有非自动标签（含未分类与其他分类）均显示转换入口，自动标签不显示也不能转换', async () => {
    const categorized = tags.map((tag, index) => ({ ...tag, namespace: ['人物', '场景', '', '人物关系', '自动'][index] }));
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: categorized } });
    expect(wrapper.findAll('.tag-edit-row').map(row => row.text().includes('转为人物'))).toEqual([true, true, true, true, false]);
    wrapper.vm.openPersonConversion(categorized[4]);
    expect(wrapper.vm.conversionTagID).toBe(0);
    expect(api.PreviewTagPersonConversion).not.toHaveBeenCalled();

    const unclassifiedRow = wrapper.findAll('.tag-edit-row')[2];
    await unclassifiedRow.findAll('button').find(button => button.text() === '转为人物').trigger('click');
    await flushPromises();
    expect(api.PreviewTagPersonConversion).toHaveBeenCalledWith(3);
    wrapper.unmount();
  });

  it('修改分类但尚未保存时不能转换，还原后才允许打开转换面板', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: personTags } });
    const row = wrapper.findAll('.tag-edit-row')[1];
    await row.get('.tag-category-edit').setValue('人物');
    await row.findAll('button').find(button => button.text() === '转为人物').trigger('click');
    expect(api.PreviewTagPersonConversion).not.toHaveBeenCalled();
    expect(feedback.notifyError).toHaveBeenCalledWith(expect.stringContaining('先保存'));
    await row.get('.tag-category-edit').setValue('');
    expect(row.text()).toContain('转为人物');
    await row.findAll('button').find(button => button.text() === '转为人物').trigger('click');
    await flushPromises();
    expect(api.PreviewTagPersonConversion).toHaveBeenCalledWith(2);
    wrapper.unmount();
  });
});

describe('TagManagerDialog merge picker', () => {
  it('filters ordinary source labels and merges checkbox-selected sources', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    const target = wrapper.get('.merge-target-select');
    expect(target.findAll('option').map(option => option.text())).toEqual([
      '选择要保留的标签',
      '旅行', '旅游', '动作', '激烈动作'
    ]);
    await target.setValue('1');
    const filter = wrapper.get('[aria-label="筛选待合并标签"]');
    await filter.setValue('旅游');

    const sources = wrapper.findAll('.merge-source-option');
    expect(sources).toHaveLength(1);
    expect(sources[0].text()).toContain('旅游');
    await sources[0].get('input[type="checkbox"]').setValue(true);
    expect(wrapper.text()).toContain('已选 1 个');

    await wrapper.get('.merge-actions .btn--primary').trigger('click');
    await flushPromises();

    expect(feedback.confirmAction).toHaveBeenCalledOnce();
    expect(api.MergeTags).toHaveBeenCalledWith([2], 1);
  });

  it('keeps all targets available while filtering sources', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });

    const target = wrapper.get('.merge-target-select');
    expect(target.findAll('option').map(option => option.text())).toEqual([
      '选择要保留的标签',
      '旅行', '旅游', '动作', '激烈动作'
    ]);
    await wrapper.get('.merge-target-select').setValue('3');
    await wrapper.get('[aria-label="筛选待合并标签"]').setValue('旅行');

    expect(wrapper.findAll('.merge-source-option').map(option => option.text())).toEqual(['旅行']);
    expect(target.findAll('option').map(option => option.text())).toContain('动作');
    expect(target.findAll('option').map(option => option.text())).toContain('旅行');
    expect(wrapper.findAll('.merge-source-option').map(option => option.text())).not.toContain('短视频自动标签');

    await wrapper.get('.merge-source-option input[type="checkbox"]').setValue(true);
    await wrapper.get('.merge-actions .btn--primary').trigger('click');
    await flushPromises();

    expect(api.MergeTags).toHaveBeenCalledWith([1], 3);
  });

  it('allows an AI tag source when the retained target is ordinary', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await wrapper.get('.merge-target-select').setValue('1');
    await wrapper.get('[aria-label="筛选待合并标签"]').setValue('动作');

    expect(wrapper.findAll('.merge-source-option').map(option => option.text())).toEqual(['动作', '激烈动作']);
    await wrapper.findAll('.merge-source-option input[type="checkbox"]')[0].setValue(true);
    await wrapper.get('.merge-actions .btn--primary').trigger('click');
    await flushPromises();

    expect(api.MergeTags).toHaveBeenCalledWith([3], 1);
  });

});

describe('TagManagerDialog tag list search', () => {
  const listNames = wrapper =>
    wrapper.findAll('.tag-edit-row').map(row => row.get('input[type="text"]').element.value);

  it('filters the tag list by name and reports the visible count', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    expect(listNames(wrapper)).toHaveLength(tags.length);
    expect(wrapper.get('.tag-list-count').text()).toContain(String(tags.length));

    await wrapper.get('.tag-filter-input').setValue('旅');

    expect(listNames(wrapper)).toEqual(['旅行', '旅游']);
    expect(wrapper.get('.tag-list-count').text()).toBe('显示 2 / 5');
  });

  it('matches AI and automatic tags too, case-insensitively', async () => {
    const wrapper = mount(TagManagerDialog, {
      props: {
        visible: true,
        tags: [...tags, { id: 6, name: 'Anime', color: '#666666', is_system: true, automatic_kind: '' }]
      }
    });

    await wrapper.get('.tag-filter-input').setValue('动作');
    expect(listNames(wrapper)).toEqual(['动作', '激烈动作']);

    await wrapper.get('.tag-filter-input').setValue('anime');
    expect(listNames(wrapper)).toEqual(['Anime']);

    await wrapper.get('.tag-filter-input').setValue('短视频');
    expect(listNames(wrapper)).toEqual(['短视频']);
  });

  it('shows a no-match hint without hiding the empty-library hint', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await wrapper.get('.tag-filter-input').setValue('不存在的标签');

    expect(listNames(wrapper)).toEqual([]);
    expect(wrapper.text()).toContain('没有匹配');

    const empty = mount(TagManagerDialog, { props: { visible: true, tags: [] } });
    expect(empty.text()).toContain('暂无标签');
  });

  it('keeps a row visible while its name is edited away from the keyword', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await wrapper.get('.tag-filter-input').setValue('旅行');
    expect(listNames(wrapper)).toEqual(['旅行']);

    await wrapper.get('.tag-edit-row input[type="text"]').setValue('假期');

    // 行内改名不应让该行中途消失，否则用户点不到“保存”。
    expect(listNames(wrapper)).toEqual(['假期']);
    expect(wrapper.vm.localTags.find(t => t.id === 1).name).toBe('假期');
  });

  it('allows all non-automatic tags to be edited', () => {
    // 回归：automatic_kind 为空字符串时，:disabled="a || b" 会得到 ''，
    // 而 Vue 对布尔属性把空字符串视为 true，导致普通标签无法改名/改色。
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    const state = wrapper.findAll('.tag-edit-row').map(row => ({
      name: row.get('input[type="text"]').element.value,
      nameDisabled: row.get('input[type="text"]').element.disabled,
      colorDisabled: row.get('input[type="color"]').element.disabled
    }));

    expect(state.find(s => s.name === '旅行')).toMatchObject({ nameDisabled: false, colorDisabled: false });
    expect(state.find(s => s.name === '动作')).toMatchObject({ nameDisabled: false, colorDisabled: false });
    expect(state.find(s => s.name === '短视频')).toMatchObject({ nameDisabled: true, colorDisabled: true });
  });

  it('resets the keyword when the dialog is reopened', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: false, tags } });
    await wrapper.setProps({ visible: true });
    await wrapper.get('.tag-filter-input').setValue('旅');
    expect(wrapper.vm.tagKeyword).toBe('旅');

    await wrapper.setProps({ visible: false });
    await wrapper.setProps({ visible: true });

    expect(wrapper.vm.tagKeyword).toBe('');
    expect(listNames(wrapper)).toHaveLength(tags.length);
  });
});

describe('TagManagerDialog categories', () => {
  it('creates a tag with a category and clears both inputs after success', async () => {
    api.CreateTagWithCategory.mockResolvedValue({ id: 6, name: '夜景', namespace: '场景' });
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: tags.map(t => t.id === 1 ? { ...t, namespace: '场景' } : t) } });
    await wrapper.get('input[placeholder="输入标签名称…"]').setValue('夜景');
    await wrapper.get('[aria-label="新标签的主题分类"]').setValue('场景');
    await wrapper.get('.setting-item .btn--primary').trigger('click');
    expect(api.CreateTagWithCategory).toHaveBeenCalledWith('夜景', '', '场景');
    expect(wrapper.get('input[placeholder="输入标签名称…"]').element.value).toBe('');
    expect(wrapper.get('[aria-label="新标签的主题分类"]').element.value).toBe('');
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
  });

  it('saves category changes for either legacy type and locks automatic categories', async () => {
    api.UpdateTagWithCategory.mockResolvedValue();
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: tags.map(t => t.id === 2 ? { ...t, namespace: '旅行主题' } : t) } });
    const rows = wrapper.findAll('.tag-edit-row');
    await rows[0].get('.tag-category-edit').setValue('旅行主题');
    await rows[0].get('button').trigger('click');
    expect(api.UpdateTagWithCategory).toHaveBeenCalledWith(1, '旅行', '#111111', '旅行主题');
    expect(rows[2].get('.tag-category-edit').element.disabled).toBe(false);
    await rows[2].get('input[type="text"]').setValue('新动作');
    await rows[2].get('button').trigger('click');
    expect(api.UpdateTagWithCategory).toHaveBeenCalledWith(3, '新动作', '#333333', '');
    expect(rows[4].get('.tag-category-edit').element.disabled).toBe(true);
  });

  it('creates, renames and deletes a shared category for ordinary and AI tags', async () => {
    api.CreateTagCategory.mockResolvedValue();
    api.RenameTagCategory.mockResolvedValue();
    api.DeleteTagCategory.mockResolvedValue();
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await flushPromises();
    await wrapper.get('[aria-label="新分类名称"]').setValue('题材');
    const choices = wrapper.findAll('.category-tag-picker input[type="checkbox"]');
    await choices[0].setValue(true);
    await choices[2].setValue(true);
    await wrapper.get('.category-create button').trigger('click');
    await flushPromises();
    expect(api.CreateTagCategory).toHaveBeenCalledWith('题材', [1, 3]);
    expect(wrapper.text()).toContain('题材 · 2 个标签');
    await wrapper.get('[aria-label="重命名分类 题材"]').setValue('内容');
    await wrapper.get('.category-row .btn--secondary').trigger('click');
    await flushPromises();
    expect(api.RenameTagCategory).toHaveBeenCalledWith('题材', '内容');
    await wrapper.get('.category-delete').trigger('click');
    await flushPromises();
    expect(api.DeleteTagCategory).toHaveBeenCalledWith('内容');
    expect(wrapper.vm.localTags.filter(tag => [1, 3].includes(tag.id)).every(tag => tag.namespace === '')).toBe(true);
  });

  it('shows the automatic category as read-only and excludes it from new tag choices', async () => {
    const withAutomaticCategory = tags.map(tag => tag.id === 5 ? { ...tag, namespace: '自动' } : tag);
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: withAutomaticCategory } });
    expect(wrapper.get('[aria-label="新标签的主题分类"]').findAll('option').map(option => option.text())).not.toContain('自动');
    expect(wrapper.text()).toContain('系统分类，不可改名或删除');
    expect(wrapper.find('.category-row input').exists()).toBe(false);
    expect(wrapper.find('.category-delete').exists()).toBe(false);
  });
});


describe('unified tag management', () => {
  it('manages tags and categories on one page without type switches or library APIs', () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    expect(wrapper.find('[role="tab"]').exists()).toBe(false);
    expect(wrapper.find('[aria-label="选择目标标签类型"]').exists()).toBe(false);
    expect(wrapper.text()).not.toContain('AI 标签库');
    expect(wrapper.text()).not.toContain('普通标签');
    expect(wrapper.find('[aria-label="新分类名称"]').exists()).toBe(true);
    expect(api.GetAITagLibrary).not.toHaveBeenCalled();
  });

  it('preserves edits and reports a failed row save', async () => {
    api.UpdateTagWithCategory.mockRejectedValueOnce('database unavailable');
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    const row = wrapper.findAll('.tag-edit-row')[2];
    await row.get('input[type="text"]').setValue('新名字');
    await row.get('button').trigger('click');
    await flushPromises();
    expect(row.get('input[type="text"]').element.value).toBe('新名字');
    expect(wrapper.emitted('tags-changed')).toBeUndefined();
    expect(feedback.notifyError).toHaveBeenCalledWith(expect.stringContaining('database unavailable'));
  });

  it('offers the existing delete confirmation for a legacy AI tag', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await wrapper.findAll('.tag-edit-row')[2].findAll('button').find(button => button.text() === '删除').trigger('click');
    expect(wrapper.emitted('request-delete-tag')[0][0].id).toBe(3);
  });
});

// META-14（D-PC37）：标签管理有未保存的行时关闭要确认；合并确认框显示受影响的媒体数。
describe('TagManagerDialog META-14 防误删与未保存修改', () => {
  it('META-14 asks before discarding unsaved rows and keeps the dialog when declined', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    // 没有改动时直接关闭，不打扰。
    await wrapper.get('[data-test="tag-manager-close"]').trigger('click');
    await flushPromises();
    expect(feedback.confirmAction).not.toHaveBeenCalled();
    expect(wrapper.emitted('close')).toHaveLength(1);

    await wrapper.findAll('.tag-edit-row')[0].get('input[type="text"]').setValue('旅行改名');
    await wrapper.findAll('.tag-edit-row')[1].get('.tag-category-edit').setValue('');
    await wrapper.findAll('.tag-edit-row')[2].get('input[type="text"]').setValue('动作片');
    expect(wrapper.find('[data-test="tag-dirty-1"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="tag-dirty-3"]').exists()).toBe(true);

    feedback.confirmAction.mockResolvedValueOnce(false);
    await wrapper.get('[data-test="tag-manager-close"]').trigger('click');
    await flushPromises();
    expect(feedback.confirmAction).toHaveBeenCalledWith(expect.objectContaining({ message: expect.stringContaining('放弃 2 项未保存修改？') }));
    expect(wrapper.emitted('close')).toHaveLength(1);

    await wrapper.get('[data-test="tag-manager-close"]').trigger('click');
    await flushPromises();
    expect(wrapper.emitted('close')).toHaveLength(2);
  });

  it('META-14 shows the affected video and image counts before merging', async () => {
    api.GetTagUsageCounts.mockResolvedValue({ 2: { videos: 12, images: 3, trashed_videos: 1, trashed_images: 0 } });
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await wrapper.get('.merge-target-select').setValue('1');
    await wrapper.get('[aria-label="筛选待合并标签"]').setValue('旅游');
    await wrapper.get('.merge-source-option input[type="checkbox"]').setValue(true);

    feedback.confirmAction.mockResolvedValueOnce(false);
    await wrapper.get('.merge-actions .btn--primary').trigger('click');
    await flushPromises();
    expect(api.GetTagUsageCounts).toHaveBeenCalledWith([2]);
    const message = feedback.confirmAction.mock.calls[0][0].message;
    expect(message).toContain('12 部视频、3 张图片（回收站中另有 1 部视频、0 张图片）');
    expect(api.MergeTags).not.toHaveBeenCalled();
  });
});

// META-02（D-PC34）：标签管理列出最近的标签转人物，可撤销。
describe('TagManagerDialog META-02 最近转换与撤销', () => {
  const record = (overrides = {}) => ({
    id: 4, tag_id: 1, tag_name: '张三', person_id: 9, person_name: '张三', person_created: true,
    video_count: 3, image_count: 2, state: 'applied', undoable: true, created_at: '2026-09-29T10:00:00Z', ...overrides,
  });

  it('META-02 lists recent conversions and undoes one after confirmation', async () => {
    api.ListTagPersonConversions.mockResolvedValue([record(), record({ id: 3, tag_name: '李四', undoable: false }), record({ id: 2, state: 'undone', undoable: false })]);
    api.UndoTagPersonConversion.mockResolvedValue({ conversion_id: 4, tag: { id: 1, name: '张三' }, video_count: 3, image_count: 2, person_deleted: true });
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await flushPromises();

    expect(api.ListTagPersonConversions).toHaveBeenCalledWith(10);
    expect(wrapper.get('[data-test="tag-conversion-4"]').text()).toContain('「张三」→ 人物「张三」');
    expect(wrapper.get('[data-test="tag-conversion-3"]').text()).toContain('不可撤销');
    expect(wrapper.get('[data-test="tag-conversion-2"]').text()).toContain('已撤销');

    feedback.confirmAction.mockResolvedValueOnce(false);
    await wrapper.get('[data-test="tag-conversion-undo-4"]').trigger('click');
    await flushPromises();
    expect(api.UndoTagPersonConversion).not.toHaveBeenCalled();
    expect(feedback.confirmAction.mock.calls[0][0].message).toContain('这次新建的人物如果已经没有其他关系，也会一并删除');

    await wrapper.get('[data-test="tag-conversion-undo-4"]').trigger('click');
    await flushPromises();
    expect(api.UndoTagPersonConversion).toHaveBeenCalledWith(4);
    expect(wrapper.get('[data-test="tag-conversion-4"]').text()).toContain('已撤销');
    expect(feedback.notify).toHaveBeenCalledWith(expect.stringContaining('新建的人物已删除'));
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
    expect(wrapper.emitted('conversion-undone')[0][0]).toMatchObject({ conversion_id: 4 });
  });

  it('META-02 explains tag_name_taken and keeps the record undoable', async () => {
    api.ListTagPersonConversions.mockResolvedValue([record()]);
    api.UndoTagPersonConversion.mockRejectedValue(new Error('tag_name_taken'));
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await flushPromises();
    await wrapper.get('[data-test="tag-conversion-undo-4"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('.tag-conversion-history').text()).toContain('已经有同名的标签');
    expect(wrapper.find('[data-test="tag-conversion-undo-4"]').exists()).toBe(true);
    expect(wrapper.emitted('tags-changed')).toBeUndefined();
  });

  it('META-02 refreshes the list when the conversion was already undone elsewhere', async () => {
    api.ListTagPersonConversions.mockResolvedValueOnce([record()]).mockResolvedValueOnce([record({ state: 'undone', undoable: false })]);
    api.UndoTagPersonConversion.mockRejectedValue('conversion_not_applied');
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags } });
    await flushPromises();
    await wrapper.get('[data-test="tag-conversion-undo-4"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('.tag-conversion-history').text()).toContain('已经撤销过了');
    expect(api.ListTagPersonConversions).toHaveBeenCalledTimes(2);
    expect(wrapper.get('[data-test="tag-conversion-4"]').text()).toContain('已撤销');
  });
});

// D-P3-06：标签转人物进任务中心「最近操作」，转换后的提示与「最近操作」里都能撤销（UndoTagPersonConversion，不再确认）；
// 「最近转换」列表里的撤销照旧先确认。
describe('D-P3-06 标签转人物可撤销', () => {
  const personTags = tags.map(tag => ({ ...tag, namespace: tag.id === 1 ? '人物' : '' }));
  beforeEach(() => {
    clearToasts();
    recentOperations.clear();
    api.ConvertTagToPerson.mockResolvedValue({ conversion_id: 12, person: { id: 7, display_name: '旅行' }, video_count: 2, image_count: 1 });
  });

  async function convert() {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: personTags } });
    await wrapper.findAll('.tag-edit-row')[0].findAll('button').find(button => button.text() === '转为人物').trigger('click');
    await flushPromises();
    await wrapper.get('.tag-person-conversion .btn--primary').trigger('click');
    await flushPromises();
    return wrapper;
  }

  it('转换成功：提示带「撤销」并记进「最近操作」；撤销不再确认，恢复原标签并通知宿主重读', async () => {
    const wrapper = await convert();
    const toast = feedbackState.toasts.at(-1);
    expect(toast.message).toBe('已转为人物「旅行」，关联 2 部视频、1 张图片，原标签已删除。');
    expect(toast.action.label).toBe('撤销');
    expect(recentOperations.list().map(item => item.label)).toEqual(['标签「旅行」转为人物']);
    expect(wrapper.emitted('person-converted')[0][0]).toMatchObject({ conversion_id: 12, tag_name: '旅行' });

    // 关掉对话框以后撤销也照样通知宿主（对话框组件常挂载在片库页里，只是不显示）。
    await wrapper.setProps({ visible: false });
    api.UndoTagPersonConversion.mockResolvedValue({ conversion_id: 12, tag: { id: 1, name: '旅行' }, video_count: 2, image_count: 1, person_deleted: true });
    expect(await runToastAction(toast.id)).toBe(true);
    expect(feedback.confirmAction).not.toHaveBeenCalled();
    expect(api.UndoTagPersonConversion).toHaveBeenCalledWith(12);
    expect(feedback.notify).toHaveBeenCalledWith('已撤销：恢复标签「旅行」，2 部视频、1 张图片，这次新建的人物已删除。');
    expect(wrapper.emitted('tags-changed')).toHaveLength(2);
    expect(wrapper.emitted('conversion-undone')[0][0]).toMatchObject({ conversion_id: 12 });
    expect(recentOperations.list()).toEqual([]);
    wrapper.unmount();
  });

  it('已经在「最近转换」里撤销过：按撤销完成处理、说一声；原标签名被占用时抛出中文原因，记录留着可再试', async () => {
    const wrapper = await convert();
    const [operation] = recentOperations.list();
    api.UndoTagPersonConversion.mockRejectedValueOnce(new Error('tag_name_taken'));
    await expect(recentOperations.undo(operation.id)).rejects.toThrow('已经有同名的标签');
    expect(recentOperations.list()).toHaveLength(1);

    api.UndoTagPersonConversion.mockRejectedValueOnce('conversion_not_applied');
    expect(await recentOperations.undo(operation.id)).toBe(true);
    expect(feedback.notify).toHaveBeenCalledWith('这次转换已经撤销过了。');
    expect(recentOperations.list()).toEqual([]);
    expect(wrapper.emitted('conversion-undone')).toBeUndefined();
    wrapper.unmount();
  });
});

describe('TagManagerDialog 工作台快筛与批量保存交互', () => {
  const categorizedTags = [
    { id: 1, name: '旅行', color: '#111111', namespace: '场景', automatic_kind: '' },
    { id: 2, name: '旅游', color: '#222222', namespace: '场景', automatic_kind: '' },
    { id: 3, name: '张三', color: '#333333', namespace: '人物', automatic_kind: '' },
    { id: 4, name: '激烈动作', color: '#444444', namespace: '', automatic_kind: '' },
    { id: 5, name: '短视频', color: '#555555', namespace: '自动', automatic_kind: 'short_video' }
  ];

  it('支持主题分类胶囊快筛、与搜索叠加、清空搜索并在重开后重置为全部', async () => {
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: categorizedTags } });
    expect(wrapper.find('[role="tab"]').exists()).toBe(false);
    expect(wrapper.get('.tag-list-count').text()).toBe('共 5 个');

    const chips = wrapper.findAll('.tag-cat-chip');
    expect(chips.map(chip => chip.text())).toEqual(['全部5', '未分类1', '场景2', '人物1', '自动1']);
    expect(chips[0].attributes('aria-pressed')).toBe('true');

    await chips.find(chip => chip.text().startsWith('场景')).trigger('click');
    expect(wrapper.findAll('.tag-edit-row')).toHaveLength(2);
    expect(wrapper.get('.tag-list-count').text()).toBe('显示 2 / 5');

    await wrapper.get('.tag-filter-input').setValue('游');
    expect(wrapper.findAll('.tag-edit-row').map(row => row.get('input[type="text"]').element.value)).toEqual(['旅游']);
    expect(wrapper.get('.tag-list-count').text()).toBe('显示 1 / 5');

    await wrapper.get('.tag-filter-clear').trigger('click');
    expect(wrapper.get('.tag-filter-input').element.value).toBe('');
    expect(wrapper.findAll('.tag-edit-row')).toHaveLength(2);

    await chips.find(chip => chip.text().startsWith('未分类')).trigger('click');
    expect(wrapper.findAll('.tag-edit-row').map(row => row.get('input[type="text"]').element.value)).toEqual(['激烈动作']);

    await wrapper.setProps({ visible: false });
    await wrapper.setProps({ visible: true });
    expect(wrapper.get('.tag-list-count').text()).toBe('共 5 个');
    expect(wrapper.findAll('.tag-edit-row')).toHaveLength(5);
    wrapper.unmount();
  });

  it('未保存变更操作条支持全部保存（只刷新一次）、还原修改以及行内回车保存', async () => {
    api.UpdateTagWithCategory.mockResolvedValue();
    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: categorizedTags } });
    expect(wrapper.find('[data-test="tag-unsaved-bar"]').exists()).toBe(false);

    const rows = wrapper.findAll('.tag-edit-row');
    await rows[0].get('input[type="text"]').setValue('旅行日记');
    await rows[1].get('.tag-category-edit').setValue('人物');

    const unsavedBar = wrapper.get('[data-test="tag-unsaved-bar"]');
    expect(unsavedBar.text()).toContain('有 2 项未保存修改');
    expect(rows[0].get('button').classes()).toContain('btn--primary');

    await wrapper.get('[data-test="tag-revert-all"]').trigger('click');
    expect(wrapper.find('[data-test="tag-unsaved-bar"]').exists()).toBe(false);
    expect(wrapper.findAll('.tag-edit-row')[0].get('input[type="text"]').element.value).toBe('旅行');
    expect(wrapper.findAll('.tag-edit-row')[1].get('.tag-category-edit').element.value).toBe('场景');

    await wrapper.findAll('.tag-edit-row')[0].get('input[type="text"]').setValue('旅行V2');
    await wrapper.findAll('.tag-edit-row')[2].get('input[type="text"]').setValue('李四');
    await wrapper.get('[data-test="tag-save-all"]').trigger('click');
    await flushPromises();

    expect(api.UpdateTagWithCategory).toHaveBeenCalledTimes(2);
    expect(api.UpdateTagWithCategory).toHaveBeenNthCalledWith(1, 1, '旅行V2', '#111111', '场景');
    expect(api.UpdateTagWithCategory).toHaveBeenNthCalledWith(2, 3, '李四', '#333333', '人物');
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
    expect(api.TriggerAITagging).toHaveBeenCalledTimes(1);

    await wrapper.findAll('.tag-edit-row')[3].get('input[type="text"]').setValue('超级动作');
    await wrapper.findAll('.tag-edit-row')[3].get('input[type="text"]').trigger('keyup.enter');
    await flushPromises();
    expect(api.UpdateTagWithCategory).toHaveBeenNthCalledWith(3, 4, '超级动作', '#444444', '');
    expect(wrapper.emitted('tags-changed')).toHaveLength(2);
    wrapper.unmount();
  });

  it('支持多选与全选当前非自动标签批量转为人物，并要求同名人物显式确认归属', async () => {
    api.PreviewTagPersonConversion.mockImplementation(async id => {
      if (id === 1) return { tag_id: 1, tag_name: '旅行', video_count: 2, image_count: 1, people: [] };
      if (id === 3) return { tag_id: 3, tag_name: '张三', video_count: 4, image_count: 0, people: [{ id: 88, display_name: '张三', original_name: 'Zhang' }] };
      return { tag_id: id, tag_name: `标签${id}`, video_count: 1, image_count: 0, people: [] };
    });
    api.ConvertTagToPerson.mockImplementation(async req => ({
      conversion_id: req.tag_id + 100,
      person: { id: req.target_person_id || req.tag_id + 200, display_name: req.tag_name },
      video_count: req.tag_id === 1 ? 2 : 4,
      image_count: req.tag_id === 1 ? 1 : 0
    }));

    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: categorizedTags } });
    // 自动标签（id=5）不提供复选框，全选当前只选中 4 个非自动标签
    expect(wrapper.find('[data-test="tag-select-5"]').exists()).toBe(false);
    await wrapper.get('[data-test="tag-select-all-visible"]').trigger('click');
    expect(wrapper.get('[data-test="tag-batch-convert-bar"]').text()).toContain('已选 4 个标签');

    await wrapper.get('[data-test="tag-batch-clear"]').trigger('click');
    expect(wrapper.find('[data-test="tag-batch-convert-bar"]').exists()).toBe(false);

    // 多选 id=1 和 id=3
    await wrapper.get('[data-test="tag-select-1"]').setValue(true);
    await wrapper.get('[data-test="tag-select-3"]').setValue(true);
    expect(wrapper.get('[data-test="tag-batch-convert-btn"]').text()).toContain('批量转为人物 (2)');

    // 有未保存修改时拒绝进入批量转换
    await wrapper.findAll('.tag-edit-row')[0].get('input[type="text"]').setValue('未保存改名');
    await wrapper.get('[data-test="tag-batch-convert-btn"]').trigger('click');
    expect(feedback.notifyError).toHaveBeenCalledWith(expect.stringContaining('先保存'));
    expect(wrapper.find('[data-test="tag-batch-conversion"]').exists()).toBe(false);
    await wrapper.findAll('.tag-edit-row')[0].get('input[type="text"]').setValue('旅行');

    // 进入批量转换面板
    await wrapper.get('[data-test="tag-batch-convert-btn"]').trigger('click');
    await flushPromises();
    expect(wrapper.find('[data-test="tag-batch-conversion"]').exists()).toBe(true);
    // id=3 存在同名人物，在未选择目标前提交按钮禁用
    const submitBtn = wrapper.get('[data-test="tag-batch-conversion-submit"]');
    expect(submitBtn.attributes('disabled')).toBeDefined();

    // 为 id=3 选择已有同名人物 #88
    await wrapper.get('[data-test="batch-conversion-item-3"] input[value="88"]').setValue(true);
    expect(submitBtn.attributes('disabled')).toBeUndefined();

    await submitBtn.trigger('click');
    await flushPromises();

    expect(api.ConvertTagToPerson).toHaveBeenCalledTimes(2);
    expect(api.ConvertTagToPerson).toHaveBeenNthCalledWith(1, { tag_id: 1, tag_name: '旅行', target_person_id: 0, create_new: true });
    expect(api.ConvertTagToPerson).toHaveBeenNthCalledWith(2, { tag_id: 3, tag_name: '张三', target_person_id: 88, create_new: false });
    expect(wrapper.find('[data-test="tag-batch-conversion"]').exists()).toBe(false);
    expect(wrapper.findAll('.tag-edit-row')).toHaveLength(3);
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
    expect(wrapper.emitted('person-converted')).toHaveLength(1);
    expect(feedback.notify).toHaveBeenCalledWith(expect.stringContaining('已将 2 个标签转为人物'));
    wrapper.unmount();
  });

  it('批量转换部分失败时保留失败项并立即移除已成功转换的标签', async () => {
    api.PreviewTagPersonConversion.mockImplementation(async id => ({
      tag_id: id, tag_name: id === 1 ? '旅行' : '旅游', video_count: 1, image_count: 0, people: []
    }));
    api.ConvertTagToPerson
      .mockResolvedValueOnce({ conversion_id: 101, person: { id: 201, display_name: '旅行' }, video_count: 1, image_count: 0 })
      .mockRejectedValueOnce(new Error('写入冲突'));

    const wrapper = mount(TagManagerDialog, { props: { visible: true, tags: categorizedTags } });
    await wrapper.get('[data-test="tag-select-1"]').setValue(true);
    await wrapper.get('[data-test="tag-select-2"]').setValue(true);
    await wrapper.get('[data-test="tag-batch-convert-btn"]').trigger('click');
    await flushPromises();

    await wrapper.get('[data-test="tag-batch-conversion-submit"]').trigger('click');
    await flushPromises();

    // 停留在批量面板，只剩失败的 id=2，并显示错误原因
    expect(wrapper.find('[data-test="tag-batch-conversion"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="batch-conversion-item-1"]').exists()).toBe(false);
    expect(wrapper.get('[data-test="batch-conversion-item-2"]').text()).toContain('写入冲突');
    // 已成功的 id=1 已被移除
    expect(wrapper.vm.localTags.some(t => t.id === 1)).toBe(false);
    expect(wrapper.vm.localTags.some(t => t.id === 2)).toBe(true);
    expect(wrapper.emitted('tags-changed')).toHaveLength(1);
    wrapper.unmount();
  });
});
