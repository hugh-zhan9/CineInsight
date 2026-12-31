import AppKit
import AVKit
import Darwin
import Foundation
import Observation
import SwiftUI

// MARK: - Test-Only NSHostingView Subclass for Inactive Offscreen First-Mouse Clicks

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Minimal Test-Only Shims for Non-Studio Symbols

struct PlayerLaunchRequest: Equatable {
    let id = UUID()
}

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

struct MPVPlaybackSnapshot {
    var position: Double = 0
    var duration: Double = 0
    var paused: Bool = false
    var eofReached: Bool = false
    var errorMessage: String = ""
}

enum MPVNativePlayerView {
    static var testLibraryPath: String? = "/tmp/fake-libmpv.dylib"
    static func resolveLibraryPath() -> String? { testLibraryPath }
}

@MainActor
final class MPVPlayerHandle {
    var onLoadError: ((String) -> Void)?
    var loadedTargets: [String] = []
    var shutdownCount: Int = 0
    func load(target: String, start: Double, startPaused: Bool = false) {
        loadedTargets.append(target)
    }
    func play() {}
    func pause() {}
    func seekAbsoluteExact(_ seconds: Double) {}
    func snapshot() -> MPVPlaybackSnapshot? { nil }
    func shutdown() { shutdownCount += 1 }
}

struct MPVPlayerRepresentable: NSViewRepresentable {
    let libraryPath: String
    let handle: MPVPlayerHandle
    var onInitFailed: (String) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct AVKitFallbackPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
@Observable
final class AppState {
    var api = APIClient()
    var activeProfile = ServerProfile.localDefault
    var isWindowFullScreen: Bool = false
    var activeStudioSession: (any StudioActiveEditorSession)?
    var videoEditEventToken: Int = 0
    var lastVideoEditEvent: VideoEditStateEvent?
    var videoEditReconnectToken: Int = 0
    var activePlayer: PlayerLaunchRequest?
    var lastToast: String?
    var statusRefreshCount: Int = 0
    private(set) var isMainWindowVisible: Bool = true
    private(set) var deferredToastText: String?

    func showToast(_ message: String, isError: Bool = false) {
        lastToast = message
    }

    func showToastOrDefer(_ message: String, isError: Bool = false) {
        if isMainWindowVisible {
            showToast(message, isError: isError)
        } else {
            deferredToastText = message
        }
    }

    func setMainWindowVisible(_ visible: Bool) {
        isMainWindowVisible = visible
        if visible, let pending = deferredToastText {
            deferredToastText = nil
            showToast(pending, isError: false)
        }
    }

    func refreshVideoEditStatusCount() async {
        statusRefreshCount += 1
    }

    func emitVideoEditSSE(_ event: VideoEditStateEvent) {
        lastVideoEditEvent = event
        videoEditEventToken += 1
    }
}

// MARK: - Assertion Harness

private var passCount = 0
private var failCount = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        passCount += 1
    } else {
        failCount += 1
        fputs("FAIL: \(message)\n", stderr)
    }
}

private func pumpRunLoop(_ seconds: TimeInterval = 0.03) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor
private func waitUntil(timeout: TimeInterval = 3.0, _ predicate: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if predicate() { return true }
        pumpRunLoop(0.025)
    }
    return predicate()
}

// MARK: - Strict Frameless Window & Accessibility Hit-Test / Click Helpers

@MainActor
private func makeStrictStudioWindow(width: CGFloat = 1120, height: CGFloat = 740) -> NSWindow {
    let win = NSWindow(
        contentRect: NSRect(x: -4000, y: -4000, width: width, height: height),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    win.titlebarAppearsTransparent = true
    win.titleVisibility = .hidden
    win.isReleasedWhenClosed = false
    return win
}

/// Collects all SwiftUI Button hit-target rects (`_FocusRingView`) inside `root` in window coordinates,
/// partitioned by whether they live inside an `NSScrollView`.
@MainActor
private func findButtonFrames(in root: NSView) -> (inScroll: [NSRect], outsideScroll: [NSRect]) {
    root.window?.layoutIfNeeded()
    root.layoutSubtreeIfNeeded()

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
        if view.isHidden { return }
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
private func topBarButtons(in window: NSWindow) -> [NSRect] {
    guard let root = window.contentView else { return [] }
    let h = window.frame.height
    return findButtonFrames(in: root).outsideScroll
        .filter { $0.midY >= h - 54 }
        .sorted { $0.minX < $1.minX }
}

@MainActor
private func bannerButtons(in window: NSWindow) -> [NSRect] {
    guard let root = window.contentView else { return [] }
    let h = window.frame.height
    return findButtonFrames(in: root).outsideScroll
        .filter { $0.midY < h - 54 && $0.midY >= h - 120 }
        .sorted { $0.minX < $1.minX }
}

@MainActor
private func inspectorButtons(in window: NSWindow) -> [NSRect] {
    guard let root = window.contentView else { return [] }
    let inspectorMinX = window.frame.width - 400
    let maxY = window.frame.height - 54
    return findButtonFrames(in: root).outsideScroll
        .filter { $0.midX >= inspectorMinX && $0.midY < maxY }
        .sorted { a, b in
            if abs(a.midY - b.midY) > 6 { return a.midY > b.midY } // top to bottom in AppKit coords
            return a.minX < b.minX
        }
}

@MainActor
private func sheetButtons(in window: NSWindow) -> [NSRect] {
    guard let root = window.contentView else { return [] }
    let h = window.frame.height
    let w = window.frame.width
    let sheetMinX = w / 2 - 250 + 20
    let sheetMaxX = w / 2 + 250 - 20
    let candidates = findButtonFrames(in: root).outsideScroll
        .filter { $0.midY < h - 120 && $0.minX >= sheetMinX && $0.maxX <= sheetMaxX }
    // The sheet's Cancel button is to the left of the inspector divider (w - 400); find the row containing it.
    guard let cancelRef = candidates.first(where: { $0.midX < w - 400 }) else {
        return []
    }
    let row = candidates
        .filter { abs($0.midY - cancelRef.midY) <= 6 }
        .sorted { $0.minX < $1.minX }
    // Return [Cancel, Confirm] where Confirm is immediately to the right of Cancel (gap <= 24pt)
    if let confirm = row.first(where: { $0.minX >= cancelRef.maxX && ($0.minX - cancelRef.maxX) <= 24 }) {
        return [cancelRef, confirm]
    }
    return row
}

@MainActor
private func clickRect(in window: NSWindow, _ rect: NSRect) {
    sendClick(in: window, atWindowPoint: NSPoint(x: rect.midX, y: rect.midY))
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
private func sendDrag(in window: NSWindow, from startPt: NSPoint, to endPt: NSPoint, steps: Int = 6) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let down = NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: startPt,
        modifierFlags: [],
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 10,
        clickCount: 1,
        pressure: 1.0
    ) else { return }
    window.sendEvent(down)
    pumpRunLoop(0.02)

    for i in 1...steps {
        let t = CGFloat(i) / CGFloat(steps)
        let pt = NSPoint(x: startPt.x + (endPt.x - startPt.x) * t, y: startPt.y + (endPt.y - startPt.y) * t)
        if let drag = NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: pt,
            modifierFlags: [],
            timestamp: now + Double(i) * 0.015,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 10,
            clickCount: 1,
            pressure: 1.0
        ) {
            window.sendEvent(drag)
            pumpRunLoop(0.015)
        }
    }

    if let up = NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: endPt,
        modifierFlags: [],
        timestamp: now + Double(steps + 1) * 0.015,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 10,
        clickCount: 1,
        pressure: 0.0
    ) {
        window.sendEvent(up)
        pumpRunLoop(0.08)
    }
}

// (Click helpers replaced by clickRect + partitioned topBarButtons/bannerButtons/inspectorButtons/sheetButtons)

// MARK: - Minimal Valid 1x1 JPEG Generator for Still & Filmstrip Stubs

private func makeTinyJPEGData() -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: 16,
        pixelsHigh: 9,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.darkGray.setFill()
    NSRect(x: 0, y: 0, width: 16, height: 9).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .jpeg, properties: [:]) ?? Data()
}

// MARK: - Ephemeral Loopback Stub Server for Series Editor E2E Tests

final class SeriesStubServer: @unchecked Sendable {
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private var isStopped = false
    private let lock = NSLock()
    private let tinyJPEG = makeTinyJPEGData()

    struct ProjectRecord {
        var id: Int
        var title: String
        var status: String
        var revision: UInt64
        var progress: Double
        var recipe: EditRecipe
        var analysisJSON: String?
        var sources: [EditSourceInfo]
    }

    var projects: [Int: ProjectRecord] = [:]
    var putHistory: [(projectID: Int, recipe: EditRecipe, rawBody: String)] = []
    var analyzeCallProjectIDs: [Int] = []
    var cancelCallProjectIDs: [Int] = []
    var preflightCallProjectIDs: [Int] = []
    var queueCallProjectIDs: [Int] = []
    var filmstripVideoIDs: [Int] = []
    var filmstripRequests: [(videoID: Int, startMS: Int64, endMS: Int64, count: Int)] = []
    var stillVideoIDs: [Int] = []
    var framePositionCalls: [(videoID: Int, atMS: Int64, direction: Int)] = []
    var statusCallCount: Int = 0

    // Injectable error/delay controls matching real backend edge cases
    var failStatusRequest: Bool = false
    var failCancelProjectIDs: Set<Int> = []
    var cancelLeavesAnalyzingProjectIDs: Set<Int> = []
    var failFramePosition: Bool = false
    var framePositionDelayMS: Int = 0

    /// Optional callback fired when `POST /projects/{id}/analyze` is received.
    var onAnalyzeStarted: ((Int) -> Void)?

    /// Custom frame-position responses keyed by videoID.
    var frameTimesByVideoID: [Int: [Int64]] = [:]

    func reset() {
        lock.lock()
        projects.removeAll()
        putHistory.removeAll()
        analyzeCallProjectIDs.removeAll()
        cancelCallProjectIDs.removeAll()
        preflightCallProjectIDs.removeAll()
        queueCallProjectIDs.removeAll()
        filmstripVideoIDs.removeAll()
        filmstripRequests.removeAll()
        stillVideoIDs.removeAll()
        framePositionCalls.removeAll()
        statusCallCount = 0
        failStatusRequest = false
        failCancelProjectIDs.removeAll()
        cancelLeavesAnalyzingProjectIDs.removeAll()
        failFramePosition = false
        framePositionDelayMS = 0
        onAnalyzeStarted = nil
        frameTimesByVideoID.removeAll()
        lock.unlock()
    }

    func setProject(_ rec: ProjectRecord) {
        lock.lock()
        projects[rec.id] = rec
        lock.unlock()
    }

    func updateProject(_ id: Int, _ mutate: (inout ProjectRecord) -> Void) {
        lock.lock()
        if var rec = projects[id] {
            mutate(&rec)
            projects[id] = rec
        }
        lock.unlock()
    }

    func snapshotProject(_ id: Int) -> ProjectRecord? {
        lock.lock()
        defer { lock.unlock() }
        return projects[id]
    }

    func start() -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(fd, 64) == 0 else {
            close(fd)
            return false
        }
        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard withUnsafeMutablePointer(to: &boundAddr, {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &addrLen)
            }
        }) == 0 else {
            close(fd)
            return false
        }
        self.listenFD = fd
        self.port = UInt16(bigEndian: boundAddr.sin_port)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop()
        }
        return true
    }

    func stop() {
        lock.lock()
        isStopped = true
        let fd = listenFD
        listenFD = -1
        lock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let stopped = isStopped
            let fd = listenFD
            lock.unlock()
            if stopped || fd < 0 { break }
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(fd, $0, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        var expectedTotalLength: Int?
        var headerEndOffset: Int?
        let headerDelim = Data("\r\n\r\n".utf8)

        while true {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            data.append(buf, count: n)
            if headerEndOffset == nil, let range = data.range(of: headerDelim) {
                headerEndOffset = range.upperBound
                let headerStr = String(decoding: data[..<range.lowerBound], as: UTF8.self)
                var contentLength = 0
                for line in headerStr.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("content-length:") {
                        let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                        contentLength = Int(val) ?? 0
                    }
                }
                expectedTotalLength = range.upperBound + contentLength
            }
            if let total = expectedTotalLength, data.count >= total {
                break
            }
        }
        guard !data.isEmpty else { return }
        let raw = String(decoding: data, as: UTF8.self)
        guard let reqLine = raw.components(separatedBy: "\r\n").first else { return }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let pathWithQuery = String(parts[1])
        let path = pathWithQuery.split(separator: "?").first.map(String.init) ?? pathWithQuery
        let query = pathWithQuery.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        let body: String = (headerEndOffset != nil && headerEndOffset! <= data.count)
            ? String(decoding: data[headerEndOffset!...], as: UTF8.self)
            : ""

        let (status, contentType, extraHeaders, payload) = route(method: method, path: path, query: query, body: body)
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(payload.count)\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "Connection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(payload)
        response.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            var sent = 0
            while sent < response.count {
                let w = send(fd, base.advanced(by: sent), response.count - sent, 0)
                if w <= 0 { break }
                sent += w
            }
        }
    }

    private func encodeProjectJSON(_ rec: ProjectRecord) -> String {
        let recipeData = (try? JSONEncoder().encode(rec.recipe)) ?? Data("{}".utf8)
        let recipeStr = String(decoding: recipeData, as: UTF8.self)
        let escapedTitle = rec.title.replacingOccurrences(of: "\"", with: "\\\"")
        let analysisPart = rec.analysisJSON.map { ",\"analysis\":\($0)" } ?? ""
        // Real backend returns progress = 0 on GET /projects/{id} while status == "analyzing"
        let reportedProgress = (rec.status == VideoEditProjectStatus.analyzing) ? 0.0 : rec.progress
        return """
        {"id":\(rec.id),"kind":"trim_intro","title":"\(escapedTitle)","status":"\(rec.status)","revision":\(rec.revision),"mode":"precise","progress":\(reportedProgress)\(analysisPart),"recipe":\(recipeStr),"items":[]}
        """
    }

    private func encodeSourcesJSON(_ sources: [EditSourceInfo]) -> String {
        let items = sources.map { s -> String in
            let escName = s.name.replacingOccurrences(of: "\"", with: "\\\"")
            let escTitle = s.title.replacingOccurrences(of: "\"", with: "\\\"")
            let escErr = s.errorMessage.replacingOccurrences(of: "\"", with: "\\\"")
            return """
            {"video_id":\(s.videoID),"name":"\(escName)","title":"\(escTitle)","duration_ms":\(s.durationMS),"display_width":\(s.displayWidth),"display_height":\(s.displayHeight),"frame_rate":"\(s.frameRate)","hdr":\(s.hdr ? "true" : "false"),"size_bytes":\(s.sizeBytes),"source_version":"\(s.sourceVersion)","error_code":"\(s.errorCode)","error_message":"\(escErr)"}
            """
        }
        return "{\"sources\":[\(items.joined(separator: ","))]}"
    }

    private func route(method: String, path: String, query: String, body: String) -> (String, String, [(String, String)], Data) {
        let prefix = "/api/ios/v1/video-edit"

        // GET /status (real backend source of analyzing_project_id & analysis_progress)
        if method == "GET", path == "\(prefix)/status" {
            lock.lock()
            statusCallCount += 1
            let shouldFail = failStatusRequest
            let analyzing = projects.values.first(where: { $0.status == VideoEditProjectStatus.analyzing })
            lock.unlock()
            if shouldFail {
                return ("500 Internal Server Error", "application/json", [], Data("{\"code\":\"internal_error\",\"message\":\"status unavailable\"}".utf8))
            }
            let aid = analyzing?.id ?? 0
            let aprog = analyzing?.progress ?? 0.0
            let json = """
            {"worker_running":false,"current_project_id":0,"current_item_id":0,"analyzing_project_id":\(aid),"analysis_progress":\(aprog),"queued_items":0,"running_items":0}
            """
            return ("200 OK", "application/json", [], Data(json.utf8))
        }

        // GET /projects/{id}
        if method == "GET", path.hasPrefix("\(prefix)/projects/"), !path.hasSuffix("/sources") {
            if let id = Int(path.dropFirst("\(prefix)/projects/".count)) {
                lock.lock()
                let rec = projects[id]
                lock.unlock()
                if let rec {
                    return ("200 OK", "application/json", [], Data(encodeProjectJSON(rec).utf8))
                }
                return ("404 Not Found", "application/json", [], Data("{\"code\":\"edit_project_not_found\",\"message\":\"not found\"}".utf8))
            }
        }

        // GET /projects/{id}/sources
        if method == "GET", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/sources") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/sources".count)
            if let id = Int(mid) {
                lock.lock()
                let rec = projects[id]
                lock.unlock()
                if let rec {
                    return ("200 OK", "application/json", [], Data(encodeSourcesJSON(rec.sources).utf8))
                }
            }
        }

        // PUT /projects/{id}/recipe
        if method == "PUT", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/recipe") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/recipe".count)
            if let id = Int(mid) {
                struct PutPayload: Decodable {
                    let expected_revision: UInt64
                    let recipe: EditRecipe
                    let title: String?
                }
                guard let payload = try? JSONDecoder().decode(PutPayload.self, from: Data(body.utf8)) else {
                    return ("400 Bad Request", "application/json", [], Data("{\"code\":\"recipe_invalid\",\"message\":\"bad json\"}".utf8))
                }
                lock.lock()
                guard var rec = projects[id] else {
                    lock.unlock()
                    return ("404 Not Found", "application/json", [], Data("{\"code\":\"edit_project_not_found\",\"message\":\"not found\"}".utf8))
                }
                rec.recipe = payload.recipe
                if let t = payload.title, !t.isEmpty { rec.title = t }
                rec.revision += 1
                projects[id] = rec
                putHistory.append((id, payload.recipe, body))
                let out = encodeProjectJSON(rec)
                lock.unlock()
                return ("200 OK", "application/json", [], Data(out.utf8))
            }
        }

        // POST /projects/{id}/analyze
        if method == "POST", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/analyze") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/analyze".count)
            if let id = Int(mid) {
                lock.lock()
                guard var rec = projects[id] else {
                    lock.unlock()
                    return ("404 Not Found", "application/json", [], Data("{\"code\":\"edit_project_not_found\",\"message\":\"not found\"}".utf8))
                }
                analyzeCallProjectIDs.append(id)
                rec.status = VideoEditProjectStatus.analyzing
                rec.progress = 0.1
                rec.revision += 1
                projects[id] = rec
                let cb = onAnalyzeStarted
                let out = encodeProjectJSON(rec)
                lock.unlock()
                cb?(id)
                return ("200 OK", "application/json", [], Data(out.utf8))
            }
        }

        // POST /projects/{id}/cancel
        if method == "POST", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/cancel") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/cancel".count)
            if let id = Int(mid) {
                lock.lock()
                cancelCallProjectIDs.append(id)
                let shouldFail = failCancelProjectIDs.contains(id)
                let leaveAnalyzing = cancelLeavesAnalyzingProjectIDs.contains(id)
                if !shouldFail && !leaveAnalyzing, var rec = projects[id] {
                    rec.status = VideoEditProjectStatus.draft
                    rec.analysisJSON = "{\"kind\":\"trim_intro\",\"status\":\"cancelled\",\"error\":\"\",\"window_ms\":600000,\"cuts\":[]}"
                    rec.revision += 1
                    projects[id] = rec
                }
                lock.unlock()
                if shouldFail {
                    return ("500 Internal Server Error", "application/json", [], Data("{\"code\":\"internal_error\",\"message\":\"cancel rejected\"}".utf8))
                }
                return ("200 OK", "application/json", [], Data("{\"ok\":true}".utf8))
            }
        }

        // POST /projects/{id}/frame-position
        if method == "POST", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/frame-position") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/frame-position".count)
            let projectID = Int(mid) ?? 0
            struct FrameReq: Decodable {
                let video_id: Int
                let at_ms: Int64
                let direction: Int
            }
            if let req = try? JSONDecoder().decode(FrameReq.self, from: Data(body.utf8)) {
                lock.lock()
                framePositionCalls.append((req.video_id, req.at_ms, req.direction))
                let customFrames = frameTimesByVideoID[req.video_id]
                let shouldFail = failFramePosition
                let delayMS = framePositionDelayMS
                let sourceDur = projects[projectID]?.sources.first(where: { $0.videoID == req.video_id })?.durationMS ?? 0
                lock.unlock()

                if delayMS > 0 {
                    Thread.sleep(forTimeInterval: Double(delayMS) / 1000.0)
                }
                if shouldFail {
                    return ("500 Internal Server Error", "application/json", [], Data("{\"code\":\"frame_invalid\",\"message\":\"无法读取帧位置\"}".utf8))
                }
                if sourceDur > 0 && req.at_ms >= sourceDur {
                    return ("400 Bad Request", "application/json", [], Data("{\"code\":\"frame_invalid\",\"message\":\"时间点超出视频时长\"}".utf8))
                }

                // Default 25fps (40ms grid) real-frame generator capped strictly < durationMS (matches backend)
                let frames: [Int64]
                if let customFrames {
                    frames = customFrames
                } else {
                    let base = (max(0, req.at_ms) / 40) * 40
                    let raw = (-50...50).map { base + Int64($0) * 40 }.filter { $0 >= 0 && (sourceDur <= 0 || $0 < sourceDur) }
                    frames = raw.isEmpty ? [0] : raw
                }
                let rawIdx = frames.firstIndex(where: { $0 >= req.at_ms }) ?? (frames.count - 1)
                let targetIdx = max(0, min(frames.count - 1, rawIdx + req.direction))
                let targetMS = frames[targetIdx]
                let ws = frames.first ?? 0
                let we: Int64
                if customFrames == nil && sourceDur > 0 && (req.at_ms + 2000) >= sourceDur {
                    we = sourceDur
                } else {
                    we = frames.last ?? targetMS
                }
                let framesList = frames.map(String.init).joined(separator: ",")
                let json = "{\"at_ms\":\(targetMS),\"window_start_ms\":\(ws),\"window_end_ms\":\(we),\"frame_times_ms\":[\(framesList)]}"
                return ("200 OK", "application/json", [], Data(json.utf8))
            }
        }

        // POST /projects/{id}/preflight
        if method == "POST", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/preflight") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/preflight".count)
            if let id = Int(mid) {
                lock.lock()
                preflightCallProjectIDs.append(id)
                let rec = projects[id]
                lock.unlock()
                if let rec, let trim = rec.recipe.trimIntro {
                    let targets = StudioSeriesEditorModel.enabledTargets(in: trim)
                    var outputsJSON: [String] = []
                    var sourcesJSON: [String] = []
                    for (idx, item) in trim.items.enumerated() {
                        let src = rec.sources.first(where: { $0.videoID == item.videoID })
                        let dur = src?.durationMS ?? 2_700_000
                        let name = src?.name ?? "ep\(idx + 1).mkv"
                        sourcesJSON.append("""
                        {"video_id":\(item.videoID),"display_width":1920,"display_height":1080,"source_version":"v1","name":"\(name)","duration_ms":\(dur),"container":"mkv","size":500000000}
                        """)
                        if StudioSeriesEditorModel.itemProducesOutput(item, targets: targets) {
                            var removed: Int64 = 0
                            for t in targets {
                                let c = StudioSeriesEditorModel.cut(for: t, in: item)
                                if VideoEditCutStatus.hasRange(c.status) {
                                    removed += max(0, c.endMS - c.startMS)
                                }
                            }
                            let outDur = max(1000, dur - removed)
                            outputsJSON.append("""
                            {"publish_mode":"save_copy","seq":\(idx + 1),"video_ids":[\(item.videoID)],"planned_name":"\(name) (去片头片尾).mkv","container":"mkv","video_codec":"h264","encoder":"libx264","width":1920,"height":1080,"frame_rate":"24/1","duration_ms":\(outDur),"estimated_bytes":480000000,"work_bytes":500000000,"free_bytes":100000000000}
                            """)
                        }
                    }
                    let json = """
                    {"project_id":\(rec.id),"revision":\(rec.revision),"kind":"trim_intro","mode":"precise","sources":[\(sourcesJSON.joined(separator: ","))],"outputs":[\(outputsJSON.joined(separator: ","))],"conflicts":[],"fast":{"available":false,"reasons":[],"cut_points":[]},"warnings":[],"errors":[],"ready":\(!outputsJSON.isEmpty ? "true" : "false")}
                    """
                    return ("200 OK", "application/json", [], Data(json.utf8))
                }
            }
        }

        // POST /projects/{id}/queue
        if method == "POST", path.hasPrefix("\(prefix)/projects/"), path.hasSuffix("/queue") {
            let mid = path.dropFirst("\(prefix)/projects/".count).dropLast("/queue".count)
            if let id = Int(mid) {
                lock.lock()
                queueCallProjectIDs.append(id)
                if var rec = projects[id] {
                    rec.status = VideoEditProjectStatus.queued
                    projects[id] = rec
                    let out = "{\"queued\":true,\"project\":\(encodeProjectJSON(rec)),\"unacknowledged\":[]}"
                    lock.unlock()
                    return ("200 OK", "application/json", [], Data(out.utf8))
                }
                lock.unlock()
            }
        }

        // GET /videos/{id}/filmstrip
        if method == "GET", path.hasPrefix("\(prefix)/videos/"), path.hasSuffix("/filmstrip") {
            let mid = path.dropFirst("\(prefix)/videos/".count).dropLast("/filmstrip".count)
            if let vid = Int(mid) {
                var qMap: [String: String] = [:]
                for pair in query.split(separator: "&") {
                    let kv = pair.split(separator: "=", maxSplits: 1)
                    if kv.count == 2 { qMap[String(kv[0])] = String(kv[1]) }
                }
                let sMS = Int64(qMap["start_ms"] ?? "0") ?? 0
                let eMS = Int64(qMap["end_ms"] ?? "0") ?? 0
                let cnt = Int(qMap["count"] ?? "0") ?? 0
                lock.lock()
                filmstripVideoIDs.append(vid)
                filmstripRequests.append((vid, sMS, eMS, cnt))
                lock.unlock()
                let b64 = tinyJPEG.base64EncodedString()
                let json = "{\"source_version\":\"v1\",\"tile_width\":160,\"tile_height\":90,\"exact\":\((eMS - sMS) <= 10_000 ? "true" : "false"),\"frames\":[{\"at_ms\":\(sMS)},{\"at_ms\":\(eMS)}],\"image_base64\":\"\(b64)\"}"
                return ("200 OK", "application/json", [], Data(json.utf8))
            }
        }

        // GET /videos/{id}/still
        if method == "GET", path.hasPrefix("\(prefix)/videos/"), path.hasSuffix("/still") {
            let mid = path.dropFirst("\(prefix)/videos/".count).dropLast("/still".count)
            if let vid = Int(mid) {
                lock.lock()
                stillVideoIDs.append(vid)
                lock.unlock()
                return ("200 OK", "image/jpeg", [("X-Frame-Width", "640"), ("X-Frame-Height", "360")], tinyJPEG)
            }
        }

        return ("404 Not Found", "application/json", [], Data("{\"code\":\"not_found\",\"message\":\"\(method) \(path)\"}".utf8))
    }
}

