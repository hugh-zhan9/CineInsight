import Foundation

// MARK: - Merge Editor Limits & Pure Types (Zero UI Dependencies)

enum StudioMergeLimits {
    static let minSources = 2
    static let maxSources = 500
    static let seamPreviewWindowMS: Int64 = 3_000
    static let maxOutputBaseNameLength = 160
    static let maxChapterTitleLength = 200
    static let maxUndoHistory = 100
}

enum StudioMergeSelection: Equatable, Hashable, Sendable {
    case segment(videoID: Int)
    case seam(leftVideoID: Int, rightVideoID: Int)
}

enum StudioMergeSourceAvailability: Equatable, Sendable {
    case ready(EditSourceInfo)
    case loading
    case loadFailed(String)
    case unavailable(code: String, reason: String)

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }

    var sourceInfo: EditSourceInfo? {
        if case .ready(let info) = self { return info }
        return nil
    }

    var unavailableReason: String? {
        if case .unavailable(_, let reason) = self { return reason }
        return nil
    }
}

enum StudioMergeOrientation: Equatable, Hashable, Sendable {
    case landscape
    case portrait
    case square
    case unknown

    init(width: Int, height: Int) {
        guard width > 0, height > 0 else {
            self = .unknown
            return
        }
        if width > height {
            self = .landscape
        } else if height > width {
            self = .portrait
        } else {
            self = .square
        }
    }
}

struct StudioMergeSpecGroup: Identifiable, Equatable, Hashable, Sendable {
    let width: Int
    let height: Int
    let videoIDs: [Int]
    let representativeVideoID: Int

    var id: String { "\(width)x\(height)" }
    var count: Int { videoIDs.count }
    var label: String { StudioSpecFormatting.resolution(width: width, height: height) }
    var orientation: StudioMergeOrientation { StudioMergeOrientation(width: width, height: height) }
}

struct StudioMergeLetterboxMismatch: Identifiable, Equatable, Hashable, Sendable {
    let videoID: Int
    let title: String
    let reason: String

    var id: Int { videoID }
}

struct StudioMergeSpecChangeNotice: Equatable, Sendable {
    let previousSizeLabel: String?
    let newSizeLabel: String
    let newVideoID: Int

    var message: String {
        if let previousSizeLabel, previousSizeLabel != newSizeLabel {
            return "原规格来源（\(previousSizeLabel)）已移出，画面大小已改为出现最多的 \(newSizeLabel)"
        }
        return "原规格来源已移出，画面大小已切换为 \(newSizeLabel)"
    }
}

struct StudioMergeAddResult: Equatable, Sendable {
    let addedVideoIDs: [Int]
    let duplicateCount: Int
    let limitSkippedCount: Int
}

// MARK: - Pure libmpv EDL Seam Concatenation URL Builder

enum StudioMergeEDLBuilder {
    struct Segment: Equatable, Sendable {
        let target: String
        let startMS: Int64
        let durationMS: Int64
    }

    struct SeamPreviewPlan: Equatable, Sendable {
        let edlURL: String
        let leftStartMS: Int64
        let leftDurationMS: Int64
        let rightStartMS: Int64
        let rightDurationMS: Int64

        var totalDurationMS: Int64 { leftDurationMS + rightDurationMS }
    }

    /// Formats milliseconds as seconds without locale variance (e.g., 0 -> "0", 3000 -> "3", 1250 -> "1.25").
    static func formatSeconds(_ ms: Int64) -> String {
        let clamped = max(0, ms)
        let whole = clamped / 1000
        let rem = clamped % 1000
        if rem == 0 {
            return String(whole)
        }
        var frac = String(format: "%03lld", rem)
        while frac.last == "0" {
            frac.removeLast()
        }
        return "\(whole).\(frac)"
    }

    /// Builds a libmpv `edl://` concatenation address using exact UTF-8 byte lengths so paths
    /// containing Chinese characters, spaces, commas, or semicolons play continuously.
    ///
    /// Format:
    /// `edl://%<utf8-bytes>%<target>,<startSec>,<durSec>;%<utf8-bytes>%<target>,<startSec>,<durSec>`
    static func buildEDL(segments: [Segment]) -> String? {
        guard !segments.isEmpty else { return nil }
        var parts: [String] = []
        parts.reserveCapacity(segments.count)
        for seg in segments {
            guard !seg.target.isEmpty, seg.durationMS > 0 else { return nil }
            let byteCount = seg.target.utf8.count
            let startStr = formatSeconds(seg.startMS)
            let durStr = formatSeconds(seg.durationMS)
            parts.append("%\(byteCount)%\(seg.target),\(startStr),\(durStr)")
        }
        return "edl://" + parts.joined(separator: ";")
    }

