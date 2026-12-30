import Foundation

// MARK: - Dynamic Coding Key for Unknown Field Preservation

private struct VideoEditDynamicKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init?(stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }

    init(_ name: String) {
        self.stringValue = name
        self.intValue = nil
    }
}

private func decodeUnknownFields(
    from decoder: Decoder,
    excluding knownKeys: Set<String>
) throws -> [String: JSONValue] {
    let dynamic = try decoder.container(keyedBy: VideoEditDynamicKey.self)
    var extras: [String: JSONValue] = [:]
    for key in dynamic.allKeys where !knownKeys.contains(key.stringValue) {
        if let value = try? dynamic.decode(JSONValue.self, forKey: key) {
            extras[key.stringValue] = value
        }
    }
    return extras
}

private func encodeUnknownFields(
    _ extras: [String: JSONValue],
    to encoder: Encoder,
    excluding knownKeys: Set<String>
) throws {
    guard !extras.isEmpty else { return }
    var dynamic = encoder.container(keyedBy: VideoEditDynamicKey.self)
    for (k, v) in extras where !knownKeys.contains(k) {
        try dynamic.encode(v, forKey: VideoEditDynamicKey(k))
    }
}

// MARK: - Core Status & Kind Constants

enum VideoEditKind {
    static let crop = "crop"
    static let merge = "merge"
    static let trimIntro = "trim_intro"
    static let hdReplace = "hd_replace"
}

enum VideoEditProjectStatus {
    static let draft = "draft"
    static let analyzing = "analyzing"
    static let queued = "queued"
    static let running = "running"
    static let completed = "completed"
    static let partial = "partial"
    static let failed = "failed"
    static let cancelled = "cancelled"
    static let interrupted = "interrupted"

    static func isActiveExport(_ status: String) -> Bool {
        status == queued || status == running
    }

    static func isActiveWork(_ status: String) -> Bool {
        status == queued || status == running || status == analyzing
    }

    static func isRequeueable(_ status: String) -> Bool {
        status == partial || status == failed || status == interrupted
    }
}

enum VideoEditPublishPolicy {
    static let replaceFull = "replace_full"
    static let saveCopy = "save_copy"
}

enum VideoEditMode {
    static let precise = "precise"
    static let fast = "fast"
}

enum VideoEditErrorCode {
    static let replaceRecoveryPending = "replace_recovery_pending"
    static let projectConflict = "edit_project_conflict"
    static let projectNotFound = "edit_project_not_found"
    static let sourceMissing = "source_missing"
    static let sourceChanged = "source_changed"
    static let frameInvalid = "frame_invalid"
    static let videoNotFound = "video_not_found"
    static let unavailable = "video_edit_unavailable"
    static let timeout = "video_edit_timeout"
    static let localOnly = "video_edit_local_only"
}

// MARK: - Recipe Models (Preserve Unknown Fields for Round-Trip Compatibility)

struct EditCropRect: Codable, Equatable, Hashable, Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
}

struct EditTimeRange: Codable, Equatable, Hashable, Sendable {
    var startMS: Int64
    var endMS: Int64

    enum CodingKeys: String, CodingKey {
        case startMS = "start_ms"
        case endMS = "end_ms"
    }

    init(startMS: Int64, endMS: Int64) {
        self.startMS = startMS
        self.endMS = endMS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startMS = c.decodeInt64(.startMS)
        endMS = c.decodeInt64(.endMS)
    }
}

struct EditCropItem: Codable, Equatable, Hashable, Sendable {
    var videoID: Int
    var rect: EditCropRect?
    var sourceVersion: String
    var confirmed: Bool
    var range: EditTimeRange?
    var removeRanges: [EditTimeRange]?
    var unknownFields: [String: JSONValue]

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case rect
        case sourceVersion = "source_version"
        case confirmed
        case range
        case removeRanges = "remove_ranges"
    }

    private static let knownKeyNames: Set<String> = [
        "video_id", "rect", "source_version", "confirmed", "range", "remove_ranges"
    ]

    init(
        videoID: Int,
        rect: EditCropRect? = nil,
        sourceVersion: String = "",
        confirmed: Bool = true,
        range: EditTimeRange? = nil,
        removeRanges: [EditTimeRange]? = nil,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.videoID = videoID
        self.rect = rect
        self.sourceVersion = sourceVersion
        self.confirmed = confirmed
        self.range = range
        self.removeRanges = removeRanges
        self.unknownFields = unknownFields
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        rect = try c.decodeIfPresent(EditCropRect.self, forKey: .rect)
        sourceVersion = c.decodeString(.sourceVersion)
        confirmed = c.decodeBool(.confirmed)
        range = try c.decodeIfPresent(EditTimeRange.self, forKey: .range)
        removeRanges = try c.decodeIfPresent([EditTimeRange].self, forKey: .removeRanges)
        unknownFields = try decodeUnknownFields(from: decoder, excluding: Self.knownKeyNames)
    }

    func encode(to encoder: Encoder) throws {
        try encodeUnknownFields(unknownFields, to: encoder, excluding: Self.knownKeyNames)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(videoID, forKey: .videoID)
        try c.encodeIfPresent(rect, forKey: .rect)
        try c.encode(sourceVersion, forKey: .sourceVersion)
        try c.encode(confirmed, forKey: .confirmed)
        if let range {
            // Mutually exclusive with remove_ranges.
            try c.encode(range, forKey: .range)
        } else if let removeRanges, !removeRanges.isEmpty {
            try c.encode(removeRanges, forKey: .removeRanges)
        }
    }
}

