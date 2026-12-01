<template>
  <!-- 标题「转为人物」由宿主对话框（标签管理的 DialogShell）给出。 -->
  <section class="tag-person-conversion" aria-label="标签转为人物">
    <p v-if="loading" role="status" class="tag-person-conversion__loading">正在读取标签和关联媒体…</p>
    <template v-else-if="preview">
      <!-- 顶部「标签 → 人物」转换概览卡 -->
      <div class="tag-person-conversion__hero">
        <div class="tag-person-conversion__flow">
          <span class="tag-person-conversion__entity tag-person-conversion__entity--tag">
            <AppIcon name="tag_loyal" :size="16" />
            <span>标签「{{ preview.tag_name }}」</span>
          </span>
          <AppIcon name="arrow" :size="16" class="tag-person-conversion__arrow" />
          <span class="tag-person-conversion__entity tag-person-conversion__entity--person">
            <AppIcon name="person" :size="16" />
            <span>人物</span>
          </span>
        </div>
        <p class="tag-person-conversion__summary">
          将标签「{{ preview.tag_name }}」转为人物，关联 {{ preview.video_count }} 部视频、{{ preview.image_count }} 张图片。
        </p>
        <div class="tag-person-conversion__stats">
          <span class="tag-person-conversion__stat">
            <AppIcon name="videos" :size="16" />
            <span>{{ preview.video_count }} 部视频</span>
          </span>
          <span class="tag-person-conversion__stat">
            <AppIcon name="images" :size="16" />
            <span>{{ preview.image_count }} 张图片</span>
          </span>
        </div>
        <p class="help-text tag-person-conversion__note">成功后删除原标签及其打标关系，改用人物关联。包含回收站中保留的媒体关系；原视频、图片文件不变。</p>
      </div>

      <!-- D-PC34：转换前写明后果（META-02），并告诉用户哪里能撤销。 -->
      <div class="tag-person-conversion__notice">
        <div class="tag-person-conversion__notice-head">
          <AppIcon name="info" :size="16" />
          <span>转换后的影响与撤销说明</span>
        </div>
        <ul class="tag-person-conversion__consequences" data-test="tag-person-conversion-consequences">
          <li>片库顶部的标签筛选里不再有「{{ preview.tag_name }}」，按这个人筛选请改用人物筛选。</li>
          <li>AI 打标的词表不再包含这个标签。</li>
          <li>保存视图里用到这个标签的条件会失效，并提示「条件已失效」。</li>
          <li>转换后可以在标签管理的「最近转换」里撤销，恢复原标签与打标关系。</li>
        </ul>
      </div>

      <fieldset class="tag-person-conversion__choices" :disabled="saving">
        <legend>{{ preview.people.length ? '发现同名人物，请选择' : '目标人物' }}</legend>
        <label
          v-for="person in preview.people"
          :key="person.id"
          class="tag-person-conversion__choice"
          :class="{ 'tag-person-conversion__choice--selected': target === String(person.id) }"
        >
          <input v-model="target" type="radio" name="tag-person-target" :value="String(person.id)" />
          <span class="tag-person-conversion__choice-body">
            <span>关联已有的「{{ person.display_name }}」<small v-if="person.original_name"> · {{ person.original_name }}</small><small> · 人物 #{{ person.id }}</small></span>
          </span>
        </label>
        <label
          class="tag-person-conversion__choice"
          :class="{ 'tag-person-conversion__choice--selected': target === 'new' }"
        >
          <input v-model="target" type="radio" name="tag-person-target" value="new" />
          <span class="tag-person-conversion__choice-body">
            <span>新建人物「{{ preview.tag_name }}」</span>
          </span>
        </label>
      </fieldset>
    </template>
    <p v-if="error" class="tag-person-conversion__error" role="alert">{{ error }}</p>
    <div class="tag-person-conversion__actions">
      <button type="button" class="btn btn--secondary" :disabled="saving" @click="$emit('back')">返回标签管理</button>
      <button v-if="!loading && !preview" type="button" class="btn btn--secondary" @click="loadPreview">重试</button>
      <button type="button" class="btn btn--primary" :disabled="loading || saving || !preview || !target" @click="convert">{{ saving ? '转换中…' : '转换并删除原标签' }}</button>
    </div>
  </section>
</template>

<script>
import AppIcon from './ui/AppIcon.vue';
import { PreviewTagPersonConversion, ConvertTagToPerson } from '../../wailsjs/go/main/App';

