import AppKit
import SwiftUI

private enum MergeInspectorField: Hashable {
    case chapterTitle
    case outputBaseName
}

private final class MergeHostWindowBox {
    weak var window: NSWindow?
    weak var modalContainerView: NSView?
    var suppressSubmitForIMEKey: Bool = false
}

private struct MergeModalContainerReader: NSViewRepresentable {
    let box: MergeHostWindowBox

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView()
        view.onAttach = { [weak box] v in
            box?.modalContainerView = v
        }
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onAttach = { [weak box] v in
            box?.modalContainerView = v
        }
        if nsView.window != nil {
            box.modalContainerView = nsView
        }
    }

    static func dismantleNSView(_ nsView: ProbeNSView, coordinator: ()) {
        nsView.onAttach?(nil)
    }

    final class ProbeNSView: NSView {
        var onAttach: ((NSView?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onAttach?(window != nil ? self : nil)
        }
    }
}

private struct MergeHostWindowReader: NSViewRepresentable {
    let box: MergeHostWindowBox

    func makeNSView(context: Context) -> HostWindowProbeNSView {
        let view = HostWindowProbeNSView()
        view.onWindowChange = { [weak box] win in
            box?.window = win
        }
        return view
    }

    func updateNSView(_ nsView: HostWindowProbeNSView, context: Context) {
        nsView.onWindowChange = { [weak box] win in
            box?.window = win
        }
        if let win = nsView.window {
            box.window = win
        }
    }

    final class HostWindowProbeNSView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}

/// Native macOS Phase 2 "合并几段" editor.
/// Uses shared `StudioDraftSession`, `StudioCommonExportSheet`, `CinemaTheme`, and `Studio*` components.
struct StudioMergeEditorView: View {
    let request: StudioEditorRequest
    let onClose: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var session = StudioMergeSession()
    @State private var keyMonitor: Any?
    @State private var scrollToVideoRequest: (id: Int, token: Int) = (0, 0)
    @State private var dragResetToken: Int = 0
    @State private var isCardDragging: Bool = false
    @State private var hostWindowBox = MergeHostWindowBox()
    @FocusState private var focusedField: MergeInspectorField?

