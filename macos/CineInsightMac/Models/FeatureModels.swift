import Foundation

// MARK: - Explore & Short Feed

struct ExploreCard: Identifiable, Hashable, Sendable, Decodable {
    var id: String
    var entryID: Int
    var itemKey: String
    var itemID: Int
    var kind: String
    var title: String
    var width: Int
    var height: Int
    var duration: Double
    var isFavorite: Bool
    var thumbPath: String
    var mediaPath: String

    var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/\(kind)/\(itemID)" : thumbPath
    }
    var effectiveMediaPath: String {
        mediaPath.isEmpty ? "/api/ios/v1/media/\(kind)/\(itemID)" : mediaPath
    }
    var cleanTitle: String {
        let cleaned = MediaFormatting.cleanTitle(title)
        return cleaned.isEmpty ? (kind == "image" ? "照片 #\(itemID)" : "视频 #\(itemID)") : cleaned
    }
    var formattedDuration: String { MediaFormatting.durationString(seconds: duration) }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, width, height, duration
        case entryID = "entry_id"
        case itemKey = "item_key"
        case itemID = "item_id"
        case mediaID = "media_id"
        case isFavorite = "is_favorite"
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeString(.kind, default: "video")
        entryID = c.decodeInt(.entryID)
        let iid = c.decodeInt(.itemID)
        itemID = iid != 0 ? iid : c.decodeInt(.mediaID)
        let rk = c.decodeString(.itemKey)
        itemKey = rk.isEmpty ? "\(kind):\(itemID)" : rk
        let rid = c.decodeString(.id)
        id = rid.isEmpty ? itemKey : rid
        title = c.decodeString(.title)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        duration = c.decodeDouble(.duration)
        isFavorite = c.decodeBool(.isFavorite)
        thumbPath = c.decodeString(.thumbPath)
        mediaPath = c.decodeString(.mediaPath)
    }
}

struct ExploreResult: Decodable, Sendable {
    var sessionID: String
    var scope: String
    var total: Int
    var remaining: Int
    var items: [ExploreCard]

    enum CodingKeys: String, CodingKey {
        case scope, total, remaining, items
        case sessionID = "session_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = c.decodeString(.sessionID)
        scope = c.decodeString(.scope, default: "all")
        total = c.decodeInt(.total)
        remaining = c.decodeInt(.remaining)
        items = c.decodeArray(ExploreCard.self, forKey: .items)
    }
}

struct ShortFeedScope: Identifiable, Hashable, Sendable, Decodable {
    var id: String { key }
    var key: String
    var name: String
    var count: Int

    enum CodingKeys: String, CodingKey {
        case id, key, scope, name, label, count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = c.decodeString(.key)
        let s = c.decodeString(.scope)
        key = !k.isEmpty ? k : (!s.isEmpty ? s : c.decodeString(.id))
        let n = c.decodeString(.name)
        name = n.isEmpty ? c.decodeString(.label, default: key) : n
        count = c.decodeInt(.count)
    }
}

struct ShortFeedItem: Identifiable, Hashable, Sendable, Decodable {
    var id: String { itemKey }
    var itemKey: String
    var itemID: Int
    var kind: String
    var title: String
    var duration: Double
    var isFavorite: Bool
    var thumbPath: String
    var mediaPath: String

    var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/\(kind)/\(itemID)" : thumbPath
    }
    var effectiveMediaPath: String {
        mediaPath.isEmpty ? "/api/ios/v1/media/\(kind)/\(itemID)" : mediaPath
    }
    var cleanTitle: String {
        let cleaned = MediaFormatting.cleanTitle(title)
        return cleaned.isEmpty ? (kind == "image" ? "照片 #\(itemID)" : "视频 #\(itemID)") : cleaned
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, name, duration, favorite, favorited
        case mediaKind = "media_kind"
        case itemKey = "item_key"
        case itemID = "item_id"
        case mediaID = "media_id"
        case isFavorite = "is_favorite"
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = c.decodeString(.kind)
        kind = !k.isEmpty ? k : c.decodeString(.mediaKind, default: "video")
        let iid = c.decodeInt(.itemID)
        let mid = c.decodeInt(.mediaID)
        itemID = iid != 0 ? iid : (mid != 0 ? mid : c.decodeInt(.id))
        let rk = c.decodeString(.itemKey)
        itemKey = rk.isEmpty ? "\(kind):\(itemID)" : rk
        let t = c.decodeString(.title)
        title = t.isEmpty ? c.decodeString(.name) : t
        duration = c.decodeDouble(.duration)
        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite) || c.decodeBool(.favorited)
        thumbPath = c.decodeString(.thumbPath)
        mediaPath = c.decodeString(.mediaPath)
    }
}

// MARK: - Watchlist, Movie Charts, BT & Downloads

