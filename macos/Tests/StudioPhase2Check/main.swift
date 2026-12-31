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

struct RemoteAsyncImage<Placeholder: View>: View {
    let path: String
    var queryItems: [URLQueryItem] = []
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder
    var body: some View { placeholder() }
}

@MainActor
@Observable
final class AppState {
    var api = APIClient()
    var activeProfile = ServerProfile.localDefault
    var isWindowFullScreen: Bool = false
    var activeStudioSession: (any StudioActiveEditorSession)?
    var lastToast: String?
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
}

// MARK: - Ephemeral Loopback Stub Server for Phase 2/3 Foundation Tests

final class Phase2StudioStubServer: @unchecked Sendable {
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private var isStopped = false
    private let lock = NSLock()

    // Series project 20 (duplicate -> 120)
    var seriesIntroEndMS: Int64 = 90_000
    var seriesIntroStatus: String = VideoEditCutStatus.detected
    var seriesRevision: UInt64 = 1
    var seriesPutCount: Int = 0
    var seriesPutDelayMS: Int = 0
    var seriesFailConflict: Bool = false
    var seriesFailServerError: Bool = false
    var dup120Created: Bool = false
    var dup120DuplicateCalls: Int = 0
    var dup120IntroEndMS: Int64 = 90_000
    var dup120IntroStatus: String = VideoEditCutStatus.detected
    var dup120Revision: UInt64 = 1

    // Queue submission tracking (Suite C: 200 merged warnings)
    var queueCallCount: Int = 0
    var lastAcknowledgedWarnings: [String] = []

    // Trash tracking (Suite B: source cleanup sheet)
    var trashedCalls: [(videoID: Int, deleteFile: Bool, sourceVersion: String)] = []
    var failTrashVideoIDs: Set<Int> = []

    func resetSeries() {
        lock.lock()
        seriesIntroEndMS = 90_000
        seriesIntroStatus = VideoEditCutStatus.detected
        seriesRevision = 1
        seriesPutCount = 0
        seriesPutDelayMS = 0
        seriesFailConflict = false
        seriesFailServerError = false
        dup120Created = false
        dup120DuplicateCalls = 0
        dup120IntroEndMS = 90_000
        dup120IntroStatus = VideoEditCutStatus.detected
        dup120Revision = 1
        lock.unlock()
    }

