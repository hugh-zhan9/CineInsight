vi.mock('../utils/btAPI.js', () => ({ btAPI: { GetBTConnection: async () => ({ enabled: false, credential_status: 'unconfigured' }), ListBTIndexers: async () => [], ListBTTasks: async () => ({ tasks: [], next_cursor: '' }) }, btConnectionError: () => '连接失败' }));
vi.mock('../utils/videoAnalysisAPI.js', () => ({ videoAnalysisAPI: { testCapabilityConnection: vi.fn() } }));
import { flushPromises, mount } from '@vue/test-utils';

// 应用内确认框取代了失效的 window.confirm：默认答"确定"，需要"取消"的用例单独覆盖。
const feedback = vi.hoisted(() => ({
  confirmAction: vi.fn(() => Promise.resolve(true)),
  notify: vi.fn(),
  notifyError: vi.fn(),
  notifySuccess: vi.fn()
}));
vi.mock('../utils/feedback.js', async (importOriginal) => ({
  ...(await importOriginal()),
  ...feedback
}));
import { beforeEach, describe, expect, it, vi } from 'vitest';

const api = vi.hoisted(() => Object.fromEntries([
  'GetDatabaseBackendStatus', 'PreflightDatabaseSwitch', 'StartDatabaseSwitch',
  'UpdateSettings', 'SelectDirectory', 'GetAllDirectories', 'AddDirectory', 'DeleteDirectory',
  // P-034：扫描目录分区改用 UpdateDirectoryWithMode（重映射 / 替换二选一）。
  'UpdateDirectoryWithMode',
  'GetShortFeedServerStatus', 'GetAITagLibrary', 'SaveAITagLibrary', 'ClearAITagLibrary', 'TriggerAITagging',
  'GetEnhancementCapability', 'GetEnhancementModelStatus', 'StartEnhancementModelDownload', 'CancelEnhancementModelDownload',
  'GetLibraryWatcherStatus', 'RetryLibraryWatcherRoot', 'GetBackupStatus', 'ListDatabaseBackups',
  'CreateDatabaseBackup', 'RestoreDatabaseBackup', 'GetSemanticIndexStatus', 'StartSemanticIndex', 'CancelSemanticIndex',
  'GetAllImageDirectories', 'AddImageDirectory', 'UpdateImageDirectory', 'DeleteImageDirectory',
  'GetImageAITaggingStatus', 'StartImageAITagging', 'CancelImageAITagging',
  'ListGlossaryEntries', 'UpsertGlossaryEntry', 'DeleteGlossaryEntry',
  'GetBrowserBridgeStatus', 'RegenerateBrowserBridgeToken', 'SelectBrowserDownloadDirectory',
  'CancelBrowserDownloadTask',
  // P-033 新接入的绑定：分区挂载时会调，缺了会在 mock 上抛「没有这个导出」。
  'GetDatabaseSwitchStatus', 'SwitchBackendConfigOnly', 'ClearMigrationTarget', 'RelaunchApp', 'RevealBackupDirectory',
  'GetShortFeedAccessStatus', 'GetShortFeedQRCode', 'SetShortFeedEnabled', 'SetShortFeedPIN', 'ClearShortFeedPIN',
  'UnlockShortFeedLogin', 'GetJellyfinStatus', 'GetJellyfinDiagnostics', 'ConfigureJellyfin', 'GetIINASyncStatus',
  'GetSubtitleEngineStatuses', 'PrepareSubtitleEngine', 'PrepareAppleSubtitleLanguage', 'CancelSubtitleEnginePreparation', 'ValidateScanDirectory',
  'GetIdleSchedulerStatus', 'RunGatedTaskNow', 'GetPlaybackProxyUsage', 'GetPlaybackProxyStatus'
].map(name => [name, vi.fn()])));

vi.mock('../../wailsjs/go/app/App', () => api);

import SettingsPage, { buildSettingsPayload, normalizeQualityTier, normalizeSettingsForm } from './SettingsPage.vue';
import { SETTINGS_CATEGORIES, SETTINGS_SECTIONS } from '../utils/settingsSections.js';
import { commandList } from '../utils/commandRegistry.js';

// P-002 把设置分区拆成 components/settings/** 的子组件；分区自己持有的状态与方法
// 通过 findComponent 深入取用，断言本身不变。
const sectionVm = (wrapper, name) => wrapper.findComponent({ name }).vm;

const baseSettings = () => ({
  video_extensions: '.mp4',
  play_weight: 2,
  random_half_life_days: 90,
  auto_scan_on_startup: false,
  library_watch_enabled: true,
  local_metadata_enabled: true,
  ai_quality_enabled: true,
  short_feed_max_duration_minutes: 5,
	short_feed_feedback_sync_enabled: true,
  theme: 'system',
  subtitle_translation_provider: 'deepl',
  subtitle_whisperx_model: 'medium',
  subtitle_whisperx_batch_size: 8,
  semantic_embedding_model: 'text-embedding-test',
  backup_directory: '',
  backup_retention_count: 7,
  backup_interval_hours: 24
});

async function mountPage(status = {
  running: true,
  roots: [{ directory_id: 7, state: 'watching', message: '实时同步中', watch_count: 3 }]
}, imageTasks = {}, options = {}) {
  api.GetShortFeedServerStatus.mockResolvedValue({ running: false });
  if (imageTasks.aiTagLibraryError) {
	api.GetAITagLibrary.mockRejectedValue(imageTasks.aiTagLibraryError);
  } else {
	api.GetAITagLibrary.mockResolvedValue(imageTasks.aiTags || []);
  }
  api.GetLibraryWatcherStatus.mockResolvedValue(status);
  api.SaveAITagLibrary.mockResolvedValue([]);
  api.ClearAITagLibrary.mockResolvedValue([]);
  api.UpdateSettings.mockResolvedValue();
  api.TriggerAITagging.mockResolvedValue(false);
  api.GetBackupStatus.mockResolvedValue({
    available: true,
    backup_available: true,
    restore_available: true,
    backup_directory: '/data/backups',
    retention_count: 7,
    interval_hours: 24
  });
  api.ListDatabaseBackups.mockResolvedValue([]);
  api.GetDatabaseSwitchStatus.mockResolvedValue({ running: false, completed: false, failed: false });
  api.GetShortFeedAccessStatus.mockResolvedValue({ enabled: true, pin_set: true, listening: false, url: '', login_locked: false });
  api.GetShortFeedQRCode.mockResolvedValue('');
  api.GetJellyfinStatus.mockResolvedValue({ enabled: false, running: false, port: 8096, username: '', password_set: false, lan_urls: [] });
  api.GetJellyfinDiagnostics.mockResolvedValue({ enabled: false, listening: false, last_client: '', last_failure: null });
  api.GetIINASyncStatus.mockResolvedValue({ enabled: false, watching_dir: '', last_error: '' });
  api.GetSubtitleEngineStatuses.mockResolvedValue([]);
  api.CreateDatabaseBackup.mockResolvedValue({ name: 'cineinsight-now.dump', size: 100, created_at: '2026-08-04T12:00:00Z' });
  api.RestoreDatabaseBackup.mockResolvedValue();
  api.GetSemanticIndexStatus.mockResolvedValue({ available: true, running: false, completed: false, processed: 0, total: 0 });
  api.GetAllImageDirectories.mockResolvedValue([{ id: 3, alias: '相册', path: '/media/photos' }]);
  api.AddImageDirectory.mockResolvedValue({ id: 4, alias: '', path: '/media/raw' });
  api.UpdateImageDirectory.mockResolvedValue();
  api.DeleteImageDirectory.mockResolvedValue();
  api.GetImageAITaggingStatus.mockResolvedValue(
    imageTasks.description || { running: false, completed: false, total: 0, processed: 0, failures: [] }
  );
  api.StartImageAITagging.mockResolvedValue({ running: true, total: 5, processed: 0, failures: [] });
  api.CancelImageAITagging.mockResolvedValue();
  const wrapper = mount(SettingsPage, {
    ...(options.attachTo ? { attachTo: options.attachTo } : {}),
    props: {
      settings: baseSettings(),
      directories: [{ id: 7, alias: '电影', path: '/media/movies' }],
      navigationRequest: options.navigationRequest
    }
  });
  await flushPromises();
  if (!options.lazy) {
    // Older feature tests exercise controls across the whole settings surface.
    for (const category of SETTINGS_CATEGORIES) await wrapper.vm.selectCategory(category.key);
    await wrapper.vm.selectCategory('general');
    await flushPromises();
  }
  return wrapper;
}

