import AppKit
import SwiftUI

struct StudioCanvasStageView: View {
    @Bindable var session: StudioEditorSession

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragBaseRect: StudioCropRect?
    @State private var activeDragHandle: StudioCropHandle?
    @State private var isMovingBody: Bool = false

    private let stageBackground = Color(red: 0.031, green: 0.035, blue: 0.047) // #08090C fixed dark cinema stage

    var body: some View {
        GeometryReader { stageGeo in
            let fitted = StudioTimelineModel.fittedVideoFrame(
                containerWidth: max(1, stageGeo.size.width - 36),
                containerHeight: max(1, stageGeo.size.height - 36),
                displayWidth: session.model.displayWidth,
                displayHeight: session.model.displayHeight
            )
            let originX = 18.0 + fitted.x
            let originY = 18.0 + fitted.y

            ZStack(alignment: .topLeading) {
                stageBackground
                    .contentShape(Rectangle())
                    .onTapGesture {
                        session.selectCropHandle(nil)
                        session.clearCutEdgeSelection()
                    }

                // Video + original-resolution still frame + crop overlay strictly aligned to display_width / display_height
                ZStack(alignment: .topLeading) {
                    videoSurfaceLayer(width: fitted.width, height: fitted.height)

                    cropOverlayLayer(frameWidth: fitted.width, frameHeight: fitted.height)
                }
                .frame(width: fitted.width, height: fitted.height)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                .offset(x: originX, y: originY)

                // Pixel-exact 8x magnified loupe (Rule B.6)
                if let handle = activeDragHandle ?? session.selectedCropHandle,
                   !session.previewResultOnly,
                   session.selectedCutEdge == nil {
                    cropLoupeOverlay(
                        handle: handle,
                        stageSize: stageGeo.size,
                        videoOrigin: CGPoint(x: originX, y: originY),
                        videoSize: CGSize(width: fitted.width, height: fitted.height)
                    )
                }

                // Cut-edge side-by-side frame pair
                if let edge = session.selectedCutEdge,
                   session.model.removeRanges.indices.contains(edge.cutIndex) {
                    VStack {
                        Spacer()
                        cutEdgePairOverlay(edge: edge)
                            .padding(.bottom, 14)
                    }
                    .frame(width: stageGeo.size.width, height: stageGeo.size.height)
                }

                // Playback error notice
                if let err = session.player.playbackError, !err.isEmpty {
                    VStack {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CinemaTheme.coralBright)
                            Text(err)
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(Color.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.75))
                        .clipShape(Capsule())
                        .padding(.top, 12)
                        Spacer()
                    }
                    .frame(width: stageGeo.size.width)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Video & Paused Still Frame Layer

    @ViewBuilder
    private func videoSurfaceLayer(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            Color.black

            if let libPath = session.player.libraryPath, !session.player.useAVKitFallback {
                MPVPlayerRepresentable(libraryPath: libPath, handle: session.player.mpvHandle) { err in
                    session.player.fallbackToAVKit(reason: err)
                }
                .allowsHitTesting(false)
            } else if let avPlayer = session.player.avPlayer {
                AVKitFallbackPlayerView(player: avPlayer)
                    .allowsHitTesting(false)
            }

            // Rule 1: Only overlay paused still image when pausedStillMS matches currentMS;
            // during dragging/scrubbing/stepping expose live player frames underneath.
            if !session.player.isPlaying, let still = session.currentStillImage {
                Image(nsImage: still)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: width, height: height)
                    .brightness(session.brightenDark ? 0.24 : 0)
                    .contrast(session.brightenDark ? 1.16 : 1.0)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height)
        .brightness(session.player.isPlaying && session.brightenDark ? 0.24 : 0)
        .contrast(session.player.isPlaying && session.brightenDark ? 1.16 : 1.0)
    }

    // MARK: - Crop Box Overlay

    private func cropOverlayLayer(frameWidth: CGFloat, frameHeight: CGFloat) -> some View {
        let dispW = CGFloat(max(2, session.model.displayWidth))
        let dispH = CGFloat(max(2, session.model.displayHeight))
        let rect = session.model.cropRect

        let scaleX = frameWidth / dispW
        let scaleY = frameHeight / dispH
        let boxX = CGFloat(rect.x) * scaleX
        let boxY = CGFloat(rect.y) * scaleY
        let boxW = max(4, CGFloat(rect.width) * scaleX)
        let boxH = max(4, CGFloat(rect.height) * scaleY)

        return ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let full = Path(CGRect(origin: .zero, size: size))
                let cutout = Path(CGRect(x: boxX, y: boxY, width: boxW, height: boxH))
                var mask = full
                mask.addPath(cutout)
                ctx.fill(
                    mask,
                    with: .color(session.previewResultOnly ? stageBackground : Color.black.opacity(0.56)),
                    style: FillStyle(eoFill: true)
                )
            }
            .allowsHitTesting(false)

            if !session.previewResultOnly {
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .overlay(
                        Rectangle()
                            .stroke(Color.white, lineWidth: 1.5)
                    )
                    .frame(width: boxW, height: boxH)
                    .offset(x: boxX, y: boxY)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                if !isMovingBody {
                                    isMovingBody = true
                                    dragBaseRect = session.model.cropRect
                                    session.beginCropGesture(handle: nil)
                                }
                                guard let base = dragBaseRect else { return }
                                let dx = Int((value.translation.width / max(0.0001, scaleX)).rounded())
                                let dy = Int((value.translation.height / max(0.0001, scaleY)).rounded())
                                session.updateCropMove(from: base, deltaX: dx, deltaY: dy)
                            }
                            .onEnded { _ in
                                isMovingBody = false
                                dragBaseRect = nil
                                session.endCropGesture()
                            }
                    )

