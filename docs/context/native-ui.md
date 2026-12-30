# 原生客户端界面规范（macOS）

> 当前领域合同，属于 [AI-CONTEXT](../../AI-CONTEXT.md)。适用于 `macos/CineInsightMac`；旧 Wails/Vue 界面见 [ui.md](ui.md)。
> 2026-12-29 从现有代码抽取。标 **【规则】** 的新代码必须遵守；第 11 节是未决事项，用户拍板前不据此改动现有页面。行号是抽取当天的位置，以代码为准。

新增页面前先看第 9 节自查清单。取值以 `DesignSystem/CinemaTheme.swift` 为准，本文不另立一份数值。

## 1. 风格定位

- 无边框影院风：冷石墨底色，封面是主角，界面退后。深色为主，同时支持浅色。
- 全部使用系统无衬线字体。**【规则】** 禁用 `.serif`，中文会退回宋体。
- 珊瑚色只表示「当前选中 / 进行中 / 强调」，不铺大面积色块；不用土黄色。
- 文案从简：不写解释性副标题，同一动作不放两个按钮。

## 2. 颜色

| 用途 | 令牌 | 深色 / 浅色 |
|---|---|---|
| 窗口底 | `canvas` | #0E1015 / #F5F6FA |
| 卡片、弹窗 | `surface` | #161921 / #FFFFFF |
| 输入框、次级按钮 | `surfaceElevated` | #1E222C / #EFF1F7 |
| 悬停、按下 | `surfaceHighlight` | #292E3B / #E4E7F0 |
| 主文字 | `inkPrimary` | #F7F9FC / #0F172A |
| 次文字 | `inkSecondary` | #99A3B5 / #64748B |
| 弱文字 | `inkMuted` | #677184 / #94A3B8 |
| 边线 | `hairline` / `hairlineBright`（悬停） | 7.5% / 13–15% |
| 强调 | `coral` / `coralBright` | #F43F5E / #FB5678 |
| 成功 / 危险 / 信息 | `emerald` / `crimson` / `sky` | 两种外观同值 |
| 主按钮 | `primaryButtonFill` + `primaryButtonInk` | 白底墨字 / 墨底白字 |

- **【规则】** 不在页面里写十六进制或 RGB；缺颜色先加令牌。标签自带颜色走 `CinemaTheme.color(fromHex:)`。
- **【规则】** 新代码用 `coral*`，不用 `amber*`。后者只是改版留下的别名，实际就是珊瑚色。
- **【规则】** `inkMuted` 只放可有可无的信息（深色对比度约 3.2–3.9，浅色约 2.1–2.6，都低于正文要求的 4.5）。时长、数量、状态、错误原因至少用 `inkSecondary`。
- **【规则】** 浅色下 `emerald`、`sky`、`coralBright` 不能单独承载小字（对比度约 1.6–3.1），要配图标，文字用墨色。
- **【规则】** 压在图片、视频或固定黑底上的内容不随外观变化：用固定白字，或给整块加 `.environment(\.colorScheme, .dark)`（现成例子：片尾推荐卡，`EmbeddedPlayerViews.swift`）。

## 3. 字体、圆角、间距

- 字体用 `heroTitle` 38、`sectionTitle` 20、`cardTitle` 13.5、`metadata` 12、`caption` 11.5；后两个自带等宽数字，时长、大小、计数都用它们。
- 圆角用 `radiusSM` 8（小控件、缩略图）、`radiusMD` 12（卡片）、`radiusLG` 16（弹窗、大面板），一律 `.continuous`；标签和筛选用胶囊形。
- **【规则】** 新代码不再引入上述以外的字号和圆角；确实需要时先加令牌。

| 位置 | 取值 |
|---|---|
| 顶栏高 | 54；页面内容 `.padding(.top, 54)`，首页大图除外（顶栏透明叠在图上） |
| 红绿灯留白 | 左 86，全屏 20；播放器 76，全屏 8 |
| 首页 | 页边 36，大图高 510、左右 48，区块间距 34，货架卡宽 274、间距 18 |
| 片库网格 | 自适应 224–290，间距 20/22；照片 184–240，间距 14 |
| 详情 | 页边 28，区块间距 26 |
| 筛选条 | 控件高 30，胶囊形 |
| 弹窗 | 内边距 22–28，`surface` 底 |
| 设置窗 | 680×520，直接用系统 `Form`、`Toggle` 等原生控件 |