beforeEach(() => {
  vi.clearAllMocks();
  delete window.runtime;
});

describe('SettingsPage library watcher', () => {
  it('persists the two log switches independently and defaults missing values to true', () => {
    expect(buildSettingsPayload(normalizeSettingsForm({}))).toEqual(expect.objectContaining({
      log_enabled: true, perf_log_enabled: true
    }));
    expect(buildSettingsPayload(normalizeSettingsForm({ log_enabled: false, perf_log_enabled: true }))).toEqual(expect.objectContaining({
      log_enabled: false, perf_log_enabled: true
    }));
    expect(buildSettingsPayload(normalizeSettingsForm({ log_enabled: true, perf_log_enabled: false }))).toEqual(expect.objectContaining({
      log_enabled: true, perf_log_enabled: false
    }));
    expect(buildSettingsPayload(normalizeSettingsForm({ log_enabled: false }))).toEqual(expect.objectContaining({
      log_enabled: false, perf_log_enabled: true
    }));
  });

  it('shows the Discover batch default and saves the bounded video count', async () => {
    const wrapper = await mountPage(undefined, {}, { lazy: true });
    await wrapper.vm.selectCategory('playback');
    const input = wrapper.get('[data-test="discover-video-count"]');
    expect(input.element.value).toBe('12');
    expect(input.attributes('min')).toBe('1');
    expect(input.attributes('max')).toBe('36');
    await input.setValue(26);
    await wrapper.vm.saveSettings();
    expect(api.UpdateSettings.mock.calls.at(-1)[0].discover_video_count).toBe(26);
    await input.setValue(100);
    await wrapper.vm.saveSettings();
    expect(input.element.value).toBe('36');
    expect(wrapper.emitted('settings-saved').at(-1)[0].discover_video_count).toBe(36);
    expect(buildSettingsPayload(normalizeSettingsForm({ discover_video_count: 100 })).discover_video_count).toBe(36);
    expect(buildSettingsPayload(normalizeSettingsForm({ discover_video_count: 0 })).discover_video_count).toBe(12);
    wrapper.unmount();
  });

  it('saves settings independently of the AI tag library', async () => {
	  const wrapper = await mountPage(undefined, { aiTagLibraryError: 'database unavailable' });

	  expect(wrapper.get('.settings-save-button').attributes('disabled')).toBeUndefined();
	  expect(wrapper.text()).not.toContain('AI 标签库');
	  await wrapper.vm.saveSettings();
	  await flushPromises();

	  expect(api.SaveAITagLibrary).not.toHaveBeenCalled();
	  expect(api.ClearAITagLibrary).not.toHaveBeenCalled();
	  expect(api.UpdateSettings).toHaveBeenCalledTimes(1);
	});

  it('does not clear the AI library when saving unrelated settings', async () => {
	  const wrapper = await mountPage(undefined, {
		aiTags: [{ id: 7, namespace: '行为', name: '动作', color: '#123456', is_active: true }]
	  });
	  await wrapper.get('.settings-save-button').trigger('click');
	  await flushPromises();

	  expect(api.ClearAITagLibrary).not.toHaveBeenCalled();
	  expect(api.SaveAITagLibrary).not.toHaveBeenCalled();
	  expect(api.UpdateSettings).toHaveBeenCalledTimes(1);
	});

	it('starts and explicitly confirms semantic index rebuilds', async () => {
	  const wrapper = await mountPage();
	  api.StartSemanticIndex.mockResolvedValue({ available: true, running: true, processed: 0, total: 3 });
	  const buttons = wrapper.findAll('.semantic-index-controls button');
	  await buttons[0].trigger('click');
	  expect(api.StartSemanticIndex).toHaveBeenCalledWith({ rebuild: false });

	  sectionVm(wrapper, 'AITagSection').semanticIndexStatus = { available: true, running: false };
	  await wrapper.vm.$nextTick();
	  const confirm = vi.spyOn(window, 'confirm').mockReturnValueOnce(true);
	  await wrapper.findAll('.semantic-index-controls button')[1].trigger('click');
	  expect(api.StartSemanticIndex).toHaveBeenLastCalledWith({ rebuild: true });
	  confirm.mockRestore();
	});

	it('opens keyboard shortcut help from settings', async () => {
	  const wrapper = await mountPage();
	  await wrapper.get('[data-test="shortcut-help-button"]').trigger('click');
	  expect(wrapper.text()).toContain('选择下一个视频');
	  expect(wrapper.text()).toContain('输入框、下拉框和弹窗处于焦点时不会触发快捷键');
	  // D-UD-14「快捷键帮助列全」：字幕编辑的重做与查找、图片查看器的翻页与收藏（各自处理器里真实存在的键）。
	  const pairs = selector => wrapper.findAll(`${selector} dt`).map(dt => `${dt.text()} ${dt.element.nextElementSibling.textContent}`);
	  expect(pairs('[data-test="shortcut-help-subtitle"]')).toEqual(expect.arrayContaining(['⌘⇧Z 重做', expect.stringMatching(/^⌘F 查找/)]));
	  expect(pairs('[data-test="shortcut-help-photo-viewer"]')).toEqual(['← / → 上一张 / 下一张', 'F 切换收藏', 'Esc 关闭查看器']);
	});

  it('shows per-root watching state', async () => {
    const wrapper = await mountPage();

    expect(api.GetLibraryWatcherStatus).toHaveBeenCalled();
    expect(wrapper.text()).toContain('实时同步中（含子目录）');
    expect(wrapper.find('[data-test="retry-library-watch-7"]').exists()).toBe(false);
  });

  it('shows failures and retries only the affected root', async () => {
    const wrapper = await mountPage({
      running: true,
      roots: [{ directory_id: 7, state: 'unavailable', message: '扫描目录当前不可用', watch_count: 0 }]
    });
    api.RetryLibraryWatcherRoot.mockResolvedValue({ directory_id: 7, state: 'watching' });

    await wrapper.find('[data-test="retry-library-watch-7"]').trigger('click');
    await flushPromises();

    expect(api.RetryLibraryWatcherRoot).toHaveBeenCalledWith(7);
    expect(api.GetLibraryWatcherStatus).toHaveBeenCalledTimes(2);
  });

  it('persists the global watcher switch', async () => {
    const wrapper = await mountPage();
    await wrapper.find('[data-test="library-watch-toggle"]').setValue(false);
    await wrapper.find('.settings-save-button').trigger('click');
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({ library_watch_enabled: false }));
    expect(wrapper.text()).toContain('实时同步已关闭');
  });

	// P-021 结论：「反馈回流」只控制已删掉的收藏 / 点赞投影，开关入口随之删除（P-033）。
	// 通用保存仍无条件写这一列，所以保存时原值照样带回，不借保存把它改掉。
	it('PLAY-01 设置页不再有反馈回流开关，保存时原值照样带回', async () => {
	  const wrapper = await mountPage();
	  expect(wrapper.find('[data-test="short-feed-feedback-sync-toggle"]').exists()).toBe(false);
	  expect(wrapper.text()).not.toContain('短视频喜欢');
	  await wrapper.find('.settings-save-button').trigger('click');
	  await flushPromises();

	  expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({ short_feed_feedback_sync_enabled: true }));
	});

  it('persists independent local workflow switches', async () => {
    const wrapper = await mountPage();
    await wrapper.find('[data-test="local-metadata-toggle"]').setValue(false);
    await wrapper.find('[data-test="ai-quality-toggle"]').setValue(false);
    await wrapper.find('.settings-save-button').trigger('click');
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({
      local_metadata_enabled: false,
      ai_quality_enabled: false,
      semantic_embedding_model: 'text-embedding-test',
    }));
  });
});