    private var hasModalSheet: Bool {
        session.showAddClipSheet || session.showExportSheet
    }

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    topBar
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    StudioDraftStatusBanners(draft: session.draft) { msg, isErr in
                        appState.showToast(msg, isError: isErr)
                    }
                }
                .zIndex(1)

                if session.draft.isOpening {
                    loadingState
                } else if let openError = session.draft.openError {
                    errorState(openError)
                } else {
                    editorContent
                }
            }
            .allowsHitTesting(!hasModalSheet)
            .accessibilityHidden(hasModalSheet)

            if session.showAddClipSheet {
                ZStack {
                    Color.black.opacity(0.62)
                        .ignoresSafeArea()
                        .onTapGesture {
                            session.showAddClipSheet = false
                        }

                    StudioMergeClipPickerSheet(
                        existingVideoIDs: Set(session.state.sources.map(\.videoID)),
                        remainingCapacity: session.state.remainingCapacity,
                        onAddVideos: { chosen in
                            session.showAddClipSheet = false
                            let res = session.addVideos(chosen)
                            if let lastAdded = res.addedVideoIDs.last {
                                requestScrollToSegment(videoID: lastAdded)
                                if res.limitSkippedCount > 0 {
                                    appState.showToast("已添加 \(String(res.addedVideoIDs.count)) 段，已达 \(String(StudioMergeLimits.maxSources)) 段上限")
                                }
                            }
                        },
                        onCancel: {
                            session.showAddClipSheet = false
                        }
                    )
                    .background(
                        MergeModalContainerReader(box: hostWindowBox)
                            .allowsHitTesting(false)
                    )
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(20)
            }

            if session.showExportSheet {
                ZStack {
                    Color.black.opacity(0.62)
                        .ignoresSafeArea()
                        .onTapGesture {
                            session.showExportSheet = false
                        }

                    StudioMergeExportSheet(
                        session: session,
                        api: appState.api,
                        onEnqueued: {
                            session.showExportSheet = false
                            session.shutdownImmediately()
                            Task { await appState.refreshVideoEditStatusCount() }
                            appState.showToast("已开始导出，可以继续看片")
                            onClose()
                        },
                        onDismiss: {
                            session.showExportSheet = false
                        }
                    )
                    .background(
                        MergeModalContainerReader(box: hostWindowBox)
                            .allowsHitTesting(false)
                    )
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(20)
            }
        }
        .background(
            MergeHostWindowReader(box: hostWindowBox)
                .allowsHitTesting(false)
        )
        .ignoresSafeArea(.container, edges: .top)
        .task(id: request.id) {
            dragResetToken += 1
            resignTextInputFocus()
            session.openIfNeeded(request: request, api: appState.api, profile: appState.activeProfile)
        }
        .onChange(of: session.draft.project?.id) { _, _ in
            dragResetToken += 1
        }
        .onChange(of: session.showExportSheet) { _, isOpen in
            if isOpen {
                dragResetToken += 1
                resignTextInputFocus()
            } else {
                hostWindowBox.modalContainerView = nil
                resignTextInputFocusAfterModalClose()
            }
        }
        .onChange(of: session.showAddClipSheet) { _, isOpen in
            if isOpen {
                // Do NOT call resignTextInputFocus() here: StudioMergeClipPickerSheet.onAppear
                // already claims focus for its search box and resigning here would wipe it out!
                dragResetToken += 1
                focusedField = nil
            } else {
                hostWindowBox.modalContainerView = nil
                resignTextInputFocusAfterModalClose()
            }
        }
        .onChange(of: session.draft.sources) { _, _ in
            session.handleSourcesStateChanged()
        }
        .onChange(of: session.draft.isLoadingSources) { _, _ in
            session.handleSourcesStateChanged()
        }
        .onAppear {
            appState.activeStudioSession = session.draft
            installKeyMonitor()
            session.openIfNeeded(request: request, api: appState.api, profile: appState.activeProfile)
        }
        .onDisappear {
            dragResetToken += 1
            resignTextInputFocus()
            removeKeyMonitor()
            let retiring = session
            if appState.activeStudioSession === retiring.draft {
                appState.activeStudioSession = nil
            }
            retiring.handleViewDisappear { msg in
                appState.showToastOrDefer(msg, isError: false)
            }
            session = StudioMergeSession()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        ZStack {
            WindowDragStrip()

            HStack(spacing: 12) {
                Color.clear
                    .frame(width: appState.isWindowFullScreen ? 12 : 78, height: 1)
                    .allowsHitTesting(false)

                StudioIconButton(systemImage: "chevron.left", label: "返回", isDisabled: session.draft.isClosing) {
                    resignTextInputFocus()
                    dragResetToken += 1
                    session.closeCleanly(onFinished: onClose)
                }

                Text(verbatim: "合并 \(String(session.state.sources.count)) 段")
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                Text(verbatim: "共 \(StudioTimeFormatting.formatClock(ms: session.totalDurationMS))")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)

                if let statusText = session.draft.saveStatusText {
                    Text(verbatim: statusText)
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Spacer(minLength: 12)

                if !session.unavailableVideoIDs.isEmpty {
                    Text(verbatim: "有 \(String(session.unavailableVideoIDs.count)) 段异常需先移出")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.crimson)
                }

                StudioIconButton(
                    systemImage: "arrow.uturn.backward",
                    label: "撤销（⌘Z）",
                    isDisabled: !session.state.canUndo || session.draft.isOpening
                ) {
                    resignTextInputFocus()
                    session.undo()
                }

                StudioIconButton(
                    systemImage: "arrow.uturn.forward",
                    label: "重做（⇧⌘Z）",
                    isDisabled: !session.state.canRedo || session.draft.isOpening
                ) {
                    resignTextInputFocus()
                    session.redo()
                }

                StudioPrimaryButton(
                    title: "导出…",
                    isDisabled: !session.canExportNow
                ) {
                    resignTextInputFocus()
                    dragResetToken += 1
                    session.player.pause()
                    session.showExportSheet = true
                }
            }
            .padding(.trailing, 20)
        }
        .frame(height: 54)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    // MARK: - Main Workspace (Isolated Stage + Isolated Transport + Isolated Card Strip | Right Inspector)

    private var editorContent: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if let sourcesError = session.draft.sourcesError {
                    sourcesErrorBanner(sourcesError)
                }

                StudioMergeStageView(
                    session: session,
                    player: session.player,
                    onRemoveSource: { removeWithSpecFeedback(videoID: $0) },
                    onTapBackground: { resignTextInputFocus() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                StudioMergeTransportBarView(
                    player: session.player,
                    selection: session.selection,
                    selectedSegmentIndex: session.selectedSegmentIndex,
                    totalSourceCount: session.state.sources.count,
                    onInteract: { resignTextInputFocus() },
                    onMoveLeft: {
                        resignTextInputFocus()
                        if let newIdx = session.moveSelectedSegmentByKeyboard(direction: -1),
                           session.state.sources.indices.contains(newIdx) {
                            requestScrollToSegment(videoID: session.state.sources[newIdx].videoID)
                        }
                    },
                    onMoveRight: {
                        resignTextInputFocus()
                        if let newIdx = session.moveSelectedSegmentByKeyboard(direction: 1),
                           session.state.sources.indices.contains(newIdx) {
                            requestScrollToSegment(videoID: session.state.sources[newIdx].videoID)
                        }
                    }
                )

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                StudioMergeCardStripView(
                    session: session,
                    scrollToVideoRequest: scrollToVideoRequest,
                    dragResetToken: dragResetToken,
                    isDragging: $isCardDragging,
                    onResignFocus: { resignTextInputFocus() },
                    onRemoveSource: { removeWithSpecFeedback(videoID: $0) },
                    onOpenAddClipSheet: {
                        resignTextInputFocus()
                        dragResetToken += 1
                        session.player.pause()
                        session.showAddClipSheet = true
                    }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

            rightInspector
                .frame(width: 276)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sourcesErrorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CinemaTheme.crimson)
            Text(verbatim: "读取来源信息失败：\(message)")
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            StudioPillButton(title: "重试读取") {
                resignTextInputFocus()
                session.draft.reloadSources()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(CinemaTheme.crimson.opacity(0.10))
    }

    private func requestScrollToSegment(videoID: Int) {
        scrollToVideoRequest = (videoID, scrollToVideoRequest.token + 1)
    }

    private func removeWithSpecFeedback(videoID: Int) {
        resignTextInputFocus()
        if let notice = session.removeSource(videoID: videoID) {
            appState.showToast(notice.message)
        }
    }

    private var isHostWindowComposingText: Bool {
        guard let responder = hostWindowBox.window?.firstResponder else { return false }
        return (responder as? NSTextView)?.hasMarkedText() == true ||
            (responder as? NSTextInputClient)?.hasMarkedText() == true
    }

    private func resignTextInputFocus() {
        focusedField = nil
        if let hostWin = hostWindowBox.window,
           (hostWin.firstResponder is NSTextView || hostWin.firstResponder is NSTextField) {
            hostWin.makeFirstResponder(nil)
        }
    }

    /// Clears focus immediately and once on the next main turn after a modal sheet closes so
    /// AppKit's key-view-loop fallback cannot automatically jump focus onto the background chapter field.
    private func resignTextInputFocusAfterModalClose() {
        resignTextInputFocus()
        let box = hostWindowBox
        DispatchQueue.main.async { [weak box] in
            guard let win = box?.window, box?.modalContainerView == nil else { return }
            if win.firstResponder is NSTextView || win.firstResponder is NSTextField {
                win.makeFirstResponder(nil)
            }
        }
    }

    /// Traps Tab / Shift-Tab strictly inside the active modal sheet's geometric bounds in `hostWindow`.
    private func handleModalTabKey(shift: Bool) {
        guard let hostWin = hostWindowBox.window,
              let rootView = hostWin.contentView,
              let modalProbe = hostWindowBox.modalContainerView
        else { return }

        let modalRect = modalProbe.convert(modalProbe.bounds, to: nil).insetBy(dx: -4, dy: -4)
        guard modalRect.width > 10 && modalRect.height > 10 else { return }

        var focusableViews: [NSView] = []
        func collect(_ view: NSView) {
            if view.isHiddenOrHasHiddenAncestor { return }
            if let tf = view as? NSTextField, tf.isEditable && tf.isEnabled {
                let r = tf.convert(tf.bounds, to: nil)
                if modalRect.contains(NSPoint(x: r.midX, y: r.midY)) {
                    focusableViews.append(tf)
                }
                return
            }
            if let ctrl = view as? NSControl, ctrl.isEnabled && ctrl.canBecomeKeyView {
                let r = ctrl.convert(ctrl.bounds, to: nil)
                if modalRect.contains(NSPoint(x: r.midX, y: r.midY)) {
                    focusableViews.append(ctrl)
                }
                return
            }
            for sub in view.subviews {
                collect(sub)
            }
        }
        collect(rootView)

        guard !focusableViews.isEmpty else {
            // Keep focus from leaking into background controls when modal has no focusable key views.
            if hostWin.firstResponder is NSTextView || hostWin.firstResponder is NSTextField {
                hostWin.makeFirstResponder(nil)
            }
            return
        }

        let currentTarget: NSView? = {
            if let tv = hostWin.firstResponder as? NSTextView, let delegate = tv.delegate as? NSView {
                return delegate
            }
            return hostWin.firstResponder as? NSView
        }()

        let nextView: NSView
        if let currentTarget, let idx = focusableViews.firstIndex(where: { $0 === currentTarget }) {
            let nextIdx = shift
                ? (idx - 1 + focusableViews.count) % focusableViews.count
                : (idx + 1) % focusableViews.count
            nextView = focusableViews[nextIdx]
        } else {
            nextView = shift ? focusableViews.last! : focusableViews.first!
        }
        hostWin.makeFirstResponder(nextView)
    }

    // MARK: - Right Inspector Sidebar

    private var rightInspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let selectedEntry = session.selectedSegmentEntry,
                   let idx = session.selectedSegmentIndex {
                    selectedSegmentSection(entry: selectedEntry, index: idx)
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                }

                sortSection
                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                specSection
                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                outputNameSection
                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                includeOptionsSection
            }
            .padding(18)
        }
        .background(
            CinemaTheme.canvas
                .contentShape(Rectangle())
                .onTapGesture {
                    resignTextInputFocus()
                }
        )
    }

    private func selectedSegmentSection(entry: EditMergeSource, index: Int) -> some View {
        let avail = session.availability(for: entry.videoID)
        let titleBinding = Binding<String>(
            get: {
                session.state.sources.first(where: { $0.videoID == entry.videoID })?.chapterTitle ?? ""
            },
            set: { newValue in
                session.setChapterTitle(videoID: entry.videoID, title: newValue)
            }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("当前片段")
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                Text(verbatim: "第 \(String(index + 1)) 段")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("章节名")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)

                Group {
                    if hasModalSheet {
                        // Render visually identical non-focusable text while modal is open so AppKit
                        // never falls back or Tabs into this background field (without dimming).
                        let currentTitle = titleBinding.wrappedValue
                        HStack {
                            Text(verbatim: currentTitle.isEmpty ? "输入章节名" : currentTitle)
                                .font(.system(size: 13))
                                .foregroundStyle(currentTitle.isEmpty ? CinemaTheme.inkMuted : CinemaTheme.inkPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    } else {
                        TextField("输入章节名", text: titleBinding)
                            .textFieldStyle(.plain)
                            .focusEffectDisabled()
                            .focused($focusedField, equals: .chapterTitle)
                            .onSubmit {
                                if !isHostWindowComposingText && !hostWindowBox.suppressSubmitForIMEKey {
                                    resignTextInputFocus()
                                }
                            }
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                        .stroke(!hasModalSheet && focusedField == .chapterTitle ? CinemaTheme.hairlineBright : CinemaTheme.hairline, lineWidth: 1)
                )
            }

            if case .ready(let info) = avail {
                HStack(spacing: 8) {
                    if info.displayWidth > 0 && info.displayHeight > 0 {
                        Text(verbatim: StudioSpecFormatting.resolution(width: info.displayWidth, height: info.displayHeight))
                    }
                    if let fpsText = StudioSpecFormatting.frameRate(info.frameRate) {
                        Text(verbatim: fpsText)
                    }
                    if info.durationMS > 0 {
                        Text(verbatim: StudioTimeFormatting.formatClock(ms: info.durationMS))
                    }
                }
                .font(CinemaTheme.caption(11.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
            } else if case .unavailable(_, let reason) = avail {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: reason)
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.crimson)
                    StudioPillButton(
                        title: "移出这一段",
                        destructive: true,
                        isDisabled: !session.state.canRemoveSource
                    ) {
                        removeWithSpecFeedback(videoID: entry.videoID)
                    }
                }
            }
        }
    }

    private var sortSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("排列")
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                if session.isSorting {
                    ProgressView().controlSize(.small)
                }
            }

            CinemaFlowLayout(spacing: 7, lineSpacing: 7) {
                StudioChipButton(title: "按文件名", isDisabled: session.isSorting) {
                    resignTextInputFocus()
                    session.sortBy(VideoEditMergeSortBy.natural)
                }
                StudioChipButton(title: "按时长", isDisabled: session.isSorting) {
                    resignTextInputFocus()
                    session.sortBy(VideoEditMergeSortBy.duration)
                }
                StudioChipButton(title: "按拍摄时间", isDisabled: session.isSorting) {
                    resignTextInputFocus()
                    session.sortBy(VideoEditMergeSortBy.recordedAt)
                }
                StudioChipButton(title: "倒过来", isDisabled: session.isSorting) {
                    resignTextInputFocus()
                    session.reverseOrder()
                }
            }

            if let sortError = session.sortError, !sortError.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CinemaTheme.crimson)
                    Text(verbatim: sortError)
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.crimson)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var specSection: some View {
        let groups = session.specGroups
        let activeGroupID = session.effectiveSpecGroup?.id

        return VStack(alignment: .leading, spacing: 10) {
            Text("画面大小")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            if session.draft.isLoadingSources && groups.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取各段规格…")
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            } else if groups.isEmpty {
                Text("暂无可用规格信息")
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(groups) { group in
                        let isSelected = (group.id == activeGroupID)
                        let subText = groups.count == 1
                            ? "全部 \(String(group.count)) 段都是这个尺寸"
                            : "其中 \(String(group.count)) 段是这个尺寸"

                        Button {
                            resignTextInputFocus()
                            session.selectSpecGroup(group)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Circle()
                                    .strokeBorder(isSelected ? CinemaTheme.coral : CinemaTheme.inkSecondary, lineWidth: isSelected ? 4.5 : 1.8)
                                    .frame(width: 15, height: 15)
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: group.label)
                                        .font(CinemaTheme.metadata(13))
                                        .fontWeight(.semibold)
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Text(verbatim: subText)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(11)
                            .background(isSelected ? CinemaTheme.coral.opacity(0.08) : CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                                    .stroke(isSelected ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }

            if let notice = session.specChangeNotice {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.coralBright)
                        .padding(.top, 1)
                    Text(verbatim: notice.message)
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CinemaTheme.coral.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            }

            if let mismatchText = session.letterboxSummaryText {
                Text(verbatim: mismatchText)
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var outputNameSection: some View {
        let nameBinding = Binding<String>(
            get: { session.state.outputBaseName },
            set: { session.setOutputBaseName($0) }
        )

        return VStack(alignment: .leading, spacing: 8) {
            Text("文件名")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            Group {
                if hasModalSheet {
                    let currentName = nameBinding.wrappedValue
                    HStack {
                        Text(verbatim: currentName.isEmpty ? "留空自动命名" : currentName)
                            .font(.system(size: 13))
                            .foregroundStyle(currentName.isEmpty ? CinemaTheme.inkMuted : CinemaTheme.inkPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                } else {
                    TextField("留空自动命名", text: nameBinding)
                        .textFieldStyle(.plain)
                        .focusEffectDisabled()
                        .focused($focusedField, equals: .outputBaseName)
                        .onSubmit {
                            if !isHostWindowComposingText && !hostWindowBox.suppressSubmitForIMEKey {
                                resignTextInputFocus()
                            }
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(!hasModalSheet && focusedField == .outputBaseName ? CinemaTheme.hairlineBright : CinemaTheme.hairline, lineWidth: 1)
            )
        }
    }

    private var includeOptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("带上")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            checkboxRow(title: "每段一个章节", isChecked: session.state.writeChapters) {
                resignTextInputFocus()
                session.setWriteChapters(!session.state.writeChapters)
            }

            checkboxRow(title: "原片的标签", isChecked: session.state.inheritTags) {
                resignTextInputFocus()
                session.setInheritTags(!session.state.inheritTags)
            }

            checkboxRow(title: "原片的作品集", isChecked: session.state.inheritCollections) {
                resignTextInputFocus()
                session.setInheritCollections(!session.state.inheritCollections)
            }
        }
    }

    private func checkboxRow(title: String, isChecked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(isChecked ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                Text(verbatim: title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }

    // MARK: - Loading & Error States

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在载入待合并片段…")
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
            Text("无法打开合并")
                .font(CinemaTheme.sectionTitle(17))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Text(verbatim: message)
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

    // MARK: - Keyboard Monitor (⌘Z, ⇧⌘Z, Space, Left/Right Card Move, Esc)

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Only intercept events targeting this editor's own window (never Settings or other windows).
            if let hostWin = hostWindowBox.window, let evWin = event.window, evWin !== hostWin {
                return event
            }

            let responder = event.window?.firstResponder ?? hostWindowBox.window?.firstResponder

            // Never intercept Return/Esc/anything while an IME composition (e.g. Chinese Pinyin) is active.
            let isComposing =
                (responder as? NSTextView)?.hasMarkedText() == true ||
                (responder as? NSTextInputClient)?.hasMarkedText() == true
            if isComposing {
                let box = hostWindowBox
                box.suppressSubmitForIMEKey = true
                DispatchQueue.main.async { [weak box] in
                    box?.suppressSubmitForIMEKey = false
                }
                return event
            }

            // When modal sheets are open, Esc closes immediately in one press, Tab stays trapped
            // inside the modal sheet, and Return/typing go directly to the sheet itself.
            if session.showAddClipSheet {
                if event.keyCode == 53 {
                    session.showAddClipSheet = false
                    return nil
                }
                if event.keyCode == 48 {
                    handleModalTabKey(shift: event.modifierFlags.contains(.shift))
                    return nil
                }
                return event
            }
            if session.showExportSheet {
                if event.keyCode == 53 {
                    session.showExportSheet = false
                    return nil
                }
                if event.keyCode == 48 {
                    handleModalTabKey(shift: event.modifierFlags.contains(.shift))
                    return nil
                }
                return event
            }

            // Inside editor's own text fields (chapter title / output filename), Return or Esc resigns focus when not composing.
            if responder is NSTextView || responder is NSTextField {
                if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 53 {
                    resignTextInputFocus()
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
                session.undo()
                return nil
            case .redo:
                session.redo()
                return nil
            case .togglePlay:
                session.player.togglePlay()
                return nil
            case .arrowLeft:
                if let newIdx = session.moveSelectedSegmentByKeyboard(direction: -1),
                   session.state.sources.indices.contains(newIdx) {
                    requestScrollToSegment(videoID: session.state.sources[newIdx].videoID)
                    return nil
                }
                return event
            case .arrowRight:
                if let newIdx = session.moveSelectedSegmentByKeyboard(direction: 1),
                   session.state.sources.indices.contains(newIdx) {
                    requestScrollToSegment(videoID: session.state.sources[newIdx].videoID)
                    return nil
                }
                return event
            case .escape:
                if isCardDragging {
                    dragResetToken += 1
                    return nil
                }
                if session.draft.pendingCloseFailure != nil {
                    session.draft.cancelPendingClose()
                    return nil
                }
                session.closeCleanly(onFinished: onClose)
                return nil
            case .arrowUp, .arrowDown:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

// MARK: - Isolated Stage Subview (Never Triggers Card Strip Re-evaluation on Playback Ticks)

private struct StudioMergeStageView: View {
    let session: StudioMergeSession
    let player: StudioMergePlayerController
    let onRemoveSource: (Int) -> Void
    let onTapBackground: () -> Void

    private static let stageBackground = Color(red: 0.031, green: 0.035, blue: 0.047) // #08090C

    var body: some View {
        GeometryReader { geo in
            let aspect = activeStageAspect()
            let fitted = StudioTimelineModel.fittedVideoFrame(
                containerWidth: max(1, geo.size.width - 36),
                containerHeight: max(1, geo.size.height - 36),
                displayWidth: aspect.width,
                displayHeight: aspect.height
            )
            let originX = 18.0 + fitted.x
            let originY = 18.0 + fitted.y

            ZStack(alignment: .topLeading) {
                Self.stageBackground
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onTapBackground()
                    }

                ZStack {
                    Color.black
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onTapBackground()
                        }

                    if let libPath = player.libraryPath, !player.useAVKitFallback {
                        MPVPlayerRepresentable(libraryPath: libPath, handle: player.mpvHandle) { err in
                            player.fallbackToAVKit(reason: err)
                        }
                        .allowsHitTesting(false)
                    } else if let avPlayer = player.avPlayer {
                        AVKitFallbackPlayerView(player: avPlayer)
                            .allowsHitTesting(false)
                    }

                    stageStateOverlay
                }
                .frame(width: max(1, fitted.width), height: max(1, fitted.height))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                .overlay(alignment: .topLeading) {
                    let badge = session.stageBadgeText()
                    if !badge.isEmpty {
                        Text(verbatim: badge)
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.66))
                            .clipShape(Capsule())
                            .padding(10)
                    }
                }
                .offset(x: originX, y: originY)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func activeStageAspect() -> (width: Int, height: Int) {
        if case .segment(let vid) = session.selection,
           let info = session.sourcesByID[vid],
           info.displayWidth > 0, info.displayHeight > 0 {
            return (info.displayWidth, info.displayHeight)
        }
        if let spec = session.effectiveSpecGroup, spec.width > 0, spec.height > 0 {
            return (spec.width, spec.height)
        }
        return (1920, 1080)
    }

    @ViewBuilder
    private var stageStateOverlay: some View {
        if let sel = session.selection {
            switch sel {
            case .segment(let videoID):
                switch session.availability(for: videoID) {
                case .loading:
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.regular)
                        Text("正在读取片段信息…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white.opacity(0.82))
                    }
                case .unavailable(_, let reason):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(verbatim: reason)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                        if session.state.canRemoveSource {
                            StudioPillButton(title: "移出这一段", destructive: true) {
                                onRemoveSource(videoID)
                            }
                        } else {
                            Text("至少保留 2 段；请先添加其他片段后再移出")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(Color.white.opacity(0.75))
                        }
                    }
                case .loadFailed(let err):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(verbatim: err)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white)
                        StudioPillButton(title: "重试读取") {
                            session.draft.reloadSources()
                        }
                    }
                case .ready:
                    playbackOverlayIfNeeded
                }

            case .seam(let leftID, let rightID):
                let leftAvail = session.availability(for: leftID)
                let rightAvail = session.availability(for: rightID)
                if leftAvail.isLoading || rightAvail.isLoading {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.regular)
                        Text("正在读取接缝两侧片段…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.white.opacity(0.82))
                    }
                } else if !leftAvail.isReady || !rightAvail.isReady {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text("接缝相邻片段存在异常，请先处理异常片段")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white)
                    }
                } else {
                    playbackOverlayIfNeeded
                }
            }
        }
    }

    @ViewBuilder
    private var playbackOverlayIfNeeded: some View {
        if player.isLoading {
            ProgressView()
                .controlSize(.small)
                .padding(10)
                .background(Color.black.opacity(0.6))
                .clipShape(Circle())
        } else if let err = player.playbackError, !err.isEmpty {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(CinemaTheme.coralBright)
                    Text(verbatim: err)
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                }
                StudioPillButton(title: "重试播放") {
                    session.loadPlaybackForCurrentSelection(autoPlay: true, forceReload: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.76))
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
        }
    }
}

// MARK: - Isolated Transport Bar Subview (Sole Observer of 16 Hz `player.currentMS` Updates)

struct StudioMergeTransportBarView: View {
    #if DEBUG
    @MainActor static var debugBodyEvaluationCount: Int = 0
    #endif

    let player: StudioMergePlayerController
    let selection: StudioMergeSelection?
    let selectedSegmentIndex: Int?
    let totalSourceCount: Int
    let onInteract: () -> Void
    let onMoveLeft: () -> Void
    let onMoveRight: () -> Void

    var body: some View {
        #if DEBUG
        let _ = Self.recordEval()
        #endif
        HStack(spacing: 10) {
            StudioIconButton(
                systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                label: player.isPlaying ? "暂停（空格）" : "播放（空格）",
                isDisabled: !player.isLoaded
            ) {
                onInteract()
                player.togglePlay()
            }

            if player.durationMS > 0 {
                Text(verbatim: "\(StudioTimeFormatting.formatClock(ms: player.currentMS)) / \(StudioTimeFormatting.formatClock(ms: player.durationMS))")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkPrimary)
            }

            Text(verbatim: transportHintText)
                .font(CinemaTheme.caption(12))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .lineLimit(1)

            Spacer(minLength: 12)

            if let idx = selectedSegmentIndex {
                StudioIconButton(
                    systemImage: "arrow.left",
                    label: "向左移一段（←）",
                    isDisabled: idx <= 0,
                    size: 28,
                    action: onMoveLeft
                )

                StudioIconButton(
                    systemImage: "arrow.right",
                    label: "向右移一段（→）",
                    isDisabled: idx >= totalSourceCount - 1,
                    size: 28,
                    action: onMoveRight
                )
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
        .background(
            CinemaTheme.canvas
                .contentShape(Rectangle())
                .onTapGesture { onInteract() }
        )
    }

    private var transportHintText: String {
        switch selection {
        case .seam:
            if player.useAVKitFallback {
                return "回退播放器仅试播前段最后 3 秒"
            }
            return "播放接缝前后各 3 秒"
        case .segment:
            return "播放这一段"
        case nil:
            return ""
        }
    }

    #if DEBUG
    @MainActor
    private static func recordEval() {
        debugBodyEvaluationCount += 1
    }
    #endif
}

// MARK: - Isolated Horizontal Card Strip Subview (Container-Level Drag + Zero Playback Progress Observation)

struct StudioMergeCardStripView: View {
    #if DEBUG
    @MainActor static var debugBodyEvaluationCount: Int = 0
    #endif

    let session: StudioMergeSession
    let scrollToVideoRequest: (id: Int, token: Int)
    let dragResetToken: Int
    @Binding var isDragging: Bool
    let onResignFocus: () -> Void
    let onRemoveSource: (Int) -> Void
    let onOpenAddClipSheet: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var stripScrollPosition = ScrollPosition(x: 0)
    @State private var stripScrollOffsetX: CGFloat = 0
    @State private var stripViewportWidth: CGFloat = 760
    @State private var draggingVideoID: Int?
    @State private var dragIgnoredCurrentGesture: Bool = false
    @State private var dragPointerViewportX: CGFloat = 0
    @State private var dropInsertionIndex: Int?
    @State private var edgeScrollTask: Task<Void, Never>?
    @GestureState private var isDragGestureActive: Bool = false

    private static let cardWidth: CGFloat = 164
    private static let seamSlotWidth: CGFloat = 44
    private static let slotStride: CGFloat = cardWidth + seamSlotWidth // 208
    private static let stripHorizontalPadding: CGFloat = 18

    var body: some View {
        #if DEBUG
        let _ = Self.recordEval()
        #endif
        GeometryReader { stripGeo in
            ZStack(alignment: .leading) {
                ScrollView(.horizontal, showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        LazyHStack(alignment: .top, spacing: 0) {
                            ForEach(Array(session.state.sources.enumerated()), id: \.element.videoID) { idx, entry in
                                segmentCardView(entry: entry, index: idx)
                                    .frame(width: Self.cardWidth)

                                if idx < session.state.sources.count - 1 {
                                    let nextEntry = session.state.sources[idx + 1]
                                    seamButtonView(
                                        index: idx,
                                        leftID: entry.videoID,
                                        rightID: nextEntry.videoID
                                    )
                                    .frame(width: Self.seamSlotWidth)
                                }
                            }

                            addClipCardButton
                                .padding(.leading, session.state.sources.isEmpty ? 0 : 16)
                        }
                        .padding(.horizontal, Self.stripHorizontalPadding)
                        .padding(.top, 14)
                        .padding(.bottom, 16)

                        if let insertIdx = dropInsertionIndex, draggingVideoID != nil {
                            insertionIndicator(at: insertIdx)
                        }
                    }
                }
                .scrollPosition($stripScrollPosition)
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.x
                } action: { _, newOffset in
                    stripScrollOffsetX = newOffset
                    if draggingVideoID != nil {
                        updateDropInsertionIndex(pointerViewportX: dragPointerViewportX)
                    }
                }

                if let dragID = draggingVideoID,
                   let dragEntry = session.state.sources.first(where: { $0.videoID == dragID }) {
                    dragFloatingBadge(title: session.displayName(for: dragEntry))
                        .position(
                            x: max(84, min(stripGeo.size.width - 84, dragPointerViewportX)),
                            y: 26
                        )
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: "mergeCardStrip")
            // Container-level drag gesture: never torn down when LazyHStack recycles offscreen cards (Item 1).
            .simultaneousGesture(containerDragGesture)
            .simultaneousGesture(TapGesture().onEnded {
                guard !session.showAddClipSheet && !session.showExportSheet else { return }
                onResignFocus()
            })
            .onAppear {
                stripViewportWidth = max(200, stripGeo.size.width)
            }
            .onChange(of: stripGeo.size.width) { _, newWidth in
                stripViewportWidth = max(200, newWidth)
            }
        }
        .frame(height: 158)
        .background(CinemaTheme.canvas)
        .onChange(of: isDragGestureActive) { _, active in
            // Gesture cancelled without calling onEnded (Esc, window deactivate, alert, etc.) -> clean reset!
            if !active && (draggingVideoID != nil || dragIgnoredCurrentGesture) {
                resetDragState()
            }
        }
        .onChange(of: dragResetToken) { _, _ in
            resetDragState()
        }
        .onChange(of: scrollToVideoRequest.token) { _, _ in
            scrollToSegment(videoID: scrollToVideoRequest.id)
        }
        .onDisappear {
            resetDragState()
        }
    }

    #if DEBUG
    @MainActor
    private static func recordEval() {
        debugBodyEvaluationCount += 1
    }
    #endif

    // MARK: - Container-Level Drag Gesture & O(1) Hit Testing (Items 1 & 3)

    private var containerDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("mergeCardStrip"))
            .updating($isDragGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                if dragIgnoredCurrentGesture { return }
                if draggingVideoID == nil {
                    guard let hitVideoID = hitTestCardVideoID(atViewportPoint: value.startLocation) else {
                        dragIgnoredCurrentGesture = true
                        return
                    }
                    onResignFocus()
                    draggingVideoID = hitVideoID
                    isDragging = true
                }
                dragPointerViewportX = value.location.x
                updateDropInsertionIndex(pointerViewportX: value.location.x)
                updateEdgeAutoScroll(pointerViewportX: value.location.x)
            }
            .onEnded { value in
                guard let dragID = draggingVideoID else {
                    resetDragState()
                    return
                }
                updateDropInsertionIndex(pointerViewportX: value.location.x)
                let finalInsert = dropInsertionIndex
                resetDragState()

                if let finalInsert {
                    // Resolve CURRENT position by videoID (never a stale drag-start index — Item 3).
                    session.moveSource(videoID: dragID, toInsertionIndex: finalInsert)
                    session.selectSegment(videoID: dragID, autoPlay: false)
                    scrollToSegment(videoID: dragID)
                }
            }
    }

    private func hitTestCardVideoID(atViewportPoint point: CGPoint) -> Int? {
        guard point.y >= 10 && point.y <= 140 else { return nil }
        let contentX = point.x + stripScrollOffsetX - Self.stripHorizontalPadding
        guard contentX >= 0 else { return nil }
        let slotIndex = Int((contentX / Self.slotStride).rounded(.down))
        guard session.state.sources.indices.contains(slotIndex) else { return nil }
        let withinSlotX = contentX - CGFloat(slotIndex) * Self.slotStride
        guard withinSlotX <= Self.cardWidth else { return nil }
        // Exclude top-right remove button hitbox so clicking/nudging remove doesn't start a drag
        if withinSlotX >= Self.cardWidth - 46 && point.y <= 44 {
            return nil
        }
        return session.state.sources[slotIndex].videoID
    }

    private func resetDragState() {
        stopEdgeAutoScroll()
        draggingVideoID = nil
        dragIgnoredCurrentGesture = false
        dropInsertionIndex = nil
        isDragging = false
    }

    private func updateDropInsertionIndex(pointerViewportX: CGFloat) {
        let count = session.state.sources.count
        guard count > 0 else {
            dropInsertionIndex = nil
            return
        }
        let contentX = pointerViewportX + stripScrollOffsetX - Self.stripHorizontalPadding
        let raw = Int(((contentX + Self.slotStride / 2) / Self.slotStride).rounded(.down))
        dropInsertionIndex = max(0, min(count, raw))
    }

    private func updateEdgeAutoScroll(pointerViewportX: CGFloat) {
        let edgeZone: CGFloat = 56
        let direction: CGFloat
        if pointerViewportX < edgeZone {
            direction = -1
        } else if pointerViewportX > stripViewportWidth - edgeZone {
            direction = 1
        } else {
            stopEdgeAutoScroll()
            return
        }

        if edgeScrollTask != nil { return }
        edgeScrollTask = Task { @MainActor in
            while !Task.isCancelled && draggingVideoID != nil {
                let speed: CGFloat = reduceMotion ? 44 : 30
                let maxContentWidth = max(
                    0,
                    Self.stripHorizontalPadding * 2 + CGFloat(max(0, session.state.sources.count)) * Self.slotStride + 160 - stripViewportWidth
                )
                let nextX = max(0, min(maxContentWidth, stripScrollOffsetX + direction * speed))
                if abs(nextX - stripScrollOffsetX) >= 0.5 {
                    stripScrollOffsetX = nextX
                    stripScrollPosition.scrollTo(x: nextX)
                    updateDropInsertionIndex(pointerViewportX: dragPointerViewportX)
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func stopEdgeAutoScroll() {
        edgeScrollTask?.cancel()
        edgeScrollTask = nil
    }

    private func scrollToSegment(videoID: Int) {
        guard let idx = session.state.sources.firstIndex(where: { $0.videoID == videoID }) else { return }
        let cardLeft = Self.stripHorizontalPadding + CGFloat(idx) * Self.slotStride
        let cardRight = cardLeft + Self.cardWidth
        if cardLeft < stripScrollOffsetX + 20 {
            let target = max(0, cardLeft - 24)
            stripScrollOffsetX = target
            stripScrollPosition.scrollTo(x: target)
        } else if cardRight > stripScrollOffsetX + stripViewportWidth - 20 {
            let target = max(0, cardRight - stripViewportWidth + 24)
            stripScrollOffsetX = target
            stripScrollPosition.scrollTo(x: target)
        }
    }

    // MARK: - Strip Visual Subcomponents

    private func insertionIndicator(at insertIndex: Int) -> some View {
        let count = session.state.sources.count
        let barX: CGFloat
        if insertIndex <= 0 {
            barX = Self.stripHorizontalPadding - 7
        } else if insertIndex >= count {
            barX = Self.stripHorizontalPadding + CGFloat(count - 1) * Self.slotStride + Self.cardWidth + 7
        } else {
            barX = Self.stripHorizontalPadding + CGFloat(insertIndex - 1) * Self.slotStride + Self.cardWidth + Self.seamSlotWidth / 2 - 1.5
        }

        return VStack(spacing: 0) {
            Circle()
                .fill(CinemaTheme.coral)
                .frame(width: 7, height: 7)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(CinemaTheme.coral)
                .frame(width: 3, height: 84)
            Circle()
                .fill(CinemaTheme.coral)
                .frame(width: 7, height: 7)
        }
        .offset(x: barX, y: 12)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dragFloatingBadge(title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(CinemaTheme.coralBright)
            Text(verbatim: title)
                .font(CinemaTheme.caption(12))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(CinemaTheme.surfaceElevated)
        .clipShape(Capsule())
        .overlay(
            Capsule().stroke(CinemaTheme.coral, lineWidth: 1.2)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 8, y: 4)
    }

    private func segmentCardView(entry: EditMergeSource, index: Int) -> some View {
        let avail = session.availability(for: entry.videoID)
        let isSelected: Bool = {
            if case .segment(let vid) = session.selection { return vid == entry.videoID }
            return false
        }()
        let isDragging = (draggingVideoID == entry.videoID)
        let displayName = session.displayName(for: entry)
        let durationText: String? = {
            if case .ready(let info) = avail, info.durationMS > 0 {
                return StudioTimeFormatting.formatClock(ms: info.durationMS)
            }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Button {
                    onResignFocus()
                    session.selectSegment(videoID: entry.videoID, autoPlay: false)
                } label: {
                    ZStack {
                        CinemaTheme.surfaceElevated

                        if !avail.isUnavailable {
                            Color.clear
                                .frame(width: Self.cardWidth, height: 92)
                                .overlay {
                                    RemoteAsyncImage(
                                        path: "/api/ios/v1/thumb/video/\(entry.videoID)?kind=thumb",
                                        contentMode: .fill
                                    ) {
                                        ZStack {
                                            CinemaTheme.surfaceElevated
                                            Image(systemName: "film")
                                                .font(.system(size: 16))
                                                .foregroundStyle(CinemaTheme.inkMuted)
                                        }
                                    }
                                }
                                .clipped()
                        }

                        if avail.isLoading {
                            ZStack {
                                Color.black.opacity(0.55)
                                VStack(spacing: 4) {
                                    ProgressView().controlSize(.small)
                                    Text("读取中…")
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(Color.white)
                                }
                            }
                            .environment(\.colorScheme, .dark)
                        } else if case .unavailable(_, let reason) = avail {
                            ZStack {
                                CinemaTheme.crimson.opacity(0.18)
                                VStack(spacing: 5) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(CinemaTheme.crimson)
                                    Text(verbatim: reason)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 8)
                                }
                            }
                        } else if case .loadFailed = avail {
                            ZStack {
                                CinemaTheme.crimson.opacity(0.14)
                                Text("读取失败")
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.crimson)
                            }
                        }

                        VStack {
                            HStack {
                                Text(verbatim: String(index + 1))
                                    .font(CinemaTheme.metadata(11.5))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.68))
                                    .clipShape(Capsule())
                                Spacer()
                            }
                            Spacer()
                            if let durationText {
                                HStack {
                                    Spacer()
                                    Text(verbatim: durationText)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Color.black.opacity(0.72))
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(width: Self.cardWidth, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                            .stroke(
                                avail.isUnavailable ? CinemaTheme.crimson : (isSelected ? CinemaTheme.coral : CinemaTheme.hairline),
                                lineWidth: (isSelected || avail.isUnavailable) ? 2 : 1
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(String(index + 1)) 段，\(displayName)，左右方向键可移动")
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                if avail.isUnavailable {
                    Button {
                        onRemoveSource(entry.videoID)
                    } label: {
                        Text("移出")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(CinemaTheme.crimson)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.state.canRemoveSource)
                    .opacity(session.state.canRemoveSource ? 1.0 : 0.45)
                    .padding(5)
                    .help(session.state.canRemoveSource ? "移出这一段" : "至少保留 2 段，请先添加其他片段后再移出")
                    .accessibilityLabel("移出第 \(String(index + 1)) 段")
                } else {
                    Button {
                        onRemoveSource(entry.videoID)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 20, height: 20)
                            .background(Color.black.opacity(0.68))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.state.canRemoveSource)
                    .opacity(session.state.canRemoveSource ? 0.92 : 0.35)
                    .padding(5)
                    .help(session.state.canRemoveSource ? "移出这一段" : "少于 2 段时不能移出")
                    .accessibilityLabel("移出第 \(String(index + 1)) 段")
                }
            }

            HStack(spacing: 4) {
                Text(verbatim: "\(String(index + 1)). \(displayName)")
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(avail.isUnavailable ? CinemaTheme.crimson : CinemaTheme.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .frame(width: Self.cardWidth, alignment: .leading)
        }
        .opacity(isDragging ? 0.45 : 1.0)
        .scaleEffect(isDragging && !reduceMotion ? 0.98 : 1.0)
    }

    private func seamButtonView(index: Int, leftID: Int, rightID: Int) -> some View {
        let isSelected: Bool = {
            if case .seam(let l, let r) = session.selection {
                return l == leftID && r == rightID
            }
            return false
        }()

        return VStack(spacing: 0) {
            Spacer().frame(height: 28)
            Button {
                onResignFocus()
                session.selectSeam(leftVideoID: leftID, rightVideoID: rightID, autoPlay: true)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isSelected ? CinemaTheme.coralBright : CinemaTheme.inkPrimary)
                    .frame(width: 34, height: 34)
                    .background(isSelected ? CinemaTheme.surfaceHighlight : CinemaTheme.surfaceElevated)
                    .clipShape(Circle())
                    .overlay(
                        Circle().stroke(isSelected ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: isSelected ? 2 : 1)
                    )
            }
            .buttonStyle(.plain)
            .help("试播第 \(String(index + 1)) 处接缝")
            .accessibilityLabel("试播第 \(String(index + 1)) 处接缝")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    private var addClipCardButton: some View {
        Button {
            onOpenAddClipSheet()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Text("添加片段…")
                    .font(CinemaTheme.cardTitle(12.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Text(verbatim: "\(String(session.state.sources.count)) / \(String(StudioMergeLimits.maxSources))")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .frame(width: 132, height: 92)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(CinemaTheme.hairlineBright)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!session.state.canAddMoreSources)
        .opacity(session.state.canAddMoreSources ? 1.0 : 0.45)
        .help(session.state.canAddMoreSources ? "从片库添加更多视频片段" : "已达 \(String(StudioMergeLimits.maxSources)) 段上限")
        .accessibilityLabel("添加片段")
    }
}
