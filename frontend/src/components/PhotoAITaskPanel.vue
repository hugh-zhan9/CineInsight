<template>
  <div class="image-ai-tasks">
    <div class="setting-item image-ai-tagging-controls">
      <label>图片 AI 打标</label>
      <p class="help-text">
        让 AI 从上方配置的标签库里为图片挑标签，复用同一份 AI 接口配置。产出的是<strong>待审候选</strong>，
        要在照片页「AI 标签审阅」里接受之后才会真正挂到图片上。标签库为空时整批都会被跳过。
      </p>
      <div class="image-task-status" :class="{ 'image-task-status--error': Boolean(taggingError) }" data-test="image-ai-tagging-status">
        <strong>{{ taggingStatusText }}</strong>
        <span v-if="taggingStatus?.running || taggingStatus?.completed || taggingStatus?.cancelled">
          进度 {{ taggingStatus.processed || 0 }}/{{ taggingStatus.total || 0 }}
          · 成功 {{ taggingStatus.succeeded || 0 }}
          · 跳过 {{ taggingStatus.skipped || 0 }}
          · 失败 {{ taggingStatus.failed || 0 }}
          · 产出候选 {{ taggingStatus.candidates || 0 }}
        </span>
        <ProgressBar v-if="taggingProgressRatio !== null" class="image-task-bar" :value="taggingProgressRatio" />
        <span v-if="taggingWaitingText" class="image-task-waiting-idle" data-test="image-ai-tagging-waiting-idle">{{ taggingWaitingText }}</span>
        <span v-if="taggingError" data-test="image-ai-tagging-error">{{ taggingError }}</span>
        <TaskFailureList :failures="taggingFailures" :total="Number(taggingStatus?.failed || 0)" key-prefix="tag-" fallback-label="图片" data-test="image-ai-tagging-failures" />
      </div>
      <div class="image-task-actions">
        <button
          type="button"
          class="btn btn--primary"
          :disabled="taggingStatus?.running"
          data-test="image-ai-tagging-start"
          @click="startTagging"
        >开始/继续生成</button>
        <button
          v-if="taggingWaitingText"
          type="button"
          class="btn btn--secondary"
          data-test="image-ai-tagging-run-now"
          @click="runGatedTaskNow('image_ai_tagging')"
        >忽略空闲立即运行</button>
        <button
          v-if="taggingStatus?.running"
          type="button"
          class="btn btn--secondary"
          data-test="image-ai-tagging-cancel"
          @click="cancelTagging"
        >取消</button>
      </div>
    </div>
  </div>
</template>

<script>
import {
  CancelImageAITagging,
  GetIdleSchedulerStatus,
  GetImageAITaggingStatus,
  RunGatedTaskNow,
  StartImageAITagging
} from '../../wailsjs/go/app/App';
import ProgressBar from './ui/ProgressBar.vue';
import TaskFailureList from './video-list/TaskFailureList.vue';
import { idleGateWaitingText, isIdleGateNotWaitingError } from '../utils/idleScheduling.js';

// 事件推送之外保留 1s 轮询兜底（镜像 PhotoCleanupPage）。
const POLL_INTERVAL_MS = 1000;

function withErrorText(failures, field) {
  return (Array.isArray(failures) ? failures : []).map(failure => ({ ...failure, error: failure?.[field] || '未知错误' }));
}

// 页内只显示本页正在做的这件事（D-UD-11）：进度用统一的 ProgressBar，比例 0–1。
function progressRatio(status) {
  if (!status || !status.total) return null;
  if (!status.running && !status.completed && !status.cancelled) return null;
  return Math.min(1, Math.max(0, (status.processed || 0) / status.total));
}

