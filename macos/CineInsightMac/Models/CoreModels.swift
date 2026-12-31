import Foundation

// MARK: - Resilient Decoding Helpers

extension KeyedDecodingContainer {
    func decodeString(_ key: Key, default defaultValue: String = "") -> String {
        if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) { return String(intValue) }
        if let doubleValue = try? decodeIfPresent(Double.self, forKey: key) { return String(doubleValue) }
        return defaultValue
    }

    func decodeOptionalString(_ key: Key) -> String? {
        try? decodeIfPresent(String.self, forKey: key)
    }

    func decodeInt(_ key: Key, default defaultValue: Int = 0) -> Int {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let doubleValue = try? decodeIfPresent(Double.self, forKey: key) { return Int(doubleValue) }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int(strValue) { return parsed }
        return defaultValue
    }

    func decodeOptionalInt(_ key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) { return value }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int(strValue) { return parsed }
        return nil
    }

    func decodeInt64(_ key: Key, default defaultValue: Int64 = 0) -> Int64 {
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return value }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) { return Int64(intValue) }
        if let doubleValue = try? decodeIfPresent(Double.self, forKey: key) { return Int64(doubleValue) }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int64(strValue) { return parsed }
        return defaultValue
    }

    func decodeOptionalInt64(_ key: Key) -> Int64? {
        if let value = try? decodeIfPresent(Int64.self, forKey: key) { return value }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Int64(strValue) { return parsed }
        return nil
    }

    func decodeUInt64(_ key: Key, default defaultValue: UInt64 = 0) -> UInt64 {
        if let value = try? decodeIfPresent(UInt64.self, forKey: key) { return value }
        if let intValue = try? decodeIfPresent(Int64.self, forKey: key), intValue >= 0 { return UInt64(intValue) }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = UInt64(strValue) { return parsed }
        return defaultValue
    }

    func decodeDouble(_ key: Key, default defaultValue: Double = 0) -> Double {
        if let value = try? decodeIfPresent(Double.self, forKey: key), value.isFinite { return value }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) { return Double(intValue) }
        if let strValue = try? decodeIfPresent(String.self, forKey: key), let parsed = Double(strValue), parsed.isFinite { return parsed }
        return defaultValue
    }

    func decodeBool(_ key: Key, default defaultValue: Bool = false) -> Bool {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) { return value }
        if let intValue = try? decodeIfPresent(Int.self, forKey: key) { return intValue != 0 }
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
        if single.decodeNil() { self = .null }
        else if let b = try? single.decode(Bool.self) { self = .bool(b) }
        else if let i = try? single.decode(Int64.self) { self = .int(i) }
        else if let d = try? single.decode(Double.self) { self = .double(d) }
        else if let s = try? single.decode(String.self) { self = .string(s) }
        else if let arr = try? single.decode([JSONValue].self) { self = .array(arr) }
        else if let obj = try? single.decode([String: JSONValue].self) { self = .object(obj) }
        else { self = .null }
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

enum MediaFormatting {
    static func durationString(seconds: Double) -> String {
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

    static func durationString(milliseconds: Int64) -> String {
        durationString(seconds: Double(max(0, milliseconds)) / 1000.0)
    }

    static func fileSizeString(bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let kb: Double = 1024
        let mb = kb * 1024
        let gb = mb * 1024
        let tb = gb * 1024
        let value = Double(bytes)
        if value >= tb { return String(format: "%.2f TB", value / tb) }
        if value >= gb { return String(format: "%.2f GB", value / gb) }
        if value >= mb { return String(format: "%.1f MB", value / mb) }
        if value >= kb { return String(format: "%.0f KB", value / kb) }
        return "\(bytes) B"
    }

    static func resolutionBadge(width: Int, height: Int) -> String {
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

    static func speedString(bytesPerSecond: Int64) -> String {
        guard bytesPerSecond > 0 else { return "0 B/s" }
        return "\(fileSizeString(bytes: bytesPerSecond))/s"
    }

    static func shortDate(_ iso: String) -> String {
        let trimmed = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return trimmed }
        return String(trimmed.prefix(10))
    }

    static func shortDateTime(_ iso: String) -> String {
        let trimmed = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]

        if let date = fractional.date(from: trimmed) ?? standard.date(from: trimmed) {
            let out = DateFormatter()
            out.locale = Locale(identifier: "en_US_POSIX")
            out.timeZone = .current
            out.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return out.string(from: date)
        }
        if trimmed.count >= 19 {
            return String(trimmed.prefix(19)).replacingOccurrences(of: "T", with: " ")
        }
        if trimmed.count >= 16 {
            return String(trimmed.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }
        return shortDate(trimmed)
    }

    private static let mediaExtensions: Set<String> = [
        "mp4", "mkv", "mov", "avi", "webm", "m4v", "ts", "flv", "wmv", "mpg", "mpeg", "rmvb", "rm", "3gp",
        "jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp", "tiff", "jxl"
    ]

    static func cleanTitle(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dot = trimmed.lastIndex(of: "."), dot > trimmed.startIndex else { return trimmed }
        let ext = trimmed[trimmed.index(after: dot)...].lowercased()
        guard mediaExtensions.contains(ext) else { return trimmed }
        let base = String(trimmed[..<dot]).trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? trimmed : base
    }
}

// MARK: - Server Profile

struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var host: String
    var port: Int
    var useTLS: Bool
    var fingerprint: String
    var isLocal: Bool