// MARK: - Part 1: Pure Logic Tests

private func runPureLogicTests() {
    // 1. Grouping, Sorting & Auto-Advance + Anti-Jump Pinning
    do {
        let trim = EditTrimRecipe(
            targets: [VideoEditCutKind.intro, VideoEditCutKind.outro],
            analysisWindowMS: 600_000,
            items: [
                EditTrimItem(videoID: 1, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 150_000),
                    EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_650_000),
                ]),
                EditTrimItem(videoID: 2, cuts: [
                    EditTrimCut(kind: "intro", status: "undetected", startMS: 0, endMS: 0),
                    EditTrimCut(kind: "outro", status: "ambiguous", startMS: 0, endMS: 0),
                ]),
                EditTrimItem(videoID: 3, cuts: [
                    EditTrimCut(kind: "intro", status: "skipped", startMS: 0, endMS: 0),
                    EditTrimCut(kind: "outro", status: "skipped", startMS: 0, endMS: 0),
                ]),
                EditTrimItem(videoID: 4, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 45_000, endMS: 135_000),
                    EditTrimCut(kind: "outro", status: "unreadable", startMS: 0, endMS: 0),
                ]),
            ]
        )

        let grouped = StudioSeriesEditorModel.buildEpisodeRows(trim: trim, analysis: nil, sourcesByID: [:])
        expect(grouped.needsAttention.map(\.videoID) == [2, 4],
               "Logic 1: needsAttention group comes first in original order [2, 4], got \(grouped.needsAttention.map(\.videoID))")
        expect(grouped.resolved.map(\.videoID) == [1, 3],
               "Logic 1: resolved group comes second in original order [1, 3], got \(grouped.resolved.map(\.videoID))")

        // Fix episode 2 intro -> outro still unresolved -> stays on episode 2, switches to outro
        let afterEp2Intro = StudioSeriesEditorModel.settingManualCut(
            videoID: 2, kind: .intro, startMS: 30_000, endMS: 120_000, durationMS: 2_700_000, in: trim
        )!
        let next1 = StudioSeriesEditorModel.nextSelectionAfterResolving(videoID: 2, kind: .intro, in: afterEp2Intro)
        expect(next1?.videoID == 2 && next1?.kind == .outro,
               "Logic 1: stays on ep 2 and switches to remaining unresolved outro")

        // Fix episode 2 outro -> ep 2 resolved -> auto-advances to ep 4 outro
        let afterEp2Outro = StudioSeriesEditorModel.settingSkippedCut(videoID: 2, kind: .outro, in: afterEp2Intro)!
        let next2 = StudioSeriesEditorModel.nextSelectionAfterResolving(videoID: 2, kind: .outro, in: afterEp2Outro)
        expect(next2?.videoID == 4 && next2?.kind == .outro,
               "Logic 1: auto-advances to next unresolved ep 4 outro")

        // Pinning keeps just-resolved ep 2 in needsAttention so row does not jump away
        let pinnedGrouped = StudioSeriesEditorModel.buildEpisodeRows(
            trim: afterEp2Outro, analysis: nil, sourcesByID: [:], pinnedGroupByVideoID: [2: .needsAttention]
        )
        expect(pinnedGrouped.needsAttention.map(\.videoID) == [2, 4],
               "Logic 1: pinned ep 2 stays in place without jumping")
        expect(pinnedGrouped.needsAttention[0].actuallyNeedsAttention == false,
               "Logic 1: pinned ep 2 accurately reports actuallyNeedsAttention == false")

        // Fix ep 4 outro -> all resolved -> stays on ep 4
        let afterEp4 = StudioSeriesEditorModel.settingSkippedCut(videoID: 4, kind: .outro, in: afterEp2Outro)!
        let next3 = StudioSeriesEditorModel.nextSelectionAfterResolving(videoID: 4, kind: .outro, in: afterEp4)
        expect(next3?.videoID == 4 && next3?.kind == .outro,
               "Logic 1: stays on ep 4 when all episodes resolved")
    }

    // 2. All 7 Cut Statuses Export Eligibility & Cell Labels
    do {
        let statuses: [(String, Bool, String)] = [
            (VideoEditCutStatus.unrecognized, false, "还没识别"),
            (VideoEditCutStatus.detected, true, "01:00 – 02:30"),
            (VideoEditCutStatus.manual, true, "01:00 – 02:30"),
            (VideoEditCutStatus.skipped, true, "不剪"),
            (VideoEditCutStatus.undetected, false, "没找到"),
            (VideoEditCutStatus.ambiguous, false, "有多个可能"),
            (VideoEditCutStatus.unreadable, false, "读不出来"),
        ]
        for (st, expectedExportable, expectedText) in statuses {
            let hasRange = VideoEditCutStatus.hasRange(st)
            let cut = EditTrimCut(kind: "intro", status: st, startMS: hasRange ? 60_000 : 0, endMS: hasRange ? 150_000 : 0)
            let trim = EditTrimRecipe(
                targets: ["intro"],
                items: [
                    EditTrimItem(videoID: 1, cuts: [cut, EditTrimCut(kind: "outro")]),
                    EditTrimItem(videoID: 2, cuts: [
                        EditTrimCut(kind: "intro", status: "detected", startMS: 10_000, endMS: 90_000),
                        EditTrimCut(kind: "outro")
                    ]),
                ]
            )
            expect(StudioSeriesEditorModel.canExport(trim: trim, isAnalyzing: false) == expectedExportable,
                   "Logic 2: status '\(st)' exportable == \(expectedExportable)")
            expect(StudioSeriesEditorModel.cellStatusText(cut: cut, targetEnabled: true) == expectedText,
                   "Logic 2: status '\(st)' label == '\(expectedText)' (got '\(StudioSeriesEditorModel.cellStatusText(cut: cut, targetEnabled: true))')")
            expect(StudioSeriesEditorModel.cellStatusText(cut: cut, targetEnabled: false) == "不处理",
                   "Logic 2: disabled target shows '不处理'")
        }

        // All episodes skipped -> exportableEpisodeCount == 0 -> canExport == false
        let allSkipped = EditTrimRecipe(
            targets: ["intro", "outro"],
            items: [
                EditTrimItem(videoID: 1, cuts: [
                    EditTrimCut(kind: "intro", status: "skipped"),
                    EditTrimCut(kind: "outro", status: "skipped"),
                ]),
                EditTrimItem(videoID: 2, cuts: [
                    EditTrimCut(kind: "intro", status: "skipped"),
                    EditTrimCut(kind: "outro", status: "skipped"),
                ]),
            ]
        )
        expect(StudioSeriesEditorModel.unresolvedEpisodeCount(in: allSkipped) == 0, "Logic 2: all-skipped has 0 unresolved")
        expect(StudioSeriesEditorModel.exportableEpisodeCount(in: allSkipped) == 0, "Logic 2: all-skipped has 0 exportable")
        expect(!StudioSeriesEditorModel.canExport(trim: allSkipped, isAnalyzing: false), "Logic 2: all-skipped disables export")

        // Valid ready trim while analyzing -> canExport == false
        let readyTrim = EditTrimRecipe(
            targets: ["intro"],
            items: [
                EditTrimItem(videoID: 1, cuts: [EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 90_000)])
            ]
        )
        expect(StudioSeriesEditorModel.canExport(trim: readyTrim, isAnalyzing: false), "Logic 2: ready trim canExport when idle")
        expect(!StudioSeriesEditorModel.canExport(trim: readyTrim, isAnalyzing: true), "Logic 2: cannot export while analyzing")
    }

    // 3. Manual / Skipped / Re-drag Skipped -> Manual / Undo / Redo Exact Recipe Fields
    do {
        var stack = StudioSeriesUndoStack()
        let initial = EditTrimRecipe(
            targets: ["intro", "outro"],
            analysisWindowMS: 600_000,
            items: [
                EditTrimItem(
                    videoID: 10,
                    removeStartMS: 123, removeEndMS: 456, origin: "detected", confidence: 0.9, detectStatus: "detected", confirmed: true,
                    cuts: [
                        EditTrimCut(kind: "intro", status: "undetected", startMS: 0, endMS: 0, matchRate: 0),
                        EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000, matchRate: 0.91),
                    ]
                )
            ]
        )

        // Set manual intro
        let afterManual = StudioSeriesEditorModel.settingManualCut(
            videoID: 10, kind: .intro, startMS: 15_000, endMS: 105_000, durationMS: 2_700_000, in: initial
        )!
        stack.record(before: initial)
        let mItem = afterManual.items[0]
        expect(mItem.removeStartMS == 0 && mItem.removeEndMS == 0 && mItem.origin == VideoEditOrigin.manual &&
               mItem.confidence == 0 && mItem.detectStatus == "" && mItem.confirmed == false,
               "Logic 3: manual write zeroes all legacy fields")
        let mIntro = StudioSeriesEditorModel.cut(for: .intro, in: mItem)
        let mOutro = StudioSeriesEditorModel.cut(for: .outro, in: mItem)
        expect(mIntro.status == VideoEditCutStatus.manual && mIntro.startMS == 15_000 && mIntro.endMS == 105_000 && mIntro.matchRate == 0,
               "Logic 3: manual intro cut exact fields")
        expect(mOutro.status == VideoEditCutStatus.detected && mOutro.startMS == 2_500_000 && mOutro.endMS == 2_620_000,
               "Logic 3: manual intro preserves outro cut")

        // Mark skipped
        let afterSkip = StudioSeriesEditorModel.settingSkippedCut(videoID: 10, kind: .intro, in: afterManual)!
        stack.record(before: afterManual)
        let sIntro = StudioSeriesEditorModel.cut(for: .intro, in: afterSkip.items[0])
        expect(sIntro.status == VideoEditCutStatus.skipped && sIntro.startMS == 0 && sIntro.endMS == 0 && sIntro.matchRate == 0,
               "Logic 3: skipped zeroes start/end/matchRate")

        // Drag on skipped -> becomes manual again
        let afterRedrag = StudioSeriesEditorModel.settingManualCut(
            videoID: 10, kind: .intro, startMS: 20_000, endMS: 110_000, durationMS: 2_700_000, in: afterSkip
        )!
        stack.record(before: afterSkip)
        let rIntro = StudioSeriesEditorModel.cut(for: .intro, in: afterRedrag.items[0])
        expect(rIntro.status == VideoEditCutStatus.manual && rIntro.startMS == 20_000 && rIntro.endMS == 110_000,
               "Logic 3: dragging on skipped switches back to manual")

        // Undo -> back to skipped
        let undo1 = stack.undo(current: afterRedrag)!
        expect(StudioSeriesEditorModel.cut(for: .intro, in: undo1.items[0]).status == VideoEditCutStatus.skipped,
               "Logic 3: undo #1 restores skipped")
        // Undo -> back to first manual (15_000..105_000)
        let undo2 = stack.undo(current: undo1)!
        let u2Intro = StudioSeriesEditorModel.cut(for: .intro, in: undo2.items[0])
        expect(u2Intro.status == VideoEditCutStatus.manual && u2Intro.startMS == 15_000 && u2Intro.endMS == 105_000,
               "Logic 3: undo #2 restores manual 15000..105000")
        // Redo -> back to skipped
        let redo1 = stack.redo(current: undo2)!
        expect(StudioSeriesEditorModel.cut(for: .intro, in: redo1.items[0]).status == VideoEditCutStatus.skipped,
               "Logic 3: redo restores skipped")
    }

    // 4. Merge Server Analysis Results (Preserves manual & skipped)
    do {
        let local = EditTrimRecipe(
            targets: ["intro", "outro"],
            items: [
                EditTrimItem(videoID: 1, cuts: [
                    EditTrimCut(kind: "intro", status: "manual", startMS: 10_000, endMS: 100_000),
                    EditTrimCut(kind: "outro", status: ""),
                ]),
                EditTrimItem(videoID: 2, cuts: [
                    EditTrimCut(kind: "intro", status: "skipped"),
                    EditTrimCut(kind: "outro", status: "undetected"),
                ]),
            ]
        )
        let serverJSON = """
        {
          "id": 99, "kind": "trim_intro", "title": "T", "status": "draft", "revision": 3, "mode": "precise",
          "recipe": {
            "v": 1,
            "trim_intro": {
              "targets": ["intro", "outro"],
              "analysis_window_ms": 600000,
              "items": [
                {"video_id": 1, "cuts": [
                  {"kind": "intro", "status": "detected", "start_ms": 5000, "end_ms": 95000, "match_rate": 0.9},
                  {"kind": "outro", "status": "detected", "start_ms": 2450000, "end_ms": 2600000, "match_rate": 0.92}
                ]},
                {"video_id": 2, "cuts": [
                  {"kind": "intro", "status": "detected", "start_ms": 1000, "end_ms": 80000, "match_rate": 0.9},
                  {"kind": "outro", "status": "ambiguous", "start_ms": 0, "end_ms": 0, "match_rate": 0}
                ]}
              ]
            }
          },
          "analysis": {
            "kind": "trim_intro", "status": "completed", "window_ms": 600000,
            "cuts": [
              {"video_id": 1, "kind": "outro", "status": "detected", "start_ms": 2450000, "end_ms": 2600000, "duration_ms": 2712345}
            ]
          }
        }
        """
        let serverProj = try! JSONDecoder().decode(EditProjectView.self, from: Data(serverJSON.utf8))
        let merged = StudioSeriesEditorModel.mergeServerAnalysis(into: local, serverProject: serverProj)
        let ep1Intro = StudioSeriesEditorModel.cut(for: .intro, in: merged.items[0])
        let ep1Outro = StudioSeriesEditorModel.cut(for: .outro, in: merged.items[0])
        let ep2Intro = StudioSeriesEditorModel.cut(for: .intro, in: merged.items[1])
        let ep2Outro = StudioSeriesEditorModel.cut(for: .outro, in: merged.items[1])

        expect(ep1Intro.status == "manual" && ep1Intro.startMS == 10_000 && ep1Intro.endMS == 100_000,
               "Logic 4: merge NEVER overwrites manual cut")
        expect(ep1Outro.status == "detected" && ep1Outro.startMS == 2_450_000 && ep1Outro.endMS == 2_600_000,
               "Logic 4: merge applies detected outro")
        expect(ep2Intro.status == "skipped" && ep2Intro.startMS == 0 && ep2Intro.endMS == 0,
               "Logic 4: merge NEVER overwrites skipped cut")
        expect(ep2Outro.status == "ambiguous" && ep2Outro.startMS == 0 && ep2Outro.endMS == 0,
               "Logic 4: merge updates undetected to ambiguous")

        // Duration prefers analysis.cuts.duration_ms over sources
        let sourcesByID = [1: EditSourceInfo(videoID: 1, durationMS: 2_700_000)]
        let resolvedDur = StudioSeriesEditorModel.resolvedDurationMS(videoID: 1, analysis: serverProj.analysis, sourcesByID: sourcesByID)
        expect(resolvedDur == 2_712_345, "Logic 4: duration prefers analysis.cuts.duration_ms (got \(resolvedDur))")
        let fallbackDur = StudioSeriesEditorModel.resolvedDurationMS(
            videoID: 2, analysis: serverProj.analysis, sourcesByID: [2: EditSourceInfo(videoID: 2, durationMS: 2_650_000)]
        )
        expect(fallbackDur == 2_650_000, "Logic 4: duration falls back to sources when analysis lacks videoID")
    }

    // 5. Target Toggle: Keep Data & At Least One Target Required
    do {
        let trim = EditTrimRecipe(
            targets: ["intro", "outro"],
            items: [
                EditTrimItem(videoID: 1, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 150_000),
                    EditTrimCut(kind: "outro", status: "manual", startMS: 2_480_000, endMS: 2_620_000),
                ])
            ]
        )
        let introOnly = StudioSeriesEditorModel.togglingTarget(.outro, in: trim)!
        expect(introOnly.targets == ["intro"], "Logic 5: disabling outro leaves targets=['intro']")
        let preservedOutro = StudioSeriesEditorModel.cut(for: .outro, in: introOnly.items[0])
        expect(preservedOutro.status == "manual" && preservedOutro.startMS == 2_480_000 && preservedOutro.endMS == 2_620_000,
               "Logic 5: disabling outro preserves outro cut data")

        // Cannot disable the last remaining target
        expect(StudioSeriesEditorModel.togglingTarget(.intro, in: introOnly) == nil,
               "Logic 5: refusing to disable last remaining target")

        // Re-enabling outro restores previous data
        let restored = StudioSeriesEditorModel.togglingTarget(.outro, in: introOnly)!
        expect(restored.targets == ["intro", "outro"], "Logic 5: re-enabling outro restores canonical targets")
        let restoredOutro = StudioSeriesEditorModel.cut(for: .outro, in: restored.items[0])
        expect(restoredOutro.status == "manual" && restoredOutro.startMS == 2_480_000 && restoredOutro.endMS == 2_620_000,
               "Logic 5: re-enabling outro preserves cut data")
    }

    // 6. Drag Selection -> Full-Movie Time Conversion (Intro & Outro Offset)
    do {
        // 45-minute episode (2,700,000 ms)
        let introWin = StudioSeriesEditorModel.windowRange(for: .intro, durationMS: 2_700_000)
        expect(introWin.startMS == 0 && introWin.endMS == 600_000, "Logic 6: intro window is [0, 600000]")

        let outroWin = StudioSeriesEditorModel.windowRange(for: .outro, durationMS: 2_700_000)
        expect(outroWin.startMS == 2_400_000 && outroWin.endMS == 2_700_000, "Logic 6: outro window is [2400000, 2700000]")

        let draggedOutro = StudioSeriesEditorModel.dragSelectionToTimeRange(
            startNormalizedX: 0.2, endNormalizedX: 0.8, in: outroWin, durationMS: 2_700_000
        )
        expect(draggedOutro?.startMS == 2_460_000 && draggedOutro?.endMS == 2_640_000,
               "Logic 6: outro drag [0.2, 0.8] maps to full-movie [2460000, 2640000] (got \(String(describing: draggedOutro)))")

        // Right-to-left drag reverses cleanly
        let reverseDrag = StudioSeriesEditorModel.dragSelectionToTimeRange(
            startNormalizedX: 0.75, endNormalizedX: 0.25, in: outroWin, durationMS: 2_700_000
        )
        expect(reverseDrag?.startMS == 2_475_000 && reverseDrag?.endMS == 2_625_000,
               "Logic 6: reverse drag normalizes start < end")

        // Tiny click < 500ms rejected
        expect(StudioSeriesEditorModel.dragSelectionToTimeRange(
            startNormalizedX: 0.5, endNormalizedX: 0.5005, in: outroWin, durationMS: 2_700_000
        ) == nil, "Logic 6: sub-500ms accidental drag rejected")

        // Short 4-minute video (240,000 ms): windows are half duration (120,000 ms each, non-overlapping)
        let shortIntro = StudioSeriesEditorModel.windowRange(for: .intro, durationMS: 240_000)
        let shortOutro = StudioSeriesEditorModel.windowRange(for: .outro, durationMS: 240_000)
        expect(shortIntro.startMS == 0 && shortIntro.endMS == 120_000, "Logic 6: short video intro window is first half")
        expect(shortOutro.startMS == 120_000 && shortOutro.endMS == 240_000, "Logic 6: short video outro window is second half")
    }

    // 7. EDL Cut Preview URL Pure Function (Chinese + Comma/Space/Semicolon UTF-8 Byte Length)
    do {
        let chinesePath = "/Users/影库/雾港 第01集, 导演版;1.mkv"
        let expectedBytes = chinesePath.utf8.count
        expect(expectedBytes != chinesePath.count, "Logic 7: UTF-8 byte count (\(expectedBytes)) differs from Character count (\(chinesePath.count))")

        func buildSeriesEDL(_ segs: [StudioEDLSegment]) -> String? {
            StudioMPVEDLBuilder.buildURL(segments: segs.map {
                StudioMPVEDLSegment(
                    target: $0.target,
                    startMS: Int64(($0.startSeconds * 1000.0).rounded()),
                    durationMS: Int64(($0.durationSeconds * 1000.0).rounded())
                )
            })
        }

        // Middle cut [62_000, 152_000) -> 2s before [60, 2] + 2s after [152, 2]
        let midSegs = StudioSeriesEditorModel.cutPreviewSegments(
            target: chinesePath, cutStartMS: 62_000, cutEndMS: 152_000, durationMS: 2_700_000
        )
        let midEDL = buildSeriesEDL(midSegs)
        let expectedMid = "edl://%\(expectedBytes)%\(chinesePath),60,2;%\(expectedBytes)%\(chinesePath),152,2"
        expect(midEDL == expectedMid, "Logic 7: middle cut EDL exact UTF-8 format (got \(String(describing: midEDL)))")

        // Intro starting at 0 [0, 93_500) -> only post-cut segment [93.5, 2]
        let startZeroSegs = StudioSeriesEditorModel.cutPreviewSegments(
            target: chinesePath, cutStartMS: 0, cutEndMS: 93_500, durationMS: 2_700_000
        )
        let startZeroEDL = buildSeriesEDL(startZeroSegs)
        expect(startZeroEDL == "edl://%\(expectedBytes)%\(chinesePath),93.5,2",
               "Logic 7: start=0 intro produces only post-cut segment (got \(String(describing: startZeroEDL)))")

        // Outro reaching EOF [2_610_000, 2_700_000] -> only pre-cut segment [2608, 2]
        let eofSegs = StudioSeriesEditorModel.cutPreviewSegments(
            target: chinesePath, cutStartMS: 2_610_000, cutEndMS: 2_700_000, durationMS: 2_700_000
        )
        let eofEDL = buildSeriesEDL(eofSegs)
        expect(eofEDL == "edl://%\(expectedBytes)%\(chinesePath),2608,2",
               "Logic 7: outro reaching EOF produces only pre-cut segment (got \(String(describing: eofEDL)))")
    }

    // 8. Legacy Draft Local Conversion
    do {
        let legacy = EditTrimRecipe(
            targets: nil,
            analysisWindowMS: 600_000,
            items: [
                EditTrimItem(videoID: 1, removeStartMS: 12_000, removeEndMS: 95_000, origin: "detected", confidence: 0.9, detectStatus: "detected", confirmed: true, cuts: nil),
                EditTrimItem(videoID: 2, removeStartMS: 10_000, removeEndMS: 90_000, origin: "detected", confidence: 0.8, detectStatus: "detected", confirmed: false, cuts: nil),
                EditTrimItem(videoID: 3, removeStartMS: 0, removeEndMS: 0, origin: "manual", confidence: 0, detectStatus: "", confirmed: true, cuts: nil),
            ]
        )
        expect(StudioSeriesEditorModel.isLegacyDraft(legacy), "Logic 8: detects legacy draft with nil targets")
        let converted = StudioSeriesEditorModel.convertLegacyToNewMode(legacy)
        expect(converted.targets == ["intro"], "Logic 8: converted legacy targets == ['intro']")
        let c1 = StudioSeriesEditorModel.cut(for: .intro, in: converted.items[0])
        let c2 = StudioSeriesEditorModel.cut(for: .intro, in: converted.items[1])
        let c3 = StudioSeriesEditorModel.cut(for: .intro, in: converted.items[2])
        expect(c1.status == "manual" && c1.startMS == 12_000 && c1.endMS == 95_000,
               "Logic 8: confirmed legacy with range -> manual")
        expect(c2.status == "" && c2.startMS == 0 && c2.endMS == 0,
               "Logic 8: unconfirmed legacy -> empty status")
        expect(c3.status == "" && c3.startMS == 0 && c3.endMS == 0,
               "Logic 8: confirmed legacy with empty range -> empty status")
        expect(converted.items.allSatisfy { $0.removeStartMS == 0 && $0.removeEndMS == 0 && !$0.confirmed },
               "Logic 8: legacy single-range fields zeroed")
    }

    // 9. Remove Episode Guard (>= 1 item required)
    do {
        let twoEp = EditTrimRecipe(targets: ["intro"], items: [EditTrimItem(videoID: 1), EditTrimItem(videoID: 2)])
        let oneEp = StudioSeriesEditorModel.removingEpisode(videoID: 1, in: twoEp)!
        expect(oneEp.items.map(\.videoID) == [2], "Logic 9: removes ep 1 cleanly")
        expect(StudioSeriesEditorModel.removingEpisode(videoID: 2, in: oneEp) == nil,
               "Logic 9: refuses to remove last remaining episode")
    }
}

