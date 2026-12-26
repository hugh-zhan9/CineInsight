import Foundation

// MARK: - Trash Models

public struct TrashItem: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var kind: String
    public var title: String
    public var path: String
    public var size: Int64
    public var deletedAt: String
    public var deletedBy: String
    public var thumbPath: String

    public init(
        id: Int,
        kind: String = "video",
        title: String = "",
        path: String = "",
        size: Int64 = 0,
        deletedAt: String = "",
        deletedBy: String = "",
        thumbPath: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.path = path
        self.size = size
        self.deletedAt = deletedAt
        self.deletedBy = deletedBy
        self.thumbPath = thumbPath
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: size) }

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case title
        case name
        case path
        case originalPath = "original_path"
        case size
        case fileSize = "file_size"
        case deletedAt = "deleted_at"
        case createdAt = "created_at"
        case deletedBy = "deleted_by"
        case thumbPath = "thumb_path"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        kind = c.decodeString(.kind, default: "video")
        let rawTitle = c.decodeString(.title)
        title = rawTitle.isEmpty ? c.decodeString(.name) : rawTitle
        let rawPath = c.decodeString(.path)
        path = rawPath.isEmpty ? c.decodeString(.originalPath) : rawPath
        let rawSize = c.decodeInt64(.size)
        size = rawSize > 0 ? rawSize : c.decodeInt64(.fileSize)
        let rawDel = c.decodeString(.deletedAt)
        deletedAt = rawDel.isEmpty ? c.decodeString(.createdAt) : rawDel
        deletedBy = c.decodeString(.deletedBy)
        thumbPath = c.decodeString(.thumbPath)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(path, forKey: .path)
        try c.encode(size, forKey: .size)
        try c.encode(deletedAt, forKey: .deletedAt)
        try c.encode(deletedBy, forKey: .deletedBy)
        try c.encode(thumbPath, forKey: .thumbPath)
    }
}

public struct TrashResponse: Codable, Hashable, Sendable {
    public var kind: String
    public var items: [TrashItem]
    public var total: Int

    public init(kind: String = "video", items: [TrashItem] = [], total: Int = 0) {
        self.kind = kind
        self.items = items
        self.total = total
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case items
        case total
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeString(.kind, default: "video")
        items = c.decodeArray(TrashItem.self, forKey: .items)
        total = c.decodeInt(.total, default: items.count)
    }
}

// MARK: - Background Tasks

