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
    static var simulatedPositionStepSec: Double = 0
    private var simPositionSec: Double = 0
    private var simPaused: Bool = true

    weak var view: MPVNativePlayerView?
    var onLoadError: ((String) -> Void)?

    func load(target: String, start: Double, startPaused: Bool = false) {
        Self.recordedLoads.append((target, start, startPaused))
        simPositionSec = start
        simPaused = startPaused
    }

    func play() { simPaused = false }
    func pause() { simPaused = true; Self.pauseCount += 1 }
    func seekAbsoluteExact(_ seconds: Double) { simPositionSec = seconds }
    func snapshot() -> MPVPlaybackSnapshot? {
        guard Self.simulatedPositionStepSec > 0 else { return nil }
        if !simPaused {
            simPositionSec += Self.simulatedPositionStepSec
        }
        let snap = MPVPlaybackSnapshot()
        snap.position = simPositionSec
        snap.duration = 84.0
        snap.paused = simPaused
        snap.eofReached = false
        snap.errorMessage = ""
        return snap
    }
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
    var includeMultiSegmentWarnings: Bool = false
    var zeroEstimatedBytesInPreflight: Bool = false
    var failPutWith500: Bool = false

    // Clip picker query controls (Item 7)
    var queryReceived: [(keyword: String, cursor: String?)] = []
    var queryFailKeywords: Set<String> = []
    var querySlowKeyword: String = ""
    var querySlowDelayMS: Int = 0
    var queryPagedMode: Bool = false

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
        includeMultiSegmentWarnings = false
        zeroEstimatedBytesInPreflight = false
        failPutWith500 = false
        queryReceived = []
        queryFailKeywords = []
        querySlowKeyword = ""
        querySlowDelayMS = 0
        queryPagedMode = false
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
            lock.lock()
            let shouldFail500 = failPutWith500
            lock.unlock()
            if shouldFail500 {
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"disk busy\"}".utf8))
            }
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
            let multiWarn = includeMultiSegmentWarnings
            let zeroBytes = zeroEstimatedBytesInPreflight
            lock.unlock()

            let totalDur = merge.sources.reduce(Int64(0)) { $0 + (cat[$1.videoID]?.durMS ?? 0) }
            let reasonsJSON = reasons.map { "\"\($0)\"" }.joined(separator: ",")
            let sourcesJSON: String
            let warnsJSON: String
            if multiWarn {
                sourcesJSON = merge.sources.map { src in
                    let name = cat[src.videoID]?.name ?? "旅行 0\(src.videoID).mov"
                    let dur = cat[src.videoID]?.durMS ?? 60_000
                    let w = cat[src.videoID]?.w ?? 1920
                    let h = cat[src.videoID]?.h ?? 1080
                    return "{\"video_id\":\(src.videoID),\"name\":\"\(name)\",\"duration_ms\":\(dur),\"display_width\":\(w),\"display_height\":\(h),\"source_version\":\"sv\(src.videoID)\"}"
                }.joined(separator: ",")
                var ws: [String] = []
                for src in merge.sources.dropFirst() {
                    let name = cat[src.videoID]?.name ?? "旅行 0\(src.videoID).mov"
                    ws.append("{\"code\":\"scale\",\"key\":\"scale:\(src.videoID):1920x1080\",\"message\":\"《\(name)》将按比例缩放到 1920×1080 并居中加黑边\",\"video_id\":\(src.videoID),\"seq\":1}")
                    ws.append("{\"code\":\"fps\",\"key\":\"fps:\(src.videoID):30/1\",\"message\":\"《\(name)》的帧率 25/1 将转换为 30/1\",\"video_id\":\(src.videoID),\"seq\":1}")
                }
                warnsJSON = "[\(ws.joined(separator: ","))]"
            } else if withWarn {
                sourcesJSON = ""
                warnsJSON = "[{\"code\":\"scale\",\"key\":\"scale:3:1920x1080\",\"message\":\"《旅行 03.mov》将按比例缩放到 1920×1080 并居中加黑边\",\"video_id\":3,\"seq\":1}]"
            } else {
                sourcesJSON = ""
                warnsJSON = "[]"
            }
            let estBytes: Int64 = zeroBytes ? 0 : 120_000_000
            let freeBytes: Int64 = zeroBytes ? 0 : 90_000_000_000
            let plannedName = merge.outputBaseName.isEmpty ? "旅行合集.mp4" : "\(merge.outputBaseName).mp4"
            let json = """
            {
              "project_id": 70,
              "revision": \(rev),
              "kind": "merge",
              "mode": "\(mode)",
              "sources": [\(sourcesJSON)],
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
                  "estimated_bytes": \(estBytes),
                  "free_bytes": \(freeBytes)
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
            var keyword = ""
            var cursorStr: String? = nil
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                keyword = (obj["keyword"] as? String) ?? ""
                if let cObj = obj["cursor"],
                   !(cObj is NSNull),
                   let cData = try? JSONSerialization.data(withJSONObject: cObj, options: [.sortedKeys]) {
                    cursorStr = String(decoding: cData, as: UTF8.self)
                } else if let c = obj["cursor"] as? String {
                    cursorStr = c
                }
            }
            lock.lock()
            queryReceived.append((keyword, cursorStr))
            let shouldFail = queryFailKeywords.contains(keyword)
            let isSlow = !querySlowKeyword.isEmpty && keyword == querySlowKeyword
            let delay = isSlow ? querySlowDelayMS : 0
            let paged = queryPagedMode
            lock.unlock()

            if delay > 0 {
                Thread.sleep(forTimeInterval: Double(delay) / 1000.0)
            }
            if shouldFail {
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"检索服务暂时不可用\"}".utf8))
            }
            if keyword == "新词" {
                let json = """
                {"videos":[{"id":901,"title":"新词视频","name":"新词视频.mp4","duration":40,"width":1920,"height":1080,"size":10000000}],"total":1,"has_more":false}
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
            if keyword == "旧词" {
                let json = """
                {"videos":[{"id":801,"title":"旧词视频A","name":"旧词A.mp4","duration":40,"width":1920,"height":1080,"size":10000000},{"id":802,"title":"旧词视频B","name":"旧词B.mp4","duration":40,"width":1920,"height":1080,"size":10000000}],"total":2,"has_more":false}
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
            if paged {
                if cursorStr == "{\"id\":4}" {
                    let json = """
                    {"videos":[{"id":5,"title":"旅行 05","name":"旅行 05.mov","duration":70,"width":1920,"height":1080,"size":20000000}],"total":3,"has_more":false}
                    """
                    return ("200 OK", "application/json", Data(json.utf8))
                }
                let json = """
                {"videos":[{"id":1,"title":"旅行 01","name":"旅行 01.mov","duration":84,"width":1920,"height":1080,"size":25000000},{"id":4,"title":"旅行 04","name":"旅行 04.mov","duration":95,"width":1920,"height":1080,"size":25000000}],"total":3,"next_cursor":{"id":4},"has_more":true}
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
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

// MARK: - Suite 6: Regression Reproductions for Review Items 1, 2, 3, 4, 5, 7

@MainActor
private func findAllEditableTextFields(in root: NSView) -> [NSTextField] {
    var out: [NSTextField] = []
    func walk(_ view: NSView) {
        if let tf = view as? NSTextField, tf.isEditable {
            out.append(tf)
        }
        for sub in view.subviews { walk(sub) }
    }
    walk(root)
    return out
}

@MainActor
private func findScrollViewOffsetX(in root: NSView) -> CGFloat? {
    var found: CGFloat?
    func walk(_ view: NSView) {
        if let sv = view as? NSScrollView, sv.frame.height < 200 && sv.frame.width > 400 {
            found = sv.contentView.bounds.origin.x
            return
        }
        for sub in view.subviews {
            walk(sub)
            if found != nil { return }
        }
    }
    walk(root)
    return found
}

@MainActor
private func runReviewRegressionTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    // R1 (Item 1): 45 clips, hold card 0 and drag to right edge until auto-scroll recycles card 0 offscreen -> mouseUp commits order & stops scrolling
    do {
        stub.resetStandardProject()
        stub.project.recipe.merge = EditMergeRecipe(
            sources: (1...45).map { EditMergeSource(videoID: $0, chapterTitle: "段 \($0)") },
            specSourceVideoID: 1,
            outputBaseName: "四十五段",
            writeChapters: true,
            inheritTags: true,
            inheritCollections: true
        )
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let req = StudioEditorRequest(kind: .merge, videoIDs: Array(1...45), projectID: 70, title: "四十五段")
        let view = StudioMergeEditorView(request: req) {}
            .environment(appState)
            .frame(width: 1060, height: 700)

        let hosting = FirstMouseHostingView(rootView: view)
        let win = makeStrictStudioWindow(width: 1060, height: 700)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 45 {
                break
            }
        }
        guard let draft = appState.activeStudioSession as? StudioDraftSession else {
            expect(false, "R1: opened 45-clip editor")
            win.close()
            return
        }

        // Start mouse drag on card 0 (x=100, y=95), drag to right auto-scroll edge (x=760, y=95), keep holding until scrolled past 4500pt (card 0 recycled by LazyHStack!)
        let now = ProcessInfo.processInfo.systemUptime
        let startPt = NSPoint(x: 100, y: 95)
        let edgePt = NSPoint(x: 760, y: 95)
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: startPt, modifierFlags: [], timestamp: now, windowNumber: win.windowNumber, context: nil, eventNumber: 100, clickCount: 1, pressure: 1.0) {
            win.sendEvent(down)
            pumpRunLoop(0.02)
        }
        for s in 1...10 {
            let frac = CGFloat(s) / 10.0
            let pt = NSPoint(x: startPt.x + (edgePt.x - startPt.x) * frac, y: 95)
            if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: pt, modifierFlags: [], timestamp: now + 0.015 * Double(s), windowNumber: win.windowNumber, context: nil, eventNumber: 100 + s, clickCount: 1, pressure: 1.0) {
                win.sendEvent(drag)
                pumpRunLoop(0.02)
            }
        }
        // Hold at right edge while auto-scrolling until card 0 is scrolled far offscreen (> 3200pt, ~16 cards away)
        let scrollDeadline = Date().addingTimeInterval(3.5)
        var tick = 0
        while Date() < scrollDeadline {
            tick += 1
            if let holdDrag = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 760 + CGFloat(tick % 2), y: 95), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 200 + tick, clickCount: 1, pressure: 1.0) {
                win.sendEvent(holdDrag)
            }
            pumpRunLoop(0.04)
            let offX = findScrollViewOffsetX(in: hosting) ?? 0
            if offX >= 3600 {
                break
            }
        }
        let scrolledBeforeDrop = findScrollViewOffsetX(in: hosting) ?? 0
        expect(scrolledBeforeDrop >= 3000, "R1 (Item 1): auto-scroll moved strip far past card 0 offscreen (offsetX=\(Int(scrolledBeforeDrop)))")

        // Release mouse button!
        if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: edgePt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 500, clickCount: 1, pressure: 0.0) {
            win.sendEvent(up)
        }
        pumpRunLoop(0.12)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let finalOrder = draft.recipe.merge?.sources.map(\.videoID) ?? []
        let video1FinalIdx = finalOrder.firstIndex(of: 1) ?? -1
        expect(video1FinalIdx >= 15, "R1 (Item 1): dropping after LazyHStack recycled card 0 committed move of video 1 far right (finalIdx=\(video1FinalIdx))")

        let offsetRightAfterDrop = findScrollViewOffsetX(in: hosting) ?? 0
        pumpRunLoop(0.25)
        let offsetLater = findScrollViewOffsetX(in: hosting) ?? 0
        expect(abs(offsetLater - offsetRightAfterDrop) < 2,
               "R1 (Item 1): auto-scroll stopped completely after mouseUp (afterDrop=\(Int(offsetRightAfterDrop)), later=\(Int(offsetLater)))")

        win.contentView = nil
        win.close()
        let drainWait1 = Date().addingTimeInterval(2.0)
        while Date() < drainWait1 && StudioPendingSaveRegistry.shared.hasPendingDrains {
            pumpRunLoop(0.03)
        }
    }

    // R2 (Item 2): Edit chapter title -> click another card -> press Right arrow -> order changes AND title stays intact
    do {
        stub.resetStandardProject()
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
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 3 {
                break
            }
        }
        guard let draft = appState.activeStudioSession as? StudioDraftSession else {
            expect(false, "R2: opened editor")
            win.close()
            return
        }

        let textFields = findAllEditableTextFields(in: hosting)
        expect(textFields.count >= 2, "R2 (Item 2): found chapter-title and output-name editable TextFields (\(textFields.count))")
        if let chapterTF = textFields.first {
            win.makeFirstResponder(chapterTF)
            pumpRunLoop(0.05)
            // Edit text while keeping focus inside the field (do NOT sendAction, which triggers Return/onSubmit!)
            if let fieldEditor = win.firstResponder as? NSTextView {
                fieldEditor.string = "新海边"
                NotificationCenter.default.post(name: NSText.didChangeNotification, object: fieldEditor)
            } else {
                chapterTF.stringValue = "新海边"
            }
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: chapterTF)
            pumpRunLoop(0.05)
        }
        let responderBeforeCardClick = win.firstResponder
        expect(responderBeforeCardClick is NSTextView || responderBeforeCardClick is NSTextField,
               "R2 (Item 2): text field initially has focus")

        // Click card 1 (index 1: x ≈ 308, y ≈ 95)
        sendClick(in: win, atWindowPoint: NSPoint(x: 308, y: 95))
        pumpRunLoop(0.06)

        let responderAfterCardClick = win.firstResponder
        expect(!(responderAfterCardClick is NSTextView) && !(responderAfterCardClick is NSTextField),
               "R2 (Item 2): clicking another card resigned text input focus (firstResponder=\(String(describing: responderAfterCardClick)))")

        // Press Right arrow -> should move card 1 (videoID 2) right to [1, 3, 2], NOT move text cursor!
        sendKeyDown(in: win, keyCode: 124, characters: "")
        let orderAfterKey = draft.recipe.merge?.sources.map(\.videoID) ?? []
        let titleOfVideo1 = draft.recipe.merge?.sources.first(where: { $0.videoID == 1 })?.chapterTitle ?? ""
        expect(orderAfterKey == [1, 3, 2], "R2 (Item 2): Right arrow moved card 1 after clicking card (got \(orderAfterKey))")
        expect(titleOfVideo1 == "新海边", "R2 (Item 2): video 1 chapter title remained intact ('\(titleOfVideo1)')")

        // Focus output-name field and press Return -> must resign focus too!
        if let nameTF = textFields.last {
            win.makeFirstResponder(nameTF)
            pumpRunLoop(0.04)
            expect(win.firstResponder is NSTextView || win.firstResponder is NSTextField,
                   "R2 (Item 2): output name field gained focus")
            sendKeyDown(in: win, keyCode: 36, characters: "\r")
            expect(!(win.firstResponder is NSTextView) && !(win.firstResponder is NSTextField),
                   "R2 (Item 2): pressing Return resigned text input focus")
        }

        win.contentView = nil
        win.close()
        let drainWait2 = Date().addingTimeInterval(2.0)
        while Date() < drainWait2 && StudioPendingSaveRegistry.shared.hasPendingDrains {
            pumpRunLoop(0.03)
        }
    }

    // R3 (Item 3): Mid-drag reorder (e.g. server sort / reverse arrives mid-drag) moves by dragged videoID, NOT stale start index
    do {
        stub.resetStandardProject()
        stub.project.recipe.merge = EditMergeRecipe(
            sources: [
                EditMergeSource(videoID: 1, chapterTitle: "段1"),
                EditMergeSource(videoID: 2, chapterTitle: "段2"),
                EditMergeSource(videoID: 3, chapterTitle: "段3"),
                EditMergeSource(videoID: 4, chapterTitle: "段4"),
            ],
            specSourceVideoID: 1,
            outputBaseName: "四段",
            writeChapters: true,
            inheritTags: true,
            inheritCollections: true
        )
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2, 3, 4], projectID: 70, title: "四段")
        let view = StudioMergeEditorView(request: req) {}
            .environment(appState)
            .frame(width: 1060, height: 700)

        let hosting = FirstMouseHostingView(rootView: view)
        let win = makeStrictStudioWindow(width: 1060, height: 700)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 4 {
                break
            }
        }
        guard let draft = appState.activeStudioSession as? StudioDraftSession else {
            expect(false, "R3: opened 4-clip editor")
            win.close()
            return
        }

        // Start dragging card 0 (videoID == 1)
        let now = ProcessInfo.processInfo.systemUptime
        if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 100, y: 95), modifierFlags: [], timestamp: now, windowNumber: win.windowNumber, context: nil, eventNumber: 600, clickCount: 1, pressure: 1.0) {
            win.sendEvent(down)
            pumpRunLoop(0.02)
        }
        if let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 160, y: 95), modifierFlags: [], timestamp: now + 0.02, windowNumber: win.windowNumber, context: nil, eventNumber: 601, clickCount: 1, pressure: 1.0) {
            win.sendEvent(drag)
            pumpRunLoop(0.04)
        }
        // While dragging video 1, move card 0 right via keyboard (or reverse) so video 1 is NO LONGER at index 0 -> [2, 1, 3, 4]!
        sendKeyDown(in: win, keyCode: 124, characters: "")
        let midOrder = draft.recipe.merge?.sources.map(\.videoID) ?? []
        expect(midOrder == [2, 1, 3, 4], "R3 (Item 3): order shifted mid-drag to [2, 1, 3, 4] (got \(midOrder))")

        // Now drop at the far right (insertion index 4) -> MUST move videoID 1 (currently at index 1) to the end: [2, 3, 4, 1], NOT videoID 2 (stale index 0)!
        if let dragEnd = NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 740, y: 95), modifierFlags: [], timestamp: now + 0.06, windowNumber: win.windowNumber, context: nil, eventNumber: 602, clickCount: 1, pressure: 1.0) {
            win.sendEvent(dragEnd)
            pumpRunLoop(0.04)
        }
        if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 740, y: 95), modifierFlags: [], timestamp: now + 0.08, windowNumber: win.windowNumber, context: nil, eventNumber: 603, clickCount: 1, pressure: 0.0) {
            win.sendEvent(up)
            pumpRunLoop(0.08)
        }
        let finalOrder = draft.recipe.merge?.sources.map(\.videoID) ?? []
        expect(finalOrder == [2, 3, 4, 1],
               "R3 (Item 3): drop resolved dragged videoID=1 by current index, producing [2, 3, 4, 1] (got \(finalOrder))")

        win.contentView = nil
        win.close()
        let drainWait3 = Date().addingTimeInterval(2.0)
        while Date() < drainWait3 && StudioPendingSaveRegistry.shared.hasPendingDrains {
            pumpRunLoop(0.03)
        }
    }

    // R4 (Item 4): Add clip -> initial PUT fails 500 -> retry save succeeds -> reloadSources runs automatically
    do {
        stub.resetStandardProject()
        let api = APIClient(profile: profile)
        let session = StudioMergeSession()
        let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2, 3], projectID: 70, title: "旅行合集")
        session.open(request: req, api: api, profile: profile)

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen && (session.draft.isOpening || session.draft.isLoadingSources) {
            pumpRunLoop(0.03)
        }
        session.handleSourcesStateChanged()

        stub.failPutWith500 = true
        let sourcesBeforeAdd = stub.sourcesCallCount
        _ = session.addVideos([VideoCard(id: 4, title: "旅行 04", duration: 95, width: 1920, height: 1080)])

        // Wait for failed save to settle
        let waitFail = Date().addingTimeInterval(2.0)
        while Date() < waitFail {
            pumpRunLoop(0.04)
            if case .failed = session.draft.saveState { break }
        }
        expect(session.availability(for: 4) == .loading, "R4 (Item 4): clip 4 stays .loading after save failure")
        expect(stub.sourcesCallCount == sourcesBeforeAdd, "R4 (Item 4): reloadSources did not run before save succeeded")

        // Server recovers and user retries save (e.g. via flushSavesNow / save retry)
        stub.failPutWith500 = false
        var retrySaved = false
        Task { @MainActor in
            session.draft.markEdited(scheduleAutoSave: false)
            retrySaved = await session.draft.flushSavesNow()
        }
        let waitRetry = Date().addingTimeInterval(3.0)
        while Date() < waitRetry {
            pumpRunLoop(0.04)
            session.handleSourcesStateChanged()
            if retrySaved && stub.sourcesCallCount > sourcesBeforeAdd && !session.draft.isLoadingSources && session.sourcesByID[4] != nil {
                break
            }
        }
        expect(retrySaved, "R4 (Item 4): retried save succeeded")
        expect(stub.sourcesCallCount > sourcesBeforeAdd, "R4 (Item 4): reloadSources triggered automatically after retried save succeeded")
        expect(session.availability(for: 4).isReady && session.canExportNow,
               "R4 (Item 4): clip 4 transitioned to .ready and export unblocked after retry save")
        session.shutdownImmediately()
    }

    // R5 (Item 5): Merge export sheet collapses 8 per-segment warnings (4 scale + 4 fps) into 2 checkboxes & submits all 8 keys
    do {
        stub.resetStandardProject()
        stub.project.recipe.merge = EditMergeRecipe(
            sources: (1...5).map { EditMergeSource(videoID: $0, chapterTitle: "段 \($0)") },
            specSourceVideoID: 1,
            outputBaseName: "五段合并",
            writeChapters: true,
            inheritTags: true,
            inheritCollections: true
        )
        stub.sourceCatalog[5] = ("旅行 05.mov", "旅行 05", 50_000, 1280, 720, "25/1", false, "", "")
        stub.includeMultiSegmentWarnings = true

        let api = APIClient(profile: profile)
        let session = StudioMergeSession()
        let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2, 3, 4, 5], projectID: 70, title: "五段合并")
        session.open(request: req, api: api, profile: profile)
        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen && (session.draft.isOpening || session.draft.isLoadingSources) {
            pumpRunLoop(0.03)
        }

        var enqueued = 0
        let sheet = StudioMergeExportSheet(
            session: session,
            api: api,
            onEnqueued: { enqueued += 1 },
            onDismiss: {}
        )
        .frame(width: 540, height: 560)

        let hosting = FirstMouseHostingView(rootView: sheet)
        let win = makeStrictStudioWindow(width: 540, height: 560)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitPre = Date().addingTimeInterval(3.0)
        while Date() < waitPre && stub.preflightCallCount == 0 {
            pumpRunLoop(0.04)
        }
        pumpRunLoop(0.15)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Find buttons inside the warning ScrollView
        func findWarningScrollButtons(in root: NSView) -> [NSRect] {
            var res: [NSRect] = []
            func isInScroll(_ v: NSView) -> Bool {
                var cur = v.superview
                while let p = cur {
                    if p is NSScrollView || String(describing: type(of: p)).contains("ScrollView") { return true }
                    cur = p.superview
                }
                return false
            }
            func walk(_ v: NSView) {
                if String(describing: type(of: v)).contains("FocusRingView"), isInScroll(v) {
                    let r = v.convert(v.bounds, to: nil)
                    if r.width > 1 && r.height > 1 { res.append(r) }
                }
                for sub in v.subviews { walk(sub) }
            }
            walk(root)
            return res
        }

        let scrollBtns = findWarningScrollButtons(in: hosting)
        // 8 raw warnings (4 scale + 4 fps) MUST collapse into 2 groups -> 2 checkboxes + 2 expand toggles = 4 buttons (NOT 8!)
        expect(scrollBtns.count == 4, "R5 (Item 5): 8 merge warnings collapsed into 2 grouped checkboxes + 2 expand buttons = 4 (got \(scrollBtns.count))")
        // Verify pure model grouping headline states affected segment count ("影响 4 段") and omits "第 1 集"
        let sampleSources: [EditPreflightSource] = (1...5).map { vid in
            let raw = "{\"video_id\":\(vid),\"name\":\"旅行 0\(vid).mov\",\"duration_ms\":60000,\"display_width\":1920,\"display_height\":1080}"
            return try! JSONDecoder().decode(EditPreflightSource.self, from: Data(raw.utf8))
        }
        let sampleWarnings: [EditIssue] = (2...5).flatMap { vid -> [EditIssue] in
            let sRaw = "{\"code\":\"scale\",\"key\":\"scale:\(vid):1920x1080\",\"message\":\"《旅行 0\(vid).mov》将按比例缩放到 1920×1080 并居中加黑边\",\"video_id\":\(vid),\"seq\":1}"
            let fRaw = "{\"code\":\"fps\",\"key\":\"fps:\(vid):30/1\",\"message\":\"《旅行 0\(vid).mov》的帧率 25/1 将转换为 30/1\",\"video_id\":\(vid),\"seq\":1}"
            return [
                try! JSONDecoder().decode(EditIssue.self, from: Data(sRaw.utf8)),
                try! JSONDecoder().decode(EditIssue.self, from: Data(fRaw.utf8)),
            ]
        }
        let grouped = StudioExportIssueOrganizer.groupWarnings(
            sampleWarnings,
            sources: sampleSources,
            groupByCode: true,
            unitLabel: "段",
            includeSeqPrefix: false
        )
        expect(grouped.count == 2, "R5 (Item 5): groupWarnings collapses 8 warnings into 2 code groups")
        expect(grouped[0].headlineText.contains("影响 4 段") && grouped[1].headlineText.contains("影响 4 段"),
               "R5 (Item 5): merged warning headlines state affected segment count ('\(grouped[0].headlineText)', '\(grouped[1].headlineText)')")
        expect(!(grouped[0].affectedItemsSummary ?? "").contains("第 1 集") && (grouped[0].affectedItemsSummary ?? "").contains("等 4 段"),
               "R5 (Item 5): affected summary uses clean segment names + '等 4 段' ('\(grouped[0].affectedItemsSummary ?? "")')")
        if scrollBtns.count == 4 {
            // Checkbox buttons are the wider full-row buttons (width > 300)
            let checkboxes = scrollBtns.filter { $0.width > 200 }
            expect(checkboxes.count == 2, "R5 (Item 5): exactly 2 warning group checkboxes rendered (got \(checkboxes.count))")
            for cb in checkboxes {
                sendClick(in: win, atWindowPoint: NSPoint(x: cb.midX, y: cb.midY))
            }
            pumpRunLoop(0.1)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            let allBtns = findButtonFrames(in: hosting)
            let footerMinY = allBtns.map(\.midY).min() ?? 0
            if let expBtn = allBtns.filter({ abs($0.midY - footerMinY) < 12 }).max(by: { $0.maxX < $1.maxX }) {
                sendClick(in: win, atWindowPoint: NSPoint(x: expBtn.midX, y: expBtn.midY))
            }
            let waitQ = Date().addingTimeInterval(2.5)
            while Date() < waitQ && stub.queueCallCount == 0 {
                pumpRunLoop(0.04)
            }
            expect(stub.queueCallCount == 1 && stub.lastAcknowledgedWarnings.count == 8 && enqueued == 1,
                   "R5 (Item 5): checking 2 merged warnings submitted all 8 keys & queued (keys=\(stub.lastAcknowledgedWarnings.count))")
        }

        win.contentView = nil
        win.close()
        session.shutdownImmediately()
    }

    // R7 (Item 7): Clip picker shows search error over prior results + supports cursor pagination + discards stale slow search
    do {
        stub.resetStandardProject()
        stub.queryPagedMode = true
        stub.queryFailKeywords = ["失败词"]

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let sheet = StudioMergeClipPickerSheet(
            existingVideoIDs: [1],
            remainingCapacity: 10,
            onAddVideos: { _ in },
            onCancel: {}
        )
        .environment(appState)
        .frame(width: 580, height: 540)

        let hosting = FirstMouseHostingView(rootView: sheet)
        let win = makeStrictStudioWindow(width: 580, height: 540)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Wait for page 1 + automatic page 2 cursor load (since 2 rows fit inside 320pt scroll view, footer appears immediately!)
        let waitPages = Date().addingTimeInterval(2.5)
        while Date() < waitPages && !stub.queryReceived.contains(where: { $0.cursor == "{\"id\":4}" }) {
            pumpRunLoop(0.05)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
        }
        expect(stub.queryReceived.contains(where: { $0.cursor == "{\"id\":4}" }),
               "R7 (Item 7): clip picker loaded next page using cursor={\"id\":4} (received=\(stub.queryReceived))")

        // Now type a failing keyword "失败词" while results already exist -> error + Retry button MUST be shown (NOT hidden behind old rows!)
        let searchTF = findAllEditableTextFields(in: hosting).first
        expect(searchTF != nil, "R7 (Item 7): found search text field")
        func setSearchField(_ text: String) {
            guard let tf = searchTF else { return }
            win.makeFirstResponder(tf)
            pumpRunLoop(0.02)
            if let ed = win.firstResponder as? NSTextView {
                ed.string = text
                NotificationCenter.default.post(name: NSText.didChangeNotification, object: ed)
            } else {
                tf.stringValue = text
            }
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: tf)
            tf.sendAction(tf.action, to: tf.target)
        }
        setSearchField("失败词")
        let waitFailQuery = Date().addingTimeInterval(2.0)
        while Date() < waitFailQuery && !stub.queryReceived.contains(where: { $0.keyword == "失败词" }) {
            pumpRunLoop(0.04)
        }
        pumpRunLoop(0.15)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        func countScrollButtons(_ root: NSView) -> Int {
            var count = 0
            func isInScroll(_ v: NSView) -> Bool {
                var cur = v.superview
                while let p = cur {
                    if p is NSScrollView || String(describing: type(of: p)).contains("ScrollView") { return true }
                    cur = p.superview
                }
                return false
            }
            func walk(_ v: NSView) {
                if String(describing: type(of: v)).contains("FocusRingView"),
                   !v.isHiddenOrHasHiddenAncestor,
                   isInScroll(v) {
                    let winRect = v.convert(v.bounds, to: nil)
                    if winRect.width > 1 && winRect.height > 1 {
                        count += 1
                    }
                }
                for sub in v.subviews { walk(sub) }
            }
            walk(root)
            return count
        }
        expect(stub.queryReceived.contains(where: { $0.keyword == "失败词" }),
               "R7 (Item 7): failing keyword '失败词' was queried")
        expect(countScrollButtons(hosting) == 0,
               "R7 (Item 7): failed new search clears stale rows and surfaces visible error + retry (scrollBtns=\(countScrollButtons(hosting)))")

        // Recover server and click Retry button in error view -> re-queries "失败词" and loads results!
        stub.queryFailKeywords.remove("失败词")
        let failCountBeforeRetry = stub.queryReceived.filter { $0.keyword == "失败词" }.count
        // Error view Retry button sits in the center band (y between 120 and 420)
        let centerButtons = findButtonFrames(in: hosting).filter { $0.midY > 100 && $0.midY < 420 }
        if let retryBtn = centerButtons.first {
            sendClick(in: win, atWindowPoint: NSPoint(x: retryBtn.midX, y: retryBtn.midY))
        }
        let waitRetryQuery = Date().addingTimeInterval(2.0)
        while Date() < waitRetryQuery && stub.queryReceived.filter({ $0.keyword == "失败词" }).count <= failCountBeforeRetry {
            pumpRunLoop(0.04)
        }
        pumpRunLoop(0.12)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        expect(stub.queryReceived.filter({ $0.keyword == "失败词" }).count > failCountBeforeRetry,
               "R7 (Item 7): clicking Retry button re-ran search for '失败词'")
        expect(countScrollButtons(hosting) >= 2,
               "R7 (Item 7): retried search restored video list (scrollBtns=\(countScrollButtons(hosting)))")

        // Stale slow search "旧词" (300ms) followed immediately by fast "新词" -> must show 1 row ("新词"), NOT 2 rows ("旧词")
        stub.querySlowKeyword = "旧词"
        stub.querySlowDelayMS = 300
        setSearchField("旧词")
        let waitSlowStart = Date().addingTimeInterval(1.5)
        while Date() < waitSlowStart && !stub.queryReceived.contains(where: { $0.keyword == "旧词" }) {
            pumpRunLoop(0.03)
        }
        setSearchField("新词")
        pumpRunLoop(0.75)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        expect(countScrollButtons(hosting) == 1,
               "R7 (Item 7): slow '旧词' (2 rows) did NOT overwrite newer '新词' (1 row) (got \(countScrollButtons(hosting)), queries=\(stub.queryReceived))")

        win.contentView = nil
        win.close()
    }

    // R6 (Item 6): Resolution has no thousands comma & frame rate formats human-readably
    do {
        expect(StudioSpecFormatting.resolution(width: 1280, height: 720) == "1280 × 720",
               "R6 (Item 6): 1280x720 has no thousands comma")
        expect(!StudioSpecFormatting.resolution(width: 3840, height: 2160).contains(","),
               "R6 (Item 6): 3840x2160 has no thousands comma")
        expect(StudioSpecFormatting.frameRate("25/1") == "25 帧/秒",
               "R6 (Item 6): 25/1 -> 25 帧/秒 (got \(StudioSpecFormatting.frameRate("25/1") ?? "nil"))")
        expect(StudioSpecFormatting.frameRate("30/1") == "30 帧/秒",
               "R6 (Item 6): 30/1 -> 30 帧/秒")
        expect(StudioSpecFormatting.frameRate("30000/1001") == "29.97 帧/秒",
               "R6 (Item 6): 30000/1001 -> 29.97 帧/秒 (got \(StudioSpecFormatting.frameRate("30000/1001") ?? "nil"))")
        expect(StudioSpecFormatting.frameRate("24000/1001") == "23.98 帧/秒",
               "R6 (Item 6): 24000/1001 -> 23.98 帧/秒 (got \(StudioSpecFormatting.frameRate("24000/1001") ?? "nil"))")
        expect(StudioSpecFormatting.frameRate("60000/1001") == "59.94 帧/秒",
               "R6 (Item 6): 60000/1001 -> 59.94 帧/秒")
        expect(StudioSpecFormatting.frameRate("25/2") == "12.5 帧/秒",
               "R6 (Item 6): 25/2 -> 12.5 帧/秒")
        expect(StudioSpecFormatting.frameRate("0/0") == nil && StudioSpecFormatting.frameRate("") == nil,
               "R6 (Item 6): invalid/empty frame rates return nil")
        expect(StudioSpecFormatting.resolutionAndFrameRate(width: 1280, height: 720, frameRate: "25/1") == "1280 × 720 · 25 帧/秒",
               "R6 (Item 6): combined resolution + frame rate formatted cleanly")
    }

    // R8 (Item 8): Playing 16 Hz `currentMS` ticks updates transport bar without re-evaluating card strip
    do {
        stub.resetStandardProject()
        let prevResolver = StudioMergePlayerController.libraryPathResolver
        StudioMergePlayerController.libraryPathResolver = { "/mock/libmpv.2.dylib" }
        MPVPlayerHandle.simulatedPositionStepSec = 0.06
        defer {
            MPVPlayerHandle.simulatedPositionStepSec = 0
            StudioMergePlayerController.libraryPathResolver = prevResolver
        }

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
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 3 {
                break
            }
        }
        pumpRunLoop(0.25)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Start playback via Spacebar -> `player.pollTick()` advances `currentMS` ~16 times/sec
        sendKeyDown(in: win, keyCode: 49, characters: " ")
        pumpRunLoop(0.12)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let cardEvalsBefore = StudioMergeCardStripView.debugBodyEvaluationCount
        let transportEvalsBefore = StudioMergeTransportBarView.debugBodyEvaluationCount

        // Pump ~0.65s (~10 playback position ticks)
        for _ in 0..<13 {
            pumpRunLoop(0.05)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
        }

        let cardEvalsAfter = StudioMergeCardStripView.debugBodyEvaluationCount
        let transportEvalsAfter = StudioMergeTransportBarView.debugBodyEvaluationCount
        expect(transportEvalsAfter - transportEvalsBefore >= 5,
               "R8 (Item 8): transport bar re-evaluated during playback ticks (delta=\(transportEvalsAfter - transportEvalsBefore))")
        expect(cardEvalsAfter == cardEvalsBefore,
               "R8 (Item 8): card strip did NOT re-evaluate during playback ticks (delta=\(cardEvalsAfter - cardEvalsBefore))")

        win.contentView = nil
        win.close()
    }

    // R9 (Item 9): Export sheet omits "大小约" when preflight finishes with zero estimated/free bytes
    do {
        let checking = StudioMergeExportSummaryDisplay.build(
            preflight: nil,
            outputBaseName: "旅行",
            sourceCount: 3,
            fallbackDurationMS: 277_000,
            fallbackSpecLabel: "1920 × 1080"
        )
        expect(checking.sizeText == "计算中…", "R9 (Item 9): preflight==nil shows '计算中…'")

        let zeroBytesJSON = """
        {"project_id":70,"revision":1,"kind":"merge","mode":"precise","sources":[],"spec_options":[],"outputs":[{"publish_mode":"save_copy","seq":1,"video_ids":[1,2],"planned_name":"旅行.mp4","width":1280,"height":720,"frame_rate":"25/1","duration_ms":120000,"estimated_bytes":0,"free_bytes":0}],"conflicts":[],"fast":{"available":false,"reasons":[],"cut_points":[]},"warnings":[],"errors":[],"ready":true}
        """
        let zeroPreflight = try! JSONDecoder().decode(EditPreflight.self, from: Data(zeroBytesJSON.utf8))
        let finishedNoSize = StudioMergeExportSummaryDisplay.build(
            preflight: zeroPreflight,
            outputBaseName: "旅行",
            sourceCount: 2,
            fallbackDurationMS: 120_000,
            fallbackSpecLabel: "1280 × 720"
        )
        expect(finishedNoSize.sizeText == nil,
               "R9 (Item 9): completed preflight with 0 estimated/free bytes omits size row (got \(String(describing: finishedNoSize.sizeText)))")
        expect(finishedNoSize.specText == "1280 × 720 · 25 帧/秒",
               "R9+R6: export summary formats spec without commas or raw fraction (got '\(finishedNoSize.specText)')")
    }
}

