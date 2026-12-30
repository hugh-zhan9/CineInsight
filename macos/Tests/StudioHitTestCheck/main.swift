import AppKit
import SwiftUI

// Minimal test-only shim so StudioPlayerController compiles standalone without pulling in the full cinema player UI.
@MainActor
final class MPVPlayerHandle {
    weak var view: MPVNativePlayerView?
    var onLoadError: ((String) -> Void)?
    func load(target: String, start: Double, startPaused: Bool = false) {}
    func play() {}
    func pause() {}
    func seekAbsoluteExact(_ seconds: Double) {}
    func snapshot() -> MPVPlaybackSnapshot? { nil }
    func shutdown() {}
}

private var failures = 0
private var checks = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        fputs("FAIL [line \(line)] \(message)\n", stderr)
    }
}

private func findAllViews(in root: NSView) -> [NSView] {
    var result: [NSView] = [root]
    for sub in root.subviews {
        result.append(contentsOf: findAllViews(in: sub))
    }
    return result
}

private func pumpRunLoop(_ seconds: TimeInterval = 0.08) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor
private func sendClick(in window: NSWindow, atWindowPoint pt: NSPoint) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let down = NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: pt,
        modifierFlags: [],
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 1,
        clickCount: 1,
        pressure: 1.0
    ),
    let up = NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: pt,
        modifierFlags: [],
        timestamp: now + 0.02,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 2,
        clickCount: 1,
        pressure: 0.0
    ) else { return }
    window.sendEvent(down)
    pumpRunLoop(0.03)
    window.sendEvent(up)
    pumpRunLoop(0.08)
}

