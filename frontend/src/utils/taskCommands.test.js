import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => new Proxy({}, {
  get(target, prop) {
    if (typeof prop === 'symbol' || prop === 'then') return undefined;
    if (!target[prop]) target[prop] = vi.fn(() => Promise.resolve(null));
    return target[prop];
  }
}));
vi.mock('../../wailsjs/go/app/App', () => api);

import { buildTaskCommands, taskActionRunner, taskBindingActions } from './taskCommands.js';

// 后端任务中心的适配表（app_tasks.go 的 taskCenterAdapters）：每个 key 的适配函数里写了 canStart /
// canCancel 的，后端就可能给出 start / cancel 动作。vitest 的根是 frontend/，后端源码在上一级。
function backendAdapterCapabilities() {
  const registry = readFileSync(resolve(process.cwd(), '../services/background_task_registry.go'), 'utf8');
  const keyOf = Object.fromEntries(
    [...registry.matchAll(/(BackgroundTask\w+)\s+BackgroundTaskKey\s*=\s*"([^"]+)"/g)].map(match => [match[1], match[2]])
  );
  const appDir = resolve(process.cwd(), '../internal/app');
  const tasks = readFileSync(resolve(appDir, 'app_tasks.go'), 'utf8');
  const table = /var taskCenterAdapters = map\[services\.BackgroundTaskKey\]taskCenterAdapter\{([\s\S]*?)\n\}/.exec(tasks);
  if (!table) throw new Error('app_tasks.go 里找不到 taskCenterAdapters');
  const appSources = readdirSync(appDir)
    .filter(name => /^app.*\.go$/.test(name) && !name.endsWith('_test.go'))
    .map(name => readFileSync(resolve(appDir, name), 'utf8'));
  return [...table[1].matchAll(/services\.(BackgroundTask\w+):\s*\(\*App\)\.(\w+),/g)].map(([, constName, fn]) => {
    // 适配函数多数在 app_tasks.go，数据维护等在各自的 app_*.go 里：在所有 App 层源码里找。
    const source = appSources.find(text => text.includes(`func (a *App) ${fn}(`));
    if (!source) throw new Error(`App 层源码里找不到适配函数 ${fn}`);
    const start = source.indexOf(`func (a *App) ${fn}(`);
    const end = source.indexOf('\nfunc ', start + 1);
    // 只看代码，不看注释：注释里提到字段名不代表会给出动作。
    const body = source.slice(start, end < 0 ? undefined : end)
      .split('\n').filter(line => !line.trim().startsWith('//')).join('\n');
    return { key: keyOf[constName], canStart: /\bcanStart:/.test(body), canCancel: /\bcanCancel:/.test(body) };
  });
}

beforeEach(() => {
  vi.clearAllMocks();
});

