<template>
  <div class="modal-backdrop" @click.self="$emit('close')">
    <div class="modal-card fs-modal">
      <div class="fs-header">
        <div>
          <h2 class="fs-title">选择服务端目录</h2>
          <div class="fs-path-bar">{{ currentPath || '正在加载…' }}</div>
        </div>
        <button type="button" class="btn btn-ghost btn-icon" @click="$emit('close')">
          <Icon name="x" :size="18" />
        </button>
      </div>

      <div class="fs-toolbar">
        <button
          type="button"
          class="btn btn-secondary btn-sm"
          :disabled="!parentPath || loading"
          @click="loadPath(parentPath)"
        >
          返回上级
        </button>
        <input
          v-model="manualPath"
          class="input fs-input"
          placeholder="输入目录路径后回车（如 /media 或 D:\Videos）"
          @keydown.enter="loadPath(manualPath.trim())"
        />
        <button type="button" class="btn btn-secondary btn-sm" :disabled="loading" @click="loadPath(manualPath.trim())">
          前往
        </button>
      </div>

      <div v-if="errorMsg" class="error-banner fs-err">
        <span>{{ errorMsg }}</span>
      </div>

      <div class="fs-list">
        <div v-if="loading" class="fs-empty">读取目录中…</div>
        <div v-else-if="entries.length === 0" class="fs-empty">当前目录下没有更多子文件夹</div>
        <button
          v-for="entry in entries"
          :key="entry.path"
          type="button"
          class="fs-row"
          @click="loadPath(entry.path)"
        >
          <Icon name="folder" :size="17" class="fs-folder-icon" />
          <span class="fs-name">{{ entry.name }}</span>
          <Icon name="chevron-right" :size="15" class="fs-chevron" />
        </button>
      </div>

      <div class="fs-footer">
        <input v-model="alias" class="input fs-alias" placeholder="可选：目录别名（如 NAS 影库）" />
        <div class="fs-actions">
          <button type="button" class="btn btn-ghost" @click="$emit('close')">取消</button>
          <button
            type="button"
            class="btn btn-primary"
            :disabled="!currentPath"
            @click="$emit('select', { path: currentPath, alias: alias.trim() })"
          >
            选择当前目录
          </button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { onMounted, ref } from 'vue'
import { api } from '../api/client'
import Icon from './Icon.vue'

const props = defineProps({
  initialPath: { type: String, default: '' },
})

defineEmits(['close', 'select'])

const currentPath = ref('')
const parentPath = ref('')
const manualPath = ref('')
const alias = ref('')
const entries = ref([])
const loading = ref(false)
const errorMsg = ref('')

async function loadPath(targetPath = '') {
  loading.value = true
  errorMsg.value = ''
  try {
    const res = await api.browseFS(targetPath)
    currentPath.value = res?.current_path || targetPath
    parentPath.value = res?.parent_path || ''
    manualPath.value = currentPath.value
    entries.value = Array.isArray(res?.entries) ? res.entries : []
  } catch (err) {
    errorMsg.value = err?.message || '无法读取该目录'
  } finally {
    loading.value = false
  }
}

onMounted(() => {
  loadPath(props.initialPath)
})
</script>

<style scoped>
.fs-modal {
  max-width: 640px;
}

.fs-header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
  padding: 20px 22px 14px;
  border-bottom: 1px solid var(--border-hairline);
}

.fs-title {
  margin: 0;
  font-size: 16px;
  font-weight: 600;
}

.fs-path-bar {
  margin-top: 4px;
  font-family: var(--font-mono);
  font-size: 12px;
  color: var(--amber-bright);
  word-break: break-all;
}

.fs-toolbar {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 12px 22px;
  border-bottom: 1px solid var(--border-hairline);
}

.fs-input {
  flex: 1;
  height: 32px;
  font-family: var(--font-mono);
  font-size: 12.5px;
}

.fs-err {
  margin: 12px 22px 0;
}

.fs-list {
  flex: 1;
  min-height: 240px;
  max-height: 380px;
  overflow-y: auto;
  padding: 8px 12px;
}

.fs-empty {
  padding: 48px 16px;
  text-align: center;
  color: var(--text-muted);
  font-size: 13px;
}

.fs-row {
  width: 100%;
  display: flex;
  align-items: center;
  gap: 11px;
  padding: 10px 12px;
  border-radius: 10px;
  text-align: left;
  transition: background 0.14s ease;
}

.fs-row:hover {
  background: rgba(255, 255, 255, 0.055);
}

.fs-folder-icon {
  color: var(--amber);
  flex-shrink: 0;
}

.fs-name {
  flex: 1;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 13.5px;
}

.fs-chevron {
  color: var(--text-muted);
}

.fs-footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 14px 22px;
  border-top: 1px solid var(--border-hairline);
  background: rgba(0, 0, 0, 0.22);
  flex-wrap: wrap;
}

.fs-alias {
  flex: 1;
  min-width: 180px;
  height: 34px;
}

.fs-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}
</style>
