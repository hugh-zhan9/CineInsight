import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// Full-screen native Obsidian Dark Cinema player powered by libmpv + LocalMediaProxy.
struct CinemaPlayerView: View {
    let request: PlayerLaunchRequest

    @Environment(APIClient.self) private var api
    @Environment(LocalMediaProxy.self) private var proxy
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var mpv = MPVPlayerController()
    @State private var detail: VideoDetailResponse?

    @State private var currentVideoID: Int
    @State private var currentTitle: String
    @State private var currentSourceVersion: String
    @State private var currentDurationHint: Double
    @State private var currentExternalSubtitleLang: String = ""
    @State private var didUserSelectSubtitleForCurrentVideo: Bool = false

    @State private var isLoadingMedia: Bool = true
    @State private var showControls: Bool = true
    @State private var showTelemetry: Bool = false
    @State private var showTracksSheet: Bool = false
    @State private var showChaptersSheet: Bool = false
    @State private var hideControlsTask: Task<Void, Never>?
    @State private var progressSyncTask: Task<Void, Never>?
    @State private var lastSavedPos: Double = -1

    // Gesture & HUD state
    private enum ActiveDragMode {
        case none
        case scrub
        case brightness
        case volume
        case dismissDown
        case dismissRight
    }

    @State private var dragMode: ActiveDragMode = .none
    @State private var dismissDragOffset: CGSize = .zero
    @State private var dragStartTime: Double = 0
    @State private var scrubTargetTime: Double?
    @State private var dragStartBrightness: CGFloat = 0.5
    @State private var dragStartVolume: Float = 0.5
    @State private var brightnessHUD: CGFloat?
    @State private var volumeHUD: Float?
    @State private var volumeHUDHideTask: Task<Void, Never>?
    @State private var doubleTapSeekFeedback: (delta: Int, id: UUID)?
    @State private var volumeBridge = SystemVolumeBridge()

