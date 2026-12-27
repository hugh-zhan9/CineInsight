<template>
  <DialogShell
    v-if="open"
    :title="dialogTitle"
    size="md"
    :busy="submitting"
    data-test="ai-disclosure-dialog"
    @close="$emit('close')"
  >
    <div class="disclosure-body">
      <AppBanner
        v-if="kind === 'analysis' && preparation?.reusable_existing && !resumeJob"
        tone="warning"
        title="已有相同版本分析，重跑将重新计费"
      />

      <AppBanner
        v-if="kind === 'chapter' && preparation?.reused_from_analysis"
        tone="accent"
        title="复用分析种子 · 0 次外部请求"
      />

      <AppBanner
        v-if="configChangedWarning"
        tone="warning"
        title="外部 AI 配置已变化"
        :message="configChangedWarning"
      />

      <dl class="disclosure-meta">
        <dt>目标视频</dt>
        <dd>{{ targetTitle }}</dd>
        <template v-if="durationText">
          <dt>视频时长</dt>
          <dd>{{ durationText }}</dd>
        </template>
        <template v-if="kind === 'analysis' && !resumeJob">
          <dt>分析模式</dt>
          <dd>{{ analysisModeLabel }}</dd>
          <dt>质量档位</dt>
          <dd>
            <select
              class="select-input disclosure-tier-select"
              :value="selectedTier"
              :disabled="submitting || loading"
              aria-label="选择分析质量档位"
              data-test="ai-disclosure-tier-select"
              @change="$emit('change-tier', $event.target.value)"
            >
              <option value="economy">省流</option>
              <option value="balanced">均衡（推荐）</option>
              <option value="detailed">精细</option>
            </select>
          </dd>
        </template>
        <template v-if="kind === 'analysis' && resumeJob">
          <dt>续跑进度</dt>
          <dd>
            已完成 {{ resumeJob.completed_windows || 0 }} / {{ resumeJob.total_windows || 0 }} 个时间窗
            （剩余 {{ remainingWindows }} 个时间窗）
          </dd>
        </template>
        <template v-if="kind === 'chapter'">
          <dt>章节来源</dt>
          <dd>{{ chapterModeLabel }}</dd>
          <dt>覆盖范围</dt>
          <dd>{{ chapterScopeText }}</dd>
        </template>
        <template v-if="kind === 'qa' && !zoomRequest">
          <dt>上下文来源</dt>
          <dd>{{ qaContextSummary }}</dd>
        </template>
        <template v-if="kind === 'qa' && zoomRequest">
          <dt>补看时段</dt>
          <dd>{{ zoomRangesText }}</dd>
        </template>
        <template v-if="usesVision">
          <dt>视觉模型</dt>
          <dd>{{ visionRouteText }}</dd>
        </template>
        <template v-if="usesText">
          <dt>文本模型</dt>
          <dd>{{ textRouteText }}</dd>
        </template>
        <template v-if="outputLanguageText">
          <dt>产物语言</dt>
          <dd>{{ outputLanguageText }}</dd>
        </template>
        <dt>发送规模</dt>
        <dd v-if="kind === 'analysis' && !resumeJob && preparation">
          {{ preparation.estimated_frames }} 帧 → {{ preparation.estimated_sheets }} 张拼图
          <template v-if="preparation.subtitle_chars > 0"> · 字幕约 {{ preparation.subtitle_chars }} 字</template>
          · {{ preparation.estimated_map_requests }}+{{ preparation.estimated_reduce_calls }} 次请求 · ≈{{ preparation.estimated_input_tokens }} tok
        </dd>
        <dd v-else-if="kind === 'analysis' && resumeJob">
          {{ allowPartial || remainingWindows === 0 ? `汇总已完成 ${resumeJob.completed_windows} 窗（0 新增视觉请求）` : `续跑剩余 ${remainingWindows} 窗` }}
        </dd>
        <dd v-else-if="kind === 'chapter' && preparation">
          <template v-if="preparation.reused_from_analysis">0 张图片 · 0 次外部请求</template>
          <template v-else>
            <template v-if="preparation.event_count > 0">{{ preparation.event_count }} 节点</template>
            <template v-if="preparation.event_count > 0 && preparation.cue_count > 0"> + </template>
            <template v-if="preparation.cue_count > 0">{{ preparation.cue_count }} 字幕</template>
            · {{ preparation.character_count }} 字 · {{ preparation.estimated_requests || preparation.chunk_count }} 次请求 · 0 图
          </template>
        </dd>
        <dd v-else-if="kind === 'qa' && zoomRequest">≤{{ zoomRequest.max_frames }} 张高清帧（仅本次问答，不落盘）</dd>
        <dd v-else-if="kind === 'qa' && preparation">0 张图片 · 约 {{ preparation.estimated_context_chars }} 字</dd>
      </dl>

      <p class="disclosure-boundary">不上传原片、本地路径或密钥；可随时取消，已发内容不可撤回。</p>

      <label v-if="kind === 'analysis' && resumeJob && canAllowPartial" class="disclosure-check">
        <input
          type="checkbox"
          :checked="allowPartial"
          :disabled="submitting"
          data-test="ai-disclosure-allow-partial"
          @change="$emit('update:allowPartial', $event.target.checked)"
        />
        <span>不补跑剩余窗口，仅基于已完成的 {{ resumeJob.completed_windows }} / {{ resumeJob.total_windows }} 个时间窗生成部分摘要</span>
      </label>

      <label class="disclosure-check">
        <input
          v-model="confirmed"
          type="checkbox"
          :disabled="submitting || loading || blocked"
          data-test="ai-disclosure-confirm-check"
        />
        <span>{{ confirmCheckboxLabel }}</span>
      </label>

      <p v-if="error" class="disclosure-error" role="alert" data-test="ai-disclosure-error">{{ error }}</p>
    </div>

    <template #footer>
      <button type="button" class="btn btn--secondary" :disabled="submitting" @click="$emit('close')">取消</button>
      <button
        type="button"
        class="btn btn--primary"
        :disabled="submitting || loading || blocked || !confirmed"
        data-test="ai-disclosure-submit"
        @click="$emit('confirm')"
      >{{ submitting ? '提交中…' : submitButtonLabel }}</button>
    </template>
  </DialogShell>
