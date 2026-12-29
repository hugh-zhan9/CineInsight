<template>
  <div class="theater-backdrop" @click.self="$emit('close')">
    <div class="theater-shell">
      <button type="button" class="theater-close" title="关闭 (Esc)" @click="$emit('close')">
        <Icon name="x" :size="19" />
      </button>

      <div v-if="loading" class="theater-loading">正在载入影片…</div>

      <div v-else-if="loadError" class="theater-loading">
        <div class="error-banner">
          <span>{{ loadError }}</span>
          <button type="button" class="btn btn-secondary btn-sm" @click="loadAll">重试</button>
        </div>
      </div>

      <div v-else-if="video" class="theater-scroll">
        <!-- Player Stage -->
        <div class="player-stage">
          <video
            ref="videoEl"
            class="player-video"
            controls
            playsinline
            preload="metadata"
            crossorigin="use-credentials"
            :src="mediaUrl.video(video.id)"
            :poster="mediaUrl.videoPoster(video.id, 'poster')"
            @loadedmetadata="onVideoLoaded"
            @timeupdate="onTimeUpdate"
            @play="onVideoPlay"
            @seeking="onVideoSeeking"
            @pause="flushProgress(false)"
            @ended="onVideoEnded"
          >
            <track
              v-if="subtitleVttUrl"
              kind="subtitles"
              label="字幕"
              srclang="zh"
              :src="subtitleVttUrl"
              default
            />
          </video>

          <!-- STARVEIL Post-Playback Random Recommendations Overlay -->
          <div v-if="isEnded" class="ending-overlay" aria-label="播放结束推荐">
            <div class="ending-panel">
              <div class="ending-head">
                <div class="ending-title-wrap">
                  <Icon name="sparkles" :size="16" class="ending-sparkle" />
                  <div>
                    <div class="ending-title">接下来想看什么？</div>
                    <div class="ending-sub">本片已播完 · 为你从片库随机挑选</div>
                  </div>
                </div>
                <div class="ending-actions">
                  <button
                    type="button"
                    class="ending-btn ending-btn-ghost"
                    :disabled="endingLoading"
                    @click="loadEndingRecommendations(false)"
                  >
                    <Icon name="refresh" :size="13" />
                    换一批
                  </button>
                  <button type="button" class="ending-btn ending-btn-primary" @click="replayVideo">
                    <Icon name="rotate" :size="13" />
                    重播
                  </button>
                </div>
              </div>

              <div v-if="endingLoading && endingItems.length === 0" class="ending-state">
                正在挑选推荐影片…
              </div>
              <div v-else-if="endingError && endingItems.length === 0" class="ending-state">
                <span>{{ endingError }}</span>
                <button
                  type="button"
                  class="ending-btn ending-btn-ghost"
                  @click="loadEndingRecommendations(false)"
                >
                  重试
                </button>
              </div>
              <div v-else-if="endingItems.length === 0" class="ending-state">
                片库中暂无其他可推荐的影片
              </div>
              <div v-else class="ending-grid">
                <button
                  v-for="item in endingItems"
                  :key="item.video.id"
                  type="button"
                  class="ending-card"
                  @click="selectEndingVideo(item.video.id)"
                >
                  <div class="ending-thumb-wrap">
                    <img
                      :src="mediaUrl.videoPoster(item.video.id, 'thumb')"
                      :alt="videoDisplayTitle(item.video)"
                      class="ending-thumb"
                    />
                    <span v-if="endingResBadge(item.video)" class="ending-res">
                      {{ endingResBadge(item.video) }}
                    </span>
                    <span v-if="item.video.duration" class="ending-dur tabular">
                      {{ formatDuration(item.video.duration) }}
                    </span>
                    <span class="ending-play-pill">
                      <Icon name="play" :size="13" />
                    </span>
                  </div>
                  <div class="ending-card-title">{{ videoDisplayTitle(item.video) }}</div>
                  <div v-if="item.reasons?.[0]" class="ending-card-reason">{{ item.reasons[0] }}</div>
                </button>
              </div>
            </div>
          </div>
        </div>

        <!-- Content Body -->
        <div class="theater-body">
          <!-- Title & Primary Actions -->
          <div class="meta-header">
            <div class="meta-main">
              <h1 class="detail-title">{{ videoDisplayTitle(video) }}</h1>
              <div class="detail-sub tabular">
                <span v-if="video.year">{{ video.year }}</span>
                <span v-if="video.duration">{{ formatDuration(video.duration) }}</span>
                <span v-if="resBadge">{{ resBadge }}</span>
                <span v-if="video.size">{{ formatBytes(video.size) }}</span>
                <span v-if="subtitleCount > 0" class="status-badge amber">字幕已加载</span>
              </div>
              <p v-if="description" class="detail-desc">{{ description }}</p>
            </div>

            <div class="action-bar">
              <button
                v-if="subGenSupported"
                type="button"
                class="btn btn-secondary"
                :disabled="subGenBusy"
                @click="triggerQuickSubtitle"
              >
                <Icon name="sparkles" :size="15" />
                {{ subGenBusy ? '字幕生成中…' : subtitleCount > 0 ? '重新生成字幕' : '快速生成字幕' }}
              </button>

              <button
                type="button"
                class="btn btn-secondary"
                :class="{ 'is-fav': video.favorite }"
                @click="toggleFavorite"
              >
                <Icon name="heart" :size="15" :filled="video.favorite" />
                {{ video.favorite ? '已收藏' : '收藏' }}
              </button>

              <button
                type="button"
                class="btn btn-secondary"
                :class="{ 'is-watched': video.watched }"
                @click="toggleWatched"
              >
                <Icon name="eye" :size="15" />
                {{ video.watched ? '已看' : '标为已看' }}
              </button>

              <div class="star-picker" title="评分">
                <button
                  v-for="n in 5"
                  :key="n"
                  type="button"
                  class="star-btn"
                  :class="{ active: (video.rating || 0) >= n }"
                  @click="setRating(n)"
                >
                  <Icon name="star" :size="16" :filled="(video.rating || 0) >= n" />
                </button>
              </div>

              <button
                type="button"
                class="btn btn-danger"
                :disabled="trashing"
                @click="confirmTrash"
              >
                <Icon name="trash" :size="15" />
                {{ trashArmed ? '再次点击移入废纸篓' : '移入废纸篓' }}
              </button>
            </div>
          </div>

          <!-- Tags & Inline Pending AI Tag Candidates -->
          <section class="detail-section">
            <div class="section-row">
              <span class="mini-label">标签</span>
              <div class="tag-list">
                <span v-for="tag in video.tags || []" :key="tag.id" class="tag-chip">
                  {{ tag.name }}
                  <button type="button" class="chip-x" title="移除标签" @click="removeTag(tag.id)">×</button>
                </span>
                <select v-model="selectedTagToAdd" class="select tag-select" @change="addSelectedTag">
                  <option value="">+ 添加标签</option>
                  <option v-for="t in availableTags" :key="t.id" :value="String(t.id)">{{ t.name }}</option>
                </select>
              </div>
            </div>

            <div v-if="aiTagCandidates.length > 0" class="pending-tags-box">
              <div class="pending-tags-head">
                <span class="pending-title">
                  <Icon name="sparkles" :size="14" />
                  待确认 AI 标签 ({{ aiTagCandidates.length }})
                </span>
                <div class="pending-batch">
                  <button
                    type="button"
                    class="btn btn-primary btn-sm"
                    :disabled="tagBusy"
                    @click="actAITag('approve_all')"
                  >
                    全部采纳
                  </button>
                  <button
                    type="button"
                    class="btn btn-ghost btn-sm"
                    :disabled="tagBusy"
                    @click="actAITag('reject_all')"
                  >
                    全部忽略
                  </button>
                </div>
              </div>
              <div class="candidate-list">
                <div v-for="cand in aiTagCandidates" :key="cand.id" class="candidate-pill">
                  <span class="cand-name">{{ cand.suggested_name }}</span>
                  <span v-if="cand.reasoning" class="cand-reason">{{ cand.reasoning }}</span>
                  <button
                    type="button"
                    class="cand-act approve"
                    title="采纳"
                    :disabled="tagBusy"
                    @click="actAITag('approve', cand.id)"
                  >
                    <Icon name="check" :size="13" />
                    采纳
                  </button>
                  <button
                    type="button"
                    class="cand-act reject"
                    title="忽略"
                    :disabled="tagBusy"
                    @click="actAITag('reject', cand.id)"
                  >
                    忽略
                  </button>
                </div>
              </div>
            </div>
          </section>

          <!-- 人文观影导览 (Content Analysis) -->
          <section class="guide-section">
            <div class="guide-header">
              <div class="guide-title-group">
                <Icon name="sparkles" :size="17" class="amber-icon" />
                <h2 class="guide-heading">人文观影导览</h2>
                <span v-if="analysis" class="status-badge ok">{{ tierLabel(analysis.quality_tier) }}</span>
                <span v-if="analysis?.is_partial" class="status-badge amber">部分汇总</span>
              </div>

              <div class="guide-controls">
                <div class="segmented">
                  <button
                    v-for="tier in tiers"
                    :key="tier.value"
                    type="button"
                    class="seg-btn"
                    :class="{ active: selectedTier === tier.value }"
                    @click="selectedTier = tier.value"
                  >
                    {{ tier.label }}
                  </button>
                </div>

                <button
                  type="button"
                  class="btn btn-primary btn-sm"
                  :disabled="analysisBusy || isJobActive"
                  @click="startAnalysis"
                >
                  <Icon name="sparkles" :size="14" />
                  {{ analysis ? '重新分析' : '分析内容' }}
                </button>
              </div>
            </div>

            <!-- Live Job Progress -->
            <div v-if="activeJob" class="job-banner">
              <div class="job-top">
                <div class="job-status-line">
                  <span class="pulse-dot busy"></span>
                  <strong>{{ phaseLabel(activeJob.phase, activeJob.status) }}</strong>
                  <span class="tabular job-win">
                    {{ activeJob.completed_windows || 0 }} / {{ activeJob.total_windows || '?' }} 窗口
                  </span>
                </div>
                <button
                  type="button"
                  class="btn btn-secondary btn-sm"
                  :disabled="analysisBusy"
                  @click="cancelAnalysis"
                >
                  取消
                </button>
              </div>
              <div class="progress-track">
                <div class="progress-fill" :style="{ width: jobProgressPercent + '%' }"></div>
              </div>
            </div>

            <!-- Failed / Interrupted Job Recovery -->
            <div v-else-if="recoverableJob" class="error-banner guide-err">
              <div>
                <strong>内容分析未完成</strong>
                <span v-if="recoverableJob.error_message"> · {{ recoverableJob.error_message }}</span>
              </div>
              <div class="err-actions">
                <button
                  type="button"
                  class="btn btn-secondary btn-sm"
                  :disabled="analysisBusy"
                  @click="resumeAnalysis(false)"
                >
                  续跑
                </button>
                <button
                  v-if="recoverableJob.completed_windows > 0"
                  type="button"
                  class="btn btn-primary btn-sm"
                  :disabled="analysisBusy"
                  @click="resumeAnalysis(true)"
                >
                  重新汇总
                </button>
              </div>
            </div>

            <div v-if="analysisError" class="error-banner guide-err">
              <span>{{ analysisError }}</span>
            </div>

            <!-- Analysis Editorial View -->
            <div v-if="analysis" class="guide-content">
              <blockquote v-if="analysis.one_line_summary" class="one-line-quote">
                {{ analysis.one_line_summary }}
              </blockquote>

              <p v-if="analysis.full_summary" class="full-summary">
                {{ analysis.full_summary }}
              </p>

              <div v-if="analysis.key_takeaways?.length" class="takeaways-block">
                <div class="sub-label">核心看点</div>
                <ul class="takeaways-list">
                  <li v-for="(item, idx) in analysis.key_takeaways" :key="idx">{{ item }}</li>
                </ul>
              </div>

              <div v-if="analysis.facets?.length" class="facets-row">
                <span v-for="(f, idx) in analysis.facets" :key="idx" class="facet-pill">
                  <span class="facet-key">{{ facetLabel(f.facet_key) }}</span>
                  <span class="facet-val">{{ f.value }}</span>
                </span>
              </div>

              <!-- 高能看点 (Highlights with frame thumbnails that seek video) -->
              <div v-if="analysis.highlights?.length" class="highlights-block">
                <div class="sub-label">高能看点 · 点击跳转播放</div>
                <div class="highlights-grid">
                  <button
                    v-for="hl in analysis.highlights"
                    :key="hl.event_seq + '-' + hl.start_ms"
                    type="button"
                    class="hl-card"
                    @click="seekToMs(hl.start_ms)"
                  >
                    <div class="hl-thumb-wrap">
                      <img
                        :src="mediaUrl.videoFrame(video.id, hl.representative_ms || hl.start_ms, 320)"
                        :alt="hl.title"
                        loading="lazy"
                        class="hl-thumb"
                      />
                      <span class="hl-time tabular">{{ formatTimestampMs(hl.start_ms) }}</span>
                    </div>
                    <div class="hl-info">
                      <div class="hl-title">{{ hl.title }}</div>
                      <div v-if="hl.highlight_reason || hl.description" class="hl-reason">
                        {{ hl.highlight_reason || hl.description }}
                      </div>
                    </div>
                  </button>
                </div>
              </div>

              <!-- Collapsible 时间线 (Events) -->
              <div v-if="analysis.events?.length" class="timeline-block">
                <button type="button" class="timeline-toggle" @click="timelineOpen = !timelineOpen">
                  <span>时间线 ({{ analysis.events.length }})</span>
                  <Icon :name="timelineOpen ? 'chevron-down' : 'chevron-right'" :size="16" />
                </button>
                <div v-if="timelineOpen" class="timeline-list">
                  <button
                    v-for="ev in analysis.events"
                    :key="ev.event_seq"
                    type="button"
                    class="timeline-row"
                    @click="seekToMs(ev.start_ms)"
                  >
                    <span class="tl-time tabular">{{ formatTimestampMs(ev.start_ms) }}</span>
                    <div class="tl-body">
                      <div class="tl-title">
                        {{ ev.title }}
                        <span v-if="ev.mood" class="tl-mood">{{ ev.mood }}</span>
                      </div>
                      <div v-if="ev.description" class="tl-desc">{{ ev.description }}</div>
                    </div>
                  </button>
                </div>
              </div>
            </div>

            <div v-else-if="!activeJob && !recoverableJob" class="guide-empty">
              暂无内容分析
            </div>
          </section>

          <!-- 影片问答 (Interactive Agent Loop) -->
          <section class="qa-section">
            <div class="qa-header">
              <div class="guide-title-group">
                <Icon name="sparkles" :size="16" class="amber-icon" />
                <h2 class="guide-heading">影片问答</h2>
              </div>
              <button
                v-if="qaTurns.length > 0"
                type="button"
                class="btn btn-ghost btn-sm"
                @click="clearQA"
              >
                清空
              </button>
            </div>

            <div v-if="qaPrep && !qaPrep.can_ask" class="qa-unavailable">
              <span>{{ qaUnavailableText }}</span>
              <button
                v-if="qaPrep.unavailable_reason === 'qa_disabled'"
                type="button"
                class="btn btn-primary btn-sm"
                :disabled="qaEnabling"
                @click="enableVideoQA"
              >
                {{ qaEnabling ? '开启中…' : '开启影片问答' }}
              </button>
            </div>

            <template v-else>
              <div v-if="qaTurns.length > 0" class="qa-turns">
                <div v-for="turn in qaTurns" :key="turn.id" class="qa-turn">
                  <div class="qa-q">{{ turn.question }}</div>

                  <div v-if="turn.tool_steps?.length" class="qa-trace-row">
                    <span
                      v-for="(step, idx) in turn.tool_steps"
                      :key="idx"
                      class="qa-trace-chip"
                    >
                      {{ formatToolStep(step) }}
                    </span>
                  </div>

                  <div class="qa-a">{{ turn.answer }}</div>

                  <div v-if="turn.citations?.length" class="qa-cites-row">
                    <button
                      v-for="(cit, idx) in turn.citations"
                      :key="`${cit.ref_type}-${cit.ref_id}-${idx}`"
                      type="button"
                      class="qa-cite-pill"
                      @click="seekToMs(cit.start_ms)"
                    >
                      <Icon name="play" :size="10" />
                      <span class="tabular qa-cite-time">{{ formatTimestampMs(cit.start_ms) }}</span>
                      <span v-if="cit.label" class="qa-cite-label">{{ cit.label }}</span>
                    </button>
                  </div>
                </div>
              </div>

              <div v-if="qaError" class="error-banner qa-err">
                <span>{{ qaError }}</span>
              </div>

              <form class="qa-form" @submit.prevent="submitQA">
                <input
                  v-model="qaInput"
                  type="text"
                  class="qa-input"
                  placeholder="提问本片内容、台词或画面细节…"
                  :disabled="qaBusy"
                />
                <template v-if="qaBusy">
                  <span class="pulse-dot busy"></span>
                  <button
                    type="button"
                    class="btn btn-secondary btn-sm"
                    @click="cancelQA"
                  >
                    停止
                  </button>
                </template>
                <button
                  v-else
                  type="submit"
                  class="btn btn-primary btn-sm"
                  :disabled="!qaInput.trim()"
                >
                  发送
                </button>
              </form>
            </template>
          </section>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { api, mediaUrl } from '../api/client'
