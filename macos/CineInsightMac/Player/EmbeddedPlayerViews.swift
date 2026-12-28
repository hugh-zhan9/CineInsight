import AppKit
import AVFoundation
import AVKit
import SwiftUI

// MARK: - Native libmpv NSViewRepresentable & Controller

@MainActor
final class MPVPlayerHandle {
    weak var view: MPVNativePlayerView?
    private var pendingLoad: (target: String, start: Double)?

    func load(target: String, start: Double) {
        pendingLoad = (target, start)
        flushLoadIfReady()
    }

    func flushLoadIfReady() {
        guard let view, view.isReady, let pending = pendingLoad else { return }
        pendingLoad = nil
        do {
            try view.loadMedia(pending.target, startSeconds: pending.start)
        } catch {
            onLoadError?(error.localizedDescription)
        }
    }

    var onLoadError: ((String) -> Void)?

    func togglePause() { view?.togglePause() }
    func play() { view?.play() }
    func pause() { view?.pause() }
    func seekAbsolute(_ seconds: Double) { view?.seekAbsolute(seconds) }
    func seekRelative(_ delta: Double) { view?.seekRelative(delta) }
    func setVolume(_ vol: Double) { view?.setVolume(vol) }
    func setMuted(_ muted: Bool) { view?.setMuted(muted) }
    func setSpeed(_ speed: Double) { view?.setSpeed(speed) }
    func cycleSubtitle() { view?.cycleSubtitleTrack() }
    func cycleAudio() { view?.cycleAudioTrack() }
    func snapshot() -> MPVPlaybackSnapshot? { view?.captureSnapshot() }
    func shutdown() { view?.shutdown() }
}

struct MPVPlayerRepresentable: NSViewRepresentable {
    let libraryPath: String
    let handle: MPVPlayerHandle
    var onInitFailed: (String) -> Void

    func makeNSView(context: Context) -> MPVNativePlayerView {
        let view = MPVNativePlayerView(frame: .zero)
        do {
            try view.setup(withLibraryPath: libraryPath)
            handle.view = view
            handle.flushLoadIfReady()
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async {
                onInitFailed(message)
            }
        }
        return view
    }

    func updateNSView(_ nsView: MPVNativePlayerView, context: Context) {
        if handle.view !== nsView {
            handle.view = nsView
        }
        handle.flushLoadIfReady()
    }

    static func dismantleNSView(_ nsView: MPVNativePlayerView, coordinator: ()) {
        nsView.shutdown()
    }
}

// MARK: - AVKit Fallback Player

struct AVKitFallbackPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}

// MARK: - Immersive Cinema Player Stage (libmpv primary + AVKit fallback)

struct CinemaPlayerOverlayView: View {
    let request: PlayerLaunchRequest
    let onClose: () -> Void

    @Environment(AppState.self) private var appState

    @State private var mpvHandle = MPVPlayerHandle()
    @State private var libraryPath: String? = MPVNativePlayerView.resolveLibraryPath()
    @State private var useAVKitFallback: Bool = false
    @State private var avPlayer: AVPlayer?

    @State private var resolvedLocalPath: String?
    @State private var resolvedMediaTarget: String?
    @State private var mediaRelay: LocalMediaRelay?
    @State private var isPrepared: Bool = false

    // Live playback telemetry
    @State private var position: Double = 0
    @State private var duration: Double = 0
    @State private var isPaused: Bool = false
    @State private var isBuffering: Bool = false
    @State private var volume: Double = 100
    @State private var isMuted: Bool = false
    @State private var speed: Double = 1.0
    @State private var isScrubbing: Bool = false
    @State private var scrubDraft: Double = 0
    @State private var playbackError: String?

    // HUD & Quick Bookmark
    @State private var hudVisible: Bool = true
    @State private var lastInteractionAt: Date = Date()
    @State private var showBookmarkPopover: Bool = false
    @State private var bookmarkTitle: String = ""
    @State private var lastReportedPos: Double = -1
    @State private var lastReportedAt: Date = .distantPast
    @State private var keyMonitor: Any?

    private let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Video surface
            if let libPath = libraryPath, !useAVKitFallback {
                MPVPlayerRepresentable(libraryPath: libPath, handle: mpvHandle) { err in
                    useAVKitFallback = true
                    setupAVKitFallback()
                    appState.showToast("已切换至 AVKit 播放（\(err)）")
                }
                .ignoresSafeArea()
            } else if let avPlayer {
                AVKitFallbackPlayerView(player: avPlayer)
                    .ignoresSafeArea()
            } else {
                ProgressView("正在准备播放…")
                    .tint(CinemaTheme.amber)
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }

