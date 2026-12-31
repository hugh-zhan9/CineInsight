import Foundation

// MARK: - Pure Export Sheet Models & Aggregation Helpers (Testable without UI)

struct StudioExportWarningGroup: Identifiable, Equatable, Sendable {
    let id: String
    let code: String
    let message: String
    let keys: [String]
    let itemLabels: [String]

    var count: Int { keys.count }

    var headlineText: String {
        if count > 1 {
            return "\(message)（共 \(count) 项）"
        }
        if let label = itemLabels.first, !label.isEmpty {
            return "\(label)：\(message)"
        }
        return message
    }

    var affectedItemsSummary: String? {
        guard count > 1, !itemLabels.isEmpty else { return nil }
        if itemLabels.count <= 3 {
            return itemLabels.joined(separator: "、")
        }
        return "\(itemLabels.prefix(3).joined(separator: "、")) 等 \(itemLabels.count) 项"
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

struct StudioExportMultiSummary: Equatable, Sendable {
    let outputCount: Int
    let totalSourceDurationMS: Int64
    let totalOutputDurationMS: Int64
    let totalEstimatedBytes: Int64
    let freeBytes: Int64

    var durationDeltaMS: Int64 {
        totalOutputDurationMS - totalSourceDurationMS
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
    static func sourceLabel(seq: Int, videoID: Int, sources: [EditPreflightSource]) -> String {
        if videoID > 0, let src = sources.first(where: { $0.videoID == videoID }), !src.name.isEmpty {
            let clean = MediaFormatting.cleanTitle(src.name)
            return seq > 0 ? "第 \(seq) 集 · \(clean)" : clean
        }
        if seq > 0 {
            return "第 \(seq) 集"
        }
        return ""
    }

    /// Groups preflight warnings.
    /// For single-output exports, preserves each warning individually.
    /// For multi-output exports (e.g. `trim_intro`), merges warnings sharing `(code, message)` so users
    /// don't have to tick 200 checkboxes while submitting EVERY underlying `key` in `acknowledged_warnings`.
    static func groupWarnings(
        _ warnings: [EditIssue],
        sources: [EditPreflightSource],
        isMultiOutput: Bool
    ) -> [StudioExportWarningGroup] {
        guard !warnings.isEmpty else { return [] }

        if !isMultiOutput {
            return warnings.map { warn in
                let msg = warn.message.isEmpty ? warn.code : warn.message
                return StudioExportWarningGroup(
                    id: warn.id,
                    code: warn.code,
                    message: msg,
                    keys: warn.key.isEmpty ? [] : [warn.key],
                    itemLabels: []
                )
            }
        }

        var order: [String] = []
        var bucketMap: [String: (code: String, message: String, keys: [String], seenKeys: Set<String>, labels: [String], seenLabels: Set<String>)] = [:]

        for warn in warnings {
            let msg = warn.message.isEmpty ? warn.code : warn.message
            let groupKey = "\(warn.code)\u{1F}\(msg)"
            if bucketMap[groupKey] == nil {
                order.append(groupKey)
                bucketMap[groupKey] = (warn.code, msg, [], [], [], [])
            }
            var bucket = bucketMap[groupKey]!
            if !warn.key.isEmpty && !bucket.seenKeys.contains(warn.key) {
                bucket.seenKeys.insert(warn.key)
                bucket.keys.append(warn.key)
            }
            let label = sourceLabel(seq: warn.seq, videoID: warn.videoID, sources: sources)
            if !label.isEmpty && !bucket.seenLabels.contains(label) {
                bucket.seenLabels.insert(label)
                bucket.labels.append(label)
            }
            bucketMap[groupKey] = bucket
        }

        return order.compactMap { groupKey in
            guard let b = bucketMap[groupKey] else { return nil }
            return StudioExportWarningGroup(
                id: groupKey,
                code: b.code,
                message: b.message,
                keys: b.keys,
                itemLabels: b.labels
            )
        }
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