    func resetTrashAndQueue() {
        lock.lock()
        queueCallCount = 0
        lastAcknowledgedWarnings = []
        trashedCalls = []
        failTrashVideoIDs = []
        lock.unlock()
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
        guard bindRes == 0, listen(fd, 16) == 0 else {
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
        let body: String = (headerEndOffset != nil && headerEndOffset! <= data.count)
            ? String(decoding: data[headerEndOffset!...], as: UTF8.self)
            : ""

        let (status, contentType, payload) = route(method: method, path: path, body: body)
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(payload.count)\r\n"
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

    private func parseSeriesIntro(from body: String) -> (status: String, endMS: Int64)? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let recipe = obj["recipe"] as? [String: Any],
              let trim = recipe["trim_intro"] as? [String: Any],
              let items = trim["items"] as? [[String: Any]],
              let first = items.first,
              let cuts = first["cuts"] as? [[String: Any]],
              let intro = cuts.first(where: { ($0["kind"] as? String) == "intro" }),
              let status = intro["status"] as? String,
              let endMS = (intro["end_ms"] as? NSNumber)?.int64Value
        else { return nil }
        return (status, endMS)
    }

    private func seriesProjectJSON(id: Int, rev: UInt64, introStatus: String, introEndMS: Int64) -> String {
        """
        {
          "id": \(id),
          "kind": "trim_intro",
          "title": "雾港 第 1-3 集",
          "mode": "precise",
          "status": "draft",
          "revision": \(rev),
          "recipe": {
            "v": 1,
            "trim_intro": {
              "targets": ["intro", "outro"],
              "analysis_window_ms": 600000,
              "items": [
                {
                  "video_id": 10,
                  "remove_start_ms": 0,
                  "remove_end_ms": 0,
                  "origin": "manual",
                  "confidence": 0,
                  "detect_status": "",
                  "confirmed": false,
                  "cuts": [
                    {"kind": "intro", "status": "\(introStatus)", "start_ms": 0, "end_ms": \(introEndMS), "match_rate": 0.94},
                    {"kind": "outro", "status": "skipped", "start_ms": 0, "end_ms": 0, "match_rate": 0}
                  ]
                },
                {
                  "video_id": 11,
                  "remove_start_ms": 0,
                  "remove_end_ms": 0,
                  "origin": "manual",
                  "confidence": 0,
                  "detect_status": "",
                  "confirmed": false,
                  "cuts": [
                    {"kind": "intro", "status": "detected", "start_ms": 0, "end_ms": 88000, "match_rate": 0.92},
                    {"kind": "outro", "status": "skipped", "start_ms": 0, "end_ms": 0, "match_rate": 0}
                  ]
                }
              ]
            },
            "tracks": {"audio": [], "subtitle": []}
          }
        }
        """
    }

    private func route(method: String, path: String, body: String) -> (String, String, Data) {
        if method == "POST" && path == "/api/ios/v1/video-edit/open-project" {
            lock.lock()
            let rev = seriesRevision
            let status = seriesIntroStatus
            let endMS = seriesIntroEndMS
            lock.unlock()
            let proj = seriesProjectJSON(id: 20, rev: rev, introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data("{\"project\":\(proj),\"created\":false}".utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/20" {
            lock.lock()
            let rev = seriesRevision
            let status = seriesIntroStatus
            let endMS = seriesIntroEndMS
            lock.unlock()
            let proj = seriesProjectJSON(id: 20, rev: rev, introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/20/sources" {
            let json = """
            {
              "sources": [
                {"video_id": 10, "name": "雾港 E01.mkv", "title": "雾港 第1集", "duration_ms": 2700000, "display_width": 1920, "display_height": 1080, "frame_rate": "24/1", "hdr": false, "size_bytes": 104857600, "source_version": "sv10", "error_code": "", "error_message": ""},
                {"video_id": 11, "name": "雾港 E02.mkv", "title": "雾港 第2集", "duration_ms": 2700000, "display_width": 1920, "display_height": 1080, "frame_rate": "24/1", "hdr": false, "size_bytes": 104857600, "source_version": "sv11", "error_code": "", "error_message": ""}
              ]
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/20/recipe" {
            lock.lock()
            let delayMS = seriesPutDelayMS
            let shouldConflict = seriesFailConflict
            let shouldError = seriesFailServerError
            lock.unlock()
            if delayMS > 0 {
                Thread.sleep(forTimeInterval: Double(delayMS) / 1000.0)
            }
            lock.lock()
            seriesPutCount += 1
            if shouldConflict {
                lock.unlock()
                return ("409 Conflict", "application/json", Data("{\"code\":\"edit_project_conflict\",\"message\":\"conflict\"}".utf8))
            }
            if shouldError {
                lock.unlock()
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"disk busy\"}".utf8))
            }
            if let parsed = parseSeriesIntro(from: body) {
                seriesIntroStatus = parsed.status
                seriesIntroEndMS = parsed.endMS
            }
            seriesRevision += 1
            let rev = seriesRevision
            let status = seriesIntroStatus
            let endMS = seriesIntroEndMS
            lock.unlock()
            let proj = seriesProjectJSON(id: 20, rev: rev, introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/20/duplicate" {
            lock.lock()
            dup120Created = true
            dup120DuplicateCalls += 1
            dup120IntroStatus = seriesIntroStatus
            dup120IntroEndMS = seriesIntroEndMS
            dup120Revision = 1
            let status = dup120IntroStatus
            let endMS = dup120IntroEndMS
            lock.unlock()
            let proj = seriesProjectJSON(id: 120, rev: 1, introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/120/recipe" {
            lock.lock()
            if let parsed = parseSeriesIntro(from: body) {
                dup120IntroStatus = parsed.status
                dup120IntroEndMS = parsed.endMS
            }
            dup120Revision += 1
            let rev = dup120Revision
            let status = dup120IntroStatus
            let endMS = dup120IntroEndMS
            lock.unlock()
            let proj = seriesProjectJSON(id: 120, rev: rev, introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        // Suite B: Partial trim_intro project 50 for Source Cleanup Sheet
        if method == "GET" && path == "/api/ios/v1/video-edit/projects/50" {
            let json = """
            {
              "id": 50,
              "kind": "trim_intro",
              "title": "雾港 整季",
              "status": "partial",
              "revision": 4,
              "mode": "precise",
              "recipe": {"v": 1},
              "items": [
                {"id": 1, "seq": 1, "status": "completed", "source_video_ids": [301], "output_video_id": 901},
                {"id": 2, "seq": 2, "status": "completed", "source_video_ids": [302], "output_video_id": 902},
                {"id": 3, "seq": 3, "status": "failed", "source_video_ids": [303]}
              ]
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/50/sources" {
            let json = """
            {
              "sources": [
                {"video_id": 301, "name": "雾港 E01.mkv", "title": "雾港 第1集", "duration_ms": 2700000, "size_bytes": 100000000, "source_version": "sv301", "error_code": "", "error_message": ""},
                {"video_id": 302, "name": "雾港 E02.mkv", "title": "雾港 第2集", "duration_ms": 2700000, "size_bytes": 120000000, "source_version": "sv302", "error_code": "", "error_message": ""},
                {"video_id": 303, "name": "雾港 E03.mkv", "title": "雾港 第3集", "duration_ms": 2700000, "size_bytes": 130000000, "source_version": "sv303", "error_code": "", "error_message": ""}
              ]
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path.hasPrefix("/api/ios/v1/videos/") && path.hasSuffix("/trash") {
            let comps = path.split(separator: "/")
            let vid = comps.count >= 2 ? (Int(comps[comps.count - 2]) ?? 0) : 0
            var deleteFile = false
            var sourceVersion = ""
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                deleteFile = (obj["delete_file"] as? Bool) ?? false
                sourceVersion = (obj["source_version"] as? String) ?? ""
            }
            lock.lock()
            trashedCalls.append((vid, deleteFile, sourceVersion))
            let shouldFail = failTrashVideoIDs.contains(vid)
            lock.unlock()
            if shouldFail {
                return ("409 Conflict", "application/json", Data("{\"code\":\"source_changed\",\"message\":\"原文件已变化，请刷新后再试\"}".utf8))
            }
            return ("200 OK", "application/json", Data("{\"succeeded\":1}".utf8))
        }

        // Suite C: Multi-output preflight with 200 duplicate warnings -> single merged checkbox submits all 200 keys
        if method == "POST" && path == "/api/ios/v1/video-edit/projects/60/preflight" {
            var sources: [String] = []
            var outputs: [String] = []
            var warnings: [String] = []
            for i in 1...200 {
                sources.append("{\"video_id\":\(i),\"name\":\"E\(i).mkv\",\"duration_ms\":2700000,\"display_width\":1920,\"display_height\":1080,\"source_version\":\"v\(i)\"}")
                outputs.append("{\"publish_mode\":\"save_copy\",\"seq\":\(i),\"video_ids\":[\(i)],\"planned_name\":\"E\(i) (去片头).mkv\",\"duration_ms\":2520000,\"estimated_bytes\":50000000,\"free_bytes\":90000000000}")
                warnings.append("{\"code\":\"subtitle_shift\",\"key\":\"w_\(i)\",\"message\":\"内嵌字幕位置可能偏移\",\"video_id\":\(i),\"seq\":\(i)}")
            }
            let json = """
            {
              "project_id": 60,
              "revision": 5,
              "kind": "trim_intro",
              "mode": "precise",
              "sources": [\(sources.joined(separator: ","))],
              "outputs": [\(outputs.joined(separator: ","))],
              "conflicts": [],
              "warnings": [\(warnings.joined(separator: ","))],
              "errors": [],
              "ready": true
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/60/queue" {
            var acks: [String] = []
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = obj["acknowledged_warnings"] as? [String] {
                acks = list
            }
            lock.lock()
            queueCallCount += 1
            lastAcknowledgedWarnings = acks
            lock.unlock()
            return ("200 OK", "application/json", Data("{\"queued\":true,\"unacknowledged\":[]}".utf8))
        }

        return ("404 Not Found", "application/json", Data("{\"code\":\"not_found\",\"message\":\"stub\"}".utf8))
    }
}

// MARK: - Harness & Offscreen Window Helpers (Strict Titled + fullSizeContentView + Unified Toolbar)

private var failures = 0
private var checks = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        fputs("FAIL [line \(line)] \(message)\n", stderr)
    }
}

private func pumpRunLoop(_ seconds: TimeInterval = 0.05) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

@MainActor
private func makeStrictStudioWindow(width: CGFloat = 1120, height: CGFloat = 740) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = false
    let tb = NSToolbar(identifier: "Phase2CheckToolbar")
    window.toolbar = tb
    window.toolbarStyle = .unified
    return window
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

/// Collects all SwiftUI Button hit-target rects (`_FocusRingView`) inside `root` in window coordinates,
/// partitioned by whether they live inside an `NSScrollView`.
@MainActor
private func findButtonFrames(in root: NSView) -> (inScroll: [NSRect], outsideScroll: [NSRect]) {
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

// MARK: - Suite A: Shared StudioDraftSession on Series (trim_intro) Recipe
// Covers: close-flush, immediate reopen with same view identity, conflict duplicate, failure retry, top-bar click.

@MainActor
private func runSeriesDraftSessionChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    // A1: Open StudioSeriesEditorView, edit trim_intro cut, immediately close window -> server receives updated cut
    stub.resetSeries()
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        var backClosed = 0

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11], projectID: nil, title: "雾港")
        let view = StudioSeriesEditorView(request: req) { backClosed += 1 }
            .environment(appState)
            .frame(width: 1120, height: 740)

        let hosting = FirstMouseHostingView(rootView: view)
        let win = makeStrictStudioWindow()
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            pumpRunLoop(0.03)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening { break }
        }
        guard let draft = appState.activeStudioSession as? StudioDraftSession, !draft.isOpening else {
            expect(false, "Suite A1: StudioSeriesEditorView opens trim_intro draft")
            win.close()
            return
        }
        expect(draft.sources.count == 2 && draft.project?.id == 20,
               "Suite A1: loaded 2 sources for trim_intro project 20 (sources=\(draft.sources.count))")

        // Verify top-bar Back button hitTest works in titled + fullSizeContentView + toolbar window
        let backPt = NSPoint(x: 106, y: win.frame.height - 27)
        expect(hosting.hitTest(backPt) != nil, "Suite A1: StudioSeriesEditorView top-bar Back button receives hitTest")

        // Edit trim_intro intro cut to manual [0, 75000) and immediately close window before 350ms debounce
        draft.updateRecipe { recipe in
            recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
            recipe.trimIntro?.items[0].cuts?[0].endMS = 75_000
        }
        win.contentView = nil
        win.close()

        let waitFlush = Date().addingTimeInterval(2.0)
        while Date() < waitFlush && (stub.seriesIntroEndMS != 75_000 || StudioPendingSaveRegistry.shared.hasPendingDrains) {
            pumpRunLoop(0.03)
        }
        expect(stub.seriesIntroEndMS == 75_000 && stub.seriesIntroStatus == VideoEditCutStatus.manual,
               "Suite A1 (close-flush): server persisted trim_intro manual endMS=75000 (got status=\(stub.seriesIntroStatus), endMS=\(stub.seriesIntroEndMS))")
        _ = backClosed
    }

