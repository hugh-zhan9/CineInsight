import SwiftUI

/// Clean Obsidian Cinema Video Detail View.
/// Minimalist detail layout with inline film guide, compact Video QA, zero technical stream tables,
/// zero AI disclosure popups, and single-step trash confirmation.
struct VideoDetailView: View {
    private struct VideoQATurnItem: Identifiable {
        let id: String
        let question: String
        let answer: VideoQAAnswer
    }

    let videoID: Int

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var detail: VideoDetailResponse?
    @State private var analysisPayload: VideoContentAnalysisPayload?
    @State private var isLoading = true
    @State private var errorMessage: String?

    // Content analysis state
    @State private var selectedTier: String = "balanced"
    @State private var isStartingAnalysis = false
    @State private var showTimeline = false
    @State private var aiTagBusyKey: String?

    // Interactive Video QA state
    @State private var qaPrep: VideoQAPreparation?
    @State private var qaTurns: [VideoQATurnItem] = []
    @State private var qaSessionID: String = ""
    @State private var qaInput: String = ""
    @State private var isAskingQA = false
    @State private var isEnablingQA = false
    @State private var qaError: String?
    @State private var qaActiveRequestID: String?
    @State private var qaTask: Task<Void, Never>?

    // Metadata / Tags / Bookmarks / Trash
    @State private var draftRating: Double = 0
    @State private var showTagSheet = false
    @State private var showEditMetadata = false
    @State private var showAddBookmark = false
    @State private var showTrashConfirm = false

    @State private var editTitle = ""
    @State private var editOriginalTitle = ""
    @State private var editYear = ""
    @State private var editDescription = ""

    @State private var newBookmarkTitle = ""
    @State private var newBookmarkNote = ""
    @State private var newBookmarkSeconds = ""

    private var activeAnalysis: VideoContentAnalysisView? {
        analysisPayload?.analysis ?? detail?.contentAnalysis
    }

    private var latestJob: ContentAnalysisJob? {
        analysisPayload?.jobs.first
    }

