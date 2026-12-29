import Foundation

// MARK: - Resilient Decoding Helpers

extension KeyedDecodingContainer {
    func decodeString(_ key: Key, default defaultValue: String = "") -> String {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) {
            return String(intValue)
        }
        if let doubleValue = try? decodeIfPresent(Double.self, forKey: key) {
            return String(doubleValue)
        }
        return defaultValue
    }

    func decodeOptionalString(_ key: Key) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        return nil
    }

    func decodeInt(_ key: Key, default defaultValue: Int = 0) -> Int {
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return value
        }
        if let doubleValue = try? decodeIfPresent(Double.self, forKey: key) {
            return Int(doubleValue)
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int(strValue) {
            return parsed
        }
        return defaultValue
    }

    func decodeOptionalInt(_ key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return value
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int(strValue) {
            return parsed
        }
        return nil
    }

    func decodeInt64(_ key: Key, default defaultValue: Int64 = 0) -> Int64 {
        if let value = try? decodeIfPresent(Int64.self, forKey: key) {
            return value
        }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) {
            return Int64(intValue)
        }
        if let doubleValue = try? decodeIfPresent(Double.self, forKey: key) {
            return Int64(doubleValue)
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int64(strValue) {
            return parsed
        }
        return defaultValue
    }

    func decodeOptionalInt64(_ key: Key) -> Int64? {
        if let value = try? decodeIfPresent(Int64.self, forKey: key) {
            return value
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int64(strValue) {
            return parsed
        }
        return nil
    }

    func decodeUInt64(_ key: Key, default defaultValue: UInt64 = 0) -> UInt64 {
        if let value = try? decodeIfPresent(UInt64.self, forKey: key) {
            return value
        }
        if let intValue = try? decodeIfPresent(Int64.self, forKey: key), intValue >= 0 {
            return UInt64(intValue)
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = UInt64(strValue) {
            return parsed
        }
        return defaultValue
    }

    func decodeDouble(_ key: Key, default defaultValue: Double = 0) -> Double {
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return value.isFinite ? value : defaultValue
        }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) {
            return Double(intValue)
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Double(strValue), parsed.isFinite {
            return parsed
        }
        return defaultValue
    }

    func decodeOptionalDouble(_ key: Key) -> Double? {
        if let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite {
            return value
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Double(strValue), parsed.isFinite {
            return parsed
        }
        return nil
    }

    func decodeBool(_ key: Key, default defaultValue: Bool = false) -> Bool {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) {
            return value
        }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) {
            return intValue != 0
        }
        if let strValue = try? decodeIfPresent(String.self, forKey: key) {
            switch strValue.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: break
            }
        }
        return defaultValue
    }

    func decodeArray<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T] {
        (try? decodeIfPresent([T].self, forKey: key)) ?? []
    }

    func decodeRawJSONString(_ key: Key) -> String? {
        if let str = try? decodeIfPresent(String.self, forKey: key) {
            return str.isEmpty ? nil : str
        }
        if let raw = try? decodeIfPresent(JSONValue.self, forKey: key) {
            if case .null = raw { return nil }
            if let data = try? JSONEncoder().encode(raw),
               let encoded = String(data: data, encoding: .utf8),
               !encoded.isEmpty {
                return encoded
            }
        }
        return nil
    }
}

/// Type-safe Sendable JSON value used to round-trip opaque server cursor objects through String properties.
enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() {
            self = .null
        } else if let b = try? single.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? single.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? single.decode(Double.self) {
            self = .double(d)
        } else if let s = try? single.decode(String.self) {
            self = .string(s)
        } else if let arr = try? single.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? single.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .string(let s): try single.encode(s)
        case .int(let i): try single.encode(i)
        case .double(let d): try single.encode(d)
        case .bool(let b): try single.encode(b)
        case .object(let o): try single.encode(o)
        case .array(let a): try single.encode(a)
        case .null: try single.encodeNil()
        }
    }

    static func parse(jsonString: String?) -> JSONValue? {
        guard let jsonString, !jsonString.isEmpty,
              let data = jsonString.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return nil }
        if case .null = value { return nil }
        return value
    }
}

// MARK: - Formatting Utilities

public enum MediaFormatting {
    public static func durationString(seconds: Double) -> String {
        guard seconds.isFinite && seconds > 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    public static func fileSizeString(bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let kb: Double = 1024
        let mb = kb * 1024
        let gb = mb * 1024
        let tb = gb * 1024
        let value = Double(bytes)
        if value >= tb {
            return String(format: "%.2f TB", value / tb)
        } else if value >= gb {
            return String(format: "%.2f GB", value / gb)
        } else if value >= mb {
            return String(format: "%.1f MB", value / mb)
        } else if value >= kb {
            return String(format: "%.0f KB", value / kb)
        }
        return "\(bytes) B"
    }

    public static func resolutionBadge(width: Int, height: Int) -> String {
        let maxDim = max(width, height)
        let minDim = min(width, height)
        guard maxDim > 0 && minDim > 0 else { return "" }
        if minDim >= 4320 || maxDim >= 7680 { return "8K" }
        if minDim >= 2160 || maxDim >= 3840 { return "4K" }
        if minDim >= 1440 || maxDim >= 2560 { return "2K" }
        if minDim >= 1080 || maxDim >= 1920 { return "1080p" }
        if minDim >= 720 || maxDim >= 1280 { return "720p" }
        if minDim >= 480 || maxDim >= 854 { return "480p" }
        return "SD"
    }

    public static func ratingString(_ rating: Double) -> String {
        guard rating.isFinite && rating > 0 else { return "" }
        return String(format: "%.1f", rating)
    }

    public static func speedString(bytesPerSecond: Int64) -> String {
        guard bytesPerSecond > 0 else { return "0 B/s" }
        return "\(fileSizeString(bytes: bytesPerSecond))/s"
    }
}

// MARK: - Server & Auth Models

public struct ServerCapabilities: Codable, Hashable, Sendable {
    public var semanticSearch: Bool
    public var sceneSearch: Bool
    public var btEnabled: Bool
    public var enhancementAvailable: Bool
    public var remotePlayback: Bool
    public var photoMap: Bool
    public var subtitles: Bool
    public var pinEnabled: Bool
    public var version: String

    public static let `default` = ServerCapabilities()

    public init(
        semanticSearch: Bool = false,
        sceneSearch: Bool = false,
        btEnabled: Bool = false,
        enhancementAvailable: Bool = false,
        remotePlayback: Bool = true,
        photoMap: Bool = true,
        subtitles: Bool = true,
        pinEnabled: Bool = false,
        version: String = ""
    ) {
        self.semanticSearch = semanticSearch
        self.sceneSearch = sceneSearch
        self.btEnabled = btEnabled
        self.enhancementAvailable = enhancementAvailable
        self.remotePlayback = remotePlayback
        self.photoMap = photoMap
        self.subtitles = subtitles
        self.pinEnabled = pinEnabled
        self.version = version
    }

    enum CodingKeys: String, CodingKey {
        case semanticSearch = "semantic_search"
        case sceneSearch = "scene_search"
        case btEnabled = "bt_enabled"
        case enhancementAvailable = "enhancement_available"
        case remotePlayback = "remote_playback"
        case photoMap = "photo_map"
        case subtitles
        case pinEnabled = "pin_enabled"
        case version
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        semanticSearch = c.decodeBool(.semanticSearch)
        sceneSearch = c.decodeBool(.sceneSearch)
        btEnabled = c.decodeBool(.btEnabled)
        enhancementAvailable = c.decodeBool(.enhancementAvailable)
        remotePlayback = c.decodeBool(.remotePlayback, default: true)
        photoMap = c.decodeBool(.photoMap, default: true)
        subtitles = c.decodeBool(.subtitles, default: true)
        pinEnabled = c.decodeBool(.pinEnabled)
        version = c.decodeString(.version)
    }
}

public struct PingResponse: Codable, Hashable, Sendable {
    public var ok: Bool
    public var serverName: String
    public var port: Int
    public var localHost: String
    public var version: String
    public var pinRequired: Bool
    public var pinAuthenticated: Bool
    public var lanHosts: [String]
    public var tailnetHosts: [String]
    public var capabilities: ServerCapabilities
    public var serverTime: String

    public init(
        ok: Bool = true,
        serverName: String = "",
        port: Int = 0,
        localHost: String = "",
        version: String = "",
        pinRequired: Bool = false,
        pinAuthenticated: Bool = true,
        lanHosts: [String] = [],
        tailnetHosts: [String] = [],
        capabilities: ServerCapabilities = .default,
        serverTime: String = ""
    ) {
        self.ok = ok
        self.serverName = serverName
        self.port = port
        self.localHost = localHost
        self.version = version
        self.pinRequired = pinRequired
        self.pinAuthenticated = pinAuthenticated
        self.lanHosts = lanHosts
        self.tailnetHosts = tailnetHosts
        self.capabilities = capabilities
        self.serverTime = serverTime
    }

    enum CodingKeys: String, CodingKey {
        case ok
        case serverName = "server_name"
        case port
        case localHost = "local_host"
        case version
        case pinRequired = "pin_required"
        case pinAuthenticated = "pin_authenticated"
        case lanHosts = "lan_hosts"
        case tailnetHosts = "tailnet_hosts"
        case capabilities
        case serverTime = "server_time"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
        serverName = c.decodeString(.serverName)
        port = c.decodeInt(.port)
        localHost = c.decodeString(.localHost)
        version = c.decodeString(.version)
        pinRequired = c.decodeBool(.pinRequired)
        pinAuthenticated = c.decodeBool(.pinAuthenticated, default: !pinRequired)
        lanHosts = c.decodeArray(String.self, forKey: .lanHosts)
        tailnetHosts = c.decodeArray(String.self, forKey: .tailnetHosts)
        capabilities = (try? c.decodeIfPresent(ServerCapabilities.self, forKey: .capabilities)) ?? .default
        serverTime = c.decodeString(.serverTime)
    }
}

public struct AuthStatusResponse: Codable, Hashable, Sendable {
    public var pinRequired: Bool
    public var authenticated: Bool
    public var loginLocked: Bool
    public var lockedUntil: String
    public var serverName: String
    public var capabilities: ServerCapabilities

    public init(
        pinRequired: Bool = false,
        authenticated: Bool = true,
        loginLocked: Bool = false,
        lockedUntil: String = "",
        serverName: String = "",
        capabilities: ServerCapabilities = .default
    ) {
        self.pinRequired = pinRequired
        self.authenticated = authenticated
        self.loginLocked = loginLocked
        self.lockedUntil = lockedUntil
        self.serverName = serverName
        self.capabilities = capabilities
    }

    enum CodingKeys: String, CodingKey {
        case pinRequired = "pin_required"
        case authenticated
        case loginLocked = "login_locked"
        case lockedUntil = "locked_until"
        case serverName = "server_name"
        case capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pinRequired = c.decodeBool(.pinRequired)
        authenticated = c.decodeBool(.authenticated, default: !pinRequired)
        loginLocked = c.decodeBool(.loginLocked)
        lockedUntil = c.decodeString(.lockedUntil)
        serverName = c.decodeString(.serverName)
        capabilities = (try? c.decodeIfPresent(ServerCapabilities.self, forKey: .capabilities)) ?? .default
    }
}

public struct AuthResponse: Codable, Hashable, Sendable {
    public var ok: Bool
    public var sessionToken: String
    public var expiresAt: String?
    public var capabilities: ServerCapabilities?

    public init(ok: Bool = true, sessionToken: String = "", expiresAt: String? = nil, capabilities: ServerCapabilities? = nil) {
        self.ok = ok
        self.sessionToken = sessionToken
        self.expiresAt = expiresAt
        self.capabilities = capabilities
    }

    enum CodingKeys: String, CodingKey {
        case ok
        case authenticated
        case sessionToken = "session_token"
        case token
        case expiresAt = "expires_at"
        case capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let authFlag = c.decodeBool(.authenticated, default: true)
        ok = c.decodeBool(.ok, default: authFlag)
        let primary = c.decodeString(.sessionToken)
        sessionToken = primary.isEmpty ? c.decodeString(.token) : primary
        expiresAt = c.decodeOptionalString(.expiresAt)
        capabilities = try? c.decodeIfPresent(ServerCapabilities.self, forKey: .capabilities)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ok, forKey: .ok)
        try c.encode(sessionToken, forKey: .sessionToken)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encodeIfPresent(capabilities, forKey: .capabilities)
    }
}

// MARK: - Home Models

public struct LibraryStats: Codable, Hashable, Sendable {
    public var videoCount: Int
    public var imageCount: Int
    public var tagCount: Int
    public var personCount: Int
    public var collectionCount: Int
    public var watchedCount: Int
    public var totalSizeBytes: Int64
    public var totalDurationSeconds: Double

    public init(
        videoCount: Int = 0,
        imageCount: Int = 0,
        tagCount: Int = 0,
        personCount: Int = 0,
        collectionCount: Int = 0,
        watchedCount: Int = 0,
        totalSizeBytes: Int64 = 0,
        totalDurationSeconds: Double = 0
    ) {
        self.videoCount = videoCount
        self.imageCount = imageCount
        self.tagCount = tagCount
        self.personCount = personCount
        self.collectionCount = collectionCount
        self.watchedCount = watchedCount
        self.totalSizeBytes = totalSizeBytes
        self.totalDurationSeconds = totalDurationSeconds
    }

