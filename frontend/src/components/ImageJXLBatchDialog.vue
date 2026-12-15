<template>
  <Teleport to="body">
    <DialogShell
      title="JPG 无损转 JPEG XL 批量瘦身"
      size="lg"
      class="jxl-batch-dialog"
      data-test="jxl-batch-dialog"
      @close="$emit('close')"
    >
      <div class="jxl-batch">
        <AppBanner
          v-if="toolError"
          tone="danger"
          title="JPEG XL 编码工具（cjxl / djxl）不可用"
          :message="toolError"
          data-test="jxl-tool-error"
        />
        <AppBanner v-if="error" tone="danger" :title="error" data-test="jxl-error" />

        <section class="jxl-batch__filters" data-test="jxl-filters">
          <div v-if="imageIds.length > 0" class="jxl-batch__selection-scope" data-test="jxl-selection-scope">
            <AppBadge tone="accent">已针对选中的 {{ imageIds.length }} 张图片筛选 JPG</AppBadge>
            <button
              type="button"
              class="btn-link jxl-batch__switch"
              :disabled="isRunning"
              data-test="jxl-switch-all"
              @click="switchToAllLibrary"
            >切换为全库筛选</button>
          </div>

          <template v-else>
            <div class="jxl-batch__filter-row">
              <label class="jxl-batch__field">
                <span class="jxl-batch__label">目录范围</span>
                <select
                  v-model="directory"
                  class="select-input"
                  :disabled="isRunning || previewLoading"
                  data-test="jxl-directory-select"
                  @change="refreshPreview"
                >
                  <option value="">全部扫描目录</option>
                  <option
                    v-for="dir in directories"
                    :key="dir.directory"
                    :value="dir.directory"
                  >{{ dir.name || dir.directory }} ({{ dir.count }} 张 · {{ formatBytes(dir.total_bytes) }})</option>
                </select>
              </label>

              <label v-if="directory" class="jxl-batch__checkbox jxl-batch__subdirs">
                <input
                  v-model="includeSubdirs"
                  type="checkbox"
                  :disabled="isRunning || previewLoading"
                  data-test="jxl-include-subdirs"
                  @change="refreshPreview"
                />
                <span>包含子目录</span>
              </label>
            </div>
          </template>

          <div class="jxl-batch__filter-row">
            <span class="jxl-batch__label">最小文件体积</span>
            <div class="jxl-batch__size-presets">
              <button
                v-for="preset in sizePresets"
                :key="preset.value"
                type="button"
                :class="['btn', 'btn--sm', normalizedMinSizeMB === preset.value ? 'btn--primary' : 'btn--secondary']"
                :disabled="isRunning"
                :data-test="`jxl-size-preset-${preset.value}`"
                @click="selectMinSize(preset.value)"
              >{{ preset.label }}</button>
              <label class="jxl-batch__custom-size">
                <input
                  v-model.number="minSizeMB"
                  type="number"
                  min="0"
                  step="1"
                  class="number-input jxl-batch__size-input"
                  aria-label="自定义最小文件体积（MB）"
                  :disabled="isRunning"
                  data-test="jxl-min-size-input"
                  @change="onMinSizeChange"
                />
                <span>MB</span>
              </label>
            </div>
          </div>
        </section>

        <section class="jxl-batch__summary" data-test="jxl-preview-card">
          <div class="jxl-batch__summary-head">
            <strong>候选 JPG 概览</strong>
            <span v-if="previewLoading" class="jxl-batch__muted">正在统计…</span>
          </div>
          <div class="jxl-batch__metrics">
            <div class="jxl-batch__metric">
              <span class="jxl-batch__metric-label">待处理 JPG</span>
              <strong class="jxl-batch__metric-value" data-test="jxl-candidate-count">{{ candidateCount }} 张</strong>
            </div>
            <div class="jxl-batch__metric">
              <span class="jxl-batch__metric-label">当前占用空间</span>
              <strong class="jxl-batch__metric-value" data-test="jxl-total-bytes">{{ formatBytes(preview?.total_bytes ?? 0) }}</strong>
            </div>
            <div class="jxl-batch__metric">
              <span class="jxl-batch__metric-label">预计无损节省（约 18%–25%）</span>
              <strong class="jxl-batch__metric-value jxl-batch__metric-value--accent" data-test="jxl-estimated-savings">
                {{ formatBytes(preview?.estimated_savings_min_bytes ?? 0) }} ~ {{ formatBytes(preview?.estimated_savings_max_bytes ?? 0) }}
              </strong>
            </div>
          </div>
          <p v-if="sampleNames.length" class="jxl-batch__samples" data-test="jxl-sample-names">
            示例文件：{{ sampleNames.join('、') }}<template v-if="candidateCount > sampleNames.length"> 等</template>
          </p>
          <p class="jxl-batch__assurance">
            每张图均经 <code>cjxl --lossless_jpeg=1</code> 压缩并由 <code>djxl</code> 逐字节 SHA-256 还原校验，100% 一致后才原位替换，保留全部标签/收藏/评分/EXIF，旧 JPG 移入系统废纸篓。
          </p>
        </section>

        <section :class="['jxl-batch__safety', { 'jxl-batch__safety--armed': allowPermanentDelete }]">
          <label class="jxl-batch__checkbox">
            <input
              v-model="allowPermanentDelete"
              type="checkbox"
              :disabled="isRunning"
              data-test="jxl-permanent-delete"
            />
            <span>当磁盘（如外接盘/NAS）不支持系统废纸篓时，字节校验通过后直接永久删除原 JPG</span>
          </label>
          <p v-if="allowPermanentDelete" class="jxl-batch__safety-warning" data-test="jxl-permanent-delete-warning">
            已勾选：若目标磁盘不支持废纸篓，将在 SHA-256 逐字节还原校验 100% 一致且新 JXL 写入成功后直接删除原 JPG（无法从废纸篓恢复）。
          </p>
        </section>

        <section v-if="hasStatusPanel" class="jxl-batch__status" data-test="jxl-status-panel">
          <div class="jxl-batch__status-head">
            <ProgressBar class="jxl-batch__progress" :value="progressValue" :label="progressLabel" />
            <button
              v-if="isRunning"
              type="button"
              class="btn btn--secondary btn--sm"
              :disabled="cancelling"
              data-test="jxl-batch-cancel"
              @click="cancelBatch"
            >{{ cancelling ? '正在停止…' : '停止任务' }}</button>
          </div>

          <div class="jxl-batch__stats" data-test="jxl-status-stats">
            <AppBadge tone="success">成功 {{ Number(status?.succeeded || 0) }}</AppBadge>
            <AppBadge tone="neutral">跳过 {{ Number(status?.skipped || 0) }}</AppBadge>
            <AppBadge :tone="Number(status?.failed || 0) > 0 ? 'danger' : 'neutral'">失败 {{ Number(status?.failed || 0) }}</AppBadge>
            <AppBadge tone="accent" data-test="jxl-bytes-saved">已节省 {{ formatBytes(status?.bytes_saved || 0) }}</AppBadge>
          </div>

          <AppBanner
            v-if="!isRunning && Number(status?.trash_unsupported_count || 0) > 0"
            tone="warning"
            :title="`有 ${status.trash_unsupported_count} 张图片所在卷不支持废纸篓，原图已安全保留`"
            message="可勾选上方「当磁盘（如外接盘/NAS）不支持系统废纸篓时，字节校验通过后直接永久删除原 JPG」后重新运行。"
            data-test="jxl-trash-unsupported-banner"
          />

          <AppBanner
            v-if="!isRunning && corruptJpegFailures.length > 0"
            tone="warning"
            :title="`有 ${corruptJpegFailures.length} 张 JPG 因码流损坏无法严格无损转码，原图已安全保留`"
            message="可先用 jpegtran 无损清理损坏字节（保留其余完好画质与 EXIF）后再转 JXL 并校验；后续还原 JPG 时将得到清理后的合规文件。"
            data-test="jxl-corrupt-jpeg-banner"
          >
            <template #actions>
              <button
                type="button"
                class="btn btn--secondary btn--sm"
                :disabled="isRunning || starting || repairingId !== null"
                data-test="jxl-repair-corrupt-batch"
                @click="repairCorruptBatch"
              >清理损坏字节并重转（{{ corruptJpegFailures.length }} 张）</button>
            </template>
          </AppBanner>

          <div v-if="failures.length > 0" class="jxl-batch__failures-wrap">
            <button
              type="button"
              class="btn btn--ghost btn--sm"
              data-test="jxl-failures-toggle"
              @click="failuresExpanded = !failuresExpanded"
            >{{ failuresExpanded ? '收起' : '查看' }}失败详情（{{ failures.length }}）</button>
            <ul v-if="failuresExpanded" class="jxl-batch__failures" data-test="jxl-failures-list">
              <li v-for="(item, idx) in failures" :key="`${item.image_id}-${idx}`">
                <strong>{{ item.name || `#${item.image_id}` }}</strong>
                <span v-if="item.code" class="jxl-batch__failure-code">{{ item.code }}</span>
                <span class="jxl-batch__failure-reason">{{ item.reason }}</span>
                <template v-if="item.code === 'corrupt_jpeg' && Number(item.image_id) > 0">
                  <span v-if="repairedById[item.image_id]">
                    {{ repairedById[item.image_id].skipped ? '清理后无压缩空间，已保留原图' : `已清理并转为 JXL · 省 ${formatBytes(repairedById[item.image_id].bytes_saved)}` }}
                  </span>
                  <button
                    v-else
                    type="button"
                    class="btn btn--secondary btn--sm"
                    :disabled="isRunning || starting || repairingId !== null"
                    data-test="jxl-repair-single"
                    @click="repairSingle(item)"
                  >{{ repairingId === item.image_id ? '正在清理并重转…' : '清理损坏字节并重转' }}</button>
                </template>
              </li>
            </ul>
          </div>
        </section>
      </div>

      <template #footer>
        <button type="button" class="btn btn--secondary" data-test="jxl-batch-close" @click="$emit('close')">
          {{ isRunning ? '后台运行并关闭' : '关闭' }}
        </button>
        <button
          type="button"
          class="btn btn--primary"
          :disabled="startDisabled"
          data-test="jxl-batch-start"
          @click="startBatch"
        >{{ starting ? '正在启动…' : isRunning ? '正在转换…' : '开始批量无损转 JXL' }}</button>
      </template>
    </DialogShell>
  </Teleport>