enum WatchlistKindOption: String, CaseIterable, Identifiable, Sendable {
    case movie = "movie"
    case tv = "tv"
    case anime = "anime"
    case show = "show"
    case av = "av"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .movie: return "电影"
        case .tv: return "剧集"
        case .anime: return "动画"
        case .show: return "综艺"
        case .av: return "AV"
        }
    }

    static func label(for raw: String) -> String {
        WatchlistKindOption(rawValue: raw)?.label ?? "电影"
    }

    static func looksLikeAVCode(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        if s.range(of: #"^[0-9]{0,4}[A-Za-z]{2,6}-[0-9]{3,5}$"#, options: .regularExpression) != nil {
            return true
        }
        return s.range(of: #"^FC2-?(?:PPV-?)?[0-9]{6,10}$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

struct WatchlistItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var title: String
    var originalTitle: String
    var kind: String
    var origin: String
    var year: Int
    var rating: Double
    var genres: String
    var credits: String
    var overview: String
    var enrichmentStatus: String
    var enrichmentError: String
    var hasPoster: Bool
    var inLibrary: Bool
    var linkedVideoID: Int?
    var createdAt: String

    var posterPath: String { "/api/ios/v1/thumb/watchlist/\(id)" }
    var kindLabel: String { WatchlistKindOption.label(for: kind) }

    enum CodingKeys: String, CodingKey {
        case id, title, kind, origin, year, rating, genres, credits, overview
        case originalTitle = "original_title"
        case sourceTitle = "source_title"
        case enrichmentStatus = "enrichment_status"
        case enrichmentError = "enrichment_error"
        case hasPoster = "has_poster"
        case inLibrary = "in_library"
        case linkedVideoID = "linked_video_id"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        title = c.decodeString(.title)
        let o = c.decodeString(.originalTitle)
        originalTitle = o.isEmpty ? c.decodeString(.sourceTitle) : o
        kind = c.decodeString(.kind, default: "movie")
        origin = c.decodeString(.origin)
        year = c.decodeInt(.year)
        rating = c.decodeDouble(.rating)
        genres = c.decodeString(.genres)
        credits = c.decodeString(.credits)
        overview = c.decodeString(.overview)
        enrichmentStatus = c.decodeString(.enrichmentStatus, default: "pending")
        enrichmentError = c.decodeString(.enrichmentError)
        hasPoster = c.decodeBool(.hasPoster)
        inLibrary = c.decodeBool(.inLibrary)
        linkedVideoID = c.decodeOptionalInt(.linkedVideoID)
        createdAt = c.decodeString(.createdAt)
    }
}

struct WatchlistResponse: Decodable, Sendable {
    var items: [WatchlistItem]
    var total: Int

    enum CodingKeys: String, CodingKey {
        case items, entries, total
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(WatchlistItem.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(WatchlistItem.self, forKey: .entries) : primary
        total = c.decodeInt(.total, default: items.count)
    }
}

struct MovieChartItem: Identifiable, Hashable, Sendable, Decodable {
    var id: String { doubanID.isEmpty ? title : doubanID }
    var doubanID: String
    var title: String
    var originalTitle: String
    var cardSubtitle: String
    var releaseDate: String
    var releaseScope: String
    var rating: Double
    var ratingCount: Int
    var hasPoster: Bool
    var mark: String
    var detailStatus: String
    var detailError: String

    var posterPath: String { "/api/ios/v1/thumb/chart/\(doubanID)" }

    enum CodingKeys: String, CodingKey {
        case title, rating, mark
        case doubanID = "douban_id"
        case originalTitle = "original_title"
        case cardSubtitle = "card_subtitle"
        case releaseDate = "release_date"
        case releaseScope = "release_scope"
        case ratingCount = "rating_count"
        case hasPoster = "has_poster"
        case detailStatus = "detail_status"
        case detailError = "detail_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doubanID = c.decodeString(.doubanID)
        title = c.decodeString(.title)
        originalTitle = c.decodeString(.originalTitle)
        cardSubtitle = c.decodeString(.cardSubtitle)
        releaseDate = c.decodeString(.releaseDate)
        releaseScope = c.decodeString(.releaseScope)
        rating = c.decodeDouble(.rating)
        ratingCount = c.decodeInt(.ratingCount)
        hasPoster = c.decodeBool(.hasPoster)
        mark = c.decodeString(.mark)
        detailStatus = c.decodeString(.detailStatus)
        detailError = c.decodeString(.detailError)
    }
}

struct MovieChartCacheInfo: Decodable, Sendable, Equatable {
    var lastRefreshedAt: String
    var lastFailure: String
    var refreshing: Bool

    enum CodingKeys: String, CodingKey {
        case lastRefreshedAt = "last_refreshed_at"
        case lastFailure = "last_failure"
        case refreshing
    }

    init(lastRefreshedAt: String = "", lastFailure: String = "", refreshing: Bool = false) {
        self.lastRefreshedAt = lastRefreshedAt
        self.lastFailure = lastFailure
        self.refreshing = refreshing
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastRefreshedAt = c.decodeString(.lastRefreshedAt)
        lastFailure = c.decodeString(.lastFailure)
        refreshing = c.decodeBool(.refreshing)
    }
}

struct MovieChartBackfillInfo: Decodable, Sendable, Equatable {
    var pending: Int
    var total: Int

    enum CodingKeys: String, CodingKey { case pending, total }

    init(pending: Int = 0, total: Int = 0) {
        self.pending = pending
        self.total = total
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pending = c.decodeInt(.pending)
        total = c.decodeInt(.total)
    }
}

struct MovieChartsResponse: Decodable, Sendable {
    var year: Int
    var availableYears: [Int]
    var sort: String
    var page: Int
    var pageSize: Int
    var hasMore: Bool
    var total: Int
    var items: [MovieChartItem]
    var cache: MovieChartCacheInfo
    var backfill: MovieChartBackfillInfo

    var totalPages: Int {
        max(1, Int(ceil(Double(total) / Double(max(1, pageSize)))))
    }

    enum CodingKeys: String, CodingKey {
        case year, sort, page, total, items, cache, backfill
        case availableYears = "available_years"
        case pageSize = "page_size"
        case hasMore = "has_more"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        year = c.decodeInt(.year)
        availableYears = c.decodeArray(Int.self, forKey: .availableYears)
        sort = c.decodeString(.sort, default: "release")
        page = c.decodeInt(.page, default: 1)
        items = c.decodeArray(MovieChartItem.self, forKey: .items)
        total = c.decodeInt(.total, default: items.count)
        let ps = c.decodeInt(.pageSize, default: 20)
        pageSize = ps > 0 ? ps : 20
        hasMore = c.decodeBool(.hasMore, default: page * pageSize < total)
        cache = (try? c.decodeIfPresent(MovieChartCacheInfo.self, forKey: .cache)) ?? MovieChartCacheInfo()
        backfill = (try? c.decodeIfPresent(MovieChartBackfillInfo.self, forKey: .backfill)) ?? MovieChartBackfillInfo()
    }
}

struct WatchedMovieCard: Identifiable, Hashable, Sendable, Decodable {
    var id: String { doubanID }
    var doubanID: String
    var title: String
    var hasPoster: Bool
    var markedAt: String

    var posterPath: String { "/api/ios/v1/thumb/chart/\(doubanID)" }

    enum CodingKeys: String, CodingKey {
        case doubanID = "douban_id"
        case title
        case hasPoster = "has_poster"
        case markedAt = "marked_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doubanID = c.decodeString(.doubanID)
        title = c.decodeString(.title)
        hasPoster = c.decodeBool(.hasPoster)
        markedAt = c.decodeString(.markedAt)
    }
}

struct WatchedMovieYearGroupItem: Identifiable, Sendable, Decodable {
    var id: Int { year }
    var year: Int
    var items: [WatchedMovieCard]

    enum CodingKeys: String, CodingKey { case year, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        year = c.decodeInt(.year)
        items = c.decodeArray(WatchedMovieCard.self, forKey: .items)
    }
}

struct WatchedMoviesResponse: Decodable, Sendable {
    var movies: [WatchedMovieYearGroupItem]
    enum CodingKeys: String, CodingKey { case movies }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        movies = c.decodeArray(WatchedMovieYearGroupItem.self, forKey: .movies)
    }
}

struct BTIndexerInfo: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var name: String
    var enabled: Bool

    enum CodingKeys: String, CodingKey { case id, name, enabled }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        enabled = c.decodeBool(.enabled, default: true)
    }
}

private struct GoBTConnDTO: Decodable {
    let enabled: Bool
    let prowlarrBase: String
    let qbBase: String
    enum CodingKeys: String, CodingKey {
        case enabled
        case prowlarrBase = "prowlarr_base"
        case qbBase = "qb_base"
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.decodeBool(.enabled)
        prowlarrBase = c.decodeString(.prowlarrBase)
        qbBase = c.decodeString(.qbBase)
    }
}

struct BTStatusResponse: Decodable, Sendable {
    var ready: Bool
    var enabled: Bool
    var indexers: [BTIndexerInfo]
    var error: String

    enum CodingKeys: String, CodingKey {
        case ready, connection, indexers, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ready = c.decodeBool(.ready)
        let conn = try? c.decodeIfPresent(GoBTConnDTO.self, forKey: .connection)
        enabled = conn?.enabled ?? ready
        indexers = c.decodeArray(BTIndexerInfo.self, forKey: .indexers)
        error = c.decodeString(.error)
    }
}

struct BTSearchResult: Identifiable, Hashable, Sendable, Decodable {
    var id: String { token }
    var token: String
    var title: String
    var indexerName: String
    var sizeBytes: Int64
    var seeders: Int
    var leechers: Int
    var publishDate: String
    var alreadyInLibrary: Bool

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case token, title, size, seeders, leechers, indexer
        case resultToken = "result_token"
        case indexerName = "indexer_name"
        case sizeBytes = "size_bytes"
        case publishDate = "publish_date"
        case publishTime = "publish_time"
        case alreadyInLibrary = "already_in_library"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let t = c.decodeString(.token)
        token = t.isEmpty ? c.decodeString(.resultToken) : t
        title = c.decodeString(.title)
        let idx = c.decodeString(.indexerName)
        indexerName = idx.isEmpty ? c.decodeString(.indexer) : idx
        let sz = c.decodeInt64(.sizeBytes)
        sizeBytes = sz > 0 ? sz : c.decodeInt64(.size)
        seeders = c.decodeInt(.seeders)
        leechers = c.decodeInt(.leechers)
        let pd = c.decodeString(.publishDate)
        publishDate = pd.isEmpty ? c.decodeString(.publishTime) : pd
        alreadyInLibrary = c.decodeBool(.alreadyInLibrary)
    }
}

