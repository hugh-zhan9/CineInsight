<template>
  <section
    :class="['content-analysis-panel', `content-analysis-panel--${layout}`]"
    :data-test="layout === 'drawer' ? 'drawer-content-analysis' : 'detail-content-analysis'"
  >
    <header class="content-analysis-panel__head">
      <div class="content-analysis-panel__title-group">
        <h3>内容分析</h3>
        <AppBadge v-if="analysis" tone="accent">{{ modeLabel }}</AppBadge>
      </div>
      <div class="content-analysis-panel__actions">
        <button
          v-if="canPrepare"
          type="button"
          class="btn btn--secondary btn--sm"
          :disabled="busy || Boolean(activeJob)"
          data-test="content-analysis-prepare"
          @click="openPrepareDialog()"
        >{{ analysis ? '重新分析…' : '分析内容…' }}</button>
        <button
          v-if="analysis"
          type="button"
          class="btn btn--ghost btn--sm"
          :disabled="busy"
          data-test="content-analysis-copy"
          @click="copySummary"
        >复制</button>
        <button
          v-if="analysis"
          type="button"
          class="btn btn--ghost btn--sm"
          :disabled="busy || Boolean(activeJob)"
          data-test="content-analysis-delete"
          @click="deleteAnalysis"
        >清除…</button>
      </div>
    </header>

    <SkeletonBlock v-if="loading && !analysis && !activeJob" :lines="3" />

    <template v-else>
      <AppBanner v-if="error" tone="danger" title="内容分析状态异常" :message="error" />

      <div v-if="activeJob" class="content-analysis-panel__progress" data-test="content-analysis-progress">
        <div class="content-analysis-panel__progress-head">
          <strong>{{ activePhaseText }}</strong>
          <button
            type="button"
            class="btn btn--secondary btn--sm"
            :disabled="cancelling"
            data-test="content-analysis-cancel"
            @click="cancelActiveJob"
          >{{ cancelling ? '取消中…' : '取消分析' }}</button>
        </div>
        <ProgressBar :value="activeProgressRatio" :label="activeProgressLabel" />
      </div>

      <AppBanner
        v-else-if="resumableJob"
        :tone="resumableJob.status === 'failed' ? 'danger' : 'warning'"
        :title="resumableTitle"
        :message="resumableMessage"
        data-test="content-analysis-resumable"
      >
        <template #actions>
          <button
            v-if="canPrepare"
            type="button"
            class="btn btn--primary btn--sm"
            :disabled="busy"
            data-test="content-analysis-resume"
            @click="openResumeDialog(false)"
          >{{ resumePrimaryLabel }}</button>
          <button
            v-if="canPrepare && canPartialResume"
            type="button"
            class="btn btn--secondary btn--sm"
            :disabled="busy"
            data-test="content-analysis-resume-partial"
            @click="openResumeDialog(true)"
          >仅汇总已完成部分…</button>
          <button
            v-if="canPrepare"
            type="button"
            class="btn btn--ghost btn--sm"
            :disabled="busy"
            @click="openPrepareDialog()"
          >从头重新分析…</button>
        </template>
      </AppBanner>

      <AppBanner
        v-else-if="failedJob"
        :tone="failedJob.status === 'failed' ? 'danger' : 'warning'"
        :title="failedTitle"
        :message="failedMessage"
        data-test="content-analysis-failed"
      >
        <template #actions>
          <button
            v-if="canPrepare"
            type="button"
            class="btn btn--primary btn--sm"
            :disabled="busy"
            data-test="content-analysis-retry"
            @click="openPrepareDialog()"
          >重新分析…</button>
        </template>
      </AppBanner>

      <div v-if="!analysis && !activeJob && !canPrepare" class="content-analysis-panel__empty" data-test="content-analysis-empty">
        <div class="content-analysis-panel__blocked">
          <p class="content-analysis-panel__hint">{{ unavailableMessage }}</p>
          <button
            type="button"
            class="btn btn--secondary btn--sm"
            data-test="content-analysis-open-settings"
            @click="$emit('open-settings', settingsTargetSection)"
          >AI 设置</button>
        </div>
      </div>
      <p
        v-else-if="!analysis && !activeJob && !resumableJob && !failedJob && canPrepare"
        class="content-analysis-panel__hint"
        data-test="content-analysis-ready-hint"
      >尚未生成本片的全片摘要与时间线；点击右上角「分析内容…」可按画面与字幕生成梗概、高能看点及问答依据。</p>

      <div v-if="tagCandidates.length" class="content-analysis-tag-candidates" data-test="video-ai-tag-candidates">
        <div class="content-analysis-section-head">
          <h4>AI 标签建议（待审核 {{ tagCandidates.length }}{{ tagCandidatesNextID ? '+' : '' }} 项）</h4>
          <div class="content-analysis-panel__actions">
            <button
              type="button"
              class="btn btn--primary btn--sm"
              :disabled="Boolean(tagActionBusy)"
              data-test="video-ai-tag-approve-all"
              @click="approveAllTagCandidates"
            >{{ tagActionBusy === 'all' ? '采纳中…' : `全部采纳（${tagCandidates.length}）` }}</button>
            <button
              type="button"
              class="btn btn--ghost btn--sm"
              data-test="video-ai-tag-open-review"
              @click="openGlobalAIReview"
            >打开 AI 标签审阅</button>
          </div>
        </div>
        <ul class="content-analysis-tag-candidates__list">
          <li
            v-for="candidate in tagCandidates"
            :key="candidate.id"
            class="content-analysis-tag-candidate"
            :data-test="`video-ai-tag-candidate-${candidate.id}`"
          >
            <div class="content-analysis-tag-candidate__copy">
              <div class="content-analysis-tag-candidate__head">
                <strong class="content-analysis-tag-candidate__name">{{ formatCandidateLabel(candidate) }}</strong>
                <AppBadge :tone="candidate.confidence === 'high' ? 'accent' : 'neutral'">{{ candidate.confidence === 'high' ? '高置信' : '中置信' }}</AppBadge>
                <span v-if="!candidate.matched_tag_id" class="content-analysis-mini-pill">新标签建议</span>
              </div>
              <small v-if="candidate.reasoning" class="content-analysis-tag-candidate__reason">{{ candidate.reasoning }}</small>
            </div>
            <div class="content-analysis-tag-candidate__actions">
              <button
                type="button"
                class="btn btn--secondary btn--sm"
                :disabled="Boolean(tagActionBusy)"
                :data-test="`video-ai-tag-approve-${candidate.id}`"
                @click="approveTagCandidate(candidate)"
              >采纳</button>
              <button
                type="button"
                class="btn btn--ghost btn--sm"
                :disabled="Boolean(tagActionBusy)"
                :data-test="`video-ai-tag-reject-${candidate.id}`"
                @click="rejectTagCandidate(candidate)"
              >忽略</button>
            </div>
          </li>
        </ul>
      </div>

      <template v-if="analysis">
        <AppBanner
          v-if="analysis.freshness === 'stale_source'"
          tone="warning"
          title="原片已变化，暂不可跳播"
          data-test="content-analysis-stale-source"
        />
        <AppBanner
          v-else-if="analysis.freshness === 'source_unavailable'"
          tone="warning"
          title="原片离线，仅保留文字阅读"
          data-test="content-analysis-source-unavailable"
        />
        <AppBanner
          v-else-if="analysis.freshness === 'stale_subtitle'"
          tone="accent"
          title="字幕已更新，可重新分析"
          data-test="content-analysis-stale-subtitle"
        />
        <AppBanner
          v-if="analysis.is_partial"
          tone="warning"
          :title="partialSummaryTitle"
          :message="partialSummaryMessage"
          data-test="content-analysis-partial-banner"
        />

        <article class="content-analysis-summary" data-test="content-analysis-summary">
          <p class="content-analysis-summary__meta">
            <span>{{ [analysis.vision_model, analysis.text_model, analyzedAtText].filter(Boolean).join(' · ') }}</span>
          </p>
          <p v-if="analysis.one_line_summary" class="content-analysis-summary__headline">{{ analysis.one_line_summary }}</p>
          <p
            v-if="analysis.full_summary"
            :class="['content-analysis-summary__body', { 'content-analysis-summary__body--clamped': layout === 'drawer' && !summaryExpanded }]"
          >{{ analysis.full_summary }}</p>
          <button
            v-if="layout === 'drawer' && analysis.full_summary && analysis.full_summary.length > 140"
            type="button"
            class="btn-link content-analysis-summary__toggle"
            @click="summaryExpanded = !summaryExpanded"
          >{{ summaryExpanded ? '收起' : '展开' }}</button>

          <ul v-if="(analysis.key_takeaways || []).length" class="content-analysis-summary__takeaways">
            <li v-for="(item, index) in analysis.key_takeaways" :key="index">{{ item }}</li>
          </ul>

          <div v-if="(analysis.facets || []).length" class="content-analysis-facets" title="AI 内容线索">
            <div class="content-analysis-facets__pills">
              <span
                v-for="(facet, index) in analysis.facets"
                :key="`${facet.facet_key}-${facet.value}-${index}`"
                class="content-analysis-facet-pill"
              >{{ facetLabel(facet.facet_key) }}：{{ facet.value }}</span>
            </div>
          </div>

          <div class="content-analysis-summary__footer">
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              :disabled="!canSeek"
              data-test="content-analysis-generate-chapters"
              @click="$emit('generate-chapters')"
            >生成章节…</button>
          </div>
        </article>

        <section v-if="highlights.length" class="content-analysis-highlights">
          <header class="content-analysis-section-head">
            <h4>看点（{{ highlights.length }}）</h4>
            <button
              v-if="layout === 'drawer' && highlights.length > 4"
              type="button"
              class="btn-link"
              @click="showAllHighlights = !showAllHighlights"
            >{{ showAllHighlights ? '收起' : `全部 ${highlights.length}` }}</button>
          </header>
          <div :class="['content-analysis-highlights__grid', `content-analysis-highlights__grid--${layout}`]">
            <button
              v-for="item in visibleHighlights"
              :key="`hl-${item.event_seq}`"
              type="button"
              class="btn-plain content-analysis-highlight-card"
              :disabled="!canSeek || seeking"
              data-test="content-analysis-highlight"
              :ref="el => registerFrameElement(`hl:${item.event_seq}`, el, highlightFrameURL(item))"
              @click="seekToEvent(item)"
            >
              <span class="content-analysis-thumb">
                <img
                  v-if="canSeek && frameURLs[`hl:${item.event_seq}`]"
                  :src="frameURLs[`hl:${item.event_seq}`]"
                  alt=""
                />
                <span v-else class="content-analysis-thumb__placeholder">
                  <AppIcon name="play" :size="16" />
                </span>
                <span class="content-analysis-thumb__time">{{ formatTime(item.representative_ms || item.start_ms) }}</span>
              </span>
              <span class="content-analysis-highlight-card__copy">
                <strong>{{ item.title }}</strong>
                <small v-if="item.highlight_reason">{{ item.highlight_reason }}</small>
              </span>
            </button>
          </div>
        </section>

        <section v-if="events.length" class="content-analysis-timeline">
          <details v-if="layout === 'drawer'" class="analysis-timeline-fold">
            <summary>时间线（{{ events.length }}）</summary>
            <div class="analysis-timeline-fold__fields">
              <div class="content-analysis-timeline__filter">
                <SegmentedControl v-model="timelineFilter" :options="timelineFilterOptions" label="筛选时间线节点" />
              </div>
              <ol class="content-analysis-timeline__list">
                <li
                  v-for="item in filteredEvents"
                  :key="`ev-${item.event_seq}`"
                  class="content-analysis-timeline-item"
                  data-test="content-analysis-timeline-item"
                  :ref="el => registerFrameElement(`ev:${item.event_seq}`, el, eventFrameURL(item))"
                >
                  <button
                    type="button"
                    class="btn-plain content-analysis-timeline-item__btn"
                    :disabled="!canSeek || seeking"
                    @click="seekToEvent(item)"
                  >
                    <span class="content-analysis-thumb content-analysis-thumb--sm">
                      <img v-if="canSeek && frameURLs[`ev:${item.event_seq}`]" :src="frameURLs[`ev:${item.event_seq}`]" alt="" />
                      <span v-else class="content-analysis-thumb__placeholder"><AppIcon name="play" :size="16" /></span>
                    </span>
                    <span class="content-analysis-timeline-item__copy">
                      <span class="content-analysis-timeline-item__head">
                        <span class="content-analysis-timeline-item__range">{{ formatRange(item.start_ms, item.end_ms) }}</span>
                        <strong>{{ item.title }}</strong>
                      </span>
                      <span v-if="item.description" class="content-analysis-timeline-item__desc">{{ item.description }}</span>
                      <span v-if="eventMetaPills(item).length" class="content-analysis-timeline-item__pills">
                        <span v-for="(pill, idx) in eventMetaPills(item)" :key="idx" class="content-analysis-mini-pill">{{ pill }}</span>
                      </span>
                    </span>
                  </button>
                </li>
              </ol>
            </div>
          </details>

          <template v-else>
            <header class="content-analysis-section-head">
              <h4>时间线节点（{{ filteredEvents.length }} / {{ events.length }}）</h4>
              <SegmentedControl v-model="timelineFilter" :options="timelineFilterOptions" label="筛选时间线节点" />
            </header>
            <ol class="content-analysis-timeline__list">
              <li
                v-for="item in filteredEvents"
                :key="`ev-${item.event_seq}`"
                class="content-analysis-timeline-item"
                data-test="content-analysis-timeline-item"
                :ref="el => registerFrameElement(`ev:${item.event_seq}`, el, eventFrameURL(item))"
              >
                <button
                  type="button"
                  class="btn-plain content-analysis-timeline-item__btn"
                  :disabled="!canSeek || seeking"
                  @click="seekToEvent(item)"
                >
                  <span class="content-analysis-thumb content-analysis-thumb--sm">
                    <img v-if="canSeek && frameURLs[`ev:${item.event_seq}`]" :src="frameURLs[`ev:${item.event_seq}`]" alt="" />
                    <span v-else class="content-analysis-thumb__placeholder"><AppIcon name="play" :size="16" /></span>
                  </span>
                  <span class="content-analysis-timeline-item__copy">
                    <span class="content-analysis-timeline-item__head">
                      <span class="content-analysis-timeline-item__range">{{ formatRange(item.start_ms, item.end_ms) }}</span>
                      <strong>{{ item.title }}</strong>
                    </span>
                    <span v-if="item.description" class="content-analysis-timeline-item__desc">{{ item.description }}</span>
                    <span v-if="eventMetaPills(item).length" class="content-analysis-timeline-item__pills">
                      <span v-for="(pill, idx) in eventMetaPills(item)" :key="idx" class="content-analysis-mini-pill">{{ pill }}</span>
                    </span>
                  </span>
                </button>
              </li>
            </ol>
          </template>
        </section>
      </template>
    </template>

    <VideoAnalysisDisclosureDialog
      :open="disclosureOpen"
      kind="analysis"
      :preparation="preparation"
      :resume-job="resumeTarget"
      :selected-tier="selectedTier"
      :allow-partial="allowPartial"
      :can-allow-partial="canPartialResume"
      :loading="preparing"
      :submitting="submitting"
      :blocked="disclosureBlocked"
      :config-changed-warning="configChangedWarning"
      :error="disclosureError"
      @close="closeDisclosure"
      @change-tier="changeDisclosureTier"
      @update:allowPartial="allowPartial = $event"
      @confirm="confirmDisclosure"
    />
  </section>