// MARK: - Part 2: Offscreen NSWindow Real-Click & Stub-Server E2E Tests

@MainActor
private func runOffscreenWindowE2ETests(stub: SeriesStubServer, profile: ServerProfile) {
    // E2E 1: Full Flow — Open -> Auto-Analyze (SSE + merge) -> Resolve (Skip + Outro Drag + Frame-Step) -> Export (Preflight + Queue)
    stub.reset()
    do {
        let initialRecipe = EditRecipe(
            v: 1,
            trimIntro: EditTrimRecipe(
                targets: ["intro", "outro"],
                analysisWindowMS: 600_000,
                items: [
                    EditTrimItem(videoID: 101, cuts: [EditTrimCut(kind: "intro"), EditTrimCut(kind: "outro")]),
                    EditTrimItem(videoID: 102, cuts: [EditTrimCut(kind: "intro"), EditTrimCut(kind: "outro")]),
                    EditTrimItem(videoID: 103, cuts: [EditTrimCut(kind: "intro"), EditTrimCut(kind: "outro")]),
                ]
            )
        )
        let sources = [
            EditSourceInfo(videoID: 101, name: "雾港 E01.mkv", title: "雾港 第 01 集", durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "24/1", sourceVersion: "v101"),
            EditSourceInfo(videoID: 102, name: "雾港 E02.mkv", title: "雾港 第 02 集", durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "24/1", sourceVersion: "v102"),
            EditSourceInfo(videoID: 103, name: "雾港 E03.mkv", title: "雾港 第 03 集", durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "24/1", sourceVersion: "v103"),
        ]
        stub.setProject(.init(
            id: 501, title: "雾港 第 01–03 集", status: "draft", revision: 1, progress: 0,
            recipe: initialRecipe, analysisJSON: nil, sources: sources
        ))
        stub.frameTimesByVideoID[103] = [2_459_917, 2_459_958, 2_460_000, 2_460_042, 2_460_083, 2_640_000]

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        // When analyze starts, complete it shortly after with ep101 resolved, ep102 intro undetected, ep103 outro ambiguous
        stub.onAnalyzeStarted = { pid in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) {
                stub.updateProject(pid) { rec in
                    rec.status = "draft"
                    rec.progress = 1.0
                    rec.revision += 1
                    rec.recipe.trimIntro = EditTrimRecipe(
                        targets: ["intro", "outro"],
                        analysisWindowMS: 600_000,
                        items: [
                            EditTrimItem(videoID: 101, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 150_000, matchRate: 0.95),
                                EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_650_000, matchRate: 0.94),
                            ]),
                            EditTrimItem(videoID: 102, cuts: [
                                EditTrimCut(kind: "intro", status: "undetected", startMS: 0, endMS: 0),
                                EditTrimCut(kind: "outro", status: "detected", startMS: 2_510_000, endMS: 2_660_000, matchRate: 0.92),
                            ]),
                            EditTrimItem(videoID: 103, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 50_000, endMS: 140_000, matchRate: 0.96),
                                EditTrimCut(kind: "outro", status: "ambiguous", startMS: 0, endMS: 0),
                            ]),
                        ]
                    )
                    rec.analysisJSON = """
                    {"kind":"trim_intro","status":"completed","error":"","window_ms":600000,"cuts":[
                      {"video_id":101,"kind":"intro","status":"detected","start_ms":60000,"end_ms":150000,"duration_ms":2700000},
                      {"video_id":102,"kind":"intro","status":"undetected","start_ms":0,"end_ms":0,"duration_ms":2700000},
                      {"video_id":103,"kind":"outro","status":"ambiguous","start_ms":0,"end_ms":0,"duration_ms":2700000}
                    ]}
                    """
                }
                Task { @MainActor in
                    let evJSON = "{\"project_id\":\(pid),\"item_id\":0,\"status\":\"draft\",\"item_status\":\"\",\"phase\":\"done\",\"progress\":1.0}"
                    if let ev = try? JSONDecoder().decode(VideoEditStateEvent.self, from: Data(evJSON.utf8)) {
                        appState.emitVideoEditSSE(ev)
                    }
                }
            }
        }

        var didCloseAfterExport = false
        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [101, 102, 103], projectID: 501, title: "雾港")
        let view = StudioSeriesEditorView(request: req) { didCloseAfterExport = true }
            .environment(appState)
            .frame(width: 1120, height: 740)

        let hosting = FirstMouseHostingView(rootView: view)
        let win = makeStrictStudioWindow(width: 1120, height: 740)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Wait for auto-analyze to trigger and finish via SSE
        let analyzed = waitUntil(timeout: 4.0) {
            stub.analyzeCallProjectIDs.contains(501) &&
            (appState.activeStudioSession as? StudioDraftSession)?.project?.analysis?.status == "completed"
        }
        expect(analyzed, "E2E 1: opening empty-status series auto-started analyze and merged results via SSE")

        let draft = appState.activeStudioSession as? StudioDraftSession
        expect(draft?.recipe.trimIntro?.items.count == 3, "E2E 1: 3 episodes loaded after analysis")

        // Verify top-bar Back button receives hitTest (no safe-area occlusion)
        let backPt = NSPoint(x: 106, y: win.frame.height - 27)
        expect(hosting.hitTest(backPt) != nil, "E2E 1: top-bar Back button receives hitTest")

        // Right inspector on ep 102 (undetected intro):
        // Buttons top-to-bottom: [0] 片头 chip, [1] 片尾 chip, [2] 不剪片头, [3] 从这批移出
        pumpRunLoop(0.15)
        let insp1 = inspectorButtons(in: win)
        expect(insp1.count >= 4, "E2E 1: inspector rendered expected buttons for ep 102 (got \(insp1.count))")
        if insp1.count >= 4 {
            clickRect(in: win, insp1[insp1.count - 2]) // "不剪片头" (just above "从这批移出")
        }

        let skippedSaved = waitUntil(timeout: 2.5) {
            guard let t = draft?.recipe.trimIntro else { return false }
            let c102 = StudioSeriesEditorModel.cut(for: .intro, in: t.items[1])
            return c102.status == VideoEditCutStatus.skipped
        }
        expect(skippedSaved, "E2E 1: ep 102 intro marked skipped and auto-advanced to ep 103 outro")

        // Wait briefly for ep 103 outro filmstrip layout, then drag on filmstrip [0.2 -> 0.8] -> maps to [2_460_000, 2_640_000]
        pumpRunLoop(0.15)
        // Inspector inner x is [winW - 382, winW - 18] (width 364pt).
        // Filmstrip sits 6pt + 10pt overview bar + 6pt + 28pt (half of 56pt filmstrip) = 50pt below the ruler row ("全部" button at index 4).
        let inspBeforeDrag = inspectorButtons(in: win)
        let stripLeft = win.frame.width - 382.0
        let stripWidth: CGFloat = 364.0
        let rulerMinY = inspBeforeDrag.count >= 5
            ? inspBeforeDrag[4].minY
            : (inspBeforeDrag.first?.minY ?? (win.frame.height - 96.0)) - (12.0 + 204.75 + 12.0 + 26.0)
        let stripMidY = rulerMinY - (6.0 + 10.0 + 6.0 + 28.0)
        sendDrag(
            in: win,
            from: NSPoint(x: stripLeft + stripWidth * 0.2, y: stripMidY),
            to: NSPoint(x: stripLeft + stripWidth * 0.8, y: stripMidY)
        )

        let outroDragged = waitUntil(timeout: 2.5) {
            guard let t = draft?.recipe.trimIntro else { return false }
            let c103 = StudioSeriesEditorModel.cut(for: .outro, in: t.items[2])
            return c103.status == VideoEditCutStatus.manual && c103.startMS >= 2_450_000 && c103.endMS <= 2_650_000
        }
        expect(outroDragged, "E2E 1: dragging ep 103 outro filmstrip wrote manual full-movie range")

        // Now ep 103 outro has a range -> endpoint fine-tune bar is visible:
        // Buttons top-to-bottom: [0] 片头, [1] 片尾, [2] zoomOut, [3] zoomIn, [4] 全部, [5] 起点, [6] 终点, [7] stepPrev, [8] stepNext, [9] 试播切口, [10] 不剪片尾, [11] 从这批移出
        pumpRunLoop(0.15)
        let insp2 = inspectorButtons(in: win)
        let beforeStepStart = draft?.recipe.trimIntro.map { StudioSeriesEditorModel.cut(for: .outro, in: $0.items[2]).startMS } ?? 0
        expect(insp2.count >= 9, "E2E 1: endpoint fine-tune buttons mounted for manual cut (got \(insp2.count))")
        if insp2.count >= 9 {
            clickRect(in: win, insp2[8]) // stepNext
        }
        let stepped = waitUntil(timeout: 2.0) {
            (draft?.recipe.trimIntro.map { StudioSeriesEditorModel.cut(for: .outro, in: $0.items[2]).startMS } ?? 0) == 2_460_042
        }
        expect(stepped, "E2E 1: frame-position stepped ep 103 outro start endpoint to exact frame 2460042 (got \(String(describing: draft?.recipe.trimIntro.map { StudioSeriesEditorModel.cut(for: .outro, in: $0.items[2]).startMS })))")

        // Top bar buttons left-to-right (idle): [0] Back, [1] 片头, [2] 片尾, [3] Undo, [4] Redo, [5] 重新识别, [6] 导出 3 集…
        let tb1 = topBarButtons(in: win)
        expect(tb1.count >= 7, "E2E 1: top bar rendered all 7 buttons (got \(tb1.count))")
        if tb1.count >= 7 {
            clickRect(in: win, tb1[3]) // Undo
        }
        let undone = waitUntil(timeout: 1.5) {
            (draft?.recipe.trimIntro.map { StudioSeriesEditorModel.cut(for: .outro, in: $0.items[2]).startMS } ?? 0) == beforeStepStart
        }
        expect(undone, "E2E 1: Undo reverted frame step")
        if tb1.count >= 7 {
            clickRect(in: win, tb1[4]) // Redo
        }

        // Wait for autosave PUT to hit server
        let putPersisted = waitUntil(timeout: 2.5) { !stub.putHistory.isEmpty }
        expect(putPersisted, "E2E 1: edits persisted via PUT /recipe")

        // Click Export primary button (rightmost top-bar button) -> opens StudioCommonExportSheet -> preflight runs -> click confirm -> queues & closes!
        let tbExport = topBarButtons(in: win)
        if let exportBtn = tbExport.last {
            clickRect(in: win, exportBtn)
        } else {
            expect(false, "E2E 1: top-bar Export button found")
        }
        let preflighted = waitUntil(timeout: 3.0) { stub.preflightCallProjectIDs.contains(501) }
        expect(preflighted, "E2E 1: export sheet called POST /preflight")

        // Wait until sheet preflight completes AND confirmation button is enabled
        pumpRunLoop(0.25)
        let sBtns = sheetButtons(in: win)
        expect(sBtns.count >= 2, "E2E 1: export sheet rendered Cancel & Confirm buttons (got \(sBtns.count))")
        if let confirmBtn = sBtns.last {
            clickRect(in: win, confirmBtn) // rightmost bottom button in sheet = primary "导出 3 集"
        }

        let queued = waitUntil(timeout: 3.0) { stub.queueCallProjectIDs.contains(501) && didCloseAfterExport }
        expect(queued, "E2E 1: export queued and editor closed cleanly")
        expect(appState.statusRefreshCount >= 1, "E2E 1: refreshed global video edit status count after queue")

        win.contentView = nil
        win.close()
    }

    // E2E 2: Back/Close During Analysis Does NOT Cancel Server; Reopen Resumes Progress & Merges; Cancel Button DOES Cancel
    stub.reset()
    do {
        let initialRecipe = EditRecipe(
            v: 1,
            trimIntro: EditTrimRecipe(
                targets: ["intro", "outro"],
                items: [
                    EditTrimItem(videoID: 201, cuts: [EditTrimCut(kind: "intro"), EditTrimCut(kind: "outro")]),
                    EditTrimItem(videoID: 202, cuts: [EditTrimCut(kind: "intro"), EditTrimCut(kind: "outro")]),
                ]
            )
        )
        let sources = [
            EditSourceInfo(videoID: 201, name: "E01.mkv", title: "第 1 集", durationMS: 1_800_000, displayWidth: 1920, displayHeight: 1080),
            EditSourceInfo(videoID: 202, name: "E02.mkv", title: "第 2 集", durationMS: 1_800_000, displayWidth: 1920, displayHeight: 1080),
        ]
        // Project already analyzing on server (progress 0.45)
        stub.setProject(.init(
            id: 502, title: "进行中剧集", status: "analyzing", revision: 2, progress: 0.45,
            recipe: initialRecipe, analysisJSON: nil, sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        var closedBack = false
        let req1 = StudioEditorRequest(kind: .trimIntro, videoIDs: [201, 202], projectID: 502, title: "进行中剧集")
        let win1 = makeStrictStudioWindow()
        let host1 = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req1) { closedBack = true }
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win1.contentView = host1
        host1.frame = win1.contentView!.bounds
        win1.orderBack(nil)

        let openedAnalyzing = waitUntil(timeout: 2.5) {
            (appState.activeStudioSession as? StudioDraftSession)?.project?.status == "analyzing"
        }
        expect(openedAnalyzing, "E2E 2: opened analyzing project 502")

        // Click Back while analyzing (leftmost top-bar button) -> must close WITHOUT calling POST /cancel
        pumpRunLoop(0.1)
        let tbAnalyzing = topBarButtons(in: win1)
        expect(!tbAnalyzing.isEmpty, "E2E 2: Back button mounted while analyzing")
        if let backBtn = tbAnalyzing.first {
            clickRect(in: win1, backBtn)
        }
        let backDone = waitUntil(timeout: 2.0) { closedBack }
        expect(backDone, "E2E 2: Back closed immediately during analysis")
        expect(stub.cancelCallProjectIDs.isEmpty, "E2E 2: Back during analysis did NOT cancel server analysis")
        win1.contentView = nil
        win1.close()

        // Reopen the SAME analyzing project -> should resume progress and merge when server completes (via low-freq poll without SSE!)
        let req2 = StudioEditorRequest(kind: .trimIntro, videoIDs: [201, 202], projectID: 502, title: "进行中剧集")
        let win2 = makeStrictStudioWindow()
        let host2 = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req2) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win2.contentView = host2
        host2.frame = win2.contentView!.bounds
        win2.orderBack(nil)

        let reopened = waitUntil(timeout: 2.5) {
            (appState.activeStudioSession as? StudioDraftSession)?.project?.status == "analyzing"
        }
        expect(reopened, "E2E 2: reopened analyzing project 502 and attached to progress")

        // Finish on server WITHOUT sending SSE (verifies low-frequency polling fallback!)
        stub.updateProject(502) { rec in
            rec.status = "draft"
            rec.progress = 1.0
            rec.revision += 1
            rec.recipe.trimIntro = EditTrimRecipe(
                targets: ["intro", "outro"],
                items: [
                    EditTrimItem(videoID: 201, cuts: [
                        EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 90_000),
                        EditTrimCut(kind: "outro", status: "detected", startMS: 1_650_000, endMS: 1_750_000),
                    ]),
                    EditTrimItem(videoID: 202, cuts: [
                        EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 88_000),
                        EditTrimCut(kind: "outro", status: "detected", startMS: 1_640_000, endMS: 1_740_000),
                    ]),
                ]
            )
            rec.analysisJSON = "{\"kind\":\"trim_intro\",\"status\":\"completed\",\"error\":\"\",\"window_ms\":600000,\"cuts\":[]}"
        }

        let mergedViaPoll = waitUntil(timeout: 4.0) {
            guard let d = appState.activeStudioSession as? StudioDraftSession else { return false }
            return d.project?.status == "draft" &&
                d.recipe.trimIntro?.items.first?.cuts?.first?.status == VideoEditCutStatus.detected
        }
        expect(mergedViaPoll, "E2E 2: low-frequency polling fallback caught completion and merged detected cuts")
        win2.contentView = nil
        win2.close()

        // Explicit Cancel button DOES call POST /cancel
        stub.updateProject(502) { rec in
            rec.status = "analyzing"
            rec.progress = 0.2
            rec.analysisJSON = nil
        }
        let req3 = StudioEditorRequest(kind: .trimIntro, videoIDs: [201, 202], projectID: 502, title: "进行中剧集")
        let win3 = makeStrictStudioWindow()
        let host3 = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req3) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win3.contentView = host3
        host3.frame = win3.contentView!.bounds
        win3.orderBack(nil)

        let readyToCancel = waitUntil(timeout: 2.5) {
            !bannerButtons(in: win3).isEmpty
        }
        expect(readyToCancel, "E2E 2: Cancel button visible in analyzing banner")
        if let cancelBtn = bannerButtons(in: win3).last {
            clickRect(in: win3, cancelBtn)
        }
        let cancelledOnServer = waitUntil(timeout: 2.5) { stub.cancelCallProjectIDs.contains(502) }
        expect(cancelledOnServer, "E2E 2: clicking Cancel explicitly called POST /cancel on project 502")
        win3.contentView = nil
        win3.close()
    }

    // E2E 3: Legacy Draft (targets empty) — No Write on Open/Close; First Real Edit Persists Converted New-Mode Recipe
    stub.reset()
    do {
        let legacyRecipe = EditRecipe(
            v: 1,
            trimIntro: EditTrimRecipe(
                targets: nil,
                analysisWindowMS: 600_000,
                items: [
                    EditTrimItem(videoID: 301, removeStartMS: 5_000, removeEndMS: 85_000, origin: "detected", confidence: 0.9, detectStatus: "detected", confirmed: true, cuts: nil),
                    EditTrimItem(videoID: 302, removeStartMS: 5_000, removeEndMS: 85_000, origin: "detected", confidence: 0.5, detectStatus: "undetected", confirmed: false, cuts: nil),
                ]
            )
        )
        let sources = [
            EditSourceInfo(videoID: 301, name: "Old 01.mkv", title: "旧草稿 01", durationMS: 2_000_000, displayWidth: 1920, displayHeight: 1080),
            EditSourceInfo(videoID: 302, name: "Old 02.mkv", title: "旧草稿 02", durationMS: 2_000_000, displayWidth: 1920, displayHeight: 1080),
        ]
        stub.setProject(.init(
            id: 503, title: "旧草稿", status: "draft", revision: 1, progress: 0,
            recipe: legacyRecipe, analysisJSON: nil, sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        // Open and immediately close without editing -> ZERO PUT, ZERO analyze
        let req1 = StudioEditorRequest(kind: .trimIntro, videoIDs: [301, 302], projectID: 503, title: "旧草稿")
        let win1 = makeStrictStudioWindow()
        let host1 = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req1) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win1.contentView = host1
        host1.frame = win1.contentView!.bounds
        win1.orderBack(nil)
        _ = waitUntil(timeout: 2.0) { (appState.activeStudioSession as? StudioDraftSession)?.isOpening == false }
        pumpRunLoop(0.2)
        win1.contentView = nil
        win1.close()
        pumpRunLoop(0.2)
        expect(stub.putHistory.isEmpty && stub.analyzeCallProjectIDs.isEmpty,
               "E2E 3: opening legacy draft without editing triggers zero PUT and zero analyze")

        // Open again and click "不剪片头" on ep 302 -> writes back converted new-mode recipe with targets=["intro"]!
        let req2 = StudioEditorRequest(kind: .trimIntro, videoIDs: [301, 302], projectID: 503, title: "旧草稿")
        let win2 = makeStrictStudioWindow()
        let host2 = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req2) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win2.contentView = host2
        host2.frame = win2.contentView!.bounds
        win2.orderBack(nil)
        let loadedLegacy = waitUntil(timeout: 2.0) {
            inspectorButtons(in: win2).count >= 3
        }
        expect(loadedLegacy, "E2E 3: legacy draft inspector buttons mounted")
        let legBtns = inspectorButtons(in: win2)
        if legBtns.count >= 3 {
            clickRect(in: win2, legBtns[legBtns.count - 2]) // "不剪片头" (above "从这批移出")
        }
        let savedLegacy = waitUntil(timeout: 2.5) { !stub.putHistory.isEmpty }
        expect(savedLegacy, "E2E 3: first real edit on legacy draft wrote back converted new-mode recipe")
        if let put = stub.putHistory.last?.recipe.trimIntro {
            expect(put.targets == ["intro"], "E2E 3: written targets == ['intro'] (got \(String(describing: put.targets)))")
            let c301 = StudioSeriesEditorModel.cut(for: .intro, in: put.items[0])
            let c302 = StudioSeriesEditorModel.cut(for: .intro, in: put.items[1])
            expect(c301.status == "manual" && c301.startMS == 5_000 && c301.endMS == 85_000,
                   "E2E 3: confirmed legacy ep 301 persisted as manual 5000..85000")
            expect(c302.status == "skipped" && c302.startMS == 0 && c302.endMS == 0,
                   "E2E 3: edited ep 302 persisted as skipped")
        }
        win2.contentView = nil
        win2.close()
    }

    // E2E 4: Source Error Episode (error_code non-empty) -> Can Skip or Remove + Target Toggle Restore + 200-Episode Lazy Loading + 1060x700 Light/Dark
    stub.reset()
    do {
        var items: [EditTrimItem] = []
        var sources: [EditSourceInfo] = []
        for i in 1...200 {
            let vid = 1000 + i
            let isBroken = (i == 1)
            items.append(EditTrimItem(videoID: vid, cuts: [
                EditTrimCut(kind: "intro", status: isBroken ? "unreadable" : "detected", startMS: isBroken ? 0 : 30_000, endMS: isBroken ? 0 : 120_000),
                EditTrimCut(kind: "outro", status: isBroken ? "unreadable" : "detected", startMS: isBroken ? 0 : 2_480_000, endMS: isBroken ? 0 : 2_620_000),
            ]))
            sources.append(EditSourceInfo(
                videoID: vid,
                name: String(format: "Series E%03d.mkv", i),
                title: String(format: "第 %03d 集", i),
                durationMS: isBroken ? 0 : 2_700_000,
                displayWidth: 1920, displayHeight: 1080,
                errorCode: isBroken ? VideoEditErrorCode.sourceMissing : "",
                errorMessage: isBroken ? "原文件已离线" : ""
            ))
        }
        stub.setProject(.init(
            id: 504, title: "200 集长剧", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: items)),
            analysisJSON: nil, sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        // Render at minimum supported window size 1060x700 in light mode too
        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: items.map(\.videoID), projectID: 504, title: "200 集长剧")
        let win = makeStrictStudioWindow(width: 1060, height: 700)
        win.appearance = NSAppearance(named: .aqua)
        let host = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req) {}
                .environment(appState)
                .frame(width: 1060, height: 700)
        )
        win.contentView = host
        host.frame = win.contentView!.bounds
        win.orderBack(nil)

        let loaded200 = waitUntil(timeout: 3.0) {
            (appState.activeStudioSession as? StudioDraftSession)?.sources.count == 200
        }
        expect(loaded200, "E2E 4: loaded 200-episode project at 1060x700 in light mode")
        pumpRunLoop(0.15)

        // Lazy media check: broken ep 1001 is selected first (duration 0 / unavailable) -> 0 filmstrip/still requests for other 199 episodes!
        expect(Set(stub.filmstripVideoIDs).count <= 1 && Set(stub.stillVideoIDs).count <= 1,
               "E2E 4: 200-episode lazy loading fetches media ONLY for selected episode (filmstrip=\(stub.filmstripVideoIDs.count), still=\(stub.stillVideoIDs.count))")

        // Remove broken episode 1001 via "从这批移出" button (bottommost button in inspector)!
        let inspBroken = inspectorButtons(in: win)
        expect(!inspBroken.isEmpty, "E2E 4: inspector buttons mounted for broken episode 1001")
        if let removeBtn = inspBroken.last {
            clickRect(in: win, removeBtn)
        }
        let removedBroken = waitUntil(timeout: 2.0) {
            (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.items.count == 199
        }
        expect(removedBroken, "E2E 4: removed error_code episode 1001 (199 remaining)")

        // Now ep 1002 is selected -> still only fetches media for ep 1002!
        let fetchedSelected = waitUntil(timeout: 2.0) { stub.filmstripVideoIDs.contains(1002) && stub.stillVideoIDs.contains(1002) }
        expect(fetchedSelected, "E2E 4: lazy loading fetched filmstrip & still for newly selected ep 1002")
        expect(Set(stub.filmstripVideoIDs) == [1002], "E2E 4: filmstrip only ever requested for selected ep 1002 (got \(Set(stub.filmstripVideoIDs)))")

        // Toggle off "片尾" target (top bar button index 2: [0] Back, [1] 片头, [2] 片尾)
        let tbTargets = topBarButtons(in: win)
        expect(tbTargets.count >= 3, "E2E 4: top bar target buttons mounted (got \(tbTargets.count))")
        if tbTargets.count >= 3 {
            clickRect(in: win, tbTargets[2]) // disable "片尾"
        }
        let outroOff = waitUntil(timeout: 2.0) {
            (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.targets == ["intro"]
        }
        expect(outroOff, "E2E 4: disabling outro target updated targets=['intro']")
        let preservedOutro = (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.items.first.map {
            StudioSeriesEditorModel.cut(for: .outro, in: $0)
        }
        expect(preservedOutro?.status == "detected" && preservedOutro?.startMS == 2_480_000,
               "E2E 4: disabling outro target preserved episode outro interval")

        let tbTargets2 = topBarButtons(in: win)
        if tbTargets2.count >= 3 {
            clickRect(in: win, tbTargets2[2]) // re-enable "片尾"
        }
        let outroOn = waitUntil(timeout: 2.0) {
            (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.targets == ["intro", "outro"]
        }
        expect(outroOn, "E2E 4: re-enabling outro target restored targets=['intro','outro']")

        (appState.activeStudioSession as? StudioDraftSession)?.shutdownImmediately()
        win.contentView = nil
        win.close()
    }
}

// MARK: - Part 3: Review Regression Tests Covering Issues #1 through #10

@MainActor
private func renderViewBitmap(_ view: NSView) -> NSBitmapImageRep {
    let b = view.bounds
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: max(1, Int(b.width)),
        pixelsHigh: max(1, Int(b.height)),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    view.wantsLayer = true
    view.displayIfNeeded()
    if let layer = view.layer {
        if layer.isGeometryFlipped {
            ctx.cgContext.translateBy(x: 0, y: b.height)
            ctx.cgContext.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx.cgContext)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

private func countRGBPixels(
    in rep: NSBitmapImageRep,
    windowRect: NSRect,
    windowHeight: CGFloat,
    predicate: (Double, Double, Double) -> Bool
) -> Int {
    // NSBitmapImageRep y=0 is TOP of view, while AppKit window coords y=0 is BOTTOM.
    let minX = max(0, Int(floor(windowRect.minX)))
    let maxX = min(rep.pixelsWide - 1, Int(ceil(windowRect.maxX)))
    let topY = max(0, Int(floor(windowHeight - windowRect.maxY)))
    let botY = min(rep.pixelsHigh - 1, Int(ceil(windowHeight - windowRect.minY)))
    guard minX <= maxX && topY <= botY else { return 0 }
    var count = 0
    for y in topY...botY {
        for x in minX...maxX {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                if predicate(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)) {
                    count += 1
                }
            }
        }
    }
    return count
}

private func averageLuminance(
    in rep: NSBitmapImageRep,
    windowRect: NSRect,
    windowHeight: CGFloat
) -> Double {
    let minX = max(0, Int(floor(windowRect.minX)))
    let maxX = min(rep.pixelsWide - 1, Int(ceil(windowRect.maxX)))
    let topY = max(0, Int(floor(windowHeight - windowRect.maxY)))
    let botY = min(rep.pixelsHigh - 1, Int(ceil(windowHeight - windowRect.minY)))
    guard minX <= maxX && topY <= botY else { return 0 }
    var sum = 0.0
    var n = 0
    for y in topY...botY {
        for x in minX...maxX {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                sum += 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
                n += 1
            }
        }
    }
    return n > 0 ? sum / Double(n) : 0
}

@MainActor
private func findLeftScrollView(in root: NSView, maxMidX: CGFloat) -> NSScrollView? {
    if let sv = root as? NSScrollView {
        let rect = sv.convert(sv.bounds, to: nil)
        if rect.midX <= maxMidX && rect.height > 200 {
            return sv
        }
    }
    for sub in root.subviews {
        if let found = findLeftScrollView(in: sub, maxMidX: maxMidX) {
            return found
        }
    }
    return nil
}

@MainActor
private func sendKey(
    in window: NSWindow,
    keyCode: UInt16,
    characters: String = "",
    modifierFlags: NSEvent.ModifierFlags = []
) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let ev = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifierFlags,
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
    ) else { return }
    NSApp.sendEvent(ev)
    pumpRunLoop(0.06)
}

