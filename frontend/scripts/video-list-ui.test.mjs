import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';


const appSource = readFileSync(new URL('../src/App.vue', import.meta.url), 'utf8');
const videoListSource = readFileSync(new URL('../src/components/VideoListPage.vue', import.meta.url), 'utf8') + '\n' + readFileSync(new URL('../src/components/video-list/libraryQuery.js', import.meta.url), 'utf8') + '\n' + readFileSync(new URL('../src/components/video-list/librarySelection.js', import.meta.url), 'utf8');
const mainSource = readFileSync(new URL('../src/main.js', import.meta.url), 'utf8');
const videoRowSource = readFileSync(new URL('../src/components/VideoListRow.vue', import.meta.url), 'utf8');
const shortFeedCss = readFileSync(new URL('../src/short-feed/short-feed.css', import.meta.url), 'utf8');
const shortFeedSource = readFileSync(new URL('../src/short-feed/ShortFeedApp.vue', import.meta.url), 'utf8');
const shortFeedActionRail = readFileSync(new URL('../src/short-feed/components/FeedActionRail.vue', import.meta.url), 'utf8');
const shortFeedMain = readFileSync(new URL('../src/short-feed/main.js', import.meta.url), 'utf8');
const settingsSource = readFileSync(new URL('../src/components/SettingsPage.vue', import.meta.url), 'utf8');
const scanDirectoriesSource = readFileSync(new URL('../src/components/settings/ScanDirectoriesSection.vue', import.meta.url), 'utf8');
// P-002 把清理审阅面板抽成了独立组件，下面属于面板的断言跟着搬到新文件上。
const cleanupPanelSource = readFileSync(new URL('../src/components/video-list/CleanupReviewPanel.vue', import.meta.url), 'utf8');
// D-P3-05：片库页的后台任务状态条（BackgroundTaskStatusBars）删了，进度、取消与上一轮结果都在任务中心；
// 「管理」菜单的进度文案与本地资料补全后的重载由 video-list/libraryTasks.js 承担。
const libraryTasksSource = readFileSync(new URL('../src/components/video-list/libraryTasks.js', import.meta.url), 'utf8');
const taskCommandsSource = readFileSync(new URL('../src/utils/taskCommands.js', import.meta.url), 'utf8');
const taskCenterSource = readFileSync(new URL('../src/components/TaskCenterDrawer.vue', import.meta.url), 'utf8');
// 吸顶工具栏（含结果条）与批量操作栏也各自成组件了。
const toolbarSource = readFileSync(new URL('../src/components/video-list/LibraryToolbar.vue', import.meta.url), 'utf8');
const batchBarSource = readFileSync(new URL('../src/components/video-list/BatchActionBar.vue', import.meta.url), 'utf8');
const incrementalScanSource = readFileSync(new URL('../src/components/video-list/IncrementalScanBar.vue', import.meta.url), 'utf8');
const componentCss = readFileSync(new URL('../src/styles/components.css', import.meta.url), 'utf8');

