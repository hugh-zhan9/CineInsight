import SwiftUI

struct StudioHDEditorView: View {
    let request: StudioEditorRequest
    let onClose: () -> Void

    var body: some View {
        StudioHDWorkspace(request: request, onClose: onClose)
            .id(request.id)
    }
}

private struct StudioHDWorkspace: View {
    let request: StudioEditorRequest
    let onClose: () -> Void

    @Environment(AppState.self) private var appState
    @State private var session = StudioHDEditorSession()
    private var draft: StudioDraftSession { session.draft }
    private var title: String { session.longSource?.effectiveTitle ?? (request.title.isEmpty ? draft.displayTitle : request.title) }

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    topBar
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    StudioDraftStatusBanners(draft: draft) { appState.showToast($0, isError: $1) }
                }
                .zIndex(1)
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .disabled(session.showingExport)
            if session.showingExport {
                CinemaTheme.canvas.opacity(0.78).ignoresSafeArea()
                exportSheet
            }
        }
        .font(CinemaTheme.metadata())
        .foregroundStyle(CinemaTheme.inkPrimary)
        .ignoresSafeArea(.container, edges: .top)
        .task(id: request.id) { draft.openIfNeeded(request: request, api: appState.api) }
        .onAppear {
            appState.activeStudioSession = draft
            draft.openIfNeeded(request: request, api: appState.api)
        }
        .onChange(of: draft.isOpening, initial: true) { _, opening in
            if opening { session.stop() } else { session.opened(api: appState.api) }
        }
        .onChange(of: appState.videoEditEventToken) { _, _ in
            if let event = appState.lastVideoEditEvent { session.updateProgress(event) }
        }
        .onChange(of: appState.activePlayer != nil) { _, presenting in
            if presenting { session.stop() }
        }
        .onDisappear {
            let retiring = draft
            if appState.activeStudioSession === retiring { appState.activeStudioSession = nil }
            retiring.handleViewDisappear { appState.showToastOrDefer($0, isError: false) }
            session = StudioHDEditorSession()
        }
    }

    private var topBar: some View {
        ZStack {
            WindowDragStrip()
            HStack(spacing: 12) {
                Color.clear.frame(width: appState.isWindowFullScreen ? 8 : 74, height: 1)
                StudioIconButton(systemImage: "chevron.left", label: "返回", isDisabled: draft.isClosing) {
                    session.stop()
                    draft.closeCleanly(onFinished: onClose)
                }
                Text("《\(title)》换成高清画面").font(CinemaTheme.cardTitle()).lineLimit(1)
                if let status = draft.saveStatusText {
                    Text(status).foregroundStyle(CinemaTheme.inkSecondary)
                }
                Spacer(minLength: 12)
                if session.pending > 0 {
                    Text("还有 \(session.pending) 段要看").fixedSize()
                }
                StudioIconButton(systemImage: "arrow.uturn.backward", label: "撤销", isDisabled: !session.canUndo || !sourcesReady) {
                    session.undo()
                }.keyboardShortcut("z", modifiers: .command)
                StudioIconButton(systemImage: "arrow.uturn.forward", label: "重做", isDisabled: !session.canRedo || !sourcesReady) {
                    session.redo()
                }.keyboardShortcut("z", modifiers: [.command, .shift])
                StudioPrimaryButton(title: "导出…", isDisabled: !session.canExport || !sourcesReady) {
                    session.openExport()
                }
            }
            .padding(.trailing, 20)
        }
        .frame(height: 54)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private var sourcesReady: Bool {
        !draft.isLoadingSources && draft.sourcesError == nil &&
        session.longSource?.isAvailable == true && session.hdSource?.isAvailable == true
    }

    @ViewBuilder private var content: some View {
        if draft.isOpening {
            ProgressView("正在载入…")
        } else if let message = draft.openError {
            retry(message) { draft.open(request: request, api: appState.api) }
        } else if session.starting || session.analyzing {
            HStack(spacing: 0) {
                alignmentProgress.frame(maxWidth: .infinity, maxHeight: .infinity)
                if let long = session.longSource, let hd = session.hdSource, hd.displayHeight <= long.displayHeight {
                    resolutionWarning.frame(width: 264)
                }
            }
        } else if draft.isLoadingSources {
            ProgressView("正在读取影片…")
        } else if let error = draft.sourcesError {
            retry(error) { draft.reloadSources() }
        } else if let failed = draft.sources.first(where: { !$0.isAvailable }) {
            retry("《\(failed.effectiveTitle)》\(failed.errorMessage.isEmpty ? failed.errorCode : failed.errorMessage)") {
                draft.reloadSources()
            }
        } else if let long = session.longSource, let hd = session.hdSource {
            VStack(spacing: 0) {
                if let error = session.analysisError, !session.segments.isEmpty {
                    HStack {
                        Text(error)
                        StudioPillButton(title: "重试") { session.align(api: appState.api) }
                    }.padding(8)
                }
                HStack(spacing: 0) {
                    if session.segment != nil {
                        StudioHDComparison(session: session, long: long, hd: hd)
                    } else {
                        emptyState(long: long).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    VStack(spacing: 0) {
                        if hd.displayHeight <= long.displayHeight { resolutionWarning }
                        ScrollView {
                            inspector(hd: hd)
                                .padding(18)
                        }
                    }
                    .frame(width: 272)
                    .background(CinemaTheme.surface, ignoresSafeAreaEdges: [])
                }
            }
            .disabled(draft.isClosing)
        } else {
            retry("未能读取两部影片") { draft.reloadSources() }
        }
    }

    private func retry(_ message: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Text(message).multilineTextAlignment(.center)
            StudioPillButton(title: "重试", action: action)
        }
    }

    private var alignmentProgress: some View {
        VStack(spacing: 16) {
            HStack {
                ProgressView().controlSize(.small)
                Text("正在对齐两部影片").font(CinemaTheme.cardTitle())
                Spacer()
                Text("\(Int(session.progress * 100))%")
            }
            StudioLinearProgressBar(progress: session.progress)
            if let error = session.analysisError {
                retry(error) { session.followAnalysis(api: appState.api) }
            }
            StudioPillButton(title: session.cancelling ? "取消中…" : "取消",
                             isDisabled: !session.analyzing || session.cancelling) {
                session.cancelAnalysis(api: appState.api)
            }
        }
        .frame(width: 320)
    }

    private func emptyState(long: EditSourceInfo) -> some View {
        let analysis = draft.project?.analysis
        let message: String
        if let error = session.analysisError {
            message = error
        } else if analysis?.status == VideoEditProjectStatus.cancelled {
            message = "已取消对齐"
        } else if analysis?.segments.contains(where: \.applied) == true {
            message = "没有要替换的片段"
        } else {
            message = "两部片没有对上的画面"
        }
        return VStack(spacing: 16) {
            Text(message).font(CinemaTheme.cardTitle())
            HStack(spacing: 8) {
                StudioPillButton(title: "重新对齐") { session.align(api: appState.api) }
                StudioPillButton(title: "换一部高清版…") {
                    appState.openHDPicker(for: VideoCard(id: long.videoID, title: long.effectiveTitle,
                        duration: Double(long.durationMS) / 1000, width: long.displayWidth, height: long.displayHeight))
                }
            }
        }
    }

    private var resolutionWarning: some View {
        Label("高清版分辨率不高于长版", systemImage: "exclamationmark.triangle")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(CinemaTheme.crimson.opacity(0.12), ignoresSafeAreaEdges: [])
    }

    private func inspector(hd: EditSourceInfo) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if let segment = session.segment {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("这一段").font(CinemaTheme.cardTitle())
                        Spacer()
                        StudioIconButton(systemImage: "chevron.left", label: "上一段", isDisabled: session.selected == 0, size: 26) {
                            session.select(session.selected - 1)
                        }
                        Text("\(session.selected + 1) / \(session.segments.count)")
                        StudioIconButton(systemImage: "chevron.right", label: "下一段",
                                         isDisabled: session.selected + 1 == session.segments.count, size: 26) {
                            session.select(session.selected + 1)
                        }
                    }
                    row("位置", "\(StudioTimeFormatting.formatClock(ms: segment.longStartMS)) – \(StudioTimeFormatting.formatClock(ms: segment.longEndMS))")
                    row("状态", segment.needsReview ? "对得不太准" : (segment.confirmed ? "已确认" : "已对上"))
                }
                StudioHDAdjustment(session: session, segment: segment, hd: hd)
                VStack(alignment: .leading, spacing: 10) {
                    Text("声音").font(CinemaTheme.cardTitle())
                    HStack(spacing: 8) {
                        StudioChipButton(title: "用长版", active: session.audio == VideoEditAudioSource.long) {
                            session.useAudio(VideoEditAudioSource.long)
                        }
                        StudioChipButton(title: "用高清版", active: session.audio == VideoEditAudioSource.hd) {
                            session.useAudio(VideoEditAudioSource.hd)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("换完").font(CinemaTheme.cardTitle())
                row("高清占比", "\(session.coverage)%")
                row("画面", "\(hd.displayWidth) × \(hd.displayHeight)")
            }
            if session.segment != nil && session.analysisError == nil {
                StudioPillButton(title: "重新对齐", systemImage: "arrow.clockwise") { session.align(api: appState.api) }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(CinemaTheme.inkSecondary)
            Spacer()
            Text(value)
        }
    }

    private var exportSheet: some View {
        let owner = session
        let matched = owner.segments.filter { $0.status == VideoEditHDSegmentStatus.matched }.count
        return StudioCommonExportSheet(
            draft: draft, api: appState.api, title: "导出《\(title)》", groupWarningsByCode: false,
            beforeCommit: owner.confirmMatches,
            onEnqueued: {
                guard appState.activeStudioSession === owner.draft else { return }
                owner.showingExport = false
                owner.draft.shutdownImmediately()
                Task { await appState.refreshVideoEditStatusCount() }
                appState.showToast("已开始导出，可以继续看片")
                onClose()
            },
            onDismiss: owner.cancelExport,
            summaryContent: { check in
                VStack(alignment: .leading, spacing: 10) {
                    Text("自动对上的 \(matched) 段会一起换").font(CinemaTheme.cardTitle())
                    if let hd = owner.hdSource, let long = owner.longSource {
                        let output = check?.outputs.first
                        row("画面", "\(output?.width ?? hd.displayWidth) × \(output?.height ?? hd.displayHeight)")
                        row("时长", StudioTimeFormatting.formatClock(ms: long.durationMS))
                        if let output, output.estimatedBytes > 0 {
                            row("大小约", MediaFormatting.fileSizeString(bytes: output.estimatedBytes))
                        }
                    }
                }
            }, extraOptions: { _, submitting in
                Text("另存为新文件，保留两部原片")
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .onExitCommand { if !submitting { owner.cancelExport() } }
            }
        )
    }
}