@MainActor
private func runHitTestChecks() {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    let session = StudioEditorSession()
    session.model = StudioTimelineModel(durationMS: 60_000, displayWidth: 1920, displayHeight: 1080)
    session.model.addRemoveRange(startMS: 10_000, endMS: 20_000, recordUndo: false)
    session.pendingTimelineSelection = StudioTimeRange(startMS: 30_000, endMS: 45_000)
    session.currentMS = 0

    let hosting = NSHostingView(rootView: StudioTimelineView(session: session).frame(width: 900))
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: 900, height: 220),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.contentView = hosting
    hosting.frame = window.contentView!.bounds
    window.orderBack(nil)
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.2)
    hosting.layoutSubtreeIfNeeded()

    // --- Check 1 (Rule D.13): WheelCaptureNSView returns nil from hitTest and never blocks track/handles ---
    let allViews = findAllViews(in: hosting)
    let wheelView = allViews.first { String(describing: type(of: $0)).contains("WheelCaptureNSView") }
    expect(wheelView != nil, "WheelCaptureNSView is mounted in StudioTimelineView")

    if let wheelView {
        let stripRect = wheelView.convert(wheelView.bounds, to: hosting)
        expect(stripRect.width > 500 && abs(stripRect.height - 66) < 2,
               "WheelCaptureNSView matches 66pt filmstrip track (got \(stripRect))")

        let localMid = NSPoint(x: wheelView.bounds.midX, y: wheelView.bounds.midY)
        expect(wheelView.hitTest(localMid) == nil, "WheelCaptureNSView.hitTest returns nil")

        // Click at 50% of track (30_000 ms) — must pass through WheelCaptureNSView to SwiftUI DragGesture
        let trackCenter = NSPoint(x: stripRect.midX, y: stripRect.midY)
        let hitAtTrackCenter = hosting.hitTest(trackCenter)
        expect(hitAtTrackCenter != nil && hitAtTrackCenter !== wheelView,
               "Track center hitTest passes through WheelCaptureNSView")

        let trackCenterInWin = hosting.convert(trackCenter, to: nil)
        sendClick(in: window, atWindowPoint: trackCenterInWin)
        expect(abs(session.currentMS - 30_000) < 1_000,
               "Real mouse click on filmstrip track reaches gesture and seeks playhead near 30000ms (got \(session.currentMS)ms)")

        // Click on cut-edge handle at 10_000 / 60_000 (1/6 of strip width)
        let cutEdgeX = stripRect.minX + stripRect.width * (10_000.0 / 60_000.0)
        let cutEdgePt = NSPoint(x: cutEdgeX, y: stripRect.midY)
        let hitAtCutEdge = hosting.hitTest(cutEdgePt)
        expect(hitAtCutEdge != nil && hitAtCutEdge !== wheelView,
               "Cut-edge handle point passes through WheelCaptureNSView")

        sendClick(in: window, atWindowPoint: hosting.convert(cutEdgePt, to: nil))
        expect(session.selectedCutEdge == StudioSelectedCutEdge(cutIndex: 0, isEnd: false),
               "Real mouse click on cut-edge handle selects cut 0 start edge (got \(String(describing: session.selectedCutEdge)))")

        // --- Check 2 (Rule D.14): Floating '去掉这段' and '只留这段' buttons above 66pt strip are clickable ---
        session.clearCutEdgeSelection()
        session.pendingTimelineSelection = StudioTimeRange(startMS: 30_000, endMS: 45_000)
        hosting.needsLayout = true
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)

        // Pill sits centered on midMS = 37_500ms (62.5% of strip width), strictly above the 66pt strip
        let pillCenterX = stripRect.minX + stripRect.width * (37_500.0 / 60_000.0)
        let pillMidY = hosting.isFlipped ? (stripRect.minY - 20.0) : (stripRect.maxY + 20.0)
        // Left button ('去掉这段') is on the left half of the 2-button pill; right button ('只留这段') on right half
        let cutButtonPt = NSPoint(x: pillCenterX - 42, y: pillMidY)
        let keepButtonPt = NSPoint(x: pillCenterX + 42, y: pillMidY)

        let cutWinPt = hosting.convert(cutButtonPt, to: nil)
        let stripTopInWin = hosting.convert(NSPoint(x: stripRect.midX, y: hosting.isFlipped ? stripRect.minY : stripRect.maxY), to: nil).y
        expect(cutWinPt.y > stripTopInWin,
               "Floating '去掉这段' button point is strictly above 66pt strip in window coords (y=\(cutWinPt.y) > stripTop=\(stripTopInWin))")

        let hitCut = hosting.hitTest(cutButtonPt)
        let hitKeep = hosting.hitTest(keepButtonPt)
        expect(hitCut != nil && hitCut !== wheelView, "Floating '去掉这段' button receives hitTest (not clipped or blocked)")
        expect(hitKeep != nil && hitKeep !== wheelView, "Floating '只留这段' button receives hitTest (not clipped or blocked)")

        // Real mouse click on '去掉这段' MUST execute session.addCutRange([30_000, 45_000))
        sendClick(in: window, atWindowPoint: hosting.convert(cutButtonPt, to: nil))
        expect(session.pendingTimelineSelection == nil,
               "Real mouse click on floating '去掉这段' clears pending selection")
        expect(session.model.removeRanges.contains(StudioTimeRange(startMS: 30_000, endMS: 45_000)),
               "Real mouse click on floating '去掉这段' adds [30000, 45000) to removeRanges (got \(session.model.removeRanges))")

        // Real mouse click on '只留这段' with a fresh selection
        session.pendingTimelineSelection = StudioTimeRange(startMS: 20_000, endMS: 40_000)
        hosting.needsLayout = true
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)
        let keepMidX = stripRect.minX + stripRect.width * (30_000.0 / 60_000.0)
        let keepBtnPt2 = NSPoint(x: keepMidX + 42, y: pillMidY)
        sendClick(in: window, atWindowPoint: hosting.convert(keepBtnPt2, to: nil))
        expect(session.pendingTimelineSelection == nil,
               "Real mouse click on floating '只留这段' clears pending selection")
        expect(session.model.removeRanges == [
            StudioTimeRange(startMS: 0, endMS: 20_000),
            StudioTimeRange(startMS: 40_000, endMS: 60_000),
        ], "Real mouse click on floating '只留这段' keeps only [20000, 40000) (got \(session.model.removeRanges))")

        // --- Check 3 (Rule D.14): Floating '恢复这段' button when clicking inside a removed segment ---
        let removedMidX = stripRect.minX + stripRect.width * (10_000.0 / 60_000.0)
        sendClick(in: window, atWindowPoint: hosting.convert(NSPoint(x: removedMidX, y: stripRect.midY), to: nil))
        expect(session.selectedCutIndex == 0,
               "Real click inside removed segment [0, 20000) selects cut index 0 (got \(String(describing: session.selectedCutIndex)))")

        hosting.needsLayout = true
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)

        let restoreBtnPt = NSPoint(x: removedMidX, y: pillMidY)
        let hitRestore = hosting.hitTest(restoreBtnPt)
        expect(hitRestore != nil && hitRestore !== wheelView,
               "Floating '恢复这段' button receives hitTest above 66pt strip")

        sendClick(in: window, atWindowPoint: hosting.convert(restoreBtnPt, to: nil))
        expect(session.selectedCutIndex == nil, "Real click on floating '恢复这段' clears cut selection")
        expect(session.model.removeRanges == [StudioTimeRange(startMS: 40_000, endMS: 60_000)],
               "Real click on floating '恢复这段' restores cut 0 (remaining: \(session.model.removeRanges))")
    }

    session.shutdownImmediately()
    window.close()

    if failures > 0 {
        fputs("StudioHitTestCheck: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioHitTestCheck: all \(checks) offscreen NSWindow hitTest & click assertions passed.")
}

MainActor.assumeIsolated {
    runHitTestChecks()
}
