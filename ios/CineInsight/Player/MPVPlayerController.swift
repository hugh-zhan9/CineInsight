import AVFoundation
import Foundation
import Libmpv
import Observation
import QuartzCore
import SwiftUI
import UIKit

// MARK: - Player Auxiliary Types

public struct MPVTrack: Identifiable, Hashable, Sendable {
    public let id: Int
    public let type: String
    public let title: String
    public let lang: String
    public let codec: String
    public let isDefault: Bool
    public let isForced: Bool
    public let isExternal: Bool
    public let isSelected: Bool

    public init(
        id: Int,
        type: String,
        title: String = "",
        lang: String = "",
        codec: String = "",
        isDefault: Bool = false,
        isForced: Bool = false,
        isExternal: Bool = false,
        isSelected: Bool = false
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.lang = lang
        self.codec = codec
        self.isDefault = isDefault
        self.isForced = isForced
        self.isExternal = isExternal
        self.isSelected = isSelected
    }

    public var displayName: String {
        var parts: [String] = []
        if !title.isEmpty {
            parts.append(title)
        }
        if !lang.isEmpty {
            parts.append(lang.uppercased())
        }
        if isForced
            && !title.localizedCaseInsensitiveContains("forced")
            && !title.contains("强制") {
            parts.append("Forced")
        }
        if !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        if parts.isEmpty {
            let prefix = type == "audio" ? "音轨" : "字幕"
            return "\(prefix) #\(id)"
        }
        return parts.joined(separator: " · ")
    }

    /// Bitmap subtitle codecs (PGS/VobSub/DVB/XSUB) cannot be represented as plain `sub-text`
    /// and must stay rendered by libmpv onto the rotated Metal surface.
    public var isBitmapSubtitle: Bool {
        guard type == "sub" else { return false }
        let c = codec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return c.contains("pgs")
            || c.contains("dvd_subtitle")
            || c.contains("dvb_subtitle")
            || c.contains("vobsub")
            || c.contains("xsub")
            || c.contains("bitmap")
            || c == "dvdsub"
            || c == "dvbsub"
    }
}

public enum MPVAspectMode: String, CaseIterable, Identifiable, Sendable {
    case fit
    case fill
    case ratio16x9
    case ratio4x3

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fit: return "适应"
        case .fill: return "铺满"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        }
    }
}

// MARK: - Isolated Libmpv Execution Box (Serial Queue Owned)

private struct MPVLoadRequest: Sendable {
    let url: URL
    let startPosition: Double
    let externalCues: [SubtitleCue]
    let rawSRTData: Data?
    let generation: UInt64
}

private enum MPVCoreEvent: Sendable {
    case pauseChanged(Bool)
    case bufferingChanged(Bool)
    case timePosChanged(Double)
    case durationChanged(Double)
    case bufferDurationChanged(Double)
    case speedChanged(Double)
    case eofChanged(Bool)
    case selectedAudioChanged(Int)
    case selectedSubtitleChanged(Int)
    case subtitleTextChanged(String?)
    case tracksUpdated(audio: [MPVTrack], subtitle: [MPVTrack], selectedAudio: Int, selectedSubtitle: Int)
    case fileStarted
    case fileLoaded
    case logMessage(String)
    case errorOccurred(String)
}

private final class MPVCoreBox: @unchecked Sendable {
    let queue = DispatchQueue(label: "com.cineinsight.ios.mpv.core", qos: .userInitiated)
    private var handle: OpaquePointer?
    private var isDestroyed = false
    private var isInitialized = false
    private var pendingStartPosition: Double = 0
    private var pendingTempSRTPath: String?
    private var activeLoadGeneration: UInt64 = 0
    private var awaitingStartFile: Bool = false
    private var recentErrorLogs: [String] = []
    private var currentAspectMode: MPVAspectMode = .fit
    private var isAspectNudgedForResize: Bool = false
    private var isReconfigInFlight: Bool = false
    private var reconfigSentUptime: TimeInterval = 0
    private var desiredDrawableWidth: Int = 0
    private var desiredDrawableHeight: Int = 0
    private var resizeSyncRetries: Int = 0
    private var onEvents: @Sendable (UInt64, [MPVCoreEvent]) -> Void

    init(onEvents: @escaping @Sendable (UInt64, [MPVCoreEvent]) -> Void) {
        self.onEvents = onEvents
    }

