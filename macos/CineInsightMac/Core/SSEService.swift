import Foundation
import Observation

enum SSEEvent: Sendable {
    case mediaState(MediaStateEvent)
    case tasks(TasksSSEEvent)
    case videoEditState(VideoEditStateEvent)
    case heartbeat
}

@MainActor
@Observable
final class SSEService {
    private(set) var isConnected: Bool = false

    @ObservationIgnored private weak var api: APIClient?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var shouldRun = false
    @ObservationIgnored private let decoder = JSONDecoder()

    @ObservationIgnored var onEvent: ((SSEEvent) -> Void)?
    @ObservationIgnored var onConnected: (() -> Void)?

    init(api: APIClient) {
        self.api = api
    }

    func start() {
        shouldRun = true
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.runLoop()
        }
    }

    func stop() {
        shouldRun = false
        task?.cancel()
        task = nil
        isConnected = false
    }

    func reconnect() {
        task?.cancel()
        task = nil
        isConnected = false
        if shouldRun {
            task = Task { [weak self] in
                await self?.runLoop()
            }
        }
    }

    private func runLoop() async {
        var backoff: Double = 1.0
        while !Task.isCancelled && shouldRun {
            guard let api,
                  let url = api.endpointURL(path: "/api/ios/v1/events")
            else {
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 20)
                continue
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            for (k, v) in api.authHeaders() {
                request.setValue(v, forHTTPHeaderField: k)
            }

            do {
                let (bytes, response) = try await api.sessionForStreaming().bytes(for: request)
                guard !Task.isCancelled, shouldRun else { break }
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }

                if http.statusCode == 401 || http.statusCode == 403 {
                    isConnected = false
                    try? await Task.sleep(for: .seconds(5))
                    continue
                }
                if (200...299).contains(http.statusCode) {
                    isConnected = true
                    backoff = 1.0
                    onConnected?()
                    try await parseStream(bytes)
                }
            } catch is CancellationError {
                break
            } catch {
                // Reconnect with exponential backoff.
            }

            isConnected = false
            guard !Task.isCancelled && shouldRun else { break }
            try? await Task.sleep(for: .seconds(backoff))
            backoff = min(backoff * 2, 20)
        }
        isConnected = false
        task = nil
    }

    private func parseStream(_ bytes: URLSession.AsyncBytes) async throws {
        var eventName = ""
        var dataLines: [String] = []
        var lineBuffer = Data()
        lineBuffer.reserveCapacity(512)

        func flush() {
            guard !dataLines.isEmpty else {
                eventName = ""
                return
            }
            let payload = dataLines.joined(separator: "\n")
            let name = eventName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            eventName = ""
            dataLines.removeAll(keepingCapacity: true)
            dispatch(name: name, payload: payload)
        }

        for try await byte in bytes {
            if Task.isCancelled || !shouldRun { break }
            if byte == 0x0A {
                if lineBuffer.last == 0x0D { lineBuffer.removeLast() }
                let line = String(data: lineBuffer, encoding: .utf8) ?? ""
                lineBuffer.removeAll(keepingCapacity: true)
                if line.isEmpty {
                    flush()
                    continue
                }
                if line.hasPrefix(":") {
                    onEvent?(.heartbeat)
                    continue
                }
                if let idx = line.firstIndex(of: ":") {
                    let field = String(line[..<idx])
                    var value = String(line[line.index(after: idx)...])
                    if value.hasPrefix(" ") { value.removeFirst() }
                    if field == "event" { eventName = value }
                    else if field == "data" { dataLines.append(value) }
                }
            } else {
                lineBuffer.append(byte)
            }
        }
        flush()
    }

    private func dispatch(name: String, payload: String) {
        let data = Data(payload.utf8)
        switch name {
        case "media_state", "media-state-changed":
            if let ev = try? decoder.decode(MediaStateEvent.self, from: data) {
                onEvent?(.mediaState(ev))
            }
        case "tasks", "task-state":
            if let ev = try? decoder.decode(TasksSSEEvent.self, from: data) {
                onEvent?(.tasks(ev))
            }
        case "video_edit_state", "video-edit-state":
            if let ev = try? decoder.decode(VideoEditStateEvent.self, from: data) {
                onEvent?(.videoEditState(ev))
            }
        case "heartbeat":
            onEvent?(.heartbeat)
        default:
            break
        }
    }
}
