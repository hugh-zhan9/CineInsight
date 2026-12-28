<template>
  <div class="discover-view">
    <header class="page-header">
      <h1 class="page-title">找片与下载</h1>
      <div class="segmented">
        <button
          v-for="t in subTabs"
          :key="t.key"
          type="button"
          class="seg-btn"
          :class="{ active: activeTab === t.key }"
          @click="switchTab(t.key)"
        >
          {{ t.label }}
        </button>
      </div>
    </header>

    <!-- 1. 想看片单 -->
    <section v-if="activeTab === 'watchlist'" class="panel stack">
      <form class="add-row" @submit.prevent="addWatchlist">
        <input
          v-model="newTitle"
          class="input add-input"
          placeholder="输入影片名或番号，加入想看片单…"
        />
        <select v-model="newKind" class="select">
          <option value="movie">电影</option>
          <option value="tv">剧集</option>
          <option value="anime">动画</option>
        </select>
        <button type="submit" class="btn btn-primary" :disabled="!newTitle.trim() || wlBusy">
          <Icon name="plus" :size="15" />
          加入想看
        </button>
      </form>

      <div v-if="wlLoading && watchlist.length === 0" class="mini-empty">加载想看片单中…</div>
      <div v-else-if="watchlist.length === 0" class="mini-empty">想看片单为空</div>
      <div v-else class="row-list">
        <div v-for="entry in watchlist" :key="entry.id" class="list-row">
          <div class="row-main">
            <div class="row-title">
              {{ entry.title }}
              <span v-if="entry.source_title" class="row-sub-inline">· {{ entry.source_title }}</span>
            </div>
            <div class="row-meta tabular">
              <span class="status-badge">{{ kindLabel(entry.kind) }}</span>
              <span v-if="entry.year">{{ entry.year }}</span>
              <span v-if="entry.rating > 0" class="amber-text">★ {{ Number(entry.rating).toFixed(1) }}</span>
              <span v-if="entry.genres">{{ entry.genres }}</span>
            </div>
            <div v-if="entry.overview" class="row-desc">{{ entry.overview }}</div>
          </div>

          <div class="row-actions">
            <button
              type="button"
              class="btn btn-secondary btn-sm"
              @click="jumpToSearch(entry.title)"
            >
              <Icon name="search" :size="13" />
              找资源
            </button>
            <button
              type="button"
              class="btn btn-ghost btn-sm"
              @click="removeWatchlist(entry.id)"
            >
              移除
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- 2. 热门榜单 -->
    <section v-else-if="activeTab === 'charts'" class="panel stack">
      <div class="chart-toolbar">
        <select v-model.number="chartYear" class="select" @change="loadCharts">
          <option v-for="y in yearOptions" :key="y" :value="y">{{ y }} 年</option>
        </select>
        <select v-model="chartSort" class="select" @change="loadCharts">
          <option value="release">上映时间</option>
          <option value="rating">评分排序</option>
        </select>
        <button type="button" class="btn btn-secondary btn-sm" @click="loadCharts">
          <Icon name="refresh" :size="14" />
          刷新
        </button>
      </div>

      <div v-if="chartLoading && charts.length === 0" class="mini-empty">加载榜单中…</div>
      <div v-else-if="charts.length === 0" class="mini-empty">该年份暂无榜单缓存</div>
      <div v-else class="row-list">
        <div v-for="item in charts" :key="item.douban_id" class="list-row">
          <div class="row-main">
            <div class="row-title">
              {{ item.title }}
              <span v-if="item.original_title && item.original_title !== item.title" class="row-sub-inline">
                {{ item.original_title }}
              </span>
            </div>
            <div class="row-meta tabular">
              <span v-if="item.rating > 0" class="amber-text">★ {{ Number(item.rating).toFixed(1) }}</span>
              <span v-if="item.release_date">{{ item.release_date }}</span>
              <span v-if="item.card_subtitle">{{ item.card_subtitle }}</span>
            </div>
          </div>

          <div class="row-actions">
            <button
              type="button"
              class="btn btn-sm"
              :class="item.mark === 'want' ? 'btn-primary' : 'btn-secondary'"
              @click="markChartItem(item, item.mark === 'want' ? 'clear' : 'want')"
            >
              想看
            </button>
            <button
              type="button"
              class="btn btn-sm"
              :class="item.mark === 'watched' ? 'btn-primary' : 'btn-secondary'"
              @click="markChartItem(item, item.mark === 'watched' ? 'clear' : 'watched')"
            >
              看过
            </button>
            <button
              type="button"
              class="btn btn-ghost btn-sm"
              @click="jumpToSearch(item.title)"
            >
              找资源
            </button>
          </div>
        </div>
      </div>
    </section>

    <!-- 3. Prowlarr 资源搜索 -->
    <section v-else-if="activeTab === 'search'" class="panel stack">
      <form class="add-row" @submit.prevent="runBTSearch">
        <div class="search-wrap add-input">
          <Icon name="search" :size="15" class="search-icon" />
          <input
            v-model="btQuery"
            class="input full-w"
            placeholder="输入影片名、年份或关键词搜索 Prowlarr 资源…"
          />
        </div>
        <button type="submit" class="btn btn-primary" :disabled="!btQuery.trim() || btSearching">
          {{ btSearching ? '搜索中…' : '搜索资源' }}
        </button>
      </form>

      <div v-if="btError" class="error-banner">
        <span>{{ btError }}</span>
      </div>

      <div v-if="btSearching" class="mini-empty">正在查询索引器…</div>
      <div v-else-if="btSearched && btResults.length === 0" class="mini-empty">没有搜到匹配资源</div>
      <div v-else-if="btResults.length > 0" class="row-list">
        <div v-for="res in btResults" :key="res.result_token" class="bt-card">
          <div class="list-row bt-row-inner">
            <div class="row-main">
              <div class="row-title">{{ res.title }}</div>
              <div class="row-meta tabular">
                <span class="status-badge amber">{{ res.indexer || 'Indexer' }}</span>
                <span v-if="res.size">{{ res.size }}</span>
                <span v-if="res.seeders != null">做种 {{ res.seeders }}</span>
                <span v-if="res.publish_time">{{ res.publish_time }}</span>
              </div>
            </div>

            <div class="row-actions">
              <button
                type="button"
                class="btn btn-secondary btn-sm"
                @click="toggleBTDetail(res.result_token)"
              >
                {{ expandedToken === res.result_token ? '收起详情' : '查看详情' }}
              </button>
              <button
                type="button"
                class="btn btn-primary btn-sm"
                :disabled="submittingToken === res.result_token"
                @click="submitBT(res.result_token)"
              >
                <Icon name="download" :size="13" />
                {{ submittingToken === res.result_token ? '提交中…' : '下载' }}
              </button>
            </div>
          </div>

          <div v-if="expandedToken === res.result_token" class="bt-detail-box">
            <div v-if="detailLoading" class="bt-detail-loading">读取资源详情中…</div>
            <template v-else-if="btDetails[res.result_token]">
              <p v-if="btDetails[res.result_token].description" class="bt-desc">
                {{ btDetails[res.result_token].description }}
              </p>
              <pre v-if="btDetails[res.result_token].media_info" class="bt-mediainfo">{{ btDetails[res.result_token].media_info }}</pre>
              <div
                v-if="!btDetails[res.result_token].description && !btDetails[res.result_token].media_info"
                class="bt-detail-loading"
              >
                该索引器未返回附加说明
              </div>
            </template>
          </div>
        </div>
      </div>
    </section>

    <!-- 4. 下载队列 -->
    <section v-else-if="activeTab === 'downloads'" class="panel stack">
      <div class="section-header">
        <h2 class="section-title">
          BT 下载队列
          <span class="section-count tabular">{{ btTasks.length }}</span>
        </h2>
        <button type="button" class="btn btn-secondary btn-sm" :disabled="dlLoading" @click="loadDownloads">
          <Icon name="refresh" :size="14" />
          刷新
        </button>
      </div>

      <div v-if="btTasks.length === 0" class="mini-empty">当前没有 BT 下载任务</div>
      <div v-else class="row-list">
        <div v-for="task in btTasks" :key="task.id" class="dl-card">
          <div class="dl-top">
            <div class="row-main">
              <div class="row-title">{{ task.title }}</div>
              <div class="row-meta tabular">
                <span class="status-badge amber">{{ task.stage || task.remote_state }}</span>
                <span v-if="task.selected_bytes || task.total_bytes">
                  {{ task.selected_bytes || task.total_bytes }}
                </span>
                <span>{{ Math.round((task.progress || 0) * 100) }}%</span>
              </div>
            </div>
            <div class="row-actions">
              <button
                v-if="task.remote_state !== 'paused' && !task.download_complete"
                type="button"
                class="btn btn-secondary btn-sm"
                @click="controlTask(task, 'pause')"
              >
                暂停
              </button>
              <button
                v-else-if="!task.download_complete"
                type="button"
                class="btn btn-primary btn-sm"
                @click="controlTask(task, 'resume')"
              >
                继续
              </button>
              <button
                type="button"
                class="btn btn-danger btn-sm"
                @click="controlTask(task, 'delete')"
              >
                移除
              </button>
            </div>
          </div>
          <div class="progress-track">
            <div
              class="progress-fill"
              :style="{ width: Math.min(100, Math.round((task.progress || 0) * 100)) + '%' }"
            ></div>
          </div>
        </div>
      </div>
    </section>
  </div>
