import AVFoundation
import Foundation
import Observation

// MARK: - Merge-Specific Playback Controller (Single Segment + libmpv EDL Seam Preview)

/// Self-contained playback controller for the Merge editor.
/// Supports both single-clip playback and 3s+3s seam preview via libmpv `edl://` concatenation
/// (falling back to single-clip AVKit playback when libmpv is unavailable).
@MainActor
@Observable
final class StudioMergePlayerController {
    static var libraryPathResolver: () -> String? = { MPVNativePlayerView.resolveLibraryPath() }

    let mpvHandle = MPVPlayerHandle()
    private(set) var libraryPath: String? = StudioMergePlayerController.libraryPathResolver()
    private(set) var useAVKitFallback: Bool = false
    private(set) var avPlayer: AVPlayer?

    private(set) var isLoading: Bool = false
    private(set) var isLoaded: Bool = false
    private(set) var isPlaying: Bool = false
    private(set) var isSeamPreview: Bool = false
    private(set) var currentMS: Int64 = 0
    private(set) var durationMS: Int64 = 0
    private(set) var playbackError: String?
    private(set) var lastLoadedTarget: String?
    private(set) var activeSeamPlan: StudioMergeEDLBuilder.SeamPreviewPlan?

    @ObservationIgnored private var activeRelays: [LocalMediaRelay] = []
    @ObservationIgnored private var activeAVStartMS: Int64 = 0
    @ObservationIgnored private var activeAVEndMS: Int64 = 0
    @ObservationIgnored private var fallbackSingleSource: (target: String, localPath: String?, startMS: Int64, endMS: Int64)?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration: Int = 0
    @ObservationIgnored private var pauseGuardUntil: Date = .distantPast

    /// Injectable resolver for unit/offscreen tests; defaults to `resolvePlayableMediaTarget`.
    @ObservationIgnored var mediaTargetResolver: @MainActor (_ videoID: Int, _ api: APIClient, _ profile: ServerProfile) async throws -> ResolvedMediaTarget = {
        try await resolvePlayableMediaTarget(videoID: $0, api: $1, profile: $2)
    }

    func loadSegment(
        videoID: Int,
        durationMS: Int64,
        autoPlay: Bool,
        api: APIClient,
        profile: ServerProfile
    ) {
        beginNewLoad(isSeam: false, expectedDurationMS: durationMS)
        let gen = loadGeneration
        loadTask = Task { [weak self] in
            defer {
                if let self, gen == self.loadGeneration {
                    self.loadTask = nil
                    self.isLoading = false
                }
            }
            guard let self else { return }
            do {
                let resolved = try await self.mediaTargetResolver(videoID, api, profile)
                guard gen == self.loadGeneration, !Task.isCancelled else {
                    resolved.relay?.stop()
                    return
                }
                if let relay = resolved.relay {
                    self.activeRelays = [relay]
                }
                self.lastLoadedTarget = resolved.target
                self.fallbackSingleSource = (resolved.target, resolved.localPath, 0, max(0, durationMS))
                self.durationMS = max(0, durationMS)
                self.currentMS = 0
                self.isLoaded = true
                self.isPlaying = autoPlay

                if self.libraryPath == nil {
                    self.useAVKitFallback = true
                    self.setupAVPlayer(
                        target: resolved.target,
                        localPath: resolved.localPath,
                        startMS: 0,
                        endMS: max(0, durationMS),
                        autoPlay: autoPlay
                    )
                } else {
                    self.useAVKitFallback = false
                    self.mpvHandle.onLoadError = { [weak self] msg in
                        guard let self, gen == self.loadGeneration else { return }
                        self.playbackError = msg
                        self.isPlaying = false
                    }
                    self.mpvHandle.load(target: resolved.target, start: 0, startPaused: !autoPlay)
                }
                self.pauseGuardUntil = Date().addingTimeInterval(0.25)
                self.startPollTask(generation: gen)
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.loadGeneration else { return }
                self.playbackError = error.localizedDescription
                self.isPlaying = false
            }
        }
    }