                edgeHandle(.left, x: boxX, y: boxY + 12, width: 16, height: max(12, boxH - 24), scaleX: scaleX, scaleY: scaleY)
                edgeHandle(.right, x: boxX + boxW, y: boxY + 12, width: 16, height: max(12, boxH - 24), scaleX: scaleX, scaleY: scaleY)
                edgeHandle(.top, x: boxX + 12, y: boxY, width: max(12, boxW - 24), height: 16, scaleX: scaleX, scaleY: scaleY)
                edgeHandle(.bottom, x: boxX + 12, y: boxY + boxH, width: max(12, boxW - 24), height: 16, scaleX: scaleX, scaleY: scaleY)

                cornerHandle(.topLeft, x: boxX, y: boxY, scaleX: scaleX, scaleY: scaleY)
                cornerHandle(.topRight, x: boxX + boxW, y: boxY, scaleX: scaleX, scaleY: scaleY)
                cornerHandle(.bottomLeft, x: boxX, y: boxY + boxH, scaleX: scaleX, scaleY: scaleY)
                cornerHandle(.bottomRight, x: boxX + boxW, y: boxY + boxH, scaleX: scaleX, scaleY: scaleY)
            }
        }
        .frame(width: frameWidth, height: frameHeight)
    }

    private func edgeHandle(
        _ handle: StudioCropHandle,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> some View {
        let isVertical = (handle == .left || handle == .right)
        let isActive = (activeDragHandle ?? session.selectedCropHandle) == handle

        return ZStack {
            Color.clear
            if isActive {
                Rectangle()
                    .fill(CinemaTheme.coralBright)
                    .frame(width: isVertical ? 2.5 : width + 24, height: isVertical ? height + 24 : 2.5)
            }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .offset(x: isVertical ? x - width / 2 : x, y: isVertical ? y : y - height / 2)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if activeDragHandle != handle {
                        activeDragHandle = handle
                        dragBaseRect = session.model.cropRect
                        session.beginCropGesture(handle: handle)
                    }
                    guard let base = dragBaseRect else { return }
                    let dx = Int((value.translation.width / max(0.0001, scaleX)).rounded())
                    let dy = Int((value.translation.height / max(0.0001, scaleY)).rounded())
                    if abs(dx) > 0 || abs(dy) > 0 {
                        session.updateCropResize(from: base, handle: handle, deltaX: dx, deltaY: dy)
                    }
                }
                .onEnded { value in
                    let moved = hypot(value.translation.width, value.translation.height) > 1.5
                    activeDragHandle = nil
                    dragBaseRect = nil
                    if moved {
                        session.endCropGesture()
                    } else {
                        session.cancelCropGestureWithoutChange()
                        session.selectCropHandle(handle)
                    }
                }
        )
    }

    private func cornerHandle(
        _ handle: StudioCropHandle,
        x: CGFloat,
        y: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> some View {
        let isActive = (activeDragHandle ?? session.selectedCropHandle) == handle

        return RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(isActive ? CinemaTheme.coralBright : Color.white)
            .frame(width: 14, height: 14)
            .shadow(color: Color.black.opacity(0.45), radius: 2, y: 1)
            .padding(5)
            .contentShape(Rectangle())
            .offset(x: x - 12, y: y - 12)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if activeDragHandle != handle {
                            activeDragHandle = handle
                            dragBaseRect = session.model.cropRect
                            session.beginCropGesture(handle: handle)
                        }
                        guard let base = dragBaseRect else { return }
                        let dx = Int((value.translation.width / max(0.0001, scaleX)).rounded())
                        let dy = Int((value.translation.height / max(0.0001, scaleY)).rounded())
                        if abs(dx) > 0 || abs(dy) > 0 {
                            session.updateCropResize(from: base, handle: handle, deltaX: dx, deltaY: dy)
                        }
                    }
                    .onEnded { value in
                        let moved = hypot(value.translation.width, value.translation.height) > 1.5
                        activeDragHandle = nil
                        dragBaseRect = nil
                        if moved {
                            session.endCropGesture()
                        } else {
                            session.isDraggingCrop = false
                            session.selectCropHandle(handle)
                        }
                    }
            )
    }

    // MARK: - Pixel-Exact 8x Loupe (Rule B.6: 24x19 source px @ 8pt/px, distinct out-of-bounds backing, exact boundary guide)

    private func cropLoupeOverlay(
        handle: StudioCropHandle,
        stageSize: CGSize,
        videoOrigin: CGPoint,
        videoSize: CGSize
    ) -> some View {
        let dispW = max(2, session.model.displayWidth)
        let dispH = max(2, session.model.displayHeight)
        let rect = session.model.cropRect

        let sampleW = 24
        let sampleH = 19
        let pxScale: CGFloat = 8.0
        let loupeW = CGFloat(sampleW) * pxScale   // 192 pt
        let loupeH = CGFloat(sampleH) * pxScale   // 152 pt
        let totalH = loupeH + 30

        let normX: CGFloat = handle.affectsLeft
            ? CGFloat(rect.x) / CGFloat(dispW)
            : (handle.affectsRight ? CGFloat(rect.right) / CGFloat(dispW) : CGFloat(rect.x + rect.width / 2) / CGFloat(dispW))
        let normY: CGFloat = handle.affectsTop
            ? CGFloat(rect.y) / CGFloat(dispH)
            : (handle.affectsBottom ? CGFloat(rect.bottom) / CGFloat(dispH) : CGFloat(rect.y + rect.height / 2) / CGFloat(dispH))

        let rawX = videoOrigin.x + normX * videoSize.width + (normX > 0.5 ? -(loupeW + 24) : 24)
        let rawY = videoOrigin.y + normY * videoSize.height + (normY > 0.5 ? -(totalH + 18) : 18)
        let clampedX = max(8, min(stageSize.width - loupeW - 8, rawX))
        let clampedY = max(8, min(stageSize.height - totalH - 8, rawY))

        // Rule 1: Loupe must only sample the still image for the CURRENT position, never a stale frame.
        let cgImage = session.currentStillImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let imgW = cgImage?.width ?? dispW
        let imgH = cgImage?.height ?? dispH

        // Map cropRect to image integer pixels if still dimensions ever differ from display dimensions
        let scaledRect: StudioCropRect
        if imgW == dispW && imgH == dispH {
            scaledRect = rect
        } else {
            let sx = Double(imgW) / Double(dispW)
            let sy = Double(imgH) / Double(dispH)
            scaledRect = StudioCropRect(
                x: Int((Double(rect.x) * sx).rounded()),
                y: Int((Double(rect.y) * sy).rounded()),
                width: max(1, Int((Double(rect.width) * sx).rounded())),
                height: max(1, Int((Double(rect.height) * sy).rounded()))
            )
        }

        let plan = StudioTimelineModel.loupeSamplePlan(
            cropRect: scaledRect,
            handle: handle,
            imageWidth: imgW,
            imageHeight: imgH,
            sampleWidth: sampleW,
            sampleHeight: sampleH
        )

        let croppedCG: CGImage? = {
            guard let cg = cgImage, plan.sourceRect.width > 0, plan.sourceRect.height > 0 else { return nil }
            let exactRect = CGRect(
                x: plan.sourceRect.x,
                y: plan.sourceRect.y,
                width: plan.sourceRect.width,
                height: plan.sourceRect.height
            )
            return cg.cropping(to: exactRect)
        }()

        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                // Distinct slate checkerboard pattern for out-of-bounds area (never confused with black video bars)
                LoupeOutOfBoundsPattern()
                    .frame(width: loupeW, height: loupeH)

                if let croppedCG {
                    Image(decorative: croppedCG, scale: 1.0)
                        .resizable()
                        .interpolation(.none)
                        .frame(
                            width: CGFloat(plan.destRect.width) * pxScale,
                            height: CGFloat(plan.destRect.height) * pxScale
                        )
                        .brightness(session.brightenDark ? 0.24 : 0)
                        .contrast(session.brightenDark ? 1.16 : 1.0)
                        .offset(
                            x: CGFloat(plan.destRect.x) * pxScale,
                            y: CGFloat(plan.destRect.y) * pxScale
                        )
                } else {
                    Text("加载中…")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: loupeW, height: loupeH)
                }

                // Exact boundary guide lines (aligned strictly to true boundary pixel coordinate)
                if let gx = plan.guideXPixel {
                    Rectangle()
                        .fill(CinemaTheme.coralBright)
                        .frame(width: 2, height: loupeH)
                        .offset(x: CGFloat(gx) * pxScale - 1, y: 0)
                }
                if let gy = plan.guideYPixel {
                    Rectangle()
                        .fill(CinemaTheme.coralBright)
                        .frame(width: loupeW, height: 2)
                        .offset(x: 0, y: CGFloat(gy) * pxScale - 1)
                }
            }
            .frame(width: loupeW, height: loupeH)
            .clipped()

            Text(loupeReadout(handle: handle))
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(CinemaTheme.surface)
        }
        .frame(width: loupeW)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 18, y: 8)
        .offset(x: clampedX, y: clampedY)
        .allowsHitTesting(false)
    }

    private func loupeReadout(handle: StudioCropHandle) -> String {
        let r = session.model.cropRect
        var parts: [String] = []
        if handle.affectsLeft { parts.append("左边 \(r.x) px") }
        if handle.affectsRight { parts.append("右边 \(max(0, session.model.displayWidth - r.right)) px") }
        if handle.affectsTop { parts.append("上边 \(r.y) px") }
        if handle.affectsBottom { parts.append("下边 \(max(0, session.model.displayHeight - r.bottom)) px") }
        return parts.joined(separator: "，")
    }

    // MARK: - Cut-Edge Side-by-Side Frame Pair (Rules B.9, D.15)

    private func cutEdgePairOverlay(edge: StudioSelectedCutEdge) -> some View {
        let cut = session.model.removeRanges[edge.cutIndex]
        let edgeMS = edge.isEnd ? cut.endMS : cut.startMS
        let isCutEnd = edge.isEnd

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                pairFrameTile(
                    image: session.cutEdgeBeforeImage,
                    isUnavailable: session.cutEdgeBeforeUnavailable,
                    caption: isCutEnd ? "去掉的最后一帧" : "留下的最后一帧",
                    isRemoved: isCutEnd
                )
                pairFrameTile(
                    image: session.cutEdgeAfterImage,
                    isUnavailable: session.cutEdgeAfterUnavailable,
                    caption: isCutEnd ? "留下的第一帧" : "去掉的第一帧",
                    isRemoved: !isCutEnd
                )
            }

            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    StudioIconButton(systemImage: "backward.frame.fill", label: "往前一帧", size: 28) {
                        session.nudgeSelectedCutEdge(direction: -1)
                    }
                    Text(StudioTimeFormatting.formatMilliseconds(ms: edgeMS))
                        .font(CinemaTheme.metadata(12.5))
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 4)
                    StudioIconButton(systemImage: "forward.frame.fill", label: "往后一帧", size: 28) {
                        session.nudgeSelectedCutEdge(direction: 1)
                    }
                }

                Spacer(minLength: 8)

                StudioChipButton(title: "放大到这里") {
                    session.zoomToSelectedCutEdge()
                }

                StudioPillButton(title: "好了") {
                    session.clearCutEdgeSelection()
                }
            }
        }
        // Item 6: Compact centered panel tightly hugging the two 208pt tiles + 10pt gap (426pt) instead of full stage width
        .frame(width: 426)
        .padding(12)
        .background(CinemaTheme.surface.opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 22, y: 10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: edge)
    }

    /// Rules D.15 & 7: Full aspect-fit display; when previous/current frame could not be read, show plain message instead of guessing.
    private func pairFrameTile(image: NSImage?, isUnavailable: Bool, caption: String, isRemoved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                Color.black
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .opacity(isRemoved ? 0.78 : 1.0)
                } else if session.isLoadingCutPair {
                    ProgressView()
                        .controlSize(.small)
                } else if isUnavailable {
                    Text("没读到这一帧")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }
            .frame(width: 208, height: 117)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(isRemoved ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: isRemoved ? 2 : 1)
            )

            Text(caption)
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
    }
}

/// Distinct checkerboard backing for out-of-bounds pixels in the loupe (clearly different from pure black video).
private struct LoupeOutOfBoundsPattern: View {
    var body: some View {
        Canvas { ctx, size in
            let cell: CGFloat = 8
            let light = Color(red: 0.24, green: 0.28, blue: 0.36)
            let dark = Color(red: 0.15, green: 0.18, blue: 0.24)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(dark))
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var col = 0
                var x: CGFloat = 0
                while x < size.width {
                    if (row + col) % 2 == 0 {
                        ctx.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(light))
                    }
                    x += cell
                    col += 1
                }
                y += cell
                row += 1
            }
        }
    }
}