    // A2: Same view identity close with slow 200ms PUT + immediate reopen -> waits for drain & loads updated trim_intro cut
    stub.resetSeries()
    stub.seriesPutDelayMS = 200
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11], projectID: nil, title: "雾港")
        let hosting = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req, onClose: {})
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        let win1 = makeStrictStudioWindow()
        win1.contentView = hosting
        hosting.frame = win1.contentView!.bounds
        win1.orderBack(nil)
        let d1 = Date().addingTimeInterval(3.0)
        while Date() < d1 {
            pumpRunLoop(0.03)
            if let s = appState.activeStudioSession as? StudioDraftSession, !s.isOpening { break }
        }
        guard let draft1 = appState.activeStudioSession as? StudioDraftSession else {
            expect(false, "Suite A2: initial series draft opened")
            win1.close()
            return
        }
        draft1.updateRecipe { recipe in
            recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
            recipe.trimIntro?.items[0].cuts?[0].endMS = 64_000
        }
        win1.contentView = nil
        win1.close()
        pumpRunLoop(0.03)

        // Re-attach EXACT SAME hosting view immediately while 200ms PUT is in flight
        let win2 = makeStrictStudioWindow()
        win2.contentView = hosting
        hosting.frame = win2.contentView!.bounds
        win2.orderBack(nil)
        let d2 = Date().addingTimeInterval(3.0)
        while Date() < d2 {
            pumpRunLoop(0.04)
            if let s2 = appState.activeStudioSession as? StudioDraftSession, !s2.isOpening { break }
        }
        let draft2 = appState.activeStudioSession as? StudioDraftSession
        expect(draft2 != nil && draft2 !== draft1, "Suite A2: reopened view uses fresh StudioDraftSession")
        expect(stub.seriesIntroEndMS == 64_000, "Suite A2: slow PUT finished and persisted 64000")
        expect(draft2?.isOpening == false && draft2?.recipe.trimIntro?.items.first?.cuts?.first?.endMS == 64_000,
               "Suite A2 (immediate reopen): reopened session waited for drain and loaded endMS=64000 (got \(String(describing: draft2?.recipe.trimIntro?.items.first?.cuts?.first?.endMS)))")

        draft2?.shutdownImmediately()
        win2.contentView = nil
        win2.close()
    }

    // A3: Conflict on window close -> duplicates trim_intro draft into project 120 and defers toast
    stub.resetSeries()
    stub.seriesFailConflict = true
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        appState.setMainWindowVisible(true)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11], projectID: nil, title: "雾港")
        let hosting = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req, onClose: {})
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        let win = makeStrictStudioWindow()
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        let d1 = Date().addingTimeInterval(3.0)
        while Date() < d1 {
            pumpRunLoop(0.03)
            if let s = appState.activeStudioSession as? StudioDraftSession, !s.isOpening { break }
        }
        if let draft = appState.activeStudioSession as? StudioDraftSession {
            draft.updateRecipe { recipe in
                recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
                recipe.trimIntro?.items[0].cuts?[0].endMS = 82_000
            }
        }
        win.contentView = nil
        win.close()
        appState.setMainWindowVisible(false)

        let waitDup = Date().addingTimeInterval(2.5)
        while Date() < waitDup && (StudioPendingSaveRegistry.shared.hasPendingDrains || !stub.dup120Created) {
            pumpRunLoop(0.03)
        }
        expect(stub.dup120Created && stub.dup120IntroEndMS == 82_000 && stub.seriesIntroEndMS == 90_000,
               "Suite A3 (conflict duplicate): saved 82000 into dup 120 without overwriting 20 (dup=\(stub.dup120IntroEndMS), orig=\(stub.seriesIntroEndMS))")
        expect(appState.lastToast == nil && appState.deferredToastText != nil,
               "Suite A3: duplicate notice deferred while window hidden")
        appState.setMainWindowVisible(true)
        expect(appState.lastToast == "草稿已在别处更新，已将刚才的修改另存为新草稿",
               "Suite A3: deferred notice shown on window reappear")
    }

    // A4: Non-conflict failure on window close -> injectable alert Retry succeeds and persists trim_intro cut
    let originalPresenter = StudioWindowCloseAlertPresenter.presentFailure
    defer { StudioWindowCloseAlertPresenter.presentFailure = originalPresenter }
    stub.resetSeries()
    stub.seriesFailServerError = true
    do {
        var promptCount = 0
        StudioWindowCloseAlertPresenter.presentFailure = { _ in
            promptCount += 1
            stub.seriesFailServerError = false
            return .retry
        }

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11], projectID: nil, title: "雾港")
        let hosting = FirstMouseHostingView(
            rootView: StudioSeriesEditorView(request: req, onClose: {})
                .environment(appState)
                .frame(width: 1120, height: 740)
        )
        let win = makeStrictStudioWindow()
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        let d1 = Date().addingTimeInterval(3.0)
        while Date() < d1 {
            pumpRunLoop(0.03)
            if let s = appState.activeStudioSession as? StudioDraftSession, !s.isOpening { break }
        }
        if let draft = appState.activeStudioSession as? StudioDraftSession {
            draft.updateRecipe { recipe in
                recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
                recipe.trimIntro?.items[0].cuts?[0].endMS = 71_000
            }
        }
        win.contentView = nil
        win.close()

        let waitRetry = Date().addingTimeInterval(2.5)
        while Date() < waitRetry && (StudioPendingSaveRegistry.shared.hasPendingDrains || stub.seriesIntroEndMS != 71_000) {
            pumpRunLoop(0.03)
        }
        expect(promptCount == 1 && stub.seriesIntroEndMS == 71_000 && !StudioPendingSaveRegistry.shared.hasPendingDrains,
               "Suite A4 (failure retry): prompted once and saved 71000 on retry (prompts=\(promptCount), endMS=\(stub.seriesIntroEndMS))")
    }
}

