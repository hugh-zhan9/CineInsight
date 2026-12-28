<template>
  <div class="inbox-view">
    <header class="page-header">
      <h1 class="page-title">整理台</h1>
      <button type="button" class="btn btn-secondary btn-sm" :disabled="refreshing" @click="loadAll">
        <Icon name="refresh" :size="14" />
        刷新状态
      </button>
    </header>

    <!-- 后台任务与快捷触发 -->
    <section class="section-block panel">
      <div class="section-header">
        <h2 class="section-title">
          后台任务
          <span v-if="runningTasks.length > 0" class="status-badge amber tabular">
            {{ runningTasks.length }} 运行中
          </span>
        </h2>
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
    </section>

    <!-- 全局 AI 标签待审 -->
    <section class="section-block panel">
      <div class="section-header">
        <h2 class="section-title">
          <Icon name="sparkles" :size="16" class="amber-icon" />
          AI 标签待审
          <span class="section-count tabular">{{ pendingTotal }}</span>
        </h2>
        <div v-if="pendingTags.length > 0" class="batch-bar">
          <button
            type="button"
            class="btn btn-primary btn-sm"
            :disabled="inboxBusy"
            @click="actBatch('approve_batch')"
          >
            全部采纳
          </button>
          <button
            type="button"
            class="btn btn-ghost btn-sm"
            :disabled="inboxBusy"
            @click="actBatch('reject_batch')"
          >
            全部忽略
          </button>
        </div>
      </div>

      <div v-if="pendingTags.length === 0" class="mini-empty">没有待确认的 AI 标签建议</div>
      <div v-else class="inbox-list">
        <div v-for="item in pendingTags" :key="item.id" class="inbox-row">
          <img
            :src="item.thumb_path || mediaUrl.videoPoster(item.video_id, 'thumb')"
            :alt="item.video_title || ''"
            class="inbox-thumb"
            @click="item.video_id && $emit('open-video', item.video_id)"
          />
          <div class="inbox-info">
            <div class="inbox-top">
              <span class="tag-chip amber">{{ item.suggested_name }}</span>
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
              @click="actSingle('approve', item.id)"
            >
              采纳
            </button>
            <button
              type="button"
              class="btn btn-ghost btn-sm"
              :disabled="inboxBusy"
              @click="actSingle('reject', item.id)"
            >
              忽略
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- 废纸篓 -->
    <section class="section-block panel">
      <div class="section-header">
        <h2 class="section-title">
          废纸篓
          <span class="section-count tabular">{{ trashItems.length }}</span>
        </h2>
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
      </div>

      <div v-if="trashItems.length === 0" class="mini-empty">废纸篓为空</div>
      <div v-else class="trash-list">
        <div v-for="entry in trashItems" :key="entry.id" class="trash-row">
          <div class="trash-meta">
            <div class="trash-name">{{ entry.name }}</div>
            <div class="trash-sub tabular">
              <span>{{ formatBytes(entry.file_size) }}</span>
              <span v-if="entry.created_at">{{ formatDateTime(entry.created_at) }}</span>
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
import Icon from '../components/Icon.vue'

const emit = defineEmits(['open-video', 'toast'])

const refreshing = ref(false)
const actionBusy = ref('')
const inboxBusy = ref(false)
const trashBusy = ref(false)

const taskItems = ref([])
const pendingTags = ref([])
const pendingTotal = ref(0)
const trashKind = ref('video')
const trashItems = ref([])

const quickActions = [
  { action: 'scan_videos', label: '扫描视频' },
  { action: 'scan_images', label: '扫描照片' },
  { action: 'technical_backfill', label: '补全元数据' },
  { action: 'ai_tagging', label: 'AI 批量打标' },
  { action: 'scene_index', label: '画面索引' },
]

const runningTasks = computed(() => taskItems.value.filter((t) => t.state === 'running' || t.state === 'queued'))

function taskLabel(key) {
  const map = {
    scan_videos: '视频扫描',
    scan_images: '照片扫描',
    technical: '媒体信息补全',
    technical_backfill: '媒体信息补全',
    phash: '近重复指纹',
    local_metadata: '本地元数据同步',
    semantic: '语义向量索引',
    content_analysis: '内容分析 / AI 打标',
    image_ai_tagging: '照片 AI 打标',
    face: '人脸识别分析',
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
    const items = res?.snapshot?.items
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
    pendingTags.value = Array.isArray(res?.pending_ai_tags) ? res.pending_ai_tags : []
    pendingTotal.value = Number(res?.pending_total) ?? pendingTags.value.length
  } catch {
    pendingTags.value = []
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

async function actSingle(action, candidateId) {
  inboxBusy.value = true
  try {
    await api.actInboxAITags({ action, candidate_id: candidateId })
    pendingTags.value = pendingTags.value.filter((i) => i.id !== candidateId)
    pendingTotal.value = Math.max(0, pendingTotal.value - 1)
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  } finally {
    inboxBusy.value = false
  }
}

async function actBatch(action) {
  const ids = pendingTags.value.map((i) => i.id)
  if (ids.length === 0) return
  inboxBusy.value = true
  try {
    await api.actInboxAITags({ action, candidate_ids: ids })
    emit('toast', { text: action === 'approve_batch' ? '已批量采纳' : '已批量忽略', type: 'success' })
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

defineExpose({ refresh: loadAll })
onMounted(loadAll)
</script>

<style scoped>
.amber-icon {
  color: var(--amber);
}

.quick-actions,
.batch-bar,
.trash-controls {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.mini-empty {
  padding: 24px 12px;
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
  padding: 10px 12px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.inbox-thumb {
  width: 72px;
  height: 44px;
  border-radius: 8px;
  object-fit: cover;
  background: #0d0f15;
  cursor: pointer;
  flex-shrink: 0;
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

.conf-badge {
  font-size: 11px;
  color: var(--text-muted);
}

.inbox-video-link {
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
