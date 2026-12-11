<template>
  <section class="edit-section" data-test="merge-editor">
    <div class="merge-settings" data-test="merge-settings">
      <div class="merge-settings__row">
        <label class="merge-settings__name">
          <span class="edit-inline__label">输出文件名</span>
          <input
            type="text"
            class="text-input merge-settings__input"
            :value="merge.output_base_name || ''"
            :disabled="!editable"
            placeholder="留空按第一段原名生成（不含扩展名）"
            data-test="merge-output-name"
            @change="updateOption('output_base_name', $event.target.value)"
          />
        </label>
      </div>
      <div class="merge-settings__checks" role="group" aria-label="合并附加选项">
        <label class="merge-check">
          <input
            type="checkbox"
            :checked="Boolean(merge.write_chapters)"
            :disabled="!editable"
            data-test="merge-write-chapters"
            @change="updateOption('write_chapters', $event.target.checked)"
          />
          <span>写入章节（按各段起点）</span>
        </label>
        <label class="merge-check">
          <input
            type="checkbox"
            :checked="Boolean(merge.inherit_tags)"
            :disabled="!editable"
            data-test="merge-inherit-tags"
            @change="updateOption('inherit_tags', $event.target.checked)"
          />
          <span>继承手动标签（并集，自动排除「短视频」）</span>
        </label>
        <label class="merge-check">
          <input
            type="checkbox"
            :checked="Boolean(merge.inherit_collections)"
            :disabled="!editable"
            data-test="merge-inherit-collections"
            @change="updateOption('inherit_collections', $event.target.checked)"
          />
          <span>继承所属作品集（并集）</span>
        </label>
      </div>
    </div>

    <header class="merge-heading">
      <h3>来源顺序</h3>
      <AppBadge>{{ sources.length }} 段 · {{ totalDuration }}</AppBadge>
    </header>

    <div class="merge-toolbar" data-test="merge-toolbar">
      <div class="merge-toolbar__sort">
        <label class="edit-inline">
          <span>一键排序</span>
          <select v-model="sortBy" class="select-input" :disabled="!editable || sorting" data-test="merge-sort-by">
            <option value="natural">文件名自然序</option>
            <option value="recorded_at">拍摄时间</option>
            <option value="mtime">修改时间</option>
            <option value="duration">时长</option>
          </select>
        </label>
        <label class="merge-check">
          <input v-model="sortDescending" type="checkbox" :disabled="!editable || sorting" data-test="merge-sort-descending" />
          <span>倒序</span>
        </label>
        <button
          type="button"
          class="btn btn--secondary btn--sm"
          :disabled="!editable || sorting || sources.length < 2"
          data-test="merge-apply-sort"
          @click="applySort"
        >{{ sorting ? '正在排序…' : '应用排序' }}</button>
      </div>
      <button
        v-if="isLongList"
        type="button"
        class="btn btn--ghost btn--sm"
        data-test="merge-toggle-all-seams"
        @click="toggleAllSeams"
      >{{ allSeamsExpanded ? '收起全部接缝帧' : '展开全部接缝帧' }}</button>
    </div>

    <ol class="edit-list">
      <li
        v-for="(source, index) in sources"
        :key="source.video_id"
        :data-test="`merge-source-${source.video_id}`"
        :draggable="editable"
        @dragstart="onDragStart(index, $event)"
        @dragover.prevent="onDragOver(index)"
        @dragleave="onDragLeave(index)"
        @drop.prevent="onDrop(index)"
        @dragend="onDragEnd"
      >
        <div
          class="merge-source"
          :class="{
            'merge-source--draggable': editable,
            'merge-source--drop-target': dragOverIndex === index && dragIndex !== index
          }"
        >
          <span class="merge-drag-handle" :class="{ 'is-disabled': !editable }" aria-hidden="true" title="拖动调整顺序">⋮⋮</span>
          <AppBadge class="merge-index" tone="accent">{{ index + 1 }}</AppBadge>
          <div class="merge-source__info">
            <span class="edit-list__name" :title="videoName(source.video_id)">{{ videoName(source.video_id) }}</span>
            <div class="merge-source__facts">
              <AppBadge v-for="fact in sourceFacts(source.video_id)" :key="fact">{{ fact }}</AppBadge>
            </div>
            <label v-if="merge.write_chapters && editable" class="merge-chapter-row">
              <span>章节名</span>
              <input
                type="text"
                class="text-input merge-chapter-input"
                :value="source.chapter_title || ''"
                :placeholder="chapterPlaceholder(source.video_id)"
                :data-test="`merge-chapter-${source.video_id}`"
                @change="updateChapterTitle(source.video_id, $event.target.value)"
              />
            </label>
          </div>
          <div class="merge-source__actions" role="group" aria-label="来源操作">
            <button type="button" class="btn btn--ghost btn--sm" aria-label="置顶" title="置顶" :disabled="!editable || index === 0" :data-test="`merge-top-${source.video_id}`" @click="moveTo(index, 0)">置顶</button>
            <button type="button" class="btn-icon btn--sm" aria-label="上移" title="上移" :disabled="!editable || index === 0" :data-test="`merge-up-${source.video_id}`" @click="move(index, -1)"><AppIcon name="chevron-up" :size="16" /></button>
            <button type="button" class="btn-icon btn--sm" aria-label="下移" title="下移" :disabled="!editable || index === sources.length - 1" :data-test="`merge-down-${source.video_id}`" @click="move(index, 1)"><AppIcon name="chevron-down" :size="16" /></button>
            <button type="button" class="btn btn--ghost btn--sm" aria-label="置底" title="置底" :disabled="!editable || index === sources.length - 1" :data-test="`merge-bottom-${source.video_id}`" @click="moveTo(index, sources.length - 1)">置底</button>
            <button type="button" class="btn btn--secondary btn--sm" :disabled="!editable || sources.length <= 2" :data-test="`merge-remove-${source.video_id}`" @click="remove(index)">移出</button>
          </div>
        </div>
        <div v-if="index < sources.length - 1" class="merge-seam">
          <div v-if="isLongList" class="merge-seam__toggle">
            <button
              type="button"
              class="btn btn--ghost btn--sm"
              :data-test="`merge-seam-toggle-${source.video_id}`"
              @click="toggleSeam(index)"
            >{{ isSeamOpen(index) ? '收起接缝帧' : '查看首尾接缝帧' }}</button>
          </div>
          <EditFrameStrip
            v-if="isSeamOpen(index)"
            :title="`第 ${index + 1} 段与第 ${index + 2} 段的接缝`"
            :frames="seamFrames(index)"
          />
        </div>
      </li>
    </ol>

    <template v-if="specOptions.length">
      <h3>输出规格</h3>
      <p class="help-text">来源的分辨率、帧率或动态范围不同，必须选定按哪个来源的规格导出；其他来源会缩放并居中加黑边，不裁切。</p>
      <div class="merge-specs" role="radiogroup" aria-label="输出规格">
        <label v-for="option in specOptions" :key="option.video_id" class="merge-spec" :class="{ 'merge-spec--selected': specSelected(option) }" :data-test="`merge-spec-${option.video_id}`">
          <input type="radio" name="merge-spec" :value="option.video_id" :checked="specSelected(option)" :disabled="!editable" @change="chooseSpec(option.video_id)" />
          <span class="merge-spec__info">
            <strong class="edit-list__name" :title="videoName(option.video_id)">{{ videoName(option.video_id) }}</strong>
            <span class="help-text">{{ option.width }}×{{ option.height }} · {{ fpsText(option.frame_rate) }}{{ option.hdr ? ' · HDR' : '' }}</span>
          </span>
        </label>
      </div>
    </template>
  </section>
