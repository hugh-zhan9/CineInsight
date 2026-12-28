<template>
  <div class="cleanup-pane">
    <!-- Top Control Bar -->
    <div class="cleanup-toolbar panel">
      <div class="toolbar-left">
        <div class="segmented">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: scope === 'video' }"
            @click="switchScope('video')"
          >
            视频
            <span v-if="countForScope('video') > 0" class="seg-count tabular">
              {{ countForScope('video') }}
            </span>
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: scope === 'image' }"
            @click="switchScope('image')"
          >
            照片
            <span v-if="countForScope('image') > 0" class="seg-count tabular">
              {{ countForScope('image') }}
            </span>
          </button>
        </div>

        <button
          type="button"
          class="btn btn-primary btn-sm"
          :disabled="activeStatus.running || starting || executing"
          @click="startAnalysis"
        >
          <Icon name="sparkles" :size="14" />
          {{ activeStatus.running ? '分析中…' : activeStatus.completed ? '重新分析重复项' : '分析重复项' }}
        </button>

        <span v-if="activeStatus.stale && !activeStatus.running" class="stale-hint">
          结果有更新，建议重扫
        </span>
      </div>

      <div class="toolbar-stats tabular">
        <span>共 {{ allResolvedGroups.length }} 组</span>
        <span class="dot">·</span>
        <span :class="{ 'emerald-text': checkedSummary.bytes > 0 }">
          已选可释放 {{ formatBytes(checkedSummary.bytes) }}
        </span>
      </div>
    </div>

    <!-- Running Progress Strip -->
    <div v-if="activeStatus.running" class="progress-panel panel">
      <div class="prog-main">
        <div class="prog-head">
          <span class="prog-msg">{{ progressMessage }}</span>
          <span v-if="activeStatus.progress?.total > 0" class="prog-nums tabular">
            {{ activeStatus.progress.current }} / {{ activeStatus.progress.total }}
          </span>
        </div>
        <div class="progress-track">
          <div class="progress-fill" :style="{ width: progressPercent + '%' }"></div>
        </div>
      </div>
      <button type="button" class="btn btn-danger btn-sm" @click="cancelAnalysis">取消</button>
    </div>

    <!-- Error Banner -->
    <div v-if="activeStatus.error" class="error-banner">
      <span>{{ activeStatus.error }}</span>
    </div>

    <!-- Stale Hash Notice Bar -->
    <div
      v-if="(activeStatus.stale_hash_count || 0) > 0 || (activeStatus.stale_frame_hash_count || 0) > 0"
      class="fingerprint-notice"
    >
      <div class="fp-text tabular">
        <Icon name="sparkles" :size="15" class="fp-icon" />
        <span>{{ missingFingerprintMessage }}</span>
      </div>
      <button
        type="button"
        class="btn btn-secondary btn-sm"
        :disabled="phashBusy"
        @click="triggerFingerprintBackfill"
      >
        {{ phashBusy ? '已触发…' : '补全指纹' }}
      </button>
    </div>

    <!-- Category Filter Pills -->
    <div v-if="availableCategories.length > 0" class="cat-bar">
      <div class="pill-bar">
        <button
          type="button"
          class="pill tabular"
          :class="{ active: categoryFilter === 'all' }"
          @click="categoryFilter = 'all'"
        >
          全部 {{ allResolvedGroups.length }}
        </button>
        <button
          v-for="cat in availableCategories"
          :key="cat.value"
          type="button"
          class="pill tabular"
          :class="{ active: categoryFilter === cat.value }"
          @click="categoryFilter = cat.value"
        >
          {{ cat.label }} {{ cat.count }}
        </button>
      </div>

      <button
        v-if="allVisibleCandidateCount > 0"
        type="button"
        class="btn btn-ghost btn-sm"
        @click="toggleSelectAllVisible(checkedSummary.count < allVisibleCandidateCount)"
      >
        {{ checkedSummary.count < allVisibleCandidateCount ? '全选当前视图' : '清空当前选择' }}
      </button>
    </div>

    <!-- Sticky Batch Execution Bar -->
    <div v-if="checkedSummary.count > 0" class="exec-bar">
      <label class="switch-label" @click="mergeMetadata = !mergeMetadata">
        <button
          type="button"
          class="switch"
          :class="{ on: mergeMetadata }"
          role="switch"
          :aria-checked="mergeMetadata"
        >
          <span class="switch-knob"></span>
        </button>
        <span>合并标签/收藏/进度到保留项</span>
      </label>

      <div class="exec-actions">
        <button
          type="button"
          class="btn btn-secondary btn-sm"
          :disabled="executing"
          @click="requestExecute(false)"
        >
          仅移除记录
        </button>
        <button
          type="button"
          class="btn btn-primary btn-sm tabular"
          :disabled="executing"
          @click="requestExecute(true)"
        >
          <Icon name="trash" :size="14" />
          移入废纸篓（{{ checkedSummary.count }} 项 · 释放 {{ formatBytes(checkedSummary.bytes) }}）
        </button>
      </div>
    </div>

    <!-- Empty States & Group Cards -->
    <div v-if="!activeStatus.completed && !activeStatus.running && allResolvedGroups.length === 0" class="empty-state">
      <strong>{{ scope === 'image' ? '尚未分析照片重复项' : '尚未分析视频重复与冗余项' }}</strong>
      <p class="empty-sub">
        {{
          scope === 'image'
            ? '精准识别 SHA-256 完全一致与视觉近似重复图片，自动推荐保留最优画质版本。'
            : '自动识别精确重复、近似重复、同源多版本、截取片段及极短/极低清冗余文件。'
        }}
      </p>
      <button type="button" class="btn btn-primary" :disabled="starting" @click="startAnalysis">
        分析重复项
      </button>
    </div>

    <div v-else-if="visibleGroups.length === 0 && !activeStatus.running" class="empty-state">
      <strong>{{ scope === 'image' ? '图库非常整洁，暂无重复照片' : '片库非常整洁，暂无重复或冗余视频' }}</strong>
    </div>

    <div v-else class="groups-list">
      <article v-for="item in visibleGroups" :key="item.group.group_key" class="group-card">
        <header class="group-head">
          <div class="group-head-left">
            <span class="tag-chip amber">{{ categoryLabel(item.group.category) }}</span>
            <span v-if="item.group.reason" class="group-reason">{{ item.group.reason }}</span>
          </div>
          <div class="group-head-right">
            <span v-if="item.estimatedSavings > 0" class="group-savings tabular">
              预计释放 {{ formatBytes(item.estimatedSavings) }}
            </span>
            <button
              v-if="item.group.dismiss_kind"
              type="button"
              class="btn btn-secondary btn-sm"
              @click="dismissGroup(item.group)"
            >
              忽略此组
            </button>
          </div>
        </header>

        <!-- Keeper Row -->
        <div v-if="item.keeper" class="member-row keeper-row">
          <span class="keeper-pill">建议保留</span>
          <img
            :src="memberThumbUrl(item.keeper)"
            :alt="memberTitle(item.keeper)"
            class="member-thumb"
            :class="{ square: scope === 'image', clickable: scope === 'video' }"
            loading="lazy"
            @click="scope === 'video' && $emit('open-video', item.keeper.id)"
          />
          <div class="member-info">
            <div class="member-top">
              <button
                v-if="scope === 'video'"
                type="button"
                class="member-title-btn"
                @click="$emit('open-video', item.keeper.id)"
              >
                {{ memberTitle(item.keeper) }}
              </button>
              <span v-else class="member-title">{{ memberTitle(item.keeper) }}</span>

              <span v-for="badge in item.keeper.curation_badges || []" :key="badge" class="curation-chip">
                {{ badge }}
              </span>
            </div>
            <div class="member-meta tabular">
              <span v-if="item.keeper.width > 0 && item.keeper.height > 0">
                {{ item.keeper.width }}×{{ item.keeper.height }}
              </span>
              <span v-if="item.keeper.duration > 0">{{ formatDuration(item.keeper.duration) }}</span>
              <span class="meta-strong">{{ formatBytes(item.keeper.size) }}</span>
              <span v-if="item.keeper.format">{{ String(item.keeper.format).toUpperCase() }}</span>
              <span v-if="item.keeper.folder_name" class="meta-folder">{{ item.keeper.folder_name }}</span>
            </div>
          </div>
        </div>

        <!-- Candidate Rows -->
        <div
          v-for="cand in item.candidates"
          :key="cand.id"
          class="member-row candidate-row"
        >
          <button
            type="button"
            class="check-circle"
            :class="{ checked: item.selectedSet.has(cand.id) }"
            :aria-pressed="item.selectedSet.has(cand.id)"
            @click="toggleCandidate(cand.id, item)"
          >
            <Icon v-if="item.selectedSet.has(cand.id)" name="check" :size="13" :stroke-width="2.6" />
          </button>

          <img
            :src="memberThumbUrl(cand)"
            :alt="memberTitle(cand)"
            class="member-thumb"
            :class="{ square: scope === 'image', clickable: scope === 'video' }"
            loading="lazy"
            @click="scope === 'video' && $emit('open-video', cand.id)"
          />

          <div class="member-info">
            <div class="member-top">
              <button
                v-if="scope === 'video'"
                type="button"
                class="member-title-btn"
                @click="$emit('open-video', cand.id)"
              >
                {{ memberTitle(cand) }}
              </button>
              <span v-else class="member-title">{{ memberTitle(cand) }}</span>

              <span v-for="badge in cand.curation_badges || []" :key="badge" class="curation-chip">
                {{ badge }}
              </span>
            </div>
            <div class="member-meta tabular">
              <span v-if="cand.width > 0 && cand.height > 0">{{ cand.width }}×{{ cand.height }}</span>
              <span v-if="cand.duration > 0">{{ formatDuration(cand.duration) }}</span>
              <span class="meta-strong">{{ formatBytes(cand.size) }}</span>
              <span v-if="cand.format">{{ String(cand.format).toUpperCase() }}</span>
              <span v-if="cand.folder_name" class="meta-folder">{{ cand.folder_name }}</span>
            </div>
          </div>

          <button
            v-if="item.keeper"
            type="button"
            class="btn btn-secondary btn-sm"
            @click="swapKeeper(cand.id, item)"
          >
            设为保留
          </button>
        </div>
      </article>
    </div>

    <!-- STARVEIL Confirmation Modal -->
    <div v-if="confirmModal !== null" class="modal-backdrop" @click.self="confirmModal = null">
      <div class="modal-card confirm-card">
        <h3 class="confirm-title">
          {{
            confirmModal.deleteFile
              ? `确认将已选的 ${checkedSummary.count} 项移入系统废纸篓？`
              : `确认从片库移除已选的 ${checkedSummary.count} 项记录？`
          }}
        </h3>
        <p class="confirm-desc">
          <template v-if="confirmModal.deleteFile">
            预计可释放 <strong class="emerald-text tabular">{{ formatBytes(checkedSummary.bytes) }}</strong> 空间，源文件将移入系统废纸篓。
          </template>
          <template v-else>
            仅移除析微影策数据库记录，磁盘上的源文件保持不动。
          </template>
          <br />
          <span>
            {{
              mergeMetadata
                ? '已开启元数据合并：有保留项的分组会先将标签、收藏与观看进度合并至保留项。'
                : '当前未开启标签与收藏元数据合并。'
            }}
          </span>
        </p>
        <div class="confirm-actions">
          <button type="button" class="btn btn-secondary btn-sm" @click="confirmModal = null">取消</button>
          <button
            type="button"
            class="btn btn-sm"
            :class="confirmModal.deleteFile ? 'btn-primary' : 'btn-secondary'"
            :disabled="executing"
            @click="runExecute(confirmModal.deleteFile)"
          >
            {{ confirmModal.deleteFile ? '确认移入废纸篓' : '确认移除记录' }}
          </button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import { formatBytes, formatDuration } from '../utils/format'
