import AppKit
import AVFoundation
import Foundation
import Observation

/// Non-observable reference store for tracking which `LazyVStack` list rows are currently visible.
/// Mutating this never invalidates SwiftUI view `body`, and `markDisappeared` removes recycled rows
/// even if `onScrollVisibilityChange(false)` is missed during fast scrolling.
@MainActor
final class StudioSeriesVisibleRowTracker {
    private var visibleItemIDs: Set<String> = []

    func setVisible(_ isVisible: Bool, itemID: String) {
        if isVisible {
            visibleItemIDs.insert(itemID)
        } else {
            visibleItemIDs.remove(itemID)
        }
    }

    func markDisappeared(itemID: String) {
        visibleItemIDs.remove(itemID)
    }

    func isVisible(itemID: String) -> Bool {
        visibleItemIDs.contains(itemID)
    }

    func clear() {
        visibleItemIDs.removeAll()
    }
}

struct StudioSeriesFilmstripState: Equatable {
    let videoID: Int
    let kind: StudioSeriesCutKind
    let window: StudioTimeRange
    let tileWidth: Int
    let tileHeight: Int
    let exact: Bool
    let frames: [VideoEditFilmstripFrame]
    let image: NSImage?
}

@MainActor
@Observable
final class StudioSeriesEditorSession {
    let draft = StudioDraftSession()

    // Selection & grouping stability
    private(set) var selectedVideoID: Int?
    private(set) var selectedCutKind: StudioSeriesCutKind = .intro
    private(set) var selectedEndpoint: StudioSeriesCutEndpoint = .end
    private(set) var pinnedGroupByVideoID: [Int: StudioSeriesGroup] = [:]

    // Legacy draft local conversion (written back only on first real edit)
    private(set) var legacyConvertedTrim: EditTrimRecipe?
    var isUnpersistedLegacyDraft: Bool { legacyConvertedTrim != nil }

    // Undo / Redo
    private(set) var undoStack = StudioSeriesUndoStack()

    // Analysis state (server-side analyze survives Back/close unless user explicitly clicks Cancel)
    private(set) var isAnalyzing: Bool = false
    private(set) var isCancellingAnalysis: Bool = false
    private(set) var analysisProgress: Double = 0
    private(set) var analysisError: String?
    private(set) var analysisPollError: String?
    private(set) var analysisNotice: String?

    // Active episode lazy media state (only fetched for the currently selected episode)
    private(set) var windowViewport = StudioSeriesWindowViewport(window: StudioTimeRange(startMS: 0, endMS: 600_000))
    private(set) var filmstrip: StudioSeriesFilmstripState?
    private(set) var isLoadingFilmstrip: Bool = false
    private(set) var filmstripError: String?

    private(set) var stillImage: NSImage?
    private(set) var stillMS: Int64?
    private(set) var isLoadingStill: Bool = false
    private(set) var stillError: String?

    // Exact frame stepping / snapping error (never swallowed silently)
    private(set) var frameActionError: String?

    // Interactive drag preview (not yet committed)
    var dragPreviewRange: StudioTimeRange?

    // Cut preview playback ("试播切口": 2s before cut + 2s after cut via libmpv EDL, AVKit single-segment fallback)
    let previewMPVHandle = MPVPlayerHandle()
    private(set) var previewLibraryPath: String? = MPVNativePlayerView.resolveLibraryPath()
    private(set) var previewUseAVKitFallback: Bool = false
    private(set) var previewAVPlayer: AVPlayer?
    private(set) var isPreviewPlaying: Bool = false
    private(set) var isLoadingPreview: Bool = false
    private(set) var previewError: String?

    // Export sheet
    var showExportSheet: Bool = false

    @ObservationIgnored let visibleRowTracker = StudioSeriesVisibleRowTracker()

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var profile: ServerProfile = .localDefault
    @ObservationIgnored private var activeRequest: StudioEditorRequest?
    @ObservationIgnored private var sessionGeneration: Int = 0
    @ObservationIgnored private var hasInitializedAfterOpen: Bool = false
    @ObservationIgnored private var hasStartedAnalysisInSession: Bool = false

    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var analysisTaskToken: Int = 0
    @ObservationIgnored private var analysisSSEWakeup: Bool = false
    @ObservationIgnored private var analysisSSECompletionHint: Bool = false
    @ObservationIgnored private var cancelTask: Task<Void, Never>?
    @ObservationIgnored private var cancelTaskToken: Int = 0

    @ObservationIgnored private var filmstripTask: Task<Void, Never>?
    @ObservationIgnored private var filmstripTaskToken: Int = 0

    @ObservationIgnored private var stillTask: Task<Void, Never>?
    @ObservationIgnored private var stillTaskToken: Int = 0

    @ObservationIgnored private var framePositionCache = StudioFramePositionCache.empty
    @ObservationIgnored private var frameStepTask: Task<Void, Never>?
    @ObservationIgnored private var frameStepTaskToken: Int = 0
    @ObservationIgnored private var frameSnapTask: Task<Void, Never>?
    @ObservationIgnored private var frameSnapTaskToken: Int = 0
    @ObservationIgnored private var framePrefetchTask: Task<Void, Never>?

    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var previewPollTask: Task<Void, Never>?
    @ObservationIgnored private var previewMediaRelay: LocalMediaRelay?
    @ObservationIgnored private var previewGeneration: Int = 0
    @ObservationIgnored private var mpvDisabledDueToFailure: Bool = false
    @ObservationIgnored private var pendingAVKitFallback: (url: URL, startSeconds: Double, durationSeconds: Double)?

    @ObservationIgnored var analysisFallbackPollIntervalMS: Int = 1_000

    init() {
        draft.onProjectUpdated = { [weak self] project in
            self?.handleDraftProjectUpdated(project)
        }
        draft.onBeforeDisappearDrain = { [weak self] in
            self?.stopLocalTransientWorkWithoutCancellingServer()
        }
        draft.onBeforeShutdown = { [weak self] in
            self?.stopLocalTransientWorkWithoutCancellingServer()
        }
        draft.reloadHandler = { [weak self] in
            self?.reloadFromServer()
        }
        draft.isUntouchedEmptyDraftCheck = { [weak self] in
            guard let self else { return false }
            guard self.draft.created, !self.draft.hasUserEdited else { return false }
            if self.isAnalyzing || self.hasStartedAnalysisInSession { return false }
            if let proj = self.draft.project {
                if proj.status == VideoEditProjectStatus.analyzing { return false }
                if proj.analysis != nil { return false }
            }
            return true
        }
    }

    // MARK: - Derived Read-Only Projections

    var effectiveTrimRecipe: EditTrimRecipe? {
        legacyConvertedTrim ?? draft.recipe.trimIntro
    }

    var items: [EditTrimItem] {
        effectiveTrimRecipe?.items ?? []
    }

    var enabledTargets: [StudioSeriesCutKind] {
        StudioSeriesEditorModel.enabledTargets(in: effectiveTrimRecipe)
    }

    func isTargetEnabled(_ kind: StudioSeriesCutKind) -> Bool {
        StudioSeriesEditorModel.isTargetEnabled(kind, in: effectiveTrimRecipe)
    }

