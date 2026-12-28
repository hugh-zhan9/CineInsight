<template>
  <div class="discover-view">
    <!-- Top Sub-Tab Bar + Contextual Controls -->
    <header class="disc-bar">
      <div class="pill-bar">
        <button
          v-for="t in subTabs"
          :key="t.key"
          type="button"
          class="pill"
          :class="{ active: activeTab === t.key }"
          @click="switchTab(t.key)"
        >
          {{ t.label }}
        </button>
      </div>

      <div v-if="activeTab === 'charts'" class="chart-controls">
        <span v-if="chartStatusText" class="chart-status tabular" :class="{ err: chartHasFailure }">
          {{ chartStatusText }}
        </span>

        <select v-model.number="chartYear" class="select select-pill" @change="onYearChanged">
          <option v-for="y in availableYears" :key="y" :value="y">{{ y }} 年</option>
        </select>

        <div class="segmented">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: chartSort === 'release' }"
            @click="setChartSort('release')"
          >
            按上映
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: chartSort === 'rating' }"
            @click="setChartSort('rating')"
          >
            按评分
          </button>
        </div>

        <button
          type="button"
          class="pill"
          :class="{ active: showMarked }"
          @click="toggleShowMarked"
        >
          含已标
        </button>

        <button
          v-if="chartCache.refreshing"
          type="button"
          class="btn btn-secondary btn-sm"
          @click="cancelChartSync"
        >
          停止
        </button>
        <button
          v-else
          type="button"
          class="btn btn-secondary btn-sm"
          @click="triggerChartSync"
        >
          <Icon name="refresh" :size="13" />
          更新
        </button>
      </div>
    </header>

    <!-- 1. 年度榜单 -->
    <section v-if="activeTab === 'charts'">
      <div v-if="chartLoading && charts.length === 0" class="empty-state">加载中…</div>
      <div v-else-if="charts.length === 0" class="empty-state">
        <strong>{{ chartCache.refreshing ? `正在同步 ${chartYear} 年度榜单…` : '暂无榜单记录' }}</strong>
        <div v-if="!chartCache.refreshing" style="margin-top: 14px">
          <button type="button" class="btn btn-primary btn-sm" @click="triggerChartSync">
            立即同步
          </button>
        </div>
      </div>
      <template v-else>
        <div class="chart-grid">
          <article v-for="(item, idx) in charts" :key="item.douban_id" class="media-entry-card">
            <div class="entry-poster">
              <img
                v-if="item.has_poster && !brokenPosters[item.douban_id]"
                :src="mediaUrl.chartPoster(item.douban_id)"
                alt=""
                loading="lazy"
                @error="brokenPosters[item.douban_id] = true"
              />
              <div v-else class="poster-fallback">
                <Icon name="film" :size="18" />
                <span>{{ (item.title || '').slice(0, 2) }}</span>
              </div>
              <span class="rank-chip tabular">#{{ (chartPage - 1) * chartPageSize + idx + 1 }}</span>
            </div>

            <div class="entry-body">
              <div class="entry-head">
                <h3 class="entry-title">{{ item.title }}</h3>
                <span
                  v-if="item.original_title && item.original_title !== item.title"
                  class="entry-orig"
                >
                  {{ item.original_title }}
                </span>
              </div>

              <div class="entry-meta tabular">
                <span v-if="item.rating > 0" class="rating-pill">★ {{ Number(item.rating).toFixed(1) }}</span>
                <span v-if="item.release_date">{{ item.release_date }}</span>
                <span v-else-if="!item.release_scope" class="muted">待定档</span>
              </div>

              <p v-if="item.card_subtitle" class="entry-sub">{{ item.card_subtitle }}</p>

              <div class="entry-actions">
                <button
                  type="button"
                  class="mini-pill"
                  :class="{ on: item.mark === 'want' }"
                  @click="markChartItem(item, item.mark === 'want' ? 'clear' : 'want')"
                >
                  想看
                </button>
                <button
                  type="button"
                  class="mini-pill"
                  :class="{ on: item.mark === 'watched' }"
                  @click="markChartItem(item, item.mark === 'watched' ? 'clear' : 'watched')"
                >
                  已看
                </button>
                <button
                  type="button"
                  class="mini-pill"
                  :class="{ on: item.mark === 'skip' }"
                  @click="markChartItem(item, item.mark === 'skip' ? 'clear' : 'skip')"
                >
                  略过
                </button>
                <button
                  type="button"
                  class="mini-pill ghost-right"
                  @click="jumpToSearch(item.title)"
                >
                  找片
                </button>
              </div>
            </div>
          </article>
        </div>

        <div v-if="chartTotalPages > 1" class="pager-row tabular">
          <button
            type="button"
            class="btn btn-secondary btn-sm"
            :disabled="chartPage <= 1"
            @click="goChartPage(chartPage - 1)"
          >
            上一页
          </button>
          <span>{{ chartPage }} / {{ chartTotalPages }}</span>
          <button
            type="button"
            class="btn btn-secondary btn-sm"
            :disabled="chartPage >= chartTotalPages"
            @click="goChartPage(chartPage + 1)"
          >
            下一页
          </button>
        </div>
      </template>
    </section>

    <!-- 2. 想看片单（全 5 类：电影 / 剧集 / 动画 / 综艺 / AV） -->
    <section v-else-if="activeTab === 'watchlist'" class="stack">
      <form class="composer-bar" @submit.prevent="addWatchlist">
        <div class="segmented">
          <button
            v-for="k in kindOptions"
            :key="k.value"
            type="button"
            class="seg-btn"
            :class="{ active: newKind === k.value }"
            @click="pickNewKind(k.value)"
          >
            {{ k.label }}
          </button>
        </div>

        <input
          v-model="newTitle"
          class="input composer-input"
          placeholder="输入片名或番号，回车加入想看…"
          @input="onNewTitleInput"
        />

        <button type="submit" class="btn btn-primary" :disabled="!newTitle.trim() || wlBusy">
          <Icon name="plus" :size="15" />
          加入想看
        </button>
      </form>

      <div v-if="watchlist.length > 0" class="wl-filter-bar">
        <div class="pill-bar">
          <button
            type="button"
            class="pill"
            :class="{ active: wlFilterKind === 'all' }"
            @click="wlFilterKind = 'all'"
          >
            全部 {{ watchlist.length }}
          </button>
          <button
            v-for="k in kindOptions"
            :key="k.value"
            type="button"
            class="pill"
            :class="{ active: wlFilterKind === k.value }"
            @click="wlFilterKind = k.value"
          >
            {{ k.label }} {{ countByKind(k.value) || '' }}
          </button>
        </div>

        <div class="search-wrap">
          <Icon name="search" :size="14" class="search-icon" />
          <input v-model="wlSearch" class="input wl-search" placeholder="筛选片单…" />
        </div>
      </div>

      <div v-if="wlLoading && watchlist.length === 0" class="empty-state">加载中…</div>
      <div v-else-if="filteredWatchlist.length === 0" class="empty-state">
        <strong>{{ watchlist.length === 0 ? '想看片单为空' : '暂无匹配条目' }}</strong>
      </div>
      <div v-else class="chart-grid">
        <article v-for="entry in filteredWatchlist" :key="entry.id" class="media-entry-card">
          <div class="entry-poster">
            <img
              v-if="entry.has_poster && !brokenWLPosters[entry.id]"
              :src="mediaUrl.watchlistPoster(entry.id)"
              alt=""
              loading="lazy"
              @error="brokenWLPosters[entry.id] = true"
            />
            <div v-else class="poster-fallback">
              <Icon name="film" :size="18" />
              <span>{{ (entry.title || '').slice(0, 2) }}</span>
            </div>
          </div>

          <div class="entry-body">
            <div class="entry-head">
              <h3 class="entry-title">{{ entry.title }}</h3>
              <span v-if="entry.source_title" class="entry-orig">{{ entry.source_title }}</span>
            </div>

            <div class="entry-meta tabular">
              <span class="kind-chip">{{ kindLabel(entry.kind) }}</span>
              <span v-if="entry.year">{{ entry.year }}</span>
              <span v-if="entry.rating > 0" class="rating-pill">★ {{ Number(entry.rating).toFixed(1) }}</span>
              <span v-if="entry.in_library" class="inlib-chip">已在库</span>
            </div>

            <p v-if="entry.genres || entry.credits" class="entry-sub">
              {{ [entry.genres, entry.credits].filter(Boolean).join(' · ') }}
            </p>
            <p v-else-if="entry.overview" class="entry-sub">{{ entry.overview }}</p>

            <div class="entry-actions">
              <button
                type="button"
                class="mini-pill"
                @click="jumpToSearch(entry.title)"
              >
                找片
              </button>
              <button
                v-if="entry.enrichment_status === 'failed'"
                type="button"
                class="mini-pill"
                @click="retryEnrichment(entry.id)"
              >
                重试补全
              </button>
              <button
                type="button"
                class="mini-pill ghost-right"
                @click="removeWatchlist(entry.id)"
              >
                移除
              </button>
            </div>
          </div>
        </article>
      </div>
    </section>

    <!-- 3. 观影记录 -->
    <section v-else-if="activeTab === 'watched'" class="stack">
      <div v-if="watchedLoading && watchedGroups.length === 0" class="empty-state">加载中…</div>
      <div v-else-if="watchedGroups.length === 0" class="empty-state">
        <strong>暂无观影记录</strong>
      </div>
      <div v-else class="stack">
        <div v-for="grp in watchedGroups" :key="grp.year" class="section-block">
          <div class="section-header">
            <h2 class="section-title">
              {{ grp.year > 0 ? `${grp.year} 年` : '年份待定' }}
              <span class="section-count">{{ grp.items?.length || 0 }} 部</span>
            </h2>
          </div>
          <div class="watched-wall">
            <div v-for="m in grp.items" :key="m.douban_id" class="watched-tile">
              <div class="watched-poster">
                <img
                  v-if="m.has_poster && !brokenPosters[m.douban_id]"
                  :src="mediaUrl.chartPoster(m.douban_id)"
                  alt=""
                  loading="lazy"
                  @error="brokenPosters[m.douban_id] = true"
                />
                <div v-else class="poster-fallback">
                  <Icon name="film" :size="18" />
                  <span>{{ (m.title || '').slice(0, 2) }}</span>
                </div>
              </div>
              <div class="watched-title">{{ m.title }}</div>
            </div>
          </div>
        </div>
      </div>
    </section>

    <!-- 4. Prowlarr 资源搜索 -->
    <section v-else-if="activeTab === 'search'" class="stack">
      <form class="composer-bar" @submit.prevent="runBTSearch">
        <div class="search-wrap composer-input">
          <Icon name="search" :size="15" class="search-icon" />
          <input
            v-model="btQuery"
            class="input full-w"
            placeholder="搜索资源关键词或片名…"
          />
        </div>
        <button type="submit" class="btn btn-primary" :disabled="!btQuery.trim() || btSearching">
          {{ btSearching ? '搜索中…' : '搜索' }}
        </button>
      </form>

      <div v-if="btError" class="error-banner">
        <span>{{ btError }}</span>
      </div>

      <div v-if="btSearching" class="empty-state">查询中…</div>
      <div v-else-if="!btSearched" class="empty-state">
        <strong>输入片名搜索资源</strong>
      </div>
      <div v-else-if="btResults.length === 0" class="empty-state">
        <strong>未找到匹配资源</strong>
      </div>
      <div v-else class="row-list">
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
                {{ expandedToken === res.result_token ? '收起' : '详情' }}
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
            <div v-if="detailLoading" class="bt-detail-loading">加载中…</div>
            <template v-else-if="btDetails[res.result_token]">
              <p v-if="btDetails[res.result_token].description" class="bt-desc">
                {{ btDetails[res.result_token].description }}
              </p>
              <pre v-if="btDetails[res.result_token].media_info" class="bt-mediainfo">{{ btDetails[res.result_token].media_info }}</pre>
            </template>
          </div>
        </div>
      </div>
    </section>

    <!-- 5. 下载队列 -->
    <section v-else-if="activeTab === 'downloads'" class="stack">
      <div class="section-header">
        <h2 class="section-title">
          下载队列
          <span class="section-count tabular">{{ btTasks.length }}</span>
        </h2>
        <button type="button" class="btn btn-secondary btn-sm" :disabled="dlLoading" @click="loadDownloads">
          <Icon name="refresh" :size="14" />
          刷新
        </button>
      </div>

      <div v-if="btTasks.length === 0" class="empty-state">
        <strong>下载队列为空</strong>
      </div>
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
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import Icon from '../components/Icon.vue'

