<template>
  <div class="lossless-pane">
    <!-- Filter Card -->
    <section class="panel filter-card">
      <div class="filter-row">
        <span class="filter-label">目标目录</span>
        <div class="dir-controls">
          <select v-model="selectedDirectory" class="select dir-select tabular" @change="loadPreview">
            <option value="">全部图片目录</option>
            <option v-for="dir in directoryOptions" :key="dir.directory" :value="dir.directory">
              {{ dir.name || dir.directory }}（{{ dir.count }} 张 · {{ formatBytes(dir.total_bytes) }}）
            </option>
          </select>

          <label v-if="selectedDirectory" class="switch-label" @click="toggleIncludeSubdirs">
            <button
              type="button"
              class="switch"
              :class="{ on: includeSubdirs }"
              role="switch"
              :aria-checked="includeSubdirs"
            >
              <span class="switch-knob"></span>
            </button>
            <span>包含子目录</span>
          </label>
        </div>
      </div>

      <div class="filter-row">
        <span class="filter-label">体积门槛</span>
        <div class="pill-bar">
          <button
            v-for="th in sizeThresholds"
            :key="th.mb"
            type="button"
            class="pill tabular"
            :class="{ active: minSizeMB === th.mb }"
            @click="selectMinSize(th.mb)"
          >
            {{ th.label }}
          </button>
        </div>
      </div>
    </section>

    <!-- 3-Card Summary Metrics Grid -->
    <section class="metrics-grid">
      <div class="metric-card">
        <div class="metric-label">候选 JPG</div>
        <div class="metric-value tabular">{{ preview.candidate_count }} 张</div>
      </div>
      <div class="metric-card">
        <div class="metric-label">当前总占用</div>
        <div class="metric-value tabular">{{ formatBytes(preview.total_bytes) }}</div>
      </div>
      <div class="metric-card">
        <div class="metric-label">预计无损立省</div>
        <div class="metric-value emerald tabular">{{ savingsRangeText }}</div>
      </div>
    </section>

    <!-- Technical Note & Primary Action -->
    <section class="panel action-card">
      <p class="tech-note">
        经 cjxl 无损重打包并由 djxl 逐字节 SHA-256 还原校验，保留全部标签/收藏/评分/EXIF，原 JPG 移入系统废纸篓（随时可无损还原）。
      </p>

      <div v-if="!effectiveToolAvailable" class="error-banner">
        <span>{{ effectiveToolError || '未检测到 JPEG XL 无损工具链（cjxl / djxl）' }}</span>
      </div>

      <div class="action-row">
        <label class="switch-label" @click="allowPermanentDelete = !allowPermanentDelete">
          <button
            type="button"
            class="switch"
            :class="{ on: allowPermanentDelete }"
            role="switch"
            :aria-checked="allowPermanentDelete"
          >
            <span class="switch-knob"></span>
          </button>
          <span>外置盘不支持废纸篓时，校验通过后允许直接替换原图</span>
        </label>

        <button
          type="button"
          class="btn btn-primary"
          :disabled="!effectiveToolAvailable || preview.candidate_count === 0 || isJxlActive || starting"
          @click="startBatch(false, [])"
        >
          {{ isJxlActive ? '正在批量无损瘦身…' : '开始批量无损瘦身' }}
        </button>
      </div>
    </section>

    <!-- Live / Last Run Status Card -->
    <section v-if="hasRunState" class="panel status-card">
      <div class="status-head">
        <div class="status-head-left">
          <h3 class="status-title">{{ runTitleText }}</h3>
          <span class="status-badge" :class="isJxlActive ? 'amber' : jxl.cancelled ? '' : 'ok'">
            {{ runBadgeText }}
          </span>
        </div>

        <div class="status-head-right">
          <span class="saved-live tabular">已节省 {{ formatBytes(jxl.bytes_saved) }}</span>
          <button v-if="isJxlActive" type="button" class="btn btn-danger btn-sm" @click="cancelBatch">
            取消
          </button>
        </div>
      </div>

      <div class="progress-track">
        <div class="progress-fill" :style="{ width: progressPercent + '%' }"></div>
      </div>

      <div class="status-counters tabular">
        <div class="counter-left">
          <span class="counter-prog">{{ jxl.processed }} / {{ jxl.total }}</span>
          <span v-if="isJxlActive && jxl.current_name" class="current-file">{{ jxl.current_name }}</span>
        </div>
        <div class="counter-right">
          <span class="cnt-ok">成功 {{ jxl.succeeded }}</span>
          <span>跳过 {{ jxl.skipped }}</span>
          <span :class="{ 'cnt-err': jxl.failed > 0 }">失败 {{ jxl.failed }}</span>
          <span v-if="jxl.trash_unsupported_count > 0" class="cnt-warn">
            无废纸篓跳过 {{ jxl.trash_unsupported_count }}
          </span>
        </div>
      </div>

      <!-- 1-Click Corrupt JPEG Tail Byte Repair -->
      <div v-if="corruptJpegFailures.length > 0 && !isJxlActive" class="repair-banner">
        <span>检测到 {{ corruptJpegFailures.length }} 张 JPG 含有多余损坏尾字节，可无损清理后重试转码。</span>
        <button
          type="button"
          class="btn btn-primary btn-sm"
          :disabled="starting"
          @click="retryCorruptJpegs"
        >
          清理损坏尾字节并重试
        </button>
      </div>

      <div v-if="Array.isArray(jxl.failures) && jxl.failures.length > 0" class="failure-list">
        <div v-for="(f, idx) in jxl.failures.slice(0, 8)" :key="`${f.image_id}_${idx}`" class="failure-row">
          <span class="fail-name">{{ f.name || `#${f.image_id}` }}</span>
          <span class="fail-reason">{{ f.reason || f.code }}</span>
        </div>
        <div v-if="jxl.failures.length > 8" class="fail-more tabular">
          另有 {{ jxl.failures.length - 8 }} 条失败记录
        </div>
      </div>
    </section>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { api } from '../api/client'
