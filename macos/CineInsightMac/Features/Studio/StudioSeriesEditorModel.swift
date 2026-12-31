import Foundation

// MARK: - Series Cut Kind & Endpoint

enum StudioSeriesCutKind: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case intro = "intro"
    case outro = "outro"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .intro: return "片头"
        case .outro: return "片尾"
        }
    }

    var columnTitle: String {
        switch self {
        case .intro: return "开头 10 分钟"
        case .outro: return "结尾 5 分钟"
        }
    }

    var maxWindowMS: Int64 {
        switch self {
        case .intro: return 600_000
        case .outro: return 300_000
        }
    }

    /// Default endpoint to inspect/nudge when selecting a cut:
    /// intro end (where show starts), outro start (where credits start).
    var defaultEndpoint: StudioSeriesCutEndpoint {
        switch self {
        case .intro: return .end
        case .outro: return .start
        }
    }
}

enum StudioSeriesCutEndpoint: String, CaseIterable, Equatable, Hashable, Sendable, Identifiable {
    case start
    case end

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .start: return "起点"
        case .end: return "终点"
        }
    }
}

enum StudioSeriesGroup: Equatable, Hashable, Sendable {
    case needsAttention
    case resolved
}

/// Flat list item for a single `ForEach` inside `LazyVStack`, preventing SwiftUI's
/// cross-ForEach duplicate-ID cell recycling bug when episodes move between groups.
enum StudioSeriesListItem: Identifiable, Equatable, Sendable {
    case header(StudioSeriesGroup)
    case episode(StudioSeriesEpisodeRow)

    var id: String {
        switch self {
        case .header(let group):
            return "hdr:\(group == .needsAttention ? "needs" : "done")"
        case .episode(let row):
            return "ep:\(row.displayGroup == .needsAttention ? "needs" : "done"):\(row.videoID)"
        }
    }
}

/// Zoomable / pannable viewport over an episode's intro or outro window, reusing Phase 1's `StudioTimelineViewport`.
struct StudioSeriesWindowViewport: Equatable, Sendable {
    let window: StudioTimeRange
    var viewport: StudioTimelineViewport

    init(window: StudioTimeRange, fps: Double = 24.0) {
        let safeStart = max(0, window.startMS)
        let safeEnd = max(safeStart + 1, window.endMS)
        let safeWin = StudioTimeRange(startMS: safeStart, endMS: safeEnd)
        self.window = safeWin
        let minSpan = StudioTimelineModel.minZoomSpanMS(fps: fps, durationMS: safeWin.durationMS)
        self.viewport = StudioTimelineViewport(durationMS: safeWin.durationMS, minSpanMS: minSpan)
    }

    var visibleStartMS: Int64 { window.startMS + viewport.visibleStartMS }
    var visibleEndMS: Int64 { window.startMS + viewport.visibleEndMS }
    var visibleRange: StudioTimeRange { StudioTimeRange(startMS: visibleStartMS, endMS: visibleEndMS) }
    var isZoomedIn: Bool { viewport.isZoomedIn }
    var canZoomIn: Bool { viewport.visibleSpanMS > viewport.minSpanMS }
    var canZoomOut: Bool { viewport.isZoomedIn }

    mutating func zoomIn(anchorMS: Int64) {
        let anchorOffset = max(0, min(window.durationMS, anchorMS - window.startMS))
        viewport.zoom(aroundAnchorMS: anchorOffset, newSpanMS: viewport.visibleSpanMS / 3, anchorFraction: 0.5)
    }

    mutating func zoomOut(anchorMS: Int64) {
        let anchorOffset = max(0, min(window.durationMS, anchorMS - window.startMS))
        viewport.zoom(aroundAnchorMS: anchorOffset, newSpanMS: viewport.visibleSpanMS * 3, anchorFraction: 0.5)
    }

    mutating func zoomToFitAll() {
        viewport.zoomToFitAll()
    }

    mutating func pan(toCenterMS centerMS: Int64) {
        let offset = max(0, min(window.durationMS, centerMS - window.startMS))
        viewport.pan(toCenterMS: offset)
    }

    mutating func pan(byDeltaMS deltaMS: Int64) {
        viewport.pan(byDeltaMS: deltaMS)
    }
}

