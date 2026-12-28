import SwiftUI

enum InboxSubTab: String, CaseIterable, Identifiable {
    case aiTags = "AI 标签待审"
    case cleanup = "重复清理"
    case lossless = "无损瘦身"
    case tasks = "后台任务"
    case trash = "废纸篓"
    var id: String { rawValue }
}

struct InboxTasksView: View {
    @Environment(AppState.self) private var appState

    @State private var activeTab: InboxSubTab = .aiTags

    // Global AI Tag Candidates (Video + Photo)
    @State private var aiTagScope: String = "video"
    @State private var pendingVideoTags: [AITagCandidateItem] = []
    @State private var pendingImageTags: [ImageAITagCandidateItem] = []
    @State private var videoPendingTotal: Int = 0
    @State private var imagePendingTotal: Int = 0
    @State private var pendingTotal: Int = 0
    @State private var selectedVideoCandidateIDs: Set<Int> = []
    @State private var selectedImageCandidateIDs: Set<Int> = []
    @State private var isMutatingInbox = false
    @State private var didAutoSelectTagScope = false

    // Background Tasks
    @State private var tasks: [BackgroundTaskItem] = []

    // Trash
    @State private var trashKind: String = "video"
    @State private var trashItems: [TrashItem] = []

    @State private var isLoading = false

    private var activeScopeCandidateIDs: [Int] {
        aiTagScope == "image" ? pendingImageTags.map(\.id) : pendingVideoTags.map(\.id)
    }

    private var activeScopeSelectedIDs: Set<Int> {
        aiTagScope == "image" ? selectedImageCandidateIDs : selectedVideoCandidateIDs
    }

    private var activeScopePendingTotal: Int {
        aiTagScope == "image" ? imagePendingTotal : videoPendingTotal
    }

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                headerTabBar
                Divider().overlay(CinemaTheme.hairline)