describe('SettingsPage image library', () => {
  it('lists image scan directories independently from video directories', async () => {
    const wrapper = await mountPage();

    expect(api.GetAllImageDirectories).toHaveBeenCalledTimes(1);
    const items = wrapper.findAll('[data-test="image-directory-item"]');
    expect(items).toHaveLength(1);
    expect(items[0].text()).toContain('相册');
    expect(items[0].text()).toContain('/media/photos');
  });

  it('adds an image directory through the dialog', async () => {
    const wrapper = await mountPage();
    api.SelectDirectory.mockResolvedValue('/media/raw');

    await wrapper.get('[data-test="add-image-directory"]').trigger('click');
    // 直接定位图片目录弹窗里那一行，别再靠「页面上最后一个『选择』」这种顺序假设。
    const imageDialogRow = wrapper.findAll('.directory-dialog-row')
      .find(row => row.find('[data-test="image-directory-path"]').exists());
    await imageDialogRow.find('button').trigger('click');
    await flushPromises();
    await wrapper.get('[data-test="image-directory-alias"]').setValue('原片');
    await wrapper.get('[data-test="save-image-directory"]').trigger('click');
    await flushPromises();

    expect(api.AddImageDirectory).toHaveBeenCalledWith('/media/raw', '原片');
    expect(api.AddDirectory).not.toHaveBeenCalled();
    expect(api.GetAllImageDirectories).toHaveBeenCalledTimes(2);
  });

  it('edits and deletes image directories via the image APIs', async () => {
    const wrapper = await mountPage();
    const item = wrapper.get('[data-test="image-directory-item"]');

    await item.findAll('button').find(button => button.text() === '编辑').trigger('click');
    await wrapper.get('[data-test="image-directory-alias"]').setValue('相册2');
    await wrapper.get('[data-test="save-image-directory"]').trigger('click');
    await flushPromises();
    expect(api.UpdateImageDirectory).toHaveBeenCalledWith(3, '/media/photos', '相册2');

    const confirm = vi.spyOn(window, 'confirm').mockReturnValueOnce(true);
    await wrapper.get('[data-test="image-directory-item"]').findAll('button').find(button => button.text() === '删除').trigger('click');
    await flushPromises();
    expect(api.DeleteImageDirectory).toHaveBeenCalledWith(3);
    expect(api.DeleteDirectory).not.toHaveBeenCalled();
    confirm.mockRestore();
  });

  it('persists image_extensions with the full settings payload', async () => {
    const wrapper = await mountPage();

    await wrapper.get('[data-test="image-extensions"]').setValue('.jpg,.png,.heic');
    await wrapper.find('.settings-save-button').trigger('click');
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({
      image_extensions: '.jpg,.png,.heic',
      video_extensions: '.mp4'
    }));
  });

  it('keeps image_extensions empty so the backend default list applies', async () => {
    const wrapper = await mountPage();

    expect(wrapper.get('[data-test="image-extensions"]').element.value).toBe('');
    await wrapper.find('.settings-save-button').trigger('click');
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({ image_extensions: '' }));
  });
});

describe('SettingsPage image AI task panels', () => {
  const watcher = () => ({ running: true, roots: [] });

  it('renders the image AI tagging panel next to the video semantic index panel without retired photo tasks', async () => {
    const wrapper = await mountPage();

    expect(api.GetImageAITaggingStatus).toHaveBeenCalledTimes(1);
    expect(wrapper.get('[data-test="image-ai-tagging-status"]').text()).toContain('图片打标任务未运行');
    expect(wrapper.find('[data-test="image-semantic-index-status"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="image-exif-backfill-status"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="image-phash-backfill-status"]').exists()).toBe(false);
    expect(wrapper.find('.semantic-index-controls').exists()).toBe(true);
  });

  it('starts and cancels the image AI description task', async () => {
    const wrapper = await mountPage();

    expect(wrapper.find('[data-test="image-ai-tagging-cancel"]').exists()).toBe(false);
    await wrapper.get('[data-test="image-ai-tagging-start"]').trigger('click');
    await flushPromises();

    expect(api.StartImageAITagging).toHaveBeenCalledTimes(1);
    expect(wrapper.get('[data-test="image-ai-tagging-status"]').text()).toContain('图片打标进行中');
    expect(wrapper.get('[data-test="image-ai-tagging-status"]').text()).toContain('进度 0/5');
    expect(wrapper.get('[data-test="image-ai-tagging-start"]').attributes('disabled')).toBeDefined();

    api.GetImageAITaggingStatus.mockResolvedValue({ running: false, cancelled: true, total: 5, processed: 2, failures: [] });
    await wrapper.get('[data-test="image-ai-tagging-cancel"]').trigger('click');
    await flushPromises();

    expect(api.CancelImageAITagging).toHaveBeenCalledTimes(1);
    expect(wrapper.get('[data-test="image-ai-tagging-status"]').text()).toContain('图片打标任务已取消');
    wrapper.unmount();
  });

  it('surfaces an unavailable AI configuration when the description task cannot start', async () => {
    const wrapper = await mountPage();
    api.StartImageAITagging.mockRejectedValueOnce('AI 配置不可用: BaseURL 或 Model 为空');

    await wrapper.get('[data-test="image-ai-tagging-start"]').trigger('click');
    await flushPromises();

    const error = wrapper.get('[data-test="image-ai-tagging-error"]');
    expect(error.text()).toContain('AI 配置不可用');
    expect(error.text()).toContain('请先在上方配置 AI 接口');
  });

  it('renders description failures returned by the status snapshot', async () => {
    const wrapper = await mountPage(watcher(), {
      description: {
        running: false,
        completed: true,
        total: 3,
        processed: 3,
        succeeded: 1,
        skipped: 1,
        failed: 1,
        failures: [{ image_id: 9, name: 'raw.nef', code: 'decode_unsupported', error: '无法解码' }]
      }
    });

    expect(wrapper.get('[data-test="image-ai-tagging-status"]').text()).toContain('图片打标任务已完成');
    expect(wrapper.get('[data-test="image-ai-tagging-failures"]').text()).toContain('raw.nef');
    expect(wrapper.get('[data-test="image-ai-tagging-failures"]').text()).toContain('decode_unsupported');
  });

  it('subscribes to image AI tagging events and unbinds them on unmount', async () => {
    const handlers = {};
    const off = { tagging: vi.fn() };
    window.runtime = {
      EventsOn: vi.fn((event, handler) => {
        handlers[event] = handler;
        if (event === 'image-ai-tagging-progress') return off.tagging;
        return () => {};
      })
    };

    const wrapper = await mountPage();

    expect(typeof handlers['image-ai-tagging-progress']).toBe('function');

    handlers['image-ai-tagging-progress']({ running: true, total: 8, processed: 3, succeeded: 3, failures: [] });
    await wrapper.vm.$nextTick();

    expect(wrapper.get('[data-test="image-ai-tagging-status"]').text()).toContain('进度 3/8');

    wrapper.unmount();
    expect(off.tagging).toHaveBeenCalledTimes(1);
  });
});

describe('SettingsPage database backup', () => {
  it('creates a backup and exposes the result', async () => {
    const wrapper = await mountPage();
    const button = wrapper.findAll('button').find(item => item.text() === '立即备份');
    await button.trigger('click');
    await flushPromises();

    expect(api.CreateDatabaseBackup).toHaveBeenCalledTimes(1);
    expect(wrapper.text()).toContain('备份成功：cineinsight-now.dump');
  });

  it('requires selecting a listed backup and a second confirmation before restore', async () => {
    const wrapper = await mountPage();
    api.ListDatabaseBackups.mockResolvedValue([{
      name: 'cineinsight-20260804.dump',
      size: 2048,
      created_at: '2026-08-04T12:00:00Z',
      fingerprint: 'confirmed-hash'
    }]);
    const openButton = wrapper.findAll('button').find(item => item.text() === '从备份恢复');
    await openButton.trigger('click');
    await flushPromises();

    expect(api.RestoreDatabaseBackup).not.toHaveBeenCalled();
    const selectButton = wrapper.findAll('button').find(item => item.text() === '恢复');
    await selectButton.trigger('click');
    expect(api.RestoreDatabaseBackup).not.toHaveBeenCalled();

    const confirmButton = wrapper.findAll('button').find(item => item.text() === '确认恢复');
    await confirmButton.trigger('click');
    await flushPromises();

    expect(api.RestoreDatabaseBackup).toHaveBeenCalledWith({
      name: 'cineinsight-20260804.dump',
      size: 2048,
      fingerprint: 'confirmed-hash'
    });
  });
});