import {
  cuesToWebVTT,
  formatBytes,
  formatDuration,
  formatTimestampMs,
  resolutionBadge,
  videoDisplayTitle,
} from '../utils/format'
import Icon from './Icon.vue'

const props = defineProps({
  videoId: { type: Number, required: true },
})

const emit = defineEmits(['close', 'open-video', 'updated', 'trashed', 'toast'])

const videoEl = ref(null)
const loading = ref(true)
const loadError = ref('')
const video = ref(null)
const description = ref('')
const sourceVersion = ref('')
const aiTagCandidates = ref([])
const allTags = ref([])
const selectedTagToAdd = ref('')
const tagBusy = ref(false)
const trashArmed = ref(false)
const trashing = ref(false)

const subtitleVttUrl = ref('')
const subtitleCount = ref(0)
const subGenSupported = ref(false)
const subGenBusy = ref(false)
let subGenTimer = null

// Content analysis state
const analysis = ref(null)
const analysisJobs = ref([])
const selectedTier = ref('balanced')
const analysisBusy = ref(false)
const analysisError = ref('')
const timelineOpen = ref(false)

// Video QA state
const qaPrep = ref(null)
const qaTurns = ref([])
const qaSessionId = ref('')
const qaInput = ref('')
const qaBusy = ref(false)
const qaEnabling = ref(false)
const qaError = ref('')
let qaActiveRequestId = ''

