<template>
  <section class="tag-batch-conversion" aria-label="批量将标签转为人物" data-test="tag-batch-conversion">
    <p v-if="loading" role="status" class="tag-batch-conversion__loading">正在读取 {{ tagIds.length }} 个标签的关联信息…</p>
    <template v-else>
      <div class="tag-batch-conversion__hero">
        <div class="tag-batch-conversion__flow">
          <span class="tag-batch-conversion__entity tag-batch-conversion__entity--tag">
            <AppIcon name="tag_loyal" :size="16" />
            <span>{{ pendingItems.length }} 个标签</span>
          </span>
          <AppIcon name="arrow" :size="16" class="tag-batch-conversion__arrow" />
          <span class="tag-batch-conversion__entity tag-batch-conversion__entity--person">
            <AppIcon name="person" :size="16" />
            <span>人物</span>
          </span>
        </div>
        <p class="tag-batch-conversion__summary">
          将 {{ pendingItems.length }} 个标签批量转为人物，共涉及 {{ totalVideos }} 部视频、{{ totalImages }} 张图片。
        </p>
        <div class="tag-batch-conversion__stats">
          <span class="tag-batch-conversion__stat">
            <AppIcon name="videos" :size="16" />
            <span>{{ totalVideos }} 部视频</span>
          </span>
          <span class="tag-batch-conversion__stat">
            <AppIcon name="images" :size="16" />
            <span>{{ totalImages }} 张图片</span>
          </span>
          <span v-if="unresolvedCount > 0" class="tag-batch-conversion__stat tag-batch-conversion__stat--warn">
            <AppIcon name="warning" :size="16" />
            <span>{{ unresolvedCount }} 个有同名人物待确认</span>
          </span>
        </div>
        <p class="help-text tag-batch-conversion__note">
          无同名人物的标签将默认新建对应人物；有同名人物的需先确认归属。成功后原标签会被删除，每条记录均可在「最近转换」中单独撤销。
        </p>
      </div>

      <p v-if="loadErrors.length > 0" class="tag-batch-conversion__error" role="alert">
        有 {{ loadErrors.length }} 个标签读取失败，已跳过：{{ loadErrors.map(item => item.message).join('；') }}
      </p>

      <div v-if="pendingItems.length === 0" class="tag-batch-conversion__empty help-text">
        当前没有可转换的标签，请返回标签管理重新选择。
      </div>

      <div v-else class="tag-batch-conversion__list">
        <article
          v-for="item in pendingItems"
          :key="item.tag_id"
          class="batch-item"
          :class="{
            'batch-item--conflict': item.people.length > 0 && !item.target,
            'batch-item--error': Boolean(item.submitError)
          }"
          :data-test="`batch-conversion-item-${item.tag_id}`"
        >
          <div class="batch-item__head">
            <div class="batch-item__title">
              <strong>{{ item.tag_name }}</strong>
              <span class="batch-item__counts">{{ item.video_count }} 部视频 · {{ item.image_count }} 张图片</span>
            </div>
            <button
              type="button"
              class="btn btn--secondary btn--sm"
              :disabled="saving"
              @click="removeItem(item.tag_id)"
            >移出</button>
          </div>

          <div v-if="item.people.length === 0" class="batch-item__auto-target">
            <AppIcon name="person" :size="16" />
            <span>将新建人物「{{ item.tag_name }}」</span>
          </div>

          <fieldset v-else class="batch-item__choices" :disabled="saving">
            <legend>发现同名人物，请选择目标</legend>
            <label
              v-for="person in item.people"
              :key="person.id"
              class="batch-item__choice"
              :class="{ 'batch-item__choice--selected': item.target === String(person.id) }"
            >
              <input
                v-model="item.target"
                type="radio"
                :name="`batch-target-${item.tag_id}`"
                :value="String(person.id)"
              />
              <span>关联已有的「{{ person.display_name }}」<small v-if="person.original_name"> · {{ person.original_name }}</small><small> · 人物 #{{ person.id }}</small></span>
            </label>
            <label
              class="batch-item__choice"
              :class="{ 'batch-item__choice--selected': item.target === 'new' }"
            >
              <input
                v-model="item.target"
                type="radio"
                :name="`batch-target-${item.tag_id}`"
                value="new"
              />
              <span>新建人物「{{ item.tag_name }}」</span>
            </label>
          </fieldset>

          <p v-if="item.submitError" class="tag-batch-conversion__error" role="alert">{{ item.submitError }}</p>
        </article>
      </div>
    </template>

    <div class="tag-batch-conversion__actions">
      <button type="button" class="btn btn--secondary" :disabled="saving" @click="$emit('back')">返回标签管理</button>
      <button
        type="button"
        class="btn btn--primary"
        data-test="tag-batch-conversion-submit"
        :disabled="loading || saving || pendingItems.length === 0 || unresolvedCount > 0"
        @click="convertAll"
      >
        {{ saving ? `转换中 (${progressCurrent}/${progressTotal})…` : `确认批量转换 (${pendingItems.length})` }}
      </button>
    </div>
  </section>
