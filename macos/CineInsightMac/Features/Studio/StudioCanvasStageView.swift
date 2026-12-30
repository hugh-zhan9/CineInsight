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

                // Video + still frame + crop overlay strictly aligned to display_width / display_height
                ZStack(alignment: .topLeading) {
                    videoSurfaceLayer(width: fitted.width, height: fitted.height)

                    cropOverlayLayer(frameWidth: fitted.width, frameHeight: fitted.height)
                }
                .frame(width: fitted.width, height: fitted.height)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                .offset(x: originX, y: originY)

                // Local Pixel Loupe (shown when a crop handle is selected or dragged, not in result preview)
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

                // Cut-Edge Side-by-Side Frame Pair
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

            // While paused, display decoded /videos/{id}/frame still image aligned to display_width/height
            if !session.player.isPlaying, let still = session.pausedStillImage {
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
            // Outside scrim (solid stage background in "看剪后效果" mode; translucent dim otherwise)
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
                // Draggable interior body + white border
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

                // 4 Edge Handles
                edgeHandle(.left, x: boxX, y: boxY + 12, width: 16, height: max(12, boxH - 24), scaleX: scaleX, scaleY: scaleY)
                edgeHandle(.right, x: boxX + boxW, y: boxY + 12, width: 16, height: max(12, boxH - 24), scaleX: scaleX, scaleY: scaleY)
                edgeHandle(.top, x: boxX + 12, y: boxY, width: max(12, boxW - 24), height: 16, scaleX: scaleX, scaleY: scaleY)
                edgeHandle(.bottom, x: boxX + 12, y: boxY + boxH, width: max(12, boxW - 24), height: 16, scaleX: scaleX, scaleY: scaleY)

                // 4 Corner Handles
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
                        session.isDraggingCrop = false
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

    // MARK: - Pixel Loupe (放大镜)

    private func cropLoupeOverlay(
        handle: StudioCropHandle,
        stageSize: CGSize,
        videoOrigin: CGPoint,
        videoSize: CGSize
    ) -> some View {
        let dispW = CGFloat(max(2, session.model.displayWidth))
        let dispH = CGFloat(max(2, session.model.displayHeight))
        let rect = session.model.cropRect

        let normX: CGFloat = handle.affectsLeft
            ? CGFloat(rect.x) / dispW
            : (handle.affectsRight ? CGFloat(rect.right) / dispW : CGFloat(rect.x + rect.width / 2) / dispW)
        let normY: CGFloat = handle.affectsTop
            ? CGFloat(rect.y) / dispH
            : (handle.affectsBottom ? CGFloat(rect.bottom) / dispH : CGFloat(rect.y + rect.height / 2) / dispH)

        let loupeW: CGFloat = 192
        let loupeH: CGFloat = 152
        let totalH: CGFloat = loupeH + 30

        let rawX = videoOrigin.x + normX * videoSize.width + (normX > 0.5 ? -(loupeW + 24) : 24)
        let rawY = videoOrigin.y + normY * videoSize.height + (normY > 0.5 ? -(totalH + 18) : 18)
        let clampedX = max(8, min(stageSize.width - loupeW - 8, rawX))
        let clampedY = max(8, min(stageSize.height - totalH - 8, rawY))

        let croppedCG = makeLoupeCGImage(normX: normX, normY: normY)

        return VStack(spacing: 0) {
            ZStack {
                Color.black
                if let croppedCG {
                    Image(decorative: croppedCG, scale: 1.0)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: loupeW, height: loupeH)
                        .brightness(session.brightenDark ? 0.24 : 0)
                        .contrast(session.brightenDark ? 1.16 : 1.0)
                } else {
                    Text("加载静帧…")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(Color.white.opacity(0.6))
                }

                if handle.affectsLeft || handle.affectsRight {
                    Rectangle()
                        .fill(CinemaTheme.coralBright)
                        .frame(width: 2, height: loupeH)
                }
                if handle.affectsTop || handle.affectsBottom {
                    Rectangle()
                        .fill(CinemaTheme.coralBright)
                        .frame(width: loupeW, height: 2)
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

    private func makeLoupeCGImage(normX: CGFloat, normY: CGFloat) -> CGImage? {
        guard let still = session.pausedStillImage,
              let cg = still.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }

        let imgW = CGFloat(cg.width)
        let imgH = CGFloat(cg.height)
        // 8x magnification window over source still frame
        let sampleW = max(16, imgW / 12.0)
        let sampleH = sampleW * (152.0 / 192.0)
        let centerX = normX * imgW
        let centerY = normY * imgH

        let cropRect = CGRect(
            x: max(0, min(imgW - sampleW, centerX - sampleW / 2)),
            y: max(0, min(imgH - sampleH, centerY - sampleH / 2)),
            width: min(imgW, sampleW),
            height: min(imgH, sampleH)
        ).integral

        return cg.cropping(to: cropRect)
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

    // MARK: - Cut-Edge Side-by-Side Frame Pair

    private func cutEdgePairOverlay(edge: StudioSelectedCutEdge) -> some View {
        let cut = session.model.removeRanges[edge.cutIndex]
        let edgeMS = edge.isEnd ? cut.endMS : cut.startMS
        let isCutEnd = edge.isEnd

        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                pairFrameTile(
                    image: session.cutEdgeBeforeImage,
                    caption: isCutEnd ? "去掉的最后一帧" : "留下的最后一帧",
                    isRemoved: isCutEnd
                )
                pairFrameTile(
                    image: session.cutEdgeAfterImage,
                    caption: isCutEnd ? "留下的第一帧" : "去掉的第一帧",
                    isRemoved: !isCutEnd
                )
            }

            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    StudioIconButton(systemImage: "backward.frame.fill", label: "往前一帧", size: 28) {
                        session.nudgeSelectedCutEdge(direction: -1)
                    }
                    Text(StudioTimeFormatting.formatFrameOrMilliseconds(ms: edgeMS, catalog: session.frameCatalog))
                        .font(CinemaTheme.metadata(12.5))
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 4)
                    StudioIconButton(systemImage: "forward.frame.fill", label: "往后一帧", size: 28) {
                        session.nudgeSelectedCutEdge(direction: 1)
                    }
                }

                Spacer(minLength: 12)

                StudioChipButton(title: "放大到这里") {
                    session.zoomToSelectedCutEdge()
                }

                StudioPillButton(title: "好了") {
                    session.clearCutEdgeSelection()
                }
            }
        }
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

    private func pairFrameTile(image: NSImage?, caption: String, isRemoved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                Color.black
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .opacity(isRemoved ? 0.78 : 1.0)
                } else if session.isLoadingCutPair {
                    ProgressView()
                        .controlSize(.small)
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