</template>

<script>
import {
  ApproveAITagCandidate,
  ApproveStructuredFacetCandidate,
  ListAITagCandidatePage,
  RejectAITagCandidate
} from '../../wailsjs/go/app/App';
import AppBadge from './ui/AppBadge.vue';
import AppBanner from './ui/AppBanner.vue';
import AppIcon from './ui/AppIcon.vue';
import ProgressBar from './ui/ProgressBar.vue';
import SegmentedControl from './ui/SegmentedControl.vue';
import SkeletonBlock from './ui/SkeletonBlock.vue';
import VideoAnalysisDisclosureDialog from './VideoAnalysisDisclosureDialog.vue';
import { runtimeEventsMixin } from './video-list/runtimeEvents.js';
import { findCommand, isCommandEnabled } from '../utils/commandRegistry.js';
import { confirmAction, notifyError, notifySuccess } from '../utils/feedback.js';
import { buildPreviewFrameURL, createBoundedFrameLoader } from '../utils/videoThumbnail.js';
import {
  CONTENT_ANALYSIS_MODE_LABELS,
  CONTENT_ANALYSIS_PHASE_LABELS,
  CONTENT_ANALYSIS_TIER_LABELS,
  FACET_KEY_LABELS,
  formatAnalysisRange,
  formatAnalysisTimestamp,
  formatContentAnalysisError,
  newRequestID,
  videoAnalysisAPI
} from '../utils/videoAnalysisAPI.js';