import Icon from './Icon.vue'

const emit = defineEmits(['open-video', 'toast'])

const CATEGORY_DEFS = [
  { value: 'exact', label: '精确重复' },
  { value: 'near', label: '近似重复' },
  { value: 'same_source', label: '同源版本' },
  { value: 'clip', label: '截取片段' },
  { value: 'short', label: '极短片段' },
  { value: 'low', label: '极低分辨率' },
]

function emptyScopeStatus() {
  return {
    running: false,
    completed: false,
    cancelled: false,
    stale: false,
    error: '',
    progress: { stage: '', message: '', current: 0, total: 0 },
    stale_hash_count: 0,
    stale_frame_hash_count: 0,
    skipped_unavailable: 0,
    total_groups: 0,
    total_savings_bytes: 0,
    groups: [],
  }
}

const scope = ref('video')
const videoStatus = ref(emptyScopeStatus())
const imageStatus = ref(emptyScopeStatus())
const categoryFilter = ref('all')
const mergeMetadata = ref(true)

const keeperOverrides = ref({})
const groupSelections = ref({})
const dismissedKeys = ref({})
const removedMemberIds = ref({ video: {}, image: {} })

const starting = ref(false)
const executing = ref(false)
const phashBusy = ref(false)
const confirmModal = ref(null)