struct BTSearchResponse: Decodable, Sendable {
    var items: [BTSearchResult]

    enum CodingKeys: String, CodingKey { case items, resources }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(BTSearchResult.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(BTSearchResult.self, forKey: .resources) : primary
    }
}

struct BTResourceFile: Identifiable, Hashable, Sendable, Decodable {
    var id: String
    var name: String
    var sizeBytes: Int64
    var index: Int

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case id, name, size, index
        case sizeBytes = "size_bytes"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.decodeString(.name)
        index = c.decodeInt(.index)
        let rid = c.decodeString(.id)
        id = rid.isEmpty ? "\(index)_\(name)" : rid
        let sz = c.decodeInt64(.sizeBytes)
        sizeBytes = sz > 0 ? sz : c.decodeInt64(.size)
    }
}

struct BTResourceDetail: Decodable, Sendable {
    var token: String
    var title: String
    var indexerName: String
    var sizeBytes: Int64
    var seeders: Int
    var leechers: Int
    var overview: String
    var files: [BTResourceFile]

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case token, title, size, seeders, leechers, overview, description, files
        case indexerName = "indexer_name"
        case sizeBytes = "size_bytes"
        case mediaInfo = "media_info"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = c.decodeString(.token)
        title = c.decodeString(.title)
        indexerName = c.decodeString(.indexerName)
        let sz = c.decodeInt64(.sizeBytes)
        sizeBytes = sz > 0 ? sz : c.decodeInt64(.size)
        seeders = c.decodeInt(.seeders)
        leechers = c.decodeInt(.leechers)
        let ov = c.decodeString(.overview)
        if !ov.isEmpty {
            overview = ov
        } else {
            let desc = c.decodeString(.description)
            let mi = c.decodeString(.mediaInfo)
            overview = [desc, mi].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        files = c.decodeArray(BTResourceFile.self, forKey: .files)
    }
}

struct BTTaskItem: Identifiable, Hashable, Sendable, Decodable {
    var id: String
    var title: String
    var status: String
    var progress: Double
    var sizeBytes: Int64
    var downloadedBytes: Int64
    var downloadSpeedBytes: Int64
    var error: String
    var revision: UInt64

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }
    var formattedSpeed: String { MediaFormatting.speedString(bytesPerSecond: downloadSpeedBytes) }

    enum CodingKeys: String, CodingKey {
        case id, token, title, status, stage, progress, size, error, revision
        case remoteState = "remote_state"
        case sizeBytes = "size_bytes"
        case totalBytes = "total_bytes"
        case selectedBytes = "selected_bytes"
        case downloadedBytes = "downloaded_bytes"
        case downloadSpeedBytes = "download_speed_bytes"
        case errorCode = "error_code"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rid = c.decodeString(.id)
        id = rid.isEmpty ? c.decodeString(.token) : rid
        title = c.decodeString(.title)
        let s = c.decodeString(.status)
        let st = c.decodeString(.stage)
        status = !s.isEmpty ? s : (!st.isEmpty ? st : c.decodeString(.remoteState, default: "pending"))
        progress = c.decodeDouble(.progress)
        let sz = c.decodeInt64(.sizeBytes)
        let tb = c.decodeInt64(.totalBytes)
        let sb = c.decodeInt64(.selectedBytes)
        sizeBytes = sz > 0 ? sz : (tb > 0 ? tb : (sb > 0 ? sb : c.decodeInt64(.size)))
        downloadedBytes = c.decodeInt64(.downloadedBytes)
        downloadSpeedBytes = c.decodeInt64(.downloadSpeedBytes)
        let e = c.decodeString(.error)
        error = e.isEmpty ? c.decodeString(.errorCode) : e
        revision = c.decodeUInt64(.revision)
    }
}

struct BrowserDownloadItem: Identifiable, Hashable, Sendable, Decodable {
    var id: String
    var title: String
    var status: String
    var progress: Double
    var sizeBytes: Int64
    var speedBytes: Int64
    var error: String

    enum CodingKeys: String, CodingKey {
        case id, title, filename, status, state, progress, error
        case sizeBytes = "size_bytes"
        case speedBytes = "speed_bytes"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeString(.id)
        let t = c.decodeString(.title)
        title = t.isEmpty ? c.decodeString(.filename) : t
        let s = c.decodeString(.status)
        status = s.isEmpty ? c.decodeString(.state) : s
        progress = c.decodeDouble(.progress)
        sizeBytes = c.decodeInt64(.sizeBytes)
        speedBytes = c.decodeInt64(.speedBytes)
        error = c.decodeString(.error)
    }
}

struct DownloadsResponse: Decodable, Sendable {
    var btTasks: [BTTaskItem]
    var browserTasks: [BrowserDownloadItem]

    enum CodingKeys: String, CodingKey {
        case btTasks = "bt_tasks"
        case browserTasks = "browser_tasks"
        case browserDownloads = "browser_downloads"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        btTasks = c.decodeArray(BTTaskItem.self, forKey: .btTasks)
        let primary = c.decodeArray(BrowserDownloadItem.self, forKey: .browserTasks)
        browserTasks = primary.isEmpty ? c.decodeArray(BrowserDownloadItem.self, forKey: .browserDownloads) : primary
    }
}

// MARK: - Tasks, Inbox & Trash

struct BackgroundTaskItem: Identifiable, Hashable, Sendable, Decodable {
    var id: String
    var key: String
    var name: String
    var status: String
    var progress: Double
    var processed: Int
    var total: Int
    var message: String
    var waitReason: String
    var cancellable: Bool
    var retryable: Bool

    var isRunning: Bool { ["running", "queued", "waiting", "active"].contains(status.lowercased()) }

    var statusLabel: String {
        switch status.lowercased() {
        case "running", "active": return "运行中"
        case "queued": return "排队中"
        case "waiting": return "等待空闲"
        case "completed", "done", "succeeded": return "已完成"
        case "failed", "error": return "失败"
        case "cancelled", "canceled": return "已取消"
        case "idle": return "空闲"
        default: return status
        }
    }

    private struct TaskProgressDTO: Decodable {
        let done: Int
        let total: Int
        enum CodingKeys: String, CodingKey { case done, total }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            done = c.decodeInt(.done)
            total = c.decodeInt(.total)
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, key, name, title, status, state, progress, processed, total, message, cancellable, retryable, actions
        case taskKey = "task_key"
        case waitReason = "wait_reason"
        case gateReason = "gate_reason"
    }

    static func displayName(for key: String) -> String {
        switch key {
        case "technical", "technical_backfill": return "技术信息探测"
        case "phash": return "视频近重复指纹"
        case "image_phash": return "照片近重复指纹"
        case "local_metadata": return "本地元数据补全"
        case "semantic", "semantic_index": return "视频语义索引"
        case "content_analysis": return "视频内容分析"
        case "ai_tagging": return "AI 视频打标"
        case "image_ai_tagging": return "AI 图片打标"
        case "image_jxl": return "照片无损 JXL 瘦身"
        case "cleanup": return "视频重复分析"
        case "image_cleanup": return "照片重复分析"
        case "face", "face_analysis": return "人脸识别分析"
        case "scene_index": return "场景视觉索引"
        case "subtitle": return "字幕识别与翻译"
        case "enhancement": return "视频画质超分"
        case "backup": return "数据库备份"
        default: return key
        }
    }

