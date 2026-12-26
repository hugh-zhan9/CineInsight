import { flushPromises, mount } from '@vue/test-utils';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => ({
  GetSemanticIndexStatus: vi.fn(),
  StartSemanticIndex: vi.fn(),
  CancelSemanticIndex: vi.fn(),
  TestAITaggingConnection: vi.fn(),
}));
const analysisApi = vi.hoisted(() => ({
  testCapabilityConnection: vi.fn(),
}));
vi.mock('../../../wailsjs/go/app/App', () => api);
vi.mock('../../utils/videoAnalysisAPI.js', () => ({ videoAnalysisAPI: analysisApi }));
vi.mock('../PhotoAITaskPanel.vue', () => ({ default: { template: '<div />' } }));

import AITagSection, { SEMANTIC_INDEX_FIELDS } from './AITagSection.vue';

// 打标失败率高时分不清是接口不通还是抽帧出错：设置页给一个用表单当前值发请求的测试按钮。
describe('AITagSection connection test', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    delete window.runtime;
    api.GetSemanticIndexStatus.mockResolvedValue({ available: true });
  });

  it('sends the form values and shows the backend verdict', async () => {
    api.TestAITaggingConnection.mockResolvedValue({ ok: true, message: '连接正常，模型已响应（120 ms）', reply: 'OK' });
    const form = { ai_tagging_base_url: 'http://127.0.0.1:1234/v1', ai_tagging_api_key: 'k', ai_tagging_model: 'vision-x' };
    const wrapper = mount(AITagSection, { props: { form } });
    await flushPromises();

    await wrapper.get('[data-test="ai-connection-test"]').trigger('click');
    await flushPromises();

    expect(api.TestAITaggingConnection).toHaveBeenCalledWith({ base_url: 'http://127.0.0.1:1234/v1', api_key: 'k', model: 'vision-x' });
    const result = wrapper.get('[data-test="ai-connection-result"]');
    expect(result.text()).toContain('连接正常');
    expect(result.text()).toContain('回复「OK」');
    expect(result.classes()).toContain('ai-connection-test__result--ok');
  });

  it('renders a failed probe in the error style, including a thrown binding error', async () => {
    api.TestAITaggingConnection.mockResolvedValueOnce({ ok: false, message: 'API Key 无效或没有权限（HTTP 401）' });
    const wrapper = mount(AITagSection, { props: { form: { ai_tagging_base_url: 'http://x', ai_tagging_model: 'm' } } });
    await flushPromises();
    await wrapper.get('[data-test="ai-connection-test"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('[data-test="ai-connection-result"]').classes()).toContain('ai-connection-test__result--error');
    expect(wrapper.text()).toContain('HTTP 401');

    api.TestAITaggingConnection.mockRejectedValueOnce(new Error('bridge down'));
    await wrapper.get('[data-test="ai-connection-test"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('[data-test="ai-connection-result"]').text()).toContain('测试失败');
  });
});