    enum CodingKeys: String, CodingKey {
        case videoCount = "video_count"
        case imageCount = "image_count"
        case tagCount = "tag_count"
        case personCount = "person_count"
        case collectionCount = "collection_count"
        case watchedCount = "watched_count"
        case totalSizeBytes = "total_size_bytes"
        case totalDurationSeconds = "total_duration_seconds"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoCount = c.decodeInt(.videoCount)
        imageCount = c.decodeInt(.imageCount)
        tagCount = c.decodeInt(.tagCount)
        personCount = c.decodeInt(.personCount)
        collectionCount = c.decodeInt(.collectionCount)
        watchedCount = c.decodeInt(.watchedCount)
        totalSizeBytes = c.decodeInt64(.totalSizeBytes)
        totalDurationSeconds = c.decodeDouble(.totalDurationSeconds)
    }
}

public struct HomeSection: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var key: String
    public var title: String
    public var subtitle: String
    public var kind: String
    public var items: [VideoCard]
    public var more: Bool

    public init(
        id: String = "",
        key: String = "",
        title: String = "",
        subtitle: String = "",
        kind: String = "video",
        items: [VideoCard] = [],
        more: Bool = false
    ) {
        self.id = id.isEmpty ? (key.isEmpty ? title : key) : id
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.items = items
        self.more = more
    }

    enum CodingKeys: String, CodingKey {
        case id
        case key
        case title
        case subtitle
        case kind
        case items
        case more
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedKey = c.decodeString(.key)
        let decodedTitle = c.decodeString(.title)
        let decodedID = c.decodeString(.id)
        key = decodedKey
        title = decodedTitle
        id = decodedID.isEmpty ? (decodedKey.isEmpty ? decodedTitle : decodedKey) : decodedID
        subtitle = c.decodeString(.subtitle)
        kind = c.decodeString(.kind, default: "video")
        items = c.decodeArray(VideoCard.self, forKey: .items)
        more = c.decodeBool(.more)
    }
}

private struct TonightItemWrapper: Decodable {
    let video: VideoCard
    let reasons: [String]

    enum CodingKeys: String, CodingKey {
        case video
        case reasons
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var card = try c.decode(VideoCard.self, forKey: .video)
        let reasons = c.decodeArray(String.self, forKey: .reasons)
        if card.detail.isEmpty && !reasons.isEmpty {
            card.detail = reasons.joined(separator: " · ")
        }
        self.video = card
        self.reasons = reasons
    }
}

private struct WatchlistInLibraryWrapper: Decodable {
    let entryID: Int
    let entryTitle: String
    let year: Int
    let videoID: Int
    let videoTitle: String

    enum CodingKeys: String, CodingKey {
        case entryID = "entry_id"
        case entryTitle = "entry_title"
        case year
        case videoID = "video_id"
        case videoTitle = "video_title"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        entryID = c.decodeInt(.entryID)
        entryTitle = c.decodeString(.entryTitle)
        year = c.decodeInt(.year)
        videoID = c.decodeInt(.videoID)
        videoTitle = c.decodeString(.videoTitle)
    }

    func toVideoCard() -> VideoCard {
        let resolvedTitle = videoTitle.isEmpty ? entryTitle : videoTitle
        return VideoCard(id: videoID, title: resolvedTitle, displayTitle: resolvedTitle, year: year)
    }
}

public struct HomeResponse: Codable, Hashable, Sendable {
    public var continueWatching: [VideoCard]
    public var tonightPicks: [VideoCard]
    public var recentlyAdded: [VideoCard]
    public var favorites: [VideoCard]
    public var collectionProgress: [CollectionProgressItem]
    public var watchlistReady: [VideoCard]
    public var anniversaryCount: Int
    public var sections: [HomeSection]
    public var stats: LibraryStats?
    public var activeTaskCount: Int

    public init(
        continueWatching: [VideoCard] = [],
        tonightPicks: [VideoCard] = [],
        recentlyAdded: [VideoCard] = [],
        favorites: [VideoCard] = [],
        collectionProgress: [CollectionProgressItem] = [],
        watchlistReady: [VideoCard] = [],
        anniversaryCount: Int = 0,
        sections: [HomeSection] = [],
        stats: LibraryStats? = nil,
        activeTaskCount: Int = 0
    ) {
        self.continueWatching = continueWatching
        self.tonightPicks = tonightPicks
        self.recentlyAdded = recentlyAdded
        self.favorites = favorites
        self.collectionProgress = collectionProgress
        self.watchlistReady = watchlistReady
        self.anniversaryCount = anniversaryCount
        self.sections = sections
        self.stats = stats
        self.activeTaskCount = activeTaskCount
    }

    enum CodingKeys: String, CodingKey {
        case continueWatching = "continue_watching"
        case tonightPicks = "tonight_picks"
        case tonight
        case recentlyAdded = "recently_added"
        case favorites
        case collectionProgress = "collection_progress"
        case catchUp = "catch_up"
        case watchlistReady = "watchlist_ready"
        case watchlistInLibrary = "watchlist_in_library"
        case anniversaryCount = "anniversary_count"
        case anniversaries
        case sections
        case stats
        case activeTaskCount = "active_task_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        continueWatching = c.decodeArray(VideoCard.self, forKey: .continueWatching)

        let directTonight = c.decodeArray(VideoCard.self, forKey: .tonightPicks)
        if !directTonight.isEmpty {
            tonightPicks = directTonight
        } else {
            let wrapped = c.decodeArray(TonightItemWrapper.self, forKey: .tonight)
            tonightPicks = wrapped.isEmpty ? c.decodeArray(VideoCard.self, forKey: .tonight) : wrapped.map(\.video)
        }

        recentlyAdded = c.decodeArray(VideoCard.self, forKey: .recentlyAdded)
        favorites = c.decodeArray(VideoCard.self, forKey: .favorites)

        let directProgress = c.decodeArray(CollectionProgressItem.self, forKey: .collectionProgress)
        collectionProgress = directProgress.isEmpty ? c.decodeArray(CollectionProgressItem.self, forKey: .catchUp) : directProgress

        let directWatchlist = c.decodeArray(VideoCard.self, forKey: .watchlistReady)
        if !directWatchlist.isEmpty {
            watchlistReady = directWatchlist
        } else {
            let inLib = c.decodeArray(WatchlistInLibraryWrapper.self, forKey: .watchlistInLibrary)
            watchlistReady = inLib.filter { $0.videoID > 0 }.map { $0.toVideoCard() }
        }

        let explicitAnnivCount = c.decodeInt(.anniversaryCount)
        if explicitAnnivCount > 0 {
            anniversaryCount = explicitAnnivCount
        } else {
            anniversaryCount = c.decodeArray(ImageCard.self, forKey: .anniversaries).count
        }

        sections = c.decodeArray(HomeSection.self, forKey: .sections)
        stats = try? c.decodeIfPresent(LibraryStats.self, forKey: .stats)
        activeTaskCount = c.decodeInt(.activeTaskCount)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(continueWatching, forKey: .continueWatching)
        try c.encode(tonightPicks, forKey: .tonightPicks)
        try c.encode(recentlyAdded, forKey: .recentlyAdded)
        try c.encode(favorites, forKey: .favorites)
        try c.encode(collectionProgress, forKey: .collectionProgress)
        try c.encode(watchlistReady, forKey: .watchlistReady)
        try c.encode(anniversaryCount, forKey: .anniversaryCount)
        try c.encode(sections, forKey: .sections)
        try c.encodeIfPresent(stats, forKey: .stats)
        try c.encode(activeTaskCount, forKey: .activeTaskCount)
    }
}

public struct TonightRefreshResponse: Codable, Hashable, Sendable {
    public var items: [VideoCard]
    public var exhausted: Bool

    public init(items: [VideoCard] = [], exhausted: Bool = false) {
        self.items = items
        self.exhausted = exhausted
    }

    enum CodingKeys: String, CodingKey {
        case items
        case exhausted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let wrapped = c.decodeArray(TonightItemWrapper.self, forKey: .items)
        if !wrapped.isEmpty {
            items = wrapped.map(\.video)
        } else {
            items = c.decodeArray(VideoCard.self, forKey: .items)
        }
        exhausted = c.decodeBool(.exhausted)
    }
}

// MARK: - Tags, People, Collections

public struct MediaTag: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var color: String
    public var category: String
    public var automatic: Bool
    public var videoCount: Int
    public var imageCount: Int

    public init(
        id: Int,
        name: String,
        color: String = "#C5A059",
        category: String = "",
        automatic: Bool = false,
        videoCount: Int = 0,
        imageCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.category = category
        self.automatic = automatic
        self.videoCount = videoCount
        self.imageCount = imageCount
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case color
        case category
        case automatic
        case isAuto = "is_auto"
        case videoCount = "video_count"
        case imageCount = "image_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        color = c.decodeString(.color, default: "#C5A059")
        category = c.decodeString(.category)
        automatic = c.decodeBool(.automatic) || c.decodeBool(.isAuto)
        videoCount = c.decodeInt(.videoCount)
        imageCount = c.decodeInt(.imageCount)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(color, forKey: .color)
        try c.encode(category, forKey: .category)
        try c.encode(automatic, forKey: .automatic)
        try c.encode(videoCount, forKey: .videoCount)
        try c.encode(imageCount, forKey: .imageCount)
    }
}

private struct NestedPersonEntity: Decodable {
    let id: Int
    let displayName: String
    let originalName: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case originalName = "original_name"
        case name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        displayName = c.decodeString(.displayName)
        originalName = c.decodeString(.originalName)
        name = c.decodeString(.name)
    }
}

private struct NestedCollectionEntity: Decodable {
    let id: Int
    let name: String
    let description: String
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case description
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        description = c.decodeString(.description)
        updatedAt = c.decodeString(.updatedAt)
    }
}

public struct NamedRef: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var subtitle: String
    public var avatarPath: String

    public init(id: Int, name: String, subtitle: String = "", avatarPath: String = "") {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.avatarPath = avatarPath
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case displayName = "display_name"
        case subtitle
        case avatarPath = "avatar_path"
        case person
        case collection
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let p = try? c.decodeIfPresent(NestedPersonEntity.self, forKey: .person) {
            id = p.id
            name = !p.displayName.isEmpty ? p.displayName : p.name
            subtitle = p.originalName
            let rawAvatar = c.decodeString(.avatarPath)
            avatarPath = rawAvatar.hasPrefix("/api/ios/v1/") ? rawAvatar : ""
            return
        }
        if let col = try? c.decodeIfPresent(NestedCollectionEntity.self, forKey: .collection) {
            id = col.id
            name = col.name
            subtitle = col.description
            avatarPath = ""
            return
        }
        id = c.decodeInt(.id)
        let primaryName = c.decodeString(.name)
        name = primaryName.isEmpty ? c.decodeString(.displayName) : primaryName
        subtitle = c.decodeString(.subtitle)
        let rawAvatar = c.decodeString(.avatarPath)
        avatarPath = rawAvatar.hasPrefix("/api/ios/v1/") ? rawAvatar : ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(subtitle, forKey: .subtitle)
        try c.encode(avatarPath, forKey: .avatarPath)
    }
}

public struct PersonItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var alias: String
    public var bio: String
    public var videoCount: Int
    public var imageCount: Int
    public var avatarPath: String
    public var coverVideoID: Int?

    public init(
        id: Int,
        name: String,
        alias: String = "",
        bio: String = "",
        videoCount: Int = 0,
        imageCount: Int = 0,
        avatarPath: String = "",
        coverVideoID: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.alias = alias
        self.bio = bio
        self.videoCount = videoCount
        self.imageCount = imageCount
        self.avatarPath = avatarPath
        self.coverVideoID = coverVideoID
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case displayName = "display_name"
        case originalName = "original_name"
        case alias
        case bio
        case videoCount = "video_count"
        case activeVideoCount = "active_video_count"
        case imageCount = "image_count"
        case activeImageCount = "active_image_count"
        case avatarPath = "avatar_path"
        case coverVideoID = "cover_video_id"
        case person
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? c.decodeIfPresent(NestedPersonEntity.self, forKey: .person) {
            id = nested.id
            name = !nested.displayName.isEmpty ? nested.displayName : nested.name
            alias = nested.originalName
        } else {
            id = c.decodeInt(.id)
            let primary = c.decodeString(.name)
            name = primary.isEmpty ? c.decodeString(.displayName) : primary
            let rawAlias = c.decodeString(.alias)
            alias = rawAlias.isEmpty ? c.decodeString(.originalName) : rawAlias
        }
        bio = c.decodeString(.bio)
        let vc = c.decodeInt(.videoCount)
        videoCount = vc > 0 ? vc : c.decodeInt(.activeVideoCount)
        let ic = c.decodeInt(.imageCount)
        imageCount = ic > 0 ? ic : c.decodeInt(.activeImageCount)
        let rawAvatar = c.decodeString(.avatarPath)
        avatarPath = rawAvatar.hasPrefix("/api/ios/v1/") ? rawAvatar : ""
        coverVideoID = c.decodeOptionalInt(.coverVideoID)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(alias, forKey: .alias)
        try c.encode(bio, forKey: .bio)
        try c.encode(videoCount, forKey: .videoCount)
        try c.encode(imageCount, forKey: .imageCount)
        try c.encode(avatarPath, forKey: .avatarPath)
        try c.encodeIfPresent(coverVideoID, forKey: .coverVideoID)
    }
}

public struct PersonDetailResponse: Codable, Hashable, Sendable {
    public var person: PersonItem
    public var videos: [VideoCard]
    public var images: [ImageCard]
    public var tags: [MediaTag]

