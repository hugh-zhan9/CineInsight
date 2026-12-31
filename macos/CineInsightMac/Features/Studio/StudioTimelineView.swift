import AppKit
import SwiftUI

struct StudioTimelineView: View {
    @Bindable var session: StudioEditorSession

    @State private var dragStartMS: Int64?
    @State private var isRangeDragging: Bool = false
    @State private var activeDraggingEdge: StudioSelectedCutEdge?
    @State private var cutEdgeDragStartedMoving: Bool = false
    @State private var lastMagnification: CGFloat = 1.0
    @State private var trackWidth: CGFloat = 800

    // Edge auto-pan state during zoomed-in drags (Rule B.11)
    @State private var dragPointerX: CGFloat = 0
    @State private var edgeAutoPanTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            transportBar
            timelineTrackArea
        }
        .background(CinemaTheme.canvas)
        .onDisappear {
            stopEdgeAutoPan()
        }
    }

    // MARK: - Transport & Zoom Bar

    private var transportBar: some View {
        HStack(spacing: 6) {
            StudioIconButton(systemImage: "backward.frame.fill", label: "上一帧") {
                session.stepFrame(direction: -1)
            }

            StudioIconButton(
                systemImage: session.player.isPlaying ? "pause.fill" : "play.fill",
                label: session.player.isPlaying ? "暂停" : "播放"
            ) {
                session.togglePlay()
            }

            StudioIconButton(systemImage: "forward.frame.fill", label: "下一帧") {
                session.stepFrame(direction: 1)
            }

            HStack(spacing: 4) {
                Text(StudioTimeFormatting.formatMilliseconds(ms: session.currentMS))
                    .font(CinemaTheme.metadata(12.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Text("/ \(StudioTimeFormatting.formatClock(ms: session.model.durationMS))")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .padding(.leading, 4)

            Spacer(minLength: 12)

            StudioIconButton(systemImage: "minus", label: "缩小时间轴", isDisabled: !session.model.viewport.isZoomedIn, size: 28) {
                session.zoomOut()
            }

            Slider(
                value: Binding(
                    get: { session.model.viewport.zoomLevel },
                    set: { session.setZoomLevel($0) }
                ),
                in: 0...1
            )
            .frame(width: 126)
            .tint(CinemaTheme.inkPrimary)
            .accessibilityLabel("时间轴缩放")

            StudioIconButton(systemImage: "plus", label: "放大时间轴", size: 28) {
                session.zoomIn()
            }

            // Item 5: Always keep '看全片' in layout (dimmed/disabled when unzoomed) so '+', slider, '−' never shift
            StudioChipButton(
                title: "看全片",
                isDisabled: !session.model.viewport.isZoomedIn
            ) {
                session.zoomToFitAll()
            }

            StudioChipButton(title: "看剪后效果", active: session.previewResultOnly) {
                session.selectedCropHandle = nil
                session.clearCutEdgeSelection()
                session.previewResultOnly.toggle()
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
        .overlay(alignment: .top) {
            Rectangle().fill(CinemaTheme.hairline).frame(height: 1)
        }
    }

    // MARK: - Overview Mapbar + Ruler + Filmstrip + Top-Level Floating Popover (Rule D.14)

    private var timelineTrackArea: some View {
        ZStack(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 5) {
                overviewMapBar
                timeRuler
                filmstripTrack
            }

            // Floating popovers sit ABOVE overviewMapBar and timeRuler inside timelineTrackArea's bounds
            // so hitTest reaches them cleanly and neither timeRuler nor the 66pt strip clips or covers them.
            floatingPopoversOverlay
                .zIndex(30)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    @ViewBuilder
    private var floatingPopoversOverlay: some View {
        let vp = session.model.viewport
        let w = max(1, trackWidth)

        if let pick = session.pendingTimelineSelection, !isRangeDragging {
            let midMS = (pick.startMS + pick.endMS) / 2
            let rawX = CGFloat(max(0.08, min(0.92, vp.normalizedX(forMS: midMS)))) * w
            let pillHalfW: CGFloat = 92
            let clampedX = max(pillHalfW, min(w - pillHalfW, rawX))

            HStack(spacing: 4) {
                Button {
                    session.addCutRange(pick)
                } label: {
                    Text("去掉这段")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.coral)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio.timeline.cutRange")

                Button {
                    session.keepOnlyRange(pick)
                } label: {
                    Text("只留这段")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio.timeline.keepOnly")
            }
            .padding(5)
            .background(CinemaTheme.surfaceHighlight)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.45), radius: 12, y: 4)
            .offset(x: clampedX - pillHalfW, y: -70)
        } else if let selIdx = session.selectedCutIndex,
                  session.model.removeRanges.indices.contains(selIdx) {
            let cut = session.model.removeRanges[selIdx]
            let midMS = (cut.startMS + cut.endMS) / 2
            let rawX = CGFloat(max(0.08, min(0.92, vp.normalizedX(forMS: midMS)))) * w
            let pillHalfW: CGFloat = 46
            let clampedX = max(pillHalfW, min(w - pillHalfW, rawX))

            HStack(spacing: 4) {
                Button {
                    session.restoreCut(at: selIdx)
                } label: {
                    Text("恢复这段")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio.timeline.restoreRange")
            }
            .padding(5)
            .background(CinemaTheme.surfaceHighlight)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.45), radius: 12, y: 4)
            .offset(x: clampedX - pillHalfW, y: -70)
        }
    }

    private var overviewMapBar: some View {
        GeometryReader { geo in
            let dur = Double(max(1, session.model.durationMS))
            let vp = session.model.viewport
            let vpX = CGFloat(Double(vp.visibleStartMS) / dur) * geo.size.width
            let vpW = max(10, CGFloat(Double(vp.visibleSpanMS) / dur) * geo.size.width)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CinemaTheme.surfaceElevated)

                ForEach(Array(session.model.removeRanges.enumerated()), id: \.offset) { _, cut in
                    let x = CGFloat(Double(cut.startMS) / dur) * geo.size.width
                    let w = max(2, CGFloat(Double(cut.durationMS) / dur) * geo.size.width)
                    Rectangle()
                        .fill(CinemaTheme.coral.opacity(0.55))
                        .frame(width: w, height: geo.size.height)
                        .offset(x: x)
                }

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CinemaTheme.inkPrimary.opacity(0.14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(CinemaTheme.inkPrimary, lineWidth: 1.5)
                    )
                    .frame(width: vpW, height: geo.size.height)
                    .offset(x: vpX)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let frac = max(0, min(1, value.location.x / max(1, geo.size.width)))
                        let centerMS = Int64((Double(frac) * dur).rounded())
                        session.panViewportToCenter(centerMS)
                    }
            )
        }
        .frame(height: 12)
        .accessibilityLabel("全片总览条")
    }

    private var timeRuler: some View {
        let vp = session.model.viewport
        let ticks: [Double] = [0, 0.25, 0.5, 0.75, 1.0]
        let showDetailed = vp.visibleSpanMS < 60_000

        return HStack(spacing: 0) {
            ForEach(Array(ticks.enumerated()), id: \.offset) { idx, frac in
                let ms = vp.visibleStartMS + Int64((Double(vp.visibleSpanMS) * frac).rounded())
                let text = showDetailed
                    ? StudioTimeFormatting.formatMilliseconds(ms: ms)
                    : StudioTimeFormatting.formatClock(ms: ms)

                Text(text)
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: idx == 0 ? .leading : (idx == ticks.count - 1 ? .trailing : .center))
            }
        }
        .frame(height: 16)
    }

    private var filmstripTrack: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height
            let vp = session.model.viewport

            ZStack(alignment: .topLeading) {
                // Base filmstrip placed accurately on its own time span / real frame timestamps (Rule B.10)
                filmstripBackground(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))

                // Suggested intro / outro dashed white markers
                ForEach(session.activeSuggestions) { sug in
                    if sug.endMS > vp.visibleStartMS && sug.startMS < vp.visibleEndMS {
                        let x1 = CGFloat(max(0, min(1, vp.normalizedX(forMS: sug.startMS)))) * w
                        let x2 = CGFloat(max(0, min(1, vp.normalizedX(forMS: sug.endMS)))) * w
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.black.opacity(0.32))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            )
                            .frame(width: max(4, x2 - x1), height: h)
                            .offset(x: x1)
                            .allowsHitTesting(false)
                    }
                }

                // Removed intervals
                ForEach(Array(session.model.removeRanges.enumerated()), id: \.offset) { idx, cut in
                    if cut.endMS >= vp.visibleStartMS && cut.startMS <= vp.visibleEndMS {
                        let x1 = CGFloat(max(0, min(1, vp.normalizedX(forMS: cut.startMS)))) * w
                        let x2 = CGFloat(max(0, min(1, vp.normalizedX(forMS: cut.endMS)))) * w
                        let segW = max(4, x2 - x1)
                        let isSel = session.selectedCutIndex == idx

                        HatchedRemovedPattern()
                            .frame(width: segW, height: h)
                            .overlay(
                                Rectangle()
                                    .stroke(isSel ? CinemaTheme.coral : Color.white.opacity(0.22), lineWidth: isSel ? 2 : 1)
                            )
                            .offset(x: x1)
                            .allowsHitTesting(false)
                    }
                }

                // Pending drag selection rectangle
                if let pick = session.pendingTimelineSelection,
                   pick.endMS >= vp.visibleStartMS && pick.startMS <= vp.visibleEndMS {
                    let x1 = CGFloat(max(0, min(1, vp.normalizedX(forMS: pick.startMS)))) * w
                    let x2 = CGFloat(max(0, min(1, vp.normalizedX(forMS: pick.endMS)))) * w
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(CinemaTheme.coral.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(CinemaTheme.coral, lineWidth: 2)
                        )
                        .frame(width: max(4, x2 - x1), height: h)
                        .offset(x: x1)
                        .allowsHitTesting(false)
                }

                // Base strip interaction (scrub or drag-select with edge auto-pan, Rule B.11 & B.7)
                Color.clear
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("studio.timeline.stripInteraction")
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragPointerX = value.location.x
                                let liveVP = session.model.viewport
                                let curFrac = max(0, min(1, value.location.x / w))
                                let bMS = liveVP.timeMS(forNormalizedX: Double(curFrac))

                                if dragStartMS == nil {
                                    let startFrac = max(0, min(1, value.startLocation.x / w))
                                    dragStartMS = liveVP.timeMS(forNormalizedX: Double(startFrac))
                                    session.selectedCropHandle = nil
                                    session.clearCutEdgeSelection()
                                    session.selectedCutIndex = nil
                                    session.pendingTimelineSelection = nil
                                }

                                let dragPx = abs(value.location.x - value.startLocation.x)
                                if dragPx > 6 || isRangeDragging {
                                    isRangeDragging = true
                                    startEdgeAutoPanIfNeeded(isCutEdge: false)
                                    let aMS = dragStartMS ?? bMS
                                    let lo = min(aMS, bMS)
                                    let hi = max(aMS, bMS)
                                    if hi > lo {
                                        session.pendingTimelineSelection = StudioTimeRange(startMS: lo, endMS: hi)
                                    }
                                    session.seek(toMS: bMS, fetchStill: false)
                                }
                            }
                            .onEnded { value in
                                stopEdgeAutoPan()
                                let wasDraggingRange = isRangeDragging
                                defer {
                                    dragStartMS = nil
                                    isRangeDragging = false
                                }
                                let liveVP = session.model.viewport
                                let clickFrac = max(0, min(1, value.location.x / w))
                                let clickMS = liveVP.timeMS(forNormalizedX: Double(clickFrac))

                                if !wasDraggingRange {
                                    if let cutIdx = session.model.removeRanges.firstIndex(where: { clickMS >= $0.startMS && clickMS < $0.endMS }) {
                                        session.selectedCutIndex = cutIdx
                                    } else {
                                        session.selectedCutIndex = nil
                                    }
                                    session.seek(toMS: clickMS, fetchStill: true)
                                } else {
                                    // Rule B.7: fetch paused still only after drag ends
                                    session.requestPausedStillFrame(atMS: session.currentMS)
                                }
                            }
                    )

                // Draggable white cut-edge bars on interior boundaries
                ForEach(Array(session.model.removeRanges.enumerated()), id: \.offset) { idx, cut in
                    if cut.startMS > 0 && cut.startMS < session.model.durationMS &&
                        cut.startMS >= vp.visibleStartMS && cut.startMS <= vp.visibleEndMS {
                        cutEdgeHandle(cutIndex: idx, isEnd: false, ms: cut.startMS, stripWidth: w, stripHeight: h)
                    }
                    if cut.endMS > 0 && cut.endMS < session.model.durationMS &&
                        cut.endMS >= vp.visibleStartMS && cut.endMS <= vp.visibleEndMS {
                        cutEdgeHandle(cutIndex: idx, isEnd: true, ms: cut.endMS, stripWidth: w, stripHeight: h)
                    }
                }

                // Playhead needle (Item 9: white fill with dark outline so protruding top/bottom stay visible in light & dark modes)
                let headNorm = vp.normalizedX(forMS: session.currentMS)
                if headNorm >= 0 && headNorm <= 1 {
                    let hx = CGFloat(headNorm) * w
                    ZStack(alignment: .top) {
                        Rectangle()
                            .fill(Color.white)
                            .overlay(
                                Rectangle()
                                    .stroke(Color.black.opacity(0.65), lineWidth: 1)
                            )
                            .frame(width: 3, height: h + 12)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .stroke(Color.black.opacity(0.65), lineWidth: 1)
                            )
                            .frame(width: 12, height: 9)
                            .offset(y: -3)
                    }
                    .frame(width: 12, height: h, alignment: .top)
                    .offset(x: hx - 6, y: -4)
                    .allowsHitTesting(false)
                }

                // Scroll wheel interceptor (Rule D.13: hitTest returns nil, never blocks clicks/drags/buttons)
                TimelineWheelInterceptor(
                    onZoom: { deltaY, frac in
                        let liveVP = session.model.viewport
                        let factor = exp(deltaY * 0.015)
                        let anchorMS = liveVP.timeMS(forNormalizedX: frac)
                        session.zoomAround(anchorMS: anchorMS, factor: factor, anchorFraction: frac)
                    },
                    onPan: { deltaPx in
                        let liveVP = session.model.viewport
                        let deltaMS = Int64((deltaPx / Double(w) * Double(liveVP.visibleSpanMS)).rounded())
                        session.panViewport(deltaMS: deltaMS)
                    }
                )
                .frame(width: w, height: h)
            }
            .coordinateSpace(name: "studioFilmstripTrack")
            .onAppear {
                trackWidth = w
                session.updateTimelineTrackWidth(Double(w))
            }
            .onChange(of: geo.size.width) { _, newW in
                trackWidth = max(1, newW)
                session.updateTimelineTrackWidth(Double(newW))
            }
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        let delta = value / max(0.01, lastMagnification)
                        lastMagnification = value
                        let liveVP = session.model.viewport
                        let anchor = (session.currentMS >= liveVP.visibleStartMS && session.currentMS <= liveVP.visibleEndMS)
                            ? session.currentMS
                            : (liveVP.visibleStartMS + liveVP.visibleEndMS) / 2
                        session.zoomAround(anchorMS: anchor, factor: 1.0 / Double(delta), anchorFraction: 0.5)
                    }
                    .onEnded { _ in
                        lastMagnification = 1.0
                    }
            )
        }
        .frame(height: 66)
    }

    // MARK: - Accurate Filmstrip Rendering (Rule B.10)

    @ViewBuilder
    private func filmstripBackground(width: CGFloat, height: CGFloat) -> some View {
        let vp = session.model.viewport
        ZStack(alignment: .topLeading) {
            Color(red: 0.08, green: 0.09, blue: 0.12)

            if let strip = session.filmstrip, let img = strip.image {
                if strip.exact,
                   !strip.frames.isEmpty,
                   let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let placements = StudioTimelineModel.exactFilmstripTilePlacements(
                        frameTimesMS: strip.frames.map(\.atMS),
                        stripEndMS: strip.endMS,
                        viewport: vp,
                        trackWidth: Double(width)
                    )
                    let count = strip.frames.count
                    let tilePxW = max(1, cg.width / max(1, count))
                    let tilePxH = cg.height

                    ForEach(placements, id: \.tileIndex) { p in
                        let srcX = p.tileIndex * tilePxW
                        let clampedW = min(tilePxW, max(0, cg.width - srcX))
                        if clampedW > 0,
                           let slice = cg.cropping(to: CGRect(x: srcX, y: 0, width: clampedW, height: tilePxH)) {
                            Image(decorative: slice, scale: 1.0)
                                .resizable()
                                .interpolation(.medium)
                                .frame(width: CGFloat(p.width), height: height)
                                .overlay(alignment: .trailing) {
                                    Rectangle()
                                        .fill(Color.black.opacity(0.45))
                                        .frame(width: 0.5)
                                }
                                .offset(x: CGFloat(p.x))
                        }
                    }
                } else if let box = StudioTimelineModel.filmstripCoverageBox(
                    stripStartMS: strip.startMS,
                    stripEndMS: strip.endMS,
                    viewport: vp,
                    trackWidth: Double(width)
                ) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: CGFloat(box.width), height: height)
                        .offset(x: CGFloat(box.x))
                }
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }

    // MARK: - Cut-Edge Handle with Edge Auto-Pan (Rule B.11)

    private func cutEdgeHandle(
        cutIndex: Int,
        isEnd: Bool,
        ms: Int64,
        stripWidth: CGFloat,
        stripHeight: CGFloat
    ) -> some View {
        let vp = session.model.viewport
        let x = CGFloat(vp.normalizedX(forMS: ms)) * stripWidth
        let edge = StudioSelectedCutEdge(cutIndex: cutIndex, isEnd: isEnd)
        let isSelected = session.selectedCutEdge == edge

        return ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(isSelected ? CinemaTheme.coralBright : Color.white)
                .frame(width: 4, height: stripHeight + 8)
                .shadow(color: Color.black.opacity(0.5), radius: 2, y: 1)
        }
        .frame(width: 18, height: stripHeight + 8)
        .contentShape(Rectangle())
        .accessibilityIdentifier("studio.timeline.cutEdge.\(cutIndex).\(isEnd ? "end" : "start")")
        .offset(x: x - 9, y: -4)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("studioFilmstripTrack"))
                .onChanged { value in
                    if activeDraggingEdge != edge {
                        activeDraggingEdge = edge
                        cutEdgeDragStartedMoving = false
                        session.beginCutEdgeDrag(cutIndex: cutIndex, isEnd: isEnd)
                    }
                    if !cutEdgeDragStartedMoving && abs(value.translation.width) > 2 {
                        cutEdgeDragStartedMoving = true
                    }
                    if cutEdgeDragStartedMoving {
                        let trackX = value.location.x
                        dragPointerX = trackX
                        startEdgeAutoPanIfNeeded(isCutEdge: true)
                        let liveVP = session.model.viewport
                        let frac = max(0, min(1, trackX / stripWidth))
                        let targetMS = liveVP.timeMS(forNormalizedX: Double(frac))
                        session.updateCutEdgeDrag(toMS: targetMS)
                    }
                }
                .onEnded { _ in
                    stopEdgeAutoPan()
                    activeDraggingEdge = nil
                    cutEdgeDragStartedMoving = false
                    if session.endCutEdgeDrag() == .unchanged {
                        session.cancelCutEdgeDragWithoutChange()
                        session.selectCutEdge(cutIndex: cutIndex, isEnd: isEnd)
                    }
                }
        )
    }

    // MARK: - Edge Auto-Pan Timer (Rule B.11)

    private func startEdgeAutoPanIfNeeded(isCutEdge: Bool) {
        guard edgeAutoPanTask == nil else { return }
        edgeAutoPanTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled else { break }
                guard (isCutEdge && activeDraggingEdge != nil) || (!isCutEdge && isRangeDragging) else { break }

                let w = Double(max(1, trackWidth))
                let delta = StudioTimelineModel.edgeAutoPanDeltaMS(
                    pointerX: Double(dragPointerX),
                    trackWidth: w,
                    visibleSpanMS: session.model.viewport.visibleSpanMS
                )
                guard delta != 0 else { continue }
                session.panViewport(deltaMS: delta)

                let liveVP = session.model.viewport
                let clampedFrac = max(0, min(1, Double(dragPointerX) / w))
                let nextMS = liveVP.timeMS(forNormalizedX: clampedFrac)

                if isCutEdge {
                    session.updateCutEdgeDrag(toMS: nextMS)
                } else if let aMS = dragStartMS {
                    let lo = min(aMS, nextMS)
                    let hi = max(aMS, nextMS)
                    if hi > lo {
                        session.pendingTimelineSelection = StudioTimeRange(startMS: lo, endMS: hi)
                    }
                    session.seek(toMS: nextMS, fetchStill: false)
                }
            }
            edgeAutoPanTask = nil
        }
    }

    private func stopEdgeAutoPan() {
        edgeAutoPanTask?.cancel()
        edgeAutoPanTask = nil
    }
}