// MARK: - EDL Segment for Seamless Cross-Cut Preview (libmpv)

struct StudioEDLSegment: Equatable, Hashable, Sendable {
    let target: String
    let startSeconds: Double
    let durationSeconds: Double
}

// MARK: - Episode Row Projection

struct StudioSeriesEpisodeRow: Identifiable, Equatable, Sendable {
    let videoID: Int
    let originalIndex: Int
    let item: EditTrimItem
    let source: EditSourceInfo?
    let durationMS: Int64
    let introCut: EditTrimCut
    let outroCut: EditTrimCut
    let actuallyNeedsAttention: Bool
    let displayGroup: StudioSeriesGroup
    let producesOutput: Bool

    var id: Int { videoID }

    var displayTitle: String {
        if let source {
            return source.effectiveTitle
        }
        return "第 \(originalIndex + 1) 集"
    }

    var sourceErrorText: String? {
        guard let source, !source.isAvailable else { return nil }
        if !source.errorMessage.isEmpty {
            return source.errorMessage
        }
        return StudioSeriesEditorModel.sourceErrorLabel(code: source.errorCode)
    }

    func cut(for kind: StudioSeriesCutKind) -> EditTrimCut {
        switch kind {
        case .intro: return introCut
        case .outro: return outroCut
        }
    }
}

// MARK: - Undo / Redo Stack

struct StudioSeriesUndoStack: Equatable, Sendable {
    private(set) var undoStack: [EditTrimRecipe] = []
    private(set) var redoStack: [EditTrimRecipe] = []
    private let maxHistory: Int = 100

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }

    mutating func record(before snapshot: EditTrimRecipe) {
        if undoStack.last == snapshot { return }
        undoStack.append(snapshot)
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
    }

    mutating func undo(current: EditTrimRecipe) -> EditTrimRecipe? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    mutating func redo(current: EditTrimRecipe) -> EditTrimRecipe? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }
}

// MARK: - Pure Series Editor Model Logic

enum StudioSeriesEditorModel {
    static let canonicalTargetOrder: [StudioSeriesCutKind] = [.intro, .outro]

    // MARK: - Targets & Cut Lookup

    static func enabledTargets(in trim: EditTrimRecipe?) -> [StudioSeriesCutKind] {
        guard let raw = trim?.targets, !raw.isEmpty else { return [] }
        let set = Set(raw)
        return canonicalTargetOrder.filter { set.contains($0.rawValue) }
    }

    static func isTargetEnabled(_ kind: StudioSeriesCutKind, in trim: EditTrimRecipe?) -> Bool {
        enabledTargets(in: trim).contains(kind)
    }

    static func cut(for kind: StudioSeriesCutKind, in item: EditTrimItem) -> EditTrimCut {
        if let existing = item.cuts?.first(where: { $0.kind == kind.rawValue }) {
            return existing
        }
        return EditTrimCut(kind: kind.rawValue, status: VideoEditCutStatus.unrecognized, startMS: 0, endMS: 0, matchRate: 0)
    }

    /// Ensures `item.cuts` has both `intro` and `outro` entries in canonical order while preserving existing values.
    static func normalizedCuts(for item: EditTrimItem) -> [EditTrimCut] {
        [
            cut(for: .intro, in: item),
            cut(for: .outro, in: item),
        ]
    }

    // MARK: - Legacy Draft Conversion (Local Only Until First Real Edit)

    static func isLegacyDraft(_ trim: EditTrimRecipe?) -> Bool {
        guard let trim else { return false }
        return !trim.isNewMode
    }

