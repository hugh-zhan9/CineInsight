import AppKit
import Darwin
import Observation
import SwiftUI

// MARK: - Test-Only NSHostingView Subclass for Inactive Offscreen First-Mouse Clicks

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Minimal Test-Only Shims for Non-Studio Symbols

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

final class TestSSEStub {
    func start() {}
}

enum AppSection {
    case home, library, photos, explore, collections, rankings, studio, inbox, tasks
}

@MainActor
@Observable
final class AppState {
    var api = APIClient()
    var activeProfile = ServerProfile.localDefault
    var allProfiles: [ServerProfile] = [ServerProfile.localDefault]
    var isWindowFullScreen: Bool = false
    var activeStudioSession: (any StudioActiveEditorSession)?
    var activeStudioEditor: StudioEditorRequest?
    var activeDetailVideoID: Int?
    var pendingLibraryTagID: Int?
    var selectedSection: AppSection = .library
    var imageCacheEpoch: Int = 0
    var libraryRefreshToken: Int = 0
    var showAuthSheet: Bool = false
    var sse = TestSSEStub()
    var lastToast: String?
    var playedVideoIDs: [Int] = []
    private(set) var isMainWindowVisible: Bool = true
    private(set) var deferredToastText: String?

    func playVideo(
        id: Int,
        title: String,
        startSeconds: Double = 0,
        duration: Double = 0,
        sourceVersion: String = "",
        forceEmbedded: Bool = false
    ) {
        playedVideoIDs.append(id)
    }

    func openVideoDetail(videoID: Int) { activeDetailVideoID = videoID }

    func openVideoInIINA(videoID: Int) async {}
    func revealVideoInFinder(videoID: Int) async {}
    func openStudioEditor(videoID: Int, projectID: Int? = nil, title: String = "") {}
    func openStudioProject(id: Int, kind: StudioEditorKind, videoIDs: [Int] = [], title: String = "") {}
    func openHDPicker(for video: VideoCard) {}
    func startOneClickContentAnalysis(videoID: Int) async {}
    func refreshBadgeCounts() async {}
    func invalidateThumbnailsAndRefreshLibrary() async {}
    func addRemoteProfile(_ profile: ServerProfile, token: String) {}
    func selectProfile(_ profile: ServerProfile) {}
    func connectToActiveServer() async {}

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
    struct RecordedSeriesPut {
        let itemCount: Int
        let introStatus: String
        let introEndMS: Int64
        let mode: String
        let title: String
    }

    var seriesIntroEndMS: Int64 = 90_000
    var seriesIntroStatus: String = VideoEditCutStatus.detected
    var seriesMode: String = VideoEditMode.precise
    var seriesTitle: String = "雾港 第 1-3 集"
    var seriesRevision: UInt64 = 1
    var seriesItemCount = 2
    var timeoutAfterFirstSeriesPut = false
    var seriesPutCount: Int = 0
    var seriesRecordedPuts: [RecordedSeriesPut] = []
    var seriesPutDelayMS: Int = 0
    var seriesFailConflict: Bool = false
    var seriesFailServerError: Bool = false
    var dup120SubmittedTitle: String?
    var dup120Created: Bool = false
    var dup120DuplicateCalls: Int = 0
    var dup120IntroEndMS: Int64 = 90_000
    var dup120IntroStatus: String = VideoEditCutStatus.detected
    var dup120Revision: UInt64 = 1

    // Blocking gate for deterministic mid-flight PUT tests (Items 1 & 2)
    var blockFirstSeriesPut: Bool = false
    var firstSeriesPutEntered = DispatchSemaphore(value: 0)
    var firstSeriesPutRelease = DispatchSemaphore(value: 0)

    // Sources loading behavior (Item 3)
    var sourcesCallCount: Int = 0
    var sourcesBlockFirstCall: Bool = false
    var sourcesFirstEntered = DispatchSemaphore(value: 0)
    var sourcesFirstRelease = DispatchSemaphore(value: 0)
    var sourcesFailFirstCall: Bool = false
    var sourcesSecondDelayMS: Int = 0
    var sourcesSecondReturnsStaleID: Int? = nil

    // Created-draft / analyzing deletion & cancel tracking (Items 5 & 6)
    var deletedProjectIDs: [Int] = []
    var cancelledProjectIDs: [Int] = []

    // Queue submission tracking (Suite C: 200 real backend warnings)
    var queueCallCount: Int = 0
    var lastAcknowledgedWarnings: [String] = []

    // Trash & output verification tracking (Suite B & B2)
    var trashedCalls: [(videoID: Int, deleteFile: Bool, sourceVersion: String)] = []
    var failTrashVideoIDs: Set<Int> = []
    var videoDetailCallCounts: [Int: Int] = [:]
    var videoDetailStatusOverrides: [Int: Int] = [:] // e.g. 902 -> 404, 903 -> 500

    // HD picker search tracking (Item 8)
    var queryKeywordsReceived: [String] = []
    var slowQueryKeyword: String = ""
    var slowQueryDelayMS: Int = 0

    // Merge discovery & preview tracking (Item 9 & Review Item 3)
    var discoverCallCount: Int = 0
    var discoverFirstDelayMS: Int = 0
    var hubProjectsJSON: String = "{\"projects\":[]}"
    var hubProjectDetailCalls: Int = 0

    // Suite L blocking gates (submitting cleanup / creating merge drafts)
    var blockNextTrash: Bool = false
    var trashEntered = DispatchSemaphore(value: 0)
    var trashRelease = DispatchSemaphore(value: 0)
    var blockNextMergeCreate: Bool = false
    var mergeCreateEntered = DispatchSemaphore(value: 0)
    var mergeCreateRelease = DispatchSemaphore(value: 0)

    func resetSeries() {
        lock.lock()
        seriesIntroEndMS = 90_000
        seriesIntroStatus = VideoEditCutStatus.detected
        seriesMode = VideoEditMode.precise
        seriesTitle = "雾港 第 1-3 集"
        seriesRevision = 1
        seriesItemCount = 2
        timeoutAfterFirstSeriesPut = false
        seriesPutCount = 0
        seriesRecordedPuts = []
        seriesPutDelayMS = 0
        seriesFailConflict = false
        seriesFailServerError = false
        blockFirstSeriesPut = false
        firstSeriesPutEntered = DispatchSemaphore(value: 0)
        firstSeriesPutRelease = DispatchSemaphore(value: 0)
        sourcesCallCount = 0
        sourcesBlockFirstCall = false
        sourcesFirstEntered = DispatchSemaphore(value: 0)
        sourcesFirstRelease = DispatchSemaphore(value: 0)
        sourcesFailFirstCall = false
        sourcesSecondDelayMS = 0
        sourcesSecondReturnsStaleID = nil
        deletedProjectIDs = []
        cancelledProjectIDs = []
        dup120SubmittedTitle = nil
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
        videoDetailCallCounts = [:]
        videoDetailStatusOverrides = [:]
        lock.unlock()
    }

