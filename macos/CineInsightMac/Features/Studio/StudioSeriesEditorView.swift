import AppKit
import SwiftUI

struct StudioSeriesEditorView: View {
    let request: StudioEditorRequest
    let onClose: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var session = StudioSeriesEditorSession()
    @State private var keyMonitor: Any?

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Keep top bar and status banners above scrolling content and opt backgrounds/dividers
                // out of safe-area expansion so top-bar controls remain clickable in frameless titlebar.
                VStack(spacing: 0) {
                    topBar
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                    StudioDraftStatusBanners(draft: session.draft) { msg, isErr in
                        appState.showToast(msg, isError: isErr)
                    }

                    if session.isAnalyzing {
                        analyzingBanner
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    } else if let analysisError = session.analysisError {
                        analysisMessageBanner(text: analysisError, isError: true)
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    } else if let analysisNotice = session.analysisNotice {
                        analysisMessageBanner(text: analysisNotice, isError: false)
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    }

                    if let sourcesError = session.draft.sourcesError {
                        sourcesErrorBanner(sourcesError)
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    }
                }
                .zIndex(1)

                if session.draft.isOpening {
                    loadingState
                } else if let openError = session.draft.openError {
                    errorState(openError)
                } else {
                    editorBody
                }
            }

            if session.showExportSheet {
                ZStack {
                    Color.black.opacity(0.62)
                        .ignoresSafeArea()
                        .onTapGesture {
                            session.showExportSheet = false
                        }

                    StudioCommonExportSheet(
                        draft: session.draft,
                        api: appState.api,
                        title: StudioSeriesEditorModel.exportSheetTitle(exportableCount: session.exportableEpisodeCount),
                        primaryButtonTitle: "导出 \(session.exportableEpisodeCount) 集",
                        groupWarningsByCode: true,
                        onEnqueued: {
                            session.showExportSheet = false
                            session.shutdownImmediately()
                            Task { await appState.refreshVideoEditStatusCount() }
                            appState.showToast("已开始导出，可以继续看片")
                            onClose()
                        },
                        onDismiss: {
                            session.showExportSheet = false
                        },
                        summaryContent: { preflight in
                            StudioMultiOutputExportSummaryView(
                                preflight: preflight,
                                isChecking: preflight == nil,
                                fallbackItemCount: session.exportableEpisodeCount
                            )
                        },
                        extraOptions: { _, _ in EmptyView() }
                    )
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(20)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .task(id: request.id) {
            session.openIfNeeded(request: request, api: appState.api, profile: appState.activeProfile)
        }
        .onChange(of: session.draft.sources) { _, _ in
            session.handleSourcesUpdated()
        }
        .onChange(of: appState.videoEditEventToken) { _, _ in
            if let ev = appState.lastVideoEditEvent {
                session.handleVideoEditSSE(ev)
            }
        }
        .onChange(of: appState.videoEditReconnectToken) { _, _ in
            session.handleSSEReconnected()
        }
        .onChange(of: appState.activePlayer != nil) { _, hasPlayer in
            if hasPlayer {
                session.stopPreview()
            }
        }
        .onAppear {
            appState.activeStudioSession = session.draft
            installKeyMonitor()
            session.openIfNeeded(request: request, api: appState.api, profile: appState.activeProfile)
        }
        .onDisappear {
            let retiring = session
            if appState.activeStudioSession === retiring.draft {
                appState.activeStudioSession = nil
            }
            removeKeyMonitor()
            retiring.handleViewDisappear { msg in
                appState.showToastOrDefer(msg, isError: false)
            }
            session = StudioSeriesEditorSession()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            WindowDragStrip()

            HStack(spacing: 10) {
                Color.clear
                    .frame(width: appState.isWindowFullScreen ? 12 : 78, height: 1)
                    .allowsHitTesting(false)

                StudioIconButton(
                    systemImage: "chevron.left",
                    label: "返回",
                    isDisabled: session.draft.isClosing
                ) {
                    session.closeCleanly(onFinished: onClose)
                }
                .accessibilityIdentifier("studio.series.back")

                Text(session.displayTitle)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if !session.items.isEmpty {
                    Text("\(session.items.count) 集")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .fixedSize()
                }

                HStack(spacing: 6) {
                    targetToggleChip(.intro)
                    targetToggleChip(.outro)
                }

                if let statusText = session.draft.saveStatusText, !session.isAnalyzing {
                    Text(statusText)
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }

                Spacer(minLength: 8)

                StudioIconButton(
                    systemImage: "arrow.uturn.backward",
                    label: "撤销（⌘Z）",
                    isDisabled: !session.canUndo || session.draft.isOpening
                ) {
                    session.undo()
                }
                .accessibilityIdentifier("studio.series.undo")

                StudioIconButton(
                    systemImage: "arrow.uturn.forward",
                    label: "重做（⇧⌘Z）",
                    isDisabled: !session.canRedo || session.draft.isOpening
                ) {
                    session.redo()
                }
                .accessibilityIdentifier("studio.series.redo")

                if !session.isAnalyzing {
                    StudioPillButton(
                        title: "重新识别",
                        isDisabled: !session.canAnalyze
                    ) {
                        session.startAnalysis { msg, isErr in
                            appState.showToast(msg, isError: isErr)
                        }
                    }
                    .accessibilityIdentifier("studio.series.reanalyze")
                }

                if session.unresolvedEpisodeCount > 0 && !session.isAnalyzing {
                    Text("还有 \(session.unresolvedEpisodeCount) 集要处理")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .fixedSize()
                }

                StudioPrimaryButton(
                    title: "导出 \(session.exportableEpisodeCount) 集…",
                    isDisabled: !session.canExport
                ) {
                    session.stopPreview()
                    session.showExportSheet = true
                }
                .accessibilityIdentifier("studio.series.export")
            }
            .padding(.trailing, 20)
        }
        .frame(height: 54)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private func targetToggleChip(_ kind: StudioSeriesCutKind) -> some View {
        let enabled = session.isTargetEnabled(kind)
        let isOnlyRemaining = enabled && session.enabledTargets.count <= 1
        return StudioChipButton(
            title: kind.displayName,
            active: enabled,
            isDisabled: session.isAnalyzing || session.draft.isOpening || isOnlyRemaining
        ) {
            session.toggleTarget(kind)
        }
        .accessibilityIdentifier("studio.series.target.\(kind.rawValue)")
    }

    // MARK: - Status Banners

    private var analyzingBanner: some View {
        let percent = Int((max(0, min(1, session.analysisProgress)) * 100).rounded())
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                Text("正在识别片头片尾… \(percent)%")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .fixedSize()
                StudioLinearProgressBar(progress: session.analysisProgress)
                    .frame(maxWidth: 260)
                if let pollErr = session.analysisPollError {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(pollErr)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                            .lineLimit(1)
                    }
                } else if let cancelErr = session.analysisError {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(cancelErr)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if session.analysisPollError != nil {
                    StudioPillButton(title: "重试") {
                        session.retryFollowAnalysis()
                    }
                    .accessibilityIdentifier("studio.series.retryFollow")
                }
                StudioPillButton(
                    title: session.isCancellingAnalysis ? "正在取消…" : "取消",
                    isDisabled: session.isCancellingAnalysis
                ) {
                    session.cancelAnalysis { msg, isErr in
                        appState.showToast(msg, isError: isErr)
                    }
                }
                .accessibilityIdentifier("studio.series.cancelAnalyze")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(CinemaTheme.surface, ignoresSafeAreaEdges: [])
        }
    }

    private func analysisMessageBanner(text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(isError ? CinemaTheme.crimson : CinemaTheme.inkSecondary)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(2)
            Spacer(minLength: 8)
            StudioPillButton(title: "重新识别", isDisabled: !session.canAnalyze) {
                session.startAnalysis { msg, isErr in
                    appState.showToast(msg, isError: isErr)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(
            (isError ? CinemaTheme.crimson.opacity(0.10) : CinemaTheme.surfaceElevated),
            ignoresSafeAreaEdges: []
        )
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private func sourcesErrorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CinemaTheme.crimson)
            Text("读取剧集信息失败：\(message)")
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(2)
            Spacer(minLength: 8)
            StudioPillButton(title: "重试读取") {
                session.draft.reloadSources()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(CinemaTheme.crimson.opacity(0.10), ignoresSafeAreaEdges: [])
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    // MARK: - Main Split Body

    private var editorBody: some View {
        HStack(spacing: 0) {
            episodeListColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(CinemaTheme.hairline)
                .frame(width: 1)

            inspectorColumn
                .frame(width: 400)
                .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Left Episode List (Single Flat ForEach in LazyVStack + Auto-Scroll When Offscreen)

    private var episodeListColumn: some View {
        let items = session.flatListItems
        return VStack(spacing: 0) {
            // Column headers ("开头 10 分钟" / "结尾 5 分钟")
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("剧集")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    if session.draft.isLoadingSources {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
                .frame(width: 156, alignment: .leading)

                Text(StudioSeriesCutKind.intro.columnTitle)
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(StudioSeriesCutKind.outro.columnTitle)
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])

            Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            switch item {
                            case .header(let group):
                                groupHeader(group == .needsAttention ? "需要你看一下" : "都处理好了")
                                    .id(item.id)
                            case .episode(let row):
                                episodeRowView(row)
                                    .id(item.id)
                                    .onScrollVisibilityChange(threshold: 0.9) { visible in
                                        session.visibleRowTracker.setVisible(visible, itemID: item.id)
                                    }
                                    .onDisappear {
                                        session.visibleRowTracker.markDisappeared(itemID: item.id)
                                    }
                            }
                        }
                    }
                }
                .onChange(of: session.selectedVideoID) { _, newID in
                    guard let newID else { return }
                    guard let anchorID = session.scrollAnchorID(for: newID) else { return }
                    guard !session.visibleRowTracker.isVisible(itemID: anchorID) else { return }
                    if reduceMotion {
                        proxy.scrollTo(anchorID, anchor: .center)
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(anchorID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(CinemaTheme.metadata(12))
            .foregroundStyle(CinemaTheme.inkSecondary)
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 7)
    }

    private func episodeRowView(_ row: StudioSeriesEpisodeRow) -> some View {
        let isSelected = (session.selectedVideoID == row.videoID)
        return StudioSeriesEpisodeRowButton(
            row: row,
            isSelected: isSelected,
            introEnabled: session.isTargetEnabled(.intro),
            outroEnabled: session.isTargetEnabled(.outro)
        ) {
            session.selectEpisode(row.videoID, userInitiated: true)
        }
        .accessibilityIdentifier("studio.series.row.\(row.videoID)")
    }

    // MARK: - Right Inspector (Fixed 400pt Width, No Outer ScrollView So Filmstrip Drag Never Collides)

    private var inspectorColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let row = session.selectedRow, let cut = session.selectedCut {
                let kind = session.selectedCutKind
                let window = session.selectedWindow
                let hasRange = VideoEditCutStatus.hasRange(cut.status) && cut.endMS > cut.startMS
                let sourceAvailable = row.source?.isAvailable != false

                // Episode title + Intro/Outro switcher
                HStack(alignment: .center, spacing: 8) {
                    Text(row.displayTitle)
                        .font(CinemaTheme.cardTitle(14))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(2)
                        .help(row.displayTitle)

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        ForEach(session.enabledTargets) { target in
                            StudioChipButton(
                                title: target.displayName,
                                active: session.selectedCutKind == target
                            ) {
                                session.selectCutKind(target)
                            }
                            .accessibilityIdentifier("studio.series.inspector.kind.\(target.rawValue)")
                        }
                    }
                }

                if let srcErr = row.sourceErrorText {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.crimson)
                            .padding(.top, 1)
                        Text(srcErr)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(CinemaTheme.crimson.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                }

                // 16:9 Still / Cut-Preview Stage (always dark background for crisp overlays)
                inspectorPreviewStage(row: row, sourceAvailable: sourceAvailable)

                // Window filmstrip & interactive drag/handle selector
                inspectorFilmstripSection(
                    row: row,
                    cut: cut,
                    window: window,
                    hasRange: hasRange,
                    sourceAvailable: sourceAvailable
                )

                // Endpoint frame-step controls when cut has range
                if hasRange {
                    endpointFineTuneBar(cut: cut, sourceAvailable: sourceAvailable)
                }

                // Concise guidance text
                Text(StudioSeriesEditorModel.inspectorGuidanceText(
                    cut: cut,
                    kind: kind,
                    sourceErrorText: row.sourceErrorText,
                    allTargetsSkipped: StudioSeriesEditorModel.isAllTargetsSkipped(row.item, targets: session.enabledTargets)
                ))
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let frameErr = session.frameActionError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(frameErr)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let previewErr = session.previewError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(previewErr)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Primary per-episode cut actions
                HStack(spacing: 8) {
                    if hasRange {
                        StudioPillButton(
                            title: session.isPreviewPlaying ? "停止试播" : "试播切口",
                            systemImage: session.isPreviewPlaying ? "stop.fill" : "play.fill",
                            isDisabled: session.isAnalyzing || !sourceAvailable || session.isLoadingPreview
                        ) {
                            session.toggleCutPreview()
                        }
                        .accessibilityIdentifier("studio.series.previewCut")
                    }

                    if cut.status != VideoEditCutStatus.skipped {
                        StudioPillButton(
                            title: "不剪\(kind.displayName)",
                            isDisabled: session.isAnalyzing
                        ) {
                            session.setSkippedCut(videoID: row.videoID, kind: kind)
                        }
                        .accessibilityIdentifier("studio.series.skipCut")
                    }
                }

                Spacer(minLength: 0)

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                HStack {
                    StudioPillButton(
                        title: "从这批移出",
                        destructive: true,
                        isDisabled: session.isAnalyzing || session.items.count <= 1
                    ) {
                        session.removeEpisode(row.videoID)
                    }
                    .accessibilityIdentifier("studio.series.removeEpisode")

                    Spacer()

                    if row.durationMS > 0 {
                        Text("片长 \(StudioTimeFormatting.formatClock(ms: row.durationMS))")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }
            } else {
                Text("从左侧选择一集查看")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private func inspectorPreviewStage(row: StudioSeriesEpisodeRow, sourceAvailable: Bool) -> some View {
        Color.black
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                ZStack {
                    if session.isPreviewPlaying {
                        if !session.previewUseAVKitFallback, let libPath = session.previewLibraryPath {
                            MPVPlayerRepresentable(
                                libraryPath: libPath,
                                handle: session.previewMPVHandle
                            ) { err in
                                session.fallbackPreviewToAVKit(reason: err)
                            }
                        } else if let avPlayer = session.previewAVPlayer {
                            AVKitFallbackPlayerView(player: avPlayer)
                        }

                        VStack {
                            HStack {
                                Text("正在试播切口")
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.68))
                                    .clipShape(Capsule())
                                Spacer()
                            }
                            Spacer()
                        }
                        .padding(8)
                    } else if let img = session.stillImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if session.isLoadingStill || session.isLoadingPreview {
                        ProgressView()
                            .controlSize(.small)
                    } else if !sourceAvailable {
                        VStack(spacing: 6) {
                            Image(systemName: "film.stack")
                                .font(.system(size: 22))
                                .foregroundStyle(Color.white.opacity(0.65))
                            Text("无法读取画面")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(Color.white.opacity(0.8))
                        }
                    } else if let stillErr = session.stillError {
                        VStack(spacing: 8) {
                            Text(stillErr)
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(Color.white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                            StudioPillButton(title: "重试画面") {
                                session.retrySelectedMedia()
                            }
                        }
                    } else {
                        Image(systemName: "photo")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }

                    if !session.isPreviewPlaying, let ms = session.stillMS {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(StudioTimeFormatting.formatMilliseconds(ms: ms))
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.68))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(CinemaTheme.hairline, lineWidth: 1)
            )
            .environment(\.colorScheme, .dark)
    }

    private func inspectorFilmstripSection(
        row: StudioSeriesEpisodeRow,
        cut: EditTrimCut,
        window: StudioTimeRange,
        hasRange: Bool,
        sourceAvailable: Bool
    ) -> some View {
        let visibleRange = session.visibleFilmstripRange
        let showDetailedTime = visibleRange.durationMS < 60_000
        let displayRange: StudioTimeRange? = {
            if let drag = session.dragPreviewRange {
                return drag
            }
            if hasRange {
                return StudioTimeRange(startMS: cut.startMS, endMS: cut.endMS)
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                HStack(spacing: 6) {
                    Text(showDetailedTime
                         ? StudioTimeFormatting.formatMilliseconds(ms: visibleRange.startMS)
                         : StudioTimeFormatting.formatClock(ms: visibleRange.startMS))
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .monospacedDigit()
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Text(showDetailedTime
                         ? StudioTimeFormatting.formatMilliseconds(ms: visibleRange.endMS)
                         : StudioTimeFormatting.formatClock(ms: visibleRange.endMS))
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    StudioIconButton(
                        systemImage: "minus.magnifyingglass",
                        label: "缩小胶片",
                        isDisabled: !sourceAvailable || !session.canZoomOutFilmstrip,
                        size: 22
                    ) {
                        session.zoomOutFilmstrip()
                    }
                    .accessibilityIdentifier("studio.series.zoomOut")

                    StudioIconButton(
                        systemImage: "plus.magnifyingglass",
                        label: "放大胶片",
                        isDisabled: !sourceAvailable || !session.canZoomInFilmstrip,
                        size: 22
                    ) {
                        session.zoomInFilmstrip()
                    }
                    .accessibilityIdentifier("studio.series.zoomIn")

                    StudioChipButton(
                        title: "全部",
                        isDisabled: !sourceAvailable || !session.isFilmstripZoomedIn
                    ) {
                        session.resetFilmstripZoom()
                    }
                    .accessibilityIdentifier("studio.series.zoomReset")
                }
            }
            .frame(height: 26)

            filmstripOverviewBar(
                window: window,
                visibleRange: visibleRange,
                selectedRange: displayRange,
                isZoomedIn: sourceAvailable && session.isFilmstripZoomedIn
            )

            StudioSeriesFilmstripControl(
                filmstripImage: session.filmstrip?.videoID == row.videoID && session.filmstrip?.kind == session.selectedCutKind
                    ? session.filmstrip?.image
                    : nil,
                isLoading: session.isLoadingFilmstrip,
                errorMessage: sourceAvailable ? session.filmstripError : nil,
                visibleRange: visibleRange,
                selectedRange: displayRange,
                selectedEndpoint: session.selectedEndpoint,
                isInteractive: !session.isAnalyzing && sourceAvailable && row.durationMS > 0,
                onRetry: { session.retrySelectedMedia() },
                onTapNormalizedX: { nx in
                    let ms = StudioSeriesEditorModel.timeMS(forNormalizedX: nx, in: visibleRange)
                    session.requestStill(atMS: ms)
                },
                onSelectEndpoint: { ep in
                    session.selectEndpoint(ep)
                },
                onDragChanged: { startNX, endNX in
                    let lo = min(startNX, endNX)
                    let hi = max(startNX, endNX)
                    let startMS = StudioSeriesEditorModel.timeMS(forNormalizedX: lo, in: visibleRange)
                    let endMS = StudioSeriesEditorModel.timeMS(forNormalizedX: hi, in: visibleRange)
                    let preview = endMS > startMS ? StudioTimeRange(startMS: startMS, endMS: endMS) : nil
                    let currentMS = StudioSeriesEditorModel.timeMS(forNormalizedX: endNX, in: visibleRange)
                    session.updateDragPreview(preview, throttleStillMS: currentMS)
                },
                onDragEnded: { startNX, endNX in
                    session.commitFilmstripDrag(startNormalizedX: startNX, endNormalizedX: endNX)
                },
                onEndpointDragChanged: { ep, nx in
                    guard let existing = displayRange ?? (hasRange ? StudioTimeRange(startMS: cut.startMS, endMS: cut.endMS) : nil) else { return }
                    let rawMS = StudioSeriesEditorModel.clampedEndpointTimeMS(
                        forNormalizedX: nx,
                        in: visibleRange,
                        durationMS: row.durationMS
                    )
                    let preview: StudioTimeRange
                    switch ep {
                    case .start:
                        let s = min(existing.endMS - 1, rawMS)
                        preview = StudioTimeRange(startMS: max(0, s), endMS: existing.endMS)
                    case .end:
                        let limit = row.durationMS > 0 ? row.durationMS : visibleRange.endMS
                        let e = max(existing.startMS + 1, rawMS)
                        preview = StudioTimeRange(startMS: existing.startMS, endMS: min(limit, e))
                    }
                    session.updateDragPreview(preview, throttleStillMS: ep == .start ? preview.startMS : preview.endMS)
                },
                onEndpointDragEnded: { ep, nx in
                    session.commitEndpointDrag(endpoint: ep, normalizedX: nx)
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("窗口胶片")
            .accessibilityIdentifier("studio.series.filmstrip")
        }
    }

    private func filmstripOverviewBar(
        window: StudioTimeRange,
        visibleRange: StudioTimeRange,
        selectedRange: StudioTimeRange?,
        isZoomedIn: Bool
    ) -> some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let vpX = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: visibleRange.startMS, in: window)) * w
            let vpX2 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: visibleRange.endMS, in: window)) * w
            let vpW = max(10, vpX2 - vpX)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CinemaTheme.surfaceElevated)

                if let sel = selectedRange, sel.endMS > sel.startMS {
                    let sx1 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: sel.startMS, in: window)) * w
                    let sx2 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: sel.endMS, in: window)) * w
                    Rectangle()
                        .fill(CinemaTheme.coral.opacity(isZoomedIn ? 0.55 : 0.30))
                        .frame(width: max(2, sx2 - sx1), height: geo.size.height)
                        .offset(x: sx1)
                }

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CinemaTheme.inkPrimary.opacity(isZoomedIn ? 0.14 : 0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(isZoomedIn ? CinemaTheme.inkPrimary : CinemaTheme.hairline, lineWidth: isZoomedIn ? 1.5 : 1)
                    )
                    .frame(width: vpW, height: geo.size.height)
                    .offset(x: min(max(0, vpX), max(0, w - vpW)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .contentShape(Rectangle())
            .allowsHitTesting(isZoomedIn)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isZoomedIn else { return }
                        let frac = max(0, min(1, Double(value.location.x / w)))
                        let centerMS = StudioSeriesEditorModel.timeMS(forNormalizedX: frac, in: window)
                        session.panFilmstrip(toCenterMS: centerMS)
                    }
            )
        }
        .frame(height: 10)
        .accessibilityLabel("窗口位置条")
    }

    private func endpointFineTuneBar(cut: EditTrimCut, sourceAvailable: Bool) -> some View {
        let currentMS = (session.selectedEndpoint == .start) ? cut.startMS : cut.endMS
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                StudioChipButton(
                    title: "起点 \(StudioTimeFormatting.formatClock(ms: cut.startMS))",
                    active: session.selectedEndpoint == .start,
                    isDisabled: session.isAnalyzing || !sourceAvailable
                ) {
                    session.selectEndpoint(.start)
                }
                .accessibilityIdentifier("studio.series.endpoint.start")

                StudioChipButton(
                    title: "终点 \(StudioTimeFormatting.formatClock(ms: cut.endMS))",
                    active: session.selectedEndpoint == .end,
                    isDisabled: session.isAnalyzing || !sourceAvailable
                ) {
                    session.selectEndpoint(.end)
                }
                .accessibilityIdentifier("studio.series.endpoint.end")

                Spacer(minLength: 4)

                StudioIconButton(
                    systemImage: "backward.frame",
                    label: "往前一帧（←）",
                    isDisabled: session.isAnalyzing || !sourceAvailable,
                    size: 28
                ) {
                    session.stepSelectedEndpoint(direction: -1)
                }
                .accessibilityIdentifier("studio.series.stepPrev")

                StudioIconButton(
                    systemImage: "forward.frame",
                    label: "往后一帧（→）",
                    isDisabled: session.isAnalyzing || !sourceAvailable,
                    size: 28
                ) {
                    session.stepSelectedEndpoint(direction: 1)
                }
                .accessibilityIdentifier("studio.series.stepNext")
            }

            HStack {
                Text("当前\(session.selectedEndpoint.displayName)：\(StudioTimeFormatting.formatMilliseconds(ms: currentMS))")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Spacer()
                if sourceAvailable {
                    Text("← → 逐帧")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }
        }
        .padding(10)
        .background(CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
    }

    // MARK: - Loading & Error States

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在载入剧集列表…")
                .font(.system(size: 13))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(CinemaTheme.crimson)
            Text("无法打开去片头片尾")
                .font(CinemaTheme.sectionTitle(17))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                StudioPillButton(title: "返回") {
                    onClose()
                }
                StudioPrimaryButton(title: "重试") {
                    session.open(request: request, api: appState.api, profile: appState.activeProfile)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Keyboard Shortcuts

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if let responder = NSApp.keyWindow?.firstResponder,
               (responder is NSTextView || responder is NSTextField) {
                return event
            }

            if session.showExportSheet {
                if event.keyCode == 53 {
                    session.showExportSheet = false
                    return nil
                }
                return event
            }

            if session.draft.isOpening || session.draft.openError != nil {
                if event.keyCode == 53 {
                    session.closeCleanly(onFinished: onClose)
                    return nil
                }
                return event
            }

            var mods: StudioKeyModifiers = []
            if event.modifierFlags.contains(.command) { mods.insert(.command) }
            if event.modifierFlags.contains(.option) { mods.insert(.option) }
            if event.modifierFlags.contains(.control) { mods.insert(.control) }
            if event.modifierFlags.contains(.shift) { mods.insert(.shift) }

            guard let action = StudioKeyShortcutResolver.resolve(
                keyCode: event.keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                modifiers: mods
            ) else {
                return event
            }

            switch action {
            case .undo:
                if session.canUndo {
                    session.undo()
                    return nil
                }
            case .redo:
                if session.canRedo {
                    session.redo()
                    return nil
                }
            case .escape:
                if session.isPreviewPlaying || session.isLoadingPreview {
                    session.stopPreview()
                    return nil
                }
                if session.draft.pendingCloseFailure != nil {
                    session.draft.cancelPendingClose()
                    return nil
                }
                session.closeCleanly(onFinished: onClose)
                return nil
            case .togglePlay:
                if let cut = session.selectedCut, VideoEditCutStatus.hasRange(cut.status), !session.isAnalyzing {
                    session.toggleCutPreview()
                    return nil
                }
            case .arrowLeft:
                if let cut = session.selectedCut, VideoEditCutStatus.hasRange(cut.status), !session.isAnalyzing {
                    session.stepSelectedEndpoint(direction: -1)
                    return nil
                }
            case .arrowRight:
                if let cut = session.selectedCut, VideoEditCutStatus.hasRange(cut.status), !session.isAnalyzing {
                    session.stepSelectedEndpoint(direction: 1)
                    return nil
                }
            case .arrowUp:
                session.selectAdjacentEpisode(delta: -1)
                return nil
            case .arrowDown:
                session.selectAdjacentEpisode(delta: 1)
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Episode Row Subview

private struct StudioSeriesEpisodeRowButton: View {
    let row: StudioSeriesEpisodeRow
    let isSelected: Bool
    let introEnabled: Bool
    let outroEnabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.displayTitle)
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let err = row.sourceErrorText {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(CinemaTheme.crimson)
                                Text(err)
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.crimson)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .frame(width: 156, alignment: .leading)

                    cutCell(kind: .intro, cut: row.introCut, enabled: introEnabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    cutCell(kind: .outro, cut: row.outroCut, enabled: outroEnabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(rowBackground)

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var rowBackground: Color {
        if isSelected { return CinemaTheme.surfaceElevated }
        if isHovered { return CinemaTheme.surface }
        return Color.clear
    }

    @ViewBuilder
    private func cutCell(kind: StudioSeriesCutKind, cut: EditTrimCut, enabled: Bool) -> some View {
        if !enabled {
            Text("不处理")
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.inkSecondary)
        } else {
            let hasRange = VideoEditCutStatus.hasRange(cut.status) && cut.endMS > cut.startMS
            let needsAttention = StudioSeriesEditorModel.cutNeedsAttention(cut)
            let window = StudioSeriesEditorModel.windowRange(for: kind, durationMS: row.durationMS, existingCut: cut)
            let label = StudioSeriesEditorModel.cellStatusText(cut: cut, targetEnabled: true)

            HStack(spacing: 8) {
                // Mini position bar inside the window
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(CinemaTheme.surfaceHighlight)

                        if hasRange {
                            let x1 = StudioSeriesEditorModel.normalizedX(forTimeMS: cut.startMS, in: window)
                            let x2 = StudioSeriesEditorModel.normalizedX(forTimeMS: cut.endMS, in: window)
                            let barX = CGFloat(x1) * geo.size.width
                            let barW = max(3, CGFloat(max(0, x2 - x1)) * geo.size.width)
                            Rectangle()
                                .fill(CinemaTheme.coral.opacity(0.62))
                                .frame(width: barW, height: geo.size.height)
                                .offset(x: barX)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .frame(minWidth: 36, maxWidth: .infinity)
                .frame(height: 24)

                HStack(spacing: 4) {
                    if needsAttention {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(CinemaTheme.crimson)
                    }
                    Text(label)
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(needsAttention ? CinemaTheme.crimson : CinemaTheme.inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

// MARK: - Interactive Window Filmstrip Control

private struct StudioSeriesFilmstripControl: View {
    let filmstripImage: NSImage?
    let isLoading: Bool
    let errorMessage: String?
    let visibleRange: StudioTimeRange
    let selectedRange: StudioTimeRange?
    let selectedEndpoint: StudioSeriesCutEndpoint
    let isInteractive: Bool
    let onRetry: () -> Void
    let onTapNormalizedX: (Double) -> Void
    let onSelectEndpoint: (StudioSeriesCutEndpoint) -> Void
    let onDragChanged: (Double, Double) -> Void
    let onDragEnded: (Double, Double) -> Void
    let onEndpointDragChanged: (StudioSeriesCutEndpoint, Double) -> Void
    let onEndpointDragEnded: (StudioSeriesCutEndpoint, Double) -> Void

    @State private var dragMode: DragMode?

    private enum DragMode {
        case newSelection(startNX: Double)
        case endpoint(StudioSeriesCutEndpoint)
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .fill(CinemaTheme.surfaceElevated)

                if let img = filmstripImage {
                    Image(nsImage: img)
                        .resizable()
                        .frame(width: w, height: h)
                        .clipped()
                } else if isLoading {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("正在加载胶片…")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(width: w, height: h)
                } else if let errorMessage {
                    HStack(spacing: 8) {
                        Text(errorMessage)
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                        Button("重试") { onRetry() }
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .frame(width: w, height: h)
                }

                if let range = selectedRange,
                   range.endMS > range.startMS,
                   range.endMS > visibleRange.startMS,
                   range.startMS < visibleRange.endMS {
                    let x1 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: range.startMS, in: visibleRange)) * w
                    let x2 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: range.endMS, in: visibleRange)) * w
                    let boxW = max(4, x2 - x1)
                    let startVisible = range.startMS >= visibleRange.startMS && range.startMS <= visibleRange.endMS
                    let endVisible = range.endMS >= visibleRange.startMS && range.endMS <= visibleRange.endMS

                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(CinemaTheme.coral.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(CinemaTheme.coral, lineWidth: 2)
                        )
                        .frame(width: boxW, height: h)
                        .offset(x: x1)
                        .allowsHitTesting(false)

                    if startVisible {
                        endpointHandleBar(isSelected: selectedEndpoint == .start, height: h)
                            .offset(x: max(0, min(w - 4, x1 - 2)))
                            .allowsHitTesting(false)
                    }

                    if endVisible {
                        endpointHandleBar(isSelected: selectedEndpoint == .end, height: h)
                            .offset(x: max(0, min(w - 4, x2 - 2)))
                            .allowsHitTesting(false)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isInteractive else { return }
                        let startNX = max(0, min(1, Double(value.startLocation.x / w)))
                        let currentNX = max(0, min(1, Double(value.location.x / w)))

                        if dragMode == nil {
                            if let range = selectedRange, range.endMS > range.startMS {
                                let startVisible = range.startMS >= visibleRange.startMS && range.startMS <= visibleRange.endMS
                                let endVisible = range.endMS >= visibleRange.startMS && range.endMS <= visibleRange.endMS
                                let x1 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: range.startMS, in: visibleRange)) * w
                                let x2 = CGFloat(StudioSeriesEditorModel.normalizedX(forTimeMS: range.endMS, in: visibleRange)) * w
                                let handleHitRadius: CGFloat = 10
                                let dStart = startVisible ? abs(value.startLocation.x - x1) : CGFloat.infinity
                                let dEnd = endVisible ? abs(value.startLocation.x - x2) : CGFloat.infinity
                                if dStart <= handleHitRadius && dStart <= dEnd {
                                    dragMode = .endpoint(.start)
                                    onSelectEndpoint(.start)
                                } else if dEnd <= handleHitRadius {
                                    dragMode = .endpoint(.end)
                                    onSelectEndpoint(.end)
                                } else {
                                    dragMode = .newSelection(startNX: startNX)
                                }
                            } else {
                                dragMode = .newSelection(startNX: startNX)
                            }
                        }

                        switch dragMode {
                        case .endpoint(let ep):
                            if abs(value.translation.width) >= 2 {
                                onEndpointDragChanged(ep, currentNX)
                            }
                        case .newSelection(let sNX):
                            if abs(value.translation.width) >= 4 {
                                onDragChanged(sNX, currentNX)
                            }
                        case nil:
                            break
                        }
                    }
                    .onEnded { value in
                        guard isInteractive else {
                            dragMode = nil
                            return
                        }
                        let currentNX = max(0, min(1, Double(value.location.x / w)))
                        let mode = dragMode
                        dragMode = nil

                        switch mode {
                        case .endpoint(let ep):
                            if abs(value.translation.width) >= 2 {
                                onEndpointDragEnded(ep, currentNX)
                            } else {
                                onSelectEndpoint(ep)
                            }
                        case .newSelection(let sNX):
                            if abs(value.translation.width) >= 4 {
                                onDragEnded(sNX, currentNX)
                            } else {
                                onTapNormalizedX(currentNX)
                            }
                        case nil:
                            break
                        }
                    }
            )
        }
        .frame(height: 56)
    }

    private func endpointHandleBar(isSelected: Bool, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(isSelected ? CinemaTheme.coralBright : Color.white)
            .frame(width: 4, height: height)
            .shadow(color: Color.black.opacity(0.6), radius: 2, x: 0, y: 0)
    }
}
