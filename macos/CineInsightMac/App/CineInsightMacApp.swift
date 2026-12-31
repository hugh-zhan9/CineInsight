import AppKit
import SwiftUI

/// Configures the macOS host NSWindow for STARVEIL-style edge-to-edge full-bleed content
/// directly behind the transparent titlebar and traffic lights.
struct SeamlessWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            Self.configure(view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            Self.configure(nsView.window)
        }
    }

    private static func configure(_ window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        if window.toolbar == nil {
            let tb = NSToolbar(identifier: "CineInsightUnifiedToolbar")
            tb.showsBaselineSeparator = false
            window.toolbar = tb
        }
        window.toolbarStyle = .unified
    }
}

/// Allows dragging the frameless top header area to move the macOS window naturally.
struct WindowDragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableHeaderNSView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableHeaderNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let mainWindowID = "main"

    @MainActor var openMainWindowHandler: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = AppState.shared.appearanceMode.nsAppearance
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Returning true would make SwiftUI open a window of its own beside the one opened here.
        openOrFocusMainWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let state = AppState.shared
        let hasOpenEditor = state.activeStudioSession != nil
        let hasPendingStudioDrain = StudioPendingSaveRegistry.shared.hasPendingDrains
        let shouldCheckExports = state.api.isConnected && state.api.capabilities.videoEdit
        guard hasOpenEditor || hasPendingStudioDrain || shouldCheckExports else {
            return .terminateNow
        }

        Task { @MainActor in
            // 1. Rule 8: Ask about active exports FIRST so cancelling quit never deletes an untouched draft
            if shouldCheckExports {
                let hasActiveExport: Bool
                if let status = try? await state.api.fetchVideoEditStatus(timeout: 3) {
                    hasActiveExport = status.hasActiveExport
                } else {
                    hasActiveExport = state.activeVideoEditCount > 0
                }

                if hasActiveExport {
                    NSApp.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "正在导出视频，确定要退出吗？"
                    alert.informativeText = "现在退出会中断正在进行的导出。关闭窗口不会中断导出，你可以先关闭窗口让它在后台完成。"
                    alert.addButton(withTitle: "继续导出")
                    alert.addButton(withTitle: "仍然退出")
                    if alert.runModal() != .alertSecondButtonReturn {
                        NSApp.reply(toApplicationShouldTerminate: false)
                        return
                    }
                }
            }

            // 2. Flush any unsaved studio editor changes before quitting (without deleting untouched empty draft yet)
            if let session = state.activeStudioSession {
                let saved = await session.flushUnsavedEditsForExternalExit()
                if !saved {
                    NSApp.activate(ignoringOtherApps: true)
                    let saveAlert = NSAlert()
                    saveAlert.alertStyle = .warning
                    saveAlert.messageText = "当前剪辑还有未保存的修改，确定要退出吗？"
                    saveAlert.informativeText = "刚才未能把修改保存到草稿。现在退出会丢失这些未保存的修改。"
                    saveAlert.addButton(withTitle: "返回处理")
                    saveAlert.addButton(withTitle: "放弃修改并退出")
                    if saveAlert.runModal() != .alertSecondButtonReturn {
                        NSApp.reply(toApplicationShouldTerminate: false)
                        return
                    }
                }

                // 3. Termination is now confirmed: clean up untouched empty draft and mark terminated so onDisappear won't double-save
                await session.cleanupEmptyDraftBeforeConfirmedExit()
                session.shutdownImmediately()
            }

            // 4. Wait for any in-flight window-close background save drain to finish before terminating
            await StudioPendingSaveRegistry.shared.waitForAllPendingDrains()

            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.finalizeForTermination()
    }

    @MainActor
    func openOrFocusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = NSApp.windows.first(where: {
            $0.identifier?.rawValue == Self.mainWindowID && ($0.isVisible || $0.isMiniaturized)
        }) {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            return
        }
        openMainWindowHandler?()
    }
}

@main
struct CineInsightMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {
        Window("析微影策", id: AppDelegate.mainWindowID) {
            ContentView()
                .environment(appState)
                .frame(minWidth: 1060, minHeight: 700)
                .background(SeamlessWindowConfigurator())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 880)
        // Registered by the scene, not the window's onAppear, so the Dock icon works even if no window has appeared yet.
        .onChange(of: scenePhase, initial: true) {
            appDelegate.openMainWindowHandler = {
                openWindow(id: AppDelegate.mainWindowID)
            }
        }
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("退出析微影策") {
                    appState.quitApplicationCleanly()
                }
                .keyboardShortcut("q", modifiers: .command)
            }

            CommandMenu("导航与片库") {
                Button("快速搜索…") {
                    appState.showQuickSearchSheet = true
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("刷新当前视图") {
                    appState.libraryRefreshToken += 1
                    appState.tasksRefreshToken += 1
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("立即扫描片库与图库") {
                    Task { await appState.triggerQuickScan() }
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button("切换深色 / 浅色外观") {
                    appState.toggleAppearance()
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Divider()

                ForEach(Array(SidebarSection.shortcutSections.enumerated()), id: \.element.id) { index, section in
                    Button(section.title) {
                        appState.selectedSection = section
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }

                if appState.api.capabilities.videoEdit {
                    Button(SidebarSection.studio.title) {
                        appState.selectedSection = .studio
                    }
                }
            }
        }

        Settings {
            SettingsView()
                .environment(appState)
        }

        MenuBarExtra("析微影策", systemImage: "play.square.stack") {
            MenuBarContentView(
                openMain: {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: AppDelegate.mainWindowID)
                },
                openPrefs: {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
            )
            .environment(appState)
        }
    }
}

private struct MenuBarContentView: View {
    let openMain: () -> Void
    let openPrefs: () -> Void

    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading) {
            Text(statusHeadline)
                .font(.caption)

            if appState.activeTaskCount > 0 {
                Text("后台任务运行中：\(appState.activeTaskCount) 项")
            }

            Divider()

            Button("打开主窗口") {
                openMain()
            }

            Button("立即扫描片库与图库") {
                Task { await appState.triggerQuickScan() }
            }

            Menu("切换服务器") {
                ForEach(appState.allProfiles) { profile in
                    Button {
                        appState.selectProfile(profile)
                    } label: {
                        if profile.id == appState.activeProfile.id {
                            Label(profile.name, systemImage: "checkmark")
                        } else {
                            Text(profile.name)
                        }
                    }
                }
            }

            Button("设置…") {
                openPrefs()
            }
            .keyboardShortcut(",", modifiers: .command)

            Divider()

            Button("退出析微影策") {
                appState.quitApplicationCleanly()
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private var statusHeadline: String {
        if appState.api.isConnected {
            return "● \(appState.activeProfile.name)（\(appState.activeProfile.addressSummary)）"
        }
        return "○ \(appState.activeProfile.isLocal ? appState.daemon.state.label : "未连接 \(appState.activeProfile.name)")"
    }
}
