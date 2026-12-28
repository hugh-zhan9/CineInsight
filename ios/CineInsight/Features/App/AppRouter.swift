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
    case videoDetail(MediaKey)
    case personDetail(MediaKey)
    case collectionDetail(MediaKey)
    case mergedPersonDetail(MergedEntity)
    case mergedCollectionDetail(MergedEntity)

    var key: MediaKey {
        switch self {
        case .videoDetail(let key), .personDetail(let key), .collectionDetail(let key):
            return key
        case .mergedPersonDetail(let entity), .mergedCollectionDetail(let entity):
            return MediaKey(macID: entity.representativeMacID, id: entity.representativeID)
        }
    }
}

struct PlayerLaunchRequest: Identifiable, Equatable {
    let id = UUID()
    let macID: String
    let videoID: Int
    let title: String
    let sourceVersion: String
    let startPosition: Double
    let duration: Double
    let queueVideoIDs: [Int]

    var mediaKey: MediaKey {
        MediaKey(macID: macID, id: videoID)
    }

    init(
        macID: String,
        videoID: Int,
        title: String,
        sourceVersion: String = "",
        startPosition: Double = 0,
        duration: Double = 0,
        queueVideoIDs: [Int] = []
    ) {
        self.macID = macID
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
    var pendingLibraryTagMacID: String?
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
    var deletedVideoIDs: Set<MediaKey> = []
    var deletedImageIDs: Set<MediaKey> = []
    var imageCacheVersions: [MediaKey: String] = [:]

    @ObservationIgnored private var currentMacID: String?

    // Legacy viewer angles are cleared after the file is rotated.
    private static let legacyImageRotationsKey = "com.cineinsight.ios.imageRotations.v1"
    var imageRotations: [MediaKey: Int] = [:]

    // Rolling history of recently seen Short Feed item keys per Mac so reopening never repeats the same items
    private static let legacyShortFeedSeenKey = "com.cineinsight.ios.shortFeedSeen.v1"
    nonisolated static let maxShortFeedSeenKeys = 120
    var recentShortFeedKeysByMac: [String: [String]] = [:]

    var recentShortFeedKeys: [String] {
        shortFeedSeenKeys(for: nil)
    }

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
        SubtitlePreferenceStore.shared.clearSelections(forMacID: macID)
    }

    init(macID: String? = nil, mode: ViewMode = .single, allMacIDs: [String] = []) {
        loadPersistedState(currentMacID: macID, mode: mode, allMacIDs: allMacIDs)
    }

    func setCurrentMacID(_ macID: String?) {
        currentMacID = macID
        if let macID, !macID.isEmpty, recentShortFeedKeysByMac[macID] == nil {
            loadShortFeedSeen(forMacID: macID)
        }
    }

    func resetForMacSwitch(macID: String?) {
        clearTransientNavigationAndState()
        loadPersistedState(currentMacID: macID, mode: .single, allMacIDs: macID.map { [$0] } ?? [])
        libraryRefreshToken += 1
    }

    func resetForModeSwitch(macID: String?, mode: ViewMode, allMacIDs: [String]) {
        clearTransientNavigationAndState()
        loadPersistedState(currentMacID: macID, mode: mode, allMacIDs: allMacIDs)
        libraryRefreshToken += 1
    }

    func loadImageRotations(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        let defaults = UserDefaults.standard
        guard let raw = defaults.dictionary(forKey: Self.imageRotationsKey(for: macID)) else { return }
        for (k, v) in raw {
            if let id = Int(k), let deg = v as? Int {
                let normalized = ((deg % 360) + 360) % 360
                if normalized != 0 {
                    imageRotations[MediaKey(macID: macID, id: id)] = normalized
                }
            }
        }
    }