    func loadSeam(
        projectID: Int?,
        left: EditSourceInfo,
        right: EditSourceInfo,
        autoPlay: Bool,
        api: APIClient,
        profile: ServerProfile
    ) {
        let fallbackLeftClip = min(left.durationMS, StudioMergeLimits.seamPreviewWindowMS)
        let fallbackRightClip = min(right.durationMS, StudioMergeLimits.seamPreviewWindowMS)
        beginNewLoad(isSeam: true, expectedDurationMS: fallbackLeftClip + fallbackRightClip)
        let gen = loadGeneration

        loadTask = Task { [weak self] in
            defer {
                if let self, gen == self.loadGeneration {
                    self.loadTask = nil
                    self.isLoading = false
                }
            }
            guard let self else { return }

            do {
                let leftResolved = try await self.mediaTargetResolver(left.videoID, api, profile)
                guard gen == self.loadGeneration, !Task.isCancelled else {
                    leftResolved.relay?.stop()
                    return
                }
                let rightResolved: ResolvedMediaTarget
                do {
                    rightResolved = try await self.mediaTargetResolver(right.videoID, api, profile)
                } catch {
                    leftResolved.relay?.stop()
                    throw error
                }
                guard gen == self.loadGeneration, !Task.isCancelled else {
                    leftResolved.relay?.stop()
                    rightResolved.relay?.stop()
                    return
                }

                // Snap seam boundaries to real frames via frame-position when available.
                let requestedLeftStart = max(0, left.durationMS - StudioMergeLimits.seamPreviewWindowMS)
                let requestedRightEnd = min(right.durationMS, StudioMergeLimits.seamPreviewWindowMS)
                var snappedLeftStart: Int64? = nil
                var snappedRightStart: Int64 = 0
                var snappedRightEnd: Int64? = nil

                if let projectID {
                    if !left.sourceVersion.isEmpty,
                       let pos = try? await api.navigateVideoEditFrame(
                           projectID: projectID,
                           videoID: left.videoID,
                           sourceVersion: left.sourceVersion,
                           atMS: requestedLeftStart,
                           direction: 0
                       ) {
                        snappedLeftStart = pos.atMS
                    }
                    guard gen == self.loadGeneration, !Task.isCancelled else {
                        leftResolved.relay?.stop()
                        rightResolved.relay?.stop()
                        return
                    }
                    if !right.sourceVersion.isEmpty {
                        if let posStart = try? await api.navigateVideoEditFrame(
                            projectID: projectID,
                            videoID: right.videoID,
                            sourceVersion: right.sourceVersion,
                            atMS: 0,
                            direction: 0
                        ) {
                            snappedRightStart = posStart.atMS
                        }
                        if let posEnd = try? await api.navigateVideoEditFrame(
                            projectID: projectID,
                            videoID: right.videoID,
                            sourceVersion: right.sourceVersion,
                            atMS: requestedRightEnd,
                            direction: 0
                        ) {
                            snappedRightEnd = posEnd.atMS
                        }
                    }
                }

                guard gen == self.loadGeneration, !Task.isCancelled else {
                    leftResolved.relay?.stop()
                    rightResolved.relay?.stop()
                    return
                }

                guard let plan = StudioMergeEDLBuilder.buildSeamPreview(
                    leftTarget: leftResolved.target,
                    leftDurationMS: left.durationMS,
                    leftStartMS: snappedLeftStart,
                    rightTarget: rightResolved.target,
                    rightDurationMS: right.durationMS,
                    rightStartMS: snappedRightStart,
                    rightEndMS: snappedRightEnd
                ) else {
                    leftResolved.relay?.stop()
                    rightResolved.relay?.stop()
                    self.playbackError = "无法生成接缝试播地址"
                    return
                }

                self.activeSeamPlan = plan
                self.activeRelays = [leftResolved.relay, rightResolved.relay].compactMap { $0 }
                self.fallbackSingleSource = (leftResolved.target, leftResolved.localPath, plan.leftStartMS, left.durationMS)
                self.isLoaded = true
                self.isPlaying = autoPlay

                if self.libraryPath == nil {
                    // AVKit fallback plays only the single left clip tail (no EDL concatenation needed).
                    self.useAVKitFallback = true
                    self.lastLoadedTarget = leftResolved.target
                    self.durationMS = plan.leftDurationMS
                    self.currentMS = 0
                    self.setupAVPlayer(
                        target: leftResolved.target,
                        localPath: leftResolved.localPath,
                        startMS: plan.leftStartMS,
                        endMS: left.durationMS,
                        autoPlay: autoPlay
                    )
                } else {
                    self.useAVKitFallback = false
                    self.lastLoadedTarget = plan.edlURL
                    self.durationMS = plan.totalDurationMS
                    self.currentMS = 0
                    self.mpvHandle.onLoadError = { [weak self] msg in
                        guard let self, gen == self.loadGeneration else { return }
                        self.playbackError = msg
                        self.isPlaying = false
                    }
                    self.mpvHandle.load(target: plan.edlURL, start: 0, startPaused: !autoPlay)
                }
                self.pauseGuardUntil = Date().addingTimeInterval(0.30)
                self.startPollTask(generation: gen)
            } catch is CancellationError {
                return
            } catch {
                guard gen == self.loadGeneration else { return }
                self.playbackError = error.localizedDescription
                self.isPlaying = false
            }
        }
    }