describe('SettingsPage 类别导航', () => {
  // 这条断言必须比对"id 与它下面的标题是否一致"，只查 id 存在是不够的——
  // 最初的实现就是因为 settings-section-heading 的类名以 settings-section 开头
  // 被误匹配，吃掉两个 id 让后面全体错位：点「扫描目录管理」滚到了「字幕翻译」。
  it('每个锚点都落在标题相符的分区上', async () => {
    const wrapper = await mountPage();
    expect(wrapper.findAll('.settings-nav__item')).toHaveLength(7);

    for (const section of SETTINGS_SECTIONS) {
      const element = wrapper.find(`#settings-${section.key}`);
      expect(element.exists()).toBe(true);
      expect(element.element.closest('[data-test^="settings-category-"]').dataset.test).toBe(`settings-category-${section.category}`);
      const heading = element.find('h3');
      expect(heading.exists()).toBe(true);
      expect(heading.text()).toBe(section.label);
    }
    wrapper.unmount();
  });

  it('only loads the active category and retains visited content and drafts', async () => {
    const wrapper = await mountPage(undefined, {}, { lazy: true });
    expect(wrapper.find('#settings-basic').exists()).toBe(true);
    expect(wrapper.find('#settings-database').exists()).toBe(false);
    expect(api.GetBackupStatus).not.toHaveBeenCalled();
    expect(api.GetLibraryWatcherStatus).not.toHaveBeenCalled();
    wrapper.vm.settingsForm.theme = 'dark';
    await wrapper.findAll('.settings-nav__item')[1].trigger('click');
    await flushPromises();
    expect(wrapper.find('#settings-basic').isVisible()).toBe(false);
    expect(wrapper.find('#settings-scan-dirs').isVisible()).toBe(true);
    expect(api.GetLibraryWatcherStatus).toHaveBeenCalledTimes(1);
    expect(api.GetBackupStatus).not.toHaveBeenCalled();
    await wrapper.vm.selectCategory('general');
    expect(wrapper.vm.settingsForm.theme).toBe('dark');
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([true]);
    await wrapper.vm.selectCategory('library');
    expect(api.GetLibraryWatcherStatus).toHaveBeenCalledTimes(1);
    wrapper.unmount();
  });

  it('opens the requested category and tab on cold mount, switches tabs cleanly, and hides global save bar on clean instant tabs', async () => {
    const wrapper = await mountPage(undefined, {}, { lazy: true, attachTo: document.body, navigationRequest: { section: 'backup', token: 1 } });
    expect(wrapper.vm.activeCategory).toBe('data');
    expect(wrapper.vm.activeSectionKey).toBe('backup');
    expect(wrapper.find('#settings-backup').isVisible()).toBe(true);
    expect(wrapper.find('#settings-database').isVisible()).toBe(false);
    expect(wrapper.get('[data-test="settings-actions"]').isVisible()).toBe(true);
    expect(wrapper.find('#settings-basic').exists()).toBe(false);
    expect(api.GetBackupStatus).toHaveBeenCalledTimes(1);

    await wrapper.setProps({ navigationRequest: { section: 'scan-dirs', token: 2 } });
    await flushPromises();
    expect(wrapper.vm.activeCategory).toBe('library');
    expect(wrapper.vm.activeSectionKey).toBe('scan-dirs');
    expect(wrapper.find('#settings-scan-dirs').isVisible()).toBe(true);
    expect(wrapper.find('#settings-image-dirs').isVisible()).toBe(false);
    // 纯即时生效的 Tab 在没有未保存修改时隐藏底部「保存所有设置」栏。
    expect(wrapper.vm.showGlobalSaveBar).toBe(false);
    expect(wrapper.get('[data-test="settings-actions"]').isVisible()).toBe(false);

    // 点击顶部 Tab 切换到「图片扫描目录」，只展示对应单面板。
    await wrapper.get('[data-test="settings-tab-image-dirs"]').trigger('click');
    await flushPromises();
    expect(wrapper.vm.activeSectionKey).toBe('image-dirs');
    expect(wrapper.find('#settings-scan-dirs').isVisible()).toBe(false);
    expect(wrapper.find('#settings-image-dirs').isVisible()).toBe(true);
    expect(wrapper.get('[data-test="settings-tab-image-dirs"]').attributes('aria-selected')).toBe('true');

    // 切到需保存的 Tab 时显示保存栏，修改后切回即时生效 Tab 仍保持显示保存栏且保留草稿。
    await wrapper.get('[data-test="settings-tab-video-formats"]').trigger('click');
    await flushPromises();
    expect(wrapper.find('#settings-video-formats').isVisible()).toBe(true);
    expect(wrapper.find('#settings-image-dirs').isVisible()).toBe(false);
    expect(wrapper.get('[data-test="settings-actions"]').isVisible()).toBe(true);
    wrapper.vm.settingsForm.video_extensions = '.mp4,.mkv';
    await wrapper.get('[data-test="settings-tab-scan-dirs"]').trigger('click');
    await flushPromises();
    expect(wrapper.get('[data-test="settings-actions"]').isVisible()).toBe(true);
    expect(wrapper.vm.settingsForm.video_extensions).toBe('.mp4,.mkv');
    wrapper.unmount();
  });

  it('retains independently saved connection drafts across category switches and global save', async () => {
    const wrapper = await mountPage(undefined, {}, { lazy: true });
    await wrapper.vm.selectCategory('connections');
    await flushPromises();
    await wrapper.get('#jellyfin-port').setValue(19096);
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([true]);
    await wrapper.vm.selectCategory('general');
    await wrapper.vm.saveSettings();
    expect(api.ConfigureJellyfin).not.toHaveBeenCalled();
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([true]);
    await wrapper.vm.selectCategory('connections');
    expect(wrapper.get('#jellyfin-port').element.value).toBe('19096');
    wrapper.unmount();
  });
});