const PARTIAL_COVERAGE_THRESHOLD = 0.8;

export default {
  name: 'VideoContentAnalysisPanel',
  components: {
    AppBadge,
    AppBanner,
    AppIcon,
    ProgressBar,
    SegmentedControl,
    SkeletonBlock,
    VideoAnalysisDisclosureDialog
  },
  mixins: [runtimeEventsMixin],
  props: {
    videoId: { type: Number, required: true },
    layout: { type: String, default: 'page' }, // page | drawer
    pageActive: { type: Boolean, default: true },
    api: { type: Object, default: () => videoAnalysisAPI },
    tagApi: { type: Object, default: null }
  },
  emits: ['seek', 'open-settings', 'generate-chapters', 'analysis-changed', 'tags-changed', 'run-command'],
  data() {
    return {
      loading: false,
      busy: false,
      seeking: false,
      cancelling: false,
      error: '',
      routing: null,
      analysis: null,
      jobs: [],
      tagCandidates: [],
      tagCandidatesNextID: 0,
      tagActionBusy: '',
      summaryExpanded: false,
      showAllHighlights: false,
      timelineFilter: 'all',
      frameURLs: {},
      disclosureOpen: false,
      preparing: false,
      submitting: false,
      preparation: null,
      resumeTarget: null,
      selectedTier: 'balanced',
      allowPartial: false,
      requestID: '',
      disclosureError: '',
      configChangedWarning: '',
      loadToken: 0,
      refreshTimer: null
    };
  },
  computed: {
    activeJob() {
      return this.jobs.find(job => job.status === 'queued' || job.status === 'running') || null;
    },
    resumableJob() {
      if (this.activeJob) return null;
      const latest = this.jobs[0];
      if (!latest || latest.compacted) return null;
      if (!['failed', 'interrupted'].includes(latest.status)) return null;
      if (!(Number(latest.total_windows || 0) > 0 && Number(latest.completed_windows || 0) > 0)) return null;
      return latest;
    },
    failedJob() {
      if (this.activeJob || this.resumableJob) return null;
      const latest = this.jobs[0];
      if (!latest || latest.compacted) return null;
      if (!['failed', 'interrupted'].includes(latest.status)) return null;
      return latest;
    },
    remainingWindows() {
      if (!this.resumableJob) return 0;
      return Math.max(0, Number(this.resumableJob.total_windows || 0) - Number(this.resumableJob.completed_windows || 0));
    },
    resumePrimaryLabel() {
      if (!this.resumableJob) return '继续分析…';
      if (this.remainingWindows > 0) return `继续剩余 ${this.remainingWindows} 个时间窗…`;
      return `重新汇总已完成 ${this.resumableJob.completed_windows || 0} 个时间窗…`;
    },
    canPartialResume() {
      if (!this.resumableJob || this.remainingWindows <= 0) return false;
      const total = Number(this.resumableJob.total_windows || 0);
      const done = Number(this.resumableJob.completed_windows || 0);
      return total > 0 && done / total >= PARTIAL_COVERAGE_THRESHOLD;
    },
    canPrepare() {
      const purposes = this.routing?.purposes || {};
      const enabled = Boolean(purposes.content_analysis?.enabled);
      return enabled && Boolean(this.routing?.vision?.available) && Boolean(this.routing?.text?.available);
    },
    unavailableMessage() {
      const purposes = this.routing?.purposes || {};
      if (!purposes.content_analysis?.enabled) return '外部 AI 视频内容分析尚未开启，请前往「视频内容分析与问答」设置开启用途授权。';
      if (!this.routing?.vision?.available) return '尚未配置可用的视觉模型，请前往「AI 标签」配置视觉接口与模型。';
      if (!this.routing?.text?.available) return '尚未配置可用的文本模型，请前往「AI 标签」配置文本接口与模型。';
      return '当前无法发起视频内容分析，请检查 AI 设置。';
    },
    settingsTargetSection() {
      const purposes = this.routing?.purposes || {};
      if (!purposes.content_analysis?.enabled) return 'ai-analysis';
      return 'ai-tags';
    },
    canSeek() {
      return Boolean(this.analysis) && (this.analysis.freshness === 'fresh' || this.analysis.freshness === 'stale_subtitle');
    },
    modeLabel() {
      return CONTENT_ANALYSIS_MODE_LABELS[this.analysis?.analysis_mode] || '内容分析';
    },
    tierLabel() {
      return CONTENT_ANALYSIS_TIER_LABELS[this.analysis?.quality_tier] || '均衡';
    },
    analyzedAtText() {
      const raw = this.analysis?.analyzed_at;
      if (!raw) return '';
      const date = new Date(raw);
      if (Number.isNaN(date.getTime()) || date.getFullYear() < 2000) return '';
      const pad = n => String(n).padStart(2, '0');
      return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
    },
    activePhaseText() {
      const job = this.activeJob;
      if (!job) return '';
      if (job.status === 'queued') return '排队中…';
      return CONTENT_ANALYSIS_PHASE_LABELS[job.phase] || '视频内容分析中…';
    },
    activeProgressRatio() {
      const job = this.activeJob;
      if (!job || !job.total_windows) return 0;
      return Math.min(1, Math.max(0, Number(job.completed_windows || 0) / Number(job.total_windows)));
    },
    activeProgressLabel() {
      const job = this.activeJob;
      if (!job) return '';
      if (!job.total_windows) return '正在准备抽帧与分片计划…';
      return `已完成 ${job.completed_windows || 0} / ${job.total_windows} 个时间窗`;
    },
    resumableTitle() {
      const heading = this.resumableJob?.status === 'failed'
        ? '上次分析失败'
        : this.resumableJob?.status === 'interrupted'
          ? '上次分析已中断'
          : '上次分析未完成';
      return `${heading}（已完成 ${this.resumableJob?.completed_windows || 0} / ${this.resumableJob?.total_windows || 0} 个时间窗）`;
    },
    resumableMessage() {
      const code = this.resumableJob?.error_code;
      if (code) return formatContentAnalysisError({ code });
      return this.resumableJob?.error_message || '已完成时间窗检查点已保留，可选择续跑剩余部分，不会重复计费已完成时段。';
    },
    failedTitle() {
      if (!this.failedJob) return '';
      return this.failedJob.status === 'interrupted' ? '上次分析已中断' : '上次分析未完成';
    },
    failedMessage() {
      if (!this.failedJob) return '';
      const code = String(this.failedJob.error_code || '').trim();
      if (code === 'content_analysis_timeout') {
        return '外部模型响应超时（首个时间窗未能在时限内返回），请重试或切换响应更快的模型。';
      }
      if (code) return formatContentAnalysisError({ code });
      return this.failedJob.error_message || '首个时间窗未能完成，尚未产生可续跑的检查点，可重新发起分析。';
    },
    partialSummaryTitle() {
      const pct = Math.round(Number(this.analysis?.coverage_ratio || 0) * 100);
      return `部分完成（已覆盖约 ${pct}% 时段）`;
    },
    partialSummaryMessage() {
      const missing = (this.analysis?.missing_ranges || []).map(r => formatAnalysisRange(r.start_ms, r.end_ms));
      return missing.length ? `缺失区间：${missing.join('、')}` : '部分时间窗未能完成，可按需重新分析补全。';
    },
    highlights() {
      return Array.isArray(this.analysis?.highlights) ? this.analysis.highlights : [];
    },
    visibleHighlights() {
      if (this.layout === 'drawer' && !this.showAllHighlights) return this.highlights.slice(0, 4);
      return this.highlights;
    },
    events() {
      return Array.isArray(this.analysis?.events) ? this.analysis.events : [];
    },
    timelineFilterOptions() {
      return [
        { value: 'all', label: '全部' },
        { value: 'highlights', label: '仅看点' },
        { value: 'ocr', label: '含画面文字' }
      ];
    },
    filteredEvents() {
      if (this.timelineFilter === 'highlights') return this.events.filter(ev => ev.is_highlight);
      if (this.timelineFilter === 'ocr') return this.events.filter(ev => Array.isArray(ev.ocr_texts) && ev.ocr_texts.length > 0);
      return this.events;
    },
    disclosureBlocked() {
      return Boolean(this.configChangedWarning) || !this.preparation || !this.requestID;
    }
  },
  watch: {
    videoId: {
      immediate: true,
      handler() {
        this.resetForVideo();
        this.load();
      }
    },
    pageActive(active) {
      if (!active) {
        this.disclosureOpen = false;
        this.frameLoader?.clear();
        this.frameURLs = {};
      } else {
        this.load();
      }
    },
    canSeek(allowed) {
      if (!allowed) {
        this.frameLoader?.clear();
        this.frameURLs = {};
      }
    }
  },
  mounted() {
    this.frameMeta = new Map();
    this.frameLoader = createBoundedFrameLoader({
      concurrency: 2,
      maxEntries: 48,
      onSourceChanged: () => this.scheduleRefresh()
    });
    if (typeof IntersectionObserver !== 'undefined') {
      this.observer = new IntersectionObserver(entries => {
        for (const entry of entries) {
          const key = entry.target?.dataset?.frameKey;
          if (!key) continue;
          const url = this.frameMeta.get(key);
          if (entry.isIntersecting && this.canSeek && url) {
            this.requestFrame(key, url);
          } else if (!entry.isIntersecting) {
            this.frameLoader?.cancel(key);
          }
        }
      }, { rootMargin: '120px' });
    }
    this.registerRuntimeEvent('content-analysis-state', payload => {
      if (!this.pageActive || Number(payload?.video_id) !== Number(this.videoId)) return;
      this.scheduleRefresh();
    });
    this.registerRuntimeEvent('ai-purpose-grants-changed', () => {
      if (!this.pageActive) return;
      this.refreshRouting();
      if (this.disclosureOpen) {
        this.configChangedWarning = '外部 AI 配置或授权已变更，请关闭弹窗并重新核对后再发起。';
      }
    });
  },
  beforeUnmount() {
    clearTimeout(this.refreshTimer);
    this.observer?.disconnect();
    this.frameLoader?.destroy();
  },
  methods: {
    formatTime: formatAnalysisTimestamp,
    formatRange: formatAnalysisRange,
    facetLabel(key) {
      return FACET_KEY_LABELS[key] || key || '未分类';
    },
    eventMetaPills(item) {
      const pills = [];
      if (item.scene_setting) pills.push(item.scene_setting);
      if (item.mood) pills.push(item.mood);
      for (const text of (item.ocr_texts || []).slice(0, 2)) pills.push(`画面文字：${text}`);
      return pills;
    },
    highlightFrameURL(item) {
      if (!this.canSeek || !this.analysis?.source_version) return '';
      return buildPreviewFrameURL(this.videoId, item.representative_ms || item.start_ms, {
        width: 320,
        sourceVersion: this.analysis.source_version
      });
    },
    eventFrameURL(item) {
      if (!this.canSeek || !this.analysis?.source_version) return '';
      return buildPreviewFrameURL(this.videoId, item.representative_ms || item.start_ms, {
        width: 160,
        sourceVersion: this.analysis.source_version
      });
    },
    registerFrameElement(key, el, url) {
      if (!this.frameMeta) this.frameMeta = new Map();
      if (!el || !url || !this.canSeek) {
        this.frameMeta.delete(key);
        return;
      }
      this.frameMeta.set(key, url);
      el.dataset.frameKey = key;
      if (this.observer) {
        this.observer.observe(el);
      } else {
        this.requestFrame(key, url);
      }
    },
    requestFrame(key, url) {
      if (!this.canSeek || this.frameURLs[key] || !this.frameLoader) return;
      this.frameLoader.load(key, url, {
        onLoad: objectURL => {
          this.frameURLs = { ...this.frameURLs, [key]: objectURL };
        },
        onError: () => {}
      });
    },
    resetForVideo() {
      this.loadToken += 1;
      this.error = '';
      this.analysis = null;
      this.jobs = [];
      this.summaryExpanded = false;
      this.showAllHighlights = false;
      this.timelineFilter = 'all';
      this.disclosureOpen = false;
      this.preparation = null;
      this.resumeTarget = null;
      this.frameURLs = {};
      this.frameLoader?.clear();
    },
    scheduleRefresh() {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = setTimeout(() => {
        this.refreshTimer = null;
        this.load();
      }, 250);
    },
    async refreshRouting() {
      try {
        this.routing = await this.api.routingStatus();
      } catch (_) {}
    },
    async load() {
      if (!this.videoId) return;
      const token = ++this.loadToken;
      this.loading = true;
      this.error = '';
      this.loadTagCandidates(token);
      try {
        const [routingRes, analysisRes, jobsRes] = await Promise.allSettled([
          this.api.routingStatus(),
          this.api.getAnalysis(this.videoId),
          this.api.listJobs({ video_id: this.videoId, cursor_id: 0, limit: 10 })
        ]);
        if (token !== this.loadToken) return;
        if (routingRes.status === 'fulfilled') this.routing = routingRes.value;
        if (analysisRes.status === 'fulfilled') {
          const prevFingerprint = this.analysis?.analysis_fingerprint || '';
          this.analysis = analysisRes.value;
          if ((this.analysis?.analysis_fingerprint || '') !== prevFingerprint) {
            this.$emit('analysis-changed', this.analysis);
          }
        } else if (analysisRes.reason?.code === 'content_analysis_not_found') {
          this.analysis = null;
        } else {
          this.error = formatContentAnalysisError(analysisRes.reason);
        }
        if (jobsRes.status === 'fulfilled') {
          this.jobs = Array.isArray(jobsRes.value?.items) ? jobsRes.value.items : [];
        }
      } finally {
        if (token === this.loadToken) this.loading = false;
      }
    },
    async openPrepareDialog(tier = '') {
      if (!this.pageActive || this.busy) return;
      this.resumeTarget = null;
      this.allowPartial = false;
      this.preparation = null;
      this.requestID = '';
      this.configChangedWarning = '';
      this.disclosureError = '';
      this.selectedTier = tier || this.analysis?.quality_tier || 'balanced';
      this.disclosureOpen = true;
      await this.fetchPreparation(this.selectedTier);
    },
    async openResumeDialog(partial = false) {
      if (!this.pageActive || this.busy || !this.resumableJob) return;
      this.resumeTarget = this.resumableJob;
      this.allowPartial = Boolean(partial);
      this.preparation = null;
      this.requestID = '';
      this.configChangedWarning = '';
      this.disclosureError = '';
      this.selectedTier = this.resumableJob.quality_tier || 'balanced';
      this.disclosureOpen = true;
      await this.fetchPreparation(this.selectedTier);
    },
    async changeDisclosureTier(tier) {
      this.selectedTier = tier;
      await this.fetchPreparation(tier);
    },
    async fetchPreparation(tier) {
      this.preparing = true;
      this.disclosureError = '';
      try {
        this.preparation = await this.api.prepareAnalysis({ video_id: this.videoId, quality_tier: tier });
        this.selectedTier = this.preparation?.quality_tier || tier;
        this.requestID = newRequestID();
      } catch (err) {
        this.preparation = null;
        this.requestID = '';
        this.disclosureError = formatContentAnalysisError(err);
      } finally {
        this.preparing = false;
      }
    },
    closeDisclosure() {
      if (this.submitting) return;
      this.disclosureOpen = false;
      this.disclosureError = '';
      this.configChangedWarning = '';
    },
    async confirmDisclosure() {
      if (this.submitting || this.disclosureBlocked) return;
      this.submitting = true;
      this.disclosureError = '';
      try {
        if (this.resumeTarget) {
          const purposeRevision = this.preparation?.purpose_revision || this.routing?.purposes?.content_analysis?.revision || '';
          await this.api.resumeAnalysis({
            job_id: this.resumeTarget.id,
            request_id: this.requestID,
            purpose_revision: purposeRevision,
            allow_partial: this.allowPartial
          });
        } else {
          const prep = this.preparation;
          await this.api.startAnalysis({
            request_id: this.requestID,
            video_id: prep.video_id,
            source_version: prep.source_version,
            subtitle_fingerprint: prep.subtitle_fingerprint || '',
            quality_tier: prep.quality_tier,
            purpose_revision: prep.purpose_revision,
            confirmed_scope: true,
            force_reanalyze: Boolean(prep.reusable_existing)
          });
        }
        this.disclosureOpen = false;
        notifySuccess('已提交视频内容分析任务，可在当前页或任务中心查看进度');
        await this.load();
      } catch (err) {
        this.disclosureError = formatContentAnalysisError(err);
      } finally {
        this.submitting = false;
      }
    },
    async cancelActiveJob() {
      if (!this.activeJob || this.cancelling) return;
      this.cancelling = true;
      try {
        await this.api.cancelAnalysis(this.activeJob.id, this.activeJob.revision || 0);
        notifySuccess('已请求取消视频内容分析');
        await this.load();
      } catch (err) {
        notifyError(formatContentAnalysisError(err, '取消分析失败'));
      } finally {
        this.cancelling = false;
      }
    },
    async seekToEvent(item) {
      if (!this.canSeek || this.seeking || !this.analysis) return;
      this.seeking = true;
      try {
        const resolved = await this.api.resolvePoint({
          video_id: this.videoId,
          analysis_id: this.analysis.id,
          start_ms: item.start_ms,
          source_version: this.analysis.source_version
        });
        this.$emit('seek', resolved);
      } catch (err) {
        if (err?.code === 'content_analysis_source_changed' || err?.code === 'source_changed') {
          notifyError('视频原片已变化，旧分析已切换为只读');
          await this.load();
        } else {
          notifyError(formatContentAnalysisError(err, '定位播放失败'));
        }
      } finally {
        this.seeking = false;
      }
    },
    async copySummary() {
      if (!this.analysis) return;
      const lines = [this.analysis.one_line_summary, this.analysis.full_summary].filter(Boolean);
      if ((this.analysis.key_takeaways || []).length) {
        lines.push('要点：\n' + this.analysis.key_takeaways.map(item => `- ${item}`).join('\n'));
      }
      try {
        await navigator.clipboard?.writeText(lines.join('\n\n'));
        notifySuccess('已复制视频内容摘要');
      } catch (_) {
        notifyError('复制摘要失败');
      }
    },
    async deleteAnalysis() {
      if (!this.analysis || this.busy) return;
      const ok = await confirmAction({
        title: '清除视频内容分析数据',
        message: '将清除本片的 AI 内容摘要、高能看点与时间线线索。原视频文件、人工章节与已批准的正式标签均不受影响。',
        confirmText: '清除分析数据',
        danger: true
      });
      if (!ok) return;
      this.busy = true;
      try {
        await this.api.deleteAnalysis(this.videoId);
        this.analysis = null;
        this.frameLoader?.clear();
        this.frameURLs = {};
        this.$emit('analysis-changed', null);
        notifySuccess('已清除该视频的内容分析数据');
        await this.load();
      } catch (err) {
        notifyError(formatContentAnalysisError(err, '清除分析数据失败'));
      } finally {
        this.busy = false;
      }
    },
    resolveTagAPI() {
      if (this.tagApi) return this.tagApi;
      if (typeof window !== 'undefined' && window?.go?.app?.App?.ListAITagCandidatePage) {
        return {
          listPage: ListAITagCandidatePage,
          approve: ApproveAITagCandidate,
          approveFacet: ApproveStructuredFacetCandidate,
          reject: RejectAITagCandidate
        };
      }
      return null;
    },
    async loadTagCandidates(token = this.loadToken) {
      const tagAPI = this.resolveTagAPI();
      if (!tagAPI || !this.videoId) {
        this.tagCandidates = [];
        this.tagCandidatesNextID = 0;
        return;
      }
      try {
        const page = await tagAPI.listPage(Number(this.videoId), '', 'pending', 0, 50);
        if (token !== this.loadToken) return;
        this.tagCandidates = Array.isArray(page?.items) ? page.items : [];
        this.tagCandidatesNextID = Number(page?.next_id || 0);
      } catch (_) {
        if (token === this.loadToken) {
          this.tagCandidates = [];
          this.tagCandidatesNextID = 0;
        }
      }
    },
    formatCandidateLabel(candidate) {
      const ns = String(candidate?.suggested_namespace || candidate?.matched_tag?.namespace || '').trim();
      const name = String(candidate?.suggested_name || '').trim();
      return ns ? `${ns} · ${name}` : name;
    },
    async approveSingleCandidate(tagAPI, candidate) {
      if (candidate.matched_tag_id) {
        return tagAPI.approve(Number(candidate.id));
      }
      return tagAPI.approveFacet({ candidate_id: Number(candidate.id) });
    },
    async approveTagCandidate(candidate) {
      const tagAPI = this.resolveTagAPI();
      if (!tagAPI || !candidate?.id || this.tagActionBusy) return;
      this.tagActionBusy = String(candidate.id);
      try {
        await this.approveSingleCandidate(tagAPI, candidate);
        this.tagCandidates = this.tagCandidates.filter(item => item.id !== candidate.id);
        this.$emit('tags-changed');
        notifySuccess(`已采纳标签「${candidate.suggested_name}」`);
      } catch (err) {
        notifyError(String(err?.message || err || '采纳标签失败'));
        await this.loadTagCandidates();
      } finally {
        this.tagActionBusy = '';
      }
    },
    async approveAllTagCandidates() {
      const tagAPI = this.resolveTagAPI();
      if (!tagAPI || !this.tagCandidates.length || this.tagActionBusy) return;
      this.tagActionBusy = 'all';
      let approvedCount = 0;
      const snapshot = [...this.tagCandidates];
      try {
        for (const candidate of snapshot) {
          try {
            await this.approveSingleCandidate(tagAPI, candidate);
            approvedCount += 1;
          } catch (_) {}
        }
        await this.loadTagCandidates();
        if (approvedCount > 0) {
          this.$emit('tags-changed');
          notifySuccess(`已采纳 ${approvedCount} 个 AI 标签`);
        } else {
          notifyError('未能采纳待审标签，请在 AI 标签审阅工作台中查看');
        }
      } finally {
        this.tagActionBusy = '';
      }
    },
    async rejectTagCandidate(candidate) {
      const tagAPI = this.resolveTagAPI();
      if (!tagAPI || !candidate?.id || this.tagActionBusy) return;
      this.tagActionBusy = String(candidate.id);
      try {
        await tagAPI.reject(Number(candidate.id));
        this.tagCandidates = this.tagCandidates.filter(item => item.id !== candidate.id);
      } catch (err) {
        notifyError(String(err?.message || err || '忽略标签失败'));
        await this.loadTagCandidates();
      } finally {
        this.tagActionBusy = '';
      }
    },
    async openGlobalAIReview() {
      if (typeof this.$.vnode.props?.onRunCommand === 'function') {
        this.$emit('run-command', 'library.openAIReview', 'AI 标签审阅');
        return;
      }
      const command = findCommand('library.openAIReview');
      if (!command || !isCommandEnabled(command)) {
        notifyError('AI 标签审阅当前不可用');
        return;
      }
      try {
        await command.run();
      } catch (_) {
        notifyError('打开 AI 标签审阅失败');
      }
    }
  }
};
</script>

