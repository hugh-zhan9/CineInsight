import AppKit
import AVKit
import Darwin
import Observation
import SwiftUI

// MARK: - Test-Only NSHostingView Subclass for Inactive Offscreen First-Mouse Clicks

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Minimal Test-Only Shims for Non-Studio Symbols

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

struct MPVPlayerRepresentable: NSViewRepresentable {
    let libraryPath: String
    let handle: MPVPlayerHandle
    let onError: (String) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct AVKitFallbackPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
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

@MainActor
@Observable
final class AppState {
    var api = APIClient()
    var activeProfile = ServerProfile.localDefault
    var isWindowFullScreen: Bool = false
    var videoEditEventToken: Int = 0
    var lastVideoEditEvent: VideoEditStateEvent?
    var activeStudioSession: StudioEditorSession?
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

    func refreshVideoEditStatusCount() async {}
}

// MARK: - Tiny Loopback HTTP Stub Server (Ephemeral Port, Never Touches 18090/18190)

final class LoopbackStudioStubServer: @unchecked Sendable {
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private var isStopped = false
    private let lock = NSLock()
    private var revision: UInt64 = 1
    var failPutWithConflict: Bool = false
    private var project2Analyzing: Bool = false
    var deletedProjectIDs: [Int] = []

    // Stateful store for Round 5 window-close drain tests (video 3 -> project 3, duplicate -> project 103)
    var project3Rect = (x: 0, y: 0, w: 1920, h: 1080)
    var project3Revision: UInt64 = 1
    var project3PutCount: Int = 0
    var project3FailConflict: Bool = false
    var project3FailServerError: Bool = false
    var project3PutDelayMS: Int = 0
    var project103Created: Bool = false
    var project103DuplicateCalls: Int = 0
    var project103FailPutOnce: Bool = false
    var project103Rect = (x: 0, y: 0, w: 1920, h: 1080)
    var project103Revision: UInt64 = 1
    var project103PutCount: Int = 0

    func resetProject3() {
        lock.lock()
        project3Rect = (x: 0, y: 0, w: 1920, h: 1080)
        project3Revision = 1
        project3PutCount = 0
        project3FailConflict = false
        project3FailServerError = false
        project3PutDelayMS = 0
        project103Created = false
        project103DuplicateCalls = 0
        project103FailPutOnce = false
        project103Rect = (x: 0, y: 0, w: 1920, h: 1080)
        project103Revision = 1
        project103PutCount = 0
        lock.unlock()
    }