    init(key: String, status: String = "running") {
        self.id = key
        self.key = key
        self.name = Self.displayName(for: key)
        self.status = status
        self.progress = 0
        self.processed = 0
        self.total = 0
        self.message = ""
        self.waitReason = ""
        self.cancellable = true
        self.retryable = false
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = c.decodeString(.key)
        let tk = c.decodeString(.taskKey)
        let rawID = c.decodeString(.id)
        key = !k.isEmpty ? k : (!tk.isEmpty ? tk : rawID)
        id = rawID.isEmpty ? key : rawID
        let rawName = c.decodeString(.name)
        let rawTitle = c.decodeString(.title)
        name = !rawName.isEmpty ? rawName : (!rawTitle.isEmpty ? rawTitle : Self.displayName(for: key))
        let s = c.decodeString(.status)
        status = !s.isEmpty ? s : c.decodeString(.state, default: "idle")
        if let p = try? c.decodeIfPresent(TaskProgressDTO.self, forKey: .progress) {
            processed = p.done
            total = p.total
            progress = p.total > 0 ? min(1, max(0, Double(p.done) / Double(p.total))) : 0
        } else {
            progress = c.decodeDouble(.progress)
            processed = c.decodeInt(.processed)
            total = c.decodeInt(.total)
        }
        message = c.decodeString(.message)
        let wr = c.decodeString(.waitReason)
        waitReason = wr.isEmpty ? c.decodeString(.gateReason) : wr
        let acts = c.decodeArray(String.self, forKey: .actions)
        cancellable = c.decodeBool(.cancellable) || acts.contains("cancel")
        retryable = c.decodeBool(.retryable) || acts.contains("run_now") || acts.contains("retry")
    }
}

private struct TaskSnapshotDTO: Decodable {
    let items: [BackgroundTaskItem]
    enum CodingKeys: String, CodingKey { case items }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(BackgroundTaskItem.self, forKey: .items)
    }
}

struct TasksResponse: Decodable, Sendable {
    var activeCount: Int
    var tasks: [BackgroundTaskItem]

    enum CodingKeys: String, CodingKey {
        case tasks, items, snapshot
        case activeCount = "active_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(BackgroundTaskItem.self, forKey: .tasks)
        if !primary.isEmpty {
            tasks = primary
        } else {
            let alt = c.decodeArray(BackgroundTaskItem.self, forKey: .items)
            if !alt.isEmpty {
                tasks = alt
            } else if let snap = try? c.decodeIfPresent(TaskSnapshotDTO.self, forKey: .snapshot) {
                tasks = snap.items
            } else {
                tasks = []
            }
        }
        activeCount = c.decodeInt(.activeCount, default: tasks.filter(\.isRunning).count)
    }
}

struct InboxResponse: Decodable, Sendable {
    var pendingAITags: [AITagCandidateItem]
    var pendingImageAITags: [ImageAITagCandidateItem]
    var videoPendingTotal: Int
    var imagePendingTotal: Int
    var pendingTotal: Int

    enum CodingKeys: String, CodingKey {
        case pendingAITags = "pending_ai_tags"
        case pendingImageAITags = "pending_image_ai_tags"
        case videoPendingTotal = "video_pending_total"
        case imagePendingTotal = "image_pending_total"
        case pendingTotal = "pending_total"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let videoItems = c.decodeArray(AITagCandidateItem.self, forKey: .pendingAITags)
        let imageItems = c.decodeArray(ImageAITagCandidateItem.self, forKey: .pendingImageAITags)
        pendingAITags = videoItems
        pendingImageAITags = imageItems
        let vTotal = c.decodeInt(.videoPendingTotal, default: videoItems.count)
        let iTotal = c.decodeInt(.imagePendingTotal, default: imageItems.count)
        videoPendingTotal = vTotal
        imagePendingTotal = iTotal
        pendingTotal = c.decodeInt(.pendingTotal, default: vTotal + iTotal)
    }
}

struct TrashItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var kind: String
    var title: String
    var path: String
    var size: Int64
    var deletedAt: String

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, name, path, size
        case videoName = "video_name"
        case imageName = "image_name"
        case originalPath = "original_path"
        case fileSize = "file_size"
        case deletedAt = "deleted_at"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        kind = c.decodeString(.kind, default: "video")
        let t = c.decodeString(.title)
        let n = c.decodeString(.name)
        let vn = c.decodeString(.videoName)
        let imn = c.decodeString(.imageName)
        title = !t.isEmpty ? t : (!n.isEmpty ? n : (!vn.isEmpty ? vn : imn))
        let p = c.decodeString(.path)
        path = p.isEmpty ? c.decodeString(.originalPath) : p
        let s = c.decodeInt64(.size)
        size = s > 0 ? s : c.decodeInt64(.fileSize)
        let d = c.decodeString(.deletedAt)
        deletedAt = d.isEmpty ? c.decodeString(.createdAt) : d
    }
}

struct TrashResponse: Decodable, Sendable {
    var items: [TrashItem]
    var total: Int

    enum CodingKeys: String, CodingKey { case items, total }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(TrashItem.self, forKey: .items)
        total = c.decodeInt(.total, default: items.count)
    }
}

// MARK: - Settings, AI Routing/Probe, Directories, Pairing & Backups

struct AICapabilitySlotStatus: Decodable, Sendable, Hashable {
    var slot: String
    var available: Bool
    var provider: String
    var model: String
    var reason: String

    enum CodingKeys: String, CodingKey { case slot, available, provider, model, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slot = c.decodeString(.slot)
        available = c.decodeBool(.available)
        provider = c.decodeString(.provider)
        model = c.decodeString(.model)
        reason = c.decodeString(.reason)
    }
}

struct AIRoutingStatus: Decodable, Sendable, Hashable {
    var vision: AICapabilitySlotStatus?
    var text: AICapabilitySlotStatus?
    var embedding: AICapabilitySlotStatus?
    var outputLanguage: String

    enum CodingKeys: String, CodingKey {
        case vision, text, embedding
        case outputLanguage = "output_language"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        vision = try? c.decodeIfPresent(AICapabilitySlotStatus.self, forKey: .vision)
        text = try? c.decodeIfPresent(AICapabilitySlotStatus.self, forKey: .text)
        embedding = try? c.decodeIfPresent(AICapabilitySlotStatus.self, forKey: .embedding)
        outputLanguage = c.decodeString(.outputLanguage, default: "zh-CN")
    }
}

struct AIConnectionProbeResult: Decodable, Sendable {
    var ok: Bool
    var slot: String
    var provider: String
    var model: String
    var latencyMs: Int64
    var reply: String
    var message: String

    enum CodingKeys: String, CodingKey {
        case ok, slot, provider, model, reply, message
        case latencyMs = "latency_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok)
        slot = c.decodeString(.slot)
        provider = c.decodeString(.provider)
        model = c.decodeString(.model)
        latencyMs = c.decodeInt64(.latencyMs)
        reply = c.decodeString(.reply)
        message = c.decodeString(.message)
    }
}

struct AppSettingsModel: Decodable, Sendable {
    var desktopPlayer: String
    var jellyfinEnabled: Bool
    var jellyfinPort: Int
    var autoScanOnStartup: Bool
    var libraryWatchEnabled: Bool
    var playbackResumeMode: String
    var aiTaggingBaseURL: String
    var aiTaggingAPIKey: String
    var aiTaggingModel: String
    var contentAnalysisEnabled: Bool
    var aiTaggingSuggestNewTags: Bool
    var contentAnalysisQualityTier: String
    var aiOutputLanguage: String
    var shortFeedEnabled: Bool
    var videoQAEnabled: Bool