let pollTimer = null

const activeStatus = computed(() => (scope.value === 'image' ? imageStatus.value : videoStatus.value))

function scopedKey(groupKey, targetScope = scope.value) {
  return `${targetScope}::${groupKey}`
}

function categoryLabel(cat) {
  return CATEGORY_DEFS.find((c) => c.value === cat)?.label || cat
}

function memberTitle(m) {
  return m?.title || m?.name || `#${m?.id || ''}`
}

function memberThumbUrl(m) {
  if (m?.thumb_path) return m.thumb_path
  return scope.value === 'image' ? mediaUrl.imageThumb(m.id) : mediaUrl.videoPoster(m.id, 'thumb')
}

function defaultSelectForGroup(group) {
  if (typeof group?.default_select_candidates === 'boolean') {
    return group.default_select_candidates
  }
  return !['clip', 'short', 'low'].includes(group?.category)
}

const allResolvedGroups = computed(() => {
  const targetScope = scope.value
  const deletedMap = removedMemberIds.value[targetScope] || {}
  const groups = Array.isArray(activeStatus.value?.groups) ? activeStatus.value.groups : []
  const list = []

  for (const group of groups) {
    const sKey = scopedKey(group.group_key, targetScope)
    if (dismissedKeys.value[sKey]) continue

    let keeper = null
    let candidates = []
    const origCands = Array.isArray(group.candidates) ? group.candidates : []

    if (!group.keeper) {
      candidates = origCands.filter((c) => !deletedMap[c.id])
      if (candidates.length === 0) continue
    } else {
      const members = []
      if (!deletedMap[group.keeper.id]) members.push(group.keeper)
      for (const c of origCands) {
        if (!deletedMap[c.id]) members.push(c)
      }
      if (members.length < 2) continue
      const overrideId = keeperOverrides.value[sKey]
      keeper = members.find((m) => m.id === overrideId) || members[0]
      candidates = members.filter((m) => m.id !== keeper.id)
    }

    const validIds = new Set(candidates.map((c) => c.id))
    const stored = groupSelections.value[sKey]
    const selectedArr = Array.isArray(stored)
      ? stored.filter((id) => validIds.has(id))
      : defaultSelectForGroup(group)
        ? candidates.map((c) => c.id)
        : []
    const selectedSet = new Set(selectedArr)

    const selectedBytes = candidates
      .filter((c) => selectedSet.has(c.id))
      .reduce((acc, c) => acc + (Number(c.size) || 0), 0)
    const candidateBytes = candidates.reduce((acc, c) => acc + (Number(c.size) || 0), 0)
    const estimatedSavings =
      selectedBytes > 0 ? selectedBytes : candidateBytes > 0 ? candidateBytes : Number(group.estimated_savings) || 0

    list.push({
      group,
      keeper,
      candidates,
      selectedSet,
      estimatedSavings,
    })
  }
  return list
})

