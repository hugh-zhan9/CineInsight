import Foundation
import Observation

extension EditHDSegment {
    var needsReview: Bool { status == VideoEditHDSegmentStatus.conflict && !confirmed }
    var lengthMS: Int64 { longEndMS - longStartMS }

    func shifted(by direction: Int, in frames: StudioExactFrameCatalog, durationMS: Int64) -> Self? {
        guard let current = frames.stepFrame(from: hdStartMS, steps: 0, toleranceMS: 0),
              let next = frames.stepFrame(from: current, steps: direction, toleranceMS: 0),
              next >= 0, next + lengthMS <= durationMS else { return nil }
        var result = self
        result.hdStartMS = next
        result.hdEndMS = next + lengthMS
        result.origin = VideoEditOrigin.manual
        result.confirmed = false
        return result
    }
}

@MainActor
@Observable
final class StudioHDEditorSession {
    let draft = StudioDraftSession()
    private(set) var selected = 0
    private(set) var offsetMS: Int64 = 0
    private(set) var playback: StudioHDPlayback?
    var playbackError: String?
    var showingExport = false

    private struct Snapshot {
        let segments: [EditHDSegment]
        let selected: Int
    }
    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var exportMatches: [Int] = []
    private(set) var starting = false
    private(set) var cancelling = false
    private(set) var progress: Double = 0
    private(set) var analysisError: String?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var cancelTask: Task<Void, Never>?
    @ObservationIgnored private var retired = false

    var segments: [EditHDSegment] { draft.recipe.hdReplace?.segments ?? [] }
    var segment: EditHDSegment? { segments.indices.contains(selected) ? segments[selected] : nil }
    var pending: Int { segments.filter(\.needsReview).count }
    var analyzing: Bool { draft.project?.status == VideoEditProjectStatus.analyzing }
    var busy: Bool { starting || analyzing || cancelling || draft.isClosing }
    var canUndo: Bool { !busy && !undoStack.isEmpty }
    var canRedo: Bool { !busy && !redoStack.isEmpty }
    var canExport: Bool { !busy && !segments.isEmpty && pending == 0 }
    var longSource: EditSourceInfo? { draft.sources.first { $0.videoID == draft.recipe.hdReplace?.longVideoID } }
    var hdSource: EditSourceInfo? { draft.sources.first { $0.videoID == draft.recipe.hdReplace?.hdVideoID } }
    var audio: String? {
        guard let first = segments.first, segments.allSatisfy({ $0.audioSource == first.audioSource }) else { return nil }
        return first.audioSource
    }
    var coverage: Int {
        guard let duration = longSource?.durationMS, duration > 0 else { return 0 }
        let replaced = segments.filter { !$0.needsReview }.reduce(Int64(0)) { $0 + $1.lengthMS }
        return Int((Double(replaced) * 100 / Double(duration)).rounded())
    }

    init() {
        draft.onBeforeDisappearDrain = { [weak self] in self?.retire() }
        draft.onBeforeShutdown = { [weak self] in self?.retire() }
        // An accepted /analyze may still be in flight when Back is pressed.
        draft.isUntouchedEmptyDraftCheck = { [weak self] in
            guard let self else { return false }
            return draft.created && !draft.hasUserEdited && !starting && !analyzing && draft.project?.analysis == nil
        }
    }

    private func retire() {
        retired = true
        stop()
        analysisTask?.cancel()
    }

    func opened(api: APIClient) {
        guard let project = draft.project else { return }
        progress = 0
        resetSelection()
        if analyzing {
            draft.suspendAutoSave()
            followAnalysis(api: api)
        } else if segments.isEmpty && project.analysis == nil && project.status == VideoEditProjectStatus.draft {
            align(api: api)
        }
    }

    func align(api: APIClient) {
        guard !busy, let project = draft.project, let recipe = draft.recipe.hdReplace else { return }
        stop()
        starting = true
        analysisError = nil
        progress = 0
        // Reopening waits only for the start request, never for the full analysis.
        let id = UUID()
        let start = Task {
            defer {
                starting = false
                StudioPendingSaveRegistry.shared.unregister(id: id)
            }
            guard await draft.flushSavesNow(), !retired else { return }
            draft.suspendAutoSave()
            do {
                let result: EditProjectView
                do {
                    result = try await api.analyzeVideoEditProject(projectID: project.id, expectedRevision: draft.serverRevision)
                } catch let error as APIError where error.isTimeout {
                    let latest = try await api.fetchVideoEditProject(id: project.id)
                    guard latest.status == VideoEditProjectStatus.analyzing || latest.analysis != project.analysis else { throw error }
                    result = latest
                }
                guard !retired else { return }
                if result.status == VideoEditProjectStatus.analyzing {
                    draft.syncServerProject(result)
                    followAnalysis(api: api)
                } else {
                    finishAnalysis(result)
                }
            } catch {
                guard !retired else { return }
                draft.resumeAutoSave()
                if let error = error as? APIError, error.isConflict {
                    draft.recordExternalFailure(message: error.localizedDescription, isConflict: true)
                } else {
                    analysisError = error.localizedDescription
                }
            }
        }
        StudioPendingSaveRegistry.shared.register(id: id, kind: project.kind,
            videoIDs: [recipe.longVideoID, recipe.hdVideoID], projectID: project.id, task: start)
    }

