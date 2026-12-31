import AppKit
import Foundation
import Observation
import SwiftUI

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

/// Tracks in-flight window-close save drains across all four Studio editor kinds so reopening
/// the same draft, switching server, or quitting the app waits for the previous session's save
/// (and any failure prompt) to settle before proceeding.
@MainActor
final class StudioPendingSaveRegistry {
    static let shared = StudioPendingSaveRegistry()

    private struct Entry {
        let id: UUID
        let kind: String
        let videoIDs: Set<Int>
        let projectID: Int?
        let task: Task<Void, Never>
    }

    private var entries: [Entry] = []

    var hasPendingDrains: Bool { !entries.isEmpty }

    func register(id: UUID, kind: String, videoIDs: [Int], projectID: Int?, task: Task<Void, Never>) {
        let cleanIDs = Set(videoIDs.filter { $0 > 0 })
        entries.append(Entry(id: id, kind: kind, videoIDs: cleanIDs, projectID: projectID, task: task))
    }

    func unregister(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    func waitForPendingDrains(kind: String, videoIDs: [Int], projectID: Int?) async {
        let querySet = Set(videoIDs.filter { $0 > 0 })
        while true {
            let matching = entries.filter { entry in
                if let projectID, let entryPID = entry.projectID, entryPID == projectID {
                    return true
                }
                if !querySet.isEmpty && entry.kind == kind {
                    if kind == VideoEditKind.crop {
                        return !entry.videoIDs.isDisjoint(with: querySet)
                    }
                    return entry.videoIDs == querySet
                }
                return false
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

enum StudioSaveState: Equatable {
    case idle
    case saving
    case saved
    case failed(message: String, isConflict: Bool)
}

struct StudioPendingCloseFailure: Equatable {
    let message: String
    let isConflict: Bool
}

/// Common lifecycle interface implemented by all four Studio editor sessions so `AppState`
/// and `AppDelegate` can flush/clean up unsaved edits on quit or server switch regardless of editor kind.
@MainActor
protocol StudioActiveEditorSession: AnyObject {
    func flushUnsavedEditsForExternalExit() async -> Bool
    func cleanupEmptyDraftBeforeConfirmedExit() async
    func shutdownImmediately()
}

/// Recipe-agnostic draft session handling serial debounced autosave, version-based dirty tracking,
/// PUT timeout reconciliation, 409 conflict duplication, safe Back/Quit/Profile-Switch flushing,
/// and window-close background draining with Retry/Discard prompts.
///
/// Used directly by Phase 2/3 editors (`trim_intro`, `merge`, `hd_replace`) and embedded by
/// Phase 1 `StudioEditorSession` (`crop`).
@MainActor
@Observable
final class StudioDraftSession: StudioActiveEditorSession {
    private(set) var isOpening: Bool = true
    private(set) var openError: String?
    private(set) var isClosing: Bool = false
    private(set) var isTerminated: Bool = false

    private(set) var project: EditProjectView?
    private(set) var sources: [EditSourceInfo] = []
    private(set) var isLoadingSources: Bool = false
    private(set) var sourcesError: String?
    private(set) var created: Bool = false
    private(set) var serverRevision: UInt64 = 0
    private(set) var hasUserEdited: Bool = false

    var recipe: EditRecipe = EditRecipe()
    var mode: String = VideoEditMode.precise
    var title: String = ""

    private(set) var saveCoordinator = StudioSaveCoordinatorState()
    private(set) var saveState: StudioSaveState = .idle
    private(set) var pendingCloseFailure: StudioPendingCloseFailure?

    // Hooks for editor-specific integration (kept minimal & optional)
    @ObservationIgnored var recipeBuilder: (() -> EditRecipe)?
    @ObservationIgnored var onProjectUpdated: ((EditProjectView) -> Void)?
    @ObservationIgnored var onSourceChangedError: ((Error) -> Bool)?
    @ObservationIgnored var isUntouchedEmptyDraftCheck: (() -> Bool)?
    @ObservationIgnored var isBusyWithExternalOperation: (() -> Bool)?
    @ObservationIgnored var allowsImmediateCleanClose: (() -> Bool)?
    @ObservationIgnored var onBeforeFlush: (() async -> Void)?
    @ObservationIgnored var onBeforeDiscardClose: (() async -> Void)?
    @ObservationIgnored var onBeforeDisappearDrain: (() -> Void)?
    @ObservationIgnored var onBeforeShutdown: (() -> Void)?
    @ObservationIgnored var reloadHandler: (() -> Void)?

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var activeRequest: StudioEditorRequest?
    @ObservationIgnored private var sessionKind: String = VideoEditKind.crop
    @ObservationIgnored private var sessionVideoIDs: [Int] = []
    @ObservationIgnored private var sessionGeneration: Int = 0

    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var openTaskToken: Int = 0
    @ObservationIgnored private var sourcesTask: Task<Void, Never>?
    @ObservationIgnored private var sourcesTaskToken: Int = 0
    @ObservationIgnored private var saveDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var saveDebounceTaskToken: Int = 0
    @ObservationIgnored private var saveInFlightTask: Task<Void, Never>?
    @ObservationIgnored private var saveInFlightTaskToken: Int = 0

    @ObservationIgnored private var pendingCloseCallback: (() -> Void)?
    @ObservationIgnored private var hasStartedDisappearDrain: Bool = false

    var currentTracks: EditTrackChoices { recipe.tracks }

    var hasPendingUnsavedWork: Bool {
        !saveCoordinator.canCloseWithoutPrompt ||
        saveDebounceTask != nil ||
        saveInFlightTask != nil ||
        (isBusyWithExternalOperation?() ?? false)
    }

    var isUntouchedEmptyDraft: Bool {
        if let check = isUntouchedEmptyDraftCheck {
            return check()
        }
        guard created, !hasUserEdited else { return false }
        if let project {
            if project.status == VideoEditProjectStatus.analyzing { return false }
            if project.analysis != nil { return false }
        }
        return true
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        if let reqTitle = activeRequest?.title, !reqTitle.isEmpty {
            return reqTitle
        }
        if let pTitle = project?.title, !pTitle.isEmpty {
            return pTitle
        }
        return StudioCopy.kindLabel(sessionKind)
    }

    var saveStatusText: String? {
        if isOpening { return nil }
        switch saveState {
        case .idle:
            return created ? nil : "已载入草稿"
        case .saving:
            return "正在保存…"
        case .saved:
            return "已自动保存"
        case .failed:
            return "保存未完成"
        }
    }

    // MARK: - Direct Open (Phase 2/3 Editors: trim_intro, merge, hd_replace)

    /// Opens `request` unless this session is already opening or has already opened the same request.
    func openIfNeeded(request: StudioEditorRequest, api: APIClient, loadSources: Bool = true) {
        if activeRequest?.id == request.id,
           !isTerminated,
           (openTask != nil || (!isOpening && openError == nil && project != nil)) {
            return
        }
        open(request: request, api: api, loadSources: loadSources)
    }

    func open(request: StudioEditorRequest, api: APIClient, loadSources: Bool = true) {
        cancelAllTasks()
        sessionGeneration += 1
        let gen = sessionGeneration

        self.api = api
        self.activeRequest = request
        self.sessionKind = request.kind.apiKind
        self.sessionVideoIDs = request.videoIDs

        resetTransientState()

        openTaskToken += 1
        let token = openTaskToken
        openTask = Task { [weak self] in
            defer {
                if let self, self.openTaskToken == token {
                    self.openTask = nil
                }
            }
            await self?.performOpen(request: request, api: api, loadSources: loadSources, generation: gen)
        }
    }

    private func performOpen(
        request: StudioEditorRequest,
        api: APIClient,
        loadSources: Bool,
        generation: Int
    ) async {
        await StudioPendingSaveRegistry.shared.waitForPendingDrains(
            kind: request.kind.apiKind,
            videoIDs: request.videoIDs,
            projectID: request.projectID
        )
        guard generation == sessionGeneration, !Task.isCancelled else { return }

        do {
            let resolvedProject: EditProjectView
            let resolvedCreated: Bool
            if let pid = request.projectID {
                resolvedProject = try await api.fetchVideoEditProject(id: pid)
                resolvedCreated = false
            } else if request.kind == .crop {
                let opened = try await api.openVideoEdit(videoID: request.videoID)
                resolvedProject = opened.project
                resolvedCreated = opened.created
            } else {
                let opened = try await api.openVideoEditProject(
                    kind: request.kind.apiKind,
                    videoIDs: request.videoIDs
                )
                resolvedProject = opened.project
                resolvedCreated = opened.created
            }
            guard generation == sessionGeneration, !Task.isCancelled else { return }

            self.project = resolvedProject
            self.created = resolvedCreated
            self.serverRevision = resolvedProject.revision
            self.recipe = resolvedProject.recipe
            self.mode = resolvedProject.mode.isEmpty ? VideoEditMode.precise : resolvedProject.mode
            self.title = resolvedProject.title
            self.sessionKind = resolvedProject.kind.isEmpty ? request.kind.apiKind : resolvedProject.kind
            if self.sessionVideoIDs.isEmpty {
                self.sessionVideoIDs = Self.extractVideoIDs(from: resolvedProject, sources: [])
            }
            self.isOpening = false
            self.onProjectUpdated?(resolvedProject)

            if loadSources {
                self.reloadSources()
            }
        } catch is CancellationError {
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

    /// Loads or refreshes `/projects/{id}/sources` asynchronously without blocking editor opening.
    /// Older in-flight responses are discarded via generation + request token checks.
    func reloadSources() {
        sourcesTask?.cancel()
        sourcesTask = nil
        sourcesTaskToken += 1
        let token = sourcesTaskToken
        let gen = sessionGeneration

        guard let api, let projectID = project?.id, !isTerminated else {
            isLoadingSources = false
            return
        }

        isLoadingSources = true
        sourcesError = nil

        sourcesTask = Task { [weak self] in
            defer {
                if let self, gen == self.sessionGeneration, self.sourcesTaskToken == token {
                    self.sourcesTask = nil
                    self.isLoadingSources = false
                }
            }
            do {
                let loaded = try await api.fetchVideoEditSources(projectID: projectID)
                guard let self, gen == self.sessionGeneration, self.sourcesTaskToken == token, !Task.isCancelled else { return }
                self.sources = loaded
                self.sourcesError = nil
                if self.sessionVideoIDs.isEmpty, let proj = self.project {
                    self.sessionVideoIDs = Self.extractVideoIDs(from: proj, sources: loaded)
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, gen == self.sessionGeneration, self.sourcesTaskToken == token else { return }
                self.sourcesError = error.localizedDescription
            }
        }
    }

    // MARK: - External Open Integration (Phase 1 Single-Video Crop Editor)

    func beginExternalOpen(api: APIClient, request: StudioEditorRequest) {
        cancelAllTasks()
        sessionGeneration += 1
        self.api = api
        self.activeRequest = request
        self.sessionKind = request.kind.apiKind
        self.sessionVideoIDs = request.videoIDs
        resetTransientState()
    }

    func finishExternalOpen(project: EditProjectView, created: Bool, suspendAutoSave: Bool = false) {
        self.project = project
        self.created = created
        self.serverRevision = project.revision
        self.recipe = project.recipe
        self.mode = project.mode.isEmpty ? VideoEditMode.precise : project.mode
        self.title = project.title
        self.sessionKind = project.kind.isEmpty ? sessionKind : project.kind
        if suspendAutoSave {
            self.saveCoordinator.suspendAutoSave()
        }
        self.isOpening = false
        self.openError = nil
    }

    func failExternalOpen(_ message: String) {
        self.openError = message
        self.isOpening = false
    }

    private func resetTransientState() {
        isOpening = true
        openError = nil
        isClosing = false
        isTerminated = false
        hasStartedDisappearDrain = false
        project = nil
        sources = []
        isLoadingSources = false
        sourcesError = nil
        created = false
        serverRevision = 0
        hasUserEdited = false
        recipe = EditRecipe()
        mode = VideoEditMode.precise
        title = ""
        saveCoordinator.resetClean()
        saveState = .idle
        pendingCloseFailure = nil
        pendingCloseCallback = nil
    }

    // MARK: - Mutating & Syncing State

    func updateRecipe(_ mutate: (inout EditRecipe) -> Void) {
        mutate(&recipe)
        markEdited()
    }

    func updateMode(_ newMode: String) {
        mode = newMode
        markEdited()
    }

    func updateTitle(_ newTitle: String) {
        title = newTitle
        markEdited()
    }

    func markEdited(scheduleAutoSave: Bool = true) {
        hasUserEdited = true
        saveCoordinator.markEdited()
        pendingCloseFailure = nil
        guard scheduleAutoSave, !saveCoordinator.isSuspended else { return }
        scheduleDebouncedSave()
    }

    func markDirtyWithoutUserFlag(scheduleAutoSave: Bool = true) {
        saveCoordinator.markEdited()
        pendingCloseFailure = nil
        guard scheduleAutoSave, !saveCoordinator.isSuspended else { return }
        scheduleDebouncedSave()
    }

    func suspendAutoSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        saveCoordinator.suspendAutoSave()
    }

    @discardableResult
    func resumeAutoSave(scheduleIfDirty: Bool = true) -> Bool {
        let dirty = saveCoordinator.resumeAutoSave()
        if dirty && scheduleIfDirty {
            scheduleDebouncedSave()
        }
        return dirty
    }

    func syncServerProject(_ updated: EditProjectView, replaceRecipe: Bool = false) {
        self.project = updated
        self.serverRevision = updated.revision
        if replaceRecipe {
            self.recipe = updated.recipe
            self.mode = updated.mode.isEmpty ? self.mode : updated.mode
            self.title = updated.title
        } else {
            self.recipe.unknownFields = updated.recipe.unknownFields
            self.recipe.tracks = updated.recipe.tracks
        }
    }

    func recordExternalFailure(message: String, isConflict: Bool) {
        self.saveState = .failed(message: message, isConflict: isConflict)
    }

    // MARK: - Single Serial Save Channel Driven by Edit Version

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

    /// Flushes all pending edits (including edits made mid-PUT) on the single serial channel.
    @discardableResult
    func flushSavesNow() async -> Bool {
        if let beforeFlush = onBeforeFlush {
            await beforeFlush()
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

    /// Runs a special PUT (export options, detect-crop `confirmed=false`, duplicate-save, track conflict choice)
    /// on the exact same single serial channel. Closures are evaluated AFTER any in-flight PUT finishes so edits
    /// arriving while waiting are never dropped or overwritten.
    @discardableResult
    func performSpecialSave(
        recipeProvider: (() -> EditRecipe)? = nil,
        modeProvider: (() -> String)? = nil,
        titleProvider: (() -> String)? = nil,
        tracksOverride: EditTrackChoices? = nil
    ) async -> Bool {
        let gen = sessionGeneration
        return await performSpecialSave(
            generation: gen,
            recipeProvider: recipeProvider,
            modeProvider: modeProvider,
            titleProvider: titleProvider,
            tracksOverride: tracksOverride
        )
    }

    @discardableResult
    private func performSpecialSave(
        generation: Int,
        recipeProvider: (() -> EditRecipe)? = nil,
        modeProvider: (() -> String)? = nil,
        titleProvider: (() -> String)? = nil,
        tracksOverride: EditTrackChoices? = nil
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
                recipeProvider: recipeProvider,
                modeProvider: modeProvider,
                titleProvider: titleProvider,
                tracksOverride: tracksOverride
            )
            if resultOK && !self.saveCoordinator.isSuspended && self.saveCoordinator.hasUnsavedEdits {
                await self.runSerialSaveDrain(generation: generation, taskToken: token)
            }
        }
        saveInFlightTask = task
        await task.value
        return resultOK
    }

    @discardableResult
    private func performSingleSave(
        generation: Int,
        sentVersion: UInt64,
        recipeProvider: (() -> EditRecipe)? = nil,
        modeProvider: (() -> String)? = nil,
        titleProvider: (() -> String)? = nil,
        tracksOverride: EditTrackChoices? = nil,
        didRetryTimeout: Bool = false
    ) async -> Bool {
        guard let api, let project else {
            saveCoordinator.completeSaveCancelled(sentVersion: sentVersion)
            return false
        }
        saveState = .saving

        var recipeToSend = recipeProvider?() ?? recipeBuilder?() ?? recipe
        if let tracksOverride {
            recipeToSend.tracks = tracksOverride
        }
        let modeToSend = modeProvider?() ?? mode
        let titleToSend = titleProvider?() ?? title
        let expectedRev = serverRevision

        do {
            let updated = try await api.updateVideoEditRecipe(
                projectID: project.id,
                expectedRevision: expectedRev,
                recipe: recipeToSend,
                mode: modeToSend,
                title: titleToSend
            )
            guard generation == sessionGeneration, !Task.isCancelled else {
                saveCoordinator.completeSaveCancelled(sentVersion: sentVersion)
                return false
            }
            let stillDirty = saveCoordinator.completeSaveSuccess(sentVersion: sentVersion)
            self.project = updated
            self.serverRevision = updated.revision
            if !stillDirty {
                self.recipe = updated.recipe
                self.mode = updated.mode.isEmpty ? modeToSend : updated.mode
                self.title = updated.title
            }
            self.onProjectUpdated?(updated)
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
            if onSourceChangedError?(error) == true {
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
                            sentTitle: titleToSend,
                            expectedRevision: expectedRev,
                            serverProject: latest
                        ) {
                        case .alreadyApplied:
                            let stillDirty = saveCoordinator.completeSaveSuccess(sentVersion: sentVersion)
                            self.project = latest
                            self.serverRevision = latest.revision
                            if !stillDirty {
                                self.recipe = latest.recipe
                                self.mode = latest.mode.isEmpty ? modeToSend : latest.mode
                                self.title = latest.title
                            }
                            self.onProjectUpdated?(latest)
                            self.saveState = stillDirty ? .saving : .saved
                            return true
                        case .canRetryOnce:
                            if !didRetryTimeout {
                                return await performSingleSave(
                                    generation: generation,
                                    sentVersion: sentVersion,
                                    recipeProvider: recipeProvider,
                                    modeProvider: modeProvider,
                                    titleProvider: titleProvider,
                                    tracksOverride: tracksOverride,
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

    /// Persists track choices / mode / custom recipe mutations before preflight.
    func commitTracksAndSave(_ tracks: EditTrackChoices?, mode: String? = nil) async -> Bool {
        if let tracks {
            recipe.tracks = tracks
        }
        if let mode {
            self.mode = mode
        }
        hasUserEdited = true
        saveCoordinator.markEdited()
        return await performSpecialSave(
            modeProvider: mode.map { m in { m } },
            tracksOverride: tracks
        )
    }

    // MARK: - Conflict Recovery: Reload or Duplicate as New Draft

    func reloadFromServer() {
        if let reloadHandler {
            reloadHandler()
            return
        }
        guard let req = activeRequest, let api else { return }
        open(
            request: StudioEditorRequest(
                kind: req.kind,
                videoIDs: req.videoIDs,
                projectID: project?.id ?? req.projectID,
                title: req.title
            ),
            api: api
        )
    }

    private func currentSaveFailureMessage() -> String {
        if case .failed(let msg, _) = saveState, !msg.isEmpty {
            return msg
        }
        if let msg = saveCoordinator.lastFailure?.message, !msg.isEmpty {
            return msg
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
                self.onProjectUpdated?(dup)
                createdDup = true
            }
            self.saveCoordinator.markEdited()
            let ok = await self.performSpecialSave(generation: generation)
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

    // MARK: - Window Close Background Drain

    func handleViewDisappear(onDeferredNotice: @escaping (String) -> Void) {
        guard !isTerminated, !hasStartedDisappearDrain else { return }

        onBeforeDisappearDrain?()
        openTask?.cancel()
        openTask = nil
        openTaskToken += 1
        sourcesTask?.cancel()
        sourcesTask = nil
        sourcesTaskToken += 1
        isLoadingSources = false

        guard !isOpening, openError == nil, project != nil, hasPendingUnsavedWork else {
            shutdownImmediately()
            return
        }

        hasStartedDisappearDrain = true
        let gen = sessionGeneration
        let kind = sessionKind
        let vids = sessionVideoIDs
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

            let isExternalBusy = self.isBusyWithExternalOperation?() ?? false
            let alreadyConflicted = (
                self.saveInFlightTask == nil &&
                !isExternalBusy &&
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
        StudioPendingSaveRegistry.shared.register(
            id: drainID,
            kind: kind,
            videoIDs: vids,
            projectID: pid,
            task: drainTask
        )
    }

    // MARK: - Safe Back / Quit / Profile Switch Exit

    func closeCleanly(onFinished: @escaping () -> Void) {
        guard !isClosing else { return }
        let isExternalBusy = isBusyWithExternalOperation?() ?? false

        if isUntouchedEmptyDraft && !isExternalBusy {
            isClosing = true
            Task { [weak self] in
                guard let self else { return }
                await self.cleanupEmptyDraftBeforeConfirmedExit()
                self.shutdownImmediately()
                onFinished()
            }
            return
        }

        if allowsImmediateCleanClose?() == true && !isExternalBusy {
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
        Task { [weak self] in
            if let self, let beforeDiscard = self.onBeforeDiscardClose {
                await beforeDiscard()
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

    func flushUnsavedEditsForExternalExit() async -> Bool {
        let isExternalBusy = isBusyWithExternalOperation?() ?? false
        if isUntouchedEmptyDraft && !isExternalBusy {
            return true
        }
        if !hasPendingUnsavedWork {
            return true
        }
        return await flushSavesNow()
    }

    func cleanupEmptyDraftBeforeConfirmedExit() async {
        guard isUntouchedEmptyDraft, let deleteID = project?.id, let api else { return }
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        try? await api.deleteVideoEditProject(id: deleteID)
        created = false
    }

    func shutdownImmediately() {
        isTerminated = true
        sessionGeneration += 1
        isClosing = false
        cancelAllTasks()
        onBeforeShutdown?()
    }

    private func cancelAllTasks() {
        openTask?.cancel(); openTask = nil; openTaskToken += 1
        sourcesTask?.cancel(); sourcesTask = nil; sourcesTaskToken += 1; isLoadingSources = false
        saveDebounceTask?.cancel(); saveDebounceTask = nil; saveDebounceTaskToken += 1
        saveInFlightTask?.cancel(); saveInFlightTask = nil; saveInFlightTaskToken += 1
    }

    private static func extractVideoIDs(from project: EditProjectView, sources: [EditSourceInfo]) -> [Int] {
        if !sources.isEmpty {
            return sources.map(\.videoID)
        }
        if let items = project.recipe.trimIntro?.items, !items.isEmpty {
            return items.map(\.videoID)
        }
        if let mergeSources = project.recipe.merge?.sources, !mergeSources.isEmpty {
            return mergeSources.map(\.videoID)
        }
        if let hd = project.recipe.hdReplace {
            return [hd.longVideoID, hd.hdVideoID].filter { $0 > 0 }
        }
        if let cropItems = project.recipe.crop?.items, !cropItems.isEmpty {
            return cropItems.map(\.videoID)
        }
        return []
    }
}

// MARK: - Shared Status Banners for Draft Conflict & Close Failures

/// Reusable top banners for save failures, 409 conflicts, and blocked close actions.
/// Safe-area opt-out (`ignoresSafeAreaEdges: []`) prevents overlapping titlebar hit-testing.
struct StudioDraftStatusBanners: View {
    let draft: StudioDraftSession
    let onToast: (String, Bool) -> Void

    var body: some View {
        if let closeFail = draft.pendingCloseFailure {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(CinemaTheme.crimson)
                Text("未能保存修改：\(closeFail.message)")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)
                Spacer()
                StudioPillButton(title: "重试保存") {
                    draft.retryCloseSave()
                }
                StudioPillButton(title: "另存为新草稿") {
                    draft.saveAsNewDraft(closeAfterSave: true, toast: onToast)
                }
                StudioPillButton(title: "放弃修改并离开", destructive: true) {
                    draft.discardAndClose()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(CinemaTheme.crimson.opacity(closeFail.isConflict ? 0.14 : 0.10), ignoresSafeAreaEdges: [])
            .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
            Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
        } else if case .failed(let message, let isConflict) = draft.saveState {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(CinemaTheme.crimson)
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)
                Spacer()
                StudioPillButton(title: "重新载入") {
                    draft.reloadFromServer()
                }
                StudioPillButton(title: "另存为新草稿") {
                    draft.saveAsNewDraft(toast: onToast)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(CinemaTheme.crimson.opacity(isConflict ? 0.12 : 0.08), ignoresSafeAreaEdges: [])
            .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
            Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
        }
    }
}