## 4. 页面结构

- 一级标签固定两个字：首页、片库、图库、探索、专题、榜单。处理类功能（整理台、任务）从右侧图标进入，不占一级标签。
- 详情是覆盖层（`activeDetailVideoID`），不新开窗口。层级：顶栏 20、播放器 50、提示 100。
- 普通页面自上而下：`CinemaSectionHeader`，一行筛选条，内容网格或列表，空状态。
- 处理类页面用「顶部汇总与操作条 → `Divider` → 列表」，不套卡片。
- 横向货架隐藏滚动条，靠箭头和手势翻动。
- 连接远程 Mac 时（`activeProfile.isLocal == false`）隐藏只能在本机完成的操作，例如「在访达中显示」。

骨架：

```swift
ScrollView {
    VStack(alignment: .leading, spacing: 20) {
        CinemaSectionHeader(title: "页面名")
        filterBar            // 高 30 的胶囊控件
        if isLoading && items.isEmpty { loadingPlaceholder }   // 与内容同高
        else if let loadError { errorState(loadError) }        // 带「重试」
        else if items.isEmpty { CinemaEmptyState(icon: "film", title: "还没有内容") }
        else { grid }
    }
    .padding(.horizontal, 36)
    .padding(.top, 54)
}
.background(CinemaTheme.canvas)
```

## 5. 组件

**【规则】** 先用共享组件（`DesignSystem/CinemaComponents.swift`）；同一种控件第二次出现时提到共享层，不在页面里再写一个。

| 需要 | 用 |
|---|---|
| 远程图片 | `RemoteAsyncImage` |
| 区块标题、空状态 | `CinemaSectionHeader`、`CinemaEmptyState` |
| 视频卡片（含完整右键菜单） | `VideoPosterCard` |
| 评分、进度、角标 | `CinemaRatingBadge`、`CinemaProgressBar`、`CinemaMetaBadge` |
| 标签与换行排布 | `CinemaTagChip`、`CinemaFlowLayout` |
| 编辑标签 | `VideoTagEditorSheet` |
| 卡片底、胶囊 | `.cinemaCard(...)`、`.cinemaPill(active:)` |

按钮分四类：

| 类别 | 样式 | 状态 |
|---|---|---|
| 主操作，每屏最多一个 | `primaryButtonFill` 底 + `primaryButtonInk` 字；大图和播放器上固定白底黑字 | 【规则】新页面执行；旧页面见第 10 节 |
| 次操作 | `.cinemaPill()` | 【规则】 |
| 危险操作 | `crimson`，不用珊瑚色 | 【规则】 |
| 图标按钮 | 无底色，悬停出现浅底；必须有 `.help` 和 `accessibilityLabel` | 【规则】 |

选中态：页内一级切换用 `.cinemaPill(active: true)`；同一行里更次级的筛选用 `coral` 14% 底加 `coralBright` 字（现成例子：探索页）。不再新增珊瑚实底白字的选中态。

## 6. 交互与文案

沿用 [2026-10-13 统一设计](../loopx/design/2026-10-13-unified-design/概要设计.md) 中与视觉无关的裁决：

- **用词：**「废纸篓」只指系统废纸篓，「回收站」只指应用内可恢复的记录。删除只有三种说法：移到废纸篓、从片库移除、永久删除。另用「刷新」「在访达中显示」，会打开对话框的菜单项以「…」结尾。
- **确认分三级：** 能撤销的直接做并给撤销；影响文件的弹确认并写明对象和数量；不可恢复的要求输入文字。
- **没勾选不等于全选：** 批量按钮在没有勾选时禁用；「全部处理」必须是单独的按钮。
- **对话框：** 取消在左，主操作在右，Esc 可关闭。
- **反馈：** 提示在顶部居中（top 64），成功 2.6 秒、失败 4.2 秒，不挡红绿灯、右上角图标和播放器控件。
- **失败必须看得见：** 用户触发的操作和首次加载不许用 `try?` 吞掉错误；加载失败与「没有内容」用不同的文字，并给「重试」。静默刷新失败可以不提示，但要保留旧内容。
- **计数写总数**；只知道已加载数量时写「已加载 N」。
- **筛选、排序对「加载更多」同样生效。**