</template>

<script>
import {
  CancelImageJXLBatch,
  GetImageJXLStatus,
  PreviewImageJXLBatch,
  RepairAndConvertSingleImageToJXL,
  StartImageJXLBatch
} from '../../wailsjs/go/app/App';
import AppBadge from './ui/AppBadge.vue';
import AppBanner from './ui/AppBanner.vue';
import DialogShell from './ui/DialogShell.vue';
import ProgressBar from './ui/ProgressBar.vue';
import { runtimeEventsMixin } from './video-list/runtimeEvents.js';
import { notifyError, notifySuccess } from '../utils/feedback.js';
import { formatBytes } from '../utils/mediaDetails.js';

const SIZE_PRESETS = [
  { value: 0, label: '不限 (0 MB)' },
  { value: 5, label: '≥ 5 MB' },
  { value: 10, label: '≥ 10 MB' },
  { value: 20, label: '≥ 20 MB' }
];

function normalizeIds(ids) {
  return [...new Set((ids || []).map(Number).filter(id => Number.isInteger(id) && id > 0))];
}

export default {
  name: 'ImageJXLBatchDialog',
  components: { AppBadge, AppBanner, DialogShell, ProgressBar },
  mixins: [runtimeEventsMixin],
  props: {
    initialImageIds: { type: Array, default: () => [] },
    initialDirectory: { type: String, default: '' }
  },
  emits: ['close', 'changed'],
  data() {
    const imageIds = normalizeIds(this.initialImageIds);
    return {
      imageIds,
      directory: String(this.initialDirectory || ''),
      includeSubdirs: true,
      minSizeMB: imageIds.length > 0 ? 0 : 5,
      allowPermanentDelete: false,
      effort: 7,
      sizePresets: SIZE_PRESETS,
      preview: null,
      previewLoading: false,
      status: null,
      starting: false,
      cancelling: false,
      error: '',
      failuresExpanded: false,
      repairedById: {},
      repairingId: null
    };
  },
  computed: {
    normalizedMinSizeMB() {
      const value = Number(this.minSizeMB);
      return Number.isFinite(value) && value > 0 ? value : 0;
    },
    directories() {
      return Array.isArray(this.preview?.directories) ? this.preview.directories : [];
    },
    sampleNames() {
      return Array.isArray(this.preview?.sample_names) ? this.preview.sample_names : [];
    },
    candidateCount() {
      return Number(this.preview?.candidate_count || 0);
    },
    isRunning() {
      return Boolean(this.status?.running);
    },
    toolError() {
      if (this.preview && this.preview.tool_available === false) {
        return this.preview.tool_error || '未检测到 cjxl 或 djxl 可执行文件，无法执行无损转换与逐字节校验。';
      }
      if (this.status && this.status.tool_available === false) {
        return this.status.tool_error || '未检测到 cjxl 或 djxl 可执行文件，无法执行无损转换与逐字节校验。';
      }
      return '';
    },
    startDisabled() {
      return Boolean(
        !this.preview?.tool_available ||
        this.candidateCount === 0 ||
        this.isRunning ||
        this.starting ||
        this.repairingId !== null
      );
    },
    hasStatusPanel() {
      const s = this.status;
      if (!s) return false;
      return Boolean(s.running || s.preparing || s.finished || s.cancelled || Number(s.total || 0) > 0 || Number(s.processed || 0) > 0);
    },
    progressValue() {
      const s = this.status;
      if (!s || s.preparing || !Number(s.total)) return s?.running ? null : 1;
      return Number(s.processed || 0) / Number(s.total);
    },
    progressLabel() {
      const s = this.status;
      if (!s) return '';
      if (s.preparing) return '正在扫描符合条件的 JPG…';
      const processed = Number(s.processed || 0);
      const total = Number(s.total || 0);
      if (s.running) {
        return s.current_name ? `正在处理：${s.current_name}（${processed}/${total}）` : `正在处理（${processed}/${total}）`;
      }
      if (s.cancelled) return `已停止（${processed}/${total}）`;
      return `处理完成（${processed}/${total}）`;
    },
    failures() {
      return Array.isArray(this.status?.failures) ? this.status.failures : [];
    },
    corruptJpegFailures() {
      return this.failures.filter(item => item.code === 'corrupt_jpeg' && Number(item.image_id) > 0 && !this.repairedById[item.image_id]);
    }
  },
  async mounted() {
    this.registerRuntimeEvent('image-jxl-state', next => this.applyStatus(next));
    await Promise.all([this.loadInitialStatus(), this.refreshPreview()]);
  },
  beforeUnmount() {
    this._previewToken = (this._previewToken || 0) + 1;
  },
  methods: {
    formatBytes,
    buildPreviewRequest() {
      return {
        directory: this.imageIds.length > 0 ? '' : this.directory,
        min_size_mb: this.normalizedMinSizeMB,
        image_ids: this.imageIds,
        include_subdirs: this.imageIds.length > 0 ? false : Boolean(this.directory && this.includeSubdirs)
      };
    },
    async loadInitialStatus() {
      try {
        const initial = await GetImageJXLStatus();
        if (initial) this.status = initial;
      } catch (err) {
        this.error = `读取任务状态失败：${err?.message || err}`;
      }
    },
    async refreshPreview() {
      const token = (this._previewToken = (this._previewToken || 0) + 1);
      this.previewLoading = true;
      try {
        const result = await PreviewImageJXLBatch(this.buildPreviewRequest());
        if (token !== this._previewToken) return;
        this.preview = result;
      } catch (err) {
        if (token !== this._previewToken) return;
        this.error = `统计候选 JPG 失败：${err?.message || err}`;
      } finally {
        if (token === this._previewToken) this.previewLoading = false;
      }
    },
    switchToAllLibrary() {
      if (this.isRunning) return;
      this.imageIds = [];
      if (this.normalizedMinSizeMB === 0) this.minSizeMB = 5;
      this.refreshPreview();
    },
    selectMinSize(value) {
      if (this.isRunning) return;
      this.minSizeMB = value;
      this.refreshPreview();
    },
    onMinSizeChange() {
      this.minSizeMB = this.normalizedMinSizeMB;
      this.refreshPreview();
    },
    applyStatus(next) {
      if (!next) return;
      const prevRunning = Boolean(this.status?.running);
      const prevFinished = Boolean(this.status?.finished);
      const prevFinishedAt = this.status?.finished_at || '';
      this.status = next;
      const justFinished = Boolean(next.finished) && (
        prevRunning ||
        !prevFinished ||
        Boolean(next.finished_at && next.finished_at !== prevFinishedAt)
      );
      if (justFinished && Number(next.succeeded || 0) > 0) {
        this.$emit('changed', next);
        this.refreshPreview();
      }
    },
    async startBatch() {
      if (this.startDisabled) return;
      this.error = '';
      this.starting = true;
      try {
        const req = {
          ...this.buildPreviewRequest(),
          allow_permanent_delete_when_trash_unavailable: Boolean(this.allowPermanentDelete),
          effort: this.effort
        };
        const result = await StartImageJXLBatch(req);
        this.failuresExpanded = false;
        this.repairedById = {};
        this.applyStatus(result);
        notifySuccess('已启动 JPG 无损转 JXL 批量任务');
      } catch (err) {
        const msg = String(err?.message || err);
        this.error = `启动失败：${msg}`;
        notifyError(this.error);
      } finally {
        this.starting = false;
      }
    },
    async repairCorruptBatch() {
      if (this.isRunning || this.starting || this.repairingId !== null) return;
      const corruptIds = this.corruptJpegFailures.map(item => Number(item.image_id));
      if (corruptIds.length === 0) return;
      this.error = '';
      this.starting = true;
      try {
        const result = await StartImageJXLBatch({
          directory: '',
          min_size_mb: 0,
          image_ids: corruptIds,
          include_subdirs: false,
          allow_permanent_delete_when_trash_unavailable: Boolean(this.allowPermanentDelete),
          effort: this.effort,
          repair_corrupt_jpeg: true
        });
        this.failuresExpanded = false;
        this.repairedById = {};
        this.applyStatus(result);
        notifySuccess('已启动清理损坏字节并重转 JXL 批量任务');
      } catch (err) {
        this.error = `启动修复失败：${err?.message || err}`;
        notifyError(this.error);
      } finally {
        this.starting = false;
      }
    },
    async repairSingle(item) {
      if (this.isRunning || this.starting || this.repairingId !== null) return;
      this.error = '';
      this.repairingId = item.image_id;
      try {
        const res = await RepairAndConvertSingleImageToJXL(Number(item.image_id), Boolean(this.allowPermanentDelete));
        this.repairedById[item.image_id] = res;
        if (!res.skipped) {
          this.$emit('changed', res);
          this.refreshPreview();
        }
        notifySuccess(res.skipped ? '清理后无压缩空间，已保留原图' : '已清理损坏字节并转为 JXL');
      } catch (err) {
        this.error = `清理并重转失败：${err?.message || err}`;
        notifyError(this.error);
      } finally {
        this.repairingId = null;
      }
    },
    async cancelBatch() {
      if (!this.isRunning || this.cancelling) return;
      this.cancelling = true;
      try {
        await CancelImageJXLBatch();
        notifySuccess('已请求停止批量转换，当前图片处理完后将停止');
      } catch (err) {
        const msg = String(err?.message || err);
        this.error = `停止任务失败：${msg}`;
        notifyError(this.error);
      } finally {
        this.cancelling = false;
      }
    }
  }
};
</script>

