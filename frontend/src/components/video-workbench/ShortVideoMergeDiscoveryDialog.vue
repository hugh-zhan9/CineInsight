<template>
  <DialogShell
    title="发现同目录短视频并批量合并"
    size="full"
    :busy="creating"
    class="short-merge-dialog"
    data-test="short-merge-discovery-dialog"
    @close="requestClose"
  >
    <div class="short-merge-layout">
      <!-- 左栏：同目录短视频发现与筛选 -->
      <aside class="short-merge-sidebar" aria-label="同目录短视频目录列表">
        <div class="short-merge-filters">
          <div class="short-merge-filter-group">
            <span class="short-merge-filter-label">时长上限</span>
            <div class="short-merge-presets" role="group" aria-label="时长上限预设">
              <button
                v-for="preset in durationPresets"
                :key="preset"
                type="button"
                class="btn btn--sm short-merge-preset"
                :class="{ 'is-active': Number(maxDurationSeconds) === preset }"
                :data-test="`short-merge-preset-${preset}`"
                @click="selectDurationPreset(preset)"
              >{{ preset }}秒</button>
              <label class="short-merge-inline-num">
                <input
                  v-model.number="maxDurationSeconds"
                  type="number"
                  min="5"
                  max="1800"
                  step="5"
                  class="number-input short-merge-num-input"
                  aria-label="自定义时长上限（秒）"
                  data-test="short-merge-max-duration"
                  @input="scheduleDiscover"
                  @change="discoverDirectories"
                />
                <span>秒</span>
              </label>
            </div>
          </div>

          <div class="short-merge-filter-row">
            <label class="short-merge-inline-field">
              <span>最少片段</span>
              <input
                v-model.number="minCount"
                type="number"
                min="2"
                max="500"
                class="number-input short-merge-num-input"
                aria-label="最少片段数"
                data-test="short-merge-min-count"
                @input="scheduleDiscover"
                @change="discoverDirectories"
              />
            </label>
            <div class="short-merge-search">
              <AppIcon name="search" :size="16" />
              <input
                v-model="keyword"
                type="search"
                placeholder="筛选目录路径或名称…"
                aria-label="筛选目录关键词"
                data-test="short-merge-keyword"
                @input="scheduleDiscover"
                @keydown.enter="discoverDirectories"
              />
              <button
                v-if="keyword"
                type="button"
                class="btn-icon btn--sm"
                aria-label="清空关键词"
                @click="clearKeyword"
              ><AppIcon name="close" :size="16" /></button>
            </div>
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              :disabled="discovering"
              data-test="short-merge-refresh"
              @click="discoverDirectories"
            ><AppIcon name="refresh" :size="16" />刷新</button>
          </div>
        </div>

        <p v-if="discoverError" class="edit-error" role="alert" data-test="short-merge-discover-error">{{ discoverError }}</p>
        <div v-else-if="discovering && !directories.length" class="short-merge-loading"><SkeletonBlock :lines="5" /></div>
        <EmptyState
          v-else-if="!directories.length"
          icon="folder"
          title="没有发现可合并的短视频目录"
          message="尝试放宽时长上限或减少最少片段数后再刷新。"
          data-test="short-merge-empty-dirs"
        />
        <ul v-else class="short-merge-dir-list" data-test="short-merge-dir-list">
          <li v-for="dir in directories" :key="dir.directory">
            <button
              type="button"
              class="btn short-merge-dir-card"
              :class="{ 'is-selected': selectedDirectory === dir.directory }"
              :data-test="`short-merge-dir-${dir.name}`"
              @click="selectDirectory(dir.directory)"
            >
              <div class="short-merge-dir-card__head">
                <strong class="short-merge-dir-card__name" :title="dir.name">{{ dir.name || dir.directory }}</strong>
                <AppBadge tone="accent">{{ dir.video_count }} 段</AppBadge>
              </div>
              <span class="short-merge-dir-card__path" :title="dir.directory">{{ dir.directory }}</span>
              <div class="short-merge-dir-card__meta">
                <span>{{ formatDurationSeconds(dir.total_duration_seconds) }}</span>
                <span>·</span>
                <span>{{ bytes(dir.total_size_bytes) }}</span>
                <template v-if="orientationSummary(dir)">
                  <span>·</span>
                  <span>{{ orientationSummary(dir) }}</span>
                </template>
              </div>
            </button>
          </li>
        </ul>
      </aside>

      <!-- 右栏：选中目录的分组与顺序预览 -->
      <section class="short-merge-main" aria-label="分组与顺序预览">
        <EmptyState
          v-if="!selectedDirectory"
          icon="videos"
          title="选择一个目录以预览分组"
          message="在左侧点选包含短视频的目录，查看按规格自动分组、排序和章节预览。"
          data-test="short-merge-no-selection"
        />
        <template v-else>
          <div class="short-merge-toolbar">
            <div class="short-merge-toolbar__row">
              <label class="short-merge-control">
                <span>排序</span>
                <select v-model="sortBy" class="select-input" data-test="short-merge-sort-by" @change="loadPreview">
                  <option value="natural">文件名自然序</option>
                  <option value="recorded_at">拍摄时间</option>
                  <option value="mtime">修改时间</option>
                  <option value="duration">时长</option>
                </select>
              </label>
              <button
                type="button"
                class="btn btn--secondary btn--sm"
                :aria-pressed="descending"
                data-test="short-merge-descending"
                @click="toggleDescending"
              >{{ descending ? '倒序' : '正序' }}</button>

              <label class="short-merge-control">
                <span>分组</span>
                <select v-model="groupMode" class="select-input" data-test="short-merge-group-mode" @change="loadPreview">
                  <option value="auto_spec">按规格自动分组（优先极速无损）</option>
                  <option value="orientation">按横竖屏分组</option>
                  <option value="single">合并为单一长视频</option>
                </select>
              </label>
            </div>

            <div class="short-merge-options" role="group" aria-label="合并选项">
              <label class="short-merge__check">
                <input v-model="writeChapters" type="checkbox" data-test="short-merge-write-chapters" />
                <span>写入章节（原文件名作为章节起点）</span>
              </label>
              <label class="short-merge__check">
                <input v-model="inheritTags" type="checkbox" data-test="short-merge-inherit-tags" />
                <span>继承手动标签（并集，自动排除「短视频」）</span>
              </label>
              <label class="short-merge__check">
                <input v-model="inheritCollections" type="checkbox" data-test="short-merge-inherit-collections" />
                <span>继承所属作品集（并集）</span>
              </label>
            </div>
          </div>

          <p v-if="previewError" class="edit-error" role="alert" data-test="short-merge-preview-error">{{ previewError }}</p>
          <div v-else-if="previewLoading" class="short-merge-loading"><SkeletonBlock :lines="6" /></div>
          <template v-else-if="preview">
            <AppBanner
              v-if="ungroupedCount > 0"
              tone="accent"
              :title="`另有 ${ungroupedCount} 个独立规格/方向片段未成组`"
              message="可切换为「按横竖屏分组」或「合并为单一长视频」把它们纳入合并。"
              data-test="short-merge-ungrouped-note"
            />

            <EmptyState
              v-if="!editableGroups.length"
              icon="videos"
              title="当前分组方式下没有可合并的组"
              message="每组至少需要 2 个片段，可尝试切换为「按横竖屏分组」或「合并为单一长视频」。"
              data-test="short-merge-empty-groups"
            />

            <div v-else class="short-merge-groups" data-test="short-merge-groups">
              <article
                v-for="(group, gIdx) in editableGroups"
                :key="group.group_key"
                class="short-merge-group"
                :class="{ 'is-excluded': !group.included }"
                :data-test="`short-merge-group-${group.group_key}`"
              >
                <header class="short-merge-group__head">
                  <label class="short-merge__check short-merge-group__check">
                    <input
                      v-model="group.included"
                      type="checkbox"
                      :data-test="`short-merge-group-include-${group.group_key}`"
                    />
                    <span class="short-merge-group__title">{{ group.label || group.suggested_title || `分组 ${gIdx + 1}` }}</span>
                  </label>

                  <div class="short-merge-group__badges">
                    <AppBadge :tone="group.mode === 'fast' ? 'success' : 'neutral'">
                      {{ group.mode === 'fast' ? '极速无损拼接' : '重编码统一规格' }}
                    </AppBadge>
                    <AppBadge v-if="group.width && group.height">{{ group.width }}×{{ group.height }}</AppBadge>
                    <AppBadge v-if="fpsLabel(group.frame_rate)">{{ fpsLabel(group.frame_rate) }}</AppBadge>
                    <AppBadge v-if="orientationLabel(group.orientation)">{{ orientationLabel(group.orientation) }}</AppBadge>
                    <AppBadge v-if="group.hdr" tone="warning">HDR</AppBadge>
                    <AppBadge tone="accent">{{ activeClipCount(group) }} 段</AppBadge>
                    <AppBadge>{{ formatDurationSeconds(activeDurationSeconds(group)) }}</AppBadge>
                    <AppBadge>{{ bytes(activeSizeBytes(group)) }}</AppBadge>
                  </div>
                </header>

                <div class="short-merge-group__name-row">
                  <label class="short-merge-group__name-label">
                    <span>输出文件名</span>
                    <input
                      v-model="group.output_base_name"
                      type="text"
                      class="text-input short-merge-group__name-input"
                      placeholder="输入成品名称（不含扩展名）"
                      :data-test="`short-merge-group-output-${group.group_key}`"
                    />
                  </label>
                  <button
                    type="button"
                    class="btn btn--ghost btn--sm"
                    :data-test="`short-merge-group-toggle-${group.group_key}`"
                    @click="group.expanded = !group.expanded"
                  >{{ group.expanded ? '收起片段' : `展开片段（${group.clips.length}）` }}</button>
                </div>

                <p v-if="!group.fast_eligible && group.fast_ineligible_reason" class="help-text short-merge-group__reason">
                  将使用重编码统一规格：{{ group.fast_ineligible_reason }}
                </p>
                <p v-if="group.included && activeClipCount(group) < 2" class="edit-flag" :data-test="`short-merge-group-warn-${group.group_key}`">
                  每组至少保留 2 个已勾选片段才可创建合并草稿（当前 {{ activeClipCount(group) }} 个）。
                </p>

                <ol v-show="group.expanded" class="short-merge-clips" :data-test="`short-merge-clips-${group.group_key}`">
                  <li
                    v-for="(clip, cIdx) in group.clips"
                    :key="clip.video_id"
                    class="short-merge-clip"
                    :class="{
                      'is-unchecked': !clip.included,
                      'is-drop-target': dragState && dragState.groupKey === group.group_key && dragState.overIndex === cIdx && dragState.fromIndex !== cIdx
                    }"
                    draggable="true"
                    :data-test="`short-merge-clip-${group.group_key}-${clip.video_id}`"
                    @dragstart="onClipDragStart(group.group_key, cIdx, $event)"
                    @dragover.prevent="onClipDragOver(group.group_key, cIdx)"
                    @dragleave="onClipDragLeave(group.group_key, cIdx)"
                    @drop.prevent="onClipDrop(group, cIdx)"
                    @dragend="onClipDragEnd"
                  >
                    <span class="short-merge-clip__drag" aria-hidden="true">⋮⋮</span>
                    <input
                      v-model="clip.included"
                      type="checkbox"
                      :aria-label="`保留片段 ${clip.name}`"
                      :data-test="`short-merge-clip-check-${group.group_key}-${clip.video_id}`"
                    />
                    <AppBadge class="short-merge-clip__index">{{ cIdx + 1 }}</AppBadge>
                    <div class="short-merge-clip__info">
                      <span class="short-merge-clip__name" :title="clip.name">{{ clip.name }}</span>
                      <span class="help-text">
                        {{ formatDurationSeconds(clip.duration_seconds) }} · {{ bytes(clip.size_bytes) }}
                        <template v-if="clip.display_width && clip.display_height"> · {{ clip.display_width }}×{{ clip.display_height }}</template>
                      </span>
                    </div>
                    <div class="short-merge-clip__actions">
                      <button
                        type="button"
                        class="btn-icon btn--sm"
                        aria-label="上移"
                        title="上移"
                        :disabled="cIdx === 0"
                        :data-test="`short-merge-clip-up-${group.group_key}-${clip.video_id}`"
                        @click="moveClip(group, cIdx, -1)"
                      ><AppIcon name="chevron-up" :size="16" /></button>
                      <button
                        type="button"
                        class="btn-icon btn--sm"
                        aria-label="下移"
                        title="下移"
                        :disabled="cIdx === group.clips.length - 1"
                        :data-test="`short-merge-clip-down-${group.group_key}-${clip.video_id}`"
                        @click="moveClip(group, cIdx, 1)"
                      ><AppIcon name="chevron-down" :size="16" /></button>
                    </div>
                  </li>
                </ol>
              </article>
            </div>
          </template>
        </template>
      </section>
    </div>

    <template #footer>
      <button
        type="button"
        class="btn btn--secondary"
        :disabled="creating"
        data-test="short-merge-cancel"
        @click="requestClose"
      >取消</button>
      <span v-if="creatableGroups.length" class="help-text">
        将创建 {{ creatableGroups.length }} 个合并草稿，共 {{ totalSelectedClips }} 个片段
      </span>
      <button
        type="button"
        class="btn btn--primary"
        :disabled="creating || !creatableGroups.length"
        data-test="short-merge-create"
        @click="createProjects"
      >{{ creating ? '正在创建…' : `创建 ${creatableGroups.length} 个合并草稿并打开工作台` }}</button>
    </template>
  </DialogShell>
