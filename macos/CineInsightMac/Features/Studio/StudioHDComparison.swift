import SwiftUI

struct StudioHDComparison: View {
    let session: StudioHDEditorSession
    let long: EditSourceInfo
    let hd: EditSourceInfo
    private let fps: Double
    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var split = 0.5
    @FocusState private var focused: Bool
    @State private var stills: (range: StudioTimeRange, long: NSImage, hd: NSImage)?
    @State private var refreshing = false
    @State private var showRefreshIndicator = false
    @State private var frameError: String?
    @State private var retry = 0
    @State private var viewport: StudioTimelineViewport

    init(session: StudioHDEditorSession, long: EditSourceInfo, hd: EditSourceInfo) {
        self.session = session
        self.long = long
        self.hd = hd
        let rate = long.frameRate.split(separator: "/").compactMap { Double($0) }
        fps = rate.count == 2 ? rate[0] / rate[1] : (rate.first ?? 0)
        // Frame rate only sizes the viewport. Navigation uses source timestamps.
        let span = StudioTimelineModel.minZoomSpanMS(fps: fps, durationMS: long.durationMS)
        _viewport = State(initialValue: StudioTimelineViewport(durationMS: long.durationMS, minSpanMS: span))
    }

    // HD timing moves during adjustment. The long interval identifies the segment.
    private var longRange: StudioTimeRange? {
        session.segment.map { StudioTimeRange(startMS: $0.longStartMS, endMS: $0.longEndMS) }
    }

