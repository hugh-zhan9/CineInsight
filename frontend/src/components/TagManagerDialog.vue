<template>
  <DialogShell
    v-if="visible"
    :title="batchConversionTagIDs.length ? '批量转为人物' : (conversionTagID ? '转为人物' : '标签管理')"
    size="xl"
    stop-modal-clicks
    class="tag-manager"
    data-test="tag-manager"
    @close="handleClose"
  >
    <TagBatchPersonConversionPanel
      v-if="batchConversionTagIDs.length"
      :key="batchConversionTagIDs.join(',')"
      :tag-ids="batchConversionTagIDs"
      @back="handleClose"
      @busy="conversionBusy = $event"
      @batch-converted="handleBatchPersonConverted"
    />
    <TagPersonConversionPanel
      v-else-if="conversionTagID"
      :key="conversionTagID"
      :tag-id="conversionTagID"
      @back="handleClose"
      @busy="conversionBusy = $event"
      @converted="handlePersonConverted"
    />
    <div v-else class="tag-workbench">
      <!-- 左栏：主工作区（快速新建 + 搜索快筛 + 大视野行内编辑列表） -->
      <section class="tag-workbench__main" aria-label="标签列表与编辑">
        <!-- 顶部精简新建条（保留 .setting-item 类名以兼容既有契约） -->
        <div class="setting-item tag-create-card">
          <div class="tag-create-row">
            <input
              v-model="newTag.name"
              type="text"
              placeholder="输入标签名称…"
              class="text-input tag-create-input"
              @keyup.enter="handleCreateTag"
            />
            <select v-model="newTag.namespace" class="select-input tag-category-create" aria-label="新标签的主题分类">
              <option value="">未分类</option>
              <option v-for="category in assignableCategories" :key="category" :value="category">{{ category }}</option>
            </select>
            <button type="button" class="btn btn--primary" :disabled="createTagLoading" @click="handleCreateTag">添加</button>
          </div>
          <p v-if="tagCreateError" class="help-text merge-error tag-create-error">{{ tagCreateError }}</p>
        </div>

        <!-- 搜索与主题分类快筛条 -->
        <div class="tag-filter-panel">
          <div class="tag-list-heading">
            <div class="tag-list-heading__title">
              <label>全部标签</label>
              <span v-if="tagKeyword || tagCategoryFilter" class="tag-list-count">显示 {{ filteredTags.length }} / {{ localTags.length }}</span>
              <span v-else class="tag-list-count">共 {{ localTags.length }} 个</span>
            </div>
            <div class="tag-list-heading__tools">
              <span class="tag-list-hint">非自动标签可多选批量转人物 · 回车保存单行</span>
              <button
                v-if="visibleConvertibleTagIDs.length > 0"
                type="button"
                class="btn btn--secondary btn--sm"
                data-test="tag-select-all-visible"
                :disabled="batchSaving"
                @click="toggleSelectAllVisibleForConvert"
              >{{ allVisibleConvertibleSelected ? '取消全选' : '全选当前' }}</button>
            </div>
          </div>

          <div class="tag-filter-search">
            <AppIcon name="search" :size="16" class="tag-filter-search__icon" />
            <input
              v-model.trim="tagKeyword"
              type="search"
              class="text-input tag-filter-input"
              placeholder="搜索标签名称…"
              aria-label="搜索标签"
            />
            <button
              v-if="tagKeyword"
              type="button"
              class="btn-icon btn--sm tag-filter-clear"
              aria-label="清空搜索"
              @click="tagKeyword = ''"
            >
              <AppIcon name="close" :size="16" />
            </button>
          </div>

          <div class="tag-category-chips" aria-label="按主题分类筛选">
            <button
              type="button"
              class="btn-plain tag-cat-chip"
              :class="{ 'tag-cat-chip--active': tagCategoryFilter === '' }"
              :aria-pressed="tagCategoryFilter === '' ? 'true' : 'false'"
              @click="tagCategoryFilter = ''"
            >
              <span>全部</span>
              <span class="tag-cat-chip__count">{{ localTags.length }}</span>
            </button>
            <button
              type="button"
              class="btn-plain tag-cat-chip"
              :class="{ 'tag-cat-chip--active': tagCategoryFilter === '__uncategorized__' }"
              :aria-pressed="tagCategoryFilter === '__uncategorized__' ? 'true' : 'false'"
              @click="tagCategoryFilter = '__uncategorized__'"
            >
              <span>未分类</span>
              <span class="tag-cat-chip__count">{{ uncategorizedTagCount }}</span>
            </button>
            <button
              v-for="category in categorySuggestions"
              :key="`chip-${category}`"
              type="button"
              class="btn-plain tag-cat-chip"
              :class="{ 'tag-cat-chip--active': tagCategoryFilter === category }"
              :aria-pressed="tagCategoryFilter === category ? 'true' : 'false'"
              @click="tagCategoryFilter = category"
            >
              <span>{{ category }}</span>
              <span class="tag-cat-chip__count">{{ categoryCount(category) }}</span>
            </button>
          </div>
        </div>

        <!-- 未保存变更悬浮操作条 -->
        <div v-if="dirtyTagIDs.length > 0" class="tag-unsaved-bar" data-test="tag-unsaved-bar">
          <div class="tag-unsaved-bar__info">
            <AppIcon name="warning" :size="16" />
            <span>有 {{ dirtyTagIDs.length }} 项未保存修改</span>
          </div>
          <div class="tag-unsaved-bar__actions">
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              data-test="tag-revert-all"
              :disabled="batchSaving"
              @click="revertAllDirtyTags"
            >还原修改</button>
            <button
              type="button"
              class="btn btn--primary btn--sm"
              data-test="tag-save-all"
              :disabled="batchSaving"
              @click="saveAllDirtyTags"
            >{{ batchSaving ? '保存中…' : '全部保存' }}</button>
          </div>
        </div>

        <!-- 批量转为人物操作条 -->
        <div v-if="selectedConvertTagIDs.length > 0" class="tag-batch-bar" data-test="tag-batch-convert-bar">
          <div class="tag-batch-bar__info">
            <AppIcon name="person" :size="16" />
            <span>已选 {{ selectedConvertTagIDs.length }} 个标签</span>
          </div>
          <div class="tag-batch-bar__actions">
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              data-test="tag-batch-clear"
              :disabled="batchSaving"
              @click="selectedConvertTagIDs = []"
            >清空选择</button>
            <button
              type="button"
              class="btn btn--primary btn--sm"
              data-test="tag-batch-convert-btn"
              :disabled="batchSaving"
              @click="openBatchPersonConversion"
            >批量转为人物 ({{ selectedConvertTagIDs.length }})</button>
          </div>
        </div>

        <!-- 大视野标签编辑列表 -->
        <div class="tag-list-container">
          <div
            v-for="tag in filteredTags"
            :key="tag.id"
            class="tag-edit-row"
            :class="{
              'tag-edit-row--dirty': isDirtyTag(tag),
              'tag-edit-row--selected': isTagSelectedForConvert(tag.id),
              'tag-edit-row--auto': Boolean(tag.automatic_kind)
            }"
          >
            <input
              v-if="canConvertToPerson(tag)"
              type="checkbox"
              class="tag-select-checkbox"
              :checked="isTagSelectedForConvert(tag.id)"
              :disabled="batchSaving"
              :aria-label="`选择标签 ${tag.name}`"
              :data-test="`tag-select-${tag.id}`"
              @change="toggleConvertTagSelection(tag.id)"
            />
            <span v-else class="tag-select-spacer" aria-hidden="true"></span>
            <input
              v-model="tag.color"
              type="color"
              class="color-picker"
              :disabled="Boolean(tag.automatic_kind)"
              :aria-label="`${tag.name}的颜色`"
            />
            <input
              v-model="tag.name"
              type="text"
              class="text-input tag-name-input"
              :disabled="Boolean(tag.automatic_kind)"
              :aria-label="`${tag.name}的名称`"
              @keyup.enter="saveTag(tag)"
            />
            <select
              v-model="tag.namespace"
              class="select-input tag-category-edit"
              :disabled="Boolean(tag.automatic_kind)"
              :aria-label="`${tag.name}的主题分类`"
            >
              <option value="">未分类</option>
              <option v-if="tag.namespace && !assignableCategories.includes(tag.namespace)" :value="tag.namespace">{{ tag.namespace }}</option>
              <option v-for="category in assignableCategories" :key="category" :value="category">{{ category }}</option>
            </select>
            <div class="tag-edit-actions">
              <span v-if="tag.automatic_kind" class="system-tag-note">自动标签</span>
              <template v-else>
                <span v-if="isDirtyTag(tag)" class="tag-dirty-note" :data-test="`tag-dirty-${tag.id}`">未保存</span>
                <button
                  type="button"
                  class="btn btn--sm"
                  :class="isDirtyTag(tag) ? 'btn--primary' : 'btn--secondary'"
                  :disabled="batchSaving"
                  @click="saveTag(tag)"
                >保存</button>
                <button
                  v-if="canConvertToPerson(tag)"
                  type="button"
                  class="btn btn--secondary btn--sm"
                  :disabled="batchSaving"
                  @click="openPersonConversion(tag)"
                >转为人物</button>
                <button
                  type="button"
                  class="btn btn--danger btn--sm"
                  :disabled="batchSaving"
                  @click.stop="$emit('request-delete-tag', tag)"
                >删除</button>
              </template>
            </div>
          </div>
          <p v-if="localTags.length === 0" class="help-text tag-list-empty">暂无标签</p>
          <p v-else-if="filteredTags.length === 0" class="help-text tag-list-empty">
            <template v-if="tagKeyword">没有匹配“{{ tagKeyword }}”的标签</template>
            <template v-else>当前分类下没有匹配的标签</template>
          </p>
        </div>
      </section>

      <!-- 右栏：整理工具箱（合并同义标签 / 分类管理 / 最近转换） -->
      <aside class="tag-workbench__side" aria-label="标签整理工具箱">
        <!-- 卡片 1：合并同义标签 -->
        <section class="tool-card merge-card">
          <div class="tool-card__head">
            <h3>合并同义标签</h3>
          </div>
          <p class="help-text tool-card__desc">先选要保留的标签，再勾选同义标签。视频和图片关联会转移到保留标签，来源标签随后删除。</p>
          <div class="merge-target-row">
            <span class="merge-step-label">1. 保留目标</span>
            <select v-model.number="mergeTargetId" class="select-input merge-target-select">
              <option :value="0">选择要保留的标签</option>
              <option v-for="tag in mergeTargetOptions" :key="`target-${tag.id}`" :value="tag.id">{{ tag.name }}</option>
            </select>
          </div>
          <div v-if="mergeTargetId" class="merge-source-picker">
            <div class="merge-source-heading">
              <span>2. 勾选要并入的同义标签</span>
              <span class="merge-source-count">已选 {{ mergeSourceIds.length }} 个</span>
            </div>
            <input
              v-model.trim="mergeKeyword"
              type="search"
              class="text-input merge-filter-input"
              placeholder="筛选来源标签名称…"
              aria-label="筛选待合并标签"
            />
            <div v-if="selectedMergeSourceTags.length" class="merge-selected-tags" aria-label="已选择的来源标签">
              <button
                v-for="tag in selectedMergeSourceTags"
                :key="`selected-${tag.id}`"
                type="button"
                class="btn btn--sm merge-selected-tag"
                :aria-label="`取消选择 ${tag.name}`"
                @click="toggleMergeSource(tag.id, false)"
              >{{ tag.name }}<AppIcon name="close" :size="16" /></button>
            </div>
            <div class="merge-source-list">
              <label v-for="tag in filteredMergeSourceTags" :key="`source-${tag.id}`" class="merge-source-option">
                <input
                  type="checkbox"
                  :checked="mergeSourceIds.includes(Number(tag.id))"
                  @change="toggleMergeSource(tag.id, $event.target.checked)"
                />
                <span class="merge-source-color" :style="{ backgroundColor: tag.color || 'var(--accent-color)' }"></span>
                <span class="merge-source-name">{{ tag.name }}</span>
              </label>
              <div v-if="filteredMergeSourceTags.length === 0" class="merge-source-empty">没有符合筛选条件的来源标签</div>
            </div>
            <div class="merge-source-tools">
              <button type="button" class="btn btn--secondary btn--sm" :disabled="filteredMergeSourceTags.length === 0" @click="selectAllVisibleMergeSources">全选当前结果（{{ filteredMergeSourceTags.length }}）</button>
              <button type="button" class="btn btn--secondary btn--sm" :disabled="mergeSourceIds.length === 0" @click="clearMergeSources">取消选择</button>
            </div>
          </div>
          <p v-else class="merge-source-empty merge-source-empty--target">选择要保留的标签后即可多选来源标签。</p>
          <div class="merge-actions">
            <span v-if="mergeError" class="help-text merge-error">{{ mergeError }}</span>
            <button type="button" class="btn btn--primary" :disabled="mergeLoading || !canMerge" @click="handleMergeTags">
              {{ mergeLoading ? '合并中…' : '合并标签' }}
            </button>
          </div>
        </section>

        <!-- 卡片 2：分类管理 -->
        <section class="tool-card tag-manager-panel">
          <div class="tool-card__head">
            <h3>分类管理</h3>
          </div>
          <p class="help-text tool-card__desc">标签按主题分类。新建分类时选择至少一个标签；删除分类只清除分类归属，标签仍保留。</p>
          <div class="category-create">
            <input v-model.trim="newCategoryName" class="text-input" placeholder="新分类名称" aria-label="新分类名称" />
            <button type="button" class="btn btn--primary btn--sm" :disabled="categorySaving" @click="handleCreateCategory">新建分类</button>
          </div>
          <div class="category-tag-picker" aria-label="选择加入新分类的标签">
            <label
              v-for="tag in categoryEligibleTags"
              :key="tag.id"
              class="category-tag-chip"
              :class="{ 'category-tag-chip--selected': newCategoryTagIDs.includes(Number(tag.id)) }"
            >
              <input v-model="newCategoryTagIDs" type="checkbox" :value="Number(tag.id)" />
              <span>{{ tag.name }}</span>
            </label>
            <p v-if="!categoryEligibleTags.length" class="help-text">请先创建一个标签。</p>
          </div>
          <p v-if="categoryError" role="alert" class="merge-error category-error">{{ categoryError }}</p>
          <div v-if="categorySuggestions.length" class="category-list">
            <div v-for="category in categorySuggestions" :key="category" class="category-row">
              <div class="category-row__header">
                <span class="category-row__title">{{ category }} · {{ categoryCount(category) }} 个标签</span>
                <span v-if="category === '自动'" class="help-text category-row__system">系统分类，不可改名或删除</span>
              </div>
              <div v-if="category !== '自动'" class="category-row__controls">
                <input v-model.trim="categoryDrafts[category]" class="text-input" :aria-label="`重命名分类 ${category}`" />
                <button type="button" class="btn btn--secondary btn--sm" :disabled="categorySaving" @click="handleRenameCategory(category)">改名</button>
                <button type="button" class="btn btn--danger btn--sm category-delete" :disabled="categorySaving" @click="handleDeleteCategory(category)">删除</button>
              </div>
            </div>
          </div>
          <p v-else class="help-text">暂无分类。</p>
        </section>

        <!-- 卡片 3：最近转换 -->
        <!-- D-PC34：最近的标签转人物记录，可撤销（META-02）。撤销恢复原标签与打标关系，
             移除这次新增的人物关系；本次新建且已无其他关系的人物一并删除。 -->
        <section class="tool-card tag-manager-panel tag-conversion-history" data-test="tag-conversion-history">
          <div class="tool-card__head">
            <h3>最近转换</h3>
          </div>
          <p v-if="conversionsError" class="merge-error" role="alert">{{ conversionsError }}</p>
          <p v-if="conversionsLoading && !conversions.length" class="help-text">正在读取转换记录…</p>
          <p v-else-if="!conversions.length && !conversionsError" class="help-text">还没有把标签转为人物的记录。</p>
          <div v-if="conversions.length" class="conversion-timeline">
            <div
              v-for="record in conversions"
              :key="record.id"
              class="conversion-row"
              :data-test="`tag-conversion-${record.id}`"
            >
              <span class="conversion-row__dot" aria-hidden="true"></span>
              <span class="conversion-row__main">
                <strong>「{{ record.tag_name }}」→ 人物「{{ record.person_name || `人物 #${record.person_id}` }}」</strong>
                <small>
                  {{ record.video_count }} 部视频、{{ record.image_count }} 张图片 · {{ formatConversionTime(record.created_at) }}
                  <template v-if="record.person_created"> · 转换时新建了人物</template>
                </small>
              </span>
              <span v-if="record.state === 'undone'" class="conversion-status-badge">已撤销</span>
              <button
                v-else-if="record.undoable"
                type="button"
                class="btn btn--secondary btn--sm"
                :disabled="undoingConversionID !== 0"
                :data-test="`tag-conversion-undo-${record.id}`"
                @click="undoConversion(record)"
              >{{ undoingConversionID === record.id ? '撤销中…' : '撤销' }}</button>
              <span v-else class="conversion-status-badge" title="原标签已被清理，无法恢复">不可撤销</span>
            </div>
          </div>
        </section>
      </aside>
    </div>

    <template v-if="!conversionTagID && !batchConversionTagIDs.length" #footer>
      <div class="tag-manager-footer__summary">
        <span>共 {{ localTags.length }} 个标签 · {{ categorySuggestions.length }} 个分类</span>
        <template v-if="dirtyTagIDs.length > 0">
          <span class="tag-manager-footer__dirty">· 有 {{ dirtyTagIDs.length }} 项未保存</span>
          <button
            type="button"
            class="btn btn--primary btn--sm"
            :disabled="batchSaving"
            @click="saveAllDirtyTags"
          >{{ batchSaving ? '保存中…' : '全部保存' }}</button>
        </template>
      </div>
      <button type="button" class="btn btn--secondary" data-test="tag-manager-close" @click="handleClose">关闭</button>
    </template>
  </DialogShell>
