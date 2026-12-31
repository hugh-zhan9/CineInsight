import SwiftUI

/// Pure formatting & layout helpers for `StudioHubView` (unit-testable).
enum StudioHubFormatting {
    /// Avoids rendering two adjacent dividers between the last project section (whose rows already end with a divider)
    /// and the short-video merge discovery section.
    static func shouldShowDividerBeforeMergeDiscovery(hasRenderedSection: Bool, hasMore: Bool) -> Bool {
        !hasRenderedSection || hasMore
    }

    static func rowSubtitle(_ item: EditProjectSummary) -> String {
        let kind = StudioCopy.kindLabel(item.kind)
        let trimmedHDTitle = item.kind == VideoEditKind.hdReplace
            ? item.hdTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        let sourcePart: String = {
            if let trimmedHDTitle, !trimmedHDTitle.isEmpty {
                return "高清版：\(trimmedHDTitle)"
            }
            return StudioCopy.sourceSummary(kind: item.kind, videoCount: item.videoIDs.count)
        }()
        let prefix = sourcePart.isEmpty ? kind : "\(kind) · \(sourcePart)"

        if item.isReplaceRecoveryPending {
            let reason = item.errorMessage.isEmpty ? "原文件替换尚未完成，请点「恢复」完成收尾" : item.errorMessage
            return "\(prefix) · \(reason)"
        }
        switch item.status {
        case VideoEditProjectStatus.queued:
            return "\(prefix) · 排队等待导出"
        case VideoEditProjectStatus.running:
            return item.itemCount > 1
                ? "\(prefix) · 正在导出（已完成 \(item.completedCount)/\(item.itemCount)）"
                : "\(prefix) · 正在导出"
        case VideoEditProjectStatus.analyzing:
            return "\(prefix) · 正在分析"
        case VideoEditProjectStatus.draft:
            let updated = item.updatedAt.isEmpty ? "" : " · \(MediaFormatting.shortDate(item.updatedAt))"
            return "\(prefix) · 草稿\(updated)"
        case VideoEditProjectStatus.cancelled:
            return "\(prefix) · 已取消"
        case VideoEditProjectStatus.completed:
            let doneCount = item.itemCount > 1 ? " · 共 \(item.itemCount) 项全部完成" : " · 已完成"
            return "\(prefix)\(doneCount)"
        case VideoEditProjectStatus.partial:
            return "\(prefix) · 部分完成（\(item.completedCount)/\(item.itemCount)），可继续未完成项"
        case VideoEditProjectStatus.interrupted:
            return "\(prefix) · 已中断，可继续未完成项"
        case VideoEditProjectStatus.failed:
            let msg = item.errorMessage.isEmpty ? "导出失败" : item.errorMessage
            return "\(prefix) · \(msg)"
        default:
            return prefix
        }
    }
}

struct StudioHubView: View {
    @Environment(AppState.self) private var appState

    @State private var summaries: [EditProjectSummary] = []
    @State private var isLoading: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var hasMore: Bool = false
    @State private var loadError: String?

    @State private var busyProjectIDs: Set<Int> = []
    @State private var deleteCandidate: EditProjectSummary?
    @State private var cleanupCandidate: EditProjectSummary?
    @State private var requeueReview: RequeueReviewState?

    private let pageSize = 30

    struct RequeueReviewState: Identifiable {
        let id = UUID()
        let summary: EditProjectSummary
        var preflight: EditPreflight
        var unacknowledged: Set<String>
        var acknowledged: Set<String> = []
        var isSubmitting: Bool = false
        var errorMessage: String?
    }

    // MARK: - Grouped Buckets

    private var needsAttentionItems: [EditProjectSummary] {
        summaries.filter { item in
            item.isReplaceRecoveryPending || VideoEditProjectStatus.isRequeueable(item.status)
        }
    }

    private var inProgressItems: [EditProjectSummary] {
        summaries.filter { item in
            !item.isReplaceRecoveryPending && VideoEditProjectStatus.isActiveWork(item.status)
        }
    }

    private var draftItems: [EditProjectSummary] {
        summaries.filter { item in
            !item.isReplaceRecoveryPending &&
            (item.status == VideoEditProjectStatus.draft || item.status == VideoEditProjectStatus.cancelled)
        }
    }