describe('任务中心动作与绑定对齐（APP-03）', () => {
  it('APP-03 后端适配表覆盖 19 个 key；给出 start / cancel 的 key，前端都有对应的零参绑定', () => {
    const capabilities = backendAdapterCapabilities();
    expect(capabilities).toHaveLength(19);
    const missing = [];
    for (const { key, canStart, canCancel } of capabilities) {
      expect(key, '适配表里的常量应当能在登记表里找到取值').toBeTruthy();
      if (canStart && !taskActionRunner(key, 'start')) missing.push(`${key}:start`);
      if (canCancel && !taskActionRunner(key, 'cancel')) missing.push(`${key}:cancel`);
    }
    expect(missing).toEqual([]);
  });

  it('APP-03 前端绑定只登记零参的启动与取消，run_now 统一走 RunGatedTaskNow(key)', async () => {
    for (const actions of Object.values(taskBindingActions())) {
      for (const action of actions) expect(['start', 'cancel']).toContain(action);
    }
    await taskActionRunner('phash', 'run_now')();
    expect(api.RunGatedTaskNow).toHaveBeenCalledWith('phash');
  });

  it('合并后的 local_metadata、cleanup 与 data_care 取消可同时收口子任务', async () => {
    await taskActionRunner('local_metadata', 'start')();
    expect(api.StartLocalMetadataBackfill).toHaveBeenCalledTimes(1);
    await taskActionRunner('local_metadata', 'cancel')();
    expect(api.CancelLocalMetadataBackfill).toHaveBeenCalledTimes(1);
    expect(api.CancelLocalMetadataExport).toHaveBeenCalledTimes(1);

    await taskActionRunner('cleanup', 'start')();
    expect(api.StartCleanupAnalysisFromSettings).toHaveBeenCalledTimes(1);
    await taskActionRunner('cleanup', 'cancel')();
    expect(api.CancelCleanupAnalysis).toHaveBeenCalledTimes(1);
    expect(api.CancelImageCleanupAnalysis).toHaveBeenCalledTimes(1);

    expect(taskActionRunner('data_care', 'start')).toBeNull();
    await taskActionRunner('data_care', 'cancel')();
    expect(api.CancelLostMediaTask).toHaveBeenCalledTimes(1);
    expect(api.CancelAutomationRuleRun).toHaveBeenCalledTimes(1);
    expect(api.CancelDataHealthCheck).toHaveBeenCalledTimes(1);

    await taskActionRunner('content_analysis', 'start')();
    expect(api.TriggerAITagging).toHaveBeenCalledTimes(1);
    api.CancelAllContentAnalyses.mockResolvedValueOnce({ status: 'ok', data: { changed: true }, error: null });
    await taskActionRunner('content_analysis', 'cancel')();
    expect(api.CancelAllContentAnalyses).toHaveBeenCalledTimes(1);
  });

  it('命令面板空闲态不再重复列出 task:backup（全局已有 action:backup-now），但运行中照常显示且任务中心可启动', () => {
    expect(taskActionRunner('backup', 'start')).toBeTypeOf('function');
    const idleIDs = buildTaskCommands({ running: [], waiting: [] }).map(item => item.id);
    expect(idleIDs).not.toContain('task:backup');
    expect(idleIDs).toContain('task:local_metadata');

    const running = buildTaskCommands({ running: ['backup'], waiting: [] }).find(item => item.id === 'task:backup');
    expect(running?.label).toBe('数据库备份 · 运行中');
  });

  it('没有绑定的动作返回 null，调用方据此不渲染按钮', () => {
    expect(taskActionRunner('enhancement', 'start')).toBeNull();
    expect(taskActionRunner('video_edit', 'cancel')).toBeNull();
    expect(taskActionRunner('phash', 'retry_failed')).toBeNull();
  });

  it('立即运行撞上「任务已被放行」不算失败', async () => {
    api.RunGatedTaskNow.mockRejectedValueOnce(new Error('idle_gate_task_not_waiting: 该后台任务当前没有在等待空闲'));
    await expect(taskActionRunner('phash', 'run_now')()).resolves.toBeUndefined();
  });
});

describe('命令面板任务组的任务名（APP-03）', () => {
  it('APP-03 运行中但前端还没有标签的 key 显示中文兜底说法，不显示原始 key', () => {
    const commands = buildTaskCommands({ running: ['brand_new_task'], waiting: [] });
    const command = commands.find(item => item.id === 'task:brand_new_task');
    expect(command.label).toBe('其他后台任务 · 运行中');
    expect(command.label).not.toContain('brand_new_task');
  });

  it('运行中的合并键显示对应中文名与取消能力', () => {
    const commands = buildTaskCommands({ running: ['data_care', 'scene_index'], waiting: [] });
    const labels = Object.fromEntries(commands.map(item => [item.id, item.label]));
    expect(labels['task:data_care']).toBe('数据维护 · 运行中 · 取消');
    expect(labels['task:scene_index']).toBe('场景画面索引 · 运行中 · 取消');
  });
});
