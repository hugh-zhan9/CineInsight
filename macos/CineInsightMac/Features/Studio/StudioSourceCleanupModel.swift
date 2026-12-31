import Foundation

struct StudioSourceCleanupItem: Identifiable, Equatable, Sendable {
    var id: Int { videoID }
    let videoID: Int
    let outputVideoID: Int?
    let name: String
    let sizeBytes: Int64
    let sourceVersion: String
    let isAvailable: Bool
    let availabilityText: String
    let roleLabel: String?
    var isSelected: Bool
    var failureMessage: String?
}

struct StudioSourceCleanupState: Equatable, Sendable {
    var items: [StudioSourceCleanupItem]
    var hasReviewedOutputs: Bool = false
    var succeededCount: Int = 0
    var isSubmitting: Bool = false

    var selectedAvailableItems: [StudioSourceCleanupItem] {
        items.filter { $0.isAvailable && $0.isSelected }
    }

    var availableCount: Int {
        items.filter(\.isAvailable).count
    }

    var failedCount: Int {
        items.filter { $0.failureMessage != nil }.count
    }

    /// Gate: user MUST check "成品我看过了，没有问题" AND select at least one available source.
    var canSubmit: Bool {
        hasReviewedOutputs && !selectedAvailableItems.isEmpty && !isSubmitting
    }

    mutating func toggleSelection(videoID: Int) {
        guard let idx = items.firstIndex(where: { $0.videoID == videoID }),
              items[idx].isAvailable
        else { return }
        items[idx].isSelected.toggle()
    }

    /// Applies the per-item trash outcome: removes succeeded items; keeps failed items in list with their error.
    mutating func applyTrashResult(videoID: Int, errorMessage: String?) {
        if let errorMessage, !errorMessage.isEmpty {
            if let idx = items.firstIndex(where: { $0.videoID == videoID }) {
                items[idx].failureMessage = errorMessage
                items[idx].isSelected = true
            }
        } else {
            items.removeAll { $0.videoID == videoID }
            succeededCount += 1
        }
    }
}

/// Pure selection & filtering logic for「清理原片…」dialog (unit-testable without UI).
enum StudioSourceCleanupLogic {
    /// Builds source cleanup rows for a completed or partial project.
    /// - Partial projects ONLY include sources from items whose status is `completed`.
    /// - Default selection: all available sources for `trim_intro` and `merge`; ONLY the long video for `hd_replace`.
    static func buildState(
        project: EditProjectView,
        sources: [EditSourceInfo]
    ) -> StudioSourceCleanupState {
        let completedItems = project.items.filter { $0.status == VideoEditProjectStatus.completed }
        guard !completedItems.isEmpty else {
            return StudioSourceCleanupState(items: [])
        }

        let sourceByID: [Int: EditSourceInfo] = Dictionary(
            sources.map { ($0.videoID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var orderedVideoIDs: [Int] = []
        var seen: Set<Int> = []
        var outputIDBySourceVideoID: [Int: Int] = [:]

        func appendUnique(_ id: Int, outputID: Int?) {
            guard id > 0 else { return }
            if let outputID, outputID > 0, outputIDBySourceVideoID[id] == nil {
                outputIDBySourceVideoID[id] = outputID
            }
            guard !seen.contains(id) else { return }
            seen.insert(id)
            orderedVideoIDs.append(id)
        }

        let hdLongVideoID: Int
        let hdVideoID: Int
        if project.kind == VideoEditKind.hdReplace {
            let firstOutputID = completedItems.first?.outputVideoID
            hdLongVideoID = project.recipe.hdReplace?.longVideoID ?? completedItems.first?.sourceVideoIDs.first ?? 0
            hdVideoID = project.recipe.hdReplace?.hdVideoID ?? (completedItems.first?.sourceVideoIDs.dropFirst().first ?? 0)
            appendUnique(hdLongVideoID, outputID: firstOutputID)
            appendUnique(hdVideoID, outputID: firstOutputID)
            for item in completedItems {
                for vid in item.sourceVideoIDs {
                    appendUnique(vid, outputID: item.outputVideoID)
                }
            }
        } else {
            hdLongVideoID = 0
            hdVideoID = 0
            for item in completedItems {
                for vid in item.sourceVideoIDs {
                    appendUnique(vid, outputID: item.outputVideoID)
                }
            }
            if orderedVideoIDs.isEmpty && project.kind == VideoEditKind.merge {
                let firstOutputID = completedItems.first?.outputVideoID
                for src in project.recipe.merge?.sources ?? [] {
                    appendUnique(src.videoID, outputID: firstOutputID)
                }
            }
        }

        let rows: [StudioSourceCleanupItem] = orderedVideoIDs.map { vid in
            let info = sourceByID[vid]
            let isAvailable = info?.isAvailable ?? false
            let displayName: String = {
                if let info {
                    if !info.name.isEmpty { return info.name }
                    if !info.title.isEmpty { return info.title }
                }
                return "视频 #\(vid)"
            }()
            let availabilityText: String = {
                guard let info else { return "原片已不在" }
                if info.isAvailable { return "原片还在" }
                if info.isMissing { return "原片已不在" }
                return info.errorMessage.isEmpty ? "原片不可用" : info.errorMessage
            }()
            let roleLabel: String? = {
                guard project.kind == VideoEditKind.hdReplace else { return nil }
                if vid == hdLongVideoID { return "长版" }
                if vid == hdVideoID { return "高清版" }
                return nil
            }()
            let defaultSelected: Bool = {
                guard isAvailable else { return false }
                if project.kind == VideoEditKind.hdReplace {
                    return vid == hdLongVideoID
                }
                return true
            }()

            return StudioSourceCleanupItem(
                videoID: vid,
                outputVideoID: outputIDBySourceVideoID[vid],
                name: displayName,
                sizeBytes: info?.sizeBytes ?? 0,
                sourceVersion: info?.sourceVersion ?? "",
                isAvailable: isAvailable,
                availabilityText: availabilityText,
                roleLabel: roleLabel,
                isSelected: defaultSelected,
                failureMessage: nil
            )
        }

        return StudioSourceCleanupState(items: rows)
    }

    static let missingOutputMessage = "成品已不在，未清理"
}