describe('SettingsPage 数据库后端切换', () => {
  it('展示当前后端、库位置与语义检索可用性', async () => {
    api.GetDatabaseBackendStatus.mockResolvedValue({
      backend: 'sqlite', location: '/home/me/.video-master/library.db',
      semantic_available: false, semantic_reason: '语义向量检索需要 PostgreSQL pgvector',
      pending_restart: false
    });
    const wrapper = await mountPage();
    expect(wrapper.find('[data-test="db-backend"]').text()).toBe('SQLite');
    expect(wrapper.text()).toContain('/home/me/.video-master/library.db');
    expect(wrapper.text()).toContain('pgvector');
    // 目标默认选另一个后端——选中当前后端没有意义。
    expect(sectionVm(wrapper, 'DatabaseSection').switchTarget).toBe('postgres');
    wrapper.unmount();
  });

  it('目标库非空时不允许开始迁移', async () => {
    const wrapper = await mountPage();
    api.PreflightDatabaseSwitch.mockResolvedValue({
      target: 'sqlite', reachable: true, empty: false,
      reason_code: 'not_empty', message: '目标库不是空的（videos 有 12 行）'
    });
    await sectionVm(wrapper, 'DatabaseSection').preflightDatabaseSwitch();
    await wrapper.vm.$nextTick();

    expect(wrapper.find('[data-test="db-preflight-result"]').text()).toContain('不是空的');
    expect(wrapper.find('[data-test="db-switch-start"]').attributes('disabled')).toBeDefined();
    wrapper.unmount();
  });

  it('预检通过后才放开迁移按钮', async () => {
    const wrapper = await mountPage();
    expect(wrapper.find('[data-test="db-switch-start"]').attributes('disabled')).toBeDefined();

    api.PreflightDatabaseSwitch.mockResolvedValue({
      target: 'sqlite', reachable: true, empty: true, message: '目标可用，可以开始迁移'
    });
    await sectionVm(wrapper, 'DatabaseSection').preflightDatabaseSwitch();
    await wrapper.vm.$nextTick();
    expect(wrapper.find('[data-test="db-switch-start"]').attributes('disabled')).toBeUndefined();
    wrapper.unmount();
  });

  it('迁移进度按表上报，失败与完成各有明确文案', async () => {
    const wrapper = await mountPage();
    sectionVm(wrapper, 'DatabaseSection').switchStatus = { running: true, message: '正在复制 videos', table_index: 3, table_total: 38 };
    await wrapper.vm.$nextTick();
    expect(sectionVm(wrapper, 'DatabaseSection').switchProgressText).toBe('正在复制 videos（3/38）');

    sectionVm(wrapper, 'DatabaseSection').switchStatus = { running: false, completed: true, message: '迁移完成，重启应用后生效' };
    expect(sectionVm(wrapper, 'DatabaseSection').switchProgressText).toContain('重启');

    sectionVm(wrapper, 'DatabaseSection').switchStatus = { running: false, failed: true, message: '目标库不是空的' };
    expect(sectionVm(wrapper, 'DatabaseSection').switchProgressText).toContain('迁移失败');
    wrapper.unmount();
  });

  it('配置已切换但未重启时给出明确提示', async () => {
    // 只给这一次挂载：pending_restart 会让数据库分区进入「待重启」（I-1），beforeEach 的 clearAllMocks
    // 不清实现，留着它会把后面用例的数据库操作全部停用。
    api.GetDatabaseBackendStatus.mockResolvedValueOnce({
      backend: 'sqlite', location: '/tmp/library.db',
      semantic_available: false, semantic_reason: '', pending_restart: true
    });
    const wrapper = await mountPage();
    const notice = wrapper.find('[data-test="db-pending-restart"]');
    expect(notice.exists()).toBe(true);
    expect(notice.text()).toContain('重启应用后生效');
    wrapper.unmount();
  });
});

describe('手机端浏览地址', () => {
  async function mountWithShortFeed(status) {
    const wrapper = await mountPage();
    api.GetShortFeedServerStatus.mockResolvedValue(status);
    await sectionVm(wrapper, 'MobileSection').loadShortFeedStatus();
    await flushPromises();
    return wrapper;
  }

  it('主位显示手机能连的局域网地址，界面上不出现 127.0.0.1', async () => {
    const wrapper = await mountWithShortFeed({
      running: true,
      url: 'http://127.0.0.1:18088/short/',
      lan_urls: ['http://192.168.162.250:18088/short/']
    });

    expect(wrapper.get('[data-test="short-feed-phone-url"]').text()).toBe('http://192.168.162.250:18088/short/');
    expect(wrapper.find('[data-test="short-feed-local-url"]').exists()).toBe(false);
    // 只看手机端这一节：环回地址不该出现在"手机上输哪个地址"的位置。
    // 别的分区（例如浏览器插件桥接）说明自己只绑 127.0.0.1 是正当的，
    // 断言整页文本会把那种正当说明也一起判错。
    expect(wrapper.findComponent({ name: 'MobileSection' }).text()).not.toContain('127.0.0.1');
  });

  it('多网卡时其余地址作为备用列出', async () => {
    const wrapper = await mountWithShortFeed({
      running: true,
      url: 'http://127.0.0.1:18088/short/',
      lan_urls: ['http://192.168.162.250:18088/short/', 'http://192.168.8.20:18088/short/']
    });

    const alternates = wrapper.findAll('[data-test="short-feed-alt-url"]');
    expect(alternates).toHaveLength(1);
    expect(alternates[0].text()).toContain('http://192.168.8.20:18088/short/');
  });

  it('一个局域网地址都没有时直接说明手机连不上', async () => {
    const wrapper = await mountWithShortFeed({
      running: true,
      url: 'http://127.0.0.1:18088/short/',
      lan_urls: []
    });

    expect(wrapper.get('[data-test="short-feed-no-lan"]').text()).toContain('手机连不上');
    expect(wrapper.find('[data-test="short-feed-phone-url"]').exists()).toBe(false);
  });
});

describe('视频超分：模型按需下载', () => {
  async function mountWithEnhance(capability, modelStatus = { running: false }) {
    const wrapper = await mountPage();
    api.GetEnhancementCapability.mockResolvedValue(capability);
    api.GetEnhancementModelStatus.mockResolvedValue(modelStatus);
    await sectionVm(wrapper, 'EnhanceSection').loadEnhanceStatus();
    await flushPromises();
    return wrapper;
  }

  it('模型没下载时给出下载入口，而不是一句"不可用"', async () => {
    const wrapper = await mountWithEnhance({
      available: false,
      reason_code: 'models_missing',
      models_installable: true,
      message: '超分模型尚未下载（约 52 MB），在设置里下载后即可使用'
    });

    const button = wrapper.get('[data-test="enhance-model-download"]');
    expect(button.text()).toContain('下载模型');

    api.StartEnhancementModelDownload.mockResolvedValue({ running: true, total_bytes: 100, downloaded_bytes: 0 });
    await button.trigger('click');
    await flushPromises();

    expect(api.StartEnhancementModelDownload).toHaveBeenCalledTimes(1);
    expect(wrapper.find('[data-test="enhance-model-progress"]').exists()).toBe(true);
  });

  it('校验失败时按钮变成重新下载', async () => {
    const wrapper = await mountWithEnhance({
      available: false,
      reason_code: 'models_corrupt',
      models_installable: true,
      message: '超分模型校验失败，请重新下载'
    });

    expect(wrapper.get('[data-test="enhance-model-download"]').text()).toContain('重新下载');
  });

  it('MEDIA-11 未就绪时显示面向用户的原因与下一步（hint），而不是排障用的 message', async () => {
    const wrapper = await mountWithEnhance({
      available: false,
      reason_code: 'runtime_unavailable',
      models_installable: false,
      message: '超分运行时未随应用打包（缺少 enhance-runtime 清单）',
      hint: '超分组件没有随应用安装，暂时无法使用'
    });
    const detail = wrapper.get('[data-test="enhance-status-detail"]').text();
    expect(detail).toBe('超分组件没有随应用安装，暂时无法使用');
    expect(detail).not.toContain('enhance-runtime');
  });

  it('平台不支持这类原因不给下载入口', async () => {
    const wrapper = await mountWithEnhance({
      available: false,
      reason_code: 'platform_unsupported',
      models_installable: false,
      message: '视频超分首版只支持 Apple Silicon macOS'
    });

    expect(wrapper.find('[data-test="enhance-model-download"]').exists()).toBe(false);
    expect(wrapper.text()).toContain('只支持 Apple Silicon');
  });

  it('下载中显示进度并可取消', async () => {
    const wrapper = await mountWithEnhance(
      { available: false, reason_code: 'models_missing', models_installable: true, message: '' },
      { running: true, total_bytes: 200, downloaded_bytes: 50, message: '正在下载超分模型…' }
    );

    expect(wrapper.get('[data-test="enhance-model-progress"]').text()).toContain('25%');
    api.CancelEnhancementModelDownload.mockResolvedValue({ running: false, cancelled: true });
    await wrapper.get('[data-test="enhance-model-cancel"]').trigger('click');
    await flushPromises();

    expect(api.CancelEnhancementModelDownload).toHaveBeenCalledTimes(1);
  });
});

