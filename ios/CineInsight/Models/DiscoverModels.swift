import Foundation

// MARK: - Unified Search & Scene Search

public struct SemanticSearchHit: Codable, Hashable, Sendable {
    public var video: VideoCard
    public var score: Double

    public init(video: VideoCard, score: Double = 0) {
        self.video = video
        self.score = score
    }

    enum CodingKeys: String, CodingKey {
        case video
        case score
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        video = try c.decode(VideoCard.self, forKey: .video)
        score = c.decodeDouble(.score)
    }
}

public struct UnifiedSearchResponse: Codable, Hashable, Sendable {
    public var query: String
    public var videos: [VideoCard]
    public var images: [ImageCard]
    public var people: [PersonItem]
    public var collections: [CollectionItem]
    public var tags: [MediaTag]
    public var watchlist: [WatchlistItem]
    public var dialogueHits: [SceneSearchMatch]
    public var visualHits: [SceneSearchMatch]
    public var semanticHits: [SemanticSearchHit]
    public var notices: [String]

    public init(
        query: String = "",
        videos: [VideoCard] = [],
        images: [ImageCard] = [],
        people: [PersonItem] = [],
        collections: [CollectionItem] = [],
        tags: [MediaTag] = [],
        watchlist: [WatchlistItem] = [],
        dialogueHits: [SceneSearchMatch] = [],
        visualHits: [SceneSearchMatch] = [],
        semanticHits: [SemanticSearchHit] = [],
        notices: [String] = []
    ) {
        self.query = query
        self.videos = videos
        self.images = images
        self.people = people
        self.collections = collections
        self.tags = tags
        self.watchlist = watchlist
        self.dialogueHits = dialogueHits
        self.visualHits = visualHits
        self.semanticHits = semanticHits
        self.notices = notices
    }

    public var isEmpty: Bool {
        videos.isEmpty && images.isEmpty && people.isEmpty && collections.isEmpty && tags.isEmpty && watchlist.isEmpty && dialogueHits.isEmpty && visualHits.isEmpty && semanticHits.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case query
        case videos
        case images
        case people
        case collections
        case tags
        case watchlist
        case dialogueHits = "dialogue_hits"
        case visualHits = "visual_hits"
        case semanticHits = "semantic_hits"
        case notices
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = c.decodeString(.query)
        var decodedVideos = c.decodeArray(VideoCard.self, forKey: .videos)
        images = c.decodeArray(ImageCard.self, forKey: .images)
        people = c.decodeArray(PersonItem.self, forKey: .people)
        collections = c.decodeArray(CollectionItem.self, forKey: .collections)
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
        watchlist = c.decodeArray(WatchlistItem.self, forKey: .watchlist)
        dialogueHits = c.decodeArray(SceneSearchMatch.self, forKey: .dialogueHits)
        visualHits = c.decodeArray(SceneSearchMatch.self, forKey: .visualHits)
        semanticHits = c.decodeArray(SemanticSearchHit.self, forKey: .semanticHits)
        notices = c.decodeArray(String.self, forKey: .notices)
        if !semanticHits.isEmpty {
            var seen = Set(decodedVideos.map(\.id))
            for hit in semanticHits where hit.video.id > 0 && seen.insert(hit.video.id).inserted {
                decodedVideos.append(hit.video)
            }
        }
        videos = decodedVideos
    }
}

public struct SceneSearchMatch: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var videoID: Int
    public var title: String
    public var timestampMs: Int64
    public var score: Double
    public var thumbPath: String
    public var duration: Double
    public var sourceVersion: String

    public init(
        id: String = "",
        videoID: Int,
        title: String = "",
        timestampMs: Int64 = 0,
        score: Double = 0,
        thumbPath: String = "",
        duration: Double = 0,
        sourceVersion: String = ""
    ) {
        self.id = id.isEmpty ? "\(videoID)_\(timestampMs)" : id
        self.videoID = videoID
        self.title = title
        self.timestampMs = timestampMs
        self.score = score
        self.thumbPath = thumbPath
        self.duration = duration
        self.sourceVersion = sourceVersion
    }

    public var timestampSeconds: Double { Double(timestampMs) / 1000.0 }
    public var formattedTimestamp: String { MediaFormatting.durationString(seconds: timestampSeconds) }
    public var effectiveThumbPath: String { thumbPath.isEmpty ? "/api/ios/v1/thumb/video/\(videoID)" : thumbPath }

    enum CodingKeys: String, CodingKey {
        case id
        case videoID = "video_id"
        case title
        case timestampMs = "timestamp_ms"
        case atMs = "at_ms"
        case startMs = "start_ms"
        case score
        case similarity
        case thumbPath = "thumb_path"
        case duration
        case sourceVersion = "source_version"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        let ts = c.decodeInt64(.timestampMs)
        let at = c.decodeInt64(.atMs)
        timestampMs = ts > 0 ? ts : (at > 0 ? at : c.decodeInt64(.startMs))
        let decodedID = c.decodeString(.id)
        id = decodedID.isEmpty ? "\(videoID)_\(timestampMs)" : decodedID
        title = c.decodeString(.title)
        let primaryScore = c.decodeDouble(.score)
        score = primaryScore > 0 ? primaryScore : c.decodeDouble(.similarity)
        thumbPath = c.decodeString(.thumbPath)
        duration = c.decodeDouble(.duration)
        sourceVersion = c.decodeString(.sourceVersion)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(videoID, forKey: .videoID)
        try c.encode(title, forKey: .title)
        try c.encode(timestampMs, forKey: .timestampMs)
        try c.encode(score, forKey: .score)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(duration, forKey: .duration)
        try c.encode(sourceVersion, forKey: .sourceVersion)
    }
}

public struct SceneSearchResponse: Codable, Hashable, Sendable {
    public var items: [SceneSearchMatch]
    public var elapsedMs: Int

    public init(items: [SceneSearchMatch] = [], elapsedMs: Int = 0) {
        self.items = items
        self.elapsedMs = elapsedMs
    }

    enum CodingKeys: String, CodingKey {
        case items
        case matches
        case hits
        case elapsedMs = "elapsed_ms"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(SceneSearchMatch.self, forKey: .items)
        if !primary.isEmpty {
            items = primary
        } else {
            let m = c.decodeArray(SceneSearchMatch.self, forKey: .matches)
            items = m.isEmpty ? c.decodeArray(SceneSearchMatch.self, forKey: .hits) : m
        }
        elapsedMs = c.decodeInt(.elapsedMs)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(elapsedMs, forKey: .elapsedMs)
    }
}

