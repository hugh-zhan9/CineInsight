<template>
  <section
    :class="['video-ask-panel', `video-ask-panel--${layout}`]"
    :data-test="layout === 'drawer' ? 'drawer-video-qa' : 'detail-video-qa'"
  >
    <header class="video-ask-panel__head">
      <h3>问这部片</h3>
      <button
        v-if="turns.length"
        type="button"
        class="btn btn--ghost btn--sm"
        :disabled="asking"
        data-test="video-qa-clear"
        @click="clearConversation"
      >清空本轮对话</button>
    </header>

    <SkeletonBlock v-if="loading && !prep" :lines="2" />

    <template v-else-if="prep && !prep.can_ask">
      <div class="video-ask-panel__unavailable" data-test="video-qa-unavailable">
        <p class="video-ask-panel__hint">{{ unavailableText }}</p>
        <div class="video-ask-panel__actions">
          <button
            v-if="prep.unavailable_reason === 'qa_disabled'"
            type="button"
            class="btn btn--secondary btn--sm"
            @click="$emit('open-settings', 'ai-analysis')"
          >去 AI 设置开启</button>
          <button
            v-else-if="prep.unavailable_reason === 'provider_unavailable'"
            type="button"
            class="btn btn--secondary btn--sm"
            @click="$emit('open-settings', 'ai-tags')"
          >去 AI 设置</button>
          <template v-else-if="prep.unavailable_reason === 'analysis_and_subtitle_missing'">
            <button
              type="button"
              class="btn btn--primary btn--sm"
              @click="$emit('request-analysis')"
            >先分析视频内容…</button>
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              @click="$emit('subtitle-tools', videoId)"
            >打开字幕工作台</button>
          </template>
        </div>
      </div>
    </template>

    <template v-else-if="prep">
      <div class="video-ask-panel__context" data-test="video-qa-context-bar">
        <span>{{ contextSummaryText }}</span>
        <AppBadge v-if="prep.analysis_stale" tone="warning">旧分析已过期，建议重新分析</AppBadge>
      </div>

      <div v-if="turns.length" class="video-ask-panel__turns">
        <article
          v-for="turn in turns"
          :key="turn.turn_id || turn.localId"
          class="video-ask-turn"
          data-test="video-qa-turn"
        >
          <p class="video-ask-turn__question">{{ turn.question }}</p>
          <div class="video-ask-turn__answer-head">
            <AppBadge v-if="!turn.grounded" tone="warning">证据有限</AppBadge>
            <AppBadge v-if="turn.used_visual_zoom" tone="accent">已参考 {{ turn.visual_frames_sent || 0 }} 张局部高清帧</AppBadge>
            <button
              v-if="turn.citations?.length && !sourceChanged"
              type="button"
              class="btn btn--ghost btn--sm video-ask-turn__bookmark-btn"
              data-test="video-qa-save-bookmark"
              @click="openBookmarkDialog(turn)"
            >存为片段书签</button>
          </div>

          <div class="video-ask-turn__body">
            <p v-for="(para, idx) in answerParagraphs(turn.answer)" :key="idx">{{ para }}</p>
          </div>

          <div v-if="(turn.citations || []).length" class="video-ask-citations" data-test="video-qa-citations">
            <button
              v-for="(citation, idx) in turn.citations"
              :key="`${turn.turn_id}-c-${idx}`"
              type="button"
              class="btn btn--secondary btn--sm video-ask-citation-chip"
              :disabled="sourceChanged || seeking"
              data-test="video-qa-citation"
              @mouseenter="scheduleCitationPreview(citation, $event)"
              @mouseleave="cancelCitationPreview"
              @click="seekToCitation(citation)"
            >▶ {{ formatTime(citation.start_ms) }} · {{ citation.label }}</button>
          </div>

          <div
            v-if="turn.needs_visual_zoom && prep.vision_zoom_available && !sourceChanged"
            class="video-ask-zoom-bar"
            data-test="video-qa-zoom-request"
          >
            <span class="video-ask-zoom-bar__text">
              当前文本细节不足，可向视觉模型补看 {{ formatZoomSuggestions(turn.suggested_zoom_ranges) }}
              （最多 {{ turn.estimated_zoom_frames || 4 }} 张高清帧）并追问。
            </span>
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              :disabled="asking"
              @click="openZoomDisclosure(turn)"
            >补看画面并追问…</button>
          </div>

          <ul v-if="(turn.notices || []).length" class="video-ask-turn__notices">
            <li v-for="(notice, idx) in turn.notices" :key="idx">{{ notice }}</li>
          </ul>
        </article>
      </div>

      <div class="video-ask-panel__prompts">
        <button
          v-for="prompt in quickPrompts"
          :key="prompt"
          type="button"
          class="btn btn--ghost btn--sm"
          :disabled="asking"
          @click="question = prompt"
        >{{ prompt }}</button>
      </div>

      <div class="video-ask-panel__composer">
        <textarea
          v-model="question"
          class="textarea-input video-ask-panel__input"
          rows="2"
          maxlength="500"
          :disabled="asking"
          placeholder="输入关于这部片的问题，例如「高潮片段出现在哪里？」"
          data-test="video-qa-input"
          @keydown.enter.exact="handleEnterSubmit"
        ></textarea>
        <div class="video-ask-panel__composer-bar">
          <span
            v-if="sessionDisclosureConfirmed"
            class="video-ask-panel__inline-disclosure"
            data-test="video-qa-inline-disclosure"
          >将发送至 {{ prep.provider }} · {{ prep.model }}（仅本片文本上下文，0 张图片）</span>
          <span v-else class="video-ask-panel__inline-disclosure">首次发送前将弹出模型与发送范围确认。</span>
          <button
            v-if="asking"
            type="button"
            class="btn btn--secondary btn--sm"
            data-test="video-qa-cancel"
            @click="cancelAsking"
          >停止生成</button>
          <button
            v-else
            type="button"
            class="btn btn--primary btn--sm"
            :disabled="!question.trim() || sourceChanged"
            data-test="video-qa-submit"
            @click="submitQuestion"
          >提问</button>
        </div>
      </div>

      <div v-if="asking" class="video-ask-panel__inflight" role="status">
        <AppSpinner :size="16" />
        <span>正在结合本片内容回答并核验时间引用…（已用 {{ elapsedSeconds }} 秒）</span>
      </div>

      <p v-if="error" class="video-ask-panel__error" role="alert" data-test="video-qa-error">{{ error }}</p>
    </template>

    <VideoAnalysisDisclosureDialog
      :open="disclosureOpen"
      kind="qa"
      :preparation="prep"
      :zoom-request="pendingZoomRequest"
      :submitting="asking"
      :blocked="Boolean(configChangedWarning)"
      :config-changed-warning="configChangedWarning"
      :error="disclosureError"
      @close="closeDisclosure"
      @confirm="confirmDisclosureAndAsk"
    />

    <DialogShell
      v-if="bookmarkTarget"
      title="保存为片段书签"
      size="sm"
      :busy="bookmarkSaving"
      data-test="video-qa-bookmark-dialog"
      @close="bookmarkTarget = null"
    >
      <div class="video-ask-bookmark-form">
        <label class="video-ask-bookmark-field">
          <span>选择已核验时间引用</span>
          <select v-model.number="bookmarkForm.citationIndex" class="select-input">
            <option
              v-for="(citation, idx) in bookmarkTarget.citations"
              :key="idx"
              :value="idx"
            >{{ formatRange(citation.start_ms, citation.end_ms) }} · {{ citation.label }}</option>
          </select>
        </label>
        <label class="video-ask-bookmark-field">
          <span>书签标题</span>
          <input v-model.trim="bookmarkForm.title" type="text" class="text-input" maxlength="200" />
        </label>
        <label class="video-ask-bookmark-field">
          <span>备注（可选）</span>
          <textarea v-model.trim="bookmarkForm.note" class="textarea-input" rows="3" maxlength="1000"></textarea>
        </label>
        <p v-if="bookmarkError" class="video-ask-panel__error" role="alert">{{ bookmarkError }}</p>
      </div>
      <template #footer>
        <button type="button" class="btn btn--secondary" :disabled="bookmarkSaving" @click="bookmarkTarget = null">取消</button>
        <button type="button" class="btn btn--primary" :disabled="bookmarkSaving" @click="saveBookmark">
          {{ bookmarkSaving ? '保存中…' : '保存书签' }}
        </button>
      </template>
    </DialogShell>

    <Teleport to="body">
      <div
        v-if="citationPreview"
        class="ai-evidence-preview-popover"
        :style="citationPreviewStyle"
        data-test="video-qa-citation-popover"
      >
        <div class="ai-evidence-preview-popover__frame">
          <img v-if="citationPreview.objectURL" :src="citationPreview.objectURL" alt="" />
          <span v-else>{{ citationPreview.failed ? '画面预览暂不可用' : '读取预览帧…' }}</span>
        </div>
        <div class="ai-evidence-preview-popover__meta">
          <span>{{ formatTime(citationPreview.startMS) }}</span>
          <span>{{ citationPreview.label }}</span>
        </div>
      </div>
    </Teleport>
  </section>
