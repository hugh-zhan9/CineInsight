import Foundation
import Observation
import UIKit

public enum SSEEvent: Sendable {
    case mediaState(MediaStateEvent)
    case tasks(TasksSSEEvent)
    case heartbeat(Date)
}

@MainActor
@Observable
public final class SSEService {
    public private(set) var isConnected: Bool = false
    public private(set) var lastEventAt: Date?
    public private(set) var lastEvent: SSEEvent?

    @ObservationIgnored private weak var apiClient: APIClient?
    @ObservationIgnored private nonisolated(unsafe) var streamTask: Task<Void, Never>?
    @ObservationIgnored private var shouldRun: Bool = false
    @ObservationIgnored private var isInBackground: Bool = false
    @ObservationIgnored private var continuations: [UUID: AsyncStream<SSEEvent>.Continuation] = [:]
    @ObservationIgnored private nonisolated(unsafe) var bgObserver: NSObjectProtocol?
    @ObservationIgnored private nonisolated(unsafe) var fgObserver: NSObjectProtocol?
    @ObservationIgnored private let decoder = JSONDecoder()

    @ObservationIgnored public var onEvent: ((SSEEvent) -> Void)?

    public init(apiClient: APIClient) {
        self.apiClient = apiClient

        bgObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleDidEnterBackground()
            }
        }

        fgObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleWillEnterForeground()
            }
        }
    }

    deinit {
        streamTask?.cancel()
        if let bgObserver { NotificationCenter.default.removeObserver(bgObserver) }
        if let fgObserver { NotificationCenter.default.removeObserver(fgObserver) }
    }

    public func start() {
        shouldRun = true
        guard !isInBackground else { return }
        startLoopIfNeeded()
    }

    public func stop() {
        shouldRun = false
        cancelStream()
    }

    public func invalidate() {
        shouldRun = false
        onEvent = nil
        cancelStream()
        for continuation in continuations.values {
            continuation.finish()
        }
        continuations.removeAll()
        if let bgObserver {
            NotificationCenter.default.removeObserver(bgObserver)
            self.bgObserver = nil
        }
        if let fgObserver {
            NotificationCenter.default.removeObserver(fgObserver)
            self.fgObserver = nil
        }
    }

    public func reconnect() {
        cancelStream()
        if shouldRun && !isInBackground {
            startLoopIfNeeded()
        }
    }

    public func makeEventStream() -> AsyncStream<SSEEvent> {
        let token = UUID()
        return AsyncStream { continuation in
            self.continuations[token] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in
                    self?.continuations.removeValue(forKey: token)
                }
            }
        }
    }

    // MARK: - Lifecycle

    private func handleDidEnterBackground() {
        isInBackground = true
        cancelStream()
    }

    private func handleWillEnterForeground() {
        isInBackground = false
        if shouldRun {
            startLoopIfNeeded()
        }
    }

    private func cancelStream() {
        streamTask?.cancel()
        streamTask = nil
        isConnected = false
    }

    private func startLoopIfNeeded() {
        guard streamTask == nil else { return }
        streamTask = Task { [weak self] in
            await self?.runReconnectLoop()
        }
    }

    // MARK: - Streaming & Exponential Backoff

    private func runReconnectLoop() async {
        var backoffSeconds: Double = 1.0
        let maxBackoffSeconds: Double = 30.0

        while !Task.isCancelled && shouldRun && !isInBackground {
            guard let client = apiClient,
                  !client.isInvalidated,
                  let session = client.urlSessionForProxy(),
                  let url = client.endpointURL(path: "/api/ios/v1/events")
            else {
                isConnected = false
                if apiClient?.isInvalidated != false {
                    break
                }
                try? await Task.sleep(for: .seconds(min(backoffSeconds, maxBackoffSeconds)))
                backoffSeconds = min(backoffSeconds * 2.0, maxBackoffSeconds)
                continue
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            for (key, value) in client.authHeaders() {
                request.setValue(value, forHTTPHeaderField: key)
            }

            var shouldStopAuth = false
            do {
                let (bytes, response) = try await session.bytes(for: request)
                guard !Task.isCancelled, shouldRun, !client.isInvalidated else {
                    break
                }
                guard let http = response as? HTTPURLResponse else {
                    throw URLError(.badServerResponse)
                }

                if http.statusCode == 401 {
                    client.pinRequired = true
                    shouldStopAuth = true
                } else if http.statusCode == 403 {
                    client.isConnected = false
                    shouldStopAuth = true
                } else if (200...299).contains(http.statusCode) {
                    isConnected = true
                    client.isConnected = true
                    client.lastError = nil
                    backoffSeconds = 1.0
                    try await consumeEventLines(bytes)
                }
            } catch is CancellationError {
                break
            } catch {
                // Will retry with backoff below.
            }

            isConnected = false
            if shouldStopAuth || Task.isCancelled || !shouldRun || isInBackground || apiClient?.isInvalidated != false {
                break
            }

            try? await Task.sleep(for: .seconds(backoffSeconds))
            backoffSeconds = min(backoffSeconds * 2.0, maxBackoffSeconds)
        }

        isConnected = false
        streamTask = nil
    }

    private func consumeEventLines(_ bytes: URLSession.AsyncBytes) async throws {
        var currentEventName = ""
        var dataLines: [String] = []

        func flushFrame() {
            guard !dataLines.isEmpty else {
                currentEventName = ""
                return
            }
            guard !Task.isCancelled, shouldRun, let client = apiClient, !client.isInvalidated else {
                currentEventName = ""
                dataLines.removeAll(keepingCapacity: true)
                return
            }
            let payload = dataLines.joined(separator: "\n")
            let eventName = currentEventName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            currentEventName = ""
            dataLines.removeAll(keepingCapacity: true)
            dispatchFrame(eventName: eventName, dataString: payload)
        }

        // URLSession.AsyncBytes.lines skips empty lines on some Darwin builds, so parse raw bytes by newline.
        var lineBuffer = Data()
        lineBuffer.reserveCapacity(512)

        for try await byte in bytes {
            if Task.isCancelled || !shouldRun || apiClient?.isInvalidated != false { break }
            if byte == 0x0A { // \n
                if lineBuffer.last == 0x0D { // strip \r
                    lineBuffer.removeLast()
                }
                let line = String(data: lineBuffer, encoding: .utf8) ?? ""
                lineBuffer.removeAll(keepingCapacity: true)

                if line.isEmpty {
                    flushFrame()
                    continue
                }
                if line.hasPrefix(":") {
                    // Comment / keepalive heartbeat
                    emit(.heartbeat(Date()))
                    continue
                }
                if let colonIdx = line.firstIndex(of: ":") {
                    let field = String(line[..<colonIdx])
                    var value = String(line[line.index(after: colonIdx)...])
                    if value.hasPrefix(" ") {
                        value.removeFirst()
                    }
                    switch field {
                    case "event":
                        currentEventName = value
                    case "data":
                        dataLines.append(value)
                    default:
                        break
                    }
                }
            } else {
                lineBuffer.append(byte)
            }
        }
        flushFrame()
    }

    private func dispatchFrame(eventName: String, dataString: String) {
        let data = Data(dataString.utf8)
        switch eventName {
        case "media-state-changed", "media_state", "media":
            if let decoded = try? decoder.decode(MediaStateEvent.self, from: data) {
                emit(.mediaState(decoded))
            }
        case "tasks", "task-state", "tasks-changed":
            if let decoded = try? decoder.decode(TasksSSEEvent.self, from: data) {
                apiClient?.activeTaskCount = decoded.activeCount
                emit(.tasks(decoded))
            }
        case "heartbeat", "ping", "keepalive":
            emit(.heartbeat(Date()))
        default:
            // Fallback auto-detection when event name is omitted.
            if let decoded = try? decoder.decode(MediaStateEvent.self, from: data), !decoded.action.isEmpty {
                emit(.mediaState(decoded))
            } else if let decoded = try? decoder.decode(TasksSSEEvent.self, from: data) {
                apiClient?.activeTaskCount = decoded.activeCount
                emit(.tasks(decoded))
            } else {
                emit(.heartbeat(Date()))
            }
        }
    }

    private func emit(_ event: SSEEvent) {
        lastEventAt = Date()
        lastEvent = event
        onEvent?(event)
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }
}
