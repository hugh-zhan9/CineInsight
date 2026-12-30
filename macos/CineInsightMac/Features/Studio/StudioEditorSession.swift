import AppKit
import Foundation
import Observation

struct StudioSelectedCutEdge: Equatable {
    var cutIndex: Int
    var isEnd: Bool
}

struct StudioFilmstripState: Equatable {
    var startMS: Int64
    var endMS: Int64
    var tileWidth: Int
    var tileHeight: Int
    var exact: Bool
    var frames: [VideoEditFilmstripFrame]
    var image: NSImage?

    static func == (lhs: StudioFilmstripState, rhs: StudioFilmstripState) -> Bool {
        lhs.startMS == rhs.startMS &&
        lhs.endMS == rhs.endMS &&
        lhs.tileWidth == rhs.tileWidth &&
        lhs.tileHeight == rhs.tileHeight &&
        lhs.exact == rhs.exact &&
        lhs.frames == rhs.frames &&
        (lhs.image != nil) == (rhs.image != nil)
    }
}

enum StudioSaveState: Equatable {
    case idle
    case saving
    case saved
    case failed(message: String, isConflict: Bool)
}

struct StudioSourceChangedNotice: Equatable {
    let oldSourceVersion: String
    let newSource: EditPreflightSource
}

struct StudioPendingCloseFailure: Equatable {
    let message: String
    let isConflict: Bool
}

@MainActor
@Observable
final class StudioEditorSession {
    let player = StudioPlayerController()

    private(set) var isOpening: Bool = true
    private(set) var openError: String?
    private(set) var isClosing: Bool = false

    private(set) var project: EditProjectView?
    private(set) var source: EditPreflightSource?
    private(set) var created: Bool = false
    private(set) var serverRevision: UInt64 = 0
    private(set) var hasUserEdited: Bool = false
    private(set) var hasUnsavedChanges: Bool = false

    var model = StudioTimelineModel(durationMS: 1000, displayWidth: 1920, displayHeight: 1080)
    var currentMS: Int64 = 0

    // Preview & interactive selection state
    var brightenDark: Bool = false
    var previewResultOnly: Bool = false
    var selectedCropHandle: StudioCropHandle? = nil
    var isDraggingCrop: Bool = false
    var selectedCutIndex: Int? = nil
    var selectedCutEdge: StudioSelectedCutEdge? = nil
    var pendingTimelineSelection: StudioTimeRange? = nil

    // Still frames (original display resolution via /still), filmstrip & cut-pair frames
    private(set) var pausedStillImage: NSImage?
    private(set) var pausedStillPixelSize: CGSize = .zero
    private(set) var pausedStillMS: Int64 = -1
    private(set) var filmstrip: StudioFilmstripState?
    private(set) var frameCatalog: StudioExactFrameCatalog = .empty
    private(set) var cutEdgeBeforeImage: NSImage?
    private(set) var cutEdgeAfterImage: NSImage?
    private(set) var isLoadingCutPair: Bool = false

    // Cut suggestions
    private(set) var rawSuggestions: [VideoEditCutSuggestion] = []
    private(set) var dismissedSuggestionKinds: Set<String> = []

    // Black-bar detection
    private(set) var isDetectingCrop: Bool = false

    // Save pipeline, conflict/close guard & source-changed guard
    private(set) var saveState: StudioSaveState = .idle
    private(set) var sourceChangedNotice: StudioSourceChangedNotice?
    private(set) var pendingCloseFailure: StudioPendingCloseFailure?
    var showExportSheet: Bool = false

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var activeProfile: ServerProfile = .localDefault
    @ObservationIgnored private var activeRequest: StudioEditorRequest?
    @ObservationIgnored private var sessionGeneration: Int = 0
    @ObservationIgnored private var workingRecipe: EditRecipe = EditRecipe()
    @ObservationIgnored private var workingMode: String = VideoEditMode.precise
    @ObservationIgnored private var workingTitle: String = ""
    @ObservationIgnored private var timelineTrackWidthPt: Double = 800

    // Registered task handles (registered before starting; cancelled on switch / close)
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var playerLoadTask: Task<Void, Never>?
    @ObservationIgnored private var saveDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var saveInFlightTask: Task<Void, Never>?
    @ObservationIgnored private var hasQueuedSaveAfterInFlight: Bool = false
    @ObservationIgnored private var filmstripTask: Task<Void, Never>?
    @ObservationIgnored private var suggestionsTask: Task<Void, Never>?
    @ObservationIgnored private var stillFrameTask: Task<Void, Never>?
    @ObservationIgnored private var stillFrameGeneration: Int = 0
    @ObservationIgnored private var cutPairTask: Task<Void, Never>?
    @ObservationIgnored private var cutPairGeneration: Int = 0
    @ObservationIgnored private var frameStepTask: Task<Void, Never>?
    @ObservationIgnored private var detectCropTask: Task<Void, Never>?
    @ObservationIgnored private var sourceRefreshTask: Task<Void, Never>?

    // Serial accumulated frame-stepping state (Rule B.5)
    private enum FrameStepTarget: Equatable {
        case playhead
        case cutEdge(StudioSelectedCutEdge)
    }
    @ObservationIgnored private var pendingStepTarget: FrameStepTarget?
    @ObservationIgnored private var pendingStepDelta: Int = 0

    // Detect-crop coordination (Rule C.12)
    @ObservationIgnored private var suppressAutoSaveForDetection: Bool = false
    @ObservationIgnored private var userEditedCropDuringDetection: Bool = false
    @ObservationIgnored private var pendingDirtyEditsDuringDetection: Bool = false
    @ObservationIgnored private var detectCropSSEWakeup: Bool = false

    // Pending close continuation when save fails/conflicts on exit (Rule A.1)
    @ObservationIgnored private var pendingCloseCallback: (() -> Void)?

    var videoTitle: String {
        if let name = source?.name, !name.isEmpty {
            return MediaFormatting.cleanTitle(name)
        }
        if let reqTitle = activeRequest?.title, !reqTitle.isEmpty {
            return MediaFormatting.cleanTitle(reqTitle)
        }
        if let pTitle = project?.title, !pTitle.isEmpty {
            return pTitle
        }
        return "视频剪辑"
    }

    /// Source version currently stored in the recipe (remains old until user confirms source change).
    var recipeSourceVersion: String {
        let recipeSV = workingRecipe.crop?.items.first?.sourceVersion ?? ""
        if !recipeSV.isEmpty { return recipeSV }
        return source?.sourceVersion ?? ""
    }

    var currentMode: String { workingMode }

    var canExportNow: Bool {
        !isOpening &&
        openError == nil &&
        sourceChangedNotice == nil &&
        model.hasExportableEdits &&
        !model.isAllRemoved
    }

    var activeSuggestions: [VideoEditCutSuggestion] {
        rawSuggestions.filter { s in
            guard !dismissedSuggestionKinds.contains(s.kind) else { return false }
            return !model.removeRanges.contains { cut in
                cut.startMS < s.endMS && cut.endMS > s.startMS
            }
        }
    }

    var estimatedOutputBytes: Int64 {
        guard let src = source, src.size > 0, model.durationMS > 0 else { return 0 }
        let durRatio = Double(model.keptDurationMS) / Double(model.durationMS)
        let areaRatio = Double(model.cropRect.width * model.cropRect.height) /
            Double(max(1, model.displayWidth * model.displayHeight))
        return Int64((Double(src.size) * durRatio * areaRatio).rounded())
    }