struct EditCropRecipe: Codable, Equatable, Hashable, Sendable {
    var publishPolicy: String?
    var items: [EditCropItem]
    var unknownFields: [String: JSONValue]

    enum CodingKeys: String, CodingKey {
        case publishPolicy = "publish_policy"
        case items
    }

    private static let knownKeyNames: Set<String> = ["publish_policy", "items"]

    init(
        publishPolicy: String? = nil,
        items: [EditCropItem] = [],
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.publishPolicy = publishPolicy
        self.items = items
        self.unknownFields = unknownFields
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let policy = c.decodeOptionalString(.publishPolicy)
        publishPolicy = (policy?.isEmpty == false) ? policy : nil
        items = c.decodeArray(EditCropItem.self, forKey: .items)
        unknownFields = try decodeUnknownFields(from: decoder, excluding: Self.knownKeyNames)
    }

    func encode(to encoder: Encoder) throws {
        try encodeUnknownFields(unknownFields, to: encoder, excluding: Self.knownKeyNames)
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let publishPolicy, !publishPolicy.isEmpty {
            try c.encode(publishPolicy, forKey: .publishPolicy)
        }
        try c.encode(items, forKey: .items)
    }
}

struct EditTrackChoice: Codable, Equatable, Hashable, Sendable {
    var scopeVideoID: Int?
    var output: Int
    var videoID: Int
    var choice: String
    var streamIndex: Int
    var unknownFields: [String: JSONValue]

    enum CodingKeys: String, CodingKey {
        case scopeVideoID = "scope_video_id"
        case output
        case videoID = "video_id"
        case choice
        case streamIndex = "stream_index"
    }

    private static let knownKeyNames: Set<String> = [
        "scope_video_id", "output", "video_id", "choice", "stream_index"
    ]

    init(
        scopeVideoID: Int? = nil,
        output: Int,
        videoID: Int,
        choice: String,
        streamIndex: Int = 0,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.scopeVideoID = scopeVideoID
        self.output = output
        self.videoID = videoID
        self.choice = choice
        self.streamIndex = streamIndex
        self.unknownFields = unknownFields
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let scope = c.decodeOptionalInt(.scopeVideoID)
        scopeVideoID = (scope ?? 0) > 0 ? scope : nil
        output = c.decodeInt(.output)
        videoID = c.decodeInt(.videoID)
        choice = c.decodeString(.choice)
        streamIndex = c.decodeInt(.streamIndex)
        unknownFields = try decodeUnknownFields(from: decoder, excluding: Self.knownKeyNames)
    }

    func encode(to encoder: Encoder) throws {
        try encodeUnknownFields(unknownFields, to: encoder, excluding: Self.knownKeyNames)
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let scopeVideoID, scopeVideoID > 0 {
            try c.encode(scopeVideoID, forKey: .scopeVideoID)
        }
        try c.encode(output, forKey: .output)
        try c.encode(videoID, forKey: .videoID)
        try c.encode(choice, forKey: .choice)
        try c.encode(streamIndex, forKey: .streamIndex)
    }
}

struct EditTrackChoices: Codable, Equatable, Hashable, Sendable {
    var audio: [EditTrackChoice]
    var subtitle: [EditTrackChoice]
    var unknownFields: [String: JSONValue]

    enum CodingKeys: String, CodingKey {
        case audio
        case subtitle
    }

    private static let knownKeyNames: Set<String> = ["audio", "subtitle"]

    init(
        audio: [EditTrackChoice] = [],
        subtitle: [EditTrackChoice] = [],
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.audio = audio
        self.subtitle = subtitle
        self.unknownFields = unknownFields
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        audio = c.decodeArray(EditTrackChoice.self, forKey: .audio)
        subtitle = c.decodeArray(EditTrackChoice.self, forKey: .subtitle)
        unknownFields = try decodeUnknownFields(from: decoder, excluding: Self.knownKeyNames)
    }

    func encode(to encoder: Encoder) throws {
        try encodeUnknownFields(unknownFields, to: encoder, excluding: Self.knownKeyNames)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(audio, forKey: .audio)
        try c.encode(subtitle, forKey: .subtitle)
    }
}

struct EditRecipe: Codable, Equatable, Hashable, Sendable {
    var v: Int
    var crop: EditCropRecipe?
    var tracks: EditTrackChoices
    var unknownFields: [String: JSONValue]

    enum CodingKeys: String, CodingKey {
        case v
        case crop
        case tracks
    }

    private static let knownKeyNames: Set<String> = ["v", "crop", "tracks"]

    init(
        v: Int = 1,
        crop: EditCropRecipe? = nil,
        tracks: EditTrackChoices = EditTrackChoices(),
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.v = v
        self.crop = crop
        self.tracks = tracks
        self.unknownFields = unknownFields
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = c.decodeInt(.v, default: 1)
        crop = try c.decodeIfPresent(EditCropRecipe.self, forKey: .crop)
        tracks = (try? c.decodeIfPresent(EditTrackChoices.self, forKey: .tracks)) ?? EditTrackChoices()
        unknownFields = try decodeUnknownFields(from: decoder, excluding: Self.knownKeyNames)
    }

