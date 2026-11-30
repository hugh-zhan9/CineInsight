<template>
  <Teleport to="body">
  <div class="sheet-layer" :class="{ 'sheet-layer--peek': peek }" :style="viewportStyle" @click.self="$emit('close')">
    <section
      class="sheet"
      :class="{
        'sheet--tall': tall,
        'sheet--peek': peek,
        'sheet--expanded': peek && expanded,
        'sheet--compact': peek && compactViewport,
        'sheet--dragging': dragging
      }"
      :style="sheetDragStyle"
      role="dialog"
      :aria-label="label || title"
      @click.stop
      @transitionend="onSheetTransitionEnd"
    >
      <button
        v-if="peek"
        type="button"
        class="btn-plain sheet__grip-btn"
        :aria-label="expanded ? '收起到半屏' : '展开面板'"
        :aria-expanded="expanded ? 'true' : 'false'"
        @click="onGripClick"
        @touchstart.passive="onDragStart"
        @touchmove="onDragMove"
        @touchend="onDragEnd"
        @touchcancel="onDragCancel"
      >
        <span class="sheet__grip" aria-hidden="true"></span>
      </button>
      <span v-else class="sheet__grip" aria-hidden="true"></span>
      <header
        class="sheet__head"
        @touchstart.passive="peek && onDragStart($event)"
        @touchmove="peek && onDragMove($event)"
        @touchend="peek && onDragEnd($event)"
        @touchcancel="peek && onDragCancel()"
      >
        <div class="sheet__titles">
          <h2>{{ title }}</h2>
          <p v-if="subtitle" class="sheet__subtitle">{{ subtitle }}</p>
        </div>
        <p v-if="hint" class="sheet__hint">{{ hint }}</p>
        <slot name="head" />
        <button
          v-if="peek"
          type="button"
          class="btn-icon sheet__expand"
          :aria-label="expanded ? '收起到半屏' : '展开面板'"
          :aria-expanded="expanded ? 'true' : 'false'"
          data-test="sheet-expand"
          @click="toggleExpand"
        >
          <AppIcon :name="expanded ? 'chevron-down' : 'chevron-up'" :size="16" />
        </button>
        <!-- 显式关闭：点遮罩关闭依赖合成 click，浏览器里被舞台的 touch 拦截过一次就没了。
             标签面板按设计稿是右上角「完成」；评分与「更多」的关闭在底部按钮里（closeStyle none），其余是 ×。 -->
        <button v-if="closeStyle === 'icon'" type="button" class="btn-icon sheet__close" aria-label="关闭" data-test="sheet-close" @click="$emit('close')">
          <AppIcon name="close" :size="20" />
        </button>
        <button v-else-if="closeStyle === 'done'" type="button" class="btn-link sheet__done" data-test="sheet-close" @click="$emit('close')">完成</button>
      </header>
      <div v-if="$slots.sticky" class="sheet__sticky">
        <slot name="sticky" />
      </div>
      <div class="sheet__scroll">
        <div ref="body" class="sheet__body" @scroll.passive="updateOverflow">
          <slot />
        </div>
        <!-- 深色面板里滚动条几乎看不见，最后一行又正好被按钮切掉：明确说一声下面还有。 -->
        <div v-if="hasMoreBelow" class="sheet__more" data-test="sheet-more" aria-hidden="true">还有更多，向上滑动查看</div>
      </div>
      <footer v-if="$slots.footer" class="sheet__footer">
        <slot name="footer" />
      </footer>
    </section>
  </div>
  </Teleport>
</template>

<script>
import AppIcon from '../../components/ui/AppIcon.vue';