    /// Converts a legacy single-intro draft (`targets` empty) into new-mode structure in memory:
    /// - `targets` = `["intro"]`
    /// - `confirmed && removeStartMS < removeEndMS` -> `manual` with that range
    /// - all other cuts -> status `""` with zero range
    /// - legacy single-range fields zeroed for writeback compliance.
    static func convertLegacyToNewMode(_ legacy: EditTrimRecipe) -> EditTrimRecipe {
        let convertedItems: [EditTrimItem] = legacy.items.map { item in
            let hasConfirmedRange = item.confirmed && item.removeStartMS >= 0 && item.removeEndMS > item.removeStartMS
            let introCut: EditTrimCut
            if hasConfirmedRange {
                introCut = EditTrimCut(
                    kind: VideoEditCutKind.intro,
                    status: VideoEditCutStatus.manual,
                    startMS: item.removeStartMS,
                    endMS: item.removeEndMS,
                    matchRate: 0
                )
            } else {
                introCut = EditTrimCut(
                    kind: VideoEditCutKind.intro,
                    status: VideoEditCutStatus.unrecognized,
                    startMS: 0,
                    endMS: 0,
                    matchRate: 0
                )
            }
            let outroCut = EditTrimCut(
                kind: VideoEditCutKind.outro,
                status: VideoEditCutStatus.unrecognized,
                startMS: 0,
                endMS: 0,
                matchRate: 0
            )
            return EditTrimItem(
                videoID: item.videoID,
                removeStartMS: 0,
                removeEndMS: 0,
                origin: VideoEditOrigin.manual,
                confidence: 0,
                detectStatus: "",
                confirmed: false,
                cuts: [introCut, outroCut],
                unknownFields: item.unknownFields
            )
        }
        return EditTrimRecipe(
            targets: [VideoEditCutKind.intro],
            analysisWindowMS: legacy.analysisWindowMS > 0 ? legacy.analysisWindowMS : 600_000,
            items: convertedItems,
            unknownFields: legacy.unknownFields
        )
    }

    // MARK: - Duration & Window Offset Calculations

    /// Prefers `analysis.cuts.duration_ms` for `videoID`; falls back to `sources`.
    static func resolvedDurationMS(
        videoID: Int,
        analysis: EditAnalysisResult?,
        sourcesByID: [Int: EditSourceInfo]
    ) -> Int64 {
        if let analyzed = analysis?.cuts.first(where: { $0.videoID == videoID && $0.durationMS > 0 }) {
            return analyzed.durationMS
        }
        if let src = sourcesByID[videoID], src.durationMS > 0 {
            return src.durationMS
        }
        return 0
    }

    /// Computes the full-movie time window `[startMS, endMS)` for intro (first <=10 min) or outro (last <=5 min).
    /// Matches backend window rule: `min(duration / 2, maxWindowMS)`, expanding if an existing cut lies outside.
    static func windowRange(
        for kind: StudioSeriesCutKind,
        durationMS: Int64,
        existingCut: EditTrimCut? = nil
    ) -> StudioTimeRange {
        guard durationMS > 0 else {
            return StudioTimeRange(startMS: 0, endMS: kind.maxWindowMS)
        }
        let halfDuration = max(1, durationMS / 2)
        let baseSpan = min(halfDuration, kind.maxWindowMS)
        var startMS: Int64
        var endMS: Int64
        switch kind {
        case .intro:
            startMS = 0
            endMS = max(1, min(durationMS, baseSpan))
        case .outro:
            endMS = durationMS
            startMS = max(0, durationMS - baseSpan)
            if endMS <= startMS {
                startMS = 0
            }
        }
        if let existingCut, VideoEditCutStatus.hasRange(existingCut.status), existingCut.endMS > existingCut.startMS {
            let cutStart = max(0, min(durationMS, existingCut.startMS))
            let cutEnd = max(cutStart, min(durationMS, existingCut.endMS))
            if cutStart < startMS { startMS = cutStart }
            if cutEnd > endMS { endMS = cutEnd }
        }
        return StudioTimeRange(startMS: startMS, endMS: max(startMS + 1, endMS))
    }

    /// Converts a normalized horizontal position `x` in `[0, 1]` on a window strip into a full-movie timestamp in ms.
    static func timeMS(forNormalizedX x: Double, in window: StudioTimeRange) -> Int64 {
        let clamped = max(0.0, min(1.0, x))
        let span = max(0, window.durationMS)
        return window.startMS + Int64((Double(span) * clamped).rounded())
    }

    /// Converts a full-movie timestamp into a normalized position in `[0, 1]` relative to `window`.
    static func normalizedX(forTimeMS ms: Int64, in window: StudioTimeRange) -> Double {
        let span = window.durationMS
        guard span > 0 else { return 0 }
        let raw = Double(ms - window.startMS) / Double(span)
        return max(0.0, min(1.0, raw))
    }