assert.match(mainSource, /styles\/tokens\.css/, 'desktop entry should load shared design tokens');
assert.match(appSource, /class="app-shell glass-app-shell"/, 'app shell should use the shared glass shell treatment');
// 2026-09-01 桌面端重构原型反转了此前"管理动作不得藏进更多菜单"的结论：
// 25 个平铺控件里真正跟着查询走的只有前 9 个，12 个库维护动作改为收进「管理」
// 菜单分四组。下面钉的是新结构，以及"收进去之后一个都不能少"。
assert.match(toolbarSource, /class="toolbar-row"/, 'toolbar should have a query row of always-on controls');
assert.match(toolbarSource, /class="toolbar-row toolbar-row--tags"/, 'tag filtering and selection should live on their own row');
// 统一设计（D-UD-06）：搜索模式、布局与行高都用统一的 SegmentedControl；搜索模式逐项带基线钩子 search-mode-*。
assert.match(toolbarSource, /<SegmentedControl[^>]*?label="搜索模式"[^>]*?:options="searchModeSegments"/s, 'search mode should use the shared SegmentedControl');
assert.match(toolbarSource, /dataTest: `search-mode-\$\{mode\.value\}`/, 'each search mode keeps its search-mode-* hook');
assert.match(toolbarSource, /<SegmentedControl\s+label="片库布局"/, 'layout should use the shared SegmentedControl');
assert.match(toolbarSource, /<SegmentedControl[\s\S]*?label="行高"/, 'row density should use the shared SegmentedControl');
// D-P3-03：片库管理只留管理，随机播放与今晚看什么在观看侧「视频」海报墙上。
assert.doesNotMatch(toolbarSource, /class="split-btn"|random-play-main|id: 'tonight'|'play-random'/, 'the library-manage toolbar no longer offers random play or 今晚看什么');
assert.match(toolbarSource, /toggleToolbarMenu\('filter', 'filterTrigger'\)/, 'range conditions should collapse into a filter popover');
assert.match(toolbarSource, /toggleToolbarMenu\('manage', 'manageTrigger'\)/, 'library maintenance should collapse into a manage menu');

