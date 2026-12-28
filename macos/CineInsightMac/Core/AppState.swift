import AppKit
import Foundation
import Observation

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case home
    case library
    case explore
    case peopleCollections
    case discoverDownloads
    case inboxTasks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "首页"
        case .library: return "片库"
        case .explore: return "探索"
        case .peopleCollections: return "人物与合集"
        case .discoverDownloads: return "找片与下载"
        case .inboxTasks: return "整理台"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "film.stack"
        case .explore: return "sparkles.tv"
        case .peopleCollections: return "person.2.crop.square.stack"
        case .discoverDownloads: return "safari"
        case .inboxTasks: return "tray.full"
        }
    }
}

enum PreferredPlayerMode: String, CaseIterable, Identifiable {
    case embeddedMPV
    case externalIINA

    var id: String { rawValue }

    var label: String {
        switch self {
        case .embeddedMPV: return "内置 libmpv 播放器"
        case .externalIINA: return "外部 IINA 播放器"
        }
    }
}

struct PlayerLaunchRequest: Identifiable, Equatable {
    let id = UUID()
    let videoID: Int
    let title: String
    let startSeconds: Double
    let duration: Double
    let sourceVersion: String
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    let daemon = DaemonSupervisor.shared
    let api: APIClient
    let sse: SSEService

    var selectedSection: SidebarSection = .home
    var savedProfiles: [ServerProfile] = []
    var activeProfile: ServerProfile = .localDefault

    // Cross-view navigation & refresh triggers
    var pendingVideoDetailID: Int?
    var pendingLibraryTagID: Int?
    var pendingSearchQueryForBT: String?
    var libraryRefreshToken: Int = 0
    var tasksRefreshToken: Int = 0
    var activeTaskCount: Int = 0
    var pendingInboxCount: Int = 0

    // Player & global overlays
    var activePlayer: PlayerLaunchRequest?
    var toast: ToastMessage?
    var showAuthSheet: Bool = false

    // User preferences
    var preferredPlayer: PreferredPlayerMode {
        didSet {
            UserDefaults.standard.set(preferredPlayer.rawValue, forKey: Self.playerPrefKey)
        }
    }

    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var hasBootstrapped = false

    private static let profilesStorageKey = "cineinsight.macos.server_profiles.v1"
    private static let activeProfileIDKey = "cineinsight.macos.active_profile_id.v1"
    private static let playerPrefKey = "cineinsight.macos.preferred_player.v1"