    /// Converts a drag gesture `(startX, endX)` in `[0, 1]` on the filmstrip into a full-movie cut range.
    /// Returns `nil` when the dragged span is narrower than `minSpanMS` (prevents accidental clicks overwriting cuts).
    static func dragSelectionToTimeRange(
        startNormalizedX: Double,
        endNormalizedX: Double,
        in window: StudioTimeRange,
        durationMS: Int64,
        minSpanMS: Int64 = 500
    ) -> StudioTimeRange? {
        let lo = min(max(0, startNormalizedX), max(0, endNormalizedX))
        let hi = max(min(1, startNormalizedX), min(1, endNormalizedX))
        var startMS = timeMS(forNormalizedX: lo, in: window)
        var endMS = timeMS(forNormalizedX: hi, in: window)
        if durationMS > 0 {
            startMS = max(0, min(durationMS, startMS))
            endMS = max(0, min(durationMS, endMS))
        }
        guard endMS - startMS >= minSpanMS else { return nil }
        return StudioTimeRange(startMS: startMS, endMS: endMS)
    }

    // MARK: - Status Evaluation & Export Eligibility

    static func cutNeedsAttention(_ cut: EditTrimCut) -> Bool {
        !VideoEditCutStatus.canExport(cut.status)
    }

    static func itemNeedsAttention(_ item: EditTrimItem, targets: [StudioSeriesCutKind]) -> Bool {
        targets.contains { kind in
            cutNeedsAttention(cut(for: kind, in: item))
        }
    }

    static func itemProducesOutput(_ item: EditTrimItem, targets: [StudioSeriesCutKind]) -> Bool {
        targets.contains { kind in
            let c = cut(for: kind, in: item)
            return VideoEditCutStatus.hasRange(c.status) && c.endMS > c.startMS
        }
    }

    static func unresolvedEpisodeCount(in trim: EditTrimRecipe?) -> Int {
        guard let trim else { return 0 }
        let targets = enabledTargets(in: trim)
        return trim.items.filter { itemNeedsAttention($0, targets: targets) }.count
    }

    static func exportableEpisodeCount(in trim: EditTrimRecipe?) -> Int {
        guard let trim else { return 0 }
        let targets = enabledTargets(in: trim)
        return trim.items.filter { itemProducesOutput($0, targets: targets) }.count
    }

    static func canExport(trim: EditTrimRecipe?, isAnalyzing: Bool) -> Bool {
        guard !isAnalyzing, let trim, !trim.items.isEmpty else { return false }
        let targets = enabledTargets(in: trim)
        guard !targets.isEmpty else { return false }
        return unresolvedEpisodeCount(in: trim) == 0 && exportableEpisodeCount(in: trim) > 0
    }

    /// True when a newly opened new-mode draft has >= 2 episodes, no previous analysis,
    /// and every active-target cut is still empty `""`.
    static func shouldAutoAnalyzeOnOpen(project: EditProjectView) -> Bool {
        guard project.status == VideoEditProjectStatus.draft else { return false }
        guard project.analysis == nil else { return false }
        guard let trim = project.recipe.trimIntro, trim.isNewMode else { return false }
        guard trim.items.count >= 2 else { return false }
        let targets = enabledTargets(in: trim)
        guard !targets.isEmpty else { return false }
        return trim.items.allSatisfy { item in
            targets.allSatisfy { kind in
                cut(for: kind, in: item).status == VideoEditCutStatus.unrecognized
            }
        }
    }

    // MARK: - Grouping, Sorting & Auto-Advance