    static let localDefault = ServerProfile(
        id: "local-127-0-0-1-18090",
        name: "本机引擎",
        host: "127.0.0.1",
        port: 18090,
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )

    var scheme: String { useTLS ? "https" : "http" }

    var baseURLString: String {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let formattedHost = (trimmedHost.contains(":") && !trimmedHost.hasPrefix("[")) ? "[\(trimmedHost)]" : trimmedHost
        return "\(scheme)://\(formattedHost):\(port)"
    }

    var addressSummary: String {
        "\(host):\(port)"
    }

    static func parsePairingURI(_ raw: String) -> (profile: ServerProfile, token: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "cineinsight-ios",
              let items = components.queryItems
        else { return nil }
        let dict = Dictionary(uniqueKeysWithValues: items.compactMap { item -> (String, String)? in
            guard let val = item.value else { return nil }
            return (item.name.lowercased(), val)
        })
        guard let host = dict["host"], !host.isEmpty,
              let token = dict["token"], !token.isEmpty
        else { return nil }
        let port = Int(dict["port"] ?? "") ?? 18445
        let fp = dict["fp"] ?? ""
        let name = dict["name"]?.isEmpty == false ? dict["name"]! : host
        let profile = ServerProfile(
            id: UUID().uuidString,
            name: name,
            host: host,
            port: port,
            useTLS: true,
            fingerprint: fp,
            isLocal: false
        )
        return (profile, token)
    }
}

// MARK: - Server Health & Auth

struct ServerCapabilities: Codable, Hashable, Sendable {
    var semanticSearch: Bool = false
    var sceneSearch: Bool = false
    var btEnabled: Bool = false
    var enhancementAvailable: Bool = false
    var videoEdit: Bool = false

    enum CodingKeys: String, CodingKey {
        case semanticSearch = "semantic_search"
        case sceneSearch = "scene_search"
        case btEnabled = "bt_enabled"
        case enhancementAvailable = "enhancement_available"
        case videoEdit = "video_edit"
    }

    init(
        semanticSearch: Bool = false,
        sceneSearch: Bool = false,
        btEnabled: Bool = false,
        enhancementAvailable: Bool = false,
        videoEdit: Bool = false
    ) {
        self.semanticSearch = semanticSearch
        self.sceneSearch = sceneSearch
        self.btEnabled = btEnabled
        self.enhancementAvailable = enhancementAvailable
        self.videoEdit = videoEdit
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        semanticSearch = c.decodeBool(.semanticSearch)
        sceneSearch = c.decodeBool(.sceneSearch)
        btEnabled = c.decodeBool(.btEnabled)
        enhancementAvailable = c.decodeBool(.enhancementAvailable)
        videoEdit = c.decodeBool(.videoEdit)
    }
}

struct PingResponse: Decodable, Sendable {
    let ok: Bool
    let serverName: String
    let version: String
    let pinRequired: Bool
    let pinAuthenticated: Bool
    let capabilities: ServerCapabilities

    enum CodingKeys: String, CodingKey {
        case ok
        case serverName = "server_name"
        case version
        case pinRequired = "pin_required"
        case pinAuthenticated = "pin_authenticated"
        case capabilities
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
        serverName = c.decodeString(.serverName)
        version = c.decodeString(.version)
        pinRequired = c.decodeBool(.pinRequired)
        pinAuthenticated = c.decodeBool(.pinAuthenticated, default: !pinRequired)
        capabilities = (try? c.decodeIfPresent(ServerCapabilities.self, forKey: .capabilities)) ?? ServerCapabilities()
    }
}

struct AuthStatusResponse: Decodable, Sendable {
    let pinRequired: Bool
    let tokenRequired: Bool
    let authenticated: Bool
    let loginLocked: Bool
    let lockedUntil: String
    let serverName: String
    let capabilities: ServerCapabilities

    enum CodingKeys: String, CodingKey {
        case pinRequired = "pin_required"
        case tokenRequired = "token_required"
        case authenticated
        case loginLocked = "login_locked"
        case lockedUntil = "locked_until"
        case serverName = "server_name"
        case capabilities
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pinRequired = c.decodeBool(.pinRequired)
        tokenRequired = c.decodeBool(.tokenRequired)
        authenticated = c.decodeBool(.authenticated, default: !pinRequired && !tokenRequired)
        loginLocked = c.decodeBool(.loginLocked)
        lockedUntil = c.decodeString(.lockedUntil)
        serverName = c.decodeString(.serverName)
        capabilities = (try? c.decodeIfPresent(ServerCapabilities.self, forKey: .capabilities)) ?? ServerCapabilities()
    }
}

struct AuthResponse: Decodable, Sendable {
    let ok: Bool
    let sessionToken: String
    let capabilities: ServerCapabilities?

    enum CodingKeys: String, CodingKey {
        case ok
        case authenticated
        case sessionToken = "session_token"
        case token
        case capabilities
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let authFlag = c.decodeBool(.authenticated, default: true)
        ok = c.decodeBool(.ok, default: authFlag)
        let primary = c.decodeString(.sessionToken)
        sessionToken = primary.isEmpty ? c.decodeString(.token) : primary
        capabilities = try? c.decodeIfPresent(ServerCapabilities.self, forKey: .capabilities)
    }
}

// MARK: - Tag, Person, Collection

