<template>
  <div v-if="authChecking" class="boot-screen">
    <div class="boot-mark">析微影策</div>
  </div>

  <div v-else-if="authError" class="boot-screen">
    <div class="boot-error-card">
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
    <aside class="sidebar">
      <div class="brand">
        <div class="brand-mark">
          <Icon name="play" :size="16" />
        </div>
        <div class="brand-text">
          <div class="brand-title">析微影策</div>
          <div class="brand-sub">CineInsight</div>
        </div>
      </div>

      <nav class="nav-list">
        <button
          v-for="item in navItems"
          :key="item.key"
          type="button"
          class="nav-item"
          :class="{ active: currentView === item.key }"
          @click="currentView = item.key"
        >
          <Icon :name="item.icon" :size="17" />
          <span class="nav-label">{{ item.label }}</span>
          <span v-if="item.key === 'inbox' && activeTaskCount > 0" class="nav-badge">
            {{ activeTaskCount }}
          </span>
        </button>
      </nav>

      <div class="sidebar-footer">
        <button
          type="button"
          class="nav-item"
          :class="{ active: currentView === 'settings' }"
          @click="currentView = 'settings'"
        >
          <Icon name="settings" :size="17" />
          <span class="nav-label">设置</span>
        </button>

        <div class="server-pill">
          <span class="pulse-dot" :class="{ busy: activeTaskCount > 0 }"></span>
          <span class="server-name-text">{{ authState.server_name || '本机引擎' }}</span>
        </div>
      </div>
    </aside>

    <main class="main-stage">
      <HomeView
        v-if="currentView === 'home'"
        ref="homeRef"
        @open-video="openVideo"
        @toast="pushToast"
      />
      <LibraryView
        v-else-if="currentView === 'library'"
        ref="libraryRef"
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

    <VideoDetailModal
      v-if="activeVideoId"
      :video-id="activeVideoId"
      @close="activeVideoId = 0"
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
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { api, connectEvents } from './api/client'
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

const navItems = [
  { key: 'home', label: '首页', icon: 'home' },
  { key: 'library', label: '片库', icon: 'film' },
  { key: 'explore', label: '探索', icon: 'compass' },
  { key: 'people', label: '人物与合集', icon: 'users' },
  { key: 'discover', label: '找片与下载', icon: 'download' },
  { key: 'inbox', label: '整理台', icon: 'inbox' },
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
const activeVideoId = ref(0)
const activeTaskCount = ref(0)
const toasts = ref([])

const homeRef = ref(null)
const libraryRef = ref(null)
const inboxRef = ref(null)

let disconnectSSE = null
let toastSeq = 0

const needsLogin = computed(
  () => (authState.pin_required || authState.token_required) && !authState.authenticated,
)

function pushToast({ text, type = 'info' }) {
  if (!text) return
  const id = ++toastSeq
  toasts.value = [...toasts.value, { id, text, type }]
  window.setTimeout(() => {
    toasts.value = toasts.value.filter((t) => t.id !== id)
  }, 3200)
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
    authError.value = err?.message || '无法连接到析微影策服务端，请确认服务已启动'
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

function onVideoUpdated(updated) {
  libraryRef.value?.updateVideoInList?.(updated)
}

function onVideoTrashed(videoId) {
  libraryRef.value?.removeVideoFromList?.(videoId)
  if (currentView.value === 'home') homeRef.value?.refresh?.()
}

onMounted(() => {
  window.addEventListener('cineinsight:unauthorized', onUnauthorized)
  checkAuth()
})
onBeforeUnmount(() => {
  window.removeEventListener('cineinsight:unauthorized', onUnauthorized)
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

.boot-mark {
  font-size: 16px;
  font-weight: 600;
  letter-spacing: 0.14em;
  color: var(--amber);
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
</style>
