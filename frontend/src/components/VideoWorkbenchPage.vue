<template>
  <section class="page-content workbench-page" :class="{ 'workbench-page--crop': project?.kind === 'crop', 'workbench-page--projects': projectsOpen }" data-test="workbench-page">
    <PageHeader title="视频工作台" :subtitle="project?.kind === 'crop' ? '调整裁剪画面与导出范围。' : '顺序合并、批量去片头、高清替换与画面裁剪。整片裁剪可按项目设置替换原文件，其他编辑成品另存入库。'">
      <template #actions>
        <button type="button" class="btn btn--secondary btn--sm" data-test="workbench-short-merge-discover" @click="discoveryOpen = true">
          <AppIcon name="folder" :size="16" />发现同目录短视频
        </button>
      </template>
    </PageHeader>
    <AppBanner
      v-if="cleanupUndoBanner"
      tone="success"
      :title="`已将 ${cleanupUndoBanner.count} 个原短视频移入废纸篓`"
      message="合并成品已保留。如需恢复原短视频，可点击右侧按钮整批从废纸篓还原。"
      data-test="workbench-cleanup-undo-banner"
    >
      <template #actions>
        <button
          type="button"
          class="btn btn--secondary btn--sm"
          :disabled="cleanupUndoBanner.restoring"
          data-test="workbench-cleanup-undo"
          @click="undoMergeCleanup"
        >{{ cleanupUndoBanner.restoring ? '正在恢复…' : '撤销清理' }}</button>
        <button
          type="button"
          class="btn btn--ghost btn--sm"
          :disabled="cleanupUndoBanner.restoring"
          data-test="workbench-cleanup-dismiss"
          @click="cleanupUndoBanner = null"
        >关闭</button>
      </template>
    </AppBanner>
    <div class="workbench-layout">
      <EditProjectList
        v-show="project?.kind !== 'crop' || projectsOpen"
        :projects="visibleProjects"
        :show-completed-crops="showCompletedCrops"
        :has-hidden-crops="hasHiddenCrops"
        :selected-id="selectedId"
        :busy="busy"
        :error="listError"
        :has-more="listHasMore"
        :loading-more="listLoadingMore"
        @select="selectProject"
        @load-more="loadMoreProjects"
        @refresh="refreshAll"
        @toggle-completed-crops="showCompletedCrops = !showCompletedCrops"
        @cancel="cancelExport"
        @requeue="requeueFromList"
        @delete="deleteProject"
      />
      <div class="workbench-main">
        <EmptyState v-if="!selectedId" icon="videos" title="从左侧选择一个编辑项目" message="在片库里多选视频后点「合并为新视频」或「批量去片头」，或在行菜单选「高清替换…」「裁剪画面…」，新项目会出现在左侧。" data-test="workbench-placeholder">
          <template #actions>
            <button type="button" class="btn btn--primary btn--sm" data-test="workbench-empty-short-merge-discover" @click="discoveryOpen = true">
              <AppIcon name="folder" :size="16" />发现同目录短视频
            </button>
          </template>
        </EmptyState>
        <div v-else-if="!project" class="workbench-loading" role="status" aria-label="正在读取项目"><SkeletonBlock :lines="4" /></div>
        <template v-else>
          <header class="workbench-project" data-test="workbench-project">
            <div class="workbench-project__identity">
              <button v-if="project.kind === 'crop'" type="button" class="btn btn--secondary btn--sm workbench-project__toggle" aria-controls="workbench-edit-projects" :aria-expanded="projectsOpen" @click="projectsOpen = !projectsOpen">
                <AppIcon name="folder" />
                编辑项目
                <AppBadge :count="visibleProjects.length" :title="`${visibleProjects.length} 个可见项目`" />
              </button>
              <div v-if="visibleProjects.length > 1 && visibleProjectIndex !== -1" class="workbench-project__nav" role="group" aria-label="切换编辑项目">
                <button type="button" class="btn-icon btn--sm" aria-label="上一项" title="上一项" data-test="workbench-prev-project" :disabled="visibleProjectIndex === 0" @click="selectProject(visibleProjects[visibleProjectIndex - 1].id)">
                  <AppIcon name="chevron-left" />
                </button>
                <button type="button" class="btn-icon btn--sm" aria-label="下一项" title="下一项" data-test="workbench-next-project" :disabled="visibleProjectIndex === visibleProjects.length - 1" @click="selectProject(visibleProjects[visibleProjectIndex + 1].id)">
                  <AppIcon name="chevron-right" />
                </button>
              </div>
              <div class="workbench-project__summary">
                <h3 :title="project.title || '未命名项目'">{{ project.title || '未命名项目' }}</h3>
                <div class="workbench-project__meta">
                  <AppBadge>{{ kindLabel(project.kind) }}</AppBadge>
                  <AppBadge :tone="statusTone(projectDisplayStatus)">{{ projectDisplayStatus === 'replace_recovery_pending' ? '待恢复' : statusLabel(projectDisplayStatus) }}</AppBadge>
                  <span class="workbench-project__revision">版本 {{ project.revision }}</span>
                </div>
              </div>
            </div>
            <div class="workbench-project__actions">
              <span v-if="saving" class="help-text" data-test="workbench-saving">正在保存…</span>
              <button v-if="cancellable" type="button" class="btn btn--secondary btn--sm" data-test="workbench-cancel-export" @click="cancelExport(project)">取消导出</button>
              <button v-if="duplicable" type="button" class="btn btn--secondary btn--sm" data-test="workbench-duplicate" :disabled="Boolean(busy[project.id])" @click="duplicateProject(project)">复制为新草稿</button>
              <button v-if="project.kind === 'crop' && showExport" type="button" class="btn btn--secondary btn--sm" aria-controls="workbench-export-settings" :aria-expanded="exportOpen" data-test="crop-open-export" @click="exportOpen = !exportOpen" @keydown.esc.stop="exportOpen = false">导出设置</button>
              <button v-if="project.kind === 'crop' && showExport" type="button" class="btn btn--primary btn--sm" :disabled="queueBusy || saving || cropInteracting || (editable && !cropReady)" data-test="crop-export" @click="queue([])">{{ queueBusy ? '正在检查并导出…' : (requeueable ? '继续未完成项' : (recipe.crop?.publish_policy === 'replace_full' ? '导出（整片替换原文件）' : '导出')) }}</button>
            </div>
          </header>
          <p v-if="project.error_message && project.status !== 'completed'" class="edit-error" data-test="workbench-project-error">{{ project.error_message }}</p>
          <p v-if="!editable && project.status !== 'analyzing'" class="help-text" data-test="workbench-readonly">项目已排队或已导出，配方只读。</p>

          <component
            :is="editorComponent"
            :key="`editor-${project.id}`"
            :recipe="recipe"
            :editable="editable && !queueBusy"
            :preflight="preflight"
            :preflight-loading="preflightLoading"
            :fast-preflight="fastPreflight"
            :analysis="project.analysis"
            :analyzing="analyzing"
            :analysis-progress="analysisProgress"
            :navigate-frame="navigateFrame"
            :load-source="loadCropSource"
            :videos="videos"
            @change="onRecipeChange"
            @analyze="analyze"
            @cancel-analysis="cancelAnalysis"
            @run-preflight="runPreflight"
            @ready="cropReady = $event"
            @interacting="cropInteracting = $event"
          />

          <div v-if="project.kind === 'crop' && showExport && exportOpen" class="workbench-drawer-backdrop" @click="exportOpen = false"></div>
          <aside v-if="showExport" v-show="project.kind !== 'crop' || exportOpen" id="workbench-export-settings" :class="{ 'workbench-export-drawer': project.kind === 'crop' }" aria-label="导出设置" @keydown.esc.stop="exportOpen = false">
            <header v-if="project.kind === 'crop'" class="workbench-export-drawer__header">
              <h3>导出设置</h3>
              <button type="button" class="btn-icon btn--sm workbench-export-close" data-test="workbench-export-close" aria-label="收起导出设置" title="收起导出设置" @click="exportOpen = false">
                <AppIcon name="close" />
              </button>
            </header>
            <EditExportPanel
              :key="`export-${project.id}`"
              :project="project"
              :recipe="recipe"
              :preflight="preflight"
              :loading="preflightLoading"
              :error="preflightError"
              :editable="editable && !queueBusy"
              :requeue="requeueable"
              :busy="queueBusy || saving || (project.kind === 'crop' && (cropInteracting || (editable && !cropReady)))"
              :missing-keys="missingKeys"
              :videos="videos"
              @run-preflight="runPreflight"
              @set-mode="setMode"
              @change="onRecipeChange"
              @queue="queue"
            />
          </aside>

          <EditResults
            v-if="project.items && project.items.length"
            :key="`results-${project.id}`"
            :project="project"
            @open-video="$emit('open-video', $event)"
            @cleanup-sources="cleanupSafeSources"
            @recover-replacement="retryReplacement"
          />
        </template>
      </div>
    </div>
    <ShortVideoMergeDiscoveryDialog
      v-if="discoveryOpen"
      @close="discoveryOpen = false"
      @created="onBatchMergeCreated"
    />
  </section>