let pollTimer = null
let lastProgressSentAt = 0
let restoredPosition = false
let autoPlayOnNextLoad = false

// Post-playback random recommendations state
const isEnded = ref(false)
const endingItems = ref([])
const endingLoading = ref(false)
const endingError = ref('')
let seenEndingIds = new Set()
let endingGen = 0

const tiers = [
  { value: 'economy', label: '省流' },
  { value: 'balanced', label: '均衡' },
  { value: 'detailed', label: '精细' },
]

const resBadge = computed(() => resolutionBadge(video.value?.width, video.value?.height))

const availableTags = computed(() => {
  const existing = new Set((video.value?.tags || []).map((t) => t.id))
  return allTags.value.filter((t) => !existing.has(t.id))
})

const activeJob = computed(() =>
  analysisJobs.value.find((j) => j.status === 'queued' || j.status === 'running') || null,
)
const isJobActive = computed(() => Boolean(activeJob.value))

const recoverableJob = computed(() => {
  if (activeJob.value) return null
  const latest = analysisJobs.value[0]
  if (!latest) return null
  if (latest.status === 'failed' || latest.status === 'interrupted') return latest
  return null
})

const jobProgressPercent = computed(() => {
  const job = activeJob.value
  if (!job || !job.total_windows) return 12
  return Math.min(98, Math.max(6, Math.round(((job.completed_windows || 0) / job.total_windows) * 100)))
})