const emit = defineEmits(['toast'])

const subTabs = [
  { key: 'charts', label: '年度榜单' },
  { key: 'watchlist', label: '想看片单' },
  { key: 'watched', label: '观影记录' },
  { key: 'search', label: '资源搜索' },
  { key: 'downloads', label: '下载队列' },
]

// D-WM02 全 5 类
const kindOptions = [
  { value: 'movie', label: '电影' },
  { value: 'tv', label: '剧集' },
  { value: 'anime', label: '动画' },
  { value: 'show', label: '综艺' },
  { value: 'av', label: 'AV' },
]

const AV_CODE_RE = /^[0-9]{0,4}[A-Za-z]{2,6}-[0-9]{3,5}$/
const FC2_CODE_RE = /^FC2-?(?:PPV-?)?[0-9]{6,10}$/i

const currentYear = new Date().getFullYear()
const activeTab = ref('charts')

// Charts
const charts = ref([])
const availableYears = ref(Array.from({ length: 7 }, (_, i) => currentYear + 1 - i))
const chartYear = ref(currentYear)
const chartSort = ref('release')
const chartPage = ref(1)
const chartPageSize = ref(20)
const chartTotal = ref(0)
const showMarked = ref(false)
const chartLoading = ref(false)
const chartCache = reactive({ last_refreshed_at: '', last_failure: '', refreshing: false })
const chartBackfill = reactive({ pending: 0, total: 0 })
const brokenPosters = reactive({})
let chartPollTimer = null