// MARK: - Suite 7: Second-Review Regression Tests (Items 1, 2, 3, 6)

@MainActor
private func findScrollViewWidth(in root: NSView) -> CGFloat? {
    var found: CGFloat?
    func walk(_ view: NSView) {
        if let sv = view as? NSScrollView, sv.frame.height < 200 && sv.frame.width > 400 {
            found = sv.contentView.bounds.width
            return
        }
        for sub in view.subviews {
            walk(sub)
            if found != nil { return }
        }
    }
    walk(root)
    return found
}

@MainActor
private func runSecondReviewRegressionTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    // S1 (Item 1): IME marked text (hasMarkedText) must pass Return & Esc through untouched; after unmarkText Return resigns focus
    do {
        stub.resetStandardProject()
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
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 3 {
                break
            }
        }
        let chapterTF = findAllEditableTextFields(in: hosting).first
        expect(chapterTF != nil, "S1 (Item 1): found chapter title TextField")
        if let tf = chapterTF {
            win.makeFirstResponder(tf)
            pumpRunLoop(0.04)
            if let editor = win.firstResponder as? NSTextView {
                editor.setMarkedText(
                    "nihao",
                    selectedRange: NSRange(location: 5, length: 0),
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
                expect(editor.hasMarkedText(), "S1 (Item 1): field editor entered IME marked-text composition")

                // Press Esc while composing -> must NOT resign focus or lose marked text
                sendKeyDown(in: win, keyCode: 53, characters: "\u{1B}")
                expect(win.firstResponder === editor, "S1 (Item 1): Esc during IME marked text did NOT resign focus")
                expect(editor.hasMarkedText() && editor.string.contains("nihao"),
                       "S1 (Item 1): Esc during IME marked text preserved composition")

                // Press Return while composing -> must NOT resign focus and must keep composed text
                sendKeyDown(in: win, keyCode: 36, characters: "\r")
                expect(win.firstResponder === editor, "S1 (Item 1): Return during IME marked text did NOT resign focus")
                expect(editor.string.contains("nihao"), "S1 (Item 1): Return during IME marked text preserved composed text")

                // Ensure composition is ended, THEN press Return -> NOW must resign focus!
                if editor.hasMarkedText() {
                    editor.unmarkText()
                }
                expect(!editor.hasMarkedText(), "S1 (Item 1): composition ended")
                sendKeyDown(in: win, keyCode: 36, characters: "\r")
                expect(!(win.firstResponder is NSTextView) && !(win.firstResponder is NSTextField),
                       "S1 (Item 1): Return after ending composition resigned text focus")
            } else {
                expect(false, "S1 (Item 1): window firstResponder became NSTextView field editor")
            }
        }

        win.contentView = nil
        win.close()
        let drainWait = Date().addingTimeInterval(2.0)
        while Date() < drainWait && StudioPendingSaveRegistry.shared.hasPendingDrains {
            pumpRunLoop(0.03)
        }
    }

    // S2 (Item 2): Add-clip sheet search box Return triggers immediate search (< 240ms debounce) & single Esc closes sheet
    do {
        stub.resetStandardProject()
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
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 3 {
                break
            }
        }
        // Click trailing "添加片段…" card (right of card 2: x ≈ 680, y ≈ 95)
        sendClick(in: win, atWindowPoint: NSPoint(x: 680, y: 95))
        let waitInitQuery = Date().addingTimeInterval(2.5)
        while Date() < waitInitQuery && (win.attachedSheet == nil || stub.queryReceived.isEmpty) {
            pumpRunLoop(0.04)
        }
        pumpRunLoop(0.08)

        let sheet = win.attachedSheet
        expect(sheet != nil, "S2 (Item 2): add-clip sheet presented as native attachedSheet")
        if let sheet, let sheetRoot = sheet.contentView {
            sheet.layoutIfNeeded()
            sheetRoot.layoutSubtreeIfNeeded()
            let sheetSearchTF = findAllEditableTextFields(in: sheetRoot).first
            expect(sheetSearchTF != nil, "S2 (Item 2): native add-clip sheet opened with search TextField")
            if let tf = sheetSearchTF {
                sheet.makeFirstResponder(tf)
                pumpRunLoop(0.02)
                if let ed = sheet.firstResponder as? NSTextView {
                    ed.string = "新词"
                    NotificationCenter.default.post(name: NSText.didChangeNotification, object: ed)
                } else {
                    tf.stringValue = "新词"
                }
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: tf)
                pumpRunLoop(0.02)

                // Press Return immediately (WELL before 240ms debounce!) -> must trigger onSubmit immediate search!
                sendKeyDown(in: sheet, keyCode: 36, characters: "\r")
                pumpRunLoop(0.08) // Total elapsed ~120ms < 240ms debounce!
                expect(stub.queryReceived.contains(where: { $0.keyword == "新词" }),
                       "S2 (Item 2): Return in add-clip search box triggered immediate onSubmit search before 240ms debounce (received=\(stub.queryReceived))")

                // IME marked-text check inside native sheet: Esc/Return during composition must NOT close sheet or lose text
                sheet.makeFirstResponder(tf)
                pumpRunLoop(0.02)
                if let ed = sheet.firstResponder as? NSTextView {
                    ed.setMarkedText(
                        "pinyin",
                        selectedRange: NSRange(location: 6, length: 0),
                        replacementRange: NSRange(location: NSNotFound, length: 0)
                    )
                    expect(ed.hasMarkedText(), "S2 (IME): sheet search editor entered marked-text composition")
                    sendKeyDown(in: sheet, keyCode: 53, characters: "\u{1B}")
                    expect(win.attachedSheet === sheet, "S2 (IME): Esc during marked text did NOT close native sheet")
                    expect(ed.hasMarkedText() && ed.string.contains("pinyin"),
                           "S2 (IME): Esc during marked text preserved composition in sheet search box")
                    sendKeyDown(in: sheet, keyCode: 36, characters: "\r")
                    expect(win.attachedSheet === sheet, "S2 (IME): Return during marked text did NOT close native sheet")
                    if ed.hasMarkedText() {
                        ed.unmarkText()
                    }
                }

                // Press Esc ONCE while focused in search box (not composing) -> must close sheet immediately!
                sendKeyDown(in: sheet, keyCode: 53, characters: "\u{1B}")
                let waitDismiss = Date().addingTimeInterval(1.5)
                while Date() < waitDismiss && win.attachedSheet != nil {
                    pumpRunLoop(0.04)
                }
                expect(win.attachedSheet == nil,
                       "S2 (Item 2): single Esc while focused in search box closed native add-clip sheet immediately")
            }
        }

        win.contentView = nil
        win.close()
    }

    // S3 (Item 3): resignTextInputFocus only clears the merge editor's own window, NOT another open window (e.g. Settings)
    do {
        stub.resetStandardProject()
        let otherWin = NSWindow(
            contentRect: NSRect(x: -12_000, y: -12_000, width: 320, height: 120),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let otherTF = NSTextField(frame: NSRect(x: 20, y: 40, width: 240, height: 24))
        otherTF.isEditable = true
        otherTF.stringValue = "设置项"
        otherWin.contentView?.addSubview(otherTF)
        otherWin.orderBack(nil)
        otherWin.makeFirstResponder(otherTF)
        pumpRunLoop(0.04)
        expect(otherWin.firstResponder is NSTextView || otherWin.firstResponder is NSTextField,
               "S3 (Item 3): separate Settings window text field initially holds focus")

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
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 3 {
                break
            }
        }
        if let chapterTF = findAllEditableTextFields(in: hosting).first {
            win.makeFirstResponder(chapterTF)
            pumpRunLoop(0.04)
        }
        // Click card 1 in Merge editor -> resigns Merge editor's text focus ONLY
        sendClick(in: win, atWindowPoint: NSPoint(x: 308, y: 95))
        pumpRunLoop(0.06)

        expect(!(win.firstResponder is NSTextView) && !(win.firstResponder is NSTextField),
               "S3 (Item 3): merge editor's own window resigned text focus")
        expect(otherWin.firstResponder is NSTextView || otherWin.firstResponder is NSTextField,
               "S3 (Item 3): unrelated Settings window kept its text focus untouched")

        win.contentView = nil
        win.close()
        otherWin.close()
    }

    // S6 (Item 6): Dropping card near viewport edge scrolls moved card completely into view (no clipped sliver)
    do {
        stub.resetStandardProject()
        stub.project.recipe.merge = EditMergeRecipe(
            sources: (1...45).map { EditMergeSource(videoID: $0, chapterTitle: "段 \($0)") },
            specSourceVideoID: 1,
            outputBaseName: "四十五段可见性",
            writeChapters: true,
            inheritTags: true,
            inheritCollections: true
        )
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        let req = StudioEditorRequest(kind: .merge, videoIDs: Array(1...45), projectID: 70, title: "四十五段可见性")
        let view = StudioMergeEditorView(request: req) {}
            .environment(appState)
            .frame(width: 1060, height: 700)

        let hosting = FirstMouseHostingView(rootView: view)
        let win = makeStrictStudioWindow(width: 1060, height: 700)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let waitOpen = Date().addingTimeInterval(3.0)
        while Date() < waitOpen {
            pumpRunLoop(0.04)
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 45 {
                break
            }
        }
        guard let draft = appState.activeStudioSession as? StudioDraftSession else {
            expect(false, "S6 (Item 6): opened 45-clip editor")
            win.close()
            return
        }

        // Drag card 0 directly to the far right edge of the initial viewport (x=768, where slot 3 is partially clipped!) and release without waiting for long auto-scroll
        sendDrag(in: win, from: NSPoint(x: 100, y: 95), to: NSPoint(x: 768, y: 95), steps: 8)
        pumpRunLoop(0.15)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let order = draft.recipe.merge?.sources.map(\.videoID) ?? []
        let movedIdx = order.firstIndex(of: 1) ?? -1
        let offsetX = findScrollViewOffsetX(in: hosting) ?? 0
        let viewportW = findScrollViewWidth(in: hosting) ?? 784
        let cardLeft = 18.0 + CGFloat(movedIdx) * 208.0
        let cardRight = cardLeft + 164.0
        expect(movedIdx >= 3, "S6 (Item 6): card 0 moved to right edge slot (movedIdx=\(movedIdx))")
        expect(cardLeft >= offsetX - 1 && cardRight <= offsetX + viewportW + 1,
               "S6 (Item 6): moved card [\(Int(cardLeft))..\(Int(cardRight))] is fully visible inside viewport [\(Int(offsetX))..\(Int(offsetX + viewportW))]")

        win.contentView = nil
        win.close()
        let drainWait = Date().addingTimeInterval(2.0)
        while Date() < drainWait && StudioPendingSaveRegistry.shared.hasPendingDrains {
            pumpRunLoop(0.03)
        }
    }
}