// 管理菜单的四个分组和其余库维护动作一个都不能丢。
for (const heading of ['扫描', '整理', '补全', '维护']) {
  assert.match(toolbarSource, new RegExp(`heading: '${heading}'`), `manage menu should keep the ${heading} group`);
}
for (const id of [
  'scan-new', 'scan-incremental', 'move-folder', 'rename-folder', 'export-nfo',
  'backfill-technical', 'backfill-phash', 'backfill-local-metadata',
  'tag-manager', 'trash'
]) {
  assert.match(toolbarSource, new RegExp(`id: '${id}'`), `manage menu should keep the ${id} action`);
}
// 2026-09-29 产品完善度批次（D-PC59、APP-11、META-08）：「AI 标签管理」「清理审阅」与「管理」按钮上的
// 合并徽标并入顶栏的待处理工作台（⌘K 打开清理中心），菜单里不再出现；入口改由工作台按固定命令 ID 跳转。
for (const id of ['ai-tags', 'cleanup']) {
  assert.doesNotMatch(toolbarSource, new RegExp(`id: '${id}'`), `manage menu should no longer carry the ${id} entry (APP-11)`);
}
assert.doesNotMatch(toolbarSource, /manageAttentionCount/, 'the manage button badge moved to the header pending-work badge (META-08)');
// D-P3-01：待处理工作台（弹窗）改成待处理页。AI 视频 / 同源、AI 图片、清理候选进专门工具（固定命令 ID）；
// 人脸、建议作品集、本地资料更新改在页内处理（嵌现有面板、调现有应用接口），不再跳走。
const pendingPageSource = readFileSync(new URL('../src/components/manage/PendingWorkPage.vue', import.meta.url), 'utf8');
for (const command of ['library.openAIReview', 'photos.openAIReview', 'library.openCleanup']) {
  assert.match(pendingPageSource, new RegExp(`command: '${command.replace('.', '\\.')}'`), `pending work page should open the tool via ${command}`);
}
for (const inline of [/<FaceClusterReviewPanel\b/, /<CollectionSuggestionPanel\b/, /ApplyLocalMetadataBatch\(/, /PreviewLocalMetadataBatch\(/]) {
  assert.match(pendingPageSource, inline, `pending work page should handle ${inline} in place`);
}
assert.match(videoListSource, /case 'trash': this\.openTrashDialog\(\)/, 'manage menu should still open the trash');
// P-034（APP-11、META-08）：同源未读与清理候选的计数改由顶栏待处理工作台汇总，片库页不再轮询 AI 汇总、
// 也不再给工具栏传徽标镜像。
assert.doesNotMatch(videoListSource, /GetAITaggingStatusSummary/, 'the library page no longer polls the AI summary for a manage-menu badge');
assert.doesNotMatch(videoListSource, /cleanupBadgeCount|cleanupAnalyzing|aiTagSummary/, 'the dead manage-menu badge mirrors are gone');
assert.doesNotMatch(videoListSource, /@delete-tag=/, 'the toolbar no longer offers a delete × on tag chips (META-14)');

// 运行中的补全任务按钮在菜单里，进度与取消在任务中心（D-P3-05，原片库页的常驻状态条）：菜单项照旧写「（p/t）」，
// 数据跟着各任务既有的运行时事件走；取消（含 NFO 写出）与进度条都在任务中心。
assert.doesNotMatch(videoListSource, /<BackgroundTaskStatusBars\b|import BackgroundTaskStatusBars|\$refs\.taskBars/, 'the library page no longer carries background task status bars');
for (const event of ['technical-backfill-state', 'perceptual-hash-state', 'local-metadata-backfill', 'local-metadata-export']) {
  assert.match(libraryTasksSource, new RegExp(`event: '${event}'`), `manage-menu progress labels should follow ${event}`);
}
assert.match(libraryTasksSource, /key === 'localMetadataBackfill' && data\?\.completed && data\?\.succeeded\) this\.reloadCurrentView\(\)/, 'a finished local metadata backfill still reloads the library');
assert.match(toolbarSource, /`补全技术信息（\$\{this\.technicalBackfill\.processed\}\/\$\{this\.technicalBackfill\.total\}）`/, 'the manage menu still shows backfill progress');
for (const [key, cancel] of [['technical', 'CancelTechnicalBackfill'], ['phash', 'CancelPerceptualHashBackfill']]) {
  assert.match(taskCommandsSource, new RegExp(`${key}: \\{[^}]*cancel: \\(\\) => ${cancel}\\(\\)`), `the task center can cancel ${key}`);
}
assert.match(taskCommandsSource, /local_metadata: \{[\s\S]*?CancelLocalMetadataExport\(\)/, 'the task center can cancel local_metadata (including NFO export)');
assert.match(taskCenterSource, /<ProgressBar class="task-item__bar"/, 'running tasks show the shared progress bar in the task center');

// 结果条是新工具栏的回显机制：条件折叠进浮层后，靠它让用户知道还开着什么。
assert.match(toolbarSource, /class="result-bar"/, 'a result bar should echo the active conditions');
assert.match(toolbarSource, /activeConditionLabels/, 'the result bar should spell out active conditions in Chinese');
assert.match(videoListSource, /CountLibraryVideos/, 'the result bar count should come from the backend filter count');
// 选择操作条（D-UD-10）：批量动作只在有选中时出现，用全站同一个 SelectionBar，由片库页放在内容区底部。
assert.match(batchBarSource, /<SelectionBar\s+class="selection-toolbar"/, 'batch actions should live in the shared selection bar');
assert.match(videoListSource, /<BatchActionBar\b[\s\S]*?:total-matching="selectAllScope\.total"[\s\S]*?@select-all-matching="selectAllMatching"/, 'the library page hosts the selection bar with the real result count');
// I-1：工具栏的「全选当前结果（N）」与选择操作条用同一个范围（selectAllScope）。
assert.match(videoListSource, /<LibraryToolbar\b[\s\S]*?:select-all-total="selectAllScope\.total"[\s\S]*?@toggle-select-all="toggleSelectAllMatching"/, 'the toolbar select-all shares the selection bar scope');
assert.doesNotMatch(toolbarSource, /<BatchActionBar\b/, 'the sticky toolbar no longer carries batch actions');
assert.match(videoListSource, /@click="runIncrementalScan"|case 'scan-incremental': this\.runIncrementalScan\(\)/, 'video list should expose a manual incremental scan action');
assert.match(incrementalScanSource, /SyncScanDirectories/, 'manual incremental scan should reuse the backend sync API');
assert.match(incrementalScanSource, /增量扫描完成：\$\{summary\.join\('，'\)\}/, 'manual incremental scan should report its result counts');
assert.match(incrementalScanSource, /scan-sync-status--\$\{incrementalScan\.state\}/, 'manual incremental scan should expose success, warning, and error states');
// 本页正在做的那一件（D-UD-11）：扫描进行中用统一的进度条，结果用页级横幅。
assert.match(incrementalScanSource, /<ProgressBar\s+v-if="incrementalScan\.running"/, 'a running incremental scan should show the shared progress bar');
assert.match(incrementalScanSource, /<AppBanner\b/, 'the scan result should be a page banner');
// 行内 11 个动作 2026-09-01 起降到常驻 4 个（预览·播放·收藏·已看）加一个 ⋯，
// 七个次级动作与右键菜单共用同一份定义。四个常驻动作不做"悬停才出现"。
assert.match(videoRowSource, /class="video-actions"/, 'video rows keep an always-visible action rail');
assert.match(videoRowSource, /@click="\$emit\('open-row-menu', video, \$event\.currentTarget\)"/, 'secondary row actions collapse into a shared menu');
assert.doesNotMatch(videoRowSource, /row-secondary-actions/, 'the second row of action buttons is gone');
for (const label of ['预览', '播放', '已看']) {
  assert.match(videoRowSource, new RegExp(`>${label}<`), `${label} must stay an always-visible row action`);
}
// 七个次级动作在页面级菜单里一个都不能少，删除仍走既有确认与回收站路径。
for (const id of ['directory', 'rename', 'move', 'export-nfo', 'subtitle', 'subtitle-edit', 'subtitle-preview', 'enhance', 'delete']) {
  assert.match(videoListSource, new RegExp(`id: '${id}'`), `row menu should keep the ${id} action`);
}
assert.match(videoListSource, /case 'delete': this\.confirmDelete\(video\)/, 'row menu delete must still go through the confirm + trash path');
// ⋯ 与右键是同一份定义、两个入口：右键只是换了定位方式。
assert.match(videoListSource, /this\.rowMenu = \{ video, anchor: null, position: \{ x: event\.clientX, y: event\.clientY \} \}/, 'right-click reuses the same menu definition');
assert.doesNotMatch(videoListSource, /class="context-menu"/, 'the bespoke context menu markup is gone');
// 旧的 glass-* 变量随手机网页重做全部删掉（D-UD-05、D-MW-06）：手机页只读统一 tokens。
assert.doesNotMatch(shortFeedCss, /--(short-)?glass-/, 'short feed no longer uses the retired glass variables');
assert.match(shortFeedMain, /styles\/tokens\.css/, 'short feed entry should load shared design tokens');
assert.doesNotMatch(shortFeedSource, /🔇|🔊|🗑/, 'short feed controls should avoid emoji action labels');
assert.doesNotMatch(shortFeedSource, />\s*(Fav|Mute|Sound|Like|Save|Del)\s*</, 'short feed controls should use compact icons instead of text action labels');
// 动作按钮已拆到 FeedActionRail.vue，断言跟着搬过去。
assert.match(shortFeedActionRail, /class="action-icon action-icon--heart"/, 'short feed like action should render as a heart icon');
assert.match(shortFeedActionRail, /class="action-icon action-icon--bookmark"/, 'short feed favorite action should render as a bookmark icon');
assert.match(shortFeedCss, /\.feed-stage::after/, 'short feed should use a subtle readable overlay instead of boxed panels');
assert.match(shortFeedCss, /\.progress-dock\s*{[^}]*height:\s*3px;/s, 'short feed progress should be a minimal bottom bar');
assert.match(settingsSource, /class="settings-grid-shell"/, 'settings page should use a compact grouped layout shell');
assert.match(scanDirectoriesSource, /class="directories-list"/, 'settings directories should use class-based layout instead of inline layout');

assert.match(
  componentCss,
  // 字号用刻度里最小的一档（统一设计 D-UD-05：原 11px 并入 --fs-caption）。
  /\.tag-chip\s*{[^}]*height:\s*24px;[^}]*padding:\s*0 8px;[^}]*font-size:\s*var\(--fs-caption\);/s,
  'tag filter chips should stay compact when tag count grows'
);
assert.match(
  componentCss,
  /\.tag-chip-wrap\s*{[^}]*max-width:\s*160px;/s,
  'tag filter chips should have a tighter max width'
);