describe('扫描后的自动任务', () => {
  it('保留的扫描后自动开关都会随设置一起提交', async () => {
    const wrapper = await mountPage();
    await wrapper.get('[data-test="auto-technical-backfill-toggle"]').setValue(true);
    await wrapper.get('[data-test="auto-perceptual-hash-toggle"]').setValue(true);
    await wrapper.get('[data-test="auto-cleanup-analysis-toggle"]').setValue(true);
    await wrapper.get('[data-test="auto-image-perceptual-hash-toggle"]').setValue(true);

    await wrapper.vm.saveSettings();
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({
      auto_technical_backfill: true,
      auto_perceptual_hash: true,
      auto_cleanup_analysis: true,
      auto_image_perceptual_hash: true
    }));
  });

  it('默认是关的，不会装完就替用户占着机器，已退役字段原值透传不误报脏状态', async () => {
    const wrapper = await mountPage();

    for (const key of ['auto-technical-backfill-toggle', 'auto-perceptual-hash-toggle', 'auto-cleanup-analysis-toggle', 'auto-image-perceptual-hash-toggle']) {
      expect(wrapper.get(`[data-test="${key}"]`).element.checked).toBe(false);
    }
    expect(wrapper.find('[data-test="auto-crop-detection-toggle"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="auto-frame-hash-sequence-toggle"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="auto-image-exif-toggle"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="auto-collection-suggestions-toggle"]').exists()).toBe(false);

    await wrapper.vm.saveSettings();
    await flushPromises();
    const payload = api.UpdateSettings.mock.calls.at(-1)[0];
    for (const retiredKey of ['auto_collection_suggestions', 'auto_frame_hash_sequence', 'auto_crop_detection', 'auto_image_exif_backfill', 'auto_structure_enabled']) {
      expect(Object.prototype.hasOwnProperty.call(payload, retiredKey), retiredKey).toBe(true);
    }
  });
});

describe('后台任务空闲调度（P-003）', () => {
  it('五个 idle_* 字段随设置一起提交，并按合法区间归一化', async () => {
    const wrapper = await mountPage();
    await wrapper.get('[data-test="idle-scheduling-toggle"]').setValue(true);
    await wrapper.get('[data-test="idle-threshold-minutes"]').setValue(999);
    await wrapper.get('[data-test="idle-require-ac-power"]').setValue(true);
    await wrapper.get('[data-test="idle-window-start"]').setValue('22:00');
    await wrapper.get('[data-test="idle-window-end"]').setValue('06:00');

    await wrapper.vm.saveSettings();
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({
      idle_scheduling_enabled: true,
      idle_threshold_minutes: 120,
      idle_require_ac_power: true,
      idle_window_start: '22:00',
      idle_window_end: '06:00'
    }));
  });

  // 载荷里少一个键，后端就会拿 Go 的零值覆盖用户的选择（四个自动开关此前正是
  // 因为后端漏赋值而永远存不下来）。这里把十个键的存在性钉住。
  it('保存载荷同时带上五个自动开关与五个空闲调度字段', async () => {
    const wrapper = await mountPage();
    await wrapper.vm.saveSettings();
    await flushPromises();

    const payload = api.UpdateSettings.mock.calls.at(-1)[0];
    for (const key of [
      'auto_technical_backfill', 'auto_perceptual_hash', 'auto_cleanup_analysis', 'auto_image_exif_backfill',
      'auto_image_perceptual_hash',
      'idle_scheduling_enabled', 'idle_threshold_minutes', 'idle_require_ac_power', 'idle_window_start', 'idle_window_end'
    ]) {
      expect(Object.prototype.hasOwnProperty.call(payload, key)).toBe(true);
    }
    expect(payload).toEqual(expect.objectContaining({
      idle_scheduling_enabled: true,
      idle_threshold_minutes: 5,
      idle_require_ac_power: false,
      idle_window_start: '',
      idle_window_end: ''
    }));
  });
});

describe('系统字幕翻译', () => {
  it('移除外部配置和术语入口，不读取旧术语数据', async () => {
    const wrapper = await mountPage();
    expect(api.ListGlossaryEntries).not.toHaveBeenCalled();
    expect(wrapper.findComponent({ name: 'GlossaryEditor' }).exists()).toBe(false);
    expect(wrapper.get('#settings-subtitle-translate').text()).toContain('苹果系统翻译');
    expect(wrapper.get('#settings-subtitle-translate').find('input[type="password"]').exists()).toBe(false);
  });
});

describe('桌面通知开关（P-004）', () => {
  it('老库读回 undefined 时界面显示成开着', async () => {
    const wrapper = await mountPage();
    expect(wrapper.get('[data-test="desktop-notifications-toggle"]').element.checked).toBe(true);
  });

  it('desktop_notifications_enabled 随设置一起提交', async () => {
    const wrapper = await mountPage();
    await wrapper.get('[data-test="desktop-notifications-toggle"]').setValue(false);

    await wrapper.vm.saveSettings();
    await flushPromises();

    const payload = api.UpdateSettings.mock.calls.at(-1)[0];
    expect(Object.prototype.hasOwnProperty.call(payload, 'desktop_notifications_enabled')).toBe(true);
    expect(payload.desktop_notifications_enabled).toBe(false);
  });
});

describe('命令面板接线', () => {
  it('挂载注册保存设置命令，卸载即注销', async () => {
    const wrapper = await mountPage();
    const saveCommand = () => commandList().find(command => command.id === 'action:settings-save');

    expect(saveCommand()).toBeTruthy();
    expect(saveCommand().enabled()).toBe(true);

    wrapper.unmount();
    expect(saveCommand()).toBeUndefined();
  });

  it('分区清单对外导出，命令面板的分区锚点动作读的是同一份', () => {
    expect(SETTINGS_SECTIONS.length).toBeGreaterThan(0);
    expect(SETTINGS_SECTIONS.every(section => section.key && section.label)).toBe(true);
  });
});

describe('浏览器插件桥接', () => {
  async function mountWithBridge({ status, tasks = [] } = {}) {
    api.GetBrowserBridgeStatus.mockResolvedValue(status || { running: false, enabled: false });
    const wrapper = await mountPage();
    await flushPromises();
    return wrapper;
  }

  // 这条是回归用例：保存设置的载荷是逐字段白名单拼的，漏掉任何一个 browser_ 字段，
  // 后端都会无条件把它写成零值——开关被写回 false、下载目录被清空，而界面上表单
  // 还显示着刚设的值，看起来像保存成功了。桥接因此永远起不来。
  it('保存设置时必须带上桥接三项，否则它们会被静默写成零值', async () => {
    const wrapper = await mountWithBridge();
    const section = sectionVm(wrapper, 'BrowserBridgeSection');
    section.form.browser_bridge_enabled = true;
    section.form.browser_download_directory = '/library/downloads';
    section.form.browser_download_concurrency = 3;

    await wrapper.vm.saveSettings();
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({
      browser_bridge_enabled: true,
      browser_download_directory: '/library/downloads',
      browser_download_concurrency: 3
    }));
    // 令牌有意不走这条路：它只由「生成令牌」按钮写，混进来的话前端某次漏带就会把它抹空
    expect(api.UpdateSettings.mock.calls.at(-1)[0]).not.toHaveProperty('browser_bridge_token');
    wrapper.unmount();
  });

  it('未开启时状态说"未开启"，开启后显示端口', async () => {
    const off = await mountWithBridge();
    expect(off.get('[data-test="bridge-status-text"]').text()).toBe('未开启');
    off.unmount();

    const on = await mountWithBridge({ status: { running: true, enabled: true, port: 18110, url: 'http://127.0.0.1:18110/' } });
    expect(on.get('[data-test="bridge-status-text"]').text()).toContain('18110');
    on.unmount();
  });

  it('开着桥接但没有令牌时，把原因直接显示出来', async () => {
    const wrapper = await mountWithBridge({
      status: { running: false, enabled: true, startup_error: '桥接已开启但还没有令牌，先在设置里生成一个' }
    });
    expect(wrapper.get('[data-test="bridge-status-error"]').text()).toContain('令牌');
    wrapper.unmount();
  });

  it('重新生成令牌会更新表单并说明旧令牌立即失效', async () => {
    api.RegenerateBrowserBridgeToken.mockResolvedValue('new-token-value');
    const wrapper = await mountWithBridge();

    await wrapper.get('[data-test="bridge-regenerate"]').trigger('click');
    await flushPromises();

    expect(api.RegenerateBrowserBridgeToken).toHaveBeenCalled();
    expect(wrapper.get('[data-test="bridge-token"]').element.value).toBe('new-token-value');
    expect(wrapper.get('[data-test="bridge-token-message"]').text()).toContain('旧令牌立即失效');
    wrapper.unmount();
  });

  it('选择目录时用户取消（返回空串）不会清掉已有目录', async () => {
    const wrapper = await mountWithBridge();
    const section = sectionVm(wrapper, 'BrowserBridgeSection');
    section.form.browser_download_directory = '/library/downloads';

    api.SelectBrowserDownloadDirectory.mockResolvedValue('');
    await section.chooseDirectory();
    expect(section.form.browser_download_directory).toBe('/library/downloads');

    api.SelectBrowserDownloadDirectory.mockResolvedValue('/library/new');
    await section.chooseDirectory();
    expect(section.form.browser_download_directory).toBe('/library/new');
    wrapper.unmount();
  });



});

