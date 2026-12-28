<template>
  <div class="inbox-view">
    <header class="page-header">
      <div class="head-left">
        <h1 class="page-title">整理台</h1>
        <nav class="pill-bar subtab-bar" aria-label="整理台功能分区">
          <button
            v-for="tab in subTabs"
            :key="tab.key"
            type="button"
            class="pill"
            :class="{ active: activeTab === tab.key }"
            @click="activeTab = tab.key"
          >
            <span>{{ tab.label }}</span>
            <span v-if="tab.badge > 0" class="tab-badge tabular">{{ tab.badge }}</span>
          </button>
        </nav>
      </div>

      <button type="button" class="btn btn-secondary btn-sm" :disabled="refreshing" @click="refreshActiveAndSummary">
        <Icon name="refresh" :size="14" />
        刷新状态
      </button>
    </header>

    <!-- Tab 1: AI 标签待审 (Video + Photo) -->
    <section v-if="activeTab === 'ai_tags'" class="panel">
      <div class="ai-action-bar">
        <div class="ai-bar-left">
          <div class="segmented">
            <button
              type="button"
              class="seg-btn tabular"
              :class="{ active: aiTagScope === 'video' }"
              @click="aiTagScope = 'video'"
            >
              视频 ({{ videoPendingTotal }})
            </button>
            <button
              type="button"
              class="seg-btn tabular"
              :class="{ active: aiTagScope === 'image' }"
              @click="aiTagScope = 'image'"
            >
              照片 ({{ imagePendingTotal }})
            </button>
          </div>

          <template v-if="activeTagList.length > 0">
            <button type="button" class="btn btn-secondary btn-sm" @click="toggleSelectAllTags">
              {{ activeSelectedSet.size === activeTagList.length ? '取消全选' : '全选当前' }}
            </button>
            <button
              type="button"
              class="btn btn-primary btn-sm tabular"
              :disabled="inboxBusy"
              @click="actBatch('approve_batch')"
            >
              {{
                activeSelectedSet.size > 0
                  ? `采纳所选 (${activeSelectedSet.size})`
                  : `全部采纳 (${activeTagList.length})`
              }}
            </button>
            <button
              type="button"
              class="btn btn-ghost btn-sm tabular"
              :disabled="inboxBusy"
              @click="actBatch('reject_batch')"
            >
              {{ activeSelectedSet.size > 0 ? '忽略所选' : '全部忽略' }}
            </button>
          </template>
        </div>

        <span class="section-count tabular">共 {{ activeScopePendingTotal }} 条待审</span>
      </div>

      <div v-if="activeTagList.length === 0" class="mini-empty">
        {{ aiTagScope === 'image' ? '暂无待确认的照片 AI 标签建议' : '暂无待确认的视频 AI 标签建议' }}
      </div>

      <div v-else-if="aiTagScope === 'video'" class="inbox-list">
        <div v-for="item in pendingVideoTags" :key="item.id" class="inbox-row">
          <button
            type="button"
            class="check-circle"
            :class="{ checked: activeSelectedSet.has(item.id) }"
            @click="toggleTagSelection(item.id)"
          >
            <Icon v-if="activeSelectedSet.has(item.id)" name="check" :size="13" :stroke-width="2.6" />
          </button>

          <img
            :src="item.thumb_path || mediaUrl.videoPoster(item.video_id, 'thumb')"
            :alt="item.video_title || ''"
            class="inbox-thumb"
            @click="item.video_id && $emit('open-video', item.video_id)"
          />

          <div class="inbox-info">
            <div class="inbox-top">
              <span class="tag-chip amber">{{ videoCandidateLabel(item) }}</span>
              <span class="tag-state-pill">{{ item.matched_tag_id ? '已有标签' : '新标签' }}</span>
              <span v-if="item.confidence" class="conf-badge">{{ item.confidence }}</span>
              <button
                v-if="item.video_id"
                type="button"
                class="inbox-video-link"
                @click="$emit('open-video', item.video_id)"
              >
                {{ item.video_title || `影片 #${item.video_id}` }}
              </button>
            </div>
            <div v-if="item.reasoning" class="inbox-reason">{{ item.reasoning }}</div>
          </div>

          <div class="inbox-acts">
            <button
              type="button"
              class="btn btn-primary btn-sm"
              :disabled="inboxBusy"
              @click="actSingle('video', 'approve', item.id)"
            >
              采纳
            </button>
            <button
              type="button"
              class="btn btn-ghost btn-sm"
              :disabled="inboxBusy"
              @click="actSingle('video', 'reject', item.id)"
            >
              忽略
            </button>
          </div>
        </div>
      </div>

      <div v-else class="inbox-list">
        <div v-for="item in pendingImageTags" :key="item.id" class="inbox-row">
          <button
            type="button"
            class="check-circle"
            :class="{ checked: activeSelectedSet.has(item.id) }"
            @click="toggleTagSelection(item.id)"
          >
            <Icon v-if="activeSelectedSet.has(item.id)" name="check" :size="13" :stroke-width="2.6" />
          </button>

          <img
            :src="item.thumb_path || mediaUrl.imageThumb(item.image_id)"
            :alt="item.image_name || ''"
            class="inbox-thumb square"
            loading="lazy"
          />

          <div class="inbox-info">
            <div class="inbox-top">
              <span class="tag-chip amber">{{ item.suggested_name || item.normalized_name }}</span>
              <span class="tag-state-pill">{{ item.matched_tag_id ? '已有标签' : '新标签' }}</span>
              <span v-if="item.confidence" class="conf-badge">{{ item.confidence }}</span>
              <span v-if="item.image_name" class="inbox-image-name">{{ item.image_name }}</span>
            </div>
            <div v-if="item.reasoning" class="inbox-reason">{{ item.reasoning }}</div>
          </div>

          <div class="inbox-acts">
            <button
              type="button"
              class="btn btn-primary btn-sm"
              :disabled="inboxBusy"
              @click="actSingle('image', 'approve', item.id)"
            >
              采纳
            </button>
            <button
              type="button"
              class="btn btn-ghost btn-sm"
              :disabled="inboxBusy"
              @click="actSingle('image', 'reject', item.id)"
            >
              忽略
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- Tab 2: 重复清理 -->
    <CleanupStudioPane
      v-else-if="activeTab === 'cleanup'"
      ref="cleanupRef"
      @open-video="$emit('open-video', $event)"
      @toast="$emit('toast', $event)"
    />

    <!-- Tab 3: 无损瘦身 -->
    <LosslessStudioPane
      v-else-if="activeTab === 'lossless'"
      ref="losslessRef"
      @toast="$emit('toast', $event)"
    />

    <!-- Tab 4: 后台任务 -->
    <section v-else-if="activeTab === 'tasks'" class="panel">
      <div class="tasks-quick-block">
        <div class="section-header">
          <h2 class="section-title">快捷执行</h2>
        </div>
        <div class="quick-actions">
          <button
            v-for="qa in quickActions"
            :key="qa.action"
            type="button"
            class="btn btn-secondary btn-sm"
            :disabled="actionBusy === qa.action"
            @click="triggerAction(qa.action, qa.label)"
          >
            {{ actionBusy === qa.action ? '触发中…' : qa.label }}
          </button>
        </div>
      </div>

      <div class="tasks-status-block">
        <div class="section-header">
          <h2 class="section-title">
            任务状态
            <span v-if="runningTasks.length > 0" class="status-badge amber tabular">
              {{ runningTasks.length }} 运行中
            </span>
          </h2>
        </div>

        <div v-if="taskItems.length === 0" class="mini-empty">当前没有正在运行的后台任务</div>
        <div v-else class="task-grid">
          <div v-for="task in taskItems" :key="task.key" class="task-card">
            <div class="task-top">
              <span class="task-name">{{ taskLabel(task.key) }}</span>
              <span class="status-badge" :class="taskStateClass(task.state)">{{ taskStateLabel(task.state) }}</span>
            </div>

            <div v-if="task.progress && task.progress.total > 0" class="task-prog">
              <div class="progress-track">
                <div
                  class="progress-fill"
                  :style="{ width: Math.min(100, Math.round((task.progress.done / task.progress.total) * 100)) + '%' }"
                ></div>
              </div>
              <span class="tabular task-nums">{{ task.progress.done }} / {{ task.progress.total }}</span>
            </div>

            <div v-else-if="task.last_run" class="task-last tabular">
              <template v-if="task.last_run.nothing_to_do">已是最新</template>
              <template v-else>
                完成 {{ task.last_run.succeeded || 0 }}
                <template v-if="task.last_run.failed"> · 失败 {{ task.last_run.failed }}</template>
              </template>
            </div>

            <div v-if="task.state === 'running'" class="task-foot">
              <button type="button" class="btn btn-ghost btn-sm" @click="cancelTask(task.key)">取消</button>
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- Tab 5: 废纸篓 -->
    <section v-else-if="activeTab === 'trash'" class="panel">
      <div class="section-header">
        <div class="trash-controls">
          <div class="segmented">
            <button
              type="button"
              class="seg-btn"
              :class="{ active: trashKind === 'video' }"
              @click="switchTrashKind('video')"
            >
              视频
            </button>
            <button
              type="button"
              class="seg-btn"
              :class="{ active: trashKind === 'image' }"
              @click="switchTrashKind('image')"
            >
              照片
            </button>
          </div>
          <span class="section-count tabular">{{ trashItems.length }} 项可恢复</span>
        </div>

        <button
          v-if="trashItems.length > 0"
          type="button"
          class="btn btn-secondary btn-sm"
          :disabled="trashBusy"
          @click="restoreAllTrash"
        >
          全部恢复
        </button>
      </div>

      <div v-if="trashItems.length === 0" class="mini-empty">废纸篓为空</div>
      <div v-else class="trash-list">
        <div v-for="entry in trashItems" :key="entry.id" class="trash-row">
          <div class="trash-meta">
            <div class="trash-name">{{ entry.name || entry.title || `#${entry.id}` }}</div>
            <div class="trash-sub tabular">
              <span>{{ formatBytes(entry.file_size || entry.size) }}</span>
              <span v-if="entry.created_at || entry.deleted_at">
                {{ formatDateTime(entry.created_at || entry.deleted_at) }}
              </span>
            </div>
          </div>
          <button
            type="button"
            class="btn btn-secondary btn-sm"
            :disabled="trashBusy"
            @click="restoreTrash([entry.id])"
          >
            恢复
          </button>
        </div>
      </div>
    </section>
  </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import { formatBytes, formatDateTime } from '../utils/format'