// 2026-10-13 P3-C（D-P3-02）：清理弹窗改成清理中心视频标签的页面内容，结构与图片标签一致：
// 顶部分类统计卡、当前类别的标题行、有勾选才浮出的选择操作条（「移到废纸篓」一直在手边）。
assert.doesNotMatch(cleanupPanelSource, /<DialogShell[^>]*class="cleanup-modal"/, 'the video cleanup review is page content, not a dialog');
assert.match(cleanupPanelSource, /<StatTile[\s\S]*?data-test="cleanup-category"/, 'categories are stat tiles, aligned with the image tab');
assert.match(cleanupPanelSource, /class="cleanup-area__bar"/, 'the active category has a header row with the candidate count');
assert.match(cleanupPanelSource, /<SelectionBar :count="cleanupSelection\.length" :clear-on-escape="false"/, 'the trash action sits on the shared selection bar; Esc keeps review picks');
// 顶层改成按目录分组：目录标题可折叠，组内类别用 cleanup-card-kind 标注。
// 2026-09-01 起目录分组从内联折叠改成左侧栏 + 右侧候选流（原型 A5），
// 折叠开关随之消失，但"按目录分组"这件事本身保留。
assert.match(cleanupPanelSource, /data-test="cleanup-dir-section"/, 'cleanup candidates should be grouped by directory');
assert.match(cleanupPanelSource, /class="cleanup-split"/, 'cleanup should use a directory sidebar plus a candidate stream');
assert.match(cleanupPanelSource, /activeCleanupDirectory/, 'the sidebar should drive which directory the stream shows');
assert.match(cleanupPanelSource, /data-test="cleanup-category"/, 'cleanup should offer a category filter with counts');
// 三条安全边界不能被重排破坏。
// 2026-09-30 P-032（D-PC49 / D-PC01）：默认勾选改为「只勾精确重复的非保留项」，删除改为移到系统废纸篓。
assert.match(cleanupPanelSource, /默认只勾选精确重复里保留项以外的副本；近似重复、同源默认不勾选/, 'IMG-05 the default-selection boundary must stay stated in the UI');
assert.match(cleanupPanelSource, /移到废纸篓后可在回收站撤销；在访达清空废纸篓才会释放空间/, 'the footer must keep saying the delete is undoable');
assert.match(cleanupPanelSource, /:disabled="cleanupSelection\.length === 0/, 'the trash button stays disabled while nothing is selected');
assert.match(cleanupPanelSource, /RejectSameSourceRelation/, 'same-source rejection must still be reachable');
assert.match(cleanupPanelSource, /cleanup-card-kind/, 'cleanup cards should label their candidate category');
assert.match(cleanupPanelSource, /:disabled="cleanupDialog\.processing \|\| isCleanupTrashed\(member\) \|\| isCleanupLocked\(member\.id\)"/, 'IMG-05 duplicate keeper rows stay locked until the user picks another keeper');
assert.match(cleanupPanelSource, /@click="previewCleanupVideo\(/, 'cleanup candidates should expose preview actions');
assert.match(cleanupPanelSource, /cleanup-item-actions/, 'cleanup candidate rows should reserve an actions area');
// 判定阈值从顶部一整段说明挪到了各个类别自己的 tooltip 上——
// 「低清到底指多低」这个疑问产生在类别上，说明就该在那里。META-10：两类改名，阈值来自设置。
assert.match(cleanupPanelSource, /极短片段：\$\{shortRule\}/, 'META-10 cleanup should still explain the short-clip threshold');
assert.match(cleanupPanelSource, /极低分辨率：\$\{lowRule\}/, 'META-10 cleanup should still explain the low-resolution threshold');
assert.match(cleanupPanelSource, /:title="option\.hint"/, 'the thresholds should ride on the category chips');
assert.match(cleanupPanelSource, /analysis\?\.thresholds/, 'META-10 the thresholds shown come from the analysis, not hard-coded values');
assert.doesNotMatch(cleanupPanelSource, /StartCleanupAnalysis\(5, 480, 320\)/, 'META-10 the front end no longer hard-codes 5 / 480 / 320');
assert.match(cleanupPanelSource, /近似重复（不同转码，不会默认选中）/, 'near-duplicate groups should state that they are not selected by default');
assert.match(cleanupPanelSource, /near_duplicate_groups/, 'cleanup dialog should render perceptual-hash near-duplicate groups');
assert.match(cleanupPanelSource, /极低分辨率[\s\S]*极短片段/, 'low-resolution section should appear before short-clip section');
assert.match(videoListSource, /GetPreviewSession/, 'cleanup preview should validate file availability before opening');
assert.match(cleanupPanelSource, /StartCleanupAnalysis/, 'cleanup analysis should start as a background task');
assert.match(cleanupPanelSource, /GetCleanupStatus/, 'cleanup dialog should reopen from background status');
assert.match(cleanupPanelSource, /@click="reanalyzeCleanupCandidates"/, 'cleanup reanalysis should bypass completed background status');
assert.match(cleanupPanelSource, /可以离开这一页，分析会在后台继续/, 'the analysis keeps running in the background when the user leaves the page');

// 批量操作条必须一直看得见：选中项后向下滚动时若按钮被滚走，用户就得滚回去才能操作。
// 统一设计 D-UD-10 起它是全站同一个 SelectionBar，浮在内容区底部（position: sticky; bottom），
// 由片库页放在列表之后（滚动内容的末尾，吸底才有效）；结果条留在吸顶的工具栏里。
const selectionBarSource = readFileSync(new URL('../src/components/ui/SelectionBar.vue', import.meta.url), 'utf8');
assert.match(selectionBarSource, /\.ui-selection-bar\s*{[^}]*position:\s*sticky;[^}]*bottom:/s, 'the selection bar sticks to the bottom of the content area');
assert.match(batchBarSource, /<SelectionBar\b/, 'the batch action bar is the shared selection bar');
const listEnd = videoListSource.indexOf('<div v-if="!hasMore && videos.length > 0" class="no-more-indicator">');
const batchBarAt = videoListSource.indexOf('<BatchActionBar');
const drawerAt = videoListSource.indexOf('<PreviewDrawer');
assert.ok(listEnd > 0 && batchBarAt > listEnd && batchBarAt < drawerAt, 'the selection bar sits right after the video list, at the end of the scrolled content');
const chromeStart = toolbarSource.indexOf('<div class="library-chrome">');
const chromeEnd = toolbarSource.indexOf('<!-- 筛选浮层');
assert.ok(chromeStart > 0 && chromeEnd > chromeStart, 'sticky library chrome block should be locatable');
const chromeBlock = toolbarSource.slice(chromeStart, chromeEnd);
assert.match(chromeBlock, /class="result-bar"/, 'the result bar stays in the sticky chrome');
assert.match(
  toolbarSource,
  /\.library-chrome\s*{[^}]*position:\s*sticky;/s,
  'the toolbar chrome must stay sticky'
);

// 网格卡：信息区下内边距为 0，动作行必须自己撑开间距，否则标签行和按钮行贴在一起。
const componentsCss = readFileSync(new URL('../src/styles/components.css', import.meta.url), 'utf8');
const gridActions = componentsCss.match(/\.video-item--grid \.video-actions \{([^}]*)\}/);
assert.ok(gridActions, 'grid cards should style their action row');
const gridActionsPadding = gridActions[1].match(/padding:\s*([^;]+);/);
assert.ok(gridActionsPadding, 'grid action row should declare padding');
assert.ok(
  !/^0(px)?\s/.test(gridActionsPadding[1].trim()),
  'grid action row needs top padding so tags do not touch the buttons'
);