const availableCategories = computed(() => {
  const counts = {}
  for (const item of allResolvedGroups.value) {
    counts[item.group.category] = (counts[item.group.category] || 0) + 1
  }
  return CATEGORY_DEFS.filter((c) => counts[c.value] > 0).map((c) => ({
    ...c,
    count: counts[c.value],
  }))
})

const visibleGroups = computed(() => {
  if (categoryFilter.value === 'all') return allResolvedGroups.value
  return allResolvedGroups.value.filter((g) => g.group.category === categoryFilter.value)
})

const allVisibleCandidateCount = computed(() =>
  visibleGroups.value.reduce((acc, item) => acc + item.candidates.length, 0),
)

const checkedSummary = computed(() => {
  const seen = new Set()
  let bytes = 0
  for (const item of visibleGroups.value) {
    for (const cand of item.candidates) {
      if (item.selectedSet.has(cand.id) && !seen.has(cand.id)) {
        seen.add(cand.id)
        bytes += Number(cand.size) || 0
      }
    }
  }
  return { count: seen.size, bytes }
})

const progressPercent = computed(() => {
  const cur = Number(activeStatus.value?.progress?.current) || 0
  const tot = Number(activeStatus.value?.progress?.total) || 0
  if (tot <= 0) return 8
  return Math.min(100, Math.max(4, Math.round((cur / tot) * 100)))
})