    /// Builds grouped rows: `needsAttention` first, `resolved` second, preserving recipe order within each group.
    /// Rows present in `pinnedGroupByVideoID` stay in their pinned group so editing the current row never causes it to jump away.
    static func buildEpisodeRows(
        trim: EditTrimRecipe,
        analysis: EditAnalysisResult?,
        sourcesByID: [Int: EditSourceInfo],
        pinnedGroupByVideoID: [Int: StudioSeriesGroup] = [:]
    ) -> (needsAttention: [StudioSeriesEpisodeRow], resolved: [StudioSeriesEpisodeRow]) {
        let targets = enabledTargets(in: trim)
        var attentionRows: [StudioSeriesEpisodeRow] = []
        var resolvedRows: [StudioSeriesEpisodeRow] = []

        for (index, item) in trim.items.enumerated() {
            let intro = cut(for: .intro, in: item)
            let outro = cut(for: .outro, in: item)
            let actualNeeds = itemNeedsAttention(item, targets: targets)
            let group = pinnedGroupByVideoID[item.videoID] ?? (actualNeeds ? .needsAttention : .resolved)
            let row = StudioSeriesEpisodeRow(
                videoID: item.videoID,
                originalIndex: index,
                item: item,
                source: sourcesByID[item.videoID],
                durationMS: resolvedDurationMS(videoID: item.videoID, analysis: analysis, sourcesByID: sourcesByID),
                introCut: intro,
                outroCut: outro,
                actuallyNeedsAttention: actualNeeds,
                displayGroup: group,
                producesOutput: itemProducesOutput(item, targets: targets)
            )
            if group == .needsAttention {
                attentionRows.append(row)
            } else {
                resolvedRows.append(row)
            }
        }
        return (attentionRows, resolvedRows)
    }

    /// Flattens grouped rows with section headers into a single list for one `ForEach` in `LazyVStack`.
    static func buildFlatListItems(
        trim: EditTrimRecipe,
        analysis: EditAnalysisResult?,
        sourcesByID: [Int: EditSourceInfo],
        pinnedGroupByVideoID: [Int: StudioSeriesGroup] = [:]
    ) -> [StudioSeriesListItem] {
        let grouped = buildEpisodeRows(
            trim: trim,
            analysis: analysis,
            sourcesByID: sourcesByID,
            pinnedGroupByVideoID: pinnedGroupByVideoID
        )
        var result: [StudioSeriesListItem] = []
        result.reserveCapacity(grouped.needsAttention.count + grouped.resolved.count + 2)
        if !grouped.needsAttention.isEmpty {
            result.append(.header(.needsAttention))
            result.append(contentsOf: grouped.needsAttention.map(StudioSeriesListItem.episode))
        }
        if !grouped.resolved.isEmpty {
            result.append(.header(.resolved))
            result.append(contentsOf: grouped.resolved.map(StudioSeriesListItem.episode))
        }
        return result
    }

    /// Clamps an endpoint timestamp dragged on a (possibly zoomed) visible range strictly inside `[visibleRange]` and `[0, durationMS]`.
    static func clampedEndpointTimeMS(
        forNormalizedX x: Double,
        in visibleRange: StudioTimeRange,
        durationMS: Int64
    ) -> Int64 {
        let raw = timeMS(forNormalizedX: x, in: visibleRange)
        let upperBound = durationMS > 0 ? min(durationMS, visibleRange.endMS) : visibleRange.endMS
        let lowerBound = max(0, min(upperBound, visibleRange.startMS))
        return max(lowerBound, min(upperBound, raw))
    }

    /// Resolves the final exclusive cut `endMS` after snapping `rawMS` via `frame-position(direction: 0)`.
    /// Because cut `endMS` is exclusive (`[startMS, endMS)`), snapping to the last frame would leave that
    /// last frame in the exported video. When the drag reaches the video end edge (`visibleRange.endMS == durationMS`)
    /// or `rawMS` has already crossed past the last frame (`rawMS > snappedFrameMS`), writes `durationMS` itself.
    static func resolvedSnappedEndMS(
        rawMS: Int64,
        snappedFrameMS: Int64,
        normalizedX: Double,
        visibleRange: StudioTimeRange,
        durationMS: Int64
    ) -> Int64 {
        guard durationMS > 0 else { return snappedFrameMS }
        let atVideoEndEdge = visibleRange.endMS >= durationMS && (normalizedX >= 0.999 || rawMS >= durationMS)
        if atVideoEndEdge || rawMS > snappedFrameMS {
            return durationMS
        }
        return snappedFrameMS
    }

    static func exportSheetTitle(exportableCount: Int) -> String {
        exportableCount > 0 ? "导出 \(exportableCount) 集" : "导出"
    }