import CleanupStudioPane from '../components/CleanupStudioPane.vue'
import Icon from '../components/Icon.vue'
import LosslessStudioPane from '../components/LosslessStudioPane.vue'

const emit = defineEmits(['open-video', 'toast'])

const activeTab = ref('ai_tags')
const refreshing = ref(false)
const actionBusy = ref('')
const inboxBusy = ref(false)
const trashBusy = ref(false)

const aiTagScope = ref('video')
const pendingVideoTags = ref([])
const pendingImageTags = ref([])
const videoPendingTotal = ref(0)
const imagePendingTotal = ref(0)
const pendingTotal = ref(0)
const selectedVideoIds = ref([])
const selectedImageIds = ref([])
let didAutoSelectTagScope = false

const taskItems = ref([])
const trashKind = ref('video')
const trashItems = ref([])

const cleanupRef = ref(null)
const losslessRef = ref(null)

const quickActions = [
  { action: 'scan_videos', label: '扫描视频' },
  { action: 'scan_images', label: '扫描照片' },
  { action: 'ai_tagging', label: 'AI 视频打标' },
  { action: 'image_ai_tagging', label: 'AI 图片打标' },
  { action: 'phash', label: '视频近重复指纹' },
  { action: 'image_phash', label: '照片近重复指纹' },
  { action: 'face_analysis', label: '人脸识别' },
  { action: 'scene_index', label: '画面索引' },
  { action: 'technical_backfill', label: '补全元数据' },
]