    /// Builds a seam preview plan playing the last `windowMS` (default 3s) of the left clip
    /// directly followed by the first `windowMS` (default 3s) of the right clip.
    /// Optional `leftStartMS` / `rightStartMS` / `rightEndMS` accept real frame timestamps from `frame-position`.
    static func buildSeamPreview(
        leftTarget: String,
        leftDurationMS: Int64,
        leftStartMS: Int64? = nil,
        rightTarget: String,
        rightDurationMS: Int64,
        rightStartMS: Int64 = 0,
        rightEndMS: Int64? = nil,
        windowMS: Int64 = StudioMergeLimits.seamPreviewWindowMS
    ) -> SeamPreviewPlan? {
        guard !leftTarget.isEmpty, !rightTarget.isEmpty, leftDurationMS > 0, rightDurationMS > 0 else {
            return nil
        }
        let win = max(1, windowMS)

        let rawLeftStart = leftStartMS ?? max(0, leftDurationMS - win)
        let clampedLeftStart = max(0, min(leftDurationMS - 1, rawLeftStart))
        let leftClipMS = max(1, leftDurationMS - clampedLeftStart)

        let clampedRightStart = max(0, min(rightDurationMS - 1, rightStartMS))
        let rawRightEnd = rightEndMS ?? min(rightDurationMS, clampedRightStart + win)
        let clampedRightEnd = max(clampedRightStart + 1, min(rightDurationMS, rawRightEnd))
        let rightClipMS = max(1, clampedRightEnd - clampedRightStart)

        let segments = [
            Segment(target: leftTarget, startMS: clampedLeftStart, durationMS: leftClipMS),
            Segment(target: rightTarget, startMS: clampedRightStart, durationMS: rightClipMS),
        ]
        guard let url = buildEDL(segments: segments) else { return nil }
        return SeamPreviewPlan(
            edlURL: url,
            leftStartMS: clampedLeftStart,
            leftDurationMS: leftClipMS,
            rightStartMS: clampedRightStart,
            rightDurationMS: rightClipMS
        )
    }
}

// MARK: - Pure Merge Editing State & Undo/Redo Model

struct StudioMergeState: Equatable, Sendable {
    struct Snapshot: Equatable, Sendable {
        let sources: [EditMergeSource]
        let specSourceVideoID: Int
        let outputBaseName: String
        let writeChapters: Bool
        let inheritTags: Bool
        let inheritCollections: Bool
    }

    enum CoalescedTextEdit: Equatable, Sendable {
        case outputBaseName
        case chapterTitle(videoID: Int)
    }

    var sources: [EditMergeSource]
    var specSourceVideoID: Int
    var outputBaseName: String
    var writeChapters: Bool
    var inheritTags: Bool
    var inheritCollections: Bool
    var unknownFields: [String: JSONValue]

    private(set) var undoStack: [Snapshot] = []
    private(set) var redoStack: [Snapshot] = []
    private var activeTextEditCoalesce: CoalescedTextEdit?

    init(
        sources: [EditMergeSource] = [],
        specSourceVideoID: Int = 0,
        outputBaseName: String = "",
        writeChapters: Bool = true,
        inheritTags: Bool = true,
        inheritCollections: Bool = true,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.sources = sources
        self.specSourceVideoID = specSourceVideoID
        self.outputBaseName = outputBaseName
        self.writeChapters = writeChapters
        self.inheritTags = inheritTags
        self.inheritCollections = inheritCollections
        self.unknownFields = unknownFields
    }