private struct StudioHDAdjustment: View {
    let session: StudioHDEditorSession
    let segment: EditHDSegment
    let hd: EditSourceInfo
    @Environment(AppState.self) private var appState
    @State private var frames = StudioExactFrameCatalog.empty
    @State private var error: String?
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("左右差多少").font(CinemaTheme.cardTitle())
            HStack(spacing: 8) {
                step("早一帧", -1)
                step("晚一帧", 1)
            }
            if let error {
                Text(error)
                StudioPillButton(title: "重试") { retry += 1 }
            }
            HStack(spacing: 8) {
                StudioPillButton(title: "对上了", isDisabled: segment.confirmed) { session.confirm() }
                StudioPillButton(title: "这段不换") { session.remove() }
            }
        }
        .task(id: [segment.hdStartMS, Int64(retry)]) {
            guard let id = session.draft.project?.id else { return }
            error = nil
            if frames.stepFrame(from: segment.hdStartMS, steps: -1, toleranceMS: 0) != nil,
               frames.stepFrame(from: segment.hdStartMS, steps: 1, toleranceMS: 0) != nil { return }
            frames = .empty
            do {
                let result = try await appState.api.navigateVideoEditFrame(projectID: id, videoID: hd.videoID,
                    sourceVersion: hd.sourceVersion, atMS: segment.hdStartMS, direction: 0)
                guard !Task.isCancelled else { return }
                guard let start = result.windowStartMS, let end = result.windowEndMS,
                      let times = result.frameTimesMS, !times.isEmpty else {
                    throw APIError.networkError("无法读取高清版帧位置")
                }
                frames = StudioExactFrameCatalog(windowStartMS: start, windowEndMS: end,
                                                frameTimesMS: times, isExhaustive: true)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func step(_ title: String, _ direction: Int) -> some View {
        let adjusted = segment.shifted(by: direction, in: frames, durationMS: hd.durationMS)
        return StudioPillButton(title: title, isDisabled: adjusted == nil) {
            if let adjusted { session.shift(to: adjusted) }
        }
    }
}