    func encode(to encoder: Encoder) throws {
        try encodeUnknownFields(unknownFields, to: encoder, excluding: Self.knownKeyNames)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encodeIfPresent(crop, forKey: .crop)
        try c.encode(tracks, forKey: .tracks)
    }

    /// Semantic equivalence used after PUT timeout reconciliation (treats nil and empty `remove_ranges` identically).
    func isSemanticallyEqual(to other: EditRecipe) -> Bool {
        guard v == other.v,
              tracks == other.tracks,
              unknownFields == other.unknownFields
        else { return false }
        switch (crop, other.crop) {
        case (nil, nil):
            return true
        case (let a?, let b?):
            guard (a.publishPolicy ?? "") == (b.publishPolicy ?? ""),
                  a.unknownFields == b.unknownFields,
                  a.items.count == b.items.count
            else { return false }
            for (lhs, rhs) in zip(a.items, b.items) {
                let lhsRem = lhs.removeRanges ?? []
                let rhsRem = rhs.removeRanges ?? []
                if lhs.videoID != rhs.videoID ||
                    lhs.rect != rhs.rect ||
                    lhs.sourceVersion != rhs.sourceVersion ||
                    lhs.confirmed != rhs.confirmed ||
                    lhs.range != rhs.range ||
                    lhsRem != rhsRem ||
                    lhs.unknownFields != rhs.unknownFields {
                    return false
                }
            }
            return true
        default:
            return false
        }
    }
}

enum StudioTimeoutReconcileResult: Equatable, Sendable {
    case alreadyApplied
    case canRetryOnce
    case conflict
}

/// Decides how to recover after a `PUT /recipe` timeout using the freshly re-read server project.
func reconcileRecipeTimeout(
    sentRecipe: EditRecipe,
    sentMode: String,
    sentTitle: String,
    expectedRevision: UInt64,
    serverProject: EditProjectView
) -> StudioTimeoutReconcileResult {
    let modeMatches = sentMode.isEmpty || serverProject.mode == sentMode
    let titleMatches = sentTitle.isEmpty || serverProject.title == sentTitle
    if serverProject.recipe.isSemanticallyEqual(to: sentRecipe) && modeMatches && titleMatches {
        return .alreadyApplied
    }
    if serverProject.revision == expectedRevision {
        return .canRetryOnce
    }
    return .conflict
}

// MARK: - Analysis Models

struct EditCropResult: Decodable, Equatable, Hashable, Sendable {
    let videoID: Int
    let status: String
    let rect: EditCropRect?
    let applied: Bool
    let displayWidth: Int
    let displayHeight: Int
    let durationMS: Int64
    let sourceVersion: String

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case status
        case rect
        case applied
        case displayWidth = "display_width"
        case displayHeight = "display_height"
        case durationMS = "duration_ms"
        case sourceVersion = "source_version"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        status = c.decodeString(.status)
        rect = try? c.decodeIfPresent(EditCropRect.self, forKey: .rect)
        applied = c.decodeBool(.applied)
        displayWidth = c.decodeInt(.displayWidth)
        displayHeight = c.decodeInt(.displayHeight)
        durationMS = c.decodeInt64(.durationMS)
        sourceVersion = c.decodeString(.sourceVersion)
    }
}

struct EditIntroResult: Decodable, Equatable, Hashable, Sendable {
    let videoID: Int
    let status: String
    let startMS: Int64
    let endMS: Int64
    let matchRate: Double
    let matchedWith: Int
    let applied: Bool

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case status
        case startMS = "start_ms"
        case endMS = "end_ms"
        case matchRate = "match_rate"
        case matchedWith = "matched_with"
        case applied
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        status = c.decodeString(.status)
        startMS = c.decodeInt64(.startMS)
        endMS = c.decodeInt64(.endMS)
        matchRate = c.decodeDouble(.matchRate)
        matchedWith = c.decodeInt(.matchedWith)
        applied = c.decodeBool(.applied)
    }
}

struct EditAlignedSegment: Decodable, Equatable, Hashable, Sendable {
    let longStartMS: Int64
    let longEndMS: Int64
    let hdStartMS: Int64
    let hdEndMS: Int64
    let matchRate: Double
    let status: String
    let applied: Bool

    enum CodingKeys: String, CodingKey {
        case longStartMS = "long_start_ms"
        case longEndMS = "long_end_ms"
        case hdStartMS = "hd_start_ms"
        case hdEndMS = "hd_end_ms"
        case matchRate = "match_rate"
        case status
        case applied
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        longStartMS = c.decodeInt64(.longStartMS)
        longEndMS = c.decodeInt64(.longEndMS)
        hdStartMS = c.decodeInt64(.hdStartMS)
        hdEndMS = c.decodeInt64(.hdEndMS)
        matchRate = c.decodeDouble(.matchRate)
        status = c.decodeString(.status)
        applied = c.decodeBool(.applied)
    }
}

struct EditAnalysisResult: Decodable, Equatable, Hashable, Sendable {
    let kind: String
    let crops: [EditCropResult]
    let status: String
    let error: String
    let windowMS: Int64
    let startedAt: String?
    let finishedAt: String?
    let intros: [EditIntroResult]
    let segments: [EditAlignedSegment]