    init(recipe: EditMergeRecipe) {
        self.init(
            sources: recipe.sources,
            specSourceVideoID: recipe.specSourceVideoID,
            outputBaseName: recipe.outputBaseName,
            writeChapters: recipe.writeChapters,
            inheritTags: recipe.inheritTags,
            inheritCollections: recipe.inheritCollections,
            unknownFields: recipe.unknownFields
        )
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var canRemoveSource: Bool { sources.count > StudioMergeLimits.minSources }
    var remainingCapacity: Int { max(0, StudioMergeLimits.maxSources - sources.count) }
    var canAddMoreSources: Bool { sources.count < StudioMergeLimits.maxSources }

    func toRecipe() -> EditMergeRecipe {
        EditMergeRecipe(
            sources: sources,
            specSourceVideoID: specSourceVideoID,
            outputBaseName: outputBaseName,
            writeChapters: writeChapters,
            inheritTags: inheritTags,
            inheritCollections: inheritCollections,
            unknownFields: unknownFields
        )
    }

    // MARK: - Snapshot & Undo/Redo

    private func currentSnapshot() -> Snapshot {
        Snapshot(
            sources: sources,
            specSourceVideoID: specSourceVideoID,
            outputBaseName: outputBaseName,
            writeChapters: writeChapters,
            inheritTags: inheritTags,
            inheritCollections: inheritCollections
        )
    }

    private mutating func pushUndo(coalesce: CoalescedTextEdit? = nil) {
        if let coalesce, activeTextEditCoalesce == coalesce {
            return
        }
        activeTextEditCoalesce = coalesce
        undoStack.append(currentSnapshot())
        if undoStack.count > StudioMergeLimits.maxUndoHistory {
            undoStack.removeFirst(undoStack.count - StudioMergeLimits.maxUndoHistory)
        }
        redoStack.removeAll()
    }

    private mutating func applySnapshot(_ snap: Snapshot) {
        sources = snap.sources
        specSourceVideoID = snap.specSourceVideoID
        outputBaseName = snap.outputBaseName
        writeChapters = snap.writeChapters
        inheritTags = snap.inheritTags
        inheritCollections = snap.inheritCollections
        activeTextEditCoalesce = nil
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(currentSnapshot())
        applySnapshot(prev)
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(currentSnapshot())
        applySnapshot(next)
        return true
    }

    mutating func breakTextUndoCoalescing() {
        activeTextEditCoalesce = nil
    }

    // MARK: - Reordering & Mutations

    /// Moves the card with `videoID` (resolved by current position, never stale start index)
    /// to the gap `insertionIndex` (in `0...sources.count`, measured before removal).
    @discardableResult
    mutating func moveSource(videoID: Int, toInsertionIndex insertionIndex: Int) -> Bool {
        guard let sourceIndex = sources.firstIndex(where: { $0.videoID == videoID }) else { return false }
        return moveSource(from: sourceIndex, toInsertionIndex: insertionIndex)
    }

    /// Moves the card at `sourceIndex` to the gap `insertionIndex` (in `0...sources.count`, measured before removal).
    @discardableResult
    mutating func moveSource(from sourceIndex: Int, toInsertionIndex insertionIndex: Int) -> Bool {
        guard sources.indices.contains(sourceIndex) else { return false }
        let clampedInsert = max(0, min(sources.count, insertionIndex))
        let targetIndex = clampedInsert > sourceIndex ? clampedInsert - 1 : clampedInsert
        guard targetIndex != sourceIndex, targetIndex >= 0, targetIndex < sources.count else {
            return false
        }
        pushUndo()
        let moved = sources.remove(at: sourceIndex)
        sources.insert(moved, at: targetIndex)
        return true
    }

    /// Moves the card at `sourceIndex` to `destinationIndex` (final index after move).
    @discardableResult
    mutating func moveSource(from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        guard sources.indices.contains(sourceIndex) else { return false }
        let clampedDest = max(0, min(sources.count - 1, destinationIndex))
        guard clampedDest != sourceIndex else { return false }
        pushUndo()
        let moved = sources.remove(at: sourceIndex)
        sources.insert(moved, at: clampedDest)
        return true
    }

    /// Moves the card at `index` left (`direction < 0`) or right (`direction > 0`) by 1 slot.
    /// Returns the new index if moved, or `nil` if already at edge.
    @discardableResult
    mutating func moveSourceByKeyboard(at index: Int, direction: Int) -> Int? {
        guard direction != 0, sources.indices.contains(index) else { return nil }
        let step = direction > 0 ? 1 : -1
        let target = index + step
        guard sources.indices.contains(target) else { return nil }
        pushUndo()
        sources.swapAt(index, target)
        return target
    }

    @discardableResult
    mutating func reverseSources() -> Bool {
        guard sources.count >= 2 else { return false }
        pushUndo()
        sources.reverse()
        return true
    }

    /// Applies an ordered list returned by `POST /merge/sort` while preserving any user-edited
    /// `chapterTitle` and `unknownFields` on existing items.
    @discardableResult
    mutating func applyServerSort(_ sortedSources: [EditMergeSource]) -> Bool {
        guard !sources.isEmpty else { return false }
        let existingByID = Dictionary(uniqueKeysWithValues: sources.map { ($0.videoID, $0) })
        var seen: Set<Int> = []
        var reordered: [EditMergeSource] = []
        reordered.reserveCapacity(sources.count)

        for item in sortedSources {
            guard !seen.contains(item.videoID), let existing = existingByID[item.videoID] else {
                continue
            }
            seen.insert(item.videoID)
            var merged = existing
            if merged.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !item.chapterTitle.isEmpty {
                merged.chapterTitle = item.chapterTitle
            }
            reordered.append(merged)
        }
        // Keep any sources added concurrently that were not in the sort response
        for existing in sources where !seen.contains(existing.videoID) {
            seen.insert(existing.videoID)
            reordered.append(existing)
        }

        guard reordered != sources else { return false }
        pushUndo()
        sources = reordered
        return true
    }

    /// Appends non-duplicate clips up to `StudioMergeLimits.maxSources` (500).
    mutating func addSources(_ candidates: [EditMergeSource]) -> StudioMergeAddResult {
        var existingIDs = Set(sources.map(\.videoID))
        var toAppend: [EditMergeSource] = []
        var duplicates = 0
        var limitSkipped = 0

        for candidate in candidates where candidate.videoID > 0 {
            if existingIDs.contains(candidate.videoID) {
                duplicates += 1
                continue
            }
            if sources.count + toAppend.count >= StudioMergeLimits.maxSources {
                limitSkipped += 1
                continue
            }
            existingIDs.insert(candidate.videoID)
            toAppend.append(candidate)
        }

        guard !toAppend.isEmpty else {
            return StudioMergeAddResult(addedVideoIDs: [], duplicateCount: duplicates, limitSkippedCount: limitSkipped)
        }

        pushUndo()
        sources.append(contentsOf: toAppend)
        return StudioMergeAddResult(
            addedVideoIDs: toAppend.map(\.videoID),
            duplicateCount: duplicates,
            limitSkippedCount: limitSkipped
        )
    }

    /// Removes `videoID` if more than `minSources` (2) segments exist.
    /// If the removed segment was the active spec source, automatically switches `specSourceVideoID`
    /// to the most frequent resolution among remaining available sources and returns a visible notice.
    mutating func removeSource(
        videoID: Int,
        sourceInfoByID: [Int: EditSourceInfo]
    ) -> (removed: Bool, specChange: StudioMergeSpecChangeNotice?) {
        guard canRemoveSource, let idx = sources.firstIndex(where: { $0.videoID == videoID }) else {
            return (false, nil)
        }

        let wasExplicitSpecSource = (specSourceVideoID == videoID)
        let wasImplicitFirstSpecSource = (specSourceVideoID == 0 && idx == 0)
        let removedInfo = sourceInfoByID[videoID]
        let previousSizeLabel: String? = {
            if let info = removedInfo, info.isAvailable, info.displayWidth > 0, info.displayHeight > 0 {
                return StudioSpecFormatting.resolution(width: info.displayWidth, height: info.displayHeight)
            }
            return nil
        }()

        pushUndo()
        sources.remove(at: idx)

        var notice: StudioMergeSpecChangeNotice?
        if wasExplicitSpecSource || wasImplicitFirstSpecSource {
            let remainingGroups = Self.computeSpecGroups(
                sources: sources,
                specSourceVideoID: 0,
                sourceInfoByID: sourceInfoByID
            )
            if let topGroup = remainingGroups.first {
                specSourceVideoID = topGroup.videoIDs[0]
                if wasExplicitSpecSource || (previousSizeLabel != nil && previousSizeLabel != topGroup.label) {
                    notice = StudioMergeSpecChangeNotice(
                        previousSizeLabel: previousSizeLabel,
                        newSizeLabel: topGroup.label,
                        newVideoID: topGroup.videoIDs[0]
                    )
                }
            } else if wasExplicitSpecSource {
                specSourceVideoID = sources.first?.videoID ?? 0
            }
        }

        return (true, notice)
    }

    @discardableResult
    mutating func setSpecSourceVideoID(_ videoID: Int) -> Bool {
        guard videoID == 0 || sources.contains(where: { $0.videoID == videoID }) else { return false }
        guard specSourceVideoID != videoID else { return false }
        pushUndo()
        specSourceVideoID = videoID
        return true
    }

    @discardableResult
    mutating func setChapterTitle(videoID: Int, title: String) -> Bool {
        guard let idx = sources.firstIndex(where: { $0.videoID == videoID }) else { return false }
        let clamped = String(title.prefix(StudioMergeLimits.maxChapterTitleLength))
        guard sources[idx].chapterTitle != clamped else { return false }
        pushUndo(coalesce: .chapterTitle(videoID: videoID))
        sources[idx].chapterTitle = clamped
        return true
    }

    @discardableResult
    mutating func setOutputBaseName(_ name: String) -> Bool {
        let clamped = String(name.prefix(StudioMergeLimits.maxOutputBaseNameLength))
        guard outputBaseName != clamped else { return false }
        pushUndo(coalesce: .outputBaseName)
        outputBaseName = clamped
        return true
    }

    @discardableResult
    mutating func setWriteChapters(_ value: Bool) -> Bool {
        guard writeChapters != value else { return false }
        pushUndo()
        writeChapters = value
        return true
    }

    @discardableResult
    mutating func setInheritTags(_ value: Bool) -> Bool {
        guard inheritTags != value else { return false }
        pushUndo()
        inheritTags = value
        return true
    }

    @discardableResult
    mutating func setInheritCollections(_ value: Bool) -> Bool {
        guard inheritCollections != value else { return false }
        pushUndo()
        inheritCollections = value
        return true
    }

    // MARK: - Queries: Availability, Specs, Letterbox Mismatches, Selection

    func availability(
        for videoID: Int,
        sourceInfoByID: [Int: EditSourceInfo],
        isLoadingSources: Bool,
        pendingVideoIDs: Set<Int>,
        sourcesError: String?
    ) -> StudioMergeSourceAvailability {
        if let info = sourceInfoByID[videoID] {
            if info.isAvailable {
                return .ready(info)
            }
            let reason: String
            if !info.errorMessage.isEmpty {
                reason = info.errorMessage
            } else if info.isMissing {
                reason = "原文件缺失或不可访问"
            } else {
                reason = "无法读取视频文件"
            }
            return .unavailable(code: info.errorCode, reason: reason)
        }
        if isLoadingSources || pendingVideoIDs.contains(videoID) {
            return .loading
        }
        if let sourcesError, !sourcesError.isEmpty {
            return .loadFailed(sourcesError)
        }
        return .unavailable(code: VideoEditErrorCode.sourceMissing, reason: "找不到来源信息")
    }

    func unavailableVideoIDs(
        sourceInfoByID: [Int: EditSourceInfo],
        isLoadingSources: Bool,
        pendingVideoIDs: Set<Int>,
        sourcesError: String?
    ) -> [Int] {
        sources.compactMap { entry in
            let avail = availability(
                for: entry.videoID,
                sourceInfoByID: sourceInfoByID,
                isLoadingSources: isLoadingSources,
                pendingVideoIDs: pendingVideoIDs,
                sourcesError: sourcesError
            )
            return avail.isUnavailable ? entry.videoID : nil
        }
    }

    func hasLoadingSources(
        sourceInfoByID: [Int: EditSourceInfo],
        isLoadingSources: Bool,
        pendingVideoIDs: Set<Int>,
        sourcesError: String?
    ) -> Bool {
        if isLoadingSources { return true }
        return sources.contains { entry in
            availability(
                for: entry.videoID,
                sourceInfoByID: sourceInfoByID,
                isLoadingSources: isLoadingSources,
                pendingVideoIDs: pendingVideoIDs,
                sourcesError: sourcesError
            ).isLoading
        }
    }

    func canExport(
        isOpening: Bool,
        openError: String?,
        isClosing: Bool,
        isSorting: Bool,
        sourceInfoByID: [Int: EditSourceInfo],
        isLoadingSources: Bool,
        pendingVideoIDs: Set<Int>,
        sourcesError: String?
    ) -> Bool {
        guard !isOpening, openError == nil, !isClosing, !isSorting else { return false }
        guard sources.count >= StudioMergeLimits.minSources && sources.count <= StudioMergeLimits.maxSources else {
            return false
        }
        guard sourcesError == nil else { return false }
        for entry in sources {
            let avail = availability(
                for: entry.videoID,
                sourceInfoByID: sourceInfoByID,
                isLoadingSources: isLoadingSources,
                pendingVideoIDs: pendingVideoIDs,
                sourcesError: sourcesError
            )
            if !avail.isReady {
                return false
            }
        }
        return true
    }

    func totalDurationMS(sourceInfoByID: [Int: EditSourceInfo]) -> Int64 {
        sources.reduce(0) { sum, entry in
            guard let info = sourceInfoByID[entry.videoID], info.isAvailable else { return sum }
            return sum + max(0, info.durationMS)
        }
    }

    func displayName(
        for entry: EditMergeSource,
        sourceInfoByID: [Int: EditSourceInfo],
        pendingTitleByID: [Int: String] = [:]
    ) -> String {
        if !entry.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return entry.chapterTitle
        }
        if let info = sourceInfoByID[entry.videoID] {
            return info.effectiveTitle
        }
        if let pending = pendingTitleByID[entry.videoID], !pending.isEmpty {
            return pending
        }
        return "视频 #\(entry.videoID)"
    }