struct MediaTag: Codable, Identifiable, Hashable, Sendable {
    var id: Int
    var name: String
    var color: String
    var category: String
    var isAuto: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, color, category
        case isAuto = "is_auto"
        case automatic
    }

    init(id: Int, name: String, color: String = "#E5A93C", category: String = "", isAuto: Bool = false) {
        self.id = id
        self.name = name
        self.color = color
        self.category = category
        self.isAuto = isAuto
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        color = c.decodeString(.color, default: "#E5A93C")
        category = c.decodeString(.category)
        isAuto = c.decodeBool(.isAuto) || c.decodeBool(.automatic)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(color, forKey: .color)
        try c.encode(category, forKey: .category)
        try c.encode(isAuto, forKey: .isAuto)
    }
}

private struct NestedPersonDTO: Decodable {
    let id: Int
    let displayName: String
    let originalName: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case displayName = "display_name"
        case originalName = "original_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        displayName = c.decodeString(.displayName)
        originalName = c.decodeString(.originalName)
        name = c.decodeString(.name)
    }
}

private struct NestedCollectionDTO: Decodable {
    let id: Int
    let name: String
    let description: String
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, description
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

struct NamedRef: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var name: String
    var subtitle: String

    enum CodingKeys: String, CodingKey {
        case id, name, subtitle, person, collection
        case displayName = "display_name"
    }

    init(id: Int, name: String, subtitle: String = "") {
        self.id = id
        self.name = name
        self.subtitle = subtitle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let p = try? c.decodeIfPresent(NestedPersonDTO.self, forKey: .person) {
            id = p.id
            name = !p.displayName.isEmpty ? p.displayName : p.name
            subtitle = p.originalName
            return
        }
        if let col = try? c.decodeIfPresent(NestedCollectionDTO.self, forKey: .collection) {
            id = col.id
            name = col.name
            subtitle = col.description
            return
        }
        id = c.decodeInt(.id)
        let primary = c.decodeString(.name)
        name = primary.isEmpty ? c.decodeString(.displayName) : primary
        subtitle = c.decodeString(.subtitle)
    }
}

struct PersonItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var displayName: String
    var originalName: String
    var videoCount: Int
    var imageCount: Int

    enum CodingKeys: String, CodingKey {
        case id, name, alias, person
        case displayName = "display_name"
        case originalName = "original_name"
        case videoCount = "video_count"
        case activeVideoCount = "active_video_count"
        case imageCount = "image_count"
        case activeImageCount = "active_image_count"
    }

    init(id: Int, displayName: String, originalName: String = "", videoCount: Int = 0, imageCount: Int = 0) {
        self.id = id
        self.displayName = displayName
        self.originalName = originalName
        self.videoCount = videoCount
        self.imageCount = imageCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? c.decodeIfPresent(NestedPersonDTO.self, forKey: .person) {
            id = nested.id
            displayName = !nested.displayName.isEmpty ? nested.displayName : nested.name
            originalName = nested.originalName
        } else {
            id = c.decodeInt(.id)
            let d = c.decodeString(.displayName)
            displayName = d.isEmpty ? c.decodeString(.name) : d
            let o = c.decodeString(.originalName)
            originalName = o.isEmpty ? c.decodeString(.alias) : o
        }
        let vc = c.decodeInt(.videoCount)
        videoCount = vc > 0 ? vc : c.decodeInt(.activeVideoCount)
        let ic = c.decodeInt(.imageCount)
        imageCount = ic > 0 ? ic : c.decodeInt(.activeImageCount)
    }

    var avatarThumbPath: String { "/api/ios/v1/thumb/person/\(id)" }
}

struct PersonDetailResponse: Decodable, Sendable {
    var person: PersonItem
    var videos: [VideoCard]
    var images: [ImageCard]

    enum CodingKeys: String, CodingKey {
        case person, videos, images
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        person = (try? c.decode(PersonItem.self, forKey: .person)) ?? PersonItem(id: 0, displayName: "")
        videos = c.decodeArray(VideoCard.self, forKey: .videos)
        images = c.decodeArray(ImageCard.self, forKey: .images)
    }
}

struct CollectionItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var name: String
    var description: String
    var videoCount: Int
    var watchedCount: Int

    enum CodingKeys: String, CodingKey {
        case id, name, description, collection
        case videoCount = "video_count"
        case activeVideoCount = "active_video_count"
        case watchedCount = "watched_count"
    }

    init(id: Int, name: String, description: String = "", videoCount: Int = 0, watchedCount: Int = 0) {
        self.id = id
        self.name = name
        self.description = description
        self.videoCount = videoCount
        self.watchedCount = watchedCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? c.decodeIfPresent(NestedCollectionDTO.self, forKey: .collection) {
            id = nested.id
            name = nested.name
            description = nested.description
        } else {
            id = c.decodeInt(.id)
            name = c.decodeString(.name)
            description = c.decodeString(.description)
        }
        let vc = c.decodeInt(.videoCount)
        videoCount = vc > 0 ? vc : c.decodeInt(.activeVideoCount)
        watchedCount = c.decodeInt(.watchedCount)
    }

    var coverThumbPath: String { "/api/ios/v1/thumb/collection/\(id)" }
}

private struct CollectionVideoWrapper: Decodable {
    let video: VideoCard
}

struct CollectionDetailResponse: Decodable, Sendable {
    var collection: CollectionItem
    var videos: [VideoCard]

