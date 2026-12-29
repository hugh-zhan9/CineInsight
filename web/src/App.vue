<template>
  <div v-if="authChecking" class="boot-screen">
    <div class="boot-brand">
      <img src="/favicon.svg" alt="析微影策" class="boot-icon" />
      <div class="boot-mark">析微影策</div>
    </div>
  </div>

  <div v-else-if="authError" class="boot-screen">
    <div class="boot-error-card">
      <img src="/favicon.svg" alt="析微影策" class="boot-icon" />
      <div class="boot-mark">析微影策</div>
      <p class="boot-error-msg">{{ authError }}</p>
      <button type="button" class="btn btn-primary" @click="checkAuth">重试连接</button>
    </div>
  </div>

  <LoginGate
    v-else-if="needsLogin"
    :pin-required="authState.pin_required"
    :token-required="authState.token_required"
    :server-name="authState.server_name"
    @authenticated="onAuthenticated"
  />

  <div v-else class="app-shell">
    <!-- STARVEIL Frameless Seamless Top Navigation Bar -->
    <header class="top-nav" :class="{ 'on-hero': currentView === 'home' && !isPageScrolled }">
      <div class="top-nav-left">
        <button type="button" class="brand-btn" @click="navigate('home')">
          <img src="/favicon.svg" alt="" class="brand-icon-img" />
          <span class="brand-name">析微影策</span>
        </button>

        <nav class="top-tabs">
          <button
            v-for="tab in primaryTabs"
            :key="tab.key"
            type="button"
            class="top-tab"
            :class="{ active: currentView === tab.key }"
            @click="navigate(tab.key)"
          >
            {{ tab.label }}
          </button>
        </nav>
      </div>

      <div class="top-actions">
        <button type="button" class="top-icon-btn" title="快速搜索" @click="openQuickSearch">
          <Icon name="search" :size="16" />
        </button>

        <button
          type="button"
          class="top-icon-btn"
          :class="{ active: currentView === 'inbox' }"
          title="整理台"
          @click="navigate('inbox')"
        >
          <Icon name="sparkles" :size="16" />
          <span v-if="activeTaskCount > 0" class="icon-dot"></span>
        </button>

        <button
          type="button"
          class="top-icon-btn"
          :title="theme === 'dark' ? '切换浅色外观' : '切换深色外观'"
          @click="toggleTheme"
        >
          <Icon :name="theme === 'dark' ? 'sun' : 'moon'" :size="16" />
        </button>

        <button type="button" class="top-icon-btn" title="立即扫描片库与图库" @click="triggerQuickScan">
          <Icon name="bell" :size="16" />
          <span v-if="activeTaskCount > 0" class="icon-dot"></span>
        </button>

        <button
          type="button"
          class="top-icon-btn"
          :class="{ active: currentView === 'settings' }"
          :title="authState.server_name ? `设置 · ${authState.server_name}` : '设置'"
          @click="navigate('settings')"
        >
          <Icon name="settings" :size="16" />
          <span class="status-dot"></span>
        </button>
      </div>
    </header>

    <main class="main-stage" :class="{ 'is-home': currentView === 'home' }">
      <HomeView
        v-if="currentView === 'home'"
        ref="homeRef"
        @open-video="openVideo"
        @navigate="onHomeNavigate"
        @toast="pushToast"
      />
      <LibraryView
        v-else-if="currentView === 'library'"
        key="lib-video"
        ref="libraryRef"
        locked-kind="video"
        :initial-filter="pendingLibraryFilter"
        @open-video="openVideo"
        @toast="pushToast"
      />
      <LibraryView
        v-else-if="currentView === 'photos'"
        key="lib-photo"
        ref="libraryRef"
        locked-kind="image"
        @open-video="openVideo"
        @toast="pushToast"
      />
      <ExploreView
        v-else-if="currentView === 'explore'"
        @open-video="openVideo"
        @toast="pushToast"
      />
      <PeopleCollectionsView
        v-else-if="currentView === 'people'"
        @open-video="openVideo"
        @toast="pushToast"
      />
      <DiscoverDownloadsView
        v-else-if="currentView === 'discover'"
        @toast="pushToast"
      />
      <InboxTasksView
        v-else-if="currentView === 'inbox'"
        ref="inboxRef"
        @open-video="openVideo"
        @toast="pushToast"
      />
      <SettingsView
        v-else-if="currentView === 'settings'"
        @toast="pushToast"
      />
    </main>

    <!-- Spotlight Quick Search Modal -->
    <div v-if="searchOpen" class="modal-backdrop" @click.self="searchOpen = false">
      <div class="modal-card quick-search-card">
        <div class="qs-head">
          <Icon name="search" :size="17" class="qs-icon" />
          <input
            ref="searchInputRef"
            v-model="searchQuery"
            class="qs-input"
            placeholder="搜索影片标题或标签…"
            @input="onSearchInput"
          />
          <button type="button" class="btn btn-ghost btn-sm" @click="searchOpen = false">关闭</button>
        </div>
        <div class="qs-body">
          <div v-if="searching" class="qs-empty">检索中…</div>
          <div v-else-if="!searchQuery.trim()" class="qs-empty">输入关键词即时检索片库</div>
          <div v-else-if="searchResults.length === 0" class="qs-empty">未找到匹配影片</div>
          <button
            v-for="v in searchResults"
            :key="v.id"
            type="button"
            class="qs-row"
            @click="selectSearchResult(v.id)"
          >
            <img :src="mediaUrl.videoPoster(v.id, 'thumb')" alt="" class="qs-thumb" />
            <div class="qs-meta">
              <div class="qs-title">{{ videoDisplayTitle(v) }}</div>
              <div class="qs-sub tabular">{{ formatDuration(v.duration) }}</div>
            </div>
            <Icon name="play" :size="15" class="qs-play" />
          </button>
        </div>
      </div>
    </div>

    <VideoDetailModal
      v-if="activeVideoId"
      :video-id="activeVideoId"
      @close="onDetailClosed"
      @open-video="openVideo"
      @updated="onVideoUpdated"
      @trashed="onVideoTrashed"
      @toast="pushToast"
    />

    <div class="toast-stack" aria-live="polite">
      <div v-for="t in toasts" :key="t.id" class="toast" :class="t.type">
        {{ t.text }}
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { api, connectEvents, mediaUrl } from './api/client'
import { formatDuration, videoDisplayTitle } from './utils/format'
import Icon from './components/Icon.vue'
import LoginGate from './components/LoginGate.vue'
import VideoDetailModal from './components/VideoDetailModal.vue'
import HomeView from './views/HomeView.vue'
import LibraryView from './views/LibraryView.vue'
import ExploreView from './views/ExploreView.vue'
import PeopleCollectionsView from './views/PeopleCollectionsView.vue'
import DiscoverDownloadsView from './views/DiscoverDownloadsView.vue'
import InboxTasksView from './views/InboxTasksView.vue'
import SettingsView from './views/SettingsView.vue'

