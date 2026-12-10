<template>
  <section class="page-content manage-home" data-test="manage-home">
    <!-- 管理首页（D-UI-03）：四张统计卡点开对应动作；「最近的变化」只列本次会话收到的事件。 -->
    <PageHeader title="管理" subtitle="维护片库：待处理的事、能回收的空间、在跑的任务和磁盘状态" />

    <div class="manage-home__cards" data-test="manage-home-cards">
      <StatTile
        v-for="card in cards"
        :key="card.key"
        tag="button"
        :tone="card.tone"
        :icon="card.icon"
        :value="card.value"
        :unit="card.unit"
        :label="card.label"
        :note="card.note"
        :aria-busy="card.loading ? 'true' : undefined"
        :data-test="`manage-card-${card.key}`"
        @click="openCard(card.key)"
      />
    </div>

    <section class="recap-section" data-test="manage-home-shortcuts">
      <header class="recap-section__head">
        <h3>常用工作区</h3>
        <small>高频管理入口，直达片库整理与数据维护</small>
      </header>
      <div class="manage-home__shortcuts">
        <button
          v-for="item in WORKSPACE_SHORTCUTS"
          :key="item.key"
          type="button"
          class="btn-plain manage-home__shortcut"
          :data-test="`manage-shortcut-${item.key}`"
          @click="$emit('navigate', item.key)"
        >
          <span class="manage-home__shortcut-icon" aria-hidden="true">
            <AppIcon :name="item.icon" :size="20" />
          </span>
          <span class="manage-home__shortcut-body">
            <strong>{{ item.label }}</strong>
            <span>{{ item.note }}</span>
          </span>
          <AppIcon name="chevron-right" :size="16" class="manage-home__shortcut-arrow" />
        </button>
      </div>
    </section>

    <section class="recap-section" data-test="manage-home-changes">
      <header class="recap-section__head">
        <h3>最近的变化</h3>
        <small>本次打开应用以来收到的扫描、下载查重与备份</small>
      </header>
      <div class="manage-home__changes-panel">
        <ul v-if="changes.length" class="manage-home__changes">
          <li v-for="item in changes" :key="item.id" class="manage-home__change-item">
            <button
              type="button"
              class="btn-plain manage-home__change"
              :disabled="!item.page"
              data-test="manage-change"
              @click="item.page && $emit('navigate', item.page)"
            >
              <span :class="['manage-home__change-dot', { 'manage-home__change-dot--muted': !item.page }]" aria-hidden="true"></span>
              <time>{{ formatClock(item.at) }}</time>
              <strong>{{ item.title }}</strong>
              <span>{{ item.detail }}</span>
              <AppIcon v-if="item.page" name="chevron-right" :size="16" class="manage-home__change-arrow" />
            </button>
          </li>
        </ul>
        <p v-else class="recap-muted manage-home__changes-empty" data-test="manage-changes-empty">本次打开应用以来还没有新的扫描、下载查重或备份。</p>
        <div v-if="allChanges.length > MANAGE_CHANGES_SHOWN" class="manage-home__changes-footer">
          <button
            type="button"
            class="btn btn--secondary btn--sm manage-home__changes-toggle"
            data-test="manage-changes-toggle"
            @click="changesExpanded = !changesExpanded"
          >{{ changesExpanded ? '收起' : `显示全部 ${allChanges.length} 条` }}</button>
        </div>
      </div>
    </section>
  </section>
</template>

<script>
// 四张卡各自取数、各自失败：一张读不到只在这张卡上写一句，不影响别的卡。
//   待处理 → GetPendingWorkSummary；可回收 → 两份清理分析结果按存储体检的 reclaimSummary 口径折算；
//   运行中的任务 → 登记表快照（GetBackgroundTasks，之后跟 background-tasks 事件）；
//   离线的硬盘 → 扫描目录 + 实时同步的根状态（unavailable 即目录当前不可访问），按卷合并。
// 「最近的变化」读 utils/sessionChanges.js，由 App 在已有的事件处理里喂数据。
import { markRaw } from 'vue';
import {
  GetAllDirectories, GetBackgroundTasks, GetCleanupStatus, GetImageCleanupStatus, GetLibraryWatcherStatus, GetPendingWorkSummary
} from '../../../wailsjs/go/app/App';
import AppIcon from '../ui/AppIcon.vue';
import PageHeader from '../ui/PageHeader.vue';
import StatTile from '../ui/StatTile.vue';
import { runtimeEventsMixin } from '../video-list/runtimeEvents.js';
import { translateBackendError } from '../../utils/feedback.js';
import { backgroundTaskLabel } from '../../utils/idleScheduling.js';
import { formatClock } from '../../utils/recap.js';
import { sessionChanges } from '../../utils/sessionChanges.js';
import { reclaimHeadline, reclaimSummary } from '../../utils/storageReclaim.js';