const progressMessage = computed(() => {
  const msg = String(activeStatus.value?.progress?.message || '').trim()
  if (msg) return msg
  const stage = activeStatus.value?.progress?.stage
  const stageMap = {
    scanning: '正在扫描媒体元数据…',
    hashing: '正在比对内容指纹…',
    clip: '正在比对截取片段序列…',
    grouping: '正在聚合重复与冗余分组…',
    done: '分析完成',
  }
  return stageMap[stage] || '正在分析重复与冗余项…'
})

const missingFingerprintMessage = computed(() => {
  const sh = Number(activeStatus.value?.stale_hash_count) || 0
  const sf = Number(activeStatus.value?.stale_frame_hash_count) || 0
  if (sh > 0 && sf > 0) {
    return `还有 ${sh} 项尚未建立近重复指纹（另 ${sf} 项待建片段帧指纹）`
  }
  return `还有 ${sh > 0 ? sh : sf} 项尚未建立近重复指纹`
})

function countForScope(targetScope) {
  if (targetScope === scope.value) return allResolvedGroups.value.length
  const st = targetScope === 'image' ? imageStatus.value : videoStatus.value
  const deletedMap = removedMemberIds.value[targetScope] || {}
  const groups = Array.isArray(st?.groups) ? st.groups : []
  let count = 0
  for (const g of groups) {
    const sKey = scopedKey(g.group_key, targetScope)
    if (dismissedKeys.value[sKey]) continue
    const cands = Array.isArray(g.candidates) ? g.candidates : []
    if (!g.keeper) {
      if (cands.some((c) => !deletedMap[c.id])) count++
    } else {
      const total = (deletedMap[g.keeper.id] ? 0 : 1) + cands.filter((c) => !deletedMap[c.id]).length
      if (total >= 2) count++
    }
  }
  return count
}

function ensureValidCategoryFilter() {
  if (
    categoryFilter.value !== 'all' &&
    !availableCategories.value.some((c) => c.value === categoryFilter.value)
  ) {
    categoryFilter.value = 'all'
  }
}

function switchScope(next) {
  if (scope.value === next) return
  scope.value = next
  ensureValidCategoryFilter()
}

function syncDefaults(targetScope, groups) {
  if (!Array.isArray(groups)) return
  const nextSel = { ...groupSelections.value }
  let changed = false
  for (const g of groups) {
    const sKey = scopedKey(g.group_key, targetScope)
    if (nextSel[sKey] === undefined) {
      const cands = Array.isArray(g.candidates) ? g.candidates : []
      nextSel[sKey] = defaultSelectForGroup(g) ? cands.map((c) => c.id) : []
      changed = true
    }
  }
  if (changed) groupSelections.value = nextSel
}

