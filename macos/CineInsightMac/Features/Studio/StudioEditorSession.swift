import AppKit
import Foundation
import Observation

enum StudioSaveFailureDecision: Equatable, Sendable {
    case retry
    case discard
}

/// Modal failure prompt shown when a window-close background save fails (non-conflict or conflict-duplicate failure).
/// Uses the same NSAlert pattern as `AppDelegate.applicationShouldTerminate`, and is injectable for tests.
@MainActor
enum StudioWindowCloseAlertPresenter {
    static var presentFailure: @MainActor (_ reason: String) -> StudioSaveFailureDecision = { reason in
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "刚才的修改没有保存"
        alert.informativeText = reason.isEmpty
            ? "保存剪辑草稿时出现问题。你可以重试保存，或放弃刚才未保存的修改。"
            : "\(reason)\n\n你可以重试保存，或放弃刚才未保存的修改。"
        alert.addButton(withTitle: "重试")
        alert.addButton(withTitle: "放弃修改")
        return alert.runModal() == .alertFirstButtonReturn ? .retry : .discard
    }
}

/// Tracks in-flight window-close save drains so reopening the same draft, switching server,
/// or quitting the app waits for the previous session's save (and any failure prompt) to settle before proceeding.
@MainActor
final class StudioPendingSaveRegistry {
    static let shared = StudioPendingSaveRegistry()

    private struct Entry {
        let id: UUID
        let videoID: Int
        let projectID: Int?
        let task: Task<Void, Never>
    }

    private var entries: [Entry] = []

    var hasPendingDrains: Bool { !entries.isEmpty }

    func register(id: UUID, videoID: Int, projectID: Int?, task: Task<Void, Never>) {
        entries.append(Entry(id: id, videoID: videoID, projectID: projectID, task: task))
    }

    func unregister(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    func waitForPendingDrains(videoID: Int, projectID: Int?) async {
        while true {
            let matching = entries.filter { entry in
                entry.videoID == videoID ||
                (projectID != nil && entry.projectID == projectID)
            }
            guard !matching.isEmpty else { return }
            for entry in matching {
                await entry.task.value
            }
        }
    }

    func waitForAllPendingDrains() async {
        while !entries.isEmpty {
            let snapshot = entries
            for entry in snapshot {
                await entry.task.value
            }
        }
    }
}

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
    private(set) var framePositionCache: StudioFramePositionCache = .empty
    private(set) var cutEdgeBeforeImage: NSImage?
    private(set) var cutEdgeAfterImage: NSImage?
    private(set) var cutEdgeBeforeUnavailable: Bool = false
    private(set) var cutEdgeAfterUnavailable: Bool = false
    private(set) var isLoadingCutPair: Bool = false

    // Cut suggestions
    private(set) var rawSuggestions: [VideoEditCutSuggestion] = []
    private(set) var dismissedSuggestionKinds: Set<String> = []

    // Black-bar detection
    private(set) var isDetectingCrop: Bool = false
    private(set) var isCancellingDetectCrop: Bool = false

    // Save pipeline, conflict/close guard & source-changed guard
    private(set) var saveCoordinator = StudioSaveCoordinatorState()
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

    // Registered task handles paired with per-task generation tokens (Rule 5)
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var openTaskToken: Int = 0
    @ObservationIgnored private var playerLoadTask: Task<Void, Never>?
    @ObservationIgnored private var playerLoadTaskToken: Int = 0
    @ObservationIgnored private var saveDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var saveDebounceTaskToken: Int = 0
    @ObservationIgnored private var saveInFlightTask: Task<Void, Never>?
    @ObservationIgnored private var saveInFlightTaskToken: Int = 0
    @ObservationIgnored private var filmstripTask: Task<Void, Never>?
    @ObservationIgnored private var filmstripTaskToken: Int = 0
    @ObservationIgnored private var suggestionsTask: Task<Void, Never>?
    @ObservationIgnored private var suggestionsTaskToken: Int = 0
    @ObservationIgnored private var stillFrameTask: Task<Void, Never>?
    @ObservationIgnored private var stillFrameGeneration: Int = 0
    @ObservationIgnored private var cutPairTask: Task<Void, Never>?
    @ObservationIgnored private var cutPairGeneration: Int = 0
    @ObservationIgnored private var frameStepTask: Task<Void, Never>?
    @ObservationIgnored private var frameStepTaskToken: Int = 0
    @ObservationIgnored private var framePrefetchTask: Task<Void, Never>?
    @ObservationIgnored private var framePrefetchTaskToken: Int = 0
    @ObservationIgnored private var detectCropTask: Task<Void, Never>?
    @ObservationIgnored private var detectCropTaskToken: Int = 0
    @ObservationIgnored private var sourceRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var sourceRefreshTaskToken: Int = 0

    // Serial accumulated frame-stepping state (Items 3 & 4)
    private enum FrameStepTarget: Equatable {
        case playhead
        case cutEdge(StudioSelectedCutEdge)
    }
    @ObservationIgnored private var pendingStepTarget: FrameStepTarget?
    @ObservationIgnored private var frameStepQueue = StudioFrameStepQueue()

    // Drag gesture commit transactions (Item 2: decide commit/unchanged strictly by final model diff)
    @ObservationIgnored private var activeCropDragTransaction: StudioDragTransaction?
    @ObservationIgnored private var activeCutEdgeDragTransaction: StudioDragTransaction?

    // Detect-crop coordination (Rule 4)
    @ObservationIgnored private var userEditedCropDuringDetection: Bool = false
    @ObservationIgnored private var detectCropSSEWakeup: Bool = false

    // Pending close continuation when save fails/conflicts on exit
    @ObservationIgnored private var pendingCloseCallback: (() -> Void)?
    // Guards against duplicate drain/delete after clean exit (back / export / quit / switch profile)
    @ObservationIgnored private(set) var isTerminated: Bool = false
    @ObservationIgnored private var hasStartedDisappearDrain: Bool = false