<style scoped>
.content-analysis-panel {
  display: grid;
  gap: var(--space-3);
}

.content-analysis-panel__head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.content-analysis-panel__title-group {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}

.content-analysis-panel__title-group h3 {
  margin: 0;
  font-size: var(--fs-section);
  font-weight: var(--fw-semibold);
}

.content-analysis-panel--drawer .content-analysis-panel__title-group h3 {
  font-size: var(--fs-body);
}

.content-analysis-panel__actions {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
}

.content-analysis-panel__hint {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  line-height: 1.6;
}

.content-analysis-panel__blocked {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.content-analysis-panel__progress {
  padding: var(--space-3);
  border: 1px solid var(--accent-border);
  border-radius: var(--radius-md);
  background: var(--panel-subtle-bg);
  display: grid;
  gap: var(--space-2);
}

.content-analysis-panel__progress-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
  font-size: var(--fs-secondary);
}

.content-analysis-summary {
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-md);
  background: var(--panel-bg);
  display: grid;
  gap: var(--space-2);
}

.content-analysis-summary__meta {
  margin: 0;
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-3);
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.content-analysis-summary__headline {
  margin: 0;
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
  color: var(--text-primary);
}

.content-analysis-summary__body {
  margin: 0;
  font-size: var(--fs-secondary);
  color: var(--text-secondary);
  line-height: 1.65;
  white-space: pre-wrap;
}