final class KeyableStudioWindow: NSWindow {
    private var forcedKey = false
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { forcedKey || super.isKeyWindow }
    func setForcedKey(_ active: Bool) {
        forcedKey = active
        if active { makeKey() }
    }
}

@MainActor
private func makeKeyableStrictStudioWindow(width: CGFloat = 1060, height: CGFloat = 700) -> KeyableStudioWindow {
    let window = KeyableStudioWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: width, height: height),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = false
    let tb = NSToolbar(identifier: "MergeKeyableCheckToolbar")
    window.toolbar = tb
    window.toolbarStyle = .unified
    return window
}

@MainActor
private func runModalFocusContainmentTests(stub: MergeStudioStubServer, profile: ServerProfile) {
    stub.resetStandardProject()
    stub.project.recipe.merge = EditMergeRecipe(
        sources: [
            EditMergeSource(videoID: 1, chapterTitle: "旅行 1"),
            EditMergeSource(videoID: 2, chapterTitle: "旅行 2"),
        ],
        specSourceVideoID: 1,
        outputBaseName: "两段合集",
        writeChapters: true,
        inheritTags: true,
        inheritCollections: true
    )

    let appState = AppState()
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    let req = StudioEditorRequest(kind: .merge, videoIDs: [1, 2], projectID: 70, title: "两段合集")
    let view = StudioMergeEditorView(request: req) {}
        .environment(appState)
        .frame(width: 1060, height: 700)

    let hosting = FirstMouseHostingView(rootView: view)
    let win = makeKeyableStrictStudioWindow(width: 1060, height: 700)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.setForcedKey(true)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let waitOpen = Date().addingTimeInterval(3.0)
    while Date() < waitOpen {
        pumpRunLoop(0.04)
        if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources && d.sources.count == 2 {
            break
        }
    }
    pumpRunLoop(0.10)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    guard let draft = appState.activeStudioSession as? StudioDraftSession else {
        expect(false, "S8: opened 2-segment merge editor in key window")
        win.close()
        return
    }
    expect(win.isKeyWindow, "S8: test window is genuinely key window")

    let bgFieldsBefore = findAllEditableTextFields(in: hosting)
    let bgFieldIDs = Set(bgFieldsBefore.map(ObjectIdentifier.init))
    expect(bgFieldsBefore.count == 2, "S8: 2 background editable text fields (chapterTitle + outputBaseName) mounted initially")

    // 1. Click trailing "添加片段…" card via real mouse event (2 cards: card0 [18..182], seam0 [182..226], card1 [226..390], add card [406..538])
    sendClick(in: win, atWindowPoint: NSPoint(x: 472, y: 95))
    let waitPicker = Date().addingTimeInterval(2.5)
    while Date() < waitPicker && (win.attachedSheet == nil || stub.queryReceived.isEmpty) {
        pumpRunLoop(0.04)
    }
    pumpRunLoop(0.12)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let attachedSheet = win.attachedSheet
    expect(attachedSheet != nil, "S8 (Req 1): Add-Clip presented as native attachedSheet window")
    if let sheet = attachedSheet, let sheetRoot = sheet.contentView {
        sheet.layoutIfNeeded()
        sheetRoot.layoutSubtreeIfNeeded()
        let searchTF = findAllEditableTextFields(in: sheetRoot).first
        expect(searchTF != nil, "S8 (Req 1): Add-Clip native sheet opened with search TextField")

        // 2. Immediately type "Q" without clicking anywhere! Must go into search box, NOT background chapterTitle!
        sendKeyDown(in: sheet, keyCode: 12, characters: "Q")
        pumpRunLoop(0.08)
        sheet.layoutIfNeeded()
        sheetRoot.layoutSubtreeIfNeeded()

        let searchText = (sheet.firstResponder as? NSTextView)?.string ?? searchTF?.stringValue ?? ""
        let chapterAfterQ = draft.recipe.merge?.sources.first(where: { $0.videoID == 1 })?.chapterTitle ?? ""
        let outputNameAfterQ = draft.recipe.merge?.outputBaseName ?? ""
        expect(searchText == "Q" || searchTF?.stringValue == "Q",
               "S8 (Req 1): typing 'Q' right after clicking '添加片段…' entered search box (searchText='\(searchText)', tf='\(searchTF?.stringValue ?? "nil")', sheetFR=\(String(describing: sheet.firstResponder)))")
        expect(chapterAfterQ == "旅行 1",
               "S8 (Req 1): background chapterTitle remained '旅行 1' instead of becoming 'Q' (got '\(chapterAfterQ)')")
        expect(outputNameAfterQ == "两段合集",
               "S8 (Req 1): background outputBaseName remained untouched (got '\(outputNameAfterQ)')")

        // 3. Press Tab 5 times on native sheet -> focus stays in sheet window and NEVER reaches parent window!
        var leakedOutsideSheet = false
        for _ in 0..<5 {
            sendKeyDown(in: sheet, keyCode: 48, characters: "\t")
            if let frView = sheet.firstResponder as? NSView, frView.window !== sheet {
                leakedOutsideSheet = true
            }
            if win.firstResponder is NSTextView || win.firstResponder is NSTextField {
                leakedOutsideSheet = true
            }
        }
        expect(!leakedOutsideSheet, "S8 (Req 2): pressing Tab 5 times kept focus strictly inside native Add-Clip sheet")

        // 4. Press Esc once on native sheet to close -> focus must NOT jump to chapterTitle, and Right arrow immediately moves card!
        sendKeyDown(in: sheet, keyCode: 53, characters: "\u{1B}")
        let waitClose = Date().addingTimeInterval(1.5)
        while Date() < waitClose && win.attachedSheet != nil {
            pumpRunLoop(0.04)
        }
        pumpRunLoop(0.12)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        expect(win.attachedSheet == nil, "S8 (Req 4): native Add-Clip sheet dismissed on Esc")
        expect(!(win.firstResponder is NSTextView) && !(win.firstResponder is NSTextField),
               "S8 (Req 4): closing Add-Clip sheet did NOT drop focus onto background chapterTitle (fr=\(String(describing: win.firstResponder)))")

        sendKeyDown(in: win, keyCode: 124, characters: "")
        let orderAfterClose = draft.recipe.merge?.sources.map(\.videoID) ?? []
        expect(orderAfterClose == [2, 1],
               "S8 (Req 4): Right arrow immediately moved card after closing Add-Clip sheet (got \(orderAfterClose))")
    }

    // 5. Open Export sheet via real top-bar click -> background inputs are disabled and must NOT receive focus on open, typing, or Tab!
    let topBtns = findButtonFrames(in: hosting)
        .filter { $0.midY > win.frame.height - 54 }
        .sorted { $0.midX < $1.midX }
    if let expBtn = topBtns.last {
        sendClick(in: win, atWindowPoint: NSPoint(x: expBtn.midX, y: expBtn.midY))
    }
    let waitPre = Date().addingTimeInterval(2.5)
    while Date() < waitPre && stub.preflightCallCount == 0 {
        pumpRunLoop(0.04)
    }
    pumpRunLoop(0.12)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let bgEnabledDuringExport = findAllEditableTextFields(in: hosting).filter { bgFieldIDs.contains(ObjectIdentifier($0)) && $0.isEnabled }
    expect(bgEnabledDuringExport.isEmpty,
           "S8 (Req 3): background text fields are disabled while Export overlay is open (enabled=\(bgEnabledDuringExport.count))")
    expect(!(win.firstResponder is NSTextView) && !(win.firstResponder is NSTextField),
           "S8 (Req 3): opening Export sheet did NOT give focus to any background TextField (fr=\(String(describing: win.firstResponder)))")
    sendKeyDown(in: win, keyCode: 48, characters: "\t")
    sendKeyDown(in: win, keyCode: 48, characters: "\t")
    sendKeyDown(in: win, keyCode: 12, characters: "X")
    pumpRunLoop(0.06)
    expect(draft.recipe.merge?.sources.first(where: { $0.videoID == 1 })?.chapterTitle == "旅行 1",
           "S8 (Req 3): Tab + typing during Export sheet did NOT modify background chapterTitle")
    expect(draft.recipe.merge?.outputBaseName == "两段合集",
           "S8 (Req 3): Tab + typing during Export sheet did NOT modify background outputBaseName")

    // Close Export sheet via Esc -> focus stays clear -> Left arrow immediately moves card back!
    sendKeyDown(in: win, keyCode: 53, characters: "\u{1B}")
    pumpRunLoop(0.15)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    expect(!(win.firstResponder is NSTextView) && !(win.firstResponder is NSTextField),
           "S8 (Req 4): closing Export sheet did NOT drop focus onto chapterTitle")
    sendKeyDown(in: win, keyCode: 123, characters: "")
    let orderAfterExportClose = draft.recipe.merge?.sources.map(\.videoID) ?? []
    expect(orderAfterExportClose == [1, 2],
           "S8 (Req 4): Left arrow immediately moved card back to [1, 2] after closing Export sheet (got \(orderAfterExportClose))")

    win.contentView = nil
    win.close()
    let drainWait = Date().addingTimeInterval(2.0)
    while Date() < drainWait && StudioPendingSaveRegistry.shared.hasPendingDrains {
        pumpRunLoop(0.03)
    }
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
    runReviewRegressionTests(stub: stub, profile: profile)
    runSecondReviewRegressionTests(stub: stub, profile: profile)
    runModalFocusContainmentTests(stub: stub, profile: profile)

    if failures > 0 {
        fputs("StudioMergeCheck: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioMergeCheck: all \(checks) Merge editor logic, session & offscreen NSWindow assertions passed.")
}