// Watchlist
const watchlist = ref([])
const wlLoading = ref(false)
const wlBusy = ref(false)
const newTitle = ref('')
const newKind = ref('movie')
const kindTouched = ref(false)
const wlFilterKind = ref('all')
const wlSearch = ref('')
const brokenWLPosters = reactive({})

// Watched
const watchedGroups = ref([])
const watchedLoading = ref(false)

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

const chartTotalPages = computed(() =>
  Math.max(1, Math.ceil(chartTotal.value / Math.max(1, chartPageSize.value))),
)

const chartHasFailure = computed(() => Boolean(chartCache.last_failure) && !chartCache.refreshing)

const chartStatusText = computed(() => {
  if (chartCache.refreshing) return '同步中…'
  if (chartBackfill.pending > 0 && chartBackfill.total > 0) {
    return `补全 ${chartBackfill.total - chartBackfill.pending}/${chartBackfill.total}`
  }
  if (chartCache.last_failure) {
    const map = {
      proxy_unreachable: '出网代理不可用',
      network_unreachable: '无法连接豆瓣',
      source_error: '豆瓣响应受限',
    }
    return map[chartCache.last_failure] || chartCache.last_failure
  }
  return chartTotal.value > 0 ? `${chartTotal.value} 部` : ''
})

const filteredWatchlist = computed(() => {
  const q = wlSearch.value.trim().toLowerCase()
  return watchlist.value.filter((e) => {
    if (wlFilterKind.value !== 'all' && e.kind !== wlFilterKind.value) return false
    if (q) {
      return (
        (e.title || '').toLowerCase().includes(q) ||
        (e.source_title || '').toLowerCase().includes(q) ||
        (e.genres || '').toLowerCase().includes(q)
      )
    }
    return true
  })
})