                switch activeTab {
                case .aiTags:
                    aiTagsInboxPane
                case .cleanup:
                    CleanupStudioPane()
                case .lossless:
                    LosslessStudioPane()
                case .tasks:
                    tasksPane
                case .trash:
                    trashPane
                }
            }
        }
        .task {
            consumeInitialTabIfNeeded()
            await reloadAll()
        }
        .onChange(of: appState.inboxInitialTab) { _, _ in
            consumeInitialTabIfNeeded()
        }
        .onChange(of: appState.tasksRefreshToken) { _, _ in
            Task { await loadTasks() }
        }
        .onChange(of: trashKind) { _, _ in
            Task { await loadTrash() }
        }
    }

    private func consumeInitialTabIfNeeded() {
        guard let raw = appState.inboxInitialTab, !raw.isEmpty else { return }
        appState.inboxInitialTab = nil
        switch raw {
        case "ai_tags", InboxSubTab.aiTags.rawValue: activeTab = .aiTags
        case "cleanup", InboxSubTab.cleanup.rawValue: activeTab = .cleanup
        case "lossless", InboxSubTab.lossless.rawValue: activeTab = .lossless
        case "tasks", InboxSubTab.tasks.rawValue: activeTab = .tasks
        case "trash", InboxSubTab.trash.rawValue: activeTab = .trash
        default: break
        }
    }

    private var headerTabBar: some View {
        HStack(spacing: 10) {
            ForEach(InboxSubTab.allCases) { tab in
                let badge: Int = {
                    switch tab {
                    case .aiTags: return pendingTotal
                    case .cleanup, .lossless: return 0
                    case .tasks: return tasks.filter(\.isRunning).count
                    case .trash: return trashItems.count
                    }
                }()

                Button {
                    activeTab = tab
                } label: {
                    HStack(spacing: 6) {
                        Text(tab.rawValue)
                        if badge > 0 {
                            Text("\(badge)")
                                .font(CinemaTheme.metadata(11))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(activeTab == tab ? Color.black.opacity(0.22) : CinemaTheme.amber.opacity(0.22))
                                .clipShape(Capsule())
                        }
                    }
                    .font(.system(size: 13, weight: activeTab == tab ? .bold : .medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .cinemaPill(active: activeTab == tab)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    // MARK: - 1. Global AI Tag Review Inbox (Video + Photo)

    private var aiTagsInboxPane: some View {
        let allIDs = activeScopeCandidateIDs
        let selectedIDs = activeScopeSelectedIDs

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    aiScopePillButton(title: "视频", count: videoPendingTotal, value: "video")
                    aiScopePillButton(title: "照片", count: imagePendingTotal, value: "image")
                }
                .padding(3)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))

                if !allIDs.isEmpty {
                    Button(selectedIDs.count == allIDs.count ? "取消全选" : "全选当前") {
                        toggleSelectAllCurrentScope()
                    }
                    .buttonStyle(.bordered)

                    let targetIDs = selectedIDs.isEmpty ? allIDs : Array(selectedIDs)

                    Button(selectedIDs.isEmpty ? "全部采纳 (\(allIDs.count))" : "采纳所选 (\(selectedIDs.count))") {
                        Task { await batchMutateInbox(kind: aiTagScope, action: "approve_batch", ids: targetIDs) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(isMutatingInbox)

                    Button(selectedIDs.isEmpty ? "全部忽略" : "忽略所选") {
                        Task { await batchMutateInbox(kind: aiTagScope, action: "reject_batch", ids: targetIDs) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isMutatingInbox)
                }

                Spacer()

                Text("共 \(activeScopePendingTotal) 条待审")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            Divider().overlay(CinemaTheme.hairline)

            if allIDs.isEmpty && !isLoading {
                CinemaEmptyState(
                    icon: "checkmark.seal",
                    title: aiTagScope == "image" ? "暂无待审照片标签" : "暂无待审视频标签"
                )
                Spacer()
            } else if aiTagScope == "video" {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(pendingVideoTags) { item in
                            videoInboxTagRow(item)
                        }
                    }
                    .padding(24)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(pendingImageTags) { item in
                            imageInboxTagRow(item)
                        }
                    }
                    .padding(24)
                }
            }
        }
    }

    private func aiScopePillButton(title: String, count: Int, value: String) -> some View {
        let isActive = (aiTagScope == value)
        return Button {
            aiTagScope = value
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Text("(\(count))")
                    .font(CinemaTheme.metadata(11.5))
                    .opacity(isActive ? 0.92 : 0.72)
            }
            .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(isActive ? CinemaTheme.primaryButtonFill : Color.clear)
            .foregroundStyle(isActive ? CinemaTheme.primaryButtonInk : CinemaTheme.inkSecondary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func videoInboxTagRow(_ item: AITagCandidateItem) -> some View {
        let isSelected = selectedVideoCandidateIDs.contains(item.id)
        return HStack(spacing: 14) {
            Button {
                if isSelected { selectedVideoCandidateIDs.remove(item.id) }
                else { selectedVideoCandidateIDs.insert(item.id) }
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? CinemaTheme.amberBright : CinemaTheme.inkMuted)
            }
            .buttonStyle(.plain)

            RemoteAsyncImage(path: item.effectiveThumbPath, contentMode: .fill) {
                CinemaTheme.surfaceHighlight
            }
            .frame(width: 78, height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onTapGesture { appState.openVideoDetail(videoID: item.videoID) }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.displayLabel)
                        .font(CinemaTheme.cardTitle(13.5))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Text(item.isNewTag ? "新标签" : "已有标签")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CinemaTheme.surfaceHighlight)
                        .clipShape(Capsule())
                    if !item.videoTitle.isEmpty {
                        Button(item.videoTitle) {
                            appState.openVideoDetail(videoID: item.videoID)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .buttonStyle(.plain)
                        .lineLimit(1)
                    }
                }
                if !item.reasoning.isEmpty {
                    Text(item.reasoning)
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(2)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Button("采纳") {
                    Task { await singleMutateInbox(kind: "video", action: "approve", candidateID: item.id) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CinemaTheme.amber)
                .controlSize(.small)
                .disabled(isMutatingInbox)

                Button("忽略") {
                    Task { await singleMutateInbox(kind: "video", action: "reject", candidateID: item.id) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isMutatingInbox)
            }
        }
        .padding(12)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private func imageInboxTagRow(_ item: ImageAITagCandidateItem) -> some View {
        let isSelected = selectedImageCandidateIDs.contains(item.id)
        return HStack(spacing: 14) {
            Button {
                if isSelected { selectedImageCandidateIDs.remove(item.id) }
                else { selectedImageCandidateIDs.insert(item.id) }
            } label: {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? CinemaTheme.amberBright : CinemaTheme.inkMuted)
            }
            .buttonStyle(.plain)

            RemoteAsyncImage(path: item.effectiveThumbPath, contentMode: .fill) {
                CinemaTheme.surfaceHighlight
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.displayLabel)
                        .font(CinemaTheme.cardTitle(13.5))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Text(item.isNewTag ? "新标签" : "已有标签")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(CinemaTheme.surfaceHighlight)
                        .clipShape(Capsule())
                    if !item.confidence.isEmpty {
                        Text(item.confidence)
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                    if !item.imageName.isEmpty {
                        Text(item.imageName)
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                    }
                }
                if !item.reasoning.isEmpty {
                    Text(item.reasoning)
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(2)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Button("采纳") {
                    Task { await singleMutateInbox(kind: "image", action: "approve", candidateID: item.id) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CinemaTheme.amber)
                .controlSize(.small)
                .disabled(isMutatingInbox)

                Button("忽略") {
                    Task { await singleMutateInbox(kind: "image", action: "reject", candidateID: item.id) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isMutatingInbox)
            }
        }
        .padding(12)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private func toggleSelectAllCurrentScope() {
        if aiTagScope == "image" {
            if selectedImageCandidateIDs.count == pendingImageTags.count {
                selectedImageCandidateIDs.removeAll()
            } else {
                selectedImageCandidateIDs = Set(pendingImageTags.map(\.id))
            }
        } else {
            if selectedVideoCandidateIDs.count == pendingVideoTags.count {
                selectedVideoCandidateIDs.removeAll()
            } else {
                selectedVideoCandidateIDs = Set(pendingVideoTags.map(\.id))
            }
        }
    }

    // MARK: - 4. Background Tasks & 1-Click Triggers

    private var tasksPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    CinemaSectionHeader(title: "快捷执行")
                    CinemaFlowLayout(spacing: 10, lineSpacing: 10) {
                        quickTriggerButton("扫描视频片库", icon: "folder.badge.gearshape", action: "scan_videos")
                        quickTriggerButton("扫描照片库", icon: "photo.stack", action: "scan_images")
                        quickTriggerButton("AI 视频打标", icon: "sparkles", action: "ai_tagging")
                        quickTriggerButton("AI 图片打标", icon: "photo.badge.checkmark", action: "image_ai_tagging")
                        quickTriggerButton("视频近重复指纹", icon: "waveform.path.ecg", action: "phash")
                        quickTriggerButton("照片近重复指纹", icon: "square.on.square", action: "image_phash")
                        quickTriggerButton("人脸识别", icon: "face.smiling", action: "face_analysis")
                        quickTriggerButton("场景视觉索引", icon: "eye", action: "scene_index")
                        quickTriggerButton("补全技术信息", icon: "info.circle", action: "technical_backfill")
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    CinemaSectionHeader(title: "任务状态", subtitle: "\(tasks.filter(\.isRunning).count) 项运行中")

                    if tasks.isEmpty {
                        CinemaEmptyState(icon: "checkmark.circle", title: "暂无后台任务")
                    } else {
                        ForEach(tasks) { task in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        Text(task.name)
                                            .font(CinemaTheme.cardTitle(13.5))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                        Text(task.statusLabel)
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(task.isRunning ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(CinemaTheme.surfaceHighlight)
                                            .clipShape(Capsule())
                                    }

                                    if task.isRunning && task.total > 0 {
                                        CinemaProgressBar(progress: task.progress, height: 3.5)
                                        Text("\(task.processed) / \(task.total)")
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                    } else if !task.message.isEmpty {
                                        Text(task.message)
                                            .font(CinemaTheme.caption(11.5))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                    } else if !task.waitReason.isEmpty {
                                        Text(task.waitReason)
                                            .font(CinemaTheme.caption(11.5))
                                            .foregroundStyle(CinemaTheme.inkMuted)
                                    }
                                }

                                Spacer()

                                if task.status == "waiting" {
                                    Button("立即运行") {
                                        Task { await triggerAction("run_gated_now", taskKey: task.key) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                if task.isRunning && task.cancellable {
                                    Button("取消", role: .destructive) {
                                        Task { await triggerAction("cancel", taskKey: task.key) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(14)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private func quickTriggerButton(_ title: String, icon: String, action: String) -> some View {
        Button {
            Task { await triggerAction(action) }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .cinemaPill(active: false)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 5. Trash Restore

    private var trashPane: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $trashKind) {
                    Text("视频").tag("video")
                    Text("照片").tag("image")
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
                Spacer()
                Text("\(trashItems.count) 项可恢复")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)

            if trashItems.isEmpty {
                CinemaEmptyState(icon: "trash", title: "废纸篓为空")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(trashItems) { item in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title.isEmpty ? "#\(item.id)" : item.title)
                                        .font(CinemaTheme.cardTitle(13.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    HStack(spacing: 8) {
                                        Text(item.formattedSize)
                                        if !item.deletedAt.isEmpty {
                                            Text(MediaFormatting.shortDate(item.deletedAt))
                                        }
                                        if !item.path.isEmpty {
                                            Text(item.path).lineLimit(1).truncationMode(.middle)
                                        }
                                    }
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                Spacer()
                                Button("恢复") {
                                    Task { await restoreItem(item) }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(CinemaTheme.amber)
                                .controlSize(.small)
                            }
                            .padding(14)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    // MARK: - API Calls

    private func reloadAll() async {
        isLoading = true
        defer { isLoading = false }
        await loadInbox()
        await loadTasks()
        await loadTrash()
    }

    private func loadInbox() async {
        if let res = try? await appState.api.fetchInbox() {
            pendingVideoTags = res.pendingAITags
            pendingImageTags = res.pendingImageAITags
            videoPendingTotal = res.videoPendingTotal
            imagePendingTotal = res.imagePendingTotal
            pendingTotal = res.pendingTotal
            appState.pendingInboxCount = res.pendingTotal
            selectedVideoCandidateIDs = selectedVideoCandidateIDs.intersection(Set(res.pendingAITags.map(\.id)))
            selectedImageCandidateIDs = selectedImageCandidateIDs.intersection(Set(res.pendingImageAITags.map(\.id)))
            if !didAutoSelectTagScope {
                didAutoSelectTagScope = true
                if res.pendingAITags.isEmpty && !res.pendingImageAITags.isEmpty {
                    aiTagScope = "image"
                }
            }
        }
    }

    private func loadTasks() async {
        if let res = try? await appState.api.fetchTasks() {
            tasks = res.tasks
            appState.activeTaskCount = res.activeCount
        }
    }

    private func loadTrash() async {
        trashItems = (try? await appState.api.fetchTrash(kind: trashKind).items) ?? []
    }

    private func singleMutateInbox(kind: String, action: String, candidateID: Int) async {
        isMutatingInbox = true
        defer { isMutatingInbox = false }
        do {
            try await appState.api.mutateInboxAITags(kind: kind, action: action, candidateID: candidateID)
            await loadInbox()
            appState.libraryRefreshToken += 1
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func batchMutateInbox(kind: String, action: String, ids: [Int]) async {
        guard !ids.isEmpty else { return }
        isMutatingInbox = true
        defer { isMutatingInbox = false }
        do {
            try await appState.api.mutateInboxAITags(kind: kind, action: action, candidateIDs: ids)
            if kind == "image" {
                selectedImageCandidateIDs.removeAll()
            } else {
                selectedVideoCandidateIDs.removeAll()
            }
            await loadInbox()
            appState.libraryRefreshToken += 1
            appState.showToast(action == "approve_batch" ? "已批量采纳 \(ids.count) 个标签" : "已批量忽略 \(ids.count) 个标签")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func triggerAction(_ action: String, taskKey: String = "") async {
        do {
            try await appState.api.triggerTaskAction(action: action, taskKey: taskKey)
            appState.showToast("指令已发送")
            await loadTasks()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func restoreItem(_ item: TrashItem) async {
        do {
            try await appState.api.restoreTrash(kind: trashKind, ids: [item.id])
            trashItems.removeAll { $0.id == item.id }
            appState.libraryRefreshToken += 1
            appState.showToast("已恢复到片库")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