// MARK: - Visual Explore

public struct ExploreCard: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var entryID: Int
    public var itemKey: String
    public var itemID: Int
    public var kind: String
    public var title: String
    public var subtitle: String
    public var width: Int
    public var height: Int
    public var duration: Double
    public var isFavorite: Bool
    public var thumbPath: String
    public var mediaPath: String
    public var sourceVersion: String

    public init(
        id: String = "",
        entryID: Int = 0,
        itemKey: String = "",
        itemID: Int,
        kind: String = "video",
        title: String = "",
        subtitle: String = "",
        width: Int = 0,
        height: Int = 0,
        duration: Double = 0,
        isFavorite: Bool = false,
        thumbPath: String = "",
        mediaPath: String = "",
        sourceVersion: String = ""
    ) {
        let resolvedKey = itemKey.isEmpty ? "\(kind):\(itemID)" : itemKey
        self.id = id.isEmpty ? resolvedKey : id
        self.entryID = entryID
        self.itemKey = resolvedKey
        self.itemID = itemID
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.width = width
        self.height = height
        self.duration = duration
        self.isFavorite = isFavorite
        self.thumbPath = thumbPath
        self.mediaPath = mediaPath
        self.sourceVersion = sourceVersion
    }

    public var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/\(kind)/\(itemID)" : thumbPath
    }

    public var effectiveMediaPath: String {
        mediaPath.isEmpty ? "/api/ios/v1/media/\(kind)/\(itemID)" : mediaPath
    }

    public var formattedDuration: String {
        MediaFormatting.durationString(seconds: duration)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case entryID = "entry_id"
        case itemKey = "item_key"
        case itemID = "item_id"
        case mediaID = "media_id"
        case kind
        case title
        case subtitle
        case width
        case height
        case duration
        case durationMs = "duration_ms"
        case isFavorite = "is_favorite"
        case favorite
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
        case sourceVersion = "source_version"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeString(.kind, default: "video")
        entryID = c.decodeInt(.entryID)
        let iid = c.decodeInt(.itemID)
        let mid = c.decodeInt(.mediaID)
        let numericID = c.decodeInt(.id)
        itemID = iid != 0 ? iid : (mid != 0 ? mid : numericID)
        let rawKey = c.decodeString(.itemKey)
        itemKey = rawKey.isEmpty ? "\(kind):\(itemID)" : rawKey
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? itemKey : rawID
        title = c.decodeString(.title)
        subtitle = c.decodeString(.subtitle)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        let d = c.decodeDouble(.duration)
        if d > 0 {
            duration = d
        } else {
            let dms = c.decodeInt64(.durationMs)
            duration = dms > 0 ? Double(dms) / 1000.0 : 0
        }
        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite)
        let rawThumb = c.decodeString(.thumbPath)
        thumbPath = rawThumb.hasPrefix("/api/ios/v1/") ? rawThumb : ""
        let rawMedia = c.decodeString(.mediaPath)
        mediaPath = rawMedia.hasPrefix("/api/ios/v1/") ? rawMedia : ""
        sourceVersion = c.decodeString(.sourceVersion)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(entryID, forKey: .entryID)
        try c.encode(itemKey, forKey: .itemKey)
        try c.encode(itemID, forKey: .itemID)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(subtitle, forKey: .subtitle)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(duration, forKey: .duration)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(sourceVersion, forKey: .sourceVersion)
    }
}

public struct ExploreResult: Codable, Hashable, Sendable {
    public var sessionID: String
    public var scope: String
    public var cursor: Int
    public var total: Int
    public var remaining: Int
    public var round: Int
    public var items: [ExploreCard]

    public init(
        sessionID: String = "",
        scope: String = "all",
        cursor: Int = 0,
        total: Int = 0,
        remaining: Int = 0,
        round: Int = 1,
        items: [ExploreCard] = []
    ) {
        self.sessionID = sessionID
        self.scope = scope
        self.cursor = cursor
        self.total = total
        self.remaining = remaining
        self.round = round
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case scope
        case cursor
        case total
        case remaining
        case round
        case items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = c.decodeString(.sessionID)
        scope = c.decodeString(.scope, default: "all")
        cursor = c.decodeInt(.cursor)
        total = c.decodeInt(.total)
        remaining = c.decodeInt(.remaining)
        round = c.decodeInt(.round, default: 1)
        items = c.decodeArray(ExploreCard.self, forKey: .items)
    }
}

public struct ExploreItemsRequest: Codable, Hashable, Sendable {
    public var scope: String
    public var sessionID: String?
    public var count: Int?
    public var excludeKeys: [String]?

    public init(scope: String, sessionID: String? = nil, count: Int? = 24, excludeKeys: [String]? = nil) {
        self.scope = scope
        self.sessionID = sessionID
        self.count = count
        self.excludeKeys = excludeKeys
    }

    enum CodingKeys: String, CodingKey {
        case scope
        case sessionID = "session_id"
        case count
        case excludeKeys = "exclude_keys"
    }
}

public struct ExploreCardsResponse: Codable, Hashable, Sendable {
    public var items: [ExploreCard]
    public var remaining: Int
    public var hasMore: Bool

    public init(items: [ExploreCard] = [], remaining: Int = 0, hasMore: Bool = false) {
        self.items = items
        self.remaining = remaining
        self.hasMore = hasMore
    }

    enum CodingKeys: String, CodingKey {
        case items
        case remaining
        case hasMore = "has_more"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(ExploreCard.self, forKey: .items)
        remaining = c.decodeInt(.remaining)
        hasMore = c.decodeBool(.hasMore, default: remaining > 0)
    }
}

public struct ExploreUpdateRequest: Codable, Hashable, Sendable {
    public var scope: String
    public var action: String
    public var itemKey: String?
    public var itemKeys: [String]?
    public var entryIDs: [Int]?
    public var itemID: Int?
    public var kind: String?
    public var sessionID: String?

    public init(
        scope: String,
        action: String,
        itemKey: String? = nil,
        itemKeys: [String]? = nil,
        entryIDs: [Int]? = nil,
        itemID: Int? = nil,
        kind: String? = nil,
        sessionID: String? = nil
    ) {
        self.scope = scope
        self.action = action
        self.itemKey = itemKey
        self.itemKeys = itemKeys
        self.entryIDs = entryIDs
        self.itemID = itemID
        self.kind = kind
        self.sessionID = sessionID
    }

