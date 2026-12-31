import AppKit
import AVFoundation
import Foundation
import Observation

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
    private(set) var analysisNotice: String?

    // Active episode lazy media state (only fetched for the currently selected episode)
    private(set) var filmstrip: StudioSeriesFilmstripState?
    private(set) var isLoadingFilmstrip: Bool = false
    private(set) var filmstripError: String?

    private(set) var stillImage: NSImage?
    private(set) var stillMS: Int64?
    private(set) var isLoadingStill: Bool = false
    private(set) var stillError: String?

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

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var profile: ServerProfile = .localDefault
    @ObservationIgnored private var activeRequest: StudioEditorRequest?
    @ObservationIgnored private var sessionGeneration: Int = 0
    @ObservationIgnored private var hasInitializedAfterOpen: Bool = false
    @ObservationIgnored private var hasStartedAnalysisInSession: Bool = false

    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var analysisTaskToken: Int = 0
    @ObservationIgnored private var analysisSSEWakeup: Bool = false

    @ObservationIgnored private var filmstripTask: Task<Void, Never>?
    @ObservationIgnored private var filmstripTaskToken: Int = 0

    @ObservationIgnored private var stillTask: Task<Void, Never>?
    @ObservationIgnored private var stillTaskToken: Int = 0

    @ObservationIgnored private var framePositionCache = StudioFramePositionCache.empty
    @ObservationIgnored private var frameStepTask: Task<Void, Never>?
    @ObservationIgnored private var frameStepTaskToken: Int = 0
    @ObservationIgnored private var framePrefetchTask: Task<Void, Never>?

    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var previewPollTask: Task<Void, Never>?
    @ObservationIgnored private var previewMediaRelay: LocalMediaRelay?
    @ObservationIgnored private var previewGeneration: Int = 0

    @ObservationIgnored var analysisFallbackPollIntervalMS: Int = 1_500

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
        analysisNotice = nil
        filmstrip = nil
        isLoadingFilmstrip = false
        filmstripError = nil
        stillImage = nil
        stillMS = nil
        isLoadingStill = false
        stillError = nil
        dragPreviewRange = nil
        showExportSheet = false
        framePositionCache.clear()
    }

    /// Cancels all local tasks and stops preview playback WITHOUT cancelling server-side analysis.
    private func stopLocalTransientWorkWithoutCancellingServer() {
        stopPreview()
        analysisTask?.cancel()
        analysisTask = nil
        analysisTaskToken += 1
        filmstripTask?.cancel()
        filmstripTask = nil
        filmstripTaskToken += 1
        stillTask?.cancel()
        stillTask = nil
        stillTaskToken += 1
        frameStepTask?.cancel()
        frameStepTask = nil
        frameStepTaskToken += 1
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
        if filmstrip == nil && !isLoadingFilmstrip {
            loadSelectedMediaIfReady()
        }
    }

    // MARK: - Selection & Navigation

    func selectEpisode(_ videoID: Int, userInitiated: Bool = true) {
        guard items.contains(where: { $0.videoID == videoID }) else { return }
        let changedEpisode = (selectedVideoID != videoID)
        stopPreview()
        dragPreviewRange = nil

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
        clearAndReloadSelectedMedia()
    }

    func selectCutKind(_ kind: StudioSeriesCutKind) {
        guard isTargetEnabled(kind) else { return }
        guard selectedCutKind != kind else { return }
        stopPreview()
        dragPreviewRange = nil
        selectedCutKind = kind
        selectedEndpoint = kind.defaultEndpoint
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
        dragPreviewRange = nil
        pinnedGroupByVideoID.removeAll()

        commitTrimMutation(previous: current, next: updated)

        let active = StudioSeriesEditorModel.enabledTargets(in: updated)
        if !active.contains(selectedCutKind), let fallback = active.first {
            selectedCutKind = fallback
            selectedEndpoint = fallback.defaultEndpoint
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
        dragPreviewRange = nil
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
            clearAndReloadSelectedMedia()
        }
    }

    func undo() {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        guard let previous = undoStack.undo(current: current) else { return }
        stopPreview()
        dragPreviewRange = nil
        applyRestoredTrim(previous)
    }

    func redo() {
        guard !isAnalyzing, let current = effectiveTrimRecipe else { return }
        guard let next = undoStack.redo(current: current) else { return }
        stopPreview()
        dragPreviewRange = nil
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
        draft.updateRecipe { recipe in
            recipe.trimIntro = restored
        }
        ensureValidSelection(preferUnresolved: false)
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

    // MARK: - Filmstrip Drag & Exact Frame Stepping

    func updateDragPreview(_ range: StudioTimeRange?, throttleStillMS: Int64? = nil) {
        dragPreviewRange = range
        if let throttleStillMS {
            requestStill(atMS: throttleStillMS)
        }
    }

    func commitFilmstripDrag(startNormalizedX: Double, endNormalizedX: Double) {
        guard !isAnalyzing, let row = selectedRow else {
            dragPreviewRange = nil
            return
        }
        let window = selectedWindow
        guard let range = StudioSeriesEditorModel.dragSelectionToTimeRange(
            startNormalizedX: startNormalizedX,
            endNormalizedX: endNormalizedX,
            in: window,
            durationMS: row.durationMS
        ) else {
            dragPreviewRange = nil
            return
        }
        setManualCut(
            videoID: row.videoID,
            kind: selectedCutKind,
            startMS: range.startMS,
            endMS: range.endMS,
            autoAdvanceIfNewlyResolved: true
        )
    }

    func commitEndpointDrag(endpoint: StudioSeriesCutEndpoint, normalizedX: Double) {
        guard !isAnalyzing, let row = selectedRow else {
            dragPreviewRange = nil
            return
        }
        let cut = row.cut(for: selectedCutKind)
        guard VideoEditCutStatus.hasRange(cut.status) else {
            dragPreviewRange = nil
            return
        }
        let window = selectedWindow
        let rawMS = StudioSeriesEditorModel.timeMS(forNormalizedX: normalizedX, in: window)
        var newStart = cut.startMS
        var newEnd = cut.endMS
        let minGapMS: Int64 = 100
        switch endpoint {
        case .start:
            newStart = max(0, min(cut.endMS - minGapMS, rawMS))
        case .end:
            let maxEnd = row.durationMS > 0 ? row.durationMS : window.endMS
            newEnd = min(maxEnd, max(cut.startMS + minGapMS, rawMS))
        }
        selectedEndpoint = endpoint
        setManualCut(
            videoID: row.videoID,
            kind: selectedCutKind,
            startMS: newStart,
            endMS: newEnd,
            autoAdvanceIfNewlyResolved: false
        )
    }

    /// Steps the currently selected cut endpoint by one real video frame using `/frame-position` (never FPS math).
    func stepSelectedEndpoint(direction: Int) {
        guard direction != 0, !isAnalyzing else { return }
        guard let row = selectedRow else { return }
        let cut = row.cut(for: selectedCutKind)
        guard VideoEditCutStatus.hasRange(cut.status) else { return }
        guard let api, let projectID = draft.project?.id else { return }
        guard row.source?.isAvailable != false else { return }

        stopPreview()
        let vid = row.videoID
        let kind = selectedCutKind
        let endpoint = selectedEndpoint
        let currentEndpointMS = (endpoint == .start) ? cut.startMS : cut.endMS
        let durationMS = row.durationMS
        let sourceVersion = row.source?.sourceVersion ?? ""

        if let cachedNext = framePositionCache.stepFrame(from: currentEndpointMS, steps: direction) {
            applySteppedEndpointMS(cachedNext, videoID: vid, kind: kind, endpoint: endpoint, durationMS: durationMS)
            if framePositionCache.needsPrefetch(atMS: cachedNext, direction: direction, durationMS: durationMS) {
                prefetchFrameWindow(projectID: projectID, videoID: vid, sourceVersion: sourceVersion, atMS: cachedNext, durationMS: durationMS)
            }
            return
        }

        frameStepTask?.cancel()
        frameStepTaskToken += 1
        let token = frameStepTaskToken
        let gen = sessionGeneration
        let reqAtMS = StudioTimelineModel.clampedFramePositionRequestMS(currentEndpointMS, durationMS: durationMS)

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
                    direction: direction > 0 ? 1 : -1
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
                self.applySteppedEndpointMS(pos.atMS, videoID: vid, kind: kind, endpoint: endpoint, durationMS: durationMS)
            } catch is CancellationError {
                return
            } catch {
                // Keep current endpoint intact on transient frame-position failure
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
        requestStill(atMS: nextMS)
    }

    // MARK: - Server Analysis (Start, Resume, SSE + Low-Freq Polling, Explicit Cancel)

    func startAnalysis(toast: ((String, Bool) -> Void)?) {
        guard canAnalyze, let api, let project = draft.project else { return }
        stopPreview()

        isAnalyzing = true
        isCancellingAnalysis = false
        analysisError = nil
        analysisNotice = nil
        analysisProgress = 0
        hasStartedAnalysisInSession = true
        analysisSSEWakeup = false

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
                self.analysisProgress = max(0, min(1, started.progress))

                if started.status == VideoEditProjectStatus.analyzing {
                    await self.monitorAnalysisLoop(projectID: projectID, generation: gen, token: token, toast: toast)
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
        guard let api else { return }
        stopPreview()
        isAnalyzing = true
        isCancellingAnalysis = false
        analysisError = nil
        analysisNotice = nil
        analysisProgress = max(0, min(1, project.progress))
        analysisSSEWakeup = false
        draft.suspendAutoSave()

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
            guard let self, api === self.api else { return }
            await self.monitorAnalysisLoop(projectID: projectID, generation: gen, token: token, toast: nil)
        }
    }

    private func monitorAnalysisLoop(
        projectID: Int,
        generation: Int,
        token: Int,
        toast: ((String, Bool) -> Void)?
    ) async {
        guard let api else { return }
        var consecutiveErrors = 0
        let pollSteps = max(1, analysisFallbackPollIntervalMS / 100)

        while generation == sessionGeneration && analysisTaskToken == token && !Task.isCancelled {
            analysisSSEWakeup = false
            for _ in 0..<pollSteps {
                if analysisSSEWakeup || Task.isCancelled || generation != sessionGeneration || analysisTaskToken != token {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard generation == sessionGeneration, analysisTaskToken == token, !Task.isCancelled else { return }

            do {
                let latest = try await api.fetchVideoEditProject(id: projectID)
                guard generation == sessionGeneration, analysisTaskToken == token, !Task.isCancelled else { return }
                consecutiveErrors = 0
                analysisProgress = max(0, min(1, latest.progress))

                if latest.status == VideoEditProjectStatus.analyzing {
                    draft.syncServerProject(latest, replaceRecipe: false)
                    continue
                }
                finishAnalysis(with: latest, toast: toast)
                return
            } catch is CancellationError {
                return
            } catch {
                guard generation == sessionGeneration, analysisTaskToken == token else { return }
                consecutiveErrors += 1
                if consecutiveErrors >= 6 {
                    isAnalyzing = false
                    isCancellingAnalysis = false
                    _ = draft.resumeAutoSave(scheduleIfDirty: true)
                    analysisError = "读取识别进度失败：\(error.localizedDescription)"
                    toast?("读取识别进度失败", true)
                    return
                }
            }
        }
    }

    private func finishAnalysis(with latest: EditProjectView, toast: ((String, Bool) -> Void)?) {
        isAnalyzing = false
        isCancellingAnalysis = false
        analysisProgress = 1.0

        let analysisStatus = latest.analysis?.status ?? ""
        if analysisStatus == "cancelled" {
            draft.syncServerProject(latest, replaceRecipe: false)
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
        clearAndReloadSelectedMedia()
    }

    /// Explicitly cancels server-side analysis (only triggered by clicking the Cancel button).
    func cancelAnalysis(toast: ((String, Bool) -> Void)?) {
        guard isAnalyzing, !isCancellingAnalysis, let api, let projectID = draft.project?.id else { return }
        isCancellingAnalysis = true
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
            try? await api.cancelVideoEdit(projectID: projectID)
            guard let self else { return }
            for _ in 0..<25 {
                guard gen == self.sessionGeneration, self.analysisTaskToken == token, !Task.isCancelled else { return }
                if let latest = try? await api.fetchVideoEditProject(id: projectID) {
                    guard gen == self.sessionGeneration, self.analysisTaskToken == token, !Task.isCancelled else { return }
                    if latest.status != VideoEditProjectStatus.analyzing {
                        self.draft.syncServerProject(latest, replaceRecipe: false)
                        self.isAnalyzing = false
                        self.isCancellingAnalysis = false
                        self.analysisNotice = "识别已取消，你可以重新识别或手动处理"
                        _ = self.draft.resumeAutoSave(scheduleIfDirty: true)
                        toast?("已取消识别", false)
                        return
                    }
                }
                self.analysisSSEWakeup = false
                for _ in 0..<4 {
                    if self.analysisSSEWakeup || Task.isCancelled { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            guard gen == self.sessionGeneration, self.analysisTaskToken == token else { return }
            self.isAnalyzing = false
            self.isCancellingAnalysis = false
            self.analysisNotice = "已请求取消识别"
            _ = self.draft.resumeAutoSave(scheduleIfDirty: true)
        }
    }

    func handleVideoEditSSE(_ event: VideoEditStateEvent) {
        guard let projectID = draft.project?.id, event.projectID == projectID else { return }
        guard isAnalyzing else { return }
        if event.progress >= 0 {
            analysisProgress = max(0, min(1, event.progress))
        }
        if event.status != VideoEditProjectStatus.analyzing || event.progress >= 1.0 {
            analysisSSEWakeup = true
        }
    }

    func handleSSEReconnected() {
        if isAnalyzing {
            analysisSSEWakeup = true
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

        let kind = selectedCutKind
        let window = StudioSeriesEditorModel.windowRange(
            for: kind,
            durationMS: row.durationMS,
            existingCut: row.cut(for: kind)
        )
        requestFilmstrip(videoID: row.videoID, kind: kind, window: window)

        let cut = row.cut(for: kind)
        let targetStillMS: Int64
        if VideoEditCutStatus.hasRange(cut.status) {
            targetStillMS = (selectedEndpoint == .start) ? cut.startMS : cut.endMS
        } else {
            targetStillMS = window.startMS + window.durationMS / 4
        }
        requestStill(atMS: targetStillMS)
    }

    private func requestFilmstrip(videoID: Int, kind: StudioSeriesCutKind, window: StudioTimeRange) {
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
            do {
                let resp = try await api.fetchVideoEditFilmstrip(
                    videoID: videoID,
                    startMS: window.startMS,
                    endMS: window.endMS,
                    count: 14,
                    width: 160
                )
                guard let self,
                      gen == self.sessionGeneration,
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
                guard let self,
                      gen == self.sessionGeneration,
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

                if self.previewLibraryPath != nil,
                   let edlURL = StudioSeriesEditorModel.buildEDLURL(segments: segments) {
                    self.previewUseAVKitFallback = false
                    self.isPreviewPlaying = true
                    self.previewMPVHandle.onLoadError = { [weak self] message in
                        guard let self, gen == self.previewGeneration else { return }
                        self.previewError = message
                        self.stopPreview()
                    }
                    self.previewMPVHandle.load(target: edlURL, start: 0, startPaused: false)
                    let totalDurationSec = segments.reduce(0.0) { $0 + $1.durationSeconds }
                    self.startMPVPreviewMonitor(generation: gen, expectedDurationSec: totalDurationSec)
                } else {
                    // AVKit fallback: single segment (post-cut segment if present, else pre-cut)
                    let fallbackSeg = segments.last ?? segments[0]
                    let url: URL?
                    if let local = resolved.localPath {
                        url = URL(fileURLWithPath: local)
                    } else {
                        url = URL(string: resolved.target)
                    }
                    guard let url else {
                        self.previewError = "无法解析试播地址"
                        self.stopPreview()
                        return
                    }
                    let player = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))
                    let startCM = CMTime(seconds: fallbackSeg.startSeconds, preferredTimescale: 1000)
                    _ = await player.seek(to: startCM, toleranceBefore: .zero, toleranceAfter: .zero)
                    guard gen == self.previewGeneration, !Task.isCancelled else {
                        player.pause()
                        return
                    }
                    self.previewUseAVKitFallback = true
                    self.previewAVPlayer = player
                    self.isPreviewPlaying = true
                    player.play()
                    self.startAVKitPreviewMonitor(generation: gen, stopAfterSeconds: fallbackSeg.durationSeconds)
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
        stopPreview()
        previewError = reason.isEmpty ? "播放器初始化失败" : reason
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