</template>

<script>
import AppBanner from './ui/AppBanner.vue';
import DialogShell from './ui/DialogShell.vue';
import {
  AI_OUTPUT_LANGUAGE_LABELS,
  CONTENT_ANALYSIS_MODE_LABELS,
  formatAnalysisRange,
  formatAnalysisTimestamp,
  normalizeAIOutputLanguage
} from '../utils/videoAnalysisAPI.js';

const CHAPTER_MODE_LABELS = {
  subtitle: '仅字幕',
  hybrid: '音画混合（内容分析 + 字幕）',
  visual: '纯画面（内容分析）',
  auto: '智能模式'
};

export default {
  name: 'VideoAnalysisDisclosureDialog',
  components: { AppBanner, DialogShell },
  props: {
    open: { type: Boolean, default: false },
    kind: { type: String, default: 'analysis' }, // analysis | chapter | qa
    preparation: { type: Object, default: null },
    resumeJob: { type: Object, default: null },
    zoomRequest: { type: Object, default: null },
    selectedTier: { type: String, default: 'balanced' },
    allowPartial: { type: Boolean, default: false },
    canAllowPartial: { type: Boolean, default: false },
    loading: { type: Boolean, default: false },
    submitting: { type: Boolean, default: false },
    blocked: { type: Boolean, default: false },
    configChangedWarning: { type: String, default: '' },
    error: { type: String, default: '' }
  },
  emits: ['close', 'confirm', 'change-tier', 'update:allowPartial'],
  data() {
    return { confirmed: false };
  },
  watch: {
    open(value) {
      if (value) this.confirmed = false;
    },
    preparation() {
      this.confirmed = false;
    },
    zoomRequest() {
      this.confirmed = false;
    }
  },
  computed: {
    dialogTitle() {
      if (this.kind === 'chapter') {
        return this.preparation?.reused_from_analysis ? '确认复用分析章节种子' : '确认生成 AI 章节草稿';
      }
      if (this.kind === 'qa') {
        return this.zoomRequest ? '确认向视觉模型发送局部补帧' : '确认向外部模型发送本片上下文';
      }
      return this.resumeJob ? '确认续跑视频内容分析' : '确认发起视频内容分析';
    },
    targetTitle() {
      return this.preparation?.title || this.resumeJob?.title_snapshot || '当前视频';
    },
    durationText() {
      const ms = Number(this.preparation?.duration_ms || 0);
      return ms > 0 ? formatAnalysisTimestamp(ms) : '';
    },
    analysisModeLabel() {
      const mode = this.preparation?.analysis_mode || this.resumeJob?.analysis_mode || '';
      return CONTENT_ANALYSIS_MODE_LABELS[mode] || '全片内容分析';
    },
    remainingWindows() {
      if (!this.resumeJob) return 0;
      return Math.max(0, Number(this.resumeJob.total_windows || 0) - Number(this.resumeJob.completed_windows || 0));
    },
    chapterModeLabel() {
      return CHAPTER_MODE_LABELS[this.preparation?.input_mode] || '章节生成';
    },
    chapterScopeText() {
      const scope = this.preparation?.scope;
      if (!scope) return '全片';
      const range = formatAnalysisRange(scope.start_ms, scope.end_ms);
      return scope.whole ? `全片（${range}）` : `局部（${range}）`;
    },
    qaContextSummary() {
      const prep = this.preparation;
      if (!prep) return '';
      const parts = [];
      if (prep.has_saved_analysis && !prep.analysis_stale) parts.push(`已保存内容分析（${prep.event_count || 0} 个节点）`);
      if (prep.subtitle_segment_count > 0) parts.push(`同名字幕（${prep.subtitle_segment_count} 条）`);
      return parts.join(' + ') || '当前视频文本上下文';
    },
    zoomRangesText() {
      const ranges = Array.isArray(this.zoomRequest?.ranges) ? this.zoomRequest.ranges : [];
      return ranges.map(r => formatAnalysisRange(r.start_ms, r.end_ms)).join('、') || '指定时段';
    },
    usesVision() {
      if (this.kind === 'analysis') return !(this.resumeJob && (this.allowPartial || this.remainingWindows === 0));
      if (this.kind === 'qa') return Boolean(this.zoomRequest);
      return false;
    },
    usesText() {
      if (this.kind === 'chapter' && this.preparation?.reused_from_analysis) return false;
      return true;
    },
    visionRouteText() {
      if (this.kind === 'qa' && this.zoomRequest) {
        return `${this.preparation?.vision_provider || '未配置'} · ${this.preparation?.vision_model || '未配置'}`;
      }
      const provider = this.preparation?.vision_provider || '已配置视觉服务';
      const model = this.preparation?.vision_model || this.resumeJob?.vision_model || '默认模型';
      return `${provider} · ${model}`;
    },
    textRouteText() {
      if (this.kind === 'chapter' || this.kind === 'qa') {
        return `${this.preparation?.provider || '已配置文本服务'} · ${this.preparation?.model || '默认模型'}`;
      }
      const provider = this.preparation?.text_provider || '已配置文本服务';
      const model = this.preparation?.text_model || this.resumeJob?.text_model || '默认模型';
      return `${provider} · ${model}`;
    },
    outputLanguageText() {
      const raw = this.preparation?.output_language;
      if (!raw) return '';
      return AI_OUTPUT_LANGUAGE_LABELS[normalizeAIOutputLanguage(raw)] || '';
    },
    confirmCheckboxLabel() {
      if (this.kind === 'chapter' && this.preparation?.reused_from_analysis) {
        return '我确认基于已有内容分析生成章节草稿（0 次外部请求）';
      }
      if (this.kind === 'qa' && this.zoomRequest) {
        return '我确认向上述视觉模型发送局部高清帧用于本次追问，且知晓已发内容无法撤回';
      }
      return '我已了解以上模型路由、估算范围与数据边界，确认发送';
    },
    submitButtonLabel() {
      if (this.kind === 'chapter') {
        return this.preparation?.reused_from_analysis ? '生成草稿' : '确认发送并生成草稿';
      }
      if (this.kind === 'qa') {
        return this.zoomRequest ? '发送补帧并追问' : '确认并发送提问';
      }
      if (this.resumeJob) {
        if (this.allowPartial) return '汇总已完成部分';
        if (this.remainingWindows === 0) return '确认重新汇总';
        return '继续分析剩余时间窗';
      }
      return '确认并开始分析';
    }
  }
};
</script>

<style scoped>
.disclosure-body {
  display: grid;
  gap: var(--space-3);
  font-size: var(--fs-secondary);
  color: var(--text-primary);
}

.disclosure-meta {
  margin: 0;
  display: grid;
  grid-template-columns: 88px minmax(0, 1fr);
  gap: var(--space-2) var(--space-3);
  align-items: center;
}

.disclosure-meta dt {
  color: var(--text-secondary);
  font-size: var(--fs-caption);
}

.disclosure-meta dd {
  margin: 0;
  min-width: 0;
  overflow-wrap: anywhere;
}

.disclosure-tier-select {
  max-width: 100%;
}

.disclosure-boundary {
  margin: 0;
  color: var(--text-muted);
  font-size: var(--fs-caption);
  line-height: 1.5;
}

.disclosure-check {
  display: flex;
  align-items: flex-start;
  gap: var(--space-2);
  font-size: var(--fs-secondary);
  cursor: pointer;
}

.disclosure-error {
  margin: 0;
  color: var(--danger-text);
  font-size: var(--fs-secondary);
}
</style>