function resetLocalOverrides(targetScope) {
  const prefix = `${targetScope}::`
  const nextKeepers = {}
  for (const [k, v] of Object.entries(keeperOverrides.value)) {
    if (!k.startsWith(prefix)) nextKeepers[k] = v
  }
  keeperOverrides.value = nextKeepers

  const nextSels = {}
  for (const [k, v] of Object.entries(groupSelections.value)) {
    if (!k.startsWith(prefix)) nextSels[k] = v
  }
  groupSelections.value = nextSels

  const nextDismiss = {}
  for (const [k, v] of Object.entries(dismissedKeys.value)) {
    if (!k.startsWith(prefix)) nextDismiss[k] = v
  }
  dismissedKeys.value = nextDismiss

  removedMemberIds.value = { ...removedMemberIds.value, [targetScope]: {} }
}

function updatePolling() {
  const shouldPoll = Boolean(videoStatus.value?.running || imageStatus.value?.running)
  if (shouldPoll && !pollTimer) {
    pollTimer = window.setInterval(() => {
      loadStatus()
    }, 1200)
  } else if (!shouldPoll && pollTimer) {
    window.clearInterval(pollTimer)
    pollTimer = null
  }
}

function applyStatusPayload(res) {
  if (res?.video) {
    videoStatus.value = { ...emptyScopeStatus(), ...res.video }
    syncDefaults('video', res.video.groups)
  }
  if (res?.image) {
    imageStatus.value = { ...emptyScopeStatus(), ...res.image }
    syncDefaults('image', res.image.groups)
  }
  ensureValidCategoryFilter()
  updatePolling()
}

async function loadStatus() {
  try {
    const res = await api.getCleanupStatus()
    applyStatusPayload(res)
  } catch {
    // keep current state on transient poll glitch
  }
}

async function startAnalysis() {
  const targetScope = scope.value
  starting.value = true
  try {
    resetLocalOverrides(targetScope)
    const res = await api.startCleanup(targetScope)
    applyStatusPayload(res)
  } catch (err) {
    emit('toast', { text: err?.message || '启动重复项分析失败', type: 'error' })
  } finally {
    starting.value = false
  }
}

async function cancelAnalysis() {
  try {
    await api.cancelCleanup(scope.value)
    emit('toast', { text: '已取消重复项分析', type: 'success' })
    await loadStatus()
  } catch (err) {
    emit('toast', { text: err?.message || '取消失败', type: 'error' })
  }
}

async function triggerFingerprintBackfill() {
  const action = scope.value === 'image' ? 'image_phash' : 'phash'
  phashBusy.value = true
  try {
    await api.triggerTaskAction({ action })
    emit('toast', { text: '已启动近重复指纹补全任务', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '触发指纹补全失败', type: 'error' })
  } finally {
    phashBusy.value = false
  }
}

function toggleCandidate(candId, item) {
  const sKey = scopedKey(item.group.group_key)
  const next = new Set(item.selectedSet)
  if (next.has(candId)) next.delete(candId)
  else next.add(candId)
  groupSelections.value = { ...groupSelections.value, [sKey]: Array.from(next) }
}

function toggleSelectAllVisible(selectAll) {
  const next = { ...groupSelections.value }
  for (const item of visibleGroups.value) {
    const sKey = scopedKey(item.group.group_key)
    next[sKey] = selectAll ? item.candidates.map((c) => c.id) : []
  }
  groupSelections.value = next
}

function swapKeeper(newKeeperId, item) {
  if (!item.keeper || item.keeper.id === newKeeperId) return
  const oldKeeperId = item.keeper.id
  const sKey = scopedKey(item.group.group_key)
  const next = new Set(item.selectedSet)
  const wasSelected = next.has(newKeeperId)
  next.delete(newKeeperId)
  if (wasSelected || defaultSelectForGroup(item.group)) {
    next.add(oldKeeperId)
  }
  keeperOverrides.value = { ...keeperOverrides.value, [sKey]: newKeeperId }
  groupSelections.value = { ...groupSelections.value, [sKey]: Array.from(next) }
}

