<template>
  <div class="library-view">
    <header class="page-header">
      <div class="lib-head-left">
        <h1 class="page-title">片库</h1>
        <div class="segmented">
          <button
            type="button"
            class="seg-btn"
            :class="{ active: mediaKind === 'video' }"
            @click="switchKind('video')"
          >
            视频
          </button>
          <button
            type="button"
            class="seg-btn"
            :class="{ active: mediaKind === 'image' }"
            @click="switchKind('image')"
          >
            照片
          </button>
        </div>
        <span v-if="mediaKind === 'video' && totalCount > 0" class="section-count tabular">
          共 {{ totalCount }} 部
        </span>
      </div>

      <div class="lib-head-right">
        <div class="search-wrap">
          <Icon name="search" :size="15" class="search-icon" />
          <input
            v-model="keyword"
            class="input lib-search"
            :placeholder="mediaKind === 'video' ? '搜索片名、目录…' : '搜索照片名称…'"
            @input="debouncedReload"
          />
        </div>

        <select v-model="selectedTagId" class="select" @change="reload">
          <option value="">全部标签</option>
          <option v-for="t in tags" :key="t.id" :value="String(t.id)">{{ t.name }}</option>
        </select>

        <select v-model="sortMode" class="select" @change="reload">
          <template v-if="mediaKind === 'video'">
            <option value="added_desc">最近入库</option>
            <option value="recent_played">最近观看</option>
            <option value="rating_desc">评分最高</option>
            <option value="duration_desc">时长最长</option>
            <option value="name_asc">片名 A-Z</option>
          </template>
          <template v-else>
            <option value="taken_desc">拍摄时间</option>
            <option value="added_desc">最近入库</option>
            <option value="rating_desc">评分最高</option>
            <option value="size_desc">体积最大</option>
            <option value="name_asc">文件名</option>
          </template>
        </select>
      </div>
    </header>

    <!-- Status Filter Pills -->
    <div class="pill-bar lib-pills">
      <button
        v-for="pill in currentStatusPills"
        :key="pill.value"
        type="button"
        class="pill"
        :class="{ active: statusFilter === pill.value }"
        @click="selectStatus(pill.value)"
      >
        {{ pill.label }}
      </button>
    </div>

    <div v-if="errorMsg" class="error-banner lib-err">
      <span>{{ errorMsg }}</span>
      <button type="button" class="btn btn-secondary btn-sm" @click="reload">重试</button>
    </div>

    <!-- Video Poster Wall -->
    <template v-if="mediaKind === 'video'">
      <div v-if="loading && videos.length === 0" class="empty-state">加载影片中…</div>
      <div v-else-if="videos.length === 0" class="empty-state">
        <strong>没有找到匹配的影片</strong>
        试试切换筛选条件或清除关键词。
      </div>
      <div v-else class="poster-grid">
        <VideoCard
          v-for="v in videos"
          :key="v.id"
          :video="v"
          @select="$emit('open-video', v.id)"
        />
      </div>
    </template>

    <!-- Photo Wall -->
    <template v-else>
      <div v-if="loading && images.length === 0" class="empty-state">加载照片中…</div>
      <div v-else-if="images.length === 0" class="empty-state">
        <strong>没有找到匹配的照片</strong>
        试试切换筛选条件或添加图片扫描目录。
      </div>
      <div v-else class="photo-grid">
        <article
          v-for="(img, idx) in images"
          :key="img.id"
          class="photo-card"
          @click="openLightbox(idx)"
        >
          <img
            :src="mediaUrl.imageThumb(img.id)"
            :alt="img.name"
            loading="lazy"
            class="photo-thumb"
          />
          <div class="photo-overlay">
            <span v-if="img.favorite" class="photo-fav">
              <Icon name="heart" :size="13" filled />
            </span>
            <span class="photo-name">{{ img.name }}</span>
          </div>
        </article>
      </div>
    </template>

    <div v-if="hasMore" class="load-more-wrap">
      <button type="button" class="btn btn-secondary" :disabled="loading" @click="loadMore">
        {{ loading ? '加载中…' : '加载更多' }}
      </button>
    </div>

    <!-- Photo Lightbox -->
    <div v-if="activePhoto" class="lightbox-backdrop" @click.self="closeLightbox">
      <div class="lightbox-shell">
        <div class="lightbox-top">
          <div class="lb-title">
            <span>{{ activePhoto.name }}</span>
            <span class="lb-dim tabular">{{ activePhoto.width }}×{{ activePhoto.height }} · {{ formatBytes(activePhoto.size) }}</span>
          </div>
          <div class="lb-actions">
            <button
              type="button"
              class="btn btn-secondary btn-sm"
              @click="togglePhotoFavorite(activePhoto)"
            >
              <Icon name="heart" :size="14" :filled="activePhoto.favorite" />
              {{ activePhoto.favorite ? '已收藏' : '收藏' }}
            </button>
            <button type="button" class="btn btn-secondary btn-sm" @click="rotatePhoto(activePhoto)">
              <Icon name="rotate" :size="14" />
              旋转 90°
            </button>
            <button type="button" class="btn btn-danger btn-sm" @click="trashPhoto(activePhoto)">
              <Icon name="trash" :size="14" />
              移入废纸篓
            </button>
            <button type="button" class="btn btn-ghost btn-icon" @click="closeLightbox">
              <Icon name="x" :size="18" />
            </button>
          </div>
        </div>

        <div class="lightbox-stage">
          <button
            v-if="lightboxIndex > 0"
            type="button"
            class="lb-nav prev"
            @click="lightboxIndex--"
          >
            ‹
          </button>
          <img
            :src="mediaUrl.image(activePhoto.id) + (photoCacheBust[activePhoto.id] ? '?v=' + photoCacheBust[activePhoto.id] : '')"
            :alt="activePhoto.name"
            class="lightbox-img"
          />
          <button
            v-if="lightboxIndex < images.length - 1"
            type="button"
            class="lb-nav next"
            @click="lightboxIndex++"
          >
            ›
          </button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import { formatBytes } from '../utils/format'