    enum CodingKeys: String, CodingKey {
        case collection, videos
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collection = (try? c.decode(CollectionItem.self, forKey: .collection)) ?? CollectionItem(id: 0, name: "")
        let wrapped = c.decodeArray(CollectionVideoWrapper.self, forKey: .videos)
        videos = wrapped.isEmpty ? c.decodeArray(VideoCard.self, forKey: .videos) : wrapped.map(\.video)
    }
}

// MARK: - Video & Image Cards

struct VideoCard: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var title: String
    var originalTitle: String
    var name: String
    var detail: String
    var duration: Double
    var watchPosition: Double
    var size: Int64
    var width: Int
    var height: Int
    var year: Int
    var rating: Double
    var isWatched: Bool
    var isFavorite: Bool
    var resumable: Bool
    var playCount: Int
    var hasSubtitle: Bool
    var hasFanart: Bool
    var tags: [MediaTag]
    var createdAt: String

    var effectiveTitle: String {
        let raw = !title.isEmpty ? title : (name.isEmpty ? "视频 #\(id)" : name)
        return MediaFormatting.cleanTitle(raw)
    }

    /// Filters out noisy automatic negative tags ("低清") from display subtitles.
    var cleanDisplayTags: [MediaTag] {
        tags.filter { $0.name != "低清" }
    }

    var isHighDefBadgeWorthShowing: Bool {
        let b = resolutionBadge
        return b == "8K" || b == "4K" || b == "2K" || b == "1080p"
    }

    var hdFramePath: String { "/api/ios/v1/videos/\(id)/frame" }
    var hdFrameQueryItems: [URLQueryItem] {
        let targetSec: Double
        if !isWatched && watchPosition > 3 {
            targetSec = watchPosition
        } else if duration > 12 {
            targetSec = min(duration * 0.22, max(4.0, duration - 2.0))
        } else {
            targetSec = max(0.0, duration * 0.25)
        }
        let ms = max(0, Int(targetSec * 1000))
        return [
            URLQueryItem(name: "ms", value: String(ms)),
            URLQueryItem(name: "w", value: "1280"),
        ]
    }

    var posterThumbPath: String { "/api/ios/v1/thumb/video/\(id)" }
    var landscapeThumbPath: String { "/api/ios/v1/thumb/video/\(id)?kind=thumb" }
    var mediaStreamPath: String { "/api/ios/v1/media/video/\(id)" }
    var resolutionBadge: String { MediaFormatting.resolutionBadge(width: width, height: height) }
    var formattedDuration: String { MediaFormatting.durationString(seconds: duration) }
    var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }

    var progressRatio: Double {
        guard duration > 0, watchPosition > 0 else { return 0 }
        return min(1, max(0, watchPosition / duration))
    }

    var isResumable: Bool {
        !isWatched && (resumable || watchPosition > 0.5)
    }

    var resumeSubtitleText: String {
        let posText = MediaFormatting.durationString(seconds: watchPosition)
        if duration > watchPosition && duration > 0 {
            let remText = MediaFormatting.durationString(seconds: max(0, duration - watchPosition))
            return "已看至 \(posText) · 剩余 \(remText)"
        }
        return "已看至 \(posText)"
    }

    enum CodingKeys: String, CodingKey {
        case id, title, name, duration, width, height, size, year, rating, watched, favorite, resumable, tags, detail, description
        case originalTitle = "original_title"
        case displayTitle = "display_title"
        case watchPosition = "watch_position"
        case position
        case isWatched = "is_watched"
        case isFavorite = "is_favorite"
        case personalRating = "personal_rating"
        case playCount = "play_count"
        case hasSubtitle = "has_subtitle"
        case hasFanart = "has_fanart"
        case createdAt = "created_at"
    }

    init(
        id: Int,
        title: String,
        originalTitle: String = "",
        name: String = "",
        detail: String = "",
        duration: Double = 0,
        watchPosition: Double = 0,
        size: Int64 = 0,
        width: Int = 0,
        height: Int = 0,
        year: Int = 0,
        rating: Double = 0,
        isWatched: Bool = false,
        isFavorite: Bool = false,
        resumable: Bool = false,
        playCount: Int = 0,
        hasSubtitle: Bool = false,
        hasFanart: Bool = false,
        tags: [MediaTag] = [],
        createdAt: String = ""
    ) {
        self.id = id
        self.title = title
        self.originalTitle = originalTitle
        self.name = name
        self.detail = detail
        self.duration = duration
        self.watchPosition = watchPosition
        self.size = size
        self.width = width
        self.height = height
        self.year = year
        self.rating = rating
        self.isWatched = isWatched
        self.isFavorite = isFavorite
        self.resumable = resumable
        self.playCount = playCount
        self.hasSubtitle = hasSubtitle
        self.hasFanart = hasFanart
        self.tags = tags
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        let dt = c.decodeString(.displayTitle)
        let t = c.decodeString(.title)
        name = c.decodeString(.name)
        title = !dt.isEmpty ? dt : (!t.isEmpty ? t : name)
        originalTitle = c.decodeString(.originalTitle)
        let d = c.decodeString(.detail)
        detail = d.isEmpty ? c.decodeString(.description) : d
        duration = c.decodeDouble(.duration)
        let wp = c.decodeDouble(.watchPosition)
        watchPosition = wp > 0 ? wp : c.decodeDouble(.position)
        size = c.decodeInt64(.size)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        year = c.decodeInt(.year)
        let pr = c.decodeDouble(.personalRating)
        rating = pr > 0 ? pr : c.decodeDouble(.rating)
        isWatched = c.decodeBool(.watched) || c.decodeBool(.isWatched)
        isFavorite = c.decodeBool(.favorite) || c.decodeBool(.isFavorite)
        resumable = c.decodeBool(.resumable)
        playCount = c.decodeInt(.playCount)
        hasSubtitle = c.decodeBool(.hasSubtitle)
        hasFanart = c.decodeBool(.hasFanart)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
        createdAt = c.decodeString(.createdAt)
    }
}