    public init(person: PersonItem, videos: [VideoCard] = [], images: [ImageCard] = [], tags: [MediaTag] = []) {
        self.person = person
        self.videos = videos
        self.images = images
        self.tags = tags
    }

    enum CodingKeys: String, CodingKey {
        case person
        case videos
        case images
        case tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = (try? c.decode(PersonItem.self, forKey: .person)) ?? PersonItem(id: 0, name: "")
        videos = c.decodeArray(VideoCard.self, forKey: .videos)
        images = c.decodeArray(ImageCard.self, forKey: .images)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
    }
}

public struct CollectionItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var description: String
    public var videoCount: Int
    public var watchedCount: Int
    public var coverVideoID: Int?
    public var coverThumbPath: String
    public var updatedAt: String

    public init(
        id: Int,
        name: String,
        description: String = "",
        videoCount: Int = 0,
        watchedCount: Int = 0,
        coverVideoID: Int? = nil,
        coverThumbPath: String = "",
        updatedAt: String = ""
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.videoCount = videoCount
        self.watchedCount = watchedCount
        self.coverVideoID = coverVideoID
        self.coverThumbPath = coverThumbPath
        self.updatedAt = updatedAt
    }

    public var progressRatio: Double {
        guard videoCount > 0 else { return 0 }
        return min(1, max(0, Double(watchedCount) / Double(videoCount)))
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case description
        case videoCount = "video_count"
        case activeVideoCount = "active_video_count"
        case watchedCount = "watched_count"
        case coverVideoID = "cover_video_id"
        case coverThumbPath = "cover_thumb_path"
        case updatedAt = "updated_at"
        case collection
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? c.decodeIfPresent(NestedCollectionEntity.self, forKey: .collection) {
            id = nested.id
            name = nested.name
            description = nested.description
            updatedAt = nested.updatedAt
        } else {
            id = c.decodeInt(.id)
            name = c.decodeString(.name)
            description = c.decodeString(.description)
            updatedAt = c.decodeString(.updatedAt)
        }
        let vc = c.decodeInt(.videoCount)
        videoCount = vc > 0 ? vc : c.decodeInt(.activeVideoCount)
        watchedCount = c.decodeInt(.watchedCount)
        coverVideoID = c.decodeOptionalInt(.coverVideoID)
        let rawCover = c.decodeString(.coverThumbPath)
        coverThumbPath = rawCover.hasPrefix("/api/ios/v1/") ? rawCover : ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encode(videoCount, forKey: .videoCount)
        try c.encode(watchedCount, forKey: .watchedCount)
        try c.encodeIfPresent(coverVideoID, forKey: .coverVideoID)
        try c.encode(coverThumbPath, forKey: .coverThumbPath)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

private struct CollectionProgressNextDTO: Decodable {
    let videoID: Int
    let title: String
    let watchPositionSeconds: Double
    let duration: Double

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case title
        case watchPositionSeconds = "watch_position_seconds"
        case duration
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        title = c.decodeString(.title)
        watchPositionSeconds = c.decodeDouble(.watchPositionSeconds)
        duration = c.decodeDouble(.duration)
    }
}

public struct CollectionProgressItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var collectionID: Int
    public var collectionName: String
    public var watchedCount: Int
    public var totalCount: Int
    public var nextVideo: VideoCard?

    public init(
        id: Int = 0,
        collectionID: Int,
        collectionName: String,
        watchedCount: Int = 0,
        totalCount: Int = 0,
        nextVideo: VideoCard? = nil
    ) {
        self.id = id != 0 ? id : collectionID
        self.collectionID = collectionID
        self.collectionName = collectionName
        self.watchedCount = watchedCount
        self.totalCount = totalCount
        self.nextVideo = nextVideo
    }

    public var progressRatio: Double {
        guard totalCount > 0 else { return 0 }
        return min(1, max(0, Double(watchedCount) / Double(totalCount)))
    }

    enum CodingKeys: String, CodingKey {
        case id
        case collectionID = "collection_id"
        case collectionName = "collection_name"
        case name
        case watchedCount = "watched_count"
        case watchedWorks = "watched_works"
        case totalCount = "total_count"
        case totalWorks = "total_works"
        case nextVideo = "next_video"
        case next
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let cid = c.decodeInt(.collectionID)
        let decodedID = c.decodeInt(.id)
        collectionID = cid != 0 ? cid : decodedID
        id = decodedID != 0 ? decodedID : cid
        let primaryName = c.decodeString(.collectionName)
        collectionName = primaryName.isEmpty ? c.decodeString(.name) : primaryName
        let wc = c.decodeInt(.watchedCount)
        watchedCount = wc > 0 ? wc : c.decodeInt(.watchedWorks)
        let tc = c.decodeInt(.totalCount)
        totalCount = tc > 0 ? tc : c.decodeInt(.totalWorks)
        if let nv = try? c.decodeIfPresent(VideoCard.self, forKey: .nextVideo) {
            nextVideo = nv
        } else if let n = try? c.decodeIfPresent(CollectionProgressNextDTO.self, forKey: .next), n.videoID > 0 {
            nextVideo = VideoCard(
                id: n.videoID,
                title: n.title,
                displayTitle: n.title,
                duration: n.duration,
                position: n.watchPositionSeconds
            )
        } else {
            nextVideo = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(collectionID, forKey: .collectionID)
        try c.encode(collectionName, forKey: .collectionName)
        try c.encode(watchedCount, forKey: .watchedCount)
        try c.encode(totalCount, forKey: .totalCount)
        try c.encodeIfPresent(nextVideo, forKey: .nextVideo)
    }
}

private struct CollectionVideoWrapper: Decodable {
    let video: VideoCard
    let position: Int

    enum CodingKeys: String, CodingKey {
        case video
        case position
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video = try c.decode(VideoCard.self, forKey: .video)
        position = c.decodeInt(.position)
    }
}

public struct CollectionDetailResponse: Codable, Hashable, Sendable {
    public var collection: CollectionItem
    public var videos: [VideoCard]
    public var nextVideo: VideoCard?

    public init(collection: CollectionItem, videos: [VideoCard] = [], nextVideo: VideoCard? = nil) {
        self.collection = collection
        self.videos = videos
        self.nextVideo = nextVideo
    }

    enum CodingKeys: String, CodingKey {
        case collection
        case videos
        case nextVideo = "next_video"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collection = (try? c.decode(CollectionItem.self, forKey: .collection)) ?? CollectionItem(id: 0, name: "")
        let wrapped = c.decodeArray(CollectionVideoWrapper.self, forKey: .videos)
        if !wrapped.isEmpty {
            videos = wrapped.map(\.video)
        } else {
            videos = c.decodeArray(VideoCard.self, forKey: .videos)
        }
        nextVideo = try? c.decodeIfPresent(VideoCard.self, forKey: .nextVideo)
    }
}

// MARK: - Video Models

public struct VideoCard: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var displayTitle: String
    public var originalTitle: String
    public var detail: String
    public var duration: Double
    public var position: Double
    public var size: Int64
    public var width: Int
    public var height: Int
    public var year: Int
    public var rating: Double
    public var personalRating: Double
    public var isFavorite: Bool
    public var isWatched: Bool
    public var playCount: Int
    public var sourceVersion: String
    public var thumbPath: String
    public var mediaPath: String
    public var createdAt: String
    public var lastPlayedAt: String?
    public var tags: [MediaTag]

    public init(
        id: Int,
        title: String,
        displayTitle: String = "",
        originalTitle: String = "",
        detail: String = "",
        duration: Double = 0,
        position: Double = 0,
        size: Int64 = 0,
        width: Int = 0,
        height: Int = 0,
        year: Int = 0,
        rating: Double = 0,
        personalRating: Double = 0,
        isFavorite: Bool = false,
        isWatched: Bool = false,
        playCount: Int = 0,
        sourceVersion: String = "",
        thumbPath: String = "",
        mediaPath: String = "",
        createdAt: String = "",
        lastPlayedAt: String? = nil,
        tags: [MediaTag] = []
    ) {
        self.id = id
        self.title = title
        self.displayTitle = displayTitle
        self.originalTitle = originalTitle
        self.detail = detail
        self.duration = duration
        self.position = position
        self.size = size
        self.width = width
        self.height = height
        self.year = year
        self.rating = rating
        self.personalRating = personalRating
        self.isFavorite = isFavorite
        self.isWatched = isWatched
        self.playCount = playCount
        self.sourceVersion = sourceVersion
        self.thumbPath = thumbPath
        self.mediaPath = mediaPath
        self.createdAt = createdAt
        self.lastPlayedAt = lastPlayedAt
        self.tags = tags
    }

    public var effectiveTitle: String {
        displayTitle.isEmpty ? title : displayTitle
    }

    public var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/video/\(id)" : thumbPath
    }

    public var effectiveMediaPath: String {
        mediaPath.isEmpty ? "/api/ios/v1/media/video/\(id)" : mediaPath
    }

    public var effectiveRating: Double {
        personalRating > 0 ? personalRating : rating
    }

    public var formattedDuration: String {
        MediaFormatting.durationString(seconds: duration)
    }

    public var formattedPosition: String {
        MediaFormatting.durationString(seconds: position)
    }

    public var formattedSize: String {
        MediaFormatting.fileSizeString(bytes: size)
    }

    public var resolutionBadge: String {
        MediaFormatting.resolutionBadge(width: width, height: height)
    }

    public var formattedRating: String {
        MediaFormatting.ratingString(effectiveRating)
    }

    public var progressRatio: Double {
        guard duration > 0, position > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case name
        case displayTitle = "display_title"
        case originalTitle = "original_title"
        case detail
        case description
        case duration
        case position
        case watchPosition = "watch_position"
        case watchPositionSeconds = "watch_position_seconds"
        case size
        case width
        case height
        case year
        case rating
        case personalRating = "personal_rating"
        case isFavorite = "is_favorite"
        case favorite
        case isWatched = "is_watched"
        case watched
        case playCount = "play_count"
        case plays
        case sourceVersion = "source_version"
        case version
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
        case createdAt = "created_at"
        case lastPlayedAt = "last_played_at"
        case tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        displayTitle = c.decodeString(.displayTitle)
        let rawTitle = c.decodeString(.title)
        let rawName = c.decodeString(.name)
        title = !rawTitle.isEmpty ? rawTitle : (!displayTitle.isEmpty ? displayTitle : rawName)
        originalTitle = c.decodeString(.originalTitle)
        let rawDetail = c.decodeString(.detail)
        detail = rawDetail.isEmpty ? c.decodeString(.description) : rawDetail
        duration = c.decodeDouble(.duration)
        let pos = c.decodeDouble(.position)
        let wp = c.decodeDouble(.watchPosition)
        position = pos > 0 ? pos : (wp > 0 ? wp : c.decodeDouble(.watchPositionSeconds))
        size = c.decodeInt64(.size)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        year = c.decodeInt(.year)
        rating = c.decodeDouble(.rating)
        personalRating = c.decodeDouble(.personalRating)
        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite)
        isWatched = c.decodeBool(.isWatched) || c.decodeBool(.watched)
        let pc = c.decodeInt(.playCount)
        playCount = pc > 0 ? pc : c.decodeInt(.plays)
        let sv = c.decodeString(.sourceVersion)
        sourceVersion = sv.isEmpty ? c.decodeString(.version) : sv
        thumbPath = c.decodeString(.thumbPath)
        mediaPath = c.decodeString(.mediaPath)
        createdAt = c.decodeString(.createdAt)
        let rawLastPlayed = c.decodeString(.lastPlayedAt)
        lastPlayedAt = rawLastPlayed.isEmpty ? nil : rawLastPlayed
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(displayTitle, forKey: .displayTitle)
        try c.encode(originalTitle, forKey: .originalTitle)
        try c.encode(detail, forKey: .detail)
        try c.encode(duration, forKey: .duration)
        try c.encode(position, forKey: .position)
        try c.encode(size, forKey: .size)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(year, forKey: .year)
        try c.encode(rating, forKey: .rating)
        try c.encode(personalRating, forKey: .personalRating)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(isWatched, forKey: .isWatched)
        try c.encode(playCount, forKey: .playCount)
        try c.encode(sourceVersion, forKey: .sourceVersion)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(lastPlayedAt, forKey: .lastPlayedAt)
        try c.encode(tags, forKey: .tags)
    }
}

public struct VideoQueryRequest: Codable, Hashable, Sendable {
    public var query: String?
    public var sort: String?
    public var order: String?
    public var favorite: Bool?
    public var watched: String?
    public var resumable: Bool?
    public var tagIDs: [Int]?
    public var personID: Int?
    public var collectionID: Int?
    public var minRating: Double?
    public var year: Int?
    public var resolution: String?
    public var durationBucket: String?
    public var cursor: String?
    public var offset: Int?
    public var limit: Int?

    public init(
        query: String? = nil,
        sort: String? = nil,
        order: String? = nil,
        favorite: Bool? = nil,
        watched: String? = nil,
        resumable: Bool? = nil,
        tagIDs: [Int]? = nil,
        personID: Int? = nil,
        collectionID: Int? = nil,
        minRating: Double? = nil,
        year: Int? = nil,
        resolution: String? = nil,
        durationBucket: String? = nil,
        cursor: String? = nil,
        offset: Int? = nil,
        limit: Int? = nil
    ) {
        self.query = query
        self.sort = sort
        self.order = order
        self.favorite = favorite
        self.watched = watched
        self.resumable = resumable
        self.tagIDs = tagIDs
        self.personID = personID
        self.collectionID = collectionID
        self.minRating = minRating
        self.year = year
        self.resolution = resolution
        self.durationBucket = durationBucket
        self.cursor = cursor
        self.offset = offset
        self.limit = limit
    }