.content-analysis-summary__body--clamped {
  display: -webkit-box;
  -webkit-line-clamp: 5;
  -webkit-box-orient: vertical;
  overflow: hidden;
}

.content-analysis-summary__toggle {
  justify-self: start;
  font-size: var(--fs-caption);
}

.content-analysis-summary__takeaways {
  margin: 0;
  padding-left: var(--space-4);
  display: grid;
  gap: var(--space-1);
  font-size: var(--fs-secondary);
  color: var(--text-secondary);
}

.content-analysis-facets {
  display: grid;
  gap: var(--space-1);
  padding-top: var(--space-2);
  border-top: 1px solid var(--hairline-soft);
}

.content-analysis-facets__label {
  font-size: var(--fs-caption);
  color: var(--text-muted);
}

.content-analysis-facets__pills {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-1);
}

.content-analysis-facet-pill {
  padding: 2px var(--space-2);
  border-radius: var(--radius-sm);
  border: 1px solid var(--hairline);
  background: var(--panel-subtle-bg);
  font-size: var(--fs-caption);
  color: var(--text-secondary);
}

.content-analysis-summary__footer {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
  padding-top: var(--space-1);
}

.content-analysis-section-head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.content-analysis-section-head h4 {
  margin: 0;
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
  color: var(--text-secondary);
}