</template>

<script>
import AppIcon from './ui/AppIcon.vue';
import { PreviewTagPersonConversion, ConvertTagToPerson } from '../../wailsjs/go/main/App';

export default {
  name: 'TagBatchPersonConversionPanel',
  components: { AppIcon },
  props: {
    tagIds: { type: Array, required: true }
  },
  emits: ['back', 'busy', 'batch-converted'],
  data() {
    return {
      loading: true,
      saving: false,
      items: [],
      loadErrors: [],
      progressCurrent: 0,
      progressTotal: 0,
      loadSequence: 0
    };
  },
  computed: {
    pendingItems() {
      return this.items.filter(item => item.status !== 'done');
    },
    unresolvedCount() {
      return this.pendingItems.filter(item => !item.target).length;
    },
    totalVideos() {
      return this.pendingItems.reduce((sum, item) => sum + Number(item.video_count || 0), 0);
    },
    totalImages() {
      return this.pendingItems.reduce((sum, item) => sum + Number(item.image_count || 0), 0);
    }
  },
  mounted() {
    this.loadPreviews();
  },
  beforeUnmount() {
    this.loadSequence += 1;
  },
  methods: {
    async loadPreviews() {
      const sequence = ++this.loadSequence;
      this.loading = true;
      this.items = [];
      this.loadErrors = [];
      const ids = [...new Set(this.tagIds.map(Number).filter(id => id > 0))];
      const results = await Promise.allSettled(ids.map(id => PreviewTagPersonConversion(id)));
      if (sequence !== this.loadSequence) return;
      const loaded = [];
      const errors = [];
      results.forEach((entry, index) => {
        if (entry.status === 'fulfilled' && entry.value) {
          const preview = entry.value;
          const people = Array.isArray(preview.people) ? preview.people : [];
          loaded.push({
            tag_id: Number(preview.tag_id || ids[index]),
            tag_name: String(preview.tag_name || ''),
            video_count: Number(preview.video_count || 0),
            image_count: Number(preview.image_count || 0),
            people,
            target: people.length ? '' : 'new',
            status: 'ready',
            submitError: ''
          });
        } else {
          errors.push({ tag_id: ids[index], message: String(entry.reason || '读取失败') });
        }
      });
      this.items = loaded;
      this.loadErrors = errors;
      this.loading = false;
    },
    removeItem(tagID) {
      if (this.saving) return;
      this.items = this.items.filter(item => Number(item.tag_id) !== Number(tagID));
    },
    async convertAll() {
      if (this.loading || this.saving || !this.pendingItems.length || this.unresolvedCount > 0) return;
      const queue = [...this.pendingItems];
      this.saving = true;
      this.progressCurrent = 0;
      this.progressTotal = queue.length;
      this.$emit('busy', true);
      const converted = [];
      const failed = [];
      try {
        for (const item of queue) {
          this.progressCurrent += 1;
          item.submitError = '';
          try {
            const result = await ConvertTagToPerson({
              tag_id: item.tag_id,
              tag_name: item.tag_name,
              target_person_id: item.target === 'new' ? 0 : Number(item.target),
              create_new: item.target === 'new'
            });
            item.status = 'done';
            converted.push({ ...result, tag_id: item.tag_id, tag_name: item.tag_name });
          } catch (err) {
            item.status = 'error';
            item.submitError = '转换失败：' + err;
            failed.push({ tag_id: item.tag_id, tag_name: item.tag_name, error: String(err) });
          }
        }
      } finally {
        this.saving = false;
        this.$emit('busy', false);
      }
      if (converted.length > 0) {
        this.$emit('batch-converted', { converted, failed });
      }
    }
  }
};
</script>