@MainActor
private func runReviewFixRegressionTests(stub: SeriesStubServer, profile: ServerProfile) {
    // -------------------------------------------------------------------------
    // Issue #1: LazyVStack cross-group refresh & selection highlight (5 eps -> 4 move to resolved)
    // Also tests manual move, undo move back, and target toggle move!
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let initialItems = (1...5).map { i in
            EditTrimItem(videoID: 600 + i, cuts: [EditTrimCut(kind: "intro"), EditTrimCut(kind: "outro")])
        }
        let sources = (1...5).map { i in
            EditSourceInfo(
                videoID: 600 + i,
                name: "Show S01E0\(i).mkv",
                title: "第 0\(i) 集",
                durationMS: 2_700_000,
                displayWidth: 1920,
                displayHeight: 1080,
                frameRate: "25/1",
                sourceVersion: "sv\(i)"
            )
        }
        stub.setProject(.init(
            id: 601,
            title: "去片头：Show.S01E01 等 5 个",
            status: "draft",
            revision: 1,
            progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: initialItems)),
            analysisJSON: nil,
            sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        // Complete analysis shortly after start: ep 601..604 detected (move to resolved), ep 605 outro undetected (stays in needsAttention)
        stub.onAnalyzeStarted = { pid in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
                stub.updateProject(pid) { rec in
                    rec.status = "draft"
                    rec.progress = 1.0
                    rec.revision += 1
                    rec.recipe.trimIntro = EditTrimRecipe(
                        targets: ["intro", "outro"],
                        items: [
                            EditTrimItem(videoID: 601, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 240_000),
                                EditTrimCut(kind: "outro", status: "detected", startMS: 2_460_000, endMS: 2_640_000),
                            ]),
                            EditTrimItem(videoID: 602, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 240_000),
                                EditTrimCut(kind: "outro", status: "detected", startMS: 2_460_000, endMS: 2_640_000),
                            ]),
                            EditTrimItem(videoID: 603, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 240_000),
                                EditTrimCut(kind: "outro", status: "detected", startMS: 2_460_000, endMS: 2_640_000),
                            ]),
                            EditTrimItem(videoID: 604, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 240_000),
                                EditTrimCut(kind: "outro", status: "detected", startMS: 2_460_000, endMS: 2_640_000),
                            ]),
                            EditTrimItem(videoID: 605, cuts: [
                                EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 240_000),
                                EditTrimCut(kind: "outro", status: "undetected", startMS: 0, endMS: 0),
                            ]),
                        ]
                    )
                    rec.analysisJSON = "{\"kind\":\"trim_intro\",\"status\":\"completed\",\"error\":\"\",\"window_ms\":600000,\"cuts\":[]}"
                }
                Task { @MainActor in
                    let evJSON = "{\"project_id\":\(pid),\"item_id\":0,\"status\":\"draft\",\"item_status\":\"\",\"phase\":\"done\",\"progress\":1.0}"
                    if let ev = try? JSONDecoder().decode(VideoEditStateEvent.self, from: Data(evJSON.utf8)) {
                        appState.emitVideoEditSSE(ev)
                    }
                }
            }
        }

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [601, 602, 603, 604, 605], projectID: 601, title: "去片头：Show.S01E01 等 5 个")
        let win = makeStrictStudioWindow(width: 1120, height: 740)
        win.appearance = NSAppearance(named: .darkAqua)
        let host = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win.contentView = host
        host.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()

        // Capture BEFORE analysis completion (all 5 rows unrecognized -> 0 coral cut bars)
        _ = waitUntil(timeout: 2.0) { stub.analyzeCallProjectIDs.contains(601) }
        pumpRunLoop(0.03)
        let leftListRect = NSRect(x: 18, y: 120, width: 680, height: 520)
        let repBefore = renderViewBitmap(host)
        let coralBefore = countRGBPixels(in: repBefore, windowRect: leftListRect, windowHeight: win.frame.height) { r, g, b in
            // Coral bar (0.957, 0.247, 0.369) blended on dark surfaceHighlight -> distinct pinkish-red with b > g + 0.04
            r > 0.45 && b > g + 0.03 && r > b + 0.15
        }

        // Wait for analysis completion and 4 rows moving to "都处理好了"
        let finished = waitUntil(timeout: 3.5) {
            (appState.activeStudioSession as? StudioDraftSession)?.project?.analysis?.status == "completed"
        }
        expect(finished, "Issue #1: 5-episode project completed auto-analysis")
        pumpRunLoop(0.15)
        win.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()

        // Deduplicate by Y coordinate in case SwiftUI retains hidden/overlapping focus ring views
        let rawLeftRows = findButtonFrames(in: host).inScroll
            .filter { $0.midX < win.frame.width - 400 && $0.width > 400 && $0.midY < win.frame.height - 90 && $0.midY > 20 }
            .sorted { $0.midY > $1.midY }
        var leftRowsAfter: [NSRect] = []
        for r in rawLeftRows {
            if leftRowsAfter.allSatisfy({ abs($0.midY - r.midY) > 10 }) {
                leftRowsAfter.append(r)
            }
        }
        expect(leftRowsAfter.count == 5, "Issue #1: all 5 rows mounted in LazyVStack after cross-group move (got \(leftRowsAfter.count), raw=\(rawLeftRows.count))")

        let repAfter = renderViewBitmap(host)
        let coralAfter = countRGBPixels(in: repAfter, windowRect: leftListRect, windowHeight: win.frame.height) { r, g, b in
            r > 0.45 && b > g + 0.03 && r > b + 0.15
        }
        expect(coralBefore < 50 && coralAfter > 400,
               "Issue #1: moved rows in '都处理好了' actually refreshed and rendered coral cut bars (before=\(coralBefore), after=\(coralAfter))")

        // Verify EACH of the 4 moved rows specifically renders coral cut bars (not frozen as "还没识别"!)
        if leftRowsAfter.count == 5 {
            for idx in 1...4 {
                let rowCoral = countRGBPixels(in: repAfter, windowRect: leftRowsAfter[idx], windowHeight: win.frame.height) { r, g, b in
                    r > 0.45 && b > g + 0.03 && r > b + 0.15
                }
                expect(rowCoral > 60, "Issue #1: moved row #\(idx) renders coral bars (got \(rowCoral) px)")
            }

            // Verify selection highlight moves when clicking a moved row (row #2 = ep 602)
            let row0Sample = NSRect(x: leftRowsAfter[0].minX + 4, y: leftRowsAfter[0].minY + 4, width: 12, height: leftRowsAfter[0].height - 8)
            let row2Sample = NSRect(x: leftRowsAfter[2].minX + 4, y: leftRowsAfter[2].minY + 4, width: 12, height: leftRowsAfter[2].height - 8)
            let r0BeforeClick = averageLuminance(in: repAfter, windowRect: row0Sample, windowHeight: win.frame.height)
            let r2BeforeClick = averageLuminance(in: repAfter, windowRect: row2Sample, windowHeight: win.frame.height)
            expect(r0BeforeClick > r2BeforeClick + 0.015,
                   "Issue #1: initially selected row 0 (ep 605) is visibly brighter than unselected moved row 2 (\(r0BeforeClick) vs \(r2BeforeClick))")

            clickRect(in: win, leftRowsAfter[2])
            pumpRunLoop(0.12)
            let repClicked = renderViewBitmap(host)
            let r0AfterClick = averageLuminance(in: repClicked, windowRect: row0Sample, windowHeight: win.frame.height)
            let r2AfterClick = averageLuminance(in: repClicked, windowRect: row2Sample, windowHeight: win.frame.height)
            expect(r2AfterClick > r0AfterClick + 0.015,
                   "Issue #1: clicking moved row 2 visibly updates selection highlight (r0=\(r0AfterClick), r2=\(r2AfterClick))")

            // Toggle off "片尾" target -> ep 605 (which only had outro undetected) moves into "都处理好了" and refreshes cleanly!
            let tb = topBarButtons(in: win)
            if tb.count >= 3 {
                clickRect(in: win, tb[2]) // disable outro
            }
            let outroDisabled = waitUntil(timeout: 2.0) {
                (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.targets == ["intro"]
            }
            expect(outroDisabled, "Issue #1: disabling outro moved ep 605 into resolved group")
            pumpRunLoop(0.12)
            let rawAfterToggle = findButtonFrames(in: host).inScroll
                .filter { $0.midX < win.frame.width - 400 && $0.width > 400 && $0.midY < win.frame.height - 90 && $0.midY > 20 }
                .sorted { $0.midY > $1.midY }
            var rowsAfterToggle: [NSRect] = []
            for r in rawAfterToggle {
                if rowsAfterToggle.allSatisfy({ abs($0.midY - r.midY) > 10 }) {
                    rowsAfterToggle.append(r)
                }
            }
            if rowsAfterToggle.count == 5 {
                // Click the last row (ep 605, now in resolved!) and confirm highlight moves to it
                let lastSample = NSRect(x: rowsAfterToggle[4].minX + 4, y: rowsAfterToggle[4].minY + 4, width: 12, height: rowsAfterToggle[4].height - 8)
                let firstSample = NSRect(x: rowsAfterToggle[0].minX + 4, y: rowsAfterToggle[0].minY + 4, width: 12, height: rowsAfterToggle[0].height - 8)
                clickRect(in: win, rowsAfterToggle[4])
                pumpRunLoop(0.12)
                let repSelLast = renderViewBitmap(host)
                let lumLast = averageLuminance(in: repSelLast, windowRect: lastSample, windowHeight: win.frame.height)
                let lumFirst = averageLuminance(in: repSelLast, windowRect: firstSample, windowHeight: win.frame.height)
                expect(lumLast > lumFirst + 0.015,
                       "Issue #1: after target-toggle move, clicking moved ep 605 highlights cleanly (last=\(lumLast), first=\(lumFirst))")
            }

            // Undo target toggle -> ep 605 moves back to needsAttention -> verify row refreshes cleanly
            let tbAfterToggle = topBarButtons(in: win)
            if tbAfterToggle.count >= 4 {
                clickRect(in: win, tbAfterToggle[3]) // Undo
            }
            let restoredOutro = waitUntil(timeout: 2.0) {
                (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.targets == ["intro", "outro"]
            }
            expect(restoredOutro, "Issue #1: Undo moved ep 605 back to needsAttention")

            // Manual skip on ep 605 outro -> click ep 601 to release pin -> ep 605 moves into resolved and highlights cleanly on click!
            // First switch inspector kind chip back to "片尾" (index 1: [0] 片头, [1] 片尾) because disabling outro switched to intro.
            pumpRunLoop(0.12)
            let inspEp605Init = inspectorButtons(in: win)
            if inspEp605Init.count >= 2 {
                clickRect(in: win, inspEp605Init[1]) // select "片尾"
            }
            pumpRunLoop(0.12)
            let inspEp605 = inspectorButtons(in: win)
            if inspEp605.count >= 2 {
                // Click "不剪片尾" (second-to-last button in inspector, right above "从这批移出")
                clickRect(in: win, inspEp605[inspEp605.count - 2])
            }
            let ep605Skipped = waitUntil(timeout: 2.0) {
                guard let t = (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro else { return false }
                return StudioSeriesEditorModel.cut(for: .outro, in: t.items[4]).status == VideoEditCutStatus.skipped
            }
            expect(ep605Skipped, "Issue #1: manual skip resolved ep 605 outro")
            pumpRunLoop(0.1)
            // Click ep 601 (index 1) to release ep 605's pin -> ep 605 moves to bottom of "都处理好了"
            let rowsBeforeUnpin = findButtonFrames(in: host).inScroll
                .filter { $0.midX < win.frame.width - 400 && $0.width > 400 && $0.midY < win.frame.height - 90 && $0.midY > 20 }
                .sorted { $0.midY > $1.midY }
            var dedupBeforeUnpin: [NSRect] = []
            for r in rowsBeforeUnpin where dedupBeforeUnpin.allSatisfy({ abs($0.midY - r.midY) > 10 }) {
                dedupBeforeUnpin.append(r)
            }
            if dedupBeforeUnpin.count == 5 {
                clickRect(in: win, dedupBeforeUnpin[1]) // click ep 601 -> releases ep 605 pin
                pumpRunLoop(0.12)
                let rowsAfterManualMove = findButtonFrames(in: host).inScroll
                    .filter { $0.midX < win.frame.width - 400 && $0.width > 400 && $0.midY < win.frame.height - 90 && $0.midY > 20 }
                    .sorted { $0.midY > $1.midY }
                var dedupAfterManual: [NSRect] = []
                for r in rowsAfterManualMove where dedupAfterManual.allSatisfy({ abs($0.midY - r.midY) > 10 }) {
                    dedupAfterManual.append(r)
                }
                if dedupAfterManual.count == 5 {
                    clickRect(in: win, dedupAfterManual[4]) // click moved ep 605 at bottom of resolved
                    pumpRunLoop(0.12)
                    let repManual = renderViewBitmap(host)
                    let s0 = NSRect(x: dedupAfterManual[0].minX + 4, y: dedupAfterManual[0].minY + 4, width: 12, height: dedupAfterManual[0].height - 8)
                    let s4 = NSRect(x: dedupAfterManual[4].minX + 4, y: dedupAfterManual[4].minY + 4, width: 12, height: dedupAfterManual[4].height - 8)
                    let lum0 = averageLuminance(in: repManual, windowRect: s0, windowHeight: win.frame.height)
                    let lum4 = averageLuminance(in: repManual, windowRect: s4, windowHeight: win.frame.height)
                    expect(lum4 > lum0 + 0.015,
                           "Issue #1: after manual resolution move, clicking ep 605 highlights cleanly (lum4=\(lum4), lum0=\(lum0))")
                }
            }
        }

        (appState.activeStudioSession as? StudioDraftSession)?.shutdownImmediately()
        win.contentView = nil
        win.close()
    }

    // -------------------------------------------------------------------------
    // Issue #2: Progress monotonic via GET /video-edit/status (never resets to 0 on project progress=0)
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let api = APIClient(profile: profile)
        let recipe = EditRecipe(v: 1, trimIntro: EditTrimRecipe(
            targets: ["intro"],
            items: [
                EditTrimItem(videoID: 701, cuts: [EditTrimCut(kind: "intro")]),
                EditTrimItem(videoID: 702, cuts: [EditTrimCut(kind: "intro")]),
            ]
        ))
        // Project is already analyzing on server with real backend progress=0 on project, 0.62 on /status
        stub.setProject(.init(
            id: 602, title: "进度测试", status: "analyzing", revision: 2, progress: 0.62,
            recipe: recipe, analysisJSON: nil, sources: [
                EditSourceInfo(videoID: 701, durationMS: 1_800_000),
                EditSourceInfo(videoID: 702, durationMS: 1_800_000),
            ]
        ))

        let session = StudioSeriesEditorSession()
        session.analysisFallbackPollIntervalMS = 120
        session.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [701, 702], projectID: 602), api: api, profile: profile)

        let pickedUpStatus = waitUntil(timeout: 2.0) {
            session.isAnalyzing && session.analysisProgress >= 0.61
        }
        expect(pickedUpStatus, "Issue #2: reopening analyzing project reads initial progress 0.62 from GET /status (got \(session.analysisProgress))")

        // Emit higher SSE progress 0.78, then server /status stays lower at 0.62 and project returns 0 -> must NEVER regress!
        let evHigher = try! JSONDecoder().decode(
            VideoEditStateEvent.self,
            from: Data("{\"project_id\":602,\"item_id\":0,\"status\":\"analyzing\",\"item_status\":\"\",\"phase\":\"analyze\",\"progress\":0.78}".utf8)
        )
        session.handleVideoEditSSE(evHigher)
        let countBefore = stub.statusCallCount
        _ = waitUntil(timeout: 1.5) { stub.statusCallCount >= countBefore + 2 }
        expect(session.analysisProgress >= 0.77,
               "Issue #2: progress stays monotonic >= 0.78 across polls & never regresses to 0 (got \(session.analysisProgress))")

        session.shutdownImmediately()
    }

    // -------------------------------------------------------------------------
    // Issue #3: Cancel failure surfaced & keeps isAnalyzing=true + auto-save suspended;
    // cancel success stays analyzing until server actually leaves analyzing
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let api = APIClient(profile: profile)
        let recipe = EditRecipe(v: 1, trimIntro: EditTrimRecipe(
            targets: ["intro"],
            items: [
                EditTrimItem(videoID: 711, cuts: [EditTrimCut(kind: "intro")]),
                EditTrimItem(videoID: 712, cuts: [EditTrimCut(kind: "intro")]),
            ]
        ))
        stub.setProject(.init(
            id: 603, title: "取消测试", status: "analyzing", revision: 2, progress: 0.35,
            recipe: recipe, analysisJSON: nil, sources: [
                EditSourceInfo(videoID: 711, durationMS: 1_800_000),
                EditSourceInfo(videoID: 712, durationMS: 1_800_000),
            ]
        ))
        stub.failCancelProjectIDs.insert(603)

        let session = StudioSeriesEditorSession()
        session.analysisFallbackPollIntervalMS = 120
        session.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [711, 712], projectID: 603), api: api, profile: profile)
        _ = waitUntil(timeout: 2.0) { session.isAnalyzing }

        var cancelToastErr: String?
        session.cancelAnalysis { msg, isErr in
            if isErr { cancelToastErr = msg }
        }
        let sawCancelErr = waitUntil(timeout: 2.0) { session.analysisError != nil && !session.isCancellingAnalysis }
        expect(sawCancelErr && cancelToastErr != nil,
               "Issue #3: cancel failure surfaces visible error (err=\(String(describing: session.analysisError)))")
        expect(session.isAnalyzing && session.draft.saveCoordinator.isSuspended,
               "Issue #3: after cancel failure, stays isAnalyzing=true and keeps auto-save suspended")

        // Now cancel succeeds (200 OK) but server stays analyzing briefly -> must NOT exit analyzing early
        stub.failCancelProjectIDs.remove(603)
        stub.cancelLeavesAnalyzingProjectIDs.insert(603)
        session.cancelAnalysis(toast: nil)
        pumpRunLoop(0.35)
        expect(session.isAnalyzing && session.draft.saveCoordinator.isSuspended,
               "Issue #3: stays analyzing while server status is still 'analyzing'")

        // Once server actually exits analyzing -> finishes cleanly and resumes auto-save
        stub.updateProject(603) { rec in
            rec.status = "draft"
            rec.analysisJSON = "{\"kind\":\"trim_intro\",\"status\":\"cancelled\",\"error\":\"\",\"window_ms\":600000,\"cuts\":[]}"
        }
        let exited = waitUntil(timeout: 2.0) { !session.isAnalyzing && !session.draft.saveCoordinator.isSuspended }
        expect(exited, "Issue #3: exits analyzing and resumes auto-save ONLY after server leaves analyzing")
        session.shutdownImmediately()
    }

    // -------------------------------------------------------------------------
    // Issue #4: Poll network failure keeps isAnalyzing=true & auto-save suspended, shows Retry, recovers
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let api = APIClient(profile: profile)
        let recipe = EditRecipe(v: 1, trimIntro: EditTrimRecipe(
            targets: ["intro"],
            items: [
                EditTrimItem(videoID: 721, cuts: [EditTrimCut(kind: "intro")]),
                EditTrimItem(videoID: 722, cuts: [EditTrimCut(kind: "intro")]),
            ]
        ))
        stub.setProject(.init(
            id: 604, title: "断线重试测试", status: "analyzing", revision: 2, progress: 0.5,
            recipe: recipe, analysisJSON: nil, sources: [
                EditSourceInfo(videoID: 721, durationMS: 1_800_000),
                EditSourceInfo(videoID: 722, durationMS: 1_800_000),
            ]
        ))
        stub.failStatusRequest = true

        let session = StudioSeriesEditorSession()
        session.analysisFallbackPollIntervalMS = 100
        session.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [721, 722], projectID: 604), api: api, profile: profile)

        let sawPollErr = waitUntil(timeout: 2.0) { session.analysisPollError != nil }
        expect(sawPollErr, "Issue #4: status poll failure sets visible analysisPollError")
        expect(session.isAnalyzing && session.draft.saveCoordinator.isSuspended,
               "Issue #4: poll failure keeps isAnalyzing=true and auto-save suspended")

        // Restore server and complete analysis -> click Retry -> recovers cleanly!
        stub.failStatusRequest = false
        stub.updateProject(604) { rec in
            rec.status = "draft"
            rec.recipe.trimIntro = EditTrimRecipe(targets: ["intro"], items: [
                EditTrimItem(videoID: 721, cuts: [EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 80_000)]),
                EditTrimItem(videoID: 722, cuts: [EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 82_000)]),
            ])
            rec.analysisJSON = "{\"kind\":\"trim_intro\",\"status\":\"completed\",\"error\":\"\",\"window_ms\":600000,\"cuts\":[]}"
        }
        session.retryFollowAnalysis()
        let recovered = waitUntil(timeout: 2.0) {
            !session.isAnalyzing && session.analysisPollError == nil && !session.draft.saveCoordinator.isSuspended &&
            session.effectiveTrimRecipe?.items.first?.cuts?.first?.status == VideoEditCutStatus.detected
        }
        expect(recovered, "Issue #4: retryFollowAnalysis recovered, merged results, and resumed auto-save")
        session.shutdownImmediately()
    }

    // -------------------------------------------------------------------------
    // Issues #5, #6, #8: stepSelectedEndpoint visible error; drag & endpoint snap to real 25fps frames;
    // stale snap discard; zoom in/out/all + pan + edge clamp + filmstrip refetch + reset on switch
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        // Pure viewport zoom/pan/edge-clamp logic checks (Issue #8)
        let introWin = StudioSeriesEditorModel.windowRange(for: .intro, durationMS: 2_700_000)
        var vp = StudioSeriesWindowViewport(window: introWin, fps: 25.0)
        expect(!vp.isZoomedIn && vp.canZoomIn && !vp.canZoomOut, "Issue #8: initial viewport is full window")
        let anchor: Int64 = 120_000
        vp.zoomIn(anchorMS: anchor)
        expect(vp.isZoomedIn && vp.visibleRange.durationMS < introWin.durationMS,
               "Issue #8: zoomIn narrows visibleRange around endpoint anchor")
        expect(vp.visibleStartMS <= anchor && vp.visibleEndMS >= anchor,
               "Issue #8: zoomIn keeps anchor inside visibleRange")
        // Zoom repeatedly until single-frame inspection floor
        for _ in 0..<12 { vp.zoomIn(anchorMS: anchor) }
        expect(vp.visibleRange.durationMS <= 1_000 && !vp.canZoomIn,
               "Issue #8: zoom reaches single-frame floor (span=\(vp.visibleRange.durationMS)ms)")
        // Edge clamping when dragging past visible edge
        let clampedRight = StudioSeriesEditorModel.clampedEndpointTimeMS(forNormalizedX: 1.5, in: vp.visibleRange, durationMS: 2_700_000)
        let clampedLeft = StudioSeriesEditorModel.clampedEndpointTimeMS(forNormalizedX: -0.5, in: vp.visibleRange, durationMS: 2_700_000)
        expect(clampedRight == vp.visibleEndMS && clampedLeft == vp.visibleStartMS,
               "Issue #8: endpoint drag clamps strictly within visibleRange edges")
        // Panning shifts range within window
        let beforePanStart = vp.visibleStartMS
        vp.pan(toCenterMS: 300_000)
        expect(vp.visibleStartMS > beforePanStart && vp.visibleEndMS <= introWin.endMS,
               "Issue #8: pan moves viewport inside window bounds")
        vp.zoomToFitAll()
        expect(!vp.isZoomedIn && vp.visibleRange == introWin, "Issue #8: zoomToFitAll restores full window")

        // Session tests for Issues #5, #6, #8
        let api = APIClient(profile: profile)
        let recipe = EditRecipe(v: 1, trimIntro: EditTrimRecipe(
            targets: ["intro", "outro"],
            items: [
                EditTrimItem(videoID: 801, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 120_000),
                    EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000),
                ]),
                EditTrimItem(videoID: 802, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 50_000, endMS: 110_000),
                    EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000),
                ]),
            ]
        ))
        stub.setProject(.init(
            id: 605, title: "帧吸附与缩放", status: "draft", revision: 1, progress: 0,
            recipe: recipe, analysisJSON: nil, sources: [
                EditSourceInfo(videoID: 801, name: "E01.mkv", durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "25/1", sourceVersion: "v1"),
                EditSourceInfo(videoID: 802, name: "E02.mkv", durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "25/1", sourceVersion: "v2"),
            ]
        ))

        let session = StudioSeriesEditorSession()
        session.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [801, 802], projectID: 605), api: api, profile: profile)
        _ = waitUntil(timeout: 2.0) { !session.draft.isOpening && session.draft.sources.count == 2 }
        session.handleSourcesUpdated()
        _ = waitUntil(timeout: 2.0) { !stub.filmstripRequests.isEmpty }

        // Issue #5: stepSelectedEndpoint failure is visible (not silent)
        stub.failFramePosition = true
        session.stepSelectedEndpoint(direction: 1)
        let sawStepErr = waitUntil(timeout: 2.0) { session.frameActionError != nil }
        expect(sawStepErr, "Issue #5: stepSelectedEndpoint failure sets visible frameActionError")
        expect(session.selectedCut?.endMS == 120_000, "Issue #5: failed step leaves cut unchanged")

        // Issue #6 (failure): drag commit when frame-position fails -> shows error & does NOT write non-real ms
        session.commitFilmstripDrag(startNormalizedX: 0.0996067, endNormalizedX: 0.25123)
        let sawDragErr = waitUntil(timeout: 2.0) { session.frameActionError != nil && session.dragPreviewRange == nil }
        expect(sawDragErr, "Issue #6: drag snap failure sets visible frameActionError")
        expect(session.selectedCut?.startMS == 60_000 && session.selectedCut?.endMS == 120_000,
               "Issue #6: drag snap failure does NOT write non-real interpolated ms")

        // Issue #6 (success on 25fps 40ms grid): fractional 0.0996067 (~59764ms) MUST snap to 59800ms (% 40 == 0)!
        stub.failFramePosition = false
        session.commitFilmstripDrag(startNormalizedX: 0.0996067, endNormalizedX: 0.25004)
        let snapped = waitUntil(timeout: 2.0) {
            session.selectedCut?.status == VideoEditCutStatus.manual && session.selectedCut?.startMS != 60_000
        }
        expect(snapped, "Issue #6: filmstrip drag snapped via frame-position and wrote manual cut")
        if let cut = session.selectedCut {
            expect(cut.startMS % 40 == 0 && cut.endMS % 40 == 0 && cut.startMS != 59_764,
                   "Issue #6: dragged start/end snapped to 25fps real frames (got \(cut.startMS)..\(cut.endMS))")
        }

        // Issue #8: zoom in -> refetches filmstrip with narrowed visibleRange; drag inside zoomed range uses visibleRange!
        let filmCountBeforeZoom = stub.filmstripRequests.count
        session.zoomInFilmstrip()
        expect(session.isFilmstripZoomedIn, "Issue #8: session entered zoomed-in state")
        let refetchedZoomed = waitUntil(timeout: 2.0) { stub.filmstripRequests.count > filmCountBeforeZoom }
        expect(refetchedZoomed, "Issue #8: zoomInFilmstrip triggered filmstrip refetch")
        if let lastReq = stub.filmstripRequests.last {
            expect(lastReq.startMS == session.visibleFilmstripRange.startMS &&
                   lastReq.endMS == session.visibleFilmstripRange.endMS &&
                   (lastReq.endMS - lastReq.startMS) < 600_000,
                   "Issue #8: zoomed filmstrip request matches visibleRange (\(lastReq.startMS)..\(lastReq.endMS))")
        }

        // Issue #6 (stale discard): delay frame-position, start endpoint drag on ep 801, immediately switch to ep 802
        let ep801EndBefore = session.selectedCut?.endMS ?? 0
        stub.framePositionDelayMS = 180
        session.commitEndpointDrag(endpoint: .end, normalizedX: 0.9)
        session.selectEpisode(802, userInitiated: true)
        expect(!session.isFilmstripZoomedIn, "Issue #8: switching episode resets zoom back to full window")
        pumpRunLoop(0.32)
        let ep801EndAfter = session.effectiveTrimRecipe?.items.first(where: { $0.videoID == 801 }).map {
            StudioSeriesEditorModel.cut(for: .intro, in: $0).endMS
        } ?? 0
        expect(ep801EndAfter == ep801EndBefore,
               "Issue #6: delayed frame-position snap discarded after switching episode (before=\(ep801EndBefore), after=\(ep801EndAfter))")

        // Issue #8: switch cut kind also resets zoom
        stub.framePositionDelayMS = 0
        session.zoomInFilmstrip()
        expect(session.isFilmstripZoomedIn, "Issue #8: zoomed in on ep 802 intro")
        session.selectCutKind(.outro)
        expect(!session.isFilmstripZoomedIn, "Issue #8: switching intro->outro resets zoom to full window")

        // Issue #9: fallbackPreviewToAVKit switches directly to AVKit playback AND disables broken libmpv for subsequent plays!
        MPVNativePlayerView.testLibraryPath = "/tmp/fake-libmpv.dylib"
        session.playCutPreview()
        let startedMPV = waitUntil(timeout: 2.0) { session.isPreviewPlaying && !session.previewUseAVKitFallback }
        expect(startedMPV && session.previewMPVHandle.loadedTargets.count == 1,
               "Issue #9: initial cut preview attempted libmpv EDL")
        session.fallbackPreviewToAVKit(reason: "mpv gl init failed")
        expect(session.isPreviewPlaying && session.previewUseAVKitFallback && session.previewAVPlayer != nil && session.previewError == nil,
               "Issue #9: fallbackPreviewToAVKit stays playing via AVKit without error")
        session.stopPreview()
        session.playCutPreview()
        let playedAVKitDirectly = waitUntil(timeout: 2.0) { session.isPreviewPlaying && session.previewUseAVKitFallback }
        expect(playedAVKitDirectly && session.previewMPVHandle.loadedTargets.count == 1,
               "Issue #9: subsequent playCutPreview goes directly to AVKit without retrying broken libmpv")
        session.stopPreview()

        session.shutdownImmediately()
    }

    // -------------------------------------------------------------------------
    // Issue #7: List auto-scrolls when selecting offscreen row (arrow keys), does NOT scroll when already visible
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let items = (1...50).map { i in
            EditTrimItem(videoID: 900 + i, cuts: [
                EditTrimCut(kind: "intro", status: "detected", startMS: 30_000, endMS: 120_000),
                EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000),
            ])
        }
        let sources = (1...50).map { i in
            EditSourceInfo(videoID: 900 + i, name: "Ep \(i).mkv", title: "第 \(i) 集", durationMS: 2_700_000)
        }
        stub.setProject(.init(
            id: 606, title: "滚动测试 50 集", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: items)),
            analysisJSON: nil, sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: items.map(\.videoID), projectID: 606, title: "滚动测试")
        let win = makeStrictStudioWindow(width: 1120, height: 700)
        let host = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req) {}
                .environment(appState)
                .frame(width: 1120, height: 700)
        )
        win.contentView = host
        host.frame = win.contentView!.bounds
        win.orderBack(nil)

        _ = waitUntil(timeout: 2.5) { (appState.activeStudioSession as? StudioDraftSession)?.sources.count == 50 }
        pumpRunLoop(0.15)
        let sv = findLeftScrollView(in: host, maxMidX: win.frame.width - 400)
        expect(sv != nil, "Issue #7: found left episode NSScrollView")
        let initialY = sv?.contentView.bounds.origin.y ?? 0

        // Pressing Down once moves to row 2 (already visible) -> scroll offset MUST NOT change
        sendKey(in: win, keyCode: 125) // ArrowDown
        pumpRunLoop(0.12)
        let afterVisibleMoveY = sv?.contentView.bounds.origin.y ?? 0
        expect(abs(afterVisibleMoveY - initialY) < 1.0,
               "Issue #7: moving to already-visible row 2 does not scroll (initial=\(initialY), after=\(afterVisibleMoveY))")

        // Pressing Down 28 more times moves far offscreen -> list MUST scroll to keep selected row visible!
        for _ in 0..<28 {
            sendKey(in: win, keyCode: 125)
        }
        let scrolled = waitUntil(timeout: 2.0) {
            abs((sv?.contentView.bounds.origin.y ?? initialY) - initialY) > 100.0
        }
        expect(scrolled,
               "Issue #7: moving to offscreen row 30 scrolled list into view (initialY=\(initialY), currentY=\(sv?.contentView.bounds.origin.y ?? -1))")

        (appState.activeStudioSession as? StudioDraftSession)?.shutdownImmediately()
        win.contentView = nil
        win.close()
    }

    // -------------------------------------------------------------------------
    // Issue #10: Concise export sheet title & no duplicate save-copy line
    // -------------------------------------------------------------------------
    do {
        expect(StudioSeriesEditorModel.exportSheetTitle(exportableCount: 5) == "导出 5 集",
               "Issue #10: export sheet title is concise '导出 5 集' (not '导出 去片头：...')")
        expect(StudioSeriesEditorModel.exportSheetTitle(exportableCount: 0) == "导出",
               "Issue #10: export sheet title fallback for 0")
    }
}