</template>

<script>
import { SortEditMergeSources } from '../../../wailsjs/go/app/App';
import AppBadge from '../ui/AppBadge.vue';
import AppIcon from '../ui/AppIcon.vue';
import EditFrameStrip from './EditFrameStrip.vue';
import { notifyError } from '../../utils/feedback.js';
import {
  editErrorText, formatEditTime, frameBefore, moveMergeSource, parseFrameRate, preflightSource, removeMergeSource,
  reorderMergeSource, replaceMergeSources, setMergeChapterTitle, setMergeSpec, sourceFrameRate, updateMergeOptions
} from '../../utils/videoEdit.js';
import { workbenchVideoMixin } from './workbenchVideo.js';

const COLLAPSE_SEAMS_THRESHOLD = 20;

// 顺序合并编辑器：合并设置、一键排序、来源拖拽/置顶置底/移出、按需接缝帧预览与规格选择。改动以 change 交给页面保存。
export default {
  name: 'MergeEditor',
  components: { AppBadge, AppIcon, EditFrameStrip },
  mixins: [workbenchVideoMixin],
  // 页面用同一组属性挂编辑器；合并不需要分析相关的那几个，不让它们落到根元素上。
  inheritAttrs: false,
  props: {
    recipe: { type: Object, required: true },
    editable: { type: Boolean, default: false },
    preflight: { type: Object, default: null }
  },
  emits: ['change'],
  data() {
    return {
      sortBy: 'natural',
      sortDescending: false,
      sorting: false,
      allSeamsExpanded: false,
      seamOverrides: {},
      dragIndex: null,
      dragOverIndex: null
    };
  },
  computed: {
    merge() {
      return this.recipe?.merge || {};
    },
    sources() {
      return this.merge.sources || [];
    },
    isLongList() {
      return this.sources.length > COLLAPSE_SEAMS_THRESHOLD;
    },
    totalDuration() {
      const durations = this.sources.map(source => this.durationMs(source.video_id));
      return durations.some(ms => ms <= 0) ? '总时长未知' : `总时长 ${formatEditTime(durations.reduce((total, ms) => total + ms, 0))}`;
    },
    specOptions() {
      return this.preflight?.spec_options || [];
    }
  },
  methods: {
    updateOption(key, value) {
      if (!this.editable) return;
      this.$emit('change', updateMergeOptions(this.recipe, { [key]: value }));
    },
    updateChapterTitle(videoID, title) {
      if (!this.editable) return;
      this.$emit('change', setMergeChapterTitle(this.recipe, videoID, title));
    },
    chapterPlaceholder(videoID) {
      return this.videoName(videoID).replace(/\.[^/.]+$/, '');
    },
    async applySort() {
      if (!this.editable || this.sorting || this.sources.length < 2) return;
      this.sorting = true;
      try {
        const sorted = await SortEditMergeSources({
          video_ids: this.sources.map(s => Number(s.video_id)),
          sort_by: this.sortBy,
          descending: Boolean(this.sortDescending)
        });
        if (Array.isArray(sorted) && sorted.length) {
          this.$emit('change', replaceMergeSources(this.recipe, sorted));
        }
      } catch (err) {
        notifyError(`排序失败：${editErrorText(err)}`);
      } finally {
        this.sorting = false;
      }
    },
    move(index, delta) {
      this.$emit('change', moveMergeSource(this.recipe, index, delta));
    },
    moveTo(fromIndex, toIndex) {
      this.$emit('change', reorderMergeSource(this.recipe, fromIndex, toIndex));
    },
    remove(index) {
      this.$emit('change', removeMergeSource(this.recipe, index));
    },
    chooseSpec(videoID) {
      this.$emit('change', setMergeSpec(this.recipe, videoID));
    },
    specSelected(option) {
      return Number(this.merge.spec_source_video_id) === Number(option.video_id);
    },
    onDragStart(index, event) {
      if (!this.editable) return;
      this.dragIndex = index;
      this.dragOverIndex = index;
      if (event?.dataTransfer) {
        event.dataTransfer.effectAllowed = 'move';
        event.dataTransfer.setData('text/plain', String(index));
      }
    },
    onDragOver(index) {
      if (!this.editable || this.dragIndex === null) return;
      this.dragOverIndex = index;
    },
    onDragLeave(index) {
      if (this.dragOverIndex === index) this.dragOverIndex = null;
    },
    onDrop(toIndex) {
      if (!this.editable || this.dragIndex === null) return;
      const fromIndex = this.dragIndex;
      this.dragIndex = null;
      this.dragOverIndex = null;
      if (fromIndex !== toIndex) {
        this.$emit('change', reorderMergeSource(this.recipe, fromIndex, toIndex));
      }
    },
    onDragEnd() {
      this.dragIndex = null;
      this.dragOverIndex = null;
    },
    seamKey(index) {
      const prev = this.sources[index]?.video_id;
      const next = this.sources[index + 1]?.video_id;
      return `${prev}-${next}`;
    },
    isSeamOpen(index) {
      if (!this.isLongList) return true;
      const key = this.seamKey(index);
      if (Object.prototype.hasOwnProperty.call(this.seamOverrides, key)) return Boolean(this.seamOverrides[key]);
      return this.allSeamsExpanded;
    },
    toggleSeam(index) {
      const key = this.seamKey(index);
      this.seamOverrides = { ...this.seamOverrides, [key]: !this.isSeamOpen(index) };
    },
    toggleAllSeams() {
      this.allSeamsExpanded = !this.allSeamsExpanded;
      this.seamOverrides = {};
    },
    fpsText(rate) {
      const fps = parseFrameRate(rate);
      return fps > 0 ? `${Math.round(fps * 1000) / 1000} fps` : '帧率未知';
    },
    // 接缝：上一段的末帧与下一段的首帧。
    seamFrames(index) {
      const previous = this.sources[index].video_id;
      const next = this.sources[index + 1].video_id;
      const end = this.durationMs(previous);
      return [
        { videoID: previous, ms: frameBefore(end, sourceFrameRate(this.preflight, previous)), label: '上一段末帧' },
        { videoID: next, ms: 0, label: '下一段首帧' }
      ];
    },
    sourceFacts(videoID) {
      const source = preflightSource(this.preflight, videoID);
      const parts = [this.durationText(videoID)];
      if (source?.video?.width) parts.push(`${source.video.width}×${source.video.height}`);
      return parts.filter(Boolean);
    }
  }
};
</script>