const runningTasks = computed(() => taskItems.value.filter((t) => t.state === 'running' || t.state === 'queued'))

const subTabs = computed(() => [
  { key: 'ai_tags', label: 'AI 标签待审', badge: pendingTotal.value },
  { key: 'cleanup', label: '重复清理', badge: 0 },
  { key: 'lossless', label: '无损瘦身', badge: 0 },
  { key: 'tasks', label: '后台任务', badge: runningTasks.value.length },
  { key: 'trash', label: '废纸篓', badge: trashItems.value.length },
])

const activeTagList = computed(() =>
  aiTagScope.value === 'image' ? pendingImageTags.value : pendingVideoTags.value,
)

const activeSelectedSet = computed(
  () => new Set(aiTagScope.value === 'image' ? selectedImageIds.value : selectedVideoIds.value),
)

const activeScopePendingTotal = computed(() =>
  aiTagScope.value === 'image' ? imagePendingTotal.value : videoPendingTotal.value,
)

function videoCandidateLabel(item) {
  const ns = String(item?.suggested_namespace || '').trim()
  const name = String(item?.suggested_name || '').trim()
  return ns ? `${ns} · ${name}` : name
}

function taskLabel(key) {
  const map = {
    scan_videos: '视频扫描',
    scan_images: '照片扫描',
    technical: '媒体信息补全',
    technical_backfill: '媒体信息补全',
    phash: '视频近重复指纹',
    image_phash: '照片近重复指纹',
    local_metadata: '本地元数据同步',
    semantic: '语义向量索引',
    content_analysis: '内容分析 / AI 打标',
    ai_tagging: 'AI 视频打标',
    image_ai_tagging: 'AI 图片打标',
    image_jxl: '照片无损 JXL 瘦身',
    cleanup: '视频重复分析',
    image_cleanup: '照片重复分析',
    face: '人脸识别分析',
    face_analysis: '人脸识别分析',
    scene_index: '画面检索索引',
    subtitle: '字幕任务',
    enhancement: '视频增强',
  }
  return map[key] || key
}

