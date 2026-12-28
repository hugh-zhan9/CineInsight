<template>
  <div class="poster-rail-wrap" :class="{ 'has-left': canLeft, 'has-right': canRight }">
    <button
      v-if="canLeft"
      type="button"
      class="rail-paddle prev"
      aria-label="向左滑动"
      @click="scrollByDir(-1)"
    >
      <Icon name="chevron-left" :size="17" />
    </button>

    <div ref="railRef" class="poster-rail" @scroll.passive="updateScrollState">
      <slot />
    </div>

    <button
      v-if="canRight"
      type="button"
      class="rail-paddle next"
      aria-label="向右滑动"
      @click="scrollByDir(1)"
    >
      <Icon name="chevron-right" :size="17" />
    </button>
  </div>
</template>

<script setup>
import { nextTick, onBeforeUnmount, onMounted, ref } from 'vue'
import Icon from './Icon.vue'

const railRef = ref(null)
const canLeft = ref(false)
const canRight = ref(false)
let ro = null
let mo = null

function updateScrollState() {
  const el = railRef.value
  if (!el) return
  canLeft.value = el.scrollLeft > 6
  canRight.value = el.scrollLeft + el.clientWidth < el.scrollWidth - 6
}

function scrollByDir(dir) {
  const el = railRef.value
  if (!el) return
  const step = Math.max(292, Math.round(el.clientWidth * 0.78))
  el.scrollBy({ left: dir * step, behavior: 'smooth' })
}

onMounted(() => {
  nextTick(updateScrollState)
  if (typeof ResizeObserver !== 'undefined' && railRef.value) {
    ro = new ResizeObserver(updateScrollState)
    ro.observe(railRef.value)
  }
  if (typeof MutationObserver !== 'undefined' && railRef.value) {
    mo = new MutationObserver(updateScrollState)
    mo.observe(railRef.value, { childList: true })
  }
})

onBeforeUnmount(() => {
  ro?.disconnect()
  mo?.disconnect()
})
</script>

<style scoped>
.poster-rail-wrap {
  position: relative;
}

.rail-paddle {
  position: absolute;
  top: 77px;
  transform: translateY(-50%);
  z-index: 6;
  width: 40px;
  height: 40px;
  border-radius: 999px;
  background: rgba(16, 18, 25, 0.82);
  border: 1px solid rgba(255, 255, 255, 0.18);
  color: #ffffff;
  display: grid;
  place-items: center;
  backdrop-filter: blur(12px);
  -webkit-backdrop-filter: blur(12px);
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.48);
  opacity: 0;
  pointer-events: none;
  transition: opacity 0.18s ease, transform 0.18s ease, background 0.15s ease;
}

.poster-rail-wrap:hover .rail-paddle {
  opacity: 1;
  pointer-events: auto;
}

.rail-paddle:hover {
  background: rgba(28, 32, 44, 0.96);
  transform: translateY(-50%) scale(1.06);
}

.rail-paddle.prev {
  left: -14px;
}

.rail-paddle.next {
  right: -14px;
}

@media (hover: none) {
  .rail-paddle {
    display: none;
  }
}
</style>