    /// Rule 1: Only expose paused still image when it matches the current playhead position.
    var currentStillImage: NSImage? {
        guard let img = pausedStillImage, pausedStillMS == currentMS else { return nil }
        return img
    }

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
        !isDetectingCrop &&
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
        guard let src = source, model.durationMS > 0 else { return 0 }
        let effectiveMode = (model.isFullFrame && model.hasTimeCuts && workingMode == VideoEditMode.fast)
            ? VideoEditMode.fast
            : VideoEditMode.precise
        return StudioTimelineModel.estimatedOutputBytes(
            sourceSize: src.size,
            durationMS: model.durationMS,
            keptDurationMS: model.keptDurationMS,
            videoBitRate: src.video?.bitRate ?? 0,
            audioChannels: src.audio.map(\.channels),
            mode: effectiveMode
        )
    }

    var hasPendingUnsavedWork: Bool {
        !saveCoordinator.canCloseWithoutPrompt || saveDebounceTask != nil || saveInFlightTask != nil || isDetectingCrop
    }

    var isUntouchedEmptyDraft: Bool {
        created && !hasUserEdited && !model.hasExportableEdits && sourceChangedNotice == nil
    }

    // MARK: - Open & Switch Video

    /// Starts `open(...)` unless this session is already opening or has already opened the same request.
    func openIfNeeded(request: StudioEditorRequest, api: APIClient, profile: ServerProfile) {
        if activeRequest?.id == request.id,
           !isTerminated,
           (openTask != nil || (!isOpening && openError == nil && project != nil)) {
            return
        }
        open(request: request, api: api, profile: profile)
    }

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
        isTerminated = false
        hasStartedDisappearDrain = false
        project = nil
        source = nil
        created = false
        serverRevision = 0
        hasUserEdited = false
        saveCoordinator.resetClean()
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
        framePositionCache.clear()
        cutEdgeBeforeImage = nil
        cutEdgeAfterImage = nil
        cutEdgeBeforeUnavailable = false
        cutEdgeAfterUnavailable = false
        isLoadingCutPair = false
        brightenDark = false
        previewResultOnly = false
        isDetectingCrop = false
        isCancellingDetectCrop = false
        userEditedCropDuringDetection = false
        pendingStepTarget = nil
        frameStepQueue.clearAll()
        activeCropDragTransaction = nil
        activeCutEdgeDragTransaction = nil
        showExportSheet = false

        player.shutdown()

        openTaskToken += 1
        let token = openTaskToken
        openTask = Task { [weak self] in
            defer {
                if let self, self.openTaskToken == token {
                    self.openTask = nil
                }
            }
            await self?.performOpen(request: request, api: api, profile: profile, generation: gen)
        }
    }

    private func performOpen(
        request: StudioEditorRequest,
        api: APIClient,
        profile: ServerProfile,
        generation: Int
    ) async {
        // Wait for any window-close background save of the same draft to finish before loading from server
        await StudioPendingSaveRegistry.shared.waitForPendingDrains(
            videoID: request.videoID,
            projectID: request.projectID
        )
        guard generation == sessionGeneration, !Task.isCancelled else { return }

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

            let storedSV = cropItem?.sourceVersion ?? ""
            let mismatchNotice: StudioSourceChangedNotice?
            if !storedSV.isEmpty && !resolvedSource.sourceVersion.isEmpty && storedSV != resolvedSource.sourceVersion {
                mismatchNotice = StudioSourceChangedNotice(oldSourceVersion: storedSV, newSource: resolvedSource)
            } else {
                mismatchNotice = nil
            }

            self.project = resolvedProject
            self.source = resolvedSource
            self.created = resolvedCreated
            self.serverRevision = resolvedProject.revision
            self.workingRecipe = resolvedProject.recipe
            self.workingMode = resolvedProject.mode.isEmpty ? VideoEditMode.precise : resolvedProject.mode
            self.workingTitle = resolvedProject.title
            self.sourceChangedNotice = mismatchNotice
            if mismatchNotice != nil {
                self.saveCoordinator.suspendAutoSave()
            }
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

            self.player.removeRangesProvider = { [weak self] in
                self?.model.removeRanges ?? []
            }
            self.player.onPositionChanged = { [weak self] ms in
                guard let self, generation == self.sessionGeneration else { return }
                self.currentMS = ms
            }

            self.startPlayerLoad(videoID: request.videoID, initialMS: initialSeek, durationMS: durMS, api: api, profile: profile, generation: generation)
            self.requestPausedStillFrame(atMS: initialSeek)
            self.requestFilmstrip(immediate: true)
            self.startBackgroundCutSuggestions(videoID: request.videoID, generation: generation)
        } catch is CancellationError {
            // Never leave an active visible session stuck forever in loading state if openTask was cancelled unexpectedly.
            if generation == sessionGeneration && !isTerminated {
                self.openError = "载入已中断，请点击重试"
                self.isOpening = false
            }
            return
        } catch {
            guard generation == sessionGeneration else { return }
            self.openError = error.localizedDescription
            self.isOpening = false
        }
    }

    private func startPlayerLoad(
        videoID: Int,
        initialMS: Int64,
        durationMS: Int64,
        api: APIClient,
        profile: ServerProfile,
        generation: Int
    ) {
        playerLoadTask?.cancel()
        playerLoadTaskToken += 1
        let token = playerLoadTaskToken
        playerLoadTask = Task { [weak self] in
            defer {
                if let self, self.playerLoadTaskToken == token {
                    self.playerLoadTask = nil
                }
            }
            guard let self, generation == self.sessionGeneration, !Task.isCancelled else { return }
            await self.player.load(
                videoID: videoID,
                initialMS: initialMS,
                durationMS: durationMS,
                api: api,
                profile: profile
            )
        }
    }

    // MARK: - Source File Changed Handling (Rules A.4 & 9)

    func acceptNewSourceFile() {
        guard let notice = sourceChangedNotice else { return }
        let newSrc = notice.newSource
        let dispW = max(2, newSrc.displayWidth > 0 ? newSrc.displayWidth : model.displayWidth)
        let dispH = max(2, newSrc.displayHeight > 0 ? newSrc.displayHeight : model.displayHeight)
        let durMS = max(1, newSrc.durationMS)
        let fps = Self.parseFrameRate(newSrc.video?.frameRate)

        // Cancel stale media/frame tasks and IMMEDIATELY clear old filmstrip, stills & frame catalogs (Rule 9)
        filmstripTask?.cancel(); filmstripTask = nil
        stillFrameTask?.cancel(); stillFrameTask = nil
        cutPairTask?.cancel(); cutPairTask = nil
        frameStepTask?.cancel(); frameStepTask = nil
        framePrefetchTask?.cancel(); framePrefetchTask = nil
        suggestionsTask?.cancel(); suggestionsTask = nil
        pendingStepTarget = nil
        frameStepQueue.clearAll()
        activeCropDragTransaction = nil
        activeCutEdgeDragTransaction = nil

        filmstrip = nil
        frameCatalog = .empty
        framePositionCache.clear()
        pausedStillImage = nil
        pausedStillPixelSize = .zero
        pausedStillMS = -1
        cutEdgeBeforeImage = nil
        cutEdgeAfterImage = nil
        cutEdgeBeforeUnavailable = false
        cutEdgeAfterUnavailable = false
        rawSuggestions = []
        dismissedSuggestionKinds = []

        source = newSrc
        if var crop = workingRecipe.crop, !crop.items.isEmpty {
            crop.items[0].sourceVersion = newSrc.sourceVersion
            workingRecipe.crop = crop
        }
        model = model.adaptedToNewSource(displayWidth: dispW, displayHeight: dispH, durationMS: durMS, frameRate: fps)
        sourceChangedNotice = nil
        _ = saveCoordinator.resumeAutoSave()
        selectedCropHandle = nil
        selectedCutEdge = nil
        selectedCutIndex = nil
        pendingTimelineSelection = nil
        currentMS = min(durMS, currentMS)

        if let api {
            let gen = sessionGeneration
            startPlayerLoad(videoID: newSrc.videoID, initialMS: currentMS, durationMS: durMS, api: api, profile: activeProfile, generation: gen)
            startBackgroundCutSuggestions(videoID: newSrc.videoID, generation: gen)
        }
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
        sourceRefreshTaskToken += 1
        let token = sourceRefreshTaskToken
        sourceRefreshTask = Task { [weak self] in
            defer {
                if let self, self.sourceRefreshTaskToken == token {
                    self.sourceRefreshTask = nil
                }
            }
            guard let self else { return }
            if let opened = try? await api.openVideoEdit(videoID: videoID) {
                guard gen == self.sessionGeneration, !Task.isCancelled else { return }
                self.sourceChangedNotice = StudioSourceChangedNotice(oldSourceVersion: oldSV, newSource: opened.source)
                self.saveCoordinator.suspendAutoSave()
                self.showExportSheet = false
            } else if let currentSrc = self.source, gen == self.sessionGeneration {
                self.sourceChangedNotice = StudioSourceChangedNotice(oldSourceVersion: oldSV, newSource: currentSrc)
                self.saveCoordinator.suspendAutoSave()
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
            stillFrameGeneration += 1
            player.play()
        }
    }

    /// Seeks playback head. Pass `fetchStill: false` while dragging to reveal live player frames without spamming `/still`.
    func seek(toMS ms: Int64, fetchStill: Bool) {
        let clamped = max(0, min(model.durationMS, ms))
        currentMS = clamped
        player.seekExact(toMS: clamped, keepPaused: true)
        if fetchStill {
            requestPausedStillFrame(atMS: clamped)
        } else {
            stillFrameTask?.cancel()
            stillFrameGeneration += 1
        }
    }

    // MARK: - Frame Stepping with 18s Cache, Prefetch, Repeat-Only KeyUp Clear & Immediate Cut Dirtying (Items 3 & 4)

    func stepFrame(direction: Int, isRepeat: Bool = false) {
        guard direction != 0 else { return }
        player.pause()
        enqueueFrameStep(target: .playhead, direction: direction, isRepeat: isRepeat)
    }

    func nudgeSelectedCutEdge(direction: Int, isRepeat: Bool = false) {
        guard direction != 0, let edge = selectedCutEdge, model.removeRanges.indices.contains(edge.cutIndex) else { return }
        player.pause()
        enqueueFrameStep(target: .cutEdge(edge), direction: direction, isRepeat: isRepeat)
    }

    /// Item 3: On arrow keyUp, clear ONLY unexecuted auto-repeat steps; discrete tap steps always complete.
    func clearRepeatFrameSteps() {
        frameStepQueue.clearRepeatStepsOnKeyUp()
    }

    private func enqueueFrameStep(target: FrameStepTarget, direction: Int, isRepeat: Bool) {
        if pendingStepTarget == target {
            frameStepQueue.enqueue(direction: direction, isRepeat: isRepeat)
        } else {
            frameStepTask?.cancel()
            frameStepTask = nil
            pendingStepTarget = target
            frameStepQueue.clearAll()
            frameStepQueue.enqueue(direction: direction, isRepeat: isRepeat)
        }

        if frameStepTask == nil {
            let gen = sessionGeneration
            frameStepTaskToken += 1
            let token = frameStepTaskToken
            frameStepTask = Task { [weak self] in
                defer {
                    if let self, self.frameStepTaskToken == token {
                        self.frameStepTask = nil
                    }
                }
                await self?.runFrameStepDrain(generation: gen, taskToken: token)
            }
        }
    }

    private func runFrameStepDrain(generation: Int, taskToken: Int) async {
        var movedCutEdge = false
        var finalMS = currentMS

        drainLoop: while generation == sessionGeneration && frameStepTaskToken == taskToken && !Task.isCancelled {
            guard let target = pendingStepTarget, !frameStepQueue.isEmpty else { break }
            let steps = frameStepQueue.totalPendingSteps
            guard steps != 0 else {
                frameStepQueue.clearAll()
                break
            }
            let dir = steps > 0 ? 1 : -1

            let anchorMS: Int64
            switch target {
            case .playhead:
                anchorMS = currentMS
            case .cutEdge(let edge):
                guard model.removeRanges.indices.contains(edge.cutIndex) else {
                    frameStepQueue.clearAll()
                    break drainLoop
                }
                anchorMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
            }

            // Fast path 1: independent 18s frame-position cache
            if let localTargetMS = stepInLocalCaches(from: anchorMS, steps: steps) {
                _ = frameStepQueue.consume(maxSteps: abs(steps))
                if applySteppedPosition(localTargetMS, for: target, recordUndo: !movedCutEdge) {
                    if case .cutEdge = target { movedCutEdge = true }
                    finalMS = localTargetMS
                }
                maybePrefetchFrameWindow(aroundMS: localTargetMS, direction: dir, generation: generation)
                continue
            }

            // Fast path 2: if multi-step exits cache, consume 1 local step while still inside cache
            if abs(steps) > 1, let singleLocalMS = stepInLocalCaches(from: anchorMS, steps: dir) {
                _ = frameStepQueue.consume(maxSteps: 1)
                if applySteppedPosition(singleLocalMS, for: target, recordUndo: !movedCutEdge) {
                    if case .cutEdge = target { movedCutEdge = true }
                    finalMS = singleLocalMS
                }
                maybePrefetchFrameWindow(aroundMS: singleLocalMS, direction: dir, generation: generation)
                continue
            }

            // Server path: consume 1 step serially per request, clamping at_ms <= duration - 1
            _ = frameStepQueue.consume(maxSteps: 1)

            guard let api, let project, let source else {
                frameStepQueue.clearAll()
                break
            }

            let requestAtMS = StudioTimelineModel.clampedFramePositionRequestMS(anchorMS, durationMS: model.durationMS)

            do {
                let pos = try await api.navigateVideoEditFrame(
                    projectID: project.id,
                    videoID: source.videoID,
                    sourceVersion: recipeSourceVersion,
                    atMS: requestAtMS,
                    direction: dir
                )
                guard generation == sessionGeneration, frameStepTaskToken == taskToken, !Task.isCancelled else { return }
                ingestFramePositionWindow(pos)
                if applySteppedPosition(pos.atMS, for: target, recordUndo: !movedCutEdge) {
                    if case .cutEdge = target { movedCutEdge = true }
                    finalMS = pos.atMS
                }
                maybePrefetchFrameWindow(aroundMS: pos.atMS, direction: dir, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                guard generation == sessionGeneration else { return }
                _ = handlePossibleSourceChanged(error)
                frameStepQueue.clearAll()
                break
            }
        }

        guard generation == sessionGeneration, frameStepTaskToken == taskToken, !Task.isCancelled else { return }
        ensureTimeVisible(finalMS)
        // Fetch full still frame & cut-pair frames ONLY after stepping stops
        requestPausedStillFrame(atMS: finalMS)
        if movedCutEdge {
            if let edge = selectedCutEdge, model.removeRanges.indices.contains(edge.cutIndex) {
                let edgeMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
                loadCutEdgePairFrames(atMS: edgeMS)
            }
        }
    }

    private func stepInLocalCaches(from anchorMS: Int64, steps: Int) -> Int64? {
        if let hit = framePositionCache.stepFrame(from: anchorMS, steps: steps) {
            return hit
        }
        return frameCatalog.stepFrame(from: anchorMS, steps: steps)
    }

    private func ingestFramePositionWindow(_ pos: EditFramePosition) {
        guard let ws = pos.windowStartMS,
              let we = pos.windowEndMS,
              let times = pos.frameTimesMS,
              !times.isEmpty
        else { return }
        framePositionCache.update(windowStartMS: ws, windowEndMS: we, frameTimesMS: times)
    }

    private func maybePrefetchFrameWindow(aroundMS ms: Int64, direction: Int, generation: Int) {
        guard framePrefetchTask == nil,
              framePositionCache.needsPrefetch(atMS: ms, direction: direction, durationMS: model.durationMS),
              let api, let project, let source
        else { return }

        let targetMS = StudioTimelineModel.clampedFramePositionRequestMS(ms, durationMS: model.durationMS)
        framePrefetchTaskToken += 1
        let token = framePrefetchTaskToken
        framePrefetchTask = Task { [weak self] in
            defer {
                if let self, self.framePrefetchTaskToken == token {
                    self.framePrefetchTask = nil
                }
            }
            guard let self else { return }
            do {
                let pos = try await api.navigateVideoEditFrame(
                    projectID: project.id,
                    videoID: source.videoID,
                    sourceVersion: self.recipeSourceVersion,
                    atMS: targetMS,
                    direction: 0
                )
                guard generation == self.sessionGeneration, !Task.isCancelled else { return }
                self.ingestFramePositionWindow(pos)
            } catch {
                // Silent prefetch failure; next step falls back to direct request
            }
        }
    }

    @discardableResult
    private func applySteppedPosition(_ ms: Int64, for target: FrameStepTarget, recordUndo: Bool) -> Bool {
        let clamped = max(0, min(model.durationMS, ms))
        stillFrameTask?.cancel()
        stillFrameGeneration += 1
        switch target {
        case .playhead:
            currentMS = clamped
            player.seekExact(toMS: clamped, keepPaused: true)
            return true
        case .cutEdge(let edge):
            guard model.removeRanges.indices.contains(edge.cutIndex) else { return false }
            let before = model.removeRanges
            if let moved = model.moveCutEdge(
                cutIndex: edge.cutIndex,
                isEnd: edge.isEnd,
                toMS: clamped,
                recordUndo: recordUndo
            ) {
                currentMS = moved
                player.seekExact(toMS: moved, keepPaused: true)
                // Item 4: Immediately mark edited on every real cut-edge move so cancellation/exit never drops it
                if model.removeRanges != before {
                    markEditedAndScheduleSave()
                    return true
                }
                return false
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
        // Item 3: Pan viewport (preserving current zoom level) when the selected cut edge lies outside view
        ensureTimeVisible(edgeMS)
        seek(toMS: edgeMS, fetchStill: true)
        loadCutEdgePairFrames(atMS: edgeMS)
    }

    func clearCutEdgeSelection() {
        selectedCutEdge = nil
        cutPairTask?.cancel()
        cutPairTask = nil
        cutPairGeneration += 1
        isLoadingCutPair = false
    }

    func beginCutEdgeDrag(cutIndex: Int, isEnd: Bool) {
        guard model.removeRanges.indices.contains(cutIndex) else { return }
        player.pause()
        activeCutEdgeDragTransaction = StudioDragTransaction(initialSnapshot: model.currentSnapshot)
        selectedCropHandle = nil
        selectedCutIndex = nil
        pendingTimelineSelection = nil
        selectedCutEdge = StudioSelectedCutEdge(cutIndex: cutIndex, isEnd: isEnd)
        stillFrameTask?.cancel()
        stillFrameGeneration += 1
    }

    func updateCutEdgeDrag(toMS ms: Int64) {
        guard let edge = selectedCutEdge else { return }
        if let updated = model.moveCutEdge(cutIndex: edge.cutIndex, isEnd: edge.isEnd, toMS: ms, recordUndo: false) {
            activeCutEdgeDragTransaction?.observeCurrent(model.currentSnapshot)
            currentMS = updated
            player.seekExact(toMS: updated, keepPaused: true)
        }
    }

    func cancelCutEdgeDragWithoutChange() {
        if let tx = activeCutEdgeDragTransaction {
            _ = tx.finish(model: &model)
            activeCutEdgeDragTransaction = nil
        }
    }

    @discardableResult
    func endCutEdgeDrag() -> StudioDragCommitOutcome {
        guard let edge = selectedCutEdge else {
            activeCutEdgeDragTransaction = nil
            return .unchanged
        }
        let edgeMS = model.removeRanges.indices.contains(edge.cutIndex)
            ? (edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS)
            : currentMS
        model.normalizeCutsAfterEdit()

        let outcome: StudioDragCommitOutcome
        if let tx = activeCutEdgeDragTransaction {
            activeCutEdgeDragTransaction = nil
            outcome = tx.finish(model: &model)
        } else {
            outcome = .unchanged
        }

        if outcome == .committedChange {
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
        return outcome
    }

    func zoomToSelectedCutEdge() {
        guard let edge = selectedCutEdge,
              model.removeRanges.indices.contains(edge.cutIndex) else { return }
        let edgeMS = edge.isEnd ? model.removeRanges[edge.cutIndex].endMS : model.removeRanges[edge.cutIndex].startMS
        model.viewport.zoomToTime(edgeMS, spanMS: model.viewport.minSpanMS)
        requestFilmstrip(immediate: true)
    }

    // MARK: - Crop Editing (Item 2: Commit/Unchanged Strictly by Final Model State)

    func beginCropGesture(handle: StudioCropHandle?) {
        player.pause()
        selectedCutEdge = nil
        selectedCropHandle = handle
        isDraggingCrop = true
        activeCropDragTransaction = StudioDragTransaction(initialSnapshot: model.currentSnapshot)
        if currentStillImage == nil {
            requestPausedStillFrame(atMS: currentMS)
        }
    }

    func updateCropMove(from base: StudioCropRect, deltaX: Int, deltaY: Int) {
        let before = model.cropRect
        model.moveCrop(from: base, deltaX: deltaX, deltaY: deltaY)
        if model.cropRect != before {
            activeCropDragTransaction?.observeCurrent(model.currentSnapshot)
            if isDetectingCrop { userEditedCropDuringDetection = true }
        }
    }

    func updateCropResize(from base: StudioCropRect, handle: StudioCropHandle, deltaX: Int, deltaY: Int) {
        let before = model.cropRect
        model.resizeCrop(from: base, handle: handle, deltaX: deltaX, deltaY: deltaY)
        if model.cropRect != before {
            activeCropDragTransaction?.observeCurrent(model.currentSnapshot)
            if isDetectingCrop { userEditedCropDuringDetection = true }
        }
    }

    func cancelCropGestureWithoutChange() {
        isDraggingCrop = false
        if let tx = activeCropDragTransaction {
            _ = tx.finish(model: &model)
            activeCropDragTransaction = nil
        }
    }

    @discardableResult
    func endCropGesture() -> StudioDragCommitOutcome {
        isDraggingCrop = false
        let outcome: StudioDragCommitOutcome
        if let tx = activeCropDragTransaction {
            activeCropDragTransaction = nil
            outcome = tx.finish(model: &model)
        } else {
            outcome = .unchanged
        }
        if outcome == .committedChange {
            markEditedAndScheduleSave()
        }
        return outcome
    }

    func selectCropHandle(_ handle: StudioCropHandle?) {
        selectedCutEdge = nil
        selectedCropHandle = handle
        if handle != nil && currentStillImage == nil {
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
        suggestionsTaskToken += 1
        let token = suggestionsTaskToken
        suggestionsTask = Task { [weak self] in
            defer {
                if let self, self.suggestionsTaskToken == token {
                    self.suggestionsTask = nil
                }
            }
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

    // MARK: - Detect Black Bars (Rule 4: immediate suspend, cancel server on timeout/user cancel/exit)

    func detectBlackBars(toast: @escaping (String, Bool) -> Void) {
        guard !isDetectingCrop, sourceChangedNotice == nil, let api, let project, let source else { return }
        let gen = sessionGeneration

        // Item 6: Collapse cut-edge comparison panel so it does not cover the bottom black bar result
        clearCutEdgeSelection()

        // Rule 4a: Immediately suspend auto-save & cancel debounce BEFORE any await or confirmed=false PUT
        isDetectingCrop = true
        isCancellingDetectCrop = false
        userEditedCropDuringDetection = false
        detectCropSSEWakeup = false
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        saveCoordinator.suspendAutoSave()

        detectCropTask?.cancel()
        detectCropTaskToken += 1
        let token = detectCropTaskToken
        detectCropTask = Task { [weak self] in
            defer {
                if let self, self.detectCropTaskToken == token {
                    self.detectCropTask = nil
                }
            }
            guard let self else { return }

            // Step 1: Wait for any in-flight PUT, then save with confirmed=false on the single serial channel
            let preSaved = await self.performSerializedSpecialSave(
                generation: gen,
                confirmedOverride: false
            )
            guard gen == self.sessionGeneration, self.detectCropTaskToken == token, !Task.isCancelled else {
                if gen == self.sessionGeneration {
                    self.finishDetectionAndResumeSaves()
                }
                return
            }
            guard preSaved else {
                self.finishDetectionAndResumeSaves()
                toast("请先处理未保存的修改再识别黑边", true)
                return
            }

            do {
                var current = try await api.detectVideoEditCrop(
                    projectID: project.id,
                    expectedRevision: self.serverRevision
                )
                guard gen == self.sessionGeneration, self.detectCropTaskToken == token, !Task.isCancelled else { return }
                self.project = current
                self.serverRevision = current.revision

                let deadline = Date().addingTimeInterval(90)
                while current.status == VideoEditProjectStatus.analyzing && Date() < deadline {
                    self.detectCropSSEWakeup = false
                    for _ in 0..<9 {
                        if self.detectCropSSEWakeup || Task.isCancelled { break }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    guard gen == self.sessionGeneration, self.detectCropTaskToken == token, !Task.isCancelled else { return }
                    current = try await api.fetchVideoEditProject(id: project.id)
                    guard gen == self.sessionGeneration, self.detectCropTaskToken == token, !Task.isCancelled else { return }
                    self.project = current
                    self.serverRevision = current.revision
                }

                // Rule 4b: On timeout while server is still analyzing, cancel server & confirm exit from analyzing
                if current.status == VideoEditProjectStatus.analyzing {
                    _ = await self.cancelServerAnalysisAndWait(projectID: project.id, generation: gen)
                    guard gen == self.sessionGeneration else { return }
                    self.finishDetectionAndResumeSaves()
                    toast("识别黑边超时，已取消，请稍后重试", true)
                    return
                }

                self.project = current
                self.serverRevision = current.revision
                self.workingRecipe.unknownFields = current.recipe.unknownFields
                self.workingRecipe.tracks = current.recipe.tracks

                let analysisStatus = current.analysis?.status ?? ""
                if analysisStatus == "cancelled" {
                    self.finishDetectionAndResumeSaves()
                    toast("识别黑边已取消", false)
                    return
                }
                if analysisStatus == "failed" {
                    self.finishDetectionAndResumeSaves()
                    let errMsg = current.analysis?.error ?? ""
                    toast(errMsg.isEmpty ? "识别黑边失败，请手动拖动画面框" : "识别黑边失败：\(errMsg)", true)
                    return
                }

                if self.userEditedCropDuringDetection {
                    self.finishDetectionAndResumeSaves()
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
                        self.finishDetectionAndResumeSaves()
                        toast("未发现明显黑边，已保持整幅画面", false)
                    } else {
                        self.model.pushUndoSnapshot()
                        self.model.aspectRatio = .free
                        self.model.cropRect = next
                        self.hasUserEdited = true
                        self.saveCoordinator.markEdited()
                        self.finishDetectionAndResumeSaves()
                        toast("找到黑边，已框好", false)
                    }
                } else {
                    self.finishDetectionAndResumeSaves()
                    toast("未识别到可裁剪的黑边", false)
                }
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.sessionGeneration else { return }
                if self.project?.status == VideoEditProjectStatus.analyzing {
                    _ = await self.cancelServerAnalysisAndWait(projectID: project.id, generation: gen)
                }
                self.finishDetectionAndResumeSaves()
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

    /// Rule 4b: User-triggered cancel button during black-bar detection.
    func cancelDetectBlackBars(toast: @escaping (String, Bool) -> Void) {
        guard isDetectingCrop, !isCancellingDetectCrop else { return }
        isCancellingDetectCrop = true
        let gen = sessionGeneration
        detectCropTask?.cancel()
        detectCropTaskToken += 1
        let projectID = project?.id

        Task { [weak self] in
            guard let self else { return }
            if let projectID {
                _ = await self.cancelServerAnalysisAndWait(projectID: projectID, generation: gen)
            }
            guard gen == self.sessionGeneration else { return }
            self.finishDetectionAndResumeSaves()
            toast("已取消识别黑边", false)
        }
    }

    /// Cancels server-side analyzing and waits until the project leaves `analyzing` before resuming PUTs.
    @discardableResult
    private func cancelServerAnalysisAndWait(projectID: Int, generation: Int) async -> Bool {
        guard let api else { return true }
        try? await api.cancelVideoEdit(projectID: projectID)
        for _ in 0..<20 {
            guard generation == sessionGeneration else { return false }
            if let latest = try? await api.fetchVideoEditProject(id: projectID) {
                guard generation == sessionGeneration else { return false }
                self.project = latest
                self.serverRevision = latest.revision
                if latest.status != VideoEditProjectStatus.analyzing {
                    return true
                }
            }
            detectCropSSEWakeup = false
            for _ in 0..<5 {
                if detectCropSSEWakeup { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        return self.project?.status != VideoEditProjectStatus.analyzing
    }

    private func finishDetectionAndResumeSaves() {
        isDetectingCrop = false
        isCancellingDetectCrop = false
        // Restore confirmed = true in server draft (and flush any local edits made during detection)
        saveCoordinator.markEdited()
        if sourceChangedNotice == nil {
            _ = saveCoordinator.resumeAutoSave()
            scheduleDebouncedSave()
        }
    }

    // MARK: - Filmstrip & Original-Resolution Still Frames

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
        let requestedCount: Int
        if endMS - startMS <= 10_000 && baseCount <= 35 {
            requestedCount = min(40, baseCount + 4)
        } else {
            requestedCount = baseCount
        }
        let tileW = 160

        filmstripTask?.cancel()
        filmstripTaskToken += 1
        let token = filmstripTaskToken
        filmstripTask = Task { [weak self] in
            defer {
                if let self, self.filmstripTaskToken == token {
                    self.filmstripTask = nil
                }
            }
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
            }
        }
    }

    func requestPausedStillFrame(atMS ms: Int64) {
        guard let api, let source else { return }
        let gen = sessionGeneration
        let targetMS = max(0, min(model.durationMS, ms))
        if pausedStillMS == targetMS && pausedStillImage != nil { return }

        stillFrameGeneration += 1
        let reqGen = stillFrameGeneration
        stillFrameTask?.cancel()
        stillFrameTask = Task { [weak self] in
            defer {
                if let self, self.stillFrameGeneration == reqGen {
                    self.stillFrameTask = nil
                }
            }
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

    /// Rule 7: Never guess `edgeMS - 40` if previous real frame cannot be located; mark unavailable instead.
    private func loadCutEdgePairFrames(atMS edgeMS: Int64) {
        guard let api, let project, let source else { return }
        let gen = sessionGeneration
        cutPairGeneration += 1
        let reqGen = cutPairGeneration
        isLoadingCutPair = true
        cutEdgeBeforeImage = nil
        cutEdgeAfterImage = nil
        cutEdgeBeforeUnavailable = false
        cutEdgeAfterUnavailable = false

        let thumbWidth = max(64, min(480, model.displayWidth))

        cutPairTask?.cancel()
        cutPairTask = Task { [weak self] in
            defer {
                if let self, gen == self.sessionGeneration, reqGen == self.cutPairGeneration {
                    self.isLoadingCutPair = false
                    self.cutPairTask = nil
                }
            }
            guard let self else { return }

            let prevMS: Int64?
            if edgeMS <= 0 {
                prevMS = nil
            } else if let localPrev = self.stepInLocalCaches(from: edgeMS, steps: -1), localPrev < edgeMS {
                prevMS = localPrev
            } else {
                let reqAtMS = StudioTimelineModel.clampedFramePositionRequestMS(edgeMS, durationMS: self.model.durationMS)
                if let pos = try? await api.navigateVideoEditFrame(
                    projectID: project.id,
                    videoID: source.videoID,
                    sourceVersion: self.recipeSourceVersion,
                    atMS: reqAtMS,
                    direction: -1
                ) {
                    guard gen == self.sessionGeneration, reqGen == self.cutPairGeneration, !Task.isCancelled else { return }
                    self.ingestFramePositionWindow(pos)
                    prevMS = pos.atMS < edgeMS ? pos.atMS : nil
                } else {
                    prevMS = nil
                }
            }

            guard gen == self.sessionGeneration, reqGen == self.cutPairGeneration, !Task.isCancelled else { return }

            async let beforeStill: VideoEditStillImage? = {
                guard let prevMS else { return nil }
                return try? await api.fetchVideoEditStill(videoID: source.videoID, atMS: prevMS, width: thumbWidth)
            }()
            async let afterStill = try? api.fetchVideoEditStill(videoID: source.videoID, atMS: edgeMS, width: thumbWidth)
            let (left, right) = await (beforeStill, afterStill)

            guard gen == self.sessionGeneration, reqGen == self.cutPairGeneration, !Task.isCancelled else { return }
            self.cutEdgeBeforeImage = left?.image
            self.cutEdgeBeforeUnavailable = (left == nil)
            self.cutEdgeAfterImage = right?.image
            self.cutEdgeAfterUnavailable = (right == nil)
        }
    }

    // MARK: - Single Serial Save Channel Driven by Edit Version (Rule 3)

    private func markEditedAndScheduleSave() {
        hasUserEdited = true
        saveCoordinator.markEdited()
        pendingCloseFailure = nil
        guard !saveCoordinator.isSuspended, sourceChangedNotice == nil else {
            return
        }
        scheduleDebouncedSave()
    }

    private func scheduleDebouncedSave() {
        saveDebounceTask?.cancel()
        saveDebounceTaskToken += 1
        let token = saveDebounceTaskToken
        let gen = sessionGeneration
        saveDebounceTask = Task { [weak self] in
            defer {
                if let self, self.saveDebounceTaskToken == token {
                    self.saveDebounceTask = nil
                }
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, gen == self.sessionGeneration, !Task.isCancelled else { return }
            guard !self.saveCoordinator.isSuspended else { return }
            self.triggerSerialSaveDrain()
        }
    }

    private func waitForInFlightSaveToFinish() async {
        while let inFlight = saveInFlightTask {
            await inFlight.value
        }
    }

    /// Flushes all pending edits (including any edit made mid-PUT before debounce fired) on the single serial channel.
    @discardableResult
    func flushSavesNow() async -> Bool {
        let gen = sessionGeneration
        // Rule 4b: If detecting black bars, cancel server analysis and wait until server leaves analyzing first
        if isDetectingCrop || project?.status == VideoEditProjectStatus.analyzing {
            detectCropTask?.cancel()
            detectCropTaskToken += 1
            if let projectID = project?.id {
                _ = await cancelServerAnalysisAndWait(projectID: projectID, generation: gen)
            }
            isDetectingCrop = false
            isCancellingDetectCrop = false
            if sourceChangedNotice == nil {
                _ = saveCoordinator.resumeAutoSave()
            }
        }

        saveDebounceTask?.cancel()
        saveDebounceTask = nil

        await waitForInFlightSaveToFinish()

        if saveCoordinator.hasUnsavedEdits && !saveCoordinator.isSuspended {
            triggerSerialSaveDrain()
            await waitForInFlightSaveToFinish()
        }

        return saveCoordinator.canCloseWithoutPrompt
    }

    private func triggerSerialSaveDrain() {
        guard saveInFlightTask == nil else { return }
        guard saveCoordinator.needsSave else { return }
        let gen = sessionGeneration
        saveInFlightTaskToken += 1
        let token = saveInFlightTaskToken
        saveInFlightTask = Task { [weak self] in
            defer {
                if let self, self.saveInFlightTaskToken == token {
                    self.saveInFlightTask = nil
                }
            }
            await self?.runSerialSaveDrain(generation: gen, taskToken: token)
        }
    }

    private func runSerialSaveDrain(generation: Int, taskToken: Int) async {
        while generation == sessionGeneration && saveInFlightTaskToken == taskToken && !Task.isCancelled {
            guard !saveCoordinator.isSuspended else { break }
            guard let sentVersion = saveCoordinator.beginSave() else { break }
            let ok = await performSingleSave(generation: generation, sentVersion: sentVersion)
            if !ok { break }
            if !saveCoordinator.hasUnsavedEdits { break }
        }
    }

    /// Runs a special PUT (export options, detect-crop confirmed=false, duplicate-save) on the SAME single serial channel.
    @discardableResult
    private func performSerializedSpecialSave(
        generation: Int,
        publishPolicyOverride: String? = nil,
        modeOverride: String? = nil,
        tracksOverride: EditTrackChoices? = nil,
        confirmedOverride: Bool? = nil
    ) async -> Bool {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        await waitForInFlightSaveToFinish()
        guard generation == sessionGeneration, !Task.isCancelled else { return false }

        saveInFlightTaskToken += 1
        let token = saveInFlightTaskToken
        var resultOK = false

        let task = Task { [weak self] in
            defer {
                if let self, self.saveInFlightTaskToken == token {
                    self.saveInFlightTask = nil
                }
            }
            guard let self, generation == self.sessionGeneration, !Task.isCancelled else { return }
            guard let sentVersion = self.saveCoordinator.beginSave(forceEvenIfClean: true) else { return }
            resultOK = await self.performSingleSave(
                generation: generation,
                sentVersion: sentVersion,
                publishPolicyOverride: publishPolicyOverride,
                modeOverride: modeOverride,
                tracksOverride: tracksOverride,
                confirmedOverride: confirmedOverride
            )
            // If edits arrived during this special save and auto-save isn't suspended, keep draining serially
            if resultOK && !self.saveCoordinator.isSuspended && self.saveCoordinator.hasUnsavedEdits {
                await self.runSerialSaveDrain(generation: generation, taskToken: token)
            }
        }
        saveInFlightTask = task
        await task.value
        return resultOK
    }

    private func buildCurrentRecipe(
        publishPolicyOverride: String? = nil,
        confirmedOverride: Bool? = nil
    ) -> EditRecipe {
        var recipe = workingRecipe
        let vid = source?.videoID ?? activeRequest?.videoID ?? 0
        var crop = recipe.crop ?? EditCropRecipe(publishPolicy: nil, items: [])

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
        sentVersion: UInt64,
        publishPolicyOverride: String? = nil,
        modeOverride: String? = nil,
        tracksOverride: EditTrackChoices? = nil,
        confirmedOverride: Bool? = nil,
        didRetryTimeout: Bool = false
    ) async -> Bool {
        guard let api, let project else {
            saveCoordinator.completeSaveCancelled(sentVersion: sentVersion)
            return false
        }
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
            guard generation == sessionGeneration, !Task.isCancelled else {
                saveCoordinator.completeSaveCancelled(sentVersion: sentVersion)
                return false
            }
            self.project = updated
            self.serverRevision = updated.revision
            self.workingRecipe = updated.recipe
            self.workingMode = updated.mode.isEmpty ? modeToSend : updated.mode
            self.workingTitle = updated.title
            let stillDirty = saveCoordinator.completeSaveSuccess(sentVersion: sentVersion)
            self.saveState = stillDirty ? .saving : .saved
            return true
        } catch is CancellationError {
            saveCoordinator.completeSaveCancelled(sentVersion: sentVersion)
            return false
        } catch {
            guard generation == sessionGeneration else {
                saveCoordinator.completeSaveCancelled(sentVersion: sentVersion)
                return false
            }
            if handlePossibleSourceChanged(error) {
                let msg = "原视频已变化，请先确认按新文件继续"
                saveCoordinator.completeSaveFailure(sentVersion: sentVersion, message: msg, isConflict: false)
                self.saveState = .failed(message: msg, isConflict: false)
                return false
            }
            if let apiErr = error as? APIError {
                if apiErr.isTimeout {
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
                            let stillDirty = saveCoordinator.completeSaveSuccess(sentVersion: sentVersion)
                            self.saveState = stillDirty ? .saving : .saved
                            return true
                        case .canRetryOnce:
                            if !didRetryTimeout {
                                return await performSingleSave(
                                    generation: generation,
                                    sentVersion: sentVersion,
                                    publishPolicyOverride: publishPolicyOverride,
                                    modeOverride: modeOverride,
                                    tracksOverride: tracksOverride,
                                    confirmedOverride: confirmedOverride,
                                    didRetryTimeout: true
                                )
                            }
                            let msg = "保存超时，本地修改已保留"
                            saveCoordinator.completeSaveFailure(sentVersion: sentVersion, message: msg, isConflict: false)
                            self.saveState = .failed(message: msg, isConflict: false)
                            return false
                        case .conflict:
                            let msg = "保存超时且草稿已在别处更新，本地修改已保留"
                            saveCoordinator.completeSaveFailure(sentVersion: sentVersion, message: msg, isConflict: true)
                            self.saveState = .failed(message: msg, isConflict: true)
                            return false
                        }
                    }
                    let msg = "保存超时，本地修改已保留"
                    saveCoordinator.completeSaveFailure(sentVersion: sentVersion, message: msg, isConflict: false)
                    self.saveState = .failed(message: msg, isConflict: false)
                    return false
                }
                if apiErr.isConflict {
                    let msg = "草稿已在别处更新，本地修改已保留"
                    saveCoordinator.completeSaveFailure(sentVersion: sentVersion, message: msg, isConflict: true)
                    self.saveState = .failed(message: msg, isConflict: true)
                    return false
                }
            }
            let msg = "保存失败：\(error.localizedDescription)"
            saveCoordinator.completeSaveFailure(sentVersion: sentVersion, message: msg, isConflict: false)
            self.saveState = .failed(message: msg, isConflict: false)
            return false
        }
    }

    func commitExportOptions(
        publishPolicy: String? = nil,
        mode: String? = nil,
        tracks: EditTrackChoices? = nil
    ) async -> Bool {
        if let publishPolicy, model.canReplaceOriginal {
            model.preferredCropPublishPolicy = publishPolicy
        }
        if let tracks {
            workingRecipe.tracks = tracks
        }
        if let mode {
            workingMode = mode
        }
        hasUserEdited = true
        saveCoordinator.markEdited()
        return await performSerializedSpecialSave(
            generation: sessionGeneration,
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

    private func currentSaveFailureMessage() -> String {
        if case .failed(let msg, _) = saveState, !msg.isEmpty {
            return msg
        }
        if let msg = saveCoordinator.lastFailure?.message, !msg.isEmpty {
            return msg
        }
        if sourceChangedNotice != nil {
            return "原视频已变化，请重新打开核对后再保存"
        }
        return "保存草稿未完成"
    }

    /// Shared duplicate-and-save flow used by both UI conflict recovery and window-close conflict drain.
    /// When `alreadyDuplicated` is true (retrying after `POST /duplicate` succeeded but `PUT` failed),
    /// retries saving directly to the already-created duplicate draft instead of creating another empty copy.
    private func performDuplicateAndSave(
        generation: Int,
        alreadyDuplicated: Bool = false
    ) async -> (result: Result<Void, Error>, didCreateDuplicate: Bool) {
        guard let api, let project else {
            return (.failure(APIError.networkError("草稿未就绪")), alreadyDuplicated)
        }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        saveState = .saving

        await waitForInFlightSaveToFinish()
        guard generation == sessionGeneration else {
            return (.failure(CancellationError()), alreadyDuplicated)
        }

        var createdDup = alreadyDuplicated
        do {
            if !createdDup {
                let dup = try await api.duplicateVideoEditProject(id: project.id)
                guard generation == sessionGeneration else {
                    return (.failure(CancellationError()), false)
                }
                self.project = dup
                self.serverRevision = dup.revision
                self.created = false
                createdDup = true
            }
            self.saveCoordinator.markEdited()
            let ok = await self.performSerializedSpecialSave(generation: generation)
            if ok {
                self.pendingCloseFailure = nil
                return (.success(()), createdDup)
            }
            if case .failed(let msg, _) = self.saveState {
                return (.failure(APIError.networkError(msg)), createdDup)
            }
            return (.failure(APIError.networkError("保存新草稿未完成")), createdDup)
        } catch {
            return (.failure(error), createdDup)
        }
    }

    func saveAsNewDraft(closeAfterSave: Bool = false, toast: @escaping (String, Bool) -> Void) {
        guard api != nil, project != nil else { return }
        let gen = sessionGeneration
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.performDuplicateAndSave(generation: gen)
            guard gen == self.sessionGeneration else { return }
            switch outcome.result {
            case .success:
                toast("已另存为新草稿", false)
                if closeAfterSave, let finish = self.pendingCloseCallback {
                    self.pendingCloseCallback = nil
                    self.shutdownImmediately()
                    finish()
                }
            case .failure(let error):
                if error is CancellationError { return }
                let msg: String
                if case .failed(let failMsg, _) = self.saveState {
                    msg = failMsg
                } else {
                    msg = "另存新草稿失败：\(error.localizedDescription)"
                    self.saveState = .failed(message: msg, isConflict: false)
                }
                if closeAfterSave {
                    let isConf: Bool = {
                        if case .failed(_, let c) = self.saveState { return c }
                        return false
                    }()
                    self.pendingCloseFailure = StudioPendingCloseFailure(message: msg, isConflict: isConf)
                }
                toast(msg, true)
            }
        }
    }

    /// Invoked from `StudioEditorView.onDisappear`.
    /// - If already cleanly terminated (via Back / Export / Quit / Profile Switch), does nothing.
    /// - If unsaved edits / analyzing / conflict remain (e.g. red close button or ⌘W), stops playback immediately,
    ///   keeps `self` alive in a registered background task to drain via `flushSavesNow()` (and duplicate on 409 conflict).
    /// - Non-conflict failures and conflict-duplicate failures prompt the user with Retry / Discard via
    ///   `StudioWindowCloseAlertPresenter.presentFailure` so edits are never silently lost.
    func handleViewDisappear(onDeferredNotice: @escaping (String) -> Void) {
        guard !isTerminated, !hasStartedDisappearDrain else { return }

        // Stop playback and UI-only background fetches immediately
        player.shutdown()
        cancelNonSaveUITasks()

        guard !isOpening, openError == nil, project != nil, hasPendingUnsavedWork else {
            shutdownImmediately()
            return
        }

        hasStartedDisappearDrain = true
        let gen = sessionGeneration
        let vid = source?.videoID ?? activeRequest?.videoID ?? 0
        let pid = project?.id
        let drainID = UUID()

        let drainTask = Task { @MainActor in
            defer {
                self.shutdownImmediately()
                StudioPendingSaveRegistry.shared.unregister(id: drainID)
            }

            enum DrainPhase {
                case normalFlush
                case duplicateAsNewDraft
            }

            let alreadyConflicted = (
                self.saveInFlightTask == nil &&
                !self.isDetectingCrop &&
                self.saveCoordinator.lastFailure?.isConflict == true
            )
            var phase: DrainPhase = alreadyConflicted ? .duplicateAsNewDraft : .normalFlush
            var didCreateDuplicate = false

            while true {
                switch phase {
                case .normalFlush:
                    let saved = await self.flushSavesNow()
                    if saved {
                        return
                    }
                    let isConflict: Bool = {
                        if case .failed(_, let conflict) = self.saveState, conflict { return true }
                        return self.saveCoordinator.lastFailure?.isConflict == true
                    }()
                    if isConflict {
                        phase = .duplicateAsNewDraft
                        continue
                    }

                    let reason = self.currentSaveFailureMessage()
                    let decision = StudioWindowCloseAlertPresenter.presentFailure(reason)
                    switch decision {
                    case .retry:
                        self.saveCoordinator.markEdited()
                        continue
                    case .discard:
                        return
                    }

                case .duplicateAsNewDraft:
                    let outcome = await self.performDuplicateAndSave(
                        generation: gen,
                        alreadyDuplicated: didCreateDuplicate
                    )
                    didCreateDuplicate = outcome.didCreateDuplicate
                    switch outcome.result {
                    case .success:
                        onDeferredNotice("草稿已在别处更新，已将刚才的修改另存为新草稿")
                        return
                    case .failure(let error):
                        let reason: String
                        if case .failed(let msg, _) = self.saveState, !msg.isEmpty {
                            reason = msg
                        } else {
                            reason = "另存新草稿失败：\(error.localizedDescription)"
                        }
                        let decision = StudioWindowCloseAlertPresenter.presentFailure(reason)
                        switch decision {
                        case .retry:
                            continue
                        case .discard:
                            return
                        }
                    }
                }
            }
        }
        StudioPendingSaveRegistry.shared.register(id: drainID, videoID: vid, projectID: pid, task: drainTask)
    }

    // MARK: - Safe Exit & Confirmed-Only Empty Draft Cleanup (Rules 1, 4b, 8)

    func closeCleanly(onFinished: @escaping () -> Void) {
        guard !isClosing else { return }
        player.pause()

        if isUntouchedEmptyDraft && !isDetectingCrop {
            isClosing = true
            Task { [weak self] in
                guard let self else { return }
                await self.cleanupEmptyDraftBeforeConfirmedExit()
                self.shutdownImmediately()
                onFinished()
            }
            return
        }

        if sourceChangedNotice != nil && !hasUserEdited && !isDetectingCrop {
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
                // Item 10: If user exited while detectBlackBars was running on an untouched empty draft, delete it
                if self.isUntouchedEmptyDraft {
                    await self.cleanupEmptyDraftBeforeConfirmedExit()
                }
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
        saveCoordinator.markEdited()
        closeCleanly(onFinished: callback)
    }

    func discardAndClose() {
        let callback = pendingCloseCallback
        pendingCloseFailure = nil
        pendingCloseCallback = nil
        let gen = sessionGeneration
        let analyzingID = (isDetectingCrop || project?.status == VideoEditProjectStatus.analyzing) ? project?.id : nil
        Task { [weak self] in
            if let self, let analyzingID {
                _ = await self.cancelServerAnalysisAndWait(projectID: analyzingID, generation: gen)
            }
            self?.shutdownImmediately()
            callback?()
        }
    }

    func cancelPendingClose() {
        pendingCloseFailure = nil
        pendingCloseCallback = nil
        isClosing = false
    }

    /// Rule 8: Saves dirty edits (and cancels server analyzing if active) WITHOUT deleting an untouched empty draft.
    /// Empty draft deletion is deferred to `cleanupEmptyDraftBeforeConfirmedExit()` after exit is 100% confirmed.
    func flushUnsavedEditsForExternalExit() async -> Bool {
        player.pause()
        if isUntouchedEmptyDraft && !isDetectingCrop {
            return true
        }
        if !hasPendingUnsavedWork {
            return true
        }
        return await flushSavesNow()
    }

    /// Rule 8: Deletes untouched empty draft ONLY after the user/app has confirmed exit or profile switch.
    func cleanupEmptyDraftBeforeConfirmedExit() async {
        guard isUntouchedEmptyDraft, let deleteID = project?.id, let api else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        try? await api.deleteVideoEditProject(id: deleteID)
        created = false
    }

    func handleVideoEditSSE(_ event: VideoEditStateEvent) {
        guard let project, event.projectID == project.id else { return }
        if (isDetectingCrop || isCancellingDetectCrop) && event.status != VideoEditProjectStatus.analyzing {
            detectCropSSEWakeup = true
        }
    }

    func shutdownImmediately() {
        isTerminated = true
        sessionGeneration += 1
        isClosing = false
        cancelAllTasks()
        player.shutdown()
    }

    private func cancelNonSaveUITasks() {
        openTask?.cancel(); openTask = nil; openTaskToken += 1
        playerLoadTask?.cancel(); playerLoadTask = nil; playerLoadTaskToken += 1
        filmstripTask?.cancel(); filmstripTask = nil; filmstripTaskToken += 1
        suggestionsTask?.cancel(); suggestionsTask = nil; suggestionsTaskToken += 1
        stillFrameTask?.cancel(); stillFrameTask = nil; stillFrameGeneration += 1
        cutPairTask?.cancel(); cutPairTask = nil; cutPairGeneration += 1
        frameStepTask?.cancel(); frameStepTask = nil; frameStepTaskToken += 1
        framePrefetchTask?.cancel(); framePrefetchTask = nil; framePrefetchTaskToken += 1
        sourceRefreshTask?.cancel(); sourceRefreshTask = nil; sourceRefreshTaskToken += 1
    }

    private func cancelAllTasks() {
        cancelNonSaveUITasks()
        saveDebounceTask?.cancel(); saveDebounceTask = nil; saveDebounceTaskToken += 1
        saveInFlightTask?.cancel(); saveInFlightTask = nil; saveInFlightTaskToken += 1
        detectCropTask?.cancel(); detectCropTask = nil; detectCropTaskToken += 1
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