</template>

<script>
import AppBadge from './ui/AppBadge.vue';
import AppSpinner from './ui/AppSpinner.vue';
import DialogShell from './ui/DialogShell.vue';
import SkeletonBlock from './ui/SkeletonBlock.vue';
import VideoAnalysisDisclosureDialog from './VideoAnalysisDisclosureDialog.vue';
import { runtimeEventsMixin } from './video-list/runtimeEvents.js';
import { notifyError, notifySuccess } from '../utils/feedback.js';
import { createThumbnailReader } from '../utils/videoThumbnail.js';
import {
  VIDEO_QA_UNAVAILABLE_LABELS,
  formatAnalysisRange,
  formatAnalysisTimestamp,
  formatContentAnalysisError,
  newRequestID,
  videoAnalysisAPI
} from '../utils/videoAnalysisAPI.js';

const QUICK_PROMPTS = [
  '这部片主要讲了什么？',
  '最精彩的高能片段出现在哪些时间点？',
  '画面里出现了哪些重要文字或地点线索？'
];

export default {
  name: 'VideoAskPanel',
  components: { AppBadge, AppSpinner, DialogShell, SkeletonBlock, VideoAnalysisDisclosureDialog },
  mixins: [runtimeEventsMixin],
  props: {
    videoId: { type: Number, required: true },
    layout: { type: String, default: 'page' },
    pageActive: { type: Boolean, default: true },
    api: { type: Object, default: () => videoAnalysisAPI }
  },
  emits: ['seek', 'open-settings', 'request-analysis', 'subtitle-tools', 'bookmark-saved'],
  data() {
    return {
      loading: false,
      prep: null,
      error: '',
      sourceChanged: false,
      question: '',
      turns: [],
      quickPrompts: QUICK_PROMPTS,
      asking: false,
      seeking: false,
      elapsedSeconds: 0,
      activeRequestID: '',
      pendingQuestion: '',
      pendingRequestID: '',
      pendingZoomRequest: null,
      disclosureOpen: false,
      disclosureError: '',
      configChangedWarning: '',
      sessionState: {
        sessionId: '',
        providerRevision: '',
        sourceVersion: '',
        analysisFingerprint: '',
        subtitleFingerprint: '',
        disclosureConfirmed: false
      },
      bookmarkTarget: null,
      bookmarkForm: { citationIndex: 0, title: '', note: '' },
      bookmarkSaving: false,
      bookmarkError: '',
      citationPreview: null,
      generation: 0
    };
  },
  computed: {
    unavailableText() {
      const reason = this.prep?.unavailable_reason || '';
      return VIDEO_QA_UNAVAILABLE_LABELS[reason] || '当前无法对该视频发起问答。';
    },
    contextSummaryText() {
      const p = this.prep;
      if (!p) return '';
      const sources = [];
      if (p.has_saved_analysis && !p.analysis_stale) sources.push(`已保存内容分析（${p.event_count || 0} 个时间节点）`);
      if (p.subtitle_segment_count > 0) sources.push(`字幕（${p.subtitle_segment_count} 条）`);
      const head = sources.length ? `上下文：${sources.join(' + ')}` : '上下文：本片文本';
      return `${head} · 预计文本约 ${p.estimated_context_chars || 0} 字 · 默认 0 张图片`;
    },
    sessionDisclosureConfirmed() {
      const p = this.prep;
      const s = this.sessionState;
      if (!p || !s.disclosureConfirmed) return false;
      return (
        s.providerRevision === (p.provider_revision || '') &&
        s.sourceVersion === (p.source_version || '') &&
        s.analysisFingerprint === (p.analysis_fingerprint || '') &&
        s.subtitleFingerprint === (p.subtitle_fingerprint || '')
      );
    },
    citationPreviewStyle() {
      if (!this.citationPreview) return {};
      return { left: `${this.citationPreview.left}px`, top: `${this.citationPreview.top}px` };
    }
  },
  watch: {
    videoId: {
      immediate: true,
      handler() {
        this.resetForVideo();
        this.loadPrepare();
      }
    },
    pageActive(active) {
      if (!active) {
        this.cancelAsking();
        this.cancelCitationPreview();
        this.disclosureOpen = false;
      } else {
        this.loadPrepare();
      }
    }
  },
  mounted() {
    this.thumbReader = createThumbnailReader(
      objectURL => {
        if (this.citationPreview) this.citationPreview = { ...this.citationPreview, objectURL, failed: false };
      },
      reason => {
        if (reason === 'source_changed') this.sourceChanged = true;
        if (this.citationPreview) this.citationPreview = { ...this.citationPreview, objectURL: '', failed: true };
      }
    );
    this.registerRuntimeEvent('ai-purpose-grants-changed', () => {
      if (!this.pageActive) return;
      if (this.disclosureOpen) this.configChangedWarning = '外部 AI 配置或授权已变更，请重新核对后再提问。';
      this.loadPrepare();
    });
    this.registerRuntimeEvent('content-analysis-state', payload => {
      if (!this.pageActive || Number(payload?.video_id) !== Number(this.videoId)) return;
      if (payload?.status === 'ready') this.loadPrepare();
    });
  },
  beforeUnmount() {
    this.cancelAsking();
    this.cancelCitationPreview();
    clearInterval(this.elapsedTimer);
    clearTimeout(this.previewTimer);
    this.thumbReader?.cancel();
  },
  methods: {
    formatTime: formatAnalysisTimestamp,
    formatRange: formatAnalysisRange,
    answerParagraphs(text) {
      return String(text || '').split(/\n+/).map(line => line.trim()).filter(Boolean);
    },
    formatZoomSuggestions(ranges) {
      return (ranges || []).map(r => formatAnalysisRange(r.start_ms, r.end_ms)).join('、') || '相关片段';
    },
    resetForVideo() {
      this.cancelAsking();
      this.cancelCitationPreview();
      this.generation += 1;
      this.prep = null;
      this.error = '';
      this.sourceChanged = false;
      this.question = '';
      this.turns = [];
      this.disclosureOpen = false;
      this.pendingZoomRequest = null;
      this.bookmarkTarget = null;
      this.sessionState = {
        sessionId: '',
        providerRevision: '',
        sourceVersion: '',
        analysisFingerprint: '',
        subtitleFingerprint: '',
        disclosureConfirmed: false
      };
    },
    clearConversation() {
      this.turns = [];
      this.error = '';
      this.sessionState = { ...this.sessionState, sessionId: '' };
    },
    async loadPrepare() {
      if (!this.videoId) return;
      const ticket = ++this.generation;
      this.loading = true;
      try {
        const result = await this.api.prepareQA({ video_id: this.videoId });
        if (ticket !== this.generation) return;
        this.prep = result;
        this.sourceChanged = false;
      } catch (err) {
        if (ticket !== this.generation) return;
        this.error = formatContentAnalysisError(err);
      } finally {
        if (ticket === this.generation) this.loading = false;
      }
    },
    handleEnterSubmit(event) {
      if (event.isComposing) return;
      event.preventDefault();
      this.submitQuestion();
    },
    submitQuestion() {
      const q = this.question.trim();
      if (!q || this.asking || !this.prep?.can_ask || this.sourceChanged) return;
      this.pendingQuestion = q;
      this.pendingZoomRequest = null;
      this.pendingRequestID = newRequestID();
      if (!this.sessionDisclosureConfirmed) {
        this.configChangedWarning = '';
        this.disclosureError = '';
        this.disclosureOpen = true;
        return;
      }
      this.executeAsk(null);
    },
    openZoomDisclosure(turn) {
      if (this.asking || !this.prep?.vision_zoom_available) return;
      const ranges = (turn.suggested_zoom_ranges || []).slice(0, 2).map(r => ({ start_ms: r.start_ms, end_ms: r.end_ms }));
      if (!ranges.length) return;
      this.pendingQuestion = turn.question;
      this.pendingRequestID = newRequestID();
      this.pendingZoomRequest = {
        vision_revision: this.prep.vision_revision || '',
        ranges,
        max_frames: Math.min(4, Math.max(1, Number(turn.estimated_zoom_frames) || 4)),
        confirmed_images: true
      };
      this.configChangedWarning = '';
      this.disclosureError = '';
      this.disclosureOpen = true;
    },
    closeDisclosure() {
      if (this.asking) return;
      this.disclosureOpen = false;
      this.disclosureError = '';
      this.configChangedWarning = '';
      this.pendingZoomRequest = null;
    },
    async confirmDisclosureAndAsk() {
      if (this.asking || !this.prep) return;
      const zoom = this.pendingZoomRequest;
      await this.executeAsk(zoom);
    },
    async executeAsk(visualZoom) {
      const prep = this.prep;
      const q = this.pendingQuestion.trim();
      if (!prep || !q) return;
      const ticket = ++this.generation;
      const requestID = this.pendingRequestID || newRequestID();
      this.activeRequestID = requestID;
      this.asking = true;
      this.error = '';
      this.disclosureError = '';
      this.elapsedSeconds = 0;
      clearInterval(this.elapsedTimer);
      this.elapsedTimer = setInterval(() => {
        this.elapsedSeconds += 1;
      }, 1000);
      try {
        const payload = {
          request_id: requestID,
          session_id: this.sessionState.sessionId || '',
          video_id: this.videoId,
          source_version: prep.source_version,
          analysis_fingerprint: prep.analysis_fingerprint || '',
          subtitle_fingerprint: prep.subtitle_fingerprint || '',
          provider_revision: prep.provider_revision,
          question: q,
          confirmed_disclosure: true
        };
        if (visualZoom) payload.visual_zoom = visualZoom;
        const answer = await this.api.askVideo(payload);
        if (ticket !== this.generation) return;
        this.sessionState = {
          sessionId: answer.session_id || this.sessionState.sessionId,
          providerRevision: prep.provider_revision || '',
          sourceVersion: prep.source_version || '',
          analysisFingerprint: prep.analysis_fingerprint || '',
          subtitleFingerprint: prep.subtitle_fingerprint || '',
          disclosureConfirmed: true
        };
        this.turns = [...this.turns, { ...answer, question: q, localId: requestID }];
        if (!visualZoom) this.question = '';
        this.disclosureOpen = false;
        this.pendingZoomRequest = null;
      } catch (err) {
        if (ticket !== this.generation) return;
        const message = formatContentAnalysisError(err, '问答未能完成');
        if (err?.code === 'video_qa_session_expired') {
          this.sessionState = { ...this.sessionState, sessionId: '' };
        }
        if (this.disclosureOpen) {
          this.disclosureError = message;
        } else {
          this.error = message;
        }
      } finally {
        clearInterval(this.elapsedTimer);
        if (ticket === this.generation) {
          this.asking = false;
          this.activeRequestID = '';
        }
      }
    },
    cancelAsking() {
      const id = this.activeRequestID;
      if (!id) return;
      this.generation += 1;
      this.asking = false;
      this.activeRequestID = '';
      clearInterval(this.elapsedTimer);
      this.api.cancelQA(id).catch(() => {});
    },
    scheduleCitationPreview(citation, event) {
      if (this.sourceChanged || !citation?.frame_url) return;
      clearTimeout(this.previewTimer);
      const rect = event?.currentTarget?.getBoundingClientRect?.();
      const left = Math.max(12, Math.min((window.innerWidth || 1200) - 290, (rect?.left || 24)));
      const top = Math.max(12, (rect?.bottom || 120) + 8);
      this.previewTimer = setTimeout(() => {
        this.citationPreview = { startMS: citation.start_ms, label: citation.label, left, top, objectURL: '', failed: false };
        this.thumbReader?.requestURL(citation.frame_url, citation.start_ms);
      }, 180);
    },
    cancelCitationPreview() {
      clearTimeout(this.previewTimer);
      this.thumbReader?.cancel();
      this.citationPreview = null;
    },
    async seekToCitation(citation) {
      if (this.sourceChanged || this.seeking || !this.prep) return;
      this.seeking = true;
      try {
        const resolved = await this.api.resolvePoint({
          video_id: this.videoId,
          analysis_id: this.prep.analysis_id || 0,
          start_ms: citation.start_ms,
          source_version: this.prep.source_version
        });
        this.$emit('seek', resolved);
      } catch (err) {
        if (err?.code === 'content_analysis_source_changed' || err?.code === 'source_changed') {
          this.sourceChanged = true;
          notifyError('视频原片已变化，旧时间引用已禁用');
        } else {
          notifyError(formatContentAnalysisError(err, '定位播放失败'));
        }
      } finally {
        this.seeking = false;
      }
    },
    openBookmarkDialog(turn) {
      this.bookmarkTarget = turn;
      this.bookmarkError = '';
      this.bookmarkForm = {
        citationIndex: 0,
        title: String(turn.question || '').slice(0, 80),
        note: String(turn.answer || '').slice(0, 300)
      };
    },
    async saveBookmark() {
      if (!this.bookmarkTarget || this.bookmarkSaving) return;
      this.bookmarkSaving = true;
      this.bookmarkError = '';
      try {
        await this.api.saveQAToBookmark({
          session_id: this.bookmarkTarget.session_id || this.sessionState.sessionId,
          turn_id: this.bookmarkTarget.turn_id,
          citation_index: this.bookmarkForm.citationIndex,
          title: this.bookmarkForm.title,
          note: this.bookmarkForm.note,
          tags: []
        });
        this.bookmarkTarget = null;
        notifySuccess('已保存为片段书签');
        this.$emit('bookmark-saved');
      } catch (err) {
        this.bookmarkError = formatContentAnalysisError(err, '保存书签失败');
      } finally {
        this.bookmarkSaving = false;
      }
    }
  }
};
</script>