.content-analysis-highlights {
  display: grid;
  gap: var(--space-2);
}

.content-analysis-highlights__grid--page {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: var(--space-3);
}

.content-analysis-highlights__grid--drawer {
  display: grid;
  grid-template-columns: 1fr;
  gap: var(--space-2);
}

.content-analysis-highlight-card {
  text-align: left;
  padding: var(--space-2);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-md);
  background: var(--panel-bg);
  display: grid;
  gap: var(--space-2);
  transition: border-color var(--transition);
}

.content-analysis-highlights__grid--drawer .content-analysis-highlight-card {
  grid-template-columns: 112px minmax(0, 1fr);
  align-items: start;
}

.content-analysis-highlight-card:hover:not(:disabled) {
  border-color: var(--accent-border);
}

.content-analysis-highlight-card__copy {
  min-width: 0;
  display: grid;
  gap: var(--space-1);
}

.content-analysis-highlight-card__copy strong {
  font-size: var(--fs-secondary);
  color: var(--text-primary);
  overflow-wrap: anywhere;
}

.content-analysis-highlight-card__copy small {
  font-size: var(--fs-caption);
  color: var(--text-secondary);
  line-height: 1.45;
  overflow-wrap: anywhere;
}

.content-analysis-zoom-tag {
  color: var(--accent-text);
}