<style scoped>
.tag-batch-conversion {
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
}

.tag-batch-conversion__loading {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
}

.tag-batch-conversion__hero {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  padding: var(--space-4);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}

.tag-batch-conversion__flow {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}

.tag-batch-conversion__entity {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
}

.tag-batch-conversion__entity--tag {
  background: var(--panel-bg);
  color: var(--text-primary);
}

.tag-batch-conversion__entity--person {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
}

.tag-batch-conversion__arrow {
  color: var(--text-muted);
}

.tag-batch-conversion__summary {
  margin: 0;
  color: var(--text-primary);
  font-size: var(--fs-body);
  font-weight: var(--fw-medium);
}

.tag-batch-conversion__stats {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
}

.tag-batch-conversion__stat {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  background: var(--panel-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
}

.tag-batch-conversion__stat--warn {
  border-color: var(--warning-border);
  background: var(--warning-soft);
  color: var(--warning-text);
}

.tag-batch-conversion__note {
  margin: 0;
}

.tag-batch-conversion__empty {
  margin: 0;
  padding: var(--space-5);
  border: 1px dashed var(--border-color);
  border-radius: var(--radius);
  text-align: center;
}

.tag-batch-conversion__list {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  max-height: 46vh;
  overflow-y: auto;
  padding-right: var(--space-1);
}

.batch-item {
  flex: 0 0 auto;
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  padding: var(--space-3);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-bg);
}

.batch-item--conflict {
  border-color: var(--warning-border);
  background: var(--warning-soft);
}

.batch-item--error {
  border-color: var(--danger-border);
}

.batch-item__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
}

.batch-item__title {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: var(--space-2);
  min-width: 0;
}

.batch-item__title strong {
  color: var(--text-primary);
  font-size: var(--fs-body);
  font-weight: var(--fw-semibold);
}

.batch-item__counts {
  color: var(--text-secondary);
  font-size: var(--fs-caption);
}

.batch-item__auto-target {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  color: var(--accent-text);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
}

.batch-item__choices {
  display: flex;
  flex-direction: column;
  gap: 6px;
  margin: 0;
  padding: 0;
  border: 0;
}

.batch-item__choices legend {
  margin-bottom: 4px;
  color: var(--warning-text);
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
}

.batch-item__choice {
  display: flex;
  align-items: center;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-sm);
  background: var(--panel-bg);
  color: var(--text-primary);
  font-size: var(--fs-caption);
  cursor: pointer;
}

.batch-item__choice--selected {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
  font-weight: var(--fw-medium);
}

.batch-item__choice input {
  width: 15px;
  height: 15px;
  margin: 0;
  accent-color: var(--accent-color);
}

.batch-item__choice small {
  color: var(--text-secondary);
}

.tag-batch-conversion__error {
  margin: 0;
  color: var(--danger-text);
  font-size: var(--fs-caption);
}

.tag-batch-conversion__actions {
  display: flex;
  justify-content: flex-end;
  gap: var(--space-2);
  padding-top: var(--space-3);
  border-top: 1px solid var(--hairline-faint);
}
</style>