<style scoped>
.video-ask-panel {
  display: grid;
  gap: var(--space-3);
}

.video-ask-panel__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.video-ask-panel__head h3 {
  margin: 0;
  font-size: var(--fs-section);
  font-weight: var(--fw-semibold);
}

.video-ask-panel--drawer .video-ask-panel__head h3 {
  font-size: var(--fs-body);
}

.video-ask-panel__unavailable {
  display: grid;
  gap: var(--space-2);
}

.video-ask-panel__actions {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
}

.video-ask-panel__hint {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  line-height: 1.6;
}

.video-ask-panel__context {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border-radius: var(--radius-md);
  background: var(--panel-subtle-bg);
  border: 1px solid var(--hairline-soft);
  font-size: var(--fs-caption);
  color: var(--text-secondary);
}

.video-ask-panel__turns {
  display: grid;
  gap: var(--space-3);
}

.video-ask-turn {
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-md);
  background: var(--panel-bg);
  display: grid;
  gap: var(--space-2);
}

.video-ask-turn__question {
  margin: 0;
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
  color: var(--text-primary);
}

.video-ask-turn__answer-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}

.video-ask-turn__bookmark-btn {
  margin-left: auto;
}

.video-ask-turn__body {
  display: grid;
  gap: var(--space-2);
  font-size: var(--fs-secondary);
  color: var(--text-secondary);
  line-height: 1.6;
}

