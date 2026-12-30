import AppKit
import SwiftUI

struct StudioTimelineView: View {
    @Bindable var session: StudioEditorSession

    @State private var dragStartMS: Int64?
    @State private var isRangeDragging: Bool = false
    @State private var activeDraggingEdge: StudioSelectedCutEdge?
    @State private var lastMagnification: CGFloat = 1.0

    var body: some View {
        VStack(spacing: 0) {
            transportBar
            timelineTrackArea
        }
        .background(CinemaTheme.canvas)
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
                Text(StudioTimeFormatting.formatFrameOrMilliseconds(ms: session.currentMS, catalog: session.frameCatalog))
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

            if session.model.viewport.isZoomedIn {
                StudioChipButton(title: "看全片") {
                    session.zoomToFitAll()
                }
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

    // MARK: - Overview Mapbar + Ruler + Filmstrip

    private var timelineTrackArea: some View {
        VStack(alignment: .leading, spacing: 5) {
            overviewMapBar
            timeRuler
            filmstripTrack
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 16)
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
                    ? StudioTimeFormatting.formatFrameOrMilliseconds(ms: ms, catalog: session.frameCatalog)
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
                // Base filmstrip mosaic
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

                // Removed intervals (hatched overlays + clickable to restore)
                ForEach(Array(session.model.removeRanges.enumerated()), id: \.offset) { idx, cut in
                    if cut.endMS >= vp.visibleStartMS && cut.startMS <= vp.visibleEndMS {
                        let x1 = CGFloat(max(0, min(1, vp.normalizedX(forMS: cut.startMS)))) * w
                        let x2 = CGFloat(max(0, min(1, vp.normalizedX(forMS: cut.endMS)))) * w
                        let segW = max(4, x2 - x1)
                        let isSel = session.selectedCutIndex == idx

                        ZStack {
                            HatchedRemovedPattern()
                                .frame(width: segW, height: h)
                                .overlay(
                                    Rectangle()
                                        .stroke(isSel ? CinemaTheme.coral : Color.white.opacity(0.22), lineWidth: isSel ? 2 : 1)
                                )
                        }
                        .frame(width: segW, height: h)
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

                // Base strip interaction (scrub or drag-select a range, or tap a removed range)
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let startFrac = max(0, min(1, value.startLocation.x / w))
                                let curFrac = max(0, min(1, value.location.x / w))
                                let aMS = vp.timeMS(forNormalizedX: Double(startFrac))
                                let bMS = vp.timeMS(forNormalizedX: Double(curFrac))

                                if dragStartMS == nil {
                                    dragStartMS = aMS
                                    session.selectedCropHandle = nil
                                    session.clearCutEdgeSelection()
                                    session.selectedCutIndex = nil
                                    session.pendingTimelineSelection = nil
                                }

                                let dragPx = abs(value.location.x - value.startLocation.x)
                                if dragPx > 6 || isRangeDragging {
                                    isRangeDragging = true
                                    let lo = min(aMS, bMS)
                                    let hi = max(aMS, bMS)
                                    if hi > lo {
                                        session.pendingTimelineSelection = StudioTimeRange(startMS: lo, endMS: hi)
                                    }
                                    session.seek(toMS: bMS, immediateFrame: false)
                                }
                            }
                            .onEnded { value in
                                defer {
                                    dragStartMS = nil
                                    isRangeDragging = false
                                }
                                let clickFrac = max(0, min(1, value.location.x / w))
                                let clickMS = vp.timeMS(forNormalizedX: Double(clickFrac))

                                if !isRangeDragging {
                                    // Check if user tapped inside an existing removed range
                                    if let cutIdx = session.model.removeRanges.firstIndex(where: { clickMS >= $0.startMS && clickMS < $0.endMS }) {
                                        session.selectedCutIndex = cutIdx
                                    } else {
                                        session.selectedCutIndex = nil
                                    }
                                    session.seek(toMS: clickMS, immediateFrame: true)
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

                // Playhead needle
                let headNorm = vp.normalizedX(forMS: session.currentMS)
                if headNorm >= 0 && headNorm <= 1 {
                    let hx = CGFloat(headNorm) * w
                    ZStack(alignment: .top) {
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 2, height: h + 12)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .frame(width: 12, height: 9)
                            .offset(y: -3)
                    }
                    .offset(x: hx - 6, y: -6)
                    .allowsHitTesting(false)
                }

                // Floating popover for pending drag selection ("去掉这段 / 只留这段")
                if let pick = session.pendingTimelineSelection, !isRangeDragging {
                    let midMS = (pick.startMS + pick.endMS) / 2
                    let midX = CGFloat(max(0.12, min(0.88, vp.normalizedX(forMS: midMS)))) * w
                    floatingActionPill(centerX: midX, stripWidth: w) {
                        Button("去掉这段") {
                            session.addCutRange(pick)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.coral)
                        .clipShape(Capsule())

                        Button("只留这段") {
                            session.keepOnlyRange(pick)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                }

                // Floating popover for selected removed range ("恢复这段")
                if let selIdx = session.selectedCutIndex,
                   session.model.removeRanges.indices.contains(selIdx) {
                    let cut = session.model.removeRanges[selIdx]
                    let midMS = (cut.startMS + cut.endMS) / 2
                    let midX = CGFloat(max(0.1, min(0.9, vp.normalizedX(forMS: midMS)))) * w
                    floatingActionPill(centerX: midX, stripWidth: w) {
                        Button("恢复这段") {
                            session.restoreCut(at: selIdx)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                    }
                }

                // Scroll wheel (⌘ + scroll to zoom; scroll to pan)
                TimelineWheelInterceptor(
                    onZoom: { deltaY, frac in
                        let factor = exp(deltaY * 0.015)
                        let anchorMS = vp.timeMS(forNormalizedX: frac)
                        session.zoomAround(anchorMS: anchorMS, factor: factor, anchorFraction: frac)
                    },
                    onPan: { deltaPx in
                        let deltaMS = Int64((deltaPx / Double(w) * Double(vp.visibleSpanMS)).rounded())
                        session.panViewport(deltaMS: deltaMS)
                    }
                )
            }
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        let delta = value / max(0.01, lastMagnification)
                        lastMagnification = value
                        let anchor = (session.currentMS >= vp.visibleStartMS && session.currentMS <= vp.visibleEndMS)
                            ? session.currentMS
                            : (vp.visibleStartMS + vp.visibleEndMS) / 2
                        session.zoomAround(anchorMS: anchor, factor: 1.0 / Double(delta), anchorFraction: 0.5)
                    }
                    .onEnded { _ in
                        lastMagnification = 1.0
                    }
            )
        }
        .frame(height: 66)
    }

    @ViewBuilder
    private func filmstripBackground(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color(red: 0.08, green: 0.09, blue: 0.12)
            if let img = session.filmstrip?.image {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: width, height: height)
            } else {
                HStack(spacing: 1) {
                    ForEach(0..<12, id: \.self) { _ in
                        Rectangle()
                            .fill(Color.white.opacity(0.04))
                    }
                }
            }
        }
        .frame(width: width, height: height)
    }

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
        .offset(x: x - 9, y: -4)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if activeDraggingEdge != edge {
                        activeDraggingEdge = edge
                        session.beginCutEdgeDrag(cutIndex: cutIndex, isEnd: isEnd)
                    }
                    let moved = abs(value.translation.width) > 2
                    if moved {
                        let frac = max(0, min(1, value.location.x / stripWidth))
                        let targetMS = vp.timeMS(forNormalizedX: Double(frac))
                        session.updateCutEdgeDrag(toMS: targetMS)
                    }
                }
                .onEnded { value in
                    let moved = abs(value.translation.width) > 2
                    activeDraggingEdge = nil
                    if moved {
                        session.endCutEdgeDrag()
                    } else {
                        session.selectCutEdge(cutIndex: cutIndex, isEnd: isEnd)
                    }
                }
        )
    }

    private func floatingActionPill<Content: View>(
        centerX: CGFloat,
        stripWidth: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 4) {
            content()
        }
        .padding(5)
        .background(CinemaTheme.surfaceHighlight)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 12, y: 4)
        .position(x: max(92, min(stripWidth - 92, centerX)), y: -22)
        .zIndex(10)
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

// MARK: - Scroll Wheel Interceptor (⌘+Scroll Zoom, Horizontal/Vertical Pan)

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