export const MANAGE_CHANGES_SHOWN = 10;

// 统计卡图标：图标集 ui/icons.js 里的名字（D-UD-06）。
const ICONS = { pending: 'inbox', reclaim: 'trash', tasks: 'activity', disks: 'disk' };
const WORKSPACE_SHORTCUTS = Object.freeze([
  { key: 'library-manage', label: '片库管理', icon: 'videos', note: '浏览、筛选、标签与批量整理' },
  { key: 'photos-manage', label: '图片管理', icon: 'images', note: '图片库浏览、评分与筛选' },
  { key: 'cleanup', label: '清理中心', icon: 'trash', note: '重复媒体清理与空间回收' },
  { key: 'entities-manage', label: '人物与作品集', icon: 'collection', note: '维护演员、人物与系列作品集' },
  { key: 'data-care', label: '数据维护', icon: 'shield', note: '存储体检、一致性核查与修复' },
  { key: 'insights', label: '片库洞察', icon: 'chart', note: '体积分布、目录与画质统计' }
]);

// 扫描目录所在的卷：/Volumes/<名字> 一块盘，其余算系统盘（与洞察页的卷统计同一口径）。
export function volumeOf(path) {
  const match = String(path || '').match(/^(\/Volumes\/[^/]+|\/)/);
  return match ? match[1] : String(path || '');
}

// 只有实时同步在看着的根（watching / unavailable）才知道在不在线；其余状态不猜。
export function offlineDisks(directories, watcherStatus) {
  const states = new Map((watcherStatus?.roots || []).map(root => [Number(root.directory_id), root.state]));
  let known = 0;
  const offline = [];
  for (const directory of directories || []) {
    const state = states.get(Number(directory?.id));
    if (state === 'watching' || state === 'unavailable') known++;
    if (state === 'unavailable') offline.push(directory);
  }
  return { total: (directories || []).length, known, offlineDirectories: offline.length, offlineVolumes: new Set(offline.map(item => volumeOf(item.path))).size };
}

function blankBlock() {
  return { loading: true, error: '' };
}

function failureText(err) {
  return `读取失败：${translateBackendError(err?.message || err)}`;
}

