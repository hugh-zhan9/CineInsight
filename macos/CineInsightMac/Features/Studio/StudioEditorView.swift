import AppKit
import SwiftUI

struct StudioEditorView: View {
    let request: StudioEditorRequest
    let onClose: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var session = StudioEditorSession()
    @State private var keyMonitor: Any?

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Item 1 & 2: Keep top bar and status banners above StudioInspectorView's ScrollView,
                // and opt ShapeStyle overlays/backgrounds out of safe-area expansion so Divider overlays
                // never extend upward into the titlebar and swallow top-bar clicks.
                VStack(spacing: 0) {
                    editorTopBar
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                    if session.sourceChangedNotice != nil {
                        sourceChangedBanner
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    }

                    if let closeFail = session.pendingCloseFailure {
                        closeBlockedBanner(closeFail)
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    } else if case .failed(let message, let isConflict) = session.saveState {
                        saveConflictBanner(message: message, isConflict: isConflict)
                        Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    }
                }
                .zIndex(1)

                if session.isOpening {
                    loadingState
                } else if let openError = session.openError {
                    errorState(openError)
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            StudioCanvasStageView(session: session)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)

                            StudioTimelineView(session: session)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        StudioInspectorView(session: session) { msg, isError in
                            appState.showToast(msg, isError: isError)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if session.showExportSheet {
                ZStack {
                    Color.black.opacity(0.62)
                        .ignoresSafeArea()
                        .onTapGesture {
                            session.showExportSheet = false
                        }

                    StudioExportSheetView(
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
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                .zIndex(20)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .task(id: request.id) {
            session.openIfNeeded(request: request, api: appState.api, profile: appState.activeProfile)
        }
        .onChange(of: appState.videoEditEventToken) { _, _ in
            if let ev = appState.lastVideoEditEvent {
                session.handleVideoEditSSE(ev)
            }
        }
        .onAppear {
            appState.activeStudioSession = session
            installKeyMonitor()
            session.openIfNeeded(request: request, api: appState.api, profile: appState.activeProfile)
        }
        .onDisappear {
            let retiringSession = session
            if appState.activeStudioSession === retiringSession {
                appState.activeStudioSession = nil
            }
            removeKeyMonitor()
            retiringSession.handleViewDisappear { msg in
                appState.showToastOrDefer(msg, isError: false)
            }
            // Swap to a fresh session so if SwiftUI preserves @State across single-Window close/reopen,
            // reopening never collides with retiringSession's background save or shutdown.
            session = StudioEditorSession()
        }
    }

    // MARK: - Top Bar

    private var editorTopBar: some View {
        ZStack {
            WindowDragStrip()

            HStack(spacing: 12) {
                Color.clear
                    .frame(width: appState.isWindowFullScreen ? 12 : 78, height: 1)
                    .allowsHitTesting(false)

                StudioIconButton(systemImage: "chevron.left", label: "返回", isDisabled: session.isClosing) {
                    session.closeCleanly(onFinished: onClose)
                }

                Text(session.videoTitle)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                if let statusText = saveStatusText {
                    Text(statusText)
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Spacer(minLength: 12)

                StudioIconButton(
                    systemImage: "arrow.uturn.backward",
                    label: "撤销（⌘Z）",
                    isDisabled: !session.model.canUndo || session.isOpening
                ) {
                    session.undo()
                }

                StudioIconButton(
                    systemImage: "arrow.uturn.forward",
                    label: "重做（⇧⌘Z）",
                    isDisabled: !session.model.canRedo || session.isOpening
                ) {
                    session.redo()
                }

                StudioPrimaryButton(
                    title: "导出…",
                    isDisabled: !session.canExportNow
                ) {
                    session.player.pause()
                    session.showExportSheet = true
                }
            }
            .padding(.trailing, 20)
        }
        .frame(height: 54)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private var saveStatusText: String? {
        if session.isOpening { return nil }
        switch session.saveState {
        case .idle:
            return session.created ? nil : "已载入草稿"
        case .saving:
            return "正在保存…"
        case .saved:
            return "已自动保存"
        case .failed:
            return "保存未完成"
        }
    }

    private var sourceChangedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CinemaTheme.coralBright)
            Text("原视频在上次编辑后变了，请重新核对画面和片段")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Spacer()
            StudioPillButton(title: "按新文件继续") {
                session.acceptNewSourceFile()
            }
            StudioPillButton(title: "返回") {
                session.closeCleanly(onFinished: onClose)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(CinemaTheme.coral.opacity(0.12), ignoresSafeAreaEdges: [])
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private func closeBlockedBanner(_ failure: StudioPendingCloseFailure) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CinemaTheme.crimson)
            Text("未能保存修改：\(failure.message)")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            StudioPillButton(title: "重试保存") {
                session.retryCloseSave()
            }
            StudioPillButton(title: "另存为新草稿") {
                session.saveAsNewDraft(closeAfterSave: true) { msg, isErr in
                    appState.showToast(msg, isError: isErr)
                }
            }
            StudioPillButton(title: "放弃修改并离开", destructive: true) {
                session.discardAndClose()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(CinemaTheme.crimson.opacity(failure.isConflict ? 0.14 : 0.10), ignoresSafeAreaEdges: [])
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private func saveConflictBanner(message: String, isConflict: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CinemaTheme.crimson)
            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            StudioPillButton(title: "重新载入") {
                session.reloadFromServer()
            }
            StudioPillButton(title: "另存为新草稿") {
                session.saveAsNewDraft { msg, isErr in
                    appState.showToast(msg, isError: isErr)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(CinemaTheme.crimson.opacity(isConflict ? 0.12 : 0.08), ignoresSafeAreaEdges: [])
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    // MARK: - Loading & Error States

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在打开剪辑画面…")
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
            Text("无法打开剪辑")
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

    // MARK: - Keyboard Shortcuts (Disabled when Text Input Focused or Sheet Open)

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            // Item 3: On Left/Right arrow keyUp, clear only auto-repeat steps so discrete taps always finish
            if event.type == .keyUp {
                if event.keyCode == 123 || event.keyCode == 124 {
                    session.clearRepeatFrameSteps()
                }
                return event
            }

            // Never intercept while any text field/editor has focus
            if let responder = NSApp.keyWindow?.firstResponder,
               (responder is NSTextView || responder is NSTextField) {
                return event
            }
            if session.showExportSheet {
                if event.keyCode == 53 { // Esc closes export sheet
                    session.showExportSheet = false
                    return nil
                }
                return event
            }
            if session.isOpening || session.openError != nil {
                if event.keyCode == 53 {
                    session.closeCleanly(onFinished: onClose)
                    return nil
                }
                return event
            }

            // Item 1: Inspect only real shortcut modifiers (⌘/⌥/⌃/⇧), ignoring .numericPad, .function, .capsLock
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
            case .escape:
                if session.selectedCutEdge != nil || session.selectedCropHandle != nil || session.pendingTimelineSelection != nil || session.selectedCutIndex != nil {
                    session.clearCutEdgeSelection()
                    session.selectCropHandle(nil)
                    session.pendingTimelineSelection = nil
                    session.selectedCutIndex = nil
                    return nil
                }
                if session.pendingCloseFailure != nil {
                    session.cancelPendingClose()
                    return nil
                }
                session.closeCleanly(onFinished: onClose)
                return nil
            case .togglePlay:
                session.togglePlay()
                return nil
            case .arrowLeft:
                if session.selectedCutEdge != nil {
                    session.nudgeSelectedCutEdge(direction: -1, isRepeat: event.isARepeat)
                } else if session.selectedCropHandle != nil {
                    session.nudgeSelectedCropEdge(dxSteps: -1, dySteps: 0)
                } else {
                    session.stepFrame(direction: -1, isRepeat: event.isARepeat)
                }
                return nil
            case .arrowRight:
                if session.selectedCutEdge != nil {
                    session.nudgeSelectedCutEdge(direction: 1, isRepeat: event.isARepeat)
                } else if session.selectedCropHandle != nil {
                    session.nudgeSelectedCropEdge(dxSteps: 1, dySteps: 0)
                } else {
                    session.stepFrame(direction: 1, isRepeat: event.isARepeat)
                }
                return nil
            case .arrowUp:
                if session.selectedCropHandle != nil {
                    session.nudgeSelectedCropEdge(dxSteps: 0, dySteps: -1)
                    return nil
                }
            case .arrowDown:
                if session.selectedCropHandle != nil {
                    session.nudgeSelectedCropEdge(dxSteps: 0, dySteps: 1)
                    return nil
                }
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