    func updateProgress(_ event: VideoEditStateEvent) {
        if analyzing, event.projectID == draft.project?.id, event.status == VideoEditProjectStatus.analyzing {
            progress = max(progress, event.progress)
        }
    }

    func followAnalysis(api: APIClient) {
        guard let id = draft.project?.id else { return }
        analysisTask?.cancel()
        analysisError = nil
        analysisTask = Task {
            do {
                while !Task.isCancelled {
                    let status = try await api.fetchVideoEditStatus()
                    try Task.checkCancellation()
                    if status.analyzingProjectID == id {
                        progress = max(progress, status.analysisProgress)
                    } else {
                        let latest = try await api.fetchVideoEditProject(id: id)
                        try Task.checkCancellation()
                        if latest.status != VideoEditProjectStatus.analyzing {
                            finishAnalysis(latest)
                            return
                        }
                    }
                    try await Task.sleep(for: .milliseconds(750))
                }
            } catch {
                if !Task.isCancelled { analysisError = error.localizedDescription }
            }
        }
    }

    func cancelAnalysis(api: APIClient) {
        guard analyzing, !cancelling, let id = draft.project?.id else { return }
        cancelling = true
        analysisTask?.cancel()
        cancelTask = Task {
            defer { cancelling = false }
            do {
                try await api.cancelVideoEdit(projectID: id)
                guard !retired else { return }
                followAnalysis(api: api)
            } catch {
                if !retired { analysisError = error.localizedDescription }
            }
        }
    }

    private func finishAnalysis(_ project: EditProjectView) {
        draft.syncServerProject(project, replaceRecipe: true)
        draft.resumeAutoSave()
        resetSelection()
    }

    private func resetSelection() {
        undoStack.removeAll()
        redoStack.removeAll()
        let error = draft.project?.analysis?.error ?? ""
        analysisError = error.isEmpty ? nil : error
        select(segments.firstIndex(where: \.needsReview) ?? 0)
    }

    func select(_ index: Int) {
        selected = index
        seek((segment?.lengthMS ?? 0) / 2)
    }

    func seek(_ offset: Int64) {
        stop()
        offsetMS = offset
        playbackError = nil
    }

    func stop() {
        guard let playback else { return }
        offsetMS = playback.offsetMS
        playback.shutdown()
        self.playback = nil
    }

    func togglePlay() {
        if playback != nil { stop(); return }
        guard let segment else { return }
        if offsetMS >= segment.lengthMS { offsetMS = 0 }
        playbackError = nil
        playback = StudioHDPlayback(segment: segment, offsetMS: offsetMS)
    }

    private var snapshot: Snapshot { Snapshot(segments: segments, selected: selected) }

    private func edit(_ change: (inout [EditHDSegment]) -> Void) {
        stop()
        undoStack.append(snapshot)
        redoStack.removeAll()
        var updated = segments
        change(&updated)
        draft.updateRecipe { $0.hdReplace?.segments = updated }
    }

    func shift(to adjusted: EditHDSegment) {
        edit { $0[selected] = adjusted }
    }

    func confirm() {
        edit { $0[selected].confirmed = true }
        if let next = segments.firstIndex(where: \.needsReview) { select(next) }
    }

    func remove() {
        edit { $0.remove(at: selected) }
        select(segments.firstIndex(where: \.needsReview) ?? min(selected, max(0, segments.count - 1)))
    }

    func useAudio(_ source: String) {
        guard source != audio else { return }
        edit { items in
            for i in items.indices { items[i].audioSource = source }
        }
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(snapshot)
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(snapshot)
        restore(next)
    }

    private func restore(_ state: Snapshot) {
        draft.updateRecipe { $0.hdReplace?.segments = state.segments }
        select(state.selected)
    }

    func openExport() {
        guard canExport else { return }
        stop()
        exportMatches = segments.indices.filter {
            segments[$0].status == VideoEditHDSegmentStatus.matched && !segments[$0].confirmed
        }
        showingExport = true
    }

    func confirmMatches() {
        for index in exportMatches {
            draft.recipe.hdReplace?.segments[index].confirmed = true
        }
    }

    func cancelExport() {
        // A warning or track choice can keep the sheet open after the first check.
        if exportMatches.contains(where: { segments[$0].confirmed }) {
            draft.updateRecipe { recipe in
                for index in exportMatches { recipe.hdReplace?.segments[index].confirmed = false }
            }
        }
        showingExport = false
    }
}