    private init() {
        let savedPref = UserDefaults.standard.string(forKey: Self.playerPrefKey) ?? ""
        self.preferredPlayer = PreferredPlayerMode(rawValue: savedPref) ?? .embeddedMPV

        let loadedProfiles = Self.loadSavedProfiles()
        self.savedProfiles = loadedProfiles

        let activeID = UserDefaults.standard.string(forKey: Self.activeProfileIDKey)
        let resolvedActive = ([ServerProfile.localDefault] + loadedProfiles).first(where: { $0.id == activeID }) ?? .localDefault
        self.activeProfile = resolvedActive

        let client = APIClient(profile: resolvedActive)
        self.api = client
        self.sse = SSEService(api: client)

        client.onUnauthorized = { [weak self] in
            guard let self else { return }
            self.sse.stop()
            self.showAuthSheet = true
        }

        self.sse.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .mediaState:
                self.libraryRefreshToken += 1
            case .tasks(let ev):
                self.activeTaskCount = ev.activeCount
                self.tasksRefreshToken += 1
            case .heartbeat:
                break
            }
        }
    }

    var allProfiles: [ServerProfile] {
        [ServerProfile.localDefault] + savedProfiles
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        await connectToActiveServer()
    }

    func connectToActiveServer() async {
        sse.stop()
        if activeProfile.isLocal {
            _ = await daemon.ensureRunning()
        }
        do {
            let auth = try await api.fetchAuthStatus()
            if (auth.pinRequired || auth.tokenRequired) && !auth.authenticated {
                showAuthSheet = true
            } else {
                showAuthSheet = false
                sse.start()
                libraryRefreshToken += 1
                await refreshBadgeCounts()
            }
        } catch APIError.pinRequired, APIError.tokenRequired {
            showAuthSheet = true
        } catch {
            // Try fallback ping so error banner reflects connection status clearly.
            _ = try? await api.ping()
        }
    }

    func selectProfile(_ profile: ServerProfile, tokenOverride: String? = nil) {
        activeProfile = profile
        UserDefaults.standard.set(profile.id, forKey: Self.activeProfileIDKey)
        api.switchProfile(profile, tokenOverride: tokenOverride)
        Task {
            await connectToActiveServer()
        }
    }

    func addRemoteProfile(_ profile: ServerProfile, token: String) {
        var clean = profile
        clean.isLocal = false
        if !token.isEmpty {
            KeychainStore.shared.save(secret: token, account: KeychainStore.shared.tokenAccount(profileID: clean.id))
        }
        savedProfiles.removeAll { $0.id == clean.id }
        savedProfiles.append(clean)
        persistProfiles()
        selectProfile(clean, tokenOverride: token)
    }

    func removeRemoteProfile(id: String) {
        savedProfiles.removeAll { $0.id == id }
        KeychainStore.shared.delete(account: KeychainStore.shared.tokenAccount(profileID: id))
        KeychainStore.shared.delete(account: KeychainStore.shared.sessionAccount(profileID: id))
        persistProfiles()
        if activeProfile.id == id {
            selectProfile(.localDefault)
        }
    }

    func refreshBadgeCounts() async {
        if let tasks = try? await api.fetchTasks() {
            activeTaskCount = tasks.activeCount
        }
        if let inbox = try? await api.fetchInbox() {
            pendingInboxCount = inbox.pendingTotal
        }
    }

    // MARK: - Unified Playback & External Handoff

    func playVideo(
        id: Int,
        title: String,
        startSeconds: Double = 0,
        duration: Double = 0,
        sourceVersion: String = "",
        forceEmbedded: Bool = false
    ) {
        if !forceEmbedded && preferredPlayer == .externalIINA {
            Task { await openVideoInIINA(videoID: id) }
            return
        }
        activePlayer = PlayerLaunchRequest(
            videoID: id,
            title: title,
            startSeconds: startSeconds,
            duration: duration,
            sourceVersion: sourceVersion
        )
    }

    func openVideoInIINA(videoID: Int) async {
        var localPath: String?
        if activeProfile.isLocal, let info = try? await api.fetchVideoLocalInfo(id: videoID), info.exists {
            localPath = info.path
        }
        let streamURL = api.endpointURL(path: "/api/ios/v1/media/video/\(videoID)")
        if let notice = ExternalPlayerHelper.openInIINA(localPath: localPath, fallbackStreamURL: streamURL) {
            showToast(notice)
        }
    }

    func revealVideoInFinder(videoID: Int) async {
        guard activeProfile.isLocal else {
            showToast("远程服务器不支持在本地访达中显示", isError: true)
            return
        }
        do {
            let info = try await api.fetchVideoLocalInfo(id: videoID)
            if let err = ExternalPlayerHelper.revealInFinder(localPath: info.exists ? info.path : nil) {
                showToast(err, isError: true)
            }
        } catch {
            showToast("获取本地路径失败：\(error.localizedDescription)", isError: true)
        }
    }

    func startOneClickContentAnalysis(videoID: Int, qualityTier: String = "") async {
        do {
            _ = try await api.startContentAnalysis(videoID: videoID, qualityTier: qualityTier)
            showToast("已开始分析视频内容")
            tasksRefreshToken += 1
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func triggerQuickScan() async {
        do {
            try await api.triggerTaskAction(action: "scan_videos")
            showToast("已开始扫描片库")
            tasksRefreshToken += 1
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func openVideoDetail(videoID: Int) {
        selectedSection = .library
        pendingVideoDetailID = videoID
    }

    func openBTSearch(query: String) {
        pendingSearchQueryForBT = query
        selectedSection = .discoverDownloads
    }

    func showToast(_ text: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toast = ToastMessage(text: text, isError: isError)
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 4.2 : 2.6))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func quitApplicationCleanly() {
        sse.stop()
        activePlayer = nil
        daemon.terminateManagedDaemonSynchronously()
        NSApp.terminate(nil)
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(savedProfiles) {
            UserDefaults.standard.set(data, forKey: Self.profilesStorageKey)
        }
    }

    private static func loadSavedProfiles() -> [ServerProfile] {
        guard let data = UserDefaults.standard.data(forKey: profilesStorageKey),
              let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data)
        else { return [] }
        return decoded.filter { !$0.isLocal }
    }
}