const qaUnavailableText = computed(() => {
  const reason = qaPrep.value?.unavailable_reason
  if (reason === 'qa_disabled') return '影片问答未开启'
  if (reason === 'analysis_and_subtitle_missing') return '需先生成字幕或运行内容分析'
  if (reason === 'source_unavailable') return '原片暂不可访问'
  return '需先在设置中配置 AI 模型'
})

function formatToolStep(step) {
  const count = Number(step?.count) || 0
  switch (step?.tool) {
    case 'search_subtitles':
      return count > 0 ? `检索字幕 ${count} 条` : '检索字幕'
    case 'list_timeline_events':
      return count > 0 ? `时间线 ${count} 幕` : '时间线'
    case 'inspect_video_frames':
      return count > 0 ? `抽检画面 ${count} 帧` : '抽检画面'
    case 'get_video_overview':
      return '影片概览'
    default:
      return step?.summary || step?.tool || ''
  }
}

function makeRequestId() {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID()
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (ch) => {
    const r = (Math.random() * 16) | 0
    return (ch === 'x' ? r : (r & 0x3) | 0x8).toString(16)
  })
}

function tierLabel(tier) {
  return tiers.find((t) => t.value === tier)?.label || '均衡'
}

function phaseLabel(phase, status) {
  if (status === 'queued') return '排队等待分析…'
  const map = {
    planning: '规划采样窗口…',
    extracting: '提取关键画面…',
    mapping: '逐段理解剧情与画面…',
    zooming: '精看关键细节…',
    reducing: '汇总生成导览…',
    committing: '保存分析结果…',
  }
  return map[phase] || '正在分析影片内容…'
}

function facetLabel(key) {
  const map = {
    genre: '题材',
    setting: '场景',
    mood: '氛围',
    subject_traits: '特征',
    visual_style: '风格',
    content_highlight: '亮点',
  }
  return map[key] || key
}

function revokeSubtitleUrl() {
  if (subtitleVttUrl.value) {
    URL.revokeObjectURL(subtitleVttUrl.value)
    subtitleVttUrl.value = ''
  }
}

async function loadSubtitle() {
  revokeSubtitleUrl()
  subtitleCount.value = 0
  try {
    const [res, genSt] = await Promise.all([
      api.getVideoSubtitle(props.videoId).catch(() => null),
      api.getSubtitleGenStatus(props.videoId).catch(() => null),
    ])
    if (genSt) {
      subGenSupported.value = Boolean(genSt.supported)
      subGenBusy.value = genSt.queue_status === 'running' || genSt.queue_status === 'queued'
      if (subGenBusy.value) scheduleSubGenPoll()
    }
    if (res?.status === 'ready' && Array.isArray(res.cues) && res.cues.length > 0) {
      const vtt = cuesToWebVTT(res.cues)
      if (vtt) {
        subtitleVttUrl.value = URL.createObjectURL(new Blob([vtt], { type: 'text/vtt;charset=utf-8' }))
        subtitleCount.value = res.cues.length
      }
    }
  } catch {
    // subtitle optional
  }
}

function scheduleSubGenPoll() {
  if (subGenTimer) window.clearTimeout(subGenTimer)
  subGenTimer = window.setTimeout(async () => {
    try {
      const st = await api.getSubtitleGenStatus(props.videoId)
      const busy = st?.queue_status === 'running' || st?.queue_status === 'queued'
      subGenBusy.value = busy
      if (busy) {
        scheduleSubGenPoll()
      } else if (st?.has_subtitle) {
        await loadSubtitle()
        refreshVideoQA()
        emit('toast', { text: '字幕已生成并加载', type: 'success' })
      }
    } catch {
      subGenBusy.value = false
    }
  }, 2500)
}

async function triggerQuickSubtitle() {
  if (subGenBusy.value) return
  try {
    await api.triggerSubtitleGen(props.videoId, 'start', 'auto')
    subGenBusy.value = true
    emit('toast', { text: '已开始识别语音生成字幕', type: 'info' })
    scheduleSubGenPoll()
  } catch (err) {
    emit('toast', { text: err?.message || '生成字幕失败', type: 'error' })
  }
}

async function refreshContentAnalysis() {
  try {
    const res = await api.getContentAnalysis(props.videoId)
    analysis.value = res?.analysis || null
    analysisJobs.value = Array.isArray(res?.jobs) ? res.jobs : []
    if (analysis.value?.quality_tier) {
      selectedTier.value = analysis.value.quality_tier
    }
    if (!isJobActive.value) {
      refreshVideoQA()
    }
    schedulePoll()
  } catch {
    // keep existing state from detail
  }
}

function schedulePoll() {
  if (pollTimer) {
    window.clearTimeout(pollTimer)
    pollTimer = null
  }
  if (isJobActive.value) {
    pollTimer = window.setTimeout(refreshContentAnalysis, 2500)
  }
}

async function refreshVideoQA() {
  try {
    qaPrep.value = await api.getVideoQA(props.videoId)
  } catch {
    qaPrep.value = null
  }
}

async function enableVideoQA() {
  if (qaEnabling.value) return
  qaEnabling.value = true
  try {
    await api.updateSettings({ video_qa_enabled: true })
    await refreshVideoQA()
  } catch (err) {
    emit('toast', { text: err?.message || '开启失败', type: 'error' })
  } finally {
    qaEnabling.value = false
  }
}

function clearQA() {
  cancelQA()
  qaTurns.value = []
  qaSessionId.value = ''
  qaError.value = ''
}

function cancelQA() {
  if (!qaActiveRequestId) return
  const reqId = qaActiveRequestId
  qaActiveRequestId = ''
  qaBusy.value = false
  api.cancelVideoQA(props.videoId, reqId).catch(() => {})
}