    enum CodingKeys: String, CodingKey {
        case scope
        case action
        case itemKey = "item_key"
        case itemKeys = "item_keys"
        case entryIDs = "entry_ids"
        case itemID = "item_id"
        case kind
        case sessionID = "session_id"
    }
}

// MARK: - Short Feed

public struct ShortFeedScope: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var key: String
    public var name: String
    public var description: String
    public var count: Int
    public var mediaKinds: [String]

    public init(
        id: String = "",
        key: String,
        name: String,
        description: String = "",
        count: Int = 0,
        mediaKinds: [String] = []
    ) {
        self.id = id.isEmpty ? key : id
        self.key = key
        self.name = name
        self.description = description
        self.count = count
        self.mediaKinds = mediaKinds
    }

    enum CodingKeys: String, CodingKey {
        case id
        case key
        case scope
        case name
        case label
        case description
        case count
        case mediaKinds = "media_kinds"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKey = c.decodeString(.key)
        let rawScope = c.decodeString(.scope)
        let rawID = c.decodeString(.id)
        key = !rawKey.isEmpty ? rawKey : (!rawScope.isEmpty ? rawScope : rawID)
        id = rawID.isEmpty ? key : rawID
        let rawName = c.decodeString(.name)
        name = rawName.isEmpty ? c.decodeString(.label) : rawName
        description = c.decodeString(.description)
        count = c.decodeInt(.count)
        mediaKinds = c.decodeArray(String.self, forKey: .mediaKinds)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(key, forKey: .key)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encode(count, forKey: .count)
        try c.encode(mediaKinds, forKey: .mediaKinds)
    }
}

public struct ShortFeedItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var itemKey: String
    public var itemID: Int
    public var kind: String
    public var title: String
    public var detail: String
    public var duration: Double
    public var position: Double
    public var width: Int
    public var height: Int
    public var isFavorite: Bool
    public var isLiked: Bool
    public var sourceVersion: String
    public var thumbPath: String
    public var mediaPath: String
    public var tags: [MediaTag]
    public var hasSubtitle: Bool

    public init(
        id: String = "",
        itemKey: String = "",
        itemID: Int,
        kind: String = "video",
        title: String = "",
        detail: String = "",
        duration: Double = 0,
        position: Double = 0,
        width: Int = 0,
        height: Int = 0,
        isFavorite: Bool = false,
        isLiked: Bool = false,
        sourceVersion: String = "",
        thumbPath: String = "",
        mediaPath: String = "",
        tags: [MediaTag] = [],
        hasSubtitle: Bool = false
    ) {
        let resolvedKey = itemKey.isEmpty ? "\(kind):\(itemID)" : itemKey
        self.id = id.isEmpty ? resolvedKey : id
        self.itemKey = resolvedKey
        self.itemID = itemID
        self.kind = kind
        self.title = title
        self.detail = detail
        self.duration = duration
        self.position = position
        self.width = width
        self.height = height
        self.isFavorite = isFavorite
        self.isLiked = isLiked
        self.sourceVersion = sourceVersion
        self.thumbPath = thumbPath
        self.mediaPath = mediaPath
        self.tags = tags
        self.hasSubtitle = hasSubtitle
    }

    public var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/\(kind)/\(itemID)" : thumbPath
    }

    public var effectiveMediaPath: String {
        mediaPath.isEmpty ? "/api/ios/v1/media/\(kind)/\(itemID)" : mediaPath
    }

    enum CodingKeys: String, CodingKey {
        case id
        case itemKey = "item_key"
        case itemID = "item_id"
        case mediaID = "media_id"
        case kind
        case mediaKind = "media_kind"
        case title
        case name
        case detail
        case description
        case duration
        case position
        case width
        case height
        case isFavorite = "is_favorite"
        case favorite
        case favorited
        case isLiked = "is_liked"
        case liked
        case sourceVersion = "source_version"
        case version
        case thumbPath = "thumb_path"
        case mediaPath = "media_path"
        case tags
        case hasSubtitle = "has_subtitle"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = c.decodeString(.kind)
        let rawMediaKind = c.decodeString(.mediaKind)
        kind = !rawKind.isEmpty ? rawKind : (!rawMediaKind.isEmpty ? rawMediaKind : "video")
        let iid = c.decodeInt(.itemID)
        let mid = c.decodeInt(.mediaID)
        let numericID = c.decodeInt(.id)
        itemID = iid != 0 ? iid : (mid != 0 ? mid : numericID)
        let rawKey = c.decodeString(.itemKey)
        itemKey = rawKey.isEmpty ? "\(kind):\(itemID)" : rawKey
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? itemKey : rawID
        let rawTitle = c.decodeString(.title)
        title = rawTitle.isEmpty ? c.decodeString(.name) : rawTitle
        let rawDetail = c.decodeString(.detail)
        detail = rawDetail.isEmpty ? c.decodeString(.description) : rawDetail
        duration = c.decodeDouble(.duration)
        position = c.decodeDouble(.position)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        isFavorite = c.decodeBool(.isFavorite) || c.decodeBool(.favorite) || c.decodeBool(.favorited)
        isLiked = c.decodeBool(.isLiked) || c.decodeBool(.liked)
        let sv = c.decodeString(.sourceVersion)
        sourceVersion = sv.isEmpty ? c.decodeString(.version) : sv
        let rawThumb = c.decodeString(.thumbPath)
        thumbPath = rawThumb.hasPrefix("/api/ios/v1/") ? rawThumb : ""
        let rawMedia = c.decodeString(.mediaPath)
        mediaPath = rawMedia.hasPrefix("/api/ios/v1/") ? rawMedia : ""
        tags = c.decodeArray(MediaTag.self, forKey: .tags)
        hasSubtitle = c.decodeBool(.hasSubtitle)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(itemKey, forKey: .itemKey)
        try c.encode(itemID, forKey: .itemID)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(detail, forKey: .detail)
        try c.encode(duration, forKey: .duration)
        try c.encode(position, forKey: .position)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encode(isLiked, forKey: .isLiked)
        try c.encode(sourceVersion, forKey: .sourceVersion)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(mediaPath, forKey: .mediaPath)
        try c.encode(tags, forKey: .tags)
        try c.encode(hasSubtitle, forKey: .hasSubtitle)
    }
}

// MARK: - Watchlist, Movie Charts, Diary, Recap, Insights

