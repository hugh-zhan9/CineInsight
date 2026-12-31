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
    static var recordedLoads: [(target: String, start: Double, startPaused: Bool)] = []
    static var pauseCount: Int = 0
    static var shutdownCount: Int = 0

    weak var view: MPVNativePlayerView?
    var onLoadError: ((String) -> Void)?

    func load(target: String, start: Double, startPaused: Bool = false) {
        Self.recordedLoads.append((target, start, startPaused))
    }

    func play() {}
    func pause() { Self.pauseCount += 1 }
    func seekAbsoluteExact(_ seconds: Double) {}
    func snapshot() -> MPVPlaybackSnapshot? { nil }
    func shutdown() { Self.shutdownCount += 1 }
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
        let maxWidth = proposal.width ?? 240
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += sz.width + spacing
            rowHeight = max(rowHeight, sz.height)
        }
        return CGSize(width: maxWidth, height: max(26, y + rowHeight))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowHeight = max(rowHeight, sz.height)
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

    func refreshVideoEditStatusCount() async {}
}

// MARK: - Ephemeral Loopback Stub Server for Merge Editor Tests

final class MergeStudioStubServer: @unchecked Sendable {
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private var isStopped = false
    private let lock = NSLock()

    struct StoredMergeProject {
        var id: Int
        var revision: UInt64
        var mode: String
        var title: String
        var recipe: EditRecipe
    }

    var project = StoredMergeProject(
        id: 70,
        revision: 1,
        mode: VideoEditMode.precise,
        title: "旅行合集",
        recipe: EditRecipe(
            v: 1,
            merge: EditMergeRecipe(
                sources: [
                    EditMergeSource(videoID: 1, chapterTitle: "出发"),
                    EditMergeSource(videoID: 2, chapterTitle: "海边"),
                    EditMergeSource(videoID: 3, chapterTitle: "日落"),
                ],
                specSourceVideoID: 1,
                outputBaseName: "夏日旅行",
                writeChapters: true,
                inheritTags: true,
                inheritCollections: true
            )
        )
    )

    var sourceCatalog: [Int: (name: String, title: String, durMS: Int64, w: Int, h: Int, fps: String, hdr: Bool, errCode: String, errMsg: String)] = [
        1: ("旅行 01.mov", "旅行 01", 84_000, 1920, 1080, "30/1", false, "", ""),
        2: ("旅行 02.mov", "旅行 02", 132_000, 1920, 1080, "30/1", false, "", ""),
        3: ("旅行 03.mov", "旅行 03", 61_000, 1080, 1920, "30/1", false, "", ""),
        4: ("旅行 04.mov", "旅行 04", 95_000, 1920, 1080, "30/1", false, "", ""),
    ]

    var putRecipes: [EditRecipe] = []
    var putModes: [String] = []
    var sortCalls: [(sortBy: String, videoIDs: [Int])] = []
    var sourcesCallCount: Int = 0
    var sourcesDelayMS: Int = 0
    var framePositionCalls: [(videoID: Int, atMS: Int64)] = []
    var preflightCallCount: Int = 0
    var fastAvailable: Bool = false
    var fastReasons: [String] = ["来源视频编码参数不一致", "需要缩放画面"]
    var queueCallCount: Int = 0
    var lastQueuedRevision: UInt64 = 0
    var lastAcknowledgedWarnings: [String] = []
    var includePreflightWarning: Bool = false

