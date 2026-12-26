<template>
  <div id="settings-ai-analysis" class="settings-section">
    <h3>视频内容分析与问答</h3>

    <AppBanner
      class="ai-analysis-disclosure"
      tone="accent"
      data-test="ai-analysis-disclosure-banner"
      title="按次确认外发"
      message="发起前先确认模型与规模，仅发送采样拼图或本片文本，不上传原片与路径。"
    />

    <div class="setting-item">
      <label class="switch">
        <input
          v-model="form.content_analysis_enabled"
          type="checkbox"
          data-test="content-analysis-enabled"
        />
        <span class="slider"></span>
        <span>全片内容分析</span>
      </label>
    </div>

    <div class="setting-item">
      <label class="switch">
        <input
          v-model="form.visual_chapter_enabled"
          type="checkbox"
          data-test="visual-chapter-enabled"
        />
        <span class="slider"></span>
        <span>无字幕与混合章节</span>
      </label>
    </div>

    <div class="setting-item">
      <label class="switch">
        <input
          v-model="form.video_qa_enabled"
          type="checkbox"
          data-test="video-qa-enabled"
        />
        <span class="slider"></span>
        <span>问这部片</span>
      </label>
    </div>

    <div class="setting-item">
      <label for="content-analysis-quality-tier">默认分析档位</label>
      <select
        id="content-analysis-quality-tier"
        v-model="form.content_analysis_quality_tier"
        class="select-input ai-analysis-tier-select"
        data-test="content-analysis-quality-tier"
      >
        <option value="economy">省流</option>
        <option value="balanced">均衡（推荐）</option>
        <option value="detailed">精细</option>
      </select>
    </div>
  </div>
</template>

<script>
import AppBanner from '../ui/AppBanner.vue';

export default {
  name: 'AIContentAnalysisSection',
  components: { AppBanner },
  props: {
    form: { type: Object, required: true }
  }
};
</script>

<style scoped>
.ai-analysis-disclosure {
  margin-bottom: var(--space-4);
}

.ai-analysis-tier-select {
  max-width: 480px;
}
</style>