// MARK: - Diagonal Hatch Overlay for Removed Segments

private struct HatchedRemovedPattern: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.04, green: 0.045, blue: 0.06).opacity(0.86)))
            var path = Path()
            let step: CGFloat = 12
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += step
            }
            ctx.stroke(path, with: .color(Color.white.opacity(0.16)), lineWidth: 4)
        }
        .clipped()
    }
}

// MARK: - Scroll Wheel Interceptor (Rule D.13: hitTest returns nil so mouse clicks/drags never get blocked)

private struct TimelineWheelInterceptor: NSViewRepresentable {
    let onZoom: (Double, Double) -> Void
    let onPan: (Double) -> Void

    func makeNSView(context: Context) -> WheelCaptureNSView {
        let view = WheelCaptureNSView()
        view.onZoom = onZoom
        view.onPan = onPan
        return view
    }

    func updateNSView(_ nsView: WheelCaptureNSView, context: Context) {
        nsView.onZoom = onZoom
        nsView.onPan = onPan
    }

    final class WheelCaptureNSView: NSView {
        var onZoom: ((Double, Double) -> Void)?
        var onPan: ((Double) -> Void)?
        private var monitor: Any?

        override var acceptsFirstResponder: Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installMonitorIfNeeded()
        }

        override func removeFromSuperview() {
            removeMonitor()
            super.removeFromSuperview()
        }

        deinit {
            removeMonitor()
        }

        private func installMonitorIfNeeded() {
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let win = self.window, event.window === win else { return event }
                let localPoint = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(localPoint) else { return event }

                let width = max(1.0, Double(self.bounds.width))
                let frac = max(0.0, min(1.0, Double(localPoint.x) / width))
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

                if flags.contains(.command) || flags.contains(.control) {
                    let dy = Double(event.scrollingDeltaY)
                    if abs(dy) > 0.01 {
                        self.onZoom?(-dy, frac)
                        return nil
                    }
                } else {
                    let dx = abs(event.scrollingDeltaX) > 0.01 ? Double(-event.scrollingDeltaX) : Double(-event.scrollingDeltaY)
                    if abs(dx) > 0.01 {
                        self.onPan?(dx)
                        return nil
                    }
                }
                return event
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}
