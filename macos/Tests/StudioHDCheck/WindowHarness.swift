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

@MainActor
func sendKey(in window: NSWindow, code: UInt16, characters: String, modifiers: NSEvent.ModifierFlags = []) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code)!
        if code == 123 || code == 124 {
            window.sendEvent(event)
        } else {
            NSApp.sendEvent(event)
        }
        pumpRunLoop(0.05)
    }
}

/// Look for the accent on the circular handle, away from the timeline and the inspector.
/// The stub's solid frames make this independent of movie content.
@MainActor
func focusedHandleX(in hosting: NSView) -> CGFloat? {
    let frame = hosting.convert(NSRect(x: 330, y: 410, width: 128, height: 44), from: nil)
    guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: frame) else { return nil }
    hosting.cacheDisplay(in: frame, to: bitmap)
    let accent = (0..<bitmap.pixelsWide).filter { x in
        guard let c = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return false }
        return c.redComponent > 0.75 && c.greenComponent < 0.5 && c.blueComponent < 0.6
    }
    guard let left = accent.first, let right = accent.last else { return nil }
    return frame.minX + CGFloat(left + right) * frame.width / CGFloat(2 * bitmap.pixelsWide)
}

/// Sample the two halves away from the divider, labels and error message.
@MainActor
func stillColors(in hosting: NSView) -> [String] {
    [200, 580].map { x in
        let rect = hosting.convert(NSRect(x: x, y: 330, width: 2, height: 2), from: nil)
        let bitmap = hosting.bitmapImageRepForCachingDisplay(in: rect)!
        hosting.cacheDisplay(in: rect, to: bitmap)
        let c = bitmap.colorAt(x: 1, y: 1)!.usingColorSpace(.sRGB)!
        return (c.redComponent > 0.7 ? "R" : "") + (c.greenComponent > 0.7 ? "G" : "") + (c.blueComponent > 0.7 ? "B" : "")
    }
}

/// In the light window the spinner must have bright strokes against the dark
/// canvas, separate from the divider and the text of the top-right label.
@MainActor
func hasVisibleStillSpinner(in hosting: NSView) -> Bool {
    let rect = hosting.convert(NSRect(x: 610, y: 645, width: 62, height: 45), from: nil)
    let bitmap = hosting.bitmapImageRepForCachingDisplay(in: rect)!
    hosting.cacheDisplay(in: rect, to: bitmap)
    var bright = 0
    for x in 0..<bitmap.pixelsWide {
        for y in 0..<bitmap.pixelsHigh {
            let c = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            if min(c.redComponent, c.greenComponent, c.blueComponent) > 0.7 { bright += 1 }
            if bright >= 5 { return true }
        }
    }
    return false
}

@MainActor
func sampleBrightness(in hosting: NSView, at point: NSPoint) -> CGFloat {
    let rect = hosting.convert(NSRect(origin: point, size: NSSize(width: 2, height: 2)), from: nil)
    let bitmap = hosting.bitmapImageRepForCachingDisplay(in: rect)!
    hosting.cacheDisplay(in: rect, to: bitmap)
    return bitmap.colorAt(x: 1, y: 1)!.usingColorSpace(.sRGB)!.brightnessComponent
}