</template>

<script>
import {
  CreateBatchMergeProjects,
  DiscoverShortVideoMergeDirs,
  PreviewShortVideoMergeDirectory
} from '../../../wailsjs/go/app/App';
import { formatBytes } from '../../utils/mediaDetails.js';
import { notifyError, notifySuccess } from '../../utils/feedback.js';
import { createRequestGeneration, editErrorText, formatEditTime, parseFrameRate } from '../../utils/videoEdit.js';
import AppBadge from '../ui/AppBadge.vue';
import AppBanner from '../ui/AppBanner.vue';
import AppIcon from '../ui/AppIcon.vue';
import DialogShell from '../ui/DialogShell.vue';
import EmptyState from '../ui/EmptyState.vue';
import SkeletonBlock from '../ui/SkeletonBlock.vue';

const DURATION_PRESETS = [30, 60, 120, 300];
const ORIENTATION_LABELS = { landscape: '横屏', portrait: '竖屏', square: '方形', mixed: '混合方向' };

export default {
  name: 'ShortVideoMergeDiscoveryDialog',
  components: { AppBadge, AppBanner, AppIcon, DialogShell, EmptyState, SkeletonBlock },
  emits: ['close', 'created'],
  data() {
    return {
      durationPresets: DURATION_PRESETS,
      maxDurationSeconds: 60,
      minCount: 2,
      keyword: '',
      discovering: false,
      discoverError: '',
      directories: [],
      selectedDirectory: '',
      sortBy: 'natural',
      descending: false,
      groupMode: 'auto_spec',
      writeChapters: true,
      inheritTags: true,
      inheritCollections: true,
      previewLoading: false,
      previewError: '',
      preview: null,
      editableGroups: [],
      creating: false,
      dragState: null
    };
  },
  computed: {
    ungroupedCount() {
      return (this.preview?.ungrouped_video_ids || []).length;
    },
    creatableGroups() {
      return this.editableGroups.filter(group => group.included && this.activeClipCount(group) >= 2);
    },
    totalSelectedClips() {
      return this.creatableGroups.reduce((sum, group) => sum + this.activeClipCount(group), 0);
    }
  },
  beforeCreate() {
    this.discoverGeneration = createRequestGeneration();
    this.previewGeneration = createRequestGeneration();
    this.discoverTimer = null;
  },
  mounted() {
    this.discoverDirectories();
  },
  beforeUnmount() {
    clearTimeout(this.discoverTimer);
  },
  methods: {
    requestClose() {
      if (!this.creating) this.$emit('close');
    },
    selectDurationPreset(seconds) {
      this.maxDurationSeconds = seconds;
      this.discoverDirectories();
    },
    clearKeyword() {
      this.keyword = '';
      this.discoverDirectories();
    },
    scheduleDiscover() {
      clearTimeout(this.discoverTimer);
      this.discoverTimer = setTimeout(() => {
        this.discoverTimer = null;
        this.discoverDirectories();
      }, 250);
    },
    normalizedMaxDuration() {
      const n = Number(this.maxDurationSeconds);
      if (!Number.isFinite(n) || n <= 0) return 60;
      return Math.min(1800, Math.max(5, n));
    },
    normalizedMinCount() {
      const n = Math.round(Number(this.minCount));
      if (!Number.isFinite(n) || n < 2) return 2;
      return Math.min(500, n);
    },
    async discoverDirectories() {
      clearTimeout(this.discoverTimer);
      this.discoverTimer = null;
      const gen = this.discoverGeneration.next();
      this.discovering = true;
      this.discoverError = '';
      try {
        const res = await DiscoverShortVideoMergeDirs({
          max_duration_seconds: this.normalizedMaxDuration(),
          min_count: this.normalizedMinCount(),
          keyword: this.keyword.trim()
        });
        if (!this.discoverGeneration.isCurrent(gen)) return;
        const dirs = Array.isArray(res?.directories) ? res.directories : [];
        this.directories = dirs;
        if (dirs.length === 0) {
          this.selectedDirectory = '';
          this.preview = null;
          this.editableGroups = [];
        } else if (dirs.some(d => d.directory === this.selectedDirectory)) {
          this.loadPreview();
        } else {
          this.selectedDirectory = dirs[0].directory;
          this.loadPreview();
        }
      } catch (err) {
        if (!this.discoverGeneration.isCurrent(gen)) return;
        this.discoverError = `扫描同目录短视频失败：${editErrorText(err)}`;
      } finally {
        if (this.discoverGeneration.isCurrent(gen)) this.discovering = false;
      }
    },
    selectDirectory(directory) {
      if (!directory || directory === this.selectedDirectory) return;
      this.selectedDirectory = directory;
      this.loadPreview();
    },
    toggleDescending() {
      this.descending = !this.descending;
      this.loadPreview();
    },
    async loadPreview() {
      if (!this.selectedDirectory) return;
      const gen = this.previewGeneration.next();
      this.previewLoading = true;
      this.previewError = '';
      try {
        const res = await PreviewShortVideoMergeDirectory({
          directory: this.selectedDirectory,
          max_duration_seconds: this.normalizedMaxDuration(),
          sort_by: this.sortBy,
          descending: Boolean(this.descending),
          group_mode: this.groupMode
        });
        if (!this.previewGeneration.isCurrent(gen)) return;
        this.preview = res || null;
        this.editableGroups = this.buildEditableGroups(res);
      } catch (err) {
        if (!this.previewGeneration.isCurrent(gen)) return;
        this.previewError = `读取目录预览失败：${editErrorText(err)}`;
        this.editableGroups = [];
      } finally {
        if (this.previewGeneration.isCurrent(gen)) this.previewLoading = false;
      }
    },
    buildEditableGroups(preview) {
      const clipByID = new Map();
      for (const clip of preview?.clips || []) {
        clipByID.set(Number(clip.video_id), clip);
      }
      const rawGroups = Array.isArray(preview?.groups) ? preview.groups : [];
      return rawGroups.map((g, index) => {
        const clips = (g.video_ids || []).map(id => {
          const info = clipByID.get(Number(id)) || { video_id: id, name: `视频 #${id}` };
          return {
            video_id: Number(id),
            name: info.name || `视频 #${id}`,
            duration_seconds: Number(info.duration_seconds || 0),
            size_bytes: Number(info.size_bytes || 0),
            display_width: Number(info.display_width || info.width || 0),
            display_height: Number(info.display_height || info.height || 0),
            frame_rate: info.frame_rate || '',
            chapter_title: info.chapter_title || '',
            included: true
          };
        });
        return {
          group_key: g.group_key || `group-${index}`,
          label: g.label || '',
          suggested_title: g.suggested_title || '',
          output_base_name: g.suggested_output_name || g.suggested_title || '',
          mode: g.suggested_mode || 'precise',
          orientation: g.orientation || '',
          hdr: Boolean(g.hdr),
          width: Number(g.width || 0),
          height: Number(g.height || 0),
          frame_rate: g.frame_rate || '',
          fast_eligible: Boolean(g.fast_eligible),
          fast_ineligible_reason: g.fast_ineligible_reason || '',
          included: clips.length >= 2,
          expanded: clips.length <= 20,
          clips
        };
      });
    },
    activeClipCount(group) {
      return (group?.clips || []).filter(clip => clip.included).length;
    },
    activeDurationSeconds(group) {
      return (group?.clips || []).reduce((sum, clip) => (clip.included ? sum + Number(clip.duration_seconds || 0) : sum), 0);
    },
    activeSizeBytes(group) {
      return (group?.clips || []).reduce((sum, clip) => (clip.included ? sum + Number(clip.size_bytes || 0) : sum), 0);
    },
    moveClip(group, index, delta) {
      const target = index + delta;
      if (index < 0 || index >= group.clips.length || target < 0 || target >= group.clips.length) return;
      const [moved] = group.clips.splice(index, 1);
      group.clips.splice(target, 0, moved);
    },
    onClipDragStart(groupKey, index, event) {
      this.dragState = { groupKey, fromIndex: index, overIndex: index };
      if (event?.dataTransfer) {
        event.dataTransfer.effectAllowed = 'move';
        event.dataTransfer.setData('text/plain', String(index));
      }
    },
    onClipDragOver(groupKey, index) {
      if (!this.dragState || this.dragState.groupKey !== groupKey) return;
      this.dragState.overIndex = index;
    },
    onClipDragLeave(groupKey, index) {
      if (this.dragState && this.dragState.groupKey === groupKey && this.dragState.overIndex === index) {
        this.dragState.overIndex = null;
      }
    },
    onClipDrop(group, toIndex) {
      const state = this.dragState;
      this.dragState = null;
      if (!state || state.groupKey !== group.group_key) return;
      const fromIndex = state.fromIndex;
      if (fromIndex === toIndex || fromIndex < 0 || fromIndex >= group.clips.length || toIndex < 0 || toIndex >= group.clips.length) return;
      const [moved] = group.clips.splice(fromIndex, 1);
      group.clips.splice(toIndex, 0, moved);
    },
    onClipDragEnd() {
      this.dragState = null;
    },
    async createProjects() {
      const selected = this.creatableGroups;
      if (!selected.length || this.creating) return;
      this.creating = true;
      try {
        const groups = selected.map(group => {
          const active = group.clips.filter(clip => clip.included);
          const chapterTitles = {};
          for (const clip of active) {
            if (clip.chapter_title) chapterTitles[clip.video_id] = clip.chapter_title;
          }
          return {
            title: group.suggested_title || group.output_base_name.trim() || '',
            output_base_name: group.output_base_name.trim(),
            mode: group.mode === 'fast' ? 'fast' : 'precise',
            video_ids: active.map(clip => clip.video_id),
            chapter_titles: chapterTitles,
            spec_source_video_id: 0,
            write_chapters: Boolean(this.writeChapters),
            inherit_tags: Boolean(this.inheritTags),
            inherit_collections: Boolean(this.inheritCollections)
          };
        });
        const projects = await CreateBatchMergeProjects({ groups });
        const createdList = Array.isArray(projects) ? projects : [];
        notifySuccess(`已创建 ${createdList.length || groups.length} 个合并草稿`);
        this.$emit('created', createdList);
      } catch (err) {
        notifyError(`创建合并草稿失败：${editErrorText(err)}`);
      } finally {
        this.creating = false;
      }
    },
    bytes: formatBytes,
    formatDurationSeconds(seconds) {
      return formatEditTime(Math.max(0, Number(seconds || 0)) * 1000);
    },
    fpsLabel(rate) {
      const fps = parseFrameRate(rate);
      return fps > 0 ? `${Math.round(fps * 1000) / 1000} fps` : '';
    },
    orientationLabel(orientation) {
      return ORIENTATION_LABELS[orientation] || '';
    },
    orientationSummary(dir) {
      const parts = [];
      if (dir.landscape_count > 0) parts.push(`横屏 ${dir.landscape_count}`);
      if (dir.portrait_count > 0) parts.push(`竖屏 ${dir.portrait_count}`);
      if (dir.square_count > 0) parts.push(`方形 ${dir.square_count}`);
      if (dir.unknown_orientation_count > 0) parts.push(`未知 ${dir.unknown_orientation_count}`);
      return parts.join(' · ');
    }
  }
};
</script>

