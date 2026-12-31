import AppKit
import Darwin

final class HDStubServer: @unchecked Sendable {
    private var listenFD: Int32 = -1
    private(set) var port: UInt16 = 0
    private var isStopped = false
    private let lock = NSLock()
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
        let path = URLComponents(string: pathWithQuery)!.path
        let body: String = (headerEndOffset != nil && headerEndOffset! <= data.count)
            ? String(decoding: data[headerEndOffset!...], as: UTF8.self)
            : ""

        let (status, contentType, payload) = route(method: method, path: path, body: body, url: pathWithQuery)
        if path.hasSuffix("/queue"), let gate = lock.withLock({ queueGate }) {
            _ = gate.wait(timeout: .now() + 8)
        }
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


    struct State {
        var analyzing = false
        var analysis: String?
        var revision = 1
        var segments: [[String: Any]] = []
        var starts = 0
        var polls = 0
        var cancels = 0
        var puts = 0
        var stills = 0
        var positions: [Int: Int] = [:]
        var analyzedInputs: [[[String: Any]]] = []
        var exportCalls: [String] = []
        var errors: [String] = []
    }
    private let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
    private let stillImages: [Int: Data] = [
        6000: [0, 255, 0, 255], 4000: [0, 0, 255, 255], 4040: [0, 255, 255, 255],
        3960: [255, 0, 255, 255], 1520: [255, 255, 0, 255],
        7960: [0, 0, 255, 255], 5960: [0, 255, 0, 255]
    ].mapValues { color in
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32)!
        var components = color
        image.setPixel(&components, atX: 0, y: 0)
        return image.representation(using: .png, properties: [:])!
    }
    private var nextHDStill: (gate: DispatchSemaphore, fail: Bool)?

    func holdNextHDStill(fail: Bool = false) -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        lock.withLock { nextHDStill = (gate, fail) }
        return gate
    }

    private var failNextSave = false
    private var queueGate: DispatchSemaphore?

    func failOneSave() { lock.withLock { failNextSave = true } }

    func holdQueue() -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        lock.withLock { queueGate = gate }
        return gate
    }

    private var state = State()
    var snapshot: State { lock.withLock { state } }

    func complete(empty: Bool = false) {
        lock.withLock {
            state.analyzing = false
            state.analysis = "completed"
            state.revision += 1
            let conflict = state.segments.first { $0["confirmed"] as? Bool == true }
            state.segments = empty ? [] : [
                ["long_start_ms": 0, "long_end_ms": 3000, "hd_start_ms": 0, "hd_end_ms": 3000,
                 "audio_source": "long", "status": "matched", "confirmed": false],
                conflict ?? ["long_start_ms": 4000, "long_end_ms": 8000, "hd_start_ms": 2000, "hd_end_ms": 6000,
                             "audio_source": "long", "status": "conflict", "confirmed": false]
            ]
        }
    }

    private func route(method: String, path: String, body: String, url: String) -> (String, String, Data) {
        let endpoint = path.replacingOccurrences(of: "/api/ios/v1/video-edit/", with: "")
        if method == "GET" && (endpoint == "videos/10/still" || endpoint == "videos/20/still") {
            let videoID = endpoint == "videos/10/still" ? 10 : 20
            let ms = Int(URLComponents(string: url)!.queryItems!.first { $0.name == "ms" }!.value!)!
            let pending = lock.withLock { () -> (gate: DispatchSemaphore, fail: Bool)? in
                state.stills += 1
                state.positions[videoID] = ms
                guard videoID == 20 else { return nil }
                defer { nextHDStill = nil }
                return nextHDStill
            }
            if let pending {
                _ = pending.gate.wait(timeout: .now() + 8)
                if pending.fail {
                    return ("500 Internal Server Error", "application/json", Data(#"{"code":"frame_unavailable","message":"读取静帧失败"}"#.utf8))
                }
            }
            return ("200 OK", "image/png", stillImages[ms] ?? Data(base64Encoded: pixel)!)
        }
        lock.lock()
        defer { lock.unlock() }
        let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        func ok(_ value: [String: Any]) -> (String, String, Data) {
            ("200 OK", "application/json", try! JSONSerialization.data(withJSONObject: value))
        }
        func project() -> [String: Any] {
            var value: [String: Any] = [
                "id": 72, "kind": "hd_replace", "revision": state.revision, "title": "长夜",
                "status": state.analyzing ? "analyzing" : "draft",
                "recipe": ["v": 1, "hd_replace": ["long_video_id": 10, "hd_video_id": 20, "segments": state.segments]]
            ]
            if let analysis = state.analysis {
                value["analysis"] = ["status": analysis, "segments": state.segments]
            }
            return value
        }
        if ["projects/72/analyze", "projects/72/recipe", "projects/72/queue"].contains(endpoint),
           json["expected_revision"] as? Int != state.revision {
            state.errors.append("wrong revision for \(endpoint)")
        }
        switch (method, endpoint) {
        case ("POST", "open-project"):
            if json["video_ids"] as? [Int] != [10, 20] || json["kind"] as? String != "hd_replace" {
                state.errors.append("wrong source order")
            }
            return ok(["project": project(), "created": state.starts == 0])
        case ("GET", "projects/72"):
            return ok(project())
        case ("GET", "projects/72/sources"):
            return ok(["sources": [
                ["video_id": 10, "title": "长夜", "duration_ms": 10000, "display_width": 1280, "display_height": 720, "frame_rate": "24/1", "source_version": "L"],
                ["video_id": 20, "title": "高清", "duration_ms": 8000, "display_width": 960, "display_height": 720, "source_version": "H"]
            ]])
        case ("POST", "projects/72/analyze"):
            state.starts += 1
            state.analyzedInputs.append(state.segments)
            state.analyzing = true
            return ok(project())
        case ("GET", "status"):
            state.polls += 1
            return ok(["analyzing_project_id": state.analyzing ? 72 : 0, "analysis_progress": 0.35])
        case ("POST", "projects/72/cancel"):
            state.cancels += 1
            state.analyzing = false
            state.analysis = "cancelled"
            return ok(["ok": true])
        case ("POST", "projects/72/frame-position"):
            let time = json["at_ms"] as! Int
            let long = json["video_id"] as? Int == 10
            if json["source_version"] as? String != (long ? "L" : "H") { state.errors.append("wrong source version") }
            let end = long ? 10000 : 8000
            let frames = Array(stride(from: 0, to: end, by: 40))
            return ok(["at_ms": frames.first { $0 >= time } ?? frames.last!,
                       "window_start_ms": 0, "window_end_ms": end, "frame_times_ms": frames])
        case ("GET", "videos/10/filmstrip"):
            return ok(["source_version": "L", "tile_width": 1, "tile_height": 1, "exact": true,
                       "frames": [["at_ms": 0]], "image_base64": pixel])
        case ("PUT", "projects/72/recipe"):
            if failNextSave {
                failNextSave = false
                return ("500 Internal Server Error", "application/json", Data(#"{"code":"save_failed","message":"无法保存"}"#.utf8))
            }
            let recipe = json["recipe"] as! [String: Any]
            let hd = recipe["hd_replace"] as! [String: Any]
            state.segments = hd["segments"] as! [[String: Any]]
            state.revision += 1
            state.puts += 1
            if state.segments.first?["confirmed"] as? Bool == true { state.exportCalls.append("confirmed") }
            return ok(project())
        case ("POST", "projects/81/preflight"), ("POST", "projects/82/preflight"), ("POST", "projects/83/preflight"):
            let grouped = endpoint == "projects/83/preflight"
            let count = grouped ? 4 : (endpoint == "projects/82/preflight" ? 20 : 1)
            let warnings = (1...count).map { i in
                ["key": "fps:\(i)", "code": grouped ? "fps" : "warning_\(i)", "message": "第 \(i) 段的帧率将转换为 25 帧/秒"]
            }
            return ok(["kind": "merge", "ready": true, "warnings": warnings])
        case ("POST", "projects/72/preflight"):
            state.exportCalls.append("preflight")
            let ready = state.segments.count == 2 && state.segments.allSatisfy { $0["confirmed"] as? Bool == true }
            return ok(["ready": ready, "kind": "hd_replace", "project_id": 72, "revision": state.revision])
        case ("POST", "projects/72/queue"):
            state.exportCalls.append("queue")
            return ok(["queued": true])
        default:
            state.errors.append("\(method) \(path)")
            return ("404 Not Found", "application/json", Data("{}".utf8))
        }
    }
}