</template>

<script>
import {
  DeleteVideosWithResult, RestoreTrashBatch, RetryEditReplacementRecovery, GetEditCropSource, NavigateEditFrame, AnalyzeEditProject, CancelEditAnalysis, CancelEditProject, DeleteEditProject, DuplicateEditProject, GetEditProject, GetVideoEditStatus, GetVideosByIDs,
  ListEditProjects, ListEditProjectsBefore, PreflightEditProject, QueueEditProject, RequeueEditProject, UpdateEditRecipe
} from '../../wailsjs/go/app/App';
import EditExportPanel from './video-workbench/EditExportPanel.vue';
import EditProjectList, { editProjectStatusTone } from './video-workbench/EditProjectList.vue';
import EditResults from './video-workbench/EditResults.vue';
import HDReplaceEditor from './video-workbench/HDReplaceEditor.vue';
import MergeEditor from './video-workbench/MergeEditor.vue';
import ShortVideoMergeDiscoveryDialog from './video-workbench/ShortVideoMergeDiscoveryDialog.vue';
import CropEditor from './video-workbench/CropEditor.vue';
import TrimIntroEditor from './video-workbench/TrimIntroEditor.vue';
import AppBadge from './ui/AppBadge.vue';
import AppBanner from './ui/AppBanner.vue';
import AppIcon from './ui/AppIcon.vue';
import EmptyState from './ui/EmptyState.vue';
import PageHeader from './ui/PageHeader.vue';
import SkeletonBlock from './ui/SkeletonBlock.vue';
import { runtimeEventsMixin } from './video-list/runtimeEvents.js';
import { confirmAction, notify, notifyError, notifySuccess } from '../utils/feedback.js';
import { formatBytes } from '../utils/mediaDetails.js';
import {
  EDIT_ACTIVE, EDIT_CANCELLABLE, EDIT_REQUEUEABLE, cloneRecipe, createRequestGeneration, editErrorCode, editErrorText, editKindLabel,
  editRecipeVideoIDs, editStatusLabel, isEditConflict, preflightFresh
} from '../utils/videoEdit.js';
import './video-workbench/workbench.css';