    func fallbackToAVKit(reason: String) {
        guard !useAVKitFallback else { return }
        useAVKitFallback = true
        let wasPlaying = isPlaying
        if let src = fallbackSingleSource {
            if isSeamPreview, let plan = activeSeamPlan {
                durationMS = plan.leftDurationMS
                currentMS = 0
            }
            setupAVPlayer(
                target: src.target,
                localPath: src.localPath,
                startMS: src.startMS,
                endMS: src.endMS,
                autoPlay: wasPlaying
            )
        } else {
            isPlaying = false
        }
        if !reason.isEmpty {
            playbackError = nil
        }
    }

    func play() {
        guard isLoaded else { return }
        if durationMS > 0 && currentMS >= durationMS - 60 {
            seekToStart(autoPlay: true)
            return
        }
        isPlaying = true
        pauseGuardUntil = Date().addingTimeInterval(0.22)
        if useAVKitFallback {
            avPlayer?.play()
        } else {
            mpvHandle.play()
        }
    }

    func pause() {
        isPlaying = false
        if useAVKitFallback {
            avPlayer?.pause()
        } else {
            mpvHandle.pause()
        }
    }

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func seekToStart(autoPlay: Bool) {
        guard isLoaded else { return }
        currentMS = 0
        isPlaying = autoPlay
        pauseGuardUntil = Date().addingTimeInterval(0.22)
        if useAVKitFallback {
            let target = CMTime(value: activeAVStartMS, timescale: 1000)
            avPlayer?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            if autoPlay { avPlayer?.play() } else { avPlayer?.pause() }
        } else {
            if !autoPlay { mpvHandle.pause() }
            mpvHandle.seekAbsoluteExact(0)
            if autoPlay { mpvHandle.play() }
        }
    }

    func stopAndClear() {
        loadGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        stopPollTask()
        isLoading = false
        isLoaded = false
        isPlaying = false
        currentMS = 0
        durationMS = 0
        playbackError = nil
        activeSeamPlan = nil
        mpvHandle.pause()
        avPlayer?.pause()
        avPlayer = nil
        stopAllRelays()
    }

    func shutdown() {
        stopAndClear()
        mpvHandle.shutdown()
    }

    // MARK: - Internals

    private func beginNewLoad(isSeam: Bool, expectedDurationMS: Int64) {
        loadGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        stopPollTask()
        mpvHandle.pause()
        avPlayer?.pause()
        avPlayer = nil
        stopAllRelays()

        self.isSeamPreview = isSeam
        self.isLoading = true
        self.isLoaded = false
        self.isPlaying = false
        self.currentMS = 0
        self.durationMS = max(0, expectedDurationMS)
        self.playbackError = nil
        self.activeSeamPlan = nil
        self.fallbackSingleSource = nil
    }

    private func stopAllRelays() {
        for relay in activeRelays {
            relay.stop()
        }
        activeRelays.removeAll()
    }