.content-analysis-thumb {
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 100%;
  aspect-ratio: 16 / 9;
  border-radius: var(--radius-sm);
  background: var(--thumb-bg);
  overflow: hidden;
}

.content-analysis-thumb--sm {
  width: 96px;
  flex: none;
}

.content-analysis-thumb img {
  width: 100%;
  height: 100%;
  object-fit: cover;
  display: block;
}

.content-analysis-thumb__placeholder {
  color: var(--thumb-fg);
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.content-analysis-thumb__time {
  position: absolute;
  right: var(--space-1);
  bottom: var(--space-1);
  padding: 1px var(--space-1);
  border-radius: var(--radius-sm);
  background: var(--media-badge-bg);
  color: var(--media-badge-fg);
  font-size: var(--fs-caption);
  font-variant-numeric: tabular-nums;
}

.content-analysis-timeline {
  display: grid;
  gap: var(--space-2);
}

.analysis-timeline-fold {
  border-top: 1px solid var(--hairline-soft);
  padding-top: var(--space-2);
}

.analysis-timeline-fold summary {
  cursor: pointer;
  font-size: var(--fs-secondary);
  color: var(--text-secondary);
}

.analysis-timeline-fold__fields {
  display: grid;
  gap: var(--space-2);
  margin-top: var(--space-2);
}

.content-analysis-timeline__list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: var(--space-2);
}

