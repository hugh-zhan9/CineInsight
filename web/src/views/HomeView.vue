<template>
  <div class="home-view">
    <div v-if="loading && !homeData" class="home-loading">加载中…</div>

    <div v-else-if="errorMsg" class="home-err-wrap">
      <div class="error-banner">
        <span>{{ errorMsg }}</span>
        <button type="button" class="btn btn-secondary btn-sm" @click="loadHome">重试</button>
      </div>
    </div>

    <template v-else-if="homeData">
      <!-- 1. STARVEIL 100% Edge-to-Edge Full-Bleed Hero Carousel -->
      <section
        v-if="activeHero"
        class="starveil-hero"
        @mouseenter="heroHovered = true"
        @mouseleave="heroHovered = false"
      >
        <img
          :src="mediaUrl.videoPoster(activeHero.id, 'thumb')"
          alt=""
          class="hero-underlay"
        />
        <img
          :key="activeHero.id"
          :src="mediaUrl.videoFrame(activeHero.id, heroTargetMs(activeHero), 1280)"
          :alt="videoDisplayTitle(activeHero)"
          class="hero-hd-frame"
        />
        <div class="hero-scrim-leading"></div>
        <div class="hero-scrim-bottom"></div>

        <div class="hero-foreground">
          <div class="hero-copy">
            <span class="hero-eyebrow">{{ isVideoResumable(activeHero) ? '继续放映' : '精选推荐' }}</span>
            <h1 class="hero-heading">{{ videoDisplayTitle(activeHero) }}</h1>
            <p v-if="heroMetaLine" class="hero-meta tabular">{{ heroMetaLine }}</p>

            <div class="hero-cta-row">
              <button type="button" class="hero-btn-play" @click="$emit('open-video', activeHero.id)">
                <Icon name="play" :size="14" />
                <span>{{ isVideoResumable(activeHero) ? '继续播放' : '播放' }}</span>
              </button>

              <button type="button" class="hero-btn-glass" @click="$emit('open-video', activeHero.id)">
                <span>影片详情</span>
                <Icon name="arrow-up-right" :size="14" />
              </button>

              <button
                type="button"
                class="hero-btn-circle"
                :class="{ fav: activeHero.favorite }"
                :title="activeHero.favorite ? '取消收藏' : '收藏'"
                @click="toggleHeroFavorite(activeHero)"
              >
                <Icon name="heart" :size="16" :filled="Boolean(activeHero.favorite)" />
              </button>
            </div>
          </div>

          <div v-if="heroSlides.length > 1" class="hero-arrows-pair">
            <button type="button" class="hero-arrow" aria-label="上一部" @click="prevHero">
              <Icon name="chevron-left" :size="16" />
            </button>
            <button type="button" class="hero-arrow" aria-label="下一部" @click="nextHero">
              <Icon name="chevron-right" :size="16" />
            </button>
          </div>
        </div>

        <div v-if="heroSlides.length > 1" class="hero-dots">
          <button
            v-for="(slide, idx) in heroSlides"
            :key="slide.id"
            type="button"
            class="hero-dot"
            :class="{ active: idx === safeHeroIndex }"
            @click="heroIndex = idx"
          ></button>
        </div>
      </section>

      <!-- Empty Library Full-Bleed Welcome Hero -->
      <section v-else class="starveil-hero empty-hero">
        <div class="empty-backdrop"></div>
        <div class="hero-scrim-leading"></div>
        <div class="hero-scrim-bottom"></div>
        <div class="hero-copy">
          <h1 class="hero-heading">添加媒体目录</h1>
          <div class="hero-cta-row">
            <button
              type="button"
              class="hero-btn-play"
              @click="$emit('navigate', { view: 'settings' })"
            >
              <Icon name="plus" :size="15" />
              <span>前往设置添加目录</span>
            </button>
          </div>
        </div>
      </section>

      <!-- 2. Dedicated Stacked Horizontal Shelves (Zero unnecessary secondary descriptions) -->
      <div v-if="hasAnyMedia" class="home-shelves">
        <!-- 继续观看 -->
        <section class="section-block">
          <div class="section-header">
            <h2 class="section-title">继续观看</h2>
            <button
              v-if="continueWatching.length > 0"
              type="button"
              class="btn btn-secondary btn-sm"
              @click="$emit('navigate', { view: 'library', filter: 'continue_watching' })"
            >
              <span>查看全部</span>
              <Icon name="chevron-right" :size="13" />
            </button>
          </div>
          <PosterRail v-if="continueWatching.length > 0">
            <VideoCard
              v-for="v in continueWatching"
              :key="v.id"
              :video="v"
              :subtitle="resumeSubtitleText(v)"
              @select="$emit('open-video', v.id)"
            />
          </PosterRail>
          <div v-else class="continue-empty-strip">
            <Icon name="play" :size="13" />
            <span>暂无播放记录</span>
          </div>
        </section>

        <!-- 今晚看什么 -->
        <section v-if="tonight.length > 0" class="section-block">
          <div class="section-header">
            <h2 class="section-title">今晚看什么</h2>
            <button
              type="button"
              class="btn btn-secondary btn-sm"
              :disabled="refreshingTonight"
              @click="refreshTonight"
            >
              <Icon name="refresh" :size="13" />
              <span>{{ refreshingTonight ? '刷新中…' : '换一批' }}</span>
            </button>
          </div>
          <PosterRail>
            <VideoCard
              v-for="item in tonight"
              :key="item.video.id"
              :video="item.video"
              @select="$emit('open-video', item.video.id)"
            />
          </PosterRail>
        </section>

        <!-- 最近添加 -->
        <section v-if="recentlyAdded.length > 0" class="section-block">
          <div class="section-header">
            <h2 class="section-title">最近添加</h2>
            <button
              type="button"
              class="btn btn-secondary btn-sm"
              @click="$emit('navigate', { view: 'library', filter: 'all' })"
            >
              <span>全部片库</span>
              <Icon name="chevron-right" :size="13" />
            </button>
          </div>
          <PosterRail>
            <VideoCard
              v-for="v in recentlyAdded"
              :key="v.id"
              :video="v"
              @select="$emit('open-video', v.id)"
            />
          </PosterRail>
        </section>

        <!-- 我的收藏 -->
        <section v-if="favorites.length > 0" class="section-block">
          <div class="section-header">
            <h2 class="section-title">我的收藏</h2>
          </div>
          <PosterRail>
            <VideoCard
              v-for="v in favorites"
              :key="v.id"
              :video="v"
              @select="$emit('open-video', v.id)"
            />
          </PosterRail>
        </section>

        <!-- 图库精选 -->
        <section v-if="recentPhotos.length > 0" class="section-block">
          <div class="section-header">
            <h2 class="section-title">图库精选</h2>
            <button
              type="button"
              class="btn btn-secondary btn-sm"
              @click="$emit('navigate', { view: 'photos' })"
            >
              <Icon name="photo" :size="13" />
              <span>打开图库</span>
            </button>
          </div>
          <div class="photo-grid">
            <button
              v-for="img in recentPhotos"
              :key="img.id"
              type="button"
              class="home-photo-tile"
              @click="$emit('navigate', { view: 'photos' })"
            >
              <img :src="mediaUrl.imageThumb(img.id)" :alt="img.name" loading="lazy" />
            </button>
          </div>
        </section>
      </div>
    </template>
  </div>