    enum CodingKeys: String, CodingKey {
        case query = "q"
        case sort
        case order
        case favorite
        case watched
        case resumable
        case tagIDs = "tag_ids"
        case personID = "person_id"
        case collectionID = "collection_id"
        case minRating = "min_rating"
        case year
        case resolution
        case durationBucket = "duration_bucket"
        case cursor
        case offset
        case limit
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let sort, !sort.isEmpty { items.append(URLQueryItem(name: "sort", value: sort)) }
        if let order, !order.isEmpty { items.append(URLQueryItem(name: "order", value: order)) }
        if let favorite { items.append(URLQueryItem(name: "favorite", value: favorite ? "1" : "0")) }
        if let watched, !watched.isEmpty { items.append(URLQueryItem(name: "watched", value: watched)) }
        if let resumable { items.append(URLQueryItem(name: "resumable", value: resumable ? "1" : "0")) }
        if let tagIDs, !tagIDs.isEmpty {
            items.append(URLQueryItem(name: "tag_ids", value: tagIDs.map(String.init).joined(separator: ",")))
        }
        if let personID { items.append(URLQueryItem(name: "person_id", value: String(personID))) }
        if let collectionID { items.append(URLQueryItem(name: "collection_id", value: String(collectionID))) }
        if let minRating { items.append(URLQueryItem(name: "min_rating", value: String(minRating))) }
        if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
        if let resolution, !resolution.isEmpty { items.append(URLQueryItem(name: "resolution", value: resolution)) }
        if let durationBucket, !durationBucket.isEmpty { items.append(URLQueryItem(name: "duration_bucket", value: durationBucket)) }
        if let cursor, !cursor.isEmpty { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let offset { items.append(URLQueryItem(name: "offset", value: String(offset))) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        return items
    }
}

public struct VideoQueryResponse: Codable, Hashable, Sendable {
    public var items: [VideoCard]
    public var total: Int
    public var hasMore: Bool
    public var nextOffset: Int
    public var nextCursor: String?

    public init(
        items: [VideoCard] = [],
        total: Int = 0,
        hasMore: Bool = false,
        nextOffset: Int = 0,
        nextCursor: String? = nil
    ) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
        self.nextOffset = nextOffset
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case items
        case videos
        case total
        case hasMore = "has_more"
        case more
        case nextOffset = "next_offset"
        case nextCursor = "next_cursor"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(VideoCard.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(VideoCard.self, forKey: .videos) : primary
        total = c.decodeInt(.total, default: items.count)
        hasMore = c.decodeBool(.hasMore) || c.decodeBool(.more)
        nextOffset = c.decodeInt(.nextOffset)
        nextCursor = c.decodeRawJSONString(.nextCursor)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(total, forKey: .total)
        try c.encode(hasMore, forKey: .hasMore)
        try c.encode(nextOffset, forKey: .nextOffset)
        try c.encodeIfPresent(nextCursor, forKey: .nextCursor)
    }
}

public struct RandomVideoRequest: Codable, Hashable, Sendable {
    public var mode: String?
    public var excludeIDs: [Int]?
    public var tagIDs: [Int]?
    public var personID: Int?
    public var collectionID: Int?
    public var unwatchedOnly: Bool?
    public var limit: Int?

    public init(
        mode: String? = nil,
        excludeIDs: [Int]? = nil,
        tagIDs: [Int]? = nil,
        personID: Int? = nil,
        collectionID: Int? = nil,
        unwatchedOnly: Bool? = nil,
        limit: Int? = nil
    ) {
        self.mode = mode
        self.excludeIDs = excludeIDs
        self.tagIDs = tagIDs
        self.personID = personID
        self.collectionID = collectionID
        self.unwatchedOnly = unwatchedOnly
        self.limit = limit
    }

    enum CodingKeys: String, CodingKey {
        case mode
        case excludeIDs = "exclude_ids"
        case tagIDs = "tag_ids"
        case personID = "person_id"
        case collectionID = "collection_id"
        case unwatchedOnly = "unwatched_only"
        case limit
    }
}

public struct RandomVideoResponse: Codable, Hashable, Sendable {
    public var item: VideoCard?
    public var items: [VideoCard]
    public var poolCount: Int

    public init(item: VideoCard? = nil, items: [VideoCard] = [], poolCount: Int = 0) {
        self.item = item
        self.items = items
        self.poolCount = poolCount
    }

    enum CodingKeys: String, CodingKey {
        case item
        case video
        case items
        case poolCount = "pool_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedItems = c.decodeArray(VideoCard.self, forKey: .items)
        let single = (try? c.decodeIfPresent(VideoCard.self, forKey: .item))
            ?? (try? c.decodeIfPresent(VideoCard.self, forKey: .video))
        item = single ?? decodedItems.first
        items = decodedItems.isEmpty ? (single.map { [$0] } ?? []) : decodedItems
        poolCount = c.decodeInt(.poolCount, default: items.count)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(item, forKey: .item)
        try c.encode(items, forKey: .items)
        try c.encode(poolCount, forKey: .poolCount)
    }
}

public struct VideoBookmark: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var videoID: Int
    public var title: String
    public var note: String
    public var startMs: Int64
    public var endMs: Int64?
    public var color: String
    public var current: Bool
    public var revision: UInt64
    public var createdAt: String

    public init(
        id: Int,
        videoID: Int = 0,
        title: String,
        note: String = "",
        startMs: Int64,
        endMs: Int64? = nil,
        color: String = "#C5A059",
        current: Bool = true,
        revision: UInt64 = 0,
        createdAt: String = ""
    ) {
        self.id = id
        self.videoID = videoID
        self.title = title
        self.note = note
        self.startMs = startMs
        self.endMs = endMs
        self.color = color
        self.current = current
        self.revision = revision
        self.createdAt = createdAt
    }

    public var startSeconds: Double { Double(startMs) / 1000.0 }
    public var endSeconds: Double? { endMs.map { Double($0) / 1000.0 } }
    public var formattedTime: String { MediaFormatting.durationString(seconds: startSeconds) }

    enum CodingKeys: String, CodingKey {
        case id
        case videoID = "video_id"
        case title
        case note
        case startMs = "start_ms"
        case endMs = "end_ms"
        case color
        case current
        case revision
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        title = c.decodeString(.title)
        note = c.decodeString(.note)
        startMs = c.decodeInt64(.startMs)
        endMs = c.decodeOptionalInt64(.endMs)
        color = c.decodeString(.color, default: "#C5A059")
        current = c.decodeBool(.current, default: true)
        revision = c.decodeUInt64(.revision)
        createdAt = c.decodeString(.createdAt)
    }
}

public struct VideoChapter: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var startMs: Int64
    public var endMs: Int64?
    public var source: String
    public var current: Bool

    public init(
        id: String = "",
        title: String,
        startMs: Int64,
        endMs: Int64? = nil,
        source: String = "",
        current: Bool = true
    ) {
        self.id = id.isEmpty ? "\(startMs)_\(title)" : id
        self.title = title
        self.startMs = startMs
        self.endMs = endMs
        self.source = source
        self.current = current
    }

    public var startSeconds: Double { Double(startMs) / 1000.0 }
    public var formattedTime: String { MediaFormatting.durationString(seconds: startSeconds) }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case startMs = "start_ms"
        case endMs = "end_ms"
        case source
        case current
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTitle = c.decodeString(.title)
        let decodedStart = c.decodeInt64(.startMs)
        let decodedID = c.decodeString(.id)
        id = decodedID.isEmpty ? "\(decodedStart)_\(decodedTitle)" : decodedID
        title = decodedTitle
        startMs = decodedStart
        endMs = c.decodeOptionalInt64(.endMs)
        source = c.decodeString(.source)
        current = c.decodeBool(.current, default: true)
    }
}

public struct VideoContentHighlight: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var eventSeq: Int
    public var startMs: Int64
    public var endMs: Int64
    public var representativeMs: Int64
    public var title: String
    public var description: String
    public var highlightReason: String

    public init(
        id: String = "",
        eventSeq: Int = 0,
        startMs: Int64 = 0,
        endMs: Int64 = 0,
        representativeMs: Int64 = 0,
        title: String = "",
        description: String = "",
        highlightReason: String = ""
    ) {
        self.id = id.isEmpty ? "\(eventSeq)_\(startMs)_\(title)" : id
        self.eventSeq = eventSeq
        self.startMs = startMs
        self.endMs = endMs
        self.representativeMs = representativeMs
        self.title = title
        self.description = description
        self.highlightReason = highlightReason
    }

    public var jumpSeconds: Double {
        let ms = representativeMs > 0 ? representativeMs : startMs
        return Double(max(0, ms)) / 1000.0
    }

    public var formattedTime: String { MediaFormatting.durationString(seconds: jumpSeconds) }

    enum CodingKeys: String, CodingKey {
        case eventSeq = "event_seq"
        case startMs = "start_ms"
        case endMs = "end_ms"
        case representativeMs = "representative_ms"
        case title
        case description
        case highlightReason = "highlight_reason"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let seq = c.decodeInt(.eventSeq)
        let start = c.decodeInt64(.startMs)
        let decodedTitle = c.decodeString(.title)
        id = "\(seq)_\(start)_\(decodedTitle)"
        eventSeq = seq
        startMs = start
        endMs = c.decodeInt64(.endMs)
        representativeMs = c.decodeInt64(.representativeMs)
        title = decodedTitle
        description = c.decodeString(.description)
        highlightReason = c.decodeString(.highlightReason)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(eventSeq, forKey: .eventSeq)
        try c.encode(startMs, forKey: .startMs)
        try c.encode(endMs, forKey: .endMs)
        try c.encode(representativeMs, forKey: .representativeMs)
        try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description)
        try c.encode(highlightReason, forKey: .highlightReason)
    }
}

public struct VideoContentFacet: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var facetKey: String
    public var value: String

    public init(facetKey: String, value: String) {
        self.id = "\(facetKey):\(value)"
        self.facetKey = facetKey
        self.value = value
    }

    enum CodingKeys: String, CodingKey {
        case facetKey = "facet_key"
        case value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let key = c.decodeString(.facetKey)
        let val = c.decodeString(.value)
        id = "\(key):\(val)"
        facetKey = key
        value = val
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(facetKey, forKey: .facetKey)
        try c.encode(value, forKey: .value)
    }
}

public struct VideoContentAnalysis: Codable, Hashable, Sendable {
    public var freshness: String
    public var oneLineSummary: String
    public var fullSummary: String
    public var keyTakeaways: [String]
    public var highlights: [VideoContentHighlight]
    public var facets: [VideoContentFacet]
    public var isPartial: Bool

    public init(
        freshness: String = "",
        oneLineSummary: String = "",
        fullSummary: String = "",
        keyTakeaways: [String] = [],
        highlights: [VideoContentHighlight] = [],
        facets: [VideoContentFacet] = [],
        isPartial: Bool = false
    ) {
        self.freshness = freshness
        self.oneLineSummary = oneLineSummary
        self.fullSummary = fullSummary
        self.keyTakeaways = keyTakeaways
        self.highlights = highlights
        self.facets = facets
        self.isPartial = isPartial
    }

    public var hasContent: Bool {
        !oneLineSummary.isEmpty || !fullSummary.isEmpty || !highlights.isEmpty || !facets.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case freshness
        case oneLineSummary = "one_line_summary"
        case fullSummary = "full_summary"
        case keyTakeaways = "key_takeaways"
        case highlights
        case facets
        case isPartial = "is_partial"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        freshness = c.decodeString(.freshness)
        oneLineSummary = c.decodeString(.oneLineSummary)
        fullSummary = c.decodeString(.fullSummary)
        keyTakeaways = c.decodeArray(String.self, forKey: .keyTakeaways)
        highlights = c.decodeArray(VideoContentHighlight.self, forKey: .highlights)
        facets = c.decodeArray(VideoContentFacet.self, forKey: .facets)
        isPartial = c.decodeBool(.isPartial)
    }
}

public struct AITagCandidateItem: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let videoID: Int
    public let suggestedName: String
    public let matchedTagID: Int?
    public let candidateKind: String
    public let suggestedNamespace: String
    public let confidence: String
    public let reasoning: String

    enum CodingKeys: String, CodingKey {
        case id
        case videoID = "video_id"
        case suggestedName = "suggested_name"
        case matchedTagID = "matched_tag_id"
        case candidateKind = "candidate_kind"
        case suggestedNamespace = "suggested_namespace"
        case confidence
        case reasoning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        suggestedName = c.decodeString(.suggestedName)
        matchedTagID = c.decodeOptionalInt(.matchedTagID)
        candidateKind = c.decodeString(.candidateKind)
        suggestedNamespace = c.decodeString(.suggestedNamespace)
        confidence = c.decodeString(.confidence)
        reasoning = c.decodeString(.reasoning)
    }

    public var isNewTag: Bool { (matchedTagID ?? 0) == 0 }

    public var displayLabel: String {
        let ns = suggestedNamespace.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ns.isEmpty ? name : "\(ns) · \(name)"
    }
}

public struct VideoAITagMutationResponse: Decodable, Sendable {
    public let approved: Int
    public let tags: [MediaTag]
    public let aiTagCandidates: [AITagCandidateItem]

    enum CodingKeys: String, CodingKey {
        case approved
        case tags
        case aiTagCandidates = "ai_tag_candidates"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        approved = c.decodeInt(.approved)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
        aiTagCandidates = c.decodeArray(AITagCandidateItem.self, forKey: .aiTagCandidates)
    }
}