struct ImageCard: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var name: String
    var format: String
    var width: Int
    var height: Int
    var size: Int64
    var isFavorite: Bool
    var rating: Double
    var takenAt: String?
    var tags: [MediaTag]

    var thumbPath: String { "/api/ios/v1/thumb/image/\(id)" }
    var mediaPath: String { "/api/ios/v1/media/image/\(id)" }
    var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }

    var effectiveFormat: String {
        let trimmed = format
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        if !trimmed.isEmpty { return trimmed }
        return (name as NSString).pathExtension.lowercased()
    }

    enum CodingKeys: String, CodingKey {
        case id, name, format, width, height, size, favorite, rating, tags
        case isFavorite = "is_favorite"
        case personalRating = "personal_rating"
        case takenAt = "taken_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        format = c.decodeString(.format)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        size = c.decodeInt64(.size)
        isFavorite = c.decodeBool(.favorite) || c.decodeBool(.isFavorite)
        let pr = c.decodeDouble(.personalRating)
        rating = pr > 0 ? pr : c.decodeDouble(.rating)
        takenAt = c.decodeOptionalString(.takenAt)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
    }
}

// MARK: - Home & Library Query

struct TonightItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int { video.id }
    var video: VideoCard
    var reasons: [String]

    enum CodingKeys: String, CodingKey {
        case video, reasons
    }

    init(video: VideoCard, reasons: [String] = []) {
        self.video = video
        self.reasons = reasons
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video = try c.decode(VideoCard.self, forKey: .video)
        reasons = c.decodeArray(String.self, forKey: .reasons)
    }
}

struct LibraryStats: Decodable, Sendable {
    let videoCount: Int
    let imageCount: Int
    let watchedCount: Int
    let totalSizeBytes: Int64
    let totalDurationSeconds: Double

    enum CodingKeys: String, CodingKey {
        case videoCount = "video_count"
        case imageCount = "image_count"
        case watchedCount = "watched_count"
        case totalSizeBytes = "total_size_bytes"
        case totalDurationSeconds = "total_duration_seconds"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoCount = c.decodeInt(.videoCount)
        imageCount = c.decodeInt(.imageCount)
        watchedCount = c.decodeInt(.watchedCount)
        totalSizeBytes = c.decodeInt64(.totalSizeBytes)
        totalDurationSeconds = c.decodeDouble(.totalDurationSeconds)
    }
}

struct HomeResponse: Decodable, Sendable {
    var hero: VideoCard?
    var continueWatching: [VideoCard]
    var tonight: [TonightItem]
    var recentlyAdded: [VideoCard]
    var favorites: [VideoCard]
    var activeTaskCount: Int
    var stats: LibraryStats?

    enum CodingKeys: String, CodingKey {
        case hero, tonight, favorites, stats
        case continueWatching = "continue_watching"
        case recentlyAdded = "recently_added"
        case activeTaskCount = "active_task_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hero = try? c.decodeIfPresent(VideoCard.self, forKey: .hero)
        continueWatching = c.decodeArray(VideoCard.self, forKey: .continueWatching)
        tonight = c.decodeArray(TonightItem.self, forKey: .tonight)
        recentlyAdded = c.decodeArray(VideoCard.self, forKey: .recentlyAdded)
        favorites = c.decodeArray(VideoCard.self, forKey: .favorites)
        activeTaskCount = c.decodeInt(.activeTaskCount)
        stats = try? c.decodeIfPresent(LibraryStats.self, forKey: .stats)
    }
}

struct TonightRefreshResponse: Decodable, Sendable {
    let items: [TonightItem]

    enum CodingKeys: String, CodingKey { case items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(TonightItem.self, forKey: .items)
    }
}

struct VideoQueryResponse: Decodable, Sendable {
    let videos: [VideoCard]
    let total: Int
    let nextCursor: String?
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case videos, items, total
        case nextCursor = "next_cursor"
        case hasMore = "has_more"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(VideoCard.self, forKey: .videos)
        videos = primary.isEmpty ? c.decodeArray(VideoCard.self, forKey: .items) : primary
        total = c.decodeInt(.total, default: videos.count)
        nextCursor = c.decodeRawJSONString(.nextCursor)
        hasMore = c.decodeBool(.hasMore)
    }
}

struct ImageQueryResponse: Decodable, Sendable {
    let images: [ImageCard]
    let nextCursor: String?
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case images, items
        case nextCursor = "next_cursor"
        case hasMore = "has_more"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(ImageCard.self, forKey: .images)
        images = primary.isEmpty ? c.decodeArray(ImageCard.self, forKey: .items) : primary
        nextCursor = c.decodeRawJSONString(.nextCursor)
        hasMore = c.decodeBool(.hasMore)
    }
}

// MARK: - Video Detail, Content Analysis, AI Tag Candidates, Bookmarks