            // Click surface to toggle play / reveal HUD (for MPV mode)
            if !useAVKitFallback {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { toggleWindowFullscreen() }
                    .onTapGesture {
                        mpvHandle.togglePause()
                        bumpHUD()
                    }
                    .onContinuousHover { phase in
                        if case .active = phase {
                            bumpHUD()
                        }
                    }
            }

            // Buffering indicator
            if isBuffering {
                ProgressView()
                    .controlSize(.large)
                    .tint(CinemaTheme.amberBright)
                    .padding(18)
                    .background(Color.black.opacity(0.62))
                    .clipShape(Circle())
            }

            // Error notice
            if let playbackError, !playbackError.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Text(playbackError)
                        .font(.system(size: 13.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    HStack(spacing: 10) {
                        Button("用 IINA 打开") {
                            Task { await appState.openVideoInIINA(videoID: request.videoID) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CinemaTheme.amber)

                        Button("关闭") { closePlayer() }
                    }
                }
                .padding(24)
                .cinemaCard(cornerRadius: CinemaTheme.radiusLG, elevated: true)
            }

            // Top & Bottom Cinema HUD
            VStack {
                topBar
                Spacer()
                if !useAVKitFallback {
                    bottomTransportBar
                }
            }
            .opacity(hudVisible || isPaused || isScrubbing ? 1 : 0)
            .animation(.easeInOut(duration: 0.22), value: hudVisible)
        }
        .task(id: request.id) {
            duration = request.duration
            position = request.startSeconds
            await prepareAndLoadMedia()
        }
        .task(id: "\(request.id)_poll") {
            await runTelemetryAndProgressLoop()
        }
        .onAppear { installKeyMonitor() }
        .onDisappear {
            removeKeyMonitor()
            captureLatestPositionBeforeClose()
            commitFinalProgressSync()
            mpvHandle.shutdown()
            avPlayer?.pause()
            avPlayer = nil
            mediaRelay?.stop()
            mediaRelay = nil
        }
    }

    // MARK: - HUD Chrome

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                closePlayer()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                    Text("返回")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(CinemaTheme.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.black.opacity(0.56))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(request.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(useAVKitFallback ? "AVKit" : "libmpv 原生")
                        .font(CinemaTheme.caption(10.5))
                        .foregroundStyle(CinemaTheme.amberBright)
                    if resolvedLocalPath != nil {
                        Text("· 本地直读")
                            .font(CinemaTheme.caption(10.5))
                            .foregroundStyle(CinemaTheme.emerald)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                hudChipButton(icon: "bookmark", label: "书签") {
                    bookmarkTitle = "精彩片段 \(MediaFormatting.durationString(seconds: position))"
                    showBookmarkPopover = true
                }
                .popover(isPresented: $showBookmarkPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("在 \(MediaFormatting.durationString(seconds: position)) 添加书签")
                            .font(CinemaTheme.cardTitle(13))
                        TextField("书签标题", text: $bookmarkTitle)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                            .onSubmit { saveQuickBookmark() }
                        HStack {
                            Spacer()
                            Button("取消") { showBookmarkPopover = false }
                            Button("保存") { saveQuickBookmark() }
                                .buttonStyle(.borderedProminent)
                                .tint(CinemaTheme.amber)
                        }
                    }
                    .padding(14)
                    .background(CinemaTheme.surface)
                }

                hudChipButton(icon: "play.rectangle.on.rectangle", label: "IINA") {
                    Task {
                        mpvHandle.pause()
                        await reportProgressNow(force: true)
                        await appState.openVideoInIINA(videoID: request.videoID)
                    }
                }

                if resolvedLocalPath != nil {
                    hudChipButton(icon: "folder", label: "访达") {
                        Task { await appState.revealVideoInFinder(videoID: request.videoID) }
                    }
                }

                hudChipButton(icon: "arrow.up.left.and.arrow.down.right", label: "全屏") {
                    toggleWindowFullscreen()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 28)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.82), Color.black.opacity(0.32), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var bottomTransportBar: some View {
        VStack(spacing: 10) {
            // Scrub slider + timecode
            HStack(spacing: 12) {
                Text(MediaFormatting.durationString(seconds: isScrubbing ? scrubDraft : position))
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .frame(width: 62, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubDraft : position },
                        set: { newVal in
                            isScrubbing = true
                            scrubDraft = newVal
                        }
                    ),
                    in: 0...max(1, duration)
                ) { editing in
                    isScrubbing = editing
                    if !editing {
                        position = scrubDraft
                        mpvHandle.seekAbsolute(scrubDraft)
                        Task { await reportProgressNow(force: true) }
                    }
                }
                .tint(CinemaTheme.amber)

                Text(MediaFormatting.durationString(seconds: duration))
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(width: 62, alignment: .leading)
            }

            HStack(spacing: 16) {
                // Playback controls
                HStack(spacing: 10) {
                    iconControl("gobackward.10") {
                        mpvHandle.seekRelative(-10)
                        bumpHUD()
                    }
                    Button {
                        mpvHandle.togglePause()
                        bumpHUD()
                    } label: {
                        Image(systemName: isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .frame(width: 38, height: 38)
                            .background(CinemaTheme.amberGradient)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    iconControl("goforward.10") {
                        mpvHandle.seekRelative(10)
                        bumpHUD()
                    }
                }

                // Volume
                HStack(spacing: 6) {
                    Button {
                        isMuted.toggle()
                        mpvHandle.setMuted(isMuted)
                    } label: {
                        Image(systemName: isMuted || volume <= 0.1 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .buttonStyle(.plain)

                    Slider(
                        value: Binding(
                            get: { isMuted ? 0 : volume },
                            set: { val in
                                volume = val
                                isMuted = val <= 0.1
                                mpvHandle.setMuted(isMuted)
                                mpvHandle.setVolume(val)
                            }
                        ),
                        in: 0...100
                    )
                    .frame(width: 90)
                    .tint(CinemaTheme.amberBright)
                }

                Spacer()

                // Track & Speed controls
                HStack(spacing: 8) {
                    hudChipButton(icon: "captions.bubble", label: "字幕") {
                        mpvHandle.cycleSubtitle()
                        appState.showToast("已切换字幕轨")
                    }
                    hudChipButton(icon: "waveform", label: "音轨") {
                        mpvHandle.cycleAudio()
                        appState.showToast("已切换音轨")
                    }
                    Menu {
                        ForEach(speeds, id: \.self) { s in
                            Button(String(format: "%.2gx", s)) {
                                speed = s
                                mpvHandle.setSpeed(s)
                            }
                        }
                    } label: {
                        Text(String(format: "%.2gx", speed))
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.52))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .background(
            LinearGradient(
                colors: [.clear, Color.black.opacity(0.65), Color.black.opacity(0.9)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func iconControl(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
    }

    private func hudChipButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(CinemaTheme.inkPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.54))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loading & Telemetry

    private func prepareAndLoadMedia() async {
        mediaRelay?.stop()
        mediaRelay = nil

        // 1. On localhost, try zero-copy local file path via /local-info
        if appState.activeProfile.isLocal,
           let local = try? await appState.api.fetchVideoLocalInfo(id: request.videoID),
           local.exists,
           !local.path.isEmpty,
           FileManager.default.fileExists(atPath: local.path) {
            resolvedLocalPath = local.path
            resolvedMediaTarget = local.path
        } else if let streamURL = appState.api.endpointURL(path: "/api/ios/v1/media/video/\(request.videoID)") {
            resolvedLocalPath = nil
            // Relay remote or auth-protected streams through loopback using APIClient's pinned URLSession,
            // preserving strict SHA-256 certificate pinning and never exposing pairing tokens to libmpv/AVKit.
            let headers = appState.api.authHeaders()
            if appState.activeProfile.useTLS || !headers.isEmpty {
                let relay = LocalMediaRelay(
                    upstreamURL: streamURL,
                    headers: headers,
                    session: appState.api.sessionForStreaming()
                )
                do {
                    let localRelayURL = try await relay.start()
                    mediaRelay = relay
                    resolvedMediaTarget = localRelayURL.absoluteString
                } catch {
                    playbackError = "启动加密媒体中继失败：\(error.localizedDescription)"
                    return
                }
            } else {
                resolvedMediaTarget = streamURL.absoluteString
            }
        }

        guard let target = resolvedMediaTarget else {
            playbackError = "无法解析视频播放地址"
            return
        }
        isPrepared = true

        if libraryPath == nil {
            useAVKitFallback = true
            setupAVKitFallback()
            return
        }

        mpvHandle.onLoadError = { message in
            playbackError = message
        }
        mpvHandle.load(target: target, start: request.startSeconds)
    }

    private func setupAVKitFallback() {
        guard let target = resolvedMediaTarget else { return }
        let url: URL
        if let local = resolvedLocalPath {
            url = URL(fileURLWithPath: local)
        } else if let remote = URL(string: target) {
            url = remote
        } else {
            return
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url))
        let player = AVPlayer(playerItem: item)
        if request.startSeconds > 1 {
            player.seek(to: CMTime(seconds: request.startSeconds, preferredTimescale: 600))
        }
        player.play()
        avPlayer = player
    }

    private func runTelemetryAndProgressLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { break }

            if !useAVKitFallback, let snap = mpvHandle.snapshot() {
                if !isScrubbing { position = snap.position }
                if snap.duration > 0 { duration = snap.duration }
                let justPaused = !isPaused && snap.paused
                isPaused = snap.paused
                isBuffering = snap.buffering
                volume = snap.volume
                isMuted = snap.muted
                speed = snap.speed
                if !snap.errorMessage.isEmpty {
                    playbackError = snap.errorMessage
                }
                if snap.eofReached || justPaused {
                    await reportProgressNow(force: true, completed: snap.eofReached)
                } else if Date().timeIntervalSince(lastReportedAt) >= 10 {
                    await reportProgressNow(force: false)
                }
            } else if let avPlayer {
                let pos = avPlayer.currentTime().seconds
                if pos.isFinite && pos >= 0 { position = pos }
                if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    duration = dur
                }
                isPaused = avPlayer.timeControlStatus == .paused
                if Date().timeIntervalSince(lastReportedAt) >= 10 {
                    await reportProgressNow(force: false)
                }
            }

            if hudVisible && !isPaused && !isScrubbing && !showBookmarkPopover && Date().timeIntervalSince(lastInteractionAt) > 3.2 {
                hudVisible = false
            }
        }
    }

    private func reportProgressNow(force: Bool, completed: Bool = false) async {
        guard isPrepared else { return }
        let pos = max(0, position)
        let dur = max(duration, request.duration)
        guard dur > 0 else { return }
        if !force && abs(pos - lastReportedPos) < 2.0 { return }

        let isCompleted = completed || (dur > 10 && pos / dur >= 0.94)
        lastReportedPos = pos
        lastReportedAt = Date()
        try? await appState.api.reportWatchProgress(
            videoID: request.videoID,
            position: pos,
            duration: dur,
            completed: isCompleted
        )
    }

    private func captureLatestPositionBeforeClose() {
        if !useAVKitFallback, let snap = mpvHandle.snapshot() {
            if snap.position > 0 { position = snap.position }
            if snap.duration > 0 { duration = snap.duration }
        } else if let avPlayer {
            let pos = avPlayer.currentTime().seconds
            if pos.isFinite && pos > 0 { position = pos }
            if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                duration = dur
            }
        }
    }

    private func commitFinalProgressSync() {
        let pos = max(0, position)
        let dur = max(duration, request.duration)
        guard isPrepared, dur > 0, pos >= 1.0 else { return }
        let videoID = request.videoID
        let completed = dur > 10 && pos / dur >= 0.94
        let api = appState.api
        Task {
            try? await api.reportWatchProgress(videoID: videoID, position: pos, duration: dur, completed: completed)
            appState.libraryRefreshToken += 1
        }
    }

    private func saveQuickBookmark() {
        let title = bookmarkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let ms = Int64(max(0, position) * 1000)
        showBookmarkPopover = false
        Task {
            do {
                _ = try await appState.api.saveBookmark(
                    videoID: request.videoID,
                    title: title,
                    note: "",
                    startMs: ms,
                    sourceVersion: request.sourceVersion
                )
                appState.showToast("已保存书签：\(title)")
                appState.libraryRefreshToken += 1
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func closePlayer() {
        captureLatestPositionBeforeClose()
        mpvHandle.pause()
        avPlayer?.pause()
        onClose()
    }

    private func toggleWindowFullscreen() {
        NSApp.keyWindow?.toggleFullScreen(nil)
    }

    private func bumpHUD() {
        lastInteractionAt = Date()
        if !hudVisible { hudVisible = true }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Do not hijack typing inside popovers / text fields
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return event
            }
            switch event.keyCode {
            case 53: // Esc
                closePlayer()
                return nil
            case 49: // Space
                if !useAVKitFallback {
                    mpvHandle.togglePause()
                    bumpHUD()
                    return nil
                }
            case 123: // Left arrow
                if !useAVKitFallback {
                    mpvHandle.seekRelative(-10)
                    bumpHUD()
                    return nil
                }
            case 124: // Right arrow
                if !useAVKitFallback {
                    mpvHandle.seekRelative(10)
                    bumpHUD()
                    return nil
                }
            case 3: // F
                if event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                    toggleWindowFullscreen()
                    return nil
                }
            case 46: // M
                if !useAVKitFallback && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                    isMuted.toggle()
                    mpvHandle.setMuted(isMuted)
                    bumpHUD()
                    return nil
                }
            default:
                break
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}