public struct BackgroundTaskItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var key: String
    public var name: String
    public var status: String
    public var progress: Double
    public var processed: Int
    public var total: Int
    public var message: String
    public var waitReason: String
    public var cancellable: Bool
    public var retryable: Bool
    public var startedAt: String
    public var updatedAt: String

    public init(
        id: String = "",
        key: String,
        name: String = "",
        status: String = "idle",
        progress: Double = 0,
        processed: Int = 0,
        total: Int = 0,
        message: String = "",
        waitReason: String = "",
        cancellable: Bool = false,
        retryable: Bool = false,
        startedAt: String = "",
        updatedAt: String = ""
    ) {
        self.id = id.isEmpty ? key : id
        self.key = key
        self.name = name
        self.status = status
        self.progress = progress
        self.processed = processed
        self.total = total
        self.message = message
        self.waitReason = waitReason
        self.cancellable = cancellable
        self.retryable = retryable
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }

    public var isRunning: Bool {
        status == "running" || status == "queued" || status == "waiting" || status == "active"
    }

    public var isAttentionNeeded: Bool {
        isRunning || status == "failed" || status == "error"
    }

    public var statusLabel: String {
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

        enum CodingKeys: String, CodingKey {
            case done
            case total
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            done = c.decodeInt(.done)
            total = c.decodeInt(.total)
        }
    }

    enum CodingKeys: String, CodingKey {
        case id
        case key
        case taskKey = "task_key"
        case name
        case title
        case status
        case state
        case progress
        case processed
        case total
        case message
        case waitReason = "wait_reason"
        case gateReason = "gate_reason"
        case cancellable
        case actions
        case retryable
        case startedAt = "started_at"
        case updatedAt = "updated_at"
        case runCounts = "run_counts"
        case lastRun = "last_run"
    }

    private static func displayNameForTaskKey(_ key: String) -> String {
        switch key {
        case "technical", "technical_backfill": return "技术信息探测"
        case "phash": return "视频感知哈希"
        case "image_phash": return "图片感知哈希"
        case "local_metadata": return "本地元数据"
        case "local_metadata_export": return "本地元数据导出"
        case "semantic", "semantic_index": return "视频语义索引"
        case "image_semantic", "image_semantic_index": return "图片语义索引"
        case "content_analysis": return "AI 内容分析"
        case "ai_tagging": return "AI 视频打标"
        case "image_ai_tagging": return "AI 图片打标"
        case "face", "face_analysis": return "人脸识别分析"
        case "scene_index": return "场景视觉索引"
        case "proxy": return "播放代理转码"
        case "exif": return "图片 EXIF 补全"
        case "subtitle": return "字幕识别与翻译"
        case "enhancement": return "视频画质超分"
        case "cleanup": return "重复与空间清理"
        case "cleanup_consolidation": return "清理归档整理"
        case "backup": return "片库备份"
        case "browser_download": return "浏览器下载"
        case "video_edit": return "视频裁剪导出"
        case "data_care": return "数据整理与核查"
        case "image_jxl": return "图片 JXL 转换"
        case "movie_chart": return "电影榜单更新"
        case "collection_suggest": return "作品集智能建议"
        default: return key
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = c.decodeString(.key)
        let tk = c.decodeString(.taskKey)
        let rawID = c.decodeString(.id)
        key = !k.isEmpty ? k : (!tk.isEmpty ? tk : rawID)
        id = rawID.isEmpty ? key : rawID
        let rawName = c.decodeString(.name)
        let rawTitle = c.decodeString(.title)
        name = !rawName.isEmpty ? rawName : (!rawTitle.isEmpty ? rawTitle : Self.displayNameForTaskKey(key))
        let rawStatus = c.decodeString(.status)
        let rawState = c.decodeString(.state)
        status = !rawStatus.isEmpty ? rawStatus : (!rawState.isEmpty ? rawState : "idle")

        if let progObj = try? c.decodeIfPresent(TaskProgressDTO.self, forKey: .progress) {
            processed = progObj.done
            total = progObj.total
            progress = progObj.total > 0 ? min(1.0, max(0.0, Double(progObj.done) / Double(progObj.total))) : 0
        } else {
            progress = c.decodeDouble(.progress)
            processed = c.decodeInt(.processed)
            total = c.decodeInt(.total)
        }

        message = c.decodeString(.message)
        let wr = c.decodeString(.waitReason)
        waitReason = wr.isEmpty ? c.decodeString(.gateReason) : wr
        let actions = c.decodeArray(String.self, forKey: .actions)
        cancellable = c.decodeBool(.cancellable) || actions.contains("cancel")
        retryable = c.decodeBool(.retryable) || actions.contains("run_now") || actions.contains("retry")
        startedAt = c.decodeString(.startedAt)
        updatedAt = c.decodeString(.updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(key, forKey: .key)
        try c.encode(name, forKey: .name)
        try c.encode(status, forKey: .status)
        try c.encode(progress, forKey: .progress)
        try c.encode(processed, forKey: .processed)
        try c.encode(total, forKey: .total)
        try c.encode(message, forKey: .message)
        try c.encode(waitReason, forKey: .waitReason)
        try c.encode(cancellable, forKey: .cancellable)
        try c.encode(retryable, forKey: .retryable)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

private struct TaskCenterSnapshotDTO: Decodable {
    let items: [BackgroundTaskItem]

    enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeArray(BackgroundTaskItem.self, forKey: .items)
    }
}

public struct TasksResponse: Codable, Hashable, Sendable {
    public var activeCount: Int
    public var tasks: [BackgroundTaskItem]
    public var failedCount: Int

    public init(activeCount: Int = 0, tasks: [BackgroundTaskItem] = [], failedCount: Int = 0) {
        self.activeCount = activeCount
        self.tasks = tasks
        self.failedCount = failedCount
    }

    enum CodingKeys: String, CodingKey {
        case activeCount = "active_count"
        case tasks
        case items
        case snapshot
        case failedCount = "failed_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = c.decodeArray(BackgroundTaskItem.self, forKey: .tasks)
        if !primary.isEmpty {
            tasks = primary
        } else {
            let alt = c.decodeArray(BackgroundTaskItem.self, forKey: .items)
            if !alt.isEmpty {
                tasks = alt
            } else if let snap = try? c.decodeIfPresent(TaskCenterSnapshotDTO.self, forKey: .snapshot) {
                tasks = snap.items
            } else {
                tasks = []
            }
        }
        activeCount = c.decodeInt(.activeCount, default: tasks.filter(\.isRunning).count)
        let derivedFailed = tasks.filter { $0.status == "failed" || $0.status == "error" }.count
        failedCount = c.decodeInt(.failedCount, default: derivedFailed)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activeCount, forKey: .activeCount)
        try c.encode(tasks, forKey: .tasks)
        try c.encode(failedCount, forKey: .failedCount)
    }
}

public struct TaskActionRequest: Codable, Hashable, Sendable {
    public var taskKey: String
    public var action: String
    public var params: [String: String]?

    public init(taskKey: String, action: String, params: [String: String]? = nil) {
        self.taskKey = taskKey
        self.action = action
        self.params = params
    }

    enum CodingKeys: String, CodingKey {
        case taskKey = "task_key"
        case action
        case params
        case videoID = "video_id"
        case taskID = "task_id"
        case scope
        case engine
        case sourceLang = "source_lang"
        case targetLang = "target_lang"
        case mode
        case profile
        case rebuild
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taskKey = c.decodeString(.taskKey)
        action = c.decodeString(.action)
        params = try? c.decodeIfPresent([String: String].self, forKey: .params)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(taskKey, forKey: .taskKey)
        try c.encode(action, forKey: .action)
        try c.encodeIfPresent(params, forKey: .params)
        if let params {
            if let raw = params["video_id"], let vid = Int(raw), vid > 0 {
                try c.encode(vid, forKey: .videoID)
            }
            if let raw = params["task_id"], let tid = Int(raw), tid > 0 {
                try c.encode(tid, forKey: .taskID)
            }
            if let v = params["scope"], !v.isEmpty { try c.encode(v, forKey: .scope) }
            if let v = params["engine"], !v.isEmpty { try c.encode(v, forKey: .engine) }
            if let v = params["source_lang"], !v.isEmpty { try c.encode(v, forKey: .sourceLang) }
            if let v = params["target_lang"], !v.isEmpty { try c.encode(v, forKey: .targetLang) }
            if let v = params["mode"], !v.isEmpty { try c.encode(v, forKey: .mode) }
            if let v = params["profile"], !v.isEmpty { try c.encode(v, forKey: .profile) }
            if let v = params["rebuild"], v.lowercased() == "true" { try c.encode(true, forKey: .rebuild) }
        }
    }
}

// MARK: - Playback Queue & Remote Control

public struct QueueEntry: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var videoID: Int
    public var title: String
    public var entryKind: String
    public var position: Int64
    public var duration: Double
    public var clipStartMs: Int64?
    public var clipEndMs: Int64?
    public var thumbPath: String
    public var isCurrent: Bool

    public init(
        id: Int,
        videoID: Int,
        title: String = "",
        entryKind: String = "video",
        position: Int64 = 0,
        duration: Double = 0,
        clipStartMs: Int64? = nil,
        clipEndMs: Int64? = nil,
        thumbPath: String = "",
        isCurrent: Bool = false
    ) {
        self.id = id
        self.videoID = videoID
        self.title = title
        self.entryKind = entryKind
        self.position = position
        self.duration = duration
        self.clipStartMs = clipStartMs
        self.clipEndMs = clipEndMs
        self.thumbPath = thumbPath
        self.isCurrent = isCurrent
    }

    public var effectiveThumbPath: String {
        thumbPath.isEmpty ? "/api/ios/v1/thumb/video/\(videoID)" : thumbPath
    }

    public var formattedDuration: String { MediaFormatting.durationString(seconds: duration) }

    enum CodingKeys: String, CodingKey {
        case id
        case videoID = "video_id"
        case title
        case entryKind = "entry_kind"
        case position
        case duration
        case clipStartMs = "clip_start_ms"
        case clipEndMs = "clip_end_ms"
        case thumbPath = "thumb_path"
        case isCurrent = "is_current"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        videoID = c.decodeInt(.videoID)
        title = c.decodeString(.title)
        entryKind = c.decodeString(.entryKind, default: "video")
        position = c.decodeInt64(.position)
        duration = c.decodeDouble(.duration)
        clipStartMs = c.decodeOptionalInt64(.clipStartMs)
        clipEndMs = c.decodeOptionalInt64(.clipEndMs)
        thumbPath = c.decodeString(.thumbPath)
        isCurrent = c.decodeBool(.isCurrent)
    }
}