</template>

<script setup>
import { onMounted, reactive, ref } from 'vue'
import { api } from '../api/client'
import Icon from '../components/Icon.vue'

const emit = defineEmits(['toast'])

const subTabs = [
  { key: 'watchlist', label: '想看片单' },
  { key: 'charts', label: '热门榜单' },
  { key: 'search', label: '资源搜索' },
  { key: 'downloads', label: '下载队列' },
]

const currentYear = new Date().getFullYear()
const yearOptions = Array.from({ length: 6 }, (_, i) => currentYear - i)

const activeTab = ref('watchlist')

// Watchlist
const watchlist = ref([])
const wlLoading = ref(false)
const wlBusy = ref(false)
const newTitle = ref('')
const newKind = ref('movie')

// Charts
const charts = ref([])
const chartYear = ref(currentYear)
const chartSort = ref('release')
const chartLoading = ref(false)

// BT Search
const btQuery = ref('')
const btSearching = ref(false)
const btSearched = ref(false)
const btResults = ref([])
const btError = ref('')
const expandedToken = ref('')
const detailLoading = ref(false)
const btDetails = reactive({})
const submittingToken = ref('')

// Downloads
const btTasks = ref([])
const dlLoading = ref(false)

function kindLabel(kind) {
  const map = { movie: '电影', tv: '剧集', anime: '动画', av: '番号' }
  return map[kind] || kind || '电影'
}