.content-analysis-timeline-item__btn {
  width: 100%;
  text-align: left;
  padding: var(--space-2);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-md);
  background: var(--panel-bg);
  display: flex;
  align-items: flex-start;
  gap: var(--space-3);
}

.content-analysis-timeline-item__btn:hover:not(:disabled) {
  border-color: var(--accent-border);
}

.content-analysis-timeline-item__copy {
  min-width: 0;
  flex: 1;
  display: grid;
  gap: var(--space-1);
}

.content-analysis-timeline-item__head {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: var(--space-2);
}

.content-analysis-timeline-item__range {
  font-size: var(--fs-caption);
  font-family: var(--font-mono);
  font-variant-numeric: tabular-nums;
  color: var(--accent-text);
}

.content-analysis-timeline-item__desc {
  font-size: var(--fs-caption);
  color: var(--text-secondary);
  line-height: 1.5;
  overflow-wrap: anywhere;
}

.content-analysis-timeline-item__pills {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-1);
}

.content-analysis-mini-pill {
  padding: 1px var(--space-1);
  border-radius: var(--radius-sm);
  background: var(--panel-subtle-bg);
  border: 1px solid var(--hairline-soft);
  font-size: var(--fs-caption);
  color: var(--text-muted);
}

.content-analysis-tag-candidates {
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-md);
  background: var(--panel-bg);
  display: grid;
  gap: var(--space-2);
}

.content-analysis-tag-candidates__list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: var(--space-2);
}

.content-analysis-tag-candidate {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-start;
  justify-content: space-between;
  gap: var(--space-2);
  padding: var(--space-2);
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  background: var(--panel-subtle-bg);
}

.content-analysis-tag-candidate__copy {
  min-width: 0;
  flex: 1;
  display: grid;
  gap: var(--space-1);
}

.content-analysis-tag-candidate__head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}

.content-analysis-tag-candidate__name {
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
  color: var(--text-primary);
}

.content-analysis-tag-candidate__reason {
  font-size: var(--fs-caption);
  color: var(--text-secondary);
  line-height: 1.5;
  overflow-wrap: anywhere;
}

.content-analysis-tag-candidate__actions {
  display: flex;
  align-items: center;
  gap: var(--space-1);
  flex-shrink: 0;
}
</style>