.video-ask-turn__body p {
  margin: 0;
  overflow-wrap: anywhere;
}

.video-ask-citations {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-1);
}

.video-ask-citation-chip {
  font-variant-numeric: tabular-nums;
}

.video-ask-zoom-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border-radius: var(--radius-sm);
  border: 1px solid var(--accent-border);
  background: var(--accent-soft);
  font-size: var(--fs-caption);
  color: var(--accent-text);
}

.video-ask-turn__notices {
  margin: 0;
  padding-left: var(--space-4);
  font-size: var(--fs-caption);
  color: var(--text-muted);
}

.video-ask-panel__prompts {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-1);
}

.video-ask-panel__composer {
  display: grid;
  gap: var(--space-2);
}

.video-ask-panel__input {
  width: 100%;
  resize: vertical;
}

.video-ask-panel__composer-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.video-ask-panel__inline-disclosure {
  font-size: var(--fs-caption);
  color: var(--text-muted);
}

.video-ask-panel__inflight {
  display: flex;
  align-items: center;
  gap: var(--space-2);
  font-size: var(--fs-caption);
  color: var(--text-secondary);
}

.video-ask-panel__error {
  margin: 0;
  font-size: var(--fs-secondary);
  color: var(--danger-text);
}

.video-ask-bookmark-form {
  display: grid;
  gap: var(--space-3);
}

.video-ask-bookmark-field {
  display: grid;
  gap: var(--space-1);
  font-size: var(--fs-secondary);
}
</style>
