<template>
  <article class="vcard" @click="$emit('select', video)">
    <div class="vcard-media">
      <img
        v-if="!imgBroken"
        :src="posterSrc"
        :alt="title"
        loading="lazy"
        class="vcard-img"
        @error="imgBroken = true"
      />
      <div v-else class="vcard-fallback">
        <Icon name="film" :size="28" />
      </div>

      <div class="vcard-scrim"></div>

      <div class="vcard-top">
        <span v-if="resBadge" class="badge-res">{{ resBadge }}</span>
        <span v-if="video.favorite" class="badge-fav" title="已收藏">
          <Icon name="heart" :size="13" filled />
        </span>
      </div>

      <div class="vcard-play">
        <Icon name="play" :size="18" />
      </div>

      <div class="vcard-bottom">
        <span v-if="video.watched && progress < 100" class="badge-watched">已看</span>
        <span v-if="video.duration > 0" class="badge-dur tabular">{{ formatDuration(video.duration) }}</span>
      </div>

      <div v-if="progress > 0" class="vcard-progress">
        <div class="vcard-progress-fill" :style="{ width: progress + '%' }"></div>
      </div>
    </div>

    <div class="vcard-body">
      <h3 class="vcard-title" :title="title">{{ title }}</h3>
      <div class="vcard-meta">
        <span v-if="video.year" class="tabular">{{ video.year }}</span>
        <span v-if="video.rating" class="meta-rating tabular">
          <Icon name="star" :size="11" filled />
          {{ Number(video.rating).toFixed(1) }}
        </span>
        <span v-if="reason" class="meta-reason">{{ reason }}</span>
        <span v-else-if="firstTag" class="meta-tag">{{ firstTag }}</span>
      </div>
    </div>
  </article>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { mediaUrl } from '../api/client'
import { formatDuration, resolutionBadge, videoDisplayTitle, watchProgressPercent } from '../utils/format'
import Icon from './Icon.vue'

const props = defineProps({
  video: { type: Object, required: true },
  reason: { type: String, default: '' },
})

defineEmits(['select'])

const imgBroken = ref(false)
watch(
  () => props.video?.id,
  () => {
    imgBroken.value = false
  },
)

const title = computed(() => videoDisplayTitle(props.video))
const posterSrc = computed(() => mediaUrl.videoPoster(props.video.id, 'poster'))
const resBadge = computed(() => resolutionBadge(props.video.width, props.video.height))
const progress = computed(() => watchProgressPercent(props.video))
const firstTag = computed(() => props.video.tags?.[0]?.name || '')
</script>

<style scoped>
.vcard {
  cursor: pointer;
  display: flex;
  flex-direction: column;
  gap: 9px;
  group: true;
}

.vcard-media {
  position: relative;
  aspect-ratio: 16 / 10;
  border-radius: 13px;
  overflow: hidden;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  transition: transform 0.22s cubic-bezier(0.2, 0.8, 0.2, 1), border-color 0.22s ease, box-shadow 0.22s ease;
}

.vcard:hover .vcard-media {
  transform: translateY(-3px);
  border-color: var(--amber-border);
  box-shadow: 0 14px 32px rgba(0, 0, 0, 0.55), 0 0 0 1px rgba(229, 169, 60, 0.18);
}

.vcard-img {
  width: 100%;
  height: 100%;
  object-fit: cover;
  transition: transform 0.35s ease;
}

.vcard:hover .vcard-img {
  transform: scale(1.035);
}

.vcard-fallback {
  width: 100%;
  height: 100%;
  display: grid;
  place-items: center;
  color: var(--text-muted);
  background: linear-gradient(145deg, #161922, #101218);
}

.vcard-scrim {
  position: absolute;
  inset: 0;
  background: linear-gradient(
    to bottom,
    rgba(11, 12, 16, 0.28) 0%,
    transparent 36%,
    rgba(11, 12, 16, 0.72) 100%
  );
  pointer-events: none;
}

.vcard-top {
  position: absolute;
  top: 8px;
  left: 8px;
  right: 8px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  pointer-events: none;
}

.badge-res {
  padding: 2px 6px;
  border-radius: 5px;
  background: rgba(11, 12, 16, 0.74);
  border: 1px solid rgba(255, 255, 255, 0.14);
  font-size: 10.5px;
  font-weight: 700;
  letter-spacing: 0.04em;
  color: var(--text-primary);
  backdrop-filter: blur(8px);
}

.badge-fav {
  margin-left: auto;
  width: 24px;
  height: 24px;
  border-radius: 999px;
  background: rgba(11, 12, 16, 0.7);
  color: var(--amber);
  display: grid;
  place-items: center;
  backdrop-filter: blur(8px);
}

.vcard-play {
  position: absolute;
  left: 50%;
  top: 50%;
  transform: translate(-50%, -50%) scale(0.86);
  width: 44px;
  height: 44px;
  border-radius: 999px;
  background: rgba(229, 169, 60, 0.92);
  color: #0b0c10;
  display: grid;
  place-items: center;
  opacity: 0;
  transition: opacity 0.18s ease, transform 0.2s ease;
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.5);
}

.vcard:hover .vcard-play {
  opacity: 1;
  transform: translate(-50%, -50%) scale(1);
}

.vcard-bottom {
  position: absolute;
  left: 8px;
  right: 8px;
  bottom: 9px;
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 6px;
  pointer-events: none;
}

.badge-dur,
.badge-watched {
  padding: 2px 7px;
  border-radius: 5px;
  background: rgba(11, 12, 16, 0.78);
  color: var(--text-primary);
  font-size: 11px;
  font-weight: 600;
  backdrop-filter: blur(6px);
}

.badge-watched {
  color: var(--amber-bright);
  border: 1px solid var(--amber-border);
}

.vcard-progress {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 3px;
  background: rgba(255, 255, 255, 0.16);
}

.vcard-progress-fill {
  height: 100%;
  background: var(--amber);
}

.vcard-body {
  padding: 0 2px;
}

.vcard-title {
  margin: 0;
  font-size: 13.5px;
  font-weight: 560;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.vcard-meta {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-top: 3px;
  font-size: 12px;
  color: var(--text-muted);
  min-height: 18px;
}

.meta-rating {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  color: var(--amber);
  font-weight: 600;
}

.meta-reason,
.meta-tag {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--text-secondary);
}
</style>
