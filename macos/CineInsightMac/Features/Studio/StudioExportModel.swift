import Foundation

// MARK: - Pure Export Sheet Models & Aggregation Helpers (Testable without UI)

struct StudioExportWarningEntry: Identifiable, Equatable, Sendable {
    let id: String
    let key: String
    let itemLabel: String
    let message: String
}

struct StudioExportWarningGroup: Identifiable, Equatable, Sendable {
    let id: String
    let code: String
    let message: String
    let keys: [String]
    let itemLabels: [String]
    let rawEntries: [StudioExportWarningEntry]
    let hasDistinctRawMessages: Bool
    let unitLabel: String

    init(
        id: String,
        code: String,
        message: String,
        keys: [String],
        itemLabels: [String],
        rawEntries: [StudioExportWarningEntry],
        hasDistinctRawMessages: Bool,
        unitLabel: String = "项"
    ) {
        self.id = id
        self.code = code
        self.message = message
        self.keys = keys
        self.itemLabels = itemLabels
        self.rawEntries = rawEntries
        self.hasDistinctRawMessages = hasDistinctRawMessages
        self.unitLabel = unitLabel
    }

    var count: Int { keys.count }

    var headlineText: String {
        if count > 1 {
            if unitLabel == "段" {
                return "\(message)（影响 \(String(count)) 段）"
            }
            return "\(message)（共 \(String(count)) \(unitLabel)）"
        }
        if let label = itemLabels.first, !label.isEmpty, !message.contains("《") {
            return "\(label)：\(message)"
        }
        return message
    }

    var affectedItemsSummary: String? {
        guard count > 1, !itemLabels.isEmpty else { return nil }
        if itemLabels.count <= 3 {
            return itemLabels.joined(separator: "、")
        }
        return "\(itemLabels.prefix(3).joined(separator: "、")) 等 \(String(itemLabels.count)) \(unitLabel)"
    }

    var canExpandDetails: Bool {
        count > 1 && (hasDistinctRawMessages || rawEntries.count > 1)
    }

    func isAcknowledged(in acknowledgedKeys: Set<String>) -> Bool {
        !keys.isEmpty && keys.allSatisfy { acknowledgedKeys.contains($0) }
    }

    func needsAttention(highlightedKeys: Set<String>, acknowledgedKeys: Set<String>) -> Bool {
        !isAcknowledged(in: acknowledgedKeys) && keys.contains { highlightedKeys.contains($0) }
    }

    func toggle(in acknowledgedKeys: inout Set<String>, highlightedKeys: inout Set<String>) {
        if isAcknowledged(in: acknowledgedKeys) {
            for k in keys { acknowledgedKeys.remove(k) }
        } else {
            for k in keys {
                acknowledgedKeys.insert(k)
                highlightedKeys.remove(k)
            }
        }
    }
}

struct StudioExportErrorGroup: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let issues: [EditIssue]
}

struct StudioExportMultiDisplay: Equatable, Sendable {
    let outputCountText: String
    let durationText: String
    let sizeText: String
}

struct StudioExportMultiSummary: Equatable, Sendable {
    let outputCount: Int
    let totalSourceDurationMS: Int64
    let totalOutputDurationMS: Int64
    let totalEstimatedBytes: Int64
    let freeBytes: Int64

    var durationDeltaMS: Int64 {
        totalOutputDurationMS - totalSourceDurationMS
    }