describe('设置页的保存口径（D-PC57 / D-PC58 / D-PC59）', () => {
  it('APP-10 扫描目录排在第 2 位，模板里分区的先后与 SETTINGS_SECTIONS 完全一致', async () => {
    const wrapper = await mountPage();
    expect(SETTINGS_SECTIONS[1].key).toBe('scan-dirs');
    const domOrder = [...wrapper.element.querySelectorAll('.settings-grid-shell [id^="settings-"]')]
      .map(element => element.id.replace('settings-', ''));
    expect(domOrder).toEqual(SETTINGS_SECTIONS.map(section => section.key));
    wrapper.unmount();
  });

  it('APP-14 Jellyfin 是独立分区（不再藏在手机端里），播放代理改名「播放兼容缓存」', async () => {
    const wrapper = await mountPage();
    expect(SETTINGS_SECTIONS.find(section => section.key === 'jellyfin')?.label).toBe('Jellyfin 客户端连接');
    expect(wrapper.findComponent({ name: 'MobileSection' }).find('#settings-jellyfin').exists()).toBe(false);
    expect(wrapper.get('#settings-jellyfin h3').text()).toBe('Jellyfin 客户端连接');
    expect(wrapper.get('#settings-playback-proxy h3').text()).toBe('播放兼容缓存');
    wrapper.unmount();
  });

  it('APP-08 每个分区按 SETTINGS_SECTIONS 的 saveMode 标出「即时生效 / 需保存」', async () => {
    const wrapper = await mountPage();
    for (const section of SETTINGS_SECTIONS) {
      const element = wrapper.get(`#settings-${section.key}`).element;
      expect(['save', 'instant', 'mixed'], section.key).toContain(section.saveMode);
      expect(element.dataset.saveMode, section.key).toBe(section.saveMode);
    }
    expect(wrapper.get('#settings-database').element.dataset.saveModeLabel).toBe('即时生效');
    expect(wrapper.get('#settings-backup').element.dataset.saveModeLabel).toBe('需保存');
    wrapper.unmount();
  });

  it('APP-08 改了表单就发 update:dirty=true 并提示未保存，保存成功后回到 false', async () => {
    const wrapper = await mountPage();
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([false]);
    expect(wrapper.find('[data-test="settings-dirty-hint"]').exists()).toBe(false);

    wrapper.vm.settingsForm.theme = 'dark';
    await flushPromises();
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([true]);
    expect(wrapper.get('[data-test="settings-dirty-hint"]').text()).toBe('有未保存的修改');

    wrapper.vm.settingsForm.theme = 'system';
    await flushPromises();
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([false]);

    wrapper.vm.settingsForm.theme = 'dark';
    await flushPromises();
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([false]);
    wrapper.unmount();
  });

  it('APP-08 父组件换了一份设置时，用户正在改的字段不被整份盖掉', async () => {
    const wrapper = await mountPage();
    wrapper.vm.settingsForm.backup_directory = '/Volumes/备份盘';
    await flushPromises();
    await wrapper.setProps({ settings: { ...baseSettings(), theme: 'dark', play_weight: 3 } });
    await flushPromises();
    expect(wrapper.vm.settingsForm.backup_directory).toBe('/Volumes/备份盘');
    expect(wrapper.vm.settingsForm.theme).toBe('dark');
    expect(wrapper.vm.dirtyFields).toEqual(['backup_directory']);
    wrapper.unmount();
  });

  it('APP-08 依赖未保存字段的即时动作先提示保存：取消就不动，确认则先保存再执行', async () => {
    const wrapper = await mountPage();
    wrapper.vm.settingsForm.backup_directory = '/Volumes/备份盘';
    await flushPromises();
    const backupNow = () => wrapper.get('[data-test="backup-now"]');

    feedback.confirmAction.mockResolvedValueOnce(false);
    await backupNow().trigger('click');
    await flushPromises();
    expect(feedback.confirmAction.mock.calls.at(-1)[0].message).toContain('立即备份');
    expect(api.UpdateSettings).not.toHaveBeenCalled();
    expect(api.CreateDatabaseBackup).not.toHaveBeenCalled();

    await backupNow().trigger('click');
    await flushPromises();
    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({ backup_directory: '/Volumes/备份盘' }));
    expect(api.CreateDatabaseBackup).toHaveBeenCalledTimes(1);
    expect(api.UpdateSettings.mock.invocationCallOrder[0]).toBeLessThan(api.CreateDatabaseBackup.mock.invocationCallOrder[0]);

    // 已经保存过、没有相关改动时直接执行，不再打扰。
    const confirms = feedback.confirmAction.mock.calls.length;
    await backupNow().trigger('click');
    await flushPromises();
    expect(feedback.confirmAction.mock.calls.length).toBe(confirms);
    expect(api.CreateDatabaseBackup).toHaveBeenCalledTimes(2);
    wrapper.unmount();
  });

  it('saves independent text-purpose switches without implicitly starting tagging', async () => {
    const wrapper=await mountPage();
    wrapper.vm.settingsForm.query_parse_enabled=true;
    wrapper.vm.settingsForm.chapter_summary_enabled=false;
    await wrapper.vm.saveSettings();await flushPromises();
    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({query_parse_enabled:true,chapter_summary_enabled:false}));
    expect(api.TriggerAITagging).not.toHaveBeenCalled();wrapper.unmount();
  });

  it('APP-04 只有 AI 打标字段变了才触发打标并提示「已触发 AI 自动打标」', async () => {
    const wrapper = await mountPage();
    api.TriggerAITagging.mockResolvedValue(true);

    wrapper.vm.settingsForm.theme = 'dark';
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.TriggerAITagging).not.toHaveBeenCalled();
    expect(wrapper.get('.settings-save-status').text()).toBe('设置保存成功。');

    wrapper.vm.settingsForm.ai_tagging_base_url = 'http://127.0.0.1:1234/v1';
    wrapper.vm.settingsForm.ai_tagging_model = 'qwen-vl';
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.TriggerAITagging).toHaveBeenCalledTimes(1);
    expect(wrapper.get('.settings-save-status').text()).toBe('设置保存成功，已触发 AI 自动打标。');

    // 再保存一次、AI 字段没变：不再触发。
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.TriggerAITagging).toHaveBeenCalledTimes(1);
    wrapper.unmount();
  });

  it('显式载荷带上三个清理阈值（P-001 评审 Minor 7），读不出时按默认值 5 / 480 / 320', async () => {
    const wrapper = await mountPage();
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.UpdateSettings.mock.calls.at(-1)[0]).toEqual(expect.objectContaining({
      cleanup_short_seconds: 5, cleanup_low_width: 480, cleanup_low_height: 320
    }));

    await wrapper.setProps({ settings: { ...baseSettings(), cleanup_short_seconds: 12, cleanup_low_width: 640, cleanup_low_height: 360 } });
    await flushPromises();
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.UpdateSettings.mock.calls.at(-1)[0]).toEqual(expect.objectContaining({
      cleanup_short_seconds: 12, cleanup_low_width: 640, cleanup_low_height: 360
    }));
    // 专用接口写的列不进通用保存：手机端开关、Jellyfin、桥接令牌。
    const payload = api.UpdateSettings.mock.calls.at(-1)[0];
    for (const key of ['short_feed_enabled', 'jellyfin_enabled', 'browser_bridge_token']) {
      expect(payload, key).not.toHaveProperty(key);
    }
    wrapper.unmount();
  });

  it('APP-02 数据库进入「待重启」时向上 emit relaunch-required，交给 App 挂全局遮罩', async () => {
    const wrapper = await mountPage();
    api.PreflightDatabaseSwitch.mockResolvedValue({ target: 'sqlite', reachable: true, empty: false, reason_code: 'not_empty', message: '目标库不是空的' });
    await sectionVm(wrapper, 'DatabaseSection').preflightDatabaseSwitch();
    await flushPromises();
    api.SwitchBackendConfigOnly.mockResolvedValue({ target: 'sqlite', switched: true, relaunch_required: true, message: '已改为使用 sqlite，重启应用后生效。' });
    await wrapper.get('[data-test="db-switch-config-only"]').trigger('click');
    await flushPromises();
    expect(wrapper.emitted('relaunch-required')[0][0]).toEqual({ message: '已改为使用 sqlite，重启应用后生效。' });
    wrapper.unmount();
  });
});