<style scoped>
.jxl-batch {
  display: grid;
  gap: var(--space-4);
}
.jxl-batch__filters {
  display: grid;
  gap: var(--space-3);
  padding: var(--space-3) var(--space-4);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}
.jxl-batch__selection-scope {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-3);
}
.jxl-batch__switch {
  font-size: var(--fs-secondary);
}
.jxl-batch__filter-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-3);
}
.jxl-batch__field {
  display: flex;
  flex: 1 1 260px;
  align-items: center;
  gap: var(--space-2);
  min-width: 0;
}
.jxl-batch__field .select-input {
  flex: 1;
  min-width: 0;
}
.jxl-batch__label {
  flex: none;
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
  font-weight: var(--fw-medium);
}
.jxl-batch__size-presets {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--space-2);
}
.jxl-batch__custom-size {
  display: inline-flex;
  align-items: center;
  gap: var(--space-1);
  color: var(--text-secondary);
  font-size: var(--fs-secondary);
}
.jxl-batch__size-input {
  width: 72px;
}
.jxl-batch__checkbox {
  display: inline-flex;
  align-items: flex-start;
  gap: var(--space-2);
  font-size: var(--fs-secondary);
  color: var(--text-primary);
  cursor: pointer;
}
.jxl-batch__checkbox input {
  margin-top: 2px;
}
.jxl-batch__subdirs {
  flex: none;
}
.jxl-batch__summary {
  display: grid;
  gap: var(--space-3);
  padding: var(--space-4);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-bg);
}
.jxl-batch__summary-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--space-2);
  font-size: var(--fs-body);
}
.jxl-batch__muted {
  color: var(--text-muted);
  font-size: var(--fs-caption);
}
.jxl-batch__metrics {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--space-3);
}
.jxl-batch__metric {
  display: grid;
  gap: var(--space-1);
  padding: var(--space-2) var(--space-3);
  border-radius: var(--radius-sm);
  background: var(--panel-subtle-bg);
}
.jxl-batch__metric-label {
  color: var(--text-secondary);
  font-size: var(--fs-caption);
}
.jxl-batch__metric-value {
  font-size: var(--fs-section);
  font-weight: var(--fw-semibold);
  font-family: var(--font-mono);
  font-variant-numeric: tabular-nums;
}
.jxl-batch__metric-value--accent {
  color: var(--accent-text);
}
.jxl-batch__samples {
  margin: 0;
  color: var(--text-secondary);
  font-size: var(--fs-caption);
  overflow-wrap: anywhere;
}
.jxl-batch__assurance {
  margin: 0;
  color: var(--text-muted);
  font-size: var(--fs-caption);
  line-height: 1.6;
}
.jxl-batch__assurance code {
  font-family: var(--font-mono);
  color: var(--text-secondary);
}
.jxl-batch__safety {
  display: grid;
  gap: var(--space-2);
  padding: var(--space-3) var(--space-4);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-bg);
}
.jxl-batch__safety--armed {
  border-color: var(--warning-border);
  background: var(--warning-soft);
}
.jxl-batch__safety-warning {
  margin: 0;
  color: var(--warning-text);
  font-size: var(--fs-caption);
  line-height: 1.5;
}
.jxl-batch__status {
  display: grid;
  gap: var(--space-3);
  padding: var(--space-4);
  border: 1px solid var(--hairline);
  border-radius: var(--radius);
  background: var(--panel-subtle-bg);
}
.jxl-batch__status-head {
  display: flex;
  align-items: center;
  gap: var(--space-3);
}
.jxl-batch__progress {
  flex: 1;
}
.jxl-batch__stats {
  display: flex;
  flex-wrap: wrap;
  gap: var(--space-2);
}
.jxl-batch__failures-wrap {
  display: grid;
  gap: var(--space-2);
  justify-items: start;
}
.jxl-batch__failures {
  width: 100%;
  max-height: 180px;
  overflow: auto;
  margin: 0;
  padding: var(--space-2) var(--space-3);
  list-style: none;
  display: grid;
  gap: var(--space-2);
  border: 1px solid var(--hairline);
  border-radius: var(--radius-sm);
  background: var(--panel-bg);
  font-size: var(--fs-caption);
}
.jxl-batch__failures li {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: var(--space-2);
}
.jxl-batch__failure-code {
  font-family: var(--font-mono);
  color: var(--danger-text);
}
.jxl-batch__failure-reason {
  color: var(--text-secondary);
  overflow-wrap: anywhere;
}
@media (max-width: 640px) {
  .jxl-batch__metrics {
    grid-template-columns: 1fr;
  }
}
</style>
