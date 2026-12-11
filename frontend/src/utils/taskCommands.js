// 命令面板任务组的命令构造（D-029 任务组），以及任务中心（D-PC18）按 key 执行动作时用的绑定表。
// 状态只有两个来源：登记表快照（GetBackgroundTasks / 事件 background-tasks，运行中的任务 key）与
// 空闲门总览（GetIdleSchedulerStatus / 事件 idle-scheduler-state，等待空闲的任务清单）。
//
// 放在这里而不是面板里：面板只渲染注册表，任务与绑定的对应关系是业务知识。

import {
  CancelAIReviewApproval, CancelAutomationRuleRun, CancelCleanupConsolidation, CancelCleanupAnalysis, CancelCollectionSuggestionAnalysis, CancelDataHealthCheck, CancelFaceAnalysis, CancelImageAITagging,
  CancelImageCleanupAnalysis, CancelImageEXIFBackfill, CancelImageJXLBatch, CancelImagePerceptualHashBackfill,
  CancelImageSemanticIndex, CancelLocalMetadataBackfill, CancelLocalMetadataExport, CancelLostMediaTask, CancelMovieChartRefresh,
  CancelCropDetection, StartCropDetection,
  CancelFrameHashBackfill, CancelPerceptualHashBackfill, CancelPlaybackProxyTask, CancelSceneIndex, CancelSemanticIndex, CancelSubtitle, CancelTechnicalBackfill,
  CreateDatabaseBackup, RunGatedTaskNow, StartCleanupAnalysisFromSettings, StartCollectionSuggestionAnalysis,
  StartImageAITagging, StartImageCleanupAnalysis, StartImageEXIFBackfill,
  StartImagePerceptualHashBackfill, StartImageSemanticIndex,
  StartFrameHashBackfill, StartLocalMetadataBackfill, StartPerceptualHashBackfill, StartTechnicalBackfill, TriggerAITagging
} from '../../wailsjs/go/app/App';
import {chapterAPI} from './chapters.js';
import { backgroundTaskLabel, BACKGROUND_TASK_LABELS, idleWaitReasonLabel, isIdleGateNotWaitingError } from './idleScheduling.js';

// 各任务的显式启动 / 取消绑定。只收零参绑定：超分要选文件与倍率、字幕要选视频、
// 语义索引要选构建范围，命令面板与任务中心不替用户编造这些参数，
// 这类任务因此只在运行中或等待空闲时出现在任务组里。
//
// 与后端任务中心适配表（app_tasks.go 的 canStart / canCancel）逐项对齐：后端只在对应的零参
// 绑定确实存在时才给出 start / cancel，这里必须有同一个绑定，taskCommands.test.js 读后端源码守住。
// 清理分析的零参启动用「按设置里的阈值」那个绑定（StartCleanupAnalysisFromSettings），
// 与扫描后自动分析同一口径（D-PC36）。
//
// local_metadata 是本地资料补全；NFO 写出 D-P3-05 起单独登记为 local_metadata_export：
// 写出要选筛选范围，仍只从片库页的管理菜单发起，这里只给它「取消」。
//
// 每个绑定都包一层箭头函数：模块初始化时不去读绑定本身，测试里只需要模拟真正
// 被调用到的那几个方法。
const TASK_BINDINGS = {
  subtitle: { cancel: () => CancelSubtitle() },
  phash: { start: () => StartPerceptualHashBackfill(), cancel: () => CancelPerceptualHashBackfill() },
  crop_detection: { start: () => StartCropDetection(), cancel: () => CancelCropDetection() },
  frame_hash: { start: () => StartFrameHashBackfill(), cancel: () => CancelFrameHashBackfill() },
  technical: { start: () => StartTechnicalBackfill(), cancel: () => CancelTechnicalBackfill() },
  local_metadata: { start: () => StartLocalMetadataBackfill(), cancel: () => CancelLocalMetadataBackfill() },
  local_metadata_export: { cancel: () => CancelLocalMetadataExport() },
  semantic: { cancel: () => CancelSemanticIndex() },
  // 人脸分析的启动要选范围（视频/图片/全部），按 D-029 的口径不进面板；
  // 但它在跑的时候得能取消，与字幕、语义索引同处理。
  face: { cancel: () => CancelFaceAnalysis() },
  // 播放代理的启动一律要选对象（单个视频 / 选中 / 当前筛选），按 D-029 的口径
  // 不进面板；跑起来之后要能取消，与字幕、语义索引、人脸同处理。
  proxy: { cancel: () => CancelPlaybackProxyTask() },
  image_semantic: { start: () => StartImageSemanticIndex(), cancel: () => CancelImageSemanticIndex() },
  ai_tagging: { start: () => TriggerAITagging() },
  ai_review: { cancel: () => CancelAIReviewApproval('video', '') },
  image_ai_review: { cancel: () => CancelAIReviewApproval('image', '') },
  image_ai_tagging: { start: () => StartImageAITagging(), cancel: () => CancelImageAITagging() },
  exif: { start: () => StartImageEXIFBackfill(), cancel: () => CancelImageEXIFBackfill() },
  image_phash: { start: () => StartImagePerceptualHashBackfill(), cancel: () => CancelImagePerceptualHashBackfill() },
  cleanup: { start: () => StartCleanupAnalysisFromSettings(), cancel: () => CancelCleanupAnalysis() },
  cleanup_consolidation: { cancel: () => CancelCleanupConsolidation() },
  image_cleanup: { start: () => StartImageCleanupAnalysis(), cancel: () => CancelImageCleanupAnalysis() },
  collection_suggest: { start: () => StartCollectionSuggestionAnalysis(), cancel: () => CancelCollectionSuggestionAnalysis() },
  backup: { start: () => CreateDatabaseBackup() },
  movie_chart: { cancel: () => CancelMovieChartRefresh() },
  // 场景画面索引的启动要选范围（全部 / 当前筛选），只在场景检索页发起；在跑时可取消。
  chapter_summary:{cancel:()=>chapterAPI.cancelAll()},
  scene_index: { cancel: () => CancelSceneIndex() },
  // 规则「对现有内容运行」要选规则，只在数据维护页发起；在跑时可取消。
  automation_rules: { cancel: () => CancelAutomationRuleRun() },
  // 数据体检只在数据维护页「体检」页签发起；在跑时（体检或修复）可取消。
  data_health: { cancel: () => CancelDataHealthCheck() },
  // 失联的找回 / 清除 / 孤儿回收只在数据维护页「失联」页签发起；在跑时可取消（已提交的条目保留）。
  lost_media: { cancel: () => CancelLostMediaTask() },
  // JPG 无损转 JXL 批量任务从图片管理菜单或批量选择发起，运行中可在任务中心取消。
  image_jxl: { cancel: () => CancelImageJXLBatch() }
};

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
    if (runningKeys.has(key) || waitingReasons.has(key) || TASK_BINDINGS[key]?.start) keys.push(key);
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