    /// Computes the next selection after the user resolves `(videoID, kind)`:
    /// 1. If the same episode still has another unresolved active target, stays on this episode and switches to that target.
    /// 2. Otherwise, selects the next unresolved episode (searching forward from `videoID` in recipe order, then wrapping around)
    ///    and its first unresolved active target.
    /// 3. If no episodes remain unresolved, keeps `(videoID, kind)` unchanged.
    static func nextSelectionAfterResolving(
        videoID: Int,
        kind: StudioSeriesCutKind,
        in trim: EditTrimRecipe
    ) -> (videoID: Int, kind: StudioSeriesCutKind)? {
        let targets = enabledTargets(in: trim)
        guard !targets.isEmpty else { return nil }

        // 1. Remaining unresolved target on the same episode
        if let currentItem = trim.items.first(where: { $0.videoID == videoID }) {
            for target in targets where cutNeedsAttention(cut(for: target, in: currentItem)) {
                return (videoID, target)
            }
        }

        // 2. Next unresolved episode after `videoID` (wrapping around)
        let currentIndex = trim.items.firstIndex(where: { $0.videoID == videoID }) ?? -1
        let orderedCandidates: [EditTrimItem]
        if currentIndex >= 0 && currentIndex + 1 < trim.items.count {
            orderedCandidates = Array(trim.items[(currentIndex + 1)...]) + Array(trim.items[..<currentIndex])
        } else {
            orderedCandidates = trim.items.filter { $0.videoID != videoID }
        }

        for candidate in orderedCandidates {
            if let unresolvedKind = targets.first(where: { cutNeedsAttention(cut(for: $0, in: candidate)) }) {
                return (candidate.videoID, unresolvedKind)
            }
        }

        // 3. All resolved: stay on current episode
        return (videoID, kind)
    }

    // MARK: - Pure Recipe Mutations (Exact Protocol Compliance)

    /// Toggles `kind` in `targets`. Refuses to disable the last remaining target.
    /// Preserves all existing `cuts` data so re-enabling restores previous intervals/statuses.
    static func togglingTarget(_ kind: StudioSeriesCutKind, in trim: EditTrimRecipe) -> EditTrimRecipe? {
        var current = Set(enabledTargets(in: trim))
        if current.contains(kind) {
            guard current.count > 1 else { return nil }
            current.remove(kind)
        } else {
            current.insert(kind)
        }
        var updated = trim
        updated.targets = canonicalTargetOrder.filter { current.contains($0) }.map(\.rawValue)
        updated.items = updated.items.map { sanitizeItemForNewMode($0) }
        return updated
    }

    /// Writes a `manual` cut interval for `(videoID, kind)` and clears legacy fields.
    static func settingManualCut(
        videoID: Int,
        kind: StudioSeriesCutKind,
        startMS: Int64,
        endMS: Int64,
        durationMS: Int64,
        in trim: EditTrimRecipe
    ) -> EditTrimRecipe? {
        var s = max(0, startMS)
        var e = max(0, endMS)
        if durationMS > 0 {
            s = min(s, durationMS)
            e = min(e, durationMS)
        }
        guard e > s else { return nil }

        guard let idx = trim.items.firstIndex(where: { $0.videoID == videoID }) else { return nil }
        var updated = trim
        var item = sanitizeItemForNewMode(updated.items[idx])
        var cuts = normalizedCuts(for: item)
        let cutIdx = (kind == .intro) ? 0 : 1
        let existingUnknowns = cuts[cutIdx].unknownFields
        cuts[cutIdx] = EditTrimCut(
            kind: kind.rawValue,
            status: VideoEditCutStatus.manual,
            startMS: s,
            endMS: e,
            matchRate: 0,
            unknownFields: existingUnknowns
        )
        item.cuts = cuts
        updated.items[idx] = item
        return updated
    }

    /// Writes `skipped` (with zero start/end) for `(videoID, kind)` and clears legacy fields.
    static func settingSkippedCut(
        videoID: Int,
        kind: StudioSeriesCutKind,
        in trim: EditTrimRecipe
    ) -> EditTrimRecipe? {
        guard let idx = trim.items.firstIndex(where: { $0.videoID == videoID }) else { return nil }
        var updated = trim
        var item = sanitizeItemForNewMode(updated.items[idx])
        var cuts = normalizedCuts(for: item)
        let cutIdx = (kind == .intro) ? 0 : 1
        let existingUnknowns = cuts[cutIdx].unknownFields
        cuts[cutIdx] = EditTrimCut(
            kind: kind.rawValue,
            status: VideoEditCutStatus.skipped,
            startMS: 0,
            endMS: 0,
            matchRate: 0,
            unknownFields: existingUnknowns
        )
        item.cuts = cuts
        updated.items[idx] = item
        return updated
    }