import Icon from '../components/Icon.vue'
import VideoCard from '../components/VideoCard.vue'

const emit = defineEmits(['open-video', 'toast'])

const mediaKind = ref('video')
const statusFilter = ref('all')
const selectedTagId = ref('')
const sortMode = ref('added_desc')
const keyword = ref('')

const tags = ref([])
const videos = ref([])
const images = ref([])
const totalCount = ref(0)
const nextCursor = ref(null)
const hasMore = ref(false)
const loading = ref(false)
const errorMsg = ref('')

const lightboxIndex = ref(-1)
const photoCacheBust = ref({})
let debounceTimer = null

const videoStatusPills = [
  { value: 'all', label: '全部' },
  { value: 'unwatched', label: '未看' },
  { value: 'in_progress', label: '继续观看' },
  { value: 'watched', label: '已看' },
  { value: 'favorites', label: '收藏' },
]

const photoStatusPills = [
  { value: 'all', label: '全部' },
  { value: 'favorites', label: '收藏' },
]

const currentStatusPills = computed(() => (mediaKind.value === 'video' ? videoStatusPills : photoStatusPills))

const activePhoto = computed(() =>
  lightboxIndex.value >= 0 && lightboxIndex.value < images.value.length
    ? images.value[lightboxIndex.value]
    : null,
)

function switchKind(kind) {
  if (mediaKind.value === kind) return
  mediaKind.value = kind
  statusFilter.value = 'all'
  sortMode.value = kind === 'video' ? 'added_desc' : 'taken_desc'
  reload()
}

function selectStatus(val) {
  statusFilter.value = val
  reload()
}

function debouncedReload() {
  if (debounceTimer) window.clearTimeout(debounceTimer)
  debounceTimer = window.setTimeout(reload, 260)
}

async function loadTags() {
  try {
    const res = await api.getTags()
    tags.value = Array.isArray(res?.tags) ? res.tags : []
  } catch {
    tags.value = []
  }
}

async function fetchPage(append = false) {
  loading.value = true
  errorMsg.value = ''
  try {
    const tagIds = selectedTagId.value ? [Number(selectedTagId.value)] : []
    if (mediaKind.value === 'video') {
      const payload = {
        keyword: keyword.value.trim(),
        tag_ids: tagIds,
        sort_mode: sortMode.value,
        limit: 48,
        cursor: append ? nextCursor.value : null,
      }
      if (statusFilter.value === 'favorites') {
        payload.favorites_only = true
      } else if (statusFilter.value === 'unwatched' || statusFilter.value === 'watched' || statusFilter.value === 'in_progress') {
        payload.watch_state = statusFilter.value
      }
      const res = await api.queryVideos(payload)
      const list = Array.isArray(res?.videos) ? res.videos : []
      videos.value = append ? [...videos.value, ...list] : list
      totalCount.value = Number(res?.total) || videos.value.length
      nextCursor.value = res?.next_cursor || null
      hasMore.value = Boolean(res?.has_more)
    } else {
      const payload = {
        keyword: keyword.value.trim(),
        tag_ids: tagIds,
        favorite_only: statusFilter.value === 'favorites',
        sort_mode: sortMode.value,
        limit: 60,
        cursor: append ? nextCursor.value : null,
      }
      const res = await api.queryImages(payload)
      const list = Array.isArray(res?.images) ? res.images : []
      images.value = append ? [...images.value, ...list] : list
      nextCursor.value = res?.next_cursor || null
      hasMore.value = Boolean(res?.has_more)
    }
  } catch (err) {
    errorMsg.value = err?.message || '查询片库失败'
  } finally {
    loading.value = false
  }
}

function reload() {
  nextCursor.value = null
  fetchPage(false)
}