    static func display(
        preflight: EditPreflight?,
        isChecking: Bool = false,
        fallbackItemCount: Int = 0
    ) -> StudioExportMultiDisplay {
        if isChecking || preflight == nil {
            let countText = fallbackItemCount > 0 ? "\(fallbackItemCount) 集（检查中…）" : "检查中…"
            return StudioExportMultiDisplay(
                outputCountText: countText,
                durationText: "检查中…",
                sizeText: "检查中…"
            )
        }
        guard let preflight, !preflight.outputs.isEmpty else {
            return StudioExportMultiDisplay(
                outputCountText: "没有可导出的内容",
                durationText: "—",
                sizeText: "—"
            )
        }

        let stats = summarize(preflight: preflight)
        let durationText: String = {
            guard stats.totalSourceDurationMS > 0 || stats.totalOutputDurationMS > 0 else {
                return "—"
            }
            let base = "\(MediaFormatting.durationString(milliseconds: stats.totalSourceDurationMS)) → \(MediaFormatting.durationString(milliseconds: stats.totalOutputDurationMS))"
            let delta = stats.durationDeltaMS
            if delta < 0 {
                return "\(base)（共去掉 \(MediaFormatting.durationString(milliseconds: -delta))）"
            }
            return base
        }()

        let sizeText: String = {
            var parts: [String] = []
            if stats.totalEstimatedBytes > 0 {
                parts.append(MediaFormatting.fileSizeString(bytes: stats.totalEstimatedBytes))
            }
            if stats.freeBytes > 0 {
                parts.append("磁盘可用 \(MediaFormatting.fileSizeString(bytes: stats.freeBytes))")
            }
            return parts.isEmpty ? "—" : parts.joined(separator: "，")
        }()

        return StudioExportMultiDisplay(
            outputCountText: "\(stats.outputCount) 集（全部另存为新视频，原片不动）",
            durationText: durationText,
            sizeText: sizeText
        )
    }

    static func summarize(preflight: EditPreflight) -> StudioExportMultiSummary {
        let sourceDurByID: [Int: Int64] = Dictionary(
            preflight.sources.map { ($0.videoID, max(0, $0.durationMS)) },
            uniquingKeysWith: { first, _ in first }
        )

        var totalSourceDur: Int64 = 0
        var totalOutputDur: Int64 = 0
        var totalEstBytes: Int64 = 0
        var minFree: Int64 = 0

        for output in preflight.outputs {
            totalOutputDur += max(0, output.durationMS)
            totalEstBytes += max(0, output.estimatedBytes)
            if output.freeBytes > 0 {
                minFree = (minFree == 0) ? output.freeBytes : min(minFree, output.freeBytes)
            }
            if !output.videoIDs.isEmpty {
                for vid in output.videoIDs {
                    totalSourceDur += sourceDurByID[vid] ?? 0
                }
            }
        }
        if totalSourceDur == 0 && !preflight.sources.isEmpty {
            totalSourceDur = preflight.sources.reduce(0) { $0 + max(0, $1.durationMS) }
        }

        return StudioExportMultiSummary(
            outputCount: preflight.outputs.count,
            totalSourceDurationMS: totalSourceDur,
            totalOutputDurationMS: totalOutputDur,
            totalEstimatedBytes: totalEstBytes,
            freeBytes: minFree
        )
    }
}

enum StudioExportIssueOrganizer {
    static func sourceLabel(
        seq: Int,
        videoID: Int,
        sources: [EditPreflightSource],
        includeSeqPrefix: Bool = true
    ) -> String {
        if videoID > 0, let src = sources.first(where: { $0.videoID == videoID }), !src.name.isEmpty {
            let clean = MediaFormatting.cleanTitle(src.name)
            return (includeSeqPrefix && seq > 0) ? "第 \(seq) 集 · \(clean)" : clean
        }
        if includeSeqPrefix && seq > 0 {
            return "第 \(seq) 集"
        }
        return ""
    }

    /// Generic per-code summary title used when multi-output warnings share a code
    /// but have item-specific messages (e.g. containing `《片名》` or per-item stream counts).
    static func genericTitle(forWarningCode code: String, fallback: String) -> String {
        switch code {
        case "dolby_vision":
            return "杜比视界元数据无法保留"
        case "sidecar_unsupported":
            return "非 .srt 旁挂字幕不随成品复制"
        case "crop_subtitle_position":
            return "含内嵌字幕，裁剪后字幕定位可能受影响"
        case "graphic_subtitle_cut":
            return "图形字幕跨切点的一条会被截断或丢失"
        case "track_fill":
            return "部分片段的音轨将填充静音或字幕留空"
        case "track_unused":
            return "部分音轨或字幕轨不在输出中"
        case "scale":
            return "画面尺寸不一致，将按比例缩放并居中加黑边"
        case "upscale":
            return "长版画面将按比例缩放并居中加黑边"
        case "fps":
            return "帧率不一致，将按目标帧率转换"
        case "fast_cut_points":
            return "快速模式按关键帧切，切点会前移"
        default:
            return fallback
        }
    }