    var hasPendingUnsavedWork: Bool {
        hasUnsavedChanges || saveDebounceTask != nil || saveInFlightTask != nil || {
            if case .failed = saveState { return true }
            return false
        }()
    }

    // MARK: - Open & Switch Video

    func open(request: StudioEditorRequest, api: APIClient, profile: ServerProfile) {
        cancelAllTasks()
        sessionGeneration += 1
        let gen = sessionGeneration

        self.api = api
        self.activeProfile = profile
        self.activeRequest = request

        isOpening = true
        openError = nil
        isClosing = false
        project = nil
        source = nil
        created = false
        serverRevision = 0
        hasUserEdited = false
        hasUnsavedChanges = false
        saveState = .idle
        sourceChangedNotice = nil
        pendingCloseFailure = nil
        pendingCloseCallback = nil
        rawSuggestions = []
        dismissedSuggestionKinds = []
        selectedCropHandle = nil
        selectedCutIndex = nil
        selectedCutEdge = nil
        pendingTimelineSelection = nil
        pausedStillImage = nil
        pausedStillPixelSize = .zero
        pausedStillMS = -1
        filmstrip = nil
        frameCatalog = .empty
        cutEdgeBeforeImage = nil
        cutEdgeAfterImage = nil
        brightenDark = false
        previewResultOnly = false
        isDetectingCrop = false
        suppressAutoSaveForDetection = false
        userEditedCropDuringDetection = false
        pendingDirtyEditsDuringDetection = false
        pendingStepTarget = nil
        pendingStepDelta = 0
        showExportSheet = false

        player.shutdown()

        openTask = Task { [weak self] in
            await self?.performOpen(request: request, api: api, profile: profile, generation: gen)
        }
    }