</template>

<script>
import { CreateTagWithCategory, MergeTags, PreviewTagMergePreferences, MergeTagsFromPreferencePreview, UpdateTagWithCategory, TriggerAITagging, CreateTagCategory, RenameTagCategory, DeleteTagCategory, GetTagUsageCounts, ListTagPersonConversions, UndoTagPersonConversion } from '../../wailsjs/go/main/App';
import AppIcon from './ui/AppIcon.vue';
import DialogShell from './ui/DialogShell.vue';
import TagBatchPersonConversionPanel from './TagBatchPersonConversionPanel.vue';
import TagPersonConversionPanel from './TagPersonConversionPanel.vue';
import { confirmAction, notify, notifyError, notifyUndoable } from '../utils/feedback.js';

// 撤销标签转人物的错误码（D-PC34）。
const UNDO_ERROR_TEXT = {
  conversion_not_applied: '这次转换已经撤销过了，记录已刷新。',
  conversion_not_undoable: '原标签已被清理，无法撤销这次转换。',
  tag_name_taken: '已经有同名的标签，无法恢复原标签。请先改名或合并那个标签，再撤销这次转换。'
};
const RECENT_CONVERSION_LIMIT = 10;

function conversionUndoError(err) {
  const raw = String(err?.message || err || '');
  return { raw, code: Object.keys(UNDO_ERROR_TEXT).find(item => raw.includes(item)) };
}