// MARK: - Suite B: StudioSourceCleanupSheet Real Clicks (Gate + Partial Failure + source_version)

@MainActor
private func runSourceCleanupSheetChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    stub.resetTrashAndQueue()
    stub.failTrashVideoIDs = [302] // 301 succeeds, 302 fails with 409 source_changed; 303 must not appear!

    let api = APIClient(profile: profile)
    var didTrashCount = 0
    let sheet = StudioSourceCleanupSheet(
        projectID: 50,
        projectTitle: "雾港 整季",
        api: api,
        onDidTrashAny: { didTrashCount += 1 },
        onDismiss: {}
    )
    .frame(width: 560, height: 520)

    let hosting = FirstMouseHostingView(rootView: sheet)
    let win = makeStrictStudioWindow(width: 560, height: 520)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let loadDeadline = Date().addingTimeInterval(3.0)
    while Date() < loadDeadline {
        pumpRunLoop(0.05)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        let btns = findButtonFrames(in: hosting)
        if btns.inScroll.count == 2 && btns.outsideScroll.count >= 3 {
            break
        }
    }

    let initialButtons = findButtonFrames(in: hosting)
    expect(initialButtons.inScroll.count == 2,
           "Suite B: partial project renders exactly 2 completed source rows (excludes failed E03; got \(initialButtons.inScroll.count))")
    // Outside scrollview: review gate checkbox is widest (> 300pt); trash CTA is bottom-rightmost button
    let gateRect = initialButtons.outsideScroll.first(where: { $0.width > 300 })
    let trashBtnRect = initialButtons.outsideScroll
        .filter { $0.width <= 300 }
        .max(by: { $0.maxX < $1.maxX })
    expect(gateRect != nil, "Suite B: review gate checkbox is mounted and locatable")
    expect(trashBtnRect != nil, "Suite B: trash CTA button is mounted and locatable")

    // 1. Clicking '移到废纸篓' BEFORE checking review gate MUST NOT call trash API
    if let trashBtnRect {
        sendClick(in: win, atWindowPoint: NSPoint(x: trashBtnRect.midX, y: trashBtnRect.midY))
        pumpRunLoop(0.15)
        expect(stub.trashedCalls.isEmpty, "Suite B: trash button is blocked before review gate is checked (calls=\(stub.trashedCalls.count))")
    }

    // 2. Real click on review gate checkbox, then real click on '移到废纸篓'
    if let gateRect, let trashBtnRect {
        sendClick(in: win, atWindowPoint: NSPoint(x: gateRect.midX, y: gateRect.midY))
        pumpRunLoop(0.1)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        sendClick(in: win, atWindowPoint: NSPoint(x: trashBtnRect.midX, y: trashBtnRect.midY))

        let trashDeadline = Date().addingTimeInterval(3.0)
        while Date() < trashDeadline && stub.trashedCalls.count < 2 {
            pumpRunLoop(0.05)
        }
        pumpRunLoop(0.15)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
    }

    expect(stub.trashedCalls.count == 2, "Suite B: trashed exactly the 2 completed episodes' sources (got \(stub.trashedCalls.count))")
    expect(stub.trashedCalls.contains { $0.videoID == 301 && $0.deleteFile && $0.sourceVersion == "sv301" },
           "Suite B: video 301 trashed with delete_file=true and source_version=sv301")
    expect(stub.trashedCalls.contains { $0.videoID == 302 && $0.deleteFile && $0.sourceVersion == "sv302" },
           "Suite B: video 302 attempted with delete_file=true and source_version=sv302")
    expect(!stub.trashedCalls.contains { $0.videoID == 303 },
           "Suite B: failed episode 303 source was NEVER included or trashed")
    expect(didTrashCount == 1, "Suite B: onDidTrashAny invoked after partial success")

    // Failed item 302 remains visible in sheet list (1 row), succeeded item 301 removed
    let afterButtons = findButtonFrames(in: hosting)
    expect(afterButtons.inScroll.count == 1,
           "Suite B: succeeded source E01 removed while failed source E02 stays in list (rows=\(afterButtons.inScroll.count))")

    win.contentView = nil
    win.close()
}