    enum CodingKeys: String, CodingKey {
        case kind, crops, status, error
        case windowMS = "window_ms"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case intros, segments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeString(.kind)
        crops = c.decodeArray(EditCropResult.self, forKey: .crops)
        status = c.decodeString(.status)
        error = c.decodeString(.error)
        windowMS = c.decodeInt64(.windowMS)
        startedAt = c.decodeOptionalString(.startedAt)
        finishedAt = c.decodeOptionalString(.finishedAt)
        intros = c.decodeArray(EditIntroResult.self, forKey: .intros)
        segments = c.decodeArray(EditAlignedSegment.self, forKey: .segments)
    }
}

// MARK: - Project & Item Views

struct EditItemView: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let publishMode: String
    let id: Int
    let seq: Int
    let status: String
    let phase: String
    let progress: Double
    let outputName: String
    let outputVideoID: Int?
    let sourceVideoIDs: [Int]
    let errorCode: String
    let errorMessage: String
    let startedAt: String?
    let finishedAt: String?

    enum CodingKeys: String, CodingKey {
        case publishMode = "publish_mode"
        case id, seq, status, phase, progress
        case outputName = "output_name"
        case outputVideoID = "output_video_id"
        case sourceVideoIDs = "source_video_ids"
        case errorCode = "error_code"
        case errorMessage = "error_message"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        publishMode = c.decodeString(.publishMode)
        id = c.decodeInt(.id)
        seq = c.decodeInt(.seq)
        status = c.decodeString(.status)
        phase = c.decodeString(.phase)
        progress = c.decodeDouble(.progress)
        outputName = c.decodeString(.outputName)
        outputVideoID = c.decodeOptionalInt(.outputVideoID)
        sourceVideoIDs = c.decodeArray(Int.self, forKey: .sourceVideoIDs)
        errorCode = c.decodeString(.errorCode)
        errorMessage = c.decodeString(.errorMessage)
        startedAt = c.decodeOptionalString(.startedAt)
        finishedAt = c.decodeOptionalString(.finishedAt)
    }

    var isReplaceRecoveryPending: Bool {
        errorCode == VideoEditErrorCode.replaceRecoveryPending
    }
}

struct EditProjectView: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    let kind: String
    let title: String
    let status: String
    let revision: UInt64
    let mode: String
    let recipe: EditRecipe
    let analysis: EditAnalysisResult?
    let acknowledgedWarnings: [String]
    let errorCode: String
    let errorMessage: String
    let progress: Double
    let items: [EditItemView]
    let createdAt: String
    let updatedAt: String
    let queuedAt: String?
    let finishedAt: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, status, revision, mode, recipe, analysis
        case acknowledgedWarnings = "acknowledged_warnings"
        case errorCode = "error_code"
        case errorMessage = "error_message"
        case progress, items
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case queuedAt = "queued_at"
        case finishedAt = "finished_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        kind = c.decodeString(.kind)
        title = c.decodeString(.title)
        status = c.decodeString(.status)
        revision = c.decodeUInt64(.revision)
        mode = c.decodeString(.mode, default: VideoEditMode.precise)
        recipe = (try? c.decode(EditRecipe.self, forKey: .recipe)) ?? EditRecipe()
        analysis = try? c.decodeIfPresent(EditAnalysisResult.self, forKey: .analysis)
        acknowledgedWarnings = c.decodeArray(String.self, forKey: .acknowledgedWarnings)
        errorCode = c.decodeString(.errorCode)
        errorMessage = c.decodeString(.errorMessage)
        progress = c.decodeDouble(.progress)
        items = c.decodeArray(EditItemView.self, forKey: .items)
        createdAt = c.decodeString(.createdAt)
        updatedAt = c.decodeString(.updatedAt)
        queuedAt = c.decodeOptionalString(.queuedAt)
        finishedAt = c.decodeOptionalString(.finishedAt)
    }

    var isSingleCropDraft: Bool {
        kind == VideoEditKind.crop &&
        status == VideoEditProjectStatus.draft &&
        (recipe.crop?.items.count ?? 0) == 1
    }

    var isReplaceRecoveryPending: Bool {
        errorCode == VideoEditErrorCode.replaceRecoveryPending ||
        items.contains(where: \.isReplaceRecoveryPending)
    }
}

struct EditProjectSummary: Decodable, Identifiable, Equatable, Hashable, Sendable {
    var id: Int
    var kind: String
    var title: String
    var status: String
    var revision: UInt64
    var mode: String
    var itemCount: Int
    var completedCount: Int
    var progress: Double
    var errorCode: String
    var errorMessage: String
    var createdAt: String
    var updatedAt: String
    var finishedAt: String?
    var videoIDs: [Int]

    enum CodingKeys: String, CodingKey {
        case id, kind, title, status, revision, mode
        case itemCount = "item_count"
        case completedCount = "completed_count"
        case progress
        case errorCode = "error_code"
        case errorMessage = "error_message"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case finishedAt = "finished_at"
        case videoIDs = "video_ids"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        kind = c.decodeString(.kind)
        title = c.decodeString(.title)
        status = c.decodeString(.status)
        revision = c.decodeUInt64(.revision)
        mode = c.decodeString(.mode, default: VideoEditMode.precise)
        itemCount = c.decodeInt(.itemCount)
        completedCount = c.decodeInt(.completedCount)
        progress = c.decodeDouble(.progress)
        errorCode = c.decodeString(.errorCode)
        errorMessage = c.decodeString(.errorMessage)
        createdAt = c.decodeString(.createdAt)
        updatedAt = c.decodeString(.updatedAt)
        finishedAt = c.decodeOptionalString(.finishedAt)
        videoIDs = c.decodeArray(Int.self, forKey: .videoIDs)
    }