// 行内元信息：窄卡片里被压扁会让"评分 8/10"竖着断成两行、"看到 06:29 / 36:28"断成四行。
// 放不下要整项换行，不在项内部拆字，换行之间还得有行距。
const metaRule = componentsCss.match(/\.video-meta \{([^}]*)\}/);
assert.ok(metaRule, 'video meta row should be styled');
assert.match(metaRule[1], /flex-wrap:\s*wrap/, 'meta items should wrap instead of being squeezed');
const metaGap = metaRule[1].match(/gap:\s*([^;]+);/);
assert.ok(metaGap && metaGap[1].trim().split(/\s+/)[0] !== '0', 'wrapped meta rows need a row gap');
assert.match(componentsCss, /\.video-meta > \* \{[^}]*white-space:\s*nowrap/s, 'each meta item must not break inside');

// 详情抽屉那排动作按钮曾经完全没有样式：靠行内空白撑间隙，换行后两行贴死。
const drawerSource = readFileSync(new URL('../src/components/PreviewDrawer.vue', import.meta.url), 'utf8');
const inlineActions = drawerSource.match(/\.detail-inline-actions \{([^}]*)\}/);
assert.ok(inlineActions, 'the drawer action row must actually be styled');
assert.match(inlineActions[1], /flex-wrap:\s*wrap/, 'drawer actions should wrap');
assert.match(inlineActions[1], /gap:\s*(?!0)/, 'wrapped drawer actions need a gap');