function kindLabel(kind) {
  const map = { movie: '电影', tv: '剧集', anime: '动画', show: '综艺', av: 'AV' }
  return map[kind] || '电影'
}

function countByKind(kind) {
  return watchlist.value.filter((x) => x.kind === kind).length
}

function pickNewKind(val) {
  newKind.value = val
  kindTouched.value = true
}

function onNewTitleInput() {
  const s = newTitle.value.trim()
  if (!s) {
    kindTouched.value = false
    return
  }
  if (!kindTouched.value && (AV_CODE_RE.test(s) || FC2_CODE_RE.test(s))) {
    newKind.value = 'av'
  }
}

function syncChartPolling() {
  if (chartPollTimer) {
    window.clearInterval(chartPollTimer)
    chartPollTimer = null
  }
  if (activeTab.value === 'charts' && (chartCache.refreshing || chartBackfill.pending > 0)) {
    chartPollTimer = window.setInterval(() => loadCharts(false, true), 5000)
  }
}

async function loadCharts(openYear = false, silent = false) {
  if (!silent) chartLoading.value = true
  try {
    const res = await api.getCharts({
      year: chartYear.value,
      sort: chartSort.value,
      page: chartPage.value,
      show_marked: showMarked.value ? 'true' : '',
      open: openYear ? '1' : '',
    })
    charts.value = Array.isArray(res?.items) ? res.items : []
    chartTotal.value = Number(res?.total) || 0
    chartPageSize.value = Number(res?.page_size) || 20
    if (Array.isArray(res?.available_years) && res.available_years.length) {
      availableYears.value = res.available_years
    }
    chartCache.last_refreshed_at = res?.cache?.last_refreshed_at || ''
    chartCache.last_failure = res?.cache?.last_failure || ''
    chartCache.refreshing = Boolean(res?.cache?.refreshing)
    chartBackfill.pending = Number(res?.backfill?.pending) || 0
    chartBackfill.total = Number(res?.backfill?.total) || 0
    syncChartPolling()
  } catch (err) {
    if (!silent) emit('toast', { text: err?.message || '加载榜单失败', type: 'error' })
  } finally {
    if (!silent) chartLoading.value = false
  }
}