    var isSingleCropDraft: Bool {
        kind == VideoEditKind.crop &&
        status == VideoEditProjectStatus.draft &&
        videoIDs.count == 1
    }

    var isReplaceRecoveryPending: Bool {
        errorCode == VideoEditErrorCode.replaceRecoveryPending
    }
}

struct VideoEditProjectsResponse: Decodable, Sendable {
    let projects: [EditProjectSummary]

    enum CodingKeys: String, CodingKey { case projects }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = c.decodeArray(EditProjectSummary.self, forKey: .projects)
    }
}

// MARK: - Preflight & Queue Models

struct EditIssue: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let code: String
    let key: String
    let message: String
    let videoID: Int
    let seq: Int

    var id: String { key.isEmpty ? "\(code)-\(videoID)-\(seq)-\(message)" : key }

    enum CodingKeys: String, CodingKey {
        case code, key, message
        case videoID = "video_id"
        case seq
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.decodeString(.code)
        key = c.decodeString(.key)
        message = c.decodeString(.message)
        videoID = c.decodeInt(.videoID)
        seq = c.decodeInt(.seq)
    }
}

struct EditStreamInfo: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let index: Int
    let codec: String
    let profile: String
    let width: Int
    let height: Int
    let frameRate: String
    let pixFmt: String
    let colorPrimaries: String
    let colorTransfer: String
    let colorSpace: String
    let bitRate: Int64
    let language: String
    let title: String
    let channels: Int
    let channelLayout: String
    let sampleRate: Int
    let image: Bool
    let isDefault: Bool

    var id: Int { index }

    enum CodingKeys: String, CodingKey {
        case index, codec, profile, width, height
        case frameRate = "frame_rate"
        case pixFmt = "pix_fmt"
        case colorPrimaries = "color_primaries"
        case colorTransfer = "color_transfer"
        case colorSpace = "color_space"
        case bitRate = "bit_rate"
        case language, title, channels
        case channelLayout = "channel_layout"
        case sampleRate = "sample_rate"
        case image
        case isDefault = "default"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.decodeInt(.index)
        codec = c.decodeString(.codec)
        profile = c.decodeString(.profile)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        frameRate = c.decodeString(.frameRate)
        pixFmt = c.decodeString(.pixFmt)
        colorPrimaries = c.decodeString(.colorPrimaries)
        colorTransfer = c.decodeString(.colorTransfer)
        colorSpace = c.decodeString(.colorSpace)
        bitRate = c.decodeInt64(.bitRate)
        language = c.decodeString(.language)
        title = c.decodeString(.title)
        channels = c.decodeInt(.channels)
        channelLayout = c.decodeString(.channelLayout)
        sampleRate = c.decodeInt(.sampleRate)
        image = c.decodeBool(.image)
        isDefault = c.decodeBool(.isDefault)
    }

    var displayLabel: String {
        var parts: [String] = []
        if !title.isEmpty { parts.append(title) }
        if !language.isEmpty { parts.append(language.uppercased()) }
        if !codec.isEmpty { parts.append(codec.uppercased()) }
        if channels > 0 { parts.append("\(channels)声道") }
        return parts.isEmpty ? "轨道 #\(index)" : parts.joined(separator: " · ")
    }
}

struct EditPreflightSource: Decodable, Equatable, Hashable, Sendable {
    let videoID: Int
    let displayWidth: Int
    let displayHeight: Int
    let sourceVersion: String
    let name: String
    let durationMS: Int64
    let container: String
    let size: Int64
    let video: EditStreamInfo?
    let audio: [EditStreamInfo]
    let subtitles: [EditStreamInfo]
    let attachments: Int
    let fontAttachments: Int
    let sidecarSRT: Bool
    let sidecarOther: [String]
    let hdr: Bool
    let dolbyVision: Bool
    let error: String

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case displayWidth = "display_width"
        case displayHeight = "display_height"
        case sourceVersion = "source_version"
        case name
        case durationMS = "duration_ms"
        case container, size, video, audio, subtitles, attachments
        case fontAttachments = "font_attachments"
        case sidecarSRT = "sidecar_srt"
        case sidecarOther = "sidecar_other"
        case hdr
        case dolbyVision = "dolby_vision"
        case error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        displayWidth = c.decodeInt(.displayWidth)
        displayHeight = c.decodeInt(.displayHeight)
        sourceVersion = c.decodeString(.sourceVersion)
        name = c.decodeString(.name)
        durationMS = c.decodeInt64(.durationMS)
        container = c.decodeString(.container)
        size = c.decodeInt64(.size)
        video = try? c.decodeIfPresent(EditStreamInfo.self, forKey: .video)
        audio = c.decodeArray(EditStreamInfo.self, forKey: .audio)
        subtitles = c.decodeArray(EditStreamInfo.self, forKey: .subtitles)
        attachments = c.decodeInt(.attachments)
        fontAttachments = c.decodeInt(.fontAttachments)
        sidecarSRT = c.decodeBool(.sidecarSRT)
        sidecarOther = c.decodeArray(String.self, forKey: .sidecarOther)
        hdr = c.decodeBool(.hdr)
        dolbyVision = c.decodeBool(.dolbyVision)
        error = c.decodeString(.error)
    }
}