import { formatBytes } from '../utils/format'

const emit = defineEmits(['toast'])

const sizeThresholds = [
  { label: '不限', mb: 0 },
  { label: '≥ 1 MB', mb: 1 },
  { label: '≥ 2 MB', mb: 2 },
  { label: '≥ 5 MB', mb: 5 },
  { label: '≥ 10 MB', mb: 10 },
]

function emptyPreview() {
  return {
    tool_available: true,
    tool_error: '',
    candidate_count: 0,
    total_bytes: 0,
    estimated_savings_min_bytes: 0,
    estimated_savings_max_bytes: 0,
    directories: [],
    sample_names: [],
  }
}

function emptyJxlStatus() {
  return {
    running: false,
    preparing: false,
    finished: false,
    cancelled: false,
    tool_available: true,
    tool_error: '',
    total: 0,
    processed: 0,
    succeeded: 0,
    skipped: 0,
    failed: 0,
    trash_unsupported_count: 0,
    bytes_before: 0,
    bytes_after: 0,
    bytes_saved: 0,
    current_name: '',
    failures: [],
  }
}

const preview = ref(emptyPreview())
const jxl = ref(emptyJxlStatus())
const directoryOptions = ref([])

const selectedDirectory = ref('')
const includeSubdirs = ref(true)
const minSizeMB = ref(0)
const allowPermanentDelete = ref(false)
const starting = ref(false)

let pollTimer = null

const isJxlActive = computed(() => Boolean(jxl.value.running || jxl.value.preparing))
const hasRunState = computed(() =>
  Boolean(jxl.value.running || jxl.value.preparing || jxl.value.finished || jxl.value.cancelled),
)

const effectiveToolAvailable = computed(
  () => preview.value.tool_available !== false && jxl.value.tool_available !== false,
)

const effectiveToolError = computed(() => preview.value.tool_error || jxl.value.tool_error || '')

const savingsRangeText = computed(() => {
  if (!preview.value.candidate_count || !(preview.value.estimated_savings_max_bytes > 0)) {
    return '0 B'
  }
  return `${formatBytes(preview.value.estimated_savings_min_bytes)} ~ ${formatBytes(preview.value.estimated_savings_max_bytes)}`
})

const progressPercent = computed(() => {
  const tot = Number(jxl.value.total) || 0
  const proc = Number(jxl.value.processed) || 0
  if (tot <= 0) return jxl.value.finished ? 100 : 6
  return Math.min(100, Math.max(2, Math.round((proc / tot) * 100)))
})

const corruptJpegFailures = computed(() =>
  Array.isArray(jxl.value.failures)
    ? jxl.value.failures.filter((f) => f && f.code === 'corrupt_jpeg')
    : [],
)

const runTitleText = computed(() => {
  if (jxl.value.preparing) return '正在准备无损瘦身队列'
  if (jxl.value.running) return '批量无损瘦身进行中'
  if (jxl.value.cancelled) return '批量无损瘦身已取消'
  return '最近一次无损瘦身结果'
})

const runBadgeText = computed(() => {
  if (jxl.value.preparing) return '准备中'
  if (jxl.value.running) return '运行中'
  if (jxl.value.cancelled) return '已取消'
  return '已完成'
})

function toggleIncludeSubdirs() {
  includeSubdirs.value = !includeSubdirs.value
  loadPreview()
}

function selectMinSize(mb) {
  if (minSizeMB.value === mb) return
  minSizeMB.value = mb
  loadPreview()
}

function syncPolling(wasActive) {
  const active = isJxlActive.value
  if (active && !pollTimer) {
    pollTimer = window.setInterval(() => {
      loadStatus()
    }, 1200)
  } else if (!active && pollTimer) {
    window.clearInterval(pollTimer)
    pollTimer = null
  }
  if (wasActive && !active) {
    loadPreview()
  }
}