async function loadWatchlist() {
  wlLoading.value = true
  try {
    const res = await api.getWatchlist({ limit: 80 })
    watchlist.value = Array.isArray(res?.entries) ? res.entries : []
  } catch (err) {
    emit('toast', { text: err?.message || '加载想看片单失败', type: 'error' })
  } finally {
    wlLoading.value = false
  }
}

async function addWatchlist() {
  const title = newTitle.value.trim()
  if (!title || wlBusy.value) return
  wlBusy.value = true
  try {
    await api.addWatchlist(title, newKind.value)
    newTitle.value = ''
    emit('toast', { text: '已加入想看片单', type: 'success' })
    await loadWatchlist()
  } catch (err) {
    emit('toast', { text: err?.message || '加入失败', type: 'error' })
  } finally {
    wlBusy.value = false
  }
}

async function removeWatchlist(id) {
  try {
    await api.deleteWatchlist(id)
    watchlist.value = watchlist.value.filter((x) => x.id !== id)
  } catch (err) {
    emit('toast', { text: err?.message || '移除失败', type: 'error' })
  }
}

async function loadCharts() {
  chartLoading.value = true
  try {
    const res = await api.getCharts({
      year: chartYear.value,
      sort: chartSort.value,
      page: 1,
      show_marked: 'true',
    })
    charts.value = Array.isArray(res?.items) ? res.items : []
  } catch (err) {
    emit('toast', { text: err?.message || '加载榜单失败', type: 'error' })
  } finally {
    chartLoading.value = false
  }
}

async function markChartItem(item, mark) {
  try {
    await api.markChart(item.douban_id, mark)
    item.mark = mark === 'clear' ? '' : mark
  } catch (err) {
    emit('toast', { text: err?.message || '标记失败', type: 'error' })
  }
}