async function submitQA() {
  const q = qaInput.value.trim()
  if (!q || qaBusy.value || !video.value) return
  qaInput.value = ''
  qaError.value = ''
  qaBusy.value = true
  const reqId = makeRequestId()
  qaActiveRequestId = reqId
  try {
    const payload = {
      question: q,
      request_id: reqId,
      auto_visual_inspect: true,
    }
    if (qaSessionId.value) {
      payload.session_id = qaSessionId.value
    }
    const ans = await api.askVideoQA(video.value.id, payload)
    if (qaActiveRequestId !== reqId) return
    qaSessionId.value = ans.session_id || qaSessionId.value
    qaTurns.value.push({
      id: ans.turn_id || reqId,
      question: q,
      answer: ans.answer || '',
      citations: Array.isArray(ans.citations) ? ans.citations : [],
      tool_steps: Array.isArray(ans.tool_steps) ? ans.tool_steps : [],
    })
  } catch (err) {
    if (qaActiveRequestId !== reqId) return
    if (err?.code === 'video_qa_session_expired') {
      qaSessionId.value = ''
    }
    qaError.value = err?.message || '问答请求失败'
  } finally {
    if (qaActiveRequestId === reqId) {
      qaActiveRequestId = ''
      qaBusy.value = false
    }
  }
}

async function loadAll() {
  loading.value = true
  loadError.value = ''
  restoredPosition = false
  isEnded.value = false
  endingItems.value = []
  endingError.value = ''
  endingLoading.value = false
  endingGen += 1
  seenEndingIds = new Set([Number(props.videoId)])
  trashArmed.value = false
  clearQA()
  qaPrep.value = null
  qaInput.value = ''
  try {
    const [detail, tagsRes] = await Promise.all([
      api.getVideoDetail(props.videoId),
      api.getTags().catch(() => ({ tags: [] })),
    ])
    video.value = detail.video
    description.value = detail.description || ''
    sourceVersion.value = detail.source_version || ''
    aiTagCandidates.value = Array.isArray(detail.ai_tag_candidates) ? detail.ai_tag_candidates : []
    analysis.value = detail.content_analysis || null
    allTags.value = Array.isArray(tagsRes?.tags) ? tagsRes.tags : []
    loadSubtitle()
    refreshContentAnalysis()
    refreshVideoQA()
  } catch (err) {
    loadError.value = err?.message || '无法加载影片详情'
  } finally {
    loading.value = false
  }
}

function onVideoLoaded() {
  const el = videoEl.value
  if (!el || restoredPosition || !video.value) return
  restoredPosition = true
  const pos = Number(video.value.watch_position) || 0
  if (pos > 3 && !video.value.watched && (!el.duration || pos < el.duration - 5)) {
    el.currentTime = pos
  }
  if (autoPlayOnNextLoad) {
    autoPlayOnNextLoad = false
    el.play?.().catch(() => {})
  }
}

function onVideoPlay() {
  const el = videoEl.value
  if (isEnded.value && el) {
    const dur = Number(el.duration) || 0
    if (dur > 0 && el.currentTime >= dur - 0.25) {
      el.currentTime = 0
    }
  }
  isEnded.value = false
}

function onVideoSeeking() {
  const el = videoEl.value
  if (!el || !isEnded.value) return
  const dur = Number(el.duration) || 0
  if (dur > 0 && el.currentTime < dur - 0.4) {
    isEnded.value = false
  }
}

function onVideoEnded() {
  isEnded.value = true
  flushProgress(true)
  loadEndingRecommendations(true)
}

function replayVideo() {
  const el = videoEl.value
  isEnded.value = false
  if (!el) return
  el.currentTime = 0
  el.play?.().catch(() => {})
}

function endingResBadge(v) {
  const b = resolutionBadge(v?.width, v?.height)
  return b === '8K' || b === '4K' || b === '2K' || b === '1080p' ? b : ''
}

async function loadEndingRecommendations(resetSeen = false) {
  const currentId = Number(video.value?.id || props.videoId)
  if (!currentId) return
  const gen = ++endingGen
  if (resetSeen) {
    seenEndingIds = new Set([currentId])
  } else {
    seenEndingIds.add(currentId)
  }
  endingLoading.value = true
  endingError.value = ''
  try {
    let res = await api.refreshTonight(Array.from(seenEndingIds), 3)
    if (gen !== endingGen) return
    let rows = Array.isArray(res?.items) ? res.items : []
    if (rows.length === 0 && seenEndingIds.size > 1) {
      seenEndingIds = new Set([currentId])
      res = await api.refreshTonight([currentId], 3)
      if (gen !== endingGen) return
      rows = Array.isArray(res?.items) ? res.items : []
    }
    const batch = new Set([currentId])
    const deduped = []
    for (const item of rows) {
      const vid = Number(item?.video?.id)
      if (!vid || batch.has(vid)) continue
      batch.add(vid)
      seenEndingIds.add(vid)
      deduped.push(item)
      if (deduped.length === 3) break
    }
    endingItems.value = deduped
  } catch (err) {
    if (gen === endingGen) {
      endingError.value = err?.message || '推荐暂时未能加载'
    }
  } finally {
    if (gen === endingGen) {
      endingLoading.value = false
    }
  }
}

function selectEndingVideo(nextId) {
  const id = Number(nextId)
  if (!id || id === Number(props.videoId)) return
  autoPlayOnNextLoad = true
  isEnded.value = false
  emit('open-video', id)
}

function onTimeUpdate() {
  const now = Date.now()
  if (now - lastProgressSentAt < 8000) return
  flushProgress(false)
}

async function flushProgress(completed) {
  const el = videoEl.value
  if (!el || !video.value) return
  const position = Number(el.currentTime) || 0
  const duration = Number(el.duration) || Number(video.value.duration) || 0
  if (!completed && position <= 0) return
  lastProgressSentAt = Date.now()
  try {
    const res = await api.reportProgress(video.value.id, {
      position: completed && duration > 0 ? duration : position,
      duration,
      completed: Boolean(completed),
      origin: 'web',
    })
    if (res?.video) {
      video.value = res.video
      emit('updated', res.video)
    }
  } catch {
    // non-blocking
  }
}

function seekToMs(ms) {
  const el = videoEl.value
  if (!el) return
  isEnded.value = false
  el.currentTime = Math.max(0, (Number(ms) || 0) / 1000)
  el.play?.().catch(() => {})
  el.scrollIntoView({ behavior: 'smooth', block: 'nearest' })
}