    enum CodingKeys: String, CodingKey {
        case desktopPlayer = "desktop_player"
        case jellyfinEnabled = "jellyfin_enabled"
        case jellyfinPort = "jellyfin_port"
        case autoScanOnStartup = "auto_scan_on_startup"
        case libraryWatchEnabled = "library_watch_enabled"
        case playbackResumeMode = "playback_resume_mode"
        case aiTaggingBaseURL = "ai_tagging_base_url"
        case aiTaggingAPIKey = "ai_tagging_api_key"
        case aiTaggingModel = "ai_tagging_model"
        case contentAnalysisEnabled = "content_analysis_enabled"
        case aiTaggingSuggestNewTags = "ai_tagging_suggest_new_tags"
        case contentAnalysisQualityTier = "content_analysis_quality_tier"
        case aiOutputLanguage = "ai_output_language"
        case shortFeedEnabled = "short_feed_enabled"
        case videoQAEnabled = "video_qa_enabled"
    }

    init() {
        desktopPlayer = ""
        jellyfinEnabled = false
        jellyfinPort = 8096
        autoScanOnStartup = false
        libraryWatchEnabled = false
        playbackResumeMode = "resume"
        aiTaggingBaseURL = ""
        aiTaggingAPIKey = ""
        aiTaggingModel = ""
        contentAnalysisEnabled = false
        aiTaggingSuggestNewTags = false
        contentAnalysisQualityTier = "balanced"
        aiOutputLanguage = "zh-CN"
        shortFeedEnabled = false
        videoQAEnabled = false
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        desktopPlayer = c.decodeString(.desktopPlayer)
        jellyfinEnabled = c.decodeBool(.jellyfinEnabled)
        jellyfinPort = c.decodeInt(.jellyfinPort, default: 8096)
        autoScanOnStartup = c.decodeBool(.autoScanOnStartup)
        libraryWatchEnabled = c.decodeBool(.libraryWatchEnabled)
        playbackResumeMode = c.decodeString(.playbackResumeMode, default: "resume")
        aiTaggingBaseURL = c.decodeString(.aiTaggingBaseURL)
        aiTaggingAPIKey = c.decodeString(.aiTaggingAPIKey)
        aiTaggingModel = c.decodeString(.aiTaggingModel)
        contentAnalysisEnabled = c.decodeBool(.contentAnalysisEnabled)
        aiTaggingSuggestNewTags = c.decodeBool(.aiTaggingSuggestNewTags)
        let tier = c.decodeString(.contentAnalysisQualityTier)
        contentAnalysisQualityTier = tier.isEmpty ? "balanced" : tier
        let lang = c.decodeString(.aiOutputLanguage)
        aiOutputLanguage = lang.isEmpty ? "zh-CN" : lang
        shortFeedEnabled = c.decodeBool(.shortFeedEnabled)
        videoQAEnabled = c.decodeBool(.videoQAEnabled)
    }
}

struct IOSPairingInfo: Decodable, Sendable {
    var enabled: Bool
    var running: Bool
    var port: Int
    var host: String
    var lanHosts: [String]
    var serverName: String
    var fingerprint: String
    var pairingURI: String
    var qrCode: String
    var pinSet: Bool
    var error: String

    enum CodingKeys: String, CodingKey {
        case enabled, running, port, host, fingerprint, error
        case lanHosts = "lan_hosts"
        case serverName = "server_name"
        case pairingURI = "pairing_uri"
        case qrCode = "qr_code"
        case pinSet = "pin_set"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.decodeBool(.enabled)
        running = c.decodeBool(.running)
        port = c.decodeInt(.port, default: 18445)
        host = c.decodeString(.host)
        lanHosts = c.decodeArray(String.self, forKey: .lanHosts)
        serverName = c.decodeString(.serverName)
        fingerprint = c.decodeString(.fingerprint)
        pairingURI = c.decodeString(.pairingURI)
        qrCode = c.decodeString(.qrCode)
        pinSet = c.decodeBool(.pinSet)
        error = c.decodeString(.error)
    }
}

struct BackupFileItem: Identifiable, Hashable, Sendable, Decodable {
    var id: String { name }
    var name: String
    var size: Int64
    var createdAt: String
    var fingerprint: String
    var legacy: Bool
    var manifestError: String

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }

    enum CodingKeys: String, CodingKey {
        case name, size, fingerprint, legacy
        case createdAt = "created_at"
        case manifestError = "manifest_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.decodeString(.name)
        size = c.decodeInt64(.size)
        createdAt = c.decodeString(.createdAt)
        fingerprint = c.decodeString(.fingerprint)
        legacy = c.decodeBool(.legacy)
        manifestError = c.decodeString(.manifestError)
    }
}

struct DatabaseStatusInfo: Decodable, Sendable {
    var backend: String
    var backups: [BackupFileItem]

    enum CodingKeys: String, CodingKey { case backend, backups }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backend = c.decodeString(.backend, default: "sqlite")
        backups = c.decodeArray(BackupFileItem.self, forKey: .backups)
    }
}

struct SettingsPayload: Decodable, Sendable {
    var settings: AppSettingsModel
    var routing: AIRoutingStatus?
    var pairing: IOSPairingInfo?
    var database: DatabaseStatusInfo?

    enum CodingKeys: String, CodingKey { case settings, routing, pairing, database }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = (try? c.decode(AppSettingsModel.self, forKey: .settings)) ?? AppSettingsModel()
        routing = try? c.decodeIfPresent(AIRoutingStatus.self, forKey: .routing)
        pairing = try? c.decodeIfPresent(IOSPairingInfo.self, forKey: .pairing)
        database = try? c.decodeIfPresent(DatabaseStatusInfo.self, forKey: .database)
    }
}

struct ScanDirectoryItem: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var path: String
    var alias: String
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, path, alias
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        path = c.decodeString(.path)
        alias = c.decodeString(.alias)
        createdAt = c.decodeString(.createdAt)
    }
}

struct DirectoriesResponse: Decodable, Sendable {
    var videoDirectories: [ScanDirectoryItem]
    var imageDirectories: [ScanDirectoryItem]

    enum CodingKeys: String, CodingKey {
        case videoDirectories = "video_directories"
        case imageDirectories = "image_directories"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoDirectories = c.decodeArray(ScanDirectoryItem.self, forKey: .videoDirectories)
        imageDirectories = c.decodeArray(ScanDirectoryItem.self, forKey: .imageDirectories)
    }
}

struct FSBrowseEntry: Identifiable, Hashable, Sendable, Decodable {
    var id: String { path }
    var name: String
    var path: String
}

struct FSBrowseResponse: Decodable, Sendable {
    var currentPath: String
    var parentPath: String
    var entries: [FSBrowseEntry]

    enum CodingKeys: String, CodingKey {
        case currentPath = "current_path"
        case parentPath = "parent_path"
        case entries
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentPath = c.decodeString(.currentPath)
        parentPath = c.decodeString(.parentPath)
        entries = c.decodeArray(FSBrowseEntry.self, forKey: .entries)
    }
}

struct BackupsResponse: Decodable, Sendable {
    var ok: Bool
    var backups: [BackupFileItem]

    enum CodingKeys: String, CodingKey { case ok, backups }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
        backups = c.decodeArray(BackupFileItem.self, forKey: .backups)
    }
}

// MARK: - SSE Events

struct MediaStateEvent: Decodable, Sendable {
    let seq: UInt64
    let kind: String
    let action: String
    let ids: [Int]
    let removedIDs: [Int]

    enum CodingKeys: String, CodingKey {
        case seq, kind, action, ids
        case removedIDs = "removed_ids"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = c.decodeUInt64(.seq)
        kind = c.decodeString(.kind)
        action = c.decodeString(.action)
        ids = c.decodeArray(Int.self, forKey: .ids)
        removedIDs = c.decodeArray(Int.self, forKey: .removedIDs)
    }
}

struct TasksSSEEvent: Decodable, Sendable {
    let activeCount: Int

