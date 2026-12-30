import Foundation
import Network
import Security

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.withLock {
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}

/// Loopback-only HTTP Range relay for remote TLS-pinned or authenticated media streams.
/// Ensures `libmpv` and `AVKit` never disable TLS verification and never receive raw
/// pairing tokens: all upstream requests travel through `APIClient`'s pinned `URLSession`.
final class LocalMediaRelay: @unchecked Sendable {
    private let upstreamURL: URL
    private let upstreamHeaders: [String: String]
    private let session: URLSession
    private let routeToken: String

    private let queue = DispatchQueue(label: "com.cineinsight.macos.media-relay", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var activeConnections: [UUID: NWConnection] = [:]
    private var stopped = false

    init(upstreamURL: URL, headers: [String: String], session: URLSession) {
        self.upstreamURL = upstreamURL
        self.upstreamHeaders = headers
        self.session = session
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        self.routeToken = bytes.map { String(format: "%02x", $0) }.joined()
    }

    deinit {
        stop()
    }

    func start() async throws -> URL {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true

        let listener = try NWListener(using: params)
        guard registerListener(listener) else {
            throw CancellationError()
        }

        listener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }

        let once = OnceGate()
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let assigned = listener.port?.rawValue, assigned > 0, once.tryClaim() {
                        continuation.resume(returning: assigned)
                    }
                case .failed(let err):
                    if once.tryClaim() {
                        continuation.resume(throwing: err)
                    }
                case .cancelled:
                    if once.tryClaim() {
                        continuation.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }

        guard let url = URL(string: "http://127.0.0.1:\(port)/\(routeToken)/stream") else {
            throw URLError(.badURL)
        }
        return url
    }

    private func registerListener(_ listener: NWListener) -> Bool {
        lock.withLock {
            if stopped { return false }
            self.listener = listener
            return true
        }
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        let l = listener
        listener = nil
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        let conns = Array(activeConnections.values)
        activeConnections.removeAll()
        lock.unlock()

        l?.cancel()
        tasks.forEach { $0.cancel() }
        conns.forEach { $0.cancel() }
    }

    private func handleConnection(_ connection: NWConnection) {
        let id = UUID()
        lock.lock()
        if stopped {
            lock.unlock()
            connection.cancel()
            return
        }
        activeConnections[id] = connection
        lock.unlock()

        connection.start(queue: queue)
        readHTTPHeader(on: connection, buffer: Data()) { [weak self] headerText in
            guard let self else {
                connection.cancel()
                return
            }
            let task = Task { [weak self] in
                guard let self else { return }
                await self.serveRequest(headerText: headerText, on: connection)
                self.cleanupConnection(id: id, connection: connection)
            }
            self.lock.lock()
            if self.stopped {
                self.lock.unlock()
                task.cancel()
                connection.cancel()
            } else {
                self.activeTasks[id] = task
                self.lock.unlock()
            }
        }
    }

    private func cleanupConnection(id: UUID, connection: NWConnection) {
        lock.lock()
        activeTasks.removeValue(forKey: id)
        activeConnections.removeValue(forKey: id)
        lock.unlock()
        connection.cancel()
    }

    private func readHTTPHeader(on connection: NWConnection, buffer: Data, completion: @escaping (String?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else {
                completion(nil)
                return
            }
            var acc = buffer
            if let data { acc.append(data) }
            if let range = acc.range(of: Data("\r\n\r\n".utf8)) {
                let text = String(data: acc.subdata(in: 0..<range.lowerBound), encoding: .utf8)
                completion(text)
                return
            }
            if isComplete || error != nil || acc.count > 16_384 {
                completion(nil)
                return
            }
            self.readHTTPHeader(on: connection, buffer: acc, completion: completion)
        }
    }

    private func serveRequest(headerText: String?, on connection: NWConnection) async {
        guard let headerText else { return }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return }

        let method = String(parts[0]).uppercased()
        let path = String(parts[1])
        guard (method == "GET" || method == "HEAD"), path == "/\(routeToken)/stream" else {
            _ = await sendData(Data("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), on: connection)
            return
        }

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if let idx = line.firstIndex(of: ":") {
                let key = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                if key == "range" {
                    rangeHeader = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }

        var upstreamReq = URLRequest(url: upstreamURL)
        upstreamReq.httpMethod = method
        for (k, v) in upstreamHeaders {
            upstreamReq.setValue(v, forHTTPHeaderField: k)
        }
        if let rangeHeader, !rangeHeader.isEmpty {
            upstreamReq.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }

        do {
            let (bytes, response) = try await session.bytes(for: upstreamReq)
            guard !Task.isCancelled, let http = response as? HTTPURLResponse else { return }

            let statusText = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            var head = "HTTP/1.1 \(http.statusCode) \(statusText)\r\n"
            for name in ["Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "ETag"] {
                if let val = http.value(forHTTPHeaderField: name), !val.isEmpty {
                    head += "\(name): \(val)\r\n"
                }
            }
            if http.value(forHTTPHeaderField: "Accept-Ranges") == nil {
                head += "Accept-Ranges: bytes\r\n"
            }
            head += "Connection: close\r\n\r\n"
            guard await sendData(Data(head.utf8), on: connection) else { return }

            if method == "HEAD" { return }

            var chunk = Data()
            chunk.reserveCapacity(65_536)
            for try await byte in bytes {
                if Task.isCancelled { break }
                chunk.append(byte)
                if chunk.count >= 65_536 {
                    let toSend = chunk
                    chunk = Data()
                    chunk.reserveCapacity(65_536)
                    if !(await sendData(toSend, on: connection)) { return }
                }
            }
            if !chunk.isEmpty && !Task.isCancelled {
                _ = await sendData(chunk, on: connection)
            }
        } catch {
            if !Task.isCancelled {
                _ = await sendData(Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), on: connection)
            }
        }
    }

    private func sendData(_ data: Data, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }
}

struct ResolvedMediaTarget {
    let localPath: String?
    let target: String
    let relay: LocalMediaRelay?
}

enum MediaTargetResolutionError: LocalizedError {
    case unavailable
    case relayFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "无法解析视频播放地址"
        case .relayFailed(let detail):
            return "启动加密媒体中继失败：\(detail)"
        }
    }
}

/// Shared media target resolver used by both the main cinema player and the studio editor.
@MainActor
func resolvePlayableMediaTarget(
    videoID: Int,
    api: APIClient,
    profile: ServerProfile
) async throws -> ResolvedMediaTarget {
    if profile.isLocal,
       let local = try? await api.fetchVideoLocalInfo(id: videoID),
       local.exists,
       !local.path.isEmpty,
       FileManager.default.fileExists(atPath: local.path) {
        return ResolvedMediaTarget(localPath: local.path, target: local.path, relay: nil)
    }

    guard let streamURL = api.endpointURL(path: "/api/ios/v1/media/video/\(videoID)") else {
        throw MediaTargetResolutionError.unavailable
    }

    let headers = api.authHeaders()
    if profile.useTLS || !headers.isEmpty {
        let relay = LocalMediaRelay(
            upstreamURL: streamURL,
            headers: headers,
            session: api.sessionForStreaming()
        )
        do {
            let localRelayURL = try await relay.start()
            return ResolvedMediaTarget(localPath: nil, target: localRelayURL.absoluteString, relay: relay)
        } catch {
            relay.stop()
            throw MediaTargetResolutionError.relayFailed(error.localizedDescription)
        }
    }

    return ResolvedMediaTarget(localPath: nil, target: streamURL.absoluteString, relay: nil)
}