// 手机端的底部面板：更多、评分、标签、播放范围共用同一个壳。
export default {
  name: 'FeedSheet',
  components: { AppIcon },
  props: {
    title: { type: String, required: true },
    // 标题下的一行（「更多」面板写类型与时长）。
    subtitle: { type: String, default: '' },
    hint: { type: String, default: '' },
    // 读屏名，缺省用标题（「更多」面板的标题是片名，读屏名是「更多操作」）。
    label: { type: String, default: '' },
    // 列表型面板几乎占满屏幕，少滚动。
    tall: { type: Boolean, default: false },
    // 半屏对照模式：上半屏保留画面可视，支持展开与抓手区拖拽切换。
    peek: { type: Boolean, default: false },
    // icon：右上角 ×；done：右上角「完成」；none：由底部按钮关闭。
    closeStyle: { type: String, default: 'icon', validator: value => ['icon', 'done', 'none'].includes(value) }
  },
  emits: ['close'],
  data() {
    return {
      viewportStyle: {},
      hasMoreBelow: false,
      expanded: false,
      compactViewport: false,
      dragging: false,
      dragOffsetY: 0
    };
  },
  computed: {
    sheetDragStyle() {
      if (!this.dragging || this.dragOffsetY === 0) return null;
      return { transform: `translateY(${Math.round(this.dragOffsetY)}px)` };
    }
  },
  watch: {
    expanded() {
      this.$nextTick(this.updateOverflow);
    },
    compactViewport() {
      this.$nextTick(this.updateOverflow);
    }
  },
  mounted() {
    this._dragStartY = null;
    this._dragLastY = 0;
    this._dragMoved = false;
    this.onKey = event => {
      if (event.key === 'Escape') this.$emit('close');
    };
    window.addEventListener('keydown', this.onKey);
    // iOS 的软键盘只缩小 visualViewport，布局视口和 vh 不一定变化。
    this.viewport = window.visualViewport;
    this.updateViewport();
    this.viewport?.addEventListener('resize', this.updateViewport);
    this.viewport?.addEventListener('scroll', this.updateViewport);
    this.$nextTick(this.updateOverflow);
  },
  updated() {
    // 插槽内容（标签列表）变了要重新判断是否溢出；值不变时 Vue 不会再触发更新。
    this.updateOverflow();
  },
  beforeUnmount() {
    window.removeEventListener('keydown', this.onKey);
    this.viewport?.removeEventListener('resize', this.updateViewport);
    this.viewport?.removeEventListener('scroll', this.updateViewport);
  },
  methods: {
    updateViewport() {
      if (!this.viewport) return;
      this.compactViewport = this.viewport.height < 480;
      this.viewportStyle = {
        top: `${this.viewport.offsetTop}px`,
        left: `${this.viewport.offsetLeft}px`,
        width: `${this.viewport.width}px`,
        height: `${this.viewport.height}px`,
        bottom: 'auto',
        right: 'auto'
      };
      this.$nextTick(this.updateOverflow);
    },
    updateOverflow() {
      const body = this.$refs.body;
      if (!body) return;
      // 只有确实还有内容在可视区之下才提示；滚到底自动消失。
      this.hasMoreBelow = body.scrollHeight - body.clientHeight - body.scrollTop > 4;
    },
    onSheetTransitionEnd(event) {
      if (event.target === event.currentTarget) this.updateOverflow();
    },
    toggleExpand() {
      this.expanded = !this.expanded;
    },
    onGripClick() {
      if (this._dragMoved) {
        this._dragMoved = false;
        return;
      }
      this.toggleExpand();
    },
    onDragStart(event) {
      if (event.currentTarget?.classList?.contains('sheet__head') && event.target?.closest?.('button, input, a')) return;
      const touch = event.touches?.[0];
      if (!touch) return;
      this._dragStartY = touch.clientY;
      this._dragLastY = touch.clientY;
      this._dragMoved = false;
      this.dragging = true;
      this.dragOffsetY = 0;
    },
    onDragMove(event) {
      if (this._dragStartY === null) return;
      const touch = event.touches?.[0];
      if (!touch) return;
      const dy = touch.clientY - this._dragStartY;
      this._dragLastY = touch.clientY;
      if (Math.abs(dy) >= 8) this._dragMoved = true;
      if (event.cancelable) event.preventDefault();
      this.dragOffsetY = dy > 0 ? dy : Math.max(-24, dy * 0.25);
    },
    onDragEnd(event) {
      if (this._dragStartY === null) return;
      const touch = event.changedTouches?.[0];
      const endY = touch ? touch.clientY : this._dragLastY;
      const dy = endY - this._dragStartY;
      this._dragStartY = null;
      this.dragging = false;
      this.dragOffsetY = 0;
      if (dy <= -36) {
        this.expanded = true;
      } else if (dy >= 48) {
        if (this.expanded && dy < 140) this.expanded = false;
        else this.$emit('close');
      }
    },
    onDragCancel() {
      this._dragStartY = null;
      this._dragMoved = false;
      this.dragging = false;
      this.dragOffsetY = 0;
    }
  }
};
</script>