export default {
  name: 'ManageHomePage',
  components: { AppIcon, PageHeader, StatTile },
  mixins: [runtimeEventsMixin],
  // pageActive：宿主把页面切回来时为 true，这里静默重取一遍（离开期间计数可能变了）。
  props: {
    pageActive: { type: Boolean, default: true },
    videosVersion: { type: Number, default: 0 },
    imagesVersion: { type: Number, default: 0 }
  },
  emits: ['navigate', 'run-command', 'open-pending-work', 'open-task-center'],
  data() {
    return {
      pending: { ...blankBlock(), summary: null },
      reclaim: { ...blankBlock(), video: null, image: null },
      tasks: { ...blankBlock(), running: [] },
      disks: { ...blankBlock(), directories: [], watcher: null },
      generation: 0,
      // 「最近的变化」默认列前 MANAGE_CHANGES_SHOWN 条，内存里最多留 50 条（SESSION_CHANGE_LIMIT），展开看全部。
      changesExpanded: false,
      MANAGE_CHANGES_SHOWN,
      WORKSPACE_SHORTCUTS
    };
  },
  computed: {
    allChanges() { return sessionChanges(); },
    changes() { return this.changesExpanded ? this.allChanges : this.allChanges.slice(0, MANAGE_CHANGES_SHOWN); },
    cards() {
      const card = (key, label, block, describe) => {
        if (block.loading && !block.ready) return { key, label, loading: true, value: '…', unit: '', note: '正在读取' };
        if (block.error) return { key, label, loading: false, value: '—', unit: '', note: block.error };
        return { key, label, loading: false, unit: '', ...describe() };
      };
      return [
        { tone: 'accent', icon: ICONS.pending, ...card('pending', '待处理', this.pending, () => {
          const total = Number(this.pending.summary?.total || 0);
          return { value: total, unit: '项', note: total > 0 ? '审阅、清理与资料更新，点开逐项处理' : '没有待处理的事项' };
        }) },
        { tone: 'danger', icon: ICONS.reclaim, ...card('reclaim', '可回收', this.reclaim, () => reclaimHeadline(reclaimSummary(this.reclaim.video, this.reclaim.image))) },
        { tone: 'accent', icon: ICONS.tasks, ...card('tasks', '运行中的任务', this.tasks, () => {
          const running = this.tasks.running;
          const names = running.slice(0, 2).map(backgroundTaskLabel).join('、');
          return { value: running.length, unit: '个', note: running.length ? `${names}${running.length > 2 ? ' 等' : ''}` : '没有在跑的后台任务' };
        }) },
        { tone: 'warning', icon: ICONS.disks, ...card('disks', '离线的硬盘', this.disks, () => this.diskHeadline()) }
      ];
    }
  },
  watch: {
    pageActive(active) { if (active) this.load(); },
    videosVersion() { if (this.pageActive) this.load(); },
    imagesVersion() { if (this.pageActive) this.load(); }
  },
  mounted() {
    this.registerRuntimeEvent('background-tasks', running => { this.tasks = { loading: false, ready: true, error: '', running: running || [] }; });
    this.registerRuntimeEvent('library-watcher-status', status => { if (this.disks.ready) this.disks = { ...this.disks, watcher: status }; });
    this.load();
  },
  beforeUnmount() {
    this.generation++;
  },
  methods: {
    formatClock,
    // 四块并行；每块只认最新一轮的结果，重取时保留上一轮的数字（ready）直到新结果回来。
    load() {
      const generation = ++this.generation;
      const run = async (name, fetch) => {
        this[name] = { ...this[name], loading: true, error: '' };
        try {
          const patch = await fetch();
          if (generation === this.generation) this[name] = { ...this[name], ...patch, loading: false, ready: true, error: '' };
        } catch (err) {
          if (generation === this.generation) this[name] = { ...this[name], loading: false, error: failureText(err) };
        }
      };
      return Promise.all([
        run('pending', async () => ({ summary: await GetPendingWorkSummary() })),
        run('reclaim', async () => {
          const [video, image] = await Promise.all([GetCleanupStatus(), GetImageCleanupStatus()]);
          return { video: video ? markRaw(video) : null, image: image ? markRaw(image) : null };
        }),
        run('tasks', async () => ({ running: (await GetBackgroundTasks()) || [] })),
        run('disks', async () => {
          const [directories, watcher] = await Promise.all([GetAllDirectories(), GetLibraryWatcherStatus()]);
          return { directories: directories || [], watcher };
        })
      ]);
    },
    diskHeadline() {
      const disks = offlineDisks(this.disks.directories, this.disks.watcher);
      if (disks.total === 0) return { value: 0, unit: '块', note: '还没有添加扫描目录' };
      if (disks.known === 0) return { value: '—', unit: '', note: '实时同步没有在看这些目录，判断不了在不在线' };
      if (disks.offlineVolumes === 0) return { value: 0, unit: '块', note: `${disks.total} 个扫描目录都能访问` };
      return { value: disks.offlineVolumes, unit: '块', note: `${disks.offlineDirectories} 个扫描目录当前不可访问` };
    },
    openCard(key) {
      if (key === 'pending') this.$emit('open-pending-work');
      else if (key === 'reclaim') this.$emit('run-command', 'library.openCleanup', '清理中心');
      else if (key === 'tasks') this.$emit('open-task-center');
      else if (key === 'disks') this.$emit('navigate', 'settings');
    }
  }
};
</script>

<style scoped>
.manage-home { display: grid; gap: 26px; align-content: start; padding-bottom: 56px; }
.manage-home > :deep(.ui-page-header) { margin-bottom: 0; }
.manage-home__cards { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 16px; }

