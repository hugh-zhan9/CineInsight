import SwiftUI

/// Obsidian Mac Command Deck: Connection & Cache, Remote Control, Task Center, BT/Downloads, and Mac Trash.
struct ConsoleView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @State private var manuallySelectedMac = false

    var body: some View {
        if fleet.mode == .merged {
            VStack(spacing: 0) {
                macPicker
                MergedStatusBanner()
                    .padding(.horizontal, 16)
                ConsoleMacContent()
                    .id(ObjectIdentifier(api))
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .onAppear { selectOnlineMacIfNeeded() }
            .onChange(of: fleet.mergedStatusIssues) { _, _ in selectOnlineMacIfNeeded() }
            .onChange(of: fleet.onlineActiveSessions.map(\.macID)) { _, _ in selectOnlineMacIfNeeded() }
            .onDisappear { manuallySelectedMac = false }
        } else {
            ConsoleMacContent()
        }
    }

    private func selectOnlineMacIfNeeded() {
        guard router.selectedTab == .console, !manuallySelectedMac,
              let current = fleet.currentSession, !current.api.isConnected,
              current.api.lastError != nil, !current.api.pinRequired,
              let online = fleet.onlineActiveSessions.first else { return }
        let offlineName = fleet.displayName(for: current.macID) ?? "Mac"
        let onlineName = fleet.displayName(for: online.macID) ?? "Mac"
        fleet.switchToMac(online.macID)
        router.showToast("\(offlineName) 离线，控制台已切到 \(onlineName)")
    }

    private var macPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(fleet.pairedMacs, id: \.macID) { mac in
                    let session = fleet.session(for: mac.macID)
                    let selected = mac.macID == fleet.currentMacID
                    let locked = session?.api.pinRequired == true
                    let connected = session?.api.isConnected == true
                    let failed = session?.api.lastError != nil
                    Button {
                        manuallySelectedMac = true
                        fleet.switchToMac(mac.macID)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(mac.serverName.isEmpty ? "Mac" : mac.serverName)
                                .font(CinemaTheme.cardTitle(13))
                                .lineLimit(1)
                            if locked {
                                Label("需要 PIN", systemImage: "lock.fill")
                            } else if connected {
                                Label("已连接", systemImage: "wifi")
                            } else if failed {
                                Label("未连接", systemImage: "wifi.slash")
                            } else {
                                Label("连接中", systemImage: "ellipsis")
                            }
                        }
                        .font(CinemaTheme.caption(10))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .cinemaPill(active: selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}

private struct ConsoleMacContent: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(LocalMediaProxy.self) private var mediaProxy: LocalMediaProxy?

    enum DownloadSubTab: Int, CaseIterable, Identifiable {
        case search = 0
        case queue = 1

        var id: Int { rawValue }
        var title: String { rawValue == 0 ? "资源搜索" : "下载队列" }
    }

    enum TrashKind: String, CaseIterable, Identifiable {
        case video = "video"
        case image = "image"

        var id: String { rawValue }
        var title: String { rawValue == "video" ? "视频" : "图片" }
    }

    // MARK: - Connection & Cache
    @State private var cacheBytes: Int64 = 0
    @State private var isPinging: Bool = false
    @State private var showEditIPAlert: Bool = false
    @State private var editIPText: String = ""
    @State private var showUnpairConfirm: Bool = false

    // MARK: - Remote Control & Queue
    @State private var queueState: QueueResponse?
    @State private var isControllingRemote: Bool = false

    // MARK: - Task Center
    @State private var tasksResponse: TasksResponse?
    @State private var isLoadingTasks: Bool = false
    @State private var showIdleTasks: Bool = false
    @State private var runningActionKey: String?

    // MARK: - BT Search & Downloads
    @State private var downloadSubTab: DownloadSubTab = .search
    @State private var btStatus: BTStatusResponse?
    @State private var btSearchQuery: String = ""
    @State private var selectedIndexerIDs: Set<Int> = []
    @State private var btResults: [BTSearchResult] = []
    @State private var isSearchingBT: Bool = false
    @State private var activeBTDetailTarget: BTSearchResult?
    @State private var downloads: DownloadsResponse?
    @State private var isLoadingDownloads: Bool = false

    // MARK: - Trash Center
    @State private var trashKind: TrashKind = .video
    @State private var trashItems: [TrashItem] = []
    @State private var selectedTrashIDs: Set<Int> = []
    @State private var isLoadingTrash: Bool = false

    init() {}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                connectionAndCacheCard
                macRemoteControlCard
                taskCenterCard
                btAndDownloadsCard
                trashCenterCard
            }
            .padding(16)
            .padding(.bottom, 104)
        }
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .navigationTitle("Mac 控制台")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await refreshAll()
        }
        .task {
            refreshCacheSize()
            await refreshAll()
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            Task { await loadTrash() }
        }
        .alert("修改 Mac 局域网 IP", isPresented: $showEditIPAlert) {
            TextField("例如 192.168.1.100", text: $editIPText)
                .keyboardType(.URL)
            Button("保存并测速") {
                api.updateHost(editIPText)
                Task { await runPing() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("用于更新局域网 IP，无需重新配对。离网时自动经 Tailscale 连接。")
        }
        .confirmationDialog(
            "移除「\(api.pairing.serverName.isEmpty ? "这台 Mac" : api.pairing.serverName)」？",
            isPresented: $showUnpairConfirm,
            titleVisibility: .visible
        ) {
            Button("移除这台 Mac", role: .destructive) {
                fleet.removeMac(api.macID)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会删除这台 Mac 在手机上的缩略图和离线视频缓存，之后需要重新扫码才能再连。")
        }
        .sheet(item: $activeBTDetailTarget) { item in
            BTResourceDetailSheet(result: item) {
                downloadSubTab = .queue
                Task { await loadDownloads() }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - 1. Mac Connection & Cache Card

    private var connectionAndCacheCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(api.isConnected ? CinemaTheme.emerald : CinemaTheme.crimson)
                            .frame(width: 9, height: 9)
                        Text(api.pairing.serverName.isEmpty ? "Mac" : api.pairing.serverName)
                            .font(CinemaTheme.sectionTitle(18))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }

                    let pairing = api.pairing
                    let currentHost = api.activeHost
                    let isTailscale = pairing.tailnetHosts.contains(currentHost)
                    Text("\(isTailscale ? "Tailscale" : "局域网") · \(currentHost):\(pairing.port)")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(isTailscale ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                }

                Spacer()

                Button {
                    Task { await runPing() }
                } label: {
                    HStack(spacing: 5) {
                        if isPinging {
                            ProgressView().controlSize(.mini).tint(CinemaTheme.amber)
                        } else {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(api.latencyMs.map { "\($0) ms" } ?? (api.isConnected ? "在线" : "离线"))
                            .font(CinemaTheme.metadata(11.5))
                    }
                    .foregroundStyle(api.isConnected ? CinemaTheme.emerald : CinemaTheme.crimson)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background((api.isConnected ? CinemaTheme.emerald : CinemaTheme.crimson).opacity(0.14))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            let pairing = api.pairing
            HStack(spacing: 8) {
                let fp = pairing.fingerprint
                let shortFP = fp.count > 12 ? "\(fp.prefix(6))…\(fp.suffix(6))" : fp
                HStack(spacing: 5) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(CinemaTheme.emerald)
                    Text(shortFP)
                        .font(CinemaTheme.metadata(11))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())

                Spacer()

                Button {
                    editIPText = pairing.host
                    showEditIPAlert = true
                } label: {
                    Label("改 IP", systemImage: "pencil")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amberBright)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.amber.opacity(0.14))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(CinemaTheme.hairline)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("本地播放缓存")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    Text(MediaFormatting.fileSizeString(bytes: cacheBytes))
                        .font(CinemaTheme.metadata(15))
                        .fontWeight(.semibold)
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }

                Spacer()

                Button {
                    clearPlayCache()
                } label: {
                    Text("清理播放缓存")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amberBright)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(cacheBytes == 0)
            }

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        router.showMacSwitcherSheet = true
                    } label: {
                        Label(
                            fleet.pairedMacs.count > 1 ? "切换 Mac (\(fleet.pairedMacs.count))" : "切换 Mac",
                            systemImage: "arrow.left.arrow.right"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amberBright)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(CinemaTheme.amber.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        router.showPairingSheet = true
                    } label: {
                        Label("重新扫码配对", systemImage: "qrcode.viewfinder")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showUnpairConfirm = true
                } label: {
                    Label("移除这台 Mac", systemImage: "trash")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.crimson)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(CinemaTheme.crimson.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .cinemaCard()
    }

    // MARK: - 2. Mac Desktop Remote Control

    private var macRemoteControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(
                title: "Mac 桌面遥控",
                subtitle: remoteSubtitle,
                actionTitle: "查看队列",
                actionIcon: "list.bullet"
            ) {
                router.selectedTab = .lists
            }

            if let current = queueState?.items.first(where: { $0.isCurrent || $0.id == queueState?.currentEntryID }) {
                HStack(spacing: 10) {
                    PinnedAsyncImage(path: current.effectiveThumbPath, contentMode: .fill)
                        .frame(width: 64, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.title.isEmpty ? "视频 #\(current.videoID)" : current.title)
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)
                        Text("队列共 \(queueState?.items.count ?? 0) 项 · \(queueState?.player.isEmpty == false ? (queueState?.player ?? "") : "默认播放器")")
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    Spacer()
                }
                .padding(10)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
            }

            HStack(spacing: 10) {
                remoteButton(
                    icon: queueState?.status == "paused" ? "play.fill" : "pause.fill",
                    title: "暂停/继续",
                    tint: CinemaTheme.amber
                ) {
                    Task { await sendRemoteControl("toggle") }
                }

                remoteButton(
                    icon: "forward.end.fill",
                    title: "下一部",
                    tint: CinemaTheme.inkPrimary
                ) {
                    Task { await sendRemoteControl("next") }
                }

                remoteButton(
                    icon: "stop.fill",
                    title: "停止播放",
                    tint: CinemaTheme.crimson
                ) {
                    Task { await sendRemoteControl("stop") }
                }
            }
            .disabled(isControllingRemote)
        }
        .padding(14)
        .cinemaCard()
    }

    private var remoteSubtitle: String? {
        guard let q = queueState else { return nil }
        let statusText = q.status.isEmpty ? "空闲" : q.status
        return "\(statusText) · 待播 \(q.items.count)"
    }

    private func remoteButton(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(CinemaTheme.caption(11))
                    .foregroundStyle(CinemaTheme.inkPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                    .stroke(CinemaTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Task Center

    private var taskCenterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "任务中心",
                subtitle: taskSummarySubtitle,
                actionTitle: "刷新",
                actionIcon: "arrow.clockwise"
            ) {
                Task { await loadTasks() }
            }

            if let tasks = tasksResponse?.tasks, !tasks.isEmpty {
                let activeTasks = tasks.filter(\.isAttentionNeeded)
                let idleTasks = tasks.filter { !$0.isAttentionNeeded }

                if !activeTasks.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(activeTasks) { task in
                            taskRow(task)
                        }
                    }
                }

                if !idleTasks.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showIdleTasks.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(activeTasks.isEmpty ? "全部 \(idleTasks.count) 项空闲" : "其余 \(idleTasks.count) 项空闲")
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                            Spacer()
                            Image(systemName: showIdleTasks ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(CinemaTheme.inkMuted)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(CinemaTheme.surfaceElevated.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if showIdleTasks {
                        VStack(spacing: 8) {
                            ForEach(idleTasks) { task in
                                taskRow(task)
                            }
                        }
                    }
                }
            } else if isLoadingTasks {
                HStack {
                    Spacer()
                    ProgressView().tint(CinemaTheme.amber)
                    Spacer()
                }
                .padding(.vertical, 16)
            }

            Divider().overlay(CinemaTheme.hairline)

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 8
            ) {
                ForEach(quickCommands, id: \.key) { cmd in
                    Button {
                        Task { await triggerCommand(key: cmd.key, title: cmd.title) }
                    } label: {
                        HStack(spacing: 8) {
                            if runningActionKey == cmd.key {
                                ProgressView().controlSize(.mini).tint(CinemaTheme.amber)
                            } else {
                                Image(systemName: cmd.icon)
                                    .font(.system(size: 13))
                                    .foregroundStyle(CinemaTheme.amber)
                            }
                            Text(cmd.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                                .stroke(CinemaTheme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(runningActionKey != nil)
                }
            }
        }
        .padding(14)
        .cinemaCard()
    }

    private var taskSummarySubtitle: String? {
        guard let res = tasksResponse else { return nil }
        if res.activeCount == 0 && res.failedCount == 0 { return nil }
        return res.failedCount > 0
            ? "运行中 \(res.activeCount) · 失败 \(res.failedCount)"
            : "运行中 \(res.activeCount)"
    }

    private var quickCommands: [(key: String, title: String, icon: String)] {
        [
            ("scan_videos", "扫描视频", "film.stack"),
            ("scan_images", "扫描图片", "photo.on.rectangle"),
            ("technical_backfill", "技术探测", "wrench.and.screwdriver"),
            ("ai_tagging", "AI 视频打标", "sparkles"),
            ("image_ai_tagging", "AI 图片打标", "wand.and.stars"),
            ("face_analysis", "人脸分析", "person.crop.circle"),
            ("semantic_index", "语义索引", "brain.head.profile"),
            ("scene_index", "场景索引", "camera.viewfinder"),
            ("phash", "感知哈希", "square.grid.3x3"),
            ("local_metadata", "本地元数据", "doc.text.magnifyingglass"),
        ]
    }

    private func taskRow(_ task: BackgroundTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(taskStatusColor(task.status))
                    .frame(width: 7, height: 7)

                Text(task.name.isEmpty ? task.key : task.name)
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                Spacer()

                Text(task.statusLabel)
                    .font(CinemaTheme.caption(10.5))
                    .foregroundStyle(taskStatusColor(task.status))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(taskStatusColor(task.status).opacity(0.14))
                    .clipShape(Capsule())
            }

            if task.isRunning || task.progress > 0 {
                HStack {
                    if !task.message.isEmpty {
                        Text(task.message)
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                    } else if !task.waitReason.isEmpty {
                        Text(task.waitReason)
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.amberBright)
                            .lineLimit(1)
                    }
                    Spacer()
                    if task.total > 0 {
                        Text("\(task.processed) / \(task.total)")
                            .font(CinemaTheme.metadata(11))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    } else if task.progress > 0 {
                        Text(String(format: "%.0f%%", min(100, task.progress * (task.progress <= 1 ? 100 : 1))))
                            .font(CinemaTheme.metadata(11))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                }
                let normalized = task.progress > 1 ? task.progress / 100.0 : task.progress
                CinemaProgressBar(progress: normalized, height: 3.5)
            }

            HStack {
                Spacer()
                if task.isRunning && task.cancellable {
                    Button("取消") {
                        Task { await cancelTask(task) }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.crimson)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(CinemaTheme.crimson.opacity(0.14))
                    .clipShape(Capsule())
                } else if task.status == "waiting" || task.status == "idle" {
                    Button("立即运行") {
                        Task { await runGatedTaskNow(task) }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.canvas)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(CinemaTheme.amber)
                    .clipShape(Capsule())
                }
            }
        }
        .padding(10)
        .background(CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
    }

    private func taskStatusColor(_ status: String) -> Color {
        switch status.lowercased() {
        case "running", "active": return CinemaTheme.amberBright
        case "completed", "done", "succeeded": return CinemaTheme.emerald
        case "failed", "error": return CinemaTheme.crimson
        case "waiting", "queued": return CinemaTheme.terracotta
        default: return CinemaTheme.inkSecondary
        }
    }

    // MARK: - 4. BT / Prowlarr & Downloads

    private var btAndDownloadsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "资源搜索与下载",
                subtitle: btStatusSubtitle
            )

            HStack(spacing: 6) {
                ForEach(DownloadSubTab.allCases) { item in
                    let active = downloadSubTab == item
                    Button {
                        downloadSubTab = item
                        if item == .queue {
                            Task { await loadDownloads() }
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .cinemaPill(active: active)
                    }
                    .buttonStyle(.plain)
                }
            }

            if downloadSubTab == .search {
                prowlarrSearchSection
            } else {
                downloadsQueueSection
            }
        }
        .padding(14)
        .cinemaCard()
    }

    private var btStatusSubtitle: String? {
        guard let st = btStatus else { return nil }
        if st.activeCount == 0 && st.downloadSpeedBytes == 0 { return nil }
        let dl = MediaFormatting.speedString(bytesPerSecond: st.downloadSpeedBytes)
        return "活跃 \(st.activeCount) · \(dl)"
    }

    private var prowlarrSearchSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("搜索种子资源…", text: $btSearchQuery)
                    .font(.system(size: 13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await performBTSearch() }
                    }

                Button {
                    Task { await performBTSearch() }
                } label: {
                    HStack(spacing: 4) {
                        if isSearchingBT {
                            ProgressView().controlSize(.mini).tint(CinemaTheme.canvas)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                        Text("搜索")
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.canvas)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(CinemaTheme.amber)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(btSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearchingBT)
            }

            if let indexers = btStatus?.indexers, !indexers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            selectedIndexerIDs.removeAll()
                        } label: {
                            Text("全部索引器")
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .cinemaPill(active: selectedIndexerIDs.isEmpty)
                        }
                        .buttonStyle(.plain)

                        ForEach(indexers.filter(\.enabled)) { idx in
                            let active = selectedIndexerIDs.contains(idx.id)
                            Button {
                                if active {
                                    selectedIndexerIDs.remove(idx.id)
                                } else {
                                    selectedIndexerIDs.insert(idx.id)
                                }
                            } label: {
                                Text(idx.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .cinemaPill(active: active)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if btResults.isEmpty {
                Text(btStatus?.prowlarrReady == false ? "Mac 端未配置 Prowlarr" : "输入关键词搜索资源")
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.vertical, 8)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(btResults) { item in
                        Button {
                            activeBTDetailTarget = item
                        } label: {
                            HStack(spacing: 10) {
                                PinnedAsyncImage(path: "/api/ios/v1/bt/poster/\(item.token)", contentMode: .fill) {
                                    ZStack {
                                        CinemaTheme.surface
                                        Image(systemName: "arrow.down.circle")
                                            .foregroundStyle(CinemaTheme.inkMuted)
                                    }
                                }
                                .frame(width: 48, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title)
                                        .font(CinemaTheme.cardTitle(13))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(2)

                                    HStack(spacing: 8) {
                                        if !item.indexerName.isEmpty {
                                            Text(item.indexerName)
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(CinemaTheme.amberBright)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(CinemaTheme.amber.opacity(0.14))
                                                .clipShape(Capsule())
                                        }
                                        Text(item.formattedSize)
                                            .font(CinemaTheme.metadata(11))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                        Text("做种 \(item.seeders)")
                                            .font(CinemaTheme.metadata(11))
                                            .foregroundStyle(CinemaTheme.emerald)
                                        if item.alreadyInLibrary {
                                            Text("已在片库")
                                                .font(CinemaTheme.caption(10))
                                                .foregroundStyle(CinemaTheme.amber)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(10)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var downloadsQueueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                Button("刷新列表") {
                    Task { await loadDownloads() }
                }
                .font(CinemaTheme.caption(11.5))
                .foregroundStyle(CinemaTheme.amber)
            }

            if isLoadingDownloads && downloads == nil {
                HStack {
                    Spacer()
                    ProgressView().tint(CinemaTheme.amber)
                    Spacer()
                }
                .padding(.vertical, 20)
            } else if let dl = downloads {
                if dl.btTasks.isEmpty && dl.browserDownloads.isEmpty {
                    Text("暂无下载任务")
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.vertical, 10)
                }

                ForEach(dl.btTasks) { task in
                    btTaskRow(task)
                }

                ForEach(dl.browserDownloads) { item in
                    browserDownloadRow(item)
                }
            }
        }
    }

    private func btTaskRow(_ task: BTTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(task.title.isEmpty ? task.id : task.title)
                    .font(CinemaTheme.cardTitle(13))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)
                Spacer()
                Text(task.status)
                    .font(CinemaTheme.caption(10.5))
                    .foregroundStyle(CinemaTheme.amberBright)
            }

            HStack {
                Text(task.formattedSize)
                    .font(CinemaTheme.metadata(11))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Spacer()
                Text(task.formattedDownloadSpeed)
                    .font(CinemaTheme.metadata(11))
                    .foregroundStyle(CinemaTheme.emerald)
                Text(String(format: "%.0f%%", min(100, task.progress * (task.progress <= 1 ? 100 : 1))))
                    .font(CinemaTheme.metadata(11))
                    .foregroundStyle(CinemaTheme.amberBright)
            }

            CinemaProgressBar(progress: task.progress > 1 ? task.progress / 100.0 : task.progress, height: 3.5)

            if !task.error.isEmpty {
                Text(task.error)
                    .font(CinemaTheme.caption(11))
                    .foregroundStyle(CinemaTheme.crimson)
            }

            HStack(spacing: 8) {
                let isPaused = task.status.lowercased().contains("pause") || task.status.lowercased() == "stopped"
                Button(isPaused ? "继续" : "暂停") {
                    Task {
                        await controlBTTask(task, action: isPaused ? "resume" : "pause")
                    }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(CinemaTheme.amberBright)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(CinemaTheme.amber.opacity(0.14))
                .clipShape(Capsule())

                Button("删除") {
                    Task { await controlBTTask(task, action: "delete") }
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(CinemaTheme.crimson)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(CinemaTheme.crimson.opacity(0.14))
                .clipShape(Capsule())
            }
        }
        .padding(10)
        .background(CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
    }

    private func browserDownloadRow(_ item: BrowserDownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(item.title.isEmpty ? item.url : item.title)
                    .font(CinemaTheme.cardTitle(13))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)
                Spacer()
                if item.status.lowercased().contains("dup") || item.videoID != nil {
                    Text("疑似重复")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CinemaTheme.terracotta)
                        .clipShape(Capsule())
                }
            }

            HStack {
                Text(item.status)
                    .font(CinemaTheme.caption(11))
                    .foregroundStyle(CinemaTheme.amberBright)
                Spacer()
                Text(item.formattedSize)
                    .font(CinemaTheme.metadata(11))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Text(item.formattedSpeed)
                    .font(CinemaTheme.metadata(11))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }

            CinemaProgressBar(progress: item.progress > 1 ? item.progress / 100.0 : item.progress, height: 3)

            HStack(spacing: 8) {
                browserActionButton("取消", color: CinemaTheme.crimson) {
                    Task { await performBrowserAction(item, action: "cancel") }
                }
                browserActionButton("重试", color: CinemaTheme.amberBright) {
                    Task { await performBrowserAction(item, action: "retry") }
                }
                browserActionButton("重新导入", color: CinemaTheme.emerald) {
                    Task { await performBrowserAction(item, action: "reimport") }
                }
                if item.videoID != nil || item.status.lowercased().contains("dup") {
                    browserActionButton("忽略重复", color: CinemaTheme.inkSecondary) {
                        Task { await performBrowserAction(item, action: "dismiss_duplicate") }
                    }
                }
            }
        }
        .padding(10)
        .background(CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
    }

    private func browserActionButton(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(color.opacity(0.14))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 5. Mac Trash Center

    private var trashCenterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            let totalSize = trashItems.reduce(Int64(0)) { $0 + $1.size }
            CinemaSectionHeader(
                title: "回收站中心",
                subtitle: "共 \(trashItems.count) 项 · \(MediaFormatting.fileSizeString(bytes: totalSize))",
                actionTitle: selectedTrashIDs.isEmpty ? "刷新" : "恢复选中 (\(selectedTrashIDs.count))",
                actionIcon: selectedTrashIDs.isEmpty ? "arrow.clockwise" : "arrow.uturn.backward"
            ) {
                if selectedTrashIDs.isEmpty {
                    Task { await loadTrash() }
                } else {
                    Task { await restoreSelectedTrash(ids: Array(selectedTrashIDs)) }
                }
            }

            HStack(spacing: 8) {
                ForEach(TrashKind.allCases) { kind in
                    Button {
                        trashKind = kind
                        selectedTrashIDs.removeAll()
                        Task { await loadTrash() }
                    } label: {
                        Text(kind.title)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .cinemaPill(active: trashKind == kind)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isLoadingTrash && trashItems.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().tint(CinemaTheme.amber)
                    Spacer()
                }
                .padding(.vertical, 20)
            } else if trashItems.isEmpty {
                Text("暂无已移除的\(trashKind.title)")
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.vertical, 8)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(trashItems) { item in
                        let selected = selectedTrashIDs.contains(item.id)
                        HStack(spacing: 10) {
                            Button {
                                if selected {
                                    selectedTrashIDs.remove(item.id)
                                } else {
                                    selectedTrashIDs.insert(item.id)
                                }
                            } label: {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(selected ? CinemaTheme.amber : CinemaTheme.inkMuted)
                            }
                            .buttonStyle(.plain)

                            if !item.thumbPath.isEmpty {
                                PinnedAsyncImage(path: item.thumbPath, contentMode: .fill)
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title.isEmpty ? "#\(item.id)" : item.title)
                                    .font(CinemaTheme.cardTitle(13))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .lineLimit(1)
                                Text("\(item.formattedSize) · \(item.deletedAt)")
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button("恢复") {
                                Task { await restoreSelectedTrash(ids: [item.id]) }
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(CinemaTheme.amber)
                            .clipShape(Capsule())
                        }
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    }
                }
            }
        }
        .padding(14)
        .cinemaCard()
    }

    // MARK: - Actions & Networking

    private func refreshAll() async {
        async let p: () = runPing()
        async let q: () = loadQueue()
        async let t: () = loadTasks()
        async let bt: () = loadBTStatus()
        async let dl: () = loadDownloads()
        async let tr: () = loadTrash()
        _ = await (p, q, t, bt, dl, tr)
    }

    private func refreshCacheSize() {
        if let mediaProxy {
            cacheBytes = mediaProxy.totalCacheBytes()
            return
        }
        let cacheRoot = LocalMediaProxy.macCacheDirectory(forMacID: api.macID)
        guard let enumerator = FileManager.default.enumerator(at: cacheRoot, includingPropertiesForKeys: [.fileSizeKey]) else {
            cacheBytes = 0
            return
        }
        var sum: Int64 = 0
        for case let url as URL in enumerator {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                sum += Int64(size)
            }
        }
        cacheBytes = sum
    }

    private func clearPlayCache() {
        if let mediaProxy {
            mediaProxy.clearAllCache()
        } else {
            LocalMediaProxy.removeDiskCache(forMacID: api.macID)
        }
        cacheBytes = 0
        router.showToast("已清理本地播放缓存")
    }

    private func runPing() async {
        isPinging = true
        defer { isPinging = false }
        _ = try? await api.ping()
    }

    private func loadQueue() async {
        if let q = try? await api.fetchQueue() {
            queueState = q
        }
    }

    private func sendRemoteControl(_ action: String) async {
        isControllingRemote = true
        defer { isControllingRemote = false }
        do {
            try await api.remoteControl(
                action: action,
                token: queueState?.activeToken.isEmpty == false ? queueState?.activeToken : nil,
                revision: queueState?.revision
            )
            router.showToast("已发送桌面遥控指令")
            await loadQueue()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadTasks() async {
        isLoadingTasks = true
        defer { isLoadingTasks = false }
        if let res = try? await api.fetchTasks() {
            tasksResponse = res
        }
    }

    private func triggerCommand(key: String, title: String) async {
        runningActionKey = key
        defer { runningActionKey = nil }
        do {
            try await api.triggerTaskAction(TaskActionRequest(taskKey: key, action: key))
            router.showToast("已触发「\(title)」")
            await loadTasks()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func cancelTask(_ task: BackgroundTaskItem) async {
        do {
            try await api.triggerTaskAction(TaskActionRequest(taskKey: task.key, action: "cancel"))
            router.showToast("已取消任务")
            await loadTasks()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func runGatedTaskNow(_ task: BackgroundTaskItem) async {
        do {
            try await api.triggerTaskAction(TaskActionRequest(taskKey: task.key, action: "run_gated_now"))
            router.showToast("已立即启动「\(task.name.isEmpty ? task.key : task.name)」")
            await loadTasks()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadBTStatus() async {
        if let st = try? await api.fetchBTStatus() {
            btStatus = st
        }
    }

    private func performBTSearch() async {
        let trimmed = btSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearchingBT = true
        defer { isSearchingBT = false }
        do {
            let res = try await api.searchBT(query: trimmed, indexerIDs: Array(selectedIndexerIDs))
            btResults = res.items
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadDownloads() async {
        isLoadingDownloads = true
        defer { isLoadingDownloads = false }
        if let dl = try? await api.fetchDownloads() {
            downloads = dl
        }
    }

    private func controlBTTask(_ task: BTTaskItem, action: String) async {
        do {
            _ = try await api.controlBT(
                BTControlRequest(
                    taskID: task.id,
                    action: action,
                    deleteFiles: action == "delete" ? false : nil,
                    revision: task.revision
                )
            )
            router.showToast("已执行 \(action)")
            await loadDownloads()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func performBrowserAction(_ item: BrowserDownloadItem, action: String) async {
        do {
            try await api.browserDownloadAction(id: item.id, action: action, videoID: item.videoID)
            router.showToast("已执行下载操作")
            await loadDownloads()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadTrash() async {
        isLoadingTrash = true
        defer { isLoadingTrash = false }
        if let res = try? await api.fetchTrash(kind: trashKind.rawValue, limit: 100) {
            trashItems = res.items
        }
    }

    private func restoreSelectedTrash(ids: [Int]) async {
        guard !ids.isEmpty else { return }
        do {
            try await api.restoreTrash(kind: trashKind.rawValue, ids: ids)
            selectedTrashIDs.subtract(ids)
            router.markRestored(kind: trashKind.rawValue, ids: ids, macID: api.macID)
            router.showToast("已恢复 \(ids.count) 项到片库")
            await loadTrash()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - BT Resource Detail & File Selection Sheet

private struct BTResourceDetailSheet: View {
    let result: BTSearchResult
    let onSubmitted: () -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var detail: BTResourceDetail?
    @State private var selectedFileIndexes: Set<Int> = []
    @State private var isLoading: Bool = true
    @State private var isSubmitting: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 12) {
                        PinnedAsyncImage(path: "/api/ios/v1/bt/poster/\(result.token)", contentMode: .fill) {
                            CinemaTheme.surfaceElevated
                        }
                        .frame(width: 72, height: 102)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 6) {
                            Text(detail?.title ?? result.title)
                                .font(CinemaTheme.cardTitle(15))
                                .foregroundStyle(CinemaTheme.inkPrimary)

                            HStack(spacing: 8) {
                                Text(result.indexerName)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                Text(result.formattedSize)
                                    .font(CinemaTheme.metadata(11.5))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                Text("做种 \(result.seeders) / 下载 \(result.leechers)")
                                    .font(CinemaTheme.metadata(11.5))
                                    .foregroundStyle(CinemaTheme.emerald)
                            }

                            if !result.publishDate.isEmpty {
                                Text(result.publishDate)
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                        }
                    }

                    if let overview = detail?.overview, !overview.isEmpty {
                        Text(overview)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineSpacing(3)
                            .padding(12)
                            .cinemaCard()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("文件清单")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            if let files = detail?.files, !files.isEmpty {
                                Button(selectedFileIndexes.count == files.count ? "全不选" : "全选") {
                                    if selectedFileIndexes.count == files.count {
                                        selectedFileIndexes.removeAll()
                                    } else {
                                        selectedFileIndexes = Set(files.map(\.index))
                                    }
                                }
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.amber)
                            }
                        }

                        if isLoading {
                            HStack {
                                Spacer()
                                ProgressView("解析种子文件清单…")
                                    .tint(CinemaTheme.amber)
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                Spacer()
                            }
                            .padding(.vertical, 18)
                        } else if let files = detail?.files, !files.isEmpty {
                            ForEach(files) { file in
                                let checked = selectedFileIndexes.contains(file.index)
                                Button {
                                    if checked {
                                        selectedFileIndexes.remove(file.index)
                                    } else {
                                        selectedFileIndexes.insert(file.index)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 17))
                                            .foregroundStyle(checked ? CinemaTheme.amber : CinemaTheme.inkMuted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(file.name)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(CinemaTheme.inkPrimary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Text(file.formattedSize)
                                                .font(CinemaTheme.metadata(11))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(10)
                                    .background(CinemaTheme.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            Text("未返回详细文件列表，可直接提交整包下载。")
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                    .padding(12)
                    .cinemaCard()

                    Button {
                        Task { await submitDownload() }
                    } label: {
                        HStack(spacing: 8) {
                            if isSubmitting {
                                ProgressView().controlSize(.small).tint(CinemaTheme.canvas)
                            } else {
                                Image(systemName: "arrow.down.to.line.circle.fill")
                            }
                            Text("获取文件清单并下载到 Mac")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmitting)
                }
                .padding(16)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("资源详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await loadDetail()
        }
    }

    private func loadDetail() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await api.fetchBTDetail(token: result.token)
            detail = fetched
            selectedFileIndexes = Set(fetched.files.filter(\.selected).map(\.index))
            if selectedFileIndexes.isEmpty {
                selectedFileIndexes = Set(fetched.files.map(\.index))
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func submitDownload() async {
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            _ = try? await api.previewBT(token: result.token)
            let req = BTSubmitRequest(
                token: result.token,
                selectedFileIndexes: selectedFileIndexes.isEmpty ? nil : Array(selectedFileIndexes).sorted()
            )
            _ = try await api.submitBT(req)
            router.showToast("已提交下载任务到 Mac qBittorrent")
            onSubmitted()
            dismiss()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}