    func clearInMemoryState(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        deletedVideoIDs = deletedVideoIDs.filter { $0.macID != macID }
        deletedImageIDs = deletedImageIDs.filter { $0.macID != macID }
        imageCacheVersions = imageCacheVersions.filter { $0.key.macID != macID }
        imageRotations = imageRotations.filter { $0.key.macID != macID }
        recentShortFeedKeysByMac.removeValue(forKey: macID)
        libraryRefreshToken += 1
    }

    private func clearTransientNavigationAndState() {
        homePath = NavigationPath()
        libraryPath = NavigationPath()
        explorePath = NavigationPath()
        listsPath = NavigationPath()
        consolePath = NavigationPath()

        deletedVideoIDs.removeAll()
        deletedImageIDs.removeAll()
        imageCacheVersions.removeAll()

        pendingLibraryTagID = nil
        pendingLibraryTagMacID = nil
        pendingLibrarySmartView = nil
        pendingLibrarySegment = nil

        activePlayer = nil
        showPairingSheet = false
        showSearchSheet = false
        showMacSwitcherSheet = false
    }

    private func loadPersistedState(currentMacID macID: String?, mode: ViewMode, allMacIDs: [String]) {
        self.currentMacID = macID
        self.imageRotations = [:]
        self.recentShortFeedKeysByMac = [:]

        switch mode {
        case .single:
            if let macID, !macID.isEmpty {
                loadImageRotations(forMacID: macID)
                loadShortFeedSeen(forMacID: macID)
            }
        case .merged:
            for id in allMacIDs where !id.isEmpty {
                loadImageRotations(forMacID: id)
                loadShortFeedSeen(forMacID: id)
            }
        }
    }

    func loadShortFeedSeen(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        if let savedSeen = UserDefaults.standard.stringArray(forKey: Self.shortFeedSeenKey(for: macID)) {
            recentShortFeedKeysByMac[macID] = Array(savedSeen.suffix(Self.maxShortFeedSeenKeys))
        } else {
            recentShortFeedKeysByMac[macID] = []
        }
    }

    func shortFeedSeenKeys(for macID: String? = nil) -> [String] {
        let targetMacID = resolveMacID(macID)
        if let cached = recentShortFeedKeysByMac[targetMacID] {
            return cached
        }
        guard !targetMacID.isEmpty,
              let savedSeen = UserDefaults.standard.stringArray(forKey: Self.shortFeedSeenKey(for: targetMacID))
        else {
            return []
        }
        return Array(savedSeen.suffix(Self.maxShortFeedSeenKeys))
    }

    private func resolveMacID(_ macID: String?) -> String {
        if let macID, !macID.isEmpty {
            return macID
        }
        return currentMacID ?? ""
    }

    func mediaKey(_ id: Int, macID: String? = nil) -> MediaKey {
        MediaKey(macID: resolveMacID(macID), id: id)
    }

    func isVideoDeleted(_ id: Int, macID: String? = nil) -> Bool {
        deletedVideoIDs.contains(mediaKey(id, macID: macID))
    }

    func isImageDeleted(_ id: Int, macID: String? = nil) -> Bool {
        deletedImageIDs.contains(mediaKey(id, macID: macID))
    }

    static func appendShortFeedSeen(
        _ itemKey: String,
        to existing: [String],
        maxCount: Int = maxShortFeedSeenKeys
    ) -> [String] {
        let trimmed = itemKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxCount > 0 else { return existing }
        if existing.last == trimmed { return existing }
        var updated = existing
        updated.removeAll { $0 == trimmed }
        updated.append(trimmed)
        if updated.count > maxCount {
            updated.removeFirst(updated.count - maxCount)
        }
        return updated
    }

    func recordShortFeedSeen(_ itemKey: String, macID: String? = nil) {
        let trimmed = itemKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetMacID = resolveMacID(macID)
        let current = shortFeedSeenKeys(for: targetMacID)
        let updated = Self.appendShortFeedSeen(trimmed, to: current)
        guard updated != current else { return }
        recentShortFeedKeysByMac[targetMacID] = updated
        if !targetMacID.isEmpty {
            UserDefaults.standard.set(updated, forKey: Self.shortFeedSeenKey(for: targetMacID))
        }
    }

