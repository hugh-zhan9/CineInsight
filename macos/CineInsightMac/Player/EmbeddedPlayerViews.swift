import AppKit
import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Swift Track Descriptor & Native libmpv Controller

struct PlayerTrackOption: Identifiable, Equatable {
    let id: Int
    let type: String // "sub" | "audio"
    let title: String
    let lang: String
    let codec: String
    let selected: Bool
    let external: Bool

    var displayLabel: String {
        var parts: [String] = []
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLang = lang.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCodec = codec.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        if !trimmedTitle.isEmpty {
            parts.append(trimmedTitle)
        } else if !trimmedLang.isEmpty {
            parts.append(Self.friendlyLang(trimmedLang))
        } else {
            parts.append(type == "sub" ? "字幕 \(id)" : "音轨 \(id)")
        }

        if !trimmedTitle.isEmpty && !trimmedLang.isEmpty && !trimmedTitle.localizedCaseInsensitiveContains(trimmedLang) {
            parts.append(Self.friendlyLang(trimmedLang))
        }
        if !trimmedCodec.isEmpty {
            parts.append(trimmedCodec)
        }
        if external {
            parts.append("外挂")
        }
        return parts.joined(separator: " · ")
    }

    private static func friendlyLang(_ raw: String) -> String {
        switch raw.lowercased() {
        case "zh", "chi", "zho", "chs", "zh-cn", "zh-hans": return "中文"
        case "cht", "zh-tw", "zh-hk", "zh-hant": return "繁体中文"
        case "en", "eng": return "English"
        case "ja", "jpn": return "日本語"
        case "ko", "kor": return "한국어"
        default: return raw
        }
    }
}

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
    func selectSubtitle(_ trackID: Int) { view?.selectSubtitleTrack(trackID) }
    func selectAudio(_ trackID: Int) { view?.selectAudioTrack(trackID) }
    func loadExternalSubtitle(_ path: String) { view?.loadExternalSubtitle(path) }

    func tracks() -> [PlayerTrackOption] {
        guard let rawList = view?.mediaTracks() else { return [] }
        return rawList.map { item in
            PlayerTrackOption(
                id: item.trackID,
                type: item.type,
                title: item.title,
                lang: item.lang,
                codec: item.codec,
                selected: item.selected,
                external: item.external
            )
        }
    }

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
    @State private var tempRemoteSRTURL: URL?
    @State private var isPrepared: Bool = false

    // Live playback telemetry
    @State private var position: Double = 0
    @State private var duration: Double = 0
    @State private var isPaused: Bool = false
    @State private var isBuffering: Bool = false
    @State private var volume: Double = 100
    @State private var isMuted: Bool = false
    @State private var speed: Double = 1.0
    @State private var activeSubtitleID: Int = 0
    @State private var activeAudioID: Int = 0
    @State private var subtitleTracks: [PlayerTrackOption] = []
    @State private var audioTracks: [PlayerTrackOption] = []
    @State private var isScrubbing: Bool = false
    @State private var scrubDraft: Double = 0
    @State private var playbackError: String?
    @State private var isEOF: Bool = false
    @State private var suppressEOFUntil: Date = .distantPast

    // Post-playback random recommendations (STARVEIL end screen)
    @State private var endingItems: [TonightItem] = []
    @State private var isLoadingEnding: Bool = false
    @State private var endingError: String?
    @State private var seenEndingIDs: Set<Int> = []
    @State private var endingLoadGeneration: Int = 0

    // HUD, Bookmarks, Track Popovers & 1-Click Quick Subtitle Generation
    @State private var hudVisible: Bool = true
    @State private var lastInteractionAt: Date = Date()
    @State private var showBookmarkPopover: Bool = false
    @State private var showSubtitlePopover: Bool = false
    @State private var showAudioPopover: Bool = false
    @State private var bookmarkTitle: String = ""

    @State private var subGenLang: String = "auto"
    @State private var subGenQueueStatus: String = ""
    @State private var subGenSupported: Bool = true
    @State private var subGenLastError: String = ""
    @State private var didHotLoadGeneratedSRT: Bool = false

    @State private var lastReportedPos: Double = -1
    @State private var lastReportedAt: Date = .distantPast
    @State private var keyMonitor: Any?

    private let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private let asrLangs: [(code: String, label: String)] = [
        ("auto", "自动"),
        ("zh", "中文"),
        ("en", "英语"),
        ("ja", "日语"),
        ("ko", "韩语"),
    ]

    private var isPopoverOpen: Bool {
        showBookmarkPopover || showSubtitlePopover || showAudioPopover
    }

    private var isGeneratingSubtitle: Bool {
        subGenQueueStatus == "running" || subGenQueueStatus == "queued"
    }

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
                ProgressView()
                    .tint(CinemaTheme.coral)
            }

            // Click surface to toggle play / reveal HUD (for MPV mode)
            if !useAVKitFallback {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { toggleWindowFullscreen() }
                    .onTapGesture {
                        if !isEOF {
                            togglePlayOrReplay()
                        } else {
                            bumpHUD()
                        }
                    }
                    .onContinuousHover { phase in
                        if case .active = phase {
                            bumpHUD()
                        }
                    }
            }

            // Buffering indicator
            if isBuffering && !isEOF {
                ProgressView()
                    .controlSize(.large)
                    .tint(CinemaTheme.coralBright)
                    .padding(18)
                    .background(Color.black.opacity(0.62))
                    .clipShape(Circle())
            }

            // Post-playback random recommendations overlay
            if isEOF && (playbackError == nil || playbackError?.isEmpty == true) {
                endingRecommendationsOverlay
                    .padding(.top, 66)
                    .padding(.bottom, useAVKitFallback ? 66 : 108)
                    .padding(.horizontal, 28)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }

            // Error notice
            if let playbackError, !playbackError.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 28))
                        .foregroundStyle(CinemaTheme.coralBright)
                    Text(playbackError)
                        .font(.system(size: 13.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    HStack(spacing: 10) {
                        Button("用 IINA 打开") {
                            Task { await appState.openVideoInIINA(videoID: request.videoID) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CinemaTheme.coral)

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
            .opacity(hudVisible || isPaused || isEOF || isScrubbing || isPopoverOpen ? 1 : 0)
            .animation(.easeInOut(duration: 0.22), value: hudVisible)
            .animation(.easeOut(duration: 0.2), value: isEOF)
        }
        .task(id: request.id) {
            resetStateForCurrentRequest()
            await prepareAndLoadMedia()
            await syncSubtitleGenStatus(hotLoadIfReady: true)
        }
        .task(id: "\(request.id)_poll") {
            await runTelemetryAndProgressLoop()
        }
        .task(id: "\(request.id)_subgen_\(isGeneratingSubtitle)") {
            guard isGeneratingSubtitle else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(2500))
                guard !Task.isCancelled else { break }
                await syncSubtitleGenStatus(hotLoadIfReady: true)
                if !isGeneratingSubtitle { break }
            }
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
            if let tmp = tempRemoteSRTURL {
                try? FileManager.default.removeItem(at: tmp)
                tempRemoteSRTURL = nil
            }
        }
    }

    // MARK: - HUD Chrome (with exact macOS Red/Yellow/Green Traffic Light Clearance!)

    private var topBar: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [Color.black.opacity(0.82), Color.black.opacity(0.36), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 82)
            .allowsHitTesting(false)

            ZStack {
                WindowDragStrip()

                HStack(spacing: 12) {
                    // Exact clearance so macOS ● ● ● traffic lights NEVER overlap < 返回
                    Color.clear
                        .frame(width: appState.isWindowFullScreen ? 8 : 76, height: 1)
                        .allowsHitTesting(false)

                    Button {
                        closePlayer()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .bold))
                            Text("返回")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6.5)
                        .background(Color.black.opacity(0.56))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Text(MediaFormatting.cleanTitle(request.title))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                        .shadow(color: Color.black.opacity(0.45), radius: 4, y: 1)

                    Spacer(minLength: 16)

                    HStack(spacing: 8) {
                        hudChipButton(icon: "bookmark", label: "书签") {
                            bookmarkTitle = "片段 \(MediaFormatting.durationString(seconds: position))"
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
                                        .tint(CinemaTheme.coral)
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
                    .padding(.trailing, 20)
                }
            }
            .frame(height: 54)
        }
    }

    private var bottomTransportBar: some View {
        VStack(spacing: 10) {
            // Scrub slider + timecode
            HStack(spacing: 12) {
                Text(MediaFormatting.durationString(seconds: isScrubbing ? scrubDraft : position))
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(Color.white)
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
                        if duration > 0 && scrubDraft < max(0, duration - 0.3) {
                            isEOF = false
                            suppressEOFUntil = Date().addingTimeInterval(0.6)
                        }
                        mpvHandle.seekAbsolute(scrubDraft)
                        Task { await reportProgressNow(force: true) }
                    }
                }
                .tint(CinemaTheme.coral)

                Text(MediaFormatting.durationString(seconds: duration))
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(Color.white.opacity(0.76))
                    .frame(width: 62, alignment: .leading)
            }

            HStack(spacing: 16) {
                // Playback controls
                HStack(spacing: 10) {
                    iconControl("gobackward.10") {
                        if isEOF {
                            isEOF = false
                            suppressEOFUntil = Date().addingTimeInterval(0.6)
                        }
                        mpvHandle.seekRelative(-10)
                        bumpHUD()
                    }
                    Button {
                        togglePlayOrReplay()
                    } label: {
                        Image(systemName: isEOF ? "arrow.counterclockwise" : (isPaused ? "play.fill" : "pause.fill"))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.black)
                            .frame(width: 38, height: 38)
                            .background(Color.white)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(isEOF ? "重播" : (isPaused ? "播放" : "暂停"))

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
                            .foregroundStyle(Color.white)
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
                    .tint(Color.white)
                }

                Spacer()

                // Interactive Multi-Track Popovers & Speed Selector
                HStack(spacing: 8) {
                    // 1. Subtitle Popover (Track Selection + Local Load + 1-Click Quick Generation)
                    hudChipButton(
                        icon: isGeneratingSubtitle ? "sparkles" : "captions.bubble",
                        label: subtitleButtonLabel,
                        highlighted: activeSubtitleID > 0 || isGeneratingSubtitle
                    ) {
                        refreshTracksNow()
                        Task { await syncSubtitleGenStatus(hotLoadIfReady: false) }
                        showSubtitlePopover.toggle()
                    }
                    .popover(isPresented: $showSubtitlePopover, arrowEdge: .top) {
                        subtitleTrackPopoverContent
                    }

                    // 2. Audio Track Popover
                    hudChipButton(
                        icon: "waveform",
                        label: audioTracks.count > 1 ? "音轨 \(audioTracks.count)" : "音轨"
                    ) {
                        refreshTracksNow()
                        showAudioPopover.toggle()
                    }
                    .popover(isPresented: $showAudioPopover, arrowEdge: .top) {
                        audioTrackPopoverContent
                    }

                    // 3. Speed Menu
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
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.54))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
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

    // MARK: - Subtitle & Audio Track Popovers

    private var subtitleButtonLabel: String {
        if isGeneratingSubtitle { return "字幕生成中…" }
        if subtitleTracks.count > 1 { return "字幕 \(subtitleTracks.count)" }
        return "字幕"
    }

    private var subtitleTrackPopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("字幕")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                Button {
                    promptLoadExternalSubtitleFile()
                } label: {
                    Label("加载文件…", systemImage: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CinemaTheme.coralBright)
                }
                .buttonStyle(.plain)
            }

            if subtitleTracks.isEmpty {
                Text("当前暂无字幕轨")
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkMuted)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 4) {
                    trackOptionRow(
                        title: "关闭字幕",
                        isSelected: activeSubtitleID <= 0
                    ) {
                        mpvHandle.selectSubtitle(0)
                        activeSubtitleID = 0
                        refreshTracksNow()
                    }

                    ForEach(subtitleTracks) { track in
                        trackOptionRow(
                            title: track.displayLabel,
                            isSelected: track.selected || activeSubtitleID == track.id
                        ) {
                            mpvHandle.selectSubtitle(track.id)
                            activeSubtitleID = track.id
                            refreshTracksNow()
                        }
                    }
                }
            }

            if subGenSupported {
                Divider().overlay(CinemaTheme.hairline)

                if isGeneratingSubtitle {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(subGenQueueStatus == "queued" ? "排队等待识别…" : "正在识别语音生成字幕…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer()
                        Button("取消") {
                            Task { await cancelQuickSubtitleGeneration() }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(CinemaTheme.crimson)
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 4) {
                            ForEach(asrLangs, id: \.code) { item in
                                let active = subGenLang == item.code
                                Button {
                                    subGenLang = item.code
                                } label: {
                                    Text(item.label)
                                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? Color.white : CinemaTheme.inkSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(active ? CinemaTheme.coral : CinemaTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Button {
                            Task { await startQuickSubtitleGeneration() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(subtitleTracks.isEmpty ? "快速生成字幕" : "重新生成字幕")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(CinemaTheme.coral)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        if !subGenLastError.isEmpty {
                            Text(subGenLastError)
                                .font(.system(size: 11))
                                .foregroundStyle(CinemaTheme.crimson)
                                .lineLimit(2)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 268)
        .background(CinemaTheme.surface)
    }

    private var audioTrackPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("音轨")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(CinemaTheme.inkPrimary)

            if audioTracks.isEmpty {
                Text("未检测到音轨")
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkMuted)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 4) {
                    ForEach(audioTracks) { track in
                        trackOptionRow(
                            title: track.displayLabel,
                            isSelected: track.selected || activeAudioID == track.id
                        ) {
                            mpvHandle.selectAudio(track.id)
                            activeAudioID = track.id
                            refreshTracksNow()
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 244)
        .background(CinemaTheme.surface)
    }

    private func trackOptionRow(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isSelected ? CinemaTheme.coralBright : Color.clear)
                    .frame(width: 14)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? CinemaTheme.inkPrimary : CinemaTheme.inkSecondary)
                    .lineLimit(1)

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? CinemaTheme.coral.opacity(0.14) : CinemaTheme.surfaceElevated.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func iconControl(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
    }

    private func hudChipButton(
        icon: String,
        label: String,
        highlighted: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(highlighted ? CinemaTheme.coralBright : Color.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.56))
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(
                    highlighted ? CinemaTheme.coralBright.opacity(0.55) : Color.white.opacity(0.16),
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Post-Playback Random Recommendations (STARVEIL End Screen)

    private var endingRecommendationsOverlay: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 9) {
                    Image(systemName: "sparkles.tv")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(CinemaTheme.coralBright)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("接下来想看什么？")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Color.white)
                        Text("本片已播完 · 为你从片库随机挑选")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.58))
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 10) {
                    Button {
                        Task { await loadEndingRecommendations(resetSeen: false) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .semibold))
                            Text("换一批")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.white.opacity(isLoadingEnding ? 0.5 : 0.92))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.10))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoadingEnding)

                    Button {
                        replayCurrentVideo()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 12.5, weight: .bold))
                            Text("重播")
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.white)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if isLoadingEnding && endingItems.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(CinemaTheme.coralBright)
                    Text("正在挑选推荐影片…")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.72))
                }
                .frame(maxWidth: .infinity, minHeight: 152)
            } else if let endingError, endingItems.isEmpty {
                HStack(spacing: 12) {
                    Text(endingError)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.72))
                    Button("重试推荐") {
                        Task { await loadEndingRecommendations(resetSeen: false) }
                    }
                    .buttonStyle(.bordered)
                    .tint(CinemaTheme.coralBright)
                }
                .frame(maxWidth: .infinity, minHeight: 132)
            } else if endingItems.isEmpty {
                Text("片库中暂无其他可推荐的影片")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(endingItems) { item in
                        PostPlayRecommendationCard(item: item) {
                            selectRecommendedVideo(item.video)
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: 780)
        .background(
            ZStack {
                Color(red: 0.055, green: 0.063, blue: 0.086).opacity(0.86)
                Rectangle().fill(.ultraThinMaterial).opacity(0.35)
            }
        )
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusXL, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusXL, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.58), radius: 28, y: 12)
    }

    private func resetStateForCurrentRequest() {
        isPrepared = false
        duration = request.duration
        position = request.startSeconds
        isPaused = false
        isBuffering = false
        playbackError = nil
        isEOF = false
        suppressEOFUntil = Date().addingTimeInterval(0.5)
        endingLoadGeneration += 1
        endingItems = []
        endingError = nil
        isLoadingEnding = false
        seenEndingIDs = [request.videoID]
        subtitleTracks = []
        audioTracks = []
        activeSubtitleID = 0
        activeAudioID = 0
        didHotLoadGeneratedSRT = false
        subGenQueueStatus = ""
        subGenLastError = ""
        lastReportedPos = -1
        lastReportedAt = .distantPast
        if let tmp = tempRemoteSRTURL {
            try? FileManager.default.removeItem(at: tmp)
            tempRemoteSRTURL = nil
        }
    }

    private func togglePlayOrReplay() {
        if isEOF {
            replayCurrentVideo()
            return
        }
        if useAVKitFallback {
            if let avPlayer {
                if avPlayer.timeControlStatus == .paused {
                    avPlayer.play()
                    isPaused = false
                } else {
                    avPlayer.pause()
                    isPaused = true
                }
            }
        } else {
            mpvHandle.togglePause()
        }
        bumpHUD()
    }

    private func replayCurrentVideo() {
        isEOF = false
        isPaused = false
        position = 0
        suppressEOFUntil = Date().addingTimeInterval(0.8)
        if useAVKitFallback {
            avPlayer?.seek(to: .zero)
            avPlayer?.play()
        } else {
            mpvHandle.play()
        }
        bumpHUD()
    }

    private func selectRecommendedVideo(_ card: VideoCard) {
        appState.libraryRefreshToken += 1
        if appState.activeDetailVideoID != nil {
            appState.activeDetailVideoID = card.id
        }
        appState.playVideo(
            id: card.id,
            title: card.effectiveTitle,
            startSeconds: card.isResumable ? card.watchPosition : 0,
            duration: card.duration,
            forceEmbedded: true
        )
    }

    private func loadEndingRecommendations(resetSeen: Bool) async {
        let currentID = request.videoID
        endingLoadGeneration += 1
        let gen = endingLoadGeneration
        if resetSeen {
            seenEndingIDs = [currentID]
        } else {
            seenEndingIDs.insert(currentID)
        }

        isLoadingEnding = true
        endingError = nil
        defer {
            if gen == endingLoadGeneration {
                isLoadingEnding = false
            }
        }

        do {
            var fetched = try await appState.api.refreshTonight(
                excludeIDs: Array(seenEndingIDs),
                limit: 3
            )
            guard !Task.isCancelled, gen == endingLoadGeneration else { return }

            // If we exhausted unseen items on "换一批", wrap around while still excluding current video.
            if fetched.isEmpty && seenEndingIDs.count > 1 {
                seenEndingIDs = [currentID]
                fetched = try await appState.api.refreshTonight(
                    excludeIDs: [currentID],
                    limit: 3
                )
                guard !Task.isCancelled, gen == endingLoadGeneration else { return }
            }

            var deduped: [TonightItem] = []
            var batchIDs: Set<Int> = [currentID]
            for item in fetched where item.video.id > 0 && !batchIDs.contains(item.video.id) {
                batchIDs.insert(item.video.id)
                seenEndingIDs.insert(item.video.id)
                deduped.append(item)
                if deduped.count == 3 { break }
            }
            endingItems = deduped
        } catch {
            guard !Task.isCancelled, gen == endingLoadGeneration else { return }
            endingError = "推荐暂时未能加载：\(error.localizedDescription)"
        }
    }

    // MARK: - Loading, Subtitle Hot-Loading & Telemetry

    private func prepareAndLoadMedia() async {
        mediaRelay?.stop()
        mediaRelay = nil

        if appState.activeProfile.isLocal,
           let local = try? await appState.api.fetchVideoLocalInfo(id: request.videoID),
           local.exists,
           !local.path.isEmpty,
           FileManager.default.fileExists(atPath: local.path) {
            resolvedLocalPath = local.path
            resolvedMediaTarget = local.path
        } else if let streamURL = appState.api.endpointURL(path: "/api/ios/v1/media/video/\(request.videoID)") {
            resolvedLocalPath = nil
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

        // If streaming remotely and server has an external .srt, pull and attach it automatically
        if resolvedLocalPath == nil {
            await tryAttachRemoteSRT()
        }
    }

    private func tryAttachRemoteSRT() async {
        guard let data = try? await appState.api.downloadRawSRT(videoID: request.videoID), !data.isEmpty else {
            return
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cineinsight_sub_\(request.videoID).srt")
        if (try? data.write(to: tmp, options: .atomic)) != nil {
            tempRemoteSRTURL = tmp
            mpvHandle.loadExternalSubtitle(tmp.path)
            refreshTracksNow()
        }
    }

    private func syncSubtitleGenStatus(hotLoadIfReady: Bool) async {
        guard let st = try? await appState.api.fetchSubtitleGenerationStatus(videoID: request.videoID) else {
            return
        }
        let wasRunning = isGeneratingSubtitle
        subGenQueueStatus = st.queueStatus
        subGenSupported = st.supported
        if st.lastJobStatus == "failed" || st.lastJobStatus == "needs_confirmation" {
            subGenLastError = st.lastJobMsg
        } else {
            subGenLastError = ""
        }

        if hotLoadIfReady && st.hasSubtitle && (wasRunning || !didHotLoadGeneratedSRT) {
            didHotLoadGeneratedSRT = true
            if !st.srtPath.isEmpty && FileManager.default.fileExists(atPath: st.srtPath) {
                mpvHandle.loadExternalSubtitle(st.srtPath)
                refreshTracksNow()
                if wasRunning {
                    appState.showToast("字幕已生成并自动挂载")
                }
            } else if resolvedLocalPath == nil {
                await tryAttachRemoteSRT()
                if wasRunning {
                    appState.showToast("字幕已生成并自动挂载")
                }
            }
        }
    }

    private func startQuickSubtitleGeneration() async {
        didHotLoadGeneratedSRT = false
        subGenLastError = ""
        do {
            try await appState.api.triggerSubtitleGeneration(
                videoID: request.videoID,
                action: "start",
                sourceLang: subGenLang
            )
            subGenQueueStatus = "queued"
            await syncSubtitleGenStatus(hotLoadIfReady: false)
        } catch {
            subGenLastError = error.localizedDescription
        }
    }

    private func cancelQuickSubtitleGeneration() async {
        try? await appState.api.triggerSubtitleGeneration(videoID: request.videoID, action: "cancel")
        subGenQueueStatus = ""
        await syncSubtitleGenStatus(hotLoadIfReady: false)
    }

    private func promptLoadExternalSubtitleFile() {
        showSubtitlePopover = false
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "加载字幕"
        var types: [UTType] = []
        for ext in ["srt", "ass", "ssa", "vtt", "sub"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        if !types.isEmpty { panel.allowedContentTypes = types }
        if panel.runModal() == .OK, let url = panel.url {
            mpvHandle.loadExternalSubtitle(url.path)
            refreshTracksNow()
            appState.showToast("已加载字幕：\(url.lastPathComponent)")
        }
    }

    private func refreshTracksNow() {
        let all = mpvHandle.tracks()
        subtitleTracks = all.filter { $0.type == "sub" }
        audioTracks = all.filter { $0.type == "audio" }
        if let snap = mpvHandle.snapshot() {
            activeSubtitleID = snap.subtitleTrackID
            activeAudioID = snap.audioTrackID
        }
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
        var tick = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { break }
            tick += 1

            if !useAVKitFallback, let snap = mpvHandle.snapshot() {
                if !isScrubbing { position = snap.position }
                if snap.duration > 0 { duration = snap.duration }
                let justPaused = !isPaused && snap.paused
                let wasEOF = isEOF
                let effectiveEOF = snap.eofReached && Date() >= suppressEOFUntil
                let justReachedEOF = !wasEOF && effectiveEOF

                isPaused = snap.paused
                isEOF = effectiveEOF
                isBuffering = snap.buffering
                volume = snap.volume
                isMuted = snap.muted
                speed = snap.speed
                activeSubtitleID = snap.subtitleTrackID
                activeAudioID = snap.audioTrackID
                if !snap.errorMessage.isEmpty {
                    playbackError = snap.errorMessage
                }
                if tick == 3 || tick % 8 == 0 {
                    let all = mpvHandle.tracks()
                    subtitleTracks = all.filter { $0.type == "sub" }
                    audioTracks = all.filter { $0.type == "audio" }
                }
                if justReachedEOF {
                    hudVisible = true
                    Task { await loadEndingRecommendations(resetSeen: true) }
                    await reportProgressNow(force: true, completed: true)
                    appState.libraryRefreshToken += 1
                } else if justPaused && !effectiveEOF {
                    await reportProgressNow(force: true, completed: false)
                } else if !effectiveEOF && Date().timeIntervalSince(lastReportedAt) >= 10 {
                    await reportProgressNow(force: false)
                }
            } else if let avPlayer {
                let pos = avPlayer.currentTime().seconds
                if pos.isFinite && pos >= 0 { position = pos }
                if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    duration = dur
                }
                let nowPaused = avPlayer.timeControlStatus == .paused
                let reachedEnd = duration > 0.5 && nowPaused && pos >= duration - 0.25 && Date() >= suppressEOFUntil
                let justReachedEOF = !isEOF && reachedEnd
                isPaused = nowPaused
                isEOF = reachedEnd
                if justReachedEOF {
                    hudVisible = true
                    Task { await loadEndingRecommendations(resetSeen: true) }
                    await reportProgressNow(force: true, completed: true)
                    appState.libraryRefreshToken += 1
                } else if !reachedEnd && Date().timeIntervalSince(lastReportedAt) >= 10 {
                    await reportProgressNow(force: false)
                }
            }

            if hudVisible && !isPaused && !isEOF && !isScrubbing && !isPopoverOpen && Date().timeIntervalSince(lastInteractionAt) > 3.2 {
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
            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                return event
            }
            switch event.keyCode {
            case 53: // Esc
                if isPopoverOpen {
                    showBookmarkPopover = false
                    showSubtitlePopover = false
                    showAudioPopover = false
                    return nil
                }
                closePlayer()
                return nil
            case 49: // Space
                if !useAVKitFallback || isEOF {
                    togglePlayOrReplay()
                    return nil
                }
            case 123: // Left arrow
                if !useAVKitFallback {
                    if isEOF {
                        isEOF = false
                        suppressEOFUntil = Date().addingTimeInterval(0.6)
                    }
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

// MARK: - Post-Playback Recommendation Card

private struct PostPlayRecommendationCard: View {
    let item: TonightItem
    let onSelect: () -> Void

    @State private var isHovered = false

    private var subtitleText: String {
        if let reason = item.reasons.first, !reason.isEmpty {
            return reason
        }
        var parts: [String] = []
        if item.video.year > 0 {
            parts.append(String(item.video.year))
        }
        let tagNames = item.video.cleanDisplayTags.prefix(2).map(\.name)
        if !tagNames.isEmpty {
            parts.append(tagNames.joined(separator: " · "))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let video = item.video
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            RemoteAsyncImage(path: video.landscapeThumbPath, contentMode: .fill) {
                                ZStack {
                                    Color.white.opacity(0.06)
                                    Image(systemName: "film")
                                        .font(.system(size: 20, weight: .light))
                                        .foregroundStyle(Color.white.opacity(0.36))
                                }
                            }
                        }
                        .clipped()

                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.76)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    if video.isHighDefBadgeWorthShowing {
                        VStack {
                            HStack {
                                CinemaMetaBadge(
                                    text: video.resolutionBadge,
                                    highlighted: video.resolutionBadge == "4K" || video.resolutionBadge == "8K"
                                )
                                Spacer()
                            }
                            .padding(8)
                            Spacer()
                        }
                    }

                    if isHovered {
                        ZStack {
                            Color.black.opacity(0.24)
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color.black)
                                .frame(width: 36, height: 36)
                                .background(Color.white)
                                .clipShape(Circle())
                                .shadow(color: Color.black.opacity(0.35), radius: 8, y: 2)
                        }
                    }

                    HStack {
                        Spacer()
                        if video.duration > 0 {
                            Text(video.formattedDuration)
                                .font(CinemaTheme.metadata(10.5))
                                .foregroundStyle(Color.white.opacity(0.94))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.68))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    .padding(8)
                }
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(
                            isHovered ? CinemaTheme.coralBright.opacity(0.75) : Color.white.opacity(0.12),
                            lineWidth: isHovered ? 1.5 : 1
                        )
                )

                Text(video.effectiveTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                if !subtitleText.isEmpty {
                    Text(subtitleText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
    }
}