    var sourcesByID: [Int: EditSourceInfo] {
        Dictionary(draft.sources.map { ($0.videoID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var groupedRows: (needsAttention: [StudioSeriesEpisodeRow], resolved: [StudioSeriesEpisodeRow]) {
        guard let trim = effectiveTrimRecipe else { return ([], []) }
        return StudioSeriesEditorModel.buildEpisodeRows(
            trim: trim,
            analysis: draft.project?.analysis,
            sourcesByID: sourcesByID,
            pinnedGroupByVideoID: pinnedGroupByVideoID
        )
    }

    var flatListItems: [StudioSeriesListItem] {
        guard let trim = effectiveTrimRecipe else { return [] }
        return StudioSeriesEditorModel.buildFlatListItems(
            trim: trim,
            analysis: draft.project?.analysis,
            sourcesByID: sourcesByID,
            pinnedGroupByVideoID: pinnedGroupByVideoID
        )
    }

    func scrollAnchorID(for videoID: Int) -> String? {
        for item in flatListItems {
            if case .episode(let row) = item, row.videoID == videoID {
                return item.id
            }
        }
        return nil
    }

    var allVisualRows: [StudioSeriesEpisodeRow] {
        let g = groupedRows
        return g.needsAttention + g.resolved
    }

    var selectedRow: StudioSeriesEpisodeRow? {
        guard let vid = selectedVideoID else { return nil }
        return allVisualRows.first(where: { $0.videoID == vid })
    }

    var selectedCut: EditTrimCut? {
        guard let row = selectedRow else { return nil }
        return row.cut(for: selectedCutKind)
    }

    var selectedWindow: StudioTimeRange {
        guard let row = selectedRow else {
            return StudioSeriesEditorModel.windowRange(for: selectedCutKind, durationMS: 0)
        }
        return StudioSeriesEditorModel.windowRange(
            for: selectedCutKind,
            durationMS: row.durationMS,
            existingCut: row.cut(for: selectedCutKind)
        )
    }

    var visibleFilmstripRange: StudioTimeRange {
        let win = selectedWindow
        if windowViewport.window == win {
            return windowViewport.visibleRange
        }
        return win
    }

    var isFilmstripZoomedIn: Bool {
        windowViewport.window == selectedWindow && windowViewport.isZoomedIn
    }

    var canZoomInFilmstrip: Bool {
        guard let row = selectedRow, row.durationMS > 0, row.source?.isAvailable != false else { return false }
        let win = selectedWindow
        if windowViewport.window == win {
            return windowViewport.canZoomIn
        }
        let fresh = StudioSeriesWindowViewport(window: win, fps: selectedFrameRate)
        return fresh.canZoomIn
    }

    var canZoomOutFilmstrip: Bool {
        isFilmstripZoomedIn
    }

    private var selectedFrameRate: Double {
        guard let raw = selectedRow?.source?.frameRate, !raw.isEmpty else { return 24.0 }
        let parts = raw.split(separator: "/")
        if parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den > 0 {
            return StudioTimelineModel.clampFrameRate(num / den)
        }
        if let val = Double(raw), val > 0 {
            return StudioTimelineModel.clampFrameRate(val)
        }
        return 24.0
    }

    var unresolvedEpisodeCount: Int {
        StudioSeriesEditorModel.unresolvedEpisodeCount(in: effectiveTrimRecipe)
    }

    var exportableEpisodeCount: Int {
        StudioSeriesEditorModel.exportableEpisodeCount(in: effectiveTrimRecipe)
    }

    var canExport: Bool {
        StudioSeriesEditorModel.canExport(trim: effectiveTrimRecipe, isAnalyzing: isAnalyzing)
    }

    var canAnalyze: Bool {
        !isAnalyzing && !draft.isOpening && draft.openError == nil && items.count >= 2 && !enabledTargets.isEmpty
    }

    var canUndo: Bool {
        !isAnalyzing && undoStack.canUndo
    }

    var canRedo: Bool {
        !isAnalyzing && undoStack.canRedo
    }

    var displayTitle: String {
        draft.displayTitle
    }

    // MARK: - Open & Lifecycle

    func openIfNeeded(request: StudioEditorRequest, api: APIClient, profile: ServerProfile) {
        self.api = api
        self.profile = profile
        if activeRequest?.id != request.id {
            resetLocalSessionState()
            activeRequest = request
        }
        draft.openIfNeeded(request: request, api: api, loadSources: true)
    }

    func open(request: StudioEditorRequest, api: APIClient, profile: ServerProfile) {
        self.api = api
        self.profile = profile
        resetLocalSessionState()
        activeRequest = request
        draft.open(request: request, api: api, loadSources: true)
    }

    func reloadFromServer() {
        guard let req = activeRequest, let api else { return }
        let reloadReq = StudioEditorRequest(
            kind: req.kind,
            videoIDs: req.videoIDs,
            projectID: draft.project?.id ?? req.projectID,
            title: req.title
        )
        open(request: reloadReq, api: api, profile: profile)
    }

    func handleViewDisappear(onDeferredNotice: @escaping (String) -> Void) {
        stopLocalTransientWorkWithoutCancellingServer()
        draft.handleViewDisappear(onDeferredNotice: onDeferredNotice)
    }

    func closeCleanly(onFinished: @escaping () -> Void) {
        stopPreview()
        draft.closeCleanly(onFinished: onFinished)
    }

    func shutdownImmediately() {
        stopLocalTransientWorkWithoutCancellingServer()
        draft.shutdownImmediately()
    }

    private func resetLocalSessionState() {
        stopLocalTransientWorkWithoutCancellingServer()
        sessionGeneration += 1
        hasInitializedAfterOpen = false
        hasStartedAnalysisInSession = false
        selectedVideoID = nil
        selectedCutKind = .intro
        selectedEndpoint = .end
        pinnedGroupByVideoID = [:]
        legacyConvertedTrim = nil
        undoStack.clear()
        isAnalyzing = false
        isCancellingAnalysis = false
        analysisProgress = 0
        analysisError = nil
        analysisPollError = nil
        analysisNotice = nil
        analysisSSECompletionHint = false
        windowViewport = StudioSeriesWindowViewport(window: StudioTimeRange(startMS: 0, endMS: 600_000))
        filmstrip = nil
        isLoadingFilmstrip = false
        filmstripError = nil
        stillImage = nil
        stillMS = nil
        isLoadingStill = false
        stillError = nil
        frameActionError = nil
        dragPreviewRange = nil
        showExportSheet = false
        framePositionCache.clear()
        visibleRowTracker.clear()
        mpvDisabledDueToFailure = false
        pendingAVKitFallback = nil
    }

    /// Cancels all local tasks and stops preview playback WITHOUT cancelling server-side analysis.
    private func stopLocalTransientWorkWithoutCancellingServer() {
        stopPreview()
        analysisTask?.cancel()
        analysisTask = nil
        analysisTaskToken += 1
        cancelTask?.cancel()
        cancelTask = nil
        cancelTaskToken += 1
        filmstripTask?.cancel()
        filmstripTask = nil
        filmstripTaskToken += 1
        stillTask?.cancel()
        stillTask = nil
        stillTaskToken += 1
        frameStepTask?.cancel()
        frameStepTask = nil
        frameStepTaskToken += 1
        frameSnapTask?.cancel()
        frameSnapTask = nil
        frameSnapTaskToken += 1
        framePrefetchTask?.cancel()
        framePrefetchTask = nil
    }

    private func handleDraftProjectUpdated(_ project: EditProjectView) {
        guard !hasInitializedAfterOpen else { return }
        hasInitializedAfterOpen = true

        // Legacy single-intro draft (targets empty): convert locally in memory; do NOT save or auto-analyze on open.
        if let trim = project.recipe.trimIntro, StudioSeriesEditorModel.isLegacyDraft(trim) {
            legacyConvertedTrim = StudioSeriesEditorModel.convertLegacyToNewMode(trim)
        } else {
            legacyConvertedTrim = nil
        }

        // Surface previous failed / cancelled analysis notice if applicable
        if project.status != VideoEditProjectStatus.analyzing, let analysis = project.analysis {
            if analysis.status == "failed" {
                analysisError = analysis.error.isEmpty ? "上次识别失败，你可以重新识别或手动处理" : analysis.error
            } else if analysis.status == "cancelled" {
                analysisNotice = "上次识别已取消，你可以重新识别或手动处理"
            }
        }

        ensureValidSelection(preferUnresolved: true)
        resetWindowViewportToFull()

        if project.status == VideoEditProjectStatus.analyzing {
            attachToRunningAnalysis(project: project)
        } else if legacyConvertedTrim == nil && StudioSeriesEditorModel.shouldAutoAnalyzeOnOpen(project: project) {
            startAnalysis(toast: nil)
        }

        loadSelectedMediaIfReady()
    }

    /// Called by View when `draft.sources` updates after opening so lazy filmstrip/still load once duration is known.
    func handleSourcesUpdated() {
        guard !draft.isOpening, selectedVideoID != nil else { return }
        if windowViewport.window != selectedWindow {
            resetWindowViewportToFull()
        }
        if filmstrip == nil && !isLoadingFilmstrip {
            loadSelectedMediaIfReady()
        }
    }

    // MARK: - Selection & Navigation

    func selectEpisode(_ videoID: Int, userInitiated: Bool = true) {
        guard items.contains(where: { $0.videoID == videoID }) else { return }
        let changedEpisode = (selectedVideoID != videoID)
        stopPreview()
        cancelPendingFrameSnap()
        dragPreviewRange = nil
        frameActionError = nil

        // When user explicitly picks a row, release stale pins for other rows so settled episodes sort cleanly.
        if userInitiated {
            let keptPin = pinnedGroupByVideoID[videoID]
            pinnedGroupByVideoID = keptPin.map { [videoID: $0] } ?? [:]
        }

        selectedVideoID = videoID

        // Auto-pick an unresolved active target on this episode when available, else keep active target valid.
        let activeTargets = enabledTargets
        if let item = items.first(where: { $0.videoID == videoID }) {
            if let unresolved = activeTargets.first(where: {
                StudioSeriesEditorModel.cutNeedsAttention(StudioSeriesEditorModel.cut(for: $0, in: item))
            }) {
                selectedCutKind = unresolved
            } else if !activeTargets.contains(selectedCutKind), let first = activeTargets.first {
                selectedCutKind = first
            }
        }
        selectedEndpoint = selectedCutKind.defaultEndpoint

        if changedEpisode {
            framePositionCache.clear()
        }
        resetWindowViewportToFull()
        clearAndReloadSelectedMedia()
    }

    func selectCutKind(_ kind: StudioSeriesCutKind) {
        guard isTargetEnabled(kind) else { return }
        guard selectedCutKind != kind else { return }
        stopPreview()
        cancelPendingFrameSnap()
        dragPreviewRange = nil
        frameActionError = nil
        selectedCutKind = kind
        selectedEndpoint = kind.defaultEndpoint
        resetWindowViewportToFull()
        clearAndReloadSelectedMedia()
    }

    func selectEndpoint(_ endpoint: StudioSeriesCutEndpoint) {
        selectedEndpoint = endpoint
        if let cut = selectedCut, VideoEditCutStatus.hasRange(cut.status) {
            let targetMS = (endpoint == .start) ? cut.startMS : cut.endMS
            requestStill(atMS: targetMS)
        }
    }

    func selectAdjacentEpisode(delta: Int) {
        let rows = allVisualRows
        guard !rows.isEmpty else { return }
        guard let currentID = selectedVideoID,
              let idx = rows.firstIndex(where: { $0.videoID == currentID })
        else {
            selectEpisode(rows[0].videoID, userInitiated: true)
            return
        }
        let nextIdx = max(0, min(rows.count - 1, idx + delta))
        if nextIdx != idx {
            selectEpisode(rows[nextIdx].videoID, userInitiated: true)
        }
    }

    private func ensureValidSelection(preferUnresolved: Bool) {
        let activeTargets = enabledTargets
        if let firstTarget = activeTargets.first, !activeTargets.contains(selectedCutKind) {
            selectedCutKind = firstTarget
            selectedEndpoint = firstTarget.defaultEndpoint
        }

        let currentItems = items
        guard !currentItems.isEmpty else {
            selectedVideoID = nil
            return
        }

        if preferUnresolved {
            let rows = groupedRows
            if let firstNeeds = rows.needsAttention.first {
                selectedVideoID = firstNeeds.videoID
                if let unresolvedTarget = activeTargets.first(where: {
                    StudioSeriesEditorModel.cutNeedsAttention(firstNeeds.cut(for: $0))
                }) {
                    selectedCutKind = unresolvedTarget
                    selectedEndpoint = unresolvedTarget.defaultEndpoint
                }
                return
            }
        }

        if let existing = selectedVideoID, currentItems.contains(where: { $0.videoID == existing }) {
            return
        }
        selectedVideoID = allVisualRows.first?.videoID ?? currentItems.first?.videoID
        selectedEndpoint = selectedCutKind.defaultEndpoint
    }

    // MARK: - User Recipe Mutations (With Undo/Redo, Anti-Jump Pinning & Auto-Advance)

    func toggleTarget(_ kind: StudioSeriesCutKind) {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        guard let updated = StudioSeriesEditorModel.togglingTarget(kind, in: current) else { return }

        stopPreview()
        cancelPendingFrameSnap()
        dragPreviewRange = nil
        frameActionError = nil
        pinnedGroupByVideoID.removeAll()

        commitTrimMutation(previous: current, next: updated)

        let active = StudioSeriesEditorModel.enabledTargets(in: updated)
        if !active.contains(selectedCutKind), let fallback = active.first {
            selectedCutKind = fallback
            selectedEndpoint = fallback.defaultEndpoint
            resetWindowViewportToFull()
            clearAndReloadSelectedMedia()
        }
    }

    func setManualCut(videoID: Int, kind: StudioSeriesCutKind, startMS: Int64, endMS: Int64, autoAdvanceIfNewlyResolved: Bool = true) {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        let dur = StudioSeriesEditorModel.resolvedDurationMS(
            videoID: videoID,
            analysis: draft.project?.analysis,
            sourcesByID: sourcesByID
        )
        let activeTargets = StudioSeriesEditorModel.enabledTargets(in: current)
        let wasUnresolved = current.items.first(where: { $0.videoID == videoID }).map {
            StudioSeriesEditorModel.itemNeedsAttention($0, targets: activeTargets)
        } ?? false
        let previousGroup: StudioSeriesGroup = pinnedGroupByVideoID[videoID] ?? (wasUnresolved ? .needsAttention : .resolved)

        guard let updated = StudioSeriesEditorModel.settingManualCut(
            videoID: videoID,
            kind: kind,
            startMS: startMS,
            endMS: endMS,
            durationMS: dur,
            in: current
        ) else { return }

        stopPreview()
        dragPreviewRange = nil
        commitTrimMutation(previous: current, next: updated)

        handlePostEpisodeResolution(
            videoID: videoID,
            kind: kind,
            wasUnresolved: wasUnresolved,
            previousGroup: previousGroup,
            updatedTrim: updated,
            autoAdvance: autoAdvanceIfNewlyResolved
        )
    }

    func setSkippedCut(videoID: Int, kind: StudioSeriesCutKind) {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        let activeTargets = StudioSeriesEditorModel.enabledTargets(in: current)
        let wasUnresolved = current.items.first(where: { $0.videoID == videoID }).map {
            StudioSeriesEditorModel.itemNeedsAttention($0, targets: activeTargets)
        } ?? false
        let previousGroup: StudioSeriesGroup = pinnedGroupByVideoID[videoID] ?? (wasUnresolved ? .needsAttention : .resolved)

        guard let updated = StudioSeriesEditorModel.settingSkippedCut(
            videoID: videoID,
            kind: kind,
            in: current
        ) else { return }

        stopPreview()
        dragPreviewRange = nil
        commitTrimMutation(previous: current, next: updated)

        handlePostEpisodeResolution(
            videoID: videoID,
            kind: kind,
            wasUnresolved: wasUnresolved,
            previousGroup: previousGroup,
            updatedTrim: updated,
            autoAdvance: true
        )
    }

    func removeEpisode(_ videoID: Int) {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        let previousVisualOrder = allVisualRows.map(\.videoID)
        guard let updated = StudioSeriesEditorModel.removingEpisode(videoID: videoID, in: current) else { return }

        stopPreview()
        cancelPendingFrameSnap()
        dragPreviewRange = nil
        frameActionError = nil
        pinnedGroupByVideoID.removeValue(forKey: videoID)
        commitTrimMutation(previous: current, next: updated)

        if selectedVideoID == videoID {
            let nextRows = allVisualRows
            if let oldIdx = previousVisualOrder.firstIndex(of: videoID) {
                let candidateIDs = previousVisualOrder.dropFirst(oldIdx + 1) + previousVisualOrder.prefix(oldIdx).reversed()
                if let nextID = candidateIDs.first(where: { id in updated.items.contains(where: { $0.videoID == id }) }) {
                    selectedVideoID = nextID
                } else {
                    selectedVideoID = nextRows.first?.videoID
                }
            } else {
                selectedVideoID = nextRows.first?.videoID
            }
            framePositionCache.clear()
            ensureValidSelection(preferUnresolved: false)
            resetWindowViewportToFull()
            clearAndReloadSelectedMedia()
        }
    }

    func undo() {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        guard let previous = undoStack.undo(current: current) else { return }
        stopPreview()
        cancelPendingFrameSnap()
        dragPreviewRange = nil
        frameActionError = nil
        applyRestoredTrim(previous)
    }

    func redo() {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        guard let next = undoStack.redo(current: current) else { return }
        stopPreview()
        cancelPendingFrameSnap()
        dragPreviewRange = nil
        frameActionError = nil
        applyRestoredTrim(next)
    }

    private func commitTrimMutation(previous: EditTrimRecipe, next: EditTrimRecipe) {
        guard next != previous else { return }
        undoStack.record(before: previous)
        legacyConvertedTrim = nil
        draft.updateRecipe { recipe in
            recipe.trimIntro = next
        }
    }

    private func applyRestoredTrim(_ restored: EditTrimRecipe) {
        legacyConvertedTrim = nil
        pinnedGroupByVideoID.removeAll()
        draft.updateRecipe { recipe in
            recipe.trimIntro = restored
        }
        ensureValidSelection(preferUnresolved: false)
        resetWindowViewportToFull()
        clearAndReloadSelectedMedia()
    }

    private func handlePostEpisodeResolution(
        videoID: Int,
        kind: StudioSeriesCutKind,
        wasUnresolved: Bool,
        previousGroup: StudioSeriesGroup,
        updatedTrim: EditTrimRecipe,
        autoAdvance: Bool
    ) {
        let activeTargets = StudioSeriesEditorModel.enabledTargets(in: updatedTrim)
        let isStillUnresolved = updatedTrim.items.first(where: { $0.videoID == videoID }).map {
            StudioSeriesEditorModel.itemNeedsAttention($0, targets: activeTargets)
        } ?? false

        if wasUnresolved && !isStillUnresolved {
            // Keep the row the user just resolved pinned in place so it never jumps out from under their eyes.
            pinnedGroupByVideoID[videoID] = previousGroup

            if autoAdvance,
               let next = StudioSeriesEditorModel.nextSelectionAfterResolving(
                   videoID: videoID,
                   kind: kind,
                   in: updatedTrim
               ) {
                let movedEpisode = (next.videoID != selectedVideoID)
                let movedKind = (next.kind != selectedCutKind)
                selectedVideoID = next.videoID
                selectedCutKind = next.kind
                selectedEndpoint = next.kind.defaultEndpoint
                if movedEpisode {
                    framePositionCache.clear()
                }
                if movedEpisode || movedKind {
                    resetWindowViewportToFull()
                    clearAndReloadSelectedMedia()
                    return
                }
            }
        } else if wasUnresolved && isStillUnresolved && autoAdvance {
            // Same episode still has another unresolved target (e.g., outro after fixing intro): switch to it.
            if let next = StudioSeriesEditorModel.nextSelectionAfterResolving(
                videoID: videoID,
                kind: kind,
                in: updatedTrim
            ), next.videoID == videoID, next.kind != selectedCutKind {
                selectedCutKind = next.kind
                selectedEndpoint = next.kind.defaultEndpoint
                resetWindowViewportToFull()
                clearAndReloadSelectedMedia()
                return
            }
        }

        // Refresh still frame for updated cut boundary on current selection
        if selectedVideoID == videoID && selectedCutKind == kind {
            if let cut = selectedCut, VideoEditCutStatus.hasRange(cut.status) {
                let ms = (selectedEndpoint == .start) ? cut.startMS : cut.endMS
                requestStill(atMS: ms)
            }
        }
    }

    // MARK: - Window Filmstrip Zoom & Pan (Reusing Phase 1 StudioTimelineViewport)

    private func resetWindowViewportToFull() {
        windowViewport = StudioSeriesWindowViewport(window: selectedWindow, fps: selectedFrameRate)
    }

    private func syncViewportWindowIfNeeded() {
        let win = selectedWindow
        if windowViewport.window != win {
            windowViewport = StudioSeriesWindowViewport(window: win, fps: selectedFrameRate)
        }
    }

    private func currentZoomAnchorMS() -> Int64 {
        if let cut = selectedCut, VideoEditCutStatus.hasRange(cut.status), cut.endMS > cut.startMS {
            return (selectedEndpoint == .start) ? cut.startMS : cut.endMS
        }
        if let stillMS {
            return stillMS
        }
        let vis = visibleFilmstripRange
        return (vis.startMS + vis.endMS) / 2
    }

    func zoomInFilmstrip() {
        guard canZoomInFilmstrip else { return }
        syncViewportWindowIfNeeded()
        windowViewport.zoomIn(anchorMS: currentZoomAnchorMS())
        requestSelectedFilmstrip(immediate: true)
    }

    func zoomOutFilmstrip() {
        guard canZoomOutFilmstrip else { return }
        syncViewportWindowIfNeeded()
        windowViewport.zoomOut(anchorMS: currentZoomAnchorMS())
        requestSelectedFilmstrip(immediate: true)
    }

    func resetFilmstripZoom() {
        guard isFilmstripZoomedIn else { return }
        syncViewportWindowIfNeeded()
        windowViewport.zoomToFitAll()
        requestSelectedFilmstrip(immediate: true)
    }

    func panFilmstrip(toCenterMS centerMS: Int64) {
        guard isFilmstripZoomedIn else { return }
        syncViewportWindowIfNeeded()
        windowViewport.pan(toCenterMS: centerMS)
        requestSelectedFilmstrip(immediate: false)
    }

    func panFilmstrip(byDeltaMS deltaMS: Int64) {
        guard isFilmstripZoomedIn else { return }
        syncViewportWindowIfNeeded()
        windowViewport.pan(byDeltaMS: deltaMS)
        requestSelectedFilmstrip(immediate: false)
    }

    // MARK: - Filmstrip Drag (Snaps to Real Frames via frame-position) & Exact Frame Stepping

    private func cancelPendingFrameSnap() {
        frameSnapTask?.cancel()
        frameSnapTask = nil
        frameSnapTaskToken += 1
    }

    func updateDragPreview(_ range: StudioTimeRange?, throttleStillMS: Int64? = nil) {
        cancelPendingFrameSnap()
        frameActionError = nil
        dragPreviewRange = range
        if let throttleStillMS {
            requestStill(atMS: throttleStillMS)
        }
    }

    func commitFilmstripDrag(startNormalizedX: Double, endNormalizedX: Double) {
        guard !isAnalyzing, let row = selectedRow, let api, let projectID = draft.project?.id else {
            dragPreviewRange = nil
            return
        }
        guard row.source?.isAvailable != false, row.durationMS > 0 else {
            dragPreviewRange = nil
            return
        }
        let visible = visibleFilmstripRange
        let minSpan = min(Int64(500), max(Int64(1), visible.durationMS / 20))
        guard let rawRange = StudioSeriesEditorModel.dragSelectionToTimeRange(
            startNormalizedX: startNormalizedX,
            endNormalizedX: endNormalizedX,
            in: visible,
            durationMS: row.durationMS,
            minSpanMS: minSpan
        ) else {
            dragPreviewRange = nil
            return
        }

        stopPreview()
        cancelPendingFrameSnap()
        frameActionError = nil
        frameSnapTaskToken += 1
        let token = frameSnapTaskToken
        let gen = sessionGeneration
        let vid = row.videoID
        let kind = selectedCutKind
        let durationMS = row.durationMS
        let sourceVersion = row.source?.sourceVersion ?? ""

        frameSnapTask = Task { [weak self] in
            defer {
                if let self, self.frameSnapTaskToken == token {
                    self.frameSnapTask = nil
                }
            }
            guard let self else { return }
            do {
                let snappedStart = try await self.resolveRealFrameMS(
                    api: api,
                    projectID: projectID,
                    videoID: vid,
                    sourceVersion: sourceVersion,
                    atMS: rawRange.startMS,
                    durationMS: durationMS,
                    direction: 0,
                    generation: gen,
                    expectedKind: kind
                )
                guard gen == self.sessionGeneration,
                      self.frameSnapTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }

                var snappedEnd = try await self.resolveRealFrameMS(
                    api: api,
                    projectID: projectID,
                    videoID: vid,
                    sourceVersion: sourceVersion,
                    atMS: rawRange.endMS,
                    durationMS: durationMS,
                    direction: 0,
                    generation: gen,
                    expectedKind: kind
                )
                guard gen == self.sessionGeneration,
                      self.frameSnapTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }

                // Exclusive endMS: dragging to/past the last frame resolves to durationMS itself so the last frame is not left behind
                let hiNormalizedX = max(min(1.0, startNormalizedX), min(1.0, endNormalizedX))
                snappedEnd = StudioSeriesEditorModel.resolvedSnappedEndMS(
                    rawMS: rawRange.endMS,
                    snappedFrameMS: snappedEnd,
                    normalizedX: hiNormalizedX,
                    visibleRange: visible,
                    durationMS: durationMS
                )

                // Clamp snapped end into visible range if `direction: 0` stepped past the right edge
                if snappedEnd > visible.endMS {
                    let prev = try await self.resolveRealFrameMS(
                        api: api,
                        projectID: projectID,
                        videoID: vid,
                        sourceVersion: sourceVersion,
                        atMS: snappedEnd,
                        durationMS: durationMS,
                        direction: -1,
                        generation: gen,
                        expectedKind: kind
                    )
                    guard gen == self.sessionGeneration,
                          self.frameSnapTaskToken == token,
                          !Task.isCancelled,
                          self.selectedVideoID == vid,
                          self.selectedCutKind == kind
                    else { return }
                    if prev > snappedStart {
                        snappedEnd = prev
                    }
                }

                if snappedEnd <= snappedStart {
                    let next = try await self.resolveRealFrameMS(
                        api: api,
                        projectID: projectID,
                        videoID: vid,
                        sourceVersion: sourceVersion,
                        atMS: snappedStart,
                        durationMS: durationMS,
                        direction: 1,
                        generation: gen,
                        expectedKind: kind
                    )
                    guard gen == self.sessionGeneration,
                          self.frameSnapTaskToken == token,
                          !Task.isCancelled,
                          self.selectedVideoID == vid,
                          self.selectedCutKind == kind
                    else { return }
                    snappedEnd = (next > snappedStart) ? next : durationMS
                }

                guard snappedEnd > snappedStart else {
                    self.dragPreviewRange = nil
                    return
                }
                self.frameActionError = nil
                self.setManualCut(
                    videoID: vid,
                    kind: kind,
                    startMS: snappedStart,
                    endMS: snappedEnd,
                    autoAdvanceIfNewlyResolved: true
                )
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration,
                      self.frameSnapTaskToken == token,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }
                self.dragPreviewRange = nil
                self.frameActionError = "定位真实帧失败：\(error.localizedDescription)"
            }
        }
    }

    func commitEndpointDrag(endpoint: StudioSeriesCutEndpoint, normalizedX: Double) {
        guard !isAnalyzing, let row = selectedRow, let api, let projectID = draft.project?.id else {
            dragPreviewRange = nil
            return
        }
        guard row.source?.isAvailable != false, row.durationMS > 0 else {
            dragPreviewRange = nil
            return
        }
        let cut = row.cut(for: selectedCutKind)
        guard VideoEditCutStatus.hasRange(cut.status) else {
            dragPreviewRange = nil
            return
        }
        let visible = visibleFilmstripRange
        let rawMS = StudioSeriesEditorModel.clampedEndpointTimeMS(
            forNormalizedX: normalizedX,
            in: visible,
            durationMS: row.durationMS
        )

        stopPreview()
        cancelPendingFrameSnap()
        frameActionError = nil
        frameSnapTaskToken += 1
        let token = frameSnapTaskToken
        let gen = sessionGeneration
        let vid = row.videoID
        let kind = selectedCutKind
        let durationMS = row.durationMS
        let sourceVersion = row.source?.sourceVersion ?? ""

        frameSnapTask = Task { [weak self] in
            defer {
                if let self, self.frameSnapTaskToken == token {
                    self.frameSnapTask = nil
                }
            }
            guard let self else { return }
            do {
                var snappedMS = try await self.resolveRealFrameMS(
                    api: api,
                    projectID: projectID,
                    videoID: vid,
                    sourceVersion: sourceVersion,
                    atMS: rawMS,
                    durationMS: durationMS,
                    direction: 0,
                    generation: gen,
                    expectedKind: kind
                )
                guard gen == self.sessionGeneration,
                      self.frameSnapTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }

                if endpoint == .end {
                    snappedMS = StudioSeriesEditorModel.resolvedSnappedEndMS(
                        rawMS: rawMS,
                        snappedFrameMS: snappedMS,
                        normalizedX: normalizedX,
                        visibleRange: visible,
                        durationMS: durationMS
                    )
                }

                // Never allow snapping to spill outside the visible range edge
                if snappedMS > visible.endMS {
                    let prev = try await self.resolveRealFrameMS(
                        api: api,
                        projectID: projectID,
                        videoID: vid,
                        sourceVersion: sourceVersion,
                        atMS: snappedMS,
                        durationMS: durationMS,
                        direction: -1,
                        generation: gen,
                        expectedKind: kind
                    )
                    guard gen == self.sessionGeneration,
                          self.frameSnapTaskToken == token,
                          !Task.isCancelled,
                          self.selectedVideoID == vid,
                          self.selectedCutKind == kind
                    else { return }
                    if prev >= visible.startMS {
                        snappedMS = prev
                    }
                }

                var newStart = cut.startMS
                var newEnd = cut.endMS
                switch endpoint {
                case .start:
                    if snappedMS >= cut.endMS {
                        snappedMS = try await self.resolveRealFrameMS(
                            api: api,
                            projectID: projectID,
                            videoID: vid,
                            sourceVersion: sourceVersion,
                            atMS: cut.endMS,
                            durationMS: durationMS,
                            direction: -1,
                            generation: gen,
                            expectedKind: kind
                        )
                    }
                    guard snappedMS >= 0 && snappedMS < cut.endMS else {
                        self.dragPreviewRange = nil
                        return
                    }
                    newStart = snappedMS
                case .end:
                    if snappedMS <= cut.startMS {
                        let next = try await self.resolveRealFrameMS(
                            api: api,
                            projectID: projectID,
                            videoID: vid,
                            sourceVersion: sourceVersion,
                            atMS: cut.startMS,
                            durationMS: durationMS,
                            direction: 1,
                            generation: gen,
                            expectedKind: kind
                        )
                        snappedMS = (next > cut.startMS) ? next : durationMS
                    }
                    guard snappedMS > cut.startMS && snappedMS <= durationMS else {
                        self.dragPreviewRange = nil
                        return
                    }
                    newEnd = snappedMS
                }

                guard gen == self.sessionGeneration,
                      self.frameSnapTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }

                self.selectedEndpoint = endpoint
                self.frameActionError = nil
                self.setManualCut(
                    videoID: vid,
                    kind: kind,
                    startMS: newStart,
                    endMS: newEnd,
                    autoAdvanceIfNewlyResolved: false
                )
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration,
                      self.frameSnapTaskToken == token,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }
                self.dragPreviewRange = nil
                self.frameActionError = "定位真实帧失败：\(error.localizedDescription)"
            }
        }
    }

    private func resolveRealFrameMS(
        api: APIClient,
        projectID: Int,
        videoID: Int,
        sourceVersion: String,
        atMS: Int64,
        durationMS: Int64,
        direction: Int,
        generation: Int,
        expectedKind: StudioSeriesCutKind
    ) async throws -> Int64 {
        if direction == 0,
           !framePositionCache.isEmpty,
           atMS >= framePositionCache.windowStartMS && atMS <= framePositionCache.windowEndMS {
            if let exactOrNext = framePositionCache.frameTimesMS.first(where: { $0 >= atMS }) {
                return exactOrNext
            }
            if durationMS > 0 && framePositionCache.windowEndMS >= durationMS,
               let lastFrame = framePositionCache.frameTimesMS.last {
                return lastFrame
            }
        }
        let reqAtMS = StudioTimelineModel.clampedFramePositionRequestMS(atMS, durationMS: durationMS)
        let pos = try await api.navigateVideoEditFrame(
            projectID: projectID,
            videoID: videoID,
            sourceVersion: sourceVersion,
            atMS: reqAtMS,
            direction: direction
        )
        if generation == sessionGeneration,
           selectedVideoID == videoID,
           selectedCutKind == expectedKind,
           let ws = pos.windowStartMS,
           let we = pos.windowEndMS,
           let frames = pos.frameTimesMS,
           !frames.isEmpty {
            framePositionCache.update(windowStartMS: ws, windowEndMS: we, frameTimesMS: frames)
        }
        return pos.atMS
    }

    /// Steps the currently selected cut endpoint by one real video frame using `/frame-position` (never FPS math).
    /// For exclusive `.end`, stepping forward from the last frame lands on `durationMS`, and stepping backward
    /// from `durationMS` returns to the last real frame. Start endpoint stays strictly on real frames.
    func stepSelectedEndpoint(direction: Int) {
        guard direction != 0, !isAnalyzing else { return }
        guard let row = selectedRow else { return }
        let cut = row.cut(for: selectedCutKind)
        guard VideoEditCutStatus.hasRange(cut.status) else { return }
        guard let api, let projectID = draft.project?.id else { return }
        guard row.source?.isAvailable != false else { return }

        stopPreview()
        cancelPendingFrameSnap()
        frameActionError = nil
        let vid = row.videoID
        let kind = selectedCutKind
        let endpoint = selectedEndpoint
        let currentEndpointMS = (endpoint == .start) ? cut.startMS : cut.endMS
        let durationMS = row.durationMS
        let sourceVersion = row.source?.sourceVersion ?? ""

        if endpoint == .end && direction > 0 && durationMS > 0 && currentEndpointMS >= durationMS {
            return
        }

        // Fast-path from cached exhaustive frame-position window
        if endpoint == .end && direction < 0 && durationMS > 0 && currentEndpointMS >= durationMS {
            if !framePositionCache.isEmpty && framePositionCache.windowEndMS >= durationMS,
               let lastFrame = framePositionCache.frameTimesMS.last(where: { $0 < currentEndpointMS }) {
                applySteppedEndpointMS(lastFrame, videoID: vid, kind: kind, endpoint: endpoint, durationMS: durationMS)
                return
            }
        } else if let cachedNext = framePositionCache.stepFrame(from: currentEndpointMS, steps: direction) {
            applySteppedEndpointMS(cachedNext, videoID: vid, kind: kind, endpoint: endpoint, durationMS: durationMS)
            if framePositionCache.needsPrefetch(atMS: cachedNext, direction: direction, durationMS: durationMS) {
                prefetchFrameWindow(projectID: projectID, videoID: vid, sourceVersion: sourceVersion, atMS: cachedNext, durationMS: durationMS)
            }
            return
        } else if endpoint == .end && direction > 0 && durationMS > 0 &&
                    !framePositionCache.isEmpty &&
                    framePositionCache.windowEndMS >= durationMS &&
                    currentEndpointMS >= framePositionCache.windowStartMS &&
                    currentEndpointMS <= framePositionCache.windowEndMS {
            // Exhaustive cache reaches EOF and has no frame after currentEndpointMS -> step to durationMS
            applySteppedEndpointMS(durationMS, videoID: vid, kind: kind, endpoint: endpoint, durationMS: durationMS)
            return
        }

        frameStepTask?.cancel()
        frameStepTaskToken += 1
        let token = frameStepTaskToken
        let gen = sessionGeneration
        let steppingBackFromEOF = (endpoint == .end && direction < 0 && durationMS > 0 && currentEndpointMS >= durationMS)
        let reqAtMS = StudioTimelineModel.clampedFramePositionRequestMS(currentEndpointMS, durationMS: durationMS)
        let reqDir = steppingBackFromEOF ? 0 : (direction > 0 ? 1 : -1)

        frameStepTask = Task { [weak self] in
            defer {
                if let self, self.frameStepTaskToken == token {
                    self.frameStepTask = nil
                }
            }
            do {
                let pos = try await api.navigateVideoEditFrame(
                    projectID: projectID,
                    videoID: vid,
                    sourceVersion: sourceVersion,
                    atMS: reqAtMS,
                    direction: reqDir
                )
                guard let self,
                      gen == self.sessionGeneration,
                      self.frameStepTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }

                if let ws = pos.windowStartMS, let we = pos.windowEndMS, let frames = pos.frameTimesMS, !frames.isEmpty {
                    self.framePositionCache.update(windowStartMS: ws, windowEndMS: we, frameTimesMS: frames)
                }

                let resolvedMS: Int64
                if steppingBackFromEOF {
                    if let lastBeforeEOF = pos.frameTimesMS?.last(where: { $0 < currentEndpointMS }) {
                        resolvedMS = lastBeforeEOF
                    } else if pos.atMS < currentEndpointMS {
                        resolvedMS = pos.atMS
                    } else {
                        let fallback = try await api.navigateVideoEditFrame(
                            projectID: projectID,
                            videoID: vid,
                            sourceVersion: sourceVersion,
                            atMS: reqAtMS,
                            direction: -1
                        )
                        guard gen == self.sessionGeneration,
                              self.frameStepTaskToken == token,
                              !Task.isCancelled,
                              self.selectedVideoID == vid,
                              self.selectedCutKind == kind
                        else { return }
                        resolvedMS = fallback.atMS
                    }
                } else if endpoint == .end && direction > 0 && durationMS > 0 && pos.atMS <= currentEndpointMS {
                    // Backend found no frame strictly after the last frame -> step exclusive endMS to durationMS
                    resolvedMS = durationMS
                } else {
                    resolvedMS = pos.atMS
                }

                self.frameActionError = nil
                self.applySteppedEndpointMS(resolvedMS, videoID: vid, kind: kind, endpoint: endpoint, durationMS: durationMS)
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      gen == self.sessionGeneration,
                      self.frameStepTaskToken == token,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }
                self.frameActionError = "逐帧定位失败：\(error.localizedDescription)"
            }
        }
    }

    private func prefetchFrameWindow(
        projectID: Int,
        videoID: Int,
        sourceVersion: String,
        atMS: Int64,
        durationMS: Int64
    ) {
        guard let api else { return }
        let gen = sessionGeneration
        framePrefetchTask?.cancel()
        let reqMS = StudioTimelineModel.clampedFramePositionRequestMS(atMS, durationMS: durationMS)
        framePrefetchTask = Task { [weak self] in
            guard let pos = try? await api.navigateVideoEditFrame(
                projectID: projectID,
                videoID: videoID,
                sourceVersion: sourceVersion,
                atMS: reqMS,
                direction: 0
            ) else { return }
            guard let self,
                  gen == self.sessionGeneration,
                  !Task.isCancelled,
                  self.selectedVideoID == videoID
            else { return }
            if let ws = pos.windowStartMS, let we = pos.windowEndMS, let frames = pos.frameTimesMS, !frames.isEmpty {
                self.framePositionCache.update(windowStartMS: ws, windowEndMS: we, frameTimesMS: frames)
            }
        }
    }

    private func ensureEndpointVisibleInZoomedViewport(_ ms: Int64) {
        guard isFilmstripZoomedIn else { return }
        syncViewportWindowIfNeeded()
        let before = windowViewport.visibleRange
        guard ms < before.startMS || ms > before.endMS else { return }
        windowViewport.pan(toCenterMS: ms)
        if windowViewport.visibleRange != before {
            requestSelectedFilmstrip(immediate: true)
        }
    }

    private func applySteppedEndpointMS(
        _ nextMS: Int64,
        videoID: Int,
        kind: StudioSeriesCutKind,
        endpoint: StudioSeriesCutEndpoint,
        durationMS: Int64
    ) {
        guard let current = effectiveTrimRecipe,
              let item = current.items.first(where: { $0.videoID == videoID })
        else { return }
        let cut = StudioSeriesEditorModel.cut(for: kind, in: item)
        guard VideoEditCutStatus.hasRange(cut.status) else { return }

        var newStart = cut.startMS
        var newEnd = cut.endMS
        switch endpoint {
        case .start:
            guard nextMS >= 0 && nextMS < cut.endMS else { return }
            newStart = nextMS
        case .end:
            let limit = durationMS > 0 ? durationMS : max(cut.endMS, nextMS)
            guard nextMS > cut.startMS && nextMS <= limit else { return }
            newEnd = nextMS
        }
        guard newStart != cut.startMS || newEnd != cut.endMS else { return }

        setManualCut(
            videoID: videoID,
            kind: kind,
            startMS: newStart,
            endMS: newEnd,
            autoAdvanceIfNewlyResolved: false
        )
        ensureEndpointVisibleInZoomedViewport(nextMS)
        requestStill(atMS: nextMS)
    }

    // MARK: - Server Analysis (Start, Resume, Monotonic Status + SSE, Real Cancel, Retryable Poll Errors)

    func startAnalysis(toast: ((String, Bool) -> Void)?) {
        guard canAnalyze, let api, let project = draft.project else { return }
        stopPreview()
        cancelPendingFrameSnap()

        isAnalyzing = true
        isCancellingAnalysis = false
        analysisError = nil
        analysisPollError = nil
        analysisNotice = nil
        analysisProgress = 0
        hasStartedAnalysisInSession = true
        analysisSSEWakeup = false
        analysisSSECompletionHint = false

        analysisTask?.cancel()
        analysisTaskToken += 1
        let token = analysisTaskToken
        let gen = sessionGeneration
        let projectID = project.id

        analysisTask = Task { [weak self] in
            defer {
                if let self, self.analysisTaskToken == token {
                    self.analysisTask = nil
                }
            }
            guard let self else { return }

            // Flush any local edits (or persist converted legacy draft) BEFORE suspending auto-save and starting analyze.
            if let converted = self.legacyConvertedTrim {
                let saved = await self.draft.performSpecialSave(recipeProvider: { [weak self] in
                    var r = self?.draft.recipe ?? EditRecipe()
                    r.trimIntro = converted
                    return r
                })
                guard gen == self.sessionGeneration, self.analysisTaskToken == token, !Task.isCancelled else { return }
                guard saved else {
                    self.isAnalyzing = false
                    self.analysisError = "保存当前更改失败，无法开始识别"
                    toast?("保存当前更改失败，无法开始识别", true)
                    return
                }
                self.legacyConvertedTrim = nil
            } else if self.draft.hasPendingUnsavedWork {
                let saved = await self.draft.flushSavesNow()
                guard gen == self.sessionGeneration, self.analysisTaskToken == token, !Task.isCancelled else { return }
                guard saved else {
                    self.isAnalyzing = false
                    self.analysisError = "请先处理未保存的修改再识别"
                    toast?("请先处理未保存的修改再识别", true)
                    return
                }
            }

            self.draft.suspendAutoSave()

            do {
                let started = try await api.analyzeVideoEditProject(
                    projectID: projectID,
                    expectedRevision: self.draft.serverRevision
                )
                guard gen == self.sessionGeneration, self.analysisTaskToken == token, !Task.isCancelled else { return }
                self.draft.syncServerProject(started, replaceRecipe: false)

                if started.status == VideoEditProjectStatus.analyzing {
                    await self.followAnalysis(projectID: projectID, generation: gen, token: token, toast: toast)
                } else {
                    self.finishAnalysis(with: started, toast: toast)
                }
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration, self.analysisTaskToken == token else { return }
                self.isAnalyzing = false
                self.isCancellingAnalysis = false
                _ = self.draft.resumeAutoSave(scheduleIfDirty: true)
                if let apiErr = error as? APIError, apiErr.isConflict {
                    self.draft.recordExternalFailure(message: "草稿已在别处更新，请重新载入或另存为新草稿", isConflict: true)
                } else {
                    self.analysisError = "启动识别失败：\(error.localizedDescription)"
                    toast?("启动识别失败：\(error.localizedDescription)", true)
                }
            }
        }
    }

    private func attachToRunningAnalysis(project: EditProjectView) {
        guard api != nil else { return }
        stopPreview()
        cancelPendingFrameSnap()
        isAnalyzing = true
        isCancellingAnalysis = false
        analysisError = nil
        analysisPollError = nil
        analysisNotice = nil
        analysisProgress = 0
        analysisSSEWakeup = false
        analysisSSECompletionHint = false
        draft.suspendAutoSave()
        restartFollowAnalysis(projectID: project.id, toast: nil)
    }

    func retryFollowAnalysis() {
        guard isAnalyzing, let projectID = draft.project?.id else { return }
        analysisPollError = nil
        restartFollowAnalysis(projectID: projectID, toast: nil)
    }

    private func restartFollowAnalysis(projectID: Int, toast: ((String, Bool) -> Void)?) {
        guard api != nil else { return }
        analysisTask?.cancel()
        analysisTaskToken += 1
        let token = analysisTaskToken
        let gen = sessionGeneration
        analysisTask = Task { [weak self] in
            defer {
                if let self, self.analysisTaskToken == token {
                    self.analysisTask = nil
                }
            }
            await self?.followAnalysis(projectID: projectID, generation: gen, token: token, toast: toast)
        }
    }

    /// Follows server-side analysis using `GET /video-edit/status` for monotonic progress and `GET /projects/{id}`
    /// once status indicates analysis finished (or SSE hints completion). Never regresses progress to 0 and never
    /// exits `isAnalyzing` on transient network errors — surfaces `analysisPollError` with manual/SSE retry instead.
    private func followAnalysis(
        projectID: Int,
        generation: Int,
        token: Int,
        toast: ((String, Bool) -> Void)?
    ) async {
        guard let api else { return }
        let pollSteps = max(1, analysisFallbackPollIntervalMS / 100)

        while generation == sessionGeneration && analysisTaskToken == token && !Task.isCancelled {
            do {
                if analysisSSECompletionHint {
                    analysisSSECompletionHint = false
                    let latest = try await api.fetchVideoEditProject(id: projectID)
                    guard generation == sessionGeneration, analysisTaskToken == token, !Task.isCancelled else { return }
                    analysisPollError = nil
                    if latest.status != VideoEditProjectStatus.analyzing {
                        finishAnalysis(with: latest, toast: toast)
                        return
                    }
                    draft.syncServerProject(latest, replaceRecipe: false)
                }

                let status = try await api.fetchVideoEditStatus()
                guard generation == sessionGeneration, analysisTaskToken == token, !Task.isCancelled else { return }
                analysisPollError = nil

                if status.analyzingProjectID == projectID {
                    let reported = max(0, min(1, status.analysisProgress))
                    analysisProgress = max(analysisProgress, reported)
                } else {
                    let latest = try await api.fetchVideoEditProject(id: projectID)
                    guard generation == sessionGeneration, analysisTaskToken == token, !Task.isCancelled else { return }
                    if latest.status != VideoEditProjectStatus.analyzing {
                        finishAnalysis(with: latest, toast: toast)
                        return
                    }
                    draft.syncServerProject(latest, replaceRecipe: false)
                }
            } catch is CancellationError {
                return
            } catch {
                guard generation == sessionGeneration, analysisTaskToken == token else { return }
                // Stay in analyzing mode & keep auto-save suspended; user can retry or SSE reconnect recovers.
                analysisPollError = "读取识别进度失败：\(error.localizedDescription)"
                return
            }

            analysisSSEWakeup = false
            for _ in 0..<pollSteps {
                if analysisSSEWakeup || Task.isCancelled || generation != sessionGeneration || analysisTaskToken != token {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func finishAnalysis(with latest: EditProjectView, toast: ((String, Bool) -> Void)?) {
        isAnalyzing = false
        isCancellingAnalysis = false
        analysisPollError = nil
        analysisSSECompletionHint = false

        let analysisStatus = latest.analysis?.status ?? ""
        if analysisStatus == "cancelled" {
            draft.syncServerProject(latest, replaceRecipe: false)
            analysisError = nil
            analysisNotice = "识别已取消，你可以重新识别或手动处理"
            _ = draft.resumeAutoSave(scheduleIfDirty: true)
            toast?("已取消识别", false)
            return
        }
        if analysisStatus == "failed" {
            draft.syncServerProject(latest, replaceRecipe: false)
            let msg = latest.analysis?.error.isEmpty == false
                ? latest.analysis!.error
                : "识别失败，你可以重新识别或手动处理"
            analysisError = msg
            _ = draft.resumeAutoSave(scheduleIfDirty: true)
            toast?("识别失败：\(msg)", true)
            return
        }

        // Completed: merge results while guaranteeing manual & skipped cuts are never overwritten.
        analysisProgress = 1.0
        let localBefore = effectiveTrimRecipe ?? latest.recipe.trimIntro
        draft.syncServerProject(latest, replaceRecipe: true)
        legacyConvertedTrim = nil
        if let localBefore {
            let merged = StudioSeriesEditorModel.mergeServerAnalysis(into: localBefore, serverProject: latest)
            draft.recipe.trimIntro = merged
        }

        pinnedGroupByVideoID.removeAll()
        undoStack.clear()
        analysisError = nil
        analysisNotice = nil
        _ = draft.resumeAutoSave(scheduleIfDirty: true)

        ensureValidSelection(preferUnresolved: true)
        resetWindowViewportToFull()
        clearAndReloadSelectedMedia()
    }

    /// Explicitly cancels server-side analysis (only triggered by clicking the Cancel button).
    /// Surfaces cancel request errors and never leaves `isAnalyzing` until the server actually exits `analyzing`.
    func cancelAnalysis(toast: ((String, Bool) -> Void)?) {
        guard isAnalyzing, !isCancellingAnalysis, let api, let projectID = draft.project?.id else { return }
        isCancellingAnalysis = true
        analysisError = nil
        let gen = sessionGeneration

        cancelTask?.cancel()
        cancelTaskToken += 1
        let token = cancelTaskToken

        cancelTask = Task { [weak self] in
            defer {
                if let self, self.cancelTaskToken == token {
                    self.cancelTask = nil
                }
            }
            do {
                try await api.cancelVideoEdit(projectID: projectID)
                guard let self, gen == self.sessionGeneration, self.cancelTaskToken == token, !Task.isCancelled else { return }
                self.analysisPollError = nil
                self.analysisSSEWakeup = true
                if self.analysisTask == nil {
                    self.restartFollowAnalysis(projectID: projectID, toast: toast)
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, gen == self.sessionGeneration, self.cancelTaskToken == token else { return }
                self.isCancellingAnalysis = false
                let msg = "取消识别失败：\(error.localizedDescription)"
                self.analysisError = msg
                toast?(msg, true)
                if self.analysisTask == nil {
                    self.restartFollowAnalysis(projectID: projectID, toast: nil)
                }
            }
        }
    }

    func handleVideoEditSSE(_ event: VideoEditStateEvent) {
        guard let projectID = draft.project?.id, event.projectID == projectID else { return }
        guard isAnalyzing else { return }
        if event.status == VideoEditProjectStatus.analyzing && event.progress >= 0 {
            analysisProgress = max(analysisProgress, max(0, min(1, event.progress)))
        }
        if event.status != VideoEditProjectStatus.analyzing {
            analysisSSECompletionHint = true
            analysisSSEWakeup = true
        }
        if analysisPollError != nil || analysisTask == nil {
            analysisPollError = nil
            restartFollowAnalysis(projectID: projectID, toast: nil)
        }
    }

    func handleSSEReconnected() {
        guard isAnalyzing, let projectID = draft.project?.id else { return }
        analysisSSEWakeup = true
        if analysisPollError != nil || analysisTask == nil {
            analysisPollError = nil
            restartFollowAnalysis(projectID: projectID, toast: nil)
        }
    }

    // MARK: - Lazy Filmstrip & Still Loading (Current Selected Episode Only)

    func retrySelectedMedia() {
        clearAndReloadSelectedMedia()
    }

    private func clearAndReloadSelectedMedia() {
        filmstripTask?.cancel()
        filmstripTask = nil
        filmstripTaskToken += 1
        stillTask?.cancel()
        stillTask = nil
        stillTaskToken += 1
        frameStepTask?.cancel()
        frameStepTask = nil
        frameStepTaskToken += 1
        frameSnapTask?.cancel()
        frameSnapTask = nil
        frameSnapTaskToken += 1
        framePrefetchTask?.cancel()
        framePrefetchTask = nil

        filmstrip = nil
        isLoadingFilmstrip = false
        filmstripError = nil
        stillImage = nil
        stillMS = nil
        isLoadingStill = false
        stillError = nil

        loadSelectedMediaIfReady()
    }

    private func loadSelectedMediaIfReady() {
        guard let row = selectedRow else { return }
        guard row.source?.isAvailable != false else {
            filmstripError = row.sourceErrorText
            stillError = row.sourceErrorText
            return
        }
        guard row.durationMS > 0 else { return }

        syncViewportWindowIfNeeded()
        requestSelectedFilmstrip(immediate: true)

        let kind = selectedCutKind
        let cut = row.cut(for: kind)
        let vis = visibleFilmstripRange
        let targetStillMS: Int64
        if VideoEditCutStatus.hasRange(cut.status) {
            targetStillMS = (selectedEndpoint == .start) ? cut.startMS : cut.endMS
        } else {
            targetStillMS = vis.startMS + vis.durationMS / 4
        }
        requestStill(atMS: targetStillMS)
    }

    private func requestSelectedFilmstrip(immediate: Bool) {
        guard let row = selectedRow, row.source?.isAvailable != false, row.durationMS > 0 else { return }
        let range = visibleFilmstripRange
        guard range.durationMS > 0 else { return }
        let aspect: Double = {
            if let src = row.source, src.displayWidth > 0 && src.displayHeight > 0 {
                return Double(src.displayWidth) / Double(src.displayHeight)
            }
            return 16.0 / 9.0
        }()
        let tileCount = StudioTimelineModel.filmstripTileCount(
            visibleSpanMS: range.durationMS,
            fps: selectedFrameRate,
            trackWidthPt: 364.0,
            displayAspectRatio: aspect
        )
        requestFilmstrip(
            videoID: row.videoID,
            kind: selectedCutKind,
            window: range,
            count: tileCount,
            immediate: immediate
        )
    }

    private func requestFilmstrip(
        videoID: Int,
        kind: StudioSeriesCutKind,
        window: StudioTimeRange,
        count: Int,
        immediate: Bool
    ) {
        guard let api, window.durationMS > 0 else { return }
        filmstripTask?.cancel()
        filmstripTaskToken += 1
        let token = filmstripTaskToken
        let gen = sessionGeneration
        isLoadingFilmstrip = true
        filmstripError = nil

        filmstripTask = Task { [weak self] in
            defer {
                if let self, gen == self.sessionGeneration, self.filmstripTaskToken == token {
                    self.filmstripTask = nil
                    self.isLoadingFilmstrip = false
                }
            }
            if !immediate {
                try? await Task.sleep(for: .milliseconds(120))
            }
            guard let self,
                  gen == self.sessionGeneration,
                  self.filmstripTaskToken == token,
                  !Task.isCancelled
            else { return }
            do {
                let resp = try await api.fetchVideoEditFilmstrip(
                    videoID: videoID,
                    startMS: window.startMS,
                    endMS: window.endMS,
                    count: count,
                    width: 160
                )
                guard gen == self.sessionGeneration,
                      self.filmstripTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == videoID,
                      self.selectedCutKind == kind
                else { return }
                let img = Data(base64Encoded: resp.imageBase64).flatMap { NSImage(data: $0) }
                self.filmstrip = StudioSeriesFilmstripState(
                    videoID: videoID,
                    kind: kind,
                    window: window,
                    tileWidth: resp.tileWidth,
                    tileHeight: resp.tileHeight,
                    exact: resp.exact,
                    frames: resp.frames,
                    image: img
                )
                self.filmstripError = (img == nil) ? "无法解码胶片图像" : nil
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration,
                      self.filmstripTaskToken == token,
                      self.selectedVideoID == videoID,
                      self.selectedCutKind == kind
                else { return }
                self.filmstripError = error.localizedDescription
            }
        }
    }

    func requestStill(atMS rawMS: Int64) {
        guard let api, let row = selectedRow else { return }
        guard row.source?.isAvailable != false, row.durationMS > 0 else { return }

        let vid = row.videoID
        let kind = selectedCutKind
        let targetMS = max(0, min(row.durationMS, rawMS))
        if stillMS == targetMS && stillImage != nil {
            return
        }

        stillTask?.cancel()
        stillTaskToken += 1
        let token = stillTaskToken
        let gen = sessionGeneration
        isLoadingStill = true
        stillError = nil

        stillTask = Task { [weak self] in
            defer {
                if let self, gen == self.sessionGeneration, self.stillTaskToken == token {
                    self.stillTask = nil
                    self.isLoadingStill = false
                }
            }
            do {
                let still = try await api.fetchVideoEditStill(videoID: vid, atMS: targetMS, width: 640)
                guard let self,
                      gen == self.sessionGeneration,
                      self.stillTaskToken == token,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }
                self.stillImage = still.image
                self.stillMS = targetMS
                self.stillError = nil
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      gen == self.sessionGeneration,
                      self.stillTaskToken == token,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else { return }
                self.stillError = error.localizedDescription
            }
        }
    }

    // MARK: - Cut Seam Preview Playback ("试播切口": 2s before + 2s after via libmpv EDL)

    func toggleCutPreview() {
        if isPreviewPlaying || isLoadingPreview {
            stopPreview()
        } else {
            playCutPreview()
        }
    }

    func playCutPreview() {
        guard !isAnalyzing, let api, let row = selectedRow else { return }
        guard row.source?.isAvailable != false else { return }
        let cut = row.cut(for: selectedCutKind)
        guard VideoEditCutStatus.hasRange(cut.status), cut.endMS > cut.startMS else { return }

        stopPreview()
        previewGeneration += 1
        let gen = previewGeneration
        let vid = row.videoID
        let kind = selectedCutKind
        let cutStartMS = cut.startMS
        let cutEndMS = cut.endMS
        let durMS = row.durationMS
        let currentProfile = profile

        isLoadingPreview = true
        previewError = nil

        previewTask = Task { [weak self] in
            defer {
                if let self, gen == self.previewGeneration {
                    self.previewTask = nil
                    self.isLoadingPreview = false
                }
            }
            do {
                let resolved = try await resolvePlayableMediaTarget(videoID: vid, api: api, profile: currentProfile)
                guard let self,
                      gen == self.previewGeneration,
                      !Task.isCancelled,
                      self.selectedVideoID == vid,
                      self.selectedCutKind == kind
                else {
                    resolved.relay?.stop()
                    return
                }

                let segments = StudioSeriesEditorModel.cutPreviewSegments(
                    target: resolved.target,
                    cutStartMS: cutStartMS,
                    cutEndMS: cutEndMS,
                    durationMS: durMS
                )
                guard !segments.isEmpty else {
                    resolved.relay?.stop()
                    self.previewError = "该切口前后没有可试播的片段"
                    return
                }

                self.previewMediaRelay = resolved.relay

                let fallbackSeg = segments.last ?? segments[0]
                let fallbackURL: URL? = resolved.localPath.map { URL(fileURLWithPath: $0) } ?? URL(string: resolved.target)
                self.pendingAVKitFallback = fallbackURL.map { ($0, fallbackSeg.startSeconds, fallbackSeg.durationSeconds) }

                if self.previewLibraryPath != nil,
                   !self.mpvDisabledDueToFailure,
                   let edlURL = StudioMPVEDLBuilder.buildURL(segments: segments.map {
                       StudioMPVEDLSegment(
                           target: $0.target,
                           startMS: Int64(($0.startSeconds * 1000.0).rounded()),
                           durationMS: Int64(($0.durationSeconds * 1000.0).rounded())
                       )
                   }) {
                    self.previewUseAVKitFallback = false
                    self.isPreviewPlaying = true
                    self.previewMPVHandle.onLoadError = { [weak self] message in
                        guard let self, gen == self.previewGeneration else { return }
                        self.fallbackPreviewToAVKit(reason: message)
                    }
                    self.previewMPVHandle.load(target: edlURL, start: 0, startPaused: false)
                    let totalDurationSec = segments.reduce(0.0) { $0 + $1.durationSeconds }
                    self.startMPVPreviewMonitor(generation: gen, expectedDurationSec: totalDurationSec)
                } else if let fb = self.pendingAVKitFallback {
                    await self.startAVKitPlayback(
                        url: fb.url,
                        startSeconds: fb.startSeconds,
                        durationSeconds: fb.durationSeconds,
                        generation: gen
                    )
                } else {
                    self.previewError = "无法解析试播地址"
                    self.stopPreview()
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, gen == self.previewGeneration else { return }
                self.previewError = error.localizedDescription
            }
        }
    }

    func fallbackPreviewToAVKit(reason: String) {
        guard isPreviewPlaying, !previewUseAVKitFallback else { return }
        mpvDisabledDueToFailure = true
        previewPollTask?.cancel()
        previewPollTask = nil
        previewMPVHandle.shutdown()

        guard let fb = pendingAVKitFallback else {
            stopPreview()
            previewError = reason.isEmpty ? "播放器初始化失败" : reason
            return
        }

        let gen = previewGeneration
        previewError = nil
        previewUseAVKitFallback = true
        let player = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: fb.url)))
        previewAVPlayer = player

        previewTask?.cancel()
        previewTask = Task { [weak self] in
            defer {
                if let self, gen == self.previewGeneration {
                    self.previewTask = nil
                }
            }
            let startCM = CMTime(seconds: fb.startSeconds, preferredTimescale: 1000)
            _ = await player.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
            guard let self, gen == self.previewGeneration, !Task.isCancelled else {
                player.pause()
                return
            }
            player.play()
            self.startAVKitPreviewMonitor(generation: gen, stopAfterSeconds: fb.durationSeconds)
        }
    }

    private func startAVKitPlayback(
        url: URL,
        startSeconds: Double,
        durationSeconds: Double,
        generation: Int
    ) async {
        let player = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))
        let startCM = CMTime(seconds: startSeconds, preferredTimescale: 1000)
        _ = await player.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
        guard generation == previewGeneration, !Task.isCancelled else {
            player.pause()
            return
        }
        previewUseAVKitFallback = true
        previewAVPlayer = player
        isPreviewPlaying = true
        previewError = nil
        player.play()
        startAVKitPreviewMonitor(generation: generation, stopAfterSeconds: durationSeconds)
    }

    func stopPreview() {
        previewGeneration += 1
        previewTask?.cancel()
        previewTask = nil
        previewPollTask?.cancel()
        previewPollTask = nil
        isLoadingPreview = false
        isPreviewPlaying = false
        previewMPVHandle.shutdown()
        previewAVPlayer?.pause()
        previewAVPlayer = nil
        previewMediaRelay?.stop()
        previewMediaRelay = nil
        pendingAVKitFallback = nil
    }

    private func startMPVPreviewMonitor(generation: Int, expectedDurationSec: Double) {
        previewPollTask?.cancel()
        let deadline = Date().addingTimeInterval(max(3.0, expectedDurationSec + 3.0))
        previewPollTask = Task { [weak self] in
            var hasSeenPlayback = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, generation == self.previewGeneration, !Task.isCancelled else { return }
                if let snap = self.previewMPVHandle.snapshot() {
                    if !snap.errorMessage.isEmpty {
                        self.previewError = snap.errorMessage
                        self.stopPreview()
                        return
                    }
                    if snap.position > 0.05 || !snap.paused {
                        hasSeenPlayback = true
                    }
                    if hasSeenPlayback && (snap.eofReached || (snap.paused && snap.position >= expectedDurationSec - 0.15)) {
                        self.stopPreview()
                        return
                    }
                }
                if Date() >= deadline {
                    self.stopPreview()
                    return
                }
            }
        }
    }

    private func startAVKitPreviewMonitor(generation: Int, stopAfterSeconds: Double) {
        previewPollTask?.cancel()
        previewPollTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int((max(0.5, stopAfterSeconds) * 1000).rounded())))
            guard let self, generation == self.previewGeneration, !Task.isCancelled else { return }
            self.stopPreview()
        }
    }
}