describe('AI 能力路由与视频内容分析设置（Milestone 3）', () => {
  const NEW_13_DEFAULTS = {
    ai_vision_base_url: '',
    ai_vision_api_key: '',
    ai_vision_model: '',
    ai_text_base_url: '',
    ai_text_api_key: '',
    ai_text_model: '',
    ai_embedding_base_url: '',
    ai_embedding_api_key: '',
    content_analysis_enabled: false,
    visual_chapter_enabled: false,
    video_qa_enabled: false,
    ai_tagging_suggest_new_tags: false,
    content_analysis_quality_tier: 'balanced',
    ai_output_language: 'zh-CN'
  };

  it('冷打开设置页零脏字段，且 13 个新列在 normalizeSettingsForm 与 buildSettingsPayload 中完整对称', async () => {
    const wrapper = await mountPage(undefined, {}, { lazy: true });
    expect(wrapper.vm.dirtyFields).toEqual([]);
    expect(wrapper.emitted('update:dirty').at(-1)).toEqual([false]);

    expect(normalizeQualityTier('')).toBe('balanced');
    expect(normalizeQualityTier('invalid')).toBe('balanced');
    expect(normalizeQualityTier('ECONOMY')).toBe('economy');
    expect(normalizeQualityTier('detailed')).toBe('detailed');

    const normalized = normalizeSettingsForm({});
    expect(normalized).toEqual(expect.objectContaining(NEW_13_DEFAULTS));
    const payload = buildSettingsPayload(normalized);
    for (const [key, expected] of Object.entries(NEW_13_DEFAULTS)) {
      expect(Object.prototype.hasOwnProperty.call(payload, key), key).toBe(true);
      expect(payload[key], key).toBe(expected);
    }

    await wrapper.vm.selectCategory('ai');
    await flushPromises();
    await wrapper.get('[data-test="ai-vision-base-url"]').setValue('https://vision.example.com/v1');
    await wrapper.get('[data-test="ai-vision-api-key"]').setValue('vk');
    await wrapper.get('[data-test="ai-vision-model"]').setValue('gpt-4o');
    await wrapper.get('[data-test="ai-text-base-url"]').setValue('https://text.example.com/v1');
    await wrapper.get('[data-test="ai-text-api-key"]').setValue('tk');
    await wrapper.get('[data-test="ai-text-model"]').setValue('gpt-4o-mini');
    await wrapper.get('[data-test="ai-embedding-base-url"]').setValue('https://emb.example.com/v1');
    await wrapper.get('[data-test="ai-embedding-api-key"]').setValue('ek');
    await wrapper.get('[data-test="ai-tagging-suggest-new-tags"]').setValue(true);
    await wrapper.get('[data-test="ai-output-language"]').setValue('en');
    await wrapper.vm.selectSection('ai-analysis');
    await flushPromises();
    await wrapper.get('[data-test="content-analysis-enabled"]').setValue(true);
    await wrapper.get('[data-test="visual-chapter-enabled"]').setValue(true);
    await wrapper.get('[data-test="video-qa-enabled"]').setValue(true);
    await wrapper.get('[data-test="content-analysis-quality-tier"]').setValue('detailed');

    await wrapper.vm.saveSettings();
    await flushPromises();

    expect(api.UpdateSettings).toHaveBeenCalledWith(expect.objectContaining({
      ai_vision_base_url: 'https://vision.example.com/v1',
      ai_vision_api_key: 'vk',
      ai_vision_model: 'gpt-4o',
      ai_text_base_url: 'https://text.example.com/v1',
      ai_text_api_key: 'tk',
      ai_text_model: 'gpt-4o-mini',
      ai_embedding_base_url: 'https://emb.example.com/v1',
      ai_embedding_api_key: 'ek',
      content_analysis_enabled: true,
      visual_chapter_enabled: true,
      video_qa_enabled: true,
      ai_tagging_suggest_new_tags: true,
      content_analysis_quality_tier: 'detailed',
      ai_output_language: 'en'
    }));
    wrapper.unmount();
  });

  it('修改非 ai_tagging_ 前缀的路由与内容分析项不触发 TriggerAITagging；修改 ai_tagging_suggest_new_tags 会触发', async () => {
    const wrapper = await mountPage(undefined, {}, { lazy: true });
    api.TriggerAITagging.mockResolvedValue(true);

    Object.assign(wrapper.vm.settingsForm, {
      ai_vision_base_url: 'https://vision.example.com/v1',
      ai_vision_api_key: 'vk',
      ai_vision_model: 'vision-m',
      ai_text_base_url: 'https://text.example.com/v1',
      ai_text_api_key: 'tk',
      ai_text_model: 'text-m',
      ai_embedding_base_url: 'https://emb.example.com/v1',
      ai_embedding_api_key: 'ek',
      content_analysis_enabled: true,
      visual_chapter_enabled: true,
      video_qa_enabled: true,
      content_analysis_quality_tier: 'economy',
      ai_output_language: 'ja'
    });
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.TriggerAITagging).not.toHaveBeenCalled();

    wrapper.vm.settingsForm.ai_tagging_suggest_new_tags = true;
    await wrapper.vm.saveSettings();
    await flushPromises();
    expect(api.TriggerAITagging).toHaveBeenCalledTimes(1);
    wrapper.unmount();
  });

  it('ai-analysis 分区紧随 ai-tags 之后、face 之前挂载在 ai 类别中，且保持 7 个左侧类别和 save 模式', async () => {
    const wrapper = await mountPage();
    expect(SETTINGS_CATEGORIES).toHaveLength(7);
    expect(wrapper.findAll('.settings-nav__item')).toHaveLength(7);

    const keys = SETTINGS_SECTIONS.map(section => section.key);
    const aiTagsIndex = keys.indexOf('ai-tags');
    const aiAnalysisIndex = keys.indexOf('ai-analysis');
    const faceIndex = keys.indexOf('face');
    expect(aiAnalysisIndex).toBe(aiTagsIndex + 1);
    expect(faceIndex).toBe(aiAnalysisIndex + 1);

    const section = SETTINGS_SECTIONS[aiAnalysisIndex];
    expect(section).toEqual({ key: 'ai-analysis', category: 'ai', label: '视频内容分析与问答', saveMode: 'save' });

    const el = wrapper.get('#settings-ai-analysis').element;
    expect(el.closest('[data-test="settings-category-ai"]')).not.toBeNull();
    expect(el.dataset.saveMode).toBe('save');
    expect(el.dataset.saveModeLabel).toBe('需保存');
    wrapper.unmount();
  });
});