export default {
  name: 'TagPersonConversionPanel',
  components: { AppIcon },
  props: { tagId: { type: Number, required: true } },
  emits: ['back', 'busy', 'converted'],
  data() { return { loading: true, saving: false, preview: null, target: '', error: '', loadSequence: 0 }; },
  mounted() { this.loadPreview(); },
  beforeUnmount() { this.loadSequence++; },
  methods: {
    async loadPreview() {
      const sequence = ++this.loadSequence;
      this.loading = true;
      this.error = '';
      this.preview = null;
      this.target = '';
      try {
        const preview = await PreviewTagPersonConversion(this.tagId);
        if (sequence !== this.loadSequence) return;
        this.preview = preview;
        this.target = preview.people.length ? '' : 'new';
      } catch (err) {
        if (sequence === this.loadSequence) this.error = '读取转换信息失败：' + err;
      } finally {
        if (sequence === this.loadSequence) this.loading = false;
      }
    },
    async convert() {
      if (this.loading || this.saving || !this.preview || !this.target) return;
      this.saving = true;
      this.error = '';
      this.$emit('busy', true);
      try {
        const result = await ConvertTagToPerson({
          tag_id: this.preview.tag_id,
          tag_name: this.preview.tag_name,
          target_person_id: this.target === 'new' ? 0 : Number(this.target),
          create_new: this.target === 'new'
        });
        // 带上原标签名：宿主的「撤销」提示与任务中心「最近操作」要写清是哪个标签（D-P3-06）。
        this.$emit('converted', { ...result, tag_id: this.preview.tag_id, tag_name: this.preview.tag_name });
      } catch (err) {
        this.error = '转换失败，请重试或刷新确认结果：' + err;
      } finally {
        this.saving = false;
        this.$emit('busy', false);
      }
    }
  }
};
</script>

<style scoped>
.tag-person-conversion {
  display: flex;
  flex-direction: column;
  gap: var(--space-3);
}

.tag-person-conversion__loading {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
}

.tag-person-conversion__hero {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  padding: var(--space-4);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}

.tag-person-conversion__flow {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}

.tag-person-conversion__entity {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border: 1px solid var(--border-color);
  border-radius: var(--radius-pill);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
}

.tag-person-conversion__entity--tag {
  background: var(--panel-bg);
  color: var(--text-primary);
}

.tag-person-conversion__entity--person {
  border-color: var(--accent-border);
  background: var(--accent-soft);
  color: var(--accent-text);
}

.tag-person-conversion__arrow {
  color: var(--text-muted);
}

.tag-person-conversion__summary {
  margin: 0;
  color: var(--text-primary);
  font-size: var(--fs-body);
  font-weight: var(--fw-medium);
  line-height: 1.5;
}

.tag-person-conversion__stats {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
}

.tag-person-conversion__stat {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 3px 10px;
  border: 1px solid var(--hairline-soft);
  border-radius: var(--radius-sm);
  background: var(--panel-bg);
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-medium);
}

.tag-person-conversion__note {
  margin: 0;
}

.tag-person-conversion__notice {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  padding: var(--space-3) var(--space-4);
  border: 1px solid var(--warning-border);
  border-radius: var(--radius);
  background: var(--warning-soft);
}

.tag-person-conversion__notice-head {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  color: var(--warning-text);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-semibold);
}

.tag-person-conversion__consequences {
  display: grid;
  gap: var(--space-1);
  margin: 0;
  padding-left: 20px;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  line-height: 1.5;
}

.tag-person-conversion__choices {
  display: flex;
  flex-direction: column;
  gap: var(--space-2);
  max-height: 36vh;
  overflow-y: auto;
  margin: 0;
  padding: var(--space-3);
  border: 1px solid var(--border-color);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}

.tag-person-conversion__choices legend {
  padding: 0 6px;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  font-weight: var(--fw-semibold);
}

.tag-person-conversion__choice {
  display: flex;
  align-items: center;
  gap: var(--space-2);
  padding: var(--space-2) var(--space-3);
  border: 1px solid var(--border-color);
  border-radius: var(--radius-sm);
  background: var(--row-bg);
  color: var(--text-primary);
  font-size: var(--fs-secondary);
  cursor: pointer;
  overflow-wrap: anywhere;
  transition: border-color var(--transition), background var(--transition);
}

.tag-person-conversion__choice:hover {
  border-color: var(--border-strong);
  background: var(--row-hover-bg);
}

.tag-person-conversion__choice--selected {
  border-color: var(--row-selected-border);
  background: var(--row-selected-bg);
}

.tag-person-conversion__choice input[type="radio"] {
  flex: none;
  width: 15px;
  height: 15px;
  accent-color: var(--accent-color);
}

.tag-person-conversion__choice-body {
  flex: 1;
  min-width: 0;
}

.tag-person-conversion__choice small {
  color: var(--text-muted);
}

.tag-person-conversion__error {
  margin: 0;
  color: var(--danger-text);
  font-size: var(--fs-secondary);
}

/* 「返回标签管理」在左，主操作在右（D-UD-13）。 */
.tag-person-conversion__actions {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
  margin-top: var(--space-2);
}

.tag-person-conversion__actions > :first-child {
  margin-right: auto;
}
</style>