describe('AITagSection capability routing overrides and probes', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    delete window.runtime;
    api.GetSemanticIndexStatus.mockResolvedValue({ available: true });
  });

  it('collapses routing overrides when empty and expands when any vision or text override is set', async () => {
    const collapsed = mount(AITagSection, {
      props: { form: { ai_tagging_base_url: 'https://api.openai.com/v1', ai_tagging_model: 'gpt-4o' } }
    });
    await flushPromises();
    expect(collapsed.get('details.ai-routing-overrides').attributes('open')).toBeUndefined();

    const expanded = mount(AITagSection, {
      props: { form: { ai_tagging_base_url: 'https://api.openai.com/v1', ai_text_model: 'gpt-4o-mini' } }
    });
    await flushPromises();
    expect(expanded.get('details.ai-routing-overrides').attributes('open')).toBeDefined();
  });

  it('shows cross-host API key hint only when override URL host differs from default host and key is blank', async () => {
    const form = {
      ai_tagging_base_url: 'https://api.openai.com/v1',
      ai_tagging_api_key: 'default-secret',
      ai_vision_base_url: 'https://vision.example.com/v1',
      ai_vision_api_key: '',
      ai_text_base_url: 'https://api.openai.com/v2',
      ai_text_api_key: '',
      ai_embedding_base_url: 'https://embed.example.com/v1',
      ai_embedding_api_key: 'emb-secret'
    };
    const wrapper = mount(AITagSection, { props: { form } });
    await flushPromises();

    expect(wrapper.find('[data-test="ai-vision-cross-host-hint"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="ai-text-cross-host-hint"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="ai-embedding-cross-host-hint"]').exists()).toBe(false);

    await wrapper.get('[data-test="ai-vision-api-key"]').setValue('vision-secret');
    expect(wrapper.find('[data-test="ai-vision-cross-host-hint"]').exists()).toBe(false);

    await wrapper.get('[data-test="ai-embedding-api-key"]').setValue('');
    expect(wrapper.find('[data-test="ai-embedding-cross-host-hint"]').exists()).toBe(true);
  });

  it('probes vision and text slots via videoAnalysisAPI with cross-host key isolation', async () => {
    analysisApi.testCapabilityConnection
      .mockResolvedValueOnce({ ok: true, slot: 'vision', message: '视觉多模态连通正常，模型已响应（140 ms）', reply: 'OK' })
      .mockResolvedValueOnce({ ok: true, slot: 'text', message: '连接正常，模型已响应（95 ms）', reply: 'OK' });

    const form = {
      ai_tagging_base_url: 'https://api.openai.com/v1',
      ai_tagging_api_key: 'default-secret',
      ai_tagging_model: 'gpt-4o',
      ai_vision_base_url: 'https://vision.example.com/v1',
      ai_vision_api_key: '',
      ai_vision_model: 'qwen-vl',
      ai_text_base_url: '',
      ai_text_api_key: '',
      ai_text_model: 'gpt-4o-mini'
    };
    const wrapper = mount(AITagSection, { props: { form } });
    await flushPromises();

    await wrapper.get('[data-test="ai-vision-connection-test"]').trigger('click');
    await flushPromises();
    expect(analysisApi.testCapabilityConnection).toHaveBeenNthCalledWith(1, {
      slot: 'vision',
      base_url: 'https://vision.example.com/v1',
      api_key: '',
      model: 'qwen-vl',
      check_vision: true
    });
    const visionResult = wrapper.get('[data-test="ai-vision-connection-result"]');
    expect(visionResult.classes()).toContain('ai-connection-test__result--ok');
    expect(visionResult.text()).toContain('视觉多模态连通正常');
    expect(visionResult.text()).toContain('回复「OK」');

    await wrapper.get('[data-test="ai-text-connection-test"]').trigger('click');
    await flushPromises();
    expect(analysisApi.testCapabilityConnection).toHaveBeenNthCalledWith(2, {
      slot: 'text',
      base_url: 'https://api.openai.com/v1',
      api_key: 'default-secret',
      model: 'gpt-4o-mini',
      check_vision: false
    });
    const textResult = wrapper.get('[data-test="ai-text-connection-result"]');
    expect(textResult.classes()).toContain('ai-connection-test__result--ok');
    expect(textResult.text()).toContain('连接正常');
  });

  it('probes embedding slot, shows returned dimension, and includes embedding overrides in SEMANTIC_INDEX_FIELDS', async () => {
    expect(SEMANTIC_INDEX_FIELDS).toEqual(expect.arrayContaining([
      'ai_tagging_base_url',
      'ai_tagging_api_key',
      'ai_tagging_model',
      'semantic_embedding_model',
      'ai_embedding_base_url',
      'ai_embedding_api_key'
    ]));

    analysisApi.testCapabilityConnection.mockResolvedValueOnce({
      ok: true,
      slot: 'embedding',
      dimension: 1536,
      message: '向量接口正常'
    });
    const ensureSaved = vi.fn().mockResolvedValue(false);
    const form = {
      ai_tagging_base_url: 'https://api.openai.com/v1',
      ai_tagging_api_key: 'default-key',
      semantic_embedding_model: 'text-embedding-3-small',
      ai_embedding_base_url: 'https://embed.example.com/v1',
      ai_embedding_api_key: 'embed-key'
    };
    const wrapper = mount(AITagSection, { props: { form, ensureSaved } });
    await flushPromises();

    await wrapper.get('[data-test="ai-embedding-connection-test"]').trigger('click');
    await flushPromises();
    expect(analysisApi.testCapabilityConnection).toHaveBeenCalledWith({
      slot: 'embedding',
      base_url: 'https://embed.example.com/v1',
      api_key: 'embed-key',
      model: 'text-embedding-3-small'
    });
    const embedResult = wrapper.get('[data-test="ai-embedding-connection-result"]');
    expect(embedResult.classes()).toContain('ai-connection-test__result--ok');
    expect(embedResult.text()).toContain('1536 维');

    await wrapper.findAll('.semantic-index-controls button')[0].trigger('click');
    await flushPromises();
    expect(ensureSaved).toHaveBeenCalledWith(SEMANTIC_INDEX_FIELDS, '构建语义索引');
  });

  it('binds ai_tagging_suggest_new_tags with closed-set disclosure and replaces stale WhisperX/Qwen wording', async () => {
    const form = { ai_tagging_suggest_new_tags: false };
    const wrapper = mount(AITagSection, { props: { form } });
    await flushPromises();

    const checkbox = wrapper.get('[data-test="ai-tagging-suggest-new-tags"]');
    expect(checkbox.element.checked).toBe(false);
    await checkbox.setValue(true);
    expect(form.ai_tagging_suggest_new_tags).toBe(true);

    expect(wrapper.text()).toContain('严格闭集');
    expect(wrapper.text()).toContain('Apple 系统语音识别');
    expect(wrapper.text()).not.toContain('WhisperX');
    expect(wrapper.text()).not.toContain('Qwen');
  });
});