<style scoped>
.short-merge-layout {
  display: grid;
  grid-template-columns: minmax(290px, 360px) minmax(0, 1fr);
  gap: var(--space-4);
  min-height: 0;
  height: 100%;
}
.short-merge-sidebar {
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
  min-width: 0;
  padding-inline-end: var(--space-3);
  border-inline-end: 1px solid var(--hairline-faint);
}
.short-merge-filters {
  display: grid;
  gap: var(--space-2);
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}
.short-merge-filter-group {
  display: grid;
  gap: var(--space-1);
}
.short-merge-filter-label {
  font-size: var(--fs-caption);
  color: var(--text-secondary);
  font-weight: var(--fw-semibold);
}
.short-merge-presets {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-1);
}
.short-merge-preset {
  height: var(--space-6);
  padding: 0 var(--space-2);
  border: 1px solid var(--hairline);
  background: var(--panel-bg);
  color: var(--text-secondary);
}
.short-merge-preset.is-active {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
}
.short-merge-filter-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}
.short-merge-inline-num, .short-merge-inline-field {
  display: inline-flex;
  align-items: center;
  gap: var(--space-1);
  font-size: var(--fs-caption);
  color: var(--text-secondary);
}
.short-merge-num-input.short-merge-num-input {
  width: 68px;
  font-variant-numeric: tabular-nums;
}
.short-merge-search {
  display: flex;
  flex: 1 1 130px;
  align-items: center;
  gap: var(--space-1);
  min-height: var(--h-compact);
  padding-inline: var(--space-2);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-sm);
  background: var(--input-bg);
  color: var(--text-secondary);
}
.short-merge-search:focus-within { border-color: var(--accent-color); }
.short-merge-search input {
  appearance: none;
  flex: 1;
  min-width: 0;
  border: 0;
  outline: 0;
  background: transparent;
  color: var(--text-primary);
  font-size: var(--fs-caption);
}
.short-merge-dir-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: var(--space-2);
  overflow-y: auto;
  min-height: 0;
}
.short-merge-dir-card {
  display: grid;
  gap: var(--space-1);
  width: 100%;
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
  color: inherit;
  text-align: start;
  cursor: pointer;
  transition: border-color var(--transition), background var(--transition);
}
.short-merge-dir-card:hover {
  border-color: var(--border-strong);
  background: var(--control-hover-bg);
}
.short-merge__check {
  display: inline-flex;
  align-items: center;
  gap: var(--space-1);
  font-size: var(--fs-secondary);
  cursor: pointer;
}
.short-merge__check input {
  accent-color: var(--accent-color);
}
.short-merge-dir-card.is-selected {
  border-color: var(--accent-color);
  background: var(--accent-soft);
}
.short-merge-dir-card__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}
.short-merge-dir-card__name {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--fs-body);
}
.short-merge-dir-card__path {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--fs-caption);
  color: var(--text-secondary);
}
.short-merge-dir-card__meta {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-1);
  font-size: var(--fs-caption);
  color: var(--text-secondary);
  font-variant-numeric: tabular-nums;
}
.short-merge-main {
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
  min-width: 0;
  overflow-y: auto;
}
.short-merge-toolbar {
  display: grid;
  gap: var(--space-2);
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}
.short-merge-toolbar__row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2) var(--space-3);
}
.short-merge-control {
  display: inline-flex;
  align-items: center;
  gap: var(--space-2);
  font-size: var(--fs-secondary);
}
.short-merge-options {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2) var(--space-4);
  padding-top: var(--space-2);
  border-top: 1px solid var(--hairline-faint);
}
.short-merge-groups {
  display: grid;
  gap: var(--space-3);
}
.short-merge-group {
  display: grid;
  gap: var(--space-2);
  padding: var(--space-3);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-bg);
}
.short-merge-group.is-excluded {
  opacity: 0.65;
}
.short-merge-group__head {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}
.short-merge-group__check {
  font-weight: var(--fw-semibold);
}
.short-merge-group__title {
  font-size: var(--fs-body);
}
.short-merge-group__badges {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-1);
}
.short-merge-group__name-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}
.short-merge-group__name-label {
  display: flex;
  flex: 1 1 260px;
  align-items: center;
  gap: var(--space-2);
  font-size: var(--fs-secondary);
  color: var(--text-secondary);
}
.short-merge-group__name-label span { flex: none; }
.short-merge-group__name-input.short-merge-group__name-input {
  flex: 1;
  min-width: 140px;
}
.short-merge-group__reason { margin: 0; }
.short-merge-clips {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  gap: var(--space-1);
}
.short-merge-clip {
  display: grid;
  grid-template-columns: auto auto auto minmax(0, 1fr) auto;
  align-items: center;
  gap: var(--space-2);
  padding: var(--space-2);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-sm);
  background: var(--panel-subtle-bg);
}
.short-merge-clip.is-unchecked { opacity: 0.55; }
.short-merge-clip.is-drop-target {
  border-color: var(--accent-color);
  background: var(--accent-soft);
}
.short-merge-clip__drag {
  cursor: grab;
  color: var(--text-muted);
  user-select: none;
  font-family: var(--font-mono);
}
.short-merge-clip__index {
  min-width: var(--space-5);
  justify-content: center;
  font-family: var(--font-mono);
}
.short-merge-clip__info {
  display: grid;
  min-width: 0;
}
.short-merge-clip__name {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
}
.short-merge-clip__actions {
  display: flex;
  align-items: center;
  gap: var(--space-1);
}
.short-merge-loading { padding: var(--space-4); }

@media (max-width: 820px) {
  .short-merge-layout {
    grid-template-columns: minmax(0, 1fr);
  }
  .short-merge-sidebar {
    padding-inline-end: 0;
    border-inline-end: 0;
    border-bottom: 1px solid var(--hairline-faint);
    padding-bottom: var(--space-3);
  }
}
</style>