function taskStateLabel(state) {
  const map = {
    running: '运行中',
    queued: '排队中',
    waiting_idle: '等待空闲',
    idle: '就绪',
    done: '已完成',
    failed: '失败',
  }
  return map[state] || state || '就绪'
}

function taskStateClass(state) {
  if (state === 'running' || state === 'queued') return 'amber'
  if (state === 'failed') return 'err'
  if (state === 'done') return 'ok'
  return ''
}

async function loadTasks() {
  try {
    const res = await api.getTasks()
    const items = res?.snapshot?.items || res?.tasks || res?.items
    taskItems.value = Array.isArray(items)
      ? items.filter((i) => i.state === 'running' || i.state === 'queued' || i.last_run)
      : []
  } catch {
    taskItems.value = []
  }
}

async function loadInbox() {
  try {
    const res = await api.getInbox()
    const vList = Array.isArray(res?.pending_ai_tags) ? res.pending_ai_tags : []
    const iList = Array.isArray(res?.pending_image_ai_tags) ? res.pending_image_ai_tags : []
    pendingVideoTags.value = vList
    pendingImageTags.value = iList
    videoPendingTotal.value =
      typeof res?.video_pending_total === 'number' ? res.video_pending_total : vList.length
    imagePendingTotal.value =
      typeof res?.image_pending_total === 'number' ? res.image_pending_total : iList.length
    pendingTotal.value =
      typeof res?.pending_total === 'number'
        ? res.pending_total
        : videoPendingTotal.value + imagePendingTotal.value

    const vSet = new Set(vList.map((i) => i.id))
    const iSet = new Set(iList.map((i) => i.id))
    selectedVideoIds.value = selectedVideoIds.value.filter((id) => vSet.has(id))
    selectedImageIds.value = selectedImageIds.value.filter((id) => iSet.has(id))

    if (!didAutoSelectTagScope) {
      didAutoSelectTagScope = true
      if (vList.length === 0 && iList.length > 0) {
        aiTagScope.value = 'image'
      }
    }
  } catch {
    pendingVideoTags.value = []
    pendingImageTags.value = []
    videoPendingTotal.value = 0
    imagePendingTotal.value = 0
    pendingTotal.value = 0
  }
}