function onYearChanged() {
  chartPage.value = 1
  loadCharts(true, false)
}

function setChartSort(s) {
  if (chartSort.value === s) return
  chartSort.value = s
  chartPage.value = 1
  loadCharts(false, false)
}

function toggleShowMarked() {
  showMarked.value = !showMarked.value
  chartPage.value = 1
  loadCharts(false, false)
}

function goChartPage(p) {
  chartPage.value = p
  loadCharts(false, false)
}

async function triggerChartSync() {
  try {
    await api.refreshCharts(chartYear.value)
    emit('toast', { text: `已开始同步 ${chartYear.value} 年度榜单`, type: 'success' })
    await loadCharts(false, true)
  } catch (err) {
    emit('toast', { text: err?.message || '同步触发失败', type: 'error' })
  }
}

async function cancelChartSync() {
  try {
    await api.cancelChartsRefresh()
    await loadCharts(false, true)
  } catch (err) {
    emit('toast', { text: err?.message || '取消失败', type: 'error' })
  }
}

async function markChartItem(item, mark) {
  try {
    await api.markChart(item.douban_id, mark)
    await loadCharts(false, true)
  } catch (err) {
    emit('toast', { text: err?.message || '标记失败', type: 'error' })
  }
}

async function loadWatchlist() {
  wlLoading.value = true
  try {
    const res = await api.getWatchlist({ limit: 100 })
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
    kindTouched.value = false
    emit('toast', { text: '已加入想看片单', type: 'success' })
    await loadWatchlist()
  } catch (err) {
    emit('toast', { text: err?.message || '加入失败', type: 'error' })
  } finally {
    wlBusy.value = false
  }
}