// MARK: - Suite C: StudioCommonExportSheet Real Click on Merged 200 Warnings Submits All 200 Keys

@MainActor
private func runMergedWarningsExportChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    stub.resetTrashAndQueue()
    let api = APIClient(profile: profile)
    var enqueuedCount = 0

    let sheet = StudioCommonExportSheet(
        title: "导出 200 集",
        primaryButtonTitle: "导出",
        api: api,
        projectID: 60,
        isMultiOutput: true,
        serverRevision: { 5 },
        currentTracks: { EditTrackChoices() },
        commitBeforePreflight: { _ in .success(()) },
        flushWithoutCommit: {},
        onEnqueued: { enqueuedCount += 1 },
        onDismiss: {},
        summaryContent: { preflight in
            StudioMultiOutputExportSummaryView(preflight: preflight, fallbackItemCount: 200)
        },
        extraOptions: { _, _ in EmptyView() }
    )
    .frame(width: 540, height: 520)

    let hosting = FirstMouseHostingView(rootView: sheet)
    let win = makeStrictStudioWindow(width: 540, height: 520)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let loadDeadline = Date().addingTimeInterval(3.0)
    while Date() < loadDeadline {
        pumpRunLoop(0.05)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        let btns = findButtonFrames(in: hosting)
        if !btns.inScroll.isEmpty && btns.outsideScroll.count >= 2 {
            break
        }
    }

    let exportButtons = findButtonFrames(in: hosting)
    expect(exportButtons.inScroll.count == 1,
           "Suite C: 200 identical warnings collapsed into exactly 1 clickable checkbox (got \(exportButtons.inScroll.count))")
    let mergedWarnRect = exportButtons.inScroll.first
    let exportBtnRect = exportButtons.outsideScroll.max(by: { $0.maxX < $1.maxX })
    expect(mergedWarnRect != nil, "Suite C: merged warning checkbox is locatable")
    expect(exportBtnRect != nil, "Suite C: Export CTA button is locatable")

    // Clicking Export before checking merged warning MUST NOT submit
    if let exportBtnRect {
        sendClick(in: win, atWindowPoint: NSPoint(x: exportBtnRect.midX, y: exportBtnRect.midY))
        pumpRunLoop(0.15)
        expect(stub.queueCallCount == 0, "Suite C: Export disabled before checking merged warning")
    }

    // Check the SINGLE merged warning checkbox, then click Export
    if let mergedWarnRect, let exportBtnRect {
        sendClick(in: win, atWindowPoint: NSPoint(x: mergedWarnRect.midX, y: mergedWarnRect.midY))
        pumpRunLoop(0.1)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        sendClick(in: win, atWindowPoint: NSPoint(x: exportBtnRect.midX, y: exportBtnRect.midY))

        let queueDeadline = Date().addingTimeInterval(3.0)
        while Date() < queueDeadline && stub.queueCallCount == 0 {
            pumpRunLoop(0.05)
        }
    }

    expect(stub.queueCallCount == 1, "Suite C: POST /queue called once after checking merged warning")
    expect(stub.lastAcknowledgedWarnings.count == 200,
           "Suite C: submitted ALL 200 acknowledged_warnings keys (got \(stub.lastAcknowledgedWarnings.count))")
    expect(stub.lastAcknowledgedWarnings.first == "w_1" && stub.lastAcknowledgedWarnings.last == "w_200",
           "Suite C: keys include w_1 through w_200")
    expect(enqueuedCount == 1, "Suite C: onEnqueued fired after queue success")

    win.contentView = nil
    win.close()
}