    /// Groups available sources by `(displayWidth, displayHeight)`, sorted by count descending,
    /// then by earliest appearance in `sources`.
    func specGroups(sourceInfoByID: [Int: EditSourceInfo]) -> [StudioMergeSpecGroup] {
        Self.computeSpecGroups(
            sources: sources,
            specSourceVideoID: specSourceVideoID,
            sourceInfoByID: sourceInfoByID
        )
    }

    private static func computeSpecGroups(
        sources: [EditMergeSource],
        specSourceVideoID: Int,
        sourceInfoByID: [Int: EditSourceInfo]
    ) -> [StudioMergeSpecGroup] {
        struct Bucket {
            let width: Int
            let height: Int
            let firstOrder: Int
            var videoIDs: [Int]
        }
        var buckets: [String: Bucket] = [:]
        var keys: [String] = []

        for (idx, entry) in sources.enumerated() {
            guard let info = sourceInfoByID[entry.videoID],
                  info.isAvailable,
                  info.displayWidth > 0,
                  info.displayHeight > 0
            else { continue }
            let key = "\(info.displayWidth)x\(info.displayHeight)"
            if buckets[key] == nil {
                keys.append(key)
                buckets[key] = Bucket(
                    width: info.displayWidth,
                    height: info.displayHeight,
                    firstOrder: idx,
                    videoIDs: [entry.videoID]
                )
            } else {
                buckets[key]?.videoIDs.append(entry.videoID)
            }
        }

        let sortedBuckets = keys.compactMap { buckets[$0] }.sorted { lhs, rhs in
            if lhs.videoIDs.count != rhs.videoIDs.count {
                return lhs.videoIDs.count > rhs.videoIDs.count
            }
            return lhs.firstOrder < rhs.firstOrder
        }

        return sortedBuckets.map { bucket in
            let rep = bucket.videoIDs.contains(specSourceVideoID)
                ? specSourceVideoID
                : bucket.videoIDs[0]
            return StudioMergeSpecGroup(
                width: bucket.width,
                height: bucket.height,
                videoIDs: bucket.videoIDs,
                representativeVideoID: rep
            )
        }
    }