// <details> 的内容在 WebKit 里走 shadow slot：在 details 上写 display:grid 只作用到
// summary 与整块内容之间，内容里的控件不是网格项，间距落不到它们身上。
// 展开区必须自己是布局容器。
const detailsBlocks = [...drawerSource.matchAll(/<details class="([^"]+)">([\s\S]*?)<\/details>/g)];
for (const [, className, inner] of detailsBlocks) {
  const controls = (inner.match(/<(input|button|select|textarea)\b/g) || []).length;
  if (controls < 2) continue;
  const wrapped = /<div class="[^"]*__fields[^"]*"/.test(inner);
  assert.ok(
    wrapped,
    `<details class="${className}"> 里有多个控件，必须包一层自己的布局容器，否则间距无效`
  );
}

// IINA 断点同步完要当场刷新列表，否则"继续观看"得等下次重启才更新。
assert.match(videoListSource, /registerRuntimeEvent\('iina-progress-synced'/, 'video list should react to IINA progress sync');
// 但必须是就地更新：整表重载会按当前排序重新打分，刚看完的视频会跳位置。
const iinaHandler = videoListSource.match(/registerRuntimeEvent\('iina-progress-synced'[\s\S]{0,240}?\}\);/);
assert.ok(iinaHandler, 'IINA sync handler should exist');
assert.doesNotMatch(iinaHandler[0], /reloadCurrentView/, 'IINA sync must not reload the whole list');
assert.match(iinaHandler[0], /applyWatchProgressUpdates/, 'IINA sync should patch affected rows in place');

// 行内标签照实换行铺开（用户裁决 2026-09-07：单行藏标签不可接受）：没有 +N 入口，
// 行高是下限而不是定值，虚拟列表按实测行高定位。
assert.doesNotMatch(videoRowSource, /row-tag-overflow|video-tags__strip--expanded|countHiddenTagBadges/, 'the overflow entry and its overlay are gone');
assert.match(componentCss, /\.video-tags\s*\{[^}]*flex-wrap:\s*wrap;/s, 'the tag row wraps instead of scrolling sideways');
assert.match(componentCss, /\.video-tags__strip\s*\{\s*display:\s*contents;/s, 'badges and the add button share one wrapping flow');
assert.doesNotMatch(componentCss, /\.video-tags__strip\s*\{[^}]*overflow-x:\s*auto;/s, 'no horizontal scrolling strip any more');
assert.match(componentCss, /\.video-item\s*\{[^}]*min-height:\s*88px;/s, 'list rows have a minimum height, not a fixed one');
assert.doesNotMatch(componentCss, /\.video-item--comfortable\s*\{[^}]*[^-]height:\s*104px;/s, 'comfortable rows must not pin a fixed height either');

console.log('video-list-ui tests passed');