// 合并确认框里的影响范围（META-14）：来源标签上的视频与图片（回收站里的另列）。
function usageSummary(counts, ids) {
  const total = { videos: 0, images: 0, trashedVideos: 0, trashedImages: 0 };
  for (const id of ids) {
    const usage = counts?.[id] || counts?.[String(id)] || {};
    total.videos += Number(usage.videos || 0);
    total.images += Number(usage.images || 0);
    total.trashedVideos += Number(usage.trashed_videos || 0);
    total.trashedImages += Number(usage.trashed_images || 0);
  }
  return total;
}

export default {
  name: 'TagManagerDialog',
  components: { AppIcon, DialogShell, TagBatchPersonConversionPanel, TagPersonConversionPanel },
  props: {
    visible: { type: Boolean, default: false },
    tags: { type: Array, default: () => [] }
  },
  // conversion-undone（P-035 新增）：撤销标签转人物成功，载荷为后端 TagPersonConversionUndoResult。
  emits: ['close', 'tags-changed', 'request-delete-tag', 'person-converted', 'conversion-undone'],
  data() {
    return {
      conversionTagID: 0,
      batchConversionTagIDs: [],
      selectedConvertTagIDs: [],
      conversionBusy: false,
      newCategoryName: '',
      newCategoryTagIDs: [],
      categoryDrafts: {},
      categorySaving: false,
      categoryError: '',
      newTag: { name: '', namespace: '' },
      createTagLoading: false,
      tagCreateError: '',
      localTags: [],
      categoryTags: [],
      tagKeyword: '',
      tagCategoryFilter: '',
      // 按 id 快照标签名与分类，避免行内编辑时该行立刻从筛选结果消失（改完保存后才随 props 刷新）。
      tagFilterNames: {},
      tagFilterNamespaces: {},
      batchSaving: false,
      mergeTargetId: 0,
      mergeSourceIds: [],
      mergeKeyword: '',
      mergeLoading: false,
      mergeError: '',
      conversions: [],
      conversionsLoading: false,
      conversionsError: '',
      undoingConversionID: 0
    };
  },
  computed: {
    categorySuggestions() {
      return [...new Set(this.categoryTags.map(tag => String(tag.namespace || '').trim()).filter(Boolean))]
        .sort((a, b) => a.localeCompare(b, 'zh-Hans-CN'));
    },
    assignableCategories() {
      return this.categorySuggestions.filter(name => name !== '自动');
    },
    uncategorizedTagCount() {
      return this.categoryTags.filter(tag => !String(tag.namespace || '').trim()).length;
    },
    categoryEligibleTags() {
      return this.categoryTags.filter(tag => !tag.automatic_kind);
    },
    filteredTags() {
      return this.localTags.filter(tag => this.matchesTagCategory(tag) && this.matchesTagKeyword(tag));
    },
    mergeableTags() {
      return this.localTags.filter(tag => !tag.automatic_kind);
    },
    mergeTargetOptions() {
      return this.mergeableTags;
    },
    mergeSourceTags() {
      const target = this.mergeableTags.find(tag => Number(tag.id) === Number(this.mergeTargetId));
      if (!target) return [];
      return this.mergeableTags.filter(tag => Number(tag.id) !== Number(target.id));
    },
    filteredMergeSourceTags() {
      return this.mergeSourceTags.filter(tag => this.matchesMergeKeyword(tag));
    },
    selectedMergeSourceTags() {
      const selected = new Set(this.mergeSourceIds.map(Number));
      return this.mergeSourceTags.filter(tag => selected.has(Number(tag.id)));
    },
    canMerge() {
      return this.mergeTargetId > 0 && this.mergeSourceIds.length > 0;
    },
    // D-PC37：改了但还没点「保存」的行（名称、颜色、分类任一与已保存值不同）。
    dirtyTagIDs() {
      return this.localTags.filter(tag => this.isDirtyTag(tag)).map(tag => Number(tag.id));
    },
    visibleConvertibleTagIDs() {
      return this.filteredTags.filter(tag => this.canConvertToPerson(tag)).map(tag => Number(tag.id));
    },
    allVisibleConvertibleSelected() {
      if (!this.visibleConvertibleTagIDs.length) return false;
      const selected = new Set(this.selectedConvertTagIDs.map(Number));
      return this.visibleConvertibleTagIDs.every(id => selected.has(id));
    }
  },
  watch: {
    mergeTargetId() {
      const allowed = new Set(this.mergeSourceTags.map(tag => Number(tag.id)));
      this.mergeSourceIds = this.mergeSourceIds.filter(id => allowed.has(Number(id)));
    },
    tags: {
      handler(val) {
        this.localTags = val.map(t => ({ ...t }));
        this.categoryTags = val.map(t => ({ ...t }));
        this.categoryDrafts = Object.fromEntries([...new Set(val.map(t => String(t.namespace || '').trim()).filter(Boolean))].map(name => [name, name]));
        this.tagFilterNames = val.reduce((acc, t) => {
          acc[t.id] = String(t.name || '');
          return acc;
        }, {});
        this.tagFilterNamespaces = val.reduce((acc, t) => {
          acc[t.id] = String(t.namespace || '').trim();
          return acc;
        }, {});
        const validConvertible = new Set(val.filter(t => !t.automatic_kind).map(t => Number(t.id)));
        this.selectedConvertTagIDs = this.selectedConvertTagIDs.filter(id => validConvertible.has(Number(id)));
      },
      immediate: true,
      deep: true
    },
    visible(val) {
      if (val) {
        this.conversionTagID = 0;
        this.batchConversionTagIDs = [];
        this.selectedConvertTagIDs = [];
        this.conversionBusy = false;
        this.tagCreateError = '';
        this.mergeError = '';
        this.mergeTargetId = 0;
        this.mergeSourceIds = [];
        this.mergeKeyword = '';
        this.tagKeyword = '';
        this.tagCategoryFilter = '';
        this.batchSaving = false;
        this.newCategoryName = '';
        this.newCategoryTagIDs = [];
        this.categoryError = '';
        this.localTags = this.tags.map(t => ({ ...t }));
        this.categoryTags = this.tags.map(t => ({ ...t }));
        this.tagFilterNames = this.tags.reduce((acc, t) => {
          acc[t.id] = String(t.name || '');
          return acc;
        }, {});
        this.tagFilterNamespaces = this.tags.reduce((acc, t) => {
          acc[t.id] = String(t.namespace || '').trim();
          return acc;
        }, {});
        this.loadConversions();
      }
    }
  },
  mounted() {
    if (this.visible) this.loadConversions();
  },
  methods: {
    async handleClose() {
      if (this.conversionBusy || this.batchSaving) return;
      if (this.batchConversionTagIDs.length) { this.batchConversionTagIDs = []; return; }
      if (this.conversionTagID) { this.conversionTagID = 0; return; }
      const dirty = this.dirtyTagIDs.length;
      if (dirty && !await confirmAction({ title: '放弃未保存的修改', message: `放弃 ${dirty} 项未保存修改？这些标签会保持上次保存时的名称、颜色和分类。`, confirmText: '放弃修改', danger: true })) return;
      this.$emit('close');
    },
    isDirtyTag(tag) {
      if (!tag || tag.automatic_kind) return false;
      const saved = this.tags.find(item => Number(item.id) === Number(tag.id));
      if (!saved) return false;
      return String(saved.name || '') !== String(tag.name || '')
        || String(saved.color || '') !== String(tag.color || '')
        || String(saved.namespace || '') !== String(tag.namespace || '');
    },
    async loadConversions() {
      const token = Symbol('tag-conversions');
      this._conversionsToken = token;
      this.conversionsLoading = true;
      this.conversionsError = '';
      try {
        const records = await ListTagPersonConversions(RECENT_CONVERSION_LIMIT);
        if (this._conversionsToken !== token) return;
        this.conversions = Array.isArray(records) ? records : [];
      } catch (err) {
        if (this._conversionsToken === token) this.conversionsError = '读取转换记录失败：' + err;
      } finally {
        if (this._conversionsToken === token) this.conversionsLoading = false;
      }
    },
    formatConversionTime(value) {
      const date = value ? new Date(value) : null;
      return date && Number.isFinite(date.getTime()) ? date.toLocaleString() : '时间未知';
    },
    async undoConversion(record) {
      if (!record?.undoable || this.undoingConversionID) return;
      const personPart = record.person_created ? '；这次新建的人物如果已经没有其他关系，也会一并删除' : '';
      const confirmed = await confirmAction({
        title: '撤销标签转人物',
        message: `撤销后恢复标签「${record.tag_name}」及其 ${record.video_count} 部视频、${record.image_count} 张图片的打标关系，并移除这次新增的人物关系${personPart}。`,
        confirmText: '撤销转换',
        danger: true
      });
      if (!confirmed) return;
      this.undoingConversionID = Number(record.id);
      this.conversionsError = '';
      try {
        await this.performConversionUndo(record.id, record.tag_name);
      } catch (err) {
        const { code, raw } = conversionUndoError(err);
        // 记录已经变了（别处撤销过、原标签被清理）就先重读，再把原因写上——重读会清空旧提示。
        if (code === 'conversion_not_applied' || code === 'conversion_not_undoable') await this.loadConversions();
        this.conversionsError = code ? UNDO_ERROR_TEXT[code] : `撤销失败：${raw}`;
      } finally {
        this.undoingConversionID = 0;
      }
    },
    // 撤销一次标签转人物（「最近转换」列表、转换后的提示与任务中心「最近操作」共用）：恢复原标签与打标关系，
    // 通知宿主重读标签与图片库。失败原样抛出，由调用方按入口给说法。
    async performConversionUndo(conversionID, tagName) {
      const result = await UndoTagPersonConversion(Number(conversionID));
      this.conversions = this.conversions.map(item => (Number(item.id) === Number(conversionID) ? { ...item, state: 'undone', undoable: false } : item));
      const deletedPart = result?.person_deleted ? '，这次新建的人物已删除' : '';
      notify(`已撤销：恢复标签「${result?.tag?.name || tagName}」，${Number(result?.video_count || 0)} 部视频、${Number(result?.image_count || 0)} 张图片${deletedPart}。`);
      this.$emit('tags-changed');
      this.$emit('conversion-undone', result);
      return result;
    },
    // 转换后的提示与任务中心「最近操作」里的「撤销」（D-P3-06）：不再确认（这就是刚做的那一步）。已经在「最近转换」里
    // 撤销过的按撤销完成处理、说一声；其余失败抛出中文原因，记录留着可以再试。
    async undoConversionFromToast(conversionID, tagName) {
      try {
        await this.performConversionUndo(conversionID, tagName);
      } catch (err) {
        const { code, raw } = conversionUndoError(err);
        if (code === 'conversion_not_applied') {
          notify('这次转换已经撤销过了。');
          if (this.visible) await this.loadConversions();
          return;
        }
        throw new Error(code ? UNDO_ERROR_TEXT[code] : raw);
      }
    },
    canConvertToPerson(tag) {
      return Boolean(tag && !tag.automatic_kind);
    },
    isTagSelectedForConvert(tagID) {
      return this.selectedConvertTagIDs.includes(Number(tagID));
    },
    toggleConvertTagSelection(tagID) {
      const id = Number(tagID);
      if (this.selectedConvertTagIDs.includes(id)) {
        this.selectedConvertTagIDs = this.selectedConvertTagIDs.filter(item => item !== id);
      } else {
        this.selectedConvertTagIDs = [...this.selectedConvertTagIDs, id];
      }
    },
    toggleSelectAllVisibleForConvert() {
      const visible = this.visibleConvertibleTagIDs;
      if (!visible.length) return;
      if (this.allVisibleConvertibleSelected) {
        const drop = new Set(visible);
        this.selectedConvertTagIDs = this.selectedConvertTagIDs.filter(id => !drop.has(Number(id)));
      } else {
        this.selectedConvertTagIDs = [...new Set([...this.selectedConvertTagIDs, ...visible])];
      }
    },
    openBatchPersonConversion() {
      const selectedIDs = new Set(this.selectedConvertTagIDs.map(Number));
      const targets = this.localTags.filter(tag => selectedIDs.has(Number(tag.id)) && this.canConvertToPerson(tag));
      if (!targets.length) return;
      const hasDirty = targets.some(tag => {
        const saved = this.tags.find(item => Number(item.id) === Number(tag.id));
        return !saved || saved.name !== tag.name || saved.namespace !== tag.namespace || saved.color !== tag.color;
      });
      if (hasDirty) {
        notifyError('已选标签中有未保存修改，请先保存后再批量转为人物。');
        return;
      }
      this.batchConversionTagIDs = targets.map(tag => Number(tag.id));
    },
    handleBatchPersonConverted({ converted = [], failed = [] } = {}) {
      this.conversionBusy = false;
      if (!converted.length) return;
      const removed = new Set(converted.map(item => Number(item.tag_id)));
      const keep = tag => !removed.has(Number(tag.id));
      this.localTags = this.localTags.filter(keep);
      this.categoryTags = this.categoryTags.filter(keep);
      this.mergeSourceIds = this.mergeSourceIds.filter(id => !removed.has(Number(id)));
      this.newCategoryTagIDs = this.newCategoryTagIDs.filter(id => !removed.has(Number(id)));
      this.selectedConvertTagIDs = this.selectedConvertTagIDs.filter(id => !removed.has(Number(id)));
      if (removed.has(Number(this.mergeTargetId))) this.mergeTargetId = 0;

      const totalVideos = converted.reduce((sum, item) => sum + Number(item.video_count || 0), 0);
      const totalImages = converted.reduce((sum, item) => sum + Number(item.image_count || 0), 0);
      if (!failed.length) {
        this.batchConversionTagIDs = [];
        notify(`已将 ${converted.length} 个标签转为人物，共关联 ${totalVideos} 部视频、${totalImages} 张图片；可在「最近转换」中逐条撤销。`);
      } else {
        notify(`已成功转换 ${converted.length} 个标签，另有 ${failed.length} 个失败，请在当前列表查看原因。`);
      }
      this.$emit('tags-changed');
      this.$emit('person-converted', converted[converted.length - 1]);
      this.loadConversions();
    },
    openPersonConversion(tag) {
      if (!this.canConvertToPerson(tag)) return;
      const saved = this.tags.find(item => Number(item.id) === Number(tag.id));
      if (!saved || saved.name !== tag.name || saved.namespace !== tag.namespace || saved.color !== tag.color) {
        notifyError('请先保存该标签的修改，再转为人物。');
        return;
      }
      this.conversionTagID = Number(tag.id);
    },
    handlePersonConverted(result) {
      this.conversionTagID = 0;
      this.conversionBusy = false;
      const keep = tag => Number(tag.id) !== Number(result.tag_id);
      this.localTags = this.localTags.filter(keep);
      this.categoryTags = this.categoryTags.filter(keep);
      this.mergeSourceIds = this.mergeSourceIds.filter(id => Number(id) !== Number(result.tag_id));
      this.newCategoryTagIDs = this.newCategoryTagIDs.filter(id => Number(id) !== Number(result.tag_id));
      this.selectedConvertTagIDs = this.selectedConvertTagIDs.filter(id => Number(id) !== Number(result.tag_id));
      if (Number(this.mergeTargetId) === Number(result.tag_id)) this.mergeTargetId = 0;
      // 可撤销（D-P3-06）：提示带「撤销」，同时记进任务中心「最近操作」；「最近转换」列表里照样能撤销。
      const tagName = result.tag_name || '';
      const message = `已转为人物「${result.person.display_name}」，关联 ${result.video_count} 部视频、${result.image_count} 张图片，原标签已删除。`;
      notifyUndoable(message, () => this.undoConversionFromToast(result.conversion_id, tagName), {
        label: `标签「${tagName || result.person.display_name}」转为人物`
      });
      this.$emit('tags-changed');
      this.$emit('person-converted', result);
      this.loadConversions();
    },
    categoryCount(name) {
      return this.categoryTags.filter(tag => String(tag.namespace || '').trim() === name).length;
    },
    async refreshAfterChange() {
      this.$emit('tags-changed');
      try { await TriggerAITagging(); }
      catch (err) { notifyError('标签已保存，但唤醒 AI 打标失败: ' + err); }
    },
    async handleCreateCategory() {
      if (this.categorySaving) return;
      const name = this.newCategoryName.trim();
      if (!name || !this.newCategoryTagIDs.length) { this.categoryError = '输入分类名称并选择至少一个标签。'; return; }
      if (name === '自动') { this.categoryError = '“自动”是系统分类，不能手动创建。'; return; }
      this.categorySaving = true;
      this.categoryError = '';
      try {
        await CreateTagCategory(name, this.newCategoryTagIDs.map(Number));
        const selectedSet = new Set(this.newCategoryTagIDs.map(Number));
        for (const list of [this.localTags, this.categoryTags]) {
          list.forEach(tag => {
            if (selectedSet.has(Number(tag.id))) tag.namespace = name;
          });
        }
        for (const id of selectedSet) this.tagFilterNamespaces[id] = name;
        this.categoryDrafts[name] = name;
        this.newCategoryName = '';
        this.newCategoryTagIDs = [];
        await this.refreshAfterChange();
      } catch (err) { this.categoryError = '新建分类失败: ' + err; }
      finally { this.categorySaving = false; }
    },
    async handleRenameCategory(oldName) {
      if (this.categorySaving) return;
      const name = String(this.categoryDrafts[oldName] || '').trim();
      if (!name || name === oldName) { this.categoryError = '请输入不同的分类名称。'; return; }
      if (name === '自动' || oldName === '自动') { this.categoryError = '“自动”是系统分类，不能手动改名。'; return; }
      this.categorySaving = true;
      this.categoryError = '';
      try {
        await RenameTagCategory(oldName, name);
        for (const list of [this.localTags, this.categoryTags]) {
          list.forEach(tag => {
            if (!tag.automatic_kind && tag.namespace === oldName) {
              tag.namespace = name;
              this.tagFilterNamespaces[tag.id] = name;
            }
          });
        }
        if (this.tagCategoryFilter === oldName) this.tagCategoryFilter = name;
        delete this.categoryDrafts[oldName];
        this.categoryDrafts[name] = name;
        await this.refreshAfterChange();
      } catch (err) { this.categoryError = '分类改名失败: ' + err; }
      finally { this.categorySaving = false; }
    },
    async handleDeleteCategory(name) {
      if (this.categorySaving) return;
      if (name === '自动') { this.categoryError = '“自动”是系统分类，不能手动删除。'; return; }
      if (!await confirmAction({ title: '删除分类', message: `删除「${name}」后，其中的标签都会归入「未分类」，标签本身保留。`, confirmText: '删除分类', danger: true })) return;
      this.categorySaving = true;
      this.categoryError = '';
      try {
        await DeleteTagCategory(name);
        for (const list of [this.localTags, this.categoryTags]) {
          list.forEach(tag => {
            if (!tag.automatic_kind && tag.namespace === name) {
              tag.namespace = '';
              this.tagFilterNamespaces[tag.id] = '';
            }
          });
        }
        if (this.tagCategoryFilter === name) this.tagCategoryFilter = '';
        delete this.categoryDrafts[name];
        await this.refreshAfterChange();
      } catch (err) { this.categoryError = '删除分类失败: ' + err; }
      finally { this.categorySaving = false; }
    },
    matchesTagCategory(tag) {
      if (!this.tagCategoryFilter) return true;
      const snapshot = this.tagFilterNamespaces[tag?.id];
      const namespace = snapshot === undefined ? String(tag?.namespace || '').trim() : snapshot;
      if (this.tagCategoryFilter === '__uncategorized__') return !namespace;
      return namespace === this.tagCategoryFilter;
    },
    matchesTagKeyword(tag) {
      const keyword = this.tagKeyword.trim().toLocaleLowerCase();
      if (!keyword) return true;
      // 用快照名匹配：行内编辑时该行不会因为改名而中途消失。
      const snapshot = this.tagFilterNames[tag?.id];
      const name = snapshot === undefined ? String(tag?.name || '') : snapshot;
      return name.toLocaleLowerCase().includes(keyword);
    },
    matchesMergeKeyword(tag) {
      const keyword = this.mergeKeyword.trim().toLocaleLowerCase();
      return !keyword || String(tag?.name || '').toLocaleLowerCase().includes(keyword);
    },
    toggleMergeSource(tagID, selected) {
      const id = Number(tagID);
      if (!this.mergeSourceTags.some(tag => Number(tag.id) === id)) return;
      this.mergeSourceIds = selected
        ? [...new Set([...this.mergeSourceIds.map(Number), id])]
        : this.mergeSourceIds.filter(item => Number(item) !== id);
    },
    selectAllVisibleMergeSources() {
      this.mergeSourceIds = [...new Set([
        ...this.mergeSourceIds.map(Number),
        ...this.filteredMergeSourceTags.map(tag => Number(tag.id))
      ])];
    },
    clearMergeSources() {
      this.mergeSourceIds = [];
    },
    isDuplicateError(err) {
      const raw = err && (err.message || err.error || err.toString ? err.toString() : err);
      const msg = String(raw || '').toLowerCase();
      return msg.includes('tag_exists') || msg.includes('unique') || msg.includes('duplicate') || msg.includes('constraint');
    },
    async handleCreateTag() {
      if (this.createTagLoading) return;
      const name = this.newTag.name.trim();
      if (!name) return;
      this.tagCreateError = '';
      if (this.localTags.some(t => String(t.name).toLowerCase() === name.toLowerCase())) {
        this.tagCreateError = '标签已存在';
        return;
      }
      this.createTagLoading = true;

      try {
        await CreateTagWithCategory(name, '', this.newTag.namespace || '');
        this.newTag.name = '';
        this.newTag.namespace = '';
        await this.refreshAfterChange();
      } catch (err) {
        if (this.isDuplicateError(err)) {
          this.tagCreateError = '标签已存在';
          return;
        }
        this.tagCreateError = '创建失败';
      } finally {
        this.createTagLoading = false;
      }
    },
    async saveTag(tag) {
      if (!tag || tag.automatic_kind || this.batchSaving) return;
      const name = (tag.name || '').trim();
      if (!name) {
        notify('标签名称不能为空');
        return;
      }
      try {
        const namespace = tag.namespace || '';
        await UpdateTagWithCategory(tag.id, name, tag.color, namespace);
        this.tagFilterNames[tag.id] = name;
        this.tagFilterNamespaces[tag.id] = String(namespace).trim();
        await this.refreshAfterChange();
      } catch (err) {
        notifyError('更新失败: ' + err);
      }
    },
    async saveAllDirtyTags() {
      if (this.batchSaving) return;
      const dirtyTags = this.localTags.filter(tag => this.isDirtyTag(tag));
      if (!dirtyTags.length) return;
      for (const tag of dirtyTags) {
        if (!(tag.name || '').trim()) {
          notify('标签名称不能为空');
          return;
        }
      }
      this.batchSaving = true;
      let savedCount = 0;
      try {
        for (const tag of dirtyTags) {
          const name = (tag.name || '').trim();
          const namespace = tag.namespace || '';
          await UpdateTagWithCategory(tag.id, name, tag.color, namespace);
          tag.name = name;
          this.tagFilterNames[tag.id] = name;
          this.tagFilterNamespaces[tag.id] = String(namespace).trim();
          savedCount += 1;
        }
        await this.refreshAfterChange();
      } catch (err) {
        if (savedCount > 0) await this.refreshAfterChange();
        notifyError('更新失败: ' + err);
      } finally {
        this.batchSaving = false;
      }
    },
    revertAllDirtyTags() {
      if (this.batchSaving) return;
      const savedById = new Map(this.tags.map(item => [Number(item.id), item]));
      this.localTags = this.localTags.map(tag => {
        if (!this.isDirtyTag(tag)) return tag;
        const saved = savedById.get(Number(tag.id));
        return saved ? { ...saved } : tag;
      });
    },
    async handleMergeTags() {
      if (this.mergeLoading || !this.canMerge) return;
      const sourceIds = this.mergeSourceIds
        .map(Number)
        .filter(id => id > 0 && id !== Number(this.mergeTargetId));
      const target = this.mergeableTags.find(tag => Number(tag.id) === Number(this.mergeTargetId));
      const sourceNames = this.mergeableTags
        .filter(tag => sourceIds.includes(Number(tag.id)))
        .map(tag => `「${tag.name}」`)
        .join('、');
      if (!target) return;
      this.mergeLoading = true;
      this.mergeError = '';
      // META-14：确认框里说清受影响的视频与图片数；统计失败只在文案里说明，不挡合并本身。
      let impact = '';
      try {
        const usage = usageSummary(await GetTagUsageCounts(sourceIds), sourceIds);
        const trashed = usage.trashedVideos || usage.trashedImages ? `（回收站中另有 ${usage.trashedVideos} 部视频、${usage.trashedImages} 张图片）` : '';
        impact = `${usage.videos} 部视频、${usage.images} 张图片${trashed}上的这些标签会改为「${target.name}」。`;
      } catch (err) {
        impact = `（受影响的媒体数统计失败：${err}）`;
      }
      try {
        const targetId = Number(target.id);
        const prepared = await PreviewTagMergePreferences(sourceIds, targetId);
        if (prepared.status !== 'ok') throw new Error(prepared.error?.message || '推荐偏好预览失败');
        const preview = prepared.data;
        const preferenceNotice = preview.has_feedback ? `合并后的标签将${preview.effect === 'boost' ? '增加' : '减少'}推荐；相反方向并存时保留减少推荐。` : '';
        if (!await confirmAction({ title: '合并标签', message: `确定将 ${sourceNames} 合并到「${target.name}」吗？${impact}${preferenceNotice}源标签会被删除，此操作不能自动撤销。`, confirmText: '合并', danger: true })) return;
        if (preview.has_feedback) {
          const result = await MergeTagsFromPreferencePreview(preview.token);
          if (result.status !== 'ok') throw new Error(result.error?.message || '合并失败，请重新预览');
        } else await MergeTags(sourceIds, targetId);
        this.mergeSourceIds = [];
        this.mergeTargetId = 0;
        this.mergeKeyword = '';
        await this.refreshAfterChange();
      } catch (err) {
        this.mergeError = '合并失败: ' + String(err);
      } finally {
        this.mergeLoading = false;
      }
    }
  }
};
</script>