struct VideoBookmark: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var videoID: Int
    var title: String
    var note: String
    var startMs: Int64
    var endMs: Int64?
    var color: String
    var revision: UInt64

    var startSeconds: Double { Double(startMs) / 1000.0 }
    var formattedTime: String { MediaFormatting.durationString(milliseconds: startMs) }

    enum CodingKeys: String, CodingKey {
        case id, title, note, color, revision
        case videoID = "video_id"
        case startMs = "start_ms"
        case endMs = "end_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        title = c.decodeString(.title)
        note = c.decodeString(.note)
        startMs = c.decodeInt64(.startMs)
        endMs = c.decodeOptionalInt64(.endMs)
        color = c.decodeString(.color, default: "#E5A93C")
        revision = c.decodeUInt64(.revision)
    }
}

struct TimelineEventView: Identifiable, Hashable, Sendable, Decodable {
    var id: String { "\(eventSeq)_\(startMs)" }
    var eventSeq: Int
    var startMs: Int64
    var endMs: Int64
    var representativeMs: Int64
    var title: String
    var description: String
    var sceneSetting: String
    var mood: String
    var importance: Int
    var isHighlight: Bool
    var highlightReason: String

    var frameMs: Int64 { representativeMs > 0 ? representativeMs : startMs }
    var jumpSeconds: Double { Double(max(0, startMs)) / 1000.0 }
    var formattedStart: String { MediaFormatting.durationString(milliseconds: startMs) }

    enum CodingKeys: String, CodingKey {
        case title, description, mood, importance
        case eventSeq = "event_seq"
        case startMs = "start_ms"
        case endMs = "end_ms"
        case representativeMs = "representative_ms"
        case sceneSetting = "scene_setting"
        case isHighlight = "is_highlight"
        case highlightReason = "highlight_reason"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eventSeq = c.decodeInt(.eventSeq)
        startMs = c.decodeInt64(.startMs)
        endMs = c.decodeInt64(.endMs)
        representativeMs = c.decodeInt64(.representativeMs)
        title = c.decodeString(.title)
        description = c.decodeString(.description)
        sceneSetting = c.decodeString(.sceneSetting)
        mood = c.decodeString(.mood)
        importance = c.decodeInt(.importance)
        isHighlight = c.decodeBool(.isHighlight)
        highlightReason = c.decodeString(.highlightReason)
    }
}

struct ContentFacetView: Identifiable, Hashable, Sendable, Decodable {
    var id: String { "\(facetKey):\(value)" }
    var facetKey: String
    var value: String
    var confidence: String

    var keyDisplayName: String {
        switch facetKey {
        case "genre": return "题材"
        case "setting": return "场景"
        case "mood": return "氛围"
        case "subject_traits": return "人物"
        case "visual_style": return "影像"
        case "content_highlight": return "看点"
        default: return facetKey
        }
    }

    enum CodingKeys: String, CodingKey {
        case value, confidence
        case facetKey = "facet_key"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        facetKey = c.decodeString(.facetKey)
        value = c.decodeString(.value)
        confidence = c.decodeString(.confidence)
    }
}

struct VideoContentAnalysisView: Hashable, Sendable, Decodable {
    var id: Int
    var videoID: Int
    var revision: UInt64
    var freshness: String
    var analysisMode: String
    var qualityTier: String
    var visionModel: String
    var textModel: String
    var oneLineSummary: String
    var fullSummary: String
    var keyTakeaways: [String]
    var events: [TimelineEventView]
    var highlights: [TimelineEventView]
    var facets: [ContentFacetView]
    var isPartial: Bool
    var coverageRatio: Double
    var warnings: [String]
    var analyzedAt: String

    var hasContent: Bool {
        !oneLineSummary.isEmpty || !fullSummary.isEmpty || !highlights.isEmpty || !events.isEmpty || !facets.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case id, revision, freshness, events, highlights, facets, warnings
        case videoID = "video_id"
        case analysisMode = "analysis_mode"
        case qualityTier = "quality_tier"
        case visionModel = "vision_model"
        case textModel = "text_model"
        case oneLineSummary = "one_line_summary"
        case fullSummary = "full_summary"
        case keyTakeaways = "key_takeaways"
        case isPartial = "is_partial"
        case coverageRatio = "coverage_ratio"
        case analyzedAt = "analyzed_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        revision = c.decodeUInt64(.revision)
        freshness = c.decodeString(.freshness)
        analysisMode = c.decodeString(.analysisMode)
        qualityTier = c.decodeString(.qualityTier)
        visionModel = c.decodeString(.visionModel)
        textModel = c.decodeString(.textModel)
        oneLineSummary = c.decodeString(.oneLineSummary)
        fullSummary = c.decodeString(.fullSummary)
        keyTakeaways = c.decodeArray(String.self, forKey: .keyTakeaways)
        events = c.decodeArray(TimelineEventView.self, forKey: .events)
        highlights = c.decodeArray(TimelineEventView.self, forKey: .highlights)
        facets = c.decodeArray(ContentFacetView.self, forKey: .facets)
        isPartial = c.decodeBool(.isPartial)
        coverageRatio = c.decodeDouble(.coverageRatio, default: 1.0)
        warnings = c.decodeArray(String.self, forKey: .warnings)
        analyzedAt = c.decodeString(.analyzedAt)
    }
}