// MARK: - Suite D: HD Picker Pure Ranking & Warnings

private func runHDPickerLogicChecks() {
    let longVideo = VideoCard(id: 1, title: "长夜", duration: 7200, width: 1280, height: 720)
    let vgHD = VideoCard(id: 2, title: "长夜 1080p", duration: 7100, width: 1920, height: 1080)
    let searchOther = VideoCard(id: 3, title: "长夜 花絮", duration: 1200, width: 1280, height: 720)
    let candidates = StudioHDPickerLogic.candidates(
        currentVideoID: 1,
        versionGroupMembers: [longVideo, vgHD],
        searchResults: [searchOther, vgHD, longVideo]
    )
    expect(candidates.map(\.id) == [2, 3], "Suite D: excludes self, places version-group member first, deduplicates")
    expect(candidates[0].isSameVersionGroup && !candidates[1].isSameVersionGroup, "Suite D: version-group flag set accurately")
    expect(StudioHDPickerLogic.warnings(longVideo: longVideo, hdVideo: vgHD).isEmpty, "Suite D: higher-res matching-duration HD video has no warnings")
    let warns = StudioHDPickerLogic.warnings(longVideo: longVideo, hdVideo: searchOther)
    expect(warns.count == 2, "Suite D: equal-or-lower resolution AND large duration difference both produce non-blocking warnings (got \(warns.count))")
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    let stub = Phase2StudioStubServer()
    expect(stub.start(), "Phase2 loopback stub server starts")
    defer { stub.stop() }

    let profile = ServerProfile(
        id: "studio-phase2-test",
        name: "Stub",
        host: "127.0.0.1",
        port: Int(stub.port),
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )

    runHDPickerLogicChecks()
    runSeriesDraftSessionChecks(stub: stub, profile: profile)
    runSourceCleanupSheetChecks(stub: stub, profile: profile)
    runMergedWarningsExportChecks(stub: stub, profile: profile)

    if failures > 0 {
        fputs("StudioPhase2Check: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioPhase2Check: all \(checks) Phase 2/3 offscreen NSWindow & logic assertions passed.")
}