<style scoped>
.tag-workbench {
  display: grid;
  grid-template-columns: minmax(0, 1.7fr) minmax(280px, 0.9fr);
  gap: var(--space-4);
  align-items: start;
}

.tag-workbench__main {
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
  min-width: 0;
}

.tag-workbench__side {
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
  min-width: 0;
  max-height: calc(54vh + 190px);
  overflow-y: auto;
  padding-right: var(--space-1);
  padding-bottom: var(--space-2);
}

.tag-workbench__side::-webkit-scrollbar,
.tag-list-container::-webkit-scrollbar,
.merge-source-list::-webkit-scrollbar,
.category-tag-picker::-webkit-scrollbar {
  width: 4px;
}

.tag-workbench__side::-webkit-scrollbar-thumb,
.tag-list-container::-webkit-scrollbar-thumb,
.merge-source-list::-webkit-scrollbar-thumb,
.category-tag-picker::-webkit-scrollbar-thumb {
  background: var(--border-color);
  border-radius: 4px;
}

/* 顶部精简新建条 */
.tag-create-card {
  margin-bottom: 0;
  padding: var(--space-3);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}

.tag-create-row {
  display: flex;
  align-items: center;
  gap: var(--space-2);
}

.tag-create-input {
  flex: 1;
  min-width: 0;
}