    private func setupAVPlayer(
        target: String,
        localPath: String?,
        startMS: Int64,
        endMS: Int64,
        autoPlay: Bool
    ) {
        let url: URL? = localPath.map { URL(fileURLWithPath: $0) } ?? URL(string: target)
        guard let url else { return }
        let player = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))
        activeAVStartMS = max(0, startMS)
        activeAVEndMS = max(activeAVStartMS, endMS)
        if activeAVStartMS > 0 {
            player.seek(to: CMTime(value: activeAVStartMS, timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if autoPlay {
            player.play()
        } else {
            player.pause()
        }
        avPlayer = player
    }

    private func startPollTask(generation: Int) {
        stopPollTask()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalMS: UInt64 = (self?.isPlaying == true) ? 60 : 200
                try? await Task.sleep(for: .milliseconds(intervalMS))
                guard !Task.isCancelled, let self, generation == self.loadGeneration else { break }
                self.pollTick()
            }
        }
    }

    private func stopPollTask() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func pollTick() {
        if !useAVKitFallback, let snap = mpvHandle.snapshot() {
            if snap.duration > 0 && durationMS <= 0 {
                durationMS = Int64((snap.duration * 1000.0).rounded())
            }
            if !snap.errorMessage.isEmpty {
                playbackError = snap.errorMessage
            }
            let posMS = Int64((max(0, snap.position) * 1000.0).rounded())
            if snap.eofReached && isPlaying {
                currentMS = durationMS
                pause()
                return
            }
            if isPlaying && snap.paused && Date() >= pauseGuardUntil {
                isPlaying = false
            }
            if isPlaying && abs(posMS - currentMS) >= 15 {
                currentMS = max(0, min(max(durationMS, posMS), posMS))
            }
        } else if let avPlayer {
            let secs = avPlayer.currentTime().seconds
            if secs.isFinite && secs >= 0 {
                let absMS = Int64((secs * 1000.0).rounded())
                let relMS = max(0, absMS - activeAVStartMS)
                currentMS = min(max(durationMS, relMS), relMS)
                if activeAVEndMS > activeAVStartMS && absMS >= activeAVEndMS - 40 && isPlaying {
                    pause()
                    return
                }
            }
            if isPlaying && avPlayer.timeControlStatus == .paused && Date() >= pauseGuardUntil {
                isPlaying = false
            }
        }
    }
}

// MARK: - Merge Editor Session (Wraps Shared StudioDraftSession)

@MainActor
@Observable
final class StudioMergeSession {
    let draft = StudioDraftSession()
    let player = StudioMergePlayerController()

    private(set) var state = StudioMergeState()
    var selection: StudioMergeSelection?
    var showExportSheet: Bool = false
    var showAddClipSheet: Bool = false

    private(set) var isSorting: Bool = false
    private(set) var sortError: String?
    private(set) var specChangeNotice: StudioMergeSpecChangeNotice?
    private(set) var pendingAddedVideoIDs: Set<Int> = []
    private(set) var pendingTitleByID: [Int: String] = [:]

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var activeRequest: StudioEditorRequest?
    @ObservationIgnored private var profile: ServerProfile = .localDefault
    @ObservationIgnored private var didHydrateProjectID: Int?
    @ObservationIgnored private var sessionGeneration: Int = 0
    @ObservationIgnored private var sortTask: Task<Void, Never>?
    @ObservationIgnored private var sortToken: Int = 0
    @ObservationIgnored private var addReloadTask: Task<Void, Never>?
    @ObservationIgnored private var addReloadToken: Int = 0
    @ObservationIgnored private var lastLoadedSelectionKey: String?

    // O(1) memoized sources dictionary keyed by videoID (CoW buffer identity check).
    @ObservationIgnored private var cachedSourcesRef: [EditSourceInfo] = []
    @ObservationIgnored private var cachedSourcesPtr: UnsafePointer<EditSourceInfo>? = nil
    @ObservationIgnored private var cachedSourcesCount: Int = -1
    @ObservationIgnored private var cachedSourcesMap: [Int: EditSourceInfo] = [:]

    init() {
        wireDraftHooks()
    }

    private func wireDraftHooks() {
        draft.onProjectUpdated = { [weak self] project in
            self?.handleProjectUpdated(project)
        }
        draft.onBeforeDisappearDrain = { [weak self] in
            self?.stopLocalActivityForClose()
        }
        draft.onBeforeShutdown = { [weak self] in
            self?.shutdownLocalResources()
        }
        draft.reloadHandler = { [weak self] in
            self?.reloadFromServer()
        }
    }

    // MARK: - Memoized Sources Lookup (O(1) per card for 500-clip smooth scrolling)

    var sourcesByID: [Int: EditSourceInfo] {
        let current = draft.sources
        let ptr = current.withUnsafeBufferPointer { $0.baseAddress }
        if ptr != cachedSourcesPtr || current.count != cachedSourcesCount {
            var map: [Int: EditSourceInfo] = [:]
            map.reserveCapacity(current.count)
            for info in current {
                map[info.videoID] = info
            }
            cachedSourcesRef = current
            cachedSourcesPtr = ptr
            cachedSourcesCount = current.count
            cachedSourcesMap = map
        }
        return cachedSourcesMap
    }

