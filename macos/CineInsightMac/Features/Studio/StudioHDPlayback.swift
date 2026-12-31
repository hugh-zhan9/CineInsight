import AVFoundation
import Observation

enum StudioHDCalibration: Equatable {
    case advanceLong, advanceHD, none

    static func correction(longMS: Int64, hdMS: Int64, previous: Self = .none) -> Self {
        // Ignore the first opposite reading after a seek to avoid chasing an overshoot.
        if hdMS - longMS > 40 && previous != .advanceHD { return .advanceLong }
        if longMS - hdMS > 40 && previous != .advanceLong { return .advanceHD }
        return .none
    }
}

/// Each comparison player gets its own bounded timeline. mpv counts bytes, not characters.
func studioHDEditList(_ clips: [(target: String, startMS: Int64, lengthMS: Int64)]) -> String {
    func seconds(_ ms: Int64) -> String { String(format: "%lld.%03lld", ms / 1000, ms % 1000) }
    return "edl://" + clips.map {
        "%\($0.target.utf8.count)%\($0.target),\(seconds($0.startMS)),\(seconds($0.lengthMS))"
    }.joined(separator: ";")
}

@MainActor
@Observable
final class StudioHDPlayback {
    let long = Side()
    let hd = Side()
    private(set) var offsetMS: Int64
    private(set) var playing = false
    private let segment: EditHDSegment

    init(segment: EditHDSegment, offsetMS: Int64) {
        self.segment = segment
        self.offsetMS = offsetMS
    }

    func shutdown() {
        playing = false
        long.shutdown()
        hd.shutdown()
    }

    func run(api: APIClient, profile: ServerProfile, longID: Int, hdID: Int) async throws {
        let base = offsetMS
        let remaining = segment.lengthMS - base
        async let left: Void = long.prepare(api: api, profile: profile, videoID: longID,
            startMS: segment.longStartMS + base, lengthMS: remaining, muted: segment.audioSource != VideoEditAudioSource.long)
        async let right: Void = hd.prepare(api: api, profile: profile, videoID: hdID,
            startMS: segment.hdStartMS + base, lengthMS: remaining, muted: segment.audioSource != VideoEditAudioSource.hd)
        _ = try await (left, right)
        try Task.checkCancellation()
        guard !long.closed && !hd.closed else { return }
        long.play()
        hd.play()
        playing = true

        var nextCheck = ContinuousClock.now + .milliseconds(200)
        var previous = StudioHDCalibration.none
        while !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(25))
            let a = try long.elapsedMS()
            let b = try hd.elapsedMS()
            let lead = max(a, b)
            if lead >= remaining {
                offsetMS = segment.lengthMS
                return
            }
            offsetMS = base + lead
            guard ContinuousClock.now >= nextCheck else { continue }
            let correction = StudioHDCalibration.correction(longMS: a, hdMS: b, previous: previous)
            if correction != .none {
                let slower = correction == .advanceLong ? long : hd
                try await slower.advance(to: lead)
                nextCheck = .now + .milliseconds(500)
            } else {
                nextCheck = .now + .milliseconds(200)
            }
            previous = correction
        }
    }

    @MainActor
    @Observable
    final class Side {
        let handle = MPVPlayerHandle()
        var libraryPath = MPVNativePlayerView.resolveLibraryPath()
        private(set) var avPlayer: AVPlayer?
        private(set) var closed = false
        private var media: ResolvedMediaTarget?
        private var startMS: Int64 = 0
        private var lengthMS: Int64 = 0
        private var loadError: String?

        func prepare(api: APIClient, profile: ServerProfile, videoID: Int,
                     startMS: Int64, lengthMS: Int64, muted: Bool) async throws {
            let target = try await resolvePlayableMediaTarget(videoID: videoID, api: api, profile: profile)
            guard !closed, !Task.isCancelled else {
                target.relay?.stop()
                throw CancellationError()
            }
            media = target
            self.startMS = startMS
            self.lengthMS = lengthMS
            let deadline = ContinuousClock.now + .seconds(30)
            if libraryPath != nil {
                handle.onLoadError = { [weak self] in self?.loadError = $0 }
                handle.load(target: studioHDEditList([(target.target, startMS, lengthMS)]), start: 0, startPaused: true)
                // EDL's first frame is the exact in-point. Wait for decode, not just loadfile.
                while libraryPath != nil {
                    try await waitTick(until: deadline)
                    if let loadError { throw APIError.networkError(loadError) }
                    if let snap = try snapshot(), snap.playbackRestarted {
                        handle.setMuted(muted)
                        return
                    }
                }
            }
            let url = target.localPath.map { URL(fileURLWithPath: $0) } ?? URL(string: target.target)
            guard let url else { throw MediaTargetResolutionError.unavailable }
            let item = AVPlayerItem(url: url)
            item.forwardPlaybackEndTime = CMTime(value: startMS + lengthMS, timescale: 1000)
            let player = AVPlayer(playerItem: item)
            player.isMuted = muted
            avPlayer = player
            while item.status == .unknown { try await waitTick(until: deadline) }
            if let error = item.error { throw error }
            try await advance(to: 0)
            guard await player.preroll(atRate: 1) else { throw APIError.networkError("无法准备播放") }
        }

        private func waitTick(until deadline: ContinuousClock.Instant) async throws {
            try await Task.sleep(for: .milliseconds(15))
            if closed { throw CancellationError() }
            if .now >= deadline { throw APIError.networkError("等待画面就绪超时") }
        }

        func play() {
            if let avPlayer { avPlayer.playImmediately(atRate: 1) } else { handle.play() }
        }

        private func snapshot() throws -> MPVPlaybackSnapshot? {
            let snap = handle.snapshot()
            if let message = snap?.errorMessage, !message.isEmpty { throw APIError.networkError(message) }
            return snap
        }

        func elapsedMS() throws -> Int64 {
            if let avPlayer {
                if let error = avPlayer.currentItem?.error { throw error }
                let time = avPlayer.currentTime().seconds
                guard time.isFinite else { throw APIError.networkError("无法读取播放位置") }
                return max(0, Int64((time * 1000).rounded()) - startMS)
            }
            guard let snap = try snapshot() else { throw APIError.networkError("播放器已关闭") }
            return snap.eofReached ? lengthMS : Int64((snap.position * 1000).rounded())
        }

        func advance(to ms: Int64) async throws {
            if let avPlayer {
                let time = CMTime(value: startMS + ms, timescale: 1000)
                guard await avPlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) else {
                    throw APIError.networkError("无法定位画面")
                }
            } else {
                handle.seekAbsoluteExact(Double(ms) / 1000)
            }
        }

        func shutdown() {
            closed = true
            handle.shutdown()
            avPlayer?.cancelPendingPrerolls()
            avPlayer?.pause()
            avPlayer?.replaceCurrentItem(with: nil)
            media?.relay?.stop()
        }
    }
}