    /// Groups preflight warnings.
    /// - When `groupByCode` is false, keeps every warning individually.
    /// - When `groupByCode` is true (e.g. `trim_intro` or `merge`), collapses warnings sharing a `code`
    ///   into one checkbox with a generic headline + expandable raw details, while still preserving and
    ///   submitting EVERY underlying `key` in `acknowledged_warnings`.
    static func groupWarnings(
        _ warnings: [EditIssue],
        sources: [EditPreflightSource],
        groupByCode: Bool,
        unitLabel: String = "项",
        includeSeqPrefix: Bool = true
    ) -> [StudioExportWarningGroup] {
        guard !warnings.isEmpty else { return [] }

        if !groupByCode {
            return warnings.map { warn in
                let msg = warn.message.isEmpty ? warn.code : warn.message
                let entry = StudioExportWarningEntry(id: warn.id, key: warn.key, itemLabel: "", message: msg)
                return StudioExportWarningGroup(
                    id: warn.id,
                    code: warn.code,
                    message: msg,
                    keys: warn.key.isEmpty ? [] : [warn.key],
                    itemLabels: [],
                    rawEntries: [entry],
                    hasDistinctRawMessages: false,
                    unitLabel: unitLabel
                )
            }
        }

        struct Bucket {
            let code: String
            var keys: [String] = []
            var seenKeys: Set<String> = []
            var labels: [String] = []
            var seenLabels: Set<String> = []
            var entries: [StudioExportWarningEntry] = []
            var distinctMessages: Set<String> = []
        }

        var order: [String] = []
        var bucketMap: [String: Bucket] = [:]

        for warn in warnings {
            let msg = warn.message.isEmpty ? warn.code : warn.message
            let groupKey = warn.code.isEmpty ? msg : warn.code
            if bucketMap[groupKey] == nil {
                order.append(groupKey)
                bucketMap[groupKey] = Bucket(code: warn.code)
            }
            var bucket = bucketMap[groupKey]!
            if !warn.key.isEmpty && !bucket.seenKeys.contains(warn.key) {
                bucket.seenKeys.insert(warn.key)
                bucket.keys.append(warn.key)
            }
            let label = sourceLabel(
                seq: warn.seq,
                videoID: warn.videoID,
                sources: sources,
                includeSeqPrefix: includeSeqPrefix
            )
            if !label.isEmpty && !bucket.seenLabels.contains(label) {
                bucket.seenLabels.insert(label)
                bucket.labels.append(label)
            }
            bucket.distinctMessages.insert(msg)
            bucket.entries.append(
                StudioExportWarningEntry(
                    id: warn.id,
                    key: warn.key,
                    itemLabel: label,
                    message: msg
                )
            )
            bucketMap[groupKey] = bucket
        }

        return order.compactMap { groupKey in
            guard let b = bucketMap[groupKey] else { return nil }
            let hasDistinct = b.distinctMessages.count > 1
            let firstMsg = b.entries.first?.message ?? b.code
            let title: String
            if b.entries.count > 1 && hasDistinct {
                title = genericTitle(forWarningCode: b.code, fallback: firstMsg)
            } else {
                title = firstMsg
            }
            return StudioExportWarningGroup(
                id: groupKey,
                code: b.code,
                message: title,
                keys: b.keys,
                itemLabels: b.labels,
                rawEntries: b.entries,
                hasDistinctRawMessages: hasDistinct,
                unitLabel: unitLabel
            )
        }
    }