async function toggleFavorite() {
  if (!video.value) return
  try {
    const res = await api.patchVideo(video.value.id, { favorite: !video.value.favorite })
    if (res?.video) {
      video.value = res.video
      emit('updated', res.video)
    }
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

async function toggleWatched() {
  if (!video.value) return
  try {
    const res = await api.patchVideo(video.value.id, { watched: !video.value.watched })
    if (res?.video) {
      video.value = res.video
      emit('updated', res.video)
    }
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

async function setRating(stars) {
  if (!video.value) return
  const same = Math.round(video.value.rating || 0) === stars
  try {
    const payload = same ? { clear_rating: true } : { personal_rating: stars }
    const res = await api.patchVideo(video.value.id, payload)
    if (res?.video) {
      video.value = res.video
      emit('updated', res.video)
    }
  } catch (err) {
    emit('toast', { text: err?.message || '评分失败', type: 'error' })
  }
}

async function confirmTrash() {
  if (!video.value) return
  if (!trashArmed.value) {
    trashArmed.value = true
    return
  }
  trashing.value = true
  try {
    await api.trashVideo(video.value.id, false, sourceVersion.value)
    emit('toast', { text: '已移入废纸篓', type: 'success' })
    emit('trashed', video.value.id)
    emit('close')
  } catch (err) {
    emit('toast', { text: err?.message || '移入废纸篓失败', type: 'error' })
  } finally {
    trashing.value = false
    trashArmed.value = false
  }
}

async function addSelectedTag() {
  const tagId = Number(selectedTagToAdd.value)
  if (!tagId || !video.value) return
  selectedTagToAdd.value = ''
  try {
    const res = await api.addVideoTag(video.value.id, tagId)
    if (res?.video) {
      video.value = res.video
      emit('updated', res.video)
    }
  } catch (err) {
    emit('toast', { text: err?.message || '添加标签失败', type: 'error' })
  }
}

async function removeTag(tagId) {
  if (!video.value) return
  try {
    const res = await api.removeVideoTag(video.value.id, tagId)
    if (res?.video) {
      video.value = res.video
      emit('updated', res.video)
    }
  } catch (err) {
    emit('toast', { text: err?.message || '移除标签失败', type: 'error' })
  }
}

async function actAITag(action, candidateId = 0) {
  if (!video.value || tagBusy.value) return
  tagBusy.value = true
  try {
    const res = await api.actVideoAITags(video.value.id, action, candidateId)
    if (Array.isArray(res?.tags)) {
      video.value = { ...video.value, tags: res.tags }
      emit('updated', video.value)
    }
    aiTagCandidates.value = Array.isArray(res?.ai_tag_candidates) ? res.ai_tag_candidates : []
  } catch (err) {
    emit('toast', { text: err?.message || '标签处理失败', type: 'error' })
  } finally {
    tagBusy.value = false
  }
}

async function startAnalysis() {
  if (!video.value || analysisBusy.value) return
  analysisBusy.value = true
  analysisError.value = ''
  try {
    await api.startContentAnalysis(video.value.id, selectedTier.value)
    emit('toast', { text: '已启动内容分析', type: 'success' })
    await refreshContentAnalysis()
  } catch (err) {
    analysisError.value = err?.message || '启动内容分析失败'
  } finally {
    analysisBusy.value = false
  }
}

async function resumeAnalysis(allowPartial) {
  if (!video.value || !recoverableJob.value || analysisBusy.value) return
  analysisBusy.value = true
  analysisError.value = ''
  try {
    await api.resumeContentAnalysis(video.value.id, recoverableJob.value.id, allowPartial)
    await refreshContentAnalysis()
  } catch (err) {
    analysisError.value = err?.message || '续跑失败'
  } finally {
    analysisBusy.value = false
  }
}

async function cancelAnalysis() {
  if (!video.value || !activeJob.value || analysisBusy.value) return
  analysisBusy.value = true
  try {
    await api.cancelContentAnalysis(video.value.id, activeJob.value.id, Number(activeJob.value.revision || 0))
    await refreshContentAnalysis()
  } catch (err) {
    analysisError.value = err?.message || '取消失败'
  } finally {
    analysisBusy.value = false
  }
}

function onKeyDown(e) {
  if (e.key === 'Escape') emit('close')
}

watch(() => props.videoId, loadAll)

onMounted(() => {
  loadAll()
  window.addEventListener('keydown', onKeyDown)
})

onBeforeUnmount(() => {
  cancelQA()
  flushProgress(false)
  if (pollTimer) window.clearTimeout(pollTimer)
  if (subGenTimer) window.clearTimeout(subGenTimer)
  revokeSubtitleUrl()
  window.removeEventListener('keydown', onKeyDown)
})
</script>

<style scoped>
.theater-backdrop {
  position: fixed;
  inset: 0;
  background: rgba(5, 6, 9, 0.86);
  backdrop-filter: blur(18px);
  display: flex;
  justify-content: center;
  padding: 20px;
  z-index: 120;
}

.theater-shell {
  position: relative;
  width: 100%;
  max-width: 1120px;
  height: calc(100vh - 40px);
  background: #101219;
  border: 1px solid var(--border-strong);
  border-radius: 22px;
  box-shadow: var(--shadow-modal);
  overflow: hidden;
  display: flex;
  flex-direction: column;
}

.theater-close {
  position: absolute;
  top: 14px;
  right: 14px;
  width: 36px;
  height: 36px;
  border-radius: 999px;
  background: rgba(11, 12, 16, 0.72);
  border: 1px solid rgba(255, 255, 255, 0.14);
  color: var(--text-primary);
  display: grid;
  place-items: center;
  z-index: 10;
  backdrop-filter: blur(10px);
}

.theater-close:hover {
  background: rgba(255, 255, 255, 0.14);
}

.theater-loading {
  flex: 1;
  display: grid;
  place-items: center;
  color: var(--text-secondary);
  padding: 32px;
}

.theater-scroll {
  flex: 1;
  overflow-y: auto;
}

.player-stage {
  position: relative;
  background: #000;
  aspect-ratio: 16 / 9;
  max-height: 460px;
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
  border-bottom: 1px solid var(--border-hairline);
}

.ending-overlay {
  position: absolute;
  inset: 0 0 46px 0;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 18px 24px;
  background: linear-gradient(180deg, rgba(8, 10, 15, 0.78) 0%, rgba(8, 10, 15, 0.56) 100%);
  backdrop-filter: blur(10px);
  z-index: 4;
}

.ending-panel {
  width: 100%;
  max-width: 760px;
  padding: 18px 20px;
  border-radius: 18px;
  background: rgba(14, 16, 22, 0.88);
  border: 1px solid rgba(255, 255, 255, 0.14);
  box-shadow: 0 20px 48px rgba(0, 0, 0, 0.58);
  color: #f5f6fa;
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.ending-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}

.ending-title-wrap {
  display: flex;
  align-items: center;
  gap: 10px;
}

.ending-sparkle {
  color: #ff6b8a;
  flex-shrink: 0;
}

.ending-title {
  font-size: 16px;
  font-weight: 700;
  color: #ffffff;
  line-height: 1.25;
}

.ending-sub {
  font-size: 12px;
  color: rgba(255, 255, 255, 0.58);
  margin-top: 2px;
}

.ending-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.ending-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 32px;
  padding: 0 14px;
  border-radius: 999px;
  font-size: 12.5px;
  font-weight: 650;
  cursor: pointer;
  transition: opacity 0.14s ease, transform 0.14s ease;
}

.ending-btn:disabled {
  opacity: 0.5;
  cursor: default;
}

.ending-btn-ghost {
  background: rgba(255, 255, 255, 0.10);
  border: 1px solid rgba(255, 255, 255, 0.16);
  color: #f5f6fa;
}

.ending-btn-ghost:hover:not(:disabled) {
  background: rgba(255, 255, 255, 0.16);
}

.ending-btn-primary {
  background: #ffffff;
  border: 1px solid #ffffff;
  color: #0e1015;
}

.ending-btn-primary:hover {
  opacity: 0.92;
}

.ending-state {
  min-height: 110px;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  font-size: 13px;
  color: rgba(255, 255, 255, 0.68);
}

.ending-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 12px;
}

.ending-card {
  display: flex;
  flex-direction: column;
  gap: 6px;
  text-align: left;
  min-width: 0;
  color: #f5f6fa;
  cursor: pointer;
}

.ending-thumb-wrap {
  position: relative;
  width: 100%;
  aspect-ratio: 16 / 9;
  border-radius: 10px;
  overflow: hidden;
  background: rgba(255, 255, 255, 0.06);
  border: 1px solid rgba(255, 255, 255, 0.12);
  transition: border-color 0.15s ease, transform 0.15s ease;
}

.ending-card:hover .ending-thumb-wrap {
  border-color: rgba(255, 107, 138, 0.78);
  transform: translateY(-2px);
}

.ending-thumb {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.ending-res {
  position: absolute;
  top: 6px;
  left: 6px;
  padding: 2px 6px;
  border-radius: 4px;
  background: rgba(11, 12, 16, 0.76);
  border: 1px solid rgba(255, 107, 138, 0.45);
  color: #ff6b8a;
  font-size: 10.5px;
  font-weight: 700;
}

.ending-dur {
  position: absolute;
  right: 6px;
  bottom: 6px;
  padding: 2px 6px;
  border-radius: 4px;
  background: rgba(11, 12, 16, 0.78);
  color: rgba(255, 255, 255, 0.94);
  font-size: 10.5px;
  font-weight: 600;
}

.ending-play-pill {
  position: absolute;
  inset: 0;
  margin: auto;
  width: 34px;
  height: 34px;
  border-radius: 999px;
  background: #ffffff;
  color: #0e1015;
  display: grid;
  place-items: center;
  opacity: 0;
  transition: opacity 0.15s ease;
  box-shadow: 0 6px 16px rgba(0, 0, 0, 0.4);
}

.ending-card:hover .ending-play-pill {
  opacity: 1;
}

.ending-card-title {
  font-size: 12.5px;
  font-weight: 600;
  color: #ffffff;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.ending-card-reason {
  font-size: 11px;
  color: rgba(255, 255, 255, 0.58);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

@media (max-width: 680px) {
  .ending-grid {
    grid-template-columns: 1fr;
  }
}

.player-video {
  width: 100%;
  height: 100%;
  background: #000;
  outline: none;
}

.theater-body {
  padding: 26px 32px 42px;
  display: flex;
  flex-direction: column;
  gap: 26px;
}

.meta-header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 20px;
  flex-wrap: wrap;
}

.meta-main {
  flex: 1;
  min-width: 260px;
}

.detail-title {
  margin: 0;
  font-size: 23px;
  font-weight: 680;
  letter-spacing: -0.02em;
  line-height: 1.25;
}

.detail-sub {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-top: 8px;
  font-size: 13px;
  color: var(--text-secondary);
  flex-wrap: wrap;
}

.detail-desc {
  margin: 12px 0 0;
  color: var(--text-secondary);
  font-size: 13.5px;
  line-height: 1.65;
  max-width: 68ch;
}

.action-bar {
  display: flex;
  align-items: center;
  gap: 9px;
  flex-wrap: wrap;
}

.is-fav,
.is-watched {
  border-color: var(--amber-border);
  color: var(--amber-bright);
  background: var(--amber-soft);
}

.star-picker {
  display: inline-flex;
  align-items: center;
  height: 36px;
  padding: 0 8px;
  border-radius: 10px;
  background: var(--bg-surface);
  border: 1px solid var(--border-strong);
  gap: 2px;
}

.star-btn {
  padding: 3px;
  color: var(--text-muted);
  transition: color 0.14s ease, transform 0.14s ease;
}

.star-btn:hover,
.star-btn.active {
  color: var(--amber);
}

.star-btn:hover {
  transform: scale(1.12);
}

.detail-section {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.section-row {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.mini-label {
  font-size: 12px;
  font-weight: 600;
  color: var(--text-muted);
  text-transform: uppercase;
  letter-spacing: 0.06em;
}

.tag-list {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.chip-x {
  color: var(--text-muted);
  font-size: 14px;
  line-height: 1;
  padding: 0 2px;
}

.chip-x:hover {
  color: var(--text-primary);
}

.tag-select {
  height: 27px;
  font-size: 12px;
  padding: 0 10px;
  border-radius: 999px;
}

.pending-tags-box {
  padding: 14px 16px;
  border-radius: 14px;
  background: rgba(229, 169, 60, 0.06);
  border: 1px solid var(--amber-border);
}

.pending-tags-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 10px;
}

.pending-title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 13px;
  font-weight: 600;
  color: var(--amber-bright);
}

.pending-batch {
  display: flex;
  gap: 6px;
}

.candidate-list {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.candidate-pill {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  padding: 6px 10px;
  border-radius: 10px;
  background: var(--bg-elevated);
  border: 1px solid var(--border-strong);
  font-size: 12.5px;
}

.cand-name {
  font-weight: 600;
  color: var(--text-primary);
}

.cand-reason {
  color: var(--text-muted);
  max-width: 240px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cand-act {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  padding: 2px 7px;
  border-radius: 6px;
  font-size: 11.5px;
  font-weight: 600;
}

.cand-act.approve {
  background: var(--amber-soft);
  color: var(--amber-bright);
}

.cand-act.reject {
  color: var(--text-muted);
}

.cand-act.reject:hover {
  color: var(--text-primary);
}

/* 人文观影导览 */
.guide-section {
  padding: 22px 24px;
  border-radius: 18px;
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
}

.guide-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  flex-wrap: wrap;
  margin-bottom: 18px;
}

.guide-title-group {
  display: flex;
  align-items: center;
  gap: 9px;
}

.amber-icon {
  color: var(--amber);
}

.guide-heading {
  margin: 0;
  font-size: 16.5px;
  font-weight: 650;
}

.guide-controls {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.job-banner {
  padding: 14px 16px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--amber-border);
  margin-bottom: 16px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.job-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.job-status-line {
  display: flex;
  align-items: center;
  gap: 9px;
  font-size: 13px;
}

.job-win {
  color: var(--text-secondary);
  font-size: 12.5px;
}

.guide-err {
  margin-bottom: 16px;
}

.err-actions {
  display: flex;
  gap: 8px;
}

.guide-content {
  display: flex;
  flex-direction: column;
  gap: 18px;
}

.one-line-quote {
  margin: 0;
  padding: 12px 16px;
  border-left: 3px solid var(--amber);
  background: rgba(229, 169, 60, 0.06);
  border-radius: 0 12px 12px 0;
  font-size: 15px;
  font-weight: 560;
  color: var(--text-primary);
  line-height: 1.55;
}

.full-summary {
  margin: 0;
  font-size: 14px;
  line-height: 1.75;
  color: var(--text-secondary);
}

.sub-label {
  font-size: 12px;
  font-weight: 650;
  letter-spacing: 0.04em;
  color: var(--text-muted);
  margin-bottom: 10px;
}

.takeaways-list {
  margin: 0;
  padding-left: 18px;
  display: flex;
  flex-direction: column;
  gap: 6px;
  color: var(--text-primary);
  font-size: 13.5px;
}

.facets-row {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.facet-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 11px;
  border-radius: 999px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  font-size: 12.5px;
}

.facet-key {
  color: var(--amber);
  font-weight: 600;
}

.facet-val {
  color: var(--text-primary);
}

.highlights-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: 12px;
}

.hl-card {
  display: flex;
  flex-direction: column;
  text-align: left;
  border-radius: 12px;
  overflow: hidden;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  transition: transform 0.16s ease, border-color 0.16s ease;
}

.hl-card:hover {
  transform: translateY(-2px);
  border-color: var(--amber-border);
}

.hl-thumb-wrap {
  position: relative;
  aspect-ratio: 16 / 9;
  background: #0d0f15;
  overflow: hidden;
}

.hl-thumb {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.hl-time {
  position: absolute;
  right: 7px;
  bottom: 7px;
  padding: 2px 7px;
  border-radius: 5px;
  background: rgba(11, 12, 16, 0.82);
  color: var(--amber-bright);
  font-size: 11px;
  font-weight: 650;
}

.hl-info {
  padding: 10px 12px;
}

.hl-title {
  font-size: 13px;
  font-weight: 600;
  color: var(--text-primary);
}

.hl-reason {
  margin-top: 4px;
  font-size: 12px;
  color: var(--text-secondary);
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
}

.timeline-block {
  border-top: 1px solid var(--border-hairline);
  padding-top: 12px;
}

.timeline-toggle {
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 6px 2px;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--text-secondary);
}

.timeline-toggle:hover {
  color: var(--text-primary);
}

.timeline-list {
  margin-top: 10px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.timeline-row {
  display: flex;
  align-items: flex-start;
  gap: 12px;
  padding: 9px 11px;
  border-radius: 10px;
  text-align: left;
  background: rgba(255, 255, 255, 0.025);
  border: 1px solid transparent;
  transition: background 0.14s ease, border-color 0.14s ease;
}

.timeline-row:hover {
  background: rgba(255, 255, 255, 0.055);
  border-color: var(--amber-border);
}

.tl-time {
  font-family: var(--font-mono);
  font-size: 12px;
  color: var(--amber-bright);
  padding-top: 2px;
  min-width: 52px;
}

.tl-body {
  flex: 1;
}

.tl-title {
  font-size: 13px;
  font-weight: 600;
  color: var(--text-primary);
  display: flex;
  align-items: center;
  gap: 8px;
}

.tl-mood {
  font-size: 11px;
  font-weight: 500;
  color: var(--text-muted);
}

.tl-desc {
  margin-top: 3px;
  font-size: 12.5px;
  color: var(--text-secondary);
}

.guide-empty {
  padding: 20px 0 6px;
  color: var(--text-muted);
  font-size: 13px;
}

/* 影片问答 */
.qa-section {
  padding: 20px 22px;
  border-radius: 18px;
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.qa-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.qa-unavailable {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  font-size: 13px;
  color: var(--text-secondary);
}

.qa-turns {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.qa-turn {
  padding: 13px 15px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 9px;
}

.qa-q {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--text-primary);
}

.qa-trace-row {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.qa-trace-chip {
  display: inline-flex;
  align-items: center;
  padding: 2px 8px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.045);
  border: 1px solid var(--border-hairline);
  font-size: 11px;
  color: var(--text-secondary);
}

.qa-a {
  font-size: 13.5px;
  line-height: 1.65;
  color: var(--text-primary);
  white-space: pre-wrap;
}

.qa-cites-row {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.qa-cite-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border-radius: 999px;
  background: var(--amber-soft);
  border: 1px solid var(--amber-border);
  color: var(--amber-bright);
  font-size: 11.5px;
  transition: background 0.14s ease, transform 0.12s ease;
}

.qa-cite-pill:hover {
  background: rgba(229, 169, 60, 0.22);
  transform: translateY(-1px);
}

.qa-cite-time {
  font-family: var(--font-mono);
  font-weight: 650;
}

.qa-cite-label {
  color: var(--text-secondary);
  max-width: 180px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.qa-err {
  margin: 0;
}

.qa-form {
  display: flex;
  align-items: center;
  gap: 8px;
}

.qa-input {
  flex: 1;
  height: 36px;
  padding: 0 12px;
  border-radius: 10px;
  border: 1px solid var(--border-strong);
  background: var(--bg-surface);
  color: var(--text-primary);
  font-size: 13.5px;
  outline: none;
}

.qa-input:focus {
  border-color: var(--amber-border);
}

.qa-input::placeholder {
  color: var(--text-muted);
}
</style>