public struct QueueResponse: Codable, Hashable, Sendable {
    public var revision: UInt64
    public var status: String
    public var player: String
    public var autoplay: Bool
    public var currentEntryID: Int?
    public var activeToken: String
    public var lastErrorCode: String
    public var lastErrorMessage: String
    public var items: [QueueEntry]

    public init(
        revision: UInt64 = 0,
        status: String = "idle",
        player: String = "",
        autoplay: Bool = false,
        currentEntryID: Int? = nil,
        activeToken: String = "",
        lastErrorCode: String = "",
        lastErrorMessage: String = "",
        items: [QueueEntry] = []
    ) {
        self.revision = revision
        self.status = status
        self.player = player
        self.autoplay = autoplay
        self.currentEntryID = currentEntryID
        self.activeToken = activeToken
        self.lastErrorCode = lastErrorCode
        self.lastErrorMessage = lastErrorMessage
        self.items = items
    }

private struct GoQueueStateDTO: Decodable {
    let revision: UInt64
    let status: String
    let player: String
    let autoplay: Bool
    let currentEntryID: Int?
    let activeToken: String
    let lastErrorCode: String
    let lastErrorMessage: String

    enum CodingKeys: String, CodingKey {
        case revision
        case status
        case player
        case autoplay
        case currentEntryID = "current_entry_id"
        case activeToken = "active_token"
        case lastErrorCode = "last_error_code"
        case lastErrorMessage = "last_error_message"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = c.decodeUInt64(.revision)
        status = c.decodeString(.status, default: "idle")
        player = c.decodeString(.player)
        autoplay = c.decodeBool(.autoplay)
        currentEntryID = c.decodeOptionalInt(.currentEntryID)
        activeToken = c.decodeString(.activeToken)
        lastErrorCode = c.decodeString(.lastErrorCode)
        lastErrorMessage = c.decodeString(.lastErrorMessage)
    }
}

private struct GoQueueSnapshotDTO: Decodable {
    let state: GoQueueStateDTO?
    let items: [QueueEntry]

    enum CodingKeys: String, CodingKey {
        case state
        case items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = try? c.decodeIfPresent(GoQueueStateDTO.self, forKey: .state)
        items = c.decodeArray(QueueEntry.self, forKey: .items)
    }
}