<style scoped>
.merge-settings {
  display: grid;
  gap: var(--space-2);
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}
.merge-settings__row { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2); }
.merge-settings__name { display: flex; flex: 1 1 280px; align-items: center; gap: var(--space-2); font-size: var(--fs-secondary); }
.merge-settings__input.merge-settings__input { flex: 1; min-width: 180px; }
.merge-settings__checks { display: flex; flex-wrap: wrap; gap: var(--space-2) var(--space-4); }
.merge-check {
  display: inline-flex;
  align-items: center;
  gap: var(--space-1);
  font-size: var(--fs-secondary);
  cursor: pointer;
}
.merge-check input { accent-color: var(--accent-color); }
.merge-heading, .merge-source__facts, .merge-source__actions, .merge-toolbar, .merge-toolbar__sort {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: var(--space-2);
}
.merge-toolbar { justify-content: space-between; }
.merge-heading h3 { margin: 0; font-size: var(--fs-section); }
.merge-source {
  display: grid;
  grid-template-columns: auto auto minmax(0, 1fr) auto;
  align-items: center;
  gap: var(--space-2) var(--space-3);
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}
.merge-source--drop-target { border-color: var(--accent-color); background: var(--accent-soft); }
.merge-drag-handle {
  color: var(--text-muted);
  cursor: grab;
  user-select: none;
  font-family: var(--font-mono);
}
.merge-drag-handle.is-disabled { cursor: default; opacity: 0.45; }
.merge-index {
  justify-content: center;
  min-width: var(--h-compact);
  height: var(--h-compact);
  font-family: var(--font-mono);
}
.merge-source__info, .merge-spec__info { display: grid; min-width: 0; gap: var(--space-1); }
.merge-source__facts, .merge-source__actions { gap: var(--space-1); }
.merge-chapter-row {
  display: flex;
  align-items: center;
  gap: var(--space-2);
  margin-top: var(--space-1);
  font-size: var(--fs-caption);
  color: var(--text-secondary);
}
.merge-chapter-row span { flex: none; }
.merge-chapter-input.merge-chapter-input { flex: 1; max-width: 280px; height: var(--h-compact); font-size: var(--fs-caption); }
.merge-seam {
  margin-inline-start: var(--space-5);
  padding: var(--space-2) 0 0 var(--space-3);
  border-inline-start: 1px solid var(--accent-border);
}
.merge-seam__toggle { margin-bottom: var(--space-1); }
.merge-specs {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(min(100%, 230px), 1fr));
  gap: var(--space-2);
}
.merge-spec {
  display: flex;
  align-items: flex-start;
  gap: var(--space-2);
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
  font-size: var(--fs-secondary);
}
.merge-spec--selected { border-color: var(--accent-color); background: var(--accent-soft); }
.merge-spec:has(input:enabled) { cursor: pointer; }
.merge-spec input { flex: none; margin-top: var(--space-1); accent-color: var(--accent-color); }
</style>