function loadMore() {
  if (!hasMore.value || loading.value) return
  fetchPage(true)
}

function openLightbox(idx) {
  lightboxIndex.value = idx
}

function closeLightbox() {
  lightboxIndex.value = -1
}

async function togglePhotoFavorite(img) {
  try {
    const res = await api.patchImage(img.id, { favorite: !img.favorite })
    if (res?.image) {
      images.value = images.value.map((x) => (x.id === img.id ? res.image : x))
    }
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

async function rotatePhoto(img) {
  try {
    const res = await api.rotateImage(img.id, 90)
    if (res?.image) {
      images.value = images.value.map((x) => (x.id === img.id ? res.image : x))
      photoCacheBust.value = { ...photoCacheBust.value, [img.id]: Date.now() }
    }
  } catch (err) {
    emit('toast', { text: err?.message || '旋转失败', type: 'error' })
  }
}

async function trashPhoto(img) {
  try {
    await api.trashImage(img.id, false)
    images.value = images.value.filter((x) => x.id !== img.id)
    if (lightboxIndex.value >= images.value.length) {
      lightboxIndex.value = images.value.length - 1
    }
    emit('toast', { text: '已移入废纸篓', type: 'success' })
  } catch (err) {
    emit('toast', { text: err?.message || '移入废纸篓失败', type: 'error' })
  }
}

function onKeyDown(e) {
  if (lightboxIndex.value < 0) return
  if (e.key === 'Escape') closeLightbox()
  else if (e.key === 'ArrowLeft' && lightboxIndex.value > 0) lightboxIndex.value--
  else if (e.key === 'ArrowRight' && lightboxIndex.value < images.value.length - 1) lightboxIndex.value++
}

function updateVideoInList(updated) {
  videos.value = videos.value.map((v) => (v.id === updated.id ? { ...v, ...updated } : v))
}

function removeVideoFromList(videoId) {
  videos.value = videos.value.filter((v) => v.id !== videoId)
  totalCount.value = Math.max(0, totalCount.value - 1)
}

defineExpose({ reload, updateVideoInList, removeVideoFromList })

onMounted(() => {
  loadTags()
  reload()
  window.addEventListener('keydown', onKeyDown)
})

onBeforeUnmount(() => {
  if (debounceTimer) window.clearTimeout(debounceTimer)
  window.removeEventListener('keydown', onKeyDown)
})
</script>

<style scoped>
.lib-head-left,
.lib-head-right {
  display: flex;
  align-items: center;
  gap: 12px;
  flex-wrap: wrap;
}

.lib-search {
  width: 220px;
}

.lib-pills {
  margin-bottom: 20px;
}

.lib-err {
  margin-bottom: 18px;
}

.load-more-wrap {
  display: flex;
  justify-content: center;
  margin-top: 28px;
}

.photo-card {
  position: relative;
  aspect-ratio: 4 / 3;
  border-radius: 12px;
  overflow: hidden;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  cursor: pointer;
  transition: transform 0.2s ease, border-color 0.2s ease;
}

.photo-card:hover {
  transform: translateY(-2px);
  border-color: var(--amber-border);
}

.photo-thumb {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.photo-overlay {
  position: absolute;
  inset: auto 0 0 0;
  padding: 22px 10px 8px;
  background: linear-gradient(0deg, rgba(11, 12, 16, 0.82), transparent);
  display: flex;
  align-items: center;
  gap: 6px;
}

.photo-fav {
  color: var(--amber);
  display: inline-flex;
}

.photo-name {
  font-size: 12px;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.lightbox-backdrop {
  position: fixed;
  inset: 0;
  background: rgba(5, 6, 9, 0.92);
  backdrop-filter: blur(18px);
  z-index: 130;
  display: flex;
  padding: 20px;
}

.lightbox-shell {
  width: 100%;
  height: 100%;
  display: flex;
  flex-direction: column;
}

.lightbox-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding-bottom: 14px;
}

.lb-title {
  display: flex;
  align-items: baseline;
  gap: 12px;
  font-size: 15px;
  font-weight: 600;
}

.lb-dim {
  font-size: 12px;
  color: var(--text-muted);
  font-weight: 400;
}

.lb-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.lightbox-stage {
  flex: 1;
  min-height: 0;
  position: relative;
  display: grid;
  place-items: center;
}

.lightbox-img {
  max-width: 100%;
  max-height: calc(100vh - 110px);
  border-radius: 12px;
  object-fit: contain;
}

.lb-nav {
  position: absolute;
  top: 50%;
  transform: translateY(-50%);
  width: 44px;
  height: 44px;
  border-radius: 999px;
  background: rgba(18, 20, 27, 0.8);
  border: 1px solid var(--border-strong);
  color: var(--text-primary);
  font-size: 24px;
  display: grid;
  place-items: center;
}

.lb-nav.prev {
  left: 12px;
}

.lb-nav.next {
  right: 12px;
}
</style>