    func resetPickerAndDiscovery() {
        lock.lock()
        queryKeywordsReceived = []
        slowQueryKeyword = ""
        slowQueryDelayMS = 0
        discoverCallCount = 0
        discoverFirstDelayMS = 0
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

    private func parseSeriesPut(from body: String) -> RecordedSeriesPut? {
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
        let mode = (obj["mode"] as? String) ?? VideoEditMode.precise
        guard let title = obj["title"] as? String else { return nil }
        return RecordedSeriesPut(itemCount: items.count, introStatus: status, introEndMS: endMS, mode: mode, title: title)
    }

    private func seriesProjectJSON(
        id: Int,
        rev: UInt64,
        status: String = "draft",
        mode: String = VideoEditMode.precise,
        title: String = "雾港 第 1-3 集",
        introStatus: String,
        introEndMS: Int64,
        itemCount: Int = 2,
        includeAnalysis: Bool = false
    ) -> String {
        let escapedTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
        let analysisField = includeAnalysis
            ? ",\"analysis\":{\"kind\":\"trim_intro\",\"status\":\"completed\",\"error\":\"\",\"window_ms\":600000,\"cuts\":[{\"video_id\":10,\"kind\":\"intro\",\"status\":\"detected\",\"start_ms\":0,\"end_ms\":90000,\"match_rate\":0.94,\"matched_with\":2,\"source\":\"episodes\",\"applied\":true,\"duration_ms\":2700000}]}"
            : ""
        let secondItem = itemCount == 2 ? """
        ,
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
        """ : ""
        return """
        {
          "id": \(id),
          "kind": "trim_intro",
          "title": "\(escapedTitle)",
          "mode": "\(mode)",
          "status": "\(status)",
          "revision": \(rev)\(analysisField),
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
                }\(secondItem)
              ]
            },
            "tracks": {"audio": [], "subtitle": []}
          }
        }
        """
    }

    private func route(method: String, path: String, body: String) -> (String, String, Data) {
        if method == "POST" && path == "/api/ios/v1/video-edit/open-project" {
            // Check special video_ids [21, 22] for Item 5/6 analyzing / analyzed created drafts
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let vids = obj["video_ids"] as? [Int] {
                if vids == [21, 22] {
                    let proj = seriesProjectJSON(id: 21, rev: 1, status: "analyzing", introStatus: "", introEndMS: 0)
                    return ("200 OK", "application/json", Data("{\"project\":\(proj),\"created\":true}".utf8))
                }
                if vids == [22, 23] {
                    let proj = seriesProjectJSON(id: 22, rev: 2, status: "draft", introStatus: "detected", introEndMS: 90_000, includeAnalysis: true)
                    return ("200 OK", "application/json", Data("{\"project\":\(proj),\"created\":true}".utf8))
                }
            }
            lock.lock()
            let rev = seriesRevision
            let status = seriesIntroStatus
            let endMS = seriesIntroEndMS
            let mode = seriesMode
            let title = seriesTitle
            let itemCount = seriesItemCount
            lock.unlock()
            let proj = seriesProjectJSON(id: 20, rev: rev, mode: mode, title: title, introStatus: status, introEndMS: endMS, itemCount: itemCount)
            return ("200 OK", "application/json", Data("{\"project\":\(proj),\"created\":false}".utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/20" {
            lock.lock()
            let rev = seriesRevision
            let status = seriesIntroStatus
            let endMS = seriesIntroEndMS
            let mode = seriesMode
            let title = seriesTitle
            let itemCount = seriesItemCount
            lock.unlock()
            let proj = seriesProjectJSON(id: 20, rev: rev, mode: mode, title: title, introStatus: status, introEndMS: endMS, itemCount: itemCount)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/20/sources" {
            lock.lock()
            sourcesCallCount += 1
            let callNum = sourcesCallCount
            let blockFirst = sourcesBlockFirstCall && callNum == 1
            let failFirst = sourcesFailFirstCall && callNum == 1
            let delaySecond = callNum == 2 ? sourcesSecondDelayMS : 0
            let staleID = callNum == 2 ? sourcesSecondReturnsStaleID : nil
            let enteredSem = sourcesFirstEntered
            let releaseSem = sourcesFirstRelease
            lock.unlock()

            if blockFirst {
                enteredSem.signal()
                _ = releaseSem.wait(timeout: .now() + 5)
            }
            if failFirst {
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"probe_failed\",\"message\":\"外接盘暂时不可用\"}".utf8))
            }
            if delaySecond > 0 {
                Thread.sleep(forTimeInterval: Double(delaySecond) / 1000.0)
            }
            if let staleID {
                let json = """
                {"sources":[{"video_id":\(staleID),"name":"Stale.mkv","title":"Stale","duration_ms":1000,"display_width":1920,"display_height":1080,"frame_rate":"24/1","hdr":false,"size_bytes":100,"source_version":"stale","error_code":"","error_message":""}]}
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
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

        if method == "GET" && (path == "/api/ios/v1/video-edit/projects/21/sources" || path == "/api/ios/v1/video-edit/projects/22/sources") {
            return ("200 OK", "application/json", Data("{\"sources\":[]}".utf8))
        }

        if method == "DELETE" && path.hasPrefix("/api/ios/v1/video-edit/projects/") {
            let pid = Int(path.split(separator: "/").last ?? "") ?? 0
            lock.lock()
            deletedProjectIDs.append(pid)
            lock.unlock()
            return ("200 OK", "application/json", Data("{\"ok\":true}".utf8))
        }

        if method == "POST" && path.hasPrefix("/api/ios/v1/video-edit/projects/") && path.hasSuffix("/cancel") {
            let comps = path.split(separator: "/")
            let pid = comps.count >= 2 ? (Int(comps[comps.count - 2]) ?? 0) : 0
            lock.lock()
            cancelledProjectIDs.append(pid)
            lock.unlock()
            return ("200 OK", "application/json", Data("{\"ok\":true}".utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/20/recipe" {
            lock.lock()
            seriesPutCount += 1
            let thisPutNum = seriesPutCount
            let shouldBlock = blockFirstSeriesPut && thisPutNum == 1
            let enteredSem = firstSeriesPutEntered
            let releaseSem = firstSeriesPutRelease
            let delayMS = seriesPutDelayMS
            let shouldConflict = seriesFailConflict
            let shouldError = seriesFailServerError
            lock.unlock()

            if shouldBlock {
                enteredSem.signal()
                _ = releaseSem.wait(timeout: .now() + 5)
            } else if delayMS > 0 {
                Thread.sleep(forTimeInterval: Double(delayMS) / 1000.0)
            }

            lock.lock()
            if shouldConflict {
                lock.unlock()
                return ("409 Conflict", "application/json", Data("{\"code\":\"edit_project_conflict\",\"message\":\"conflict\"}".utf8))
            }
            if shouldError {
                lock.unlock()
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"disk busy\"}".utf8))
            }
            if let parsed = parseSeriesPut(from: body) {
                seriesRecordedPuts.append(parsed)
                seriesIntroStatus = parsed.introStatus
                seriesIntroEndMS = parsed.introEndMS
                if !parsed.mode.isEmpty { seriesMode = parsed.mode }
                if !parsed.title.isEmpty && parsed.title != seriesTitle {
                    seriesTitle = parsed.title
                } else if parsed.itemCount != seriesItemCount {
                    seriesTitle = "去片头：雾港 第1集 等 \(parsed.itemCount) 个"
                }
                seriesItemCount = parsed.itemCount
            }
            seriesRevision += 1
            let rev = seriesRevision
            let status = seriesIntroStatus
            let endMS = seriesIntroEndMS
            let mode = seriesMode
            let title = seriesTitle
            let itemCount = seriesItemCount
            let timedOut = timeoutAfterFirstSeriesPut && thisPutNum == 1
            lock.unlock()
            if timedOut {
                return ("504 Gateway Timeout", "application/json", Data(#"{"code":"video_edit_timeout","message":"保存超时"}"#.utf8))
            }
            let proj = seriesProjectJSON(id: 20, rev: rev, mode: mode, title: title, introStatus: status, introEndMS: endMS, itemCount: itemCount)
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
            let proj = seriesProjectJSON(id: 120, rev: 1, title: "雾港 第 1-3 集（副本）", introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        if method == "PUT" && path == "/api/ios/v1/video-edit/projects/120/recipe" {
            lock.lock()
            if let parsed = parseSeriesPut(from: body) {
                dup120SubmittedTitle = parsed.title
                dup120IntroStatus = parsed.introStatus
                dup120IntroEndMS = parsed.introEndMS
            }
            dup120Revision += 1
            let rev = dup120Revision
            let status = dup120IntroStatus
            let endMS = dup120IntroEndMS
            lock.unlock()
            let proj = seriesProjectJSON(id: 120, rev: rev, title: "雾港 第 1-3 集（副本）", introStatus: status, introEndMS: endMS)
            return ("200 OK", "application/json", Data(proj.utf8))
        }

        // Suite B: Partial trim_intro project 50 (3 completed: 301->901 ok, 302->902 404, 303->903 500; 1 failed: 304)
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
                {"id": 3, "seq": 3, "status": "completed", "source_video_ids": [303], "output_video_id": 903},
                {"id": 4, "seq": 4, "status": "failed", "source_video_ids": [304]}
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
                {"video_id": 303, "name": "雾港 E03.mkv", "title": "雾港 第3集", "duration_ms": 2700000, "size_bytes": 130000000, "source_version": "sv303", "error_code": "", "error_message": ""},
                {"video_id": 304, "name": "雾港 E04.mkv", "title": "雾港 第4集", "duration_ms": 2700000, "size_bytes": 140000000, "source_version": "sv304", "error_code": "", "error_message": ""}
              ]
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        // Suite B2: Merge project 55 with 3 sources sharing ONE output_video_id=955
        if method == "GET" && path == "/api/ios/v1/video-edit/projects/55" {
            let json = """
            {
              "id": 55,
              "kind": "merge",
              "title": "旅行合并",
              "status": "completed",
              "revision": 2,
              "mode": "precise",
              "recipe": {"v": 1, "merge": {"sources": [{"video_id": 311}, {"video_id": 312}, {"video_id": 313}], "spec_source_video_id": 311, "write_chapters": true, "inherit_tags": true, "inherit_collections": true}},
              "items": [
                {"id": 11, "seq": 1, "status": "completed", "source_video_ids": [311, 312, 313], "output_video_id": 955}
              ]
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        if method == "GET" && path == "/api/ios/v1/video-edit/projects/55/sources" {
            let json = """
            {
              "sources": [
                {"video_id": 311, "name": "旅行 01.mov", "title": "旅行 01", "duration_ms": 60000, "size_bytes": 10000000, "source_version": "sv311", "error_code": "", "error_message": ""},
                {"video_id": 312, "name": "旅行 02.mov", "title": "旅行 02", "duration_ms": 60000, "size_bytes": 10000000, "source_version": "sv312", "error_code": "", "error_message": ""},
                {"video_id": 313, "name": "旅行 03.mov", "title": "旅行 03", "duration_ms": 60000, "size_bytes": 10000000, "source_version": "sv313", "error_code": "", "error_message": ""}
              ]
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        // Video detail check (for output existence check in Suite B/B2, version group in Suite E, and VideoDetailView in Suite M)
        if method == "GET" && path == "/api/ios/v1/videos/777/content-analysis" {
            return ("200 OK", "application/json", Data("{\"analysis\":null,\"jobs\":[]}".utf8))
        }
        if method == "GET" && path == "/api/ios/v1/videos/777/qa" {
            return ("200 OK", "application/json", Data("{\"available\":false,\"turns\":[]}".utf8))
        }
        if method == "GET" && path.hasPrefix("/api/ios/v1/videos/") && path.split(separator: "/").count == 5 {
            let vid = Int(path.split(separator: "/").last ?? "") ?? 0
            if vid == 777 {
                let json = """
                {
                  "video": {
                    "id": 777, "title": "长夜 导演剪辑版", "name": "长夜 导演剪辑版.mkv",
                    "original_title": "Long Night Director's Cut", "year": 2024,
                    "duration": 7200, "width": 1920, "height": 1080, "size": 4200000000,
                    "watch_position": 125, "is_watched": false, "is_favorite": false,
                    "rating": 8.0, "play_count": 3, "tags": []
                  },
                  "description": "", "directory": "", "source_version": "sv-777",
                  "people": [], "collections": [], "bookmarks": [], "similar": []
                }
                """
                return ("200 OK", "application/json", Data(json.utf8))
            }
            lock.lock()
            videoDetailCallCounts[vid, default: 0] += 1
            let overrideStatus = videoDetailStatusOverrides[vid]
            lock.unlock()
            if overrideStatus == 404 {
                return ("404 Not Found", "application/json", Data("{\"code\":\"video_not_found\",\"message\":\"视频不存在\"}".utf8))
            }
            if overrideStatus == 500 {
                return ("500 Internal Server Error", "application/json", Data("{\"code\":\"internal_error\",\"message\":\"db error\"}".utf8))
            }
            let json = """
            {"video":{"id":\(vid),"title":"成品 #\(vid)","name":"成品 #\(vid).mkv","duration":1200,"width":1920,"height":1080,"size":50000000},"description":"","directory":"","source_version":"out\(vid)","people":[],"collections":[],"bookmarks":[],"similar":[]}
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
            let shouldBlockTrash = blockNextTrash
            if shouldBlockTrash { blockNextTrash = false }
            trashedCalls.append((vid, deleteFile, sourceVersion))
            let shouldFail = failTrashVideoIDs.contains(vid)
            lock.unlock()
            if shouldBlockTrash {
                trashEntered.signal()
                _ = trashRelease.wait(timeout: .now() + 5.0)
            }
            if shouldFail {
                return ("409 Conflict", "application/json", Data("{\"code\":\"source_changed\",\"message\":\"原文件已变化，请刷新后再试\"}".utf8))
            }
            return ("200 OK", "application/json", Data("{\"succeeded\":1}".utf8))
        }

        // Suite C: Multi-output preflight with 200 REAL backend per-episode warnings (`《片名》的杜比视界元数据无法保留`)
        if method == "POST" && path == "/api/ios/v1/video-edit/projects/60/preflight" {
            var sources: [String] = []
            var outputs: [String] = []
            var warnings: [String] = []
            for i in 1...200 {
                let name = "雾港 E\(i).mkv"
                sources.append("{\"video_id\":\(i),\"name\":\"\(name)\",\"duration_ms\":2700000,\"display_width\":1920,\"display_height\":1080,\"source_version\":\"v\(i)\"}")
                outputs.append("{\"publish_mode\":\"save_copy\",\"seq\":\(i),\"video_ids\":[\(i)],\"planned_name\":\"雾港 E\(i) (去片头).mkv\",\"duration_ms\":2520000,\"estimated_bytes\":50000000,\"free_bytes\":90000000000}")
                warnings.append("{\"code\":\"dolby_vision\",\"key\":\"dolby_vision:\(i)\",\"message\":\"《\(name)》的杜比视界元数据无法保留\",\"video_id\":\(i),\"seq\":\(i)}")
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

        // Suite E: Videos query for StudioHDPickerSheet (Item 8)
        if method == "POST" && path == "/api/ios/v1/videos/query" {
            var keyword = ""
            if let data = body.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                keyword = (obj["keyword"] as? String) ?? ""
            }
            lock.lock()
            queryKeywordsReceived.append(keyword)
            let isSlow = !slowQueryKeyword.isEmpty && keyword == slowQueryKeyword
            let delay = isSlow ? slowQueryDelayMS : 0
            lock.unlock()
            if delay > 0 {
                Thread.sleep(forTimeInterval: Double(delay) / 1000.0)
            }
            let json: String
            if keyword == "晴天" {
                json = """
                {"videos":[{"id":202,"title":"晴天 4K","name":"晴天 4K.mkv","duration":7200,"width":3840,"height":2160,"size":900000000}],"total":1,"has_more":false}
                """
            } else if keyword == "长夜 加长版 (720p)" {
                // Only matches self (id=1), so prefill fallback must strip trailing tokens!
                json = """
                {"videos":[{"id":1,"title":"长夜 加长版 (720p)","name":"长夜 加长版 (720p).mkv","duration":7200,"width":1280,"height":720,"size":300000000}],"total":1,"has_more":false}
                """
            } else if keyword == "长夜 加长版" || keyword == "不存在 蓝光版" {
                json = """
                {"videos":[],"total":0,"has_more":false}
                """
            } else if keyword == "不存在" {
                // Sentinel hit: if manual search wrongly stripped "蓝光版", it would wrongly hit this!
                json = """
                {"videos":[{"id":999,"title":"不存在 误命中","name":"不存在.mkv","duration":7200,"width":3840,"height":2160,"size":900000000}],"total":1,"has_more":false}
                """
            } else {
                json = """
                {"videos":[{"id":101,"title":"长夜 旧版","name":"长夜 旧版.mkv","duration":7200,"width":1920,"height":1080,"size":400000000},{"id":102,"title":"长夜 备选","name":"长夜 备选.mkv","duration":7200,"width":1920,"height":1080,"size":400000000}],"total":2,"has_more":false}
                """
            }
            return ("200 OK", "application/json", Data(json.utf8))
        }

        // Suite F: Merge discover for StudioMergeDiscoverySection (Item 9)
        if method == "POST" && path == "/api/ios/v1/video-edit/merge/discover" {
            lock.lock()
            discoverCallCount += 1
            let callNum = discoverCallCount
            let delay = callNum == 1 ? discoverFirstDelayMS : 0
            lock.unlock()
            if delay > 0 {
                Thread.sleep(forTimeInterval: Double(delay) / 1000.0)
            }
            let json = """
            {"directories":[{"dir_id":"dir_1","name":"北海道短片","video_count":5,"total_duration_seconds":210,"total_size_bytes":50000000,"landscape_count":5,"portrait_count":0,"square_count":0,"unknown_orientation_count":0}]}
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        // Suite I: Merge preview with two groups differing only in frame_rate + one group with empty frame_rate
        if method == "POST" && path == "/api/ios/v1/video-edit/merge/preview" {
            let json = """
            {
              "dir_id": "dir_1",
              "dir_name": "北海道短片",
              "sort_by": "natural",
              "descending": false,
              "group_mode": "auto_spec",
              "clips": [
                {"video_id": 101, "name": "clip_25fps_01.mov", "duration_seconds": 30, "size_bytes": 10000000, "width": 1920, "height": 1080, "display_width": 1920, "display_height": 1080, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "25/1", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_25fps_01"},
                {"video_id": 102, "name": "clip_25fps_02.mov", "duration_seconds": 35, "size_bytes": 12000000, "width": 1920, "height": 1080, "display_width": 1920, "display_height": 1080, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "25/1", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_25fps_02"},
                {"video_id": 103, "name": "clip_60fps_01.mov", "duration_seconds": 20, "size_bytes": 15000000, "width": 1920, "height": 1080, "display_width": 1920, "display_height": 1080, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "60000/1001", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_60fps_01"},
                {"video_id": 104, "name": "clip_60fps_02.mov", "duration_seconds": 25, "size_bytes": 16000000, "width": 1920, "height": 1080, "display_width": 1920, "display_height": 1080, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "60000/1001", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_60fps_02"},
                {"video_id": 105, "name": "clip_nofps_01.mov", "duration_seconds": 15, "size_bytes": 8000000, "width": 1280, "height": 720, "display_width": 1280, "display_height": 720, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_nofps_01"},
                {"video_id": 106, "name": "clip_nofps_02.mov", "duration_seconds": 15, "size_bytes": 8000000, "width": 1280, "height": 720, "display_width": 1280, "display_height": 720, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_nofps_02"}
              ],
              "groups": [
                {"group_key": "g25", "label": "横屏 SDR · 1920×1080", "suggested_title": "北海道短片 横屏 SDR · 1920×1080", "suggested_output_name": "1 - 北海道短片 (合并)", "suggested_mode": "fast", "orientation": "landscape", "hdr": false, "width": 1920, "height": 1080, "frame_rate": "25/1", "video_ids": [101, 102], "total_duration_seconds": 65, "total_size_bytes": 22000000, "fast_eligible": true, "fast_ineligible_reason": ""},
                {"group_key": "g60", "label": "横屏 SDR · 1920×1080", "suggested_title": "北海道短片 横屏 SDR · 1920×1080", "suggested_output_name": "2 - 北海道短片 (合并)", "suggested_mode": "fast", "orientation": "landscape", "hdr": false, "width": 1920, "height": 1080, "frame_rate": "60000/1001", "video_ids": [103, 104], "total_duration_seconds": 45, "total_size_bytes": 31000000, "fast_eligible": true, "fast_ineligible_reason": ""},
                {"group_key": "gnofps", "label": "横屏 SDR · 1280×720", "suggested_title": "北海道短片 横屏 SDR · 1280×720", "suggested_output_name": "3 - 北海道短片 (合并)", "suggested_mode": "precise", "orientation": "landscape", "hdr": false, "width": 1280, "height": 720, "frame_rate": "", "video_ids": [105, 106], "total_duration_seconds": 30, "total_size_bytes": 16000000, "fast_eligible": false, "fast_ineligible_reason": ""}
              ],
              "ungrouped_video_ids": []
            }
            """
            return ("200 OK", "application/json", Data(json.utf8))
        }

        // Suite M: Ping returning video_edit capability
        if method == "GET" && path == "/api/ios/v1/ping" {
            return ("200 OK", "application/json", Data("{\"ok\":true,\"capabilities\":{\"video_edit\":true}}".utf8))
        }

        // Suite L: Merge batch create (blocking gate for Esc while creating)
        if method == "POST" && path == "/api/ios/v1/video-edit/merge/create" {
            lock.lock()
            let shouldBlock = blockNextMergeCreate
            if shouldBlock { blockNextMergeCreate = false }
            lock.unlock()
            if shouldBlock {
                mergeCreateEntered.signal()
                _ = mergeCreateRelease.wait(timeout: .now() + 5.0)
            }
            return ("200 OK", "application/json", Data("{\"projects\":[]}".utf8))
        }

        // Suite J & K: StudioHubView projects list
        if method == "GET" && path == "/api/ios/v1/video-edit/projects" {
            lock.lock()
            let json = hubProjectsJSON
            lock.unlock()
            return ("200 OK", "application/json", Data(json.utf8))
        }
        if method == "GET" && path.hasPrefix("/api/ios/v1/video-edit/projects/") {
            lock.lock()
            hubProjectDetailCalls += 1
            lock.unlock()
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
private func sendClick(
    in window: NSWindow,
    atWindowPoint pt: NSPoint,
    modifiers: NSEvent.ModifierFlags = [],
    viaApp: Bool = false
) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let down = NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: pt,
        modifierFlags: modifiers,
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
        modifierFlags: modifiers,
        timestamp: now + 0.02,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 2,
        clickCount: 1,
        pressure: 0.0
    ) else { return }
    if viaApp {
        NSApp.postEvent(down, atStart: false)
        NSApp.postEvent(up, atStart: false)
        let deadline = Date().addingTimeInterval(0.12)
        while let ev = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
            NSApp.sendEvent(ev)
        }
    } else {
        window.sendEvent(down)
        pumpRunLoop(0.03)
        window.sendEvent(up)
    }
    pumpRunLoop(0.08)
}

@MainActor
private func sendEscKey(in window: NSWindow) {
    let now = ProcessInfo.processInfo.systemUptime
    guard let kd = NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        characters: "\u{1B}",
        charactersIgnoringModifiers: "\u{1B}",
        isARepeat: false,
        keyCode: 53
    ),
    let ku = NSEvent.keyEvent(
        with: .keyUp,
        location: .zero,
        modifierFlags: [],
        timestamp: now + 0.02,
        windowNumber: window.windowNumber,
        context: nil,
        characters: "\u{1B}",
        charactersIgnoringModifiers: "\u{1B}",
        isARepeat: false,
        keyCode: 53
    ) else { return }
    NSApp.postEvent(kd, atStart: false)
    NSApp.postEvent(ku, atStart: false)
    let deadline = Date().addingTimeInterval(0.14)
    while let ev = NSApp.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
        NSApp.sendEvent(ev)
    }
    pumpRunLoop(0.06)
}

@MainActor
private func sendMouseMove(in window: NSWindow, atWindowPoint pt: NSPoint) {
    let now = ProcessInfo.processInfo.systemUptime
    if let move = NSEvent.mouseEvent(
        with: .mouseMoved,
        location: pt,
        modifierFlags: [],
        timestamp: now,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 10,
        clickCount: 0,
        pressure: 0
    ) {
        NSApp.sendEvent(move)
        pumpRunLoop(0.04)
    }
}

@MainActor
private func findHorizontalDividerYPositions(in root: NSView) -> [CGFloat] {
    var ys: [CGFloat] = []
    func walkLayers(_ layer: CALayer, in host: NSView) {
        let rectInWin = host.convert(layer.convert(layer.bounds, to: host.layer), to: nil)
        if rectInWin.width >= 200 && rectInWin.height >= 0.4 && rectInWin.height <= 2.0 {
            if !ys.contains(where: { abs($0 - rectInWin.midY) < 1.5 }) {
                ys.append(rectInWin.midY)
            }
        }
        for sub in layer.sublayers ?? [] {
            walkLayers(sub, in: host)
        }
    }
    func walkViews(_ view: NSView) {
        let rectInWin = view.convert(view.bounds, to: nil)
        if rectInWin.width >= 200 && rectInWin.height >= 0.4 && rectInWin.height <= 2.0 {
            if !ys.contains(where: { abs($0 - rectInWin.midY) < 1.5 }) {
                ys.append(rectInWin.midY)
            }
        }
        for sub in view.subviews {
            walkViews(sub)
        }
    }
    walkViews(root)
    if let rootLayer = root.layer {
        walkLayers(rootLayer, in: root)
    }
    return ys.sorted(by: >) // top to bottom in AppKit window coordinates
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

@MainActor
private func findFirstTextField(in root: NSView) -> NSTextField? {
    if let tf = root as? NSTextField, tf.isEditable {
        return tf
    }
    for sub in root.subviews {
        if let found = findFirstTextField(in: sub) {
            return found
        }
    }
    return nil
}

// MARK: - Suite A: Shared StudioDraftSession on Series (trim_intro) Recipe
// Covers: close-flush, immediate reopen, conflict duplicate, failure retry,
// Item 1 (mid-flight edits preserve recipe/mode and follow server titles), Item 2 (lazy performSpecialSave),
// Item 3 (non-blocking sources + reloadSources + stale discard), Item 5 & 6 (analyzing/analyzed empty-draft protection).

@MainActor
private func runSeriesDraftSessionChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    // A1: Open StudioSeriesEditorView, edit trim_intro cut, immediately close window -> server receives updated cut
    stub.resetSeries()
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let req = StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11], projectID: nil, title: "雾港")
        let view = StudioSeriesEditorView(request: req) {}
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
            if let d = appState.activeStudioSession as? StudioDraftSession, !d.isOpening && !d.isLoadingSources { break }
        }
        guard let draft = appState.activeStudioSession as? StudioDraftSession, !draft.isOpening else {
            expect(false, "Suite A1: StudioSeriesEditorView opens trim_intro draft")
            win.close()
            return
        }
        expect(draft.sources.count == 2 && draft.project?.id == 20,
               "Suite A1: loaded 2 sources for trim_intro project 20 (sources=\(draft.sources.count))")

        let backPt = NSPoint(x: 106, y: win.frame.height - 27)
        expect(hosting.hitTest(backPt) != nil, "Suite A1: StudioSeriesEditorView top-bar Back button receives hitTest")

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
               "Suite A3 (conflict duplicate): saved 82000 into dup 120 without overwriting 20")
        expect(stub.dup120SubmittedTitle == "", "Suite A3: saving the duplicate leaves its server-assigned title intact")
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
               "Suite A4 (failure retry): prompted once and saved 71000 on retry")
    }

    func waitForSemaphore(_ semaphore: DispatchSemaphore, timeout: TimeInterval = 2.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if semaphore.wait(timeout: .now()) == .success {
                return true
            }
            pumpRunLoop(0.01)
        }
        return semaphore.wait(timeout: .now()) == .success
    }

    // A5: Removing an episode changes the default title while another edit is pending.
    let originalTitle = "去片头：雾港 第1集 等 2 个"
    let updatedTitle = "去片头：雾港 第1集 等 1 个"
    stub.resetSeries()
    stub.seriesTitle = originalTitle
    stub.blockFirstSeriesPut = true
    do {
        let api = APIClient(profile: profile)
        let draft = StudioDraftSession()
        draft.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11]), api: api, loadSources: false)
        let openDeadline = Date().addingTimeInterval(2.0)
        while Date() < openDeadline && draft.isOpening { pumpRunLoop(0.02) }

        var displayedTitles: [String] = []
        draft.onProjectUpdated = { [weak draft] _ in
            if let draft { displayedTitles.append(draft.displayTitle) }
        }

        // First edit triggers PUT #1 (which blocks on semaphore)
        draft.updateRecipe { recipe in
            recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
            recipe.trimIntro?.items.removeLast()
            recipe.trimIntro?.items[0].cuts?[0].endMS = 55_000
        }
        Task { @MainActor in _ = await draft.flushSavesNow() }

        // Wait until PUT #1 has actually entered the server handler (pumping RunLoop so MainActor Task executes)
        let entered = waitForSemaphore(stub.firstSeriesPutEntered, timeout: 2.0)
        expect(entered, "Suite A5 (Item 1): PUT #1 reached stub server and is blocked in flight")

        // Edit the remaining episode and mode before the first response arrives.
        draft.updateRecipe { recipe in
            recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
            recipe.trimIntro?.items[0].cuts?[0].endMS = 77_000
        }
        draft.updateMode(VideoEditMode.fast)
        stub.firstSeriesPutRelease.signal()

        let drainDeadline = Date().addingTimeInterval(3.0)
        while Date() < drainDeadline && (stub.seriesRecordedPuts.count < 2 || draft.saveState != .saved) {
            pumpRunLoop(0.03)
        }
        expect(stub.seriesRecordedPuts.count == 2,
               "Suite A5 (Item 1): sent 2 serial PUTs (got \(stub.seriesRecordedPuts.count))")
        if stub.seriesRecordedPuts.count >= 2 {
            let put2 = stub.seriesRecordedPuts[1]
            expect(stub.seriesRecordedPuts.map(\.title) == ["", ""],
                   "Suite A5: both PUTs leave titles to the server, got \(stub.seriesRecordedPuts.map(\.title))")
            expect(put2.introEndMS == 77_000 && put2.mode == VideoEditMode.fast && put2.itemCount == 1,
                   "Suite A5: second PUT carries the newer recipe and mode")
        }
        expect(displayedTitles == [updatedTitle, updatedTitle],
               "Suite A5: title follows both responses, even while dirty, got \(displayedTitles)")
        expect(draft.recipe.trimIntro?.items[0].cuts?[0].endMS == 77_000 &&
               draft.mode == VideoEditMode.fast && draft.displayTitle == updatedTitle &&
               draft.saveState == .saved && draft.serverRevision == 3,
               "Suite A5: final state has latest recipe, mode and server title")
        draft.shutdownImmediately()
    }

    // A5b: PUT committed the removal and changed the title, but returned a timeout.
    stub.resetSeries()
    stub.seriesTitle = originalTitle
    stub.timeoutAfterFirstSeriesPut = true
    do {
        let api = APIClient(profile: profile)
        let draft = StudioDraftSession()
        draft.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11]), api: api, loadSources: false)
        let openDeadline = Date().addingTimeInterval(2.0)
        while Date() < openDeadline && draft.isOpening { pumpRunLoop(0.02) }

        draft.updateRecipe { recipe in recipe.trimIntro?.items.removeLast() }
        var flushed: Bool?
        Task { @MainActor in flushed = await draft.flushSavesNow() }
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline && flushed == nil { pumpRunLoop(0.02) }
        expect(flushed == true && draft.saveState == .saved && draft.saveCoordinator.lastFailure == nil,
               "Suite A5b: committed PUT reconciles without conflict, got \(draft.saveState)")
        expect(stub.seriesPutCount == 1 && draft.serverRevision == 2 &&
               draft.displayTitle == updatedTitle && draft.recipe.trimIntro?.items.count == 1,
               "Suite A5b: timeout refreshes server title and revision without retrying PUT")
        draft.shutdownImmediately()
    }

    // A6 (Item 2): performSpecialSave evaluates recipeProvider AFTER waiting for in-flight PUT #1
    stub.resetSeries()
    stub.blockFirstSeriesPut = true
    do {
        let api = APIClient(profile: profile)
        let draft = StudioDraftSession()
        draft.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11]), api: api, loadSources: false)
        let openDeadline = Date().addingTimeInterval(2.0)
        while Date() < openDeadline && draft.isOpening { pumpRunLoop(0.02) }

        draft.updateRecipe { recipe in
            recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
            recipe.trimIntro?.items[0].cuts?[0].endMS = 51_000
        }
        Task { @MainActor in _ = await draft.flushSavesNow() }
        expect(waitForSemaphore(stub.firstSeriesPutEntered, timeout: 2.0),
               "Suite A6 (Item 2): PUT #1 blocked in flight")

        // Queue performSpecialSave while PUT #1 is still in flight
        var specialSaveDone = false
        Task { @MainActor in
            _ = await draft.performSpecialSave(recipeProvider: { draft.recipe })
            specialSaveDone = true
        }
        pumpRunLoop(0.04)

        // Mutate recipe while performSpecialSave is waiting for PUT #1
        draft.updateRecipe { recipe in
            recipe.trimIntro?.items[0].cuts?[0].status = VideoEditCutStatus.manual
            recipe.trimIntro?.items[0].cuts?[0].endMS = 88_000
        }
        stub.firstSeriesPutRelease.signal()

        let waitDone = Date().addingTimeInterval(3.0)
        while Date() < waitDone && !specialSaveDone { pumpRunLoop(0.03) }
        expect(specialSaveDone, "Suite A6 (Item 2): performSpecialSave completed")
        expect(stub.seriesIntroEndMS == 88_000 && draft.recipe.trimIntro?.items[0].cuts?[0].endMS == 88_000,
               "Suite A6 (Item 2): performSpecialSave assembled recipe AFTER wait and persisted 88000 (server=\(stub.seriesIntroEndMS))")
        draft.shutdownImmediately()
    }

    // A7 (Item 3): Non-blocking sources load, error doesn't block open, reloadSources() discards stale response
    stub.resetSeries()
    stub.sourcesBlockFirstCall = true
    stub.sourcesFailFirstCall = true
    stub.sourcesSecondDelayMS = 220
    stub.sourcesSecondReturnsStaleID = 999
    do {
        let api = APIClient(profile: profile)
        let draft = StudioDraftSession()
        draft.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [10, 11]), api: api, loadSources: true)

        // Project MUST become ready IMMEDIATELY while sources call #1 is still blocked!
        let openDeadline = Date().addingTimeInterval(2.0)
        while Date() < openDeadline && draft.isOpening { pumpRunLoop(0.02) }
        expect(!draft.isOpening && draft.openError == nil && draft.project?.id == 20,
               "Suite A7 (Item 3): project opens immediately without waiting for slow /sources")
        expect(waitForSemaphore(stub.sourcesFirstEntered, timeout: 2.0),
               "Suite A7 (Item 3): /sources call #1 started in background")
        expect(draft.isLoadingSources, "Suite A7 (Item 3): isLoadingSources is true while /sources is in flight")

        // Release call #1 -> fails with 500; project stays open and sourcesError is reported
        stub.sourcesFirstRelease.signal()
        let failDeadline = Date().addingTimeInterval(2.0)
        while Date() < failDeadline && draft.isLoadingSources { pumpRunLoop(0.02) }
        expect(draft.openError == nil && draft.sourcesError != nil && !draft.isLoadingSources,
               "Suite A7 (Item 3): /sources failure sets sourcesError without failing project open")

        // Trigger slow stale reload (#2, 220ms -> [999]), then quickly trigger fresh reload (#3, 0ms -> [10, 11])
        draft.reloadSources()
        pumpRunLoop(0.04)
        draft.reloadSources()

        let reloadDeadline = Date().addingTimeInterval(2.0)
        while Date() < reloadDeadline && (draft.isLoadingSources || draft.sources.isEmpty) { pumpRunLoop(0.02) }
        pumpRunLoop(0.28) // wait past slow call #2 to prove it never overwrites call #3!
        expect(draft.sources.map(\.videoID) == [10, 11] && draft.sourcesError == nil,
               "Suite A7 (Item 3): reloadSources succeeded and slow stale response [999] did NOT overwrite [10, 11] (got \(draft.sources.map(\.videoID)))")
        draft.shutdownImmediately()
    }

    // A8 (Items 5 & 6): Newly created draft that is analyzing or has analysis is NOT auto-deleted and NOT cancelled on close
    stub.resetSeries()
    do {
        let api = APIClient(profile: profile)
        // Project 21: created=true, status=analyzing
        let analyzingDraft = StudioDraftSession()
        analyzingDraft.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [21, 22]), api: api, loadSources: false)
        let d1 = Date().addingTimeInterval(2.0)
        while Date() < d1 && analyzingDraft.isOpening { pumpRunLoop(0.02) }
        expect(!analyzingDraft.isUntouchedEmptyDraft, "Suite A8 (Item 5): created + analyzing draft is NOT an empty draft")
        var closed1 = false
        analyzingDraft.closeCleanly { closed1 = true }
        let c1 = Date().addingTimeInterval(1.5)
        while Date() < c1 && !closed1 { pumpRunLoop(0.02) }
        expect(closed1 && !stub.deletedProjectIDs.contains(21) && !stub.cancelledProjectIDs.contains(21),
               "Suite A8 (Items 5 & 6): leaving analyzing series draft neither deletes nor cancels it (deleted=\(stub.deletedProjectIDs), cancelled=\(stub.cancelledProjectIDs))")

        // Project 22: created=true, status=draft, analysis != nil
        let analyzedDraft = StudioDraftSession()
        analyzedDraft.open(request: StudioEditorRequest(kind: .trimIntro, videoIDs: [22, 23]), api: api, loadSources: false)
        let d2 = Date().addingTimeInterval(2.0)
        while Date() < d2 && analyzedDraft.isOpening { pumpRunLoop(0.02) }
        expect(!analyzedDraft.isUntouchedEmptyDraft, "Suite A8 (Item 5): created + analyzed draft is NOT an empty draft")
        var closed2 = false
        analyzedDraft.closeCleanly { closed2 = true }
        let c2 = Date().addingTimeInterval(1.5)
        while Date() < c2 && !closed2 { pumpRunLoop(0.02) }
        expect(closed2 && !stub.deletedProjectIDs.contains(22),
               "Suite A8 (Item 5): leaving analyzed draft does NOT delete project 22 (deleted=\(stub.deletedProjectIDs))")
    }
}

// MARK: - Suite B: StudioSourceCleanupSheet Real Clicks (Gate + Output Existence Verification + Merge Dedup)

@MainActor
private func runSourceCleanupSheetChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    // B1: Partial trim_intro (301->901 OK, 302->902 404 missing output, 303->903 500 check error; 304 failed episode excluded)
    stub.resetTrashAndQueue()
    stub.videoDetailStatusOverrides = [902: 404, 903: 500]

    do {
        let api = APIClient(profile: profile)
        var didTrashCount = 0
        let sheet = StudioSourceCleanupSheet(
            projectID: 50,
            projectTitle: "雾港 整季",
            api: api,
            onDidTrashAny: { didTrashCount += 1 },
            onDismiss: {}
        )
        .frame(width: 560, height: 540)

        let hosting = FirstMouseHostingView(rootView: sheet)
        let win = makeStrictStudioWindow(width: 560, height: 540)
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
            if btns.inScroll.count == 3 && btns.outsideScroll.count >= 3 {
                break
            }
        }

        let initialButtons = findButtonFrames(in: hosting)
        expect(initialButtons.inScroll.count == 3,
               "Suite B1: partial project renders exactly 3 completed source rows (excludes failed E04; got \(initialButtons.inScroll.count))")
        let gateRect = initialButtons.outsideScroll.first(where: { $0.width > 300 })
        let trashBtnRect = initialButtons.outsideScroll
            .filter { $0.width <= 300 }
            .max(by: { $0.maxX < $1.maxX })
        expect(gateRect != nil && trashBtnRect != nil, "Suite B1: gate checkbox and trash button are mounted")

        // Clicking trash BEFORE checking review gate MUST NOT call detail or trash APIs
        if let trashBtnRect {
            sendClick(in: win, atWindowPoint: NSPoint(x: trashBtnRect.midX, y: trashBtnRect.midY))
            pumpRunLoop(0.15)
            expect(stub.trashedCalls.isEmpty && stub.videoDetailCallCounts.isEmpty,
                   "Suite B1: trash button blocked before review gate is checked")
        }

        if let gateRect, let trashBtnRect {
            sendClick(in: win, atWindowPoint: NSPoint(x: gateRect.midX, y: gateRect.midY))
            pumpRunLoop(0.1)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            sendClick(in: win, atWindowPoint: NSPoint(x: trashBtnRect.midX, y: trashBtnRect.midY))

            let waitDeadline = Date().addingTimeInterval(3.0)
            while Date() < waitDeadline && (stub.videoDetailCallCounts[903] ?? 0) == 0 {
                pumpRunLoop(0.05)
            }
            pumpRunLoop(0.2)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
        }

        expect(stub.trashedCalls.count == 1,
               "Suite B1 (Item 7): ONLY video 301 (whose output 901 exists) was trashed (got \(stub.trashedCalls.count))")
        expect(stub.trashedCalls.contains { $0.videoID == 301 && $0.deleteFile && $0.sourceVersion == "sv301" },
               "Suite B1 (Item 7): video 301 trashed with delete_file=true and source_version=sv301")
        expect(!stub.trashedCalls.contains { $0.videoID == 302 },
               "Suite B1 (Item 7): video 302 (output 902 returned 404) was NOT trashed")
        expect(!stub.trashedCalls.contains { $0.videoID == 303 },
               "Suite B1 (Item 7): video 303 (output 903 returned 500) was NOT trashed")
        expect(!stub.trashedCalls.contains { $0.videoID == 304 },
               "Suite B1: failed episode 304 was never included")
        expect(didTrashCount == 1, "Suite B1: onDidTrashAny invoked for succeeded item")

        let afterButtons = findButtonFrames(in: hosting)
        expect(afterButtons.inScroll.count == 2,
               "Suite B1 (Item 7): 301 removed while 302 (404 output) & 303 (500 check error) stay in list (rows=\(afterButtons.inScroll.count))")

        win.contentView = nil
        win.close()
    }

    // B2 (Item 7): Merge project 55 with 3 sources sharing output_video_id=955 checks output 955 ONLY ONCE
    stub.resetTrashAndQueue()
    do {
        let api = APIClient(profile: profile)
        let sheet = StudioSourceCleanupSheet(
            projectID: 55,
            projectTitle: "旅行合并",
            api: api,
            onDidTrashAny: {},
            onDismiss: {}
        )
        .frame(width: 560, height: 540)

        let hosting = FirstMouseHostingView(rootView: sheet)
        let win = makeStrictStudioWindow(width: 560, height: 540)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        let d = Date().addingTimeInterval(3.0)
        while Date() < d {
            pumpRunLoop(0.05)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            let btns = findButtonFrames(in: hosting)
            if btns.inScroll.count == 3 && btns.outsideScroll.count >= 3 { break }
        }

        let btns = findButtonFrames(in: hosting)
        if let gateRect = btns.outsideScroll.first(where: { $0.width > 300 }),
           let trashRect = btns.outsideScroll.filter({ $0.width <= 300 }).max(by: { $0.maxX < $1.maxX }) {
            sendClick(in: win, atWindowPoint: NSPoint(x: gateRect.midX, y: gateRect.midY))
            pumpRunLoop(0.08)
            sendClick(in: win, atWindowPoint: NSPoint(x: trashRect.midX, y: trashRect.midY))
            let waitDone = Date().addingTimeInterval(3.0)
            while Date() < waitDone && stub.trashedCalls.count < 3 { pumpRunLoop(0.05) }
        }

        expect(stub.videoDetailCallCounts[955] == 1,
               "Suite B2 (Item 7): merge project checks shared output 955 EXACTLY ONCE for 3 sources (calls=\(stub.videoDetailCallCounts[955] ?? 0))")
        expect(stub.trashedCalls.map(\.videoID) == [311, 312, 313],
               "Suite B2 (Item 7): all 3 merge sources trashed after single output check (trashed=\(stub.trashedCalls.map(\.videoID)))")

        win.contentView = nil
        win.close()
    }
}

// MARK: - Suite C (Item 4): StudioCommonExportSheet Real Click on 200 Real-Format Backend Warnings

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
        groupWarningsByCode: true,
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

    // 200 per-episode `《雾港 E1..200.mkv》的杜比视界元数据无法保留` warnings collapse into:
    // 1 checkbox button (topmost/widest in scroll) + 1 expand-details button (below it) = 2 buttons total (NOT 200!)
    let exportButtons = findButtonFrames(in: hosting)
    expect(exportButtons.inScroll.count == 2,
           "Suite C (Item 4): 200 real per-episode dolby_vision warnings collapse into 1 checkbox + 1 expand toggle (got \(exportButtons.inScroll.count))")
    let mergedWarnRect = exportButtons.inScroll.max(by: { $0.midY < $1.midY })
    let exportBtnRect = exportButtons.outsideScroll.max(by: { $0.maxX < $1.maxX })
    expect(mergedWarnRect != nil && exportBtnRect != nil, "Suite C: merged warning checkbox and Export button locatable")

    if let exportBtnRect {
        sendClick(in: win, atWindowPoint: NSPoint(x: exportBtnRect.midX, y: exportBtnRect.midY))
        pumpRunLoop(0.15)
        expect(stub.queueCallCount == 0, "Suite C: Export disabled before checking merged warning")
    }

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

    expect(stub.queueCallCount == 1, "Suite C (Item 4): POST /queue called once after checking merged dolby_vision warning")
    expect(stub.lastAcknowledgedWarnings.count == 200,
           "Suite C (Item 4): submitted ALL 200 acknowledged_warnings keys (got \(stub.lastAcknowledgedWarnings.count))")
    expect(stub.lastAcknowledgedWarnings.first == "dolby_vision:1" && stub.lastAcknowledgedWarnings.last == "dolby_vision:200",
           "Suite C (Item 4): keys span dolby_vision:1 through dolby_vision:200")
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
    expect(warns.count == 2, "Suite D: equal-or-lower resolution AND large duration difference both produce non-blocking warnings")
}

// MARK: - Suite E (Item 8): StudioHDPickerSheet Unified Search Task (Typing During Slow Initial Load)

@MainActor
private func runHDPickerSearchRaceChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    stub.resetPickerAndDiscovery()
    stub.slowQueryKeyword = "长夜"
    stub.slowQueryDelayMS = 320

    let appState = AppState()
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    let longVideo = VideoCard(id: 1, title: "长夜", duration: 7200, width: 1280, height: 720)
    let sheet = StudioHDPickerSheet(
        longVideo: longVideo,
        onSelectHD: { _ in },
        onCancel: {}
    )
    .environment(appState)
    .frame(width: 580, height: 520)

    let hosting = FirstMouseHostingView(rootView: sheet)
    let win = makeStrictStudioWindow(width: 580, height: 520)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.06) // Initial "长夜" query is now in flight (delayed 320ms)

    let searchField = findFirstTextField(in: hosting)
    expect(searchField != nil, "Suite E (Item 8): search NSTextField is mounted")
    if let tf = searchField {
        tf.stringValue = "晴天"
        // Notify SwiftUI TextField binding while slow initial query is still in flight
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: tf)
        tf.sendAction(tf.action, to: tf.target)
    }

    // Wait past debounce (240ms) + slow initial query (320ms)
    let deadline = Date().addingTimeInterval(1.5)
    while Date() < deadline && !stub.queryKeywordsReceived.contains("晴天") {
        pumpRunLoop(0.05)
    }
    pumpRunLoop(0.45)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    expect(stub.queryKeywordsReceived.contains("晴天"),
           "Suite E (Item 8): query typed during slow initial load was NOT dropped (received=\(stub.queryKeywordsReceived))")
    // "晴天" returns 1 candidate; slow "长夜" returns 2 candidates -> scroll view must show 1 row, proving slow initial response did not overwrite!
    let btns = findButtonFrames(in: hosting)
    expect(btns.inScroll.count == 1,
           "Suite E (Item 8): slow initial '长夜' (2 rows) did NOT overwrite newer '晴天' (1 row) (got \(btns.inScroll.count))")

    win.contentView = nil
    win.close()
}

// MARK: - Suite F (Item 9): StudioMergeDiscoverySection Close/Reopen While Loading Resets & Reloads

@MainActor
private func runMergeDiscoveryReopenChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    stub.resetPickerAndDiscovery()
    stub.discoverFirstDelayMS = 280

    let api = APIClient(profile: profile)
    let hosting = FirstMouseHostingView(
        rootView: StudioMergeDiscoverySection(api: api, onDraftsCreated: { _ in })
            .frame(width: 720, height: 320)
    )

    let win1 = makeStrictStudioWindow(width: 720, height: 320)
    win1.contentView = hosting
    hosting.frame = win1.contentView!.bounds
    win1.orderBack(nil)
    win1.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    pumpRunLoop(0.08)

    // Click the collapsed header button ("可以合并的短视频") to expand & start slow discover #1
    let collapsedButtons = findButtonFrames(in: hosting)
    expect(collapsedButtons.outsideScroll.count == 1,
           "Suite F (Item 9): merge discovery starts collapsed with 1 header toggle button (got \(collapsedButtons.outsideScroll.count))")
    if let headerRect = collapsedButtons.outsideScroll.first {
        sendClick(in: win1, atWindowPoint: NSPoint(x: headerRect.midX, y: headerRect.midY))
    }
    pumpRunLoop(0.06) // discover #1 is in flight (280ms delay)

    // Simulate single-Window close (detaches SAME hosting view -> onDisappear cancels task & resets isLoading)
    win1.contentView = nil
    win1.close()
    pumpRunLoop(0.04)

    // Reopen SAME hosting view in win2 -> onAppear sees isExpanded == true and reloads cleanly
    let win2 = makeStrictStudioWindow(width: 720, height: 320)
    win2.contentView = hosting
    hosting.frame = win2.contentView!.bounds
    win2.orderBack(nil)
    win2.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let waitReload = Date().addingTimeInterval(2.5)
    while Date() < waitReload {
        pumpRunLoop(0.05)
        win2.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        // When expanded & loaded: header(1) + 5 duration chips + refresh(1) + 1 directory "查看分组…" = 8 buttons
        if stub.discoverCallCount >= 2 && findButtonFrames(in: hosting).outsideScroll.count >= 8 {
            break
        }
    }

    let finalButtons = findButtonFrames(in: hosting)
    expect(stub.discoverCallCount >= 2,
           "Suite F (Item 9): reopening expanded discovery section triggered reload (calls=\(stub.discoverCallCount))")
    expect(finalButtons.outsideScroll.count >= 8,
           "Suite F (Item 9): discovery section is NOT stuck in loading and rendered directory row button (buttons=\(finalButtons.outsideScroll.count))")

    win2.contentView = nil
    win2.close()
}

// MARK: - Suite G (Review Item 1): VideoPosterCard Click Resolution & Real NSWindow Mouse Events

@MainActor
private func runPosterCardMultiSelectClickChecks(profile: ServerProfile) {
    let video = VideoCard(id: 101, title: "雾港", duration: 3600, width: 1920, height: 1080)

    // Pure play-overlay & card click decision checks (without relaxing @State private var isHovered)
    expect(
        VideoPosterCard.resolvePlayOverlayClick(
            isSelectionMode: false, isSelected: false, hasSelectHandler: true, modifierFlags: .command
        ) == .select(.command),
        "Suite G (Item 1): ⌘-click on hover play button resolves to .select(.command), NOT .play"
    )
    expect(
        VideoPosterCard.resolvePlayOverlayClick(
            isSelectionMode: false, isSelected: false, hasSelectHandler: true, modifierFlags: .shift
        ) == .select(.shift),
        "Suite G (Item 1): ⇧-click on hover play button resolves to .select(.shift), NOT .play"
    )
    expect(
        VideoPosterCard.resolvePlayOverlayClick(
            isSelectionMode: false, isSelected: false, hasSelectHandler: true, modifierFlags: []
        ) == .play,
        "Suite G (Item 1): plain click on hover play button with nothing selected resolves to .play"
    )
    expect(
        VideoPosterCard.resolvePlayOverlayClick(
            isSelectionMode: true, isSelected: false, hasSelectHandler: true, modifierFlags: []
        ) == .select(.none),
        "Suite G (Item 1): plain click in selection mode resolves to .select(.none)"
    )
    expect(
        VideoPosterCard.resolvePlayOverlayClick(
            isSelectionMode: false, isSelected: true, hasSelectHandler: true, modifierFlags: []
        ) == .select(.none),
        "Suite G (Item 1): plain click on already-selected card resolves to .select(.none)"
    )
    expect(
        VideoPosterCard.resolvePlayOverlayClick(
            isSelectionMode: false, isSelected: false, hasSelectHandler: false, modifierFlags: .command
        ) == .play,
        "Suite G (Item 1): ⌘-click when multi-select is disabled keeps .play behavior"
    )

    // CinemaMetaBadge (highlighted=false): text & border MUST remain identical and light in both Light (.aqua) and Dark (.darkAqua)
    do {
        func resolveRGBA(_ color: Color, appearanceName: NSAppearance.Name) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
            guard let app = NSAppearance(named: appearanceName) else { return nil }
            var result: (CGFloat, CGFloat, CGFloat, CGFloat)?
            app.performAsCurrentDrawingAppearance {
                if let resolved = NSColor(color).usingColorSpace(.sRGB) {
                    result = (resolved.redComponent, resolved.greenComponent, resolved.blueComponent, resolved.alphaComponent)
                }
            }
            return result
        }

        let textLight = resolveRGBA(CinemaMetaBadge.textColor(highlighted: false), appearanceName: .aqua)
        let textDark = resolveRGBA(CinemaMetaBadge.textColor(highlighted: false), appearanceName: .darkAqua)
        if let tl = textLight, let td = textDark {
            let same = abs(tl.r - td.r) < 0.01 && abs(tl.g - td.g) < 0.01 && abs(tl.b - td.b) < 0.01 && abs(tl.a - td.a) < 0.01
            let isLight = tl.r > 0.85 && tl.g > 0.85 && tl.b > 0.85 && tl.a > 0.85
            expect(same && isLight,
                   "Suite G (CinemaMetaBadge): non-highlighted text color is identical & light in Light/Dark (light=\(tl), dark=\(td))")
        } else {
            expect(false, "Suite G (CinemaMetaBadge): resolved text color in Light and Dark appearances")
        }

        let borderLight = resolveRGBA(CinemaMetaBadge.borderColor(highlighted: false), appearanceName: .aqua)
        let borderDark = resolveRGBA(CinemaMetaBadge.borderColor(highlighted: false), appearanceName: .darkAqua)
        if let bl = borderLight, let bd = borderDark {
            let same = abs(bl.r - bd.r) < 0.01 && abs(bl.g - bd.g) < 0.01 && abs(bl.b - bd.b) < 0.01 && abs(bl.a - bd.a) < 0.01
            let isLight = bl.r > 0.85 && bl.g > 0.85 && bl.b > 0.85 && bl.a > 0.05
            expect(same && isLight,
                   "Suite G (CinemaMetaBadge): non-highlighted border color is identical & light in Light/Dark (light=\(bl), dark=\(bd))")
        } else {
            expect(false, "Suite G (CinemaMetaBadge): resolved border color in Light and Dark appearances")
        }
    }

    // Real NSWindow + NSApp.postEvent/nextEvent mouse clicks on VideoPosterCard (unmodified @State private isHovered)
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        var selectedModifiers: [LibrarySelectionModifier] = []
        var openedDetailCount = 0

        let card = VideoPosterCard(
            video: video,
            landscape: true,
            isSelectionMode: false,
            isSelected: false,
            onSelectClick: { mod in selectedModifiers.append(mod) },
            onOpenDetail: { openedDetailCount += 1 }
        )
        .environment(appState)
        .frame(width: 280)
        .padding(24)

        let hosting = FirstMouseHostingView(rootView: card)
        let win = makeStrictStudioWindow(width: 340, height: 300)
        win.acceptsMouseMovedEvents = true
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.08)

        let posterCenter = NSPoint(x: 170, y: 165)

        // ⌘-click on poster center -> MUST select with .command, MUST NOT play or open detail
        sendClick(in: win, atWindowPoint: posterCenter, modifiers: .command, viaApp: true)
        expect(appState.playedVideoIDs.isEmpty && openedDetailCount == 0 && selectedModifiers == [.command],
               "Suite G (Item 1): real NSWindow ⌘-click selects (played=\(appState.playedVideoIDs), detail=\(openedDetailCount), selected=\(selectedModifiers))")

        // ⇧-click on poster center -> MUST select with .shift, MUST NOT play or open detail
        sendClick(in: win, atWindowPoint: posterCenter, modifiers: .shift, viaApp: true)
        expect(appState.playedVideoIDs.isEmpty && openedDetailCount == 0 && selectedModifiers == [.command, .shift],
               "Suite G (Item 1): real NSWindow ⇧-click selects (played=\(appState.playedVideoIDs), detail=\(openedDetailCount), selected=\(selectedModifiers))")

        // Plain click (no modifiers, not selecting) -> opens detail as before
        sendClick(in: win, atWindowPoint: posterCenter, modifiers: [], viaApp: true)
        expect(appState.playedVideoIDs.isEmpty && openedDetailCount == 1,
               "Suite G (Item 1): real NSWindow plain click outside play button opens detail (detail=\(openedDetailCount))")

        win.contentView = nil
        win.close()
    }

    // Case 2: Already in selection mode -> plain click anywhere selects without playing.
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        var selectedModifiers: [LibrarySelectionModifier] = []

        let card = VideoPosterCard(
            video: video,
            landscape: true,
            isSelectionMode: true,
            isSelected: false,
            onSelectClick: { mod in selectedModifiers.append(mod) },
            onOpenDetail: {}
        )
        .environment(appState)
        .frame(width: 280)
        .padding(24)

        let hosting = FirstMouseHostingView(rootView: card)
        let win = makeStrictStudioWindow(width: 340, height: 300)
        win.acceptsMouseMovedEvents = true
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.06)

        let posterCenter = NSPoint(x: 170, y: 165)
        sendClick(in: win, atWindowPoint: posterCenter, modifiers: [], viaApp: true)
        expect(appState.playedVideoIDs.isEmpty && selectedModifiers == [.none],
               "Suite G (Item 1): plain click anywhere in selection mode selects without playing (played=\(appState.playedVideoIDs), selected=\(selectedModifiers))")

        win.contentView = nil
        win.close()
    }
}

// MARK: - Suite H (Review Item 2): HD Picker Auto-Prefill Fallback & Verbatim Manual Search

@MainActor
private func runHDPickerPrefillFallbackChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    stub.resetPickerAndDiscovery()

    let appState = AppState()
    appState.activeProfile = profile
    appState.api = APIClient(profile: profile)

    let longVideo = VideoCard(id: 1, title: "长夜 加长版 (720p)", duration: 7200, width: 1280, height: 720)
    let sheet = StudioHDPickerSheet(
        longVideo: longVideo,
        onSelectHD: { _ in },
        onCancel: {}
    )
    .environment(appState)
    .frame(width: 580, height: 520)

    let hosting = FirstMouseHostingView(rootView: sheet)
    let win = makeStrictStudioWindow(width: 580, height: 520)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let deadline = Date().addingTimeInterval(2.0)
    while Date() < deadline && !stub.queryKeywordsReceived.contains("长夜") {
        pumpRunLoop(0.04)
    }
    pumpRunLoop(0.12)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let searchField = findFirstTextField(in: hosting)
    expect(stub.queryKeywordsReceived == ["长夜 加长版 (720p)", "长夜 加长版", "长夜"],
           "Suite H (Item 2): prefill progressively stripped trailing words until non-self hit (received=\(stub.queryKeywordsReceived))")
    expect(searchField?.stringValue == "长夜",
           "Suite H (Item 2): search field shows actual fallback keyword '长夜' (got '\(searchField?.stringValue ?? "nil")')")
    expect(findButtonFrames(in: hosting).inScroll.count == 2,
           "Suite H (Item 2): fallback query loaded 2 HD candidates (got \(findButtonFrames(in: hosting).inScroll.count))")

    // Pure fallback query generation checks (spaces, dots, underscores, parens, CJK brackets, single word)
    expect(
        StudioHDPickerLogic.prefillSearchFallbackQueries(for: "影片 加长版") == ["影片 加长版", "影片"],
        "Suite H (Item 2): splits space-separated title"
    )
    expect(
        StudioHDPickerLogic.prefillSearchFallbackQueries(for: "长夜.2024.1080p") == ["长夜.2024.1080p", "长夜.2024", "长夜"],
        "Suite H (Item 2): splits dot-separated title"
    )
    expect(
        StudioHDPickerLogic.prefillSearchFallbackQueries(for: "长夜_导演剪辑版_720p") == ["长夜_导演剪辑版_720p", "长夜_导演剪辑版", "长夜"],
        "Suite H (Item 2): splits underscore-separated title"
    )
    expect(
        StudioHDPickerLogic.prefillSearchFallbackQueries(for: "《长夜》（加长版）") == ["《长夜》（加长版）", "《长夜》", "长夜"],
        "Suite H (Item 2): strips CJK brackets progressively down to first word"
    )
    expect(
        StudioHDPickerLogic.prefillSearchFallbackQueries(for: "长夜") == ["长夜"],
        "Suite H (Item 2): single-word title stays as single query"
    )

    // Manual input MUST be searched verbatim without fallback stripping!
    stub.resetPickerAndDiscovery()
    if let tf = searchField {
        tf.stringValue = "不存在 蓝光版"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: tf)
        tf.sendAction(tf.action, to: tf.target)
    }
    let manualDeadline = Date().addingTimeInterval(1.2)
    while Date() < manualDeadline && !stub.queryKeywordsReceived.contains("不存在 蓝光版") {
        pumpRunLoop(0.04)
    }
    pumpRunLoop(0.25)
    expect(Set(stub.queryKeywordsReceived) == ["不存在 蓝光版"] && !stub.queryKeywordsReceived.contains("不存在"),
           "Suite H (Item 2): manual query '不存在 蓝光版' searched verbatim without stripping to '不存在' (received=\(stub.queryKeywordsReceived))")

    win.contentView = nil
    win.close()
}

// MARK: - Suite I (Review Item 3): Merge Preview Group Frame Rate & Expandable File Names

@MainActor
private func runMergePreviewGroupDetailChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    let api = APIClient(profile: profile)
    let dirJSON = """
    {"dir_id":"dir_1","name":"北海道短片","video_count":6,"total_duration_seconds":140,"total_size_bytes":69000000,"landscape_count":6,"portrait_count":0,"square_count":0,"unknown_orientation_count":0}
    """
    guard let dir = try? JSONDecoder().decode(MergeDirectory.self, from: Data(dirJSON.utf8)) else {
        expect(false, "Suite I (Item 3): decode MergeDirectory fixture")
        return
    }
    let sheet = StudioMergePreviewSheet(
        directory: dir,
        maxDurationSeconds: 60,
        api: api,
        onCreated: { _ in },
        onDismiss: {}
    )
    .frame(width: 580, height: 540)

    let hosting = FirstMouseHostingView(rootView: sheet)
    let win = makeStrictStudioWindow(width: 580, height: 540)
    win.contentView = hosting
    hosting.frame = win.contentView!.bounds
    win.orderBack(nil)
    win.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()

    let deadline = Date().addingTimeInterval(2.0)
    while Date() < deadline && findButtonFrames(in: hosting).inScroll.isEmpty {
        pumpRunLoop(0.04)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
    }
    pumpRunLoop(0.08)

    // Pure formatting checks on real preview response: frame rate & ordered file names
    do {
        let previewJSON = """
        {
          "dir_id": "dir_1",
          "dir_name": "北海道短片",
          "sort_by": "natural",
          "descending": false,
          "group_mode": "auto_spec",
          "clips": [
            {"video_id": 101, "name": "clip_25fps_01.mov", "duration_seconds": 30, "size_bytes": 10000000, "width": 1920, "height": 1080, "display_width": 1920, "display_height": 1080, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "25/1", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_25fps_01"},
            {"video_id": 102, "name": "clip_25fps_02.mov", "duration_seconds": 35, "size_bytes": 12000000, "width": 1920, "height": 1080, "display_width": 1920, "display_height": 1080, "rotation": 0, "orientation": "landscape", "codec": "h264", "frame_rate": "25/1", "hdr": false, "recorded_at": "", "mod_time": "", "chapter_title": "clip_25fps_02"}
          ],
          "groups": [
            {"group_key": "g25", "label": "横屏 SDR · 1920×1080", "suggested_title": "北海道短片 横屏 SDR · 1920×1080", "suggested_output_name": "1", "suggested_mode": "fast", "orientation": "landscape", "hdr": false, "width": 1920, "height": 1080, "frame_rate": "25/1", "video_ids": [102, 101], "total_duration_seconds": 65, "total_size_bytes": 22000000, "fast_eligible": true, "fast_ineligible_reason": ""},
            {"group_key": "g60", "label": "横屏 SDR · 1920×1080", "suggested_title": "北海道短片 横屏 SDR · 1920×1080", "suggested_output_name": "2", "suggested_mode": "fast", "orientation": "landscape", "hdr": false, "width": 1920, "height": 1080, "frame_rate": "60000/1001", "video_ids": [101], "total_duration_seconds": 30, "total_size_bytes": 10000000, "fast_eligible": true, "fast_ineligible_reason": ""},
            {"group_key": "gnofps", "label": "横屏 SDR · 1280×720", "suggested_title": "北海道短片 横屏 SDR · 1280×720", "suggested_output_name": "3", "suggested_mode": "precise", "orientation": "landscape", "hdr": false, "width": 1280, "height": 720, "frame_rate": "", "video_ids": [101], "total_duration_seconds": 30, "total_size_bytes": 10000000, "fast_eligible": false, "fast_ineligible_reason": ""}
          ],
          "ungrouped_video_ids": []
        }
        """
        if let decoded = try? JSONDecoder().decode(MergeDirectoryPreview.self, from: Data(previewJSON.utf8)) {
            let t25 = StudioMergePreviewFormatting.groupDisplayTitle(group: decoded.groups[0])
            let t60 = StudioMergePreviewFormatting.groupDisplayTitle(group: decoded.groups[1])
            let tNo = StudioMergePreviewFormatting.groupDisplayTitle(group: decoded.groups[2])
            expect(t25 == "北海道短片 横屏 SDR · 1920×1080 · 25 帧/秒",
                   "Suite I (Item 3): 25/1 formatted as '25 帧/秒' in group title (got '\(t25)')")
            expect(t60 == "北海道短片 横屏 SDR · 1920×1080 · 59.94 帧/秒",
                   "Suite I (Item 3): 60000/1001 formatted as '59.94 帧/秒' in group title (got '\(t60)')")
            expect(t25 != t60 && !t25.contains("25/1") && !t60.contains("60000/1001"),
                   "Suite I (Item 3): fps-only differing groups have distinct human-readable titles")
            expect(tNo == "北海道短片 横屏 SDR · 1280×720" && !tNo.contains("帧/秒"),
                   "Suite I (Item 3): empty frameRate omits fps suffix (got '\(tNo)')")
            let files = StudioMergePreviewFormatting.clipFileNames(for: decoded.groups[0], clips: decoded.clips)
            expect(files == ["clip_25fps_02.mov", "clip_25fps_01.mov"],
                   "Suite I (Item 3): clipFileNames resolves filenames in group.videoIDs order (got \(files))")

            // Subtitle deduplicates resolution when already present in title, and retains it when absent
            let subWithResInTitle = StudioMergePreviewFormatting.groupSubtitle(group: decoded.groups[0], displayTitle: t25)
            expect(!subWithResInTitle.contains("1920×1080") && subWithResInTitle.contains("2 段"),
                   "Suite I (Subtitle dedup): omits duplicate resolution when title already includes 1920×1080 (got '\(subWithResInTitle)')")
            let subWithoutResInTitle = StudioMergePreviewFormatting.groupSubtitle(group: decoded.groups[2], displayTitle: "北海道短片 全部一组")
            expect(subWithoutResInTitle.contains("1280×720") && subWithoutResInTitle.contains("1 段"),
                   "Suite I (Subtitle dedup): retains resolution when group title has no resolution (got '\(subWithoutResInTitle)')")
        } else {
            expect(false, "Suite I (Item 3): decode MergeDirectoryPreview fixture")
        }
    }

    // Offscreen NSWindow verification: 3 groups expose separate select + expand buttons (6 total),
    // and clicking expand on group 1 reveals its expanded file list (shifts group 2 down).
    let scrollButtonsBefore = findButtonFrames(in: hosting).inScroll.sorted {
        abs($0.midY - $1.midY) > 6 ? ($0.midY > $1.midY) : ($0.minX < $1.minX)
    }
    expect(scrollButtonsBefore.count == 6,
           "Suite I (Item 3): 3 groups expose 6 buttons (select + expand each, got \(scrollButtonsBefore.count))")
    let dividersBefore = findHorizontalDividerYPositions(in: hosting).count
    if scrollButtonsBefore.count >= 2 {
        let expandBtn = scrollButtonsBefore[1]
        sendClick(in: win, atWindowPoint: NSPoint(x: expandBtn.midX, y: expandBtn.midY))
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.08)
    }
    let dividersAfter = findHorizontalDividerYPositions(in: hosting).count
    expect(dividersAfter > dividersBefore,
           "Suite I (Item 3): clicking expand button expands group 1 file list (dividers \(dividersBefore) -> \(dividersAfter))")

    win.contentView = nil
    win.close()
}

// MARK: - Suite J & K (Review Items 4 & 6): StudioHubView Single Divider & HD Duplicate Draft Subtitles

@MainActor
private func runStudioHubLayoutAndSubtitleChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    // Suite J (Item 4): Completed project + MergeDiscoverySection with hasMore=false -> NO two adjacent dividers
    stub.hubProjectsJSON = """
    {"projects":[
      {"id":801,"kind":"crop","title":"雾港 成品","status":"completed","revision":2,"mode":"precise","item_count":1,"completed_count":1,"progress":1.0,"error_code":"","error_message":"","created_at":"2026-12-31T10:00:00+08:00","updated_at":"2026-12-31T10:05:00+08:00","video_ids":[10]}
    ]}
    """
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let hosting = FirstMouseHostingView(rootView: StudioHubView().environment(appState).frame(width: 900, height: 680))
        let win = makeStrictStudioWindow(width: 900, height: 680)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            pumpRunLoop(0.05)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            // Completed row renders 3 action buttons (播放 / 删除记录) + refresh + merge discovery header >= 4
            if findButtonFrames(in: hosting).inScroll.count >= 4 {
                break
            }
        }
        pumpRunLoop(0.08)

        expect(!StudioHubFormatting.shouldShowDividerBeforeMergeDiscovery(hasRenderedSection: true, hasMore: false),
               "Suite J (Item 4): omits extra divider before merge discovery when section already ended with divider")
        expect(StudioHubFormatting.shouldShowDividerBeforeMergeDiscovery(hasRenderedSection: true, hasMore: true),
               "Suite J (Item 4): keeps divider when '加载更多' sits between section and merge discovery")
        expect(StudioHubFormatting.shouldShowDividerBeforeMergeDiscovery(hasRenderedSection: false, hasMore: false),
               "Suite J (Item 4): keeps divider when project list is empty")

        let dividerYs = findHorizontalDividerYPositions(in: hosting)
        // Top header divider + 1 divider below completed row -> total 2 dividers;
        // if duplicate divider exists before MergeDiscoverySection, there will be 3 dividers with two within 35pt of each other!
        var hasAdjacentDividers = false
        for i in 0..<max(0, dividerYs.count - 1) {
            if abs(dividerYs[i] - dividerYs[i + 1]) < 35 {
                hasAdjacentDividers = true
            }
        }
        expect(!hasAdjacentDividers && dividerYs.count == 2,
               "Suite J (Item 4): only 1 divider between completed section and merge discovery (dividerYs=\(dividerYs))")

        win.contentView = nil
        win.close()
    }

    // Suite K (Item 6): StudioHubView reads only backend `hd_title` for hd_replace, falls back to exact original subtitle when absent
    stub.resetTrashAndQueue()
    stub.hubProjectDetailCalls = 0
    stub.hubProjectsJSON = """
    {"projects":[
      {"id":901,"kind":"hd_replace","title":"长夜","hd_title":"长夜 4K 蓝光","status":"draft","revision":1,"mode":"precise","item_count":0,"completed_count":0,"progress":0,"error_code":"","error_message":"","created_at":"2026-12-31T14:00:00+08:00","updated_at":"2026-12-31T14:05:10+08:00","video_ids":[10,20]},
      {"id":902,"kind":"hd_replace","title":"长夜","hd_title":"长夜 1080p 修复","status":"draft","revision":1,"mode":"precise","item_count":0,"completed_count":0,"progress":0,"error_code":"","error_message":"","created_at":"2026-12-31T14:00:00+08:00","updated_at":"2026-12-31T14:05:10+08:00","video_ids":[10,21]},
      {"id":903,"kind":"hd_replace","title":"雾港","hd_title":"","status":"draft","revision":1,"mode":"precise","item_count":0,"completed_count":0,"progress":0,"error_code":"","error_message":"","created_at":"2026-12-31T14:00:00+08:00","updated_at":"2026-12-31T14:05:10+08:00","video_ids":[30,31]},
      {"id":904,"kind":"hd_replace","title":"雾港","status":"completed","revision":1,"mode":"precise","item_count":1,"completed_count":1,"progress":1,"error_code":"","error_message":"","created_at":"2026-12-31T14:00:00+08:00","updated_at":"2026-12-31T15:20:30+08:00","video_ids":[30,32]}
    ]}
    """
    do {
        if let decoded = try? JSONDecoder().decode(VideoEditProjectsResponse.self, from: Data(stub.hubProjectsJSON.utf8)),
           decoded.projects.count == 4 {
            let sub901 = StudioHubFormatting.rowSubtitle(decoded.projects[0])
            let sub902 = StudioHubFormatting.rowSubtitle(decoded.projects[1])
            let sub903 = StudioHubFormatting.rowSubtitle(decoded.projects[2])
            let sub904 = StudioHubFormatting.rowSubtitle(decoded.projects[3])

            expect(sub901 == "换成高清 · 高清版：长夜 4K 蓝光 · 草稿 · 2026-12-31",
                   "Suite K (Item 6): hd_replace draft with hd_title renders exact subtitle (got '\(sub901)')")
            expect(sub902 == "换成高清 · 高清版：长夜 1080p 修复 · 草稿 · 2026-12-31" && sub901 != sub902,
                   "Suite K (Item 6): two same-title HD drafts distinguished by hd_title (got '\(sub902)')")
            expect(sub903 == "换成高清 · 长版与高清版 · 草稿 · 2026-12-31",
                   "Suite K (Item 6): empty hd_title matches original subtitle verbatim (got '\(sub903)')")
            expect(sub904 == "换成高清 · 长版与高清版 · 已完成" && !sub904.contains("更新于"),
                   "Suite K (Item 6): missing hd_title on completed row matches original without '更新于' (got '\(sub904)')")
        } else {
            expect(false, "Suite K (Item 6): decode hub projects fixture")
        }

        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)

        let hosting = FirstMouseHostingView(rootView: StudioHubView().environment(appState).frame(width: 900, height: 760))
        let win = makeStrictStudioWindow(width: 900, height: 760)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            pumpRunLoop(0.05)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            // 4 draft rows * 2 buttons (继续 + 删除记录) + refresh + merge discovery header >= 10
            if findButtonFrames(in: hosting).inScroll.count >= 10 {
                break
            }
        }
        pumpRunLoop(0.1)

        expect(findButtonFrames(in: hosting).inScroll.count >= 10,
               "Suite K (Item 6): StudioHubView loaded and rendered all 4 HD draft rows")
        expect(stub.videoDetailCallCounts.isEmpty && stub.hubProjectDetailCalls == 0,
               "Suite K (Item 6): ZERO extra per-row requests made (videoDetails=\(stub.videoDetailCallCounts), projectDetails=\(stub.hubProjectDetailCalls))")

        win.contentView = nil
        win.close()
    }
}

// MARK: - Suite L: Real Esc Key Dismissal on All 4 Studio Sheets (+ Disabled While Busy + IME MarkedText)

@MainActor
private func runStudioSheetsEscChecks(stub: Phase2StudioStubServer, profile: ServerProfile) {
    func waitSem(_ sem: DispatchSemaphore, timeout: TimeInterval = 2.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if sem.wait(timeout: .now()) == .success { return true }
            pumpRunLoop(0.01)
        }
        return sem.wait(timeout: .now()) == .success
    }

    // L1: StudioSourceCleanupSheet — Esc closes when idle; Esc does NOT close while submitting
    stub.resetTrashAndQueue()
    do {
        let api = APIClient(profile: profile)
        var dismissCount = 0
        let sheet = StudioSourceCleanupSheet(
            projectID: 50,
            projectTitle: "雾港 整季",
            api: api,
            onDidTrashAny: {},
            onDismiss: { dismissCount += 1 }
        ).frame(width: 560, height: 540)

        let hosting = FirstMouseHostingView(rootView: sheet)
        let win = makeStrictStudioWindow(width: 560, height: 540)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        let loadDeadline = Date().addingTimeInterval(2.0)
        while Date() < loadDeadline {
            pumpRunLoop(0.04)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            let btns = findButtonFrames(in: hosting)
            if btns.inScroll.count >= 3 && btns.outsideScroll.count >= 3 {
                break
            }
        }

        // Idle Esc MUST dismiss
        sendEscKey(in: win)
        expect(dismissCount == 1, "Suite L1 (Cleanup Sheet): Esc dismisses when idle (got \(dismissCount))")

        // While submitting: check gate, click trash (blocked on semaphore), send Esc -> MUST NOT dismiss
        dismissCount = 0
        stub.blockNextTrash = true
        stub.trashEntered = DispatchSemaphore(value: 0)
        stub.trashRelease = DispatchSemaphore(value: 0)
        let outerBtns = findButtonFrames(in: hosting).outsideScroll
        let gateRect = outerBtns.first(where: { $0.width > 300 })
        let trashRect = outerBtns.filter { $0.width <= 300 }.max(by: { $0.maxX < $1.maxX })
        if let gateRect, let trashRect {
            sendClick(in: win, atWindowPoint: NSPoint(x: gateRect.midX, y: gateRect.midY))
            pumpRunLoop(0.05)
            sendClick(in: win, atWindowPoint: NSPoint(x: trashRect.midX, y: trashRect.midY))
            let entered = waitSem(stub.trashEntered, timeout: 2.0)
            expect(entered, "Suite L1 (Cleanup Sheet): trash submission entered in-flight state")
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            pumpRunLoop(0.04)
            sendEscKey(in: win)
            expect(dismissCount == 0, "Suite L1 (Cleanup Sheet): Esc does NOT dismiss while submitting (got \(dismissCount))")
            stub.trashRelease.signal()
            pumpRunLoop(0.25)
        } else {
            expect(false, "Suite L1 (Cleanup Sheet): found gate and trash buttons")
        }

        win.contentView = nil
        win.close()
    }

    // L2: StudioRequeueReviewSheet — Esc closes when idle; Esc does NOT close when isSubmitting == true
    do {
        let summaryJSON = """
        {"id":801,"kind":"trim_intro","title":"雾港 整季","status":"partial","revision":3,"mode":"precise","item_count":2,"completed_count":1,"progress":0.5,"error_code":"","error_message":"","created_at":"2026-12-31T10:00:00+08:00","updated_at":"2026-12-31T10:05:00+08:00","video_ids":[10,11]}
        """
        let preflightJSON = """
        {"project_id":801,"revision":3,"kind":"trim_intro","mode":"precise","sources":[],"outputs":[],"conflicts":[],"warnings":[{"code":"dolby_vision","key":"dolby_vision:1","message":"《雾港 E1》杜比视界无法保留","video_id":10,"seq":1}],"errors":[],"ready":true}
        """
        if let summary = try? JSONDecoder().decode(EditProjectSummary.self, from: Data(summaryJSON.utf8)),
           let preflight = try? JSONDecoder().decode(EditPreflight.self, from: Data(preflightJSON.utf8)) {
            // Idle state -> Esc dismisses
            var idleCancelCount = 0
            let idleReview = StudioHubView.RequeueReviewState(
                summary: summary,
                preflight: preflight,
                unacknowledged: ["dolby_vision:1"],
                acknowledged: [],
                isSubmitting: false,
                errorMessage: nil
            )
            let idleWin = makeStrictStudioWindow(width: 500, height: 420)
            let idleHost = FirstMouseHostingView(rootView: StudioRequeueReviewSheet(
                review: idleReview,
                onToggleWarning: { _ in },
                onCancel: { idleCancelCount += 1 },
                onSubmit: {}
            ))
            idleWin.contentView = idleHost
            idleHost.frame = idleWin.contentView!.bounds
            idleWin.orderBack(nil)
            idleWin.makeKey()
            idleWin.layoutIfNeeded()
            idleHost.layoutSubtreeIfNeeded()
            pumpRunLoop(0.06)
            sendEscKey(in: idleWin)
            expect(idleCancelCount == 1, "Suite L2 (Requeue Review Sheet): Esc dismisses when idle (got \(idleCancelCount))")
            idleWin.contentView = nil
            idleWin.close()

            // Submitting state -> Esc MUST NOT dismiss
            var busyCancelCount = 0
            let busyReview = StudioHubView.RequeueReviewState(
                summary: summary,
                preflight: preflight,
                unacknowledged: ["dolby_vision:1"],
                acknowledged: ["dolby_vision:1"],
                isSubmitting: true,
                errorMessage: nil
            )
            let busyWin = makeStrictStudioWindow(width: 500, height: 420)
            let busyHost = FirstMouseHostingView(rootView: StudioRequeueReviewSheet(
                review: busyReview,
                onToggleWarning: { _ in },
                onCancel: { busyCancelCount += 1 },
                onSubmit: {}
            ))
            busyWin.contentView = busyHost
            busyHost.frame = busyWin.contentView!.bounds
            busyWin.orderBack(nil)
            busyWin.makeKey()
            busyWin.layoutIfNeeded()
            busyHost.layoutSubtreeIfNeeded()
            pumpRunLoop(0.06)
            sendEscKey(in: busyWin)
            expect(busyCancelCount == 0, "Suite L2 (Requeue Review Sheet): Esc does NOT dismiss while submitting (got \(busyCancelCount))")
            busyWin.contentView = nil
            busyWin.close()
        } else {
            expect(false, "Suite L2 (Requeue Review Sheet): decode fixture")
        }
    }

    // L3: StudioMergePreviewSheet — Esc closes when idle; Esc does NOT close while creating drafts
    do {
        let api = APIClient(profile: profile)
        let dirJSON = """
        {"dir_id":"dir_1","name":"北海道短片","video_count":6,"total_duration_seconds":140,"total_size_bytes":69000000,"landscape_count":6,"portrait_count":0,"square_count":0,"unknown_orientation_count":0}
        """
        if let dir = try? JSONDecoder().decode(MergeDirectory.self, from: Data(dirJSON.utf8)) {
            var dismissCount = 0
            let sheet = StudioMergePreviewSheet(
                directory: dir,
                maxDurationSeconds: 60,
                api: api,
                onCreated: { _ in },
                onDismiss: { dismissCount += 1 }
            ).frame(width: 580, height: 540)

            let hosting = FirstMouseHostingView(rootView: sheet)
            let win = makeStrictStudioWindow(width: 580, height: 540)
            win.contentView = hosting
            hosting.frame = win.contentView!.bounds
            win.orderBack(nil)
            win.makeKey()
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            let loadDeadline = Date().addingTimeInterval(2.0)
            while Date() < loadDeadline && findButtonFrames(in: hosting).inScroll.isEmpty {
                pumpRunLoop(0.04)
                win.layoutIfNeeded()
                hosting.layoutSubtreeIfNeeded()
            }

            // Idle Esc MUST dismiss
            sendEscKey(in: win)
            expect(dismissCount == 1, "Suite L3 (Merge Preview Sheet): Esc dismisses when idle (got \(dismissCount))")

            // While creating drafts: block POST /merge/create, press Esc -> MUST NOT dismiss
            dismissCount = 0
            stub.blockNextMergeCreate = true
            stub.mergeCreateEntered = DispatchSemaphore(value: 0)
            stub.mergeCreateRelease = DispatchSemaphore(value: 0)
            let footerBtns = findButtonFrames(in: hosting).outsideScroll.sorted {
                abs($0.midY - $1.midY) > 6 ? ($0.midY < $1.midY) : ($0.minX < $1.minX)
            }
            if let createRect = footerBtns.first(where: { $0.minX > 350 }) ?? footerBtns.last {
                sendClick(in: win, atWindowPoint: NSPoint(x: createRect.midX, y: createRect.midY))
                let entered = waitSem(stub.mergeCreateEntered, timeout: 2.0)
                expect(entered, "Suite L3 (Merge Preview Sheet): create request entered in-flight state")
                win.layoutIfNeeded()
                hosting.layoutSubtreeIfNeeded()
                pumpRunLoop(0.04)
                sendEscKey(in: win)
                expect(dismissCount == 0, "Suite L3 (Merge Preview Sheet): Esc does NOT dismiss while creating (got \(dismissCount))")
                stub.mergeCreateRelease.signal()
                pumpRunLoop(0.2)
            }

            win.contentView = nil
            win.close()
        }
    }

    // L4: StudioHDPickerSheet — IME markedText cancels composition on Esc #1 without dismissing; Esc #2 dismisses
    stub.resetPickerAndDiscovery()
    do {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        var cancelCount = 0
        let longVideo = VideoCard(id: 1, title: "长夜", duration: 7200, width: 1280, height: 720)
        let sheet = StudioHDPickerSheet(
            longVideo: longVideo,
            onSelectHD: { _ in },
            onCancel: { cancelCount += 1 }
        )
        .environment(appState)
        .frame(width: 580, height: 520)

        let hosting = FirstMouseHostingView(rootView: sheet)
        let win = makeStrictStudioWindow(width: 580, height: 520)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.makeKey()
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        pumpRunLoop(0.12)

        if let tf = findFirstTextField(in: hosting) {
            win.makeFirstResponder(tf)
            pumpRunLoop(0.05)
            if let editor = win.fieldEditor(true, for: tf) as? NSTextView {
                editor.setMarkedText(
                    "zhongwen",
                    selectedRange: NSRange(location: 8, length: 0),
                    replacementRange: NSRange(location: editor.string.utf16.count, length: 0)
                )
                expect(editor.hasMarkedText(), "Suite L4 (HD Picker Sheet): IME markedText active before Esc #1")

                // Esc #1 while composing Pinyin -> cancels composition ONLY, does NOT close sheet
                sendEscKey(in: win)
                expect(!editor.hasMarkedText() && cancelCount == 0,
                       "Suite L4 (HD Picker Sheet): Esc #1 clears IME markedText without closing (hasMarked=\(editor.hasMarkedText()), cancelCount=\(cancelCount))")

                // Esc #2 with no markedText -> closes sheet
                sendEscKey(in: win)
                expect(cancelCount == 1,
                       "Suite L4 (HD Picker Sheet): Esc #2 closes sheet once composition ended (cancelCount=\(cancelCount))")
            } else {
                expect(false, "Suite L4 (HD Picker Sheet): obtained field editor NSTextView")
            }
        } else {
            expect(false, "Suite L4 (HD Picker Sheet): found search NSTextField")
        }

        win.contentView = nil
        win.close()
    }
}

// MARK: - Suite M: VideoDetailView Action Bar Uniform Height & No Wrapping / Overflow at 1060, 900, 1400

@MainActor
private func runVideoDetailActionBarLayoutChecks(profile: ServerProfile) {
    for width in [CGFloat(1060), CGFloat(900), CGFloat(1400)] {
        let appState = AppState()
        appState.activeProfile = profile
        appState.api = APIClient(profile: profile)
        Task { _ = try? await appState.api.ping() }
        let pingDeadline = Date().addingTimeInterval(2.0)
        while Date() < pingDeadline && !appState.api.capabilities.videoEdit {
            pumpRunLoop(0.02)
        }

        let hosting = FirstMouseHostingView(
            rootView: VideoDetailView(videoID: 777)
                .environment(appState)
                .frame(width: width, height: 820)
        )
        let win = makeStrictStudioWindow(width: width, height: 820)
        win.contentView = hosting
        hosting.frame = win.contentView!.bounds
        win.orderBack(nil)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            pumpRunLoop(0.05)
            win.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            if findButtonFrames(in: hosting).inScroll.count >= 9 {
                break
            }
        }
        pumpRunLoop(0.1)
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        let allScrollBtns = findButtonFrames(in: hosting).inScroll
        let sortedTopDown = allScrollBtns.sorted { $0.maxY > $1.maxY }
        guard let topY = sortedTopDown.first?.maxY else {
            expect(false, "Suite M (width=\(Int(width))): VideoDetailView loaded action buttons")
            win.contentView = nil
            win.close()
            continue
        }
        let actionBtns = sortedTopDown.filter { $0.maxY <= topY + 2 && $0.minY >= topY - 115 && $0.height >= 26 }
        expect(actionBtns.count == 9,
               "Suite M (width=\(Int(width))): found all 9 action deck buttons (got \(actionBtns.count), heights=\(actionBtns.map { Int($0.height.rounded()) }))")

        if actionBtns.count == 9 {
            let heights = actionBtns.map(\.height)
            let minH = heights.min() ?? 0
            let maxH = heights.max() ?? 0
            expect(maxH - minH <= 1.0 && maxH <= 40.0,
                   "Suite M (width=\(Int(width))): all 9 action buttons have uniform single-line height (minH=\(minH), maxH=\(maxH), heights=\(heights.map { String(format: "%.1f", $0) }))")

            let allInside = actionBtns.allSatisfy { $0.minX >= 20 && $0.maxX <= width - 20 }
            expect(allInside,
                   "Suite M (width=\(Int(width))): no action button overflows container bounds (minX=\(actionBtns.map(\.minX).min() ?? 0), maxX=\(actionBtns.map(\.maxX).max() ?? 0))")

            var hasOverlap = false
            for i in 0..<actionBtns.count {
                for j in (i + 1)..<actionBtns.count {
                    if actionBtns[i].insetBy(dx: 0.5, dy: 0.5).intersects(actionBtns[j].insetBy(dx: 0.5, dy: 0.5)) {
                        hasOverlap = true
                    }
                }
            }
            expect(!hasOverlap, "Suite M (width=\(Int(width))): no two action buttons overlap")
        }

        win.contentView = nil
        win.close()
    }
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
    runHDPickerSearchRaceChecks(stub: stub, profile: profile)
    runMergeDiscoveryReopenChecks(stub: stub, profile: profile)
    runPosterCardMultiSelectClickChecks(profile: profile)
    runHDPickerPrefillFallbackChecks(stub: stub, profile: profile)
    runMergePreviewGroupDetailChecks(stub: stub, profile: profile)
    runStudioHubLayoutAndSubtitleChecks(stub: stub, profile: profile)
    runStudioSheetsEscChecks(stub: stub, profile: profile)
    runVideoDetailActionBarLayoutChecks(profile: profile)

    if failures > 0 {
        fputs("StudioPhase2Check: \(failures) failed out of \(checks) assertions\n", stderr)
        exit(1)
    }
    print("StudioPhase2Check: all \(checks) Phase 2/3 offscreen NSWindow & logic assertions passed.")
}
