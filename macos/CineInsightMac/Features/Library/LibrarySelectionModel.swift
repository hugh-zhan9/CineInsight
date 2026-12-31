import Foundation

enum LibrarySelectionModifier: Equatable, Sendable {
    case none
    case command
    case shift
}

/// Pure, UI-independent multi-selection state for `LibraryView`.
/// Handles ⌘ toggle, ⇧ range selection with anchor preservation, ⌘A select all loaded,
/// load-more / silent-refresh retention, and Studio batch count limits.
struct LibrarySelectionState: Equatable, Sendable {
    static let minBatchCount = 2
    static let maxMergeCount = 500
    static let maxTrimIntroCount = 200

    private(set) var isSelecting: Bool = false
    private(set) var selectedIDs: Set<Int> = []
    private(set) var anchorID: Int? = nil

    var count: Int { selectedIDs.count }

    var canMerge: Bool {
        count >= Self.minBatchCount && count <= Self.maxMergeCount
    }

    var canTrimIntro: Bool {
        count >= Self.minBatchCount && count <= Self.maxTrimIntroCount
    }

    var mergeDisabledReason: String? {
        if count < Self.minBatchCount {
            return "合并至少需要选择 \(Self.minBatchCount) 部视频"
        }
        if count > Self.maxMergeCount {
            return "合并最多支持 \(Self.maxMergeCount) 部视频"
        }
        return nil
    }

    var trimIntroDisabledReason: String? {
        if count < Self.minBatchCount {
            return "去片头片尾至少需要选择 \(Self.minBatchCount) 部视频"
        }
        if count > Self.maxTrimIntroCount {
            return "去片头片尾最多支持 \(Self.maxTrimIntroCount) 部视频"
        }
        return nil
    }

    /// Concise inline notice shown in the bottom bar when selection violates a limit.
    var limitNoticeText: String? {
        if count > Self.maxMergeCount {
            return "合并上限 \(Self.maxMergeCount) 部，去片头片尾上限 \(Self.maxTrimIntroCount) 部"
        }
        if count > Self.maxTrimIntroCount {
            return "去片头片尾最多支持 \(Self.maxTrimIntroCount) 部"
        }
        return nil
    }

    mutating func enterSelectionMode() {
        isSelecting = true
    }

    mutating func exitSelectionMode() {
        isSelecting = false
        selectedIDs.removeAll()
        anchorID = nil
    }

    mutating func toggleSelectionMode() {
        if isSelecting {
            exitSelectionMode()
        } else {
            enterSelectionMode()
        }
    }

    /// Handles a card click. Returns `true` if handled as selection, `false` if normal detail navigation should proceed.
    @discardableResult
    mutating func handleCardClick(
        videoID: Int,
        orderedIDs: [Int],
        modifier: LibrarySelectionModifier
    ) -> Bool {
        if !isSelecting {
            switch modifier {
            case .none:
                return false
            case .command, .shift:
                isSelecting = true
                selectedIDs = [videoID]
                anchorID = videoID
                return true
            }
        }

        switch modifier {
        case .none, .command:
            if selectedIDs.contains(videoID) {
                selectedIDs.remove(videoID)
            } else {
                selectedIDs.insert(videoID)
            }
            anchorID = videoID
            return true

        case .shift:
            if let anchor = anchorID,
               let startIdx = orderedIDs.firstIndex(of: anchor),
               let endIdx = orderedIDs.firstIndex(of: videoID) {
                let lower = min(startIdx, endIdx)
                let upper = max(startIdx, endIdx)
                for idx in lower...upper {
                    selectedIDs.insert(orderedIDs[idx])
                }
            } else {
                selectedIDs.insert(videoID)
                anchorID = videoID
            }
            return true
        }
    }

    mutating func selectAll(orderedIDs: [Int]) {
        guard !orderedIDs.isEmpty else { return }
        isSelecting = true
        selectedIDs = Set(orderedIDs)
        if anchorID == nil || !orderedIDs.contains(anchorID!) {
            anchorID = orderedIDs.first
        }
    }

    mutating func removeVideo(id: Int) {
        selectedIDs.remove(id)
        if anchorID == id {
            anchorID = nil
        }
    }

    /// Preserves selection across load-more and silent refresh.
    mutating func preserveAcrossRefresh(loadedIDs: [Int]) {
        if let anchor = anchorID, !selectedIDs.contains(anchor) && !loadedIDs.contains(anchor) {
            anchorID = nil
        }
    }

    /// Returns selected IDs ordered by current list order, appending any remaining selected IDs deterministically.
    func orderedSelectedIDs(matching orderedIDs: [Int]) -> [Int] {
        var result: [Int] = []
        var seen: Set<Int> = []
        for id in orderedIDs where selectedIDs.contains(id) && !seen.contains(id) {
            seen.insert(id)
            result.append(id)
        }
        let remainder = selectedIDs.subtracting(seen).sorted()
        result.append(contentsOf: remainder)
        return result
    }
}

/// Pure guard determining whether the library multi-select key monitor should handle ⌘A / Esc.
enum LibrarySelectionShortcutGuard {
    static func shouldHandle(
        canUseMultiSelect: Bool,
        hasActiveOverlayOrSheet: Bool,
        eventWindowIdentifier: String?,
        mainWindowIdentifier: String,
        windowHasAttachedSheet: Bool,
        isTextInputFocused: Bool
    ) -> Bool {
        guard canUseMultiSelect, !hasActiveOverlayOrSheet else { return false }
        guard eventWindowIdentifier == mainWindowIdentifier else { return false }
        guard !windowHasAttachedSheet else { return false }
        guard !isTextInputFocused else { return false }
        return true
    }
}