    static func groupWarnings(
        _ warnings: [EditIssue],
        sources: [EditPreflightSource],
        isMultiOutput: Bool
    ) -> [StudioExportWarningGroup] {
        groupWarnings(warnings, sources: sources, groupByCode: isMultiOutput)
    }

    /// Groups preflight errors by episode/item for multi-output exports; flat list for single-output.
    static func groupErrors(
        _ errors: [EditIssue],
        sources: [EditPreflightSource],
        isMultiOutput: Bool
    ) -> [StudioExportErrorGroup] {
        guard !errors.isEmpty else { return [] }
        if !isMultiOutput {
            return [StudioExportErrorGroup(id: "all", title: "", issues: errors)]
        }

        var order: [String] = []
        var map: [String: (title: String, issues: [EditIssue])] = [:]
        for err in errors {
            let key = "\(err.seq):\(err.videoID)"
            if map[key] == nil {
                order.append(key)
                let label = sourceLabel(seq: err.seq, videoID: err.videoID, sources: sources)
                map[key] = (label.isEmpty ? "整体问题" : label, [])
            }
            map[key]?.issues.append(err)
        }
        return order.compactMap { key in
            guard let entry = map[key] else { return nil }
            return StudioExportErrorGroup(id: key, title: entry.title, issues: entry.issues)
        }
    }

    /// Returns all acknowledged keys ordered according to `warnings` so queue payload is deterministic.
    static func orderedAcknowledgedKeys(
        from warnings: [EditIssue],
        acknowledgedSet: Set<String>
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for warn in warnings {
            if !warn.key.isEmpty && acknowledgedSet.contains(warn.key) && !seen.contains(warn.key) {
                seen.insert(warn.key)
                result.append(warn.key)
            }
        }
        return result
    }
}

enum StudioTrackChoiceHelper {
    static func isCandidateSelected(
        tracks: EditTrackChoices,
        conflict: EditTrackConflict,
        streamIndex: Int
    ) -> Bool {
        let list = conflict.kind == "subtitle" ? tracks.subtitle : tracks.audio
        return list.contains {
            $0.output == conflict.outputIndex &&
            $0.videoID == conflict.videoID &&
            $0.scopeVideoID == conflict.scopeVideoID &&
            $0.choice == VideoEditTrackChoiceKind.stream &&
            $0.streamIndex == streamIndex
        }
    }

    static func isFillSelected(
        tracks: EditTrackChoices,
        conflict: EditTrackConflict,
        fill: String
    ) -> Bool {
        let list = conflict.kind == "subtitle" ? tracks.subtitle : tracks.audio
        let targetVideoID = fill == VideoEditTrackChoiceKind.drop ? 0 : conflict.videoID
        return list.contains {
            $0.output == conflict.outputIndex &&
            $0.videoID == targetVideoID &&
            $0.scopeVideoID == conflict.scopeVideoID &&
            $0.choice == fill
        }
    }

    static func applyingChoice(
        to tracks: EditTrackChoices,
        conflict: EditTrackConflict,
        choice: String,
        streamIndex: Int
    ) -> EditTrackChoices {
        var updated = tracks
        let targetVideoID = choice == VideoEditTrackChoiceKind.drop ? 0 : conflict.videoID
        let entry = EditTrackChoice(
            scopeVideoID: conflict.scopeVideoID,
            output: conflict.outputIndex,
            videoID: targetVideoID,
            choice: choice,
            streamIndex: choice == VideoEditTrackChoiceKind.stream ? streamIndex : -1
        )

        func upsert(into array: inout [EditTrackChoice]) {
            array.removeAll {
                $0.output == conflict.outputIndex &&
                $0.scopeVideoID == conflict.scopeVideoID &&
                ($0.videoID == conflict.videoID || $0.videoID == 0 || choice == VideoEditTrackChoiceKind.drop)
            }
            array.append(entry)
        }

        if conflict.kind == "subtitle" {
            upsert(into: &updated.subtitle)
        } else {
            upsert(into: &updated.audio)
        }
        return updated
    }
}
