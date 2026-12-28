import SwiftUI
import UIKit

final class CineInsightAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationController.shared.supportedOrientations
    }
}

@main
struct CineInsightApp: App {
    @UIApplicationDelegateAdaptor(CineInsightAppDelegate.self) private var appDelegate
    @State private var fleet: MacFleet
    @State private var router: AppRouter

    init() {
        let macFleet = MacFleet.shared
        _fleet = State(initialValue: macFleet)
        _router = State(initialValue: AppRouter(
            macID: macFleet.currentMacID,
            mode: macFleet.mode,
            allMacIDs: macFleet.pairedMacs.map(\.macID)
        ))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let currentSession = fleet.currentSession {
                    MainTabView()
                        .id(rootIdentity)
                        .environment(currentSession.api)
                        .environment(currentSession.proxy)
                        .environment(currentSession.sse)
                } else {
                    PairingView()
                }
            }
            .environment(fleet)
            .environment(router)
            .preferredColorScheme(.dark)
            .tint(CinemaTheme.amber)
            .task {
                fleet.bindRouter(router)
                fleet.activateOnLaunch()
            }
            .onChange(of: fleet.currentMacID) { _, newMacID in
                if fleet.mode == .single {
                    router.resetForMacSwitch(macID: newMacID)
                } else {
                    router.setCurrentMacID(newMacID)
                }
            }
            .onChange(of: fleet.mode) { _, newMode in
                router.resetForModeSwitch(
                    macID: fleet.currentMacID,
                    mode: newMode,
                    allMacIDs: fleet.pairedMacs.map(\.macID)
                )
            }
            .onOpenURL { url in
                handleIncomingURL(url)
            }
        }
    }

    private var rootIdentity: String {
        switch fleet.mode {
        case .single:
            return "single:\(fleet.currentMacID ?? "")"
        case .merged:
            return "merged"
        }
    }

    private func handleIncomingURL(_ url: URL) {
        let raw = url.absoluteString
        guard url.scheme?.lowercased() == "cineinsight-ios" else { return }

        Task { @MainActor in
            let hadPairing = !fleet.pairedMacs.isEmpty
            let previousMacID = fleet.currentMacID
            do {
                let config = try PairingConfig.parse(uri: raw)
                _ = try await fleet.pairAndActivate(config)
                router.showPairingSheet = false
                router.showMacSwitcherSheet = false
                router.libraryRefreshToken += 1
                let toastText: String
                if previousMacID == config.macID {
                    toastText = "已重新配对 \(config.serverName)"
                } else if hadPairing {
                    toastText = "已添加并切换到 \(config.serverName)"
                } else {
                    toastText = "已配对连接 \(config.serverName)"
                }
                router.showToast(toastText)
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