    func resetStandardProject() {
        lock.lock()
        project = StoredMergeProject(
            id: 70,
            revision: 1,
            mode: VideoEditMode.precise,
            title: "旅行合集",
            recipe: EditRecipe(
                v: 1,
                merge: EditMergeRecipe(
                    sources: [
                        EditMergeSource(videoID: 1, chapterTitle: "出发"),
                        EditMergeSource(videoID: 2, chapterTitle: "海边"),
                        EditMergeSource(videoID: 3, chapterTitle: "日落"),
                    ],
                    specSourceVideoID: 1,
                    outputBaseName: "夏日旅行",
                    writeChapters: true,
                    inheritTags: true,
                    inheritCollections: true
                )
            )
        )
        sourceCatalog[1] = ("旅行 01.mov", "旅行 01", 84_000, 1920, 1080, "30/1", false, "", "")
        sourceCatalog[2] = ("旅行 02.mov", "旅行 02", 132_000, 1920, 1080, "30/1", false, "", "")
        sourceCatalog[3] = ("旅行 03.mov", "旅行 03", 61_000, 1080, 1920, "30/1", false, "", "")
        sourceCatalog[4] = ("旅行 04.mov", "旅行 04", 95_000, 1920, 1080, "30/1", false, "", "")
        putRecipes = []
        putModes = []
        sortCalls = []
        sourcesCallCount = 0
        sourcesDelayMS = 0
        framePositionCalls = []
        preflightCallCount = 0
        fastAvailable = false
        fastReasons = ["来源视频编码参数不一致", "需要缩放画面"]
        queueCallCount = 0
        lastQueuedRevision = 0
        lastAcknowledgedWarnings = []
        includePreflightWarning = false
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
        guard bindRes == 0, listen(fd, 32) == 0 else {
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

    private func encodeProjectJSON(_ p: StoredMergeProject) -> String {
        let recipeData = (try? JSONEncoder().encode(p.recipe)) ?? Data("{}".utf8)
        let recipeStr = String(decoding: recipeData, as: UTF8.self)
        let escapedTitle = p.title.replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {"id":\(p.id),"kind":"merge","title":"\(escapedTitle)","mode":"\(p.mode)","status":"draft","revision":\(p.revision),"recipe":\(recipeStr)}
        """
    }

    private func route(method: String, path: String, body: String) -> (String, String, Data) {
        if method == "POST" && path == "/api/ios/v1/video-edit/open-project" {
            lock.lock()
            let json = "{\"project\":\(encodeProjectJSON(project)),\"created\":false}"
            lock.unlock()
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/70" {
            lock.lock()
            let json = encodeProjectJSON(project)
            lock.unlock()
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/70/recipe" {
            struct PutBody: Decodable {
                let expected_revision: UInt64
                let recipe: EditRecipe
                let mode: String
                let title: String
            }
            if let data = body.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(PutBody.self, from: data) {
                lock.lock()
                project.recipe = parsed.recipe
                if !parsed.mode.isEmpty { project.mode = parsed.mode }
                if !parsed.title.isEmpty { project.title = parsed.title }
                project.revision += 1
                putRecipes.append(parsed.recipe)
                putModes.append(parsed.mode)
                let json = encodeProjectJSON(project)
                lock.unlock()
                return ("200 OK", "application/json", Data(json.utf8))
            }
            return ("400 Bad Request", "application/json", Data("{\"code\":\"recipe_invalid\",\"message\":\"bad body\"}".utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/70/sources" {
            lock.lock()
            sourcesCallCount += 1
            let delay = sourcesDelayMS
            let ids = project.recipe.merge?.sources.map(\.videoID) ?? []
            let cat = sourceCatalog
            lock.unlock()

            if delay > 0 {
                Thread.sleep(forTimeInterval: Double(delay) / 1000.0)
            }

            let items: [String] = ids.map { vid in
                if let entry = cat[vid] {
                    return """
                    {"video_id":\(vid),"name":"\(entry.name)","title":"\(entry.title)","duration_ms":\(entry.durMS),"display_width":\(entry.w),"display_height":\(entry.h),"frame_rate":"\(entry.fps)","hdr":\(entry.hdr ? "true" : "false"),"size_bytes":25000000,"source_version":"sv\(vid)","error_code":"\(entry.errCode)","error_message":"\(entry.errMsg)"}
                    """
                }
                return """
                {"video_id":\(vid),"name":"片段 \(vid).mp4","title":"片段 \(vid)","duration_ms":50000,"display_width":1920,"display_height":1080,"frame_rate":"30/1","hdr":false,"size_bytes":20000000,"source_version":"sv\(vid)","error_code":"","error_message":""}
                """
            }
            let json = "{\"sources\":[\(items.joined(separator: ","))]}"
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/merge/sort" {
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let vids = obj["video_ids"] as? [Int],
               let sortBy = obj["sort_by"] as? String {
                lock.lock()
                sortCalls.append((sortBy, vids))
                let cat = sourceCatalog
                lock.unlock()

                let sortedIDs: [Int]
                switch sortBy {
                case VideoEditMergeSortBy.duration:
                    sortedIDs = vids.sorted { (cat[$0]?.durMS ?? 0) < (cat[$1]?.durMS ?? 0) }
                case VideoEditMergeSortBy.recordedAt:
                    sortedIDs = vids.reversed()
                default:
                    sortedIDs = vids.sorted { (cat[$0]?.name ?? "") < (cat[$1]?.name ?? "") }
                }
                // Deliberately return server default chapter_titles to verify client preserves user edits!
                let sourcesJSON = sortedIDs.map { vid in
                    let defaultTitle = cat[vid]?.title ?? "视频 \(vid)"
                    return "{\"video_id\":\(vid),\"chapter_title\":\"\(defaultTitle)\"}"
                }.joined(separator: ",")
                return ("200 OK", "application/json", Data("{\"sources\":[\(sourcesJSON)]}".utf8))
            }
            return ("400 Bad Request", "application/json", Data("{\"code\":\"recipe_invalid\",\"message\":\"bad sort\"}".utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/70/frame-position" {
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let vid = obj["video_id"] as? Int,
               let atMS = (obj["at_ms"] as? NSNumber)?.int64Value {
                lock.lock()
                framePositionCalls.append((vid, atMS))
                lock.unlock()
                // Snap to a deterministic realistic frame timestamp (e.g. +17ms offset unless 0)
                let snapped: Int64 = atMS == 0 ? 0 : atMS + 17
                let json = "{\"at_ms\":\(snapped),\"window_start_ms\":\(max(0, snapped - 9000)),\"window_end_ms\":\(snapped + 9000),\"frame_times_ms\":[\(snapped)]}"
                return ("200 OK", "application/json", Data(json.utf8))
            }
            return ("400 Bad Request", "application/json", Data("{\"code\":\"frame_invalid\",\"message\":\"bad\"}".utf8))
        }

        if method == "GET" && path.hasPrefix("/api/ios/v1/videos/") && path.hasSuffix("/local") {
            // Return local=false so resolvePlayableMediaTarget uses loopback stream URL cleanly
            return ("200 OK", "application/json", Data("{\"exists\":false,\"path\":\"\"}".utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/70/preflight" {
            lock.lock()
            preflightCallCount += 1
            let rev = project.revision
            let mode = project.mode
            let merge = project.recipe.merge ?? EditMergeRecipe()
            let cat = sourceCatalog
            let fastOK = fastAvailable
            let reasons = fastReasons
            let withWarn = includePreflightWarning
            lock.unlock()

            let totalDur = merge.sources.reduce(Int64(0)) { $0 + (cat[$1.videoID]?.durMS ?? 0) }
            let reasonsJSON = reasons.map { "\"\($0)\"" }.joined(separator: ",")
            let warnsJSON = withWarn
                ? "[{\"code\":\"scale\",\"key\":\"scale:3:1920x1080\",\"message\":\"《旅行 03.mov》将按比例缩放到 1920×1080 并居中加黑边\",\"video_id\":3,\"seq\":1}]"
                : "[]"
            let plannedName = merge.outputBaseName.isEmpty ? "旅行合集.mp4" : "\(merge.outputBaseName).mp4"
            let json = """
            {
              "project_id": 70,
              "revision": \(rev),
              "kind": "merge",
              "mode": "\(mode)",
              "sources": [],
              "spec_options": [],
              "outputs": [
                {
                  "publish_mode": "save_copy",
                  "seq": 1,
                  "video_ids": [\(merge.sources.map { String($0.videoID) }.joined(separator: ","))],
                  "planned_name": "\(plannedName)",
                  "width": 1920,
                  "height": 1080,
                  "frame_rate": "30/1",
                  "duration_ms": \(totalDur),
                  "estimated_bytes": 120000000,
                  "free_bytes": 90000000000
                }
              ],
              "conflicts": [],
              "fast": {"available": \(fastOK ? "true" : "false"), "reasons": [\(reasonsJSON)], "cut_points": []},
              "warnings": \(warnsJSON),
              "errors": [],
              "ready": true
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "POST" && path == "/api/ios/v1/video-edit/projects/70/queue" {
            var rev: UInt64 = 0
            var acks: [String] = []
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                rev = (obj["expected_revision"] as? NSNumber)?.uint64Value ?? 0
                acks = (obj["acknowledged_warnings"] as? [String]) ?? []
            }
            lock.lock()
            queueCallCount += 1
            lastQueuedRevision = rev
            lastAcknowledgedWarnings = acks
            lock.unlock()
            return ("200 OK", "application/json", Data("{\"queued\":true,\"unacknowledged\":[]}".utf8))
        }

        if method == "POST" && path == "/api/ios/v1/videos/query" {
            let json = """
            {"videos":[{"id":1,"title":"旅行 01","name":"旅行 01.mov","duration":84,"width":1920,"height":1080,"size":25000000},{"id":4,"title":"旅行 04","name":"旅行 04.mov","duration":95,"width":1920,"height":1080,"size":25000000}],"total":2,"has_more":false}
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        return ("404 Not Found", "application/json", Data("{\"code\":\"not_found\",\"message\":\"stub\"}".utf8))
    }
}

// MARK: - Assertion & Strict Offscreen NSWindow Helpers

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
private func makeStrictStudioWindow(width: CGFloat = 1060, height: CGFloat = 700) -> NSWindow {
    let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = false
    let tb = NSToolbar(identifier: "MergeCheckToolbar")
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

@MainActor
private func sendDrag(in window: NSWindow, from startPt: NSPoint, to endPt: NSPoint, steps: Int = 10) {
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

    for s in 1...max(1, steps) {
        let frac = CGFloat(s) / CGFloat(max(1, steps))
        let cur = NSPoint(
            x: startPt.x + (endPt.x - startPt.x) * frac,
            y: startPt.y + (endPt.y - startPt.y) * frac
        )
        if let drag = NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: cur,
            modifierFlags: [],
            timestamp: now + 0.015 * Double(s),
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 10 + s,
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
        timestamp: now + 0.015 * Double(steps + 1),
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 10 + steps + 1,
        clickCount: 1,
        pressure: 0.0
    ) {
        window.sendEvent(up)
        pumpRunLoop(0.08)
    }
}

@MainActor
private func sendKeyDown(
    in window: NSWindow,
    keyCode: UInt16,
    characters: String,
    modifiers: NSEvent.ModifierFlags = []
) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let ev = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
    ) else { return }
    // Deliver through NSApp.sendEvent so NSEvent.addLocalMonitorForEvents receives it just like real input.
    NSApp.sendEvent(ev)
    pumpRunLoop(0.06)
}

@MainActor
private func findButtonFrames(in root: NSView) -> [NSRect] {
    var rects: [NSRect] = []
    func walk(_ view: NSView) {
        let name = String(describing: type(of: view))
        if name.contains("FocusRingView") {
            let winRect = view.convert(view.bounds, to: nil)
            if winRect.width > 1 && winRect.height > 1 {
                rects.append(winRect)
            }
        }
        for sub in view.subviews { walk(sub) }
    }
    walk(root)
    return rects
}

private func rectListDifference(_ after: [NSRect], minus before: [NSRect]) -> [NSRect] {
    after.filter { a in
        !before.contains { b in
            abs(a.midX - b.midX) < 2 && abs(a.midY - b.midY) < 2 &&
            abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
        }
    }
}

// MARK: - Suite 1: Pure Logic Tests (EDL, Drag/Keyboard/Undo, Sort Chapter Preservation, Spec Fallback, Missing Gate, Recipe Fields, 500 Scale)

private func runPureLogicTests() {
    // 1A: EDL concatenation URL builder (UTF-8 byte counts with Chinese, commas, spaces, semicolons)
    do {
        let pathA = "/Users/测试/旅行, 01;a.mov"
        let pathB = "/Users/测试/旅行 02;海边,b.mp4"
        let bytesA = pathA.utf8.count
        let bytesB = pathB.utf8.count
        expect(bytesA > pathA.count, "Suite 1A: UTF-8 byte count for Chinese path exceeds character count (\(bytesA) > \(pathA.count))")

        let plan = StudioMergeEDLBuilder.buildSeamPreview(
            leftTarget: pathA,
            leftDurationMS: 84_000,
            rightTarget: pathB,
            rightDurationMS: 132_000
        )
        expect(plan != nil, "Suite 1A: seam preview plan generated")
        let expected = "edl://%\(bytesA)%\(pathA),81,3;%\(bytesB)%\(pathB),0,3"
        expect(plan?.edlURL == expected, "Suite 1A: EDL matches exact UTF-8 byte-prefixed format (got \(plan?.edlURL ?? "nil"))")
        expect(plan?.totalDurationMS == 6_000, "Suite 1A: seam total duration is 6000ms")

        // Short clips (< 3s) and frame-position snapped millisecond timestamps
        let shortPlan = StudioMergeEDLBuilder.buildSeamPreview(
            leftTarget: "http://127.0.0.1:9999/a",
            leftDurationMS: 1_500,
            leftStartMS: 250,
            rightTarget: "http://127.0.0.1:9999/b",
            rightDurationMS: 2_200,
            rightStartMS: 40,
            rightEndMS: 2_200
        )
        expect(shortPlan?.leftDurationMS == 1_250 && shortPlan?.rightDurationMS == 2_160,
               "Suite 1A: short clips & exact frame ms compute exact durations")
        expect(shortPlan?.edlURL == "edl://%23%http://127.0.0.1:9999/a,0.25,1.25;%23%http://127.0.0.1:9999/b,0.04,2.16",
               "Suite 1A: millisecond formatting in EDL is exact (got \(shortPlan?.edlURL ?? "nil"))")
    }

    // 1B: Drag reorder, keyboard left/right move, reverse, undo/redo
    do {
        var state = StudioMergeState(
            sources: [
                EditMergeSource(videoID: 1, chapterTitle: "第一段"),
                EditMergeSource(videoID: 2, chapterTitle: "第二段"),
                EditMergeSource(videoID: 3, chapterTitle: "第三段"),
                EditMergeSource(videoID: 4, chapterTitle: "第四段"),
            ],
            specSourceVideoID: 1,
            outputBaseName: "合集",
            writeChapters: true,
            inheritTags: true,
            inheritCollections: true
        )

        // Drag index 0 to insertion index 3 -> [2, 3, 1, 4]
        expect(state.moveSource(from: 0, toInsertionIndex: 3), "Suite 1B: drag move 0 -> gap 3 succeeds")
        expect(state.sources.map(\.videoID) == [2, 3, 1, 4], "Suite 1B: order after drag is [2, 3, 1, 4]")

        // Keyboard move selected index 2 (videoID 1) left -> [2, 1, 3, 4]
        let newIdxL = state.moveSourceByKeyboard(at: 2, direction: -1)
        expect(newIdxL == 1 && state.sources.map(\.videoID) == [2, 1, 3, 4], "Suite 1B: keyboard left moves video 1 to index 1")

        // Keyboard move right -> [2, 3, 1, 4]
        let newIdxR = state.moveSourceByKeyboard(at: 1, direction: 1)
        expect(newIdxR == 2 && state.sources.map(\.videoID) == [2, 3, 1, 4], "Suite 1B: keyboard right moves video 1 back to index 2")

        // Undo x3 restores original [1, 2, 3, 4]
        expect(state.undo() && state.sources.map(\.videoID) == [2, 1, 3, 4], "Suite 1B: undo #1")
        expect(state.undo() && state.sources.map(\.videoID) == [2, 3, 1, 4], "Suite 1B: undo #2")
        expect(state.undo() && state.sources.map(\.videoID) == [1, 2, 3, 4], "Suite 1B: undo #3 restores initial order")
        expect(!state.canUndo, "Suite 1B: undo stack empty after full unwind")

        // Redo x1 restores [2, 3, 1, 4]
        expect(state.redo() && state.sources.map(\.videoID) == [2, 3, 1, 4], "Suite 1B: redo restores dragged order")
    }

    // 1C: Server sort preserves user-edited chapter titles
    do {
        var state = StudioMergeState(
            sources: [
                EditMergeSource(videoID: 1, chapterTitle: "服务端默认 1"),
                EditMergeSource(videoID: 2, chapterTitle: "用户改过的海边"),
                EditMergeSource(videoID: 3, chapterTitle: "用户改过的日落"),
            ]
        )
        let serverSorted = [
            EditMergeSource(videoID: 3, chapterTitle: "旅行 03"),
            EditMergeSource(videoID: 1, chapterTitle: "旅行 01"),
            EditMergeSource(videoID: 2, chapterTitle: "旅行 02"),
        ]
        expect(state.applyServerSort(serverSorted), "Suite 1C: applyServerSort succeeds")
        expect(state.sources.map(\.videoID) == [3, 1, 2], "Suite 1C: order updated to server sort")
        expect(state.sources[0].chapterTitle == "用户改过的日落", "Suite 1C: video 3 chapter title preserved")
        expect(state.sources[1].chapterTitle == "服务端默认 1", "Suite 1C: video 1 chapter title preserved")
        expect(state.sources[2].chapterTitle == "用户改过的海边", "Suite 1C: video 2 chapter title preserved")
        expect(state.undo() && state.sources.map(\.videoID) == [1, 2, 3], "Suite 1C: undo reverts sort")
    }

    // 1D: Spec statistics, letterbox mismatch notice, and removing active spec source falls back to most frequent remaining size
    do {
        let infos: [Int: EditSourceInfo] = [
            1: EditSourceInfo(videoID: 1, name: "横屏A.mp4", title: "横屏A", durationMS: 60_000, displayWidth: 1920, displayHeight: 1080),
            2: EditSourceInfo(videoID: 2, name: "竖屏B.mp4", title: "竖屏B", durationMS: 45_000, displayWidth: 1080, displayHeight: 1920),
            3: EditSourceInfo(videoID: 3, name: "竖屏C.mp4", title: "竖屏C", durationMS: 50_000, displayWidth: 1080, displayHeight: 1920),
            4: EditSourceInfo(videoID: 4, name: "超宽D.mp4", title: "超宽D", durationMS: 40_000, displayWidth: 2560, displayHeight: 1080),
        ]
        var state = StudioMergeState(
            sources: [
                EditMergeSource(videoID: 1, chapterTitle: "横屏A"),
                EditMergeSource(videoID: 2, chapterTitle: "竖屏B"),
                EditMergeSource(videoID: 3, chapterTitle: "竖屏C"),
                EditMergeSource(videoID: 4, chapterTitle: "超宽D"),
            ],
            specSourceVideoID: 1
        )
        let groups = state.specGroups(sourceInfoByID: infos)
        expect(groups.count == 3, "Suite 1D: 3 distinct resolutions detected")
        expect(groups[0].label == "1080 × 1920" && groups[0].count == 2, "Suite 1D: most frequent group (1080x1920, count 2) listed first")

        let mismatchesBefore = state.letterboxMismatches(sourceInfoByID: infos)
        expect(mismatchesBefore.map(\.videoID) == [2, 3, 4], "Suite 1D: portrait + ultrawide flagged as letterbox mismatches vs 1920x1080")
        expect(mismatchesBefore[0].reason.contains("竖屏") && mismatchesBefore[2].reason.contains("更宽"),
               "Suite 1D: mismatch reasons describe orientation & wider aspect accurately")

        // Remove active spec source (video 1 = 1920x1080) -> must switch to most frequent remaining (1080x1920, video 2) with visible notice!
        let (removed, notice) = state.removeSource(videoID: 1, sourceInfoByID: infos)
        expect(removed, "Suite 1D: active spec source removed")
        expect(state.specSourceVideoID == 2, "Suite 1D: specSourceVideoID switched to most frequent remaining size video 2 (got \(state.specSourceVideoID))")
        expect(notice != nil && notice!.previousSizeLabel == "1920 × 1080" && notice!.newSizeLabel == "1080 × 1920",
               "Suite 1D: visible SpecChangeNotice emitted with old & new dimensions")

        // Cannot remove below 2 segments
        _ = state.removeSource(videoID: 4, sourceInfoByID: infos)
        expect(state.sources.count == 2 && !state.canRemoveSource, "Suite 1D: canRemoveSource is false at 2 segments")
        let (blockedRemove, _) = state.removeSource(videoID: 3, sourceInfoByID: infos)
        expect(!blockedRemove && state.sources.count == 2, "Suite 1D: remove blocked when only 2 segments remain")
    }

    // 1E: Missing source blocks export; newly added pending clip is `.loading` (NOT missing)
    do {
        var state = StudioMergeState(
            sources: [
                EditMergeSource(videoID: 1, chapterTitle: "A"),
                EditMergeSource(videoID: 2, chapterTitle: "B"),
                EditMergeSource(videoID: 3, chapterTitle: "C"),
            ]
        )
        let infosWithMissing: [Int: EditSourceInfo] = [
            1: EditSourceInfo(videoID: 1, name: "A.mp4", durationMS: 10_000, displayWidth: 1920, displayHeight: 1080),
            2: EditSourceInfo(videoID: 2, name: "B.mp4", durationMS: 10_000, displayWidth: 1920, displayHeight: 1080),
            3: EditSourceInfo(videoID: 3, name: "C.mp4", errorCode: VideoEditErrorCode.sourceMissing, errorMessage: "文件已缺失"),
        ]
        expect(!state.canExport(
            isOpening: false, openError: nil, isClosing: false, isSorting: false,
            sourceInfoByID: infosWithMissing, isLoadingSources: false, pendingVideoIDs: [], sourcesError: nil
        ), "Suite 1E: missing segment blocks export")

        let (removed, _) = state.removeSource(videoID: 3, sourceInfoByID: infosWithMissing)
        expect(removed, "Suite 1E: missing segment removed")
        expect(state.canExport(
            isOpening: false, openError: nil, isClosing: false, isSorting: false,
            sourceInfoByID: infosWithMissing, isLoadingSources: false, pendingVideoIDs: [], sourcesError: nil
        ), "Suite 1E: export unblocked after removing missing segment")

        // Add clip 4 -> before reloadSources finishes, clip 4 is in pendingVideoIDs -> MUST be .loading, NOT .unavailable!
        let addRes = state.addSources([
            EditMergeSource(videoID: 1, chapterTitle: "dup"),
            EditMergeSource(videoID: 4, chapterTitle: "D"),
        ])
        expect(addRes.addedVideoIDs == [4] && addRes.duplicateCount == 1, "Suite 1E: duplicate skipped, clip 4 added")
        let availPending = state.availability(
            for: 4,
            sourceInfoByID: infosWithMissing,
            isLoadingSources: false,
            pendingVideoIDs: [4],
            sourcesError: nil
        )
        expect(availPending == .loading, "Suite 1E: newly added clip before reloadSources is .loading (not missing)")
        expect(!availPending.isUnavailable, "Suite 1E: pending clip is NOT treated as unavailable")
    }

    // 1F: 500-segment cap & recipe field-by-field serialization
    do {
        var state = StudioMergeState(
            sources: (1...498).map { EditMergeSource(videoID: $0, chapterTitle: "段 \($0)") },
            specSourceVideoID: 5,
            outputBaseName: "大合集",
            writeChapters: false,
            inheritTags: true,
            inheritCollections: false
        )
        let addMany = state.addSources([
            EditMergeSource(videoID: 499, chapterTitle: "段 499"),
            EditMergeSource(videoID: 500, chapterTitle: "段 500"),
            EditMergeSource(videoID: 501, chapterTitle: "超出上限"),
        ])
        expect(addMany.addedVideoIDs == [499, 500] && addMany.limitSkippedCount == 1 && state.sources.count == 500,
               "Suite 1F: enforces 500-segment cap accurately")

        let recipe = state.toRecipe()
        expect(recipe.sources.count == 500, "Suite 1F: recipe.sources has 500 entries")
        expect(recipe.specSourceVideoID == 5, "Suite 1F: recipe.specSourceVideoID == 5")
        expect(recipe.outputBaseName == "大合集", "Suite 1F: recipe.outputBaseName matches")
        expect(recipe.writeChapters == false && recipe.inheritTags == true && recipe.inheritCollections == false,
               "Suite 1F: writeChapters/inheritTags/inheritCollections match field-by-field")
    }
}

// MARK: - Suite 2: Session Integration Tests (Sort Preserve, Add + reloadSources Loading State, Recipe Write-Back, Close/Reopen)

@MainActor
private func runSessionIntegrationTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    stub.resetStandardProject()
    stub.sourcesDelayMS = 180

    let api = APIClient(profile: profile)
    let session = StudioMergeSession()
    let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2, 3], projectID: 70, title: "旅行合集")
    session.open(request: req, api: api, profile: profile)

    let waitOpen = Date().addingTimeInterval(3.0)
    while Date() < waitOpen && (session.draft.isOpening || session.draft.isLoadingSources) {
        pumpRunLoop(0.03)
    }
    session.handleSourcesStateChanged()
    expect(!session.draft.isOpening && session.draft.sources.count == 3, "Suite 2: opened project 70 and loaded 3 sources")

    // Edit chapter title on clip 2, then run server sort by duration -> clip 3 (61s), clip 1 (84s), clip 2 (132s)
    session.setChapterTitle(videoID: 2, title: "自定义海边章")
    session.sortBy(VideoEditMergeSortBy.duration)

    let waitSort = Date().addingTimeInterval(2.5)
    while Date() < waitSort && session.isSorting {
        pumpRunLoop(0.03)
    }
    expect(session.state.sources.map(\.videoID) == [3, 1, 2], "Suite 2: sort by duration reordered to [3, 1, 2]")
    expect(session.state.sources.last?.chapterTitle == "自定义海边章",
           "Suite 2: user-edited chapter_title survived server sort (got \(session.state.sources.last?.chapterTitle ?? ""))")

    // Edit outputBaseName, toggles, and specSourceVideoID -> flush -> verify exact PUT payload fields
    session.setOutputBaseName("海边完整版")
    session.setWriteChapters(false)
    session.setInheritTags(false)
    session.setInheritCollections(true)
    if let portraitGroup = session.specGroups.first(where: { $0.width == 1080 && $0.height == 1920 }) {
        session.selectSpecGroup(portraitGroup)
    }

    var flushed = false
    Task { @MainActor in
        flushed = await session.draft.flushSavesNow()
    }
    let waitFlush = Date().addingTimeInterval(2.5)
    while Date() < waitFlush && !flushed {
        pumpRunLoop(0.03)
    }
    expect(flushed, "Suite 2: flushSavesNow succeeded")
    if let savedMerge = stub.putRecipes.last?.merge {
        expect(savedMerge.sources.map(\.videoID) == [3, 1, 2], "Suite 2: PUT sources order matches [3, 1, 2]")
        expect(savedMerge.sources.map(\.chapterTitle) == ["日落", "出发", "自定义海边章"],
               "Suite 2: PUT chapter_title fields match (got \(savedMerge.sources.map(\.chapterTitle)))")
        expect(savedMerge.specSourceVideoID == 3, "Suite 2: PUT spec_source_video_id == 3")
        expect(savedMerge.outputBaseName == "海边完整版", "Suite 2: PUT output_base_name == 海边完整版")
        expect(savedMerge.writeChapters == false && savedMerge.inheritTags == false && savedMerge.inheritCollections == true,
               "Suite 2: PUT write_chapters/inherit_tags/inherit_collections match exactly")
    } else {
        expect(false, "Suite 2: server received PUT recipe with merge payload")
    }

    // Add clip 4 -> MUST show .loading BEFORE reloadSources finishes, then transition to .ready!
    let prevSourcesCalls = stub.sourcesCallCount
    let added = session.addVideos([VideoCard(id: 4, title: "旅行 04", duration: 95, width: 1920, height: 1080)])
    expect(added.addedVideoIDs == [4], "Suite 2: clip 4 added")
    expect(session.availability(for: 4) == .loading, "Suite 2: newly added clip 4 is .loading immediately (not missing)")
    expect(!session.canExportNow, "Suite 2: export waits while newly added clip 4 is loading")

    let waitReload = Date().addingTimeInterval(3.0)
    while Date() < waitReload {
        pumpRunLoop(0.04)
        session.handleSourcesStateChanged()
        if stub.sourcesCallCount > prevSourcesCalls && !session.draft.isLoadingSources && session.sourcesByID[4] != nil {
            break
        }
    }
    expect(stub.sourcesCallCount > prevSourcesCalls, "Suite 2: adding clip triggered reloadSources()")
    expect(session.availability(for: 4).isReady, "Suite 2: clip 4 transitioned from .loading to .ready after reloadSources()")
    expect(session.canExportNow, "Suite 2: export enabled once clip 4 loaded")

    session.shutdownImmediately()
}

// MARK: - Suite 3: Full Offscreen NSWindow E2E Flow (Open -> Drag Reorder -> Keyboard Move -> Seam Preview EDL -> Export Sheet -> Queue)

@MainActor
private func runFullWindowClickFlowTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    stub.resetStandardProject()
    MPVPlayerHandle.recordedLoads.removeAll()
    MPVPlayerHandle.pauseCount = 0

    let appState = AppState()
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    var closeCount = 0
    let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2, 3], projectID: 70, title: "旅行合集")
    let rootView = StudioMergeEditorView(request: req) {
        closeCount += 1
    }
    .environment(appState)
    .frame(width: 1060, height: 700)

    let hosting = FirstMouseHostingView(rootView: rootView)
    let win = makeStrictStudioWindow(width: 1060, height: 700)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.makeKey()
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    // 1. Wait for open + sources load
    let waitOpen = Date().addingTimeInterval(3.0)
    while Date() < waitOpen {
        pumpRunLoop(0.04)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        if let draft = appState.activeStudioSession as? StudioDraftSession,
           !draft.isOpening && !draft.isLoadingSources && draft.sources.count == 3 {
            break
        }
    }
    guard let draft = appState.activeStudioSession as? StudioDraftSession else {
        expect(false, "Suite 3: StudioMergeEditorView registered activeStudioSession")
        win.close()
        return
    }
    expect(!draft.isOpening && draft.sources.count == 3, "Suite 3: window opened merge project with 3 sources at 1060x700")

    // Verify top-bar hitTest works (Back button & Export button not blocked by safe-area Divider overlay)
    let backPt = NSPoint(x: 106, y: win.frame.height - 27)
    expect(hosting.hitTest(backPt) != nil, "Suite 3: top-bar Back button receives hitTest")

    // 2. Real mouse DRAG on Card 0 (x≈100, y≈95) across to Card 2's right side (x≈560, y≈95) -> reorders [1, 2, 3] to [2, 3, 1]!
    let card0Pt = NSPoint(x: 100, y: 95)
    let afterCard2Pt = NSPoint(x: 560, y: 95)
    sendDrag(in: win, from: card0Pt, to: afterCard2Pt, steps: 12)
    pumpRunLoop(0.10)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let orderAfterDrag = draft.recipe.merge?.sources.map(\.videoID) ?? []
    expect(orderAfterDrag == [2, 3, 1], "Suite 3: real mouse drag reordered cards from [1, 2, 3] to [2, 3, 1] (got \(orderAfterDrag))")

    // 3. Real keyboard Left arrow moves selected card (video 1 at index 2) left to index 1 -> [2, 1, 3]
    sendKeyDown(in: win, keyCode: 123, characters: "")
    let orderAfterKeyLeft = draft.recipe.merge?.sources.map(\.videoID) ?? []
    expect(orderAfterKeyLeft == [2, 1, 3], "Suite 3: real keyboard Left arrow moved selected card to [2, 1, 3] (got \(orderAfterKeyLeft))")

    // 4. Real keyboard ⌘Z undoes keyboard move -> back to [2, 3, 1]
    sendKeyDown(in: win, keyCode: 6, characters: "z", modifiers: .command)
    let orderAfterUndo = draft.recipe.merge?.sources.map(\.videoID) ?? []
    expect(orderAfterUndo == [2, 3, 1], "Suite 3: real ⌘Z undid keyboard move back to [2, 3, 1] (got \(orderAfterUndo))")

    // 5. Real click on Seam 0 circular play button (between card 0 [18..182] and card 1 [226..390], center x≈204, y≈95)
    MPVPlayerHandle.recordedLoads.removeAll()
    let seam0Pt = NSPoint(x: 204, y: 95)
    sendClick(in: win, atWindowPoint: seam0Pt)

    let waitSeam = Date().addingTimeInterval(2.5)
    while Date() < waitSeam && MPVPlayerHandle.recordedLoads.isEmpty && stub.framePositionCalls.isEmpty {
        pumpRunLoop(0.04)
    }
    pumpRunLoop(0.15)
    expect(!stub.framePositionCalls.isEmpty, "Suite 3: seam preview called frame-position for real frame timestamps")
    let edlLoaded = MPVPlayerHandle.recordedLoads.contains { $0.target.hasPrefix("edl://") }
    if MPVNativePlayerView.resolveLibraryPath() != nil {
        expect(edlLoaded, "Suite 3: clicking seam 0 loaded edl:// concatenation URL into mpv (loads=\(MPVPlayerHandle.recordedLoads.map(\.target)))")
    } else {
        // When libmpv is absent in this environment, verify AVKit fallback path still ran cleanly via frame-position
        expect(stub.framePositionCalls.count >= 2, "Suite 3: seam preview resolved both sides via frame-position even under AVKit fallback")
    }

    // 6. Real click on top-bar Primary CTA 「导出…」 -> opens StudioMergeExportSheet -> preflight runs
    let allButtonsBeforeExport = findButtonFrames(in: hosting)
    let topBarButtons = allButtonsBeforeExport
        .filter { $0.midY > win.frame.height - 54 }
        .sorted { $0.midX < $1.midX }
    expect(!topBarButtons.isEmpty, "Suite 3: top bar buttons discovered (\(topBarButtons.count))")
    if let exportBtn = topBarButtons.last {
        sendClick(in: win, atWindowPoint: NSPoint(x: exportBtn.midX, y: exportBtn.midY))
    }

    let waitPreflight = Date().addingTimeInterval(3.0)
    while Date() < waitPreflight && stub.preflightCallCount == 0 {
        pumpRunLoop(0.05)
    }
    pumpRunLoop(0.18)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    expect(stub.preflightCallCount >= 1, "Suite 3: clicking top-bar Export opened sheet and ran preflight")

    // Discover the newly mounted buttons inside StudioMergeExportSheet (`精确导出`, `快速`, `取消`, `导出`)
    let sheetButtons = rectListDifference(findButtonFrames(in: hosting), minus: allButtonsBeforeExport)
    expect(sheetButtons.count >= 4, "Suite 3: export sheet mounted 4 buttons (精确导出/快速/取消/导出, got \(sheetButtons.count))")

    // Top row of sheet buttons has `精确导出` (left) and disabled `快速` (right).
    // Clicking disabled `快速` must NOT trigger another PUT/preflight!
    let preflightBeforeFastClick = stub.preflightCallCount
    let sortedByYDesc = sheetButtons.sorted { $0.midY > $1.midY }
    if sortedByYDesc.count >= 2 {
        let fastRow = sortedByYDesc.prefix(2).sorted { $0.midX < $1.midX }
        let fastBtn = fastRow[1]
        sendClick(in: win, atWindowPoint: NSPoint(x: fastBtn.midX, y: fastBtn.midY))
        pumpRunLoop(0.15)
        expect(stub.preflightCallCount == preflightBeforeFastClick,
               "Suite 3: disabled '快速' chip ignored click when preflight.fast.available == false")
    }

    // 7. Click primary 「导出」 button (bottom-most row, right-most button in the modal sheet)
    let footerMinY = sheetButtons.map(\.midY).min() ?? 0
    let footerRow = sheetButtons.filter { abs($0.midY - footerMinY) < 12 }.sorted { $0.midX < $1.midX }
    let confirmBtn = footerRow.last
    expect(confirmBtn != nil, "Suite 3: export sheet primary '导出' button located in modal footer")
    if let confirmBtn {
        sendClick(in: win, atWindowPoint: NSPoint(x: confirmBtn.midX, y: confirmBtn.midY))
    }

    let waitQueue = Date().addingTimeInterval(3.0)
    while Date() < waitQueue && stub.queueCallCount == 0 {
        pumpRunLoop(0.05)
    }
    expect(stub.queueCallCount == 1, "Suite 3: clicking confirm Export queued the merge job (queueCallCount=\(stub.queueCallCount))")
    expect(closeCount == 1, "Suite 3: editor closed cleanly after queue succeeded")
    expect(stub.project.recipe.merge?.sources.map(\.videoID) == [2, 3, 1],
           "Suite 3: server persisted dragged order [2, 3, 1] before queuing")

    win.contentView = nil
    win.close()
}

// MARK: - Suite 4: Missing Segment Blocks Export in Window + Close/Reopen Preserves Unsaved Edits

@MainActor
private func runMissingGateAndCloseReopenTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    stub.resetStandardProject()
    // Mark clip 3 as missing
    stub.sourceCatalog[3] = ("旅行 03.mov", "旅行 03", 61_000, 1080, 1920, "30/1", false, "source_missing", "外接盘已断开")

    let appState = AppState()
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2, 3], projectID: 70, title: "旅行合集")
    let view = StudioMergeEditorView(request: req) {}
        .environment(appState)
        .frame(width: 1060, height: 700)

    let hosting = FirstMouseHostingView(rootView: view)
    let win = makeStrictStudioWindow(width: 1060, height: 700)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let waitOpen = Date().addingTimeInterval(3.0)
    while Date() < waitOpen {
        pumpRunLoop(0.04)
        if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 3 {
            break
        }
    }
    pumpRunLoop(0.1)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let loadedDraft = appState.activeStudioSession as? StudioDraftSession
    let missingSrc = loadedDraft?.sources.first(where: { $0.videoID == 3 })
    expect(missingSrc?.errorCode == VideoEditErrorCode.sourceMissing && missingSrc?.errorMessage == "外接盘已断开",
           "Suite 4: missing clip 3 carries server error reason '外接盘已断开'")

    // Clicking disabled top-bar Export must NOT trigger preflight
    let topBarBtns = findButtonFrames(in: hosting)
        .filter { $0.midY > win.frame.height - 54 }
        .sorted { $0.midX < $1.midX }
    if let expBtn = topBarBtns.last {
        sendClick(in: win, atWindowPoint: NSPoint(x: expBtn.midX, y: expBtn.midY))
    }
    pumpRunLoop(0.15)
    expect(stub.preflightCallCount == 0, "Suite 4: missing segment prevents opening export / running preflight")

    // Click the one-click "移出" button on missing card 3 (index 2: x ≈ 434..598, top-right corner of card y ≈ 125..140)
    let stripButtons = findButtonFrames(in: hosting)
        .filter { $0.midY < 158 && $0.midX > 430 && $0.midX < 610 }
    // The remove pill button sits at the top-right of card 2 (smallest width & highest midY inside card 2)
    if let removeMissingBtn = stripButtons.max(by: { ($0.midY, $0.maxX) < ($1.midY, $1.maxX) }) {
        sendClick(in: win, atWindowPoint: NSPoint(x: removeMissingBtn.midX, y: removeMissingBtn.midY))
    }
    pumpRunLoop(0.12)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    expect(loadedDraft?.recipe.merge?.sources.map(\.videoID) == [1, 2],
           "Suite 4: one-click remove on missing card 3 removed it -> [1, 2] (got \(loadedDraft?.recipe.merge?.sources.map(\.videoID) ?? []))")

    // Edit recipe via keyboard move & immediately close window -> single-Window close drain persists edits!
    sendKeyDown(in: win, keyCode: 124, characters: "") // move clip 1 right -> [2, 1]
    win.contentView = nil
    win.close()

    let waitDrain = Date().addingTimeInterval(2.5)
    while Date() < waitDrain && (StudioPendingSaveRegistry.shared.hasPendingDrains || stub.project.recipe.merge?.sources.map(\.videoID) != [2, 1]) {
        pumpRunLoop(0.04)
    }
    expect(stub.project.recipe.merge?.sources.map(\.videoID) == [2, 1],
           "Suite 4: immediate window close drained unsaved merge remove + reorder [2, 1] to server")

    // Immediately reopen SAME hosting view -> loads persisted [2, 1] without hanging
    let win2 = makeStrictStudioWindow(width: 1060, height: 700)
    win2.contentView = hosting
    hosting.frame = win2.contentView!.bounds
    win2.orderBack(nil)
    win2.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let waitReopen = Date().addingTimeInterval(3.0)
    while Date() < waitReopen {
        pumpRunLoop(0.04)
        if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 2 {
            break
        }
    }
    let reopenedDraft = appState.activeStudioSession as? StudioDraftSession
    expect(reopenedDraft?.isOpening == false && reopenedDraft?.recipe.merge?.sources.map(\.videoID) == [2, 1],
           "Suite 4: reopening same view loads persisted [2, 1] cleanly without getting stuck")

    win2.contentView = nil
    win2.close()
}

// MARK: - Suite 5: 500-Segment Offscreen Window Responsiveness & Fast Mode Selection

@MainActor
private func runScaleAndFastModeTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    stub.resetStandardProject()
    stub.fastAvailable = true
    stub.fastReasons = []
    stub.project.recipe.merge = EditMergeRecipe(
        sources: (1...500).map { EditMergeSource(videoID: $0, chapterTitle: "段 \($0)") },
        specSourceVideoID: 1,
        outputBaseName: "五百段测试",
        writeChapters: true,
        inheritTags: true,
        inheritCollections: true
    )

    let appState = AppState()
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    let start = Date()
    let req = StudioEditorRequest(kind: .merge, videoIDs: Array(1...500), projectID: 70, title: "五百段测试")
    let view = StudioMergeEditorView(request: req) {}
        .environment(appState)
        .frame(width: 1060, height: 700)

    let hosting = FirstMouseHostingView(rootView: view)
    let win = makeStrictStudioWindow(width: 1060, height: 700)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let waitOpen = Date().addingTimeInterval(4.0)
    while Date() < waitOpen {
        pumpRunLoop(0.04)
        if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 500 {
            break
        }
    }
    let elapsed = Date().timeIntervalSince(start)
    let draft = appState.activeStudioSession as? StudioDraftSession
    expect(draft?.sources.count == 500, "Suite 5: 500-segment merge project opened and loaded all 500 sources")
    expect(elapsed < 3.5, "Suite 5: 500-segment open + initial LazyHStack layout stayed fast (\(String(format: "%.2f", elapsed))s)")

    // Verify LazyHStack did NOT materialize all 500 card buttons offscreen
    let stripButtons = findButtonFrames(in: hosting).filter { $0.midY < 158 }
    expect(stripButtons.count < 80, "Suite 5: LazyHStack materialized only visible cards instead of all 500 (count=\(stripButtons.count))")

    // Open export sheet when fast mode IS available -> click "快速" chip -> verify PUT sends mode="fast"
    let btnsBefore = findButtonFrames(in: hosting)
    let topBtns = btnsBefore.filter { $0.midY > win.frame.height - 54 }.sorted { $0.midX < $1.midX }
    if let expBtn = topBtns.last {
        sendClick(in: win, atWindowPoint: NSPoint(x: expBtn.midX, y: expBtn.midY))
    }
    let waitPre1 = Date().addingTimeInterval(3.0)
    while Date() < waitPre1 && stub.preflightCallCount == 0 {
        pumpRunLoop(0.04)
    }
    pumpRunLoop(0.15)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let sheetBtns = rectListDifference(findButtonFrames(in: hosting), minus: btnsBefore)
    let sortedByYDesc = sheetBtns.sorted { $0.midY > $1.midY }
    if sortedByYDesc.count >= 2 {
        let fastRow = sortedByYDesc.prefix(2).sorted { $0.midX < $1.midX }
        let fastBtn = fastRow[1]
        sendClick(in: win, atWindowPoint: NSPoint(x: fastBtn.midX, y: fastBtn.midY))
        let waitFast = Date().addingTimeInterval(2.5)
        while Date() < waitFast && stub.putModes.last != VideoEditMode.fast {
            pumpRunLoop(0.04)
        }
    }
    expect(stub.putModes.last == VideoEditMode.fast,
           "Suite 5: clicking enabled '快速' chip saved mode='fast' (modes=\(stub.putModes))")

    win.contentView = nil
    win.close()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)

    runPureLogicTests()

    let stub = MergeStudioStubServer()
    expect(stub.start(), "Merge loopback stub server starts")
    defer { stub.stop() }

    let profile = ServerProfile(
        id: "studio-merge-test",
        name: "Stub",
        host: "127.0.0.1",
        port: Int(stub.port),
        useTLS: false,
        fingerprint: "",
        isLocal: true
    )

    runSessionIntegrationTests(stub: stub, profile: profile)
    runFullWindowClickFlowTests(stub: stub, profile: profile)
    runMissingGateAndCloseReopenTests(stub: stub, profile: profile)
    runScaleAndFastModeTests(stub: stub, profile: profile)

    if failures > 0 {
        fputs("StudioMergeCheck: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioMergeCheck: all \(checks) Merge editor logic, session & offscreen NSWindow assertions passed.")
}