    /// Returns the effective spec source video ID (explicit if valid; else first available source matching backend rule).
    func effectiveSpecVideoID(sourceInfoByID: [Int: EditSourceInfo]) -> Int? {
        if specSourceVideoID > 0 && sources.contains(where: { $0.videoID == specSourceVideoID }) {
            return specSourceVideoID
        }
        for entry in sources {
            if let info = sourceInfoByID[entry.videoID], info.isAvailable, info.displayWidth > 0, info.displayHeight > 0 {
                return entry.videoID
            }
        }
        return sources.first?.videoID
    }

    func effectiveSpecGroup(sourceInfoByID: [Int: EditSourceInfo]) -> StudioMergeSpecGroup? {
        let groups = specGroups(sourceInfoByID: sourceInfoByID)
        guard !groups.isEmpty else { return nil }
        if let effID = effectiveSpecVideoID(sourceInfoByID: sourceInfoByID),
           let match = groups.first(where: { $0.videoIDs.contains(effID) }) {
            return match
        }
        return groups.first
    }

    /// Checks whether available sources differ in resolution, frame rate, or HDR (which requires explicit `spec_source_video_id` on backend).
    func hasDistinctSpecs(sourceInfoByID: [Int: EditSourceInfo]) -> Bool {
        var first: EditSourceInfo?
        for entry in sources {
            guard let info = sourceInfoByID[entry.videoID], info.isAvailable, info.displayWidth > 0, info.displayHeight > 0 else {
                continue
            }
            if let base = first {
                if info.displayWidth != base.displayWidth ||
                    info.displayHeight != base.displayHeight ||
                    info.frameRate != base.frameRate ||
                    info.hdr != base.hdr {
                    return true
                }
            } else {
                first = info
            }
        }
        return false
    }