struct ContentAnalysisJob: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var videoID: Int
    var status: String
    var phase: String
    var revision: UInt64
    var qualityTier: String
    var totalWindows: Int
    var completedWindows: Int
    var failedWindows: Int
    var allowPartial: Bool
    var errorCode: String
    var errorMessage: String
    var updatedAt: String

    var isActive: Bool { status == "queued" || status == "running" }
    var isResumable: Bool { status == "failed" || status == "interrupted" }

    var progressRatio: Double {
        guard totalWindows > 0 else { return 0 }
        return min(1, max(0, Double(completedWindows) / Double(totalWindows)))
    }

    var phaseLabel: String {
        switch phase {
        case "planning": return "规划分析窗口"
        case "extracting": return "提取关键画面"
        case "mapping": return "多模态视觉理解"
        case "zooming": return "重点细节精读"
        case "reducing": return "汇总观影导览"
        case "committing": return "写入分析结果"
        default: return status == "queued" ? "排队等待开始" : "处理中"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, status, phase, revision
        case videoID = "video_id"
        case qualityTier = "quality_tier"
        case totalWindows = "total_windows"
        case completedWindows = "completed_windows"
        case failedWindows = "failed_windows"
        case allowPartial = "allow_partial"
        case errorCode = "error_code"
        case errorMessage = "error_message"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        status = c.decodeString(.status)
        phase = c.decodeString(.phase)
        revision = c.decodeUInt64(.revision)
        qualityTier = c.decodeString(.qualityTier)
        totalWindows = c.decodeInt(.totalWindows)
        completedWindows = c.decodeInt(.completedWindows)
        failedWindows = c.decodeInt(.failedWindows)
        allowPartial = c.decodeBool(.allowPartial)
        errorCode = c.decodeString(.errorCode)
        errorMessage = c.decodeString(.errorMessage)
        updatedAt = c.decodeString(.updatedAt)
    }
}

struct VideoContentAnalysisPayload: Decodable, Sendable {
    let routing: AIRoutingStatus?
    let analysis: VideoContentAnalysisView?
    let jobs: [ContentAnalysisJob]

    enum CodingKeys: String, CodingKey {
        case routing, analysis, jobs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routing = try? c.decodeIfPresent(AIRoutingStatus.self, forKey: .routing)
        analysis = try? c.decodeIfPresent(VideoContentAnalysisView.self, forKey: .analysis)
        jobs = c.decodeArray(ContentAnalysisJob.self, forKey: .jobs)
    }
}

struct ContentAnalysisActionResponse: Decodable, Sendable {
    let jobID: Int
    let status: String
    let revision: UInt64
    let changed: Bool

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case status, revision, changed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobID = c.decodeInt(.jobID)
        status = c.decodeString(.status)
        revision = c.decodeUInt64(.revision)
        changed = c.decodeBool(.changed)
    }
}

struct AITagCandidateItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var videoID: Int
    var suggestedName: String
    var matchedTagID: Int?
    var candidateKind: String
    var suggestedNamespace: String
    var confidence: String
    var reasoning: String
    var videoTitle: String
    var thumbPath: String

    var isNewTag: Bool { (matchedTagID ?? 0) == 0 }

    var displayLabel: String {
        let ns = suggestedNamespace.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ns.isEmpty ? name : "\(ns) · \(name)"
    }

    var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/video/\(videoID)" : thumbPath
    }

    enum CodingKeys: String, CodingKey {
        case id, confidence, reasoning
        case videoID = "video_id"
        case suggestedName = "suggested_name"
        case matchedTagID = "matched_tag_id"
        case candidateKind = "candidate_kind"
        case suggestedNamespace = "suggested_namespace"
        case videoTitle = "video_title"
        case thumbPath = "thumb_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        suggestedName = c.decodeString(.suggestedName)
        matchedTagID = c.decodeOptionalInt(.matchedTagID)
        candidateKind = c.decodeString(.candidateKind)
        suggestedNamespace = c.decodeString(.suggestedNamespace)
        confidence = c.decodeString(.confidence)
        reasoning = c.decodeString(.reasoning)
        videoTitle = c.decodeString(.videoTitle)
        thumbPath = c.decodeString(.thumbPath)
    }
}

struct ImageAITagCandidateItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var imageID: Int
    var imageName: String
    var thumbPath: String
    var suggestedName: String
    var normalizedName: String
    var matchedTagID: Int?
    var confidence: String
    var reasoning: String
    var sourceSummary: String
    var status: String
    var createdAt: String

    var isNewTag: Bool { (matchedTagID ?? 0) == 0 }

    var displayLabel: String {
        let name = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? normalizedName.trimmingCharacters(in: .whitespacesAndNewlines) : name
    }

    var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/image/\(imageID)" : thumbPath
    }

    enum CodingKeys: String, CodingKey {
        case id, confidence, reasoning, status
        case imageID = "image_id"
        case imageName = "image_name"
        case thumbPath = "thumb_path"
        case suggestedName = "suggested_name"
        case normalizedName = "normalized_name"
        case matchedTagID = "matched_tag_id"
        case sourceSummary = "source_summary"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        imageID = c.decodeInt(.imageID)
        imageName = c.decodeString(.imageName)
        thumbPath = c.decodeString(.thumbPath)
        suggestedName = c.decodeString(.suggestedName)
        normalizedName = c.decodeString(.normalizedName)
        matchedTagID = c.decodeOptionalInt(.matchedTagID)
        confidence = c.decodeString(.confidence)
        reasoning = c.decodeString(.reasoning)
        sourceSummary = c.decodeString(.sourceSummary)
        status = c.decodeString(.status)
        createdAt = c.decodeString(.createdAt)
    }
}