async function dismissGroup(group) {
  const targetScope = scope.value
  const cands = Array.isArray(group.candidates) ? group.candidates : []
  const allIds = group.keeper ? [group.keeper.id, ...cands.map((c) => c.id)] : cands.map((c) => c.id)
  const singleId = group.keeper ? 0 : cands[0]?.id || 0
  try {
    await api.dismissCleanup({
      dismiss_kind: group.dismiss_kind,
      ids: allIds,
      member_id: singleId,
      category: group.dismiss_category || '',
    })
    const sKey = scopedKey(group.group_key, targetScope)
    dismissedKeys.value = { ...dismissedKeys.value, [sKey]: true }
    ensureValidCategoryFilter()
    emit('toast', { text: '已忽略该分组，后续分析不再提示', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '忽略分组失败', type: 'error' })
  }
}

function requestExecute(deleteFile) {
  if (checkedSummary.value.count === 0) return
  confirmModal.value = { deleteFile }
}

async function runExecute(deleteFile) {
  const targetScope = scope.value
  const merges = []
  const deleteIds = []
  const seen = new Set()

  for (const item of visibleGroups.value) {
    const chosen = item.candidates.filter((c) => item.selectedSet.has(c.id))
    if (chosen.length === 0) continue
    const chosenIds = chosen.map((c) => c.id)
    for (const id of chosenIds) {
      if (!seen.has(id)) {
        seen.add(id)
        deleteIds.push(id)
      }
    }
    if (mergeMetadata.value && item.group.can_merge_metadata && item.keeper) {
      const skip = Boolean(item.group.skip_playback_and_subtitle_on_merge)
      merges.push({
        keeper_id: item.keeper.id,
        source_ids: chosenIds,
        skip_playback_state: skip,
        skip_subtitle: skip,
      })
    }
  }

  if (deleteIds.length === 0) {
    confirmModal.value = null
    return
  }

  executing.value = true
  try {
    const res = await api.executeCleanup({
      kind: targetScope,
      delete_file: deleteFile,
      merges,
      delete_ids: deleteIds,
    })
    confirmModal.value = null

    const unsupported = new Set(Array.isArray(res?.trash_unsupported_ids) ? res.trash_unsupported_ids : [])
    const removedList = Array.isArray(res?.removed_ids) ? res.removed_ids : []
    if (removedList.length > 0 || !res?.failed) {
      const nextMap = { ...(removedMemberIds.value[targetScope] || {}) }
      const toMark = removedList.length > 0 ? removedList : deleteIds.filter((id) => !unsupported.has(id))
      for (const id of toMark) {
        nextMap[id] = true
      }
      removedMemberIds.value = { ...removedMemberIds.value, [targetScope]: nextMap }
    }

    await loadStatus()
    ensureValidCategoryFilter()

    if (unsupported.size > 0) {
      emit('toast', {
        text: `已完成 ${res?.succeeded || 0} 项；${unsupported.size} 项所在磁盘不支持系统废纸篓未删除`,
        type: 'error',
      })
    } else if (res?.failed > 0) {
      emit('toast', {
        text: `已清理 ${res.succeeded || 0} 项，${res.failed} 项失败`,
        type: 'error',
      })
    } else {
      emit('toast', {
        text: deleteFile ? `已将 ${res?.succeeded || deleteIds.length} 项移入废纸篓` : `已移除 ${res?.succeeded || deleteIds.length} 项记录`,
        type: 'success',
      })
    }
  } catch (err) {
    emit('toast', { text: err?.message || '清理执行失败', type: 'error' })
  } finally {
    executing.value = false
  }
}

defineExpose({ refresh: loadStatus })

onMounted(loadStatus)
onBeforeUnmount(() => {
  if (pollTimer) {
    window.clearInterval(pollTimer)
    pollTimer = null
  }
})
</script>

<style scoped>
.cleanup-pane {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.cleanup-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  padding: 14px 18px;
  flex-wrap: wrap;
}