快捷键：⌘F 搜索，⌘R 刷新，⇧⌘S 扫描，⇧⌘L 切换外观，⌘1–7 切页，⌘, 设置；播放器 Esc、空格、←→、F、M。新快捷键不得与这些冲突。

动效：悬停和按下 0.14–0.22 秒 `easeOut`，展开 0.2，轮播 0.35–0.45；悬停缩放不超过 1.02。新动效要读取 `accessibilityReduceMotion`，开启时去掉位移和缩放。

无障碍：可点的内容用 `Button`，不用 `onTapGesture`（键盘和旁白都够不到）；纯图标按钮写 `accessibilityLabel`。

## 7. 数据刷新

- 数据变化由 `libraryRefreshToken` / `tasksRefreshToken` 驱动，不自建定时器；页面静默刷新时保留滚动位置和已有内容。
- 搜索防抖 220–260 毫秒；轮询放在 `.task(id:)` 里，离开页面自动停。

## 8. 踩过的坑

| 现象 | 做法 |
|---|---|
| 封面撑破卡片或互相重叠 | `Color.clear.aspectRatio(...).overlay { RemoteAsyncImage(...) }.clipped()`，或给固定 frame |
| 加载完成时页面跳动 | 占位、加载中、内容三种状态锁同一高度 |
| 标签被挤成一列 | `CinemaFlowLayout` 按 `proposal.width` 排布，外层给足宽度 |
| 输入框出现双层边框和蓝色焦点环 | 主窗口内用 `.textFieldStyle(.plain)` 加自绘底；设置窗才用系统样式 |
| 全屏后左侧空一块 | 红绿灯留白随全屏状态收起 |

## 9. 新页面自查清单

- [ ] 颜色、字号、圆角全部来自令牌，没有新的 `amber*`
- [ ] 深色、浅色各看一遍；图片上的文字在浅色下仍清楚
- [ ] 加载、空、失败三种状态都有，失败能重试
- [ ] 主操作最多一个；危险操作不是珊瑚色
- [ ] 没勾选时批量按钮禁用；删除用词符合第 6 节
- [ ] 连接远程 Mac 时，本机专属操作已隐藏
- [ ] 图标按钮有 `.help` 和 `accessibilityLabel`；可点内容是 `Button`
- [ ] 窗口缩到最小宽度不截断、不重叠

## 10. 现有代码与规范不符之处

只登记，未修改；改到所在页面时一并收敛，或单独立项。

| 问题 | 位置 |
|---|---|
| 主按钮有五种写法：系统按钮染珊瑚 19 处、珊瑚渐变约 6 处、珊瑚实底白字、`cinemaPill(active: true)` 2 处、`primaryButtonFill` 1 处 | 全局 |
| 清理台「移入废纸篓」用珊瑚实底，与品牌色混淆 | `CleanupStudioPane.swift:467` |
| 没勾选时按钮变成「全部采纳 / 全部忽略」 | `InboxTasksView.swift:162-176` |
| 应用内回收站标成「废纸篓」 | `InboxTasksView.swift:8,521`、`ContentView.swift:249` |
| 照片「加载更多」固定按添加时间排序，忽略当前排序（功能缺陷） | `LibraryView.swift:575` |
| 操作或加载失败没有提示；片库加载失败显示「片库暂无影片」 | `LibraryView.swift:442,450`、`PhotoViewerSheet.swift:304`、`ContentView.swift:485` |
| 图库计数显示的是已加载数量 | `LibraryView.swift:356` |
| 浅色下深底深字：角标、照片查看器箭头、大图上顶栏图标的悬停态 | `CinemaMetaBadge`、`PhotoViewerSheet.swift:102,119`、`TopHeaderIconButton` |
| 浅色卡片上看不见进度条轨道 | `CinemaProgressBar` |
| 没有任何 `accessibilityLabel`；`onTapGesture` 10 处；没有读取「减弱动态效果」 | 全局 |
| 字号约 23 种，圆角除令牌外还有约 7 种，弹窗宽度 6 种 | 全局 |

## 11. 待用户决定

- **B. 观看页的浅色模式：** 2026-10-13 对旧界面裁定「观看侧始终深色」，原生端现在可切换。建议保留切换，只让播放器和大图固定深色。
- **C. ⌘K 命令面板：** 旧界面有，原生端没有。建议等功能补齐后再加。
