import AppKit
import Foundation
import Observation
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case home
    case library
    case photos
    case explore
    case peopleCollections
    case discoverDownloads
    case inboxTasks
    case studio

    var id: String { rawValue }

    /// Primary 2-character tabs displayed in the STARVEIL top navigation bar.
    static var primaryTopTabs: [SidebarSection] {
        [.home, .library, .photos, .explore, .peopleCollections, .discoverDownloads]
    }

    /// Standard ⌘1–⌘7 sections (keeps existing shortcut mapping intact).
    static var shortcutSections: [SidebarSection] {
        [.home, .library, .photos, .explore, .peopleCollections, .discoverDownloads, .inboxTasks]
    }

    var title: String {
        switch self {
        case .home: return "首页"
        case .library: return "片库"
        case .photos: return "图库"
        case .explore: return "探索"
        case .peopleCollections: return "专题"
        case .discoverDownloads: return "榜单"
        case .inboxTasks: return "整理台"
        case .studio: return "剪辑"
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .library: return "film"
        case .photos: return "photo.on.rectangle.angled"
        case .explore: return "sparkles.tv"
        case .peopleCollections: return "rectangle.stack.person.crop"
        case .discoverDownloads: return "chart.bar.xaxis"
        case .inboxTasks: return "tray"
        case .studio: return "scissors"
        }
    }
}

enum AppAppearanceMode: String, CaseIterable, Identifiable {
    case dark
    case light

    var id: String { rawValue }

    var colorScheme: ColorScheme {
        self == .dark ? .dark : .light
    }