</template>

<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import {
  cleanVideoTags,
  formatDuration,
  heroTargetMs,
  isVideoResumable,
  resolutionBadge,
  resumeSubtitleText,
  videoDisplayTitle,
} from '../utils/format'
import Icon from '../components/Icon.vue'
import PosterRail from '../components/PosterRail.vue'
import VideoCard from '../components/VideoCard.vue'

const emit = defineEmits(['open-video', 'navigate', 'toast'])

const homeData = ref(null)
const recentPhotos = ref([])
const loading = ref(true)
const errorMsg = ref('')
const refreshingTonight = ref(false)
const heroIndex = ref(0)
const heroHovered = ref(false)
let carouselTimer = null

const continueWatching = computed(() => homeData.value?.continue_watching || [])
const tonight = computed(() => homeData.value?.tonight || [])
const recentlyAdded = computed(() => homeData.value?.recently_added || [])
const favorites = computed(() => homeData.value?.favorites || [])

const heroSlides = computed(() => {
  if (!homeData.value) return []
  const seen = new Set()
  const list = []
  const candidates = [
    ...continueWatching.value,
    ...tonight.value.map((t) => t.video),
    ...(homeData.value.hero ? [homeData.value.hero] : []),
    ...recentlyAdded.value,
  ]
  for (const v of candidates) {
    if (v && v.id && !seen.has(v.id)) {
      seen.add(v.id)
      list.push(v)
      if (list.length >= 6) break
    }
  }
  return list
})

const safeHeroIndex = computed(() => {
  const len = heroSlides.value.length
  if (!len) return 0
  return Math.min(Math.max(0, heroIndex.value), len - 1)
})

const activeHero = computed(() => heroSlides.value[safeHeroIndex.value] || null)