// MARK: - Part 4: Round 3 Real-Window Regression Tests (EOF Exclusive End, Stable Zoom Clicks, Zoomed Step Pan, Non-Invalidating Visible Row Tracker, Fast-Scroll Recycling)

@MainActor
private func runRound3RegressionTests(stub: SeriesStubServer, profile: ServerProfile) {
    // -------------------------------------------------------------------------
    // Round 3 Issue #1: Exclusive endMS at EOF (73_000ms, 25fps last frame 72_960ms)
    // Covers: pure model helper, filmstrip drag selection, endpoint handle drag,
    // and forward/backward frame stepping (both cached and cold-cache). Start unaffected.
    // -------------------------------------------------------------------------
    do {
        let fullWin = StudioTimeRange(startMS: 0, endMS: 73_000)
        expect(
            StudioSeriesEditorModel.resolvedSnappedEndMS(
                rawMS: 73_000, snappedFrameMS: 72_960, normalizedX: 1.0, visibleRange: fullWin, durationMS: 73_000
            ) == 73_000,
            "R3 #1: dragging to right edge at EOF resolves exclusive endMS to durationMS (73000)"
        )
        let zoomedEOF = StudioTimeRange(startMS: 72_000, endMS: 73_000)
        expect(
            StudioSeriesEditorModel.resolvedSnappedEndMS(
                rawMS: 72_970, snappedFrameMS: 72_960, normalizedX: 0.97, visibleRange: zoomedEOF, durationMS: 73_000
            ) == 73_000,
            "R3 #1: dragging past last frame (72970 > 72960) resolves exclusive endMS to durationMS (73000)"
        )
        expect(
            StudioSeriesEditorModel.resolvedSnappedEndMS(
                rawMS: 72_950, snappedFrameMS: 72_960, normalizedX: 0.95, visibleRange: zoomedEOF, durationMS: 73_000
            ) == 72_960,
            "R3 #1: dragging before last frame (72950 <= 72960) stays on last frame (72960)"
        )
        let zoomedMid = StudioTimeRange(startMS: 10_000, endMS: 20_000)
        expect(
            StudioSeriesEditorModel.resolvedSnappedEndMS(
                rawMS: 20_000, snappedFrameMS: 20_000, normalizedX: 1.0, visibleRange: zoomedMid, durationMS: 73_000
            ) == 20_000,
            "R3 #1: dragging to right edge of non-EOF zoomed range stays at 20000 (not durationMS)"
        )
    }

    stub.reset()
    do {
        let dur: Int64 = 73_000 // 25fps -> last real frame is 72_960
        let item = EditTrimItem(videoID: 1101, cuts: [
            EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 10_000),
            EditTrimCut(kind: "outro", status: "undetected", startMS: 0, endMS: 0),
        ])
        let src = EditSourceInfo(
            videoID: 1101, name: "Short25.mkv", title: "短片 25fps",
            durationMS: dur, displayWidth: 1920, displayHeight: 1080, frameRate: "25/1", sourceVersion: "v1"
        )
        stub.setProject(.init(
            id: 701, title: "EOF 边界", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: [item])),
            analysisJSON: nil, sources: [src]
        ))

        let api = APIClient(profile: profile)
        let session = StudioSeriesEditorSession()
        session.openIfNeeded(
            request: StudioEditorRequest(kind: .trimIntro, videoIDs: [1101], projectID: 701, title: "EOF 边界"),
            api: api,
            profile: profile
        )
        _ = waitUntil(timeout: 2.0) { session.draft.sources.count == 1 && session.selectedVideoID == 1101 }
        session.selectCutKind(.outro)

        // (a) Filmstrip drag selection to right edge (normalizedX = 1.0) -> endMS == 73_000, startMS is real 40ms frame
        session.commitFilmstripDrag(startNormalizedX: 0.75, endNormalizedX: 1.0)
        let draggedEOF = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == dur }
        expect(draggedEOF,
               "R3 #1 (drag select): dragging outro selection to right edge wrote durationMS 73000 (got \(session.selectedCut?.endMS ?? -1))")
        expect((session.selectedCut?.startMS ?? -1) % 40 == 0 && (session.selectedCut?.startMS ?? 0) < dur,
               "R3 #1 (drag select): startMS remains a real 25fps frame (got \(session.selectedCut?.startMS ?? -1))")

        // (b) Endpoint handle drag: drag .end to middle -> real frame; drag .end to right edge -> 73_000
        session.commitEndpointDrag(endpoint: .end, normalizedX: 0.90)
        let draggedMid = waitUntil(timeout: 2.0) {
            let e = session.selectedCut?.endMS ?? 0
            return e > 60_000 && e < 72_960
        }
        expect(draggedMid && (session.selectedCut?.endMS ?? -1) % 40 == 0,
               "R3 #1 (handle drag): mid-range .end snapped to real 25fps frame (got \(session.selectedCut?.endMS ?? -1))")

        session.commitEndpointDrag(endpoint: .end, normalizedX: 1.0)
        let handleEOF = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == dur }
        expect(handleEOF,
               "R3 #1 (handle drag): dragging .end handle to right edge wrote durationMS 73000 (got \(session.selectedCut?.endMS ?? -1))")

        // Zoom in near EOF so visibleRange.endMS == 73_000, test dragging .end to 72_970 (past last frame 72_960) vs 72_950 (before 72_960)
        session.selectEndpoint(.end)
        for _ in 0..<4 {
            session.zoomInFilmstrip()
        }
        let visEOF = session.visibleFilmstripRange
        expect(visEOF.endMS == dur && visEOF.durationMS <= 2000,
               "R3 #1: zoomed viewport ends at EOF (\(visEOF.startMS)..\(visEOF.endMS))")
        let nx72950 = StudioSeriesEditorModel.normalizedX(forTimeMS: 72_950, in: visEOF)
        session.commitEndpointDrag(endpoint: .end, normalizedX: nx72950)
        let landedLastFrame = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == 72_960 }
        expect(landedLastFrame,
               "R3 #1 (handle drag): dragging .end to 72950 landed on last real frame 72960 (got \(session.selectedCut?.endMS ?? -1))")

        let nx72970 = StudioSeriesEditorModel.normalizedX(forTimeMS: 72_970, in: visEOF)
        session.commitEndpointDrag(endpoint: .end, normalizedX: nx72970)
        let landedEOFByPastLast = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == dur }
        expect(landedEOFByPastLast,
               "R3 #1 (handle drag): dragging .end to 72970 (past last frame 72960) wrote durationMS 73000 (got \(session.selectedCut?.endMS ?? -1))")

        // Dragging .start to 72_970 stays on last real frame 72_960 (start is unaffected by exclusive EOF)
        session.commitEndpointDrag(endpoint: .start, normalizedX: nx72970)
        let startStayedReal = waitUntil(timeout: 2.0) { session.selectedCut?.startMS == 72_960 }
        expect(startStayedReal && session.selectedCut?.endMS == dur,
               "R3 #1 (start unaffected): dragging .start past last frame stays on real frame 72960 (got \(session.selectedCut?.startMS ?? -1))")

        // Stepping .start forward from 72_960 must NOT jump to 73_000
        session.selectEndpoint(.start)
        session.stepSelectedEndpoint(direction: 1)
        pumpRunLoop(0.15)
        expect(session.selectedCut?.startMS == 72_960,
               "R3 #1 (start step): stepping .start forward from last frame stays on 72960 (got \(session.selectedCut?.startMS ?? -1))")

        // (c) Frame stepping for .end (cached path): 72_960 -> 73_000 -> 73_000 (no-op) -> 72_960 -> 72_920
        session.setManualCut(videoID: 1101, kind: .outro, startMS: 60_000, endMS: 72_960, autoAdvanceIfNewlyResolved: false)
        session.selectEndpoint(.end)
        session.stepSelectedEndpoint(direction: 1)
        let steppedToEOF = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == dur }
        expect(steppedToEOF,
               "R3 #1 (step forward cached): .end stepped from last frame 72960 to durationMS 73000 (got \(session.selectedCut?.endMS ?? -1))")

        session.stepSelectedEndpoint(direction: 1)
        pumpRunLoop(0.1)
        expect(session.selectedCut?.endMS == dur,
               "R3 #1 (step forward at EOF): stepping past durationMS stays at 73000")

        session.stepSelectedEndpoint(direction: -1)
        let steppedBackToLast = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == 72_960 }
        expect(steppedBackToLast,
               "R3 #1 (step back cached): .end stepped back from 73000 to last frame 72960 (got \(session.selectedCut?.endMS ?? -1))")

        session.stepSelectedEndpoint(direction: -1)
        let steppedToPrev = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == 72_920 }
        expect(steppedToPrev,
               "R3 #1 (step back again): .end stepped from 72960 to 72920 (got \(session.selectedCut?.endMS ?? -1))")
        session.shutdownImmediately()

        // (d) Cold-cache frame stepping from 73_000 -> 72_960 and from 72_960 -> 73_000
        stub.updateProject(701) { rec in
            rec.recipe.trimIntro = EditTrimRecipe(targets: ["intro", "outro"], items: [
                EditTrimItem(videoID: 1101, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 10_000),
                    EditTrimCut(kind: "outro", status: "manual", startMS: 60_000, endMS: dur),
                ])
            ])
        }
        let coldSession = StudioSeriesEditorSession()
        coldSession.openIfNeeded(
            request: StudioEditorRequest(kind: .trimIntro, videoIDs: [1101], projectID: 701, title: "EOF 冷缓存"),
            api: api,
            profile: profile
        )
        _ = waitUntil(timeout: 2.0) { coldSession.draft.sources.count == 1 }
        coldSession.selectCutKind(.outro)
        coldSession.selectEndpoint(.end)
        coldSession.stepSelectedEndpoint(direction: -1)
        let coldBack = waitUntil(timeout: 2.0) { coldSession.selectedCut?.endMS == 72_960 }
        expect(coldBack,
               "R3 #1 (cold-cache back): stepping back from durationMS 73000 landed on last frame 72960 (got \(coldSession.selectedCut?.endMS ?? -1))")
        coldSession.shutdownImmediately()

        // Cold-cache forward from 72_960 -> 73_000
        stub.updateProject(701) { rec in
            rec.recipe.trimIntro = EditTrimRecipe(targets: ["intro", "outro"], items: [
                EditTrimItem(videoID: 1101, cuts: [
                    EditTrimCut(kind: "intro", status: "detected", startMS: 0, endMS: 10_000),
                    EditTrimCut(kind: "outro", status: "manual", startMS: 60_000, endMS: 72_960),
                ])
            ])
        }
        let coldFwdSession = StudioSeriesEditorSession()
        coldFwdSession.openIfNeeded(
            request: StudioEditorRequest(kind: .trimIntro, videoIDs: [1101], projectID: 701, title: "EOF 冷缓存前进"),
            api: api,
            profile: profile
        )
        _ = waitUntil(timeout: 2.0) { coldFwdSession.draft.sources.count == 1 }
        coldFwdSession.selectCutKind(.outro)
        coldFwdSession.selectEndpoint(.end)
        coldFwdSession.stepSelectedEndpoint(direction: 1)
        let coldFwd = waitUntil(timeout: 2.0) { coldFwdSession.selectedCut?.endMS == dur }
        expect(coldFwd,
               "R3 #1 (cold-cache forward): stepping forward from last frame 72960 landed on durationMS 73000 (got \(coldFwdSession.selectedCut?.endMS ?? -1))")
        coldFwdSession.shutdownImmediately()
    }

    // -------------------------------------------------------------------------
    // Round 3 Issue #2: Real mouse clicks 3x at the EXACT SAME coordinate on Zoom In
    // Visible range must shrink monotonically on every click (never hits "全部"),
    // and neither Zoom In nor the filmstrip/controls below may shift position!
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let item = EditTrimItem(videoID: 1201, cuts: [
            EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 180_000),
            EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000),
        ])
        let src = EditSourceInfo(
            videoID: 1201, name: "ZoomTest.mkv", title: "连点放大测试",
            durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "25/1", sourceVersion: "v1"
        )
        stub.setProject(.init(
            id: 702, title: "连点放大", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: [item])),
            analysisJSON: nil, sources: [src]
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [1201], projectID: 702, title: "连点放大")
        let win = makeStrictStudioWindow(width: 1120, height: 740)
        let host = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win.contentView = host
        host.frame = win.contentView!.bounds
        win.orderBack(nil)

        let loaded = waitUntil(timeout: 2.5) {
            (appState.activeStudioSession as? StudioDraftSession)?.sources.count == 1 && !stub.filmstripRequests.isEmpty
        }
        expect(loaded, "R3 #2: loaded zoom test window and initial filmstrip")
        pumpRunLoop(0.15)

        // Buttons top-to-bottom: [0] 片头, [1] 片尾, [2] zoomOut, [3] zoomIn, [4] 全部, [5] 起点, ...
        let btns0 = inspectorButtons(in: win)
        expect(btns0.count >= 6, "R3 #2: permanent '全部' button mounted before zooming (got \(btns0.count))")
        let zoomInRect0 = btns0[3]
        let endpointStartRect0 = btns0[5] // sits directly below filmstrip -> detects any vertical filmstrip shift
        let fixedClickPoint = NSPoint(x: zoomInRect0.midX, y: zoomInRect0.midY)

        let span0 = stub.filmstripRequests.last.map { $0.endMS - $0.startMS } ?? 600_000
        var spans: [Int64] = [span0]

        for clickIdx in 1...3 {
            let prevCount = stub.filmstripRequests.count
            sendClick(in: win, atWindowPoint: fixedClickPoint)
            let gotRefetch = waitUntil(timeout: 2.0) { stub.filmstripRequests.count > prevCount }
            expect(gotRefetch, "R3 #2: same-coordinate click #\(clickIdx) triggered zoom filmstrip refetch")
            let newSpan = stub.filmstripRequests.last.map { $0.endMS - $0.startMS } ?? Int64.max
            spans.append(newSpan)

            pumpRunLoop(0.1)
            let btnsNow = inspectorButtons(in: win)
            expect(btnsNow.count == btns0.count,
                   "R3 #2 (click #\(clickIdx)): inspector button count unchanged (\(btns0.count) vs \(btnsNow.count))")
            if btnsNow.count >= 6 {
                let zoomInNow = btnsNow[3]
                let endpointStartNow = btnsNow[5]
                expect(abs(zoomInNow.midX - zoomInRect0.midX) < 0.5 && abs(zoomInNow.midY - zoomInRect0.midY) < 0.5,
                       "R3 #2 (click #\(clickIdx)): Zoom In button did NOT move (before=\(zoomInRect0), after=\(zoomInNow))")
                expect(abs(endpointStartNow.minY - endpointStartRect0.minY) < 0.5,
                       "R3 #2 (click #\(clickIdx)): filmstrip/below controls did NOT shift vertically (before=\(endpointStartRect0.minY), after=\(endpointStartNow.minY))")
            }
        }

        expect(spans.count == 4 && spans[1] < spans[0] && spans[2] < spans[1] && spans[3] < spans[2],
               "R3 #2: 3 clicks at identical point shrunk visible range monotonically: \(spans)")

        (appState.activeStudioSession as? StudioDraftSession)?.shutdownImmediately()
        win.contentView = nil
        win.close()
    }

    // -------------------------------------------------------------------------
    // Round 3 Issue #3: Zoomed frame-step pans viewport when endpoint leaves visible range
    // (preserving exact zoom level), and does NOT pan while endpoint stays inside visible range
    // -------------------------------------------------------------------------
    stub.reset()
    do {
        let item = EditTrimItem(videoID: 1301, cuts: [
            EditTrimCut(kind: "intro", status: "detected", startMS: 60_000, endMS: 120_000),
            EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000),
        ])
        let src = EditSourceInfo(
            videoID: 1301, name: "ZoomPan.mkv", title: "缩放跟随测试",
            durationMS: 2_700_000, displayWidth: 1920, displayHeight: 1080, frameRate: "25/1", sourceVersion: "v1"
        )
        stub.setProject(.init(
            id: 703, title: "缩放跟随", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: [item])),
            analysisJSON: nil, sources: [src]
        ))

        let api = APIClient(profile: profile)
        let session = StudioSeriesEditorSession()
        session.openIfNeeded(
            request: StudioEditorRequest(kind: .trimIntro, videoIDs: [1301], projectID: 703, title: "缩放跟随"),
            api: api,
            profile: profile
        )
        _ = waitUntil(timeout: 2.0) { session.draft.sources.count == 1 && session.selectedVideoID == 1301 }
        session.selectEndpoint(.end)

        // Zoom in until visible span is tight (~1s..2s, at most 2000ms)
        while session.canZoomInFilmstrip && session.visibleFilmstripRange.durationMS > 1200 {
            session.zoomInFilmstrip()
        }
        let range0 = session.visibleFilmstripRange
        let span0 = range0.durationMS
        expect(session.isFilmstripZoomedIn && span0 <= 1200 && range0.startMS <= 120_000 && 120_000 <= range0.endMS,
               "R3 #3: zoomed tightly around endMS=120000 (\(range0.startMS)..\(range0.endMS), span=\(span0))")

        // Step forward by 1 frame (120_000 -> 120_040), still strictly inside range0 -> viewport MUST NOT move
        session.stepSelectedEndpoint(direction: 1)
        _ = waitUntil(timeout: 2.0) { session.selectedCut?.endMS == 120_040 }
        expect(session.visibleFilmstripRange == range0,
               "R3 #3: stepping inside visible range did NOT pan viewport")

        // Step forward repeatedly until endpoint crosses range0.endMS -> viewport MUST pan while keeping exact span0!
        let filmCountBeforePan = stub.filmstripRequests.count
        var safety = 0
        while (session.selectedCut?.endMS ?? 0) <= range0.endMS && safety < 50 {
            let prevEnd = session.selectedCut?.endMS ?? 0
            session.stepSelectedEndpoint(direction: 1)
            _ = waitUntil(timeout: 1.5) { (session.selectedCut?.endMS ?? 0) > prevEnd }
            safety += 1
        }
        let endAfterRightCross = session.selectedCut?.endMS ?? 0
        let rangeAfterRightPan = session.visibleFilmstripRange
        expect(endAfterRightCross > range0.endMS,
               "R3 #3: stepped past initial right edge (end=\(endAfterRightCross), oldEnd=\(range0.endMS))")
        expect(rangeAfterRightPan != range0,
               "R3 #3: viewport panned right when endpoint left visible range")
        expect(rangeAfterRightPan.startMS <= endAfterRightCross && endAfterRightCross <= rangeAfterRightPan.endMS,
               "R3 #3: panned viewport contains stepped endpoint (\(rangeAfterRightPan.startMS) <= \(endAfterRightCross) <= \(rangeAfterRightPan.endMS))")
        expect(rangeAfterRightPan.durationMS == span0,
               "R3 #3: auto-pan preserved exact zoom level (span before=\(span0), after=\(rangeAfterRightPan.durationMS))")
        let refetchedAfterPan = waitUntil(timeout: 1.5) { stub.filmstripRequests.count > filmCountBeforePan }
        expect(refetchedAfterPan, "R3 #3: auto-pan triggered filmstrip refetch for panned range")

        // Now step backward until endpoint crosses rangeAfterRightPan.startMS -> pans left preserving span0
        safety = 0
        while (session.selectedCut?.endMS ?? 0) >= rangeAfterRightPan.startMS && safety < 60 {
            let prevEnd = session.selectedCut?.endMS ?? 0
            session.stepSelectedEndpoint(direction: -1)
            _ = waitUntil(timeout: 1.5) { (session.selectedCut?.endMS ?? 0) < prevEnd }
            safety += 1
        }
        let endAfterLeftCross = session.selectedCut?.endMS ?? 0
        let rangeAfterLeftPan = session.visibleFilmstripRange
        expect(endAfterLeftCross < rangeAfterRightPan.startMS &&
               rangeAfterLeftPan.startMS <= endAfterLeftCross && endAfterLeftCross <= rangeAfterLeftPan.endMS &&
               rangeAfterLeftPan.durationMS == span0,
               "R3 #3: stepping past left edge panned left preserving span (end=\(endAfterLeftCross), range=\(rangeAfterLeftPan.startMS)..\(rangeAfterLeftPan.endMS), span=\(rangeAfterLeftPan.durationMS))")

        session.shutdownImmediately()
    }

    // -------------------------------------------------------------------------
    // Round 3 Issue #4: visibleRowTracker mutations do NOT invalidate @Observable session
    // -------------------------------------------------------------------------
    do {
        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            func set() { lock.lock(); value = true; lock.unlock() }
            func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let session = StudioSeriesEditorSession()
        let invalidated = FlagBox()
        withObservationTracking {
            _ = session.selectedVideoID
            _ = session.visibleRowTracker.isVisible(itemID: "ep:done:1")
        } onChange: {
            invalidated.set()
        }
        session.visibleRowTracker.setVisible(true, itemID: "ep:done:1")
        session.visibleRowTracker.setVisible(false, itemID: "ep:done:1")
        session.visibleRowTracker.markDisappeared(itemID: "ep:done:1")
        session.visibleRowTracker.clear()
        expect(!invalidated.get(),
               "R3 #4: mutating visibleRowTracker does NOT trigger @Observable body invalidation")
    }

    // -------------------------------------------------------------------------
    // Round 3 Issue #5: onDisappear removes recycled rows (no stale visibleRowIDs on fast scroll)
    // Unit test + real offscreen NSWindow 120-episode fast-scroll test
    // -------------------------------------------------------------------------
    do {
        let tracker = StudioSeriesVisibleRowTracker()
        tracker.setVisible(true, itemID: "ep:needs:10")
        expect(tracker.isVisible(itemID: "ep:needs:10"), "R3 #5 (unit): row marked visible")

        // Cross-group move: new group item becomes visible, then old group item fires onDisappear -> MUST NOT clobber new group!
        tracker.setVisible(true, itemID: "ep:done:10")
        tracker.markDisappeared(itemID: "ep:needs:10")
        expect(!tracker.isVisible(itemID: "ep:needs:10") && tracker.isVisible(itemID: "ep:done:10"),
               "R3 #5 (unit): old group onDisappear removes only old group key, keeps new group visible")

        // Fast scroll recycling without onScrollVisibilityChange(false): onDisappear removes it
        tracker.markDisappeared(itemID: "ep:done:10")
        expect(!tracker.isVisible(itemID: "ep:done:10"),
               "R3 #5 (unit): onDisappear clears recycled row visibility")
    }

    stub.reset()
    do {
        let items = (1...120).map { i in
            EditTrimItem(videoID: 1500 + i, cuts: [
                EditTrimCut(kind: "intro", status: "detected", startMS: 30_000, endMS: 120_000),
                EditTrimCut(kind: "outro", status: "detected", startMS: 2_500_000, endMS: 2_620_000),
            ])
        }
        let sources = (1...120).map { i in
            EditSourceInfo(videoID: 1500 + i, name: "FastScroll \(i).mkv", title: "第 \(i) 集", durationMS: 2_700_000)
        }
        stub.setProject(.init(
            id: 705, title: "长列表快滚 120 集", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: items)),
            analysisJSON: nil, sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: items.map(\.videoID), projectID: 705, title: "快滚测试")
        let win = makeStrictStudioWindow(width: 1120, height: 700)
        let host = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req) {}
                .environment(appState)
                .frame(width: 1120, height: 700)
        )
        win.contentView = host
        host.frame = win.contentView!.bounds
        win.orderBack(nil)

        _ = waitUntil(timeout: 3.0) { (appState.activeStudioSession as? StudioDraftSession)?.sources.count == 120 }
        pumpRunLoop(0.2)

        guard let sv = findLeftScrollView(in: host, maxMidX: win.frame.width - 400),
              let docView = sv.documentView else {
            expect(false, "R3 #5: found left NSScrollView for 120-episode fast scroll")
            win.contentView = nil
            win.close()
            return
        }

        // Fast-jump straight to the bottom so top rows (ep 1..20) are recycled offscreen in one leap!
        let maxY = max(0, docView.bounds.height - sv.contentView.bounds.height)
        expect(maxY > 1500, "R3 #5: 120-episode list has large scrollable height (maxY=\(maxY))")
        sv.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        sv.reflectScrolledClipView(sv.contentView)
        pumpRunLoop(0.35)
        let bottomY = sv.contentView.bounds.origin.y
        expect(bottomY > 1500, "R3 #5: scrolled fast to bottom (bottomY=\(bottomY))")

        // Selection is still on ep 1 (offscreen at top). Pressing ArrowDown selects ep 2 (also offscreen & recycled!).
        // If ep 2 had remained stale in visibleRowTracker, auto-scroll would NOT happen and scrollY would stay at bottomY!
        sendKey(in: win, keyCode: 125) // ArrowDown -> selects ep 2
        let scrolledBackToTop = waitUntil(timeout: 2.5) {
            sv.contentView.bounds.origin.y < 300
        }
        expect(scrolledBackToTop,
               "R3 #5: selecting offscreen recycled row 2 after fast scroll brought list back to top (bottomY=\(bottomY), nowY=\(sv.contentView.bounds.origin.y))")

        (appState.activeStudioSession as? StudioDraftSession)?.shutdownImmediately()
        win.contentView = nil
        win.close()
    }
}