struct EditSpecOption: Decodable, Equatable, Hashable, Sendable {
    let videoID: Int
    let width: Int
    let height: Int
    let frameRate: String
    let hdr: Bool
    let selected: Bool

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case width, height
        case frameRate = "frame_rate"
        case hdr, selected
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        frameRate = c.decodeString(.frameRate)
        hdr = c.decodeBool(.hdr)
        selected = c.decodeBool(.selected)
    }
}

struct EditTrackMapping: Decodable, Equatable, Hashable, Sendable {
    let videoID: Int
    let role: String
    let streamIndex: Int
    let fill: String
    let explicit: Bool
    let status: String

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case role
        case streamIndex = "stream_index"
        case fill, explicit, status
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        role = c.decodeString(.role)
        streamIndex = c.decodeInt(.streamIndex, default: -1)
        fill = c.decodeString(.fill)
        explicit = c.decodeBool(.explicit)
        status = c.decodeString(.status)
    }
}

struct EditOutputTrack: Decodable, Equatable, Hashable, Sendable {
    let outputIndex: Int
    let language: String
    let title: String
    let codec: String
    let channels: Int
    let image: Bool
    let dropped: Bool
    let mappings: [EditTrackMapping]

    enum CodingKeys: String, CodingKey {
        case outputIndex = "output_index"
        case language, title, codec, channels, image, dropped, mappings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outputIndex = c.decodeInt(.outputIndex)
        language = c.decodeString(.language)
        title = c.decodeString(.title)
        codec = c.decodeString(.codec)
        channels = c.decodeInt(.channels)
        image = c.decodeBool(.image)
        dropped = c.decodeBool(.dropped)
        mappings = c.decodeArray(EditTrackMapping.self, forKey: .mappings)
    }
}

struct EditTrackConflict: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let scopeVideoID: Int?
    let seq: Int
    let kind: String
    let outputIndex: Int
    let videoID: Int
    let reason: String
    let candidates: [EditStreamInfo]
    let allowedFills: [String]

    var id: String {
        "\(scopeVideoID ?? 0)-\(seq)-\(kind)-\(outputIndex)-\(videoID)"
    }

    enum CodingKeys: String, CodingKey {
        case scopeVideoID = "scope_video_id"
        case seq, kind
        case outputIndex = "output_index"
        case videoID = "video_id"
        case reason, candidates
        case allowedFills = "allowed_fills"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let scope = c.decodeOptionalInt(.scopeVideoID)
        scopeVideoID = (scope ?? 0) > 0 ? scope : nil
        seq = c.decodeInt(.seq)
        kind = c.decodeString(.kind)
        outputIndex = c.decodeInt(.outputIndex)
        videoID = c.decodeInt(.videoID)
        reason = c.decodeString(.reason)
        candidates = c.decodeArray(EditStreamInfo.self, forKey: .candidates)
        allowedFills = c.decodeArray(String.self, forKey: .allowedFills)
    }
}

struct EditCutPoint: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let seq: Int
    let segment: Int
    let videoID: Int
    let requestedMS: Int64
    let actualMS: Int64

    var id: String { "\(seq)-\(segment)-\(videoID)-\(requestedMS)-\(actualMS)" }

    enum CodingKeys: String, CodingKey {
        case seq, segment
        case videoID = "video_id"
        case requestedMS = "requested_ms"
        case actualMS = "actual_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = c.decodeInt(.seq)
        segment = c.decodeInt(.segment)
        videoID = c.decodeInt(.videoID)
        requestedMS = c.decodeInt64(.requestedMS)
        actualMS = c.decodeInt64(.actualMS)
    }
}

struct EditFastInfo: Decodable, Equatable, Hashable, Sendable {
    let available: Bool
    let reasons: [String]
    let cutPoints: [EditCutPoint]

    enum CodingKeys: String, CodingKey {
        case available, reasons
        case cutPoints = "cut_points"
    }

    init(available: Bool = false, reasons: [String] = [], cutPoints: [EditCutPoint] = []) {
        self.available = available
        self.reasons = reasons
        self.cutPoints = cutPoints
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = c.decodeBool(.available)
        reasons = c.decodeArray(String.self, forKey: .reasons)
        cutPoints = c.decodeArray(EditCutPoint.self, forKey: .cutPoints)
    }
}

struct EditOutputSegment: Decodable, Equatable, Hashable, Sendable {
    let videoID: Int
    let inMS: Int64
    let requestedInMS: Int64
    let durationMS: Int64
    let outMS: Int64
    let replaced: Bool

    enum CodingKeys: String, CodingKey {
        case videoID = "video_id"
        case inMS = "in_ms"
        case requestedInMS = "requested_in_ms"
        case durationMS = "duration_ms"
        case outMS = "out_ms"
        case replaced
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        videoID = c.decodeInt(.videoID)
        inMS = c.decodeInt64(.inMS)
        requestedInMS = c.decodeInt64(.requestedInMS)
        durationMS = c.decodeInt64(.durationMS)
        outMS = c.decodeInt64(.outMS)
        replaced = c.decodeBool(.replaced)
    }
}