const hasAnyMedia = computed(
  () =>
    continueWatching.value.length > 0 ||
    tonight.value.length > 0 ||
    recentlyAdded.value.length > 0 ||
    recentPhotos.value.length > 0,
)

const heroMetaLine = computed(() => {
  const v = activeHero.value
  if (!v) return ''
  const parts = []
  if (v.year) parts.push(String(v.year))
  const tags = cleanVideoTags(v)
  if (tags.length) {
    parts.push(
      tags
        .slice(0, 3)
        .map((t) => t.name)
        .join(' / '),
    )
  }
  const badge = resolutionBadge(v.width, v.height, false)
  if (badge) parts.push(badge)
  if (v.duration > 0) parts.push(formatDuration(v.duration))
  if (v.rating > 0) parts.push(`★ ${Number(v.rating).toFixed(1)}`)
  if (isVideoResumable(v)) {
    parts.push(`已观看至 ${formatDuration(v.watch_position)}`)
  }
  return parts.join(' · ')
})

function prevHero() {
  const len = heroSlides.value.length
  if (len > 1) heroIndex.value = (safeHeroIndex.value - 1 + len) % len
}

function nextHero() {
  const len = heroSlides.value.length
  if (len > 1) heroIndex.value = (safeHeroIndex.value + 1) % len
}

async function toggleHeroFavorite(video) {
  const next = !video.favorite
  try {
    await api.patchVideo(video.id, { favorite: next })
    emit('toast', { text: next ? '已加入收藏' : '已取消收藏', type: 'success' })
    await loadHome(true)
  } catch (err) {
    emit('toast', { text: err?.message || '操作失败', type: 'error' })
  }
}

async function loadHome(silent = false) {
  if (!silent) loading.value = true
  errorMsg.value = ''
  try {
    const [homeRes, photosRes] = await Promise.all([
      api.getHome(),
      api.queryImages({ limit: 6 }).catch(() => null),
    ])
    homeData.value = homeRes
    recentPhotos.value = Array.isArray(photosRes?.images) ? photosRes.images.slice(0, 6) : []
    if (heroIndex.value >= heroSlides.value.length) heroIndex.value = 0
  } catch (err) {
    errorMsg.value = err?.message || '加载首页失败'
  } finally {
    loading.value = false
  }
}

async function refreshTonight() {
  if (refreshingTonight.value) return
  refreshingTonight.value = true
  try {
    const excludeIds = tonight.value.map((t) => t.video.id)
    const res = await api.refreshTonight(excludeIds, 9)
    if (homeData.value && Array.isArray(res?.items)) {
      homeData.value = { ...homeData.value, tonight: res.items }
    }
  } catch (err) {
    emit('toast', { text: err?.message || '换一批失败', type: 'error' })
  } finally {
    refreshingTonight.value = false
  }
}

defineExpose({ refresh: () => loadHome(true) })

onMounted(() => {
  loadHome(false)
  carouselTimer = window.setInterval(() => {
    if (!heroHovered.value && heroSlides.value.length > 1) {
      nextHero()
    }
  }, 7000)
})

onBeforeUnmount(() => {
  if (carouselTimer) window.clearInterval(carouselTimer)
})
</script>

<style scoped>
.home-loading {
  padding: 140px 24px;
  text-align: center;
  color: var(--text-muted);
}

.home-err-wrap {
  padding: 88px 36px 0;
}

.starveil-hero {
  position: relative;
  width: 100%;
  height: 510px;
  overflow: hidden;
  background: #0b0d12;
  display: flex;
  align-items: flex-end;
}

.hero-underlay {
  position: absolute;
  inset: -16px;
  width: calc(100% + 32px);
  height: calc(100% + 32px);
  object-fit: cover;
  filter: blur(18px) brightness(0.65);
}

.hero-hd-frame {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  filter: brightness(0.92);
}

.empty-backdrop {
  position: absolute;
  inset: 0;
  background:
    radial-gradient(680px 420px at 70% 38%, rgba(251, 86, 120, 0.24), transparent 70%),
    radial-gradient(540px 360px at 45% 32%, rgba(88, 166, 255, 0.16), transparent 70%),
    linear-gradient(135deg, #0d1524 0%, #1a1d2a 52%, #11131a 100%);
}

.hero-scrim-leading {
  position: absolute;
  inset: 0;
  background: linear-gradient(
    90deg,
    rgba(14, 16, 21, 0.88) 0%,
    rgba(14, 16, 21, 0.52) 42%,
    rgba(14, 16, 21, 0.08) 82%
  );
  pointer-events: none;
}

.hero-scrim-bottom {
  position: absolute;
  inset: 0;
  background: linear-gradient(
    180deg,
    transparent 38%,
    rgba(14, 16, 21, 0.45) 72%,
    var(--bg-obsidian) 100%
  );
  pointer-events: none;
}

.hero-foreground {
  position: relative;
  z-index: 3;
  width: 100%;
  padding: 0 48px 46px;
  display: flex;
  align-items: flex-end;
  justify-content: space-between;
  gap: 24px;
  flex-wrap: wrap;
}

.hero-arrows-pair {
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  gap: 10px;
}

.hero-arrow {
  width: 40px;
  height: 40px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.14);
  border: 1px solid rgba(255, 255, 255, 0.16);
  color: rgba(255, 255, 255, 0.9);
  display: grid;
  place-items: center;
  backdrop-filter: blur(10px);
  transition: background 0.16s ease, color 0.16s ease;
}

