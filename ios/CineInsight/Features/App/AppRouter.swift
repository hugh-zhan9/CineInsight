import SwiftUI

enum CinemaTab: Int, CaseIterable, Identifiable {
    case home = 0
    case library = 1
    case explore = 2
    case lists = 3
    case console = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "放映"
        case .library: return "片库"
        case .explore: return "探索"
        case .lists: return "片单"
        case .console: return "控制台"
        }
    }

    var icon: String {
        switch self {
        case .home: return "film.stack"
        case .library: return "square.grid.2x2"
        case .explore: return "sparkles"
        case .lists: return "bookmark"
        case .console: return "desktopcomputer"
        }
    }
}

enum CinemaRoute: Hashable {
    case videoDetail(Int)
    case personDetail(Int)
    case collectionDetail(Int)
}

struct PlayerLaunchRequest: Identifiable, Equatable {
    let id = UUID()
    let videoID: Int
    let title: String
    let sourceVersion: String
    let startPosition: Double
    let duration: Double
    let queueVideoIDs: [Int]

    init(
        videoID: Int,
        title: String,
        sourceVersion: String = "",
        startPosition: Double = 0,
        duration: Double = 0,
        queueVideoIDs: [Int] = []
    ) {
        self.videoID = videoID
        self.title = title
        self.sourceVersion = sourceVersion
        self.startPosition = startPosition
        self.duration = duration
        self.queueVideoIDs = queueVideoIDs
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// Central navigation, player presentation, and live state coordinator shared across all tabs.
@MainActor
@Observable
final class AppRouter {
    var selectedTab: CinemaTab = .home
    var showSearchSheet: Bool = false
    var showPairingSheet: Bool = false
    var showMacSwitcherSheet: Bool = false
    var activePlayer: PlayerLaunchRequest?
    var toast: ToastMessage?

    // Cross-tab deep-filter requests (e.g. tapping a tag in Detail -> Library)
    var pendingLibraryTagID: Int?
    var pendingLibrarySmartView: String?
    var pendingLibrarySegment: Int?

    // Shared navigation paths per tab
    var homePath = NavigationPath()
    var libraryPath = NavigationPath()
    var explorePath = NavigationPath()
    var listsPath = NavigationPath()
    var consolePath = NavigationPath()

    // Bumped on SSE media state changes and local mutations so active views refresh immediately
    var libraryRefreshToken: Int = 0
    var deletedVideoIDs: Set<Int> = []
    var deletedImageIDs: Set<Int> = []
    var imageCacheVersions: [Int: String] = [:]

    @ObservationIgnored private var currentMacID: String?

    // Legacy viewer angles are cleared after the file is rotated.
    private static let legacyImageRotationsKey = "com.cineinsight.ios.imageRotations.v1"
    var imageRotations: [Int: Int] = [:]

    // Rolling history of recently seen Short Feed item keys so reopening never repeats the same items
    private static let legacyShortFeedSeenKey = "com.cineinsight.ios.shortFeedSeen.v1"
    private static let maxShortFeedSeenKeys = 120
    var recentShortFeedKeys: [String] = []

    private static func imageRotationsKey(for macID: String) -> String {
        "\(legacyImageRotationsKey).\(macID)"
    }

    private static func shortFeedSeenKey(for macID: String) -> String {
        "\(legacyShortFeedSeenKey).\(macID)"
    }

    static func migrateLegacyStorage(toMacID macID: String?) {
        let defaults = UserDefaults.standard
        if let rawRot = defaults.dictionary(forKey: legacyImageRotationsKey) {
            if let macID, !macID.isEmpty {
                let targetKey = imageRotationsKey(for: macID)
                if defaults.object(forKey: targetKey) == nil {
                    defaults.set(rawRot, forKey: targetKey)
                }
            }
            defaults.removeObject(forKey: legacyImageRotationsKey)
        }
        if let rawSeen = defaults.stringArray(forKey: legacyShortFeedSeenKey) {
            if let macID, !macID.isEmpty {
                let targetKey = shortFeedSeenKey(for: macID)
                if defaults.object(forKey: targetKey) == nil {
                    defaults.set(rawSeen, forKey: targetKey)
                }
            }
            defaults.removeObject(forKey: legacyShortFeedSeenKey)
        }
    }

    static func clearPersistedState(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: imageRotationsKey(for: macID))
        defaults.removeObject(forKey: shortFeedSeenKey(for: macID))
    }

    init(macID: String? = nil) {
        loadPerMacState(for: macID)
    }

    func resetForMacSwitch(macID: String?) {
        homePath = NavigationPath()
        libraryPath = NavigationPath()
        explorePath = NavigationPath()
        listsPath = NavigationPath()
        consolePath = NavigationPath()

        deletedVideoIDs.removeAll()
        deletedImageIDs.removeAll()
        imageCacheVersions.removeAll()

        pendingLibraryTagID = nil
        pendingLibrarySmartView = nil
        pendingLibrarySegment = nil

        activePlayer = nil
        showPairingSheet = false
        showSearchSheet = false
        showMacSwitcherSheet = false

        loadPerMacState(for: macID)
        libraryRefreshToken += 1
    }

    private func loadPerMacState(for macID: String?) {
        currentMacID = macID
        guard let macID, !macID.isEmpty else {
            imageRotations = [:]
            recentShortFeedKeys = []
            return
        }

        let defaults = UserDefaults.standard
        if let raw = defaults.dictionary(forKey: Self.imageRotationsKey(for: macID)) {
            var loaded: [Int: Int] = [:]
            for (k, v) in raw {
                if let id = Int(k), let deg = v as? Int {
                    let normalized = ((deg % 360) + 360) % 360
                    if normalized != 0 {
                        loaded[id] = normalized
                    }
                }
            }
            self.imageRotations = loaded
        } else {
            self.imageRotations = [:]
        }

        if let savedSeen = defaults.stringArray(forKey: Self.shortFeedSeenKey(for: macID)) {
            self.recentShortFeedKeys = Array(savedSeen.suffix(Self.maxShortFeedSeenKeys))
        } else {
            self.recentShortFeedKeys = []
        }
    }

    func recordShortFeedSeen(_ itemKey: String) {
        let trimmed = itemKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if recentShortFeedKeys.last == trimmed { return }
        recentShortFeedKeys.removeAll { $0 == trimmed }
        recentShortFeedKeys.append(trimmed)
        if recentShortFeedKeys.count > Self.maxShortFeedSeenKeys {
            recentShortFeedKeys.removeFirst(recentShortFeedKeys.count - Self.maxShortFeedSeenKeys)
        }
        if let macID = currentMacID, !macID.isEmpty {
            UserDefaults.standard.set(recentShortFeedKeys, forKey: Self.shortFeedSeenKey(for: macID))
        }
    }

    func imageRotation(for imageID: Int) -> Int {
        imageRotations[imageID] ?? 0
    }

    func bumpImageVersion(for imageID: Int, version: String?) {
        if let version, !version.isEmpty {
            imageCacheVersions[imageID] = version
        } else {
            imageCacheVersions[imageID] = String(Date().timeIntervalSince1970)
        }
        if imageRotations.removeValue(forKey: imageID) != nil {
            if let macID = currentMacID, !macID.isEmpty {
                let encoded = Dictionary(uniqueKeysWithValues: imageRotations.map { (String($0.key), $0.value) })
                UserDefaults.standard.set(encoded, forKey: Self.imageRotationsKey(for: macID))
            }
        }
        libraryRefreshToken += 1
    }

    func versionedImagePath(_ basePath: String, imageID: Int) -> String {
        guard let version = imageCacheVersions[imageID], !version.isEmpty else { return basePath }
        let separator = basePath.contains("?") ? "&" : "?"
        return "\(basePath)\(separator)v=\(version)"
    }

    func markVideoDeleted(_ id: Int) {
        deletedVideoIDs.insert(id)
        libraryRefreshToken += 1
    }

    func markImageDeleted(_ id: Int) {
        deletedImageIDs.insert(id)
        libraryRefreshToken += 1
    }

    func markRestored(kind: String, ids: [Int]) {
        if kind == "image" {
            deletedImageIDs.subtract(ids)
        } else {
            deletedVideoIDs.subtract(ids)
        }
        libraryRefreshToken += 1
    }

    func openVideo(_ videoID: Int) {
        push(.videoDetail(videoID))
    }

    func openPerson(_ personID: Int) {
        push(.personDetail(personID))
    }

    func openCollection(_ collectionID: Int) {
        push(.collectionDetail(collectionID))
    }

    func push(_ route: CinemaRoute) {
        switch selectedTab {
        case .home: homePath.append(route)
        case .library: libraryPath.append(route)
        case .explore: explorePath.append(route)
        case .lists: listsPath.append(route)
        case .console: consolePath.append(route)
        }
    }

    func openLibraryFiltered(tagID: Int? = nil, smartView: String? = nil, segment: Int? = 0) {
        pendingLibraryTagID = tagID
        pendingLibrarySmartView = smartView
        pendingLibrarySegment = segment
        selectedTab = .library
    }

    func playVideo(
        id: Int,
        title: String,
        sourceVersion: String = "",
        startPosition: Double = 0,
        duration: Double = 0,
        queueVideoIDs: [Int] = []
    ) {
        activePlayer = PlayerLaunchRequest(
            videoID: id,
            title: title,
            sourceVersion: sourceVersion,
            startPosition: startPosition,
            duration: duration,
            queueVideoIDs: queueVideoIDs
        )
    }

    func playVideo(_ card: VideoCard, startPosition: Double? = nil, queueVideoIDs: [Int] = []) {
        let pos = startPosition ?? (card.isWatched ? 0 : card.position)
        playVideo(
            id: card.id,
            title: card.effectiveTitle,
            sourceVersion: card.sourceVersion,
            startPosition: pos,
            duration: card.duration,
            queueVideoIDs: queueVideoIDs
        )
    }

    func showToast(_ text: String, isError: Bool = false) {
        let item = ToastMessage(text: text, isError: isError)
        toast = item
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            if self?.toast?.id == item.id {
                withAnimation(.easeOut(duration: 0.2)) {
                    self?.toast = nil
                }
            }
        }
    }
}