const primaryTabs = [
  { key: 'home', label: '首页' },
  { key: 'library', label: '片库' },
  { key: 'photos', label: '图库' },
  { key: 'explore', label: '探索' },
  { key: 'people', label: '专题' },
  { key: 'discover', label: '榜单' },
]

const authChecking = ref(true)
const authError = ref('')
const authState = reactive({
  pin_required: false,
  token_required: false,
  authenticated: false,
  server_name: '',
})

const currentView = ref('home')
const pendingLibraryFilter = ref('all')
const activeVideoId = ref(0)
const activeTaskCount = ref(0)
const toasts = ref([])
const theme = ref(localStorage.getItem('cineinsight.web.theme') === 'light' ? 'light' : 'dark')

const searchOpen = ref(false)
const searchQuery = ref('')
const searchResults = ref([])
const searching = ref(false)
const searchInputRef = ref(null)
let searchTimer = null

const homeRef = ref(null)
const libraryRef = ref(null)
const inboxRef = ref(null)

let disconnectSSE = null
let toastSeq = 0

const needsLogin = computed(
  () => (authState.pin_required || authState.token_required) && !authState.authenticated,
)

function applyTheme(val) {
  theme.value = val
  document.documentElement.setAttribute('data-theme', val)
  localStorage.setItem('cineinsight.web.theme', val)
}

function toggleTheme() {
  applyTheme(theme.value === 'dark' ? 'light' : 'dark')
}

function navigate(view, filter = 'all') {
  pendingLibraryFilter.value = filter
  currentView.value = view
  window.scrollTo({ top: 0 })
  isPageScrolled.value = false
}

function onHomeNavigate({ view, filter }) {
  navigate(view, filter || 'all')
}

function pushToast({ text, type = 'info' }) {
  if (!text) return
  const id = ++toastSeq
  toasts.value = [...toasts.value, { id, text, type }]
  window.setTimeout(() => {
    toasts.value = toasts.value.filter((t) => t.id !== id)
  }, 3200)
}

async function triggerQuickScan() {
  try {
    await api.triggerTaskAction({ action: 'scan_videos' })
    await api.triggerTaskAction({ action: 'scan_images' }).catch(() => {})
    pushToast({ text: '已触发片库与图库增量扫描', type: 'success' })
  } catch (err) {
    pushToast({ text: err?.message || '扫描触发失败', type: 'error' })
  }
}

function openQuickSearch() {
  searchOpen.value = true
  nextTick(() => searchInputRef.value?.focus())
}

function onSearchInput() {
  if (searchTimer) window.clearTimeout(searchTimer)
  const q = searchQuery.value.trim()
  if (!q) {
    searchResults.value = []
    return
  }
  searchTimer = window.setTimeout(async () => {
    searching.value = true
    try {
      const res = await api.queryVideos({ keyword: q, limit: 20 })
      searchResults.value = Array.isArray(res?.videos) ? res.videos : []
    } catch {
      searchResults.value = []
    } finally {
      searching.value = false
    }
  }, 220)
}

