import { mount } from '@vue/test-utils';
import { describe, expect, it } from 'vitest';

import AIContentAnalysisSection from './AIContentAnalysisSection.vue';

function createForm(overrides = {}) {
  return {
    content_analysis_enabled: false,
    visual_chapter_enabled: false,
    video_qa_enabled: false,
    content_analysis_quality_tier: 'balanced',
    ai_output_language: 'zh-CN',
    ...overrides
  };
}

describe('AIContentAnalysisSection', () => {
  it('renders the section root, heading, and compact disclosure banner', () => {
    const wrapper = mount(AIContentAnalysisSection, { props: { form: createForm() } });

    expect(wrapper.find('#settings-ai-analysis.settings-section').exists()).toBe(true);
    expect(wrapper.get('#settings-ai-analysis > h3').text()).toBe('视频内容分析与问答');

    const banner = wrapper.get('[data-test="ai-analysis-disclosure-banner"]');
    const bannerText = banner.text();
    expect(bannerText).toContain('按次确认外发');
    expect(bannerText).toContain('不上传原片');
  });

  it('binds all 3 independent purpose toggles with no auto-run toggle', async () => {
    const form = createForm();
    const wrapper = mount(AIContentAnalysisSection, { props: { form } });

    const checkboxes = wrapper.findAll('input[type="checkbox"]');
    expect(checkboxes).toHaveLength(3);

    const contentToggle = wrapper.get('[data-test="content-analysis-enabled"]');
    const chapterToggle = wrapper.get('[data-test="visual-chapter-enabled"]');
    const qaToggle = wrapper.get('[data-test="video-qa-enabled"]');

    expect(contentToggle.element.checked).toBe(false);
    expect(chapterToggle.element.checked).toBe(false);
    expect(qaToggle.element.checked).toBe(false);

    await contentToggle.setValue(true);
    expect(form.content_analysis_enabled).toBe(true);
    expect(form.visual_chapter_enabled).toBe(false);
    expect(form.video_qa_enabled).toBe(false);

    await chapterToggle.setValue(true);
    expect(form.visual_chapter_enabled).toBe(true);

    await qaToggle.setValue(true);
    expect(form.video_qa_enabled).toBe(true);
  });

  it('binds the quality tier select across economy, balanced, and detailed', async () => {
    const form = createForm();
    const wrapper = mount(AIContentAnalysisSection, { props: { form } });

    const select = wrapper.get('[data-test="content-analysis-quality-tier"]');
    const options = select.findAll('option').map(option => option.element.value);
    expect(options).toEqual(['economy', 'balanced', 'detailed']);
    expect(select.element.value).toBe('balanced');

    await select.setValue('economy');
    expect(form.content_analysis_quality_tier).toBe('economy');

    await select.setValue('detailed');
    expect(form.content_analysis_quality_tier).toBe('detailed');

    const langSelect = wrapper.get('[data-test="analysis-ai-output-language"]');
    expect(langSelect.findAll('option').map(option => option.element.value)).toEqual(['zh-CN', 'zh-TW', 'en', 'ja', 'ko']);
    await langSelect.setValue('en');
    expect(form.ai_output_language).toBe('en');
  });
});