struct EditPreflightOutput: Decodable, Equatable, Hashable, Sendable {
    let publishMode: String
    let seq: Int
    let videoIDs: [Int]
    let plannedName: String
    let container: String
    let videoCodec: String
    let encoder: String
    let width: Int
    let height: Int
    let frameRate: String
    let pixFmt: String
    let colorPrimaries: String
    let colorTransfer: String
    let colorSpace: String
    let hdr: Bool
    let bitRate: Int64
    let audioCodec: String
    let audioTracks: [EditOutputTrack]
    let subtitleTracks: [EditOutputTrack]
    let attachments: Int
    let sidecar: String
    let durationMS: Int64
    let estimatedBytes: Int64
    let workBytes: Int64
    let freeBytes: Int64
    let segments: [EditOutputSegment]

    enum CodingKeys: String, CodingKey {
        case publishMode = "publish_mode"
        case seq
        case videoIDs = "video_ids"
        case plannedName = "planned_name"
        case container
        case videoCodec = "video_codec"
        case encoder, width, height
        case frameRate = "frame_rate"
        case pixFmt = "pix_fmt"
        case colorPrimaries = "color_primaries"
        case colorTransfer = "color_transfer"
        case colorSpace = "color_space"
        case hdr
        case bitRate = "bit_rate"
        case audioCodec = "audio_codec"
        case audioTracks = "audio_tracks"
        case subtitleTracks = "subtitle_tracks"
        case attachments, sidecar
        case durationMS = "duration_ms"
        case estimatedBytes = "estimated_bytes"
        case workBytes = "work_bytes"
        case freeBytes = "free_bytes"
        case segments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        publishMode = c.decodeString(.publishMode)
        seq = c.decodeInt(.seq)
        videoIDs = c.decodeArray(Int.self, forKey: .videoIDs)
        plannedName = c.decodeString(.plannedName)
        container = c.decodeString(.container)
        videoCodec = c.decodeString(.videoCodec)
        encoder = c.decodeString(.encoder)
        width = c.decodeInt(.width)
        height = c.decodeInt(.height)
        frameRate = c.decodeString(.frameRate)
        pixFmt = c.decodeString(.pixFmt)
        colorPrimaries = c.decodeString(.colorPrimaries)
        colorTransfer = c.decodeString(.colorTransfer)
        colorSpace = c.decodeString(.colorSpace)
        hdr = c.decodeBool(.hdr)
        bitRate = c.decodeInt64(.bitRate)
        audioCodec = c.decodeString(.audioCodec)
        audioTracks = c.decodeArray(EditOutputTrack.self, forKey: .audioTracks)
        subtitleTracks = c.decodeArray(EditOutputTrack.self, forKey: .subtitleTracks)
        attachments = c.decodeInt(.attachments)
        sidecar = c.decodeString(.sidecar)
        durationMS = c.decodeInt64(.durationMS)
        estimatedBytes = c.decodeInt64(.estimatedBytes)
        workBytes = c.decodeInt64(.workBytes)
        freeBytes = c.decodeInt64(.freeBytes)
        segments = c.decodeArray(EditOutputSegment.self, forKey: .segments)
    }
}

struct EditPreflight: Decodable, Equatable, Hashable, Sendable {
    let projectID: Int
    let revision: UInt64
    let kind: String
    let mode: String
    let sources: [EditPreflightSource]
    let specOptions: [EditSpecOption]
    let outputs: [EditPreflightOutput]
    let conflicts: [EditTrackConflict]
    let fast: EditFastInfo
    let warnings: [EditIssue]
    let errors: [EditIssue]
    let ready: Bool

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case revision, kind, mode, sources
        case specOptions = "spec_options"
        case outputs, conflicts, fast, warnings, errors, ready
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectID = c.decodeInt(.projectID)
        revision = c.decodeUInt64(.revision)
        kind = c.decodeString(.kind)
        mode = c.decodeString(.mode, default: VideoEditMode.precise)
        sources = c.decodeArray(EditPreflightSource.self, forKey: .sources)
        specOptions = c.decodeArray(EditSpecOption.self, forKey: .specOptions)
        outputs = c.decodeArray(EditPreflightOutput.self, forKey: .outputs)
        conflicts = c.decodeArray(EditTrackConflict.self, forKey: .conflicts)
        fast = (try? c.decodeIfPresent(EditFastInfo.self, forKey: .fast)) ?? EditFastInfo()
        warnings = c.decodeArray(EditIssue.self, forKey: .warnings)
        errors = c.decodeArray(EditIssue.self, forKey: .errors)
        ready = c.decodeBool(.ready)
    }
}

struct EditQueueResult: Decodable, Equatable, Hashable, Sendable {
    let queued: Bool
    let project: EditProjectView?
    let preflight: EditPreflight?
    let unacknowledged: [String]

    enum CodingKeys: String, CodingKey {
        case queued, project, preflight, unacknowledged
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queued = c.decodeBool(.queued)
        project = try? c.decodeIfPresent(EditProjectView.self, forKey: .project)
        preflight = try? c.decodeIfPresent(EditPreflight.self, forKey: .preflight)
        unacknowledged = c.decodeArray(String.self, forKey: .unacknowledged)
    }
}

// MARK: - Open, Frame, Filmstrip, Suggestions, Status, SSE

struct VideoEditOpenResponse: Decodable, Sendable {
    let project: EditProjectView
    let source: EditPreflightSource
    let created: Bool
}

struct EditFramePosition: Decodable, Equatable, Sendable {
    let atMS: Int64
    let windowStartMS: Int64?
    let windowEndMS: Int64?
    let frameTimesMS: [Int64]?