struct VideoAITagMutationResponse: Decodable, Sendable {
    let approved: Int
    let tags: [MediaTag]
    let aiTagCandidates: [AITagCandidateItem]

    enum CodingKeys: String, CodingKey {
        case approved, tags
        case aiTagCandidates = "ai_tag_candidates"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        approved = c.decodeInt(.approved)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
        aiTagCandidates = c.decodeArray(AITagCandidateItem.self, forKey: .aiTagCandidates)
    }
}

struct VideoVersionGroupMember: Identifiable, Hashable, Sendable, Decodable {
    var id: Int { videoID }
    var videoID: Int
    var label: String
    var position: Int
    var displayTitle: String
    var name: String
    var resolution: String
    var width: Int
    var height: Int
    var size: Int64
    var duration: Double
    var isWatched: Bool
    var watchPositionSeconds: Double
    var personalRating: Double?
    var isStale: Bool

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case label, position, name, resolution, width, height, size, duration
        case displayTitle = "display_title"
        case isWatched = "is_watched"
        case watchPositionSeconds = "watch_position_seconds"
        case personalRating = "personal_rating"
        case isStale = "is_stale"
    }

    init(
        videoID: Int,
        label: String = "",
        position: Int = 0,
        displayTitle: String = "",
        name: String = "",
        resolution: String = "",
        width: Int = 0,
        height: Int = 0,
        size: Int64 = 0,
        duration: Double = 0,
        isWatched: Bool = false,
        watchPositionSeconds: Double = 0,
        personalRating: Double? = nil,
        isStale: Bool = false
    ) {
        self.videoID = videoID
        self.label = label
        self.position = position
        self.displayTitle = displayTitle
        self.name = name
        self.resolution = resolution
        self.width = width
        self.height = height
        self.size = size
        self.duration = duration
        self.isWatched = isWatched
        self.watchPositionSeconds = watchPositionSeconds
        self.personalRating = personalRating
        self.isStale = isStale
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        label = c.decodeString(.label)
        position = c.decodeInt(.position)
        displayTitle = c.decodeString(.displayTitle)
        name = c.decodeString(.name)
        resolution = c.decodeString(.resolution)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        size = c.decodeInt64(.size)
        duration = c.decodeDouble(.duration)
        isWatched = c.decodeBool(.isWatched)
        watchPositionSeconds = c.decodeDouble(.watchPositionSeconds)
        personalRating = try? c.decodeIfPresent(Double.self, forKey: .personalRating)
        isStale = c.decodeBool(.isStale)
    }

    func toVideoCard() -> VideoCard {
        VideoCard(
            id: videoID,
            title: !displayTitle.isEmpty ? displayTitle : name,
            name: name,
            duration: duration,
            watchPosition: watchPositionSeconds,
            size: size,
            width: width,
            height: height,
            rating: personalRating ?? 0,
            isWatched: isWatched
        )
    }
}

struct VideoVersionGroupDetail: Hashable, Sendable, Decodable {
    var groupID: Int
    var title: String
    var revision: Int64
    var memberCount: Int
    var members: [VideoVersionGroupMember]

    enum CodingKeys: String, CodingKey {
        case groupID = "group_id"
        case title, revision
        case memberCount = "member_count"
        case members
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groupID = c.decodeInt(.groupID)
        title = c.decodeString(.title)
        revision = c.decodeInt64(.revision)
        memberCount = c.decodeInt(.memberCount)
        members = c.decodeArray(VideoVersionGroupMember.self, forKey: .members)
    }
}

struct VideoDetailResponse: Decodable, Sendable {
    var video: VideoCard
    var description: String
    var directory: String
    var sourceVersion: String
    var people: [NamedRef]
    var collections: [NamedRef]
    var versionGroup: VideoVersionGroupDetail?
    var contentAnalysis: VideoContentAnalysisView?
    var aiTagCandidates: [AITagCandidateItem]
    var bookmarks: [VideoBookmark]
    var similar: [VideoCard]

    enum CodingKeys: String, CodingKey {
        case video, description, directory, people, collections, bookmarks, similar
        case sourceVersion = "source_version"
        case versionGroup = "version_group"
        case contentAnalysis = "content_analysis"
        case aiTagCandidates = "ai_tag_candidates"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video = try c.decode(VideoCard.self, forKey: .video)
        description = c.decodeString(.description)
        directory = c.decodeString(.directory)
        sourceVersion = c.decodeString(.sourceVersion)
        people = c.decodeArray(NamedRef.self, forKey: .people)
        collections = c.decodeArray(NamedRef.self, forKey: .collections)
        versionGroup = try? c.decodeIfPresent(VideoVersionGroupDetail.self, forKey: .versionGroup)
        contentAnalysis = try? c.decodeIfPresent(VideoContentAnalysisView.self, forKey: .contentAnalysis)
        aiTagCandidates = c.decodeArray(AITagCandidateItem.self, forKey: .aiTagCandidates)
        bookmarks = c.decodeArray(VideoBookmark.self, forKey: .bookmarks)
        similar = c.decodeArray(VideoCard.self, forKey: .similar)
    }
}

struct VideoLocalInfo: Decodable, Sendable {
    let videoID: Int
    let path: String
    let directory: String
    let exists: Bool

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case path, directory, exists
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        path = c.decodeString(.path)
        directory = c.decodeString(.directory)
        exists = c.decodeBool(.exists)
    }
}