.tag-category-create {
  flex: 0 0 132px;
  width: 132px;
  margin-top: 0;
}

.tag-create-error {
  margin-top: var(--space-2);
}

/* 搜索与分类快筛条 */
.tag-filter-panel {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
}

.tag-list-heading {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.tag-list-heading__title {
  display: inline-flex;
  align-items: baseline;
  gap: var(--space-2);
}

.tag-list-heading__tools {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}

.tag-list-heading__title label {
  margin: 0;
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
  color: var(--text-primary);
}

.tag-list-count {
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
}

.tag-list-hint {
  color: var(--text-muted);
  font-size: var(--fs-caption);
}

.tag-filter-search {
  position: relative;
  display: flex;
  align-items: center;
}

.tag-filter-search__icon {
  position: absolute;
  left: 10px;
  color: var(--text-muted);
  pointer-events: none;
}

.tag-filter-input {
  width: 100%;
  margin: 0;
  padding-left: 32px;
  padding-right: 34px;
}

.tag-filter-clear {
  position: absolute;
  right: 3px;
}

.tag-category-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.tag-cat-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: var(--h-compact);
  padding: 0 10px;
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  background: var(--control-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
  transition: border-color var(--transition), background var(--transition), color var(--transition);
}

.tag-cat-chip:hover {
  border-color: var(--border-strong);
  background: var(--control-hover-bg);
  color: var(--text-primary);
}

.tag-cat-chip--active {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
  font-weight: var(--fw-semibold);
}

.tag-cat-chip__count {
  color: inherit;
  opacity: 0.78;
  font-size: var(--fs-caption);
}

/* 未保存变更操作条 */
.tag-unsaved-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border: 1px solid var(--warning-border);
  border-radius: var(--radius);
  background: var(--warning-soft);
  color: var(--warning-text);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-medium);
}