const EDITORS = { crop: 'CropEditor', merge: 'MergeEditor', trim_intro: 'TrimIntroEditor', hd_replace: 'HDReplaceEditor' };
const LIST_LIMIT = 50;

function asList(value) {
  return Array.isArray(value) ? value : [];
}

// "Completed" can also describe a crop whose replacement still needs recovery:
// hide only fully successful projects, and keep their details available via history.
function isFinishedCrop(project) {
  if (project.kind !== 'crop' || project.status !== 'completed' || project.error_code) return false;
  if (Array.isArray(project.items)) {
    return project.items.length > 0 && project.items.every(item => item.status === 'completed' && !item.error_code);
  }
  return project.item_count > 0 && project.completed_count === project.item_count;
}
function replacementNeedsRecovery(project) {
  return project?.error_code === 'replace_recovery_pending' || asList(project?.items).some(item => item.error_code === 'replace_recovery_pending');
}
function newRequestID() {
  if (globalThis.crypto?.getRandomValues) {
    const bytes = globalThis.crypto.getRandomValues(new Uint8Array(16));
    return Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  }
  return Array.from({ length: 32 }, () => Math.floor(Math.random() * 16).toString(16)).join('');
}

const LIST_REFRESH_DELAY_MS = 800;

// 视频工作台页（视频编辑合同「界面」）。左栏项目列表，右栏按类型编辑、预检导出与结果。
// 配方改动先落在本地副本，按顺序以 expected_revision 保存（CAS）；冲突时重读并丢弃本地改动。
// 所有读项目的请求取一个代次，写操作的响应也推进代次，晚到的旧读结果一律丢弃。
// 进度与状态跟 video-edit-state 事件走：同状态的进度事件就地更新，状态变化时重读。
export default {
  name: 'VideoWorkbenchPage',
  components: { AppBadge, AppBanner, AppIcon, EditExportPanel, EditProjectList, EditResults, EmptyState, HDReplaceEditor, MergeEditor, CropEditor, PageHeader, ShortVideoMergeDiscoveryDialog, SkeletonBlock, TrimIntroEditor },
  mixins: [runtimeEventsMixin],
  props: {
    pageActive: { type: Boolean, default: true },
    // 宿主要求打开某个项目：{ projectID, token }（片库新建项目、任务中心「在工作台中打开」）。
    openRequest: { type: Object, default: null }
  },
  emits: ['open-video', 'cleanup-sources'],
  data() {
    return {
      projects: [],
      showCompletedCrops: false,
      listError: '',
      // 「加载更多」翻过的页数：之后的刷新按这么多页重读，翻出来的旧项目不会被刷新冲掉。
      listPages: 1,
      listHasMore: false,
      listLoadingMore: false,
      selectedId: 0,
      project: null,
      recipe: null,
      baseRevision: 0,
      videos: {},
      saving: false,
      savingProjectID: 0,
      pendingRecipe: null,
      pendingMode: '',
      preflight: null,
      projectsOpen: false,
      exportOpen: false,
      preflightLoading: false,
      preflightError: '',
      missingKeys: [],
      queueBusy: false,
      cropReady: false,
      cropInteracting: false,
      analysisProgress: 0,
      discoveryOpen: false,
      cleanupUndoBanner: null,
      busy: {}
    };
  },
  computed: {
    projectRows() {
      // Keep recovery visible and disable deletion even if only one of the detail/list
      // requests has seen the pending marker so far.
      if (!replacementNeedsRecovery(this.project)) return this.projects;
      return this.projects.map(summary => summary.id === this.project.id
        ? { ...summary, error_code: 'replace_recovery_pending' } : summary);
    },
    currentProjects() {
      // The selected detail may have received the completion event before the throttled
      // list refresh. Use it for visibility only; never change the raw pagination cursor.
      return this.projectRows.filter(summary => replacementNeedsRecovery(summary) ||
        !isFinishedCrop(summary.id === this.project?.id ? this.project : summary));
    },
    visibleProjects() {
      return this.showCompletedCrops ? this.projectRows : this.currentProjects;
    },
    visibleProjectIndex() {
      return this.visibleProjects.findIndex(project => project.id === this.selectedId);
    },
    projectDisplayStatus() {
      const summary = this.projects.find(project => project.id === this.selectedId);
      return replacementNeedsRecovery(this.project) || replacementNeedsRecovery(summary) ? 'replace_recovery_pending' : this.project.status;
    },
    hasHiddenCrops() {
      return !this.showCompletedCrops && this.currentProjects.length < this.projects.length;
    },
    editorComponent() {
      return EDITORS[this.project?.kind] || 'MergeEditor';
    },
    analyzing() {
      return this.project?.status === 'analyzing';
    },
    editable() {
      return this.project?.status === 'draft';
    },
    cancellable() {
      return EDIT_CANCELLABLE.includes(this.project?.status);
    },
    requeueable() {
      return EDIT_REQUEUEABLE.includes(this.project?.status);
    },
    // 排队后配方只读；失败、部分成功、取消、中断或已完成的项目可复制出草稿重新编辑（原项目不动）。
    duplicable() {
      return Boolean(this.project) && !this.editable && !EDIT_ACTIVE.includes(this.project.status);
    },
    showExport() {
      return this.editable || this.requeueable;
    },
    fastPreflight() {
      const preflight = this.preflight;
      return preflightFresh(preflight, this.project) && this.project.mode === 'fast' && preflight.fast?.available ? preflight : null;
    }
  },
  watch: {
    openRequest: {
      immediate: true,
      handler(request) {
        const id = Number(request?.projectID || 0);
        if (id > 0) {
          this.loadList();
          this.selectProject(id);
        }
      }
    },
    pageActive(active) {
      if (!active) return;
      this.loadList();
      if (this.selectedId) this.loadProject(this.selectedId);
    }
  },
  // 代次计数器放在 beforeCreate：openRequest 的 immediate 监听在 created 之前就会触发。
  beforeCreate() {
    this.listGeneration = createRequestGeneration();
    this.projectGeneration = createRequestGeneration();
    this.preflightGeneration = createRequestGeneration();
  },
  mounted() {
    if (!this.openRequest?.projectID) this.loadList();
    this.loadAnalysisStatus();
    this.registerRuntimeEvent('video-edit-state', event => this.handleEditEvent(event));
  },
  beforeUnmount() {
    clearTimeout(this.listTimer);
  },
  methods: {
    onBatchMergeCreated(projects) {
      this.discoveryOpen = false;
      this.loadList();
      const first = Array.isArray(projects) ? projects[0] : null;
      if (first?.id) this.selectProject(first.id);
    },
    async cleanupSafeSources(ids) {
      const outputs = new Set((this.project?.items || []).map(item => Number(item.output_video_id)).filter(Boolean));
      if (this.project?.kind !== 'merge') {
        this.$emit('cleanup-sources', (ids || []).filter(id => !outputs.has(Number(id))));
        return;
      }
      const safeIDs = [...new Set((ids || []).map(Number).filter(id => id > 0 && !outputs.has(id)))];
      if (!safeIDs.length) return;
      let liveVideos = [];
      try {
        liveVideos = (await GetVideosByIDs(safeIDs)) || [];
      } catch (err) {
        notifyError(`读取原短视频信息失败：${editErrorText(err)}`);
        return;
      }
      if (!liveVideos.length) {
        notify('原短视频已不在片库中');
        return;
      }
      const presentIDs = liveVideos.map(video => Number(video.id)).filter(Boolean);
      const totalSize = liveVideos.reduce((sum, video) => sum + (Number(video.size) || 0), 0);
      const ok = await confirmAction({
        title: '清理原短视频',
        message: `合并成品已安全入库保留。确定将这 ${liveVideos.length} 个原短视频（共 ${formatBytes(totalSize)}）移入系统废纸篓吗？`,
        impact: '移入系统废纸篓后可在工作台内撤销恢复。',
        confirmText: `移入废纸篓（${liveVideos.length} 个）`,
        cancelText: '保留原片',
        danger: true
      });
      if (!ok) return;
      try {
        const result = await DeleteVideosWithResult(presentIDs, true, newRequestID());
        const items = Array.isArray(result?.items) ? result.items : [];
        const succeededCount = items.length
          ? items.filter(item => item.code === 'ok' || item.code === 'file_missing').length
          : Number(result?.succeeded ?? presentIDs.length);
        const failedItems = items.filter(item => item.code !== 'ok' && item.code !== 'file_missing' && item.code !== 'cancelled');
        const batchID = String(result?.batch_id || '');
        if (succeededCount > 0) {
          notifySuccess(`已将 ${succeededCount} 个原短视频移入废纸篓`);
          if (batchID) {
            this.cleanupUndoBanner = { batchID, count: succeededCount, restoring: false };
          }
        }
        if (failedItems.length > 0) {
          notifyError(`有 ${failedItems.length} 个原短视频未能移入废纸篓`);
        } else if (succeededCount === 0) {
          notify('没有原短视频被移入废纸篓');
        }
      } catch (err) {
        notifyError(`清理原短视频失败：${editErrorText(err)}`);
      }
    },
    async undoMergeCleanup() {
      const banner = this.cleanupUndoBanner;
      if (!banner?.batchID || banner.restoring) return;
      banner.restoring = true;
      try {
        const result = await RestoreTrashBatch('video', banner.batchID);
        const items = Array.isArray(result?.items) ? result.items : [];
        const restored = items.length ? items.filter(item => item.code === 'ok').length : Number(result?.succeeded || 0);
        const failed = items.filter(item => item.code !== 'ok');
        if (failed.length > 0) {
          notifyError(`恢复 ${restored} 个，${failed.length} 个未能从废纸篓恢复`);
        } else {
          notifySuccess(restored > 0 ? `已恢复 ${restored} 个原短视频` : '已从废纸篓恢复原短视频');
        }
        this.cleanupUndoBanner = null;
      } catch (err) {
        notifyError(`撤销清理失败：${editErrorText(err)}`);
        banner.restoring = false;
      }
    },
    async retryReplacement(itemID) {
      try { this.acceptProject(await RetryEditReplacementRecovery(itemID)); }
      catch (err) { notifyError(editErrorText(err)); }
    },
    kindLabel: editKindLabel,
    statusLabel: editStatusLabel,
    statusTone: editProjectStatusTone,
    async loadList() {
      const generation = this.listGeneration.next();
      try {
        // 按 ID 倒序一页 LIST_LIMIT 个；翻过几页就重读几页（拿上一页最后一个 ID 往下取）。
        let list = asList(await ListEditProjects(LIST_LIMIT));
        let more = list.length === LIST_LIMIT;
        for (let page = 1; page < this.listPages && more; page++) {
          const next = asList(await ListEditProjectsBefore(list[list.length - 1].id, LIST_LIMIT));
          list = list.concat(next);
          more = next.length === LIST_LIMIT;
        }
        if (!this.listGeneration.isCurrent(generation)) return;
        this.projects = list;
        this.listHasMore = more;
        this.listError = '';
      } catch (err) {
        if (this.listGeneration.isCurrent(generation)) this.listError = `读取编辑项目失败：${editErrorText(err)}`;
      }
    },
    // 列表末尾的「加载更多」：只取下一页接在后面；期间有刷新时以刷新为准（它已按新的页数重读）。
    async loadMoreProjects() {
      const last = this.projects[this.projects.length - 1];
      if (!this.listHasMore || this.listLoadingMore || !last) return;
      this.listPages += 1;
      this.listLoadingMore = true;
      const generation = this.listGeneration.next();
      try {
        const next = asList(await ListEditProjectsBefore(last.id, LIST_LIMIT));
        if (!this.listGeneration.isCurrent(generation)) return;
        const seen = new Set(this.projects.map(project => project.id));
        this.projects = this.projects.concat(next.filter(project => !seen.has(project.id)));
        this.listHasMore = next.length === LIST_LIMIT;
        this.listError = '';
      } catch (err) {
        if (this.listGeneration.isCurrent(generation)) {
          this.listPages -= 1;
          this.listError = `读取更多编辑项目失败：${editErrorText(err)}`;
        }
      } finally {
        this.listLoadingMore = false;
      }
    },
    // 进度事件可能很密：列表最多每 800 毫秒重读一次。
    scheduleListRefresh() {
      if (this.listTimer) return;
      this.listTimer = setTimeout(() => {
        this.listTimer = null;
        this.loadList();
      }, LIST_REFRESH_DELAY_MS);
    },
    refreshAll() {
      this.loadList();
      if (this.selectedId) this.loadProject(this.selectedId);
    },
    async loadAnalysisStatus() {
      try {
        const status = await GetVideoEditStatus();
        if (status?.analyzing_project_id && status.analyzing_project_id === this.selectedId) {
          this.analysisProgress = Number(status.analysis_progress || 0);
        }
      } catch (_err) {
        // 读不到时进度条从 0 开始，事件到了再更新。
      }
    },
    async selectProject(id) {
      const projectID = Number(id);
      if (projectID !== this.selectedId) {
        this.exportOpen = false;
        this.cropReady = false;
        this.cropInteracting = false;
        this.selectedId = projectID;
        this.project = null;
        this.recipe = null;
        this.pendingRecipe = null;
        this.pendingMode = '';
        this.preflight = null;
        this.preflightError = '';
        this.preflightGeneration.next();
        this.missingKeys = [];
        this.analysisProgress = 0;
      }
      const view = await this.loadProject(projectID);
      if (view && view.kind !== 'crop' && (view.status === 'draft' || EDIT_REQUEUEABLE.includes(view.status))) this.runPreflight();
      if (view?.status === 'analyzing') this.loadAnalysisStatus();
      return view;
    },
    // 读项目：取代次，晚到的（或已切到别的项目的）结果丢弃。
    async loadProject(id) {
      const generation = this.projectGeneration.next();
      try {
        const view = await GetEditProject(id);
        if (!this.projectGeneration.isCurrent(generation) || id !== this.selectedId) return null;
        this.applyProject(view);
        return view;
      } catch (err) {
        if (!this.projectGeneration.isCurrent(generation) || id !== this.selectedId) return null;
        if (editErrorCode(err) === 'edit_project_not_found') {
          this.clearSelection();
          this.loadList();
          notify('这个编辑项目已不存在。');
        } else {
          notifyError(`读取编辑项目失败：${editErrorText(err)}`);
        }
        return null;
      }
    },
    // 写操作（保存、分析、排队）返回的项目：推进代次，让此前发出、还没回来的读请求作废。
    acceptProject(view) {
      if (!view || view.id !== this.selectedId) return;
      this.projectGeneration.next();
      this.applyProject(view);
    },
    // 有本地改动在保存时只更新项目状态，不覆盖正在编辑的本地配方。
    applyProject(view) {
      // 新一轮分析已复核来源；旧预检的尺寸与指纹不能盖过新检测信息。
      if (view.analysis?.status === 'completed' && view.analysis.finished_at !== this.project?.analysis?.finished_at) {
        this.preflightGeneration.next();
        this.preflight = null;
        this.preflightLoading = false;
        this.preflightError = '';
      }
      this.project = view;
      if ((!this.saving || this.savingProjectID !== view.id || !this.recipe) && !this.pendingRecipe) {
        this.recipe = cloneRecipe(view.recipe);
        this.baseRevision = view.revision;
      }
      if (view.status !== 'analyzing') this.analysisProgress = 0;
      this.ensureVideos(view.recipe);
    },
    clearSelection() {
      this.selectedId = 0;
      this.project = null;
      this.recipe = null;
      this.preflight = null;
      this.pendingRecipe = null;
    },
    async ensureVideos(recipe) {
      const missing = editRecipeVideoIDs(recipe).filter(id => !this.videos[id]);
      if (!missing.length) return;
      try {
        const list = await GetVideosByIDs(missing);
        const next = { ...this.videos };
        for (const video of list || []) next[video.id] = video;
        this.videos = next;
      } catch (_err) {
        // 取不到名字时编辑器显示「视频 #id」，不影响编辑。
      }
    },
    onRecipeChange(next) {
      if (!this.editable || this.queueBusy) return;
      this.recipe = next;
      this.pendingRecipe = next;
      this.flushSaves();
    },
    setMode(mode) {
      if (!this.editable || mode === this.project.mode) return;
      this.pendingMode = mode;
      this.pendingRecipe = this.recipe;
      this.flushSaves();
    },
    // 按顺序保存本地改动：每次带上一次保存成功后的 revision（CAS）。冲突说明项目在别处被改过
    // （例如分析刚写回结果、或已被排队），重读服务器上的版本并丢弃本地改动。
    async flushSaves() {
      if (this.saving) return;
      this.saving = true;
      const projectID = this.selectedId;
      this.savingProjectID = projectID;
      let failure = null;
      try {
        while (this.pendingRecipe && projectID === this.selectedId) {
          const recipe = this.pendingRecipe;
          const mode = this.pendingMode;
          this.pendingRecipe = null;
          this.pendingMode = '';
          const view = await UpdateEditRecipe({ project_id: projectID, expected_revision: this.baseRevision, recipe, mode, title: '' });
          if (projectID !== this.selectedId) break;
          this.baseRevision = view.revision;
          this.acceptProject(view);
        }
      } catch (err) {
        failure = err;
        if (projectID === this.selectedId) {
          this.pendingRecipe = null;
          this.pendingMode = '';
        }
      } finally {
        this.saving = false;
        this.savingProjectID = 0;
      }
      if (projectID !== this.selectedId) {
        if (failure) notifyError(`项目 #${projectID} 的修改未保存：${editErrorText(failure)}`);
        if (this.pendingRecipe) this.flushSaves();
        return;
      }
      if (failure) {
        if (isEditConflict(failure)) notify('项目已在别处被修改（例如自动识别刚写回结果），已刷新；刚才的修改没有保存。');
        else notifyError(`保存失败：${editErrorText(failure)}`);
        await this.loadProject(projectID);
      } else if (this.project) {
        this.recipe = cloneRecipe(this.project.recipe);
        this.baseRevision = this.project.revision;
      }
    },
    loadCropSource(videoID) { return GetEditCropSource(this.selectedId, videoID); },
    navigateFrame(request) { return NavigateEditFrame({ ...request, project_id: this.selectedId }); },
    async analyze(windowMs) {
      if (!this.editable) return;
      if (this.saving || this.pendingRecipe) {
        notify('正在保存修改，稍后再开始分析。');
        return;
      }
      const projectID = this.selectedId;
      try {
        const view = await AnalyzeEditProject({ project_id: projectID, expected_revision: this.project.revision, window_ms: Number(windowMs) || 0 });
        this.analysisProgress = 0;
        this.acceptProject(view);
      } catch (err) {
        notifyError(`无法开始分析：${editErrorText(err)}`);
        if (isEditConflict(err)) await this.loadProject(projectID);
      }
    },
    async cancelAnalysis() {
      const projectID = this.selectedId;
      try {
        await CancelEditAnalysis(projectID);
      } catch (err) {
        notifyError(`取消分析失败：${editErrorText(err)}`);
      }
      await this.loadProject(projectID);
    },
    async runPreflight() {
      const projectID = this.selectedId;
      const generation = this.preflightGeneration.next();
      this.preflightLoading = true;
      this.preflightError = '';
      try {
        const result = await PreflightEditProject(projectID);
        if (!this.preflightGeneration.isCurrent(generation) || projectID !== this.selectedId) return;
        this.preflight = result;
        this.missingKeys = [];
      } catch (err) {
        if (this.preflightGeneration.isCurrent(generation)) this.preflightError = `预检失败：${editErrorText(err)}`;
      } finally {
        if (this.preflightGeneration.isCurrent(generation)) this.preflightLoading = false;
      }
    },
    // 排队导出（draft）或继续未完成项（中断/失败/部分成功）。后端会重新预检：有错误或还有没确认的警告时
    // 不排队，把新的预检结果与缺的警告标出来。
    async queue(acknowledged) {
      const project = this.project;
      if (!project || this.queueBusy || this.saving || this.pendingRecipe || (project.kind === 'crop' && (this.cropInteracting || (this.editable && !this.cropReady)))) return;
      const requeue = EDIT_REQUEUEABLE.includes(project.status);
      const request = { project_id: project.id, expected_revision: project.revision, acknowledged_warnings: [...(acknowledged || [])] };
      this.queueBusy = true;
      try {
        const result = requeue ? await RequeueEditProject(request) : await QueueEditProject(request);
        if (project.id !== this.selectedId) return;
        if (result?.queued) {
          this.missingKeys = [];
          this.acceptProject(result.project);
          notifySuccess(requeue ? '已重新排队未完成的项' : '已排队导出');
          this.loadList();
          return;
        }
        this.exportOpen = true;
        this.preflightGeneration.next();
        this.preflightLoading = false;
        if (result?.preflight) this.preflight = result.preflight;
        this.missingKeys = result?.unacknowledged || [];
        notify(this.missingKeys.length ? '还有警告没有确认，请逐条勾选后再导出。' : '预检有阻止导出的问题，请先处理。');
      } catch (err) {
        if (project.id === this.selectedId && project.kind === 'crop') { this.exportOpen = true; this.preflightError = editErrorText(err); }
        notifyError(`${requeue ? '继续' : '排队'}失败：${editErrorText(err)}`);
        if (isEditConflict(err)) await this.loadProject(project.id);
      } finally {
        this.queueBusy = false;
      }
    },
    async withBusy(projectID, task) {
      if (this.busy[projectID]) return;
      this.busy = { ...this.busy, [projectID]: true };
      try {
        await task();
      } finally {
        const { [projectID]: _done, ...rest } = this.busy;
        this.busy = rest;
      }
    },
    cancelExport(summary) {
      return this.withBusy(summary.id, async () => {
        const ok = await confirmAction({
          title: '取消导出',
          message: '排队的项不再导出，进行中的项会停止并清理临时文件；已经完成入库的成品保留。',
          confirmText: '取消导出',
          cancelText: '继续导出',
          danger: true
        });
        if (!ok) return;
        try {
          await CancelEditProject(summary.id);
        } catch (err) {
          notifyError(`取消失败：${editErrorText(err)}`);
        }
        this.loadList();
        if (summary.id === this.selectedId) await this.loadProject(summary.id);
      });
    },
    // 列表里的「继续」：打开项目并直接用它已确认过的警告重新排队；预检有变化时停在导出面板。
    requeueFromList(summary) {
      return this.withBusy(summary.id, async () => {
        const view = await this.selectProject(summary.id);
        if (view && EDIT_REQUEUEABLE.includes(view.status)) await this.queue(view.acknowledged_warnings || []);
      });
    },
    duplicateProject(summary) {
      return this.withBusy(summary.id, async () => {
        try {
          const copied = await DuplicateEditProject(summary.id);
          this.loadList();
          if (copied?.id) await this.selectProject(copied.id);
        } catch (err) {
          notifyError(`复制失败：${editErrorText(err)}`);
        }
      });
    },
    deleteProject(summary) {
      return this.withBusy(summary.id, async () => {
        const ok = await confirmAction({
          title: '删除编辑项目',
          message: `删除「${summary.title || '未命名项目'}」的编辑记录？来源视频与已入库的成品都不会被删除。`,
          confirmText: '删除记录',
          danger: true
        });
        if (!ok) return;
        try {
          await DeleteEditProject(summary.id);
          if (summary.id === this.selectedId) this.clearSelection();
        } catch (err) {
          notifyError(`删除失败：${editErrorText(err)}`);
        }
        this.loadList();
      });
    },
    // video-edit-state：{ project_id, item_id, status, item_status, phase, progress }。
    handleEditEvent(event) {
      const projectID = Number(event?.project_id || 0);
      if (!projectID) return;
      this.scheduleListRefresh();
      if (projectID !== this.selectedId || !this.project) return;
      if (event.status === 'deleted') {
        this.clearSelection();
        return;
      }
      if (event.status === 'analyzing' && !event.item_id && this.project.status === 'analyzing') {
        this.analysisProgress = Number(event.progress || 0);
        return;
      }
      const item = event.item_id ? (this.project.items || []).find(entry => entry.id === event.item_id) : null;
      if (item && item.status === event.item_status && this.project.status === event.status) {
        item.progress = Number(event.progress || 0);
        if (event.phase) item.phase = event.phase;
        return;
      }
      this.loadProject(projectID);
    }
  }
};
</script>