    private var completedItems: [EditProjectSummary] {
        summaries.filter { item in
            !item.isReplaceRecoveryPending && item.status == VideoEditProjectStatus.completed
        }
    }

    private var hasRenderedSection: Bool {
        !needsAttentionItems.isEmpty ||
        !inProgressItems.isEmpty ||
        !draftItems.isEmpty ||
        !completedItems.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 12) {
                    CinemaSectionHeader(
                        title: "剪辑",
                        subtitle: summaries.isEmpty ? nil : "已加载 \(summaries.count)"
                    )
                    StudioPillButton(title: "刷新", systemImage: "arrow.clockwise", isDisabled: isLoading) {
                        Task { await reloadAll(silent: false) }
                    }
                }

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                if isLoading && summaries.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在加载剪辑记录…")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else if let loadError, summaries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text("加载剪辑记录失败")
                            .font(CinemaTheme.sectionTitle(17))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Text(loadError)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        StudioPrimaryButton(title: "重试") {
                            Task { await reloadAll(silent: false) }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else if summaries.isEmpty {
                    CinemaEmptyState(
                        icon: "scissors",
                        title: "还没有剪辑记录",
                        message: "在影片详情点「剪辑」，或在片库右键影片选择「剪辑…」即可开始。"
                    )
                } else {
                    if let loadError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CinemaTheme.crimson)
                            Text(loadError)
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            StudioPillButton(title: "重试") {
                                Task { await reloadAll(silent: false) }
                            }
                        }
                        .padding(10)
                        .background(CinemaTheme.crimson.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    }

                    if !needsAttentionItems.isEmpty {
                        sectionBlock(title: "需处理", items: needsAttentionItems)
                    }
                    if !inProgressItems.isEmpty {
                        sectionBlock(title: "进行中", items: inProgressItems)
                    }
                    if !draftItems.isEmpty {
                        sectionBlock(title: "草稿", items: draftItems)
                    }
                    if !completedItems.isEmpty {
                        sectionBlock(title: "最近完成", items: completedItems)
                    }