.toolbar-left {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.seg-count {
  margin-left: 4px;
  font-size: 11.5px;
  opacity: 0.85;
}

.stale-hint {
  font-size: 12px;
  color: var(--text-muted);
}

.toolbar-stats {
  display: flex;
  align-items: center;
  gap: 7px;
  font-size: 13px;
  font-weight: 550;
  color: var(--text-secondary);
}

.dot {
  color: var(--text-muted);
}

.emerald-text {
  color: var(--success);
  font-weight: 650;
}

.progress-panel {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding: 14px 18px;
}

.prog-main {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.prog-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  font-size: 12.5px;
}

.prog-msg {
  color: var(--text-primary);
  font-weight: 550;
}

.prog-nums {
  color: var(--text-secondary);
}

.fingerprint-notice {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 16px;
  border-radius: var(--radius-md);
  background: var(--bg-surface);
  border: 1px solid var(--border-strong);
}

.fp-text {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13px;
  color: var(--text-primary);
}

.fp-icon {
  color: var(--coral);
  flex-shrink: 0;
}

.cat-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}

.exec-bar {
  position: sticky;
  top: calc(var(--topnav-height) + 8px);
  z-index: 15;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  padding: 12px 18px;
  border-radius: var(--radius-md);
  background: var(--bg-elevated);
  border: 1px solid var(--amber-border);
  box-shadow: var(--shadow-card);
  flex-wrap: wrap;
}

.switch-label {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  font-size: 13px;
  font-weight: 550;
  color: var(--text-primary);
  cursor: pointer;
  user-select: none;
}

.exec-actions {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.empty-sub {
  margin: 8px auto 18px;
  max-width: 460px;
  font-size: 13px;
  color: var(--text-secondary);
}

.groups-list {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.group-card {
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-lg);
  overflow: hidden;
}

.group-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 16px;
  background: var(--bg-surface);
  border-bottom: 1px solid var(--border-hairline);
  flex-wrap: wrap;
}

.group-head-left,
.group-head-right {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.group-reason {
  font-size: 12.5px;
  color: var(--text-secondary);
}

.group-savings {
  font-size: 12.5px;
  font-weight: 650;
  color: var(--success);
}

.member-row {
  display: flex;
  align-items: center;
  gap: 13px;
  padding: 11px 16px;
  border-bottom: 1px solid var(--border-hairline);
}

.member-row:last-child {
  border-bottom: none;
}

.keeper-pill {
  display: inline-flex;
  align-items: center;
  padding: 3px 9px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 700;
  color: var(--success);
  background: var(--success-soft);
  border: 1px solid rgba(52, 211, 153, 0.34);
  flex-shrink: 0;
}

.check-circle {
  width: 20px;
  height: 20px;
  border-radius: 999px;
  border: 1.6px solid var(--border-strong);
  background: var(--bg-surface);
  display: grid;
  place-items: center;
  color: #ffffff;
  flex-shrink: 0;
  transition: all 0.14s ease;
}

.check-circle:hover {
  border-color: var(--coral);
}

.check-circle.checked {
  background: var(--coral);
  border-color: var(--coral);
}

.member-thumb {
  width: 80px;
  height: 46px;
  border-radius: 7px;
  object-fit: cover;
  background: var(--bg-surface-hover);
  border: 1px solid var(--border-hairline);
  flex-shrink: 0;
}

.member-thumb.square {
  width: 54px;
  height: 54px;
}

.member-thumb.clickable {
  cursor: pointer;
}

.member-info {
  flex: 1;
  min-width: 0;
}

.member-top {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.member-title,
.member-title-btn {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  max-width: 440px;
  text-align: left;
}

.member-title-btn:hover {
  color: var(--coral);
}

.curation-chip {
  padding: 1.5px 7px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 600;
  color: var(--text-secondary);
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.member-meta {
  margin-top: 4px;
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 12px;
  color: var(--text-muted);
  flex-wrap: wrap;
}

.meta-strong {
  color: var(--text-secondary);
  font-weight: 550;
}

.meta-folder {
  max-width: 240px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.confirm-card {
  max-width: 460px;
  padding: 24px;
  gap: 14px;
}

.confirm-title {
  margin: 0;
  font-size: 17px;
  font-weight: 700;
  color: var(--text-primary);
}

.confirm-desc {
  margin: 0;
  font-size: 13px;
  line-height: 1.6;
  color: var(--text-secondary);
}

.confirm-actions {
  display: flex;
  justify-content: flex-end;
  gap: 10px;
  margin-top: 6px;
}
</style>