    /// Identifies segments whose orientation or aspect ratio differs from the selected spec and will receive black bars.
    func letterboxMismatches(
        sourceInfoByID: [Int: EditSourceInfo],
        pendingTitleByID: [Int: String] = [:]
    ) -> [StudioMergeLetterboxMismatch] {
        guard let target = effectiveSpecGroup(sourceInfoByID: sourceInfoByID),
              target.width > 0,
              target.height > 0
        else { return [] }

        let targetRatio = Double(target.width) / Double(target.height)
        let targetOrientation = target.orientation

        var results: [StudioMergeLetterboxMismatch] = []
        for entry in sources {
            guard let info = sourceInfoByID[entry.videoID],
                  info.isAvailable,
                  info.displayWidth > 0,
                  info.displayHeight > 0
            else { continue }

            let srcOrientation = StudioMergeOrientation(width: info.displayWidth, height: info.displayHeight)
            let srcRatio = Double(info.displayWidth) / Double(info.displayHeight)
            let relDiff = abs(srcRatio - targetRatio) / max(srcRatio, targetRatio)
            guard srcOrientation != targetOrientation || relDiff > 0.015 else { continue }

            let reason: String
            if srcOrientation == .portrait && targetOrientation == .landscape {
                reason = "竖屏，两侧会留黑边"
            } else if srcOrientation == .landscape && targetOrientation == .portrait {
                reason = "横屏，上下会留黑边"
            } else if srcRatio > targetRatio {
                reason = "比例更宽，上下会留黑边"
            } else {
                reason = "比例更窄，两侧会留黑边"
            }
            let title = displayName(for: entry, sourceInfoByID: sourceInfoByID, pendingTitleByID: pendingTitleByID)
            results.append(StudioMergeLetterboxMismatch(videoID: entry.videoID, title: title, reason: reason))
        }
        return results
    }