async function loadTrash() {
  try {
    const res = await api.getTrash(trashKind.value)
    trashItems.value = Array.isArray(res?.items) ? res.items : []
  } catch {
    trashItems.value = []
  }
}

async function loadAll() {
  refreshing.value = true
  await Promise.all([loadTasks(), loadInbox(), loadTrash()])
  refreshing.value = false
}

async function refreshActiveAndSummary() {
  refreshing.value = true
  await Promise.all([
    loadTasks(),
    loadInbox(),
    loadTrash(),
    Promise.resolve(cleanupRef.value?.refresh?.()),
    Promise.resolve(losslessRef.value?.refresh?.()),
  ])
  refreshing.value = false
}

function toggleTagSelection(id) {
  if (aiTagScope.value === 'image') {
    const set = new Set(selectedImageIds.value)
    if (set.has(id)) set.delete(id)
    else set.add(id)
    selectedImageIds.value = Array.from(set)
  } else {
    const set = new Set(selectedVideoIds.value)
    if (set.has(id)) set.delete(id)
    else set.add(id)
    selectedVideoIds.value = Array.from(set)
  }
}

function toggleSelectAllTags() {
  const list = activeTagList.value
  if (aiTagScope.value === 'image') {
    selectedImageIds.value =
      selectedImageIds.value.length === list.length ? [] : list.map((i) => i.id)
  } else {
    selectedVideoIds.value =
      selectedVideoIds.value.length === list.length ? [] : list.map((i) => i.id)
  }
}

async function triggerAction(action, label) {
  actionBusy.value = action
  try {
    await api.triggerTaskAction({ action })
    emit('toast', { text: `已启动：${label}`, type: 'success' })
    await loadTasks()
  } catch (err) {
    emit('toast', { text: err?.message || `启动${label}失败`, type: 'error' })
  } finally {
    actionBusy.value = ''
  }
}

async function cancelTask(taskKey) {
  try {
    await api.triggerTaskAction({ action: 'cancel', task_key: taskKey })
    emit('toast', { text: '已发送取消请求', type: 'success' })
    await loadTasks()
  } catch (err) {
    emit('toast', { text: err?.message || '取消失败', type: 'error' })
  }
}

async function actSingle(kind, action, candidateId) {
  inboxBusy.value = true
  try {
    await api.actInboxAITags({ kind, action, candidate_id: candidateId })
    await loadInbox()
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  } finally {
    inboxBusy.value = false
  }
}

async function actBatch(action) {
  const kind = aiTagScope.value
  const sel = kind === 'image' ? selectedImageIds.value : selectedVideoIds.value
  const ids = sel.length > 0 ? sel : activeTagList.value.map((i) => i.id)
  if (ids.length === 0) return

  inboxBusy.value = true
  try {
    await api.actInboxAITags({ kind, action, candidate_ids: ids })
    if (kind === 'image') selectedImageIds.value = []
    else selectedVideoIds.value = []
    emit('toast', {
      text: action === 'approve_batch' ? `已批量采纳 ${ids.length} 个标签` : `已批量忽略 ${ids.length} 个标签`,
      type: 'success',
    })
    await loadInbox()
  } catch (err) {
    emit('toast', { text: err?.message || '批量操作失败', type: 'error' })
  } finally {
    inboxBusy.value = false
  }
}

