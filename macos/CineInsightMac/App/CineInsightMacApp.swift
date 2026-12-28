import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var openMainWindowHandler: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    /// Closing the main window hides/closes it while keeping the lightweight MenuBarExtra
    /// and the managed `cineinsightd` background daemon alive 24/7 for iPhone & remote Mac access.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openOrFocusMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Only terminates `cineinsightd` if our app spawned it; never kills external daemons.
        DaemonSupervisor.shared.terminateManagedDaemonSynchronously()
    }

    @MainActor
    func openOrFocusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = NSApp.windows.first(where: {
            $0.canBecomeMain && $0.isVisible && !$0.className.contains("StatusBar")
        }) {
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
    @Environment(\.openSettings) private var openSettings

    var body: some Scene {
        WindowGroup("析微影策", id: "main") {
            ContentView()
                .environment(appState)
                .frame(minWidth: 1020, minHeight: 680)
                .onAppear {
                    appDelegate.openMainWindowHandler = {
                        openWindow(id: "main")
                    }
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("退出析微影策") {
                    appState.quitApplicationCleanly()
                }
                .keyboardShortcut("q", modifiers: .command)
            }

            CommandMenu("片库") {
                Button("刷新当前视图") {
                    appState.libraryRefreshToken += 1
                    appState.tasksRefreshToken += 1
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("立即扫描视频片库") {
                    Task { await appState.triggerQuickScan() }
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Divider()

                ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element.id) { index, section in
                    Button(section.title) {
                        appState.selectedSection = section
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
        }

        // Native macOS Settings Scene (⌘,)
        Settings {
            SettingsView()
                .environment(appState)
        }

        // 24/7 Menu Bar Resident Icon
        MenuBarExtra("析微影策", systemImage: "film.stack") {
            MenuBarContentView(
                openMain: {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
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

            Button("立即扫描片库") {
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