    func letterboxSummaryText(
        sourceInfoByID: [Int: EditSourceInfo],
        pendingTitleByID: [Int: String] = [:]
    ) -> String? {
        let mismatches = letterboxMismatches(sourceInfoByID: sourceInfoByID, pendingTitleByID: pendingTitleByID)
        guard !mismatches.isEmpty else { return nil }
        if mismatches.count == 1 {
            let m = mismatches[0]
            return "「\(m.title)」是\(m.reason)。"
        }
        let sampleNames = mismatches.prefix(3).map { "「\($0.title)」" }.joined(separator: "、")
        let allSameReason = Set(mismatches.map(\.reason)).count == 1
        if mismatches.count <= 3 {
            if allSameReason {
                return "\(sampleNames) 方向或比例不同（\(mismatches[0].reason)）。"
            }
            return "\(sampleNames) 方向或比例不同，会留黑边。"
        }
        return "\(sampleNames) 等 \(mismatches.count) 段方向或比例不同，会留黑边。"
    }

    func reconciledSelection(_ current: StudioMergeSelection?) -> StudioMergeSelection? {
        guard !sources.isEmpty else { return nil }
        if let current {
            switch current {
            case .segment(let videoID):
                if sources.contains(where: { $0.videoID == videoID }) {
                    return current
                }
            case .seam(let leftID, let rightID):
                for idx in 0..<(sources.count - 1) {
                    if sources[idx].videoID == leftID && sources[idx + 1].videoID == rightID {
                        return current
                    }
                }
            }
        }
        return .segment(videoID: sources[0].videoID)
    }
}