// MARK: - Part 5: Source-Unavailable vs Normal Guidance & Disabled Controls

@MainActor
private func runSourceUnavailableGuidanceTests(stub: SeriesStubServer, profile: ServerProfile) {
    // 1. Source missing / unavailable guidance copy (uses existing EditSourceInfo.isAvailable / row.sourceErrorText)
    do {
        let missingWithBackendMsg = EditSourceInfo(
            videoID: 1601, name: "Missing01.mkv", title: "缺失第 1 集", durationMS: 0,
            errorCode: VideoEditErrorCode.sourceMissing, errorMessage: "来源不存在或不可访问"
        )
        let missingFallback = EditSourceInfo(
            videoID: 1602, name: "Missing02.mkv", title: "缺失第 2 集", durationMS: 0,
            errorCode: VideoEditErrorCode.sourceMissing, errorMessage: ""
        )
        let itemUnrecognized = EditTrimItem(videoID: 1601, cuts: [
            EditTrimCut(kind: "intro", status: VideoEditCutStatus.unrecognized),
            EditTrimCut(kind: "outro", status: VideoEditCutStatus.unrecognized),
        ])
        let itemAllSkipped = EditTrimItem(videoID: 1602, cuts: [
            EditTrimCut(kind: "intro", status: VideoEditCutStatus.skipped),
            EditTrimCut(kind: "outro", status: VideoEditCutStatus.skipped),
        ])
        let trim = EditTrimRecipe(targets: ["intro", "outro"], items: [itemUnrecognized, itemAllSkipped])
        let rows = StudioSeriesEditorModel.buildEpisodeRows(
            trim: trim,
            analysis: nil,
            sourcesByID: [1601: missingWithBackendMsg, 1602: missingFallback]
        )
        let rowMissing = rows.needsAttention.first(where: { $0.videoID == 1601 })!
        let rowSkippedMissing = rows.resolved.first(where: { $0.videoID == 1602 })!

        expect(rowMissing.sourceErrorText == "来源不存在或不可访问",
               "SourceMissing: row.sourceErrorText preserves backend error_message")
        expect(rowSkippedMissing.sourceErrorText == "原文件缺失或已离线",
               "SourceMissing: empty error_message falls back to existing sourceErrorLabel")

        let targets = StudioSeriesEditorModel.enabledTargets(in: trim)
        let guidanceActive = StudioSeriesEditorModel.inspectorGuidanceText(
            cut: rowMissing.introCut,
            kind: .intro,
            sourceErrorText: rowMissing.sourceErrorText,
            allTargetsSkipped: StudioSeriesEditorModel.isAllTargetsSkipped(rowMissing.item, targets: targets)
        )
        expect(guidanceActive.contains("来源不存在或不可访问") &&
               guidanceActive.contains("恢复原文件") &&
               guidanceActive.contains("不会导出"),
               "SourceMissing: non-skipped missing source shows source error and accurate preflight export guidance (got: \(guidanceActive))")
        expect(!guidanceActive.contains("拖") && !guidanceActive.contains("逐帧") && !guidanceActive.contains("还没有识别"),
               "SourceMissing: guidance does NOT suggest dragging, frame-stepping, or unrecognized intro (got: \(guidanceActive))")

        // Even when a cut had a previously detected range before file went missing, guidance must NOT tell user to drag/step
        let detectedCut = EditTrimCut(kind: "intro", status: VideoEditCutStatus.detected, startMS: 10_000, endMS: 90_000)
        let guidanceDetectedMissing = StudioSeriesEditorModel.inspectorGuidanceText(
            cut: detectedCut,
            kind: .intro,
            sourceErrorText: rowMissing.sourceErrorText,
            allTargetsSkipped: false
        )
        expect(guidanceDetectedMissing.contains("来源不存在或不可访问") &&
               !guidanceDetectedMissing.contains("拖") &&
               !guidanceDetectedMissing.contains("逐帧"),
               "SourceMissing: previously detected cut with missing source shows source error without drag/step hints")

        // When all enabled targets are skipped, preflight excludes this episode -> won't be exported
        let guidanceAllSkipped = StudioSeriesEditorModel.inspectorGuidanceText(
            cut: rowSkippedMissing.introCut,
            kind: .intro,
            sourceErrorText: rowSkippedMissing.sourceErrorText,
            allTargetsSkipped: StudioSeriesEditorModel.isAllTargetsSkipped(rowSkippedMissing.item, targets: targets)
        )
        expect(guidanceAllSkipped == "原文件缺失或已离线。这一集不会导出。" &&
               !guidanceAllSkipped.contains("拖") &&
               !guidanceAllSkipped.contains("逐帧"),
               "SourceMissing: all-skipped missing source states episode will not be exported without drag hints (got: \(guidanceAllSkipped))")
    }

    // 2. Normal available source: guidance copy remains completely unchanged across all cut statuses
    do {
        let normalSource = EditSourceInfo(
            videoID: 1603, name: "Normal01.mkv", title: "正常第 1 集", durationMS: 2_700_000
        )
        let item = EditTrimItem(videoID: 1603, cuts: [
            EditTrimCut(kind: "intro", status: VideoEditCutStatus.unrecognized),
            EditTrimCut(kind: "outro", status: VideoEditCutStatus.detected, startMS: 2_500_000, endMS: 2_650_000),
        ])
        let trim = EditTrimRecipe(targets: ["intro", "outro"], items: [item])
        let rows = StudioSeriesEditorModel.buildEpisodeRows(
            trim: trim, analysis: nil, sourcesByID: [1603: normalSource]
        )
        let normalRow = rows.needsAttention.first(where: { $0.videoID == 1603 })!
        expect(normalRow.sourceErrorText == nil, "NormalSource: sourceErrorText is nil")

        expect(
            StudioSeriesEditorModel.inspectorGuidanceText(
                cut: EditTrimCut(kind: "intro", status: VideoEditCutStatus.unrecognized),
                kind: .intro,
                sourceErrorText: normalRow.sourceErrorText
            ) == "还没有识别片头。可以拖出要去掉的部分，或者不剪。",
            "NormalSource: unrecognized intro guidance unchanged"
        )
        expect(
            StudioSeriesEditorModel.inspectorGuidanceText(
                cut: EditTrimCut(kind: "intro", status: VideoEditCutStatus.detected, startMS: 10_000, endMS: 90_000),
                kind: .intro,
                sourceErrorText: normalRow.sourceErrorText
            ) == "红框是要去掉的片头，拖选可重选，拖两端或用方向键逐帧微调。",
            "NormalSource: detected intro guidance unchanged"
        )
        expect(
            StudioSeriesEditorModel.inspectorGuidanceText(
                cut: EditTrimCut(kind: "outro", status: VideoEditCutStatus.skipped),
                kind: .outro,
                sourceErrorText: normalRow.sourceErrorText
            ) == "这一集保留片尾。在胶片上拖一段可以改成去掉。",
            "NormalSource: skipped outro guidance unchanged"
        )
        expect(
            StudioSeriesEditorModel.inspectorGuidanceText(
                cut: EditTrimCut(kind: "intro", status: VideoEditCutStatus.undetected),
                kind: .intro,
                sourceErrorText: normalRow.sourceErrorText
            ) == "这一集没有和其他集相同的片头。在胶片上拖出要去掉的部分，或者不剪。",
            "NormalSource: undetected intro guidance unchanged"
        )
        expect(
            StudioSeriesEditorModel.inspectorGuidanceText(
                cut: EditTrimCut(kind: "intro", status: VideoEditCutStatus.ambiguous),
                kind: .intro,
                sourceErrorText: normalRow.sourceErrorText
            ) == "这一集有多个可能的片头。在胶片上拖出要去掉的部分，或者不剪。",
            "NormalSource: ambiguous intro guidance unchanged"
        )
    }

    // 3. Offscreen NSWindow check: when selected episode source is missing (even with existing range),
    //    zoom / endpoint select / frame-step / preview buttons and filmstrip drag are disabled, while skip works.
    stub.reset()
    do {
        let items = [
            EditTrimItem(videoID: 1611, cuts: [
                EditTrimCut(kind: "intro", status: VideoEditCutStatus.detected, startMS: 30_000, endMS: 120_000),
                EditTrimCut(kind: "outro", status: VideoEditCutStatus.unrecognized),
            ]),
            EditTrimItem(videoID: 1612, cuts: [
                EditTrimCut(kind: "intro", status: VideoEditCutStatus.detected, startMS: 30_000, endMS: 120_000),
                EditTrimCut(kind: "outro", status: VideoEditCutStatus.detected, startMS: 2_500_000, endMS: 2_620_000),
            ]),
        ]
        let sources = [
            EditSourceInfo(
                videoID: 1611, name: "Missing01.mkv", title: "缺失第 1 集", durationMS: 2_700_000,
                errorCode: VideoEditErrorCode.sourceMissing, errorMessage: "来源不存在或不可访问"
            ),
            EditSourceInfo(
                videoID: 1612, name: "OK02.mkv", title: "正常第 2 集", durationMS: 2_700_000
            ),
        ]
        stub.setProject(.init(
            id: 706, title: "缺失来源交互测试", status: "draft", revision: 1, progress: 0,
            recipe: EditRecipe(v: 1, trimIntro: EditTrimRecipe(targets: ["intro", "outro"], items: items)),
            analysisJSON: nil, sources: sources
        ))

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [1611, 1612], projectID: 706, title: "缺失来源")
        let win = makeStrictStudioWindow(width: 1120, height: 740)
        let host = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req) {}
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        win.contentView = host
        host.frame = win.contentView!.bounds
        win.orderBack(nil)

        let loaded = waitUntil(timeout: 2.5) { (appState.activeStudioSession as? StudioDraftSession)?.sources.count == 2 }
        expect(loaded, "SourceMissing (window): loaded 2 episodes with missing source on ep 1611")
        pumpRunLoop(0.15)

        // Initially selected on ep 1611 outro (unrecognized) -> switch to intro (which has detected range [30_000, 120_000])
        let btnsInitial = inspectorButtons(in: win)
        expect(btnsInitial.count >= 2, "SourceMissing (window): inspector header kind chips mounted")
        clickRect(in: win, btnsInitial[0]) // "片头"
        pumpRunLoop(0.15)

        // Buttons for ep 1611 intro (hasRange, sourceAvailable == false):
        // [0] 片头, [1] 片尾, [2] zoomOut, [3] zoomIn, [4] 全部, [5] 起点, [6] 终点, [7] stepPrev, [8] stepNext, [9] 试播切口, [10] 不剪片头, [11] 从这批移出
        let btnsIntro = inspectorButtons(in: win)
        expect(btnsIntro.count >= 12, "SourceMissing (window): all inspector buttons mounted for ranged missing source (got \(btnsIntro.count))")
        let filmCallsBefore = stub.filmstripRequests.count
        let frameCallsBefore = stub.framePositionCalls.count
        if btnsIntro.count >= 10 {
            clickRect(in: win, btnsIntro[3]) // zoomIn (disabled)
            clickRect(in: win, btnsIntro[5]) // 起点 (disabled)
            clickRect(in: win, btnsIntro[6]) // 终点 (disabled)
            clickRect(in: win, btnsIntro[7]) // stepPrev (disabled)
            clickRect(in: win, btnsIntro[8]) // stepNext (disabled)
            clickRect(in: win, btnsIntro[9]) // 试播切口 (disabled)
        }
        // Drag across filmstrip (disabled)
        let rulerMinY = btnsIntro[4].minY
        let stripLeft = win.frame.width - 382.0
        let stripMidY = rulerMinY - (6.0 + 10.0 + 6.0 + 28.0)
        sendDrag(in: win, from: NSPoint(x: stripLeft + 40, y: stripMidY), to: NSPoint(x: stripLeft + 200, y: stripMidY))
        pumpRunLoop(0.2)

        let introCutAfter = (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.items.first.map {
            StudioSeriesEditorModel.cut(for: .intro, in: $0)
        }
        expect(introCutAfter?.startMS == 30_000 && introCutAfter?.endMS == 120_000 &&
               stub.filmstripRequests.count == filmCallsBefore &&
               stub.framePositionCalls.count == frameCallsBefore,
               "SourceMissing (window): disabled zoom/endpoint/step/preview/drag produced zero mutations or media requests")

        // Clicking "不剪片头" (enabled) DOES work!
        if btnsIntro.count >= 11 {
            clickRect(in: win, btnsIntro[10])
        }
        let skippedWorked = waitUntil(timeout: 2.0) {
            (appState.activeStudioSession as? StudioDraftSession)?.recipe.trimIntro?.items.first.map {
                StudioSeriesEditorModel.cut(for: .intro, in: $0).status == VideoEditCutStatus.skipped
            } ?? false
        }
        expect(skippedWorked, "SourceMissing (window): '不剪片头' remains clickable and marks cut skipped")

        (appState.activeStudioSession as? StudioDraftSession)?.shutdownImmediately()
        win.contentView = nil
        win.close()
    }
}

// MARK: - Main Entrypoint

MainActor.assumeIsolated {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)

    runPureLogicTests()

    let stub = SeriesStubServer()
    guard stub.start() else {
        fputs("FAIL: Could not start local SeriesStubServer\n", stderr)
        exit(1)
    }
    defer { stub.stop() }

    let profile = ServerProfile(
        id: "series-check",
        name: "SeriesStub",
        host: "127.0.0.1",
        port: Int(stub.port),
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )

    runOffscreenWindowE2ETests(stub: stub, profile: profile)
    runReviewFixRegressionTests(stub: stub, profile: profile)
    runRound3RegressionTests(stub: stub, profile: profile)
    runSourceUnavailableGuidanceTests(stub: stub, profile: profile)

    if failCount > 0 {
        fputs("StudioSeriesCheck: \(failCount) FAILED, \(passCount) passed.\n", stderr)
        exit(1)
    }
    print("StudioSeriesCheck: all \(passCount) series logic & offscreen NSWindow assertions passed.")
}