public struct VideoDetailResponse: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var displayTitle: String
    public var originalTitle: String
    public var description: String
    public var path: String
    public var duration: Double
    public var position: Double
    public var size: Int64
    public var width: Int
    public var height: Int
    public var fps: Double
    public var codec: String
    public var audioCodec: String
    public var bitrate: Int64
    public var year: Int
    public var rating: Double
    public var personalRating: Double
    public var isFavorite: Bool
    public var isWatched: Bool
    public var playCount: Int
    public var sourceVersion: String
    public var hasSubtitle: Bool
    public var thumbPath: String
    public var mediaPath: String
    public var tags: [MediaTag]
    public var people: [NamedRef]
    public var collections: [NamedRef]
    public var bookmarks: [VideoBookmark]
    public var chapters: [VideoChapter]
    public var contentAnalysis: VideoContentAnalysis?
    public var aiTagCandidates: [AITagCandidateItem]
    public var history: [String]
    public var similar: [VideoCard]
    public var queueAvailable: Bool
    public var revision: UInt64

    public init(
        id: Int,
        title: String,
        displayTitle: String = "",
        originalTitle: String = "",
        description: String = "",
        path: String = "",
        duration: Double = 0,
        position: Double = 0,
        size: Int64 = 0,
        width: Int = 0,
        height: Int = 0,
        fps: Double = 0,
        codec: String = "",
        audioCodec: String = "",
        bitrate: Int64 = 0,
        year: Int = 0,
        rating: Double = 0,
        personalRating: Double = 0,
        isFavorite: Bool = false,
        isWatched: Bool = false,
        playCount: Int = 0,
        sourceVersion: String = "",
        hasSubtitle: Bool = false,
        thumbPath: String = "",
        mediaPath: String = "",
        tags: [MediaTag] = [],
        people: [NamedRef] = [],
        collections: [NamedRef] = [],
        bookmarks: [VideoBookmark] = [],
        chapters: [VideoChapter] = [],
        contentAnalysis: VideoContentAnalysis? = nil,
        aiTagCandidates: [AITagCandidateItem] = [],
        history: [String] = [],
        similar: [VideoCard] = [],
        queueAvailable: Bool = true,
        revision: UInt64 = 0
    ) {
        self.id = id
        self.title = title
        self.displayTitle = displayTitle
        self.originalTitle = originalTitle
        self.description = description
        self.path = path
        self.duration = duration
        self.position = position
        self.size = size
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        self.audioCodec = audioCodec
        self.bitrate = bitrate
        self.year = year
        self.rating = rating
        self.personalRating = personalRating
        self.isFavorite = isFavorite
        self.isWatched = isWatched
        self.playCount = playCount
        self.sourceVersion = sourceVersion
        self.hasSubtitle = hasSubtitle
        self.thumbPath = thumbPath
        self.mediaPath = mediaPath
        self.tags = tags
        self.people = people
        self.collections = collections
        self.bookmarks = bookmarks
        self.chapters = chapters
        self.contentAnalysis = contentAnalysis
        self.aiTagCandidates = aiTagCandidates
        self.history = history
        self.similar = similar
        self.queueAvailable = queueAvailable
        self.revision = revision
    }

    public var effectiveTitle: String { displayTitle.isEmpty ? title : displayTitle }
    public var effectiveThumbPath: String { thumbPath.isEmpty ? "/api/ios/v1/thumb/video/\(id)" : thumbPath }
    public var effectiveMediaPath: String { mediaPath.isEmpty ? "/api/ios/v1/media/video/\(id)" : mediaPath }
    public var formattedDuration: String { MediaFormatting.durationString(seconds: duration) }
    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }
    public var resolutionBadge: String { MediaFormatting.resolutionBadge(width: width, height: height) }
    public var formattedRating: String { MediaFormatting.ratingString(personalRating > 0 ? personalRating : rating) }

private struct MediaStreamDTO: Decodable {
    let streamType: String
    let codecName: String
    let bitRate: Int64?
    let avgFrameRate: String
    let realFrameRate: String

    enum CodingKeys: String, CodingKey {
        case streamType = "stream_type"
        case codecName = "codec_name"
        case bitRate = "bit_rate"
        case avgFrameRate = "avg_frame_rate"
        case realFrameRate = "real_frame_rate"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        streamType = c.decodeString(.streamType)
        codecName = c.decodeString(.codecName)
        bitRate = c.decodeOptionalInt64(.bitRate)
        avgFrameRate = c.decodeString(.avgFrameRate)
        realFrameRate = c.decodeString(.realFrameRate)
    }

    var parsedFPS: Double {
        for raw in [avgFrameRate, realFrameRate] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "0/0" else { continue }
            if let direct = Double(trimmed), direct.isFinite, direct > 0 {
                return direct
            }
            let parts = trimmed.split(separator: "/")
            if parts.count == 2,
               let num = Double(parts[0]),
               let den = Double(parts[1]),
               den > 0, num > 0 {
                let value = num / den
                if value.isFinite { return value }
            }
        }
        return 0
    }
}

private struct TechnicalMetadataDTO: Decodable {
    let formatName: String
    let totalBitRate: Int64?

    enum CodingKeys: String, CodingKey {
        case formatName = "format_name"
        case totalBitRate = "total_bit_rate"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatName = c.decodeString(.formatName)
        totalBitRate = c.decodeOptionalInt64(.totalBitRate)
    }
}

private struct ExternalSubtitleDTO: Decodable {
    let path: String
    let segmentCount: Int

    enum CodingKeys: String, CodingKey {
        case path
        case segmentCount = "segment_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = c.decodeString(.path)
        segmentCount = c.decodeInt(.segmentCount)
    }
}

private struct ChapterSetDTO: Decodable {
    let kind: String
    let chapters: [VideoChapter]

    enum CodingKeys: String, CodingKey {
        case kind
        case chapters
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeString(.kind)
        chapters = c.decodeArray(VideoChapter.self, forKey: .chapters)
    }
}

private struct VideoDiarySummaryDTO: Decodable {
    let watchedOn: String
    let note: String

    enum CodingKeys: String, CodingKey {
        case watchedOn = "watched_on"
        case note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        watchedOn = c.decodeString(.watchedOn)
        note = c.decodeString(.note)
    }
}

private struct VideoRecommendationsDTO: Decodable {
    let directory: [VideoCard]
    let tags: [VideoCard]
    let people: [VideoCard]

    enum CodingKeys: String, CodingKey {
        case directory
        case tags
        case people
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        directory = c.decodeArray(VideoCard.self, forKey: .directory)
        tags = c.decodeArray(VideoCard.self, forKey: .tags)
        people = c.decodeArray(VideoCard.self, forKey: .people)
    }
}

    enum CodingKeys: String, CodingKey {
        case video
        case id
        case title
        case displayTitle = "display_title"
        case originalTitle = "original_title"
        case description
        case path
        case directory
        case duration
        case position
        case watchPosition = "watch_position"
        case size
        case width
        case height
        case fps
        case codec
        case audioCodec = "audio_codec"
        case bitrate
        case year
        case rating
        case personalRating = "personal_rating"
        case isFavorite = "is_favorite"
        case favorite
        case isWatched = "is_watched"
        case watched
        case playCount = "play_count"
        case plays
        case sourceVersion = "source_version"
        case version
        case hasSubtitle = "has_subtitle"
        case externalSubtitle = "external_subtitle"
        case streams
        case technicalMetadata = "technical_metadata"
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
        case tags
        case people
        case collections
        case bookmarks
        case chapters
        case contentAnalysis = "content_analysis"
        case aiTagCandidates = "ai_tag_candidates"
        case diary
        case history
        case recommendations
        case similar
        case queueAvailable = "queue_available"
        case revision
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let nested = try? c.decodeIfPresent(VideoCard.self, forKey: .video)

        let topID = c.decodeInt(.id)
        id = topID != 0 ? topID : (nested?.id ?? 0)

        let topDisplay = c.decodeString(.displayTitle)
        let topTitle = c.decodeString(.title)
        displayTitle = !topDisplay.isEmpty ? topDisplay : (nested?.effectiveTitle ?? "")
        title = !topTitle.isEmpty ? topTitle : (nested?.title ?? displayTitle)

        let topOrig = c.decodeString(.originalTitle)
        originalTitle = !topOrig.isEmpty ? topOrig : (nested?.originalTitle ?? "")
        description = c.decodeString(.description)

        let topPath = c.decodeString(.path)
        let dir = c.decodeString(.directory)
        if !topPath.isEmpty {
            path = topPath
        } else if !dir.isEmpty, let nested, !nested.title.isEmpty {
            path = dir
        } else {
            path = dir
        }

        let topDur = c.decodeDouble(.duration)
        duration = topDur > 0 ? topDur : (nested?.duration ?? 0)
        let topPos = c.decodeDouble(.position)
        let topWP = c.decodeDouble(.watchPosition)
        position = topPos > 0 ? topPos : (topWP > 0 ? topWP : (nested?.position ?? 0))
        let topSize = c.decodeInt64(.size)
        size = topSize > 0 ? topSize : (nested?.size ?? 0)
        let topW = c.decodeInt(.width)
        width = topW > 0 ? topW : (nested?.width ?? 0)
        let topH = c.decodeInt(.height)
        height = topH > 0 ? topH : (nested?.height ?? 0)

        let streams = c.decodeArray(MediaStreamDTO.self, forKey: .streams)
        let videoStream = streams.first(where: { $0.streamType == "video" })
        let audioStream = streams.first(where: { $0.streamType == "audio" })
        let techMeta = try? c.decodeIfPresent(TechnicalMetadataDTO.self, forKey: .technicalMetadata)

        let topFPS = c.decodeDouble(.fps)
        fps = topFPS > 0 ? topFPS : (videoStream?.parsedFPS ?? 0)
        let topCodec = c.decodeString(.codec)
        codec = !topCodec.isEmpty ? topCodec : (videoStream?.codecName ?? "")
        let topAudio = c.decodeString(.audioCodec)
        audioCodec = !topAudio.isEmpty ? topAudio : (audioStream?.codecName ?? "")
        let topBitrate = c.decodeInt64(.bitrate)
        bitrate = topBitrate > 0 ? topBitrate : (techMeta?.totalBitRate ?? videoStream?.bitRate ?? 0)

        let topYear = c.decodeInt(.year)
        year = topYear > 0 ? topYear : (nested?.year ?? 0)
        let topRating = c.decodeDouble(.rating)
        rating = topRating > 0 ? topRating : (nested?.rating ?? 0)
        let topPersonal = c.decodeDouble(.personalRating)
        personalRating = topPersonal > 0 ? topPersonal : (nested?.effectiveRating ?? 0)

        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite) || (nested?.isFavorite ?? false)
        isWatched = c.decodeBool(.isWatched) || c.decodeBool(.watched) || (nested?.isWatched ?? false)

        let pc = c.decodeInt(.playCount)
        let plays = c.decodeInt(.plays)
        playCount = pc > 0 ? pc : (plays > 0 ? plays : (nested?.playCount ?? 0))

        let sv = c.decodeString(.sourceVersion)
        let v = c.decodeString(.version)
        sourceVersion = !sv.isEmpty ? sv : (!v.isEmpty ? v : (nested?.sourceVersion ?? ""))

        let extSub = try? c.decodeIfPresent(ExternalSubtitleDTO.self, forKey: .externalSubtitle)
        let hasEmbeddedSub = streams.contains(where: { $0.streamType == "subtitle" })
        hasSubtitle = c.decodeBool(.hasSubtitle)
            || (extSub != nil && ((extSub?.segmentCount ?? 0) > 0 || !(extSub?.path.isEmpty ?? true)))
            || hasEmbeddedSub

        thumbPath = c.decodeString(.thumbPath)
        mediaPath = c.decodeString(.mediaPath)

        let topTags = c.decodeArray(MediaTag.self, forKey: .tags)
        tags = topTags.isEmpty ? (nested?.tags ?? []) : topTags
        people = c.decodeArray(NamedRef.self, forKey: .people)
        collections = c.decodeArray(NamedRef.self, forKey: .collections)
        bookmarks = c.decodeArray(VideoBookmark.self, forKey: .bookmarks)

        let directChapters = c.decodeArray(VideoChapter.self, forKey: .chapters)
        if !directChapters.isEmpty {
            chapters = directChapters
        } else if let chSet = try? c.decodeIfPresent(ChapterSetDTO.self, forKey: .chapters) {
            chapters = chSet.chapters.map { ch in
                var copy = ch
                if copy.source.isEmpty { copy.source = chSet.kind }
                return copy
            }
        } else {
            chapters = []
        }

        if let decodedAnalysis = try? c.decodeIfPresent(VideoContentAnalysis.self, forKey: .contentAnalysis),
           decodedAnalysis.hasContent {
            contentAnalysis = decodedAnalysis
        } else {
            contentAnalysis = nil
        }
        aiTagCandidates = c.decodeArray(AITagCandidateItem.self, forKey: .aiTagCandidates)

        let topHistory = c.decodeArray(String.self, forKey: .history)
        if !topHistory.isEmpty {
            history = topHistory
        } else {
            history = c.decodeArray(VideoDiarySummaryDTO.self, forKey: .diary)
                .map { $0.note.isEmpty ? $0.watchedOn : "\($0.watchedOn) · \($0.note)" }
                .filter { !$0.isEmpty }
        }

        let directSimilar = c.decodeArray(VideoCard.self, forKey: .similar)
        if !directSimilar.isEmpty {
            similar = directSimilar
        } else if let recs = try? c.decodeIfPresent(VideoRecommendationsDTO.self, forKey: .recommendations) {
            var seen = Set<Int>()
            var merged: [VideoCard] = []
            for card in recs.tags + recs.directory + recs.people {
                if card.id > 0 && seen.insert(card.id).inserted {
                    merged.append(card)
                }
            }
            similar = merged
        } else {
            similar = []
        }

        queueAvailable = c.decodeBool(.queueAvailable, default: true)
        revision = c.decodeUInt64(.revision)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(displayTitle, forKey: .displayTitle)
        try c.encode(originalTitle, forKey: .originalTitle)
        try c.encode(description, forKey: .description)
        try c.encode(path, forKey: .path)
        try c.encode(duration, forKey: .duration)
        try c.encode(position, forKey: .position)
        try c.encode(size, forKey: .size)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(fps, forKey: .fps)
        try c.encode(codec, forKey: .codec)
        try c.encode(audioCodec, forKey: .audioCodec)
        try c.encode(bitrate, forKey: .bitrate)
        try c.encode(year, forKey: .year)
        try c.encode(rating, forKey: .rating)
        try c.encode(personalRating, forKey: .personalRating)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(isWatched, forKey: .isWatched)
        try c.encode(playCount, forKey: .playCount)
        try c.encode(sourceVersion, forKey: .sourceVersion)
        try c.encode(hasSubtitle, forKey: .hasSubtitle)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(tags, forKey: .tags)
        try c.encode(people, forKey: .people)
        try c.encode(collections, forKey: .collections)
        try c.encode(bookmarks, forKey: .bookmarks)
        try c.encode(chapters, forKey: .chapters)
        try c.encodeIfPresent(contentAnalysis, forKey: .contentAnalysis)
        try c.encode(aiTagCandidates, forKey: .aiTagCandidates)
        try c.encode(history, forKey: .history)
        try c.encode(similar, forKey: .similar)
        try c.encode(queueAvailable, forKey: .queueAvailable)
        try c.encode(revision, forKey: .revision)
    }
}