    private var hasActiveJob: Bool {
        latestJob?.isActive == true
    }

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            if isLoading && detail == nil {
                ProgressView("正在加载影片详情…")
                    .tint(CinemaTheme.amber)
            } else if let detail {
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        heroStage(detail)
                        primaryActionDeck(detail)
                        tagsAndPendingAISection(detail)
                        contentAnalysisGuideSection(detail)
                        videoQASection(detail)
                        bookmarksSection(detail)
                        if !detail.description.isEmpty {
                            synopsisCard(detail)
                        }
                        if !detail.people.isEmpty || !detail.collections.isEmpty {
                            peopleAndCollectionsBar(detail)
                        }
                        if !detail.similar.isEmpty {
                            similarRail(detail.similar)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                }
            } else {
                CinemaEmptyState(
                    icon: "film",
                    title: "未能加载影片详情",
                    message: errorMessage ?? "",
                    actionTitle: "重试"
                ) {
                    Task { await loadAll(silent: false) }
                }
            }
        }
        .task(id: videoID) {
            resetQAState()
            await loadAll(silent: false)
        }
        .onDisappear {
            cancelActiveQAIfNeeded()
        }
        .task(id: hasActiveJob) {
            guard hasActiveJob else { return }
            while !Task.isCancelled && hasActiveJob {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                await refreshContentAnalysis()
                if !hasActiveJob {
                    await loadDetailOnly()
                    await refreshVideoQA()
                }
            }
        }
        .onChange(of: appState.libraryRefreshToken) { _, _ in
            Task { await loadAll(silent: true) }
        }
        .sheet(isPresented: $showTagSheet) {
            if let detail {
                VideoTagEditorSheet(
                    videoID: detail.video.id,
                    videoTitle: detail.video.effectiveTitle,
                    assignedTags: detail.video.tags
                ) { updated in
                    self.detail?.video.tags = updated
                }
            }
        }
        .sheet(isPresented: $showEditMetadata) {
            editMetadataSheet
        }
        .sheet(isPresented: $showAddBookmark) {
            addBookmarkSheet
        }
        .confirmationDialog(
            "将「\(detail?.video.effectiveTitle ?? "")」移入废纸篓？",
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("仅移除片库记录（保留原文件）") { executeTrash(deleteFile: false) }
            Button("移入系统废纸篓", role: .destructive) { executeTrash(deleteFile: true) }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - Hero Stage

    private func heroStage(_ detail: VideoDetailResponse) -> some View {
        let video = detail.video
        return ZStack(alignment: .bottomLeading) {
            RemoteAsyncImage(path: video.landscapeThumbPath, contentMode: .fill) {
                CinemaTheme.surfaceElevated
            }
            .frame(height: 300)
            .frame(maxWidth: .infinity)
            .clipped()

            CinemaTheme.heroLeadingGradient
            CinemaTheme.heroBottomGradient

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if !video.resolutionBadge.isEmpty {
                        CinemaMetaBadge(text: video.resolutionBadge, highlighted: true)
                    }
                    if video.year > 0 {
                        CinemaMetaBadge(text: String(video.year))
                    }
                    if video.duration > 0 {
                        CinemaMetaBadge(text: video.formattedDuration)
                    }
                    if video.size > 0 {
                        CinemaMetaBadge(text: video.formattedSize)
                    }
                    if video.playCount > 0 {
                        CinemaMetaBadge(text: "观看 \(video.playCount) 次")
                    }
                }

                Text(video.effectiveTitle)
                    .font(CinemaTheme.heroTitle(28))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)

                if !video.originalTitle.isEmpty && video.originalTitle != video.effectiveTitle {
                    Text(video.originalTitle)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                if video.progressRatio > 0.01 && !video.isWatched {
                    HStack(spacing: 10) {
                        CinemaProgressBar(progress: video.progressRatio, height: 3.5)
                            .frame(width: 220)
                        Text("已观看至 \(MediaFormatting.durationString(seconds: video.watchPosition))")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(26)
        }
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
    }

    // MARK: - Primary Actions & 5-Star Rating

    private func primaryActionDeck(_ detail: VideoDetailResponse) -> some View {
        let video = detail.video
        let isResumable = !video.isWatched && video.watchPosition > 2

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                CinemaFlowLayout(spacing: 10, lineSpacing: 10) {
                    Button {
                        appState.playVideo(
                            id: video.id,
                            title: video.effectiveTitle,
                            startSeconds: isResumable ? video.watchPosition : 0,
                            duration: video.duration,
                            sourceVersion: detail.sourceVersion,
                            forceEmbedded: true
                        )
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(verbatim: isResumable ? "继续播放 (\(MediaFormatting.durationString(seconds: video.watchPosition)))" : "播放")
                                .font(.system(size: 14, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 20)
                        .frame(height: 36)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(Capsule())
                        .shadow(color: CinemaTheme.amber.opacity(0.32), radius: 10, y: 3)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)

                    actionPill(icon: "play.rectangle.on.rectangle", title: "用 IINA 打开") {
                        Task { await appState.openVideoInIINA(videoID: video.id) }
                    }

                    if appState.activeProfile.isLocal {
                        actionPill(icon: "folder", title: "在访达中显示") {
                            Task { await appState.revealVideoInFinder(videoID: video.id) }
                        }
                    }

                    actionPill(
                        icon: video.isFavorite ? "heart.fill" : "heart",
                        title: video.isFavorite ? "已收藏" : "收藏",
                        tint: video.isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary
                    ) {
                        toggleFavorite(video)
                    }

                    actionPill(
                        icon: video.isWatched ? "checkmark.circle.fill" : "checkmark.circle",
                        title: video.isWatched ? "已看" : "标为已看",
                        tint: video.isWatched ? CinemaTheme.emerald : CinemaTheme.inkPrimary
                    ) {
                        toggleWatched(video)
                    }

                    if appState.api.capabilities.videoEdit {
                        actionPill(icon: "scissors", title: "剪辑") {
                            appState.openStudioEditor(videoID: video.id, title: video.effectiveTitle)
                        }

                        actionPill(icon: "rectangle.2.swap", title: "换成高清画面…") {
                            appState.openHDPicker(for: video)
                        }
                    }

                    actionPill(icon: "square.and.pencil", title: "编辑资料") {
                        prepareEditMetadata(detail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    showTrashConfirm = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("移入废纸篓")
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(CinemaTheme.crimson)
                    .padding(.horizontal, 13)
                    .frame(height: 36)
                    .background(CinemaTheme.crimson.opacity(0.12))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.crimson.opacity(0.28), lineWidth: 1))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
            }

            // Inline 5-star half-step rating bar
            HStack(spacing: 12) {
                Text("个人评分")
                    .font(CinemaTheme.cardTitle(13))
                    .foregroundStyle(CinemaTheme.inkSecondary)

                HStack(spacing: 5) {
                    ForEach(1...5, id: \.self) { star in
                        let full = Double(star) * 2.0
                        let half = full - 1.0
                        let icon = draftRating >= full ? "star.fill" : (draftRating >= half ? "star.leadinghalf.filled" : "star")
                        Image(systemName: icon)
                            .font(.system(size: 17))
                            .foregroundStyle(draftRating >= half ? CinemaTheme.amberBright : CinemaTheme.inkMuted)
                            .onTapGesture {
                                let target = abs(draftRating - full) < 0.01 ? half : full
                                commitRating(target)
                            }
                    }
                }

                if draftRating > 0 {
                    Text(String(format: "%.1f / 10", draftRating))
                        .font(CinemaTheme.metadata(13))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Button("清除") { commitRating(0) }
                        .font(.system(size: 11.5))
                        .foregroundStyle(CinemaTheme.inkMuted)
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
    }

    private func actionPill(
        icon: String,
        title: String,
        tint: Color = CinemaTheme.inkPrimary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(height: 36)
            .cinemaPill(active: false)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tags & Inline Pending AI Tag Candidates

    private func tagsAndPendingAISection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(
                title: "标签",
                actionTitle: "管理标签",
                actionIcon: "plus"
            ) {
                showTagSheet = true
            }

            if detail.video.tags.isEmpty {
                Text(detail.aiTagCandidates.isEmpty ? "暂无标签" : "暂无已采纳标签")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CinemaTheme.inkMuted)
            } else {
                CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(detail.video.tags) { tag in
                        CinemaTagChip(
                            tag: tag,
                            removable: true,
                            onTap: {
                                appState.pendingLibraryTagID = tag.id
                                appState.selectedSection = .library
                                appState.activeDetailVideoID = nil
                            },
                            onRemove: {
                                removeTag(tag.id)
                            }
                        )
                    }
                }
            }

            if !detail.aiTagCandidates.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("待审 AI 标签（\(detail.aiTagCandidates.count)）", systemImage: "sparkles")
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.amberBright)
                        Spacer()
                        Button {
                            mutateAITag(action: "reject_all", candidateID: nil, busyKey: "reject_all")
                        } label: {
                            Text("全部忽略")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .disabled(aiTagBusyKey != nil)

                        Button {
                            mutateAITag(action: "approve_all", candidateID: nil, busyKey: "approve_all")
                        } label: {
                            Text(aiTagBusyKey == "approve_all" ? "采纳中…" : "全部采纳")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(CinemaTheme.canvas)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(CinemaTheme.amberGradient)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(aiTagBusyKey != nil)
                    }

                    ForEach(detail.aiTagCandidates) { candidate in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(candidate.displayLabel)
                                        .font(CinemaTheme.cardTitle(13))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Text(candidate.isNewTag ? "新标签" : "已有")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(candidate.isNewTag ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(CinemaTheme.surfaceHighlight)
                                        .clipShape(Capsule())
                                }
                                if !candidate.reasoning.isEmpty {
                                    Text(candidate.reasoning)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            Button("采纳") {
                                mutateAITag(action: "approve", candidateID: candidate.id, busyKey: "a_\(candidate.id)")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CinemaTheme.amberBright)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(CinemaTheme.amber.opacity(0.15))
                            .clipShape(Capsule())
                            .buttonStyle(.plain)
                            .disabled(aiTagBusyKey != nil)

                            Button("忽略") {
                                mutateAITag(action: "reject", candidateID: candidate.id, busyKey: "r_\(candidate.id)")
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .buttonStyle(.plain)
                            .disabled(aiTagBusyKey != nil)
                        }
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated.opacity(0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(14)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
            }
        }
    }

    // MARK: - Humanized Film Guide (内容分析)

    private func contentAnalysisGuideSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(CinemaTheme.amber)
                        .frame(width: 3, height: 18)
                    Text("人文观影导览")
                        .font(CinemaTheme.sectionTitle(20))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }

                if let analysis = activeAnalysis {
                    if analysis.isPartial {
                        CinemaMetaBadge(text: "部分汇总", highlighted: true)
                    } else if analysis.freshness == "stale_source" || analysis.freshness == "stale_subtitle" {
                        CinemaMetaBadge(text: "源文件已更新", highlighted: true)
                    }
                }

                Spacer()

                // Inline quality tier selector (zero modals)
                Menu {
                    Button { selectedTier = "economy" } label: {
                        Label("省流模式", systemImage: selectedTier == "economy" ? "checkmark" : "")
                    }
                    Button { selectedTier = "balanced" } label: {
                        Label("均衡模式", systemImage: selectedTier == "balanced" ? "checkmark" : "")
                    }
                    Button { selectedTier = "detailed" } label: {
                        Label("精细模式", systemImage: selectedTier == "detailed" ? "checkmark" : "")
                    }
                    if activeAnalysis != nil {
                        Divider()
                        Button(role: .destructive) {
                            Task { await deleteAnalysisNow() }
                        } label: {
                            Label("清除当前导览", systemImage: "trash")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(tierDisplayLabel(selectedTier))
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9))
                    }
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .cinemaPill(active: false)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                // 1-click Analyze / Re-analyze button (ZERO confirmation / disclosure modal!)
                Button {
                    Task { await startAnalysisNow() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .bold))
                        Text(isStartingAnalysis ? "启动中…" : (activeAnalysis != nil ? "重新分析" : "分析内容"))
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundStyle(CinemaTheme.canvas)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(CinemaTheme.amberGradient)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isStartingAnalysis || hasActiveJob)
            }

            // Live job progress banner
            if let job = latestJob, job.isActive {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        ProgressView().controlSize(.small).tint(CinemaTheme.amberBright)
                        Text(job.phaseLabel)
                            .font(CinemaTheme.cardTitle(13))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer()
                        if job.totalWindows > 0 {
                            Text("\(job.completedWindows) / \(job.totalWindows) 窗口")
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.amberBright)
                        }
                        Button("取消") {
                            Task { await cancelJob(job) }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CinemaTheme.crimson)
                        .buttonStyle(.plain)
                    }
                    CinemaProgressBar(progress: job.totalWindows > 0 ? job.progressRatio : 0.08, height: 4)
                }
                .padding(14)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD, elevated: true)
            } else if let job = latestJob, job.isResumable {
                // Failed / Interrupted banner with Resume & Partial Reduce
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(job.errorMessage.isEmpty ? "内容分析未完成（\(job.errorCode)）" : job.errorMessage)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer()
                    }
                    HStack(spacing: 10) {
                        Button("续跑未完成窗口") {
                            Task { await resumeJob(job, allowPartial: false) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CinemaTheme.amber)

                        if job.completedWindows > 0 && job.totalWindows > 0 {
                            Button("按已完成 \(job.completedWindows)/\(job.totalWindows) 重新汇总") {
                                Task { await resumeJob(job, allowPartial: true) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(14)
                .background(CinemaTheme.crimson.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.crimson.opacity(0.32), lineWidth: 1)
                )
            }

            if let analysis = activeAnalysis, analysis.hasContent {
                VStack(alignment: .leading, spacing: 18) {
                    // Editorial headline + essay summary + key takeaways
                    VStack(alignment: .leading, spacing: 12) {
                        if !analysis.oneLineSummary.isEmpty {
                            Text(analysis.oneLineSummary)
                                .font(CinemaTheme.sectionTitle(18))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .lineSpacing(4)
                        }

                        if !analysis.fullSummary.isEmpty {
                            Text(analysis.fullSummary)
                                .font(.system(size: 14))
                                .foregroundStyle(CinemaTheme.inkPrimary.opacity(0.92))
                                .lineSpacing(6)
                        }

                        if !analysis.keyTakeaways.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(analysis.keyTakeaways, id: \.self) { point in
                                    HStack(alignment: .top, spacing: 8) {
                                        Circle()
                                            .fill(CinemaTheme.amber)
                                            .frame(width: 5, height: 5)
                                            .padding(.top, 6)
                                        Text(point)
                                            .font(.system(size: 13))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                            .lineSpacing(3)
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cinemaCard(cornerRadius: CinemaTheme.radiusMD)

                    // Facets
                    if !analysis.facets.isEmpty {
                        CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                            ForEach(analysis.facets) { facet in
                                HStack(spacing: 5) {
                                    Text(facet.keyDisplayName)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(CinemaTheme.amberBright)
                                    Text(facet.value)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(CinemaTheme.surfaceElevated)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                            }
                        }
                    }

                    // Visual Highlights (高能看点) with frame thumbnails seeking player on click!
                    if !analysis.highlights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("高能看点")
                                .font(CinemaTheme.cardTitle(14.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270, maximum: 360), spacing: 14)], spacing: 14) {
                                ForEach(analysis.highlights) { item in
                                    highlightCard(item, detail: detail)
                                }
                            }
                        }
                    }

                    // Timeline Events (时间线)
                    if !analysis.events.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) { showTimeline.toggle() }
                            } label: {
                                HStack {
                                    Text("完整时间线（\(analysis.events.count) 幕）")
                                        .font(CinemaTheme.cardTitle(14))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    Image(systemName: showTimeline ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                            }
                            .buttonStyle(.plain)

                            if showTimeline {
                                VStack(spacing: 8) {
                                    ForEach(analysis.events) { event in
                                        timelineRow(event, detail: detail)
                                    }
                                }
                            }
                        }
                    }
                }
            } else if !hasActiveJob {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 16))
                        .foregroundStyle(CinemaTheme.inkMuted)
                    Text("暂无内容分析")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkMuted)
                    Spacer()
                }
                .padding(14)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
            }
        }
    }

    private func highlightCard(_ item: TimelineEventView, detail: VideoDetailResponse) -> some View {
        Button {
            appState.playVideo(
                id: detail.video.id,
                title: detail.video.effectiveTitle,
                startSeconds: item.jumpSeconds,
                duration: detail.video.duration,
                sourceVersion: detail.sourceVersion,
                forceEmbedded: true
            )
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            RemoteAsyncImage(
                                path: "/api/ios/v1/videos/\(detail.video.id)/frame",
                                queryItems: [
                                    URLQueryItem(name: "ms", value: String(item.frameMs)),
                                    URLQueryItem(name: "w", value: "320"),
                                ],
                                contentMode: .fill
                            ) {
                                ZStack {
                                    CinemaTheme.surfaceElevated
                                    Image(systemName: "sparkles")
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                            }
                        }
                        .clipped()

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.75)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    HStack {
                        Text(item.formattedStart)
                            .font(CinemaTheme.metadata(11))
                            .fontWeight(.bold)
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(CinemaTheme.amber)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Spacer()
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(CinemaTheme.inkPrimary.opacity(0.9))
                    }
                    .padding(8)
                }
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title.isEmpty ? item.description : item.title)
                        .font(CinemaTheme.cardTitle(13))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)
                    if !item.highlightReason.isEmpty {
                        Text(item.highlightReason)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(2)
                    } else if !item.description.isEmpty {
                        Text(item.description)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            }
            .padding(8)
            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
        .buttonStyle(.plain)
    }

    private func timelineRow(_ event: TimelineEventView, detail: VideoDetailResponse) -> some View {
        Button {
            appState.playVideo(
                id: detail.video.id,
                title: detail.video.effectiveTitle,
                startSeconds: event.jumpSeconds,
                duration: detail.video.duration,
                sourceVersion: detail.sourceVersion,
                forceEmbedded: true
            )
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(event.formattedStart)
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.amberBright)
                    .frame(width: 58, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(event.title.isEmpty ? "场景 #\(event.eventSeq)" : event.title)
                            .font(CinemaTheme.cardTitle(13))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        if !event.mood.isEmpty {
                            Text(event.mood)
                                .font(CinemaTheme.caption(10.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(CinemaTheme.surfaceHighlight)
                                .clipShape(Capsule())
                        }
                    }
                    if !event.description.isEmpty {
                        Text(event.description)
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineSpacing(2)
                    }
                }
                Spacer()
                Image(systemName: "play.circle")
                    .foregroundStyle(CinemaTheme.inkMuted)
            }
            .padding(12)
            .cinemaCard(cornerRadius: CinemaTheme.radiusSM)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Interactive Video QA (影片问答)

    private func videoQASection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(CinemaTheme.amber)
                        .frame(width: 3, height: 18)
                    Text("影片问答")
                        .font(CinemaTheme.sectionTitle(20))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }

                Spacer()

                if !qaTurns.isEmpty {
                    Button("清空") {
                        cancelActiveQAIfNeeded()
                        qaTurns = []
                        qaSessionID = ""
                        qaError = nil
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                if let prep = qaPrep, !prep.canAsk {
                    HStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                            .font(.system(size: 14))
                            .foregroundStyle(CinemaTheme.inkMuted)
                        Text(qaUnavailableLabel(prep.unavailableReason))
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Spacer()
                        if prep.unavailableReason == "qa_disabled" {
                            Button {
                                Task { await enableVideoQANow() }
                            } label: {
                                Text(isEnablingQA ? "开启中…" : "开启影片问答")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(CinemaTheme.canvas)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(CinemaTheme.amberGradient)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(isEnablingQA)
                        }
                    }
                } else {
                    if !qaTurns.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(qaTurns) { turn in
                                qaTurnRow(turn, detail: detail)
                            }
                        }
                    }

                    if let qaError, !qaError.isEmpty {
                        Text(qaError)
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(CinemaTheme.crimson)
                    }

                    HStack(spacing: 8) {
                        TextField("提问本片内容、台词或画面细节…", text: $qaInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                                    .stroke(CinemaTheme.hairline, lineWidth: 1)
                            )
                            .disabled(isAskingQA)
                            .onSubmit { submitVideoQA() }

                        if isAskingQA {
                            ProgressView()
                                .controlSize(.small)
                                .tint(CinemaTheme.amberBright)
                            Button("停止") {
                                cancelActiveQAIfNeeded()
                            }
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.crimson)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(CinemaTheme.crimson.opacity(0.12))
                            .clipShape(Capsule())
                            .buttonStyle(.plain)
                        } else {
                            let canSend = !qaInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            Button {
                                submitVideoQA()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "paperplane.fill")
                                        .font(.system(size: 11, weight: .bold))
                                    Text("发送")
                                        .font(.system(size: 12.5, weight: .bold))
                                }
                                .foregroundStyle(canSend ? CinemaTheme.canvas : CinemaTheme.inkMuted)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7.5)
                                .background(canSend ? AnyShapeStyle(CinemaTheme.amberGradient) : AnyShapeStyle(CinemaTheme.surfaceHighlight))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canSend)
                        }
                    }
                }
            }
            .padding(14)
            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
    }

    private func qaTurnRow(_ turn: VideoQATurnItem, detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(turn.question)
                .font(CinemaTheme.cardTitle(13))
                .foregroundStyle(CinemaTheme.inkPrimary)

            if !turn.answer.toolSteps.isEmpty {
                CinemaFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(turn.answer.toolSteps.enumerated()), id: \.offset) { _, step in
                        HStack(spacing: 4) {
                            Image(systemName: step.systemIcon)
                                .font(.system(size: 10))
                                .foregroundStyle(CinemaTheme.inkMuted)
                            Text(step.chipLabel)
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 0.8))
                    }
                }
            }

            Text(turn.answer.answer)
                .font(.system(size: 13.5))
                .foregroundStyle(CinemaTheme.inkPrimary.opacity(0.92))
                .lineSpacing(4.5)
                .textSelection(.enabled)

            if !turn.answer.citations.isEmpty {
                CinemaFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(turn.answer.citations) { cit in
                        Button {
                            appState.playVideo(
                                id: detail.video.id,
                                title: detail.video.effectiveTitle,
                                startSeconds: cit.jumpSeconds,
                                duration: detail.video.duration,
                                sourceVersion: detail.sourceVersion,
                                forceEmbedded: true
                            )
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                Text(cit.formattedStart)
                                    .font(CinemaTheme.metadata(11.5))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(CinemaTheme.amberBright)
                                if !cit.label.isEmpty {
                                    Text(cit.label)
                                        .font(CinemaTheme.caption(11))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(CinemaTheme.amber.opacity(0.11))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CinemaTheme.amber.opacity(0.32), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CinemaTheme.surfaceElevated.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
    }

    private func qaUnavailableLabel(_ reason: String) -> String {
        switch reason {
        case "qa_disabled": return "影片问答未开启"
        case "analysis_and_subtitle_missing": return "需先生成字幕或运行内容分析"
        case "source_unavailable": return "原片暂不可访问"
        default: return "需先在设置中配置 AI 模型"
        }
    }

    // MARK: - Bookmarks, Synopsis, People/Collections, Similar

    private func bookmarksSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(
                title: "片段书签",
                actionTitle: "新建书签",
                actionIcon: "bookmark.fill"
            ) {
                newBookmarkTitle = ""
                newBookmarkNote = ""
                newBookmarkSeconds = String(Int(detail.video.watchPosition))
                showAddBookmark = true
            }

            if detail.bookmarks.isEmpty {
                Text("暂无片段书签")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CinemaTheme.inkMuted)
            } else {
                VStack(spacing: 8) {
                    ForEach(detail.bookmarks) { bm in
                        HStack(spacing: 12) {
                            Button {
                                appState.playVideo(
                                    id: detail.video.id,
                                    title: detail.video.effectiveTitle,
                                    startSeconds: bm.startSeconds,
                                    duration: detail.video.duration,
                                    sourceVersion: detail.sourceVersion,
                                    forceEmbedded: true
                                )
                            } label: {
                                HStack(spacing: 10) {
                                    Text(bm.formattedTime)
                                        .font(CinemaTheme.metadata(12))
                                        .foregroundStyle(CinemaTheme.amberBright)
                                        .frame(width: 58, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bm.title)
                                            .font(CinemaTheme.cardTitle(13))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                        if !bm.note.isEmpty {
                                            Text(bm.note)
                                                .font(CinemaTheme.caption(11.5))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                deleteBookmark(bm)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(11)
                        .cinemaCard(cornerRadius: CinemaTheme.radiusSM)
                    }
                }
            }
        }
    }

    private func synopsisCard(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CinemaSectionHeader(title: "影片简介")
            Text(detail.description)
                .font(.system(size: 13.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .lineSpacing(5)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
    }

    private func peopleAndCollectionsBar(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(title: "人物与合集")
            CinemaFlowLayout(spacing: 10, lineSpacing: 10) {
                ForEach(detail.people) { person in
                    HStack(spacing: 8) {
                        RemoteAsyncImage(path: "/api/ios/v1/thumb/person/\(person.id)", contentMode: .fill) {
                            CinemaTheme.surfaceHighlight
                        }
                        .frame(width: 24, height: 24)
                        .clipShape(Circle())
                        Text(person.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .cinemaCard(cornerRadius: 20, elevated: true)
                }

                ForEach(detail.collections) { col in
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 11))
                            .foregroundStyle(CinemaTheme.amberBright)
                        Text(col.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .cinemaCard(cornerRadius: 20, elevated: true)
                }
            }
        }
    }

    private func similarRail(_ similar: [VideoCard]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(title: "相似影片")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(similar) { item in
                        VideoPosterCard(
                            video: item,
                            landscape: true,
                            onOpenDetail: { appState.openVideoDetail(videoID: item.id) }
                        )
                        .frame(width: 224)
                    }
                }
            }
        }
    }

    // MARK: - Inline Sheets

    private var editMetadataSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑影片资料")
                .font(CinemaTheme.sectionTitle(18))
            TextField("片名", text: $editTitle)
                .textFieldStyle(.roundedBorder)
            TextField("原名（可选）", text: $editOriginalTitle)
                .textFieldStyle(.roundedBorder)
            TextField("年份（例如 2024）", text: $editYear)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $editDescription)
                .frame(height: 110)
                .padding(6)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("取消") { showEditMetadata = false }
                Button("保存") { saveMetadata() }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(CinemaTheme.surface)
    }

    private var addBookmarkSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建片段书签")
                .font(CinemaTheme.sectionTitle(18))
            TextField("书签标题", text: $newBookmarkTitle)
                .textFieldStyle(.roundedBorder)
            TextField("起始秒数（例如 125）", text: $newBookmarkSeconds)
                .textFieldStyle(.roundedBorder)
            TextField("备注（可选）", text: $newBookmarkNote)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { showAddBookmark = false }
                Button("添加") { submitNewBookmark() }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(newBookmarkTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400)
        .background(CinemaTheme.surface)
    }

    // MARK: - Actions & API Calls

    private func tierDisplayLabel(_ tier: String) -> String {
        switch tier {
        case "economy": return "省流"
        case "detailed": return "精细"
        default: return "均衡"
        }
    }

    private func loadAll(silent: Bool) async {
        if !silent { isLoading = true }
        defer { isLoading = false }
        await loadDetailOnly()
        await refreshContentAnalysis()
        await refreshVideoQA()
    }

    private func refreshVideoQA() async {
        if let prep = try? await appState.api.fetchVideoQAPreparation(videoID: videoID) {
            qaPrep = prep
        }
    }

    private func enableVideoQANow() async {
        isEnablingQA = true
        defer { isEnablingQA = false }
        do {
            _ = try await appState.api.updateSettingsPatch(["video_qa_enabled": .bool(true)])
            await refreshVideoQA()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func resetQAState() {
        cancelActiveQAIfNeeded()
        qaPrep = nil
        qaTurns = []
        qaSessionID = ""
        qaInput = ""
        qaError = nil
    }

    private func cancelActiveQAIfNeeded() {
        qaTask?.cancel()
        qaTask = nil
        if let reqID = qaActiveRequestID {
            qaActiveRequestID = nil
            let vid = videoID
            Task { try? await appState.api.cancelVideoQA(videoID: vid, requestID: reqID) }
        }
        isAskingQA = false
    }

    private func submitVideoQA() {
        let question = qaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAskingQA else { return }
        qaInput = ""
        qaError = nil
        isAskingQA = true
        let reqID = UUID().uuidString
        qaActiveRequestID = reqID
        let currentSession = qaSessionID
        let vid = videoID

        qaTask = Task {
            defer {
                if qaActiveRequestID == reqID {
                    qaActiveRequestID = nil
                    isAskingQA = false
                }
            }
            do {
                let ans = try await appState.api.askVideoQA(
                    videoID: vid,
                    question: question,
                    sessionID: currentSession.isEmpty ? nil : currentSession,
                    requestID: reqID,
                    autoVisualInspect: true
                )
                guard !Task.isCancelled else { return }
                qaSessionID = ans.sessionID
                qaTurns.append(VideoQATurnItem(id: ans.id, question: question, answer: ans))
            } catch is CancellationError {
                // cancelled by user
            } catch {
                guard !Task.isCancelled else { return }
                if case .httpStatus(409, let code, _) = error as? APIError, code == "video_qa_session_expired" {
                    qaSessionID = ""
                }
                qaError = error.localizedDescription
            }
        }
    }

    private func loadDetailOnly() async {
        do {
            let fetched = try await appState.api.fetchVideoDetail(id: videoID)
            detail = fetched
            draftRating = fetched.video.rating
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshContentAnalysis() async {
        if let payload = try? await appState.api.fetchContentAnalysis(videoID: videoID) {
            analysisPayload = payload
        }
    }

    private func startAnalysisNow() async {
        isStartingAnalysis = true
        defer { isStartingAnalysis = false }
        do {
            _ = try await appState.api.startContentAnalysis(videoID: videoID, qualityTier: selectedTier)
            appState.showToast("已开始分析视频内容")
            await refreshContentAnalysis()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func resumeJob(_ job: ContentAnalysisJob, allowPartial: Bool) async {
        do {
            _ = try await appState.api.resumeContentAnalysis(videoID: videoID, jobID: job.id, allowPartial: allowPartial)
            appState.showToast(allowPartial ? "正在按已完成窗口汇总…" : "已从检查点继续分析")
            await refreshContentAnalysis()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func cancelJob(_ job: ContentAnalysisJob) async {
        do {
            _ = try await appState.api.cancelContentAnalysis(videoID: videoID, jobID: job.id, revision: job.revision)
            appState.showToast("已取消当前分析任务")
            await refreshContentAnalysis()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteAnalysisNow() async {
        do {
            _ = try await appState.api.deleteContentAnalysis(videoID: videoID)
            detail?.contentAnalysis = nil
            await refreshContentAnalysis()
            appState.showToast("已清除本片内容导览")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func toggleFavorite(_ video: VideoCard) {
        let next = !video.isFavorite
        detail?.video.isFavorite = next
        Task {
            do {
                try await appState.api.patchVideo(id: video.id, favorite: next)
                appState.libraryRefreshToken += 1
            } catch {
                detail?.video.isFavorite = !next
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func toggleWatched(_ video: VideoCard) {
        let next = !video.isWatched
        detail?.video.isWatched = next
        Task {
            do {
                try await appState.api.patchVideo(id: video.id, watched: next)
                appState.libraryRefreshToken += 1
            } catch {
                detail?.video.isWatched = !next
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func commitRating(_ value: Double) {
        draftRating = value
        detail?.video.rating = value
        Task {
            do {
                if value <= 0 {
                    try await appState.api.patchVideo(id: videoID, clearRating: true)
                } else {
                    try await appState.api.patchVideo(id: videoID, personalRating: value)
                }
                appState.libraryRefreshToken += 1
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func removeTag(_ tagID: Int) {
        detail?.video.tags.removeAll { $0.id == tagID }
        Task {
            do {
                try await appState.api.removeVideoTag(videoID: videoID, tagID: tagID)
                appState.libraryRefreshToken += 1
            } catch {
                await loadDetailOnly()
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func mutateAITag(action: String, candidateID: Int?, busyKey: String) {
        aiTagBusyKey = busyKey
        Task {
            defer { aiTagBusyKey = nil }
            do {
                let res = try await appState.api.mutateVideoAITags(videoID: videoID, action: action, candidateID: candidateID)
                detail?.video.tags = res.tags
                detail?.aiTagCandidates = res.aiTagCandidates
                appState.libraryRefreshToken += 1
                await appState.refreshBadgeCounts()
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func prepareEditMetadata(_ detail: VideoDetailResponse) {
        editTitle = detail.video.effectiveTitle
        editOriginalTitle = detail.video.originalTitle
        editYear = detail.video.year > 0 ? String(detail.video.year) : ""
        editDescription = detail.description
        showEditMetadata = true
    }

    private func saveMetadata() {
        showEditMetadata = false
        let yearInt = Int(editYear.trimmingCharacters(in: .whitespacesAndNewlines))
        Task {
            do {
                try await appState.api.patchVideo(
                    id: videoID,
                    displayTitle: editTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                    originalTitle: editOriginalTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                    description: editDescription,
                    year: yearInt,
                    clearYear: yearInt == nil
                )
                appState.showToast("资料已保存")
                await loadDetailOnly()
                appState.libraryRefreshToken += 1
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func submitNewBookmark() {
        let title = newBookmarkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let sec = Double(newBookmarkSeconds.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        showAddBookmark = false
        Task {
            do {
                let bm = try await appState.api.saveBookmark(
                    videoID: videoID,
                    title: title,
                    note: newBookmarkNote.trimmingCharacters(in: .whitespacesAndNewlines),
                    startMs: Int64(max(0, sec) * 1000),
                    sourceVersion: detail?.sourceVersion ?? ""
                )
                detail?.bookmarks.append(bm)
                detail?.bookmarks.sort { $0.startMs < $1.startMs }
                appState.showToast("已添加书签")
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func deleteBookmark(_ bm: VideoBookmark) {
        detail?.bookmarks.removeAll { $0.id == bm.id }
        Task {
            do {
                try await appState.api.deleteBookmark(videoID: videoID, bookmarkID: bm.id, revision: bm.revision)
            } catch {
                await loadDetailOnly()
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func executeTrash(deleteFile: Bool) {
        Task {
            do {
                try await appState.api.trashVideo(id: videoID, deleteFile: deleteFile, sourceVersion: detail?.sourceVersion ?? "")
                appState.showToast(deleteFile ? "已移入废纸篓" : "已从片库移除记录")
                appState.libraryRefreshToken += 1
                appState.activeDetailVideoID = nil
                dismiss()
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