    private func performOpen(
        request: StudioEditorRequest,
        api: APIClient,
        profile: ServerProfile,
        generation: Int
    ) async {
        do {
            let opened = try await api.openVideoEdit(videoID: request.videoID)
            guard generation == sessionGeneration, !Task.isCancelled else { return }

            var resolvedProject = opened.project
            var resolvedCreated = opened.created
            if let requestedProjectID = request.projectID, requestedProjectID != opened.project.id {
                resolvedProject = try await api.fetchVideoEditProject(id: requestedProjectID)
                resolvedCreated = false
                guard generation == sessionGeneration, !Task.isCancelled else { return }
            }

            let resolvedSource = opened.source
            let dispW = max(2, resolvedSource.displayWidth > 0 ? resolvedSource.displayWidth : 1920)
            let dispH = max(2, resolvedSource.displayHeight > 0 ? resolvedSource.displayHeight : 1080)
            let durMS = max(1, resolvedSource.durationMS)
            let fps = Self.parseFrameRate(resolvedSource.video?.frameRate)

            let cropItem = resolvedProject.recipe.crop?.items.first(where: { $0.videoID == request.videoID })
                ?? resolvedProject.recipe.crop?.items.first

            let initialRect: StudioCropRect? = cropItem?.rect.map {
                StudioCropRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
            }
            let legacyKeep: StudioTimeRange? = cropItem?.range.map {
                StudioTimeRange(startMS: $0.startMS, endMS: $0.endMS)
            }
            let initialCuts: [StudioTimeRange]? = cropItem?.removeRanges?.map {
                StudioTimeRange(startMS: $0.startMS, endMS: $0.endMS)
            }
            let savedPolicy = resolvedProject.recipe.crop?.publishPolicy ?? VideoEditPublishPolicy.replaceFull

            // Detect source_version mismatch on existing draft without auto-updating (Rule A.4)
            let storedSV = cropItem?.sourceVersion ?? ""
            let mismatchNotice: StudioSourceChangedNotice?
            if !storedSV.isEmpty && !resolvedSource.sourceVersion.isEmpty && storedSV != resolvedSource.sourceVersion {
                mismatchNotice = StudioSourceChangedNotice(oldSourceVersion: storedSV, newSource: resolvedSource)
            } else {
                mismatchNotice = nil
            }

            // Commit validated state
            self.project = resolvedProject
            self.source = resolvedSource
            self.created = resolvedCreated
            self.serverRevision = resolvedProject.revision
            self.workingRecipe = resolvedProject.recipe
            self.workingMode = resolvedProject.mode.isEmpty ? VideoEditMode.precise : resolvedProject.mode
            self.workingTitle = resolvedProject.title
            self.sourceChangedNotice = mismatchNotice
            self.model = StudioTimelineModel(
                durationMS: durMS,
                displayWidth: dispW,
                displayHeight: dispH,
                frameRate: fps,
                initialCropRect: initialRect,
                initialRemoveRanges: initialCuts,
                legacyKeepRange: legacyKeep,
                preferredCropPublishPolicy: savedPolicy
            )

            let initialSeek = min(durMS, max(0, durMS / 12))
            self.currentMS = initialSeek
            self.isOpening = false

            // Bind player callbacks
            self.player.removeRangesProvider = { [weak self] in
                self?.model.removeRanges ?? []
            }
            self.player.onPositionChanged = { [weak self] ms in
                guard let self, generation == self.sessionGeneration else { return }
                self.currentMS = ms
            }

            // Register playerLoadTask before starting (Rule E.18)
            self.playerLoadTask?.cancel()
            self.playerLoadTask = Task { [weak self] in
                guard let self, generation == self.sessionGeneration, !Task.isCancelled else { return }
                await self.player.load(
                    videoID: request.videoID,
                    initialMS: initialSeek,
                    durationMS: durMS,
                    api: api,
                    profile: profile
                )
            }

            self.requestPausedStillFrame(atMS: initialSeek)
            self.requestFilmstrip(immediate: true)
            self.startBackgroundCutSuggestions(videoID: request.videoID, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            guard generation == sessionGeneration else { return }
            self.openError = error.localizedDescription
            self.isOpening = false
        }
    }

    // MARK: - Source File Changed Handling (Rule A.4)

    func acceptNewSourceFile() {
        guard let notice = sourceChangedNotice else { return }
        let newSrc = notice.newSource
        let dispW = max(2, newSrc.displayWidth > 0 ? newSrc.displayWidth : model.displayWidth)
        let dispH = max(2, newSrc.displayHeight > 0 ? newSrc.displayHeight : model.displayHeight)
        let durMS = max(1, newSrc.durationMS)
        let fps = Self.parseFrameRate(newSrc.video?.frameRate)

        source = newSrc
        if var crop = workingRecipe.crop, !crop.items.isEmpty {
            crop.items[0].sourceVersion = newSrc.sourceVersion
            workingRecipe.crop = crop
        }
        model = model.adaptedToNewSource(displayWidth: dispW, displayHeight: dispH, durationMS: durMS, frameRate: fps)
        sourceChangedNotice = nil
        selectedCropHandle = nil
        selectedCutEdge = nil
        selectedCutIndex = nil
        pendingTimelineSelection = nil
        currentMS = min(durMS, currentMS)

        if let api {
            let gen = sessionGeneration
            playerLoadTask?.cancel()
            playerLoadTask = Task { [weak self] in
                guard let self, gen == self.sessionGeneration, !Task.isCancelled else { return }
                await self.player.load(
                    videoID: newSrc.videoID,
                    initialMS: self.currentMS,
                    durationMS: durMS,
                    api: api,
                    profile: self.activeProfile
                )
            }
        }
        pausedStillImage = nil
        pausedStillMS = -1
        requestPausedStillFrame(atMS: currentMS)
        requestFilmstrip(immediate: true)
        markEditedAndScheduleSave()
    }

    @discardableResult
    func handlePossibleSourceChanged(_ error: Error) -> Bool {
        guard let apiErr = error as? APIError, apiErr.errorCode == VideoEditErrorCode.sourceChanged else {
            return false
        }
        triggerSourceChangedRefresh()
        return true
    }

    private func triggerSourceChangedRefresh() {
        guard let api, let videoID = source?.videoID ?? activeRequest?.videoID else { return }
        let gen = sessionGeneration
        let oldSV = recipeSourceVersion
        sourceRefreshTask?.cancel()
        sourceRefreshTask = Task { [weak self] in
            guard let self else { return }
            if let opened = try? await api.openVideoEdit(videoID: videoID) {
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                self.sourceChangedNotice = StudioSourceChangedNotice(oldSourceVersion: oldSV, newSource: opened.source)
                self.showExportSheet = false
            } else if let currentSrc = self.source, gen == self.sessionGeneration {
                self.sourceChangedNotice = StudioSourceChangedNotice(oldSourceVersion: oldSV, newSource: currentSrc)
                self.showExportSheet = false
            }
        }
    }

    // MARK: - Playback & Scrubbing

    func togglePlay() {
        if player.isPlaying {
            player.pause()
            requestPausedStillFrame(atMS: currentMS)
        } else {
            selectedCropHandle = nil
            selectedCutEdge = nil
            stillFrameTask?.cancel()
            player.play()
        }
    }

    /// Seeks playback head. Pass `fetchStill: false` while dragging to avoid per-frame still requests (Rule B.7).
    func seek(toMS ms: Int64, fetchStill: Bool) {
        let clamped = max(0, min(model.durationMS, ms))
        currentMS = clamped
        player.seekExact(toMS: clamped, keepPaused: true)
        if fetchStill {
            requestPausedStillFrame(atMS: clamped)
        } else {
            stillFrameTask?.cancel()
        }
    }

    // MARK: - Accumulated Serial Frame Stepping (Rule B.5)

    func stepFrame(direction: Int) {
        guard direction != 0 else { return }
        player.pause()
        enqueueFrameStep(target: .playhead, direction: direction)
    }

    func nudgeSelectedCutEdge(direction: Int) {
        guard direction != 0, let edge = selectedCutEdge, model.removeRanges.indices.contains(edge.cutIndex) else { return }
        player.pause()
        enqueueFrameStep(target: .cutEdge(edge), direction: direction)
    }

    private func enqueueFrameStep(target: FrameStepTarget, direction: Int) {
        if pendingStepTarget == target {
            pendingStepDelta += direction
        } else {
            frameStepTask?.cancel()
            frameStepTask = nil
            pendingStepTarget = target
            pendingStepDelta = direction
        }

        if frameStepTask == nil {
            let gen = sessionGeneration
            frameStepTask = Task { [weak self] in
                await self?.runFrameStepDrain(generation: gen)
            }
        }
    }

    private func runFrameStepDrain(generation: Int) async {
        defer {
            if generation == sessionGeneration {
                frameStepTask = nil
            }
        }

        var movedCutEdge = false
        var finalMS = currentMS

        drainLoop: while generation == sessionGeneration && !Task.isCancelled {
            guard let target = pendingStepTarget, pendingStepDelta != 0 else { break }
            let steps = pendingStepDelta

            let anchorMS: Int64
            switch target {
            case .playhead:
                anchorMS = currentMS
            case .cutEdge(let edge):
                guard model.removeRanges.indices.contains(edge.cutIndex) else {
                    pendingStepDelta = 0
                    break drainLoop
                }
                anchorMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
            }

            // Fast path: local stepping through contiguous exact real-frame catalog (Rule B.5)
            if let localTargetMS = frameCatalog.stepFrame(from: anchorMS, steps: steps) {
                pendingStepDelta -= steps
                if applySteppedPosition(localTargetMS, for: target, recordUndo: !movedCutEdge) {
                    if case .cutEdge = target { movedCutEdge = true }
                    finalMS = localTargetMS
                }
                continue
            }

            let dir = steps > 0 ? 1 : -1
            // If multi-step exits catalog, still consume single local frames inside catalog before hitting server
            if abs(steps) > 1, let singleLocalMS = frameCatalog.stepFrame(from: anchorMS, steps: dir) {
                pendingStepDelta -= dir
                if applySteppedPosition(singleLocalMS, for: target, recordUndo: !movedCutEdge) {
                    if case .cutEdge = target { movedCutEdge = true }
                    finalMS = singleLocalMS
                }
                continue
            }

            // Server path: consume 1 step serially per request, never cancelling in-flight steps
            pendingStepDelta -= dir

            guard let api, let project, let source else {
                pendingStepDelta = 0
                break
            }

            do {
                let pos = try await api.navigateVideoEditFrame(
                    projectID: project.id,
                    videoID: source.videoID,
                    sourceVersion: recipeSourceVersion,
                    atMS: anchorMS,
                    direction: dir
                )
                guard generation == sessionGeneration, !Task.isCancelled else { return }
                if applySteppedPosition(pos.atMS, for: target, recordUndo: !movedCutEdge) {
                    if case .cutEdge = target { movedCutEdge = true }
                    finalMS = pos.atMS
                }
            } catch is CancellationError {
                return
            } catch {
                guard generation == sessionGeneration else { return }
                _ = handlePossibleSourceChanged(error)
                pendingStepDelta = 0
                break
            }
        }

        guard generation == sessionGeneration, !Task.isCancelled else { return }
        ensureTimeVisible(finalMS)
        requestPausedStillFrame(atMS: finalMS)
        if movedCutEdge {
            if let edge = selectedCutEdge, model.removeRanges.indices.contains(edge.cutIndex) {
                let edgeMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
                loadCutEdgePairFrames(atMS: edgeMS)
            }
            markEditedAndScheduleSave()
        }
    }

    @discardableResult
    private func applySteppedPosition(_ ms: Int64, for target: FrameStepTarget, recordUndo: Bool) -> Bool {
        let clamped = max(0, min(model.durationMS, ms))
        switch target {
        case .playhead:
            currentMS = clamped
            player.seekExact(toMS: clamped, keepPaused: true)
            return true
        case .cutEdge(let edge):
            guard model.removeRanges.indices.contains(edge.cutIndex) else { return false }
            if let moved = model.moveCutEdge(
                cutIndex: edge.cutIndex,
                isEnd: edge.isEnd,
                toMS: clamped,
                recordUndo: recordUndo
            ) {
                currentMS = moved
                player.seekExact(toMS: moved, keepPaused: true)
                return true
            }
            return false
        }
    }

    // MARK: - Timeline Editing & Cut Edges

    func updateTimelineTrackWidth(_ widthPt: Double) {
        let clean = max(200, widthPt)
        if abs(clean - timelineTrackWidthPt) > 40 {
            timelineTrackWidthPt = clean
            if !isOpening && source != nil {
                requestFilmstrip(immediate: false)
            }
        } else {
            timelineTrackWidthPt = clean
        }
    }

    func addCutRange(_ range: StudioTimeRange) {
        model.addRemoveRange(startMS: range.startMS, endMS: range.endMS)
        pendingTimelineSelection = nil
        selectedCutIndex = nil
        selectedCutEdge = nil
        markEditedAndScheduleSave()
    }

    func keepOnlyRange(_ range: StudioTimeRange) {
        model.keepOnly(startMS: range.startMS, endMS: range.endMS)
        pendingTimelineSelection = nil
        selectedCutIndex = nil
        selectedCutEdge = nil
        markEditedAndScheduleSave()
    }

    func restoreCut(at index: Int) {
        model.restoreRemoveRange(at: index)
        selectedCutIndex = nil
        selectedCutEdge = nil
        markEditedAndScheduleSave()
    }

    func selectCutEdge(cutIndex: Int, isEnd: Bool) {
        guard model.removeRanges.indices.contains(cutIndex) else { return }
        player.pause()
        selectedCropHandle = nil
        selectedCutIndex = nil
        pendingTimelineSelection = nil
        selectedCutEdge = StudioSelectedCutEdge(cutIndex: cutIndex, isEnd: isEnd)
        let edgeMS = isEnd ? model.removeRanges[cutIndex].endMS : model.removeRanges[cutIndex].startMS
        seek(toMS: edgeMS, fetchStill: true)
        loadCutEdgePairFrames(atMS: edgeMS)
    }

    func clearCutEdgeSelection() {
        selectedCutEdge = nil
        cutPairTask?.cancel()
        cutPairTask = nil
    }

    func beginCutEdgeDrag(cutIndex: Int, isEnd: Bool) {
        guard model.removeRanges.indices.contains(cutIndex) else { return }
        player.pause()
        model.pushUndoSnapshot()
        selectedCropHandle = nil
        selectedCutIndex = nil
        pendingTimelineSelection = nil
        selectedCutEdge = StudioSelectedCutEdge(cutIndex: cutIndex, isEnd: isEnd)
        stillFrameTask?.cancel()
    }

    func updateCutEdgeDrag(toMS ms: Int64) {
        guard let edge = selectedCutEdge else { return }
        if let updated = model.moveCutEdge(cutIndex: edge.cutIndex, isEnd: edge.isEnd, toMS: ms, recordUndo: false) {
            currentMS = updated
            player.seekExact(toMS: updated, keepPaused: true)
            // Rule B.7: do NOT request still frames during live drag
        }
    }

    func endCutEdgeDrag() {
        guard let edge = selectedCutEdge else { return }
        let edgeMS = model.removeRanges.indices.contains(edge.cutIndex)
            ? (edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS)
            : currentMS
        model.normalizeCutsAfterEdit()
        if let idx = model.removeRanges.firstIndex(where: { $0.startMS == edgeMS || $0.endMS == edgeMS }) {
            let isEnd = model.removeRanges[idx].endMS == edgeMS
            selectedCutEdge = StudioSelectedCutEdge(cutIndex: idx, isEnd: isEnd)
            requestPausedStillFrame(atMS: edgeMS)
            loadCutEdgePairFrames(atMS: edgeMS)
        } else {
            selectedCutEdge = nil
            requestPausedStillFrame(atMS: currentMS)
        }
        markEditedAndScheduleSave()
    }

    /// Zooms directly to ~14 frames centered on the selected cut edge (Rule B.8).
    func zoomToSelectedCutEdge() {
        guard let edge = selectedCutEdge,
              model.removeRanges.indices.contains(edge.cutIndex) else { return }
        let edgeMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
        model.viewport.zoomToTime(edgeMS, spanMS: model.viewport.minSpanMS)
        requestFilmstrip(immediate: true)
    }

    // MARK: - Crop Editing

    func beginCropGesture(handle: StudioCropHandle?) {
        player.pause()
        selectedCutEdge = nil
        selectedCropHandle = handle
        isDraggingCrop = true
        model.pushUndoSnapshot()
        if pausedStillImage == nil {
            requestPausedStillFrame(atMS: currentMS)
        }
    }

    func updateCropMove(from base: StudioCropRect, deltaX: Int, deltaY: Int) {
        if isDetectingCrop { userEditedCropDuringDetection = true }
        model.moveCrop(from: base, deltaX: deltaX, deltaY: deltaY)
    }

    func updateCropResize(from base: StudioCropRect, handle: StudioCropHandle, deltaX: Int, deltaY: Int) {
        if isDetectingCrop { userEditedCropDuringDetection = true }
        model.resizeCrop(from: base, handle: handle, deltaX: deltaX, deltaY: deltaY)
    }

    func endCropGesture() {
        isDraggingCrop = false
        markEditedAndScheduleSave()
    }

    func selectCropHandle(_ handle: StudioCropHandle?) {
        selectedCutEdge = nil
        selectedCropHandle = handle
        if handle != nil && pausedStillImage == nil {
            requestPausedStillFrame(atMS: currentMS)
        }
    }

    func nudgeSelectedCropEdge(dxSteps: Int, dySteps: Int) {
        guard let handle = selectedCropHandle else { return }
        let before = model.cropRect
        model.nudgeCropEdge(handle: handle, dxSteps: dxSteps, dySteps: dySteps)
        if model.cropRect != before {
            if isDetectingCrop { userEditedCropDuringDetection = true }
            markEditedAndScheduleSave()
        }
    }

    func applyAspectRatio(_ ratio: StudioCropAspectRatio) {
        if isDetectingCrop { userEditedCropDuringDetection = true }
        model.applyAspectRatio(ratio)
        markEditedAndScheduleSave()
    }

    func resetCropToFullFrame() {
        if isDetectingCrop { userEditedCropDuringDetection = true }
        selectedCropHandle = nil
        model.resetCropToFullFrame()
        markEditedAndScheduleSave()
    }

    func setPreferredCropPublishPolicy(_ policy: String) {
        guard policy == VideoEditPublishPolicy.replaceFull || policy == VideoEditPublishPolicy.saveCopy else { return }
        model.preferredCropPublishPolicy = policy
    }

    // MARK: - Undo / Redo

    func undo() {
        selectedCutEdge = nil
        pendingTimelineSelection = nil
        let beforeCrop = model.cropRect
        if model.undo() {
            if isDetectingCrop && model.cropRect != beforeCrop {
                userEditedCropDuringDetection = true
            }
            markEditedAndScheduleSave()
        }
    }

    func redo() {
        selectedCutEdge = nil
        pendingTimelineSelection = nil
        let beforeCrop = model.cropRect
        if model.redo() {
            if isDetectingCrop && model.cropRect != beforeCrop {
                userEditedCropDuringDetection = true
            }
            markEditedAndScheduleSave()
        }
    }

    // MARK: - Viewport Zoom / Pan

    func setZoomLevel(_ level: Double) {
        let anchor = (currentMS >= model.viewport.visibleStartMS && currentMS <= model.viewport.visibleEndMS)
            ? currentMS
            : (model.viewport.visibleStartMS + model.viewport.visibleEndMS) / 2
        model.viewport.setZoomLevel(level, anchorMS: anchor)
        requestFilmstrip(immediate: false)
    }

    func zoomIn() {
        let anchor = (currentMS >= model.viewport.visibleStartMS && currentMS <= model.viewport.visibleEndMS)
            ? currentMS
            : (model.viewport.visibleStartMS + model.viewport.visibleEndMS) / 2
        model.viewport.zoom(aroundAnchorMS: anchor, newSpanMS: model.viewport.visibleSpanMS / 3)
        requestFilmstrip(immediate: false)
    }

    func zoomOut() {
        let anchor = (currentMS >= model.viewport.visibleStartMS && currentMS <= model.viewport.visibleEndMS)
            ? currentMS
            : (model.viewport.visibleStartMS + model.viewport.visibleEndMS) / 2
        model.viewport.zoom(aroundAnchorMS: anchor, newSpanMS: model.viewport.visibleSpanMS * 3)
        requestFilmstrip(immediate: false)
    }

    func zoomAround(anchorMS: Int64, factor: Double, anchorFraction: Double) {
        let nextSpan = Int64((Double(model.viewport.visibleSpanMS) * factor).rounded())
        model.viewport.zoom(aroundAnchorMS: anchorMS, newSpanMS: nextSpan, anchorFraction: anchorFraction)
        requestFilmstrip(immediate: false)
    }

    func panViewport(deltaMS: Int64) {
        model.viewport.pan(byDeltaMS: deltaMS)
        requestFilmstrip(immediate: false)
    }

    func panViewportToCenter(_ centerMS: Int64) {
        model.viewport.pan(toCenterMS: centerMS)
        requestFilmstrip(immediate: false)
    }

    func zoomToFitAll() {
        model.viewport.zoomToFitAll()
        requestFilmstrip(immediate: true)
    }

    private func ensureTimeVisible(_ ms: Int64) {
        if ms < model.viewport.visibleStartMS || ms > model.viewport.visibleEndMS {
            model.viewport.pan(toCenterMS: ms)
            requestFilmstrip(immediate: false)
        }
    }

    // MARK: - Cut Suggestions

    private func startBackgroundCutSuggestions(videoID: Int, generation: Int) {
        suggestionsTask?.cancel()
        suggestionsTask = Task { [weak self] in
            guard let self, let api = self.api else { return }
            do {
                let resp = try await api.fetchVideoEditCutSuggestions(videoID: videoID)
                guard generation == self.sessionGeneration, !Task.isCancelled else { return }
                let valid = resp.suggestions.filter { $0.endMS > $0.startMS && $0.startMS >= 0 }
                self.rawSuggestions = valid
            } catch {
                // Silent failure by contract (including 504 timeout)
            }
        }
    }

    func applySuggestion(_ suggestion: VideoEditCutSuggestion) {
        model.addRemoveRange(startMS: suggestion.startMS, endMS: suggestion.endMS)
        markEditedAndScheduleSave()
        if let idx = model.removeRanges.firstIndex(where: { $0.startMS <= suggestion.startMS && $0.endMS >= suggestion.endMS }) {
            let isEnd = (suggestion.kind == "intro")
            selectCutEdge(cutIndex: idx, isEnd: isEnd)
        }
    }

    func applyAllSuggestions() {
        let pending = activeSuggestions
        guard !pending.isEmpty else { return }
        model.pushUndoSnapshot()
        for s in pending {
            model.addRemoveRange(startMS: s.startMS, endMS: s.endMS, recordUndo: false)
        }
        markEditedAndScheduleSave()
    }

    func dismissSuggestion(_ suggestion: VideoEditCutSuggestion) {
        dismissedSuggestionKinds.insert(suggestion.kind)
    }

    func inspectSuggestionBoundary(_ suggestion: VideoEditCutSuggestion) {
        let boundaryMS = suggestion.kind == "intro" ? suggestion.endMS : suggestion.startMS
        model.viewport.zoomToTime(boundaryMS, spanMS: min(model.durationMS, 14_000))
        seek(toMS: boundaryMS, fetchStill: true)
        requestFilmstrip(immediate: true)
    }

    // MARK: - Detect Black Bars (Rule C.12)

    func detectBlackBars(toast: @escaping (String, Bool) -> Void) {
        guard !isDetectingCrop, sourceChangedNotice == nil, let api, let project, let source else { return }
        let gen = sessionGeneration
        isDetectingCrop = true
        userEditedCropDuringDetection = false
        pendingDirtyEditsDuringDetection = false
        detectCropSSEWakeup = false

        detectCropTask?.cancel()
        detectCropTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if gen == self.sessionGeneration {
                    self.suppressAutoSaveForDetection = false
                    self.isDetectingCrop = false
                }
            }

            // Step 1: Flush pending edits together with confirmed = false so backend analysis does not skip it
            self.saveDebounceTask?.cancel()
            self.saveDebounceTask = nil
            if let existingSave = self.saveInFlightTask {
                await existingSave.value
            }
            guard gen == self.sessionGeneration, !Task.isCancelled else { return }

            let preSaved = await self.performSingleSave(
                generation: gen,
                confirmedOverride: false
            )
            guard gen == self.sessionGeneration, !Task.isCancelled else { return }
            guard preSaved else {
                toast("请先处理未保存的修改再识别黑边", true)
                return
            }

            // Step 2: Suspend PUTs while backend analyzes; user edits remain local
            self.suppressAutoSaveForDetection = true

            do {
                var current = try await api.detectVideoEditCrop(
                    projectID: project.id,
                    expectedRevision: self.serverRevision
                )
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                self.project = current
                self.serverRevision = current.revision

                let deadline = Date().addingTimeInterval(90)
                while current.status == VideoEditProjectStatus.analyzing && Date() < deadline {
                    self.detectCropSSEWakeup = false
                    for _ in 0..<9 {
                        if self.detectCropSSEWakeup || Task.isCancelled { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                    current = try await api.fetchVideoEditProject(id: project.id)
                    guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                    self.project = current
                    self.serverRevision = current.revision
                }

                // Re-read latest revision and analysis result; resume saving before applying
                self.suppressAutoSaveForDetection = false
                self.project = current
                self.serverRevision = current.revision
                self.workingRecipe.unknownFields = current.recipe.unknownFields
                self.workingRecipe.tracks = current.recipe.tracks

                let analysisStatus = current.analysis?.status ?? ""
                if current.status == VideoEditProjectStatus.analyzing {
                    self.resumeSavesAfterDetection()
                    toast("识别黑边超时，请稍后重试", true)
                    return
                }
                if analysisStatus == "cancelled" {
                    self.resumeSavesAfterDetection()
                    toast("识别黑边已取消", false)
                    return
                }
                if analysisStatus == "failed" {
                    self.resumeSavesAfterDetection()
                    let errMsg = current.analysis?.error ?? ""
                    toast(errMsg.isEmpty ? "识别黑边失败，请手动拖动画面框" : "识别黑边失败：\(errMsg)", true)
                    return
                }

                if self.userEditedCropDuringDetection {
                    // User adjusted the crop box during detection: keep user's crop box
                    self.resumeSavesAfterDetection()
                    toast("已保留你刚调整的画面框", false)
                    return
                }

                if let cropResult = current.analysis?.crops.first(where: { $0.videoID == source.videoID }),
                   let detected = cropResult.rect {
                    let next = StudioTimelineModel.clampAndSnapRect(
                        StudioCropRect(x: detected.x, y: detected.y, width: detected.width, height: detected.height),
                        displayWidth: self.model.displayWidth,
                        displayHeight: self.model.displayHeight
                    )
                    if next.isFullFrame(displayWidth: self.model.displayWidth, displayHeight: self.model.displayHeight) {
                        self.resumeSavesAfterDetection()
                        toast("未发现明显黑边，已保持整幅画面", false)
                    } else {
                        // Merge ONLY rect as a single undoable step; preserve all local timeline cuts
                        self.model.pushUndoSnapshot()
                        self.model.aspectRatio = .free
                        self.model.cropRect = next
                        self.hasUserEdited = true
                        self.hasUnsavedChanges = true
                        self.scheduleDebouncedSave()
                        toast("找到黑边，已框好", false)
                    }
                } else {
                    self.resumeSavesAfterDetection()
                    toast("未识别到可裁剪的黑边", false)
                }
            } catch is CancellationError {
                self.suppressAutoSaveForDetection = false
                self.resumeSavesAfterDetection()
                return
            } catch {
                guard gen == self.sessionGeneration else { return }
                self.suppressAutoSaveForDetection = false
                self.resumeSavesAfterDetection()
                if self.handlePossibleSourceChanged(error) {
                    return
                }
                if let apiErr = error as? APIError, apiErr.isConflict {
                    self.saveState = .failed(message: "草稿已在别处更新，请重新载入或另存为新草稿", isConflict: true)
                } else {
                    toast("识别黑边失败：\(error.localizedDescription)", true)
                }
            }
        }
    }

    private func resumeSavesAfterDetection() {
        // Restore confirmed = true and persist any local edits made during detection
        hasUnsavedChanges = true
        if pendingDirtyEditsDuringDetection || hasUserEdited {
            pendingDirtyEditsDuringDetection = false
            scheduleDebouncedSave()
        } else {
            // Re-confirm item so draft stays clean if user previously had confirmed=true
            scheduleDebouncedSave()
        }
    }

    // MARK: - Filmstrip & Original-Resolution Still Frames (Rules B.7, B.8, B.10)

    private func requestFilmstrip(immediate: Bool) {
        guard let api, let source else { return }
        let gen = sessionGeneration
        let startMS = model.viewport.visibleStartMS
        let endMS = model.viewport.visibleEndMS
        let aspect = Double(model.displayWidth) / Double(max(1, model.displayHeight))
        let baseCount = StudioTimelineModel.filmstripTileCount(
            visibleSpanMS: endMS - startMS,
            fps: model.frameRate,
            trackWidthPt: timelineTrackWidthPt,
            displayAspectRatio: aspect
        )
        // Add small headroom when zoomed to <=35 frames so backend returns fewer frames than requested,
        // letting us know with certainty that no frames were subsampled out (isExhaustive == true).
        let requestedCount: Int
        if endMS - startMS <= 10_000 && baseCount <= 35 {
            requestedCount = min(40, baseCount + 4)
        } else {
            requestedCount = baseCount
        }
        let tileW = 160

        filmstripTask?.cancel()
        filmstripTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(140))
            }
            guard let self, gen == self.sessionGeneration, !Task.isCancelled else { return }
            do {
                let resp = try await api.fetchVideoEditFilmstrip(
                    videoID: source.videoID,
                    startMS: startMS,
                    endMS: endMS,
                    count: requestedCount,
                    width: tileW
                )
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                let img = Data(base64Encoded: resp.imageBase64).flatMap { NSImage(data: $0) }
                self.filmstrip = StudioFilmstripState(
                    startMS: startMS,
                    endMS: endMS,
                    tileWidth: resp.tileWidth,
                    tileHeight: resp.tileHeight,
                    exact: resp.exact,
                    frames: resp.frames,
                    image: img
                )
                let frameTimes = resp.frames.map(\.atMS).sorted()
                self.frameCatalog = StudioExactFrameCatalog(
                    windowStartMS: startMS,
                    windowEndMS: endMS,
                    frameTimesMS: frameTimes,
                    isExhaustive: resp.exact && resp.frames.count < requestedCount
                )
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration else { return }
                _ = self.handlePossibleSourceChanged(error)
                // Keep previous filmstrip (rendered only over its own time window, never stretched)
            }
        }
    }

    /// Requests original display-resolution still JPEG from `/video-edit/videos/{id}/still` (Rule B.7).
    func requestPausedStillFrame(atMS ms: Int64) {
        guard let api, let source else { return }
        let gen = sessionGeneration
        let targetMS = max(0, min(model.durationMS, ms))
        if pausedStillMS == targetMS && pausedStillImage != nil { return }

        stillFrameGeneration += 1
        let reqGen = stillFrameGeneration
        stillFrameTask?.cancel()
        stillFrameTask = Task { [weak self] in
            guard let self, gen == self.sessionGeneration, !Task.isCancelled else { return }
            do {
                let still = try await api.fetchVideoEditStill(
                    videoID: source.videoID,
                    atMS: targetMS,
                    width: nil
                )
                guard gen == self.sessionGeneration, reqGen == self.stillFrameGeneration, !Task.isCancelled else { return }
                self.pausedStillImage = still.image
                self.pausedStillPixelSize = CGSize(width: still.pixelWidth, height: still.pixelHeight)
                self.pausedStillMS = targetMS
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration else { return }
                _ = self.handlePossibleSourceChanged(error)
            }
        }
    }

    private func loadCutEdgePairFrames(atMS edgeMS: Int64) {
        guard let api, let project, let source else { return }
        let gen = sessionGeneration
        cutPairGeneration += 1
        let reqGen = cutPairGeneration
        isLoadingCutPair = true

        let thumbWidth = max(64, min(480, model.displayWidth))

        cutPairTask?.cancel()
        cutPairTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if gen == self.sessionGeneration && reqGen == self.cutPairGeneration {
                    self.isLoadingCutPair = false
                }
            }
            let prevMS: Int64
            if let localPrev = self.frameCatalog.stepFrame(from: edgeMS, steps: -1) {
                prevMS = localPrev
            } else if let pos = try? await api.navigateVideoEditFrame(
                projectID: project.id,
                videoID: source.videoID,
                sourceVersion: self.recipeSourceVersion,
                atMS: edgeMS,
                direction: -1
            ) {
                prevMS = pos.atMS
            } else {
                prevMS = max(0, edgeMS - 40)
            }

            guard gen == self.sessionGeneration, reqGen == self.cutPairGeneration, !Task.isCancelled else { return }
            async let beforeStill = try? api.fetchVideoEditStill(videoID: source.videoID, atMS: prevMS, width: thumbWidth)
            async let afterStill = try? api.fetchVideoEditStill(videoID: source.videoID, atMS: edgeMS, width: thumbWidth)
            let (left, right) = await (beforeStill, afterStill)

            guard gen == self.sessionGeneration, reqGen == self.cutPairGeneration, !Task.isCancelled else { return }
            self.cutEdgeBeforeImage = left?.image
            self.cutEdgeAfterImage = right?.image
        }
    }

    // MARK: - Save Pipeline (Debounced 350ms, Single In-Flight, Timeout Reconcile)

    private func markEditedAndScheduleSave() {
        hasUserEdited = true
        hasUnsavedChanges = true
        pendingCloseFailure = nil
        if sourceChangedNotice != nil {
            return
        }
        if suppressAutoSaveForDetection {
            pendingDirtyEditsDuringDetection = true
            return
        }
        scheduleDebouncedSave()
    }

    private func scheduleDebouncedSave() {
        saveDebounceTask?.cancel()
        let gen = sessionGeneration
        saveDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, gen == self.sessionGeneration, !Task.isCancelled else { return }
            self.triggerSaveLoop()
        }
    }

    /// Flushes any debounced or in-flight saves and returns whether local changes are safely persisted.
    @discardableResult
    func flushSavesNow() async -> Bool {
        if suppressAutoSaveForDetection {
            // Cancel detection first if user is forcing a flush/close
            detectCropTask?.cancel()
            suppressAutoSaveForDetection = false
            isDetectingCrop = false
        }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil

        if let existing = saveInFlightTask {
            if hasUnsavedChanges {
                hasQueuedSaveAfterInFlight = true
            }
            await existing.value
        }

        if hasUnsavedChanges {
            triggerSaveLoop()
            await saveInFlightTask?.value
        }

        if case .failed = saveState {
            return false
        }
        return !hasUnsavedChanges
    }

    private func triggerSaveLoop() {
        if saveInFlightTask != nil {
            hasQueuedSaveAfterInFlight = true
            return
        }
        let gen = sessionGeneration
        saveInFlightTask = Task { [weak self] in
            guard let self else { return }
            await self.runSaveDrain(generation: gen)
        }
    }

    private func runSaveDrain(generation: Int) async {
        defer {
            if generation == sessionGeneration {
                saveInFlightTask = nil
            }
        }
        while generation == sessionGeneration && !Task.isCancelled {
            hasQueuedSaveAfterInFlight = false
            let ok = await performSingleSave(generation: generation)
            if !ok { break }
            if !hasQueuedSaveAfterInFlight { break }
        }
    }

    private func buildCurrentRecipe(
        publishPolicyOverride: String? = nil,
        confirmedOverride: Bool? = nil
    ) -> EditRecipe {
        var recipe = workingRecipe
        let vid = source?.videoID ?? activeRequest?.videoID ?? 0
        var crop = recipe.crop ?? EditCropRecipe(publishPolicy: nil, items: [])

        // Rule A.3: preserve user's preferred crop publish policy; temporary cuts never clobber it.
        crop.publishPolicy = publishPolicyOverride ?? model.recipePublishPolicyToPersist

        let rect = EditCropRect(
            x: model.cropRect.x,
            y: model.cropRect.y,
            width: model.cropRect.width,
            height: model.cropRect.height
        )
        let confirmedValue = confirmedOverride ?? true

        var item: EditCropItem
        if let idx = crop.items.firstIndex(where: { $0.videoID == vid }) {
            item = crop.items[idx]
            item.rect = rect
            item.confirmed = confirmedValue
            if item.sourceVersion.isEmpty { item.sourceVersion = source?.sourceVersion ?? "" }
            if model.hasModifiedTime {
                item.range = nil
                item.removeRanges = model.removeRanges.map { EditTimeRange(startMS: $0.startMS, endMS: $0.endMS) }
            }
            crop.items[idx] = item
        } else {
            item = EditCropItem(
                videoID: vid,
                rect: rect,
                sourceVersion: source?.sourceVersion ?? "",
                confirmed: confirmedValue,
                range: model.hasModifiedTime ? nil : model.legacyKeepRange.map { EditTimeRange(startMS: $0.startMS, endMS: $0.endMS) },
                removeRanges: model.hasModifiedTime ? model.removeRanges.map { EditTimeRange(startMS: $0.startMS, endMS: $0.endMS) } : nil
            )
            crop.items = [item]
        }

        recipe.crop = crop
        return recipe
    }

    @discardableResult
    private func performSingleSave(
        generation: Int,
        publishPolicyOverride: String? = nil,
        modeOverride: String? = nil,
        tracksOverride: EditTrackChoices? = nil,
        confirmedOverride: Bool? = nil,
        didRetryTimeout: Bool = false
    ) async -> Bool {
        guard let api, let project else { return false }
        saveState = .saving

        var recipeToSend = buildCurrentRecipe(
            publishPolicyOverride: publishPolicyOverride,
            confirmedOverride: confirmedOverride
        )
        if let tracksOverride {
            recipeToSend.tracks = tracksOverride
        }
        let modeToSend = modeOverride ?? workingMode
        let expectedRev = serverRevision

        do {
            let updated = try await api.updateVideoEditRecipe(
                projectID: project.id,
                expectedRevision: expectedRev,
                recipe: recipeToSend,
                mode: modeToSend,
                title: workingTitle
            )
            guard generation == sessionGeneration, !Task.isCancelled else { return false }
            self.project = updated
            self.serverRevision = updated.revision
            self.workingRecipe = updated.recipe
            self.workingMode = updated.mode.isEmpty ? modeToSend : updated.mode
            self.workingTitle = updated.title
            self.hasUnsavedChanges = hasQueuedSaveAfterInFlight
            self.saveState = .saved
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard generation == sessionGeneration else { return false }
            if handlePossibleSourceChanged(error) {
                self.saveState = .failed(message: "原视频已变化，请先确认按新文件继续", isConflict: false)
                return false
            }
            if let apiErr = error as? APIError {
                if apiErr.isTimeout {
                    // Rule A.2: Re-read & compare instead of blindly overwriting with latest revision
                    if let latest = await api.reconcileVideoEditAfterTimeout(projectID: project.id),
                       generation == sessionGeneration {
                        switch reconcileRecipeTimeout(
                            sentRecipe: recipeToSend,
                            sentMode: modeToSend,
                            sentTitle: workingTitle,
                            expectedRevision: expectedRev,
                            serverProject: latest
                        ) {
                        case .alreadyApplied:
                            self.project = latest
                            self.serverRevision = latest.revision
                            self.workingRecipe = latest.recipe
                            self.workingMode = latest.mode.isEmpty ? modeToSend : latest.mode
                            self.workingTitle = latest.title
                            self.hasUnsavedChanges = hasQueuedSaveAfterInFlight
                            self.saveState = .saved
                            return true
                        case .canRetryOnce:
                            if !didRetryTimeout {
                                return await performSingleSave(
                                    generation: generation,
                                    publishPolicyOverride: publishPolicyOverride,
                                    modeOverride: modeOverride,
                                    tracksOverride: tracksOverride,
                                    confirmedOverride: confirmedOverride,
                                    didRetryTimeout: true
                                )
                            }
                            self.saveState = .failed(message: "保存超时，本地修改已保留", isConflict: false)
                            return false
                        case .conflict:
                            self.saveState = .failed(message: "保存超时且草稿已在别处更新，本地修改已保留", isConflict: true)
                            return false
                        }
                    }
                    self.saveState = .failed(message: "保存超时，本地修改已保留", isConflict: false)
                    return false
                }
                if apiErr.isConflict {
                    self.saveState = .failed(message: "草稿已在别处更新，本地修改已保留", isConflict: true)
                    return false
                }
            }
            self.saveState = .failed(message: "保存失败：\(error.localizedDescription)", isConflict: false)
            return false
        }
    }

    /// Commits export options (`publish_policy` only when crop-only, `mode`, or resolved track choices).
    func commitExportOptions(
        publishPolicy: String? = nil,
        mode: String? = nil,
        tracks: EditTrackChoices? = nil
    ) async -> Bool {
        if let publishPolicy, model.canReplaceOriginal {
            model.preferredCropPublishPolicy = publishPolicy
        }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        if let existing = saveInFlightTask {
            await existing.value
        }
        let gen = sessionGeneration
        if let tracks {
            workingRecipe.tracks = tracks
        }
        if let mode {
            workingMode = mode
        }
        hasUserEdited = true
        hasUnsavedChanges = true
        return await performSingleSave(
            generation: gen,
            publishPolicyOverride: model.recipePublishPolicyToPersist,
            modeOverride: mode,
            tracksOverride: tracks
        )
    }

    var currentTracks: EditTrackChoices {
        workingRecipe.tracks
    }

    // MARK: - Conflict Recovery: Reload or Duplicate as New Draft

    func reloadFromServer() {
        guard let req = activeRequest, let api else { return }
        open(
            request: StudioEditorRequest(videoID: req.videoID, projectID: project?.id ?? req.projectID, title: req.title),
            api: api,
            profile: activeProfile
        )
    }

    func saveAsNewDraft(closeAfterSave: Bool = false, toast: @escaping (String, Bool) -> Void) {
        guard let api, let project else { return }
        let gen = sessionGeneration
        saveDebounceTask?.cancel()
        saveState = .saving

        Task { [weak self] in
            guard let self else { return }
            do {
                let dup = try await api.duplicateVideoEditProject(id: project.id)
                guard gen == self.sessionGeneration else { return }
                self.project = dup
                self.serverRevision = dup.revision
                self.created = false
                let ok = await self.performSingleSave(generation: gen)
                if ok {
                    self.pendingCloseFailure = nil
                    toast("已另存为新草稿", false)
                    if closeAfterSave, let finish = self.pendingCloseCallback {
                        self.pendingCloseCallback = nil
                        self.shutdownImmediately()
                        finish()
                    }
                } else if closeAfterSave, case .failed(let msg, let isConf) = self.saveState {
                    self.pendingCloseFailure = StudioPendingCloseFailure(message: msg, isConflict: isConf)
                }
            } catch {
                guard gen == self.sessionGeneration else { return }
                let msg = "另存新草稿失败：\(error.localizedDescription)"
                self.saveState = .failed(message: msg, isConflict: false)
                if closeAfterSave {
                    self.pendingCloseFailure = StudioPendingCloseFailure(message: msg, isConflict: false)
                }
                toast(msg, true)
            }
        }
    }

    // MARK: - Safe Exit & Termination Guard (Rules A.1, E.16)

    /// Attempts to save pending changes before closing. If saving fails or conflicts, stays in editor
    /// and sets `pendingCloseFailure` so the user can choose Retry / Save as New Draft / Discard & Leave.
    func closeCleanly(onFinished: @escaping () -> Void) {
        guard !isClosing else { return }
        player.pause()

        // If user never touched a newly created empty draft, clean it up and leave immediately.
        let shouldDeleteEmptyDraft = created && !hasUserEdited && !model.hasExportableEdits && sourceChangedNotice == nil
        if shouldDeleteEmptyDraft {
            isClosing = true
            let deleteID = project?.id
            let apiRef = api
            Task { [weak self] in
                guard let self else { return }
                self.saveDebounceTask?.cancel()
                if let deleteID, let apiRef {
                    try? await apiRef.deleteVideoEditProject(id: deleteID)
                }
                self.shutdownImmediately()
                onFinished()
            }
            return
        }

        // If source changed and user hasn't modified anything since opening, leave cleanly without overwriting.
        if sourceChangedNotice != nil && !hasUserEdited {
            shutdownImmediately()
            onFinished()
            return
        }

        if !hasPendingUnsavedWork {
            shutdownImmediately()
            onFinished()
            return
        }

        isClosing = true
        pendingCloseCallback = onFinished
        Task { [weak self] in
            guard let self else { return }
            let saved = await self.flushSavesNow()
            if saved {
                self.pendingCloseFailure = nil
                let finish = self.pendingCloseCallback
                self.pendingCloseCallback = nil
                self.shutdownImmediately()
                finish?()
            } else {
                self.isClosing = false
                if case .failed(let msg, let isConf) = self.saveState {
                    self.pendingCloseFailure = StudioPendingCloseFailure(message: msg, isConflict: isConf)
                } else {
                    self.pendingCloseFailure = StudioPendingCloseFailure(message: "还有未保存的修改", isConflict: false)
                }
            }
        }
    }

    func retryCloseSave() {
        guard let callback = pendingCloseCallback else { return }
        pendingCloseFailure = nil
        hasUnsavedChanges = true
        closeCleanly(onFinished: callback)
    }

    func discardAndClose() {
        let callback = pendingCloseCallback
        pendingCloseFailure = nil
        pendingCloseCallback = nil
        shutdownImmediately()
        callback?()
    }

    func cancelPendingClose() {
        pendingCloseFailure = nil
        pendingCloseCallback = nil
        isClosing = false
    }

    /// Called by AppDelegate / AppState before quitting or switching servers (Rules A.1, E.16).
    /// Returns `true` if safe to proceed (saved or nothing dirty), `false` if unsaved edits failed to save.
    func flushForExternalExit() async -> Bool {
        player.pause()
        let shouldDeleteEmptyDraft = created && !hasUserEdited && !model.hasExportableEdits && sourceChangedNotice == nil
        if shouldDeleteEmptyDraft {
            saveDebounceTask?.cancel()
            if let deleteID = project?.id, let api {
                try? await api.deleteVideoEditProject(id: deleteID)
            }
            return true
        }
        if !hasPendingUnsavedWork {
            return true
        }
        return await flushSavesNow()
    }

    func handleVideoEditSSE(_ event: VideoEditStateEvent) {
        guard let project, event.projectID == project.id else { return }
        if isDetectingCrop && event.status != VideoEditProjectStatus.analyzing {
            detectCropSSEWakeup = true
        }
    }

    func shutdownImmediately() {
        sessionGeneration += 1
        isClosing = false
        cancelAllTasks()
        player.shutdown()
    }

    private func cancelAllTasks() {
        openTask?.cancel(); openTask = nil
        playerLoadTask?.cancel(); playerLoadTask = nil
        saveDebounceTask?.cancel(); saveDebounceTask = nil
        saveInFlightTask?.cancel(); saveInFlightTask = nil
        filmstripTask?.cancel(); filmstripTask = nil
        suggestionsTask?.cancel(); suggestionsTask = nil
        stillFrameTask?.cancel(); stillFrameTask = nil
        cutPairTask?.cancel(); cutPairTask = nil
        frameStepTask?.cancel(); frameStepTask = nil
        detectCropTask?.cancel(); detectCropTask = nil
        sourceRefreshTask?.cancel(); sourceRefreshTask = nil
    }

    private static func parseFrameRate(_ raw: String?) -> Double {
        guard let raw, !raw.isEmpty else { return 24.0 }
        let parts = raw.split(separator: "/")
        if parts.count == 2,
           let num = Double(parts[0]),
           let den = Double(parts[1]),
           den > 0, num > 0 {
            return num / den
        }
        if let val = Double(raw), val > 0 { return val }
        return 24.0
    }
}