public struct VideoPatchRequest: Codable, Hashable, Sendable {
    public var displayTitle: String?
    public var originalTitle: String?
    public var description: String?
    public var year: Int?
    public var isFavorite: Bool?
    public var isLiked: Bool?
    public var isWatched: Bool?
    public var personalRating: Double?

    public init(
        displayTitle: String? = nil,
        originalTitle: String? = nil,
        description: String? = nil,
        year: Int? = nil,
        isFavorite: Bool? = nil,
        isLiked: Bool? = nil,
        isWatched: Bool? = nil,
        personalRating: Double? = nil
    ) {
        self.displayTitle = displayTitle
        self.originalTitle = originalTitle
        self.description = description
        self.year = year
        self.isFavorite = isFavorite
        self.isLiked = isLiked
        self.isWatched = isWatched
        self.personalRating = personalRating
    }

    enum CodingKeys: String, CodingKey {
        case displayTitle = "display_title"
        case originalTitle = "original_title"
        case description
        case year
        case clearYear = "clear_year"
        case isFavorite = "favorite"
        case isLiked = "liked"
        case isWatched = "watched"
        case personalRating = "personal_rating"
        case clearRating = "clear_rating"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayTitle = c.decodeOptionalString(.displayTitle)
        originalTitle = c.decodeOptionalString(.originalTitle)
        description = c.decodeOptionalString(.description)
        year = c.decodeOptionalInt(.year)
        isFavorite = try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)
        isLiked = try? c.decodeIfPresent(Bool.self, forKey: .isLiked)
        isWatched = try? c.decodeIfPresent(Bool.self, forKey: .isWatched)
        personalRating = c.decodeOptionalDouble(.personalRating)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(displayTitle, forKey: .displayTitle)
        try c.encodeIfPresent(originalTitle, forKey: .originalTitle)
        try c.encodeIfPresent(description, forKey: .description)
        if let year {
            if year <= 0 {
                try c.encode(true, forKey: .clearYear)
            } else {
                try c.encode(year, forKey: .year)
            }
        }
        try c.encodeIfPresent(isFavorite, forKey: .isFavorite)
        try c.encodeIfPresent(isLiked, forKey: .isLiked)
        try c.encodeIfPresent(isWatched, forKey: .isWatched)
        if let personalRating {
            if personalRating <= 0 {
                try c.encode(true, forKey: .clearRating)
            } else {
                try c.encode(personalRating, forKey: .personalRating)
            }
        }
    }
}

public struct BookmarkSaveRequest: Codable, Hashable, Sendable {
    public var id: Int?
    public var title: String
    public var note: String?
    public var startMs: Int64
    public var endMs: Int64?
    public var color: String?
    public var sourceVersion: String?
    public var revision: UInt64?

    public init(
        id: Int? = nil,
        title: String,
        note: String? = nil,
        startMs: Int64,
        endMs: Int64? = nil,
        color: String? = nil,
        sourceVersion: String? = nil,
        revision: UInt64? = nil
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.startMs = startMs
        self.endMs = endMs
        self.color = color
        self.sourceVersion = sourceVersion
        self.revision = revision
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case note
        case startMs = "start_ms"
        case endMs = "end_ms"
        case color
        case sourceVersion = "source_token"
        case revision
    }
}

// MARK: - Subtitles & Saved Views

public struct SubtitleCue: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var index: Int
    public var startMs: Int64
    public var endMs: Int64
    public var text: String
    public var translation: String?

    public init(
        id: Int = 0,
        index: Int = 0,
        startMs: Int64,
        endMs: Int64,
        text: String,
        translation: String? = nil
    ) {
        self.id = id != 0 ? id : (index != 0 ? index : Int(startMs))
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.translation = translation
    }

    public var startSeconds: Double { Double(startMs) / 1000.0 }
    public var endSeconds: Double { Double(endMs) / 1000.0 }

    public var displayText: String {
        if let translation, !translation.isEmpty, translation != text {
            return text.isEmpty ? translation : "\(text)\n\(translation)"
        }
        return text
    }

    enum CodingKeys: String, CodingKey {
        case id
        case index
        case startMs = "start_ms"
        case endMs = "end_ms"
        case start
        case end
        case text
        case translation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.decodeInt(.index)
        let sMs = c.decodeInt64(.startMs)
        let eMs = c.decodeInt64(.endMs)
        startMs = sMs > 0 ? sMs : Int64((c.decodeDouble(.start) * 1000.0).rounded())
        endMs = eMs > 0 ? eMs : Int64((c.decodeDouble(.end) * 1000.0).rounded())
        let decodedID = c.decodeInt(.id)
        id = decodedID != 0 ? decodedID : (index != 0 ? index : Int(startMs))
        text = c.decodeString(.text)
        translation = c.decodeOptionalString(.translation)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(index, forKey: .index)
        try c.encode(startMs, forKey: .startMs)
        try c.encode(endMs, forKey: .endMs)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(translation, forKey: .translation)
    }
}

public struct SubtitleCuesResponse: Codable, Hashable, Sendable {
    public var status: String
    public var language: String
    public var version: String
    public var cues: [SubtitleCue]

    public init(status: String = "missing", language: String = "", version: String = "", cues: [SubtitleCue] = []) {
        self.status = status
        self.language = language
        self.version = version
        self.cues = cues
    }

    enum CodingKeys: String, CodingKey {
        case status
        case language
        case version
        case subtitleToken = "subtitle_token"
        case cues
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.decodeString(.status, default: "missing")
        language = c.decodeString(.language)
        let v = c.decodeString(.version)
        version = v.isEmpty ? c.decodeString(.subtitleToken) : v
        cues = c.decodeArray(SubtitleCue.self, forKey: .cues)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(status, forKey: .status)
        try c.encode(language, forKey: .language)
        try c.encode(version, forKey: .version)
        try c.encode(cues, forKey: .cues)
    }
}

public struct SavedViewItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var filter: VideoQueryRequest
    public var count: Int
    public var createdAt: String

    public init(id: Int, name: String, filter: VideoQueryRequest = VideoQueryRequest(), count: Int = 0, createdAt: String = "") {
        self.id = id
        self.name = name
        self.filter = filter
        self.count = count
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case filter
        case count
        case createdAt = "created_at"
        case keyword
        case smartView = "smart_view"
        case watchState = "watch_state"
        case favoritesOnly = "favorites_only"
        case tagIDsJSON = "tag_ids_json"
        case personIDsJSON = "person_ids_json"
        case minRating = "min_rating"
        case sortMode = "sort_mode"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        if let nested = try? c.decodeIfPresent(VideoQueryRequest.self, forKey: .filter) {
            filter = nested
        } else {
            let kw = c.decodeString(.keyword)
            let sm = c.decodeString(.sortMode)
            let sv = c.decodeString(.smartView)
            let ws = c.decodeString(.watchState)
            let fav = c.decodeBool(.favoritesOnly)
            let mr = c.decodeOptionalDouble(.minRating)
            var tagIDs: [Int]?
            if let raw = c.decodeOptionalString(.tagIDsJSON), let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([Int].self, from: data), !parsed.isEmpty {
                tagIDs = parsed
            }
            var personID: Int?
            if let raw = c.decodeOptionalString(.personIDsJSON), let data = raw.data(using: .utf8),
               let parsed = try? JSONDecoder().decode([Int].self, from: data), let first = parsed.first {
                personID = first
            }
            var watched: String?
            var favorite: Bool? = fav ? true : nil
            var resumable: Bool?
            switch sv {
            case "favorites": favorite = true
            case "continue_watching": resumable = true
            case "unwatched": watched = "unwatched"
            case "watched": watched = "watched"
            case "liked": watched = "liked"
            case "untagged": watched = "untagged"
            case "no_subtitle": watched = "no_subtitle"
            default:
                if ws == "unwatched" || ws == "watched" { watched = ws }
            }
            filter = VideoQueryRequest(
                query: kw.isEmpty ? nil : kw,
                sort: sm.isEmpty ? nil : sm,
                favorite: favorite,
                watched: watched,
                resumable: resumable,
                tagIDs: tagIDs,
                personID: personID,
                minRating: mr
            )
        }
        count = c.decodeInt(.count)
        createdAt = c.decodeString(.createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(filter, forKey: .filter)
        try c.encode(count, forKey: .count)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

public struct ViewsResponse: Codable, Hashable, Sendable {
    public var items: [SavedViewItem]

    public init(items: [SavedViewItem] = []) {
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case items
        case views
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(SavedViewItem.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(SavedViewItem.self, forKey: .views) : primary
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
    }
}

// MARK: - Image, Photo Map & Anniversaries Models

public struct ImageCard: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var name: String
    public var width: Int
    public var height: Int
    public var size: Int64
    public var format: String
    public var isFavorite: Bool
    public var isLiked: Bool
    public var rating: Double
    public var takenAt: String
    public var latitude: Double?
    public var longitude: Double?
    public var thumbPath: String
    public var mediaPath: String
    public var tags: [MediaTag]

    public init(
        id: Int,
        title: String = "",
        name: String = "",
        width: Int = 0,
        height: Int = 0,
        size: Int64 = 0,
        format: String = "",
        isFavorite: Bool = false,
        isLiked: Bool = false,
        rating: Double = 0,
        takenAt: String = "",
        latitude: Double? = nil,
        longitude: Double? = nil,
        thumbPath: String = "",
        mediaPath: String = "",
        tags: [MediaTag] = []
    ) {
        self.id = id
        self.title = title.isEmpty ? name : title
        self.name = name.isEmpty ? title : name
        self.width = width
        self.height = height
        self.size = size
        self.format = format
        self.isFavorite = isFavorite
        self.isLiked = isLiked
        self.rating = rating
        self.takenAt = takenAt
        self.latitude = latitude
        self.longitude = longitude
        self.thumbPath = thumbPath
        self.mediaPath = mediaPath
        self.tags = tags
    }

    public var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/image/\(id)" : thumbPath
    }

    public var effectiveMediaPath: String {
        mediaPath.isEmpty ? "/api/ios/v1/media/image/\(id)" : mediaPath
    }

    public var formattedSize: String {
        MediaFormatting.fileSizeString(bytes: size)
    }

    public var aspectRatio: Double {
        guard width > 0, height > 0 else { return 1.0 }
        return Double(width) / Double(height)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case name
        case width
        case height
        case size
        case format
        case isFavorite = "is_favorite"
        case favorite
        case isLiked = "is_liked"
        case liked
        case rating
        case personalRating = "personal_rating"
        case takenAt = "taken_at"
        case latitude
        case gpsLatitude = "gps_latitude"
        case longitude
        case gpsLongitude = "gps_longitude"
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
        case tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        let decodedName = c.decodeString(.name)
        let decodedTitle = c.decodeString(.title)
        title = decodedTitle.isEmpty ? decodedName : decodedTitle
        name = decodedName.isEmpty ? decodedTitle : decodedName
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        size = c.decodeInt64(.size)
        format = c.decodeString(.format)
        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite)
        isLiked = c.decodeBool(.isLiked) || c.decodeBool(.liked)
        let r = c.decodeDouble(.rating)
        rating = r > 0 ? r : c.decodeDouble(.personalRating)
        takenAt = c.decodeString(.takenAt)
        latitude = c.decodeOptionalDouble(.latitude) ?? c.decodeOptionalDouble(.gpsLatitude)
        longitude = c.decodeOptionalDouble(.longitude) ?? c.decodeOptionalDouble(.gpsLongitude)
        thumbPath = c.decodeString(.thumbPath)
        mediaPath = c.decodeString(.mediaPath)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(name, forKey: .name)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(size, forKey: .size)
        try c.encode(format, forKey: .format)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(isLiked, forKey: .isLiked)
        try c.encode(rating, forKey: .rating)
        try c.encode(takenAt, forKey: .takenAt)
        try c.encodeIfPresent(latitude, forKey: .latitude)
        try c.encodeIfPresent(longitude, forKey: .longitude)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(tags, forKey: .tags)
    }
}