.manage-home__shortcuts { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; }
.manage-home__shortcut {
  display: flex;
  align-items: center;
  gap: 12px;
  min-width: 0;
  padding: 14px 16px;
  border: 1px solid var(--hairline);
  border-radius: var(--radius-lg);
  background: var(--panel-bg);
  box-shadow: var(--shadow-card);
  color: var(--text-primary);
  text-align: left;
  transition: border-color var(--transition), background var(--transition), box-shadow var(--transition), transform var(--transition);
}
.manage-home__shortcut:hover {
  border-color: var(--border-strong);
  box-shadow: var(--shadow-card-hover);
  transform: translateY(-1px);
}
.manage-home__shortcut:active { transform: translateY(0); }
.manage-home__shortcut-icon {
  display: inline-grid;
  place-items: center;
  flex: none;
  width: 38px;
  height: 38px;
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
  color: var(--accent-text);
  transition: border-color var(--transition), background var(--transition);
}
.manage-home__shortcut:hover .manage-home__shortcut-icon {
  border-color: var(--accent-border);
  background: var(--accent-soft);
}
.manage-home__shortcut-body { display: grid; gap: 2px; flex: 1; min-width: 0; }
.manage-home__shortcut-body strong {
  color: var(--text-primary);
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
  line-height: 1.35;
}
.manage-home__shortcut-body span {
  overflow: hidden;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  line-height: 1.4;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.manage-home__shortcut-arrow {
  flex: none;
  color: var(--text-muted);
  transition: color var(--transition), transform var(--transition);
}
.manage-home__shortcut:hover .manage-home__shortcut-arrow {
  color: var(--accent-text);
  transform: translateX(2px);
}

.manage-home__changes-panel {
  border: 1px solid var(--hairline);
  border-radius: var(--radius-lg);
  background: var(--panel-bg);
  box-shadow: var(--shadow-card);
  overflow: hidden;
}
.manage-home__changes { display: grid; margin: 0; padding: 0; list-style: none; }
.manage-home__change-item + .manage-home__change-item { border-top: 1px solid var(--hairline-soft); }
.manage-home__change {
  display: grid;
  grid-template-columns: 8px 46px minmax(110px, auto) minmax(0, 1fr) auto;
  align-items: center;
  gap: var(--space-3);
  width: 100%;
  padding: 12px 16px;
  color: var(--text-primary);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-regular);
  text-align: left;
  transition: background var(--transition);
}
.manage-home__change:hover:not(:disabled) { background: var(--row-hover-bg); }
.manage-home__change-dot {
  width: 7px;
  height: 7px;
  border-radius: var(--radius-pill);
  background: var(--accent-color);
  box-shadow: 0 0 0 3px var(--accent-soft);
}
.manage-home__change-dot--muted {
  background: var(--text-muted);
  box-shadow: none;
}
.manage-home__change time {
  color: var(--text-muted);
  font-family: var(--font-mono);
  font-size: var(--fs-caption);
  font-variant-numeric: tabular-nums;
}
.manage-home__change strong { font-size: var(--fs-secondary); font-weight: var(--fw-semibold); }
.manage-home__change > span:not(.manage-home__change-dot) {
  overflow: hidden;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  text-overflow: ellipsis;
  white-space: nowrap;
}
.manage-home__change-arrow {
  color: var(--text-muted);
  transition: color var(--transition), transform var(--transition);
}
.manage-home__change:hover:not(:disabled) .manage-home__change-arrow {
  color: var(--accent-text);
  transform: translateX(2px);
}
.manage-home__changes-empty { margin: 0; padding: 20px 18px; }
.manage-home__changes-footer {
  display: flex;
  align-items: center;
  padding: 10px 16px;
  border-top: 1px solid var(--hairline-soft);
  background: var(--panel-subtle-bg);
}
.manage-home__changes-toggle { justify-self: start; }

@media (max-width: 1060px) {
  .manage-home__cards { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .manage-home__shortcuts { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}
@media (max-width: 600px) {
  .manage-home__cards { grid-template-columns: minmax(0, 1fr); }
  .manage-home__shortcuts { grid-template-columns: minmax(0, 1fr); }
}
</style>