    var nsAppearance: NSAppearance? {
        NSAppearance(named: self == .dark ? .darkAqua : .aqua)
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

    var selectedSection: SidebarSection = .home {
        didSet {
            // Leaving or switching top tabs closes any open detail overlay cleanly
            if activeDetailVideoID != nil {
                activeDetailVideoID = nil
            }
        }
    }
    var savedProfiles: [ServerProfile] = []
    var activeProfile: ServerProfile = .localDefault

    // Global video detail stage & cross-view navigation
    var activeDetailVideoID: Int?
    var pendingVideoDetailID: Int?
    var pendingLibraryTagID: Int?
    var pendingLibraryFilter: VideoFilterPill?
    var pendingSearchQueryForBT: String?
    var showQuickSearchSheet: Bool = false
    var inboxInitialTab: String?
    var libraryRefreshToken: Int = 0
    var imageCacheEpoch: Int = 0
    var tasksRefreshToken: Int = 0
    var activeTaskCount: Int = 0
    var pendingInboxCount: Int = 0
    var lastVideoEditEvent: VideoEditStateEvent?
    var videoEditEventToken: Int = 0
    var videoEditReconnectToken: Int = 0
    var activeVideoEditCount: Int = 0

    // Player & global overlays
    var activePlayer: PlayerLaunchRequest?
    var activeStudioEditor: StudioEditorRequest?
    var hdPickerLongVideo: VideoCard?
    @ObservationIgnored weak var activeStudioSession: (any StudioActiveEditorSession)?
    var toast: ToastMessage?
    @ObservationIgnored private var isMainWindowVisible: Bool = false
    @ObservationIgnored private var deferredToast: ToastMessage?
    var showAuthSheet: Bool = false
    var isWindowFullScreen: Bool = false

    // User preferences
    var preferredPlayer: PreferredPlayerMode {
        didSet {
            UserDefaults.standard.set(preferredPlayer.rawValue, forKey: Self.playerPrefKey)
        }
    }

    var appearanceMode: AppAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Self.appearancePrefKey)
            NSApp.appearance = appearanceMode.nsAppearance
        }
    }

    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var hasBootstrapped = false

    private static let profilesStorageKey = "cineinsight.macos.server_profiles.v1"
    private static let activeProfileIDKey = "cineinsight.macos.active_profile_id.v1"
    private static let playerPrefKey = "cineinsight.macos.preferred_player.v1"
    private static let appearancePrefKey = "cineinsight.macos.appearance_mode.v1"

    private init() {
        let savedPref = UserDefaults.standard.string(forKey: Self.playerPrefKey) ?? ""
        self.preferredPlayer = PreferredPlayerMode(rawValue: savedPref) ?? .embeddedMPV

        let savedAppearance = UserDefaults.standard.string(forKey: Self.appearancePrefKey) ?? ""
        let initialAppearance = AppAppearanceMode(rawValue: savedAppearance) ?? .dark
        self.appearanceMode = initialAppearance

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
            case .videoEditState(let ev):
                self.lastVideoEditEvent = ev
                self.videoEditEventToken += 1
                if ev.status == VideoEditProjectStatus.completed || ev.itemStatus == VideoEditProjectStatus.completed {
                    Task {
                        await self.invalidateThumbnailsAndRefreshLibrary()
                        await self.refreshVideoEditStatusCount()
                    }
                } else if !VideoEditProjectStatus.isActiveExport(ev.status) {
                    Task { await self.refreshVideoEditStatusCount() }
                }
            case .heartbeat:
                break
            }
        }

        self.sse.onConnected = { [weak self] in
            guard let self else { return }
            self.videoEditReconnectToken += 1
            Task { await self.refreshVideoEditStatusCount() }
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isWindowFullScreen = true }
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.isWindowFullScreen = false }
        }
    }

    func toggleAppearance() {
        appearanceMode = (appearanceMode == .dark) ? .light : .dark
    }

    var allProfiles: [ServerProfile] {
        [ServerProfile.localDefault] + savedProfiles
    }

    func bootstrapIfNeeded() async {
        NSApp.appearance = appearanceMode.nsAppearance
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
            _ = try? await api.ping()
        }
    }

    func selectProfile(_ profile: ServerProfile, tokenOverride: String? = nil) {
        if let session = activeStudioSession {
            Task { @MainActor in
                let saved = await session.flushUnsavedEditsForExternalExit()
                if !saved {
                    NSApp.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.alertStyle = .warning
                    alert.messageText = "当前剪辑还有未保存的修改"
                    alert.informativeText = "保存失败或草稿已在别处更新。切换服务器会放弃当前未保存的修改。"
                    alert.addButton(withTitle: "留在当前服务器")
                    alert.addButton(withTitle: "放弃修改并切换")
                    guard alert.runModal() == .alertSecondButtonReturn else { return }
                }
                // Switch is now confirmed: clean up untouched empty draft if any
                await session.cleanupEmptyDraftBeforeConfirmedExit()
                session.shutdownImmediately()
                self.activeStudioSession = nil
                await StudioPendingSaveRegistry.shared.waitForAllPendingDrains()
                self.commitProfileSwitch(profile, tokenOverride: tokenOverride)
            }
            return
        }
        if StudioPendingSaveRegistry.shared.hasPendingDrains {
            Task { @MainActor in
                await StudioPendingSaveRegistry.shared.waitForAllPendingDrains()
                self.commitProfileSwitch(profile, tokenOverride: tokenOverride)
            }
            return
        }
        commitProfileSwitch(profile, tokenOverride: tokenOverride)
    }

    private func commitProfileSwitch(_ profile: ServerProfile, tokenOverride: String? = nil) {
        activeProfile = profile
        activeDetailVideoID = nil
        activeStudioEditor = nil
        if selectedSection == .studio {
            selectedSection = .home
        }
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
        await refreshVideoEditStatusCount()
    }

    func refreshVideoEditStatusCount() async {
        guard api.capabilities.videoEdit else {
            activeVideoEditCount = 0
            return
        }
        if let status = try? await api.fetchVideoEditStatus(timeout: 3) {
            activeVideoEditCount = status.runningItems + status.queuedItems + (status.workerRunning && status.runningItems == 0 && status.queuedItems == 0 ? 1 : 0)
        }
    }

    func invalidateThumbnailsAndRefreshLibrary() async {
        await api.imageCache.clear()
        imageCacheEpoch += 1
        libraryRefreshToken += 1
    }

    // MARK: - Quick 1-Click Local Folder Picker & Scan

    func promptAndAddLocalDirectory(kind: String) {
        guard activeProfile.isLocal else {
            showToast("当前连接远程服务器，请在「设置 → 片库」浏览服务端目录", isError: true)
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = kind == "image" ? "添加图片目录" : "添加影片目录"
        panel.message = kind == "image" ? "选择要纳入图库扫描的本地文件夹" : "选择要纳入片库扫描的本地影片文件夹"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                do {
                    _ = try await api.addDirectory(kind: kind, path: url.path)
                    showToast("已添加目录，正在扫描入库…")
                    try? await api.triggerTaskAction(action: kind == "image" ? "scan_images" : "scan_videos")
                    tasksRefreshToken += 1
                    try? await Task.sleep(for: .seconds(1.2))
                    libraryRefreshToken += 1
                } catch {
                    showToast(error.localizedDescription, isError: true)
                }
            }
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
        if activeProfile.isLocal {
            if (try? await api.openControlledIINA(videoID: videoID)) != nil {
                return
            }
        }
        var localPath: String?
        if activeProfile.isLocal, let info = try? await api.fetchVideoLocalInfo(id: videoID), info.exists {
            localPath = info.path
        }
        let streamURL = api.endpointURL(path: "/api/ios/v1/media/video/\(videoID)")
        if let notice = ExternalPlayerHelper.openInIINA(localPath: localPath, fallbackStreamURL: streamURL) {
            showToast(notice)
        }
    }

    func openLibrary(filter: VideoFilterPill) {
        activeDetailVideoID = nil
        pendingLibraryFilter = filter
        selectedSection = .library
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
            try? await api.triggerTaskAction(action: "scan_images")
            showToast("已开始增量扫描片库与图库")
            tasksRefreshToken += 1
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func openVideoDetail(videoID: Int) {
        activeDetailVideoID = videoID
    }

    func openStudioEditor(videoID: Int, projectID: Int? = nil, title: String = "") {
        guard api.capabilities.videoEdit else { return }
        activeStudioEditor = StudioEditorRequest(videoID: videoID, projectID: projectID, title: title)
    }

    /// Opens or creates a Studio editor by source video IDs (`POST /open` for crop, `POST /open-project` for others).
    func openStudioEditor(kind: StudioEditorKind, videoIDs: [Int], title: String = "") {
        guard api.capabilities.videoEdit, !videoIDs.isEmpty else { return }
        activeStudioEditor = StudioEditorRequest(kind: kind, videoIDs: videoIDs, projectID: nil, title: title)
    }

    /// Resumes an existing Studio draft by project ID (`GET /projects/{id}`).
    func openStudioProject(id: Int, kind: StudioEditorKind, videoIDs: [Int] = [], title: String = "") {
        guard api.capabilities.videoEdit, id > 0 else { return }
        activeStudioEditor = StudioEditorRequest(kind: kind, videoIDs: videoIDs, projectID: id, title: title)
    }

    /// Opens the HD replacement source picker with `video` as the long version.
    func openHDPicker(for video: VideoCard) {
        guard api.capabilities.videoEdit else { return }
        hdPickerLongVideo = video
    }

    func openBTSearch(query: String) {
        activeDetailVideoID = nil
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

    /// Shows the toast immediately if the main window is visible; otherwise retains it
    /// without starting the dismiss timer until the main window appears again.
    func showToastOrDefer(_ text: String, isError: Bool = false) {
        if isMainWindowVisible {
            showToast(text, isError: isError)
        } else {
            deferredToast = ToastMessage(text: text, isError: isError)
        }
    }

    func setMainWindowVisible(_ visible: Bool) {
        isMainWindowVisible = visible
        if visible, let pending = deferredToast {
            deferredToast = nil
            showToast(pending.text, isError: pending.isError)
        }
    }

    func quitApplicationCleanly() {
        NSApp.terminate(nil)
    }

    func finalizeForTermination() {
        sse.stop()
        activePlayer = nil
        activeStudioEditor = nil
        daemon.terminateManagedDaemonSynchronously()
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