function jumpToSearch(title) {
  btQuery.value = title
  activeTab.value = 'search'
  runBTSearch()
}

async function runBTSearch() {
  const q = btQuery.value.trim()
  if (!q || btSearching.value) return
  btSearching.value = true
  btSearched.value = true
  btError.value = ''
  expandedToken.value = ''
  try {
    const res = await api.searchBT(q)
    btResults.value = Array.isArray(res?.resources) ? res.resources : []
  } catch (err) {
    btResults.value = []
    btError.value = err?.message || 'Prowlarr 资源搜索失败'
  } finally {
    btSearching.value = false
  }
}

async function toggleBTDetail(token) {
  if (expandedToken.value === token) {
    expandedToken.value = ''
    return
  }
  expandedToken.value = token
  if (btDetails[token]) return
  detailLoading.value = true
  try {
    btDetails[token] = await api.getBTDetail(token)
  } catch (err) {
    emit('toast', { text: err?.message || '获取详情失败', type: 'error' })
  } finally {
    detailLoading.value = false
  }
}

async function submitBT(token) {
  submittingToken.value = token
  try {
    await api.submitBT(token)
    emit('toast', { text: '已提交至下载队列', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '提交下载失败', type: 'error' })
  } finally {
    submittingToken.value = ''
  }
}

async function loadDownloads() {
  dlLoading.value = true
  try {
    const res = await api.getDownloads()
    btTasks.value = Array.isArray(res?.bt_tasks) ? res.bt_tasks : []
  } catch (err) {
    emit('toast', { text: err?.message || '加载下载队列失败', type: 'error' })
  } finally {
    dlLoading.value = false
  }
}

async function controlTask(task, action) {
  try {
    await api.controlBT({
      task_id: task.id,
      action,
      revision: task.revision,
      delete_files: false,
    })
    emit('toast', { text: '操作已发送', type: 'success' })
    await loadDownloads()
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

function switchTab(key) {
  activeTab.value = key
  if (key === 'watchlist') loadWatchlist()
  else if (key === 'charts' && charts.value.length === 0) loadCharts()
  else if (key === 'downloads') loadDownloads()
}

onMounted(loadWatchlist)
</script>

<style scoped>
.stack {
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.add-row,
.chart-toolbar {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.add-input {
  flex: 1;
  min-width: 240px;
}

.full-w {
  width: 100%;
}

.mini-empty {
  padding: 36px 16px;
  text-align: center;
  color: var(--text-muted);
  font-size: 13px;
}

.row-list {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.list-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding: 13px 15px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.bt-card {
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  overflow: hidden;
}

.bt-row-inner {
  border: none;
  background: transparent;
}

.bt-detail-box {
  padding: 12px 15px 15px;
  border-top: 1px solid var(--border-hairline);
  background: rgba(0, 0, 0, 0.22);
}

.bt-detail-loading {
  font-size: 12.5px;
  color: var(--text-muted);
}

.bt-desc {
  margin: 0 0 8px;
  font-size: 13px;
  color: var(--text-secondary);
  line-height: 1.6;
}

.bt-mediainfo {
  margin: 0;
  padding: 10px 12px;
  border-radius: 8px;
  background: rgba(0, 0, 0, 0.35);
  font-family: var(--font-mono);
  font-size: 11.5px;
  color: var(--text-secondary);
  overflow-x: auto;
  max-height: 180px;
}

.row-main {
  flex: 1;
  min-width: 0;
}

.row-title {
  font-size: 14px;
  font-weight: 600;
  color: var(--text-primary);
  word-break: break-word;
}

.row-sub-inline {
  font-weight: 400;
  color: var(--text-muted);
  margin-left: 6px;
  font-size: 12.5px;
}

.row-meta {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-top: 5px;
  font-size: 12px;
  color: var(--text-secondary);
  flex-wrap: wrap;
}

.amber-text {
  color: var(--amber-bright);
  font-weight: 600;
}

.row-desc {
  margin-top: 6px;
  font-size: 12.5px;
  color: var(--text-muted);
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
}

.row-actions {
  display: flex;
  align-items: center;
  gap: 7px;
  flex-shrink: 0;
}

.dl-card {
  padding: 14px 16px;
  border-radius: 12px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  display: flex;
  flex-direction: column;
  gap: 11px;
}

.dl-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
}
</style>