    enum CodingKeys: String, CodingKey {
        case activeCount = "active_count"
        case running
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let running = c.decodeArray(String.self, forKey: .running)
        activeCount = c.decodeInt(.activeCount, default: running.count)
    }
}

// MARK: - Interactive Video QA

struct VideoQAPreparation: Decodable, Sendable, Equatable {
    var videoID: Int
    var title: String
    var durationMs: Int64
    var sourceVersion: String
    var canAsk: Bool
    var unavailableReason: String
    var contextMode: String
    var hasSavedAnalysis: Bool
    var analysisStale: Bool
    var analysisFingerprint: String
    var subtitleFingerprint: String
    var eventCount: Int
    var subtitleSegmentCount: Int
    var provider: String
    var model: String
    var providerRevision: String
    var visionZoomAvailable: Bool
    var visionModel: String
    var visionRevision: String

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case title
        case durationMs = "duration_ms"
        case sourceVersion = "source_version"
        case canAsk = "can_ask"
        case unavailableReason = "unavailable_reason"
        case contextMode = "context_mode"
        case hasSavedAnalysis = "has_saved_analysis"
        case analysisStale = "analysis_stale"
        case analysisFingerprint = "analysis_fingerprint"
        case subtitleFingerprint = "subtitle_fingerprint"
        case eventCount = "event_count"
        case subtitleSegmentCount = "subtitle_segment_count"
        case provider, model
        case providerRevision = "provider_revision"
        case visionZoomAvailable = "vision_zoom_available"
        case visionModel = "vision_model"
        case visionRevision = "vision_revision"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        title = c.decodeString(.title)
        durationMs = c.decodeInt64(.durationMs)
        sourceVersion = c.decodeString(.sourceVersion)
        canAsk = c.decodeBool(.canAsk)
        unavailableReason = c.decodeString(.unavailableReason)
        contextMode = c.decodeString(.contextMode)
        hasSavedAnalysis = c.decodeBool(.hasSavedAnalysis)
        analysisStale = c.decodeBool(.analysisStale)
        analysisFingerprint = c.decodeString(.analysisFingerprint)
        subtitleFingerprint = c.decodeString(.subtitleFingerprint)
        eventCount = c.decodeInt(.eventCount)
        subtitleSegmentCount = c.decodeInt(.subtitleSegmentCount)
        provider = c.decodeString(.provider)
        model = c.decodeString(.model)
        providerRevision = c.decodeString(.providerRevision)
        visionZoomAvailable = c.decodeBool(.visionZoomAvailable)
        visionModel = c.decodeString(.visionModel)
        visionRevision = c.decodeString(.visionRevision)
    }
}

struct VideoQACitation: Identifiable, Hashable, Sendable, Decodable {
    var id: String { "\(refType)-\(refID)-\(startMs)-\(endMs)" }
    var refType: String
    var refID: Int
    var startMs: Int64
    var endMs: Int64
    var label: String
    var clamped: Bool
    var frameURL: String

    var formattedStart: String { MediaFormatting.durationString(milliseconds: startMs) }
    var jumpSeconds: Double { Double(max(0, startMs)) / 1000.0 }

    enum CodingKeys: String, CodingKey {
        case refType = "ref_type"
        case refID = "ref_id"
        case startMs = "start_ms"
        case endMs = "end_ms"
        case label, clamped
        case frameURL = "frame_url"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        refType = c.decodeString(.refType)
        refID = c.decodeInt(.refID)
        startMs = c.decodeInt64(.startMs)
        endMs = c.decodeInt64(.endMs)
        label = c.decodeString(.label)
        clamped = c.decodeBool(.clamped)
        frameURL = c.decodeString(.frameURL)
    }
}

struct VideoQAToolStep: Identifiable, Hashable, Sendable, Decodable {
    var id: String { "\(tool)-\(summary)-\(count)-\(durationMs)" }
    var tool: String
    var summary: String
    var count: Int
    var durationMs: Int64

    var chipLabel: String {
        switch tool {
        case "search_subtitles":
            return count > 0 ? "检索字幕 \(count) 条" : "检索字幕"
        case "list_timeline_events":
            return count > 0 ? "时间线 \(count) 幕" : "时间线"
        case "inspect_video_frames":
            return count > 0 ? "抽检画面 \(count) 帧" : "抽检画面"
        case "get_video_overview":
            return "影片概览"
        default:
            return summary.isEmpty ? tool : summary
        }
    }

    var systemIcon: String {
        switch tool {
        case "search_subtitles": return "text.magnifyingglass"
        case "list_timeline_events": return "list.bullet.rectangle"
        case "inspect_video_frames": return "eye"
        case "get_video_overview": return "doc.text"
        default: return "wrench"
        }
    }

    enum CodingKeys: String, CodingKey {
        case tool, summary, count
        case durationMs = "duration_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = c.decodeString(.tool)
        summary = c.decodeString(.summary)
        count = c.decodeInt(.count)
        durationMs = c.decodeInt64(.durationMs)
    }
}

struct VideoQAAnswer: Identifiable, Sendable, Decodable {
    var id: String { turnID.isEmpty ? requestID : turnID }
    var requestID: String
    var sessionID: String
    var turnID: String
    var videoID: Int
    var sourceVersion: String
    var answer: String
    var grounded: Bool
    var citations: [VideoQACitation]
    var toolSteps: [VideoQAToolStep]
    var usedVisualZoom: Bool
    var visualFramesSent: Int
    var model: String
    var notices: [String]

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case sessionID = "session_id"
        case turnID = "turn_id"
        case videoID = "video_id"
        case sourceVersion = "source_version"
        case answer, grounded, citations
        case toolSteps = "tool_steps"
        case usedVisualZoom = "used_visual_zoom"
        case visualFramesSent = "visual_frames_sent"
        case model, notices
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = c.decodeString(.requestID)
        sessionID = c.decodeString(.sessionID)
        turnID = c.decodeString(.turnID)
        videoID = c.decodeInt(.videoID)
        sourceVersion = c.decodeString(.sourceVersion)
        answer = c.decodeString(.answer)
        grounded = c.decodeBool(.grounded)
        citations = c.decodeArray(VideoQACitation.self, forKey: .citations)
        toolSteps = c.decodeArray(VideoQAToolStep.self, forKey: .toolSteps)
        usedVisualZoom = c.decodeBool(.usedVisualZoom)
        visualFramesSent = c.decodeInt(.visualFramesSent)
        model = c.decodeString(.model)
        notices = c.decodeArray(String.self, forKey: .notices)
    }
}

// MARK: - Duplicate & Redundancy Cleanup

enum CleanupCategory: String, CaseIterable, Identifiable, Sendable {
    case exact = "exact"
    case near = "near"
    case sameSource = "same_source"
    case clip = "clip"
    case short = "short"
    case low = "low"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .exact: return "精确重复"
        case .near: return "近似重复"
        case .sameSource: return "同源版本"
        case .clip: return "截取片段"
        case .short: return "极短片段"
        case .low: return "极低分辨率"
        }
    }

    static func label(for raw: String) -> String {
        CleanupCategory(rawValue: raw)?.label ?? raw
    }
}

struct CleanupProgress: Hashable, Sendable, Decodable {
    var stage: String
    var message: String
    var current: Int
    var total: Int