                    if hasMore {
                        HStack {
                            Spacer()
                            StudioPillButton(
                                title: isLoadingMore ? "加载中…" : "加载更多",
                                isDisabled: isLoadingMore
                            ) {
                                Task { await loadMore() }
                            }
                            Spacer()
                        }
                        .padding(.top, 8)
                    }
                }

                if StudioHubFormatting.shouldShowDividerBeforeMergeDiscovery(
                    hasRenderedSection: !summaries.isEmpty && hasRenderedSection,
                    hasMore: hasMore
                ) {
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                }

                StudioMergeDiscoverySection(api: appState.api) { createdProjects in
                    Task { await reloadAll(silent: true) }
                    if createdProjects.count == 1, let first = createdProjects.first {
                        let vids = first.recipe.merge?.sources.map(\.videoID) ?? []
                        appState.openStudioProject(id: first.id, kind: .merge, videoIDs: vids, title: first.title)
                    } else if createdProjects.count > 1 {
                        appState.showToast("已建立 \(createdProjects.count) 个合并草稿")
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
        }
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
        .task {
            await reloadAll(silent: false)
        }
        .onChange(of: appState.videoEditEventToken) { _, _ in
            if let ev = appState.lastVideoEditEvent {
                applySSEEvent(ev)
            }
        }
        .onChange(of: appState.videoEditReconnectToken) { _, _ in
            Task { await reloadAll(silent: true) }
        }
        .onChange(of: appState.activeStudioEditor == nil) { _, closed in
            if closed {
                Task { await reloadAll(silent: true) }
            }
        }
        .confirmationDialog(
            "删除这条剪辑记录？",
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除记录", role: .destructive) {
                if let target = deleteCandidate {
                    deleteCandidate = nil
                    Task { await deleteRecord(target) }
                }
            }
            Button("取消", role: .cancel) {
                deleteCandidate = nil
            }
        } message: {
            Text("只删除列表里的记录，不会删除原片或已导出的成品文件。")
        }
        .sheet(item: $requeueReview) { review in
            StudioRequeueReviewSheet(
                review: review,
                onToggleWarning: { key in
                    if var current = requeueReview {
                        if current.acknowledged.contains(key) {
                            current.acknowledged.remove(key)
                        } else {
                            current.acknowledged.insert(key)
                        }
                        requeueReview = current
                    }
                },
                onCancel: {
                    requeueReview = nil
                },
                onSubmit: {
                    Task {
                        if var current = requeueReview {
                            current.isSubmitting = true
                            current.errorMessage = nil
                            requeueReview = current
                            await requeueJob(current.summary, acknowledgedWarnings: Array(current.acknowledged))
                        }
                    }
                }
            )
        }
        .sheet(item: $cleanupCandidate) { target in
            StudioSourceCleanupSheet(
                projectID: target.id,
                projectTitle: target.title,
                api: appState.api,
                onDidTrashAny: {
                    appState.libraryRefreshToken += 1
                    Task { await reloadAll(silent: true) }
                },
                onDismiss: {
                    cleanupCandidate = nil
                }
            )
        }
    }

    // MARK: - Section & Row Rendering

    private func sectionBlock(title: String, items: [EditProjectSummary]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .padding(.bottom, 6)

            ForEach(items) { item in
                hubRow(item)
                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
            }
        }
    }

    private func hubRow(_ item: EditProjectSummary) -> some View {
        let isBusy = busyProjectIDs.contains(item.id)
        let isActive = VideoEditProjectStatus.isActiveWork(item.status)

        return HStack(alignment: .center, spacing: 16) {
            // Thumbnail
            ZStack {
                CinemaTheme.surfaceElevated
                if let firstVideoID = item.videoIDs.first {
                    RemoteAsyncImage(
                        path: "/api/ios/v1/thumb/video/\(firstVideoID)",
                        queryItems: [URLQueryItem(name: "kind", value: "thumb")],
                        contentMode: .fill
                    ) {
                        Image(systemName: "film")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 18, weight: .light))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            .frame(width: 148, height: 83)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(CinemaTheme.hairline, lineWidth: 1)
            )

            // Title, subtitle & progress
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title.isEmpty ? "\(StudioCopy.kindLabel(item.kind)) #\(item.id)" : item.title)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                Text(rowSubtitle(item))
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(item.isReplaceRecoveryPending || item.status == VideoEditProjectStatus.failed ? CinemaTheme.crimson : CinemaTheme.inkSecondary)
                    .lineLimit(2)

                if isActive {
                    HStack(spacing: 10) {
                        StudioLinearProgressBar(progress: item.progress)
                            .frame(maxWidth: 380)
                        Text(verbatim: "\(Int((max(0, min(1, item.progress)) * 100).rounded()))%")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Actions
            HStack(spacing: 8) {
                rowActions(item, isBusy: isBusy)
            }
        }
        .padding(.vertical, 12)
    }

    private func supportsSourceCleanup(_ item: EditProjectSummary) -> Bool {
        item.kind == VideoEditKind.trimIntro ||
        item.kind == VideoEditKind.merge ||
        item.kind == VideoEditKind.hdReplace
    }

    private func supportsVersionGroup(_ item: EditProjectSummary) -> Bool {
        item.kind == VideoEditKind.trimIntro || item.kind == VideoEditKind.hdReplace
    }

    @ViewBuilder
    private func rowActions(_ item: EditProjectSummary, isBusy: Bool) -> some View {
        if item.isReplaceRecoveryPending {
            // replace_recovery_pending: ONLY recover, NEVER delete!
            StudioPillButton(title: isBusy ? "恢复中…" : "恢复", isDisabled: isBusy) {
                Task { await recoverReplacement(item) }
            }
        } else if VideoEditProjectStatus.isActiveWork(item.status) {
            if VideoEditProjectStatus.canOpenWhileAnalyzing(kind: item.kind, status: item.status),
               let editorKind = StudioEditorKind(apiKind: item.kind) {
                StudioPillButton(title: "打开", isDisabled: isBusy) {
                    appState.openStudioProject(id: item.id, kind: editorKind, videoIDs: item.videoIDs, title: item.title)
                }
            }
            StudioPillButton(title: isBusy ? "取消中…" : "取消", isDisabled: isBusy) {
                Task { await cancelJob(item) }
            }
        } else if VideoEditProjectStatus.isRequeueable(item.status) {
            StudioPillButton(title: isBusy ? "提交中…" : "继续未完成项", isDisabled: isBusy) {
                Task { await requeueJob(item, acknowledgedWarnings: []) }
            }
            if item.status == VideoEditProjectStatus.partial && item.completedCount > 0 && supportsSourceCleanup(item) {
                StudioPillButton(title: "清理原片…", isDisabled: isBusy) {
                    cleanupCandidate = item
                }
            }
            StudioPillButton(title: "删除记录", destructive: true, isDisabled: isBusy) {
                deleteCandidate = item
            }
        } else if item.status == VideoEditProjectStatus.draft {
            if let editorKind = StudioEditorKind(apiKind: item.kind) {
                StudioPillButton(title: "继续") {
                    if editorKind == .crop, let vid = item.videoIDs.first {
                        appState.openStudioEditor(videoID: vid, projectID: item.id, title: item.title)
                    } else {
                        appState.openStudioProject(id: item.id, kind: editorKind, videoIDs: item.videoIDs, title: item.title)
                    }
                }
            }
            StudioPillButton(title: "删除记录", destructive: true, isDisabled: isBusy) {
                deleteCandidate = item
            }
        } else if item.status == VideoEditProjectStatus.cancelled {
            if StudioEditorKind(apiKind: item.kind) != nil {
                StudioPillButton(title: isBusy ? "准备中…" : "重新编辑", isDisabled: isBusy) {
                    Task { await duplicateAndEdit(item) }
                }
            }
            StudioPillButton(title: "删除记录", destructive: true, isDisabled: isBusy) {
                deleteCandidate = item
            }
        } else if item.status == VideoEditProjectStatus.completed {
            StudioPillButton(title: isBusy ? "打开中…" : "播放", systemImage: "play.fill", isDisabled: isBusy) {
                Task { await playFinishedOutput(item) }
            }
            if supportsVersionGroup(item) {
                StudioPillButton(title: "和原片归为一组", isDisabled: isBusy) {
                    Task { await linkVersionGroup(item) }
                }
            }
            if supportsSourceCleanup(item) {
                StudioPillButton(title: "清理原片…", isDisabled: isBusy) {
                    cleanupCandidate = item
                }
            }
            StudioPillButton(title: "删除记录", destructive: true, isDisabled: isBusy) {
                deleteCandidate = item
            }
        }
    }

    private func rowSubtitle(_ item: EditProjectSummary) -> String {
        StudioHubFormatting.rowSubtitle(item)
    }

    // MARK: - Data Loading & SSE (Rule E.17: preserve loaded pagination range & use /status for badge)

    private func reloadAll(silent: Bool) async {
        if !silent {
            isLoading = true
            loadError = nil
        }
        let targetCount = silent ? max(pageSize, summaries.count) : pageSize
        do {
            var collected: [EditProjectSummary] = []
            var seenIDs: Set<Int> = []
            var beforeID: Int? = nil
            var moreAvailable = false

            while collected.count < targetCount {
                let resp = try await appState.api.fetchVideoEditProjects(beforeID: beforeID, limit: pageSize)
                for item in resp.projects where !seenIDs.contains(item.id) {
                    seenIDs.insert(item.id)
                    collected.append(item)
                }
                moreAvailable = resp.projects.count >= pageSize
                if !moreAvailable || resp.projects.isEmpty {
                    break
                }
                beforeID = resp.projects.last?.id
            }

            summaries = collected
            hasMore = moreAvailable
            loadError = nil
            await appState.refreshVideoEditStatusCount()
        } catch is CancellationError {
            return
        } catch {
            if !silent || summaries.isEmpty {
                loadError = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func loadMore() async {
        guard !isLoadingMore, let lastID = summaries.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let resp = try await appState.api.fetchVideoEditProjects(beforeID: lastID, limit: pageSize)
            let existingIDs = Set(summaries.map(\.id))
            let newItems = resp.projects.filter { !existingIDs.contains($0.id) }
            summaries.append(contentsOf: newItems)
            hasMore = resp.projects.count >= pageSize
        } catch {
            appState.showToast("加载更多失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func applySSEEvent(_ ev: VideoEditStateEvent) {
        if let idx = summaries.firstIndex(where: { $0.id == ev.projectID }) {
            let oldStatus = summaries[idx].status
            if !ev.status.isEmpty {
                summaries[idx].status = ev.status
            }
            summaries[idx].progress = ev.progress

            if ev.status != oldStatus {
                Task { await appState.refreshVideoEditStatusCount() }
                if !VideoEditProjectStatus.isActiveWork(ev.status) {
                    Task { await reloadAll(silent: true) }
                }
            }
        } else {
            Task { await reloadAll(silent: true) }
        }
    }

    // MARK: - Actions

    private func cancelJob(_ item: EditProjectSummary) async {
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            try await appState.api.cancelVideoEdit(projectID: item.id)
            appState.showToast("已取消导出")
            await reloadAll(silent: true)
        } catch {
            if let apiErr = error as? APIError, apiErr.isTimeout {
                _ = await appState.api.reconcileVideoEditAfterTimeout(projectID: item.id)
                await reloadAll(silent: true)
                appState.showToast("取消请求超时，已重新核对状态", isError: true)
            } else {
                appState.showToast("取消失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func recoverReplacement(_ item: EditProjectSummary) async {
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            let detail = try await appState.api.fetchVideoEditProject(id: item.id)
            let pendingItems = detail.items.filter(\.isReplaceRecoveryPending)
            guard !pendingItems.isEmpty else {
                await reloadAll(silent: true)
                appState.showToast("当前无需恢复")
                return
            }
            for target in pendingItems {
                _ = try await appState.api.recoverVideoEditItem(itemID: target.id)
            }
            await appState.invalidateThumbnailsAndRefreshLibrary()
            await reloadAll(silent: true)
            appState.showToast("已完成原文件替换恢复")
        } catch {
            if let apiErr = error as? APIError, apiErr.isTimeout {
                _ = await appState.api.reconcileVideoEditAfterTimeout(projectID: item.id)
                await reloadAll(silent: true)
                appState.showToast("恢复超时，已重新核对状态", isError: true)
            } else {
                appState.showToast("恢复失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func requeueJob(_ item: EditProjectSummary, acknowledgedWarnings: [String]) async {
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            let result = try await appState.api.requeueVideoEdit(
                projectID: item.id,
                expectedRevision: item.revision,
                acknowledgedWarnings: acknowledgedWarnings
            )
            if result.queued {
                requeueReview = nil
                appState.showToast("已重新开始导出未完成项")
                await reloadAll(silent: true)
            } else if let pre = result.preflight {
                requeueReview = RequeueReviewState(
                    summary: item,
                    preflight: pre,
                    unacknowledged: Set(result.unacknowledged),
                    acknowledged: Set(acknowledgedWarnings),
                    isSubmitting: false,
                    errorMessage: nil
                )
            }
        } catch {
            if var current = requeueReview {
                current.isSubmitting = false
                current.errorMessage = error.localizedDescription
                requeueReview = current
            }
            if let apiErr = error as? APIError, apiErr.isTimeout {
                _ = await appState.api.reconcileVideoEditAfterTimeout(projectID: item.id)
                await reloadAll(silent: true)
                appState.showToast("重新排队超时，已重新核对状态，未自动重发", isError: true)
            } else {
                appState.showToast("继续未完成项失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func duplicateAndEdit(_ item: EditProjectSummary) async {
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            let dup = try await appState.api.duplicateVideoEditProject(id: item.id)
            await reloadAll(silent: true)
            if let editorKind = StudioEditorKind(apiKind: dup.kind) {
                if editorKind == .crop, let vid = dup.recipe.crop?.items.first?.videoID ?? item.videoIDs.first {
                    appState.openStudioEditor(videoID: vid, projectID: dup.id, title: dup.title)
                } else {
                    appState.openStudioProject(id: dup.id, kind: editorKind, videoIDs: item.videoIDs, title: dup.title)
                }
            }
        } catch {
            appState.showToast("创建新草稿失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func linkVersionGroup(_ item: EditProjectSummary) async {
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            let res = try await appState.api.linkVideoEditVersionGroup(projectID: item.id)
            if res.failed.isEmpty {
                if res.linked > 0 && res.skipped > 0 {
                    appState.showToast("已将 \(res.linked) 项与原片归为一组，另有 \(res.skipped) 项已在同组")
                } else if res.linked > 0 {
                    appState.showToast("已将 \(res.linked) 项与原片归为同一版本组")
                } else if res.skipped > 0 {
                    appState.showToast("成品与原片已在同一版本组")
                } else {
                    appState.showToast("没有可归组的已完成项")
                }
            } else {
                let firstMsg = res.failed.first.map { $0.message.isEmpty ? $0.code : $0.message } ?? ""
                appState.showToast("归组完成 \(res.linked) 项，\(res.failed.count) 项失败：\(firstMsg)", isError: true)
            }
            if res.linked > 0 {
                appState.libraryRefreshToken += 1
            }
        } catch {
            appState.showToast("归组失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func deleteRecord(_ item: EditProjectSummary) async {
        guard !item.isReplaceRecoveryPending else { return }
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            try await appState.api.deleteVideoEditProject(id: item.id)
            summaries.removeAll { $0.id == item.id }
            await appState.refreshVideoEditStatusCount()
            appState.showToast("已删除记录")
        } catch {
            appState.showToast("删除失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func playFinishedOutput(_ item: EditProjectSummary) async {
        busyProjectIDs.insert(item.id)
        defer { busyProjectIDs.remove(item.id) }
        do {
            let detail = try await appState.api.fetchVideoEditProject(id: item.id)
            if let completedItem = detail.items.first(where: { ($0.outputVideoID ?? 0) > 0 }),
               let outID = completedItem.outputVideoID {
                let title = completedItem.outputName.isEmpty ? detail.title : completedItem.outputName
                appState.playVideo(id: outID, title: title, forceEmbedded: true)
                return
            }
            if let fallbackID = item.videoIDs.first {
                appState.playVideo(id: fallbackID, title: item.title, forceEmbedded: true)
                return
            }
            appState.showToast("未找到可播放的成品", isError: true)
        } catch {
            appState.showToast("无法打开成品：\(error.localizedDescription)", isError: true)
        }
    }
}

struct StudioRequeueReviewSheet: View {
    let review: StudioHubView.RequeueReviewState
    let onToggleWarning: (String) -> Void
    let onCancel: () -> Void
    let onSubmit: () -> Void

    private var allChecked: Bool {
        review.preflight.warnings.allSatisfy { review.acknowledged.contains($0.key) }
    }

    private var canRetry: Bool {
        review.preflight.errors.isEmpty && review.preflight.conflicts.isEmpty && allChecked && !review.isSubmitting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: "继续导出《\(review.summary.title)》")
                .font(CinemaTheme.sectionTitle(17))
                .foregroundStyle(CinemaTheme.inkPrimary)

            if let err = review.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 12.5))
                    .foregroundStyle(CinemaTheme.crimson)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(review.preflight.errors) { err in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(CinemaTheme.crimson)
                            Text(err.message.isEmpty ? err.code : err.message)
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(CinemaTheme.crimson.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    }

                    ForEach(review.preflight.warnings) { warn in
                        let checked = review.acknowledged.contains(warn.key)
                        Button {
                            onToggleWarning(warn.key)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: checked ? "checkmark.square.fill" : "square")
                                    .foregroundStyle(checked ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                                Text(warn.message.isEmpty ? warn.code : warn.message)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(review.isSubmitting)
                    }
                }
            }
            .frame(maxHeight: 260)

            HStack {
                Spacer()
                StudioPillButton(
                    title: "取消",
                    isDisabled: review.isSubmitting,
                    keyboardShortcut: .cancelAction
                ) {
                    onCancel()
                }
                StudioPrimaryButton(title: "继续导出", isDisabled: !canRetry, isBusy: review.isSubmitting) {
                    onSubmit()
                }
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(CinemaTheme.surface)
    }
}
