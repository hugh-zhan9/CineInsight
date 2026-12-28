<template>
  <div class="explore-view">
    <header class="page-header">
      <div class="exp-left">
        <h1 class="page-title">探索</h1>
        <div class="segmented">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: mode === 'gallery' }"
            @click="switchMode('gallery')"
          >
            随机画廊
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: mode === 'short' }"
            @click="switchMode('short')"
          >
            沉浸短片流
          </button>
        </div>
      </div>

      <div v-if="mode === 'gallery'" class="exp-right">
        <div class="pill-bar">
          <button
            v-for="s in scopes"
            :key="s.value"
            type="button"
            class="pill"
            :class="{ active: scope === s.value }"
            @click="changeScope(s.value)"
          >
            {{ s.label }}
          </button>
        </div>
        <button type="button" class="btn btn-primary btn-sm" :disabled="loading" @click="advanceGallery">
          <Icon name="refresh" :size="14" />
          换一批
        </button>
        <button type="button" class="btn btn-secondary btn-sm" :disabled="loading" @click="reshuffleGallery">
          新一轮
        </button>
      </div>

      <div v-else class="exp-right">
        <button type="button" class="btn btn-primary btn-sm" :disabled="shortLoading" @click="loadNextShort">
          下一条 →
        </button>
      </div>
    </header>

    <div v-if="errorMsg" class="error-banner exp-err">
      <span>{{ errorMsg }}</span>
    </div>

    <!-- Random Gallery Mode -->
    <template v-if="mode === 'gallery'">
      <div v-if="loading && galleryItems.length === 0" class="empty-state">正在准备随机画廊…</div>
      <div v-else-if="galleryItems.length === 0" class="empty-state">
        <strong>当前范围暂无可探索内容</strong>
        试试切换到「全部」或点击「新一轮」。
      </div>
      <div v-else class="gallery-grid">
        <article
          v-for="item in galleryItems"
          :key="item.id || item.item_key"
          class="gallery-card"
          @click="openGalleryItem(item)"
        >
          <img :src="item.thumb_path" :alt="item.title" loading="lazy" class="gallery-img" />
          <div class="gallery-scrim"></div>
          <div class="gallery-meta">
            <span class="gallery-kind">{{ item.kind === 'image' ? '照片' : '视频' }}</span>
            <span v-if="item.duration > 0" class="tabular">{{ formatDuration(item.duration) }}</span>
          </div>
          <div class="gallery-title">{{ item.title }}</div>
        </article>
      </div>
    </template>

    <!-- Short Feed Cinema Mode -->
    <template v-else>
      <div v-if="shortLoading && !shortItem" class="empty-state">正在抽取下一条短片…</div>
      <div v-else-if="shortItem" class="short-stage">
        <div class="short-viewport">
          <video
            v-if="shortItem.media_kind === 'video'"
            :key="shortItem.id"
            class="short-media"
            controls
            autoplay
            loop
            playsinline
            crossorigin="use-credentials"
            :src="mediaUrl.video(shortItem.id)"
          ></video>
          <img
            v-else
            :key="shortItem.id"
            class="short-media"
            :src="mediaUrl.image(shortItem.id)"
            :alt="shortItem.name"
          />
        </div>

        <aside class="short-aside">
          <div class="short-kicker">
            <span class="status-badge amber">{{ shortItem.media_kind === 'video' ? '短片' : '照片' }}</span>
            <span v-if="shortItem.duration > 0" class="tabular">{{ formatDuration(shortItem.duration) }}</span>
          </div>
          <h2 class="short-title">{{ shortItem.name }}</h2>
          <p v-if="shortItem.description" class="short-desc">{{ shortItem.description }}</p>

          <div v-if="shortItem.tags?.length" class="short-tags">
            <span v-for="t in shortItem.tags" :key="t.id" class="tag-chip">{{ t.name }}</span>
          </div>

          <div class="short-controls">
            <button
              type="button"
              class="btn btn-secondary"
              @click="toggleShortFavorite"
            >
              <Icon name="heart" :size="15" :filled="shortItem.favorited" />
              {{ shortItem.favorited ? '已收藏' : '收藏' }}
            </button>
            <button
              v-if="shortItem.media_kind === 'video'"
              type="button"
              class="btn btn-secondary"
              @click="$emit('open-video', shortItem.id)"
            >
              查看详情
            </button>
            <button type="button" class="btn btn-primary" :disabled="shortLoading" @click="loadNextShort">
              下一条
            </button>
          </div>
        </aside>
      </div>
    </template>

    <!-- Inline Photo Preview for Gallery Images -->
    <div v-if="previewImage" class="modal-backdrop" @click.self="previewImage = null">
      <div class="img-preview-box">
        <img :src="previewImage.media_path" :alt="previewImage.title" class="img-preview-el" />
        <div class="img-preview-bar">
          <span>{{ previewImage.title }}</span>
          <button type="button" class="btn btn-secondary btn-sm" @click="previewImage = null">关闭</button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { onMounted, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import { formatDuration } from '../utils/format'
import Icon from '../components/Icon.vue'

const emit = defineEmits(['open-video', 'toast'])

const mode = ref('gallery')
const scope = ref('all')
const loading = ref(false)
const errorMsg = ref('')
const galleryItems = ref([])
const sessionId = ref('')
const previewImage = ref(null)

const shortItem = ref(null)
const shortLoading = ref(false)
const seenShortRefs = ref([])

const scopes = [
  { value: 'all', label: '全部' },
  { value: 'video', label: '视频' },
  { value: 'image', label: '照片' },
  { value: 'favorites', label: '收藏' },
]

async function loadGallery() {
  loading.value = true
  errorMsg.value = ''
  try {
    const res = await api.openExplore(scope.value)
    sessionId.value = res?.session_id || ''
    galleryItems.value = Array.isArray(res?.items) ? res.items : []
  } catch (err) {
    errorMsg.value = err?.message || '打开探索失败'
  } finally {
    loading.value = false
  }
}

async function advanceGallery() {
  loading.value = true
  errorMsg.value = ''
  try {
    const itemKeys = galleryItems.value.map((i) => i.item_key || i.id).filter(Boolean)
    const res = await api.updateExplore({
      scope: scope.value,
      session_id: sessionId.value,
      action: 'advance',
      item_keys: itemKeys,
    })
    sessionId.value = res?.session_id || sessionId.value
    galleryItems.value = Array.isArray(res?.items) ? res.items : []
  } catch (err) {
    errorMsg.value = err?.message || '换一批失败'
  } finally {
    loading.value = false
  }
}

async function reshuffleGallery() {
  loading.value = true
  errorMsg.value = ''
  try {
    const res = await api.updateExplore({
      scope: scope.value,
      session_id: sessionId.value,
      action: 'reshuffle',
    })
    sessionId.value = res?.session_id || sessionId.value
    galleryItems.value = Array.isArray(res?.items) ? res.items : []
  } catch (err) {
    errorMsg.value = err?.message || '重置探索轮次失败'
  } finally {
    loading.value = false
  }
}

function changeScope(nextScope) {
  scope.value = nextScope
  loadGallery()
}

function openGalleryItem(item) {
  if (item.kind === 'video') {
    emit('open-video', item.item_id)
  } else {
    previewImage.value = item
  }
}

async function loadNextShort() {
  shortLoading.value = true
  errorMsg.value = ''
  try {
    const exclude = seenShortRefs.value.slice(-30).join(',')
    const res = await api.getShortFeedNext({ scope: 'all', exclude })
    shortItem.value = res
    if (res?.media_kind && res?.id) {
      seenShortRefs.value = [...seenShortRefs.value, `${res.media_kind}:${res.id}`]
    }
  } catch (err) {
    errorMsg.value = err?.message || '暂无更多可播放的短片'
  } finally {
    shortLoading.value = false
  }
}

async function toggleShortFavorite() {
  if (!shortItem.value) return
  const next = !shortItem.value.favorited
  try {
    if (shortItem.value.media_kind === 'video') {
      await api.patchVideo(shortItem.value.id, { favorite: next })
    } else {
      await api.patchImage(shortItem.value.id, { favorite: next })
    }
    shortItem.value = { ...shortItem.value, favorited: next }
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

function switchMode(next) {
  mode.value = next
  if (next === 'short' && !shortItem.value) {
    loadNextShort()
  }
}

onMounted(loadGallery)
</script>

<style scoped>
.exp-left,
.exp-right {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.exp-err {
  margin-bottom: 18px;
}

.gallery-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(236px, 1fr));
  gap: 16px;
}

.gallery-card {
  position: relative;
  aspect-ratio: 4 / 3;
  border-radius: 14px;
  overflow: hidden;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  cursor: pointer;
  transition: transform 0.2s ease, border-color 0.2s ease;
}

.gallery-card:hover {
  transform: translateY(-3px);
  border-color: var(--amber-border);
}

.gallery-img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.gallery-scrim {
  position: absolute;
  inset: 0;
  background: linear-gradient(0deg, rgba(11, 12, 16, 0.86) 0%, transparent 55%);
}

.gallery-meta {
  position: absolute;
  top: 9px;
  left: 9px;
  right: 9px;
  display: flex;
  justify-content: space-between;
  font-size: 11px;
  color: var(--text-primary);
}

.gallery-kind {
  padding: 2px 7px;
  border-radius: 5px;
  background: rgba(11, 12, 16, 0.72);
  border: 1px solid rgba(255, 255, 255, 0.12);
}

.gallery-title {
  position: absolute;
  left: 11px;
  right: 11px;
  bottom: 10px;
  font-size: 13px;
  font-weight: 560;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.short-stage {
  display: grid;
  grid-template-columns: minmax(0, 1.35fr) minmax(280px, 0.65fr);
  gap: 24px;
  align-items: start;
}

.short-viewport {
  background: #000;
  border-radius: 18px;
  border: 1px solid var(--border-strong);
  overflow: hidden;
  aspect-ratio: 16 / 10;
  display: grid;
  place-items: center;
}

.short-media {
  width: 100%;
  height: 100%;
  object-fit: contain;
}

.short-aside {
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  border-radius: 18px;
  padding: 22px;
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.short-kicker {
  display: flex;
  align-items: center;
  gap: 10px;
  font-size: 12.5px;
  color: var(--text-secondary);
}

.short-title {
  margin: 0;
  font-size: 19px;
  font-weight: 650;
  line-height: 1.35;
}

.short-desc {
  margin: 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.short-tags {
  display: flex;
  flex-wrap: wrap;
  gap: 7px;
}

.short-controls {
  display: flex;
  flex-wrap: wrap;
  gap: 9px;
  margin-top: 6px;
}

.img-preview-box {
  max-width: 90vw;
  max-height: 90vh;
  background: var(--bg-elevated);
  border: 1px solid var(--border-strong);
  border-radius: 16px;
  overflow: hidden;
  display: flex;
  flex-direction: column;
}

.img-preview-el {
  max-width: 88vw;
  max-height: 78vh;
  object-fit: contain;
  background: #000;
}

.img-preview-bar {
  padding: 12px 16px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

@media (max-width: 900px) {
  .short-stage {
    grid-template-columns: 1fr;
  }
}
</style>
