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
        title="已有相同版本的分析结果"
        message="当前视频已有与原片一致的已发布分析；重新分析会再次调用外部模型并产生新费用。"
      />

      <AppBanner
        v-if="kind === 'chapter' && preparation?.reused_from_analysis"
        tone="accent"
        title="复用本片已有内容分析章节种子 · 0 次外部请求 · 0 额外费用"
        message="将直接依据已保存的内容分析章节种子生成草稿，不会向外部模型发送数据，也不会替换现有人工章节。"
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
              <option value="economy">省流（最少拼图与请求）</option>
              <option value="balanced">均衡（默认推荐）</option>
              <option value="detailed">精细（更高抽帧与局部补帧预算）</option>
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
      </dl>

      <section class="disclosure-card">
        <h4>模型路由</h4>
        <ul class="disclosure-list">
          <li>
            <strong>视觉模型：</strong>
            <span v-if="usesVision">{{ visionRouteText }}</span>
            <span v-else>本次不调用视觉模型（0 张图片）</span>
          </li>
          <li v-if="usesText">
            <strong>文本模型：</strong>
            <span>{{ textRouteText }}</span>
          </li>
        </ul>
      </section>

      <section class="disclosure-card">
        <h4>规模与发送范围预估</h4>
        <ul v-if="kind === 'analysis' && !resumeJob && preparation" class="disclosure-list">
          <li>视觉载荷：预计抽取 {{ preparation.estimated_frames }} 帧，拼合为 {{ preparation.estimated_sheets }} 张接触表 JPEG</li>
          <li>文本载荷：{{ preparation.subtitle_chars > 0 ? `同名字幕约 ${preparation.subtitle_chars} 字` : '无同名字幕（仅视觉分析）' }}</li>
          <li>预计请求：分片视觉理解 {{ preparation.estimated_map_requests }} 次 + 文本归约 {{ preparation.estimated_reduce_calls }} 次，估算输入约 {{ preparation.estimated_input_tokens }} tokens</li>
        </ul>
        <ul v-else-if="kind === 'analysis' && resumeJob" class="disclosure-list">
          <li v-if="allowPartial">模式：仅汇总已完成的 {{ resumeJob.completed_windows }} 个时间窗，不补跑剩余窗口的视觉请求</li>
          <li v-else>模式：仅向视觉模型发送剩余 {{ remainingWindows }} 个未完成时间窗，跳过已完成检查点，完成后统一归约</li>
        </ul>
        <ul v-else-if="kind === 'chapter' && preparation" class="disclosure-list">
          <li v-if="preparation.reused_from_analysis">复用内容分析章节种子：0 张图片，0 次外部请求</li>
          <li v-else>
            输入规模：
            <template v-if="preparation.event_count > 0">{{ preparation.event_count }} 个内容时间节点</template>
            <template v-if="preparation.event_count > 0 && preparation.cue_count > 0"> + </template>
            <template v-if="preparation.cue_count > 0">{{ preparation.cue_count }} 条字幕</template>
            ，约 {{ preparation.character_count }} 字，分 {{ preparation.chunk_count }} 段（预计 {{ preparation.estimated_requests || preparation.chunk_count }} 次文本请求，0 张图片）
          </li>
        </ul>
        <ul v-else-if="kind === 'qa' && zoomRequest" class="disclosure-list">
          <li>视觉载荷：将截取并发送最多 {{ zoomRequest.max_frames }} 张局部高清帧（JPEG，带时间戳角标）</li>
          <li>用途限制：仅用于回答当前追问，原始帧字节不写入数据库或日志</li>
        </ul>
        <ul v-else-if="kind === 'qa' && preparation" class="disclosure-list">
          <li>视觉载荷：0 张图片（仅发送当前视频的文本摘要、时间线与字幕片段）</li>
          <li>文本载荷：预计单次上下文约 {{ preparation.estimated_context_chars }} 字，单次请求超时 45 秒且不自动重试</li>
        </ul>
      </section>

      <section class="disclosure-card disclosure-card--boundary">
        <h4>数据边界与取消说明</h4>
        <ul class="disclosure-list">
          <li>不会上传原始视频或音频文件，不发送本机绝对路径、API Key 或片库内其他影片清单。</li>
          <li>任务提交后可随时在详情页或任务中心取消；取消将停止后续请求，但已经发出的内容无法撤回。</li>
          <li>不自动重试计费请求；若中途超时或中断，已完成的分析时间窗检查点会保留在本地供你手动续跑。</li>
        </ul>
      </section>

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
  CONTENT_ANALYSIS_MODE_LABELS,
  formatAnalysisRange,
  formatAnalysisTimestamp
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
      if (this.kind === 'analysis') return !(this.resumeJob && this.allowPartial);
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
        return this.allowPartial ? '汇总已完成部分' : '继续分析剩余时间窗';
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

.disclosure-card {
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-md);
  background: var(--panel-subtle-bg);
  display: grid;
  gap: var(--space-2);
}

.disclosure-card--boundary {
  background: var(--panel-bg);
}

.disclosure-card h4 {
  margin: 0;
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
  color: var(--text-secondary);
}

.disclosure-list {
  margin: 0;
  padding-left: var(--space-4);
  display: grid;
  gap: var(--space-1);
  color: var(--text-secondary);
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
