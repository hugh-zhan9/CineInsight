// 命令面板任务组的命令构造（D-029 任务组），以及任务中心（D-PC18）按 key 执行动作时用的绑定表。
// 状态只有两个来源：登记表快照（GetBackgroundTasks / 事件 background-tasks，运行中的任务 key）与
// 空闲门总览（GetIdleSchedulerStatus / 事件 idle-scheduler-state，等待空闲的任务清单）。
//
// 放在这里而不是面板里：面板只渲染注册表，任务与绑定的对应关系是业务知识。

import {
  CancelAutomationRuleRun, CancelCleanupConsolidation, CancelCleanupAnalysis, CancelDataHealthCheck, CancelFaceAnalysis, CancelImageAITagging,
  CancelImageCleanupAnalysis, CancelImageJXLBatch, CancelImagePerceptualHashBackfill,
  CancelLocalMetadataBackfill, CancelLocalMetadataExport, CancelLostMediaTask,
  CancelPerceptualHashBackfill, CancelPlaybackProxyTask, CancelSceneIndex, CancelSemanticIndex, CancelSubtitle, CancelTechnicalBackfill,
  CreateDatabaseBackup, RunGatedTaskNow, StartCleanupAnalysisFromSettings,
  StartImageAITagging, StartImagePerceptualHashBackfill,
  StartLocalMetadataBackfill, StartPerceptualHashBackfill, StartTechnicalBackfill, TriggerAITagging
} from '../../wailsjs/go/app/App';
import { videoAnalysisAPI } from './videoAnalysisAPI.js';
import { backgroundTaskLabel, BACKGROUND_TASK_LABELS, idleWaitReasonLabel, isIdleGateNotWaitingError } from './idleScheduling.js';

// 合并任务键（local_metadata / cleanup / data_care）下可能有子任务独立运行：
// 并发通知各子取消函数，只要任一成功即视作取消成功；全部失败才抛出首条错误。
async function cancelAny(...runners) {
  const settled = await Promise.allSettled(runners.map(run => run()));
  if (settled.some(item => item.status === 'fulfilled')) return;
  const rejected = settled.find(item => item.status === 'rejected');
  if (rejected) throw rejected.reason;
}

// 各任务的显式启动 / 取消绑定。只收零参绑定：超分要选文件与倍率、字幕要选视频、
// 语义索引要选构建范围，命令面板与任务中心不替用户编造这些参数，
// 这类任务因此只在运行中或等待空闲时出现在任务组里。
//
// 与后端任务中心适配表（app_tasks.go 的 canStart / canCancel）逐项对齐：后端只在对应的零参
// 绑定确实存在时才给出 start / cancel，这里必须有同一个绑定，taskCommands.test.js 读后端源码守住。
// 清理分析的零参启动用「按设置里的阈值」那个绑定（StartCleanupAnalysisFromSettings），
// 与扫描后自动分析同一口径（D-PC36）。
//
// 每个绑定都包一层箭头函数：模块初始化时不去读绑定本身，测试里只需要模拟真正
// 被调用到的那几个方法。
const TASK_BINDINGS = {
  subtitle: { cancel: () => CancelSubtitle() },
  phash: { start: () => StartPerceptualHashBackfill(), cancel: () => CancelPerceptualHashBackfill() },
  technical: { start: () => StartTechnicalBackfill(), cancel: () => CancelTechnicalBackfill() },
  local_metadata: {
    start: () => StartLocalMetadataBackfill(),
    cancel: () => cancelAny(() => CancelLocalMetadataBackfill(), () => CancelLocalMetadataExport())
  },
  semantic: { cancel: () => CancelSemanticIndex() },
  // 人脸分析的启动要选范围（视频/图片/全部），按 D-029 的口径不进面板；
  // 但它在跑的时候得能取消，与字幕、语义索引同处理。
  face: { cancel: () => CancelFaceAnalysis() },
  // 播放代理的启动一律要选对象（单个视频 / 选中 / 当前筛选），按 D-029 的口径
  // 不进面板；跑起来之后要能取消，与字幕、语义索引、人脸同处理。
  proxy: { cancel: () => CancelPlaybackProxyTask() },
  // 视频内容分析收口了全片内容分析、AI 章节生成与视频打标；启动仅显式唤醒一轮视频 AI 打标，不静默触发全片分析或章节生成。
  content_analysis: {
    start: () => TriggerAITagging(),
    cancel: () => videoAnalysisAPI.cancelAll()
  },
  image_ai_tagging: { start: () => StartImageAITagging(), cancel: () => CancelImageAITagging() },
  image_phash: { start: () => StartImagePerceptualHashBackfill(), cancel: () => CancelImagePerceptualHashBackfill() },
  cleanup: {
    start: () => StartCleanupAnalysisFromSettings(),
    cancel: () => cancelAny(() => CancelCleanupAnalysis(), () => CancelImageCleanupAnalysis())
  },
  cleanup_consolidation: { cancel: () => CancelCleanupConsolidation() },
  backup: { start: () => CreateDatabaseBackup() },
  // 场景画面索引的启动要选范围（全部 / 当前筛选），只在场景检索页发起；在跑时可取消。
  scene_index: { cancel: () => CancelSceneIndex() },
  // 数据维护整合（失联、批量编辑、自动规则、数据体检）：在跑时统一取消可取消子项。
  data_care: {
    cancel: () => cancelAny(() => CancelLostMediaTask(), () => CancelAutomationRuleRun(), () => CancelDataHealthCheck())
  },
  // JPG 无损转 JXL 批量任务从图片管理菜单或批量选择发起，运行中可在任务中心取消。
  image_jxl: { cancel: () => CancelImageJXLBatch() }
};