    enum CodingKeys: String, CodingKey {
        case queue
        case state
        case revision
        case status
        case player
        case autoplay
        case currentEntryID = "current_entry_id"
        case activeToken = "active_token"
        case lastErrorCode = "last_error_code"
        case lastErrorMessage = "last_error_message"
        case items
        case entries
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let wrapped = try? c.decodeIfPresent(GoQueueSnapshotDTO.self, forKey: .queue) {
            let st = wrapped.state
            revision = st?.revision ?? 0
            status = st?.status ?? "idle"
            player = st?.player ?? ""
            autoplay = st?.autoplay ?? false
            currentEntryID = st?.currentEntryID
            activeToken = st?.activeToken ?? ""
            lastErrorCode = st?.lastErrorCode ?? ""
            lastErrorMessage = st?.lastErrorMessage ?? ""
            items = wrapped.items.map { entry in
                var copy = entry
                if let cur = st?.currentEntryID, cur > 0 {
                    copy.isCurrent = (entry.id == cur)
                }
                return copy
            }
            return
        }
        if let st = try? c.decodeIfPresent(GoQueueStateDTO.self, forKey: .state) {
            revision = st.revision
            status = st.status
            player = st.player
            autoplay = st.autoplay
            currentEntryID = st.currentEntryID
            activeToken = st.activeToken
            lastErrorCode = st.lastErrorCode
            lastErrorMessage = st.lastErrorMessage
            let primary = c.decodeArray(QueueEntry.self, forKey: .items)
            let rawItems = primary.isEmpty ? c.decodeArray(QueueEntry.self, forKey: .entries) : primary
            items = rawItems.map { entry in
                var copy = entry
                if let cur = st.currentEntryID, cur > 0 {
                    copy.isCurrent = (entry.id == cur)
                }
                return copy
            }
            return
        }
        revision = c.decodeUInt64(.revision)
        status = c.decodeString(.status, default: "idle")
        player = c.decodeString(.player)
        autoplay = c.decodeBool(.autoplay)
        currentEntryID = c.decodeOptionalInt(.currentEntryID)
        activeToken = c.decodeString(.activeToken)
        lastErrorCode = c.decodeString(.lastErrorCode)
        lastErrorMessage = c.decodeString(.lastErrorMessage)
        let primary = c.decodeArray(QueueEntry.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(QueueEntry.self, forKey: .entries) : primary
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(revision, forKey: .revision)
        try c.encode(status, forKey: .status)
        try c.encode(player, forKey: .player)
        try c.encode(autoplay, forKey: .autoplay)
        try c.encodeIfPresent(currentEntryID, forKey: .currentEntryID)
        try c.encode(activeToken, forKey: .activeToken)
        try c.encode(lastErrorCode, forKey: .lastErrorCode)
        try c.encode(lastErrorMessage, forKey: .lastErrorMessage)
        try c.encode(items, forKey: .items)
    }
}

public struct QueueEditRequest: Codable, Hashable, Sendable {
    public var action: String
    public var videoIDs: [Int]?
    public var entryID: Int?
    public var entryIDs: [Int]?
    public var targetIndex: Int?
    public var autoplay: Bool?
    public var revision: UInt64?

    public init(
        action: String,
        videoIDs: [Int]? = nil,
        entryID: Int? = nil,
        entryIDs: [Int]? = nil,
        targetIndex: Int? = nil,
        autoplay: Bool? = nil,
        revision: UInt64? = nil
    ) {
        self.action = action
        self.videoIDs = videoIDs
        self.entryID = entryID
        self.entryIDs = entryIDs
        self.targetIndex = targetIndex
        self.autoplay = autoplay
        self.revision = revision
    }

    enum CodingKeys: String, CodingKey {
        case action
        case videoIDs = "video_ids"
        case entryID = "entry_id"
        case entryIDs = "entry_ids"
        case targetIndex = "target_index"
        case autoplay
        case revision = "expected_revision"
    }
}

// MARK: - BT Search & Downloads

public struct BTIndexerInfo: Codable, Identifiable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var enabled: Bool
    public var protocolKind: String

    public init(id: Int, name: String, enabled: Bool = true, protocolKind: String = "torrent") {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.protocolKind = protocolKind
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case enabled
        case protocolKind = "protocol"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeInt(.id)
        name = c.decodeString(.name)
        enabled = c.decodeBool(.enabled, default: true)
        protocolKind = c.decodeString(.protocolKind, default: "torrent")
    }
}

public struct BTStatusResponse: Codable, Hashable, Sendable {
    public var configured: Bool
    public var prowlarrReady: Bool
    public var qbReady: Bool
    public var activeCount: Int
    public var downloadSpeedBytes: Int64
    public var uploadSpeedBytes: Int64
    public var indexers: [BTIndexerInfo]
    public var error: String

    public init(
        configured: Bool = false,
        prowlarrReady: Bool = false,
        qbReady: Bool = false,
        activeCount: Int = 0,
        downloadSpeedBytes: Int64 = 0,
        uploadSpeedBytes: Int64 = 0,
        indexers: [BTIndexerInfo] = [],
        error: String = ""
    ) {
        self.configured = configured
        self.prowlarrReady = prowlarrReady
        self.qbReady = qbReady
        self.activeCount = activeCount
        self.downloadSpeedBytes = downloadSpeedBytes
        self.uploadSpeedBytes = uploadSpeedBytes
        self.indexers = indexers
        self.error = error
    }

private struct GoBTConnectionDTO: Decodable {
    let enabled: Bool
    let prowlarrBase: String
    let qbBase: String
    let prowlarrKeyConfigured: Bool
    let qbPasswordConfigured: Bool

    enum CodingKeys: String, CodingKey {
        case enabled
        case prowlarrBase = "prowlarr_base"
        case qbBase = "qb_base"
        case prowlarrKeyConfigured = "prowlarr_key_configured"
        case qbPasswordConfigured = "qb_password_configured"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.decodeBool(.enabled)
        prowlarrBase = c.decodeString(.prowlarrBase)
        qbBase = c.decodeString(.qbBase)
        prowlarrKeyConfigured = c.decodeBool(.prowlarrKeyConfigured)
        qbPasswordConfigured = c.decodeBool(.qbPasswordConfigured)
    }
}