    private let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0]

    init(request: PlayerLaunchRequest) {
        self.request = request
        _currentVideoID = State(initialValue: request.videoID)
        _currentTitle = State(initialValue: request.title)
        _currentSourceVersion = State(initialValue: request.sourceVersion)
        _currentDurationHint = State(initialValue: request.duration)
    }

    private var effectiveMacID: String {
        request.macID.isEmpty ? api.macID : request.macID
    }

    private var effectiveDuration: Double {
        if mpv.duration > 0 { return mpv.duration }
        if let d = detail?.duration, d > 0 { return d }
        return max(0, currentDurationHint)
    }

    private var nextQueueVideoID: Int? {
        guard !request.queueVideoIDs.isEmpty,
              let idx = request.queueVideoIDs.firstIndex(of: currentVideoID),
              idx + 1 < request.queueVideoIDs.count
        else { return nil }
        return request.queueVideoIDs[idx + 1]
    }

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets
            let fullW = geo.size.width + safe.leading + safe.trailing
            let fullH = geo.size.height + safe.top + safe.bottom
            let stageSize = CGSize(width: fullW, height: fullH)
            let centerX = (fullW / 2) - safe.leading
            let centerY = (fullH / 2) - safe.top
            let dismissProgress = min(1, max(dismissDragOffset.width, dismissDragOffset.height) / 200)
            let dismissScale = max(0.88, 1.0 - dismissProgress * 0.12)
            let isLandscapeStage = stageSize.width > stageSize.height

            ZStack {
                Color.black.ignoresSafeArea()

                MPVVideoSurfaceView(controller: mpv)
                    .ignoresSafeArea()
                    .scaleEffect(dismissScale)
                    .offset(dismissDragOffset)

                // Hidden MPVolumeView bridge for clean hardware volume control without system popup jitter
                VolumeViewHolder(bridge: volumeBridge)
                    .frame(width: 1, height: 1)
                    .opacity(0.001)
                    .allowsHitTesting(false)

                ZStack {
                    gestureLayer(in: stageSize)

                    if let subtitle = mpv.activeSubtitleText, !subtitle.isEmpty {
                        subtitleOverlay(text: subtitle, isLandscapeStage: isLandscapeStage)
                            .padding(.bottom, safe.bottom)
                            .padding(.leading, safe.leading)
                            .padding(.trailing, safe.trailing)
                            .allowsHitTesting(false)
                    }

                    centerStatusOverlay
                    gestureHUDOverlays

                    if showControls {
                        chromeOverlay(in: stageSize, safeInsets: safe, isLandscape: isLandscapeStage)
                            .transition(.opacity.animation(.easeInOut(duration: 0.22)))
                    }
                }
                .frame(width: stageSize.width, height: stageSize.height)
                .scaleEffect(dismissScale)
                .offset(dismissDragOffset)
                .coordinateSpace(.named("cinemaStage"))
                .position(x: centerX, y: centerY)
            }
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(.automatic)
        .task(id: currentVideoID) {
            await loadCurrentVideo(useRequestStartPosition: currentVideoID == request.videoID)
        }
        .onAppear {
            volumeBridge.onHardwareVolumeChange = { showHardwareVolumeHUD($0) }
            volumeBridge.startObserving()
            scheduleAutoHide()
            startProgressSyncLoop()
        }
        .onDisappear {
            OrientationController.shared.restoreDefaultOnPlayerExit()
            volumeHUDHideTask?.cancel()
            volumeBridge.stopObserving()
            hideControlsTask?.cancel()
            progressSyncTask?.cancel()
            let pos = mpv.timePos
            let dur = effectiveDuration
            let vid = currentVideoID
            mpv.shutdown()
            Task {
                await persistWatchProgress(videoID: vid, position: pos, duration: dur)
                await MainActor.run {
                    router.libraryRefreshToken += 1
                }
            }
        }
        .onChange(of: mpv.isPlaying) { _, playing in
            if playing {
                scheduleAutoHide()
            } else {
                hideControlsTask?.cancel()
                Task {
                    await persistWatchProgress(videoID: currentVideoID, position: mpv.timePos, duration: effectiveDuration)
                }
            }
        }
        .sheet(isPresented: $showTracksSheet) {
            PlayerTracksSheet(
                mpv: mpv,
                onSelectExternalOverlay: {
                    didUserSelectSubtitleForCurrentVideo = true
                    mpv.toggleExternalSubtitle(true)
                    SubtitlePreferenceStore.shared.saveSelection(
                        .externalOverlay,
                        macID: effectiveMacID,
                        videoID: currentVideoID,
                        externalLanguage: currentExternalSubtitleLang
                    )
                },
                onSelectSubtitleOff: {
                    didUserSelectSubtitleForCurrentVideo = true
                    mpv.selectSubtitleTrack(0)
                    SubtitlePreferenceStore.shared.saveSelection(
                        .off,
                        macID: effectiveMacID,
                        videoID: currentVideoID
                    )
                },
                onSelectSubtitleTrack: { track in
                    didUserSelectSubtitleForCurrentVideo = true
                    mpv.selectSubtitleTrack(track.id)
                    SubtitlePreferenceStore.shared.saveSelection(
                        .mpvTrack(MPVTrackSignature(track: track)),
                        macID: effectiveMacID,
                        videoID: currentVideoID
                    )
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showChaptersSheet) {
            PlayerChaptersSheet(
                videoID: currentVideoID,
                sourceVersion: detail?.sourceVersion ?? currentSourceVersion,
                currentPosition: mpv.timePos,
                chapters: detail?.chapters ?? [],
                bookmarks: detail?.bookmarks ?? [],
                onJumpTo: { seconds in
                    showChaptersSheet = false
                    mpv.seek(to: seconds, exact: true)
                    scheduleAutoHide()
                },
                onBookmarkAdded: { created in
                    detail?.bookmarks.append(created)
                    detail?.bookmarks.sort { $0.startMs < $1.startMs }
                },
                onBookmarkDeleted: { bookmarkID in
                    detail?.bookmarks.removeAll { $0.id == bookmarkID }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Gesture Layer

    private func gestureLayer(in size: CGSize) -> some View {
        let doubleTap = SpatialTapGesture(count: 2)
            .onEnded { value in
                handleDoubleTap(at: value.location, in: size)
            }

        let singleTap = SpatialTapGesture(count: 1)
            .onEnded { _ in
                withAnimation(.easeInOut(duration: 0.2)) {
                    showControls.toggle()
                }
                if showControls {
                    scheduleAutoHide()
                }
            }

        let drag = DragGesture(minimumDistance: 16, coordinateSpace: .named("cinemaStage"))
            .onChanged { value in
                handleDragChanged(value, in: size)
            }
            .onEnded { value in
                handleDragEnded(value)
            }

        return Color.clear
            .contentShape(Rectangle())
            .gesture(doubleTap.exclusively(before: singleTap))
            .simultaneousGesture(drag)
    }

    private func handleDoubleTap(at location: CGPoint, in size: CGSize) {
        let third = size.width / 3.0
        if location.x < third {
            mpv.seekRelative(-10)
            triggerDoubleTapFeedback(-10)
        } else if location.x > third * 2.0 {
            mpv.seekRelative(10)
            triggerDoubleTapFeedback(10)
        } else {
            mpv.togglePlayPause()
            withAnimation(.easeInOut(duration: 0.18)) {
                showControls = true
            }
            scheduleAutoHide()
        }
    }

    private func triggerDoubleTapFeedback(_ delta: Int) {
        let id = UUID()
        withAnimation(.easeOut(duration: 0.15)) {
            doubleTapSeekFeedback = (delta, id)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.65))
            if doubleTapSeekFeedback?.id == id {
                withAnimation(.easeOut(duration: 0.2)) {
                    doubleTapSeekFeedback = nil
                }
            }
        }
    }

    private func handleDragChanged(_ value: DragGesture.Value, in size: CGSize) {
        let dx = value.translation.width
        let dy = value.translation.height

        if dragMode == .none {
            // Preserve the bottom 28pt Home Indicator zone so single-swipe Go-Home is never stolen.
            guard value.startLocation.y <= size.height - 28 else { return }
            guard abs(dx) > 12 || abs(dy) > 12 else { return }
            if value.startLocation.x < 36 && dx > 0 && abs(dx) > abs(dy) * 1.35 {
                dragMode = .dismissRight
                hideControlsTask?.cancel()
            } else if abs(dx) >= abs(dy) {
                dragMode = .scrub
                dragStartTime = scrubTargetTime ?? mpv.timePos
            } else if value.startLocation.x < size.width * 0.30 {
                dragMode = .brightness
                dragStartBrightness = currentScreenBrightness()
            } else if value.startLocation.x > size.width * 0.70 {
                dragMode = .volume
                volumeHUDHideTask?.cancel()
                dragStartVolume = volumeBridge.currentVolume
            } else if dy > 0 {
                dragMode = .dismissDown
                hideControlsTask?.cancel()
            }
        }

        switch dragMode {
        case .none:
            break
        case .scrub:
            let dur = max(effectiveDuration, 1)
            let spanSeconds = min(240.0, max(60.0, dur * 0.35))
            let deltaSec = (Double(dx) / Double(max(size.width, 1))) * spanSeconds
            scrubTargetTime = max(0, min(dur, dragStartTime + deltaSec))
        case .brightness:
            let delta = -dy / max(size.height * 0.55, 180)
            let next = max(0.02, min(1.0, dragStartBrightness + delta))
            setScreenBrightness(next)
            brightnessHUD = next
        case .volume:
            let delta = Float(-dy / max(size.height * 0.55, 180))
            let next = max(0.0, min(1.0, dragStartVolume + delta))
            volumeBridge.setVolume(next)
            volumeHUD = next
        case .dismissDown:
            dismissDragOffset = CGSize(width: 0, height: max(0, dy))
        case .dismissRight:
            dismissDragOffset = CGSize(width: max(0, dx), height: 0)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value) {
        if (dragMode == .dismissDown && (dismissDragOffset.height > 100 || value.predictedEndTranslation.height > 200)) ||
            (dragMode == .dismissRight && (dismissDragOffset.width > 95 || value.predictedEndTranslation.width > 180)) {
            dragMode = .none
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dismiss()
            return
        }
        if dragMode == .scrub, let target = scrubTargetTime {
            mpv.seek(to: target, exact: false)
        }
        withAnimation(.easeOut(duration: 0.2)) {
            scrubTargetTime = nil
            brightnessHUD = nil
            if dragMode == .volume {
                volumeHUD = nil
            }
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            dismissDragOffset = .zero
        }
        dragMode = .none
        scheduleAutoHide()
    }

    private func showHardwareVolumeHUD(_ value: Float) {
        guard dragMode != .volume else { return }
        volumeHUDHideTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) {
            volumeHUD = value
        }
        volumeHUDHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled, dragMode != .volume else { return }
            volumeHUD = nil
        }
    }

    // MARK: - Subtitles & Status & HUDs

    private func subtitleOverlay(text: String, isLandscapeStage: Bool) -> some View {
        VStack {
            Spacer()
            CinemaSubtitleText(
                text: text,
                fontSize: isLandscapeStage ? 19 : 17.5
            )
            .padding(.horizontal, 24)
            .padding(.bottom, showControls ? 128 : (isLandscapeStage ? 18 : 30))
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: showControls)
    }

    @ViewBuilder
    private var centerStatusOverlay: some View {
        if let error = mpv.errorMessage {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(CinemaTheme.crimson)
                Text(error)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(8)
                HStack(spacing: 10) {
                    Button("重试加载") {
                        Task {
                            await loadCurrentVideo(useRequestStartPosition: false)
                        }
                    }
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(CinemaTheme.canvas)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(CinemaTheme.amber)
                    .clipShape(Capsule())

                    Button("复制诊断") {
                        let diag = [
                            "video_id=\(currentVideoID)",
                            "proxy_port=\(proxy.listeningPort)",
                            proxy.diagnosticSummary(forVideoID: currentVideoID) ?? "proxy_diag=none",
                            error,
                            mpv.recentLogs.joined(separator: "\n")
                        ].filter { !$0.isEmpty }.joined(separator: "\n")
                        UIPasteboard.general.string = diag
                        router.showToast("已复制播放诊断信息")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                }
            }
            .padding(22)
            .cinemaCard(cornerRadius: CinemaTheme.radiusLG, elevated: true)
            .padding(.horizontal, 32)
        } else if isLoadingMedia || mpv.isBuffering {
            VStack(spacing: 10) {
                ProgressView()
                    .tint(CinemaTheme.amber)
                    .scaleEffect(1.2)
                Text(isLoadingMedia ? "正在连接本地媒体代理…" : "正在缓冲片源…")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var gestureHUDOverlays: some View {
        ZStack {
            if let target = scrubTargetTime {
                let delta = target - dragStartTime
                let sign = delta >= 0 ? "+" : "-"
                VStack(spacing: 6) {
                    Text(MediaFormatting.durationString(seconds: target))
                        .font(CinemaTheme.metadata(24))
                        .fontWeight(.bold)
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Text("\(sign)\(MediaFormatting.durationString(seconds: abs(delta)))")
                        .font(CinemaTheme.metadata(13))
                        .fontWeight(.semibold)
                        .foregroundStyle(CinemaTheme.amberBright)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(.ultraThinMaterial)
                .background(CinemaTheme.canvas.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.amber.opacity(0.35), lineWidth: 1)
                )
            }

            if let brightnessHUD {
                verticalMeterHUD(
                    icon: "sun.max.fill",
                    label: "亮度",
                    value: Double(brightnessHUD)
                )
            }

            if let volumeHUD {
                verticalMeterHUD(
                    icon: volumeHUD <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    label: "音量",
                    value: Double(volumeHUD)
                )
            }

            if dragMode == .dismissDown || dragMode == .dismissRight {
                let pastThreshold = dismissDragOffset.height > 100 || dismissDragOffset.width > 95
                Label(
                    pastThreshold ? "松手退出播放" : "继续拖动退出",
                    systemImage: dragMode == .dismissDown ? "chevron.down" : "chevron.right"
                )
                .font(CinemaTheme.caption(13))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .allowsHitTesting(false)
            }

            if let feedback = doubleTapSeekFeedback {
                HStack {
                    if feedback.delta > 0 { Spacer() }
                    VStack(spacing: 6) {
                        Image(systemName: feedback.delta < 0 ? "gobackward.10" : "goforward.10")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(CinemaTheme.amberBright)
                        Text(feedback.delta < 0 ? "-10 秒" : "+10 秒")
                            .font(CinemaTheme.metadata(12))
                            .fontWeight(.semibold)
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .padding(20)
                    .background(Color.black.opacity(0.58))
                    .clipShape(Circle())
                    .padding(.horizontal, 44)
                    if feedback.delta < 0 { Spacer() }
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func verticalMeterHUD(icon: String, label: String, value: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(CinemaTheme.amberBright)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(label) \(Int((value * 100).rounded()))%")
                    .font(CinemaTheme.metadata(11.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                CinemaProgressBar(progress: value, height: 4)
                    .frame(width: 112)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .background(CinemaTheme.canvas.opacity(0.65))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
        .allowsHitTesting(false)
    }

    // MARK: - Top & Bottom Chrome

    private func chromeOverlay(in size: CGSize, safeInsets: EdgeInsets, isLandscape: Bool) -> some View {
        VStack(spacing: 0) {
            topChromeBar(isLandscape: isLandscape)
            if showTelemetry {
                telemetryBanner
                    .padding(.top, 8)
            }
            Spacer()
            bottomChromeBar
        }
        .padding(.top, safeInsets.top)
        .padding(.bottom, safeInsets.bottom)
        .padding(.leading, safeInsets.leading)
        .padding(.trailing, safeInsets.trailing)
        .frame(width: size.width, height: size.height)
        .background(
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.78), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 120)
                Spacer()
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.84)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 170)
            }
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
        )
    }

    private func topChromeBar(isLandscape: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .frame(width: 38, height: 38)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(detail?.effectiveTitle ?? currentTitle)
                    .font(CinemaTheme.cardTitle(15))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                if let detail, !detail.resolutionBadge.isEmpty {
                    Text("\(detail.resolutionBadge) · \(detail.codec.uppercased())")
                        .font(CinemaTheme.caption(11))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }

            Spacer(minLength: 8)

            // Push to Mac
            Button {
                pushPlaybackToMac()
            } label: {
                Image(systemName: "airplayvideo")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .frame(width: 36, height: 36)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("推送到 Mac 播放")

            // Real Landscape/Portrait switch on tap; long-press for video-only rotation correction
            Button {
                mpv.resetRotation()
                OrientationController.shared.togglePlayerOrientation(fallbackIsLandscape: isLandscape)
                scheduleAutoHide()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle((isLandscape || mpv.rotationDegrees != 0) ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.45))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))

                    if mpv.rotationDegrees != 0 {
                        Text("\(mpv.rotationDegrees)°")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 3)
                            .background(CinemaTheme.amber)
                            .clipShape(Capsule())
                    }
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    mpv.rotate90CW()
                    scheduleAutoHide()
                } label: {
                    Label("仅旋转画面 +90°", systemImage: "rotate.right")
                }

                Button {
                    mpv.setVideoRotation(180)
                    scheduleAutoHide()
                } label: {
                    Label("仅旋转画面 180°", systemImage: "arrow.triangle.2.circlepath")
                }

                if mpv.rotationDegrees != 0 {
                    Button {
                        mpv.resetRotation()
                        scheduleAutoHide()
                    } label: {
                        Label("恢复画面正常角度 (0°)", systemImage: "arrow.uturn.backward")
                    }
                }
            }
            .accessibilityLabel(isLandscape ? "切换竖屏" : "切换横屏")

            // Aspect Mode Menu
            Menu {
                ForEach(MPVAspectMode.allCases) { mode in
                    Button {
                        mpv.setAspectMode(mode)
                        scheduleAutoHide()
                    } label: {
                        HStack {
                            Text(mode.label)
                            if mpv.aspectMode == mode {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "aspectratio")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(mpv.aspectMode == .fit ? CinemaTheme.inkPrimary : CinemaTheme.amberBright)
                    .frame(width: 36, height: 36)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }

            // Telemetry Toggle
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showTelemetry.toggle()
                }
                scheduleAutoHide()
            } label: {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(showTelemetry ? CinemaTheme.canvas : CinemaTheme.inkPrimary)
                    .frame(width: 36, height: 36)
                    .background(showTelemetry ? CinemaTheme.amber : Color.black.opacity(0.45))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("网络与缓存遥测")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var telemetryBanner: some View {
        let hitRate: Double = proxy.totalServedBytes > 0
            ? (Double(proxy.cachedHitBytes) / Double(proxy.totalServedBytes)) * 100.0
            : 0
        return HStack(spacing: 14) {
            Label(String(format: "%.1f Mbps", proxy.networkMbps), systemImage: "arrow.down.circle")
            Label(String(format: "缓存命中 %.0f%%", hitRate), systemImage: "internaldrive")
            Label(String(format: "前置缓冲 %.1fs", mpv.bufferDuration), systemImage: "memorychip")
        }
        .font(CinemaTheme.metadata(11))
        .foregroundStyle(CinemaTheme.amberBright)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.68))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(CinemaTheme.amber.opacity(0.32), lineWidth: 1))
    }

    private var bottomChromeBar: some View {
        VStack(spacing: 12) {
            // Timeline Scrubber with Chapter & Bookmark markers
            VStack(spacing: 6) {
                PlayerScrubberBar(
                    currentTime: scrubTargetTime ?? mpv.timePos,
                    duration: effectiveDuration,
                    chapters: detail?.chapters ?? [],
                    bookmarks: detail?.bookmarks ?? [],
                    onScrubChanged: { newPos in
                        hideControlsTask?.cancel()
                        scrubTargetTime = newPos
                    },
                    onScrubEnded: { finalPos in
                        scrubTargetTime = nil
                        mpv.seek(to: finalPos, exact: false)
                        scheduleAutoHide()
                    }
                )

                HStack {
                    Text(MediaFormatting.durationString(seconds: scrubTargetTime ?? mpv.timePos))
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Spacer()
                    Text(MediaFormatting.durationString(seconds: effectiveDuration))
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }

            // Transport & Tool Controls
            HStack(spacing: 14) {
                HStack(spacing: 14) {
                    Button {
                        mpv.seekRelative(-10)
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        mpv.togglePlayPause()
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: mpv.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                    .buttonStyle(.plain)

                    Button {
                        mpv.seekRelative(10)
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .buttonStyle(.plain)

                    if let nextID = nextQueueVideoID {
                        Button {
                            switchToQueueVideo(nextID)
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("下一部")
                    }
                }

                Spacer()

                // Speed Menu
                Menu {
                    ForEach(speedOptions, id: \.self) { spd in
                        Button {
                            mpv.setSpeed(spd)
                            scheduleAutoHide()
                        } label: {
                            HStack {
                                Text(formatSpeed(spd))
                                if abs(mpv.speed - spd) < 0.01 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Text(formatSpeed(mpv.speed))
                        .font(CinemaTheme.metadata(12))
                        .fontWeight(.bold)
                        .foregroundStyle(abs(mpv.speed - 1.0) > 0.01 ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                }

                // Tracks Sheet
                Button {
                    hideControlsTask?.cancel()
                    showTracksSheet = true
                } label: {
                    Label("音轨/字幕", systemImage: "captions.bubble")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(mpv.isSubtitleActive ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                // Chapters & Bookmarks Sheet
                Button {
                    hideControlsTask?.cancel()
                    showChaptersSheet = true
                } label: {
                    Label("章节/书签", systemImage: "bookmark")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
    }

    // MARK: - Media Loading & Progress Persistence

    @MainActor
    private func loadCurrentVideo(useRequestStartPosition: Bool) async {
        let targetVideoID = currentVideoID
        isLoadingMedia = true
        defer {
            if currentVideoID == targetVideoID {
                isLoadingMedia = false
            }
        }

        if !proxy.isRunning {
            proxy.start()
        }

        let fetchedDetail = try? await api.fetchVideoDetail(id: targetVideoID)
        guard !Task.isCancelled, currentVideoID == targetVideoID else { return }

        if let fetchedDetail {
            self.detail = fetchedDetail
            self.currentTitle = fetchedDetail.effectiveTitle
            if !fetchedDetail.sourceVersion.isEmpty {
                self.currentSourceVersion = fetchedDetail.sourceVersion
            }
            if fetchedDetail.duration > 0 {
                self.currentDurationHint = fetchedDetail.duration
            }
        }

        let version = fetchedDetail?.sourceVersion ?? currentSourceVersion
        if let fetchedDetail, fetchedDetail.size > 0,
           proxy.isFullyCached(videoID: targetVideoID, version: version, totalSize: fetchedDetail.size) {
            await proxy.primeMetadata(videoID: targetVideoID, version: version, totalSize: fetchedDetail.size)
            guard !Task.isCancelled, currentVideoID == targetVideoID else { return }
        }
        async let cuesTask = try? api.fetchSubtitleCues(videoID: targetVideoID, version: version)
        async let rawSRTTask = try? api.downloadRawSRT(videoID: targetVideoID, version: version)

        let cuesResponse = await cuesTask
        let rawSRT = await rawSRTTask
        guard !Task.isCancelled, currentVideoID == targetVideoID else { return }

        let cues = cuesResponse?.cues ?? []
        let externalLang = cuesResponse?.language ?? ""
        currentExternalSubtitleLang = externalLang
        didUserSelectSubtitleForCurrentVideo = false

        guard let streamURL = proxy.proxyURL(forVideoID: targetVideoID, sourceVersion: version) else {
            let diag = proxy.diagnosticSummary(forVideoID: targetVideoID) ?? "listener_port=0"
            mpv.errorMessage = "本地媒体代理启动失败，无法构建播放流地址（\(diag)）"
            return
        }

        let targetMacID = effectiveMacID
        mpv.proxyDiagnosticProvider = { [weak proxy] in
            proxy?.diagnosticSummary(forVideoID: targetVideoID)
        }
        mpv.onFileTracksReady = { [weak mpv] tracks in
            guard let mpv, !didUserSelectSubtitleForCurrentVideo, currentVideoID == targetVideoID else {
                return
            }
            let action = SubtitlePreferenceStore.shared.resolveSelection(
                macID: targetMacID,
                videoID: targetVideoID,
                availableTracks: tracks,
                hasExternalCues: !mpv.externalSubtitleCues.isEmpty,
                externalCueLanguage: externalLang
            )
            switch action {
            case .off:
                mpv.selectSubtitleTrack(0)
            case .externalOverlay:
                mpv.toggleExternalSubtitle(true)
            case .mpvTrack(let trackID):
                mpv.selectSubtitleTrack(trackID)
            case .keepCurrent:
                break
            }
        }

        let startPos: Double
        if useRequestStartPosition {
            if request.startPosition > 0 {
                startPos = request.startPosition
            } else if let d = fetchedDetail, !d.isWatched, d.position > 1 {
                startPos = d.position
            } else {
                startPos = 0
            }
        } else if let d = fetchedDetail, !d.isWatched, d.position > 1 {
            startPos = d.position
        } else {
            startPos = 0
        }

        lastSavedPos = startPos
        mpv.load(
            url: streamURL,
            startPosition: startPos,
            externalCues: cues,
            rawSRTData: cues.isEmpty ? rawSRT : nil
        )
    }

    private func switchToQueueVideo(_ nextID: Int) {
        let oldID = currentVideoID
        let oldPos = mpv.timePos
        let oldDur = effectiveDuration
        mpv.pause()
        Task {
            await persistWatchProgress(videoID: oldID, position: oldPos, duration: oldDur)
        }
        detail = nil
        currentVideoID = nextID
        currentTitle = "加载下一部…"
        currentSourceVersion = ""
        currentDurationHint = 0
    }

    private func pushPlaybackToMac() {
        mpv.pause()
        let pos = mpv.timePos
        let dur = effectiveDuration
        let vid = currentVideoID
        Task { @MainActor in
            await persistWatchProgress(videoID: vid, position: pos, duration: dur)
            do {
                try await api.remotePlay(videoID: vid)
                router.showToast("已推送到 Mac 继续播放")
                dismiss()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func startProgressSyncLoop() {
        progressSyncTask?.cancel()
        progressSyncTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled { break }
                if mpv.isPlaying {
                    await persistWatchProgress(
                        videoID: currentVideoID,
                        position: mpv.timePos,
                        duration: effectiveDuration
                    )
                }
            }
        }
    }

    private func persistWatchProgress(videoID: Int, position: Double, duration: Double) async {
        guard videoID > 0, position.isFinite, position > 0 else { return }
        if abs(position - lastSavedPos) < 1.5 && duration <= 0 {
            return
        }
        lastSavedPos = position
        let completed = duration > 0 && (position / duration) >= 0.95
        try? await api.saveWatchProgress(
            id: videoID,
            position: position,
            duration: duration,
            completed: completed
        )
    }

    private func scheduleAutoHide() {
        hideControlsTask?.cancel()
        guard mpv.isPlaying else { return }
        hideControlsTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled && mpv.isPlaying && !showTracksSheet && !showChaptersSheet {
                withAnimation(.easeOut(duration: 0.25)) {
                    showControls = false
                }
            }
        }
    }

    private func formatSpeed(_ speed: Double) -> String {
        if abs(speed - 1.0) < 0.01 { return "1.0x" }
        if speed.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%gx", speed)
    }

    private func currentScreenBrightness() -> CGFloat {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
        return screen?.brightness ?? 0.5
    }

    private func setScreenBrightness(_ value: CGFloat) {
        let screen = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
        screen?.brightness = value
    }
}

// MARK: - Scrubber with Chapter & Bookmark Ticks

private struct PlayerScrubberBar: View {
    let currentTime: Double
    let duration: Double
    let chapters: [VideoChapter]
    let bookmarks: [VideoBookmark]
    let onScrubChanged: (Double) -> Void
    let onScrubEnded: (Double) -> Void

    @State private var isDragging: Bool = false

    private var ratio: Double {
        guard duration > 0 else { return 0 }
        return max(0, min(1, currentTime / duration))
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let knobX = CGFloat(ratio) * width

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: isDragging ? 6 : 4)

                Capsule()
                    .fill(CinemaTheme.amberGradient)
                    .frame(width: knobX, height: isDragging ? 6 : 4)

                // Chapter tick marks
                if duration > 0 {
                    ForEach(chapters) { ch in
                        let tickX = CGFloat(max(0, min(1, ch.startSeconds / duration))) * width
                        Rectangle()
                            .fill(Color.white.opacity(0.75))
                            .frame(width: 2, height: 8)
                            .position(x: tickX, y: geo.size.height / 2)
                    }

                    // Bookmark tick markers
                    ForEach(bookmarks) { bm in
                        let tickX = CGFloat(max(0, min(1, bm.startSeconds / duration))) * width
                        Circle()
                            .fill(CinemaTheme.color(fromHex: bm.color))
                            .frame(width: 7, height: 7)
                            .position(x: tickX, y: geo.size.height / 2)
                    }
                }

                // Thumb handle
                Circle()
                    .fill(CinemaTheme.amberBright)
                    .frame(width: isDragging ? 18 : 13, height: isDragging ? 18 : 13)
                    .shadow(color: CinemaTheme.amber.opacity(0.75), radius: 5)
                    .position(x: max(7, min(width - 7, knobX)), y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDragging = true
                        let pct = max(0, min(1, Double(value.location.x / width)))
                        onScrubChanged(pct * max(duration, 0))
                    }
                    .onEnded { value in
                        isDragging = false
                        let pct = max(0, min(1, Double(value.location.x / width)))
                        onScrubEnded(pct * max(duration, 0))
                    }
            )
        }
        .frame(height: 26)
    }
}

// MARK: - Tracks Sheet

private struct PlayerTracksSheet: View {
    let mpv: MPVPlayerController
    let onSelectExternalOverlay: () -> Void
    let onSelectSubtitleOff: () -> Void
    let onSelectSubtitleTrack: (MPVTrack) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("音频轨道") {
                    if mpv.audioTracks.isEmpty {
                        Text("暂无可选音轨")
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    } else {
                        ForEach(mpv.audioTracks) { track in
                            Button {
                                mpv.selectAudioTrack(track.id)
                            } label: {
                                HStack {
                                    Text(track.displayName)
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    if mpv.selectedAudioID == track.id {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(CinemaTheme.amber)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("字幕轨道") {
                    if !mpv.externalSubtitleCues.isEmpty {
                        Button {
                            onSelectExternalOverlay()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("外挂双语字幕")
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Text("共 \(mpv.externalSubtitleCues.count) 条外挂字幕时间轴")
                                        .font(.caption)
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                Spacer()
                                if mpv.useExternalOverlay {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(CinemaTheme.amber)
                                }
                            }
                        }
                    }

                    Button {
                        onSelectSubtitleOff()
                    } label: {
                        HStack {
                            Text("关闭字幕")
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            if !mpv.useExternalOverlay && mpv.selectedSubtitleID == 0 {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(CinemaTheme.amber)
                            }
                        }
                    }

                    ForEach(mpv.subtitleTracks) { track in
                        Button {
                            onSelectSubtitleTrack(track)
                        } label: {
                            HStack {
                                Text(track.displayName)
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                Spacer()
                                if !mpv.useExternalOverlay && mpv.selectedSubtitleID == track.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(CinemaTheme.amber)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.canvas)
            .navigationTitle("音轨与字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Chapters & Bookmarks Sheet

private struct PlayerChaptersSheet: View {
    let videoID: Int
    let sourceVersion: String
    let currentPosition: Double
    let chapters: [VideoChapter]
    let bookmarks: [VideoBookmark]
    let onJumpTo: (Double) -> Void
    let onBookmarkAdded: (VideoBookmark) -> Void
    let onBookmarkDeleted: (Int) -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var newBookmarkTitle: String = ""
    @State private var newBookmarkNote: String = ""
    @State private var isSavingBookmark: Bool = false

    var body: some View {
        NavigationStack {
            List {
                Section("在当前位置记书签（\(MediaFormatting.durationString(seconds: currentPosition))）") {
                    TextField("书签标题（默认使用时间点）", text: $newBookmarkTitle)
                    TextField("备注（可选）", text: $newBookmarkNote)
                    Button {
                        saveBookmarkHere()
                    } label: {
                        HStack {
                            if isSavingBookmark {
                                ProgressView().tint(CinemaTheme.amber)
                            } else {
                                Image(systemName: "bookmark.fill")
                                Text("在当前位置记书签")
                                    .fontWeight(.semibold)
                            }
                        }
                        .foregroundStyle(CinemaTheme.amber)
                    }
                    .disabled(isSavingBookmark)
                }

                if !bookmarks.isEmpty {
                    Section("断点书签 (\(bookmarks.count))") {
                        ForEach(bookmarks) { bm in
                            Button {
                                onJumpTo(bm.startSeconds)
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(CinemaTheme.color(fromHex: bm.color))
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bm.title.isEmpty ? "书签 \(bm.formattedTime)" : bm.title)
                                            .font(CinemaTheme.cardTitle(14))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                        if !bm.note.isEmpty {
                                            Text(bm.note)
                                                .font(.caption)
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                        }
                                    }
                                    Spacer()
                                    Text(bm.formattedTime)
                                        .font(CinemaTheme.metadata(12))
                                        .foregroundStyle(CinemaTheme.amber)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    deleteBookmark(bm)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                if !chapters.isEmpty {
                    Section("影片章节 (\(chapters.count))") {
                        ForEach(chapters) { ch in
                            Button {
                                onJumpTo(ch.startSeconds)
                            } label: {
                                HStack {
                                    Text(ch.title)
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    Text(ch.formattedTime)
                                        .font(CinemaTheme.metadata(12))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.canvas)
            .navigationTitle("章节与书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func saveBookmarkHere() {
        guard !isSavingBookmark else { return }
        isSavingBookmark = true
        let title = newBookmarkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = title.isEmpty
            ? "标记 \(MediaFormatting.durationString(seconds: currentPosition))"
            : title
        let note = newBookmarkNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let startMs = Int64((max(0, currentPosition) * 1000.0).rounded())

        Task { @MainActor in
            defer { isSavingBookmark = false }
            do {
                let saved = try await api.saveBookmark(
                    videoID: videoID,
                    body: BookmarkSaveRequest(
                        title: resolvedTitle,
                        note: note.isEmpty ? nil : note,
                        startMs: startMs,
                        sourceVersion: sourceVersion.isEmpty ? nil : sourceVersion
                    )
                )
                newBookmarkTitle = ""
                newBookmarkNote = ""
                onBookmarkAdded(saved)
                router.showToast("已记录书签 \(saved.formattedTime)")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func deleteBookmark(_ bookmark: VideoBookmark) {
        Task { @MainActor in
            do {
                try await api.deleteBookmark(
                    videoID: videoID,
                    bookmarkID: bookmark.id,
                    revision: bookmark.revision
                )
                onBookmarkDeleted(bookmark.id)
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Hidden MPVolumeView Bridge

@MainActor
private final class SystemVolumeBridge: NSObject {
    weak var volumeView: MPVolumeView? {
        didSet {
            guard oldValue !== volumeView, volumeObservation != nil else { return }
            if let slider = oldValue?.subviews.compactMap({ $0 as? UISlider }).first {
                slider.removeTarget(self, action: #selector(handleSliderValueChanged(_:)), for: .valueChanged)
            }
            volumeSlider?.addTarget(self, action: #selector(handleSliderValueChanged(_:)), for: .valueChanged)
        }
    }
    var onHardwareVolumeChange: ((Float) -> Void)?
    private var volumeObservation: NSKeyValueObservation?
    private var lastObservedVolume: Float?
    private var suppressHardwareHUDUntil: Date = .distantPast

    isolated deinit {
        stopObserving()
    }

    var currentVolume: Float {
        if let slider = volumeSlider {
            return slider.value
        }
        return AVAudioSession.sharedInstance().outputVolume
    }

    func setVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        suppressHardwareHUDUntil = Date().addingTimeInterval(0.35)
        volumeSlider?.value = clamped
    }

    func startObserving() {
        guard volumeObservation == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
        lastObservedVolume = session.outputVolume
        volumeObservation = session.observe(\.outputVolume, options: [.old, .new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in
                self?.reportVolumeChange(value)
            }
        }
        volumeSlider?.addTarget(self, action: #selector(handleSliderValueChanged(_:)), for: .valueChanged)
    }

    func stopObserving() {
        volumeObservation?.invalidate()
        volumeObservation = nil
        volumeSlider?.removeTarget(self, action: #selector(handleSliderValueChanged(_:)), for: .valueChanged)
        onHardwareVolumeChange = nil
    }

    @objc private func handleSliderValueChanged(_ slider: UISlider) {
        reportVolumeChange(slider.value)
    }

    private func reportVolumeChange(_ value: Float) {
        guard volumeObservation != nil, lastObservedVolume != value else { return }
        lastObservedVolume = value
        guard Date() >= suppressHardwareHUDUntil else { return }
        onHardwareVolumeChange?(value)
    }

    private var volumeSlider: UISlider? {
        volumeView?.subviews.compactMap { $0 as? UISlider }.first
    }
}

private struct VolumeViewHolder: UIViewRepresentable {
    let bridge: SystemVolumeBridge

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.showsVolumeSlider = true
        view.alpha = 0.0001
        bridge.volumeView = view
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        bridge.volumeView = uiView
    }
}

// MARK: - Outlined Cinema Subtitle Text

private struct CinemaSubtitleText: View {
    let text: String
    let fontSize: CGFloat

    private static let outlineOffsets: [CGSize] = {
        let radius: CGFloat = 1.0
        let diagonal = radius * 0.7071
        return [
            CGSize(width: radius, height: 0),
            CGSize(width: -radius, height: 0),
            CGSize(width: 0, height: radius),
            CGSize(width: 0, height: -radius),
            CGSize(width: diagonal, height: diagonal),
            CGSize(width: -diagonal, height: diagonal),
            CGSize(width: diagonal, height: -diagonal),
            CGSize(width: -diagonal, height: -diagonal),
        ]
    }()

    var body: some View {
        ZStack {
            ForEach(Array(Self.outlineOffsets.enumerated()), id: \.offset) { _, offset in
                Text(text)
                    .foregroundStyle(Color.black.opacity(0.9))
                    .offset(offset)
                    .accessibilityHidden(true)
            }

            Text(text)
                .foregroundStyle(Color.white)
        }
        .font(.system(size: fontSize, weight: .semibold))
        .multilineTextAlignment(.center)
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
        .compositingGroup()
        .shadow(color: .black.opacity(0.85), radius: 3.5, x: 0, y: 1.5)
        .allowsHitTesting(false)
    }
}