    private func parseCropRect(from body: String) -> (x: Int, y: Int, w: Int, h: Int)? {
        guard let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let recipe = obj["recipe"] as? [String: Any],
              let crop = recipe["crop"] as? [String: Any],
              let items = crop["items"] as? [[String: Any]],
              let first = items.first,
              let rect = first["rect"] as? [String: Any],
              let x = (rect["x"] as? NSNumber)?.intValue,
              let y = (rect["y"] as? NSNumber)?.intValue,
              let w = (rect["width"] as? NSNumber)?.intValue,
              let h = (rect["height"] as? NSNumber)?.intValue
        else { return nil }
        return (x, y, w, h)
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
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &addrLen)
            }
        }
        guard nameRes == 0 else {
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
        let lines = raw.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else { return }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let pathWithQuery = String(parts[1])
        let path = pathWithQuery.split(separator: "?").first.map(String.init) ?? pathWithQuery
        let body: String
        if let end = headerEndOffset, end <= data.count {
            body = String(decoding: data[end...], as: UTF8.self)
        } else {
            body = ""
        }

        let (status, contentType, payload): (String, String, Data) = route(method: method, path: path, body: body)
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

    private func route(method: String, path: String, body: String) -> (String, String, Data) {
        if method == "POST" && path == "/api/ios/v1/video-edit/open" {
            var requestedVideoID = 1
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let vid = obj["video_id"] as? NSNumber {
                requestedVideoID = vid.intValue
            }
            if requestedVideoID == 3 {
                lock.lock()
                let r = project3Rect
                let rev = project3Revision
                lock.unlock()
                let json = """
                {
                  "created": false,
                  "project": {
                    "id": 3,
                    "kind": "crop",
                    "title": "Close Save Movie",
                    "mode": "precise",
                    "status": "draft",
                    "revision": \(rev),
                    "recipe": {
                      "crop": {
                        "publish_policy": "replace_full",
                        "items": [
                          {
                            "video_id": 3,
                            "source_version": "v3",
                            "confirmed": true,
                            "rect": {"x": \(r.x), "y": \(r.y), "width": \(r.w), "height": \(r.h)}
                          }
                        ]
                      }
                    }
                  },
                  "source": {
                    "video_id": 3,
                    "display_width": 1920,
                    "display_height": 1080,
                    "source_version": "v3",
                    "name": "Close Save Movie.mkv",
                    "duration_ms": 60000,
                    "container": "mkv",
                    "size": 52428800,
                    "video": {
                      "index": 0,
                      "codec": "h264",
                      "width": 1920,
                      "height": 1080,
                      "frame_rate": "24/1",
                      "bit_rate": 6000000
                    },
                    "audio": [
                      {"index": 1, "codec": "aac", "channels": 2}
                    ]
                  }
                }
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
            if requestedVideoID == 2 {
                let json = """
                {
                  "created": true,
                  "project": {
                    "id": 2,
                    "kind": "crop",
                    "title": "Empty Draft Movie",
                    "mode": "precise",
                    "status": "draft",
                    "revision": 1,
                    "recipe": {
                      "crop": {
                        "publish_policy": "replace_full",
                        "items": [
                          {
                            "video_id": 2,
                            "source_version": "v2",
                            "confirmed": true,
                            "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}
                          }
                        ]
                      }
                    }
                  },
                  "source": {
                    "video_id": 2,
                    "display_width": 1920,
                    "display_height": 1080,
                    "source_version": "v2",
                    "name": "Empty Draft Movie.mkv",
                    "duration_ms": 60000,
                    "container": "mkv",
                    "size": 52428800,
                    "video": {
                      "index": 0,
                      "codec": "h264",
                      "width": 1920,
                      "height": 1080,
                      "frame_rate": "24/1",
                      "bit_rate": 6000000
                    },
                    "audio": [
                      {"index": 1, "codec": "aac", "channels": 2}
                    ]
                  }
                }
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
            let json = """
            {
              "created": false,
              "project": {
                "id": 1,
                "kind": "crop",
                "title": "Test Movie",
                "mode": "precise",
                "status": "draft",
                "revision": 1,
                "recipe": {
                  "crop": {
                    "publish_policy": "replace_full",
                    "items": [
                      {
                        "video_id": 1,
                        "source_version": "v1",
                        "confirmed": true,
                        "rect": {"x": 0, "y": 140, "width": 1920, "height": 800}
                      }
                    ]
                  }
                }
              },
              "source": {
                "video_id": 1,
                "display_width": 1920,
                "display_height": 1080,
                "source_version": "v1",
                "name": "Test Movie.mkv",
                "duration_ms": 60000,
                "container": "mkv",
                "size": 52428800,
                "video": {
                  "index": 0,
                  "codec": "h264",
                  "width": 1920,
                  "height": 1080,
                  "frame_rate": "24/1",
                  "bit_rate": 6000000
                },
                "audio": [
                  {"index": 1, "codec": "aac", "channels": 2}
                ]
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/1/frame-position" {
            var atMS: Int64 = 5000
            var dir: Int64 = 0
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let a = obj["at_ms"] as? NSNumber { atMS = a.int64Value }
                if let d = obj["direction"] as? NSNumber { dir = d.int64Value }
            }
            let targetMS = max(0, min(60_000, atMS + dir * 42))
            let winStart = max(0, targetMS - 9_000)
            let winEnd = min(60_000, targetMS + 9_000)
            var frames: [Int64] = []
            var t = winStart
            while t <= winEnd {
                frames.append(t)
                t += 42
            }
            if !frames.contains(targetMS) {
                frames.append(targetMS)
                frames.sort()
            }
            let framesJSON = frames.map(String.init).joined(separator: ",")
            let json = """
            {"at_ms":\(targetMS),"window_start_ms":\(winStart),"window_end_ms":\(winEnd),"frame_times_ms":[\(framesJSON)]}
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/1/recipe" {
            lock.lock()
            let shouldConflict = failPutWithConflict
            if !shouldConflict { revision += 1 }
            let rev = revision
            lock.unlock()
            if shouldConflict {
                return ("409 Conflict", "application/json", Data("{\"code\":\"edit_project_conflict\",\"message\":\"conflict\"}".utf8))
            }
            let json = """
            {
              "id": 1,
              "kind": "crop",
              "title": "Test Movie",
              "mode": "precise",
              "status": "draft",
              "revision": \(rev),
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 1,
                      "source_version": "v1",
                      "confirmed": true,
                      "rect": {"x": 0, "y": 140, "width": 1920, "height": 800}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/2/recipe" {
            let json = """
            {
              "id": 2,
              "kind": "crop",
              "title": "Empty Draft Movie",
              "mode": "precise",
              "status": "draft",
              "revision": 2,
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 2,
                      "source_version": "v2",
                      "confirmed": false,
                      "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/2/detect-crop" {
            lock.lock()
            project2Analyzing = true
            lock.unlock()
            let json = """
            {
              "id": 2,
              "kind": "crop",
              "title": "Empty Draft Movie",
              "mode": "precise",
              "status": "analyzing",
              "revision": 3,
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 2,
                      "source_version": "v2",
                      "confirmed": false,
                      "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/2/cancel" {
            lock.lock()
            project2Analyzing = false
            lock.unlock()
            return ("200 OK", "application/json", Data("{\"status\":\"draft\"}".utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/2" {
            lock.lock()
            let status = project2Analyzing ? "analyzing" : "draft"
            lock.unlock()
            let json = """
            {
              "id": 2,
              "kind": "crop",
              "title": "Empty Draft Movie",
              "mode": "precise",
              "status": "\(status)",
              "revision": 3,
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 2,
                      "source_version": "v2",
                      "confirmed": false,
                      "rect": {"x": 0, "y": 0, "width": 1920, "height": 1080}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "DELETE" && path == "/api/ios/v1/video-edit/projects/2" {
            lock.lock()
            deletedProjectIDs.append(2)
            lock.unlock()
            return ("200 OK", "application/json", Data("{}".utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/3/recipe" {
            lock.lock()
            let delayMS = project3PutDelayMS
            let shouldConflict = project3FailConflict
            let shouldServerError = project3FailServerError
            lock.unlock()
            if delayMS > 0 {
                Thread.sleep(forTimeInterval: Double(delayMS) / 1000.0)
            }
            lock.lock()
            project3PutCount += 1
            if shouldConflict {
                lock.unlock()
                return ("409 Conflict", "application/json", Data("{\"code\":\"edit_project_conflict\",\"message\":\"conflict\"}".utf8))
            }
            if shouldServerError {
                lock.unlock()
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"disk full\"}".utf8))
            }
            if let rect = parseCropRect(from: body) {
                project3Rect = rect
            }
            project3Revision += 1
            let r = project3Rect
            let rev = project3Revision
            lock.unlock()
            let json = """
            {
              "id": 3,
              "kind": "crop",
              "title": "Close Save Movie",
              "mode": "precise",
              "status": "draft",
              "revision": \(rev),
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 3,
                      "source_version": "v3",
                      "confirmed": true,
                      "rect": {"x": \(r.x), "y": \(r.y), "width": \(r.w), "height": \(r.h)}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/3/duplicate" {
            lock.lock()
            project103Created = true
            project103DuplicateCalls += 1
            project103Rect = project3Rect
            project103Revision = 1
            let r = project103Rect
            lock.unlock()
            let json = """
            {
              "id": 103,
              "kind": "crop",
              "title": "Close Save Movie (副本)",
              "mode": "precise",
              "status": "draft",
              "revision": 1,
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 3,
                      "source_version": "v3",
                      "confirmed": true,
                      "rect": {"x": \(r.x), "y": \(r.y), "width": \(r.w), "height": \(r.h)}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/103/recipe" {
            lock.lock()
            project103PutCount += 1
            if project103FailPutOnce {
                project103FailPutOnce = false
                lock.unlock()
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"temp error\"}".utf8))
            }
            if let rect = parseCropRect(from: body) {
                project103Rect = rect
            }
            project103Revision += 1
            let r = project103Rect
            let rev = project103Revision
            lock.unlock()
            let json = """
            {
              "id": 103,
              "kind": "crop",
              "title": "Close Save Movie (副本)",
              "mode": "precise",
              "status": "draft",
              "revision": \(rev),
              "recipe": {
                "crop": {
                  "publish_policy": "replace_full",
                  "items": [
                    {
                      "video_id": 3,
                      "source_version": "v3",
                      "confirmed": true,
                      "rect": {"x": \(r.x), "y": \(r.y), "width": \(r.w), "height": \(r.h)}
                    }
                  ]
                }
              }
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/videos/1/cut-suggestions" {
            return ("200 OK", "application/json", Data("{\"suggestions\":[]}".utf8))
        }

        return ("404 Not Found", "application/json", Data("{\"code\":\"not_found\",\"message\":\"stub\"}".utf8))
    }
}

// MARK: - Test Harness Helpers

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
private func sendKey(
    in window: NSWindow,
    type: NSEvent.EventType,
    keyCode: UInt16,
    characters: String,
    charactersIgnoringModifiers: String,
    modifierFlags: NSEvent.ModifierFlags,
    isARepeat: Bool = false
) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let ev = NSEvent.keyEvent(
        with: type,
        location: .zero,
        modifierFlags: modifierFlags,
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: charactersIgnoringModifiers,
        isARepeat: isARepeat,
        keyCode: keyCode
    ) else { return }
    NSApp.sendEvent(ev)
    pumpRunLoop(0.05)
}

private func isInsideScrollView(_ view: NSView?) -> Bool {
    var cur = view
    while let v = cur {
        let name = String(describing: type(of: v))
        if v is NSScrollView || name.contains("ScrollView") {
            return true
        }
        cur = v.superview
    }
    return false
}

// MARK: - Suite 1: StudioTimelineView Offscreen HitTest (Rules D.13, D.14)

@MainActor
private func runTimelineHitTestChecks() {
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

    let allViews = findAllViews(in: hosting)
    let wheelView = allViews.first { String(describing: type(of: $0)).contains("WheelCaptureNSView") }
    expect(wheelView != nil, "WheelCaptureNSView is mounted in StudioTimelineView")

    if let wheelView {
        let stripRect = wheelView.convert(wheelView.bounds, to: hosting)
        expect(stripRect.width > 500 && abs(stripRect.height - 66) < 2,
               "WheelCaptureNSView matches 66pt filmstrip track (got \(stripRect))")

        let localMid = NSPoint(x: wheelView.bounds.midX, y: wheelView.bounds.midY)
        expect(wheelView.hitTest(localMid) == nil, "WheelCaptureNSView.hitTest returns nil")

        let trackCenter = NSPoint(x: stripRect.midX, y: stripRect.midY)
        let hitAtTrackCenter = hosting.hitTest(trackCenter)
        expect(hitAtTrackCenter != nil && hitAtTrackCenter !== wheelView,
               "Track center hitTest passes through WheelCaptureNSView")

        sendClick(in: window, atWindowPoint: hosting.convert(trackCenter, to: nil))
        expect(abs(session.currentMS - 30_000) < 1_000,
               "Real mouse click on filmstrip track seeks playhead near 30000ms (got \(session.currentMS)ms)")

        let cutEdgeX = stripRect.minX + stripRect.width * (10_000.0 / 60_000.0)
        let cutEdgePt = NSPoint(x: cutEdgeX, y: stripRect.midY)
        let hitAtCutEdge = hosting.hitTest(cutEdgePt)
        expect(hitAtCutEdge != nil && hitAtCutEdge !== wheelView,
               "Cut-edge handle point passes through WheelCaptureNSView")

        sendClick(in: window, atWindowPoint: hosting.convert(cutEdgePt, to: nil))
        expect(session.selectedCutEdge == StudioSelectedCutEdge(cutIndex: 0, isEnd: false),
               "Real mouse click on cut-edge handle selects cut 0 start edge (got \(String(describing: session.selectedCutEdge)))")

        session.clearCutEdgeSelection()
        session.pendingTimelineSelection = StudioTimeRange(startMS: 30_000, endMS: 45_000)
        hosting.needsLayout = true
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)

        let pillCenterX = stripRect.minX + stripRect.width * (37_500.0 / 60_000.0)
        let pillMidY = hosting.isFlipped ? (stripRect.minY - 20.0) : (stripRect.maxY + 20.0)
        let cutButtonPt = NSPoint(x: pillCenterX - 42, y: pillMidY)
        let keepButtonPt = NSPoint(x: pillCenterX + 42, y: pillMidY)

        let cutWinPt = hosting.convert(cutButtonPt, to: nil)
        let stripTopInWin = hosting.convert(NSPoint(x: stripRect.midX, y: hosting.isFlipped ? stripRect.minY : stripRect.maxY), to: nil).y
        expect(cutWinPt.y > stripTopInWin,
               "Floating '去掉这段' button point is strictly above 66pt strip in window coords")

        let hitCut = hosting.hitTest(cutButtonPt)
        let hitKeep = hosting.hitTest(keepButtonPt)
        expect(hitCut != nil && hitCut !== wheelView, "Floating '去掉这段' button receives hitTest")
        expect(hitKeep != nil && hitKeep !== wheelView, "Floating '只留这段' button receives hitTest")

        sendClick(in: window, atWindowPoint: hosting.convert(cutButtonPt, to: nil))
        expect(session.pendingTimelineSelection == nil, "Real click on floating '去掉这段' clears pending selection")
        expect(session.model.removeRanges.contains(StudioTimeRange(startMS: 30_000, endMS: 45_000)),
               "Real click on floating '去掉这段' adds [30000, 45000)")

        session.pendingTimelineSelection = StudioTimeRange(startMS: 20_000, endMS: 40_000)
        hosting.needsLayout = true
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)
        let keepMidX = stripRect.minX + stripRect.width * (30_000.0 / 60_000.0)
        let keepBtnPt2 = NSPoint(x: keepMidX + 42, y: pillMidY)
        sendClick(in: window, atWindowPoint: hosting.convert(keepBtnPt2, to: nil))
        expect(session.pendingTimelineSelection == nil, "Real click on floating '只留这段' clears pending selection")
        expect(session.model.removeRanges == [
            StudioTimeRange(startMS: 0, endMS: 20_000),
            StudioTimeRange(startMS: 40_000, endMS: 60_000),
        ], "Real click on floating '只留这段' keeps only [20000, 40000)")

        let removedMidX = stripRect.minX + stripRect.width * (10_000.0 / 60_000.0)
        sendClick(in: window, atWindowPoint: hosting.convert(NSPoint(x: removedMidX, y: stripRect.midY), to: nil))
        expect(session.selectedCutIndex == 0, "Real click inside removed segment selects cut index 0")

        hosting.needsLayout = true
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.15)

        let restoreBtnPt = NSPoint(x: removedMidX, y: pillMidY)
        let hitRestore = hosting.hitTest(restoreBtnPt)
        expect(hitRestore != nil && hitRestore !== wheelView, "Floating '恢复这段' button receives hitTest")

        sendClick(in: window, atWindowPoint: hosting.convert(restoreBtnPt, to: nil))
        expect(session.selectedCutIndex == nil, "Real click on floating '恢复这段' clears cut selection")
        expect(session.model.removeRanges == [StudioTimeRange(startMS: 40_000, endMS: 60_000)],
               "Real click on floating '恢复这段' restores cut 0")
    }

    session.shutdownImmediately()
    window.close()
}

// MARK: - Suite 2: Full StudioEditorView in Titled fullSizeContentView + Toolbar Window (Items 1, 2, 5)

@MainActor
private func runFullEditorWindowChecks() {
    let stub = LoopbackStudioStubServer()
    expect(stub.start(), "Loopback HTTP stub server starts on ephemeral port")
    defer { stub.stop() }

    let appState = AppState()
    let profile = ServerProfile(
        id: "studio-test",
        name: "Stub",
        host: "127.0.0.1",
        port: Int(stub.port),
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    var closedCount = 0
    let editorView = StudioEditorView(
        request: StudioEditorRequest(videoID: 1, projectID: 1, title: "Test Movie"),
        onClose: { closedCount += 1 }
    )
    .environment(appState)
    .frame(width: 1200, height: 760)

    let hosting = FirstMouseHostingView(rootView: editorView)
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: 1200, height: 760),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = false
    let tb = NSToolbar(identifier: "StudioHitTestUnifiedToolbar")
    window.toolbar = tb
    window.toolbarStyle = .unified

    window.contentView = hosting
    hosting.frame = window.contentView!.bounds
    window.orderBack(nil)
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    // Wait for StudioEditorView.open() against loopback stub
    let deadline = Date().addingTimeInterval(3.0)
    while Date() < deadline {
        pumpRunLoop(0.05)
        if let s = appState.activeStudioSession, !s.isOpening {
            break
        }
    }

    guard let session = appState.activeStudioSession else {
        expect(false, "StudioEditorView publishes activeStudioSession on appear")
        window.close()
        return
    }
    expect(!session.isOpening && session.openError == nil,
           "StudioEditorView finishes opening against stub (error: \(String(describing: session.openError)))")

    // Prepare undoable edit so Undo & Export buttons are both enabled
    session.model.addRemoveRange(startMS: 10_000, endMS: 15_000)
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.15)
    hosting.layoutSubtreeIfNeeded()

    // --- Check Item 1 (Round 4): Real window.sendEvent clicks on '导出…', '撤销', and banners in titled + fullSizeContentView + NSToolbar window ---
    let topBarMidY: CGFloat = window.frame.height - 27.0
    let exportWinPt = NSPoint(x: 1142, y: topBarMidY)
    let undoWinPt = NSPoint(x: 1032, y: topBarMidY)
    let backWinPt = NSPoint(x: 106, y: topBarMidY)

    let hitExport = hosting.hitTest(exportWinPt)
    expect(hitExport != nil && !isInsideScrollView(hitExport),
           "Top bar '导出…' hitTest is NOT swallowed by StudioInspectorView ScrollView (hit: \(String(describing: hitExport.map { type(of: $0) })))")

    sendClick(in: window, atWindowPoint: exportWinPt)
    expect(session.showExportSheet,
           "Real window.sendEvent click on '导出…' in titled+toolbar window opens export sheet")
    session.showExportSheet = false
    pumpRunLoop(0.1)

    let hitUndo = hosting.hitTest(undoWinPt)
    expect(hitUndo != nil && !isInsideScrollView(hitUndo),
           "Top bar '撤销' hitTest is NOT swallowed by StudioInspectorView ScrollView (hit: \(String(describing: hitUndo.map { type(of: $0) })))")

    expect(session.model.canUndo, "Session has undoable edit before clicking top bar Undo")
    sendClick(in: window, atWindowPoint: undoWinPt)
    expect(!session.model.canUndo,
           "Real window.sendEvent click on '撤销' in titled+toolbar window executes undo")

    // Check Item 2b: sourceChangedBanner, closeBlockedBanner, saveConflictBanner buttons in right 268pt column are clickable
    let bannerMidY: CGFloat = topBarMidY - 27.0 - 1.0 - 24.0
    let bannerRightPt = NSPoint(x: 1120, y: bannerMidY)

    // (i) sourceChangedBanner — click '按新文件继续' (winRect ~ 1020..1120, y ~ 747)
    _ = session.handlePossibleSourceChanged(APIError.httpStatus(409, VideoEditErrorCode.sourceChanged, "source changed"))
    let scDeadline = Date().addingTimeInterval(1.0)
    while Date() < scDeadline && session.sourceChangedNotice == nil {
        pumpRunLoop(0.03)
    }
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.1)
    expect(session.sourceChangedNotice != nil, "sourceChangedBanner is displayed")
    let hitSourceBanner = hosting.hitTest(bannerRightPt)
    expect(hitSourceBanner != nil && !isInsideScrollView(hitSourceBanner),
           "sourceChangedBanner button hitTest is NOT swallowed by Inspector ScrollView (hit: \(String(describing: hitSourceBanner.map { type(of: $0) })))")
    // Click '按新文件继续' button inside right 268pt column to prove click reaches banner action
    sendClick(in: window, atWindowPoint: NSPoint(x: 1070, y: 747))
    pumpRunLoop(0.1)
    expect(session.sourceChangedNotice == nil, "Clicking '按新文件继续' on sourceChangedBanner clears notice")

    // (ii) closeBlockedBanner & saveConflictBanner via real 409 conflict on closeCleanly
    stub.failPutWithConflict = true
    session.addCutRange(StudioTimeRange(startMS: 2_000, endMS: 4_000))
    session.closeCleanly(onFinished: {})
    let cbDeadline = Date().addingTimeInterval(1.5)
    while Date() < cbDeadline && session.pendingCloseFailure == nil {
        pumpRunLoop(0.03)
    }
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.1)
    expect(session.pendingCloseFailure != nil, "closeBlockedBanner is displayed on save conflict during close")
    let hitCloseBanner = hosting.hitTest(bannerRightPt)
    expect(hitCloseBanner != nil && !isInsideScrollView(hitCloseBanner),
           "closeBlockedBanner button hitTest is NOT swallowed by Inspector ScrollView (hit: \(String(describing: hitCloseBanner.map { type(of: $0) })))")

    // Dismiss pendingCloseFailure so saveConflictBanner is shown underneath, and verify hitTest there too
    session.cancelPendingClose()
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.1)
    let hitConflictBanner = hosting.hitTest(bannerRightPt)
    expect(hitConflictBanner != nil && !isInsideScrollView(hitConflictBanner),
           "saveConflictBanner button hitTest is NOT swallowed by Inspector ScrollView (hit: \(String(describing: hitConflictBanner.map { type(of: $0) })))")

    stub.failPutWithConflict = false
    // Flush cleanly to clear conflict state
    session.addCutRange(StudioTimeRange(startMS: 2_000, endMS: 4_000))
    Task { _ = await session.flushSavesNow() }
    pumpRunLoop(0.3)

    // --- Check Item 1: Real macOS arrow keys carry [.numericPad, .function]; CapsLock with ⌘Z / ⇧⌘Z ---
    session.currentMS = 5_000
    session.selectedCropHandle = nil
    session.clearCutEdgeSelection()

    let msBeforeRight = session.currentMS
    sendKey(
        in: window,
        type: .keyDown,
        keyCode: 124, // Right arrow
        characters: "\u{F703}",
        charactersIgnoringModifiers: "\u{F703}",
        modifierFlags: [.numericPad, .function]
    )
    sendKey(
        in: window,
        type: .keyUp,
        keyCode: 124,
        characters: "\u{F703}",
        charactersIgnoringModifiers: "\u{F703}",
        modifierFlags: [.numericPad, .function]
    )
    let stepDeadline = Date().addingTimeInterval(1.0)
    while Date() < stepDeadline && session.currentMS == msBeforeRight {
        pumpRunLoop(0.03)
    }
    expect(session.currentMS > msBeforeRight,
           "Right arrow with [.numericPad, .function] steps frame forward (before=\(msBeforeRight), after=\(session.currentMS))")

    let msBeforeLeft = session.currentMS
    sendKey(
        in: window,
        type: .keyDown,
        keyCode: 123, // Left arrow
        characters: "\u{F702}",
        charactersIgnoringModifiers: "\u{F702}",
        modifierFlags: [.numericPad, .function]
    )
    sendKey(
        in: window,
        type: .keyUp,
        keyCode: 123,
        characters: "\u{F702}",
        charactersIgnoringModifiers: "\u{F702}",
        modifierFlags: [.numericPad, .function]
    )
    let leftDeadline = Date().addingTimeInterval(1.0)
    while Date() < leftDeadline && session.currentMS == msBeforeLeft {
        pumpRunLoop(0.03)
    }
    expect(session.currentMS < msBeforeLeft,
           "Left arrow with [.numericPad, .function] steps frame backward (before=\(msBeforeLeft), after=\(session.currentMS))")

    // Caps Lock + ⌘Z / ⇧⌘Z
    let cutsBeforeCapsUndo = session.model.removeRanges
    session.model.addRemoveRange(startMS: 20_000, endMS: 25_000)
    let cutsAfterAdd = session.model.removeRanges
    expect(cutsAfterAdd != cutsBeforeCapsUndo, "New cut added before CapsLock+⌘Z")
    sendKey(
        in: window,
        type: .keyDown,
        keyCode: 6,
        characters: "Z",
        charactersIgnoringModifiers: "Z",
        modifierFlags: [.command, .capsLock]
    )
    expect(session.model.removeRanges == cutsBeforeCapsUndo && session.model.canRedo,
           "⌘Z with .capsLock executes undo")

    sendKey(
        in: window,
        type: .keyDown,
        keyCode: 6,
        characters: "Z",
        charactersIgnoringModifiers: "Z",
        modifierFlags: [.command, .shift, .capsLock]
    )
    expect(session.model.removeRanges == cutsAfterAdd && !session.model.canRedo,
           "⇧⌘Z with .capsLock executes redo")

    // --- Check Item 5: Timeline '+' button position stays fixed before & after zoom ---
    session.zoomToFitAll()
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.15)

    // Locate transportBar Y deterministically from WheelCaptureNSView (filmstrip strip):
    // Above 66pt filmstrip: 5 + 16(ruler) + 5 + 16(overview) + 4(top pad) + 23(half of 46pt transportBar) = +69pt.
    let editorWheelView = findAllViews(in: hosting).first { String(describing: type(of: $0)).contains("WheelCaptureNSView") }
    expect(editorWheelView != nil, "WheelCaptureNSView is mounted inside full StudioEditorView")

    if let editorWheelView {
        let stripWinRect = editorWheelView.convert(editorWheelView.bounds, to: nil)
        let transportMidY = stripWinRect.maxY + 69.0

        // Discover the exact center X of the '+' button by scanning left from '看剪后效果'
        // and stopping after the first contiguous hit run (so we isolate '+' and never bleed into Slider).
        func findZoomInButtonX() -> CGFloat? {
            let savedStart = session.model.viewport.visibleStartMS
            let savedEnd = session.model.viewport.visibleEndMS
            var hits: [CGFloat] = []
            var probeX = stripWinRect.maxX - 95.0
            while probeX >= stripWinRect.maxX - 240.0 {
                session.model.viewport.visibleStartMS = savedStart
                session.model.viewport.visibleEndMS = savedEnd
                pumpRunLoop(0.03)
                let beforeSpan = session.model.viewport.visibleSpanMS
                sendClick(in: window, atWindowPoint: NSPoint(x: probeX, y: transportMidY))
                if session.model.viewport.visibleSpanMS < beforeSpan {
                    hits.append(probeX)
                } else if !hits.isEmpty {
                    break
                }
                probeX -= 6.0
            }
            session.model.viewport.visibleStartMS = savedStart
            session.model.viewport.visibleEndMS = savedEnd
            pumpRunLoop(0.03)
            guard let lo = hits.min(), let hi = hits.max() else { return nil }
            return (lo + hi) / 2.0
        }

        let zoomInXBefore = findZoomInButtonX()
        expect(zoomInXBefore != nil, "Timeline '+' button is clickable before zoom")

        if let xBefore = zoomInXBefore {
            session.zoomToFitAll()
            window.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            pumpRunLoop(0.1)

            let clickPt = NSPoint(x: xBefore, y: transportMidY)
            sendClick(in: window, atWindowPoint: clickPt)
            window.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            pumpRunLoop(0.12)

            let spanAfterFirst = session.model.viewport.visibleSpanMS
            expect(session.model.viewport.isZoomedIn && spanAfterFirst < 60_000,
                   "First click on '+' zooms in (span=\(spanAfterFirst))")

            let zoomInXAfter = findZoomInButtonX()
            expect(zoomInXAfter != nil, "Timeline '+' button is still discoverable after zoom")
            if let xAfter = zoomInXAfter {
                expect(abs(xAfter - xBefore) < 6.0,
                       "Timeline '+' button X stays fixed after zoom (before=\(xBefore), after=\(xAfter))")
            }

            // Second click at the EXACT same coordinate must zoom in further, NOT hit '看全片' and reset to 60_000ms
            sendClick(in: window, atWindowPoint: clickPt)
            pumpRunLoop(0.12)
            let spanAfterSecond = session.model.viewport.visibleSpanMS
            expect(spanAfterSecond < spanAfterFirst,
                   "Second click at same '+' coordinate zooms in further instead of resetting to full movie (first=\(spanAfterFirst), second=\(spanAfterSecond))")
        }
    }

    // --- Check Item 2 (Round 4): Micro-drag commits; drag-out-and-back leaves undo & editVersion unchanged ---
    while session.model.undo() {}
    session.model.addRemoveRange(startMS: 10_000, endMS: 20_000, recordUndo: false)
    expect(!session.model.canUndo, "Undo stack starts empty before drag gesture tests")

    // (a) Click without change -> .unchanged, no undo, no editVersion bump
    let verBeforeClick = session.saveCoordinator.editVersion
    session.beginCropGesture(handle: .left)
    expect(session.endCropGesture() == .unchanged, "No-move crop gesture returns .unchanged")
    session.cancelCropGestureWithoutChange()
    expect(!session.model.canUndo && session.saveCoordinator.editVersion == verBeforeClick,
           "Clicking crop edge without dragging leaves canUndo=false and editVersion unchanged")

    session.beginCutEdgeDrag(cutIndex: 0, isEnd: false)
    expect(session.endCutEdgeDrag() == .unchanged, "No-move cut edge gesture returns .unchanged")
    session.cancelCutEdgeDragWithoutChange()
    expect(!session.model.canUndo && session.saveCoordinator.editVersion == verBeforeClick,
           "Clicking cut edge handle without dragging leaves canUndo=false and editVersion unchanged")

    // (b) Drag crop out and back to exact original rect -> .unchanged, no undo, no editVersion bump
    let origCrop = session.model.cropRect
    session.beginCropGesture(handle: .left)
    session.updateCropResize(from: origCrop, handle: .left, deltaX: 40, deltaY: 0)
    session.updateCropResize(from: origCrop, handle: .left, deltaX: 0, deltaY: 0)
    expect(session.endCropGesture() == .unchanged, "Crop drag-out-and-back returns .unchanged")
    expect(session.model.cropRect == origCrop && !session.model.canUndo && session.saveCoordinator.editVersion == verBeforeClick,
           "Crop drag-out-and-back keeps model, undoStack, and editVersion consistent")

    // (c) Tiny fine crop drag (2px) -> .committedChange, pushes 1 undo entry, increments editVersion
    session.beginCropGesture(handle: .left)
    session.updateCropResize(from: origCrop, handle: .left, deltaX: 2, deltaY: 0)
    expect(session.endCropGesture() == .committedChange, "2px fine crop drag commits")
    expect(session.model.cropRect.x == origCrop.x + 2 && session.model.canUndo && session.saveCoordinator.editVersion == verBeforeClick + 1,
           "2px fine crop drag marks edited and pushes undo")
    session.undo()

    // (d) Cut edge drag out and back to original ms -> .unchanged, no editVersion bump
    let verBeforeCutBack = session.saveCoordinator.editVersion
    let undoCountBeforeCutBack = session.model.undoStack.count
    session.beginCutEdgeDrag(cutIndex: 0, isEnd: false)
    session.updateCutEdgeDrag(toMS: 12_000)
    session.updateCutEdgeDrag(toMS: 10_000)
    expect(session.endCutEdgeDrag() == .unchanged, "Cut edge drag-out-and-back returns .unchanged")
    expect(session.model.undoStack.count == undoCountBeforeCutBack && session.saveCoordinator.editVersion == verBeforeCutBack,
           "Cut edge drag-out-and-back keeps undoStack and editVersion unchanged")

    // --- Check Item 3 (Round 4): Selecting out-of-view cut edge / applying outro suggestion pans timeline while preserving zoom ---
    session.model.viewport.zoomToTime(5_000, spanMS: 10_000) // visible [0, 10_000]
    let zoomSpanBeforeSelect = session.model.viewport.visibleSpanMS
    let outroSuggestion = VideoEditCutSuggestion(
        kind: "outro",
        startMS: 50_000,
        endMS: 58_000,
        source: "episodes",
        matchedWith: 4
    )
    session.applySuggestion(outroSuggestion)
    expect(session.model.viewport.visibleStartMS <= 50_000 && session.model.viewport.visibleEndMS >= 50_000,
           "Applying outro suggestion pans timeline to show 50000ms cut edge (visible: [\(session.model.viewport.visibleStartMS), \(session.model.viewport.visibleEndMS)])")
    expect(session.model.viewport.visibleSpanMS == zoomSpanBeforeSelect,
           "Panning to selected cut edge preserves zoom span (\(zoomSpanBeforeSelect)ms, got \(session.model.viewport.visibleSpanMS)ms)")

    // Select an earlier cut edge (10_000ms) while viewport is now near 50_000ms -> pans back to 10_000ms keeping zoom
    session.selectCutEdge(cutIndex: 0, isEnd: false)
    expect(session.model.viewport.visibleStartMS <= 10_000 && session.model.viewport.visibleEndMS >= 10_000,
           "selectCutEdge pans viewport to out-of-view cut edge 10000ms (visible: [\(session.model.viewport.visibleStartMS), \(session.model.viewport.visibleEndMS)])")
    expect(session.model.viewport.visibleSpanMS == zoomSpanBeforeSelect,
           "selectCutEdge preserves current zoom level")

    // --- Check Item 4: Cut edge micro-nudge immediately marks dirty (saveCoordinator.editVersion increments) ---
    session.selectCutEdge(cutIndex: 0, isEnd: false)
    let versionBeforeNudge = session.saveCoordinator.editVersion
    session.nudgeSelectedCutEdge(direction: 1, isRepeat: false)
    let nudgeDeadline = Date().addingTimeInterval(1.0)
    while Date() < nudgeDeadline && session.saveCoordinator.editVersion == versionBeforeNudge {
        pumpRunLoop(0.03)
    }
    expect(session.saveCoordinator.editVersion > versionBeforeNudge,
           "Cut edge micro-nudge immediately marks session edited (before=\(versionBeforeNudge), after=\(session.saveCoordinator.editVersion))")

    // --- Check Item 6: Starting detectBlackBars collapses selectedCutEdge ---
    expect(session.selectedCutEdge != nil, "Cut edge is selected before detectBlackBars")
    session.detectBlackBars { _, _ in }
    expect(session.selectedCutEdge == nil, "detectBlackBars collapses cut-edge comparison panel immediately")

    // --- Check Item 10: Closing untouched empty draft while detectBlackBars is running deletes the draft ---
    let emptySession = StudioEditorSession()
    emptySession.open(
        request: StudioEditorRequest(videoID: 2, projectID: nil, title: "Empty Draft Movie"),
        api: appState.api,
        profile: profile
    )
    let open2Deadline = Date().addingTimeInterval(2.0)
    while Date() < open2Deadline && emptySession.isOpening {
        pumpRunLoop(0.03)
    }
    expect(!emptySession.isOpening && emptySession.isUntouchedEmptyDraft,
           "Newly created video 2 opens as untouched empty draft")

    emptySession.detectBlackBars { _, _ in }
    let detectStartDeadline = Date().addingTimeInterval(1.0)
    while Date() < detectStartDeadline && emptySession.project?.status != VideoEditProjectStatus.analyzing {
        pumpRunLoop(0.03)
    }
    expect(emptySession.isDetectingCrop && emptySession.project?.status == VideoEditProjectStatus.analyzing,
           "detectBlackBars is actively analyzing on server before closing")

    var emptyDidClose = false
    emptySession.closeCleanly {
        emptyDidClose = true
    }
    let close2Deadline = Date().addingTimeInterval(3.0)
    while Date() < close2Deadline && !emptyDidClose {
        pumpRunLoop(0.03)
    }
    expect(emptyDidClose, "closeCleanly finishes cleanly while detectBlackBars was running")
    expect(stub.deletedProjectIDs.contains(2),
           "Closing untouched empty draft during detectBlackBars deletes project 2 (deleted: \(stub.deletedProjectIDs))")

    // --- Check Item 1 (Round 4): Real window.sendEvent click on '返回' in titled+toolbar window closes editor ---
    // Flush any pending edits cleanly so '返回' closes immediately via onClose
    let flushDone = Date().addingTimeInterval(1.5)
    Task { _ = await session.flushSavesNow() }
    while Date() < flushDone && session.hasPendingUnsavedWork {
        pumpRunLoop(0.03)
    }
    let closedBefore = closedCount
    sendClick(in: window, atWindowPoint: backWinPt)
    let backDeadline = Date().addingTimeInterval(1.5)
    while Date() < backDeadline && closedCount == closedBefore {
        pumpRunLoop(0.03)
    }
    expect(closedCount == closedBefore + 1,
           "Real window.sendEvent click on '返回' in titled+toolbar window triggers onClose (closedCount=\(closedCount))")

    session.shutdownImmediately()
    window.close()
}

// MARK: - Suite 3: Window-Close Save Drain, Conflict Duplicate, No Double Save & Reopen Ordering (Round 5)

@MainActor
private func mountEditorWindow(
    appState: AppState,
    videoID: Int,
    projectID: Int? = nil,
    onClose: @escaping () -> Void = {}
) -> (NSWindow, StudioEditorSession?) {
    let view = StudioEditorView(
        request: StudioEditorRequest(videoID: videoID, projectID: projectID, title: "Close Save Movie"),
        onClose: onClose
    )
    .environment(appState)
    .frame(width: 1060, height: 700)

    let hosting = FirstMouseHostingView(rootView: view)
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: 1060, height: 700),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.contentView = hosting
    hosting.frame = window.contentView!.bounds
    window.orderBack(nil)
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let deadline = Date().addingTimeInterval(3.0)
    while Date() < deadline {
        pumpRunLoop(0.03)
        if let s = appState.activeStudioSession, !s.isOpening {
            return (window, s)
        }
    }
    return (window, appState.activeStudioSession)
}

@MainActor
private func runWindowCloseSaveChecks() {
    let stub = LoopbackStudioStubServer()
    expect(stub.start(), "Suite 3 loopback stub server starts")
    defer { stub.stop() }

    let profile = ServerProfile(
        id: "studio-close-test",
        name: "Stub",
        host: "127.0.0.1",
        port: Int(stub.port),
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )

    // --- Scenario A: Edit crop to y=6, immediately close window (remove view before 350ms debounce) -> server receives y=6 ---
    stub.resetProject3()
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        expect(session != nil && session?.model.cropRect.y == 0, "Scenario A opens project 3 with y=0")
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 6)
            _ = session.endCropGesture()
            expect(session.model.cropRect.y == 6, "Scenario A local crop updated to y=6")
        }
        // Immediately close window / destroy view while 350ms debounce is pending
        win.contentView = nil
        win.close()

        let waitDeadline = Date().addingTimeInterval(2.0)
        while Date() < waitDeadline && stub.project3Rect.y != 6 {
            pumpRunLoop(0.03)
        }
        expect(stub.project3Rect.y == 6,
               "Scenario A: closing window immediately after edit flushes y=6 to server (server y=\(stub.project3Rect.y))")
    }

    // --- Scenario B: Conflict on window close -> saves local edits into duplicated new draft (project 103) ---
    stub.resetProject3()
    stub.project3FailConflict = true
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        expect(session != nil, "Scenario B opens project 3")
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 14)
            _ = session.endCropGesture()
        }
        win.contentView = nil
        win.close()

        let waitDeadline = Date().addingTimeInterval(2.0)
        while Date() < waitDeadline && !(stub.project103Created && stub.project103Rect.y == 14) {
            pumpRunLoop(0.03)
        }
        expect(stub.project103Created && stub.project103Rect.y == 14,
               "Scenario B: conflict on window close duplicates draft and saves y=14 (created=\(stub.project103Created), dupY=\(stub.project103Rect.y))")
        expect(stub.project3Rect.y == 0,
               "Scenario B: original conflicted project 3 was NOT overwritten (y=\(stub.project3Rect.y))")
    }

    // --- Scenario C: Normal '返回' and '导出' do NOT trigger duplicate save on disappear ---
    stub.resetProject3()
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        var winRef: NSWindow?
        var backDone = false
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3) {
            backDone = true
            winRef?.contentView = nil
            winRef?.close()
        }
        winRef = win
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 8)
            _ = session.endCropGesture()
            session.closeCleanly {
                backDone = true
                win.contentView = nil
                win.close()
            }
        }
        let backDeadline = Date().addingTimeInterval(2.0)
        while Date() < backDeadline && !backDone {
            pumpRunLoop(0.03)
        }
        let putsAfterBack = stub.project3PutCount
        pumpRunLoop(0.55)
        expect(backDone && stub.project3Rect.y == 8, "Scenario C1: '返回' saved y=8")
        expect(stub.project3PutCount == putsAfterBack && putsAfterBack == 1,
               "Scenario C1: '返回' + onDisappear sends exactly 1 PUT without duplicate save (puts=\(stub.project3PutCount))")
    }

    stub.resetProject3()
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 10)
            _ = session.endCropGesture()
            // Simulate export enqueued (already submitted to queue, session shuts down before view disappears)
            let putsBeforeEnqueue = stub.project3PutCount
            session.showExportSheet = false
            session.shutdownImmediately()
            win.contentView = nil
            win.close()
            pumpRunLoop(0.55)
            expect(stub.project3PutCount == putsBeforeEnqueue,
                   "Scenario C2: export onEnqueued + onDisappear sends zero extra PUTs (before=\(putsBeforeEnqueue), after=\(stub.project3PutCount))")
        }
    }

    // --- Scenario D: Close window with slow PUT (220ms), immediately reopen same draft -> waits for drain and gets y=24 ---
    stub.resetProject3()
    stub.project3PutDelayMS = 220
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let (win1, session1) = mountEditorWindow(appState: appState, videoID: 3)
        if let session1 {
            let base = session1.model.cropRect
            session1.beginCropGesture(handle: .top)
            session1.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 24)
            _ = session1.endCropGesture()
        }
        // Close window 1 immediately, then immediately mount window 2 for the same video 3 (0ms gap!)
        win1.contentView = nil
        win1.close()

        let (win2, session2) = mountEditorWindow(appState: appState, videoID: 3)
        expect(session2 != nil, "Scenario D: reopened session2 finishes opening")
        expect(session2?.model.cropRect.y == 24,
               "Scenario D: reopening immediately after window close waits for pending save and loads y=24 (got y=\(String(describing: session2?.model.cropRect.y)))")
        expect(session2?.serverRevision == stub.project3Revision && stub.project3Revision == 2,
               "Scenario D: reopened session2 has latest server revision \(stub.project3Revision) (got \(String(describing: session2?.serverRevision)))")

        session2?.shutdownImmediately()
        win2.contentView = nil
        win2.close()
    }

    // --- Scenario E1: Non-conflict failure on window close -> injectable alert -> Retry succeeds & persists ---
    let originalPresenter = StudioWindowCloseAlertPresenter.presentFailure
    defer { StudioWindowCloseAlertPresenter.presentFailure = originalPresenter }

    stub.resetProject3()
    stub.project3FailServerError = true
    do {
        var promptReasons: [String] = []
        StudioWindowCloseAlertPresenter.presentFailure = { reason in
            promptReasons.append(reason)
            // First retry fixes the transient error so the second attempt persists
            stub.project3FailServerError = false
            return .retry
        }

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        appState.setMainWindowVisible(true)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 18)
            _ = session.endCropGesture()
        }
        win.contentView = nil
        win.close()
        appState.setMainWindowVisible(false)

        let waitDeadline = Date().addingTimeInterval(2.0)
        while Date() < waitDeadline && (StudioPendingSaveRegistry.shared.hasPendingDrains || stub.project3Rect.y != 18) {
            pumpRunLoop(0.03)
        }
        expect(promptReasons.count == 1 && !promptReasons[0].isEmpty,
               "Scenario E1: non-conflict failure prompts once with reason (calls=\(promptReasons.count), reason=\(promptReasons.first ?? ""))")
        expect(stub.project3Rect.y == 18 && !StudioPendingSaveRegistry.shared.hasPendingDrains,
               "Scenario E1: choosing Retry saves y=18 to server and clears registry (server y=\(stub.project3Rect.y))")
    }

    // --- Scenario E2: Non-conflict failure on window close -> Discard exits cleanly without overwriting ---
    stub.resetProject3()
    stub.project3FailServerError = true
    do {
        var promptCount = 0
        StudioWindowCloseAlertPresenter.presentFailure = { _ in
            promptCount += 1
            return .discard
        }

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 20)
            _ = session.endCropGesture()
        }
        win.contentView = nil
        win.close()

        let waitDeadline = Date().addingTimeInterval(2.0)
        while Date() < waitDeadline && (StudioPendingSaveRegistry.shared.hasPendingDrains || promptCount == 0) {
            pumpRunLoop(0.03)
        }
        expect(promptCount == 1, "Scenario E2: non-conflict failure prompts once before discard (count=\(promptCount))")
        expect(stub.project3Rect.y == 0 && !StudioPendingSaveRegistry.shared.hasPendingDrains,
               "Scenario E2: Discard leaves server at y=0 and clears pending drain registry")
    }

    // --- Scenario E3: Conflict duplicate PUT fails once -> Retry succeeds without re-duplicating -> toast deferred until window reappears ---
    stub.resetProject3()
    stub.project3FailConflict = true
    stub.project103FailPutOnce = true
    do {
        var promptCount = 0
        StudioWindowCloseAlertPresenter.presentFailure = { _ in
            promptCount += 1
            return .retry
        }

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        appState.setMainWindowVisible(true)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 22)
            _ = session.endCropGesture()
        }
        win.contentView = nil
        win.close()
        appState.setMainWindowVisible(false)

        let waitDeadline = Date().addingTimeInterval(2.0)
        while Date() < waitDeadline && (StudioPendingSaveRegistry.shared.hasPendingDrains || stub.project103Rect.y != 22) {
            pumpRunLoop(0.03)
        }
        expect(promptCount == 1, "Scenario E3: duplicate PUT failure prompts once (count=\(promptCount))")
        expect(stub.project103DuplicateCalls == 1 && stub.project103Rect.y == 22,
               "Scenario E3: retry saves y=22 to existing duplicate 103 without creating another copy (dupCalls=\(stub.project103DuplicateCalls), y=\(stub.project103Rect.y))")
        expect(appState.lastToast == nil && appState.deferredToastText != nil,
               "Scenario E3: conflict-duplicate success toast is deferred while main window is hidden (lastToast=\(String(describing: appState.lastToast)), deferred=\(String(describing: appState.deferredToastText)))")

        // Main window reappears -> deferred toast is shown now (and its timer starts now)
        appState.setMainWindowVisible(true)
        expect(appState.lastToast == "草稿已在别处更新，已将刚才的修改另存为新草稿" && appState.deferredToastText == nil,
               "Scenario E3: deferred conflict-duplicate toast displays when main window becomes visible (lastToast=\(String(describing: appState.lastToast)))")
    }

    // --- Scenario F: Quit waiting for in-flight window-close background drain ---
    stub.resetProject3()
    stub.project3PutDelayMS = 220
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let (win, session) = mountEditorWindow(appState: appState, videoID: 3)
        if let session {
            let base = session.model.cropRect
            session.beginCropGesture(handle: .top)
            session.updateCropResize(from: base, handle: .top, deltaX: 0, deltaY: 32)
            _ = session.endCropGesture()
        }
        win.contentView = nil
        win.close()

        expect(StudioPendingSaveRegistry.shared.hasPendingDrains,
               "Scenario F: pending save registry reports active drain while slow PUT is in flight")
        var drainCompleted = false
        Task { @MainActor in
            await StudioPendingSaveRegistry.shared.waitForAllPendingDrains()
            drainCompleted = true
        }
        let quitDeadline = Date().addingTimeInterval(2.0)
        while Date() < quitDeadline && !drainCompleted {
            pumpRunLoop(0.03)
        }
        expect(drainCompleted && !StudioPendingSaveRegistry.shared.hasPendingDrains,
               "Scenario F: waitForAllPendingDrains waits until drain finishes and clears registry")
        expect(stub.project3Rect.y == 32,
               "Scenario F: server received y=32 before quit proceeds (server y=\(stub.project3Rect.y))")
    }
}

// MARK: - Suite 4: Same View Identity / Preserved @State Close & Immediate Reopen (Round 6 Issue 1)

@MainActor
private func makeReopenWindow(width: CGFloat = 1060, height: CGFloat = 700) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    return window
}

@MainActor
private func runSameViewReopenChecks() {
    let stub = LoopbackStudioStubServer()
    expect(stub.start(), "Suite 4 loopback stub server starts")
    defer { stub.stop() }

    let profile = ServerProfile(
        id: "studio-reopen-test",
        name: "Stub",
        host: "127.0.0.1",
        port: Int(stub.port),
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )

    // --- Test 4A: Slow save (220ms) with SAME NSHostingView (same view identity & preserved @State) ---
    stub.resetProject3()
    stub.project3PutDelayMS = 220
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(videoID: 3, projectID: nil, title: "Close Save Movie")
        let hosting = FirstMouseHostingView(
            rootView: StudioEditorView(request: req, onClose: {})
                .environment(appState)
                .frame(width: 1060, height: 700)
        )

        let win1 = makeReopenWindow()
        win1.contentView = hosting
        hosting.frame = win1.contentView!.bounds
        win1.orderBack(nil)
        win1.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let open1Deadline = Date().addingTimeInterval(3.0)
        while Date() < open1Deadline {
            pumpRunLoop(0.03)
            if let s = appState.activeStudioSession, !s.isOpening { break }
        }
        guard let session1 = appState.activeStudioSession, !session1.isOpening else {
            expect(false, "Test 4A: initial open succeeds")
            win1.contentView = nil
            win1.close()
            return
        }

        // Edit left edge to x=66 (exact repro from bug report)
        let base = session1.model.cropRect
        session1.beginCropGesture(handle: .left)
        session1.updateCropResize(from: base, handle: .left, deltaX: 66, deltaY: 0)
        _ = session1.endCropGesture()
        expect(session1.model.cropRect.x == 66, "Test 4A: local crop updated to x=66")

        // Detach SAME hosting view from win1 (simulating single-Window close where SwiftUI keeps @State)
        win1.contentView = nil
        win1.close()
        pumpRunLoop(0.04)
        expect(appState.activeStudioSession == nil,
               "Test 4A: onDisappear fired when hosting detached from win1")

        // Immediately re-attach the EXACT SAME hosting view into win2 while 220ms PUT is in flight
        let win2 = makeReopenWindow()
        win2.contentView = hosting
        hosting.frame = win2.contentView!.bounds
        win2.orderBack(nil)
        win2.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.04)
        expect(appState.activeStudioSession != nil,
               "Test 4A: onAppear fired when SAME hosting re-attached to win2")

        let open2Deadline = Date().addingTimeInterval(2.5)
        while Date() < open2Deadline {
            pumpRunLoop(0.04)
            if let s2 = appState.activeStudioSession, !s2.isOpening { break }
        }

        let reopened = appState.activeStudioSession
        expect(reopened != nil && reopened !== session1,
               "Test 4A: reopened view uses a fresh StudioEditorSession distinct from retiring session1")
        expect(stub.project3Rect.x == 66,
               "Test 4A (slow 220ms PUT, same view): server persisted x=66 (server x=\(stub.project3Rect.x))")
        expect(reopened != nil && reopened?.isOpening == false && reopened?.openError == nil,
               "Test 4A (slow 220ms PUT, same view): reopened editor is NOT stuck in loading (isOpening=\(String(describing: reopened?.isOpening)), rev=\(String(describing: reopened?.serverRevision)))")
        expect(reopened?.model.cropRect.x == 66,
               "Test 4A (slow 220ms PUT, same view): reopened session loaded x=66 (got x=\(String(describing: reopened?.model.cropRect.x)))")
        expect(reopened?.serverRevision == stub.project3Revision && stub.project3Revision >= 2,
               "Test 4A (slow 220ms PUT, same view): reopened session has latest rev \(stub.project3Revision) (got \(String(describing: reopened?.serverRevision)))")

        reopened?.shutdownImmediately()
        win2.contentView = nil
        win2.close()
    }

    // --- Test 4B: Fast save (0ms delay) with SAME NSHostingView ---
    stub.resetProject3()
    stub.project3PutDelayMS = 0
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(videoID: 3, projectID: nil, title: "Close Save Movie")
        let hosting = FirstMouseHostingView(
            rootView: StudioEditorView(request: req, onClose: {})
                .environment(appState)
                .frame(width: 1060, height: 700)
        )

        let win1 = makeReopenWindow()
        win1.contentView = hosting
        hosting.frame = win1.contentView!.bounds
        win1.orderBack(nil)
        let d1 = Date().addingTimeInterval(3.0)
        while Date() < d1 {
            pumpRunLoop(0.03)
            if let s = appState.activeStudioSession, !s.isOpening { break }
        }
        if let s1 = appState.activeStudioSession {
            let base = s1.model.cropRect
            s1.beginCropGesture(handle: .left)
            s1.updateCropResize(from: base, handle: .left, deltaX: 34, deltaY: 0)
            _ = s1.endCropGesture()
        }
        win1.contentView = nil
        win1.close()
        pumpRunLoop(0.03)

        let win2 = makeReopenWindow()
        win2.contentView = hosting
        hosting.frame = win2.contentView!.bounds
        win2.orderBack(nil)
        let d2 = Date().addingTimeInterval(2.5)
        while Date() < d2 {
            pumpRunLoop(0.03)
            if let s = appState.activeStudioSession, !s.isOpening { break }
        }
        let reopened = appState.activeStudioSession
        expect(stub.project3Rect.x == 34 && reopened?.isOpening == false && reopened?.model.cropRect.x == 34,
               "Test 4B (fast PUT, same view): server x=\(stub.project3Rect.x), isOpening=\(String(describing: reopened?.isOpening)), loaded x=\(String(describing: reopened?.model.cropRect.x))")

        // --- Test 4C: Consecutive second close & reopen on the SAME hosting view ---
        if let s2 = reopened {
            let base2 = s2.model.cropRect
            s2.beginCropGesture(handle: .top)
            s2.updateCropResize(from: base2, handle: .top, deltaX: 0, deltaY: 28)
            _ = s2.endCropGesture()
        }
        stub.project3PutDelayMS = 220
        win2.contentView = nil
        win2.close()
        pumpRunLoop(0.03)

        // Rapid close #2a -> reopen #2a (while PUT in flight) -> immediately close #2b -> reopen #2b
        let win3 = makeReopenWindow()
        win3.contentView = hosting
        hosting.frame = win3.contentView!.bounds
        win3.orderBack(nil)
        pumpRunLoop(0.04)
        win3.contentView = nil
        win3.close()
        pumpRunLoop(0.03)

        let win4 = makeReopenWindow()
        win4.contentView = hosting
        hosting.frame = win4.contentView!.bounds
        win4.orderBack(nil)
        let d4 = Date().addingTimeInterval(3.0)
        while Date() < d4 {
            pumpRunLoop(0.04)
            if let s = appState.activeStudioSession, !s.isOpening { break }
        }
        let finalSession = appState.activeStudioSession
        expect(stub.project3Rect.x == 34 && stub.project3Rect.y == 28,
               "Test 4C (consecutive close-reopen twice): server persisted x=34,y=28 (got x=\(stub.project3Rect.x),y=\(stub.project3Rect.y))")
        expect(finalSession?.isOpening == false && finalSession?.model.cropRect.x == 34 && finalSession?.model.cropRect.y == 28,
               "Test 4C (consecutive close-reopen twice): final session not stuck & loaded x=34,y=28 (isOpening=\(String(describing: finalSession?.isOpening)), rect=\(String(describing: finalSession?.model.cropRect)))")

        finalSession?.shutdownImmediately()
        win4.contentView = nil
        win4.close()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    runTimelineHitTestChecks()
    runFullEditorWindowChecks()
    runWindowCloseSaveChecks()
    runSameViewReopenChecks()

    if failures > 0 {
        fputs("StudioHitTestCheck: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioHitTestCheck: all \(checks) offscreen NSWindow hitTest, click & key assertions passed.")
}
