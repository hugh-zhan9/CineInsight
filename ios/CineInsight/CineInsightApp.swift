import SwiftUI

@main
struct CineInsightApp: App {
    @State private var api: APIClient
    @State private var proxy: LocalMediaProxy
    @State private var sse: SSEService
    @State private var router: AppRouter

    init() {
        let apiClient = APIClient()
        _api = State(initialValue: apiClient)
        _proxy = State(initialValue: LocalMediaProxy(apiClient: apiClient))
        _sse = State(initialValue: SSEService(apiClient: apiClient))
        _router = State(initialValue: AppRouter())
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if api.pairing == nil {
                    PairingView()
                } else {
                    MainTabView()
                }
            }
            .environment(api)
            .environment(proxy)
            .environment(sse)
            .environment(router)
            .preferredColorScheme(.dark)
            .tint(CinemaTheme.amber)
            .task {
                configureSSEHandler()
                syncServicesForPairing()
                if api.pairing != nil {
                    _ = try? await api.ping()
                }
            }
            .onChange(of: api.pairing) { _, _ in
                syncServicesForPairing()
            }
            .onOpenURL { url in
                handleIncomingURL(url)
            }
        }
    }

    private func configureSSEHandler() {
        sse.onEvent = { [weak router, weak api] event in
            if case .mediaState(let state) = event {
                Task { @MainActor in
                    guard let router else { return }
                    let removed = state.removedIDs
                    let actionLower = state.action.lowercased()
                    if !removed.isEmpty {
                        if state.kind == "image" {
                            router.deletedImageIDs.formUnion(removed)
                        } else {
                            router.deletedVideoIDs.formUnion(removed)
                        }
                    }
                    if actionLower.contains("delete") || actionLower.contains("trash") || actionLower.contains("remove") {
                        if state.kind == "image" {
                            router.deletedImageIDs.formUnion(state.ids)
                        } else {
                            router.deletedVideoIDs.formUnion(state.ids)
                        }
                    } else if actionLower.contains("restore") {
                        if state.kind == "image" {
                            router.deletedImageIDs.subtract(state.ids)
                        } else {
                            router.deletedVideoIDs.subtract(state.ids)
                        }
                    }
                    if state.kind == "image", actionLower.contains("rotate"), !state.ids.isEmpty {
                        for id in state.ids {
                            let media = "/api/ios/v1/media/image/\(id)"
                            let thumb = "/api/ios/v1/thumb/image/\(id)"
                            api?.imageCache.invalidate(paths: [
                                media, thumb,
                                router.versionedImagePath(media, imageID: id),
                                router.versionedImagePath(thumb, imageID: id),
                            ])
                            router.bumpImageVersion(for: id, version: nil)
                        }
                        return
                    }
                    router.libraryRefreshToken += 1
                }
            }
        }
    }

    private func syncServicesForPairing() {
        if api.pairing != nil {
            if !proxy.isRunning {
                proxy.start()
            }
            sse.start()
        } else {
            sse.stop()
            proxy.stop()
        }
    }

    private func handleIncomingURL(_ url: URL) {
        let raw = url.absoluteString
        guard url.scheme?.lowercased() == "cineinsight-ios" else { return }

        Task { @MainActor in
            let previousPairing = api.pairing
            do {
                let config = try PairingConfig.parse(uri: raw)
                try api.setPairing(config)
                _ = try await api.ping()
                syncServicesForPairing()
                router.showPairingSheet = false
                router.libraryRefreshToken += 1
                router.showToast("已配对连接 \(config.serverName)")
            } catch {
                if let previousPairing {
                    try? api.setPairing(previousPairing)
                } else {
                    api.clearPairing()
                }
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