export default {
  name: 'PhotoAITaskPanel',
  components: { ProgressBar, TaskFailureList },
  data() {
    return {
      taggingStatus: null,
      taggingError: '',
      taggingOff: null,
      // 空闲门里"还没开始就在排队"的任务：任务本身尚未运行，状态里读不到 gate 字段，
      // 只能从门的总览里拿（跑到一半被拦住则读各自的 gate）。
      idleWaitingReasons: {},
      idleOff: null
    };
  },
  computed: {
    taggingStatusText() {
      const status = this.taggingStatus;
      if (!status) return '正在读取图片打标任务状态…';
      if (status.running) return '图片打标进行中';
      if (status.cancelled) return '图片打标任务已取消，可继续';
      if (status.completed) return '图片打标任务已完成';
      return '图片打标任务未运行';
    },
    taggingWaitingText() { return this.waitingTextFor('image_ai_tagging', this.taggingStatus?.gate); },
    taggingProgressRatio() { return progressRatio(this.taggingStatus); },
    taggingFailures() { return withErrorText(this.taggingStatus?.failures, 'code'); }
  },
  mounted() {
    this._alive = true;
    this.loadTaggingStatus();
    this.loadIdleSchedulerStatus();
    if (window.runtime?.EventsOn) {
      const idleOff = window.runtime.EventsOn('idle-scheduler-state', status => {
        this.applyIdleSchedulerStatus(status);
      });
      if (typeof idleOff === 'function') this.idleOff = idleOff;
      const taggingOff = window.runtime.EventsOn('image-ai-tagging-progress', status => {
        this.taggingStatus = { ...(this.taggingStatus || {}), ...(status || {}) };
      });
      if (typeof taggingOff === 'function') this.taggingOff = taggingOff;
    }
  },
  beforeUnmount() {
    this._alive = false;
    clearTimeout(this._pollTimer);
    this.taggingOff?.();
    this.idleOff?.();
  },
  methods: {
    waitingTextFor(taskKey, gate) {
      const fromGate = idleGateWaitingText(gate);
      if (fromGate) return fromGate;
      const reason = this.idleWaitingReasons[taskKey];
      return reason ? idleGateWaitingText({ waiting_idle: true, reason }) : '';
    },
    applyIdleSchedulerStatus(status) {
      const reasons = {};
      for (const item of status?.waiting || []) {
        if (item?.task_key) reasons[item.task_key] = item.reason;
      }
      this.idleWaitingReasons = reasons;
    },
    async loadIdleSchedulerStatus() {
      try {
        this.applyIdleSchedulerStatus(await GetIdleSchedulerStatus());
      } catch {
        this.idleWaitingReasons = {};
      }
    },
    async runGatedTaskNow(taskKey) {
      try {
        await RunGatedTaskNow(taskKey);
      } catch (err) {
        // 任务刚好已经被放行：没什么可豁免的了，静默刷新即可，不该报错。
        if (!isIdleGateNotWaitingError(err)) {
          this.taggingError = `忽略空闲立即运行失败：${String(err?.message || err)}`;
        }
      }
      await this.loadIdleSchedulerStatus();
    },
    schedulePoll() {
      clearTimeout(this._pollTimer);
      if (!this._alive) return;
      if (!this.taggingStatus?.running) return;
      this._pollTimer = setTimeout(async () => {
        if (!this._alive) return;
        if (this.taggingStatus?.running) await this.loadTaggingStatus();
        this.schedulePoll();
      }, POLL_INTERVAL_MS);
    },
    async loadTaggingStatus() {
      try {
        this.taggingStatus = await GetImageAITaggingStatus() || null;
      } catch (err) {
        this.taggingError = `读取图片打标任务状态失败：${String(err?.message || err)}`;
        return;
      }
      this.schedulePoll();
    },
    async startTagging() {
      if (this.taggingStatus?.running) return;
      this.taggingError = '';
      try {
        this.taggingStatus = { ...(this.taggingStatus || {}), ...(await StartImageAITagging() || {}) };
      } catch (err) {
        const message = String(err?.message || err);
        this.taggingError = message.includes('AI 配置不可用')
          ? `启动图片打标任务失败：${message}。请先在上方配置 AI 接口的 BaseURL 与模型。`
          : `启动图片打标任务失败：${message}`;
        await this.loadTaggingStatus();
        return;
      }
      this.schedulePoll();
    },
    async cancelTagging() {
      this.taggingError = '';
      try {
        await CancelImageAITagging();
      } catch (err) {
        this.taggingError = `取消图片打标任务失败：${String(err?.message || err)}`;
      }
      await this.loadTaggingStatus();
    }
  }
};
</script>

<style scoped>
.image-ai-tasks { display: block; }
.image-task-status {
  display: grid;
  gap: 6px;
  margin-bottom: var(--space-4);
  padding: var(--space-3);
  border: 1px solid var(--accent-border);
  border-radius: var(--radius);
  background: var(--accent-soft);
}
.image-task-status--error { border-color: var(--danger-border); background: var(--danger-soft); }
.image-task-status span { color: var(--text-secondary); font-size: var(--fs-caption); }
.image-task-actions { display: flex; flex-wrap: wrap; gap: var(--space-2); }
.image-task-status span.image-task-waiting-idle { color: var(--warning-text); }
</style>
