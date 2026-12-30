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

    // Still frames, filmstrip & cut-pair frames
    private(set) var pausedStillImage: NSImage?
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

    // Save pipeline
    private(set) var saveState: StudioSaveState = .idle
    var showExportSheet: Bool = false

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var activeProfile: ServerProfile = .localDefault
    @ObservationIgnored private var activeRequest: StudioEditorRequest?
    @ObservationIgnored private var sessionGeneration: Int = 0
    @ObservationIgnored private var workingRecipe: EditRecipe = EditRecipe()
    @ObservationIgnored private var workingMode: String = VideoEditMode.precise
    @ObservationIgnored private var workingTitle: String = ""

    // Registered task handles (registered before work begins; cancelled on video switch / close)
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var saveDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var saveInFlightTask: Task<Void, Never>?
    @ObservationIgnored private var hasQueuedSaveAfterInFlight: Bool = false
    @ObservationIgnored private var filmstripTask: Task<Void, Never>?
    @ObservationIgnored private var suggestionsTask: Task<Void, Never>?
    @ObservationIgnored private var stillFrameTask: Task<Void, Never>?
    @ObservationIgnored private var cutPairTask: Task<Void, Never>?
    @ObservationIgnored private var frameStepTask: Task<Void, Never>?
    @ObservationIgnored private var detectCropTask: Task<Void, Never>?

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

    var sourceVersion: String {
        if let sv = source?.sourceVersion, !sv.isEmpty { return sv }
        return project?.recipe.crop?.items.first?.sourceVersion ?? ""
    }

    var currentMode: String { workingMode }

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
        saveState = .idle
        rawSuggestions = []
        dismissedSuggestionKinds = []
        selectedCropHandle = nil
        selectedCutIndex = nil
        selectedCutEdge = nil
        pendingTimelineSelection = nil
        pausedStillImage = nil
        pausedStillMS = -1
        filmstrip = nil
        frameCatalog = .empty
        cutEdgeBeforeImage = nil
        cutEdgeAfterImage = nil
        brightenDark = false
        previewResultOnly = false
        isDetectingCrop = false
        showExportSheet = false

        player.shutdown()

        // Register task handle before starting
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

            let fpsEstimate = Self.parseFrameRate(resolvedSource.video?.frameRate)
            let minSpanMS = Int64((12.0 / max(12.0, min(120.0, fpsEstimate)) * 1000.0).rounded())

            // Commit validated state
            self.project = resolvedProject
            self.source = resolvedSource
            self.created = resolvedCreated
            self.serverRevision = resolvedProject.revision
            self.workingRecipe = resolvedProject.recipe
            self.workingMode = resolvedProject.mode.isEmpty ? VideoEditMode.precise : resolvedProject.mode
            self.workingTitle = resolvedProject.title
            self.model = StudioTimelineModel(
                durationMS: durMS,
                displayWidth: dispW,
                displayHeight: dispH,
                initialCropRect: initialRect,
                initialRemoveRanges: initialCuts,
                legacyKeepRange: legacyKeep,
                minZoomSpanMS: max(200, min(durMS, minSpanMS))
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
                if !self.player.isPlaying {
                    self.requestStillFrame(atMS: ms, immediate: false)
                }
            }

            // Launch player load, initial still frame, filmstrip, and background suggestions
            Task { [weak self] in
                guard let self, generation == self.sessionGeneration else { return }
                await self.player.load(
                    videoID: request.videoID,
                    initialMS: initialSeek,
                    durationMS: durMS,
                    api: api,
                    profile: profile
                )
            }
            self.requestStillFrame(atMS: initialSeek, immediate: true)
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

    // MARK: - Playback & Scrubbing

    func togglePlay() {
        if player.isPlaying {
            player.pause()
            requestStillFrame(atMS: currentMS, immediate: true)
        } else {
            selectedCropHandle = nil
            selectedCutEdge = nil
            player.play()
        }
    }

    func seek(toMS ms: Int64, immediateFrame: Bool = false) {
        let clamped = max(0, min(model.durationMS, ms))
        currentMS = clamped
        player.seekExact(toMS: clamped, keepPaused: true)
        requestStillFrame(atMS: clamped, immediate: immediateFrame)
    }

    func stepFrame(direction: Int) {
        guard let api, let project, let source else { return }
        let gen = sessionGeneration
        player.pause()
        let baseMS = currentMS

        frameStepTask?.cancel()
        frameStepTask = Task { [weak self] in
            guard let self else { return }
            do {
                let pos = try await api.navigateVideoEditFrame(
                    projectID: project.id,
                    videoID: source.videoID,
                    sourceVersion: self.sourceVersion,
                    atMS: baseMS,
                    direction: direction
                )
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                self.seek(toMS: pos.atMS, immediateFrame: true)
                self.ensureTimeVisible(pos.atMS)
            } catch {
                // Keep current position on transient failure
            }
        }
    }

    // MARK: - Timeline Editing & Cut Edges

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
        seek(toMS: edgeMS, immediateFrame: true)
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
    }

    func updateCutEdgeDrag(toMS ms: Int64) {
        guard let edge = selectedCutEdge else { return }
        if let updated = model.moveCutEdge(cutIndex: edge.cutIndex, isEnd: edge.isEnd, toMS: ms, recordUndo: false) {
            currentMS = updated
            player.seekExact(toMS: updated, keepPaused: true)
            requestStillFrame(atMS: updated, immediate: false)
        }
    }

    func endCutEdgeDrag() {
        guard let edge = selectedCutEdge else { return }
        let edgeMS = model.removeRanges.indices.contains(edge.cutIndex)
            ? (edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS)
            : currentMS
        model.normalizeCutsAfterEdit()
        // Re-locate edge after potential merge
        if let idx = model.removeRanges.firstIndex(where: { $0.startMS == edgeMS || $0.endMS == edgeMS }) {
            let isEnd = model.removeRanges[idx].endMS == edgeMS
            selectedCutEdge = StudioSelectedCutEdge(cutIndex: idx, isEnd: isEnd)
            loadCutEdgePairFrames(atMS: edgeMS)
        } else {
            selectedCutEdge = nil
        }
        markEditedAndScheduleSave()
    }

    func nudgeSelectedCutEdge(direction: Int) {
        guard let edge = selectedCutEdge,
              model.removeRanges.indices.contains(edge.cutIndex),
              let api, let project, let source
        else { return }

        let gen = sessionGeneration
        let currentEdgeMS = edge.isEnd
            ? model.removeRanges[edge.cutIndex].endMS
            : model.removeRanges[edge.cutIndex].startMS

        frameStepTask?.cancel()
        frameStepTask = Task { [weak self] in
            guard let self else { return }
            do {
                let pos = try await api.navigateVideoEditFrame(
                    projectID: project.id,
                    videoID: source.videoID,
                    sourceVersion: self.sourceVersion,
                    atMS: currentEdgeMS,
                    direction: direction
                )
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                guard let liveEdge = self.selectedCutEdge,
                      self.model.removeRanges.indices.contains(liveEdge.cutIndex) else { return }
                if let moved = self.model.moveCutEdge(
                    cutIndex: liveEdge.cutIndex,
                    isEnd: liveEdge.isEnd,
                    toMS: pos.atMS,
                    recordUndo: true
                ) {
                    self.seek(toMS: moved, immediateFrame: true)
                    self.ensureTimeVisible(moved)
                    self.loadCutEdgePairFrames(atMS: moved)
                    self.markEditedAndScheduleSave()
                }
            } catch {
                // Keep existing boundary on error
            }
        }
    }

    func zoomToSelectedCutEdge() {
        guard let edge = selectedCutEdge,
              model.removeRanges.indices.contains(edge.cutIndex) else { return }
        let edgeMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
        model.viewport.zoomToTime(edgeMS, spanMS: max(model.viewport.minSpanMS, 1000))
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
            requestStillFrame(atMS: currentMS, immediate: true)
        }
    }

    func updateCropMove(from base: StudioCropRect, deltaX: Int, deltaY: Int) {
        model.moveCrop(from: base, deltaX: deltaX, deltaY: deltaY)
    }

    func updateCropResize(from base: StudioCropRect, handle: StudioCropHandle, deltaX: Int, deltaY: Int) {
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
            requestStillFrame(atMS: currentMS, immediate: true)
        }
    }

    func nudgeSelectedCropEdge(dxSteps: Int, dySteps: Int) {
        guard let handle = selectedCropHandle else { return }
        let before = model.cropRect
        model.nudgeCropEdge(handle: handle, dxSteps: dxSteps, dySteps: dySteps)
        if model.cropRect != before {
            markEditedAndScheduleSave()
        }
    }

    func applyAspectRatio(_ ratio: StudioCropAspectRatio) {
        model.applyAspectRatio(ratio)
        markEditedAndScheduleSave()
    }

    func resetCropToFullFrame() {
        selectedCropHandle = nil
        model.resetCropToFullFrame()
        markEditedAndScheduleSave()
    }

    // MARK: - Undo / Redo

    func undo() {
        selectedCutEdge = nil
        pendingTimelineSelection = nil
        if model.undo() {
            markEditedAndScheduleSave()
        }
    }

    func redo() {
        selectedCutEdge = nil
        pendingTimelineSelection = nil
        if model.redo() {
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
        seek(toMS: boundaryMS, immediateFrame: true)
        requestFilmstrip(immediate: true)
    }

    // MARK: - Detect Black Bars

    func detectBlackBars(toast: @escaping (String, Bool) -> Void) {
        guard !isDetectingCrop, let api, let project, let source else { return }
        let gen = sessionGeneration
        isDetectingCrop = true

        detectCropTask?.cancel()
        detectCropTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if gen == self.sessionGeneration {
                    self.isDetectingCrop = false
                }
            }
            // Flush pending local edits first so expected_revision is current
            await self.flushSavesNow()
            guard gen == self.sessionGeneration, !Task.isCancelled else { return }
            if case .failed = self.saveState {
                toast("请先处理未保存的修改再识别黑边", true)
                return
            }

            do {
                var current = try await api.detectVideoEditCrop(
                    projectID: project.id,
                    expectedRevision: self.serverRevision
                )
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                self.project = current
                self.serverRevision = current.revision

                // Poll while analyzing (also accelerated by SSE)
                let deadline = Date().addingTimeInterval(90)
                while current.status == VideoEditProjectStatus.analyzing && Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(900))
                    guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                    current = try await api.fetchVideoEditProject(id: project.id)
                    guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                    self.project = current
                    self.serverRevision = current.revision
                }

                if let cropResult = current.analysis?.crops.first(where: { $0.videoID == source.videoID }),
                   let detected = cropResult.rect {
                    let next = StudioTimelineModel.clampAndSnapRect(
                        StudioCropRect(x: detected.x, y: detected.y, width: detected.width, height: detected.height),
                        displayWidth: self.model.displayWidth,
                        displayHeight: self.model.displayHeight
                    )
                    if next.isFullFrame(displayWidth: self.model.displayWidth, displayHeight: self.model.displayHeight) {
                        toast("未发现明显黑边，已保持整幅画面", false)
                    } else {
                        self.model.pushUndoSnapshot()
                        self.model.aspectRatio = .free
                        self.model.cropRect = next
                        self.markEditedAndScheduleSave()
                        toast("找到黑边，已框好", false)
                    }
                } else {
                    toast("未识别到可裁剪的黑边", false)
                }
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration else { return }
                if let apiErr = error as? APIError, apiErr.isConflict {
                    self.saveState = .failed(message: "这份剪辑已在别处更新，请重新载入或另存为新草稿", isConflict: true)
                } else {
                    toast("识别黑边失败：\(error.localizedDescription)", true)
                }
            }
        }
    }

    // MARK: - Filmstrip & Still Frames

    private func requestFilmstrip(immediate: Bool) {
        guard let api, let source else { return }
        let gen = sessionGeneration
        let startMS = model.viewport.visibleStartMS
        let endMS = model.viewport.visibleEndMS
        let requestedCount = 16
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
            } catch {
                // Keep previous filmstrip image on transient failure
            }
        }
    }

    private func requestStillFrame(atMS ms: Int64, immediate: Bool) {
        guard let api, let source else { return }
        let gen = sessionGeneration
        let targetMS = max(0, min(model.durationMS, ms))
        let sv = sourceVersion
        if pausedStillMS == targetMS && pausedStillImage != nil { return }

        stillFrameTask?.cancel()
        stillFrameTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(90))
            }
            guard let self, gen == self.sessionGeneration, !Task.isCancelled else { return }
            if let img = await api.loadVideoEditFrame(
                videoID: source.videoID,
                atMS: targetMS,
                width: 1280,
                sourceVersion: sv
            ) {
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                self.pausedStillImage = img
                self.pausedStillMS = targetMS
            }
        }
    }

    private func loadCutEdgePairFrames(atMS edgeMS: Int64) {
        guard let api, let project, let source else { return }
        let gen = sessionGeneration
        let sv = sourceVersion
        isLoadingCutPair = true

        cutPairTask?.cancel()
        cutPairTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if gen == self.sessionGeneration {
                    self.isLoadingCutPair = false
                }
            }
            // Locate exact previous frame via frame-position
            let prevMS: Int64
            if let pos = try? await api.navigateVideoEditFrame(
                projectID: project.id,
                videoID: source.videoID,
                sourceVersion: sv,
                atMS: edgeMS,
                direction: -1
            ) {
                prevMS = pos.atMS
            } else {
                prevMS = max(0, edgeMS - 40)
            }

            guard gen == self.sessionGeneration, !Task.isCancelled else { return }
            async let beforeImg = api.loadVideoEditFrame(videoID: source.videoID, atMS: prevMS, width: 480, sourceVersion: sv)
            async let afterImg = api.loadVideoEditFrame(videoID: source.videoID, atMS: edgeMS, width: 480, sourceVersion: sv)
            let (left, right) = await (beforeImg, afterImg)

            guard gen == self.sessionGeneration, !Task.isCancelled else { return }
            self.cutEdgeBeforeImage = left
            self.cutEdgeAfterImage = right
        }
    }

    // MARK: - Save Pipeline (Debounced 350ms, Single In-Flight, Coalesced Queue)

    private func markEditedAndScheduleSave() {
        hasUserEdited = true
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

    func flushSavesNow() async {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        if saveInFlightTask != nil {
            hasQueuedSaveAfterInFlight = true
            await saveInFlightTask?.value
        } else if hasUserEdited {
            triggerSaveLoop()
            await saveInFlightTask?.value
        }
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

    private func buildCurrentRecipe(publishPolicyOverride: String? = nil) -> EditRecipe {
        var recipe = workingRecipe
        let vid = source?.videoID ?? activeRequest?.videoID ?? 0
        var crop = recipe.crop ?? EditCropRecipe(publishPolicy: nil, items: [])

        if let policy = publishPolicyOverride {
            crop.publishPolicy = policy
        } else if model.hasTimeCuts {
            crop.publishPolicy = VideoEditPublishPolicy.saveCopy
        } else if crop.publishPolicy == nil || crop.publishPolicy?.isEmpty == true {
            crop.publishPolicy = model.canReplaceOriginal
                ? VideoEditPublishPolicy.replaceFull
                : VideoEditPublishPolicy.saveCopy
        }

        let rect = EditCropRect(
            x: model.cropRect.x,
            y: model.cropRect.y,
            width: model.cropRect.width,
            height: model.cropRect.height
        )

        var item: EditCropItem
        if let idx = crop.items.firstIndex(where: { $0.videoID == vid }) {
            item = crop.items[idx]
            item.rect = rect
            item.confirmed = true
            if item.sourceVersion.isEmpty { item.sourceVersion = sourceVersion }
            if model.hasModifiedTime {
                item.range = nil
                item.removeRanges = model.removeRanges.map { EditTimeRange(startMS: $0.startMS, endMS: $0.endMS) }
            }
            crop.items[idx] = item
        } else {
            item = EditCropItem(
                videoID: vid,
                rect: rect,
                sourceVersion: sourceVersion,
                confirmed: true,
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
        tracksOverride: EditTrackChoices? = nil
    ) async -> Bool {
        guard let api, let project else { return false }
        saveState = .saving

        var recipeToSend = buildCurrentRecipe(publishPolicyOverride: publishPolicyOverride)
        if let tracksOverride {
            recipeToSend.tracks = tracksOverride
        }
        let modeToSend = modeOverride ?? workingMode

        do {
            let updated = try await api.updateVideoEditRecipe(
                projectID: project.id,
                expectedRevision: serverRevision,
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
            self.saveState = .saved
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard generation == sessionGeneration else { return false }
            if let apiErr = error as? APIError {
                if apiErr.isTimeout {
                    // Never auto-retry write on timeout: re-read server state first
                    if let latest = await api.reconcileVideoEditAfterTimeout(projectID: project.id),
                       generation == sessionGeneration {
                        self.project = latest
                        self.serverRevision = latest.revision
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

    /// Used by export sheet to commit publish_policy, mode (`precise`/`fast`), or resolved track choices.
    func commitExportOptions(
        publishPolicy: String? = nil,
        mode: String? = nil,
        tracks: EditTrackChoices? = nil
    ) async -> Bool {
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
        return await performSingleSave(
            generation: gen,
            publishPolicyOverride: publishPolicy,
            modeOverride: mode,
            tracksOverride: tracks
        )
    }

    var currentTracks: EditTrackChoices {
        workingRecipe.tracks
    }

    var currentPublishPolicy: String {
        if model.hasTimeCuts {
            return VideoEditPublishPolicy.saveCopy
        }
        let saved = workingRecipe.crop?.publishPolicy ?? ""
        if saved == VideoEditPublishPolicy.saveCopy || saved == VideoEditPublishPolicy.replaceFull {
            return saved
        }
        return model.canReplaceOriginal ? VideoEditPublishPolicy.replaceFull : VideoEditPublishPolicy.saveCopy
    }

    // MARK: - Conflict Recovery: Reload or Duplicate as New Draft

    func reloadFromServer() {
        guard let req = activeRequest, let api else { return }
        open(request: StudioEditorRequest(videoID: req.videoID, projectID: project?.id ?? req.projectID, title: req.title), api: api, profile: activeProfile)
    }

    func saveAsNewDraft(toast: @escaping (String, Bool) -> Void) {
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
                    toast("已另存为新草稿", false)
                }
            } catch {
                guard gen == self.sessionGeneration else { return }
                self.saveState = .failed(message: "另存新草稿失败：\(error.localizedDescription)", isConflict: false)
                toast("另存新草稿失败：\(error.localizedDescription)", true)
            }
        }
    }

    // MARK: - Clean Exit (Wait for Save, Delete Untouched Empty Draft)

    func closeCleanly(onFinished: @escaping () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        player.pause()

        let shouldDeleteEmptyDraft = created && !hasUserEdited && !model.hasExportableEdits
        let deleteProjectID = project?.id
        let apiRef = api

        Task { [weak self] in
            guard let self else { return }
            if !shouldDeleteEmptyDraft {
                await self.flushSavesNow()
            } else if let deleteProjectID, let apiRef {
                self.saveDebounceTask?.cancel()
                try? await apiRef.deleteVideoEditProject(id: deleteProjectID)
            }
            self.cancelAllTasks()
            self.player.shutdown()
            onFinished()
        }
    }

    func handleVideoEditSSE(_ event: VideoEditStateEvent) {
        guard let project, event.projectID == project.id else { return }
        if isDetectingCrop && event.status != VideoEditProjectStatus.analyzing {
            // Detect crop poll loop will pick up final result on next tick
        }
    }

    func shutdownImmediately() {
        sessionGeneration += 1
        cancelAllTasks()
        player.shutdown()
    }

    private func cancelAllTasks() {
        openTask?.cancel(); openTask = nil
        saveDebounceTask?.cancel(); saveDebounceTask = nil
        saveInFlightTask?.cancel(); saveInFlightTask = nil
        filmstripTask?.cancel(); filmstripTask = nil
        suggestionsTask?.cancel(); suggestionsTask = nil
        stillFrameTask?.cancel(); stillFrameTask = nil
        cutPairTask?.cancel(); cutPairTask = nil
        frameStepTask?.cancel(); frameStepTask = nil
        detectCropTask?.cancel(); detectCropTask = nil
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
