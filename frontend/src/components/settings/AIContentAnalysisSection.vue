<template>
  <div id="settings-ai-analysis" class="settings-section">
    <h3>视频内容分析与问答</h3>

    <AppBanner
      class="ai-analysis-disclosure"
      tone="accent"
      data-test="ai-analysis-disclosure-banner"
      title="外部 AI 数据外发与费用边界"
    >
      <p><strong>可能发送：</strong>经缩放与时间戳水印处理的采样关键帧拼图（接触表 JPEG）、当前视频已选范围的字幕或已保存时间线文本、你在问答框输入的问题。</p>
      <p><strong>绝不发送：</strong>原始视频或音频文件、本机绝对路径、API Key、片库内其他视频清单。</p>
      <p><strong>按需确认：</strong>开启下方用途开关本身不会自动扫描全库或发起外网请求；每次发起内容分析、无字幕/混合章节或首次视频问答前，均先展示具体模型与帧数/拼图数/字数估算并经你显式确认。</p>
      <p><strong>即时撤销：</strong>关闭任一开关或修改对应能力模型/接口并保存后，立即撤销该用途授权并取消在途请求；已经发出的内容无法撤回。</p>
    </AppBanner>

    <div class="setting-item">
      <label class="switch">
        <input
          v-model="form.content_analysis_enabled"
          type="checkbox"
          data-test="content-analysis-enabled"
        />
        <span class="slider"></span>
        <span>允许外部 AI 分析全片视频内容</span>
      </label>
      <p class="help-text">
        通过视觉拼图与文本归约生成内容摘要、高能看点时间线、章节种子与结构化分类线索；结果持久化后可供章节、问答与打标重复复用，避免二次付费。仅支持在视频详情中手动预览费用并确认后触发，不提供后台自动全库运行。
      </p>
    </div>

    <div class="setting-item">
      <label class="switch">
        <input
          v-model="form.visual_chapter_enabled"
          type="checkbox"
          data-test="visual-chapter-enabled"
        />
        <span class="slider"></span>
        <span>允许无字幕 / 音画混合自动章节生成</span>
      </label>
      <p class="help-text">
        无同名 SRT 字幕的视频也可基于已保存的内容分析时间线（或零外发的章节种子快速路径）生成章节草稿，仍须人工核对后采纳。
      </p>
    </div>

    <div class="setting-item">
      <label class="switch">
        <input
          v-model="form.video_qa_enabled"
          type="checkbox"
          data-test="video-qa-enabled"
        />
        <span class="slider"></span>
        <span>允许在视频详情中使用「问这部片」</span>
      </label>
      <p class="help-text">
        默认仅向文本模型发送本片已保存的摘要、时间线与字幕文本（0 张图片）；仅当你显式请求补看某时段画面并再次确认后，才向视觉模型发送 1–4 张局部高清帧。
      </p>
    </div>

    <div class="setting-item">
      <label for="content-analysis-quality-tier">默认分析质量档位</label>
      <select
        id="content-analysis-quality-tier"
        v-model="form.content_analysis_quality_tier"
        class="select-input ai-analysis-tier-select"
        data-test="content-analysis-quality-tier"
      >
        <option value="economy">省流模式（最少拼图与请求，适合长片快速概览）</option>
        <option value="balanced">均衡默认（推荐，兼顾细节覆盖与 Token 成本）</option>
        <option value="detailed">精细模式（更高关键帧密度与局部补帧预算，适合短片或细节密集内容）</option>
      </select>
      <p class="help-text">
        每次发起分析前仍可在费用预览弹窗中临时切换档位；修改并保存后仅影响后续新发起的内容分析。
      </p>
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