// 命令面板全局动作里已有 `action:backup-now`（「立即备份数据库」），
// 空闲态不再重复注册 `task:backup`（「数据库备份 · 启动」）；运行中仍照常显示。
const COMMAND_PALETTE_SKIP_IDLE_START = new Set(['backup']);

// 「立即运行」恰好落在任务刚被放行之后会收到 idle_gate_task_not_waiting，
// 那不是失败，只是没什么可放行的了（与设置页、图片任务面板同口径）。
async function runGatedTaskNow(taskKey) {
  try {
    await RunGatedTaskNow(taskKey);
  } catch (err) {
    if (!isIdleGateNotWaitingError(err)) throw err;
  }
}

// taskActionRunner 返回任务中心一项动作（start / cancel / run_now）的执行函数；
// 没有对应绑定时返回 null，调用方据此不渲染按钮。
export function taskActionRunner(taskKey, action) {
  const key = String(taskKey || '');
  if (action === 'run_now') return () => runGatedTaskNow(key);
  const binding = TASK_BINDINGS[key]?.[action];
  return typeof binding === 'function' ? binding : null;
}

// 只读的绑定清单，供守卫测试比对后端适配表：{ key: ['start', 'cancel'] }。
export function taskBindingActions() {
  return Object.fromEntries(Object.entries(TASK_BINDINGS).map(([key, bindings]) => [key, Object.keys(bindings)]));
}

// running：登记表里正在跑的 task key 数组。waiting：空闲门 status.waiting 数组。
// onSettled：每条命令执行完（成功或失败）后调用，用来重新拉一次两项状态。
export function buildTaskCommands({ running = [], waiting = [], onSettled = null } = {}) {
  const runningKeys = new Set((running || []).map(key => String(key)));
  const waitingReasons = new Map();
  for (const item of waiting || []) {
    if (item?.task_key) waitingReasons.set(String(item.task_key), item.reason);
  }

  const settle = result => {
    if (typeof onSettled !== 'function') return result;
    return Promise.resolve(result).finally(onSettled);
  };

  const keys = [];
  for (const key of Object.keys(BACKGROUND_TASK_LABELS)) {
    const canOfferIdleStart = Boolean(TASK_BINDINGS[key]?.start) && !COMMAND_PALETTE_SKIP_IDLE_START.has(key);
    if (runningKeys.has(key) || waitingReasons.has(key) || canOfferIdleStart) keys.push(key);
  }
  // 运行中与等待空闲的任务可能不在标签表里（后端加了新 key 而前端还没同步文案），
  // 它们仍要出现在面板里，名字用中文兜底说法（不显示原始 key，D-PC18）。
  for (const key of [...runningKeys, ...waitingReasons.keys()]) {
    if (!keys.includes(key)) keys.push(key);
  }

  return keys.map(key => {
    const name = backgroundTaskLabel(key);
    const bindings = TASK_BINDINGS[key] || {};
    const keywords = [key, '任务', 'task'];

    if (runningKeys.has(key)) {
      const cancel = bindings.cancel;
      return {
        id: `task:${key}`,
        group: 'task',
        label: cancel ? `${name} · 运行中 · 取消` : `${name} · 运行中`,
        keywords: cancel ? [...keywords, '取消', 'cancel'] : keywords,
        enabled: () => !!cancel,
        run: () => settle(cancel ? cancel() : undefined)
      };
    }

    if (waitingReasons.has(key)) {
      return {
        id: `task:${key}`,
        group: 'task',
        label: `${name} · 等待空闲（${idleWaitReasonLabel(waitingReasons.get(key))}） · 立即运行`,
        keywords: [...keywords, '等待空闲', '立即运行', 'idle'],
        run: () => settle(runGatedTaskNow(key))
      };
    }

    return {
      id: `task:${key}`,
      group: 'task',
      label: `${name} · 启动`,
      keywords: [...keywords, '启动', 'start'],
      run: () => settle(bindings.start())
    };
  });
}