async function loadPreview() {
  try {
    const res = await api.previewLossless({
      directory: selectedDirectory.value,
      min_size_mb: minSizeMB.value,
      image_ids: [],
      include_subdirs: includeSubdirs.value,
    })
    if (res) {
      preview.value = { ...emptyPreview(), ...res }
      const dirs = Array.isArray(res.directories) ? res.directories : []
      if (!selectedDirectory.value || directoryOptions.value.length === 0 || dirs.length >= directoryOptions.value.length) {
        directoryOptions.value = dirs
      }
    }
  } catch (err) {
    emit('toast', { text: err?.message || '预览无损瘦身候选失败', type: 'error' })
  }
}

async function loadStatus() {
  const wasActive = isJxlActive.value
  try {
    const res = await api.getLosslessStatus()
    if (res?.jxl) {
      jxl.value = { ...emptyJxlStatus(), ...res.jxl }
    }
  } catch {
    // ignore transient poll glitch
  } finally {
    syncPolling(wasActive)
  }
}

async function startBatch(repairCorruptJpeg = false, targetIds = []) {
  starting.value = true
  try {
    const res = await api.startLossless({
      directory: selectedDirectory.value,
      min_size_mb: minSizeMB.value,
      image_ids: targetIds,
      include_subdirs: includeSubdirs.value,
      allow_permanent_delete_when_trash_unavailable: allowPermanentDelete.value,
      effort: 7,
      repair_corrupt_jpeg: repairCorruptJpeg,
    })
    if (res?.jxl) {
      jxl.value = { ...emptyJxlStatus(), ...res.jxl }
    }
    syncPolling(false)
    emit('toast', {
      text: repairCorruptJpeg ? '已开始清理损坏尾字节并重试转码' : '已启动批量无损 JXL 瘦身',
      type: 'success',
    })
  } catch (err) {
    emit('toast', { text: err?.message || '启动无损瘦身失败', type: 'error' })
  } finally {
    starting.value = false
  }
}

function retryCorruptJpegs() {
  const ids = corruptJpegFailures.value.map((f) => Number(f.image_id)).filter((id) => id > 0)
  startBatch(true, ids)
}

async function cancelBatch() {
  try {
    await api.cancelLossless()
    emit('toast', { text: '已发送取消请求', type: 'success' })
    await loadStatus()
  } catch (err) {
    emit('toast', { text: err?.message || '取消失败', type: 'error' })
  }
}

async function reloadAll() {
  await Promise.all([loadPreview(), loadStatus()])
}

defineExpose({ refresh: reloadAll })

onMounted(reloadAll)
onBeforeUnmount(() => {
  if (pollTimer) {
    window.clearInterval(pollTimer)
    pollTimer = null
  }
})
</script>

<style scoped>
.lossless-pane {
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.filter-card {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.filter-row {
  display: flex;
  align-items: center;
  gap: 16px;
  flex-wrap: wrap;
}

.filter-label {
  width: 72px;
  font-size: 13px;
  font-weight: 600;
  color: var(--text-secondary);
  flex-shrink: 0;
}

.dir-controls {
  display: flex;
  align-items: center;
  gap: 14px;
  flex-wrap: wrap;
  flex: 1;
}

.dir-select {
  min-width: 260px;
  max-width: 480px;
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

.metrics-grid {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
  gap: 14px;
}

.metric-card {
  padding: 18px 20px;
  border-radius: var(--radius-lg);
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.metric-label {
  font-size: 12.5px;
  color: var(--text-secondary);
}

.metric-value {
  font-size: 22px;
  font-weight: 700;
  letter-spacing: -0.02em;
  color: var(--text-primary);
}

.metric-value.emerald {
  color: var(--success);
}

.action-card {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.tech-note {
  margin: 0;
  font-size: 13px;
  color: var(--text-secondary);
  line-height: 1.6;
}

.action-row {
  padding-top: 12px;
  border-top: 1px solid var(--border-hairline);
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  flex-wrap: wrap;
}

.status-card {
  display: flex;
  flex-direction: column;
  gap: 13px;
}

.status-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}

.status-head-left,
.status-head-right {
  display: flex;
  align-items: center;
  gap: 10px;
}

.status-title {
  margin: 0;
  font-size: 15px;
  font-weight: 650;
}

.saved-live {
  font-size: 13.5px;
  font-weight: 700;
  color: var(--success);
}

.status-counters {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  font-size: 12.5px;
  color: var(--text-secondary);
  flex-wrap: wrap;
}

.counter-left,
.counter-right {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.counter-prog {
  font-weight: 600;
  color: var(--text-primary);
}

.current-file {
  color: var(--text-muted);
  max-width: 340px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cnt-ok {
  color: var(--success);
  font-weight: 600;
}

.cnt-err {
  color: var(--danger);
  font-weight: 600;
}

.cnt-warn {
  color: var(--coral);
}

.repair-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 14px;
  border-radius: var(--radius-md);
  background: var(--bg-surface);
  border: 1px solid var(--amber-border);
  font-size: 12.5px;
  flex-wrap: wrap;
}

.failure-list {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding-top: 4px;
}

.failure-row {
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 12px;
}

.fail-name {
  color: var(--text-primary);
  font-weight: 550;
}

.fail-reason {
  color: var(--danger);
}

.fail-more {
  font-size: 11.5px;
  color: var(--text-muted);
}
</style>
