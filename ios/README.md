# 析微影策 · iPhone 客户端（Obsidian Dark Cinema）

为 iPhone（iOS 17.0+）全新设计的原生 SwiftUI + `MPVKit`（libmpv + FFmpeg + VideoToolbox + MoltenVK）全功能客户端，与 Android 端及桌面端独立维护，通过独立局域网固定证书 HTTPS（TCP `18445`）直连 Mac 端析微影策。

## 核心特性

- **Obsidian Dark Cinema 全新视觉体系**：深炭黑基底（`#09090B`）+ 暖琥珀投影金（`#E5A93C`）+ 衬线电影标题与半透明浮动五栏 Dock（`放映 · 片库 · 探索 · 片单 · 控制台`）。
- **MPVKit 全格式原生播放器**：直放 MKV / MP4 / MOV / AVI / WMV / FLV / TS / HEVC 等原片，硬解 + 双语外挂 SRT（独立正向浮层，画面旋转不跟着转）+ 内封音轨/字幕切换 + 手势调亮度/音量/进度 + 90° 逆时针旋转 + 倍速 + 章节/断点书签跳转 + 进度自动回写。
- **4 MiB 分块磁盘缓存代理与整片预缓存**：内置回环代理（`127.0.0.1` 随机令牌），经 TLS 证书固定会话按块缓存（LRU 上限 6 GiB），支持高码率预读、实测网速与缓存命中遥测，以及详情页一键「先缓存整片」。
- **完整片库与多维体验**：视频海报墙/列表、智能视图/保存视图、组合筛选与「手气不错」加权随机、完整图片库与双指缩放看图、原生暗色 Apple MapKit 照片地图、人物与作品集下钻、全量详情与资料/评分/标签/人物/作品集/笔记编辑、统一多维检索（文件/台词字幕直跳/画面/语义/以图搜帧）、随心刷（Short Feed）+ 画廊 + 缩放媒体墙、想看/榜单/已看笔记/待播队列/月度回顾与片库洞察。
- **Mac 远程控制台**：实时任务中心（SSE 进度、取消、等待空闲立即运行、一键触发扫描/技术补全/AI 打标/人脸/语义与场景索引/单片字幕与超分）、Prowlarr BT 资源搜索/MediaInfo 与截图详情/选文件提交至 Mac qBittorrent 与统一下载队列、Mac 桌面端遥控播放与推送待播、回收站恢复（移动端不提供永久删除）。
- **免费 Apple ID 侧载友好**：单 Target（无 App Groups、无远程推送），仅占 1 个 App ID，覆盖续签不丢 Keychain 配对信息与本地缓存。

## 一键构建未签名 `.ipa`

```bash
bash ios/build_ipa.sh
# 产物：ios/out/CineInsight.ipa
```

可选参数：
- `--bundle-id com.yourname.cineinsight`：构建时自定义 Bundle ID
- `--simulator`：仅验证 iOS 模拟器编译

## 安装到 iPhone（无需 $99 开发者账号）

### 方式一：Xcode 直装（已插线连接 Mac 时最快）

1. 打开工程：`open ios/CineInsight.xcodeproj`
2. 顶部菜单 `Xcode → Settings → Accounts`，点左下角 `+` 登录你的免费 Apple ID。
3. 左侧选中 `CineInsight` Target → `Signing & Capabilities`：
   - 勾选 `Automatically manage signing`
   - `Team` 选择你的免费个人账号（Personal Team）
   - 若提示 Bundle Identifier 已被占用，将 `com.cineinsight.ios` 改为任意唯一标识（如 `com.<你的名字>.cineinsight`）
4. 顶部设备栏选中你的 iPhone，按 `⌘R` 编译并直接安装到手机。
5. 首次在手机打开前，前往 iPhone「设置 → 通用 → VPN 与设备管理」信任你的 Apple ID 开发者证书（如提示开启开发者模式，在「隐私与安全性 → 开发者模式」开启后重启即可）。

### 方式二：AltStore / SideStore / Sideloadly 侧载 `.ipa`

- 直接将 [ios/out/CineInsight.ipa](out/CineInsight.ipa) 导入 **AltStore / SideStore / Sideloadly** 使用免费 Apple ID 签名安装。
- 推荐在常驻运行的 Mac 上开启 **AltServer**，同一 Wi-Fi 下自动后台 7 天续签；覆盖续签时保持同一 Apple ID 与 Bundle ID，配对信息与缓存不会丢失。

## 首次扫码配对

1. 先更新并运行新版 Mac 桌面端（`bash scripts/build_and_install_app.sh`）。
2. 在 Mac 端打开「设置 → 手机端浏览」，确保开启「开启手机端访问」（桌面端会自动在 TCP `18445` 启动独立自签名 TLS 服务并展示 **iOS 客户端配对二维码**）。
3. 打开 iPhone 端「析微影策」，扫描桌面二维码即可自动锁定证书指纹并完成配对；若设置了访问 PIN，随后输入 PIN 即可进入。
4. 以后如果家里路由器给 Mac 换了局域网 IP，无需重新配对，直接在「控制台 → 连接状态卡」里修改 Mac IP 即可。