    enum CodingKeys: String, CodingKey {
        case atMS = "at_ms"
        case windowStartMS = "window_start_ms"
        case windowEndMS = "window_end_ms"
        case frameTimesMS = "frame_times_ms"
    }

    init(
        atMS: Int64,
        windowStartMS: Int64? = nil,
        windowEndMS: Int64? = nil,
        frameTimesMS: [Int64]? = nil
    ) {
        self.atMS = atMS
        self.windowStartMS = windowStartMS
        self.windowEndMS = windowEndMS
        self.frameTimesMS = frameTimesMS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        atMS = c.decodeInt64(.atMS)
        windowStartMS = c.decodeOptionalInt64(.windowStartMS)
        windowEndMS = c.decodeOptionalInt64(.windowEndMS)
        frameTimesMS = try? c.decodeIfPresent([Int64].self, forKey: .frameTimesMS)
    }
}

struct VideoEditStatus: Decodable, Equatable, Sendable {
    let workerRunning: Bool
    let currentProjectID: Int
    let currentItemID: Int
    let analyzingProjectID: Int
    let analysisProgress: Double
    let queuedItems: Int
    let runningItems: Int

    enum CodingKeys: String, CodingKey {
        case workerRunning = "worker_running"
        case currentProjectID = "current_project_id"
        case currentItemID = "current_item_id"
        case analyzingProjectID = "analyzing_project_id"
        case analysisProgress = "analysis_progress"
        case queuedItems = "queued_items"
        case runningItems = "running_items"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        workerRunning = c.decodeBool(.workerRunning)
        currentProjectID = c.decodeInt(.currentProjectID)
        currentItemID = c.decodeInt(.currentItemID)
        analyzingProjectID = c.decodeInt(.analyzingProjectID)
        analysisProgress = c.decodeDouble(.analysisProgress)
        queuedItems = c.decodeInt(.queuedItems)
        runningItems = c.decodeInt(.runningItems)
    }

    var hasActiveExport: Bool {
        workerRunning || runningItems > 0 || queuedItems > 0 || currentItemID > 0
    }
}

struct VideoEditStateEvent: Decodable, Equatable, Sendable {
    let projectID: Int
    let itemID: Int
    let status: String
    let itemStatus: String
    let phase: String
    let progress: Double

    enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case itemID = "item_id"
        case status
        case itemStatus = "item_status"
        case phase, progress
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectID = c.decodeInt(.projectID)
        itemID = c.decodeInt(.itemID)
        status = c.decodeString(.status)
        itemStatus = c.decodeString(.itemStatus)
        phase = c.decodeString(.phase)
        progress = c.decodeDouble(.progress)
    }
}

struct VideoEditFilmstripFrame: Decodable, Equatable, Hashable, Sendable {
    let atMS: Int64

    enum CodingKeys: String, CodingKey {
        case atMS = "at_ms"
    }

    init(atMS: Int64) {
        self.atMS = atMS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        atMS = c.decodeInt64(.atMS)
    }
}

struct VideoEditFilmstripResponse: Decodable, Equatable, Sendable {
    let sourceVersion: String
    let tileWidth: Int
    let tileHeight: Int
    let exact: Bool
    let frames: [VideoEditFilmstripFrame]
    let imageBase64: String

    enum CodingKeys: String, CodingKey {
        case sourceVersion = "source_version"
        case tileWidth = "tile_width"
        case tileHeight = "tile_height"
        case exact, frames
        case imageBase64 = "image_base64"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceVersion = c.decodeString(.sourceVersion)
        tileWidth = c.decodeInt(.tileWidth)
        tileHeight = c.decodeInt(.tileHeight)
        exact = c.decodeBool(.exact)
        frames = c.decodeArray(VideoEditFilmstripFrame.self, forKey: .frames)
        imageBase64 = c.decodeString(.imageBase64)
    }
}

struct VideoEditCutSuggestion: Decodable, Identifiable, Equatable, Hashable, Sendable {
    let kind: String
    let startMS: Int64
    let endMS: Int64
    let source: String
    let matchedWith: Int

    var id: String { "\(kind)-\(startMS)-\(endMS)-\(source)" }

    enum CodingKeys: String, CodingKey {
        case kind
        case startMS = "start_ms"
        case endMS = "end_ms"
        case source
        case matchedWith = "matched_with"
    }

    init(kind: String, startMS: Int64, endMS: Int64, source: String, matchedWith: Int = 0) {
        self.kind = kind
        self.startMS = startMS
        self.endMS = endMS
        self.source = source
        self.matchedWith = matchedWith
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeString(.kind)
        startMS = c.decodeInt64(.startMS)
        endMS = c.decodeInt64(.endMS)
        source = c.decodeString(.source)
        matchedWith = c.decodeInt(.matchedWith)
    }
}

struct VideoEditCutSuggestionsResponse: Decodable, Equatable, Sendable {
    let sourceVersion: String
    let suggestions: [VideoEditCutSuggestion]

    enum CodingKeys: String, CodingKey {
        case sourceVersion = "source_version"
        case suggestions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceVersion = c.decodeString(.sourceVersion)
        suggestions = c.decodeArray(VideoEditCutSuggestion.self, forKey: .suggestions)
    }
}

struct VideoEditOKResponse: Decodable, Sendable {
    let ok: Bool

    enum CodingKeys: String, CodingKey { case ok }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeBool(.ok, default: true)
    }
}