public enum WatchlistKindOption: String, CaseIterable, Identifiable, Sendable {
    case movie = "movie"
    case tv = "tv"
    case anime = "anime"
    case show = "show"
    case av = "av"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .movie: return "电影"
        case .tv: return "剧集"
        case .anime: return "动画"
        case .show: return "综艺"
        case .av: return "AV"
        }
    }

    public static func label(for raw: String) -> String {
        WatchlistKindOption(rawValue: raw)?.label ?? "电影"
    }

    public static func looksLikeAVCode(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        if s.range(of: #"^[0-9]{0,4}[A-Za-z]{2,6}-[0-9]{3,5}$"#, options: .regularExpression) != nil {
            return true
        }
        return s.range(of: #"^FC2-?(?:PPV-?)?[0-9]{6,10}$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

public struct WatchlistItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    public var originalTitle: String
    public var kind: String
    public var year: Int
    public var rating: Double
    public var overview: String
    public var genres: String
    public var credits: String
    public var status: String
    public var enrichmentStatus: String
    public var enrichmentError: String
    public var hasPoster: Bool
    public var inLibrary: Bool
    public var linkedVideoID: Int?
    public var doubanID: String
    public var posterPath: String
    public var createdAt: String

    public init(
        id: Int,
        title: String,
        originalTitle: String = "",
        kind: String = "movie",
        year: Int = 0,
        rating: Double = 0,
        overview: String = "",
        genres: String = "",
        credits: String = "",
        status: String = "want",
        enrichmentStatus: String = "",
        enrichmentError: String = "",
        hasPoster: Bool = false,
        inLibrary: Bool = false,
        linkedVideoID: Int? = nil,
        doubanID: String = "",
        posterPath: String = "",
        createdAt: String = ""
    ) {
        self.id = id
        self.title = title
        self.originalTitle = originalTitle
        self.kind = kind
        self.year = year
        self.rating = rating
        self.overview = overview
        self.genres = genres
        self.credits = credits
        self.status = status
        self.enrichmentStatus = enrichmentStatus
        self.enrichmentError = enrichmentError
        self.hasPoster = hasPoster
        self.inLibrary = inLibrary
        self.linkedVideoID = linkedVideoID
        self.doubanID = doubanID
        self.posterPath = posterPath
        self.createdAt = createdAt
    }

    public var formattedRating: String { MediaFormatting.ratingString(rating) }
    public var kindLabel: String { WatchlistKindOption.label(for: kind) }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case originalTitle = "original_title"
        case sourceTitle = "source_title"
        case kind
        case year
        case rating
        case overview
        case genres
        case credits
        case status
        case enrichmentStatus = "enrichment_status"
        case enrichmentError = "enrichment_error"
        case hasPoster = "has_poster"
        case inLibrary = "in_library"
        case linkedVideoID = "linked_video_id"
        case doubanID = "douban_id"
        case sourceItemID = "source_item_id"
        case posterPath = "poster_path"
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedID = c.decodeInt(.id)
        id = decodedID
        title = c.decodeString(.title)
        let orig = c.decodeString(.originalTitle)
        originalTitle = orig.isEmpty ? c.decodeString(.sourceTitle) : orig
        kind = c.decodeString(.kind, default: "movie")
        year = c.decodeInt(.year)
        rating = c.decodeDouble(.rating)
        overview = c.decodeString(.overview)
        genres = c.decodeString(.genres)
        credits = c.decodeString(.credits)
        status = c.decodeString(.status, default: "want")
        enrichmentStatus = c.decodeString(.enrichmentStatus)
        enrichmentError = c.decodeString(.enrichmentError)
        let hp = c.decodeBool(.hasPoster)
        hasPoster = hp
        inLibrary = c.decodeBool(.inLibrary)
        linkedVideoID = c.decodeOptionalInt(.linkedVideoID)
        let dbid = c.decodeString(.doubanID)
        doubanID = dbid.isEmpty ? c.decodeString(.sourceItemID) : dbid
        let rawPoster = c.decodeString(.posterPath)
        posterPath = (!rawPoster.isEmpty || !hp || decodedID <= 0) ? rawPoster : "/api/ios/v1/thumb/watchlist/\(decodedID)"
        createdAt = c.decodeString(.createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(originalTitle, forKey: .originalTitle)
        try c.encode(kind, forKey: .kind)
        try c.encode(year, forKey: .year)
        try c.encode(rating, forKey: .rating)
        try c.encode(overview, forKey: .overview)
        try c.encode(genres, forKey: .genres)
        try c.encode(credits, forKey: .credits)
        try c.encode(status, forKey: .status)
        try c.encode(enrichmentStatus, forKey: .enrichmentStatus)
        try c.encode(enrichmentError, forKey: .enrichmentError)
        try c.encode(hasPoster, forKey: .hasPoster)
        try c.encode(inLibrary, forKey: .inLibrary)
        try c.encodeIfPresent(linkedVideoID, forKey: .linkedVideoID)
        try c.encode(doubanID, forKey: .doubanID)
        try c.encode(posterPath, forKey: .posterPath)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

public struct WatchlistResponse: Codable, Hashable, Sendable {
    public var items: [WatchlistItem]
    public var total: Int
    public var hasMore: Bool
    public var nextCursor: Int

    public init(items: [WatchlistItem] = [], total: Int = 0, hasMore: Bool = false, nextCursor: Int = 0) {
        self.items = items
        self.total = total
        self.hasMore = hasMore
        self.nextCursor = nextCursor
    }

    enum CodingKeys: String, CodingKey {
        case items
        case entries
        case total
        case hasMore = "has_more"
        case nextCursor = "next_cursor"
        case nextID = "next_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(WatchlistItem.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(WatchlistItem.self, forKey: .entries) : primary
        total = c.decodeInt(.total, default: items.count)
        let nc = c.decodeInt(.nextCursor)
        nextCursor = nc > 0 ? nc : c.decodeInt(.nextID)
        hasMore = c.decodeBool(.hasMore, default: nextCursor > 0)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(total, forKey: .total)
        try c.encode(hasMore, forKey: .hasMore)
        try c.encode(nextCursor, forKey: .nextCursor)
    }
}

public struct MovieChartItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var doubanID: String
    public var rank: Int
    public var title: String
    public var originalTitle: String
    public var year: Int
    public var rating: Double
    public var genres: String
    public var countries: String
    public var directors: String
    public var actors: String
    public var posterPath: String
    public var mark: String
    public var inLibrary: Bool
    public var linkedVideoID: Int?

    public init(
        id: String = "",
        doubanID: String,
        rank: Int = 0,
        title: String,
        originalTitle: String = "",
        year: Int = 0,
        rating: Double = 0,
        genres: String = "",
        countries: String = "",
        directors: String = "",
        actors: String = "",
        posterPath: String = "",
        mark: String = "",
        inLibrary: Bool = false,
        linkedVideoID: Int? = nil
    ) {
        self.id = id.isEmpty ? doubanID : id
        self.doubanID = doubanID
        self.rank = rank
        self.title = title
        self.originalTitle = originalTitle
        self.year = year
        self.rating = rating
        self.genres = genres
        self.countries = countries
        self.directors = directors
        self.actors = actors
        self.posterPath = posterPath
        self.mark = mark
        self.inLibrary = inLibrary
        self.linkedVideoID = linkedVideoID
    }

    public var formattedRating: String { MediaFormatting.ratingString(rating) }

    enum CodingKeys: String, CodingKey {
        case id
        case doubanID = "douban_id"
        case rank
        case title
        case originalTitle = "original_title"
        case year
        case releaseDate = "release_date"
        case rating
        case genres
        case cardSubtitle = "card_subtitle"
        case countries
        case directors
        case actors
        case posterPath = "poster_path"
        case hasPoster = "has_poster"
        case mark
        case inLibrary = "in_library"
        case linkedVideoID = "linked_video_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doubanID = c.decodeString(.doubanID)
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? doubanID : rawID
        rank = c.decodeInt(.rank)
        title = c.decodeString(.title)
        originalTitle = c.decodeString(.originalTitle)
        let y = c.decodeInt(.year)
        if y > 0 {
            year = y
        } else {
            let rd = c.decodeString(.releaseDate)
            year = Int(rd.prefix(4)) ?? 0
        }
        rating = c.decodeDouble(.rating)
        let g = c.decodeString(.genres)
        genres = g.isEmpty ? c.decodeString(.cardSubtitle) : g
        countries = c.decodeString(.countries)
        directors = c.decodeString(.directors)
        actors = c.decodeString(.actors)
        let rawPoster = c.decodeString(.posterPath)
        let hp = c.decodeBool(.hasPoster)
        let dbid = c.decodeString(.doubanID)
        posterPath = (!rawPoster.isEmpty || !hp || dbid.isEmpty) ? rawPoster : "/api/ios/v1/thumb/chart/\(dbid)"
        mark = c.decodeString(.mark)
        inLibrary = c.decodeBool(.inLibrary)
        linkedVideoID = c.decodeOptionalInt(.linkedVideoID)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(doubanID, forKey: .doubanID)
        try c.encode(rank, forKey: .rank)
        try c.encode(title, forKey: .title)
        try c.encode(originalTitle, forKey: .originalTitle)
        try c.encode(year, forKey: .year)
        try c.encode(rating, forKey: .rating)
        try c.encode(genres, forKey: .genres)
        try c.encode(countries, forKey: .countries)
        try c.encode(directors, forKey: .directors)
        try c.encode(actors, forKey: .actors)
        try c.encode(posterPath, forKey: .posterPath)
        try c.encode(mark, forKey: .mark)
        try c.encode(inLibrary, forKey: .inLibrary)
        try c.encodeIfPresent(linkedVideoID, forKey: .linkedVideoID)
    }
}

public struct MovieChartsResponse: Codable, Hashable, Sendable {
    public var year: Int
    public var availableYears: [Int]
    public var sort: String
    public var page: Int
    public var hasMore: Bool
    public var total: Int
    public var items: [MovieChartItem]

    public init(
        year: Int = 0,
        availableYears: [Int] = [],
        sort: String = "rating",
        page: Int = 1,
        hasMore: Bool = false,
        total: Int = 0,
        items: [MovieChartItem] = []
    ) {
        self.year = year
        self.availableYears = availableYears
        self.sort = sort
        self.page = page
        self.hasMore = hasMore
        self.total = total
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case year
        case availableYears = "available_years"
        case sort
        case page
        case pageSize = "page_size"
        case hasMore = "has_more"
        case total
        case items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        year = c.decodeInt(.year)
        availableYears = c.decodeArray(Int.self, forKey: .availableYears)
        sort = c.decodeString(.sort, default: "rating")
        page = c.decodeInt(.page, default: 1)
        items = c.decodeArray(MovieChartItem.self, forKey: .items)
        total = c.decodeInt(.total, default: items.count)
        let pageSize = c.decodeInt(.pageSize)
        let inferredMore = pageSize > 0 ? (page * pageSize < total) : false
        hasMore = c.decodeBool(.hasMore, default: inferredMore)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(year, forKey: .year)
        try c.encode(availableYears, forKey: .availableYears)
        try c.encode(sort, forKey: .sort)
        try c.encode(page, forKey: .page)
        try c.encode(hasMore, forKey: .hasMore)
        try c.encode(total, forKey: .total)
        try c.encode(items, forKey: .items)
    }
}

public struct DiaryEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var videoID: Int?
    public var title: String
    public var watchedDate: String
    public var rating: Double
    public var note: String
    public var rewatch: Bool
    public var thumbPath: String
    public var revision: UInt64
    public var createdAt: String

    public init(
        id: Int,
        videoID: Int? = nil,
        title: String = "",
        watchedDate: String = "",
        rating: Double = 0,
        note: String = "",
        rewatch: Bool = false,
        thumbPath: String = "",
        revision: UInt64 = 0,
        createdAt: String = ""
    ) {
        self.id = id
        self.videoID = videoID
        self.title = title
        self.watchedDate = watchedDate
        self.rating = rating
        self.note = note
        self.rewatch = rewatch
        self.thumbPath = thumbPath
        self.revision = revision
        self.createdAt = createdAt
    }

    public var formattedRating: String { MediaFormatting.ratingString(rating) }

    enum CodingKeys: String, CodingKey {
        case id
        case videoID = "video_id"
        case title
        case watchedDate = "watched_date"
        case watchedOn = "watched_on"
        case rating
        case note
        case rewatch
        case thumbPath = "thumb_path"
        case revision
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeOptionalInt(.videoID)
        title = c.decodeString(.title)
        let wd = c.decodeString(.watchedDate)
        watchedDate = wd.isEmpty ? c.decodeString(.watchedOn) : wd
        rating = c.decodeDouble(.rating)
        note = c.decodeString(.note)
        rewatch = c.decodeBool(.rewatch)
        thumbPath = c.decodeString(.thumbPath)
        revision = c.decodeUInt64(.revision)
        createdAt = c.decodeString(.createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(videoID, forKey: .videoID)
        try c.encode(title, forKey: .title)
        try c.encode(watchedDate, forKey: .watchedDate)
        try c.encode(rating, forKey: .rating)
        try c.encode(note, forKey: .note)
        try c.encode(rewatch, forKey: .rewatch)
        try c.encode(thumbPath, forKey: .thumbPath)
        try c.encode(revision, forKey: .revision)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

private struct DiaryPageDTO: Decodable {
    let items: [DiaryEntry]

    enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(DiaryEntry.self, forKey: .items)
    }
}

public struct WatchedResponse: Codable, Hashable, Sendable {
    public var entries: [DiaryEntry]
    public var totalWatched: Int
    public var thisYearCount: Int
    public var thisMonthCount: Int

    public init(entries: [DiaryEntry] = [], totalWatched: Int = 0, thisYearCount: Int = 0, thisMonthCount: Int = 0) {
        self.entries = entries
        self.totalWatched = totalWatched
        self.thisYearCount = thisYearCount
        self.thisMonthCount = thisMonthCount
    }

    enum CodingKeys: String, CodingKey {
        case entries
        case items
        case diary
        case totalWatched = "total_watched"
        case thisYearCount = "this_year_count"
        case thisMonthCount = "this_month_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(DiaryEntry.self, forKey: .entries)
        if !primary.isEmpty {
            entries = primary
        } else {
            let alt = c.decodeArray(DiaryEntry.self, forKey: .items)
            if !alt.isEmpty {
                entries = alt
            } else if let diaryPage = try? c.decodeIfPresent(DiaryPageDTO.self, forKey: .diary) {
                entries = diaryPage.items
            } else {
                entries = []
            }
        }
        totalWatched = c.decodeInt(.totalWatched, default: entries.count)
        let comps = Calendar.current.dateComponents([.year, .month], from: Date())
        let yearPrefix = String(format: "%04d", comps.year ?? 0)
        let monthPrefix = String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
        let derivedYear = entries.filter { $0.watchedDate.hasPrefix(yearPrefix) }.count
        let derivedMonth = entries.filter { $0.watchedDate.hasPrefix(monthPrefix) }.count
        thisYearCount = c.decodeInt(.thisYearCount, default: derivedYear)
        thisMonthCount = c.decodeInt(.thisMonthCount, default: derivedMonth)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(entries, forKey: .entries)
        try c.encode(totalWatched, forKey: .totalWatched)
        try c.encode(thisYearCount, forKey: .thisYearCount)
        try c.encode(thisMonthCount, forKey: .thisMonthCount)
    }
}

public struct DiarySaveRequest: Codable, Hashable, Sendable {
    public var id: Int?
    public var videoID: Int?
    public var title: String?
    public var watchedDate: String?
    public var rating: Double?
    public var note: String?
    public var rewatch: Bool?
    public var revision: UInt64?

    public init(
        id: Int? = nil,
        videoID: Int? = nil,
        title: String? = nil,
        watchedDate: String? = nil,
        rating: Double? = nil,
        note: String? = nil,
        rewatch: Bool? = nil,
        revision: UInt64? = nil
    ) {
        self.id = id
        self.videoID = videoID
        self.title = title
        self.watchedDate = watchedDate
        self.rating = rating
        self.note = note
        self.rewatch = rewatch
        self.revision = revision
    }

    enum CodingKeys: String, CodingKey {
        case id
        case videoID = "video_id"
        case title
        case watchedDate = "watched_on"
        case rating
        case note
        case rewatch
        case revision
    }
}

public struct RecapOverview: Codable, Hashable, Sendable {
    public var plays: Int
    public var videos: Int
    public var durationSeconds: Double
    public var activeDays: Int
    public var averageRating: Double

    public init(
        plays: Int = 0,
        videos: Int = 0,
        durationSeconds: Double = 0,
        activeDays: Int = 0,
        averageRating: Double = 0
    ) {
        self.plays = plays
        self.videos = videos
        self.durationSeconds = durationSeconds
        self.activeDays = activeDays
        self.averageRating = averageRating
    }

    public var formattedDuration: String { MediaFormatting.durationString(seconds: durationSeconds) }

    enum CodingKeys: String, CodingKey {
        case plays
        case videos
        case durationSeconds = "duration_seconds"
        case activeDays = "active_days"
        case averageRating = "average_rating"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        plays = c.decodeInt(.plays)
        videos = c.decodeInt(.videos)
        durationSeconds = c.decodeDouble(.durationSeconds)
        activeDays = c.decodeInt(.activeDays)
        averageRating = c.decodeDouble(.averageRating)
    }
}

private struct RecapNestedEntityDTO: Decodable {
    let id: Int
    let name: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
    }
}

public struct RecapRankItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var count: Int
    public var durationSeconds: Double
    public var avatarPath: String

    public init(id: Int, name: String, count: Int = 0, durationSeconds: Double = 0, avatarPath: String = "") {
        self.id = id
        self.name = name
        self.count = count
        self.durationSeconds = durationSeconds
        self.avatarPath = avatarPath
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case entity
        case tag
        case count
        case plays
        case weight
        case videos
        case durationSeconds = "duration_seconds"
        case avatarPath = "avatar_path"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let entity = try? c.decodeIfPresent(RecapNestedEntityDTO.self, forKey: .entity) {
            id = entity.id
            name = entity.name
        } else if let tag = try? c.decodeIfPresent(RecapNestedEntityDTO.self, forKey: .tag) {
            id = tag.id
            name = tag.name
        } else {
            id = c.decodeInt(.id)
            name = c.decodeString(.name)
        }
        let primaryCount = c.decodeInt(.count)
        let playsCount = c.decodeInt(.plays)
        let weightCount = c.decodeInt(.weight)
        count = primaryCount > 0 ? primaryCount : (playsCount > 0 ? playsCount : (weightCount > 0 ? weightCount : c.decodeInt(.videos)))
        durationSeconds = c.decodeDouble(.durationSeconds)
        let rawAvatar = c.decodeString(.avatarPath)
        avatarPath = rawAvatar.hasPrefix("/api/ios/v1/") ? rawAvatar : ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(count, forKey: .count)
        try c.encode(durationSeconds, forKey: .durationSeconds)
        try c.encode(avatarPath, forKey: .avatarPath)
    }
}

private struct RecapVideoRankWrapper: Decodable {
    let video: VideoCard
    let count: Int

    enum CodingKeys: String, CodingKey {
        case video
        case count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var card = try c.decode(VideoCard.self, forKey: .video)
        let cnt = c.decodeInt(.count)
        if card.playCount == 0 && cnt > 0 { card.playCount = cnt }
        video = card
        count = cnt
    }
}

private struct RecapTitleDTO: Decodable {
    let name: String
    let detail: String

    enum CodingKeys: String, CodingKey {
        case name
        case detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.decodeString(.name)
        detail = c.decodeString(.detail)
    }
}

public struct RecapResponse: Codable, Hashable, Sendable {
    public var period: String
    public var year: Int
    public var month: Int
    public var label: String
    public var overview: RecapOverview
    public var topPeople: [RecapRankItem]
    public var topTags: [RecapRankItem]
    public var topVideos: [VideoCard]
    public var highlights: [String]

    public init(
        period: String = "month",
        year: Int = 0,
        month: Int = 0,
        label: String = "",
        overview: RecapOverview = RecapOverview(),
        topPeople: [RecapRankItem] = [],
        topTags: [RecapRankItem] = [],
        topVideos: [VideoCard] = [],
        highlights: [String] = []
    ) {
        self.period = period
        self.year = year
        self.month = month
        self.label = label
        self.overview = overview
        self.topPeople = topPeople
        self.topTags = topTags
        self.topVideos = topVideos
        self.highlights = highlights
    }

    enum CodingKeys: String, CodingKey {
        case period
        case year
        case month
        case label
        case overview
        case topPeople = "top_people"
        case topTags = "top_tags"
        case topVideos = "top_videos"
        case highlights
        case titles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        period = c.decodeString(.period, default: "month")
        year = c.decodeInt(.year)
        month = c.decodeInt(.month)
        label = c.decodeString(.label)
        var ov = (try? c.decodeIfPresent(RecapOverview.self, forKey: .overview)) ?? RecapOverview()
        topPeople = c.decodeArray(RecapRankItem.self, forKey: .topPeople)
        topTags = c.decodeArray(RecapRankItem.self, forKey: .topTags)

        let wrappedVideos = c.decodeArray(RecapVideoRankWrapper.self, forKey: .topVideos)
        if !wrappedVideos.isEmpty {
            topVideos = wrappedVideos.map(\.video)
            if ov.durationSeconds == 0 {
                ov.durationSeconds = wrappedVideos.reduce(0) { $0 + $1.video.duration * Double(max(1, $1.count)) }
            }
            if ov.averageRating == 0 {
                let rated = wrappedVideos.map { $0.video.effectiveRating }.filter { $0 > 0 }
                if !rated.isEmpty {
                    ov.averageRating = rated.reduce(0, +) / Double(rated.count)
                }
            }
        } else {
            topVideos = c.decodeArray(VideoCard.self, forKey: .topVideos)
        }
        overview = ov

        let directHighlights = c.decodeArray(String.self, forKey: .highlights)
        if !directHighlights.isEmpty {
            highlights = directHighlights
        } else {
            highlights = c.decodeArray(RecapTitleDTO.self, forKey: .titles)
                .map { $0.detail.isEmpty ? $0.name : "\($0.name)：\($0.detail)" }
                .filter { !$0.isEmpty }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(period, forKey: .period)
        try c.encode(year, forKey: .year)
        try c.encode(month, forKey: .month)
        try c.encode(label, forKey: .label)
        try c.encode(overview, forKey: .overview)
        try c.encode(topPeople, forKey: .topPeople)
        try c.encode(topTags, forKey: .topTags)
        try c.encode(topVideos, forKey: .topVideos)
        try c.encode(highlights, forKey: .highlights)
    }
}

public struct InsightsBucket: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String
    public var count: Int
    public var sizeBytes: Int64
    public var ratio: Double

    public init(id: String = "", label: String, count: Int = 0, sizeBytes: Int64 = 0, ratio: Double = 0) {
        self.id = id.isEmpty ? label : id
        self.label = label
        self.count = count
        self.sizeBytes = sizeBytes
        self.ratio = ratio
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case id
        case label
        case name
        case count
        case sizeBytes = "size_bytes"
        case bytes
        case totalSize = "total_size"
        case ratio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primaryLabel = c.decodeString(.label)
        label = primaryLabel.isEmpty ? c.decodeString(.name) : primaryLabel
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? label : rawID
        count = c.decodeInt(.count)
        let sb = c.decodeInt64(.sizeBytes)
        let b = c.decodeInt64(.bytes)
        sizeBytes = sb > 0 ? sb : (b > 0 ? b : c.decodeInt64(.totalSize))
        ratio = c.decodeDouble(.ratio)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(count, forKey: .count)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(ratio, forKey: .ratio)
    }
}

private struct GoVideoStatsSummaryDTO: Decodable {
    let videoCount: Int
    let totalDuration: Double
    let totalSize: Int64
    let watchedCount: Int
    let watchedPercent: Double

    enum CodingKeys: String, CodingKey {
        case videoCount = "video_count"
        case totalDuration = "total_duration"
        case totalSize = "total_size"
        case watchedCount = "watched_count"
        case watchedPercent = "watched_percent"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoCount = c.decodeInt(.videoCount)
        totalDuration = c.decodeDouble(.totalDuration)
        totalSize = c.decodeInt64(.totalSize)
        watchedCount = c.decodeInt(.watchedCount)
        watchedPercent = c.decodeDouble(.watchedPercent)
    }
}

private struct GoVideoStatsDTO: Decodable {
    let summary: GoVideoStatsSummaryDTO?
    let storageByTag: [InsightsBucket]
    let storageByResolution: [InsightsBucket]

    enum CodingKeys: String, CodingKey {
        case summary
        case storageByTag = "storage_by_tag"
        case storageByResolution = "storage_by_resolution"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = try? c.decodeIfPresent(GoVideoStatsSummaryDTO.self, forKey: .summary)
        storageByTag = c.decodeArray(InsightsBucket.self, forKey: .storageByTag)
        storageByResolution = c.decodeArray(InsightsBucket.self, forKey: .storageByResolution)
    }
}

private struct GoImageStatsSummaryDTO: Decodable {
    let imageCount: Int
    let totalSize: Int64

    enum CodingKeys: String, CodingKey {
        case imageCount = "image_count"
        case totalSize = "total_size"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        imageCount = c.decodeInt(.imageCount)
        totalSize = c.decodeInt64(.totalSize)
    }
}

private struct GoImageStatsDTO: Decodable {
    let summary: GoImageStatsSummaryDTO?
    let storageByFormat: [InsightsBucket]

    enum CodingKeys: String, CodingKey {
        case summary
        case storageByFormat = "storage_by_format"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = try? c.decodeIfPresent(GoImageStatsSummaryDTO.self, forKey: .summary)
        storageByFormat = c.decodeArray(InsightsBucket.self, forKey: .storageByFormat)
    }
}

private struct GoStorageReportDTO: Decodable {
    let byCodec: [InsightsBucket]
    let byResolution: [InsightsBucket]

    enum CodingKeys: String, CodingKey {
        case byCodec = "by_codec"
        case byResolution = "by_resolution"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        byCodec = c.decodeArray(InsightsBucket.self, forKey: .byCodec)
        byResolution = c.decodeArray(InsightsBucket.self, forKey: .byResolution)
    }
}

public struct InsightsResponse: Codable, Hashable, Sendable {
    public var totalVideos: Int
    public var totalImages: Int
    public var totalSizeBytes: Int64
    public var totalDurationSeconds: Double
    public var watchedRatio: Double
    public var resolutionBuckets: [InsightsBucket]
    public var formatBuckets: [InsightsBucket]
    public var yearBuckets: [InsightsBucket]
    public var tagBuckets: [InsightsBucket]

    public init(
        totalVideos: Int = 0,
        totalImages: Int = 0,
        totalSizeBytes: Int64 = 0,
        totalDurationSeconds: Double = 0,
        watchedRatio: Double = 0,
        resolutionBuckets: [InsightsBucket] = [],
        formatBuckets: [InsightsBucket] = [],
        yearBuckets: [InsightsBucket] = [],
        tagBuckets: [InsightsBucket] = []
    ) {
        self.totalVideos = totalVideos
        self.totalImages = totalImages
        self.totalSizeBytes = totalSizeBytes
        self.totalDurationSeconds = totalDurationSeconds
        self.watchedRatio = watchedRatio
        self.resolutionBuckets = resolutionBuckets
        self.formatBuckets = formatBuckets
        self.yearBuckets = yearBuckets
        self.tagBuckets = tagBuckets
    }

    public var formattedTotalSize: String { MediaFormatting.fileSizeString(bytes: totalSizeBytes) }
    public var formattedTotalDuration: String { MediaFormatting.durationString(seconds: totalDurationSeconds) }

    enum CodingKeys: String, CodingKey {
        case totalVideos = "total_videos"
        case totalImages = "total_images"
        case totalSizeBytes = "total_size_bytes"
        case totalDurationSeconds = "total_duration_seconds"
        case watchedRatio = "watched_ratio"
        case resolutionBuckets = "resolution_buckets"
        case formatBuckets = "format_buckets"
        case yearBuckets = "year_buckets"
        case tagBuckets = "tag_buckets"
        case videoStats = "video_stats"
        case imageStats = "image_stats"
        case storage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let vStats = try? c.decodeIfPresent(GoVideoStatsDTO.self, forKey: .videoStats)
        let iStats = try? c.decodeIfPresent(GoImageStatsDTO.self, forKey: .imageStats)
        let stor = try? c.decodeIfPresent(GoStorageReportDTO.self, forKey: .storage)

        let tv = c.decodeInt(.totalVideos)
        totalVideos = tv > 0 ? tv : (vStats?.summary?.videoCount ?? 0)
        let ti = c.decodeInt(.totalImages)
        totalImages = ti > 0 ? ti : (iStats?.summary?.imageCount ?? 0)
        let ts = c.decodeInt64(.totalSizeBytes)
        totalSizeBytes = ts > 0 ? ts : ((vStats?.summary?.totalSize ?? 0) + (iStats?.summary?.totalSize ?? 0))
        let td = c.decodeDouble(.totalDurationSeconds)
        totalDurationSeconds = td > 0 ? td : (vStats?.summary?.totalDuration ?? 0)

        let wr = c.decodeDouble(.watchedRatio)
        if wr > 0 {
            watchedRatio = wr > 1 ? min(1, wr / 100.0) : wr
        } else if let vs = vStats?.summary {
            if vs.watchedPercent > 0 {
                watchedRatio = min(1, vs.watchedPercent / 100.0)
            } else if vs.videoCount > 0 {
                watchedRatio = min(1, Double(vs.watchedCount) / Double(vs.videoCount))
            } else {
                watchedRatio = 0
            }
        } else {
            watchedRatio = 0
        }

        let rb = c.decodeArray(InsightsBucket.self, forKey: .resolutionBuckets)
        if !rb.isEmpty {
            resolutionBuckets = rb
        } else if let vsb = vStats?.storageByResolution, !vsb.isEmpty {
            resolutionBuckets = vsb
        } else {
            resolutionBuckets = stor?.byResolution ?? []
        }

        let fb = c.decodeArray(InsightsBucket.self, forKey: .formatBuckets)
        if !fb.isEmpty {
            formatBuckets = fb
        } else if let sc = stor?.byCodec, !sc.isEmpty {
            formatBuckets = sc
        } else {
            formatBuckets = iStats?.storageByFormat ?? []
        }

        yearBuckets = c.decodeArray(InsightsBucket.self, forKey: .yearBuckets)
        let tb = c.decodeArray(InsightsBucket.self, forKey: .tagBuckets)
        tagBuckets = !tb.isEmpty ? tb : (vStats?.storageByTag ?? [])
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(totalVideos, forKey: .totalVideos)
        try c.encode(totalImages, forKey: .totalImages)
        try c.encode(totalSizeBytes, forKey: .totalSizeBytes)
        try c.encode(totalDurationSeconds, forKey: .totalDurationSeconds)
        try c.encode(watchedRatio, forKey: .watchedRatio)
        try c.encode(resolutionBuckets, forKey: .resolutionBuckets)
        try c.encode(formatBuckets, forKey: .formatBuckets)
        try c.encode(yearBuckets, forKey: .yearBuckets)
        try c.encode(tagBuckets, forKey: .tagBuckets)
    }
}