    private var position: Int64 {
        (session.segment?.longStartMS ?? 0) + (session.playback?.offsetMS ?? session.offsetMS)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let box = StudioTimelineModel.fittedVideoFrame(containerWidth: geo.size.width, containerHeight: geo.size.height,
                    displayWidth: hd.displayWidth, displayHeight: hd.displayHeight)
                comparison(width: box.width, height: box.height)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .padding(18)
            .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
            .environment(\.colorScheme, .dark)
            Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
            transport
            if viewport.isZoomedIn {
                GeometryReader { geo in
                    let width = geo.size.width
                    let duration = Double(viewport.durationMS)
                    Capsule().fill(CinemaTheme.surfaceHighlight)
                        .overlay(alignment: .leading) {
                            Capsule().fill(CinemaTheme.inkSecondary)
                                .frame(width: max(2, width * Double(viewport.visibleSpanMS) / duration))
                                .offset(x: width * Double(viewport.visibleStartMS) / duration)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                            viewport.pan(toCenterMS: Int64(duration * event.location.x / max(1, width)))
                        })
                        .accessibilityLabel("时间轴位置")
                        .accessibilityAdjustableAction { direction in
                            viewport.pan(byDeltaMS: (direction == .increment ? 1 : -1) * viewport.visibleSpanMS / 2)
                        }
                }
                .frame(height: 8).padding(.leading, 58).padding(.trailing, 18).padding(.bottom, 8)
            }
            tracks
        }
        .onChange(of: session.selected) { _, _ in viewport.pan(toCenterMS: position) }
        .onChange(of: session.offsetMS) { _, _ in
            if position < viewport.visibleStartMS || position > viewport.visibleEndMS { viewport.pan(toCenterMS: position) }
        }
        .task(id: [session.segment?.longStartMS, session.segment?.hdStartMS, session.segment?.lengthMS,
                   session.offsetMS, Int64(retry)]) {
            guard !Task.isCancelled, let segment = session.segment, let range = longRange,
                  let id = session.draft.project?.id else { return }
            let offset = session.offsetMS
            if stills?.range != range { stills = nil }
            refreshing = stills != nil
            frameError = nil
            do {
                async let a = still(source: long, start: segment.longStartMS, end: segment.longEndMS, offset: offset, projectID: id)
                async let b = still(source: hd, start: segment.hdStartMS, end: segment.hdEndMS, offset: offset, projectID: id)
                let pair = try await (a, b)
                guard !Task.isCancelled else { return }
                stills = (range, pair.0.image, pair.1.image)
            } catch {
                guard !Task.isCancelled else { return }
                stills = nil
                frameError = error.localizedDescription
            }
            refreshing = false
        }
        .task(id: refreshing) {
            showRefreshIndicator = false
            guard refreshing else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { showRefreshIndicator = true }
        }
    }

    private func still(source: EditSourceInfo, start: Int64, end: Int64, offset: Int64, projectID: Int) async throws -> VideoEditStillImage {
        let at = min(start + offset, end - 1)
        let result = try await appState.api.navigateVideoEditFrame(projectID: projectID, videoID: source.videoID,
            sourceVersion: source.sourceVersion, atMS: at, direction: 0)
        try Task.checkCancellation()
        let frame = result.atMS < end ? result.atMS : result.frameTimesMS?.last { $0 < end }
        guard let frame, frame >= start else { throw APIError.networkError("这段没有可显示的画面") }
        return try await appState.api.fetchVideoEditStill(videoID: source.videoID, atMS: frame)
    }

    private func comparison(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            if let playback = session.playback {
                ZStack {
                    surface(playback.long)
                    surface(playback.hd)
                        .frame(width: width, height: height)
                        .frame(width: width * (1 - split), alignment: .trailing)
                        .clipped()
                        .frame(width: width, alignment: .trailing)
                }
                .id(ObjectIdentifier(playback))
                .allowsHitTesting(false)
                .task {
                    do {
                        try await playback.run(api: appState.api, profile: appState.activeProfile, longID: long.videoID, hdID: hd.videoID)
                    } catch {
                        guard !Task.isCancelled, playback === session.playback else { return }
                        session.playbackError = error.localizedDescription
                    }
                    if playback === session.playback { session.stop() }
                }
            }
            if session.playback?.playing != true {
                CinemaTheme.canvas
                if let stills, stills.range == longRange {
                    Image(nsImage: stills.long).resizable().scaledToFit()
                    Image(nsImage: stills.hd).resizable().scaledToFit()
                        .frame(width: width, height: height)
                        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
                        .mask(alignment: .trailing) { Rectangle().frame(width: width * (1 - split)) }
                }
            }
            HStack {
                tag("现在的长版")
                Spacer()
                if session.playback?.playing != true, frameError == nil,
                   stills == nil || (refreshing && showRefreshIndicator) {
                    Image(systemName: "progress.indicator")
                        .font(CinemaTheme.cardTitle())
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .symbolEffect(.rotate, options: .repeating, isActive: !reduceMotion)
                        .padding(5)
                        .background(CinemaTheme.canvas.opacity(0.8), in: Circle())
                        .accessibilityLabel("正在更新画面")
                }
                tag("高清版")
            }
            .padding(10)
            .frame(maxHeight: .infinity, alignment: .top)
            ZStack {
                Rectangle().frame(width: 2)
                Circle()
                    .frame(width: 28, height: 28)
                    .overlay {
                        if focused { Circle().strokeBorder(CinemaTheme.coral, lineWidth: 3) }
                    }
            }
            .foregroundStyle(CinemaTheme.inkPrimary)
            .frame(width: 32, height: height)
            .contentShape(Rectangle())
            .position(x: width * split, y: height / 2)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("hdFrame")).onChanged { event in
                focused = true
                split = min(0.97, max(0.03, event.location.x / max(1, width)))
            })
            .focusable(!session.showingExport)
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.leftArrow) { split = max(0.03, split - 0.03); return .handled }
            .onKeyPress(.rightArrow) { split = min(0.97, split + 0.03); return .handled }
            .accessibilityLabel("对比分割线")
            .accessibilityValue("长版 \(Int(split * 100))%")
            .onChange(of: session.showingExport, initial: true) { _, showing in
                focused = !showing
            }
            if let message = session.playbackError ?? frameError, session.playback == nil {
                VStack(spacing: 8) {
                    Text(message)
                    StudioPillButton(title: "重试") {
                        if session.playbackError != nil { session.togglePlay() } else { retry += 1 }
                    }
                }.padding(16).cinemaCard()
            }
        }
        .frame(width: width, height: height)
        .coordinateSpace(name: "hdFrame")
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
    }

    @ViewBuilder private func surface(_ side: StudioHDPlayback.Side) -> some View {
        if let path = side.libraryPath {
            MPVPlayerRepresentable(libraryPath: path, handle: side.handle) { _ in side.libraryPath = nil }
        } else if let player = side.avPlayer {
            AVKitFallbackPlayerView(player: player)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(CinemaTheme.caption()).foregroundStyle(CinemaTheme.inkPrimary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(CinemaTheme.canvas.opacity(0.8), in: Capsule())
    }

    private var zoomAnchor: Int64 {
        if position >= viewport.visibleStartMS && position <= viewport.visibleEndMS { return position }
        return viewport.visibleStartMS + viewport.visibleSpanMS / 2
    }

    private var transport: some View {
        HStack(spacing: 8) {
            StudioIconButton(systemImage: "backward.end.fill", label: "跳到段首") { session.seek(0) }
            StudioIconButton(systemImage: session.playback == nil ? "play.fill" : "pause.fill",
                             label: session.playback == nil ? "播放" : "暂停") { session.togglePlay() }
                .keyboardShortcut(session.showingExport ? nil : KeyboardShortcut(.space, modifiers: []))
            StudioIconButton(systemImage: "forward.end.fill", label: "跳到段尾") { session.seek(session.segment?.lengthMS ?? 0) }
            Text(StudioTimeFormatting.formatMilliseconds(ms: position))
            if session.playback?.playing == false { ProgressView().controlSize(.small) }
            Spacer()
            StudioIconButton(systemImage: "minus", label: "缩小时间轴", isDisabled: !viewport.isZoomedIn) {
                viewport.zoom(aroundAnchorMS: zoomAnchor, newSpanMS: viewport.visibleSpanMS * 3)
            }
            Slider(value: Binding(get: { viewport.zoomLevel }, set: { viewport.setZoomLevel($0, anchorMS: zoomAnchor) }), in: 0...1)
                .accessibilityLabel("时间轴缩放").frame(width: 120).tint(CinemaTheme.coral)
            StudioIconButton(systemImage: "plus", label: "放大时间轴", isDisabled: viewport.visibleSpanMS <= viewport.minSpanMS) {
                viewport.zoom(aroundAnchorMS: zoomAnchor, newSpanMS: viewport.visibleSpanMS / 3)
            }
            StudioPillButton(title: "全片", isDisabled: !viewport.isZoomedIn) { viewport.zoomToFitAll() }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
    }

    private var tracks: some View {
        HStack(spacing: 16) {
            VStack(spacing: 8) {
                Text("长版").frame(height: 40)
                Text("高清").frame(height: 40)
            }
            .foregroundStyle(CinemaTheme.inkSecondary)
            GeometryReader { geo in
                let width = geo.size.width
                VStack(spacing: 8) {
                    StudioHDFilmstrip(source: long, viewport: viewport, width: width, fps: fps)
                        .frame(height: 40)
                    ZStack(alignment: .leading) {
                        CinemaTheme.surfaceElevated
                        ForEach(session.segments.indices, id: \.self) { index in
                            let segment = session.segments[index]
                            let x = max(0, viewport.normalizedX(forMS: segment.longStartMS)) * width
                            let end = min(1, viewport.normalizedX(forMS: segment.longEndMS)) * width
                            if end > x {
                                segmentButton(segment, index: index, width: end - x).offset(x: x)
                            }
                        }
                    }
                    .frame(height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                }
                .overlay(alignment: .leading) {
                    Rectangle().fill(CinemaTheme.coral).frame(width: 2)
                        .offset(x: viewport.normalizedX(forMS: position) * width)
                        .allowsHitTesting(false)
                }
                .clipped()
            }
        }
        .frame(height: 88)
        .padding(.horizontal, 18).padding(.bottom, 16)
    }

    private func segmentButton(_ segment: EditHDSegment, index: Int, width: CGFloat) -> some View {
        let label = segment.needsReview ? "要看" : "已对上"
        let color = segment.needsReview ? CinemaTheme.crimson : CinemaTheme.emerald
        let shape = RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
        return Button { session.select(index) } label: {
            shape.fill(color.opacity(0.32))
                .overlay { if segment.needsReview && width >= 32 { Text(label).font(CinemaTheme.caption()) } }
                .overlay { shape.strokeBorder(session.selected == index ? CinemaTheme.inkPrimary : CinemaTheme.hairline, lineWidth: 1) }
                .frame(width: width, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(index + 1) 段，\(label)")
        .accessibilityAddTraits(session.selected == index ? .isSelected : [])
        .help("\(StudioTimeFormatting.formatClock(ms: segment.longStartMS)) · \(label)")
    }
}

private struct StudioHDFilmstrip: View {
    let source: EditSourceInfo
    let viewport: StudioTimelineViewport
    let width: CGFloat
    let fps: Double
    @Environment(AppState.self) private var appState
    @State private var image: CGImage?
    @State private var times: [Int64] = []
    @State private var error: String?
    @State private var retry = 0

    private var tileCount: Int {
        if viewport.visibleSpanMS <= 10_000 { return 40 }
        return StudioTimelineModel.filmstripTileCount(visibleSpanMS: viewport.visibleSpanMS, fps: fps,
            trackWidthPt: width, tileHeightPt: 40, displayAspectRatio: Double(source.displayWidth) / Double(source.displayHeight))
    }

    var body: some View {
        ZStack(alignment: .leading) {
            CinemaTheme.surfaceElevated
            if let image {
                if times.isEmpty {
                    Image(decorative: image, scale: 1).resizable()
                } else {
                    let tiles = StudioTimelineModel.exactFilmstripTilePlacements(frameTimesMS: times,
                        stripEndMS: viewport.visibleEndMS, viewport: viewport, trackWidth: width)
                    let tileWidth = image.width / times.count
                    ForEach(tiles, id: \.tileIndex) { tile in
                        if let slice = image.cropping(to: CGRect(x: tile.tileIndex * tileWidth, y: 0, width: tileWidth, height: image.height)) {
                            Image(decorative: slice, scale: 1).resizable()
                                .frame(width: tile.width, height: 40).offset(x: tile.x)
                        }
                    }
                }
            } else if let error {
                HStack {
                    Text(error).lineLimit(1)
                    StudioPillButton(title: "重试") { retry += 1 }
                }.padding(.horizontal, 8)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
        .task(id: [viewport.visibleStartMS, viewport.visibleEndMS, Int64(tileCount), Int64(retry)]) {
            error = nil
            image = nil
            do {
                try await Task.sleep(for: .milliseconds(140))
                let strip = try await appState.api.fetchVideoEditFilmstrip(videoID: source.videoID,
                    startMS: viewport.visibleStartMS, endMS: viewport.visibleEndMS, count: tileCount, width: 160)
                guard !Task.isCancelled else { return }
                guard strip.sourceVersion == source.sourceVersion else { throw APIError.networkError("来源已变化，请重新载入") }
                guard let data = Data(base64Encoded: strip.imageBase64), let picture = NSImage(data: data),
                      let cg = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw APIError.networkError("无法读取胶片")
                }
                times = strip.exact ? strip.frames.map(\.atMS) : []
                image = cg
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