function selectSearchResult(videoId) {
  searchOpen.value = false
  openVideo(videoId)
}

function startEvents() {
  disconnectSSE?.()
  disconnectSSE = connectEvents({
    onTasks: (payload) => {
      if (typeof payload?.active_count === 'number') {
        activeTaskCount.value = payload.active_count
      }
    },
    onMediaState: () => {
      if (currentView.value === 'home') homeRef.value?.refresh?.()
      if (currentView.value === 'inbox') inboxRef.value?.refresh?.()
    },
  })
}

async function checkAuth() {
  authChecking.value = true
  authError.value = ''
  try {
    const res = await api.getAuthStatus()
    authState.pin_required = Boolean(res?.pin_required)
    authState.token_required = Boolean(res?.token_required)
    authState.authenticated = Boolean(res?.authenticated)
    authState.server_name = res?.server_name || ''
    if (!needsLogin.value) {
      startEvents()
    }
  } catch (err) {
    authState.authenticated = false
    authError.value = err?.message || '无法连接到析微影策服务端'
  } finally {
    authChecking.value = false
  }
}

function onUnauthorized() {
  disconnectSSE?.()
  disconnectSSE = null
  activeVideoId.value = 0
  authState.authenticated = false
  checkAuth()
}

function onAuthenticated() {
  authState.authenticated = true
  startEvents()
}

function openVideo(id) {
  activeVideoId.value = Number(id) || 0
}

function onDetailClosed() {
  activeVideoId.value = 0
  if (currentView.value === 'home') homeRef.value?.refresh?.()
}

function onVideoUpdated(updated) {
  libraryRef.value?.updateVideoInList?.(updated)
  if (currentView.value === 'home') homeRef.value?.refresh?.()
}

function onVideoTrashed(videoId) {
  libraryRef.value?.removeVideoFromList?.(videoId)
  if (currentView.value === 'home') homeRef.value?.refresh?.()
}

function onGlobalKeyDown(e) {
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
    e.preventDefault()
    openQuickSearch()
  } else if (e.key === 'Escape' && searchOpen.value) {
    searchOpen.value = false
  }
}

const isPageScrolled = ref(false)

function onWindowScroll() {
  isPageScrolled.value = window.scrollY > 36
}

onMounted(() => {
  applyTheme(theme.value)
  onWindowScroll()
  window.addEventListener('scroll', onWindowScroll, { passive: true })
  window.addEventListener('cineinsight:unauthorized', onUnauthorized)
  window.addEventListener('keydown', onGlobalKeyDown)
  checkAuth()
})
onBeforeUnmount(() => {
  window.removeEventListener('scroll', onWindowScroll)
  window.removeEventListener('cineinsight:unauthorized', onUnauthorized)
  window.removeEventListener('keydown', onGlobalKeyDown)
  disconnectSSE?.()
})
</script>

<style scoped>
.boot-screen {
  min-height: 100vh;
  display: grid;
  place-items: center;
  background: var(--bg-obsidian);
}

.boot-brand {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 14px;
}

.boot-icon {
  width: 52px;
  height: 52px;
  border-radius: 12px;
  box-shadow: 0 10px 28px rgba(0, 0, 0, 0.45);
}

.boot-mark {
  font-size: 16px;
  font-weight: 700;
  letter-spacing: 0.14em;
  color: var(--text-primary);
}

.boot-error-card {
  width: 100%;
  max-width: 380px;
  padding: 32px 28px;
  border-radius: 20px;
  background: var(--bg-elevated);
  border: 1px solid var(--border-strong);
  text-align: center;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 14px;
}

.boot-error-msg {
  margin: 0;
  font-size: 13px;
  color: var(--text-secondary);
}

.quick-search-card {
  max-width: 560px;
}

.qs-head {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 14px 18px;
  border-bottom: 1px solid var(--border-hairline);
}

.qs-icon {
  color: var(--text-muted);
  flex-shrink: 0;
}

.qs-input {
  flex: 1;
  border: none;
  background: transparent;
  font-size: 15.5px;
  outline: none;
  color: var(--text-primary);
}

.qs-body {
  max-height: 360px;
  overflow-y: auto;
  padding: 8px;
}

.qs-empty {
  padding: 44px 16px;
  text-align: center;
  color: var(--text-muted);
  font-size: 13px;
}

.qs-row {
  width: 100%;
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 8px 10px;
  border-radius: 10px;
  text-align: left;
  transition: background 0.14s ease;
}

.qs-row:hover {
  background: var(--bg-surface-hover);
}

.qs-thumb {
  width: 84px;
  height: 48px;
  border-radius: 6px;
  object-fit: cover;
  background: var(--bg-surface);
  flex-shrink: 0;
}

.qs-meta {
  flex: 1;
  min-width: 0;
}

.qs-title {
  font-size: 13.5px;
  font-weight: 600;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.qs-sub {
  font-size: 11.5px;
  color: var(--text-muted);
  margin-top: 2px;
}

.qs-play {
  color: var(--text-muted);
}
</style>