    enum CodingKeys: String, CodingKey {
        case configured
        case ready
        case connection
        case prowlarrReady = "prowlarr_ready"
        case qbReady = "qb_ready"
        case activeCount = "active_count"
        case downloadSpeedBytes = "download_speed_bytes"
        case uploadSpeedBytes = "upload_speed_bytes"
        case indexers
        case error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let conn = try? c.decodeIfPresent(GoBTConnectionDTO.self, forKey: .connection)
        let ready = c.decodeBool(.ready)
        configured = c.decodeBool(.configured) || (ready && (conn?.enabled ?? false))
        let derivedProwlarr = (conn?.enabled ?? false) && !(conn?.prowlarrBase.isEmpty ?? true) && (conn?.prowlarrKeyConfigured ?? false)
        let derivedQB = (conn?.enabled ?? false) && !(conn?.qbBase.isEmpty ?? true) && (conn?.qbPasswordConfigured ?? false)
        prowlarrReady = c.decodeBool(.prowlarrReady) || derivedProwlarr
        qbReady = c.decodeBool(.qbReady) || derivedQB
        activeCount = c.decodeInt(.activeCount)
        downloadSpeedBytes = c.decodeInt64(.downloadSpeedBytes)
        uploadSpeedBytes = c.decodeInt64(.uploadSpeedBytes)
        indexers = c.decodeArray(BTIndexerInfo.self, forKey: .indexers)
        error = c.decodeString(.error)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(configured, forKey: .configured)
        try c.encode(prowlarrReady, forKey: .prowlarrReady)
        try c.encode(qbReady, forKey: .qbReady)
        try c.encode(activeCount, forKey: .activeCount)
        try c.encode(downloadSpeedBytes, forKey: .downloadSpeedBytes)
        try c.encode(uploadSpeedBytes, forKey: .uploadSpeedBytes)
        try c.encode(indexers, forKey: .indexers)
        try c.encode(error, forKey: .error)
    }
}

public struct BTSearchResult: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var token: String
    public var title: String
    public var indexerName: String
    public var indexerID: Int
    public var sizeBytes: Int64
    public var seeders: Int
    public var leechers: Int
    public var publishDate: String
    public var category: String
    public var infoURL: String
    public var alreadyInLibrary: Bool

    public init(
        id: String = "",
        token: String,
        title: String,
        indexerName: String = "",
        indexerID: Int = 0,
        sizeBytes: Int64 = 0,
        seeders: Int = 0,
        leechers: Int = 0,
        publishDate: String = "",
        category: String = "",
        infoURL: String = "",
        alreadyInLibrary: Bool = false
    ) {
        self.id = id.isEmpty ? token : id
        self.token = token
        self.title = title
        self.indexerName = indexerName
        self.indexerID = indexerID
        self.sizeBytes = sizeBytes
        self.seeders = seeders
        self.leechers = leechers
        self.publishDate = publishDate
        self.category = category
        self.infoURL = infoURL
        self.alreadyInLibrary = alreadyInLibrary
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case id
        case token
        case resultToken = "result_token"
        case title
        case indexerName = "indexer_name"
        case indexer
        case indexerID = "indexer_id"
        case sizeBytes = "size_bytes"
        case size
        case seeders
        case leechers
        case publishDate = "publish_date"
        case publishTime = "publish_time"
        case category
        case infoURL = "info_url"
        case alreadyInLibrary = "already_in_library"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primaryTok = c.decodeString(.token)
        token = primaryTok.isEmpty ? c.decodeString(.resultToken) : primaryTok
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? token : rawID
        title = c.decodeString(.title)
        let idxName = c.decodeString(.indexerName)
        indexerName = idxName.isEmpty ? c.decodeString(.indexer) : idxName
        indexerID = c.decodeInt(.indexerID)
        let primarySize = c.decodeInt64(.sizeBytes)
        sizeBytes = primarySize > 0 ? primarySize : c.decodeInt64(.size)
        seeders = c.decodeInt(.seeders)
        leechers = c.decodeInt(.leechers)
        let pd = c.decodeString(.publishDate)
        publishDate = pd.isEmpty ? c.decodeString(.publishTime) : pd
        category = c.decodeString(.category)
        infoURL = c.decodeString(.infoURL)
        alreadyInLibrary = c.decodeBool(.alreadyInLibrary)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(token, forKey: .token)
        try c.encode(title, forKey: .title)
        try c.encode(indexerName, forKey: .indexerName)
        try c.encode(indexerID, forKey: .indexerID)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(seeders, forKey: .seeders)
        try c.encode(leechers, forKey: .leechers)
        try c.encode(publishDate, forKey: .publishDate)
        try c.encode(category, forKey: .category)
        try c.encode(infoURL, forKey: .infoURL)
        try c.encode(alreadyInLibrary, forKey: .alreadyInLibrary)
    }
}

public struct BTSearchResponse: Codable, Hashable, Sendable {
    public var query: String
    public var items: [BTSearchResult]
    public var total: Int

    public init(query: String = "", items: [BTSearchResult] = [], total: Int = 0) {
        self.query = query
        self.items = items
        self.total = total
    }

    enum CodingKeys: String, CodingKey {
        case query
        case items
        case resources
        case total
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = c.decodeString(.query)
        let primary = c.decodeArray(BTSearchResult.self, forKey: .items)
        items = primary.isEmpty ? c.decodeArray(BTSearchResult.self, forKey: .resources) : primary
        total = c.decodeInt(.total, default: items.count)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(query, forKey: .query)
        try c.encode(items, forKey: .items)
        try c.encode(total, forKey: .total)
    }
}