async function retryEnrichment(id) {
  try {
    await api.retryWatchlist(id)
    await loadWatchlist()
  } catch (err) {
    emit('toast', { text: err?.message || '重试失败', type: 'error' })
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

async function loadWatched() {
  watchedLoading.value = true
  try {
    const res = await api.getWatched()
    watchedGroups.value = Array.isArray(res?.movies) ? res.movies : []
  } catch (err) {
    emit('toast', { text: err?.message || '加载观影记录失败', type: 'error' })
  } finally {
    watchedLoading.value = false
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
    activeTab.value = 'downloads'
    await loadDownloads()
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
    await loadDownloads()
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

function switchTab(key) {
  activeTab.value = key
  syncChartPolling()
  if (key === 'charts') loadCharts(true, false)
  else if (key === 'watchlist') loadWatchlist()
  else if (key === 'watched') loadWatched()
  else if (key === 'downloads') loadDownloads()
}

onMounted(() => loadCharts(true, false))
onBeforeUnmount(() => {
  if (chartPollTimer) window.clearInterval(chartPollTimer)
})
</script>

<style scoped>
.disc-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  margin-bottom: 22px;
  padding-bottom: 14px;
  border-bottom: 1px solid var(--border-hairline);
  flex-wrap: wrap;
}

.chart-controls {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.chart-status {
  font-size: 12px;
  color: var(--text-muted);
}

.chart-status.err {
  color: #f87171;
}

.select-pill {
  height: 32px;
  border-radius: 999px;
  padding: 0 12px;
  font-size: 12.5px;
}

.chart-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(380px, 1fr));
  gap: 14px;
}

.media-entry-card {
  display: flex;
  gap: 14px;
  padding: 13px;
  border-radius: var(--radius-md);
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  transition: border-color 0.16s ease, transform 0.16s ease;
}

.media-entry-card:hover {
  border-color: var(--border-strong);
}

.entry-poster {
  position: relative;
  width: 78px;
  height: 112px;
  border-radius: 9px;
  overflow: hidden;
  flex-shrink: 0;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.entry-poster img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.poster-fallback {
  width: 100%;
  height: 100%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 4px;
  color: var(--text-muted);
  font-size: 11px;
  font-weight: 600;
}

.rank-chip {
  position: absolute;
  top: 5px;
  left: 5px;
  padding: 2px 6px;
  border-radius: 4px;
  background: rgba(10, 12, 16, 0.75);
  color: #ffffff;
  font-size: 10.5px;
  font-weight: 700;
}

.entry-body {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.entry-head {
  display: flex;
  align-items: baseline;
  gap: 7px;
  min-width: 0;
}

.entry-title {
  margin: 0;
  font-size: 14.5px;
  font-weight: 650;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.entry-orig {
  font-size: 12px;
  color: var(--text-muted);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.entry-meta {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  color: var(--text-secondary);
  flex-wrap: wrap;
}

.rating-pill {
  color: var(--coral);
  font-weight: 700;
}

.kind-chip {
  padding: 1px 7px;
  border-radius: 999px;
  background: var(--amber-soft);
  color: var(--coral);
  font-size: 11px;
  font-weight: 600;
}

.inlib-chip {
  padding: 1px 7px;
  border-radius: 999px;
  background: var(--success);
  color: #0b0d12;
  font-size: 10.5px;
  font-weight: 700;
}

.entry-sub {
  margin: 0;
  font-size: 12px;
  color: var(--text-secondary);
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  overflow: hidden;
}

.entry-actions {
  margin-top: auto;
  display: flex;
  align-items: center;
  gap: 6px;
}

.mini-pill {
  height: 26px;
  padding: 0 10px;
  border-radius: 999px;
  font-size: 11.5px;
  font-weight: 550;
  color: var(--text-secondary);
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  transition: all 0.14s ease;
}

.mini-pill:hover {
  color: var(--text-primary);
  border-color: var(--border-strong);
}

.mini-pill.on {
  background: var(--coral);
  border-color: var(--coral);
  color: #ffffff;
}

.mini-pill.ghost-right {
  margin-left: auto;
}

.pager-row {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 14px;
  margin-top: 22px;
  font-size: 12.5px;
  color: var(--text-secondary);
}

.stack {
  display: flex;
  flex-direction: column;
  gap: 16px;
}

.composer-bar {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-wrap: wrap;
}

.composer-input {
  flex: 1;
  min-width: 220px;
  border-radius: 999px;
}

.wl-filter-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
}

.wl-search {
  width: 170px;
  height: 32px;
  border-radius: 999px;
}

.watched-wall {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(140px, 1fr));
  gap: 16px;
}

.watched-tile {
  display: flex;
  flex-direction: column;
  gap: 7px;
}

.watched-poster {
  aspect-ratio: 2 / 3;
  border-radius: 10px;
  overflow: hidden;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
}

.watched-poster img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.watched-title {
  font-size: 13px;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.full-w {
  width: 100%;
  border-radius: 999px;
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
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
}

.bt-card {
  border-radius: 12px;
  background: var(--bg-elevated);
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
  background: rgba(0, 0, 0, 0.16);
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
  background: rgba(0, 0, 0, 0.28);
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

.row-meta {
  display: flex;
  align-items: center;
  gap: 10px;
  margin-top: 5px;
  font-size: 12px;
  color: var(--text-secondary);
  flex-wrap: wrap;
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
  background: var(--bg-elevated);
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

.muted {
  color: var(--text-muted);
}
</style>