.hero-arrow:hover {
  background: rgba(255, 255, 255, 0.24);
  color: #ffffff;
}

.hero-copy {
  position: relative;
  z-index: 3;
  flex: 1 1 380px;
  min-width: 0;
  max-width: 740px;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 13px;
}

.empty-hero .hero-copy {
  padding: 0 48px 46px;
}

.hero-eyebrow {
  display: inline-flex;
  align-items: center;
  padding: 4px 10px;
  border-radius: 6px;
  font-size: 11.5px;
  font-weight: 600;
  color: rgba(255, 255, 255, 0.92);
  background: rgba(255, 255, 255, 0.16);
  backdrop-filter: blur(10px);
}

.hero-heading {
  margin: 0;
  font-size: 38px;
  font-weight: 800;
  letter-spacing: -0.025em;
  line-height: 1.15;
  color: #ffffff;
  text-shadow: 0 4px 16px rgba(0, 0, 0, 0.45);
}

.hero-meta {
  margin: 0;
  font-size: 14px;
  font-weight: 500;
  color: rgba(255, 255, 255, 0.78);
}

.hero-cta-row {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-top: 4px;
  flex-wrap: wrap;
}

.hero-btn-play {
  height: 42px;
  padding: 0 26px;
  border-radius: 999px;
  background: #ffffff;
  color: #0e1015;
  font-size: 14.5px;
  font-weight: 700;
  display: inline-flex;
  align-items: center;
  gap: 8px;
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.3);
  transition: transform 0.15s ease, box-shadow 0.15s ease;
}

.hero-btn-play:hover {
  transform: translateY(-1px);
  box-shadow: 0 12px 26px rgba(0, 0, 0, 0.4);
}

.hero-btn-glass {
  height: 42px;
  padding: 0 22px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.16);
  border: 1px solid rgba(255, 255, 255, 0.16);
  color: #ffffff;
  font-size: 14px;
  font-weight: 600;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  backdrop-filter: blur(10px);
  transition: background 0.15s ease;
}

.hero-btn-glass:hover {
  background: rgba(255, 255, 255, 0.24);
}

.hero-btn-circle {
  width: 42px;
  height: 42px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.15);
  border: 1px solid rgba(255, 255, 255, 0.16);
  color: #ffffff;
  display: grid;
  place-items: center;
  backdrop-filter: blur(10px);
  transition: background 0.15s ease, color 0.15s ease;
}

.hero-btn-circle:hover {
  background: rgba(255, 255, 255, 0.24);
}

.hero-btn-circle.fav {
  color: #fb5678;
}

.hero-dots {
  position: absolute;
  left: 50%;
  bottom: 18px;
  transform: translateX(-50%);
  z-index: 4;
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.hero-dot {
  width: 6px;
  height: 5.5px;
  padding: 0;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.34);
  transition: width 0.25s ease, background 0.25s ease;
}

.hero-dot.active {
  width: 22px;
  background: #ffffff;
}

.home-shelves {
  padding: 28px 36px 0;
}

.continue-empty-strip {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 14px 16px;
  border-radius: var(--radius-md);
  background: var(--bg-elevated);
  border: 1px solid var(--border-hairline);
  color: var(--text-muted);
  font-size: 13px;
  font-weight: 500;
}

.home-photo-tile {
  padding: 0;
  height: 150px;
  border-radius: 12px;
  overflow: hidden;
  background: var(--bg-surface);
  transition: transform 0.18s ease;
}

.home-photo-tile:hover {
  transform: scale(1.02);
}

.home-photo-tile img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

@media (max-width: 860px) {
  .starveil-hero {
    height: 420px;
  }
  .hero-copy {
    padding: 0 22px 36px;
  }
  .hero-heading {
    font-size: 28px;
  }
  .home-shelves {
    padding: 22px 18px 0;
  }
}
</style>