public struct BTResourceFile: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var sizeBytes: Int64
    public var index: Int
    public var selected: Bool

    public init(id: String = "", name: String, sizeBytes: Int64 = 0, index: Int = 0, selected: Bool = true) {
        self.id = id.isEmpty ? "\(index)_\(name)" : id
        self.name = name
        self.sizeBytes = sizeBytes
        self.index = index
        self.selected = selected
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case sizeBytes = "size_bytes"
        case size
        case index
        case selected
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.decodeString(.name)
        index = c.decodeInt(.index)
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? "\(index)_\(name)" : rawID
        let primarySize = c.decodeInt64(.sizeBytes)
        sizeBytes = primarySize > 0 ? primarySize : c.decodeInt64(.size)
        selected = c.decodeBool(.selected, default: true)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(index, forKey: .index)
        try c.encode(selected, forKey: .selected)
    }
}

public struct BTResourceDetail: Codable, Hashable, Sendable {
    public var token: String
    public var title: String
    public var indexerName: String
    public var sizeBytes: Int64
    public var seeders: Int
    public var leechers: Int
    public var publishDate: String
    public var overview: String
    public var posterURL: String
    public var files: [BTResourceFile]

    public init(
        token: String = "",
        title: String = "",
        indexerName: String = "",
        sizeBytes: Int64 = 0,
        seeders: Int = 0,
        leechers: Int = 0,
        publishDate: String = "",
        overview: String = "",
        posterURL: String = "",
        files: [BTResourceFile] = []
    ) {
        self.token = token
        self.title = title
        self.indexerName = indexerName
        self.sizeBytes = sizeBytes
        self.seeders = seeders
        self.leechers = leechers
        self.publishDate = publishDate
        self.overview = overview
        self.posterURL = posterURL
        self.files = files
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }

    enum CodingKeys: String, CodingKey {
        case token
        case title
        case indexerName = "indexer_name"
        case sizeBytes = "size_bytes"
        case size
        case seeders
        case leechers
        case publishDate = "publish_date"
        case overview
        case description
        case mediaInfo = "media_info"
        case posterURL = "poster_url"
        case files
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = c.decodeString(.token)
        title = c.decodeString(.title)
        indexerName = c.decodeString(.indexerName)
        let primarySize = c.decodeInt64(.sizeBytes)
        sizeBytes = primarySize > 0 ? primarySize : c.decodeInt64(.size)
        seeders = c.decodeInt(.seeders)
        leechers = c.decodeInt(.leechers)
        publishDate = c.decodeString(.publishDate)
        let ov = c.decodeString(.overview)
        if !ov.isEmpty {
            overview = ov
        } else {
            let desc = c.decodeString(.description)
            let mi = c.decodeString(.mediaInfo)
            if !desc.isEmpty && !mi.isEmpty {
                overview = "\(desc)\n\n\(mi)"
            } else {
                overview = !desc.isEmpty ? desc : mi
            }
        }
        posterURL = c.decodeString(.posterURL)
        files = c.decodeArray(BTResourceFile.self, forKey: .files)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(token, forKey: .token)
        try c.encode(title, forKey: .title)
        try c.encode(indexerName, forKey: .indexerName)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(seeders, forKey: .seeders)
        try c.encode(leechers, forKey: .leechers)
        try c.encode(publishDate, forKey: .publishDate)
        try c.encode(overview, forKey: .overview)
        try c.encode(posterURL, forKey: .posterURL)
        try c.encode(files, forKey: .files)
    }
}