    var totalDurationMS: Int64 {
        state.totalDurationMS(sourceInfoByID: sourcesByID)
    }

    var specGroups: [StudioMergeSpecGroup] {
        state.specGroups(sourceInfoByID: sourcesByID)
    }

    var effectiveSpecGroup: StudioMergeSpecGroup? {
        state.effectiveSpecGroup(sourceInfoByID: sourcesByID)
    }

    var effectiveSpecVideoID: Int? {
        state.effectiveSpecVideoID(sourceInfoByID: sourcesByID)
    }

    var hasDistinctSpecs: Bool {
        state.hasDistinctSpecs(sourceInfoByID: sourcesByID)
    }

    var letterboxMismatches: [StudioMergeLetterboxMismatch] {
        state.letterboxMismatches(sourceInfoByID: sourcesByID, pendingTitleByID: pendingTitleByID)
    }

    var letterboxSummaryText: String? {
        state.letterboxSummaryText(sourceInfoByID: sourcesByID, pendingTitleByID: pendingTitleByID)
    }

    var unavailableVideoIDs: [Int] {
        state.unavailableVideoIDs(
            sourceInfoByID: sourcesByID,
            isLoadingSources: draft.isLoadingSources,
            pendingVideoIDs: pendingAddedVideoIDs,
            sourcesError: draft.sourcesError
        )
    }

    var canExportNow: Bool {
        state.canExport(
            isOpening: draft.isOpening,
            openError: draft.openError,
            isClosing: draft.isClosing,
            isSorting: isSorting,
            sourceInfoByID: sourcesByID,
            isLoadingSources: draft.isLoadingSources,
            pendingVideoIDs: pendingAddedVideoIDs,
            sourcesError: draft.sourcesError
        )
    }

    var selectedSegmentIndex: Int? {
        guard case .segment(let vid) = selection else { return nil }
        return state.sources.firstIndex(where: { $0.videoID == vid })
    }

    var selectedSegmentEntry: EditMergeSource? {
        guard let idx = selectedSegmentIndex else { return nil }
        return state.sources[idx]
    }

    func availability(for videoID: Int) -> StudioMergeSourceAvailability {
        state.availability(
            for: videoID,
            sourceInfoByID: sourcesByID,
            isLoadingSources: draft.isLoadingSources,
            pendingVideoIDs: pendingAddedVideoIDs,
            sourcesError: draft.sourcesError
        )
    }

    func displayName(for entry: EditMergeSource) -> String {
        state.displayName(for: entry, sourceInfoByID: sourcesByID, pendingTitleByID: pendingTitleByID)
    }

    func stageBadgeText() -> String {
        guard let selection else { return "" }
        switch selection {
        case .segment(let videoID):
            if let idx = state.sources.firstIndex(where: { $0.videoID == videoID }) {
                return "第 \(idx + 1) 段 · \(displayName(for: state.sources[idx]))"
            }
            return ""
        case .seam(let leftID, let rightID):
            if let idx = state.sources.firstIndex(where: { $0.videoID == leftID }),
               idx + 1 < state.sources.count,
               state.sources[idx + 1].videoID == rightID {
                let leftName = displayName(for: state.sources[idx])
                let rightName = displayName(for: state.sources[idx + 1])
                return "接缝 \(idx + 1) → \(idx + 2)：\(leftName) 接 \(rightName)"
            }
            return "接缝"
        }
    }

    // MARK: - Open & Lifecycle

    func openIfNeeded(request: StudioEditorRequest, api: APIClient, profile: ServerProfile) {
        self.api = api
        self.activeRequest = request
        self.profile = profile
        draft.openIfNeeded(request: request, api: api, loadSources: true)
    }

    func open(request: StudioEditorRequest, api: APIClient, profile: ServerProfile) {
        cancelLocalTasks()
        sessionGeneration += 1
        didHydrateProjectID = nil
        lastLoadedSelectionKey = nil
        specChangeNotice = nil
        sortError = nil
        pendingAddedVideoIDs.removeAll()
        pendingTitleByID.removeAll()
        player.stopAndClear()

        self.api = api
        self.activeRequest = request
        self.profile = profile
        draft.open(request: request, api: api, loadSources: true)
    }

    func reloadFromServer() {
        guard let api, let req = activeRequest else { return }
        let reloadReq = StudioEditorRequest(
            kind: req.kind,
            videoIDs: req.videoIDs,
            projectID: draft.project?.id ?? req.projectID,
            title: req.title
        )
        open(request: reloadReq, api: api, profile: profile)
    }