<style scoped>
.workbench-page { display: grid; gap: var(--space-4); align-content: start; }
.workbench-page > :deep(.ui-page-header) { margin-bottom: 0; }
.workbench-page--crop { gap: var(--space-3); padding-block-start: var(--space-3); }
.workbench-page--crop :deep(.ui-page-header__text) { display: flex; align-items: baseline; gap: var(--space-3); }
.workbench-page--crop :deep(.ui-page-header__title) { font-size: var(--fs-section); }
.workbench-layout { display: grid; grid-template-columns: minmax(252px, 312px) minmax(0, 1fr); gap: var(--space-4); align-items: start; }
.workbench-main { min-width: 0; display: grid; gap: var(--space-4); }
.workbench-page--crop .workbench-main { gap: var(--space-3); }
.workbench-loading { padding: var(--space-5); border: 1px solid var(--hairline); border-radius: var(--radius-lg); background: var(--panel-bg); box-shadow: var(--shadow-card); }
.workbench-project { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2) var(--space-3); padding: var(--space-3) var(--space-4); border: 1px solid var(--hairline); border-radius: var(--radius-lg); background: var(--panel-bg); box-shadow: var(--shadow-card); }
.workbench-project__identity { display: flex; flex: 1 1 264px; flex-wrap: wrap; align-items: center; min-width: 0; gap: var(--space-2); }
.workbench-project__summary { display: grid; flex: 1 1 128px; min-width: 0; gap: var(--space-1); }
.workbench-project__summary h3 { margin: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: var(--fs-section); font-weight: var(--fw-bold); }
.workbench-project__meta, .workbench-project__actions { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-1); }
.workbench-project__revision { color: var(--text-secondary); font-size: var(--fs-caption); font-variant-numeric: tabular-nums; }
.workbench-project__actions { margin-inline-start: auto; justify-content: flex-end; gap: var(--space-2); }
.workbench-project__actions:empty { display: none; }
.workbench-project__nav { display: flex; flex: none; align-items: center; gap: 2px; padding: 2px; border: 1px solid var(--hairline); border-radius: var(--radius-sm); background: var(--panel-subtle-bg); box-shadow: var(--shadow-control); }
.workbench-project__toggle[aria-expanded="true"] { border-color: var(--accent-border); background: var(--accent-soft); color: var(--accent-text); }
.workbench-page--crop:not(.workbench-page--projects) .workbench-layout { grid-template-columns: minmax(0, 1fr); }
.workbench-drawer-backdrop { position: fixed; inset: 0; z-index: var(--z-drawer); background: var(--overlay-bg); }
.workbench-export-drawer { position: fixed; inset: 0 0 0 auto; z-index: var(--z-drawer); width: min(420px, 100vw - var(--space-5)); padding: 0 var(--space-4) var(--space-4); overflow: auto; overscroll-behavior: contain; background: var(--panel-bg); box-shadow: var(--shadow-drawer); border-left: 1px solid var(--hairline); }
.workbench-export-drawer__header { position: sticky; top: 0; z-index: var(--z-sticky); display: flex; justify-content: space-between; align-items: center; gap: var(--space-2); margin-bottom: var(--space-3); padding: var(--space-4) 0 var(--space-3); border-bottom: 1px solid var(--hairline); background: var(--panel-bg); }
.workbench-export-drawer__header h3 { font-size: var(--fs-section); font-weight: var(--fw-bold); }