function switchTrashKind(kind) {
  trashKind.value = kind
  loadTrash()
}

async function restoreTrash(ids) {
  if (!ids.length) return
  trashBusy.value = true
  try {
    await api.restoreTrash(trashKind.value, ids)
    emit('toast', { text: `已恢复 ${ids.length} 项`, type: 'success' })
    await loadTrash()
  } catch (err) {
    emit('toast', { text: err?.message || '恢复失败', type: 'error' })
  } finally {
    trashBusy.value = false
  }
}

function restoreAllTrash() {
  restoreTrash(trashItems.value.map((t) => t.id))
}

defineExpose({ refresh: refreshActiveAndSummary })
onMounted(loadAll)
</script>

<style scoped>
.head-left {
  display: flex;
  align-items: center;
  gap: 20px;
  flex-wrap: wrap;
}

.subtab-bar .pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 34px;
  padding: 0 15px;
  font-size: 13px;
}

.tab-badge {
  padding: 1px 6px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  background: var(--amber-soft);
  color: var(--coral);
}

.ai-action-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding-bottom: 14px;
  margin-bottom: 14px;
  border-bottom: 1px solid var(--border-hairline);
  flex-wrap: wrap;
}

.ai-bar-left {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.quick-actions,
.trash-controls {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.tasks-quick-block {
  margin-bottom: 24px;
  padding-bottom: 20px;
  border-bottom: 1px solid var(--border-hairline);
}

.mini-empty {
  padding: 36px 12px;
  text-align: center;
  color: var(--text-muted);
  font-size: 13px;
}

.task-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
  gap: 12px;
}

.task-card {
  padding: 14px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.task-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.task-name {
  font-size: 13.5px;
  font-weight: 600;
}

.task-prog {
  display: flex;
  align-items: center;
  gap: 10px;
}

.task-nums,
.task-last {
  font-size: 12px;
  color: var(--text-secondary);
  white-space: nowrap;
  flex-shrink: 0;
}

.task-foot {
  display: flex;
  justify-content: flex-end;
}

.inbox-list,
.trash-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.inbox-row {
  display: flex;
  align-items: center;
  gap: 14px;
  padding: 10px 14px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.check-circle {
  width: 20px;
  height: 20px;
  border-radius: 999px;
  border: 1.6px solid var(--border-strong);
  background: var(--bg-elevated);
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

.inbox-thumb {
  width: 78px;
  height: 46px;
  border-radius: 8px;
  object-fit: cover;
  background: var(--bg-surface-hover);
  cursor: pointer;
  flex-shrink: 0;
}

.inbox-thumb.square {
  width: 54px;
  height: 54px;
  cursor: default;
}

.inbox-info {
  flex: 1;
  min-width: 0;
}

.inbox-top {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.tag-state-pill {
  padding: 2px 7px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 600;
  color: var(--text-secondary);
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
}

.conf-badge {
  font-size: 11px;
  color: var(--text-muted);
}

.inbox-video-link,
.inbox-image-name {
  font-size: 13px;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.inbox-video-link:hover {
  color: var(--amber-bright);
}

.inbox-reason {
  margin-top: 4px;
  font-size: 12px;
  color: var(--text-muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.inbox-acts {
  display: flex;
  align-items: center;
  gap: 6px;
}

.trash-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 11px 14px;
  border-radius: 11px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.trash-name {
  font-size: 13.5px;
  font-weight: 560;
}

.trash-sub {
  margin-top: 3px;
  display: flex;
  gap: 12px;
  font-size: 12px;
  color: var(--text-muted);
}
</style>
