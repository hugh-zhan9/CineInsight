import AVFoundation
import AppKit
import Darwin
import Observation
import SwiftUI

// MARK: - Test-Only NSHostingView Subclass for Inactive Offscreen First-Mouse Clicks

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Minimal Test-Only Shims for Non-Studio Symbols

struct CinemaFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 200, height: 28)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            sub.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
        }
    }
}

struct WindowDragStrip: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DraggableHeaderNSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableHeaderNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

@MainActor
@Observable
final class AppState {
    var api = APIClient()
    var activeProfile = ServerProfile.localDefault
    var isWindowFullScreen: Bool = false
    var activeStudioSession: (any StudioActiveEditorSession)?
    var lastToast: String?
    var activePlayer: Int?
    var videoEditEventToken = 0
    var lastVideoEditEvent: VideoEditStateEvent?
    var pickedLong: VideoCard?
    func openHDPicker(for video: VideoCard) { pickedLong = video }
    func refreshVideoEditStatusCount() async {}
    func showToast(_ message: String, isError: Bool = false) { lastToast = message }
    func showToastOrDefer(_ message: String, isError: Bool = false) { lastToast = message }
}

@MainActor
final class MPVPlayerHandle {
    var onLoadError: ((String) -> Void)?
    func load(target: String, start: Double, startPaused: Bool) {}
    func snapshot() -> MPVPlaybackSnapshot? { nil }
    func play() {}
    func setMuted(_ muted: Bool) {}
    func seekAbsoluteExact(_ seconds: Double) {}
    func shutdown() {}
}

struct MPVPlayerRepresentable: View {
    let libraryPath: String
    let handle: MPVPlayerHandle
    let onInitFailed: (String) -> Void
    var body: some View { EmptyView() }
}

struct AVKitFallbackPlayerView: View {
    let player: AVPlayer
    var body: some View { EmptyView() }
}
// MARK: - Harness & Offscreen Window Helpers (Strict Titled + fullSizeContentView + Unified Toolbar)

var failures = 0
var checks = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        fputs("FAIL [line \(line)] \(message)\n", stderr)
    }
}

func pumpRunLoop(_ seconds: TimeInterval = 0.05) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor
func makeStrictStudioWindow(width: CGFloat = 1060, height: CGFloat = 700) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = false
    let tb = NSToolbar(identifier: "HDCheckToolbar")
    window.toolbar = tb
    window.toolbarStyle = .unified
    return window
}

@MainActor
func sendClick(in window: NSWindow, atWindowPoint pt: NSPoint) {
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

/// Collects all SwiftUI Button hit-target rects (`_FocusRingView`) inside `root` in window coordinates,
/// partitioned by whether they live inside an `NSScrollView`.
@MainActor
func findButtonFrames(in root: NSView) -> (inScroll: [NSRect], outsideScroll: [NSRect]) {
    func isInScrollView(_ view: NSView) -> Bool {
        var cur = view.superview
        while let v = cur {
            if v is NSScrollView || String(describing: type(of: v)).contains("ScrollView") {
                return true
            }
            cur = v.superview
        }
        return false
    }

    var inScroll: [NSRect] = []
    var outsideScroll: [NSRect] = []
    func walk(_ view: NSView) {
        let name = String(describing: type(of: view))
        if name.contains("FocusRingView") {
            let winRect = view.convert(view.bounds, to: nil)
            if winRect.width > 1 && winRect.height > 1 {
                if isInScrollView(view) {
                    inScroll.append(winRect)
                } else {
                    outsideScroll.append(winRect)
                }
            }
        }
        for sub in view.subviews {
            walk(sub)
        }
    }
    walk(root)
    return (inScroll, outsideScroll)
}
