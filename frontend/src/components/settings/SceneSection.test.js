import { flushPromises, mount } from '@vue/test-utils';
import { afterEach, describe, expect, it } from 'vitest';
import { reactive } from 'vue';

import SceneSection from './SceneSection.vue';

const wrappers = [];
function mountSection(form, extra = {}) {
  const wrapper = mount(SceneSection, { props: { form, ...extra } });
  wrappers.push(wrapper);
  return wrapper;
}

afterEach(() => {
  while (wrappers.length) wrappers.pop().unmount();
});

describe('设置页「场景检索」分区（D-MW-SCENES）', () => {
  it('说明离线本机能力且不再展示已退役的外部描述或 Python 模型准备项', async () => {
    const form = reactive({ scene_visual_interval_seconds: 5 });
    const wrapper = mountSection(form);
    await flushPromises();
    expect(wrapper.get('[data-test="scene-privacy-note"]').text()).toContain('苹果系统原生');
    expect(wrapper.find('[data-test="scene-provider-external"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="scene-prepare-runtime"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="scene-mirror-url"]').exists()).toBe(false);
  });

  it('采样间隔直接绑定到表单（随设置页保存）', async () => {
    const form = reactive({ scene_visual_interval_seconds: 5 });
    const wrapper = mountSection(form);
    await flushPromises();
    await wrapper.get('[data-test="scene-interval"]').setValue('10');
    expect(form.scene_visual_interval_seconds).toBe(10);
  });
});