    func initialize(metalLayer: MetalLayer, completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        let widValue = Int64(Int(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        queue.async { [self] in
            if isDestroyed {
                return
            }
            if isInitialized, handle != nil {
                completion(.success(()))
                return
            }

            guard let mpv = mpv_create() else {
                completion(.failure(NSError(domain: "MPVPlayer", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法创建 libmpv 实例"])))
                return
            }

            var wid = widValue
            mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)

            let options: [(String, String)] = [
                ("vo", "gpu-next"),
                ("gpu-api", "vulkan"),
                ("gpu-context", "moltenvk"),
                ("hwdec", "videotoolbox"),
                ("keepaspect", "yes"),
                ("subs-match-os-language", "yes"),
                ("subs-fallback", "yes"),
                ("sub-auto", "no"),
                ("sub-visibility", "no"),
                ("blend-subtitles", "video"),
                ("keep-open", "yes"),
                ("cache", "yes"),
                ("demuxer-max-bytes", "64MiB"),
                ("demuxer-max-back-bytes", "32MiB"),
                ("demuxer-readahead-secs", "20"),
                ("network-timeout", "15"),
                ("http-proxy", ""),
                ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_at_eof=0,reconnect_delay_max=2"),
                ("video-sync", "audio"),
                ("audio-client-name", "CineInsight"),
                ("terminal", "no"),
                ("input-default-bindings", "no"),
                ("input-vo-keyboard", "no")
            ]

            for (key, value) in options {
                mpv_set_option_string(mpv, key, value)
            }
            mpv_request_log_messages(mpv, "warn")

            let status = mpv_initialize(mpv)
            guard status >= 0 else {
                let errText = Self.errorString(status)
                mpv_terminate_destroy(mpv)
                completion(.failure(NSError(domain: "MPVPlayer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "初始化 libmpv 失败：\(errText)"])))
                return
            }

            self.handle = mpv
            self.isInitialized = true

            mpv_observe_property(mpv, 1, "pause", MPV_FORMAT_FLAG)
            mpv_observe_property(mpv, 2, "paused-for-cache", MPV_FORMAT_FLAG)
            mpv_observe_property(mpv, 3, "time-pos", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 4, "duration", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 5, "demuxer-cache-duration", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 6, "speed", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 7, "eof-reached", MPV_FORMAT_FLAG)
            mpv_observe_property(mpv, 8, "aid", MPV_FORMAT_INT64)
            mpv_observe_property(mpv, 9, "sid", MPV_FORMAT_INT64)
            mpv_observe_property(mpv, 10, "track-list", MPV_FORMAT_NONE)
            mpv_observe_property(mpv, 11, "sub-text", MPV_FORMAT_STRING)

            let ctx = Unmanaged.passUnretained(self).toOpaque()
            mpv_set_wakeup_callback(mpv, { rawCtx in
                guard let rawCtx else { return }
                let box = Unmanaged<MPVCoreBox>.fromOpaque(rawCtx).takeUnretainedValue()
                box.scheduleEventDrain()
            }, ctx)

            completion(.success(()))
        }
    }

    func load(url: URL, startPosition: Double, tempSRTPath: String?, generation: UInt64) {
        queue.async { [self] in
            guard !isDestroyed, let mpv = handle else { return }
            self.activeLoadGeneration = generation
            self.awaitingStartFile = true
            self.pendingStartPosition = max(0, startPosition)
            self.pendingTempSRTPath = tempSRTPath
            self.recentErrorLogs.removeAll()
            self.isAspectNudgedForResize = false
            self.isReconfigInFlight = false
            self.reconfigSentUptime = 0
            self.resizeSyncRetries = 0

            // Flush any unread events from the previous file before issuing the new loadfile.
            while let stale = mpv_wait_event(mpv, 0), stale.pointee.event_id != MPV_EVENT_NONE {
                if stale.pointee.event_id == MPV_EVENT_SHUTDOWN { return }
            }

            // Reset track selection before replacing media so a previous video's `sid="no"` or high track ID never leaks.
            mpv_set_property_string(mpv, "sid", "auto")

            var pauseFlag: Int32 = 0
            mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &pauseFlag)

            if startPosition > 0.5 {
                mpv_set_property_string(mpv, "start", String(format: "%.3f", startPosition))
            } else {
                mpv_set_property_string(mpv, "start", "none")
            }

            let status = runCommand(mpv, ["loadfile", url.absoluteString, "replace"])
            if status < 0 {
                self.awaitingStartFile = false
                onEvents(generation, [.errorOccurred("加载视频失败：\(Self.errorString(status))")])
            }
        }
    }

    func setFlag(_ name: String, value: Bool) {
        queue.async { [self] in
            guard !isDestroyed, let mpv = handle else { return }
            var flag: Int32 = value ? 1 : 0
            mpv_set_property(mpv, name, MPV_FORMAT_FLAG, &flag)
        }
    }

    func setDouble(_ name: String, value: Double) {
        queue.async { [self] in
            guard !isDestroyed, let mpv = handle else { return }
            var val = value
            mpv_set_property(mpv, name, MPV_FORMAT_DOUBLE, &val)
        }
    }

    func setInt64(_ name: String, value: Int64) {
        queue.async { [self] in
            guard !isDestroyed, let mpv = handle else { return }
            var val = value
            mpv_set_property(mpv, name, MPV_FORMAT_INT64, &val)
        }
    }

    func setString(_ name: String, value: String) {
        queue.async { [self] in
            guard !isDestroyed, let mpv = handle else { return }
            mpv_set_property_string(mpv, name, value)
        }
    }

    func setAspectMode(_ mode: MPVAspectMode) {
        queue.async { [self] in
            let modeChanged = (currentAspectMode != mode)
            currentAspectMode = mode
            if modeChanged {
                isAspectNudgedForResize = false
                isReconfigInFlight = false
                reconfigSentUptime = 0
                resizeSyncRetries = 0
            }
            guard !isDestroyed, let mpv = handle else { return }
            if modeChanged || !isAspectNudgedForResize {
                applyAspectModeLocked(mpv, mode: mode)
            } else {
                var panscan: Double = (mode == .fill) ? 1.0 : 0.0
                mpv_set_property(mpv, "panscan", MPV_FORMAT_DOUBLE, &panscan)
            }
        }
    }

    /// Synchronizes MoltenVK swapchain & libmpv `vo->dwidth`/`vo->dheight` when the host
    /// `CAMetalLayer.drawableSize` changes (e.g. real Portrait <-> Landscape rotation).
    /// MPVKit 1.0.0's `context_moltenvk.m` only calls `ra_vk_ctx_resize` inside `moltenvk_reconfig`
    /// (`moltenvk_control` returns `VO_NOTIMPL`), so we reconcile `osd-dimensions` against the
    /// latest `drawableSize` via a sub-pixel `video-aspect-override` toggle that triggers
    /// `_vo_reconfig2` -> `moltenvk_reconfig` -> `vo_gpu_next::resize` both while playing and paused.
    func syncSurfaceSize(width: Int, height: Int) {
        guard width > 1, height > 1 else { return }
        queue.async { [self] in
            if desiredDrawableWidth != width || desiredDrawableHeight != height {
                desiredDrawableWidth = width
                desiredDrawableHeight = height
                resizeSyncRetries = 0
            }
            reconcileDrawableSizeLocked()
        }
    }

    func command(_ args: [String]) {
        queue.async { [self] in
            guard !isDestroyed, let mpv = handle else { return }
            _ = runCommand(mpv, args)
        }
    }

    func teardown() {
        queue.async { [self] in
            guard !isDestroyed else { return }
            isDestroyed = true
            isInitialized = false
            if let mpv = handle {
                // Critical: clear wakeup callback BEFORE terminate_destroy so no callback fires into freed state.
                mpv_set_wakeup_callback(mpv, nil, nil)
                handle = nil
                mpv_terminate_destroy(mpv)
            }
        }
    }

    // MARK: - Event Loop (on serial queue)

    private func scheduleEventDrain() {
        queue.async { [self] in
            drainEventsLocked()
        }
    }

    private func drainEventsLocked() {
        guard !isDestroyed, let mpv = handle else { return }
        var batch: [MPVCoreEvent] = []
        var shouldReloadTracks = false

        while true {
            guard let eventPtr = mpv_wait_event(mpv, 0) else { break }
            let event = eventPtr.pointee
            if event.event_id == MPV_EVENT_NONE {
                break
            }

            switch event.event_id {
            case MPV_EVENT_SHUTDOWN:
                return

            case MPV_EVENT_START_FILE:
                awaitingStartFile = false
                batch.append(.fileStarted)
                continue

            default:
                if awaitingStartFile {
                    continue
                }
            }

            switch event.event_id {
            case MPV_EVENT_FILE_LOADED:
                batch.append(.fileLoaded)
                if let srtPath = pendingTempSRTPath {
                    pendingTempSRTPath = nil
                    _ = runCommand(mpv, ["sub-add", srtPath, "auto", "外挂字幕"])
                }
                shouldReloadTracks = true
                isReconfigInFlight = false
                reconcileDrawableSizeLocked()

            case MPV_EVENT_VIDEO_RECONFIG:
                isReconfigInFlight = false
                reconcileDrawableSizeLocked()

            case MPV_EVENT_LOG_MESSAGE:
                if let dataPtr = event.data {
                    let msg = dataPtr.assumingMemoryBound(to: mpv_event_log_message.self).pointee
                    let prefix = msg.prefix.map { String(cString: $0) } ?? "mpv"
                    let level = msg.level.map { String(cString: $0) } ?? ""
                    let text = (msg.text.map { String(cString: $0) } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        let line = "[\(prefix)/\(level)] \(text)"
                        recentErrorLogs.append(line)
                        if recentErrorLogs.count > 12 {
                            recentErrorLogs.removeFirst(recentErrorLogs.count - 12)
                        }
                        batch.append(.logMessage(line))
                    }
                }

            case MPV_EVENT_END_FILE:
                if let dataPtr = event.data {
                    let endFile = dataPtr.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                    if endFile.reason == MPV_END_FILE_REASON_ERROR {
                        let base = "播放出错：\(Self.errorString(endFile.error))"
                        let detail = recentErrorLogs.suffix(3).joined(separator: "\n")
                        let full = detail.isEmpty ? base : "\(base)\n\(detail)"
                        batch.append(.subtitleTextChanged(nil))
                        batch.append(.errorOccurred(full))
                    } else if endFile.reason == MPV_END_FILE_REASON_EOF || endFile.reason == MPV_END_FILE_REASON_STOP {
                        batch.append(.subtitleTextChanged(nil))
                    }
                }

            case MPV_EVENT_PROPERTY_CHANGE:
                guard let dataPtr = event.data else { continue }
                let prop = dataPtr.assumingMemoryBound(to: mpv_event_property.self).pointee
                guard let cName = prop.name else { continue }
                let name = String(cString: cName)

                switch name {
                case "pause":
                    if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data {
                        batch.append(.pauseChanged(ptr.assumingMemoryBound(to: Int32.self).pointee != 0))
                    }
                case "paused-for-cache":
                    if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data {
                        batch.append(.bufferingChanged(ptr.assumingMemoryBound(to: Int32.self).pointee != 0))
                    }
                case "time-pos":
                    if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data {
                        let val = ptr.assumingMemoryBound(to: Double.self).pointee
                        if val.isFinite {
                            batch.append(.timePosChanged(max(0, val)))
                        }
                    }
                case "duration":
                    if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data {
                        let val = ptr.assumingMemoryBound(to: Double.self).pointee
                        if val.isFinite {
                            batch.append(.durationChanged(max(0, val)))
                        }
                    }
                case "demuxer-cache-duration":
                    if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data {
                        let val = ptr.assumingMemoryBound(to: Double.self).pointee
                        if val.isFinite {
                            batch.append(.bufferDurationChanged(max(0, val)))
                        }
                    }
                case "speed":
                    if prop.format == MPV_FORMAT_DOUBLE, let ptr = prop.data {
                        let val = ptr.assumingMemoryBound(to: Double.self).pointee
                        if val.isFinite && val > 0 {
                            batch.append(.speedChanged(val))
                        }
                    }
                case "eof-reached":
                    if prop.format == MPV_FORMAT_FLAG, let ptr = prop.data {
                        batch.append(.eofChanged(ptr.assumingMemoryBound(to: Int32.self).pointee != 0))
                    }
                case "aid":
                    if prop.format == MPV_FORMAT_INT64, let ptr = prop.data {
                        batch.append(.selectedAudioChanged(Int(ptr.assumingMemoryBound(to: Int64.self).pointee)))
                    } else if prop.format == MPV_FORMAT_NONE {
                        batch.append(.selectedAudioChanged(0))
                    }
                case "sid":
                    if prop.format == MPV_FORMAT_INT64, let ptr = prop.data {
                        batch.append(.selectedSubtitleChanged(Int(ptr.assumingMemoryBound(to: Int64.self).pointee)))
                    } else if prop.format == MPV_FORMAT_NONE {
                        batch.append(.selectedSubtitleChanged(0))
                    }
                case "sub-text":
                    if prop.format == MPV_FORMAT_STRING, let ptr = prop.data {
                        let cStrPtr = ptr.assumingMemoryBound(to: UnsafePointer<CChar>?.self).pointee
                        let text = cStrPtr.map { String(cString: $0) }
                        batch.append(.subtitleTextChanged(text))
                    } else {
                        batch.append(.subtitleTextChanged(nil))
                    }
                case "track-list":
                    shouldReloadTracks = true
                default:
                    break
                }

            default:
                break
            }
        }

        if shouldReloadTracks {
            let (audio, subs, selAid, selSid) = readTracksLocked(mpv)
            batch.append(.tracksUpdated(audio: audio, subtitle: subs, selectedAudio: selAid, selectedSubtitle: selSid))
        }

        if !batch.isEmpty {
            onEvents(activeLoadGeneration, batch)
        }
    }

    private func readTracksLocked(_ mpv: OpaquePointer) -> ([MPVTrack], [MPVTrack], Int, Int) {
        var count: Int64 = 0
        guard mpv_get_property(mpv, "track-list/count", MPV_FORMAT_INT64, &count) >= 0, count > 0 else {
            return ([], [], 0, 0)
        }

        var audioTracks: [MPVTrack] = []
        var subTracks: [MPVTrack] = []
        var selectedAudio = 0
        var selectedSub = 0

        for idx in 0..<Int(count) {
            let prefix = "track-list/\(idx)"
            let type = getStringProperty(mpv, "\(prefix)/type")
            guard type == "audio" || type == "sub" else { continue }

            var trackID: Int64 = 0
            mpv_get_property(mpv, "\(prefix)/id", MPV_FORMAT_INT64, &trackID)
            let title = getStringProperty(mpv, "\(prefix)/title")
            let lang = getStringProperty(mpv, "\(prefix)/lang")
            let codec = getStringProperty(mpv, "\(prefix)/codec")
            let isDefault = getFlagProperty(mpv, "\(prefix)/default")
            let isForced = getFlagProperty(mpv, "\(prefix)/forced")
            let isExternal = getFlagProperty(mpv, "\(prefix)/external")
            let isSelected = getFlagProperty(mpv, "\(prefix)/selected")

            let track = MPVTrack(
                id: Int(trackID),
                type: type,
                title: title,
                lang: lang,
                codec: codec,
                isDefault: isDefault,
                isForced: isForced,
                isExternal: isExternal,
                isSelected: isSelected
            )

            if type == "audio" {
                audioTracks.append(track)
                if isSelected { selectedAudio = track.id }
            } else {
                subTracks.append(track)
                if isSelected { selectedSub = track.id }
            }
        }

        return (audioTracks, subTracks, selectedAudio, selectedSub)
    }

    private func getStringProperty(_ mpv: OpaquePointer, _ name: String) -> String {
        guard let cStr = mpv_get_property_string(mpv, name) else { return "" }
        defer { mpv_free(cStr) }
        return String(cString: cStr)
    }

    private func getFlagProperty(_ mpv: OpaquePointer, _ name: String) -> Bool {
        var flag: Int32 = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &flag) >= 0 else { return false }
        return flag != 0
    }

    private func getInt64Property(_ mpv: OpaquePointer, _ name: String) -> Int64? {
        var value: Int64 = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_INT64, &value) >= 0 else { return nil }
        return value
    }

    private func getDoubleProperty(_ mpv: OpaquePointer, _ name: String) -> Double? {
        var value: Double = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0, value.isFinite else { return nil }
        return value
    }

    private func applyAspectModeLocked(_ mpv: OpaquePointer, mode: MPVAspectMode) {
        var panscan: Double = (mode == .fill) ? 1.0 : 0.0
        mpv_set_property(mpv, "panscan", MPV_FORMAT_DOUBLE, &panscan)
        mpv_set_property_string(mpv, "video-aspect-override", Self.exactAspectOverride(for: mode))
    }

    private func reconcileDrawableSizeLocked() {
        guard !isDestroyed, isInitialized, !awaitingStartFile, let mpv = handle else { return }
        guard desiredDrawableWidth > 1, desiredDrawableHeight > 1 else { return }
        guard getFlagProperty(mpv, "vo-configured") else { return }
        guard let osdW = getInt64Property(mpv, "osd-dimensions/w"),
              let osdH = getInt64Property(mpv, "osd-dimensions/h"),
              osdW > 0, osdH > 0 else { return }

        if Int(osdW) == desiredDrawableWidth && Int(osdH) == desiredDrawableHeight {
            isReconfigInFlight = false
            resizeSyncRetries = 0
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if isReconfigInFlight && (now - reconfigSentUptime) < 1.5 {
            return
        }

        guard resizeSyncRetries < 2 else { return }
        resizeSyncRetries += 1
        isReconfigInFlight = true
        reconfigSentUptime = now

        let nextOverride: String
        if isAspectNudgedForResize {
            isAspectNudgedForResize = false
            nextOverride = Self.exactAspectOverride(for: currentAspectMode)
        } else {
            let baseAspect = resolvedBaseAspectLocked(mpv, mode: currentAspectMode)
            var nudged = baseAspect * 1.00001
            if let currentAspect = getDoubleProperty(mpv, "video-params/aspect"),
               abs(currentAspect - nudged) < 1e-6 {
                nudged = baseAspect * 0.99999
            }
            isAspectNudgedForResize = true
            nextOverride = String(format: "%.6f", nudged)
        }
        mpv_set_property_string(mpv, "video-aspect-override", nextOverride)
    }

    private func resolvedBaseAspectLocked(_ mpv: OpaquePointer, mode: MPVAspectMode) -> Double {
        switch mode {
        case .ratio16x9:
            return 16.0 / 9.0
        case .ratio4x3:
            return 4.0 / 3.0
        case .fit, .fill:
            if let w = getDoubleProperty(mpv, "video-dec-params/w"),
               let h = getDoubleProperty(mpv, "video-dec-params/h"),
               w > 0, h > 0 {
                let par = getDoubleProperty(mpv, "video-dec-params/par")
                let effectivePar = (par != nil && par! > 0) ? par! : 1.0
                return (w * effectivePar) / h
            }
            if let aspect = getDoubleProperty(mpv, "video-dec-params/aspect"), aspect > 0 {
                return aspect
            }
            return 16.0 / 9.0
        }
    }

    private static func exactAspectOverride(for mode: MPVAspectMode) -> String {
        switch mode {
        case .fit, .fill: return "-1"
        case .ratio16x9: return "16:9"
        case .ratio4x3: return "4:3"
        }
    }

    @discardableResult
    private func runCommand(_ mpv: OpaquePointer, _ args: [String]) -> Int32 {
        let cStrings: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
        defer {
            for ptr in cStrings where ptr != nil {
                free(ptr)
            }
        }
        var pointers: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
        pointers.append(nil)
        return pointers.withUnsafeMutableBufferPointer { buffer in
            mpv_command(mpv, buffer.baseAddress)
        }
    }

    private static func errorString(_ code: Int32) -> String {
        guard let cStr = mpv_error_string(code) else { return "code \(code)" }
        return String(cString: cStr)
    }
}

// MARK: - MPVPlayerController

@MainActor
@Observable
public final class MPVPlayerController {
    public private(set) var isPlaying: Bool = false
    public private(set) var isBuffering: Bool = false
    public private(set) var timePos: Double = 0
    public private(set) var duration: Double = 0
    public private(set) var bufferDuration: Double = 0
    public private(set) var speed: Double = 1.0
    public private(set) var rotationDegrees: Int = 0
    public private(set) var aspectMode: MPVAspectMode = .fit
    public private(set) var audioTracks: [MPVTrack] = []
    public private(set) var subtitleTracks: [MPVTrack] = []
    public private(set) var selectedAudioID: Int = 0
    public private(set) var selectedSubtitleID: Int = 0
    public private(set) var externalSubtitleCues: [SubtitleCue] = []
    public private(set) var useExternalOverlay: Bool = false
    public private(set) var activeSubtitleText: String? = nil
    public private(set) var eofReached: Bool = false
    public private(set) var recentLogs: [String] = []
    public var errorMessage: String? = nil
    @ObservationIgnored public var proxyDiagnosticProvider: (() -> String?)?
    @ObservationIgnored public var onFileTracksReady: (([MPVTrack]) -> Void)?

    public var isSubtitleActive: Bool {
        useExternalOverlay || selectedSubtitleID > 0
    }

    @ObservationIgnored private nonisolated(unsafe) var core: MPVCoreBox?
    @ObservationIgnored private weak var attachedLayer: MetalLayer?
    @ObservationIgnored private var isCoreReady = false
    @ObservationIgnored private var pendingLoad: MPVLoadRequest?
    @ObservationIgnored private nonisolated(unsafe) var tempSRTFileURL: URL?
    @ObservationIgnored private var mpvSubtitleText: String?
    @ObservationIgnored private var currentLoadGeneration: UInt64 = 0
    @ObservationIgnored private var hasLoadedCurrentFile = false
    @ObservationIgnored private var didNotifyTracksReadyForCurrentLoad = false
    @ObservationIgnored private var wasPlayingBeforeBackground = false
    @ObservationIgnored private var isShutDown = false
    @ObservationIgnored private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    public init() {
        setupCoreBox()
        registerSystemObservers()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        core?.teardown()
        if let url = tempSRTFileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func setupCoreBox() {
        let box = MPVCoreBox { [weak self] generation, events in
            Task { @MainActor [weak self] in
                self?.handleCoreEvents(generation: generation, events: events)
            }
        }
        self.core = box
    }

    private func registerSystemObservers() {
        let nc = NotificationCenter.default

        observers.append(nc.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleDidEnterBackground()
            }
        })

        observers.append(nc.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWillEnterForeground()
            }
        })

        observers.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let typeRaw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                self?.handleAudioInterruption(typeRaw: typeRaw, optionsRaw: optionsRaw)
            }
        })
    }

    // MARK: - Surface Attachment

    func attach(layer: MetalLayer) {
        guard !isShutDown else { return }
        if attachedLayer === layer && isCoreReady {
            return
        }
        attachedLayer = layer

        if core == nil {
            setupCoreBox()
        }

        core?.initialize(metalLayer: layer) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, !self.isShutDown else { return }
                switch result {
                case .success:
                    self.isCoreReady = true
                    self.errorMessage = nil
                    if let pending = self.pendingLoad {
                        self.pendingLoad = nil
                        self.performLoad(pending)
                    }
                case .failure(let err):
                    self.errorMessage = err.localizedDescription
                }
            }
        }
    }

    // MARK: - Public Playback API

    public func load(
        url: URL,
        startPosition: Double = 0,
        externalCues: [SubtitleCue] = [],
        rawSRTData: Data? = nil
    ) {
        if isShutDown {
            isShutDown = false
            isCoreReady = false
            setupCoreBox()
            if let layer = attachedLayer {
                attach(layer: layer)
            }
        }

        currentLoadGeneration &+= 1
        let request = MPVLoadRequest(
            url: url,
            startPosition: max(0, startPosition),
            externalCues: externalCues,
            rawSRTData: rawSRTData,
            generation: currentLoadGeneration
        )

        self.externalSubtitleCues = externalCues.sorted { $0.startMs < $1.startMs }
        self.useExternalOverlay = false
        self.selectedSubtitleID = 0
        self.audioTracks = []
        self.subtitleTracks = []
        self.mpvSubtitleText = nil
        self.activeSubtitleText = nil
        self.hasLoadedCurrentFile = false
        self.didNotifyTracksReadyForCurrentLoad = false
        self.eofReached = false
        self.recentLogs = []
        self.errorMessage = nil
        self.timePos = max(0, startPosition)
        self.duration = 0
        self.bufferDuration = 0
        self.isBuffering = true

        guard isCoreReady else {
            pendingLoad = request
            return
        }

        performLoad(request)
    }

    private func performLoad(_ request: MPVLoadRequest) {
        configureAudioSession(active: true)
        cleanupTempSRT()

        var tempPath: String?
        if request.externalCues.isEmpty, let rawData = request.rawSRTData, !rawData.isEmpty {
            let fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("cineinsight_sub_\(UUID().uuidString).srt")
            if (try? rawData.write(to: fileURL, options: .atomic)) != nil {
                tempSRTFileURL = fileURL
                tempPath = fileURL.path
            }
        }

        // Text subtitles render via native SwiftUI CoreText (`sub-text` / `externalSubtitleCues`)
        // to avoid iOS 18+ FreeType/hvgl PingFang tofu; bitmap tracks re-enable `sub-visibility`.
        useExternalOverlay = false
        mpvSubtitleText = nil
        activeSubtitleText = nil
        core?.setFlag("sub-visibility", value: false)

        core?.load(
            url: request.url,
            startPosition: request.startPosition,
            tempSRTPath: tempPath,
            generation: request.generation
        )
        applyRotationAndAspectToCore()
        core?.setDouble("speed", value: speed)
    }

    public func play() {
        guard !isShutDown else { return }
        configureAudioSession(active: true)
        if eofReached {
            seek(to: 0, exact: true)
            eofReached = false
        }
        core?.setFlag("pause", value: false)
        isPlaying = true
        updateIdleTimer()
    }

    public func pause() {
        core?.setFlag("pause", value: true)
        isPlaying = false
        updateIdleTimer()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func seek(to seconds: Double, exact: Bool = false) {
        guard seconds.isFinite else { return }
        let clamped = max(0, duration > 0 ? min(duration, seconds) : seconds)
        let mode = exact ? "absolute+exact" : "absolute+keyframes"
        timePos = clamped
        eofReached = false
        core?.command(["seek", String(format: "%.3f", clamped), mode])
        if useExternalOverlay {
            updateActiveSubtitle(for: clamped)
        } else {
            syncSubtitleRenderingMode()
        }
    }

    public func seekRelative(_ delta: Double) {
        guard delta.isFinite else { return }
        let target = max(0, duration > 0 ? min(duration, timePos + delta) : timePos + delta)
        timePos = target
        eofReached = false
        core?.command(["seek", String(format: "%.3f", delta), "relative"])
        if useExternalOverlay {
            updateActiveSubtitle(for: target)
        } else {
            syncSubtitleRenderingMode()
        }
    }

    public func setSpeed(_ newSpeed: Double) {
        let clamped = min(4.0, max(0.25, newSpeed))
        speed = clamped
        core?.setDouble("speed", value: clamped)
    }

    public func rotate90CW() {
        setVideoRotation(rotationDegrees + 90)
    }

    public func setVideoRotation(_ degrees: Int) {
        let normalized = ((degrees % 360) + 360) % 360
        guard rotationDegrees != normalized else { return }
        rotationDegrees = normalized
        core?.setInt64("video-rotate", value: Int64(normalized))
    }

    public func resetRotation() {
        setVideoRotation(0)
    }

    public func setAspectMode(_ mode: MPVAspectMode) {
        aspectMode = mode
        applyAspectModeToCore(mode)
    }

    func handleDrawableSizeChanged(_ pixelSize: CGSize) {
        let width = Int(pixelSize.width.rounded())
        let height = Int(pixelSize.height.rounded())
        guard width > 1, height > 1 else { return }
        core?.syncSurfaceSize(width: width, height: height)
    }

    public func selectAudioTrack(_ id: Int) {
        selectedAudioID = max(0, id)
        if id <= 0 {
            core?.setString("aid", value: "no")
        } else {
            core?.setInt64("aid", value: Int64(id))
        }
    }

    public func selectSubtitleTrack(_ id: Int) {
        let targetID = max(0, id)
        let isSameActiveMPVTrack = !useExternalOverlay && selectedSubtitleID == targetID && targetID > 0
        useExternalOverlay = false
        selectedSubtitleID = targetID
        if targetID <= 0 {
            mpvSubtitleText = nil
            activeSubtitleText = nil
            core?.setFlag("sub-visibility", value: false)
            core?.setString("sid", value: "no")
        } else {
            if !isSameActiveMPVTrack {
                mpvSubtitleText = nil
                activeSubtitleText = nil
            }
            syncSubtitleRenderingMode()
            if !isSameActiveMPVTrack {
                core?.setInt64("sid", value: Int64(targetID))
            }
        }
    }

    public func toggleExternalSubtitle(_ enabled: Bool) {
        useExternalOverlay = enabled
        mpvSubtitleText = nil
        if enabled {
            selectedSubtitleID = 0
            core?.setFlag("sub-visibility", value: false)
            core?.setString("sid", value: "no")
            updateActiveSubtitle(for: timePos)
        } else {
            activeSubtitleText = nil
            syncSubtitleRenderingMode()
        }
    }

    public func shutdown() {
        guard !isShutDown else { return }
        isShutDown = true
        currentLoadGeneration &+= 1
        isCoreReady = false
        pendingLoad = nil
        isPlaying = false
        isBuffering = false
        mpvSubtitleText = nil
        activeSubtitleText = nil
        onFileTracksReady = nil
        updateIdleTimer()

        let box = core
        core = nil
        box?.teardown()

        cleanupTempSRT()
        configureAudioSession(active: false)
    }

    // MARK: - Core State Application

    private func syncSubtitleRenderingMode() {
        if useExternalOverlay {
            core?.setFlag("sub-visibility", value: false)
            return
        }
        guard !eofReached, selectedSubtitleID > 0 else {
            core?.setFlag("sub-visibility", value: false)
            if activeSubtitleText != nil { activeSubtitleText = nil }
            return
        }
        let isBitmap = subtitleTracks.first(where: { $0.id == selectedSubtitleID })?.isBitmapSubtitle == true
        core?.setFlag("sub-visibility", value: isBitmap)
        if isBitmap {
            if activeSubtitleText != nil { activeSubtitleText = nil }
        } else {
            if activeSubtitleText != mpvSubtitleText {
                activeSubtitleText = mpvSubtitleText
            }
        }
    }

    public nonisolated static func normalizeSubtitleText(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    private func applyRotationAndAspectToCore() {
        core?.setInt64("video-rotate", value: Int64(rotationDegrees))
        applyAspectModeToCore(aspectMode)
    }

    private func applyAspectModeToCore(_ mode: MPVAspectMode) {
        core?.setAspectMode(mode)
    }

    private func handleCoreEvents(generation: UInt64, events: [MPVCoreEvent]) {
        guard !isShutDown, generation == currentLoadGeneration else { return }
        for event in events {
            switch event {
            case .pauseChanged(let paused):
                isPlaying = !paused
                updateIdleTimer()
            case .bufferingChanged(let buffering):
                isBuffering = buffering
            case .timePosChanged(let pos):
                timePos = pos
                if useExternalOverlay && !eofReached {
                    updateActiveSubtitle(for: pos)
                }
            case .durationChanged(let dur):
                duration = dur
            case .bufferDurationChanged(let buf):
                bufferDuration = buf
            case .speedChanged(let spd):
                speed = spd
            case .eofChanged(let reached):
                eofReached = reached
                if reached {
                    isPlaying = false
                    activeSubtitleText = nil
                    updateIdleTimer()
                } else if useExternalOverlay {
                    updateActiveSubtitle(for: timePos)
                } else {
                    syncSubtitleRenderingMode()
                }
            case .selectedAudioChanged(let aid):
                selectedAudioID = aid
            case .selectedSubtitleChanged(let sid):
                if !useExternalOverlay {
                    selectedSubtitleID = sid
                }
                if sid <= 0 {
                    mpvSubtitleText = nil
                }
                syncSubtitleRenderingMode()
            case .subtitleTextChanged(let rawText):
                mpvSubtitleText = Self.normalizeSubtitleText(rawText)
                if !useExternalOverlay {
                    syncSubtitleRenderingMode()
                }
            case .tracksUpdated(let audio, let subs, let selAid, let selSid):
                audioTracks = audio
                subtitleTracks = subs
                selectedAudioID = selAid
                if !useExternalOverlay {
                    selectedSubtitleID = selSid
                }
                if hasLoadedCurrentFile && !didNotifyTracksReadyForCurrentLoad {
                    didNotifyTracksReadyForCurrentLoad = true
                    onFileTracksReady?(subs)
                }
                syncSubtitleRenderingMode()
            case .fileStarted:
                hasLoadedCurrentFile = false
                didNotifyTracksReadyForCurrentLoad = false
                mpvSubtitleText = nil
                activeSubtitleText = nil
                useExternalOverlay = false
                selectedSubtitleID = 0
                audioTracks = []
                subtitleTracks = []
            case .fileLoaded:
                hasLoadedCurrentFile = true
                isBuffering = false
                errorMessage = nil
                applyRotationAndAspectToCore()
            case .logMessage(let line):
                recentLogs.append(line)
                if recentLogs.count > 20 {
                    recentLogs.removeFirst(recentLogs.count - 20)
                }
            case .errorOccurred(let message):
                isBuffering = false
                isPlaying = false
                mpvSubtitleText = nil
                activeSubtitleText = nil
                if let proxyDiag = proxyDiagnosticProvider?(), !proxyDiag.isEmpty {
                    errorMessage = "\(message)\n代理诊断：\(proxyDiag)"
                } else {
                    errorMessage = message
                }
                updateIdleTimer()
            }
        }
    }

    // MARK: - External Subtitle Overlay Lookup

    private func updateActiveSubtitle(for seconds: Double) {
        guard useExternalOverlay else { return }
        guard !eofReached, !externalSubtitleCues.isEmpty else {
            if activeSubtitleText != nil { activeSubtitleText = nil }
            return
        }

        let targetMs = Int64((seconds * 1000.0).rounded())
        var low = 0
        var high = externalSubtitleCues.count - 1
        var candidateIndex: Int?

        while low <= high {
            let mid = (low + high) / 2
            let cue = externalSubtitleCues[mid]
            if cue.startMs <= targetMs {
                candidateIndex = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        if let idx = candidateIndex {
            // Check candidate and a small backward window for overlapping cues.
            let lowerBound = max(0, idx - 3)
            var matched: [String] = []
            for i in lowerBound...idx {
                let cue = externalSubtitleCues[i]
                if cue.startMs <= targetMs && targetMs <= cue.endMs {
                    let text = cue.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        matched.append(text)
                    }
                }
            }
            let combined = matched.isEmpty ? nil : matched.joined(separator: "\n")
            if activeSubtitleText != combined {
                activeSubtitleText = combined
            }
        } else if activeSubtitleText != nil {
            activeSubtitleText = nil
        }
    }

    // MARK: - Background / Foreground & Audio Session

    private func handleDidEnterBackground() {
        guard !isShutDown else { return }
        wasPlayingBeforeBackground = isPlaying
        pause()
        // Disable video output so MoltenVK does not submit GPU work while backgrounded.
        core?.setString("vid", value: "no")
    }

    private func handleWillEnterForeground() {
        guard !isShutDown else { return }
        core?.setString("vid", value: "auto")
        if wasPlayingBeforeBackground {
            wasPlayingBeforeBackground = false
            play()
        }
    }

    private func handleAudioInterruption(typeRaw: UInt?, optionsRaw: UInt?) {
        guard let typeRaw, let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        switch type {
        case .began:
            wasPlayingBeforeBackground = isPlaying
            pause()
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw ?? 0)
            if options.contains(.shouldResume), wasPlayingBeforeBackground {
                wasPlayingBeforeBackground = false
                play()
            }
        @unknown default:
            break
        }
    }

    private func configureAudioSession(active: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            if active {
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
                try session.setActive(true)
            } else {
                try session.setActive(false, options: [.notifyOthersOnDeactivation])
            }
        } catch {
            // Non-fatal audio session activation warning; playback continues.
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isPlaying && !isShutDown
    }

    private func cleanupTempSRT() {
        if let url = tempSRTFileURL {
            try? FileManager.default.removeItem(at: url)
            tempSRTFileURL = nil
        }
    }
}

// MARK: - SwiftUI Surface Bridge

public struct MPVVideoSurfaceView: UIViewControllerRepresentable {
    public let controller: MPVPlayerController

    public init(controller: MPVPlayerController) {
        self.controller = controller
    }

    public func makeUIViewController(context: Context) -> MPVMetalViewController {
        let vc = MPVMetalViewController()
        vc.onLayerReady = { [controller] layer in
            controller.attach(layer: layer)
        }
        vc.onDrawableSizeChanged = { [controller] pixelSize in
            controller.handleDrawableSizeChanged(pixelSize)
        }
        return vc
    }

    public func updateUIViewController(_ uiViewController: MPVMetalViewController, context: Context) {
        uiViewController.onLayerReady = { [controller] layer in
            controller.attach(layer: layer)
        }
        uiViewController.onDrawableSizeChanged = { [controller] pixelSize in
            controller.handleDrawableSizeChanged(pixelSize)
        }
        uiViewController.syncDrawableSize()
    }
}

public final class MPVMetalViewController: UIViewController {
    public let metalLayer = MetalLayer()
    var onLayerReady: ((MetalLayer) -> Void)?
    var onDrawableSizeChanged: ((CGSize) -> Void)?
    private var didAttach = false
    private var lastNotifiedDrawableSize: CGSize = .zero

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        metalLayer.frame = view.bounds
        metalLayer.contentsScale = UIScreen.main.scale
        view.layer.addSublayer(metalLayer)
        syncDrawableSize()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncDrawableSize()
        attachIfNeeded()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncDrawableSize()
        attachIfNeeded()
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: any UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.syncDrawableSize()
        }, completion: { [weak self] _ in
            self?.syncDrawableSize(forceNotify: true)
        })
    }

    func syncDrawableSize(forceNotify: Bool = false) {
        let bounds = view.bounds
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let pixelWidth = (bounds.width * scale).rounded()
        let pixelHeight = (bounds.height * scale).rounded()
        let targetSize = CGSize(width: pixelWidth, height: pixelHeight)
        let needsLayerUpdate = metalLayer.frame != bounds
            || metalLayer.contentsScale != scale
            || (pixelWidth > 1 && pixelHeight > 1 && metalLayer.drawableSize != targetSize)

        if needsLayerUpdate {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.frame = bounds
            metalLayer.contentsScale = scale
            if pixelWidth > 1 && pixelHeight > 1 {
                metalLayer.drawableSize = targetSize
            }
            CATransaction.commit()
        }

        if pixelWidth > 1 && pixelHeight > 1 && (forceNotify || lastNotifiedDrawableSize != targetSize) {
            lastNotifiedDrawableSize = targetSize
            onDrawableSizeChanged?(targetSize)
        }
    }

    private func attachIfNeeded() {
        guard !didAttach else { return }
        guard view.bounds.width > 1 && view.bounds.height > 1 else { return }
        didAttach = true
        onLayerReady?(metalLayer)
    }
}
