import AVFoundation
import Foundation
import Observation

/// Self-contained playback controller owned exclusively by the Studio editor.
/// Never reports watch progress, completion state, or triggers post-play recommendations.
@MainActor
@Observable
final class StudioPlayerController {
    let mpvHandle = MPVPlayerHandle()
    private(set) var libraryPath: String? = MPVNativePlayerView.resolveLibraryPath()
    private(set) var useAVKitFallback: Bool = false
    private(set) var avPlayer: AVPlayer?

    private(set) var isLoaded: Bool = false
    private(set) var isPlaying: Bool = false
    private(set) var currentMS: Int64 = 0
    private(set) var playbackError: String?

    @ObservationIgnored var durationMS: Int64 = 0
    @ObservationIgnored var removeRangesProvider: () -> [StudioTimeRange] = { [] }
    @ObservationIgnored var onPositionChanged: ((Int64) -> Void)?

    @ObservationIgnored private var resolvedLocalPath: String?
    @ObservationIgnored private var resolvedTarget: String?
    @ObservationIgnored private var mediaRelay: LocalMediaRelay?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var skipGuardUntil: Date = .distantPast
    @ObservationIgnored private var activeVideoID: Int?
    @ObservationIgnored private var loadGeneration: Int = 0

    func load(videoID: Int, initialMS: Int64, durationMS: Int64, api: APIClient, profile: ServerProfile) async {
        loadGeneration += 1
        let gen = loadGeneration
        activeVideoID = videoID
        self.durationMS = max(0, durationMS)
        currentMS = max(0, min(self.durationMS, initialMS))
        isPlaying = false
        isLoaded = false
        playbackError = nil
        stopPollTask()
        mediaRelay?.stop()
        mediaRelay = nil
        avPlayer?.pause()
        avPlayer = nil

        let resolved: ResolvedMediaTarget
        do {
            resolved = try await resolvePlayableMediaTarget(videoID: videoID, api: api, profile: profile)
        } catch is CancellationError {
            return
        } catch {
            guard gen == loadGeneration else { return }
            playbackError = error.localizedDescription
            return
        }

        guard gen == loadGeneration, !Task.isCancelled else {
            resolved.relay?.stop()
            return
        }

        resolvedLocalPath = resolved.localPath
        resolvedTarget = resolved.target
        mediaRelay = resolved.relay
        isLoaded = true

        if libraryPath == nil {
            useAVKitFallback = true
            setupAVKitFallback(startMS: currentMS)
        } else {
            useAVKitFallback = false
            mpvHandle.onLoadError = { [weak self] message in
                guard let self, gen == self.loadGeneration else { return }
                self.playbackError = message
            }
            mpvHandle.load(target: resolved.target, start: Double(currentMS) / 1000.0, startPaused: true)
        }
        startPollTask(generation: gen)
    }

    func fallbackToAVKit(reason: String) {
        guard !useAVKitFallback else { return }
        useAVKitFallback = true
        setupAVKitFallback(startMS: currentMS)
        if !reason.isEmpty {
            playbackError = nil
        }
    }

    private func setupAVKitFallback(startMS: Int64) {
        guard let target = resolvedTarget else { return }
        let url: URL?
        if let local = resolvedLocalPath {
            url = URL(fileURLWithPath: local)
        } else {
            url = URL(string: target)
        }
        guard let url else { return }
        let player = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))
        if startMS > 0 {
            let cm = CMTime(value: startMS, timescale: 1000)
            player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        player.pause()
        avPlayer = player
    }

    func play() {
        guard isLoaded else { return }
        let ranges = removeRangesProvider()
        let kept = StudioTimelineModel.keptRanges(durationMS: durationMS, removeRanges: ranges)
        guard !kept.isEmpty else {
            pause()
            return
        }

        var targetMS = currentMS
        if let skipTo = skipTarget(for: targetMS, in: ranges) {
            targetMS = skipTo
        }
        if let lastKept = kept.last, targetMS >= lastKept.endMS - 30 {
            targetMS = kept[0].startMS
        }
        if targetMS != currentMS {
            seekExact(toMS: targetMS, keepPaused: false)
        }

        isPlaying = true
        skipGuardUntil = Date().addingTimeInterval(0.18)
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

    func seekExact(toMS ms: Int64, keepPaused: Bool? = nil) {
        let clamped = max(0, min(max(durationMS, 0), ms))
        currentMS = clamped
        skipGuardUntil = Date().addingTimeInterval(0.16)

        let shouldPause = keepPaused ?? !isPlaying
        if shouldPause {
            isPlaying = false
        }

        if useAVKitFallback {
            if shouldPause { avPlayer?.pause() }
            let cm = CMTime(value: clamped, timescale: 1000)
            avPlayer?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            if shouldPause { mpvHandle.pause() }
            mpvHandle.seekAbsoluteExact(Double(clamped) / 1000.0)
        }
        onPositionChanged?(clamped)
    }

    func shutdown() {
        loadGeneration += 1
        stopPollTask()
        isPlaying = false
        isLoaded = false
        mpvHandle.shutdown()
        avPlayer?.pause()
        avPlayer = nil
        mediaRelay?.stop()
        mediaRelay = nil
        resolvedLocalPath = nil
        resolvedTarget = nil
        activeVideoID = nil
    }

    // MARK: - Telemetry & Cut-Skipping Loop

    private func startPollTask(generation: Int) {
        stopPollTask()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalMS: UInt64 = (self?.isPlaying == true) ? 50 : 180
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
        var posMS = currentMS
        var enginePaused = !isPlaying
        var reachedEOF = false

        if !useAVKitFallback, let snap = mpvHandle.snapshot() {
            if snap.duration > 0 && durationMS <= 0 {
                durationMS = Int64((snap.duration * 1000.0).rounded())
            }
            if !snap.errorMessage.isEmpty {
                playbackError = snap.errorMessage
            }
            posMS = Int64((max(0, snap.position) * 1000.0).rounded())
            enginePaused = snap.paused
            reachedEOF = snap.eofReached
        } else if let avPlayer {
            let secs = avPlayer.currentTime().seconds
            if secs.isFinite && secs >= 0 {
                posMS = Int64((secs * 1000.0).rounded())
            }
            enginePaused = avPlayer.timeControlStatus == .paused
            if durationMS > 200 && enginePaused && posMS >= durationMS - 120 {
                reachedEOF = true
            }
        } else {
            return
        }

        if reachedEOF && isPlaying {
            pause()
            return
        }

        if isPlaying && enginePaused && Date() >= skipGuardUntil {
            isPlaying = false
        }

        // Skip removed segments during playback
        if isPlaying && Date() >= skipGuardUntil {
            let ranges = removeRangesProvider()
            if let skipTo = skipTarget(for: posMS, in: ranges) {
                let kept = StudioTimelineModel.keptRanges(durationMS: durationMS, removeRanges: ranges)
                if let lastKept = kept.last, skipTo >= lastKept.endMS - 20 {
                    pause()
                    seekExact(toMS: lastKept.endMS, keepPaused: true)
                } else {
                    seekExact(toMS: skipTo, keepPaused: false)
                }
                return
            }
        }

        if isPlaying && abs(posMS - currentMS) >= 10 {
            currentMS = max(0, min(max(durationMS, posMS), posMS))
            onPositionChanged?(currentMS)
        }
    }

    private func skipTarget(for ms: Int64, in ranges: [StudioTimeRange]) -> Int64? {
        for cut in ranges {
            if ms >= cut.startMS && ms < cut.endMS {
                return cut.endMS
            }
        }
        return nil
    }
}