    func imageRotation(for imageID: Int, macID: String? = nil) -> Int {
        imageRotations[mediaKey(imageID, macID: macID)] ?? 0
    }

    func bumpImageVersion(for imageID: Int, version: String?, macID: String? = nil) {
        let targetMacID = resolveMacID(macID)
        let key = MediaKey(macID: targetMacID, id: imageID)
        if let version, !version.isEmpty {
            imageCacheVersions[key] = version
        } else {
            imageCacheVersions[key] = String(Date().timeIntervalSince1970)
        }
        if imageRotations.removeValue(forKey: key) != nil, !targetMacID.isEmpty {
            let perMac = imageRotations.filter { $0.key.macID == targetMacID }
            let encoded = Dictionary(uniqueKeysWithValues: perMac.map { (String($0.key.id), $0.value) })
            UserDefaults.standard.set(encoded, forKey: Self.imageRotationsKey(for: targetMacID))
        }
        libraryRefreshToken += 1
    }

    func versionedImagePath(_ basePath: String, imageID: Int, macID: String? = nil) -> String {
        guard let version = imageCacheVersions[mediaKey(imageID, macID: macID)], !version.isEmpty else {
            return basePath
        }
        let separator = basePath.contains("?") ? "&" : "?"
        return "\(basePath)\(separator)v=\(version)"
    }

    func markVideoDeleted(_ id: Int, macID: String? = nil) {
        deletedVideoIDs.insert(mediaKey(id, macID: macID))
        libraryRefreshToken += 1
    }

    func markImageDeleted(_ id: Int, macID: String? = nil) {
        deletedImageIDs.insert(mediaKey(id, macID: macID))
        libraryRefreshToken += 1
    }

    func markRestored(kind: String, ids: [Int], macID: String? = nil) {
        let targetMacID = resolveMacID(macID)
        let keys = ids.map { MediaKey(macID: targetMacID, id: $0) }
        if kind == "image" {
            deletedImageIDs.subtract(keys)
        } else {
            deletedVideoIDs.subtract(keys)
        }
        libraryRefreshToken += 1
    }

    func openVideo(_ videoID: Int, macID: String? = nil) {
        push(.videoDetail(mediaKey(videoID, macID: macID)))
    }

    func openPerson(_ personID: Int, macID: String? = nil) {
        push(.personDetail(mediaKey(personID, macID: macID)))
    }

    func openCollection(_ collectionID: Int, macID: String? = nil) {
        push(.collectionDetail(mediaKey(collectionID, macID: macID)))
    }

    func openMergedPerson(_ entity: MergedEntity) {
        push(.mergedPersonDetail(entity))
    }

    func openMergedCollection(_ entity: MergedEntity) {
        push(.mergedCollectionDetail(entity))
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

    func openLibraryFiltered(tagID: Int? = nil, tagMacID: String? = nil, smartView: String? = nil, segment: Int? = 0) {
        pendingLibraryTagID = tagID
        pendingLibraryTagMacID = tagMacID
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
        queueVideoIDs: [Int] = [],
        macID: String? = nil
    ) {
        activePlayer = PlayerLaunchRequest(
            macID: resolveMacID(macID),
            videoID: id,
            title: title,
            sourceVersion: sourceVersion,
            startPosition: startPosition,
            duration: duration,
            queueVideoIDs: queueVideoIDs
        )
    }

    func playVideo(_ card: VideoCard, startPosition: Double? = nil, queueVideoIDs: [Int] = [], macID: String? = nil) {
        let pos = startPosition ?? (card.isWatched ? 0 : card.position)
        playVideo(
            id: card.id,
            title: card.effectiveTitle,
            sourceVersion: card.sourceVersion,
            startPosition: pos,
            duration: card.duration,
            queueVideoIDs: queueVideoIDs,
            macID: macID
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