public struct BTTaskItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var token: String
    public var title: String
    public var status: String
    public var progress: Double
    public var sizeBytes: Int64
    public var downloadedBytes: Int64
    public var downloadSpeedBytes: Int64
    public var uploadSpeedBytes: Int64
    public var etaSeconds: Int
    public var savePath: String
    public var error: String
    public var revision: UInt64
    public var updatedAt: String

    public init(
        id: String = "",
        token: String = "",
        title: String = "",
        status: String = "pending",
        progress: Double = 0,
        sizeBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        downloadSpeedBytes: Int64 = 0,
        uploadSpeedBytes: Int64 = 0,
        etaSeconds: Int = 0,
        savePath: String = "",
        error: String = "",
        revision: UInt64 = 0,
        updatedAt: String = ""
    ) {
        self.id = id.isEmpty ? token : id
        self.token = token
        self.title = title
        self.status = status
        self.progress = progress
        self.sizeBytes = sizeBytes
        self.downloadedBytes = downloadedBytes
        self.downloadSpeedBytes = downloadSpeedBytes
        self.uploadSpeedBytes = uploadSpeedBytes
        self.etaSeconds = etaSeconds
        self.savePath = savePath
        self.error = error
        self.revision = revision
        self.updatedAt = updatedAt
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }
    public var formattedDownloadSpeed: String { MediaFormatting.speedString(bytesPerSecond: downloadSpeedBytes) }

    enum CodingKeys: String, CodingKey {
        case id
        case token
        case title
        case status
        case stage
        case remoteState = "remote_state"
        case progress
        case sizeBytes = "size_bytes"
        case totalBytes = "total_bytes"
        case selectedBytes = "selected_bytes"
        case size
        case downloadedBytes = "downloaded_bytes"
        case downloadSpeedBytes = "download_speed_bytes"
        case uploadSpeedBytes = "upload_speed_bytes"
        case etaSeconds = "eta_seconds"
        case savePath = "save_path"
        case error
        case errorCode = "error_code"
        case revision
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = c.decodeString(.token)
        let rawID = c.decodeString(.id)
        id = rawID.isEmpty ? token : rawID
        title = c.decodeString(.title)
        let rawStatus = c.decodeString(.status)
        let rawStage = c.decodeString(.stage)
        let rawRemote = c.decodeString(.remoteState)
        status = !rawStatus.isEmpty ? rawStatus : (!rawStage.isEmpty ? rawStage : (!rawRemote.isEmpty ? rawRemote : "pending"))
        progress = c.decodeDouble(.progress)
        let primarySize = c.decodeInt64(.sizeBytes)
        let tb = c.decodeInt64(.totalBytes)
        let sb = c.decodeInt64(.selectedBytes)
        sizeBytes = primarySize > 0 ? primarySize : (tb > 0 ? tb : (sb > 0 ? sb : c.decodeInt64(.size)))
        downloadedBytes = c.decodeInt64(.downloadedBytes)
        downloadSpeedBytes = c.decodeInt64(.downloadSpeedBytes)
        uploadSpeedBytes = c.decodeInt64(.uploadSpeedBytes)
        etaSeconds = c.decodeInt(.etaSeconds)
        savePath = c.decodeString(.savePath)
        let rawErr = c.decodeString(.error)
        error = rawErr.isEmpty ? c.decodeString(.errorCode) : rawErr
        revision = c.decodeUInt64(.revision)
        updatedAt = c.decodeString(.updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(token, forKey: .token)
        try c.encode(title, forKey: .title)
        try c.encode(status, forKey: .status)
        try c.encode(progress, forKey: .progress)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(downloadedBytes, forKey: .downloadedBytes)
        try c.encode(downloadSpeedBytes, forKey: .downloadSpeedBytes)
        try c.encode(uploadSpeedBytes, forKey: .uploadSpeedBytes)
        try c.encode(etaSeconds, forKey: .etaSeconds)
        try c.encode(savePath, forKey: .savePath)
        try c.encode(error, forKey: .error)
        try c.encode(revision, forKey: .revision)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

public struct BTSubmitRequest: Codable, Hashable, Sendable {
    public var token: String
    public var savePath: String?
    public var selectedFileIndexes: [Int]?
    public var category: String?

    public init(
        token: String,
        savePath: String? = nil,
        selectedFileIndexes: [Int]? = nil,
        category: String? = nil
    ) {
        self.token = token
        self.savePath = savePath
        self.selectedFileIndexes = selectedFileIndexes
        self.category = category
    }

    enum CodingKeys: String, CodingKey {
        case token
        case savePath = "save_path"
        case selectedFileIndexes = "selected_file_indexes"
        case category
    }
}

public struct BTControlRequest: Codable, Hashable, Sendable {
    public var taskID: String
    public var action: String
    public var deleteFiles: Bool?
    public var revision: UInt64?

    public init(taskID: String, action: String, deleteFiles: Bool? = nil, revision: UInt64? = nil) {
        self.taskID = taskID
        self.action = action
        self.deleteFiles = deleteFiles
        self.revision = revision
    }

    enum CodingKeys: String, CodingKey {
        case taskID = "task_id"
        case action
        case deleteFiles = "delete_files"
        case revision = "expected_revision"
        case confirmed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taskID = c.decodeString(.taskID)
        action = c.decodeString(.action)
        deleteFiles = try? c.decodeIfPresent(Bool.self, forKey: .deleteFiles)
        revision = try? c.decodeIfPresent(UInt64.self, forKey: .revision)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(taskID, forKey: .taskID)
        let mappedAction: String
        var shouldConfirm = false
        switch action {
        case "pause": mappedAction = "stop"
        case "resume": mappedAction = "start"
        case "delete":
            mappedAction = (deleteFiles == true) ? "cancel_delete" : "cancel_stop"
            shouldConfirm = true
        default:
            mappedAction = action
        }
        try c.encode(mappedAction, forKey: .action)
        try c.encodeIfPresent(deleteFiles, forKey: .deleteFiles)
        try c.encodeIfPresent(revision, forKey: .revision)
        if shouldConfirm {
            try c.encode(true, forKey: .confirmed)
        }
    }
}

public struct BrowserDownloadItem: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var status: String
    public var progress: Double
    public var sizeBytes: Int64
    public var downloadedBytes: Int64
    public var speedBytes: Int64
    public var videoID: Int?
    public var error: String
    public var createdAt: String

    public init(
        id: String,
        title: String = "",
        url: String = "",
        status: String = "",
        progress: Double = 0,
        sizeBytes: Int64 = 0,
        downloadedBytes: Int64 = 0,
        speedBytes: Int64 = 0,
        videoID: Int? = nil,
        error: String = "",
        createdAt: String = ""
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.status = status
        self.progress = progress
        self.sizeBytes = sizeBytes
        self.downloadedBytes = downloadedBytes
        self.speedBytes = speedBytes
        self.videoID = videoID
        self.error = error
        self.createdAt = createdAt
    }

    public var formattedSize: String { MediaFormatting.fileSizeString(bytes: sizeBytes) }
    public var formattedSpeed: String { MediaFormatting.speedString(bytesPerSecond: speedBytes) }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case filename
        case url
        case status
        case state
        case progress
        case sizeBytes = "size_bytes"
        case downloadedBytes = "downloaded_bytes"
        case bytesWritten = "bytes_written"
        case speedBytes = "speed_bytes"
        case videoID = "video_id"
        case error
        case createdAt = "created_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeString(.id)
        let rawTitle = c.decodeString(.title)
        title = rawTitle.isEmpty ? c.decodeString(.filename) : rawTitle
        url = c.decodeString(.url)
        let rawStatus = c.decodeString(.status)
        status = rawStatus.isEmpty ? c.decodeString(.state) : rawStatus
        progress = c.decodeDouble(.progress)
        sizeBytes = c.decodeInt64(.sizeBytes)
        let dl = c.decodeInt64(.downloadedBytes)
        downloadedBytes = dl > 0 ? dl : c.decodeInt64(.bytesWritten)
        speedBytes = c.decodeInt64(.speedBytes)
        if let vid = c.decodeOptionalInt(.videoID), vid > 0 {
            videoID = vid
        } else {
            videoID = nil
        }
        error = c.decodeString(.error)
        createdAt = c.decodeString(.createdAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(url, forKey: .url)
        try c.encode(status, forKey: .status)
        try c.encode(progress, forKey: .progress)
        try c.encode(sizeBytes, forKey: .sizeBytes)
        try c.encode(downloadedBytes, forKey: .downloadedBytes)
        try c.encode(speedBytes, forKey: .speedBytes)
        try c.encodeIfPresent(videoID, forKey: .videoID)
        try c.encode(error, forKey: .error)
        try c.encode(createdAt, forKey: .createdAt)
    }
}

public struct DownloadsResponse: Codable, Hashable, Sendable {
    public var btTasks: [BTTaskItem]
    public var browserDownloads: [BrowserDownloadItem]
    public var activeCount: Int

    public init(btTasks: [BTTaskItem] = [], browserDownloads: [BrowserDownloadItem] = [], activeCount: Int = 0) {
        self.btTasks = btTasks
        self.browserDownloads = browserDownloads
        self.activeCount = activeCount
    }

    enum CodingKeys: String, CodingKey {
        case btTasks = "bt_tasks"
        case browserDownloads = "browser_downloads"
        case browserTasks = "browser_tasks"
        case activeCount = "active_count"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        btTasks = c.decodeArray(BTTaskItem.self, forKey: .btTasks)
        let primary = c.decodeArray(BrowserDownloadItem.self, forKey: .browserDownloads)
        browserDownloads = primary.isEmpty ? c.decodeArray(BrowserDownloadItem.self, forKey: .browserTasks) : primary
        let computedActive = btTasks.filter { !["completed", "done", "failed", "cancelled", "imported"].contains($0.status.lowercased()) }.count
            + browserDownloads.filter { !["completed", "done", "failed", "cancelled", "imported"].contains($0.status.lowercased()) }.count
        activeCount = c.decodeInt(.activeCount, default: computedActive)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(btTasks, forKey: .btTasks)
        try c.encode(browserDownloads, forKey: .browserDownloads)
        try c.encode(activeCount, forKey: .activeCount)
    }
}

// MARK: - SSE Event Payloads

public struct MediaStateEvent: Codable, Hashable, Sendable {
    public var seq: UInt64
    public var kind: String
    public var action: String
    public var source: String
    public var ids: [Int]
    public var removedIDs: [Int]
    public var at: String

    public init(
        seq: UInt64 = 0,
        kind: String = "",
        action: String = "",
        source: String = "",
        ids: [Int] = [],
        removedIDs: [Int] = [],
        at: String = ""
    ) {
        self.seq = seq
        self.kind = kind
        self.action = action
        self.source = source
        self.ids = ids
        self.removedIDs = removedIDs
        self.at = at
    }

    enum CodingKeys: String, CodingKey {
        case seq
        case kind
        case action
        case source
        case ids
        case removedIDs = "removed_ids"
        case at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = c.decodeUInt64(.seq)
        kind = c.decodeString(.kind)
        action = c.decodeString(.action)
        source = c.decodeString(.source)
        ids = c.decodeArray(Int.self, forKey: .ids)
        removedIDs = c.decodeArray(Int.self, forKey: .removedIDs)
        at = c.decodeString(.at)
    }
}

public struct TasksSSEEvent: Codable, Hashable, Sendable {
    public var activeCount: Int
    public var failedCount: Int
    public var tasks: [BackgroundTaskItem]

    public init(activeCount: Int = 0, failedCount: Int = 0, tasks: [BackgroundTaskItem] = []) {
        self.activeCount = activeCount
        self.failedCount = failedCount
        self.tasks = tasks
    }

    enum CodingKeys: String, CodingKey {
        case activeCount = "active_count"
        case failedCount = "failed_count"
        case tasks
        case running
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTasks = c.decodeArray(BackgroundTaskItem.self, forKey: .tasks)
        if !decodedTasks.isEmpty {
            tasks = decodedTasks
        } else {
            let runningKeys = c.decodeArray(String.self, forKey: .running)
            tasks = runningKeys.map { BackgroundTaskItem(key: $0, status: "running") }
        }
        activeCount = c.decodeInt(.activeCount, default: tasks.filter(\.isRunning).count)
        failedCount = c.decodeInt(.failedCount)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activeCount, forKey: .activeCount)
        try c.encode(failedCount, forKey: .failedCount)
        try c.encode(tasks, forKey: .tasks)
    }
}