/* 双栏卡片层次：左侧项目栏与右侧编辑区统一圆角与微阴影 */
.workbench-layout :deep(.edit-projects) {
  padding: var(--space-3);
  gap: var(--space-3);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
}
.workbench-layout :deep(.edit-projects__header) {
  padding-bottom: var(--space-2);
}
.workbench-layout :deep(.edit-projects__item) {
  padding: var(--space-2) var(--space-3);
  border-radius: var(--radius);
  transition: background var(--transition), border-color var(--transition), box-shadow var(--transition);
}
.workbench-layout :deep(.edit-projects__item.active) {
  box-shadow: var(--shadow-control);
}
.workbench-main :deep(.edit-section) {
  padding: var(--space-4) 18px;
  gap: var(--space-3);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-card);
}
.workbench-main :deep(.edit-section__header) {
  padding-bottom: var(--space-2);
  border-bottom: 1px solid var(--hairline-faint);
}
.workbench-main :deep(.edit-output) {
  padding: var(--space-3) var(--space-4);
  border-radius: var(--radius-lg);
}

@media (max-width: 760px) {
  .workbench-page { padding: var(--space-3); }
  .workbench-page--crop { padding-block-start: var(--space-2); }
  .workbench-page--crop :deep(.ui-page-header__subtitle) { display: none; }
  .workbench-layout { grid-template-columns: minmax(0, 1fr); }
  .workbench-page--crop .workbench-layout { row-gap: var(--space-2); }
}
</style>