    func handleProjectUpdated(_ project: EditProjectView) {
        // Hydrate editor state once per opened project (or after explicit reload).
        // Do NOT overwrite local edits when an autosave response echoes back while user keeps editing.
        if didHydrateProjectID != project.id {
            didHydrateProjectID = project.id
            if let merge = project.recipe.merge {
                state = StudioMergeState(recipe: merge)
            } else {
                state = StudioMergeState()
            }
            selection = state.reconciledSelection(nil)
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }

        // Item 4: If a previous add-clip save failed and later recovered via retry or another save,
        // automatically trigger reloadSources() once those newly-added IDs are persisted on the server.
        let savedIDs = Set(project.recipe.merge?.sources.map(\.videoID) ?? [])
        let currentMap = sourcesByID
        let needsProbe = state.sources.contains { entry in
            savedIDs.contains(entry.videoID) &&
            currentMap[entry.videoID] == nil &&
            pendingAddedVideoIDs.contains(entry.videoID)
        }
        if needsProbe && !draft.isLoadingSources && addReloadTask == nil {
            draft.reloadSources()
        }
    }

    /// Called when `draft.sources` or `draft.isLoadingSources` changes so newly-loaded clips
    /// clear their pending flag and the stage loads playback once source info arrives.
    func handleSourcesStateChanged() {
        let map = sourcesByID
        for vid in pendingAddedVideoIDs where map[vid] != nil {
            pendingAddedVideoIDs.remove(vid)
            pendingTitleByID.removeValue(forKey: vid)
        }
        if !draft.isLoadingSources && draft.sourcesError == nil && addReloadTask == nil && !draft.hasPendingUnsavedWork {
            pendingAddedVideoIDs.removeAll()
        }
        if !player.isLoaded && !player.isLoading {
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
    }

    func closeCleanly(onFinished: @escaping () -> Void) {
        player.pause()
        draft.closeCleanly(onFinished: onFinished)
    }

    func handleViewDisappear(onDeferredNotice: @escaping (String) -> Void) {
        stopLocalActivityForClose()
        draft.handleViewDisappear(onDeferredNotice: onDeferredNotice)
    }

    func shutdownImmediately() {
        shutdownLocalResources()
        draft.shutdownImmediately()
    }

    private func stopLocalActivityForClose() {
        cancelLocalTasks()
        player.pause()
    }

    private func shutdownLocalResources() {
        sessionGeneration += 1
        cancelLocalTasks()
        player.shutdown()
    }

    private func cancelLocalTasks() {
        sortTask?.cancel()
        sortTask = nil
        sortToken += 1
        isSorting = false
        addReloadTask?.cancel()
        addReloadTask = nil
        addReloadToken += 1
    }

    // MARK: - Selection & Playback

    func selectSegment(videoID: Int, autoPlay: Bool = false) {
        guard state.sources.contains(where: { $0.videoID == videoID }) else { return }
        state.breakTextUndoCoalescing()
        let next: StudioMergeSelection = .segment(videoID: videoID)
        let changed = (selection != next)
        selection = next
        if changed || !player.isLoaded {
            loadPlaybackForCurrentSelection(autoPlay: autoPlay)
        } else if autoPlay {
            player.play()
        }
    }

    func selectSeam(leftVideoID: Int, rightVideoID: Int, autoPlay: Bool = true) {
        guard let idx = state.sources.firstIndex(where: { $0.videoID == leftVideoID }),
              idx + 1 < state.sources.count,
              state.sources[idx + 1].videoID == rightVideoID
        else { return }
        state.breakTextUndoCoalescing()
        selection = .seam(leftVideoID: leftVideoID, rightVideoID: rightVideoID)
        loadPlaybackForCurrentSelection(autoPlay: autoPlay, forceReload: true)
    }

    func loadPlaybackForCurrentSelection(autoPlay: Bool, forceReload: Bool = false) {
        guard let api, let selection else {
            player.stopAndClear()
            return
        }
        let map = sourcesByID
        switch selection {
        case .segment(let videoID):
            let avail = availability(for: videoID)
            guard case .ready(let info) = avail else {
                player.stopAndClear()
                lastLoadedSelectionKey = nil
                return
            }
            let key = "seg:\(videoID):\(info.sourceVersion)"
            if !forceReload && lastLoadedSelectionKey == key && (player.isLoaded || player.isLoading) {
                if autoPlay { player.play() }
                return
            }
            lastLoadedSelectionKey = key
            player.loadSegment(
                videoID: videoID,
                durationMS: info.durationMS,
                autoPlay: autoPlay,
                api: api,
                profile: profile
            )

        case .seam(let leftID, let rightID):
            guard case .ready(let leftInfo) = availability(for: leftID),
                  case .ready(let rightInfo) = availability(for: rightID)
            else {
                player.stopAndClear()
                lastLoadedSelectionKey = nil
                return
            }
            let key = "seam:\(leftID):\(leftInfo.sourceVersion):\(rightID):\(rightInfo.sourceVersion)"
            if !forceReload && lastLoadedSelectionKey == key && (player.isLoaded || player.isLoading) {
                if autoPlay {
                    player.seekToStart(autoPlay: true)
                }
                return
            }
            lastLoadedSelectionKey = key
            player.loadSeam(
                projectID: draft.project?.id,
                left: leftInfo,
                right: rightInfo,
                autoPlay: autoPlay,
                api: api,
                profile: profile
            )
        }
        _ = map
    }

    // MARK: - Editing Actions

    func moveSource(videoID: Int, toInsertionIndex insertionIndex: Int) {
        guard state.moveSource(videoID: videoID, toInsertionIndex: insertionIndex) else { return }
        let prevSel = selection
        selection = state.reconciledSelection(selection)
        if selection != prevSel {
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
        syncStateToDraft()
    }

    func moveSource(from sourceIndex: Int, toInsertionIndex insertionIndex: Int) {
        guard state.moveSource(from: sourceIndex, toInsertionIndex: insertionIndex) else { return }
        let prevSel = selection
        selection = state.reconciledSelection(selection)
        if selection != prevSel {
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
        syncStateToDraft()
    }

    func moveSource(from sourceIndex: Int, to destinationIndex: Int) {
        guard state.moveSource(from: sourceIndex, to: destinationIndex) else { return }
        let prevSel = selection
        selection = state.reconciledSelection(selection)
        if selection != prevSel {
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
        syncStateToDraft()
    }

    @discardableResult
    func moveSelectedSegmentByKeyboard(direction: Int) -> Int? {
        guard let idx = selectedSegmentIndex else { return nil }
        guard let nextIdx = state.moveSourceByKeyboard(at: idx, direction: direction) else { return nil }
        syncStateToDraft()
        return nextIdx
    }

    @discardableResult
    func removeSource(videoID: Int) -> StudioMergeSpecChangeNotice? {
        if case .segment(let selID) = selection, selID == videoID {
            player.pause()
        } else if case .seam(let l, let r) = selection, (l == videoID || r == videoID) {
            player.pause()
        }

        let (removed, notice) = state.removeSource(videoID: videoID, sourceInfoByID: sourcesByID)
        guard removed else { return nil }
        pendingAddedVideoIDs.remove(videoID)
        pendingTitleByID.removeValue(forKey: videoID)
        if let notice {
            specChangeNotice = notice
        }
        let prevSel = selection
        selection = state.reconciledSelection(selection)
        if selection != prevSel {
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
        syncStateToDraft()
        return notice
    }

    func reverseOrder() {
        guard state.reverseSources() else { return }
        sortError = nil
        let prevSel = selection
        selection = state.reconciledSelection(selection)
        if selection != prevSel {
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
        syncStateToDraft()
    }

    func sortBy(_ sortByKey: String) {
        guard let api, state.sources.count >= 2 else { return }
        sortTask?.cancel()
        sortTask = nil
        sortToken += 1
        let token = sortToken
        let gen = sessionGeneration
        let requestedIDs = state.sources.map(\.videoID)

        isSorting = true
        sortError = nil

        sortTask = Task { [weak self] in
            defer {
                if let self, gen == self.sessionGeneration, self.sortToken == token {
                    self.sortTask = nil
                    self.isSorting = false
                }
            }
            do {
                let sorted = try await api.sortVideoEditMergeSources(
                    videoIDs: requestedIDs,
                    sortBy: sortByKey,
                    descending: false
                )
                guard let self, gen == self.sessionGeneration, self.sortToken == token, !Task.isCancelled else {
                    return
                }
                if self.state.applyServerSort(sorted) {
                    let prevSel = self.selection
                    self.selection = self.state.reconciledSelection(self.selection)
                    if self.selection != prevSel {
                        self.lastLoadedSelectionKey = nil
                        self.loadPlaybackForCurrentSelection(autoPlay: false)
                    }
                    self.syncStateToDraft()
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, gen == self.sessionGeneration, self.sortToken == token else { return }
                self.sortError = error.localizedDescription
            }
        }
    }

    func addVideos(_ videos: [VideoCard]) -> StudioMergeAddResult {
        let candidates = videos.map {
            EditMergeSource(videoID: $0.id, chapterTitle: $0.effectiveTitle)
        }
        let result = state.addSources(candidates)
        guard !result.addedVideoIDs.isEmpty else { return result }

        let titleLookup = Dictionary(uniqueKeysWithValues: videos.map { ($0.id, $0.effectiveTitle) })
        let existingMap = sourcesByID
        var needsReload = false
        for vid in result.addedVideoIDs {
            if existingMap[vid] == nil {
                pendingAddedVideoIDs.insert(vid)
                if let title = titleLookup[vid] {
                    pendingTitleByID[vid] = title
                }
                needsReload = true
            }
        }

        syncStateToDraft()

        if needsReload {
            scheduleSaveThenReloadSources()
        }
        return result
    }

    /// Saves the updated merge recipe before calling `draft.reloadSources()` so backend `/sources`
    /// probes the newly-added `video_ids`. Cards stay `.loading` (never missing) until loaded.
    private func scheduleSaveThenReloadSources() {
        addReloadTask?.cancel()
        addReloadTask = nil
        addReloadToken += 1
        let token = addReloadToken
        let gen = sessionGeneration

        addReloadTask = Task { [weak self] in
            defer {
                if let self, gen == self.sessionGeneration, self.addReloadToken == token {
                    self.addReloadTask = nil
                }
            }
            guard let self else { return }
            let saved = await self.draft.flushSavesNow()
            guard gen == self.sessionGeneration, self.addReloadToken == token, !Task.isCancelled else {
                return
            }
            if saved {
                self.draft.reloadSources()
            }
        }
    }

    func selectSpecGroup(_ group: StudioMergeSpecGroup) {
        specChangeNotice = nil
        guard state.setSpecSourceVideoID(group.representativeVideoID) else { return }
        syncStateToDraft()
    }

    func setChapterTitle(videoID: Int, title: String) {
        guard state.setChapterTitle(videoID: videoID, title: title) else { return }
        syncStateToDraft()
    }

    func setOutputBaseName(_ name: String) {
        guard state.setOutputBaseName(name) else { return }
        syncStateToDraft()
    }

    func setWriteChapters(_ value: Bool) {
        guard state.setWriteChapters(value) else { return }
        syncStateToDraft()
    }

    func setInheritTags(_ value: Bool) {
        guard state.setInheritTags(value) else { return }
        syncStateToDraft()
    }

    func setInheritCollections(_ value: Bool) {
        guard state.setInheritCollections(value) else { return }
        syncStateToDraft()
    }

    func undo() {
        guard state.undo() else { return }
        specChangeNotice = nil
        reconcileAfterHistoryStep()
    }

    func redo() {
        guard state.redo() else { return }
        specChangeNotice = nil
        reconcileAfterHistoryStep()
    }

    private func reconcileAfterHistoryStep() {
        let prevSel = selection
        selection = state.reconciledSelection(selection)
        if selection != prevSel {
            lastLoadedSelectionKey = nil
            loadPlaybackForCurrentSelection(autoPlay: false)
        }
        let existingMap = sourcesByID
        var needsReload = false
        for entry in state.sources where existingMap[entry.videoID] == nil {
            pendingAddedVideoIDs.insert(entry.videoID)
            needsReload = true
        }
        syncStateToDraft()
        if needsReload {
            scheduleSaveThenReloadSources()
        }
    }

    /// Ensures `spec_source_video_id` is explicitly populated before export when sources have distinct specs.
    func prepareSpecSourceBeforeExport() {
        if state.specSourceVideoID == 0 && hasDistinctSpecs,
           let effID = effectiveSpecVideoID {
            _ = state.setSpecSourceVideoID(effID)
            syncStateToDraft(scheduleAutoSave: false)
        }
    }

    private func syncStateToDraft(scheduleAutoSave: Bool = true) {
        let built = state.toRecipe()
        draft.recipe.merge = built
        draft.markEdited(scheduleAutoSave: scheduleAutoSave)
    }
}