public struct ImageQueryRequest: Codable, Hashable, Sendable {
    public var query: String?
    public var sort: String?
    public var order: String?
    public var favorite: Bool?
    public var liked: Bool?
    public var tagIDs: [Int]?
    public var personID: Int?
    public var hasLocation: Bool?
    public var directory: String? = nil
    public var cursor: String? = nil
    public var offset: Int?
    public var limit: Int?

    public init(
        query: String? = nil,
        sort: String? = nil,
        order: String? = nil,
        favorite: Bool? = nil,
        liked: Bool? = nil,
        tagIDs: [Int]? = nil,
        personID: Int? = nil,
        hasLocation: Bool? = nil,
        directory: String? = nil,
        cursor: String? = nil,
        offset: Int? = nil,
        limit: Int? = nil
    ) {
        self.query = query
        self.sort = sort
        self.order = order
        self.favorite = favorite
        self.liked = liked
        self.tagIDs = tagIDs
        self.personID = personID
        self.hasLocation = hasLocation
        self.directory = directory
        self.cursor = cursor
        self.offset = offset
        self.limit = limit
    }

    enum CodingKeys: String, CodingKey {
        case query = "q"
        case sort
        case order
        case favorite
        case liked
        case tagIDs = "tag_ids"
        case personID = "person_id"
        case hasLocation = "has_location"
        case directory
        case cursor
        case offset
        case limit
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let sort, !sort.isEmpty { items.append(URLQueryItem(name: "sort", value: sort)) }
        if let order, !order.isEmpty { items.append(URLQueryItem(name: "order", value: order)) }
        if let favorite { items.append(URLQueryItem(name: "favorite", value: favorite ? "1" : "0")) }
        if let liked { items.append(URLQueryItem(name: "liked", value: liked ? "1" : "0")) }
        if let tagIDs, !tagIDs.isEmpty {
            items.append(URLQueryItem(name: "tag_ids", value: tagIDs.map(String.init).joined(separator: ",")))
        }
        if let personID { items.append(URLQueryItem(name: "person_id", value: String(personID))) }
        if let hasLocation { items.append(URLQueryItem(name: "has_location", value: hasLocation ? "1" : "0")) }
        if let directory, !directory.isEmpty { items.append(URLQueryItem(name: "directory", value: directory)) }
        if let cursor, !cursor.isEmpty { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let offset { items.append(URLQueryItem(name: "offset", value: String(offset))) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        return items
    }
}

public struct ImageQueryResponse: Codable, Hashable, Sendable {
    public var items: [ImageCard]
    public var total: Int
    public var hasMore: Bool
    public var nextOffset: Int
    public var nextCursor: String?

    public init(items: [ImageCard] = [], total: Int = 0, hasMore: Bool = false, nextOffset: Int = 0, nextCursor: String? = nil) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
        self.nextOffset = nextOffset
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case items
        case images
        case total
        case hasMore = "has_more"
        case more
        case nextOffset = "next_offset"
        case nextCursor = "next_cursor"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(ImageCard.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(ImageCard.self, forKey: .images) : primary
        total = c.decodeInt(.total, default: items.count)
        hasMore = c.decodeBool(.hasMore) || c.decodeBool(.more)
        nextOffset = c.decodeInt(.nextOffset)
        nextCursor = c.decodeRawJSONString(.nextCursor)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(total, forKey: .total)
        try c.encode(hasMore, forKey: .hasMore)
        try c.encode(nextOffset, forKey: .nextOffset)
        try c.encodeIfPresent(nextCursor, forKey: .nextCursor)
    }
}

public struct ImageDetailResponse: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var name: String
    public var description: String
    public var path: String
    public var directory: String
    public var width: Int
    public var height: Int
    public var size: Int64
    public var format: String
    public var isFavorite: Bool
    public var isLiked: Bool
    public var rating: Double
    public var takenAt: String
    public var cameraModel: String
    public var lensModel: String
    public var aperture: String
    public var shutterSpeed: String
    public var iso: Int
    public var latitude: Double?
    public var longitude: Double?
    public var locationName: String
    public var thumbPath: String
    public var mediaPath: String
    public var tags: [MediaTag]
    public var people: [NamedRef]

    public init(
        id: Int,
        title: String = "",
        name: String = "",
        description: String = "",
        path: String = "",
        directory: String = "",
        width: Int = 0,
        height: Int = 0,
        size: Int64 = 0,
        format: String = "",
        isFavorite: Bool = false,
        isLiked: Bool = false,
        rating: Double = 0,
        takenAt: String = "",
        cameraModel: String = "",
        lensModel: String = "",
        aperture: String = "",
        shutterSpeed: String = "",
        iso: Int = 0,
        latitude: Double? = nil,
        longitude: Double? = nil,
        locationName: String = "",
        thumbPath: String = "",
        mediaPath: String = "",
        tags: [MediaTag] = [],
        people: [NamedRef] = []
    ) {
        self.id = id
        self.title = title.isEmpty ? name : title
        self.name = name.isEmpty ? title : name
        self.description = description
        self.path = path
        self.directory = directory
        self.width = width
        self.height = height
        self.size = size
        self.format = format
        self.isFavorite = isFavorite
        self.isLiked = isLiked
        self.rating = rating
        self.takenAt = takenAt
        self.cameraModel = cameraModel
        self.lensModel = lensModel
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.iso = iso
        self.latitude = latitude
        self.longitude = longitude
        self.locationName = locationName
        self.thumbPath = thumbPath
        self.mediaPath = mediaPath
        self.tags = tags
        self.people = people
    }

    public var effectiveThumbPath: String { thumbPath.isEmpty ? "/api/ios/v1/thumb/image/\(id)" : thumbPath }
    public var effectiveMediaPath: String { mediaPath.isEmpty ? "/api/ios/v1/media/image/\(id)" : mediaPath }
    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }

    public var folderName: String {
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : (trimmed as NSString).lastPathComponent
    }

private struct NestedGoImageModel: Decodable {
    let id: Int
    let name: String
    let path: String
    let directory: String
    let width: Int
    let height: Int
    let size: Int64
    let format: String
    let isFavorite: Bool
    let isLiked: Bool
    let personalRating: Double
    let takenAt: String
    let cameraMake: String
    let cameraModel: String
    let lensModel: String
    let iso: Int
    let fNumber: Double
    let exposureTime: String
    let gpsLatitude: Double?
    let gpsLongitude: Double?
    let tags: [MediaTag]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case path
        case directory
        case width
        case height
        case size
        case format
        case isFavorite = "is_favorite"
        case isLiked = "is_liked"
        case personalRating = "personal_rating"
        case takenAt = "taken_at"
        case cameraMake = "camera_make"
        case cameraModel = "camera_model"
        case lensModel = "lens_model"
        case iso
        case fNumber = "f_number"
        case exposureTime = "exposure_time"
        case gpsLatitude = "gps_latitude"
        case gpsLongitude = "gps_longitude"
        case tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        path = c.decodeString(.path)
        directory = c.decodeString(.directory)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        size = c.decodeInt64(.size)
        format = c.decodeString(.format)
        isFavorite = c.decodeBool(.isFavorite)
        isLiked = c.decodeBool(.isLiked)
        personalRating = c.decodeDouble(.personalRating)
        takenAt = c.decodeString(.takenAt)
        cameraMake = c.decodeString(.cameraMake)
        cameraModel = c.decodeString(.cameraModel)
        lensModel = c.decodeString(.lensModel)
        iso = c.decodeInt(.iso)
        fNumber = c.decodeDouble(.fNumber)
        exposureTime = c.decodeString(.exposureTime)
        gpsLatitude = c.decodeOptionalDouble(.gpsLatitude)
        gpsLongitude = c.decodeOptionalDouble(.gpsLongitude)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
    }
}

private struct NestedGoImageDetail: Decodable {
    let image: NestedGoImageModel?
    let people: [NamedRef]

    enum CodingKeys: String, CodingKey {
        case image
        case people
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        image = try? c.decodeIfPresent(NestedGoImageModel.self, forKey: .image)
        people = c.decodeArray(NamedRef.self, forKey: .people)
    }
}

    enum CodingKeys: String, CodingKey {
        case image
        case detail
        case id
        case title
        case name
        case description
        case path
        case directory
        case width
        case height
        case size
        case format
        case isFavorite = "is_favorite"
        case favorite
        case isLiked = "is_liked"
        case liked
        case rating
        case personalRating = "personal_rating"
        case takenAt = "taken_at"
        case cameraModel = "camera_model"
        case lensModel = "lens_model"
        case aperture
        case shutterSpeed = "shutter_speed"
        case iso
        case latitude
        case longitude
        case locationName = "location_name"
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
        case tags
        case people
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let card = try? c.decodeIfPresent(ImageCard.self, forKey: .image)
        let detailWrapper = try? c.decodeIfPresent(NestedGoImageDetail.self, forKey: .detail)
        let rawImg = detailWrapper?.image

        let topID = c.decodeInt(.id)
        id = topID != 0 ? topID : (card?.id ?? rawImg?.id ?? 0)

        let decodedName = c.decodeString(.name)
        let decodedTitle = c.decodeString(.title)
        let fallbackName = card?.name ?? rawImg?.name ?? ""
        title = !decodedTitle.isEmpty ? decodedTitle : (!decodedName.isEmpty ? decodedName : fallbackName)
        name = !decodedName.isEmpty ? decodedName : (!decodedTitle.isEmpty ? decodedTitle : fallbackName)
        description = c.decodeString(.description)

        let topPath = c.decodeString(.path)
        path = !topPath.isEmpty ? topPath : (rawImg?.path ?? "")
        let topDir = c.decodeString(.directory)
        let rawDir = rawImg?.directory ?? ""
        let fallbackDir = path.isEmpty ? "" : (path as NSString).deletingLastPathComponent
        directory = !topDir.isEmpty ? topDir : (!rawDir.isEmpty ? rawDir : fallbackDir)

        let topW = c.decodeInt(.width)
        width = topW > 0 ? topW : (card?.width ?? rawImg?.width ?? 0)
        let topH = c.decodeInt(.height)
        height = topH > 0 ? topH : (card?.height ?? rawImg?.height ?? 0)
        let topSize = c.decodeInt64(.size)
        size = topSize > 0 ? topSize : (card?.size ?? rawImg?.size ?? 0)
        let topFmt = c.decodeString(.format)
        format = !topFmt.isEmpty ? topFmt : (rawImg?.format ?? card?.format ?? "")

        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite) || (card?.isFavorite ?? false) || (rawImg?.isFavorite ?? false)
        isLiked = c.decodeBool(.isLiked) || c.decodeBool(.liked) || (card?.isLiked ?? false) || (rawImg?.isLiked ?? false)

        let topR = c.decodeDouble(.rating)
        let topPR = c.decodeDouble(.personalRating)
        rating = topR > 0 ? topR : (topPR > 0 ? topPR : (card?.rating ?? rawImg?.personalRating ?? 0))

        let topTaken = c.decodeString(.takenAt)
        takenAt = !topTaken.isEmpty ? topTaken : (card?.takenAt ?? rawImg?.takenAt ?? "")

        let topCam = c.decodeString(.cameraModel)
        if !topCam.isEmpty {
            cameraModel = topCam
        } else if let rawImg {
            if !rawImg.cameraMake.isEmpty && !rawImg.cameraModel.isEmpty && !rawImg.cameraModel.lowercased().hasPrefix(rawImg.cameraMake.lowercased()) {
                cameraModel = "\(rawImg.cameraMake) \(rawImg.cameraModel)"
            } else {
                cameraModel = rawImg.cameraModel.isEmpty ? rawImg.cameraMake : rawImg.cameraModel
            }
        } else {
            cameraModel = ""
        }

        let topLens = c.decodeString(.lensModel)
        lensModel = !topLens.isEmpty ? topLens : (rawImg?.lensModel ?? "")

        let topAp = c.decodeString(.aperture)
        if !topAp.isEmpty {
            aperture = topAp
        } else if let f = rawImg?.fNumber, f > 0 {
            aperture = String(format: "f/%.1f", f)
        } else {
            aperture = ""
        }

        let topShutter = c.decodeString(.shutterSpeed)
        shutterSpeed = !topShutter.isEmpty ? topShutter : (rawImg?.exposureTime ?? "")

        let topISO = c.decodeInt(.iso)
        iso = topISO > 0 ? topISO : (rawImg?.iso ?? 0)

        latitude = c.decodeOptionalDouble(.latitude) ?? card?.latitude ?? rawImg?.gpsLatitude
        longitude = c.decodeOptionalDouble(.longitude) ?? card?.longitude ?? rawImg?.gpsLongitude
        locationName = c.decodeString(.locationName)
        thumbPath = c.decodeString(.thumbPath)
        mediaPath = c.decodeString(.mediaPath)

        let topTags = c.decodeArray(MediaTag.self, forKey: .tags)
        tags = !topTags.isEmpty ? topTags : (!(card?.tags.isEmpty ?? true) ? (card?.tags ?? []) : (rawImg?.tags ?? []))
        let topPeople = c.decodeArray(NamedRef.self, forKey: .people)
        people = !topPeople.isEmpty ? topPeople : (detailWrapper?.people ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encode(path, forKey: .path)
        try c.encode(directory, forKey: .directory)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(size, forKey: .size)
        try c.encode(format, forKey: .format)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(isLiked, forKey: .isLiked)
        try c.encode(rating, forKey: .rating)
        try c.encode(takenAt, forKey: .takenAt)
        try c.encode(cameraModel, forKey: .cameraModel)
        try c.encode(lensModel, forKey: .lensModel)
        try c.encode(aperture, forKey: .aperture)
        try c.encode(shutterSpeed, forKey: .shutterSpeed)
        try c.encode(iso, forKey: .iso)
        try c.encodeIfPresent(latitude, forKey: .latitude)
        try c.encodeIfPresent(longitude, forKey: .longitude)
        try c.encode(locationName, forKey: .locationName)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(tags, forKey: .tags)
        try c.encode(people, forKey: .people)
    }
}

