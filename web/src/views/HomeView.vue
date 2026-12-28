<template>
  <div class="home-view">
    <div v-if="loading && !homeData" class="empty-state">正在加载片库首页…</div>

    <div v-else-if="errorMsg" class="error-banner">
      <span>{{ errorMsg }}</span>
      <button type="button" class="btn btn-secondary btn-sm" @click="loadHome">重试</button>
    </div>

    <template v-else-if="homeData">
      <!-- Atmospheric Cinema Hero -->
      <section v-if="hero" class="hero-banner" @click="$emit('open-video', hero.id)">
        <img
          :src="heroPoster"
          :alt="videoDisplayTitle(hero)"
          class="hero-bg"
          @error="heroFallback = true"
        />
        <div class="hero-vignette"></div>

        <div class="hero-content">
          <div class="hero-kicker">
            <span class="status-badge amber">{{ heroLabel }}</span>
            <span v-if="hero.year" class="tabular">{{ hero.year }}</span>
            <span v-if="hero.duration" class="tabular">{{ formatDuration(hero.duration) }}</span>
            <span v-if="hero.rating" class="hero-star tabular">
              <Icon name="star" :size="12" filled />
              {{ Number(hero.rating).toFixed(1) }}
            </span>
          </div>

          <h1 class="hero-title">{{ videoDisplayTitle(hero) }}</h1>

          <div v-if="hero.tags?.length" class="hero-tags">
            <span v-for="t in hero.tags.slice(0, 4)" :key="t.id" class="tag-chip">{{ t.name }}</span>
          </div>

          <div class="hero-actions">
            <button type="button" class="btn btn-primary hero-play-btn" @click.stop="$emit('open-video', hero.id)">
              <Icon name="play" :size="16" />
              {{ hero.watch_position > 10 && !hero.watched ? '继续观看' : '立即观看' }}
            </button>
            <div v-if="statsLine" class="hero-stats tabular">{{ statsLine }}</div>
          </div>
        </div>
      </section>

      <!-- 继续观看 -->
      <section v-if="continueWatching.length > 0" class="section-block">
        <div class="section-header">
          <h2 class="section-title">
            继续观看
            <span class="section-count">{{ continueWatching.length }}</span>
          </h2>
        </div>
        <div class="poster-rail">
          <VideoCard
            v-for="v in continueWatching"
            :key="v.id"
            :video="v"
            @select="$emit('open-video', v.id)"
          />
        </div>
      </section>

      <!-- 今晚看什么 -->
      <section class="section-block">
        <div class="section-header">
          <h2 class="section-title">今晚看什么</h2>
          <button
            type="button"
            class="btn btn-secondary btn-sm"
            :disabled="refreshingTonight"
            @click="refreshTonight"
          >
            <Icon name="refresh" :size="14" />
            {{ refreshingTonight ? '换一批中…' : '换一批' }}
          </button>
        </div>
        <div v-if="tonight.length > 0" class="poster-grid">
          <VideoCard
            v-for="item in tonight"
            :key="item.video.id"
            :video="item.video"
            :reason="item.reasons?.[0] || ''"
            @select="$emit('open-video', item.video.id)"
          />
        </div>
        <div v-else class="empty-state">
          <strong>暂无推荐影片</strong>
          添加扫描目录并扫描后，这里会为你挑选今晚的观影候选。
        </div>
      </section>

      <!-- 最近入库 -->
      <section v-if="recentlyAdded.length > 0" class="section-block">
        <div class="section-header">
          <h2 class="section-title">
            最近入库
            <span class="section-count">{{ recentlyAdded.length }}</span>
          </h2>
        </div>
        <div class="poster-grid">
          <VideoCard
            v-for="v in recentlyAdded"
            :key="v.id"
            :video="v"
            @select="$emit('open-video', v.id)"
          />
        </div>
      </section>
    </template>
  </div>
</template>

<script setup>
import { computed, onMounted, ref } from 'vue'
import { api, mediaUrl } from '../api/client'
import { formatBytes, formatDuration, videoDisplayTitle } from '../utils/format'
import Icon from '../components/Icon.vue'
import VideoCard from '../components/VideoCard.vue'

const emit = defineEmits(['open-video', 'toast'])

const homeData = ref(null)
const loading = ref(true)
const errorMsg = ref('')
const refreshingTonight = ref(false)
const heroFallback = ref(false)

const hero = computed(() => homeData.value?.hero || null)
const continueWatching = computed(() => homeData.value?.continue_watching || [])
const tonight = computed(() => homeData.value?.tonight || [])
const recentlyAdded = computed(() => homeData.value?.recently_added || [])

const heroLabel = computed(() => {
  if (!hero.value) return ''
  if (hero.value.watch_position > 10 && !hero.value.watched) return '继续放映'
  return '今日推荐'
})

const heroPoster = computed(() => {
  if (!hero.value) return ''
  const kind = hero.value.has_fanart && !heroFallback.value ? 'fanart' : 'poster'
  return mediaUrl.videoPoster(hero.value.id, kind)
})

const statsLine = computed(() => {
  const s = homeData.value?.stats
  if (!s) return ''
  const parts = []
  if (s.video_count) parts.push(`${s.video_count} 部影片`)
  if (s.image_count) parts.push(`${s.image_count} 张照片`)
  if (s.total_size_bytes) parts.push(formatBytes(s.total_size_bytes))
  return parts.join(' · ')
})

async function loadHome() {
  loading.value = true
  errorMsg.value = ''
  heroFallback.value = false
  try {
    homeData.value = await api.getHome()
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

defineExpose({ refresh: loadHome })
onMounted(loadHome)
</script>

<style scoped>
.hero-banner {
  position: relative;
  min-height: 320px;
  border-radius: 22px;
  overflow: hidden;
  border: 1px solid var(--border-strong);
  margin-bottom: 34px;
  cursor: pointer;
  display: flex;
  align-items: flex-end;
  background: #12141b;
  box-shadow: var(--shadow-card);
}

.hero-bg {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  object-fit: cover;
  filter: brightness(0.62) saturate(1.06);
  transition: transform 0.6s ease;
}

.hero-banner:hover .hero-bg {
  transform: scale(1.025);
}

.hero-vignette {
  position: absolute;
  inset: 0;
  background:
    linear-gradient(90deg, rgba(11, 12, 16, 0.94) 0%, rgba(11, 12, 16, 0.68) 48%, rgba(11, 12, 16, 0.22) 100%),
    linear-gradient(0deg, rgba(11, 12, 16, 0.92) 0%, transparent 58%);
}

.hero-content {
  position: relative;
  z-index: 2;
  padding: 34px 36px;
  width: 100%;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.hero-kicker {
  display: flex;
  align-items: center;
  gap: 11px;
  font-size: 12.5px;
  color: var(--text-secondary);
}

.hero-star {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  color: var(--amber-bright);
  font-weight: 600;
}

.hero-title {
  margin: 0;
  font-size: 32px;
  font-weight: 700;
  letter-spacing: -0.025em;
  line-height: 1.18;
  max-width: 24ch;
  text-shadow: 0 2px 18px rgba(0, 0, 0, 0.6);
}

.hero-tags {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}

.hero-actions {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  margin-top: 8px;
  flex-wrap: wrap;
}

.hero-play-btn {
  height: 40px;
  padding: 0 20px;
  font-size: 14px;
}

.hero-stats {
  font-size: 12.5px;
  color: var(--text-secondary);
}
</style>