    var ratio: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, Double(current) / Double(total)))
    }

    var displayMessage: String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        switch stage {
        case "scanning": return "正在扫描媒体元数据…"
        case "hashing": return "正在比对内容指纹…"
        case "clip": return "正在比对截取片段序列…"
        case "grouping": return "正在聚合重复与冗余分组…"
        case "done": return "分析完成"
        default: return "正在分析重复与冗余项…"
        }
    }

    enum CodingKeys: String, CodingKey {
        case stage, message, current, total
    }

    init(stage: String = "", message: String = "", current: Int = 0, total: Int = 0) {
        self.stage = stage
        self.message = message
        self.current = current
        self.total = total
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = c.decodeString(.stage)
        message = c.decodeString(.message)
        current = c.decodeInt(.current)
        total = c.decodeInt(.total)
    }
}

struct CleanupMember: Identifiable, Hashable, Sendable, Decodable {
    var id: Int
    var title: String
    var name: String
    var folderName: String
    var size: Int64
    var duration: Double
    var width: Int
    var height: Int
    var format: String
    var thumbPath: String
    var curationScore: Int
    var curationBadges: [String]

    var displayTitle: String {
        let raw = !title.isEmpty ? title : name
        return raw.isEmpty ? "#\(id)" : raw
    }

    var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }
    var formattedDuration: String { duration > 0 ? MediaFormatting.durationString(seconds: duration) : "" }
    var resolutionText: String { (width > 0 && height > 0) ? "\(width)×\(height)" : "" }

    func effectiveThumbPath(kind: String) -> String {
        if !thumbPath.isEmpty { return thumbPath }
        return kind == "image" ? "/api/ios/v1/thumb/image/\(id)" : "/api/ios/v1/thumb/video/\(id)"
    }

    enum CodingKeys: String, CodingKey {
        case id, title, name, size, duration, width, height, format
        case folderName = "folder_name"
        case thumbPath = "thumb_path"
        case curationScore = "curation_score"
        case curationBadges = "curation_badges"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        title = c.decodeString(.title)
        name = c.decodeString(.name)
        folderName = c.decodeString(.folderName)
        size = c.decodeInt64(.size)
        duration = c.decodeDouble(.duration)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        format = c.decodeString(.format)
        thumbPath = c.decodeString(.thumbPath)
        curationScore = c.decodeInt(.curationScore)
        curationBadges = c.decodeArray(String.self, forKey: .curationBadges)
    }
}

struct CleanupGroup: Identifiable, Hashable, Sendable, Decodable {
    var id: String { groupKey }
    var groupKey: String
    var category: String
    var reason: String
    var defaultSelectCandidates: Bool
    var canMergeMetadata: Bool
    var skipPlaybackAndSubtitleOnMerge: Bool
    var dismissKind: String
    var dismissCategory: String
    var estimatedSavings: Int64
    var keeper: CleanupMember?
    var candidates: [CleanupMember]

    var categoryLabel: String { CleanupCategory.label(for: category) }

    var allOriginalMemberIDs: [Int] {
        var ids: [Int] = []
        if let keeper { ids.append(keeper.id) }
        ids.append(contentsOf: candidates.map(\.id))
        return ids
    }

    enum CodingKeys: String, CodingKey {
        case category, reason, keeper, candidates
        case groupKey = "group_key"
        case defaultSelectCandidates = "default_select_candidates"
        case canMergeMetadata = "can_merge_metadata"
        case skipPlaybackAndSubtitleOnMerge = "skip_playback_and_subtitle_on_merge"
        case dismissKind = "dismiss_kind"
        case dismissCategory = "dismiss_category"
        case estimatedSavings = "estimated_savings"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let cat = c.decodeString(.category)
        category = cat
        reason = c.decodeString(.reason)
        let defaultSel = (cat != "clip" && cat != "short" && cat != "low")
        defaultSelectCandidates = c.decodeBool(.defaultSelectCandidates, default: defaultSel)
        canMergeMetadata = c.decodeBool(.canMergeMetadata)
        skipPlaybackAndSubtitleOnMerge = c.decodeBool(.skipPlaybackAndSubtitleOnMerge)
        dismissKind = c.decodeString(.dismissKind)
        dismissCategory = c.decodeString(.dismissCategory)
        estimatedSavings = c.decodeInt64(.estimatedSavings)
        keeper = try? c.decodeIfPresent(CleanupMember.self, forKey: .keeper)
        let cands = c.decodeArray(CleanupMember.self, forKey: .candidates)
        candidates = cands
        let rawKey = c.decodeString(.groupKey)
        if !rawKey.isEmpty {
            groupKey = rawKey
        } else {
            let firstID = keeper?.id ?? cands.first?.id ?? 0
            groupKey = "\(cat):\(firstID)"
        }
    }
}

struct CleanupScopeStatus: Sendable, Decodable {
    var running: Bool
    var completed: Bool
    var cancelled: Bool
    var stale: Bool
    var error: String
    var progress: CleanupProgress
    var staleHashCount: Int
    var staleFrameHashCount: Int
    var skippedUnavailable: Int
    var totalGroups: Int
    var totalSavingsBytes: Int64
    var groups: [CleanupGroup]

    enum CodingKeys: String, CodingKey {
        case running, completed, cancelled, stale, error, progress, groups
        case staleHashCount = "stale_hash_count"
        case staleFrameHashCount = "stale_frame_hash_count"
        case skippedUnavailable = "skipped_unavailable"
        case totalGroups = "total_groups"
        case totalSavingsBytes = "total_savings_bytes"
    }

    init() {
        running = false
        completed = false
        cancelled = false
        stale = false
        error = ""
        progress = CleanupProgress()
        staleHashCount = 0
        staleFrameHashCount = 0
        skippedUnavailable = 0
        totalGroups = 0
        totalSavingsBytes = 0
        groups = []
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = c.decodeBool(.running)
        completed = c.decodeBool(.completed)
        cancelled = c.decodeBool(.cancelled)
        stale = c.decodeBool(.stale)
        error = c.decodeString(.error)
        progress = (try? c.decodeIfPresent(CleanupProgress.self, forKey: .progress)) ?? CleanupProgress()
        staleHashCount = c.decodeInt(.staleHashCount)
        staleFrameHashCount = c.decodeInt(.staleFrameHashCount)
        skippedUnavailable = c.decodeInt(.skippedUnavailable)
        let decodedGroups = c.decodeArray(CleanupGroup.self, forKey: .groups)
        groups = decodedGroups
        totalGroups = c.decodeInt(.totalGroups, default: decodedGroups.count)
        totalSavingsBytes = c.decodeInt64(.totalSavingsBytes)
    }
}

struct CleanupStatusResponse: Sendable, Decodable {
    var ok: Bool
    var video: CleanupScopeStatus?
    var image: CleanupScopeStatus?

    enum CodingKeys: String, CodingKey {
        case ok, video, image
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
        video = try? c.decodeIfPresent(CleanupScopeStatus.self, forKey: .video)
        image = try? c.decodeIfPresent(CleanupScopeStatus.self, forKey: .image)
    }
}

struct CleanupMergeInput: Encodable, Sendable {
    let keeperID: Int
    let sourceIDs: [Int]
    let skipPlaybackState: Bool
    let skipSubtitle: Bool

    enum CodingKeys: String, CodingKey {
        case keeperID = "keeper_id"
        case sourceIDs = "source_ids"
        case skipPlaybackState = "skip_playback_state"
        case skipSubtitle = "skip_subtitle"
    }
}

struct CleanupExecuteResponse: Sendable, Decodable {
    var ok: Bool
    var mergedGroups: Int
    var requested: Int
    var succeeded: Int
    var failed: Int
    var removedIDs: [Int]
    var trashUnsupportedIDs: [Int]
    var batchID: String