.tag-unsaved-bar__info {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.tag-unsaved-bar__actions {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

/* 批量转为人物操作条 */
.tag-batch-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border: 1px solid var(--accent-border);
  border-radius: var(--radius);
  background: var(--accent-soft);
  color: var(--accent-text);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-medium);
}

.tag-batch-bar__info {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.tag-batch-bar__actions {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

/* 大视野标签编辑列表 */
.tag-list-container {
  min-height: 360px;
  max-height: 54vh;
  overflow-y: auto;
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-bg);
}

.tag-list-empty {
  margin: 0;
  padding: var(--space-6) var(--space-4);
  text-align: center;
  color: var(--text-muted);
}

.tag-edit-row {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: var(--space-2) var(--space-3);
  border-bottom: 1px solid var(--hairline-faint);
  border-left: 3px solid transparent;
  background: var(--row-bg);
  transition: background var(--transition), border-color var(--transition);
}

.tag-edit-row:last-child {
  border-bottom: 0;
}

.tag-edit-row:hover {
  background: var(--row-hover-bg);
}

.tag-edit-row--selected {
  border-left-color: var(--accent-color);
  background: var(--accent-soft);
}

.tag-edit-row--selected:hover {
  background: var(--accent-soft);
}

.tag-edit-row--dirty {
  border-left-color: var(--warning-color);
  background: var(--warning-soft);
}

.tag-edit-row--dirty:hover {
  background: var(--warning-soft);
}

.tag-edit-row--auto {
  background: var(--panel-muted-bg);
}

.tag-edit-row--auto:hover {
  background: var(--panel-muted-bg);
}

.tag-select-checkbox {
  flex: none;
  width: 15px;
  height: 15px;
  margin: 0;
  accent-color: var(--accent-color);
  cursor: pointer;
}

.tag-select-spacer {
  flex: none;
  width: 15px;
  height: 15px;
}

.tag-edit-row > .tag-name-input {
  flex: 1;
  min-width: 84px;
  height: var(--h-compact);
  padding: 0 var(--space-2);
  border-color: transparent;
  background: transparent;
  font-size: var(--fs-secondary);
  font-weight: var(--fw-medium);
}

.tag-edit-row:hover > .tag-name-input:not(:disabled) {
  border-color: var(--border-color);
  background: var(--control-bg);
}

.tag-edit-row > .tag-name-input:focus {
  border-color: var(--accent-color);
  background: var(--control-bg);
}

.tag-edit-row > .tag-name-input:disabled {
  color: var(--text-secondary);
  cursor: default;
}

.tag-edit-row > .tag-category-edit {
  flex: 0 0 96px;
  min-width: 0;
  height: var(--h-compact);
  font-size: var(--fs-caption);
}

.tag-edit-actions {
  display: flex;
  flex: none;
  align-items: center;
  gap: 4px;
}

.tag-edit-actions .btn {
  white-space: nowrap;
}

.color-picker {
  flex: none;
  width: 24px;
  height: 24px;
  padding: 0;
  border: none;
  border-radius: var(--radius-sm);
  background: none;
  cursor: pointer;
}

.color-picker:disabled {
  opacity: 0.7;
  cursor: default;
}

.color-picker::-webkit-color-swatch-wrapper {
  padding: 0;
}

.color-picker::-webkit-color-swatch {
  border: 1px solid var(--border-color);
  border-radius: var(--radius-sm);
}

.system-tag-note {
  display: inline-flex;
  align-items: center;
  height: var(--h-compact);
  padding: 0 var(--space-2);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  background: var(--panel-subtle-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  white-space: nowrap;
}

.tag-dirty-note {
  display: inline-flex;
  align-items: center;
  height: 22px;
  padding: 0 7px;
  border: 1px solid var(--warning-border);
  border-radius: var(--radius-pill);
  background: var(--warning-soft);
  color: var(--warning-text);
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
  white-space: nowrap;
}

/* 右栏卡片（flex: 0 0 auto 防止在独立滚动侧栏中被 flexbox 压缩重叠） */
.tool-card {
  flex: 0 0 auto;
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  padding: var(--space-4);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}

.tool-card__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.tool-card__head h3 {
  margin: 0;
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
  color: var(--text-primary);
}

.tool-card__desc {
  margin: 0;
}

.tag-manager-panel {
  flex: 0 0 auto;
}

/* 合并同义标签 */
.merge-target-row {
  display: grid;
  grid-template-columns: 76px minmax(0, 1fr);
  align-items: center;
  gap: var(--space-2);
  margin-top: var(--space-1);
}

.merge-step-label {
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
}

.merge-target-select {
  width: 100%;
  height: var(--h-compact);
  font-size: var(--fs-caption);
}

.merge-source-picker {
  overflow: hidden;
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-bg);
}

.merge-source-heading {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border-bottom: 1px solid var(--hairline-faint);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
}

.merge-source-count {
  color: var(--accent-text);
  font-weight: var(--fw-semibold);
}

.merge-filter-input {
  width: calc(100% - 16px);
  height: var(--h-compact);
  margin: var(--space-2) var(--space-2) 0;
  font-size: var(--fs-caption);
}

.merge-selected-tags {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  padding: var(--space-2) var(--space-2) 0;
}

.merge-selected-tag {
  gap: 3px;
  border-color: var(--accent-border);
  border-radius: var(--radius-pill);
  background: var(--accent-soft);
  color: var(--accent-text);
  font-weight: var(--fw-medium);
}

.merge-source-list {
  max-height: 156px;
  overflow-y: auto;
  padding: 6px;
}

.merge-source-option {
  display: grid;
  grid-template-columns: 16px 9px minmax(0, 1fr);
  align-items: center;
  gap: var(--space-2);
  min-height: 30px;
  padding: var(--space-1) var(--space-2);
  border-radius: var(--radius-sm);
  cursor: pointer;
  font-size: var(--fs-secondary);
}

.merge-source-option:hover {
  background: var(--row-hover-bg);
}

.merge-source-option input {
  width: 15px;
  height: 15px;
  accent-color: var(--accent-color);
}

.merge-source-color {
  width: 9px;
  height: 9px;
  border-radius: 50%;
}

.merge-source-name {
  overflow: hidden;
  color: var(--text-primary);
  text-overflow: ellipsis;
  white-space: nowrap;
}

.merge-source-empty {
  padding: var(--space-4) var(--space-3);
  color: var(--text-muted);
  text-align: center;
  font-size: var(--fs-caption);
}

.merge-source-empty--target {
  padding: var(--space-3);
  border: 1px dashed var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-bg);
}