    /// Removes `videoID` from `items`. Refuses to remove the last remaining episode (backend requires >= 1).
    static func removingEpisode(videoID: Int, in trim: EditTrimRecipe) -> EditTrimRecipe? {
        guard trim.items.count > 1 else { return nil }
        guard trim.items.contains(where: { $0.videoID == videoID }) else { return nil }
        var updated = trim
        updated.items.removeAll { $0.videoID == videoID }
        return updated
    }

    /// Merges server analysis results into `local`, guaranteeing `manual` and `skipped` cuts are never overwritten.
    static func mergeServerAnalysis(
        into local: EditTrimRecipe,
        serverProject: EditProjectView
    ) -> EditTrimRecipe {
        let serverTrim = serverProject.recipe.trimIntro
        let serverItemsByID: [Int: EditTrimItem] = Dictionary(
            (serverTrim?.items ?? []).map { ($0.videoID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let analysisCutsByKey: [String: EditCutAnalysisResult] = Dictionary(
            (serverProject.analysis?.cuts ?? []).map { ("\($0.videoID):\($0.kind)", $0) },
            uniquingKeysWith: { _, latest in latest }
        )

        var merged = local
        if let serverTargets = serverTrim?.targets, !serverTargets.isEmpty {
            merged.targets = serverTargets
        }

        merged.items = local.items.map { localItem in
            var item = sanitizeItemForNewMode(localItem)
            let localCuts = normalizedCuts(for: item)
            let serverItem = serverItemsByID[item.videoID]

            let updatedCuts: [EditTrimCut] = canonicalTargetOrder.enumerated().map { idx, kind in
                let currentCut = localCuts[idx]
                // Never overwrite manual or skipped cuts.
                if currentCut.status == VideoEditCutStatus.manual || currentCut.status == VideoEditCutStatus.skipped {
                    return currentCut
                }
                if let serverCut = serverItem?.cuts?.first(where: { $0.kind == kind.rawValue }) {
                    return sanitizeCut(serverCut)
                }
                if let analyzed = analysisCutsByKey["\(item.videoID):\(kind.rawValue)"] {
                    let hasRange = VideoEditCutStatus.hasRange(analyzed.status) && analyzed.endMS > analyzed.startMS
                    return EditTrimCut(
                        kind: kind.rawValue,
                        status: analyzed.status,
                        startMS: hasRange ? analyzed.startMS : 0,
                        endMS: hasRange ? analyzed.endMS : 0,
                        matchRate: analyzed.matchRate,
                        unknownFields: currentCut.unknownFields
                    )
                }
                return currentCut
            }
            item.cuts = updatedCuts
            return item
        }
        return merged
    }

    private static func sanitizeItemForNewMode(_ item: EditTrimItem) -> EditTrimItem {
        EditTrimItem(
            videoID: item.videoID,
            removeStartMS: 0,
            removeEndMS: 0,
            origin: VideoEditOrigin.manual,
            confidence: 0,
            detectStatus: "",
            confirmed: false,
            cuts: normalizedCuts(for: item),
            unknownFields: item.unknownFields
        )
    }

    private static func sanitizeCut(_ cut: EditTrimCut) -> EditTrimCut {
        if VideoEditCutStatus.hasRange(cut.status) && cut.startMS >= 0 && cut.endMS > cut.startMS {
            return cut
        }
        var copy = cut
        copy.startMS = 0
        copy.endMS = 0
        return copy
    }

    // MARK: - EDL Cut Preview URL Builder (libmpv)

    /// Computes the [pre-cut 2s, post-cut 2s] playback segments for previewing a cut seam.
    static func cutPreviewSegments(
        target: String,
        cutStartMS: Int64,
        cutEndMS: Int64,
        durationMS: Int64,
        contextMS: Int64 = 2_000
    ) -> [StudioEDLSegment] {
        guard !target.isEmpty, cutEndMS > cutStartMS, contextMS > 0 else { return [] }
        var segments: [StudioEDLSegment] = []

        if cutStartMS > 0 {
            let preStartMS = max(0, cutStartMS - contextMS)
            let preDurMS = cutStartMS - preStartMS
            if preDurMS > 0 {
                segments.append(
                    StudioEDLSegment(
                        target: target,
                        startSeconds: Double(preStartMS) / 1000.0,
                        durationSeconds: Double(preDurMS) / 1000.0
                    )
                )
            }
        }

        let postEndMS: Int64
        if durationMS > 0 {
            postEndMS = min(durationMS, cutEndMS + contextMS)
        } else {
            postEndMS = cutEndMS + contextMS
        }
        let postDurMS = postEndMS - cutEndMS
        if postDurMS > 0 {
            segments.append(
                StudioEDLSegment(
                    target: target,
                    startSeconds: Double(cutEndMS) / 1000.0,
                    durationSeconds: Double(postDurMS) / 1000.0
                )
            )
        }

        return segments
    }

    /// Formats a libmpv EDL URI:
    /// `edl://%<UTF-8 byte length>%<target>,<startSec>,<durSec>;%<UTF-8 byte length>%<target>,<startSec>,<durSec>`
    static func buildEDLURL(segments: [StudioEDLSegment]) -> String? {
        let valid = segments.filter { !$0.target.isEmpty && $0.durationSeconds > 0 }
        guard !valid.isEmpty else { return nil }
        let parts = valid.map { seg -> String in
            let byteCount = seg.target.utf8.count
            let startStr = formatEDLSeconds(max(0, seg.startSeconds))
            let durStr = formatEDLSeconds(seg.durationSeconds)
            return "%\(byteCount)%\(seg.target),\(startStr),\(durStr)"
        }
        return "edl://" + parts.joined(separator: ";")
    }

    private static func formatEDLSeconds(_ seconds: Double) -> String {
        let raw = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), seconds)
        if !raw.contains(".") { return raw }
        var trimmed = raw
        while trimmed.last == "0" {
            trimmed.removeLast()
        }
        if trimmed.last == "." {
            trimmed.removeLast()
        }
        return trimmed
    }

    // MARK: - Plain Chinese Labels

    static func cellStatusText(cut: EditTrimCut, targetEnabled: Bool) -> String {
        guard targetEnabled else { return "不处理" }
        switch cut.status {
        case VideoEditCutStatus.detected, VideoEditCutStatus.manual:
            if cut.endMS > cut.startMS {
                return "\(StudioTimeFormatting.formatClock(ms: cut.startMS)) – \(StudioTimeFormatting.formatClock(ms: cut.endMS))"
            }
            return "没找到"
        case VideoEditCutStatus.skipped:
            return "不剪"
        case VideoEditCutStatus.undetected:
            return "没找到"
        case VideoEditCutStatus.ambiguous:
            return "有多个可能"
        case VideoEditCutStatus.unreadable:
            return "读不出来"
        default:
            return "还没识别"
        }
    }

    static func inspectorGuidanceText(cut: EditTrimCut, kind: StudioSeriesCutKind) -> String {
        let name = kind.displayName
        switch cut.status {
        case VideoEditCutStatus.detected, VideoEditCutStatus.manual:
            return "红框是要去掉的\(name)，拖选可重选，拖两端或用方向键逐帧微调。"
        case VideoEditCutStatus.skipped:
            return "这一集保留\(name)。在胶片上拖一段可以改成去掉。"
        case VideoEditCutStatus.ambiguous:
            return "这一集有多个可能的\(name)。在胶片上拖出要去掉的部分，或者不剪。"
        case VideoEditCutStatus.unreadable:
            return "这一集读不出来。可以从这批移出，或设为不剪。"
        case VideoEditCutStatus.undetected:
            return "这一集没有和其他集相同的\(name)。在胶片上拖出要去掉的部分，或者不剪。"
        default:
            return "还没有识别\(name)。可以拖出要去掉的部分，或者不剪。"
        }
    }

    static func sourceErrorLabel(code: String) -> String {
        switch code {
        case VideoEditErrorCode.sourceMissing:
            return "原文件缺失或已离线"
        case VideoEditErrorCode.probeFailed:
            return "无法读取视频信息"
        default:
            return code.isEmpty ? "" : "来源不可用（\(code)）"
        }
    }
}