    enum CodingKeys: String, CodingKey {
        case ok, requested, succeeded, failed
        case mergedGroups = "merged_groups"
        case removedIDs = "removed_ids"
        case trashUnsupportedIDs = "trash_unsupported_ids"
        case batchID = "batch_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
        mergedGroups = c.decodeInt(.mergedGroups)
        requested = c.decodeInt(.requested)
        succeeded = c.decodeInt(.succeeded)
        failed = c.decodeInt(.failed)
        removedIDs = c.decodeArray(Int.self, forKey: .removedIDs)
        trashUnsupportedIDs = c.decodeArray(Int.self, forKey: .trashUnsupportedIDs)
        batchID = c.decodeString(.batchID)
    }
}

// MARK: - Lossless Image Compression & JXL

struct ImageJXLFailure: Identifiable, Hashable, Sendable, Decodable {
    var id: String { "\(imageID)_\(code)_\(name)" }
    var imageID: Int
    var name: String
    var code: String
    var reason: String

    enum CodingKeys: String, CodingKey {
        case name, code, reason
        case imageID = "image_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        imageID = c.decodeInt(.imageID)
        name = c.decodeString(.name)
        code = c.decodeString(.code)
        reason = c.decodeString(.reason)
    }
}

struct ImageJXLStatus: Sendable, Decodable {
    var running: Bool
    var preparing: Bool
    var finished: Bool
    var cancelled: Bool
    var toolAvailable: Bool
    var toolError: String
    var total: Int
    var processed: Int
    var succeeded: Int
    var skipped: Int
    var failed: Int
    var trashUnsupportedCount: Int
    var bytesBefore: Int64
    var bytesAfter: Int64
    var bytesSaved: Int64
    var currentName: String
    var failures: [ImageJXLFailure]

    var isActive: Bool { running || preparing }

    var hasRunState: Bool { running || preparing || finished || cancelled }

    var progressRatio: Double {
        guard total > 0 else { return finished ? 1.0 : 0.0 }
        return min(1, max(0, Double(processed) / Double(total)))
    }

    var corruptJPEGImageIDs: [Int] {
        failures.filter { $0.code == "corrupt_jpeg" && $0.imageID > 0 }.map(\.imageID)
    }

    var hasCorruptJPEGFailures: Bool {
        failures.contains { $0.code == "corrupt_jpeg" }
    }

    enum CodingKeys: String, CodingKey {
        case running, preparing, finished, cancelled, total, processed, succeeded, skipped, failed, failures
        case toolAvailable = "tool_available"
        case toolError = "tool_error"
        case trashUnsupportedCount = "trash_unsupported_count"
        case bytesBefore = "bytes_before"
        case bytesAfter = "bytes_after"
        case bytesSaved = "bytes_saved"
        case currentName = "current_name"
    }

    init() {
        running = false
        preparing = false
        finished = false
        cancelled = false
        toolAvailable = true
        toolError = ""
        total = 0
        processed = 0
        succeeded = 0
        skipped = 0
        failed = 0
        trashUnsupportedCount = 0
        bytesBefore = 0
        bytesAfter = 0
        bytesSaved = 0
        currentName = ""
        failures = []
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = c.decodeBool(.running)
        preparing = c.decodeBool(.preparing)
        finished = c.decodeBool(.finished)
        cancelled = c.decodeBool(.cancelled)
        toolAvailable = c.decodeBool(.toolAvailable, default: true)
        toolError = c.decodeString(.toolError)
        total = c.decodeInt(.total)
        processed = c.decodeInt(.processed)
        succeeded = c.decodeInt(.succeeded)
        skipped = c.decodeInt(.skipped)
        failed = c.decodeInt(.failed)
        trashUnsupportedCount = c.decodeInt(.trashUnsupportedCount)
        bytesBefore = c.decodeInt64(.bytesBefore)
        bytesAfter = c.decodeInt64(.bytesAfter)
        bytesSaved = c.decodeInt64(.bytesSaved)
        currentName = c.decodeString(.currentName)
        failures = c.decodeArray(ImageJXLFailure.self, forKey: .failures)
    }
}

struct ImageJXLStatusEnvelope: Sendable, Decodable {
    var jxl: ImageJXLStatus

    enum CodingKeys: String, CodingKey { case jxl }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jxl = (try? c.decodeIfPresent(ImageJXLStatus.self, forKey: .jxl)) ?? ImageJXLStatus()
    }
}

struct ImageJXLDirectorySummary: Identifiable, Hashable, Sendable, Decodable {
    var id: String { directory }
    var directory: String
    var name: String
    var count: Int
    var totalBytes: Int64

    var displayLabel: String {
        let label = name.isEmpty ? directory : name
        return "\(label)（\(count) 张 · \(MediaFormatting.fileSizeString(bytes: totalBytes))）"
    }

    enum CodingKeys: String, CodingKey {
        case directory, name, count
        case totalBytes = "total_bytes"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        directory = c.decodeString(.directory)
        name = c.decodeString(.name)
        count = c.decodeInt(.count)
        totalBytes = c.decodeInt64(.totalBytes)
    }
}

struct ImageJXLPreview: Sendable, Decodable {
    var toolAvailable: Bool
    var toolError: String
    var candidateCount: Int
    var totalBytes: Int64
    var estimatedSavingsMinBytes: Int64
    var estimatedSavingsMaxBytes: Int64
    var directories: [ImageJXLDirectorySummary]
    var sampleNames: [String]

    enum CodingKeys: String, CodingKey {
        case directories
        case toolAvailable = "tool_available"
        case toolError = "tool_error"
        case candidateCount = "candidate_count"
        case totalBytes = "total_bytes"
        case estimatedSavingsMinBytes = "estimated_savings_min_bytes"
        case estimatedSavingsMaxBytes = "estimated_savings_max_bytes"
        case sampleNames = "sample_names"
    }

    init() {
        toolAvailable = true
        toolError = ""
        candidateCount = 0
        totalBytes = 0
        estimatedSavingsMinBytes = 0
        estimatedSavingsMaxBytes = 0
        directories = []
        sampleNames = []
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        toolAvailable = c.decodeBool(.toolAvailable, default: true)
        toolError = c.decodeString(.toolError)
        candidateCount = c.decodeInt(.candidateCount)
        totalBytes = c.decodeInt64(.totalBytes)
        estimatedSavingsMinBytes = c.decodeInt64(.estimatedSavingsMinBytes)
        estimatedSavingsMaxBytes = c.decodeInt64(.estimatedSavingsMaxBytes)
        directories = c.decodeArray(ImageJXLDirectorySummary.self, forKey: .directories)
        sampleNames = c.decodeArray(String.self, forKey: .sampleNames)
    }
}

struct SingleImageLosslessResponse: Sendable, Decodable {
    var ok: Bool
    var action: String
    var skipped: Bool
    var notSmaller: Bool
    var corruptJPEGRepairable: Bool
    var bytesBefore: Int64
    var bytesAfter: Int64
    var bytesSaved: Int64
    var savedName: String
    var message: String
    var image: ImageCard?

    enum CodingKeys: String, CodingKey {
        case ok, action, skipped, message, image
        case notSmaller = "not_smaller"
        case corruptJPEGRepairable = "corrupt_jpeg_repairable"
        case bytesBefore = "bytes_before"
        case bytesAfter = "bytes_after"
        case bytesSaved = "bytes_saved"
        case savedName = "saved_name"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
        action = c.decodeString(.action)
        skipped = c.decodeBool(.skipped)
        notSmaller = c.decodeBool(.notSmaller)
        corruptJPEGRepairable = c.decodeBool(.corruptJPEGRepairable)
        bytesBefore = c.decodeInt64(.bytesBefore)
        bytesAfter = c.decodeInt64(.bytesAfter)
        bytesSaved = c.decodeInt64(.bytesSaved)
        savedName = c.decodeString(.savedName)
        message = c.decodeString(.message)
        image = try? c.decodeIfPresent(ImageCard.self, forKey: .image)
    }
}