struct ImageRotateRequest: Encodable {
    let degrees: Int
}

public struct ImageRotateResponse: Decodable, Sendable {
    public let image: ImageCard
    public let width: Int
    public let height: Int
    public let size: Int64
    public let version: String
    public let lossless: Bool
}

public struct ImagePatchRequest: Codable, Hashable, Sendable {
    public var description: String?
    public var isFavorite: Bool?
    public var isLiked: Bool?
    public var rating: Double?

    public init(
        description: String? = nil,
        isFavorite: Bool? = nil,
        isLiked: Bool? = nil,
        rating: Double? = nil
    ) {
        self.description = description
        self.isFavorite = isFavorite
        self.isLiked = isLiked
        self.rating = rating
    }

    enum CodingKeys: String, CodingKey {
        case description
        case isFavorite = "favorite"
        case isLiked = "liked"
        case rating = "personal_rating"
        case clearRating = "clear_rating"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        description = c.decodeOptionalString(.description)
        isFavorite = try? c.decodeIfPresent(Bool.self, forKey: .isFavorite)
        isLiked = try? c.decodeIfPresent(Bool.self, forKey: .isLiked)
        rating = c.decodeOptionalDouble(.rating)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(isFavorite, forKey: .isFavorite)
        try c.encodeIfPresent(isLiked, forKey: .isLiked)
        if let rating {
            if rating <= 0 {
                try c.encode(true, forKey: .clearRating)
            } else {
                try c.encode(rating, forKey: .rating)
            }
        }
    }
}

public struct PhotoMapQueryRequest: Codable, Hashable, Sendable {
    public var north: Double?
    public var south: Double?
    public var east: Double?
    public var west: Double?
    public var zoom: Int?
    public var favorite: Bool?
    public var tagIDs: [Int]?

    public init(
        north: Double? = nil,
        south: Double? = nil,
        east: Double? = nil,
        west: Double? = nil,
        zoom: Int? = nil,
        favorite: Bool? = nil,
        tagIDs: [Int]? = nil
    ) {
        self.north = north
        self.south = south
        self.east = east
        self.west = west
        self.zoom = zoom
        self.favorite = favorite
        self.tagIDs = tagIDs
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let north { items.append(URLQueryItem(name: "north", value: String(north))) }
        if let south { items.append(URLQueryItem(name: "south", value: String(south))) }
        if let east { items.append(URLQueryItem(name: "east", value: String(east))) }
        if let west { items.append(URLQueryItem(name: "west", value: String(west))) }
        if let zoom { items.append(URLQueryItem(name: "zoom", value: String(zoom))) }
        if let favorite { items.append(URLQueryItem(name: "favorite", value: favorite ? "1" : "0")) }
        if let tagIDs, !tagIDs.isEmpty {
            items.append(URLQueryItem(name: "tag_ids", value: tagIDs.map(String.init).joined(separator: ",")))
        }
        return items
    }
}

public struct PhotoMapCluster: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var clusterKey: String
    public var latitude: Double
    public var longitude: Double
    public var count: Int
    public var coverImageID: Int
    public var coverThumbPath: String
    public var label: String

    public init(
        id: String = "",
        clusterKey: String,
        latitude: Double,
        longitude: Double,
        count: Int,
        coverImageID: Int = 0,
        coverThumbPath: String = "",
        label: String = ""
    ) {
        self.id = id.isEmpty ? clusterKey : id
        self.clusterKey = clusterKey
        self.latitude = latitude
        self.longitude = longitude
        self.count = count
        self.coverImageID = coverImageID
        self.coverThumbPath = coverThumbPath
        self.label = label
    }

    public var effectiveCoverThumbPath: String {
        if !coverThumbPath.isEmpty { return coverThumbPath }
        return coverImageID > 0 ? "/api/ios/v1/thumb/image/\(coverImageID)" : ""
    }

    enum CodingKeys: String, CodingKey {
        case id
        case clusterKey = "cluster_key"
        case key
        case latitude
        case centerLat = "center_lat"
        case longitude
        case centerLon = "center_lon"
        case count
        case coverImageID = "cover_image_id"
        case sampleImageID = "sample_image_id"
        case coverThumbPath = "cover_thumb_path"
        case label
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let ck = c.decodeString(.clusterKey)
        let k = c.decodeString(.key)
        let decodedID = c.decodeString(.id)
        clusterKey = !ck.isEmpty ? ck : (!k.isEmpty ? k : decodedID)
        id = decodedID.isEmpty ? clusterKey : decodedID
        let lat = c.decodeDouble(.latitude)
        latitude = lat != 0 ? lat : c.decodeDouble(.centerLat)
        let lon = c.decodeDouble(.longitude)
        longitude = lon != 0 ? lon : c.decodeDouble(.centerLon)
        count = c.decodeInt(.count)
        let cov = c.decodeInt(.coverImageID)
        coverImageID = cov > 0 ? cov : c.decodeInt(.sampleImageID)
        coverThumbPath = c.decodeString(.coverThumbPath)
        label = c.decodeString(.label)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(clusterKey, forKey: .clusterKey)
        try c.encode(latitude, forKey: .latitude)
        try c.encode(longitude, forKey: .longitude)
        try c.encode(count, forKey: .count)
        try c.encode(coverImageID, forKey: .coverImageID)
        try c.encode(coverThumbPath, forKey: .coverThumbPath)
        try c.encode(label, forKey: .label)
    }
}

private struct PhotoMapDataDTO: Decodable {
    let clusters: [PhotoMapCluster]
    let matchedCount: Int

    enum CodingKeys: String, CodingKey {
        case clusters
        case matchedCount = "matched_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clusters = c.decodeArray(PhotoMapCluster.self, forKey: .clusters)
        matchedCount = c.decodeInt(.matchedCount)
    }
}

public struct PhotoMapResponse: Codable, Hashable, Sendable {
    public var clusters: [PhotoMapCluster]
    public var totalGeotagged: Int

    public init(clusters: [PhotoMapCluster] = [], totalGeotagged: Int = 0) {
        self.clusters = clusters
        self.totalGeotagged = totalGeotagged
    }

    enum CodingKeys: String, CodingKey {
        case data
        case clusters
        case totalGeotagged = "total_geotagged"
        case matchedCount = "matched_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let wrapped = try? c.decodeIfPresent(PhotoMapDataDTO.self, forKey: .data) {
            clusters = wrapped.clusters
            totalGeotagged = wrapped.matchedCount
        } else {
            clusters = c.decodeArray(PhotoMapCluster.self, forKey: .clusters)
            let tg = c.decodeInt(.totalGeotagged)
            totalGeotagged = tg > 0 ? tg : c.decodeInt(.matchedCount)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(clusters, forKey: .clusters)
        try c.encode(totalGeotagged, forKey: .totalGeotagged)
    }
}

public struct PhotoMapClusterRequest: Codable, Hashable, Sendable {
    public var clusterKey: String
    public var north: Double?
    public var south: Double?
    public var east: Double?
    public var west: Double?
    public var offset: Int?
    public var limit: Int?

    public init(
        clusterKey: String,
        north: Double? = nil,
        south: Double? = nil,
        east: Double? = nil,
        west: Double? = nil,
        offset: Int? = nil,
        limit: Int? = nil
    ) {
        self.clusterKey = clusterKey
        self.north = north
        self.south = south
        self.east = east
        self.west = west
        self.offset = offset
        self.limit = limit
    }

    public func queryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = [URLQueryItem(name: "cluster_key", value: clusterKey)]
        if let north { items.append(URLQueryItem(name: "north", value: String(north))) }
        if let south { items.append(URLQueryItem(name: "south", value: String(south))) }
        if let east { items.append(URLQueryItem(name: "east", value: String(east))) }
        if let west { items.append(URLQueryItem(name: "west", value: String(west))) }
        if let offset { items.append(URLQueryItem(name: "offset", value: String(offset))) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        return items
    }
}

private struct PhotoMapClusterDataDTO: Decodable {
    let items: [ImageCard]
    let total: Int
    let nextCursor: String

    enum CodingKeys: String, CodingKey {
        case items
        case total
        case nextCursor = "next_cursor"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(ImageCard.self, forKey: .items)
        total = c.decodeInt(.total, default: items.count)
        nextCursor = c.decodeString(.nextCursor)
    }
}

public struct PhotoMapClusterResponse: Codable, Hashable, Sendable {
    public var items: [ImageCard]
    public var total: Int
    public var hasMore: Bool
    public var nextOffset: Int

    public init(items: [ImageCard] = [], total: Int = 0, hasMore: Bool = false, nextOffset: Int = 0) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
        self.nextOffset = nextOffset
    }

    enum CodingKeys: String, CodingKey {
        case data
        case items
        case total
        case hasMore = "has_more"
        case nextOffset = "next_offset"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let wrapped = try? c.decodeIfPresent(PhotoMapClusterDataDTO.self, forKey: .data) {
            items = wrapped.items
            total = wrapped.total
            hasMore = !wrapped.nextCursor.isEmpty
            nextOffset = wrapped.items.count
        } else {
            items = c.decodeArray(ImageCard.self, forKey: .items)
            total = c.decodeInt(.total, default: items.count)
            hasMore = c.decodeBool(.hasMore)
            nextOffset = c.decodeInt(.nextOffset)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(total, forKey: .total)
        try c.encode(hasMore, forKey: .hasMore)
        try c.encode(nextOffset, forKey: .nextOffset)
    }
}

public struct AnniversaryGroup: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var yearsAgo: Int
    public var year: Int
    public var dateLabel: String
    public var images: [ImageCard]
    public var videos: [VideoCard]

    public init(
        id: String = "",
        yearsAgo: Int,
        year: Int,
        dateLabel: String = "",
        images: [ImageCard] = [],
        videos: [VideoCard] = []
    ) {
        self.id = id.isEmpty ? "\(year)_\(yearsAgo)" : id
        self.yearsAgo = yearsAgo
        self.year = year
        self.dateLabel = dateLabel
        self.images = images
        self.videos = videos
    }

    enum CodingKeys: String, CodingKey {
        case id
        case yearsAgo = "years_ago"
        case year
        case dateLabel = "date_label"
        case images
        case videos
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        yearsAgo = c.decodeInt(.yearsAgo)
        year = c.decodeInt(.year)
        let decodedID = c.decodeString(.id)
        id = decodedID.isEmpty ? "\(year)_\(yearsAgo)" : decodedID
        dateLabel = c.decodeString(.dateLabel)
        images = c.decodeArray(ImageCard.self, forKey: .images)
        videos = c.decodeArray(VideoCard.self, forKey: .videos)
    }
}

public struct AnniversariesResponse: Codable, Hashable, Sendable {
    public var date: String
    public var groups: [AnniversaryGroup]
    public var totalItems: Int

    public init(date: String = "", groups: [AnniversaryGroup] = [], totalItems: Int = 0) {
        self.date = date
        self.groups = groups
        self.totalItems = totalItems
    }

    enum CodingKeys: String, CodingKey {
        case date
        case groups
        case items
        case totalItems = "total_items"
        case total
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = c.decodeString(.date)
        let decodedGroups = c.decodeArray(AnniversaryGroup.self, forKey: .groups)
        if !decodedGroups.isEmpty {
            groups = decodedGroups
        } else {
            let flatImages = c.decodeArray(ImageCard.self, forKey: .items)
            if !flatImages.isEmpty {
                let currentYear = Calendar.current.component(.year, from: Date())
                var byYear: [Int: [ImageCard]] = [:]
                for img in flatImages {
                    let yr = Int(img.takenAt.prefix(4)) ?? currentYear
                    byYear[yr, default: []].append(img)
                }
                groups = byYear.keys.sorted(by: >).map { yr in
                    let diff = max(1, currentYear - yr)
                    return AnniversaryGroup(
                        id: "\(yr)_\(diff)",
                        yearsAgo: diff,
                        year: yr,
                        dateLabel: "\(yr) 年",
                        images: byYear[yr] ?? [],
                        videos: []
                    )
                }
            } else {
                groups = []
            }
        }
        let explicitTotal = c.decodeInt(.totalItems)
        let altTotal = c.decodeInt(.total)
        let computed = groups.reduce(0) { $0 + $1.images.count + $1.videos.count }
        totalItems = explicitTotal > 0 ? explicitTotal : (altTotal > 0 ? altTotal : computed)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(date, forKey: .date)
        try c.encode(groups, forKey: .groups)
        try c.encode(totalItems, forKey: .totalItems)
    }
}