.merge-source-tools {
  display: flex;
  justify-content: flex-end;
  gap: 6px;
  padding: var(--space-2);
  border-top: 1px solid var(--hairline-faint);
}

.merge-actions {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: var(--space-2);
  margin-top: var(--space-1);
}

.merge-actions > .btn--primary {
  margin-left: auto;
}

.merge-error {
  margin: 0;
  color: var(--danger-text);
  font-size: var(--fs-caption);
}

/* 分类管理 */
.category-create {
  flex: 0 0 auto;
  display: flex;
  align-items: center;
  gap: var(--space-2);
  margin-top: var(--space-1);
}

.category-create input {
  flex: 1;
  min-width: 0;
  height: var(--h-compact);
  font-size: var(--fs-caption);
}

.category-tag-picker {
  flex: 0 0 auto;
  display: flex;
  flex-wrap: wrap;
  align-content: flex-start;
  gap: 6px;
  min-height: 44px;
  max-height: 152px;
  overflow-y: auto;
  padding: var(--space-2);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-bg);
}

.category-tag-chip {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  background: var(--control-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
  cursor: pointer;
  transition: border-color var(--transition), background var(--transition), color var(--transition);
}

.category-tag-chip:hover {
  border-color: var(--border-strong);
  background: var(--control-hover-bg);
  color: var(--text-primary);
}

.category-tag-chip--selected {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
  font-weight: var(--fw-semibold);
}

.category-tag-chip input {
  width: 13px;
  height: 13px;
  margin: 0;
  accent-color: var(--accent-color);
}

.category-tag-picker .help-text {
  margin: 0;
}

.category-list {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  margin-top: var(--space-1);
}

.category-row {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: var(--space-2) var(--space-3);
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  background: var(--panel-bg);
}

.category-row__header {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
}

.category-row__title {
  color: var(--text-primary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
}

.category-row__system {
  margin: 0;
}

.category-row__controls {
  display: flex;
  align-items: center;
  gap: 6px;
}

.category-row__controls .text-input {
  flex: 1;
  min-width: 0;
  height: var(--h-compact);
  font-size: var(--fs-caption);
}

/* 最近转换时间线 */
.tag-conversion-history {
  flex: 0 0 auto;
}

.conversion-timeline {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
}

.conversion-row {
  position: relative;
  display: flex;
  align-items: center;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  background: var(--panel-bg);
}

.conversion-row__dot {
  flex: none;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--accent-color);
}

.conversion-row__main {
  display: grid;
  flex: 1;
  gap: 2px;
  min-width: 0;
}

.conversion-row__main strong {
  overflow-wrap: anywhere;
  color: var(--text-primary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
}

.conversion-row__main small {
  color: var(--text-secondary);
  font-size: var(--fs-caption);
}

.conversion-status-badge {
  flex: none;
  padding: 2px 8px;
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  background: var(--panel-muted-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  white-space: nowrap;
}

/* 底栏摘要 */
.tag-manager-footer__summary {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
}

.tag-manager-footer__dirty {
  color: var(--warning-text);
  font-weight: var(--fw-semibold);
}

@media (max-width: 820px) {
  .tag-workbench {
    grid-template-columns: minmax(0, 1fr);
  }

  .tag-workbench__side {
    max-height: none;
    overflow-y: visible;
    padding-right: 0;
  }

  .tag-list-container {
    min-height: 240px;
  }

  .tag-create-row {
    flex-wrap: wrap;
  }

  .tag-edit-row {
    flex-wrap: wrap;
  }

  .tag-edit-actions {
    width: 100%;
    justify-content: flex-end;
  }

  .tag-category-create {
    flex: 1 1 140px;
    width: auto;
  }
}
</style>
