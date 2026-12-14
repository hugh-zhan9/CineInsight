import Foundation
import Network
import Observation
import UIKit

public enum APIError: LocalizedError, Sendable {
    case notPaired
    case pinRequired
    case pairRequired
    case httpStatus(Int, String, String)
    case invalidURL
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .notPaired:
            return "尚未配对 Mac 端析微影策"
        case .pinRequired:
            return "需要输入访问 PIN 码"
        case .pairRequired:
            return "设备配对已失效，请重新扫码配对"
        case .httpStatus(let status, let code, let message):
            if !message.isEmpty { return message }
            if !code.isEmpty { return "请求失败（\(status)：\(code)）" }
            return "服务端返回错误（HTTP \(status)）"
        case .invalidURL:
            return "无效的服务端请求地址"
        case .networkError(let detail):
            return detail.isEmpty ? "网络连接失败" : detail
        }
    }
}

private struct ErrorEnvelope: Decodable {
    let code: String?
    let error: String?
    let message: String?
}

private struct ListEnvelope<Item: Decodable>: Decodable {
    let items: [Item]

    enum CodingKeys: String, CodingKey {
        case items
        case data
        case videos
        case tags
        case people
        case collections
        case scopes
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let direct = try? single.decode([Item].self) {
            self.items = direct
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        for key in [CodingKeys.items, .data, .videos, .tags, .people, .collections, .scopes] {
            if let list = try? container.decodeIfPresent([Item].self, forKey: key) {
                self.items = list
                return
            }
        }
        self.items = []
    }
}

private struct AnyEncodableBody: Encodable {
    private let _encode: (Encoder) throws -> Void

    init<T: Encodable>(_ value: T) {
        self._encode = value.encode(to:)
    }

    func encode(to encoder: Encoder) throws {
        try _encode(encoder)
    }
}

@MainActor
@Observable
public final class APIClient {
    public private(set) var pairedMacs: [PairingConfig] = []
    public private(set) var currentMacID: String?
    public private(set) var pairing: PairingConfig?
    public private(set) var activeHost: String?
    public private(set) var sessionToken: String?
    public var pinRequired: Bool = false
    public var isConnected: Bool = false
    public var latencyMs: Int?
    public var serverCapabilities: ServerCapabilities = .default
    public var lastError: String?
    public var activeTaskCount: Int = 0

    public let imageCache = PinnedImageCache()

    private static let currentMacIDKey = "com.cineinsight.ios.currentMacID"

    @ObservationIgnored private let keychain: KeychainStore
    @ObservationIgnored private var macList = PairedMacList()
    @ObservationIgnored private var switchGeneration: UInt64 = 0
    @ObservationIgnored internal var onRemoveMacMediaCache: ((String) -> Void)?
    @ObservationIgnored private var pinnedSession: URLSession?
    @ObservationIgnored private var proxySession: URLSession?
    @ObservationIgnored private let decoder = JSONDecoder()
    @ObservationIgnored private let encoder = JSONEncoder()
    @ObservationIgnored private var imageQueryCursors: [String: String] = [:]
    @ObservationIgnored private var lastPhotoMapQuery: PhotoMapPostBody?
    @ObservationIgnored private var reselectTask: Task<Bool, Never>?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let pathMonitorQueue = DispatchQueue(label: "com.cineinsight.ios.pathmonitor")
    @ObservationIgnored private var lastPathStatus: NWPath.Status?
    @ObservationIgnored private var lastInterfaceTypes: Set<NWInterface.InterfaceType> = []
    @ObservationIgnored private nonisolated(unsafe) var foregroundObserver: NSObjectProtocol?

    public init(keychain: KeychainStore = .shared) {
        self.keychain = keychain
        let fallbackLegacy = migrateLegacyStorageIfNeeded()

        let loadedItems: [PairingConfig]
        let loadedSessionToken: String?
        if let fallback = fallbackLegacy {
            loadedItems = [fallback.pairing]
            self.macList = PairedMacList(items: loadedItems, currentMacID: fallback.pairing.macID)
            loadedSessionToken = fallback.sessionToken
        } else {
            loadedItems = keychain.loadPairings() ?? []
            let savedID = UserDefaults.standard.string(forKey: Self.currentMacIDKey)
            self.macList = PairedMacList(items: loadedItems, currentMacID: savedID)
            if macList.currentMacID != savedID {
                persistCurrentMacID(macList.currentMacID)
            }
            loadedSessionToken = macList.currentMacID.flatMap { keychain.loadSessionToken(macID: $0) }
        }

        syncFromMacList()
        self.activeHost = pairing?.host
        self.sessionToken = loadedSessionToken
        imageCache.setNamespace(currentMacID)
        rebuildSessions()
        startNetworkMonitoring()
    }

    private func migrateLegacyStorageIfNeeded() -> (pairing: PairingConfig, sessionToken: String?)? {
        let hasV2 = keychain.hasPairingsV2()
        let legacyPairing = keychain.loadLegacyPairing()

        if !hasV2, let legacy = legacyPairing {
            let macID = legacy.macID
            let legacyToken = keychain.loadLegacySessionToken()
            do {
                if let legacyToken {
                    try keychain.saveSessionToken(legacyToken, macID: macID)
                }
                try keychain.savePairings([legacy])
            } catch {
                // Keep legacy entries untouched so a future launch can retry migration cleanly.
                return (legacy, legacyToken)
            }
            persistCurrentMacID(macID)
            imageCache.migrateLegacyFiles(toMacID: macID)
            LocalMediaProxy.migrateLegacyCache(toMacID: macID)
            AppRouter.migrateLegacyStorage(toMacID: macID)
            keychain.clearLegacyPairing()
            keychain.clearLegacySessionToken()
            return nil
        }

        if hasV2, let legacy = legacyPairing {
            // Finish cleanup if a prior launch crashed after writing pairings_v2.
            let macID = legacy.macID
            if keychain.loadSessionToken(macID: macID) == nil,
               let legacyToken = keychain.loadLegacySessionToken() {
                try? keychain.saveSessionToken(legacyToken, macID: macID)
            }
            imageCache.migrateLegacyFiles(toMacID: macID)
            LocalMediaProxy.migrateLegacyCache(toMacID: macID)
            AppRouter.migrateLegacyStorage(toMacID: macID)
            keychain.clearLegacyPairing()
            keychain.clearLegacySessionToken()
            return nil
        }

        // No legacy pairing exists: purge any unowned legacy caches/UserDefaults keys.
        imageCache.migrateLegacyFiles(toMacID: nil)
        LocalMediaProxy.migrateLegacyCache(toMacID: nil)
        AppRouter.migrateLegacyStorage(toMacID: nil)
        keychain.clearLegacySessionToken()
        return nil
    }

    private func persistCurrentMacID(_ macID: String?) {
        if let macID, !macID.isEmpty {
            UserDefaults.standard.set(macID, forKey: Self.currentMacIDKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.currentMacIDKey)
        }
    }

    private func syncFromMacList() {
        self.pairedMacs = macList.items
        self.currentMacID = macList.currentMacID
        self.pairing = macList.current
    }

    private func activateCurrentMac() {
        switchGeneration &+= 1
        reselectTask?.cancel()
        reselectTask = nil

        syncFromMacList()
        self.activeHost = pairing?.host
        self.sessionToken = currentMacID.flatMap { keychain.loadSessionToken(macID: $0) }
        self.isConnected = false
        self.latencyMs = nil
        self.serverCapabilities = .default
        self.lastError = nil
        self.activeTaskCount = 0
        self.pinRequired = false
        self.imageQueryCursors.removeAll()
        self.lastPhotoMapQuery = nil
        rebuildSessions()
        imageCache.setNamespace(currentMacID)
    }

    private func probeCurrentMacConnection() {
        let gen = switchGeneration
        Task { @MainActor [weak self] in
            guard let self, self.switchGeneration == gen, self.pairing != nil else { return }
            let reselected = await self.reselectHost()
            guard self.switchGeneration == gen else { return }
            if !reselected || !self.isConnected {
                _ = try? await self.ping()
            }
        }
    }

    deinit {
        pathMonitor.cancel()
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func startNetworkMonitoring() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let status = path.status
            let types = Set(path.availableInterfaces.map(\.type))
            Task { @MainActor [weak self] in
                self?.handlePathUpdate(status: status, interfaceTypes: types)
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.pairing != nil else { return }
                _ = await self.reselectHost()
            }
        }
    }

    private func handlePathUpdate(status: NWPath.Status, interfaceTypes: Set<NWInterface.InterfaceType>) {
        let previousStatus = lastPathStatus
        let previousTypes = lastInterfaceTypes
        lastPathStatus = status
        lastInterfaceTypes = interfaceTypes

        guard pairing != nil, status == .satisfied else { return }

        // 首次回调（冷启动）也要选一次：在外面打开 App 时不必先等局域网地址超时。
        if previousStatus == nil || previousStatus != .satisfied || previousTypes != interfaceTypes {
            Task { @MainActor [weak self] in
                _ = await self?.reselectHost()
            }
        }
    }

    // MARK: - Pairing & Session Management

    public func switchToMac(_ macID: String) {
        guard currentMacID != macID, macList.select(macID) else { return }
        persistCurrentMacID(macList.currentMacID)
        activateCurrentMac()
        probeCurrentMacConnection()
    }

    @discardableResult
    public func pairAndActivate(_ config: PairingConfig) async throws -> PingResponse {
        let (response, elapsedMs) = try await probePing(for: config)

        let previousList = macList
        macList.upsertAndSelect(config)
        do {
            try keychain.savePairings(macList.items)
        } catch {
            macList = previousList
            throw error
        }

        keychain.clearSessionToken(macID: config.macID)
        persistCurrentMacID(config.macID)
        activateCurrentMac()
        applyPingResponse(response, elapsedMs: elapsedMs)
        return response
    }

    public func removeMac(_ macID: String) {
        let (removed, currentChanged) = macList.remove(macID)
        guard removed != nil else { return }

        try? keychain.savePairings(macList.items)
        persistCurrentMacID(macList.currentMacID)
        keychain.clearSessionToken(macID: macID)
        imageCache.removeNamespace(macID)
        if let onRemoveMacMediaCache {
            onRemoveMacMediaCache(macID)
        } else {
            LocalMediaProxy.removeDiskCache(forMacID: macID)
        }
        AppRouter.clearPersistedState(forMacID: macID)

        if currentChanged {
            activateCurrentMac()
            if currentMacID != nil {
                probeCurrentMacConnection()
            }
        } else {
            syncFromMacList()
        }
    }

    public func clearPairing() {
        guard let currentMacID else { return }
        removeMac(currentMacID)
    }

    public func updateHost(_ newHost: String) {
        let trimmed = newHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PairingConfig.isValidHost(trimmed), var current = pairing else { return }
        if current.host != trimmed {
            current.host = trimmed
            macList.update(current)
            syncFromMacList()
            try? keychain.savePairings(macList.items)
        }
        self.activeHost = trimmed
        self.lastError = nil
    }

    public func setSessionToken(_ token: String?) {
        guard let macID = currentMacID else { return }
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            self.sessionToken = trimmed
            try? keychain.saveSessionToken(trimmed, macID: macID)
        } else {
            self.sessionToken = nil
            keychain.clearSessionToken(macID: macID)
        }
    }

    private func probePing(for config: PairingConfig) async throws -> (PingResponse, Int) {
        guard let url = URL(string: config.baseURLString(host: config.host) + "/api/ios/v1/ping") else {
            throw APIError.invalidURL
        }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 20
        sessionConfig.timeoutIntervalForResource = 60
        sessionConfig.waitsForConnectivity = false
        sessionConfig.httpShouldSetCookies = false
        sessionConfig.httpCookieAcceptPolicy = .never
        sessionConfig.urlCache = nil
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData

        let tempSession = URLSession(
            configuration: sessionConfig,
            delegate: TLSPinningDelegate(expectedFingerprint: config.fingerprint),
            delegateQueue: nil
        )
        defer { tempSession.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(config.token, forHTTPHeaderField: "X-CineInsight-iOS")

        let start = CFAbsoluteTimeGetCurrent()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await tempSession.data(for: request)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            throw APIError.networkError(Self.describeURLError(urlError))
        } catch {
            throw APIError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("无效的 HTTP 响应")
        }

        if (200...299).contains(http.statusCode) {
            let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
            do {
                let decoded = try decoder.decode(PingResponse.self, from: data)
                return (decoded, elapsedMs)
            } catch {
                throw APIError.networkError("解析服务端数据失败：\(error.localizedDescription)")
            }
        }

        let envelope = try? decoder.decode(ErrorEnvelope.self, from: data)
        let code = (envelope?.code ?? envelope?.error ?? "").lowercased()
        let message = envelope?.message ?? ""

        if http.statusCode == 401 && (code.isEmpty || code == "pin_required" || code == "unauthorized") {
            throw APIError.pinRequired
        }
        if http.statusCode == 403 && (code == "pair_required" || code.isEmpty) {
            throw APIError.pairRequired
        }
        throw APIError.httpStatus(http.statusCode, code, message)
    }

    private func rebuildSessions() {
        pinnedSession?.invalidateAndCancel()
        proxySession?.invalidateAndCancel()
        pinnedSession = nil
        proxySession = nil

        guard let pairing else { return }

        let apiConfig = URLSessionConfiguration.ephemeral
        apiConfig.timeoutIntervalForRequest = 20
        apiConfig.timeoutIntervalForResource = 60
        apiConfig.waitsForConnectivity = false
        apiConfig.httpShouldSetCookies = false
        apiConfig.httpCookieAcceptPolicy = .never
        apiConfig.urlCache = nil
        apiConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        pinnedSession = URLSession(
            configuration: apiConfig,
            delegate: TLSPinningDelegate(expectedFingerprint: pairing.fingerprint),
            delegateQueue: nil
        )

        let streamConfig = URLSessionConfiguration.ephemeral
        streamConfig.timeoutIntervalForRequest = 30
        streamConfig.timeoutIntervalForResource = 60 * 60 * 6
        streamConfig.waitsForConnectivity = false
        streamConfig.httpShouldSetCookies = false
        streamConfig.httpCookieAcceptPolicy = .never
        streamConfig.urlCache = nil
        streamConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        streamConfig.httpMaximumConnectionsPerHost = 8
        proxySession = URLSession(
            configuration: streamConfig,
            delegate: TLSPinningDelegate(expectedFingerprint: pairing.fingerprint),
            delegateQueue: nil
        )
    }

    // MARK: - Helpers for LocalMediaProxy & SSEService

    public func urlSessionForProxy() -> URLSession? {
        proxySession
    }

    public func authHeaders() -> [String: String] {
        guard let pairing else { return [:] }
        var headers: [String: String] = [
            "X-CineInsight-iOS": pairing.token
        ]
        if let sessionToken, !sessionToken.isEmpty {
            headers["X-CineInsight-Session"] = sessionToken
        }
        return headers
    }

    public func endpointURL(path: String) -> URL? {
        guard let pairing else { return nil }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalizedPath = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        let host = activeHost ?? pairing.host
        return URL(string: pairing.baseURLString(host: host) + normalizedPath)
    }

    private func buildURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard let base = endpointURL(path: path),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        else {
            throw pairing == nil ? APIError.notPaired : APIError.invalidURL
        }
        if !queryItems.isEmpty {
            var merged = components.queryItems ?? []
            merged.append(contentsOf: queryItems)
            components.queryItems = merged
        }
        guard let url = components.url else {
            throw APIError.invalidURL
        }
        return url
    }

    // MARK: - Core HTTP Engine

    /// 非 GET 只在请求确定没发出去时才换地址重发，避免超时/断连后重复执行写操作。
    private static func isHostSwitchableURLError(_ code: URLError.Code, method: String) -> Bool {
        switch code {
        case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet:
            return true
        case .timedOut, .networkConnectionLost:
            return method.uppercased() == "GET"
        default:
            return false
        }
    }

    public func reselectHost() async -> Bool {
        if let existing = reselectTask {
            return await existing.value
        }
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            let ok = await self.performReselectHost()
            self.reselectTask = nil
            return ok
        }
        reselectTask = task
        return await task.value
    }

    private func performReselectHost() async -> Bool {
        guard let pairing, let session = pinnedSession else { return false }
        let gen = switchGeneration
        let candidates = PairingConfig.candidateHosts(primary: pairing.host, tailnet: pairing.tailnetHosts)
        guard !candidates.isEmpty else { return false }

        let headers = authHeaders()
        let probes: [(index: Int, host: String, url: URL)] = candidates.enumerated().compactMap { idx, host in
            guard let url = URL(string: pairing.baseURLString(host: host) + "/api/ios/v1/ping") else { return nil }
            return (idx, host, url)
        }
        guard !probes.isEmpty else { return false }

        struct ProbeSuccess: Sendable {
            let index: Int
            let host: String
            let data: Data
            let elapsedMs: Int
        }

        let winner = await withTaskGroup(of: (Int, ProbeSuccess?).self, returning: ProbeSuccess?.self) { group in
            for probe in probes {
                group.addTask {
                    var request = URLRequest(url: probe.url)
                    request.httpMethod = "GET"
                    request.timeoutInterval = 3
                    request.setValue("application/json", forHTTPHeaderField: "Accept")
                    for (key, value) in headers {
                        request.setValue(value, forHTTPHeaderField: key)
                    }
                    let start = CFAbsoluteTimeGetCurrent()
                    guard let (data, response) = try? await session.data(for: request),
                          let http = response as? HTTPURLResponse,
                          (200...299).contains(http.statusCode)
                    else {
                        return (probe.index, nil)
                    }
                    let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                    return (probe.index, ProbeSuccess(index: probe.index, host: probe.host, data: data, elapsedMs: elapsedMs))
                }
            }

            var failed = Set<Int>()
            var hits: [Int: ProbeSuccess] = [:]
            let orderedIndices = probes.map(\.index)
            for await (idx, outcome) in group {
                if let outcome {
                    hits[idx] = outcome
                } else {
                    failed.insert(idx)
                }
                for candidateIdx in orderedIndices {
                    if let hit = hits[candidateIdx] {
                        group.cancelAll()
                        return hit
                    }
                    if !failed.contains(candidateIdx) {
                        break
                    }
                }
            }
            return nil
        }

        guard let winner else { return false }
        guard self.switchGeneration == gen,
              self.pairing?.token == pairing.token,
              self.pairing?.fingerprint == pairing.fingerprint else {
            return false
        }

        self.activeHost = winner.host
        if let pingResponse = try? decoder.decode(PingResponse.self, from: winner.data) {
            applyPingResponse(pingResponse, elapsedMs: winner.elapsedMs)
        }
        return true
    }

    private func performRawRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: AnyEncodableBody? = nil,
        accept: String = "application/json"
    ) async throws -> (Data, HTTPURLResponse) {
        guard pairing != nil, pinnedSession != nil else {
            throw APIError.notPaired
        }

        let gen = switchGeneration
        let encodedBody = try body.map { try encoder.encode($0) }

        var fetched: (Data, URLResponse)?
        for attempt in 0..<2 {
            guard switchGeneration == gen else {
                throw CancellationError()
            }
            guard let currentPairing = pairing, let session = pinnedSession else {
                throw APIError.notPaired
            }
            let attemptedHost = self.activeHost ?? currentPairing.host
            let url = try buildURL(path: path, queryItems: queryItems)
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue(accept, forHTTPHeaderField: "Accept")
            for (key, value) in authHeaders() {
                request.setValue(value, forHTTPHeaderField: key)
            }
            if let encodedBody {
                request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = encodedBody
            }

            do {
                fetched = try await session.data(for: request)
                guard switchGeneration == gen else {
                    throw CancellationError()
                }
                break
            } catch let cancellation as CancellationError {
                throw cancellation
            } catch let urlError as URLError {
                if urlError.code == .cancelled || switchGeneration != gen {
                    throw CancellationError()
                }
                if attempt == 0,
                   Self.isHostSwitchableURLError(urlError.code, method: method),
                   let latestPairing = pairing,
                   PairingConfig.candidateHosts(primary: latestPairing.host, tailnet: latestPairing.tailnetHosts).count > 1 {
                    let ok = await reselectHost()
                    guard switchGeneration == gen else {
                        throw CancellationError()
                    }
                    if ok, let updatedHost = self.activeHost, updatedHost != attemptedHost {
                        continue
                    }
                }
                let message = Self.describeURLError(urlError)
                self.lastError = message
                if urlError.code == .cannotConnectToHost || urlError.code == .timedOut || urlError.code == .networkConnectionLost || urlError.code == .notConnectedToInternet {
                    self.isConnected = false
                }
                throw APIError.networkError(message)
            } catch {
                if switchGeneration != gen {
                    throw CancellationError()
                }
                let message = error.localizedDescription
                self.lastError = message
                throw APIError.networkError(message)
            }
        }

        guard switchGeneration == gen else {
            throw CancellationError()
        }

        guard let (data, response) = fetched, let http = response as? HTTPURLResponse else {
            throw APIError.networkError("无效的 HTTP 响应")
        }

        if (200...299).contains(http.statusCode) {
            self.lastError = nil
            return (data, http)
        }

        let envelope = try? decoder.decode(ErrorEnvelope.self, from: data)
        let code = (envelope?.code ?? envelope?.error ?? "").lowercased()
        let message = envelope?.message ?? ""

        if http.statusCode == 401 {
            if code.isEmpty || code == "pin_required" || code == "unauthorized" {
                self.pinRequired = true
                self.lastError = APIError.pinRequired.errorDescription
                throw APIError.pinRequired
            }
        }

        if http.statusCode == 403 && (code == "pair_required" || code.isEmpty) {
            self.isConnected = false
            self.lastError = APIError.pairRequired.errorDescription
            throw APIError.pairRequired
        }

        let err = APIError.httpStatus(http.statusCode, code, message)
        self.lastError = err.errorDescription
        throw err
    }

    private func requestJSON<Response: Decodable>(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        body: AnyEncodableBody? = nil
    ) async throws -> Response {
        let (data, _) = try await performRawRequest(method: method, path: path, queryItems: queryItems, body: body)
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            let msg = "解析服务端数据失败：\(error.localizedDescription)"
            self.lastError = msg
            throw APIError.networkError(msg)
        }
    }

    private func requestVoid(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: AnyEncodableBody? = nil
    ) async throws {
        _ = try await performRawRequest(method: method, path: path, queryItems: queryItems, body: body)
    }

    private static func describeURLError(_ error: URLError) -> String {
        switch error.code {
        case .serverCertificateUntrusted, .secureConnectionFailed, .clientCertificateRejected:
            return "TLS 证书指纹校验未通过，请确认连接的 Mac 或重新配对"
        case .timedOut:
            return "连接 Mac 超时，请检查是否在同一局域网或已开启 Tailscale"
        case .cannotConnectToHost, .cannotFindHost:
            return "无法连接到 Mac 服务端，可能 IP 已变化、未开启 Tailscale 或桌面端未运行"
        case .notConnectedToInternet, .networkConnectionLost:
            return "网络连接已断开"
        default:
            return error.localizedDescription
        }
    }

    // MARK: - Auth & Health

    private func applyPingResponse(_ response: PingResponse, elapsedMs: Int) {
        self.latencyMs = elapsedMs
        self.isConnected = response.ok
        self.pinRequired = response.pinRequired && !response.pinAuthenticated
        self.serverCapabilities = response.capabilities
        self.lastError = nil
        if var current = pairing {
            var changed = false
            if !response.serverName.isEmpty && current.serverName != response.serverName {
                current.serverName = response.serverName
                changed = true
            }
            let normalizedTailnet = response.tailnetHosts
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !normalizedTailnet.isEmpty && current.tailnetHosts != normalizedTailnet {
                current.tailnetHosts = normalizedTailnet
                changed = true
            }
            if changed {
                macList.update(current)
                syncFromMacList()
                try? keychain.savePairings(macList.items)
            }
        }
    }

    public func ping() async throws -> PingResponse {
        let start = CFAbsoluteTimeGetCurrent()
        let response: PingResponse = try await requestJSON(path: "/api/ios/v1/ping")
        let elapsedMs = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        applyPingResponse(response, elapsedMs: elapsedMs)
        return response
    }

    public func authStatus() async throws -> AuthStatusResponse {
        let response: AuthStatusResponse = try await requestJSON(path: "/api/ios/v1/auth/status")
        self.pinRequired = response.pinRequired && !response.authenticated
        self.serverCapabilities = response.capabilities
        self.isConnected = true
        return response
    }

    public func authenticate(pin: String) async throws -> AuthResponse {
        struct AuthBody: Encodable { let pin: String }
        let response: AuthResponse = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/auth",
            body: AnyEncodableBody(AuthBody(pin: pin))
        )
        if !response.sessionToken.isEmpty {
            setSessionToken(response.sessionToken)
        }
        self.pinRequired = false
        self.isConnected = true
        if let caps = response.capabilities {
            self.serverCapabilities = caps
        }
        return response
    }

    // MARK: - Home

    public func fetchHome() async throws -> HomeResponse {
        let response: HomeResponse = try await requestJSON(path: "/api/ios/v1/home")
        self.activeTaskCount = response.activeTaskCount
        return response
    }

    public func refreshTonight(excludeIDs: [Int] = [], limit: Int = 9) async throws -> TonightRefreshResponse {
        struct TonightBody: Encodable {
            let excludeIDs: [Int]
            let limit: Int
            enum CodingKeys: String, CodingKey {
                case excludeIDs = "exclude_ids"
                case limit
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/home/tonight/refresh",
            body: AnyEncodableBody(TonightBody(excludeIDs: excludeIDs, limit: limit))
        )
    }

    // MARK: - Videos

    private static func mapVideoQuerySmartView(_ req: VideoQueryRequest) -> (smartView: String?, sortMode: String?) {
        var smartView: String?
        var sortMode = req.sort
        if sortMode == "recent_played" {
            smartView = "recently_played"
            sortMode = "added_desc"
        }
        if req.favorite == true {
            smartView = "favorites"
        } else if req.resumable == true {
            smartView = "continue_watching"
        } else if let watched = req.watched, !watched.isEmpty {
            switch watched {
            case "unwatched", "watched", "liked", "untagged", "no_subtitle", "recently_played", "recently_added", "favorites", "continue_watching":
                smartView = watched
            default:
                break
            }
        }
        return (smartView, sortMode)
    }

    public func queryVideos(_ req: VideoQueryRequest) async throws -> VideoQueryResponse {
        struct VideoQueryBody: Encodable {
            let keyword: String?
            let smartView: String?
            let tagIDs: [Int]?
            let personIDs: [Int]?
            let collectionID: Int?
            let minRating: Double?
            let sortMode: String?
            let cursor: JSONValue?
            let limit: Int?

            enum CodingKeys: String, CodingKey {
                case keyword
                case smartView = "smart_view"
                case tagIDs = "tag_ids"
                case personIDs = "person_ids"
                case collectionID = "collection_id"
                case minRating = "min_rating"
                case sortMode = "sort_mode"
                case cursor
                case limit
            }
        }
        let mapped = Self.mapVideoQuerySmartView(req)
        let body = VideoQueryBody(
            keyword: req.query,
            smartView: mapped.smartView,
            tagIDs: req.tagIDs,
            personIDs: req.personID.map { [$0] },
            collectionID: req.collectionID,
            minRating: req.minRating,
            sortMode: mapped.sortMode,
            cursor: JSONValue.parse(jsonString: req.cursor),
            limit: req.limit
        )
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/query",
            body: AnyEncodableBody(body)
        )
    }

    public func pickRandomVideo(_ req: RandomVideoRequest) async throws -> RandomVideoResponse {
        struct RandomBody: Encodable {
            let mode: String?
            let tagIDs: [Int]?
            let personIDs: [Int]?
            let excludeIDs: [Int]?

            enum CodingKeys: String, CodingKey {
                case mode
                case tagIDs = "tag_ids"
                case personIDs = "person_ids"
                case excludeIDs = "exclude_ids"
            }
        }
        let resolvedMode = (req.mode?.isEmpty == false) ? req.mode : (req.unwatchedOnly == true ? "unwatched" : nil)
        let body = RandomBody(
            mode: resolvedMode,
            tagIDs: req.tagIDs,
            personIDs: req.personID.map { [$0] },
            excludeIDs: req.excludeIDs
        )
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/random",
            body: AnyEncodableBody(body)
        )
    }

    public func fetchVideoDetail(id: Int) async throws -> VideoDetailResponse {
        try await requestJSON(path: "/api/ios/v1/videos/\(id)")
    }

    public func patchVideo(id: Int, body: VideoPatchRequest) async throws {
        try await requestVoid(
            method: "PATCH",
            path: "/api/ios/v1/videos/\(id)",
            body: AnyEncodableBody(body)
        )
    }

    public func saveWatchProgress(id: Int, position: Double, duration: Double, completed: Bool) async throws {
        struct ProgressBody: Encodable {
            let position: Double
            let duration: Double
            let completed: Bool
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(id)/progress",
            body: AnyEncodableBody(ProgressBody(position: position, duration: duration, completed: completed))
        )
    }

    public func addVideoTag(videoID: Int, tagID: Int) async throws {
        struct Body: Encodable {
            let tagID: Int
            enum CodingKeys: String, CodingKey { case tagID = "tag_id" }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/tags",
            body: AnyEncodableBody(Body(tagID: tagID))
        )
    }

    public func removeVideoTag(videoID: Int, tagID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/videos/\(videoID)/tags/\(tagID)")
    }

    public func addVideoPerson(videoID: Int, personID: Int) async throws {
        struct Body: Encodable {
            let personID: Int
            enum CodingKeys: String, CodingKey { case personID = "person_id" }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/people",
            body: AnyEncodableBody(Body(personID: personID))
        )
    }

    public func removeVideoPerson(videoID: Int, personID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/videos/\(videoID)/people/\(personID)")
    }

    public func addVideoCollection(videoID: Int, collectionID: Int) async throws {
        struct Body: Encodable {
            let collectionID: Int
            enum CodingKeys: String, CodingKey { case collectionID = "collection_id" }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/collections",
            body: AnyEncodableBody(Body(collectionID: collectionID))
        )
    }

    public func removeVideoCollection(videoID: Int, collectionID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/videos/\(videoID)/collections/\(collectionID)")
    }

    public func saveBookmark(videoID: Int, body: BookmarkSaveRequest) async throws -> VideoBookmark {
        try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/bookmarks",
            body: AnyEncodableBody(body)
        )
    }

    public func deleteBookmark(videoID: Int, bookmarkID: Int, revision: UInt64) async throws {
        try await requestVoid(
            method: "DELETE",
            path: "/api/ios/v1/videos/\(videoID)/bookmarks/\(bookmarkID)",
            queryItems: [URLQueryItem(name: "revision", value: String(revision))]
        )
    }

    public func trashVideo(id: Int, deleteFile: Bool, sourceVersion: String) async throws {
        struct Body: Encodable {
            let deleteFile: Bool
            let sourceVersion: String
            enum CodingKeys: String, CodingKey {
                case deleteFile = "delete_file"
                case sourceVersion = "source_version"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(id)/trash",
            body: AnyEncodableBody(Body(deleteFile: deleteFile, sourceVersion: sourceVersion))
        )
    }

    public func fetchSimilarVideos(id: Int, limit: Int = 12) async throws -> [VideoCard] {
        let envelope: ListEnvelope<VideoCard> = try await requestJSON(
            path: "/api/ios/v1/videos/\(id)/similar",
            queryItems: [URLQueryItem(name: "limit", value: String(limit))]
        )
        return envelope.items
    }

    public func fetchSubtitleCues(videoID: Int, version: String) async throws -> SubtitleCuesResponse {
        try await requestJSON(
            path: "/api/ios/v1/videos/\(videoID)/subtitle",
            queryItems: [URLQueryItem(name: "version", value: version)]
        )
    }

    public func downloadRawSRT(videoID: Int, version: String) async throws -> Data {
        let (data, _) = try await performRawRequest(
            method: "GET",
            path: "/api/ios/v1/videos/\(videoID)/subtitle",
            queryItems: [
                URLQueryItem(name: "version", value: version),
                URLQueryItem(name: "format", value: "srt")
            ],
            accept: "application/x-subrip, text/plain, */*"
        )
        return data
    }

    // MARK: - Saved Views

    public func fetchViews() async throws -> ViewsResponse {
        try await requestJSON(path: "/api/ios/v1/views")
    }

    public func saveView(name: String, filter: VideoQueryRequest) async throws {
        struct Body: Encodable {
            let name: String
            let searchMode: String
            let keyword: String?
            let smartView: String?
            let favoritesOnly: Bool?
            let tagIDs: [Int]?
            let personIDs: [Int]?
            let minRating: Double?
            let sortMode: String?

            enum CodingKeys: String, CodingKey {
                case name
                case searchMode = "search_mode"
                case keyword
                case smartView = "smart_view"
                case favoritesOnly = "favorites_only"
                case tagIDs = "tag_ids"
                case personIDs = "person_ids"
                case minRating = "min_rating"
                case sortMode = "sort_mode"
            }
        }
        let mapped = Self.mapVideoQuerySmartView(filter)
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/views",
            body: AnyEncodableBody(Body(
                name: name,
                searchMode: "file",
                keyword: filter.query,
                smartView: mapped.smartView,
                favoritesOnly: filter.favorite,
                tagIDs: filter.tagIDs,
                personIDs: filter.personID.map { [$0] },
                minRating: filter.minRating,
                sortMode: mapped.sortMode ?? "added_desc"
            ))
        )
    }

    public func deleteView(id: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/views/\(id)")
    }

    // MARK: - Images, Photo Map & Anniversaries

    private static func mapImageSortMode(_ sort: String?) -> String? {
        switch sort {
        case "taken_desc": return "taken"
        case "added_desc": return "recent"
        case "rating_desc": return "rating"
        case "size_desc": return "size"
        case "name_asc": return "name"
        default: return sort
        }
    }

    public func queryImages(_ req: ImageQueryRequest) async throws -> ImageQueryResponse {
        struct ImageQueryBody: Encodable {
            let keyword: String?
            let directory: String?
            let tagIDs: [Int]?
            let personIDs: [Int]?
            let favoriteOnly: Bool?
            let sortMode: String?
            let cursor: JSONValue?
            let limit: Int?

            enum CodingKeys: String, CodingKey {
                case keyword
                case directory
                case tagIDs = "tag_ids"
                case personIDs = "person_ids"
                case favoriteOnly = "favorite_only"
                case sortMode = "sort_mode"
                case cursor
                case limit
            }
        }
        let mappedSort = Self.mapImageSortMode(req.sort)
        let cacheKey = "\(req.query ?? "")|\(mappedSort ?? "")|\(req.favorite == true)|\(req.tagIDs ?? [])|\(req.personID ?? 0)|\(req.directory ?? "")"
        let cursorValue: JSONValue?
        if (req.offset ?? 0) == 0 {
            imageQueryCursors.removeValue(forKey: cacheKey)
            cursorValue = nil
        } else {
            cursorValue = JSONValue.parse(jsonString: imageQueryCursors[cacheKey])
        }
        let body = ImageQueryBody(
            keyword: req.query,
            directory: req.directory,
            tagIDs: req.tagIDs,
            personIDs: req.personID.map { [$0] },
            favoriteOnly: req.favorite,
            sortMode: mappedSort,
            cursor: cursorValue,
            limit: req.limit
        )
        let gen = switchGeneration
        let response: ImageQueryResponse = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/query",
            body: AnyEncodableBody(body)
        )
        if switchGeneration == gen {
            if let nextCursor = response.nextCursor, !nextCursor.isEmpty {
                imageQueryCursors[cacheKey] = nextCursor
            } else {
                imageQueryCursors.removeValue(forKey: cacheKey)
            }
        }
        return response
    }

    public func queryDirectoryImages(directory: String, cursor: String? = nil, limit: Int = 60) async throws -> ImageQueryResponse {
        let body: [String: JSONValue] = [
            "directory": .string(directory),
            "sort_mode": .string("name_asc"),
            "cursor": JSONValue.parse(jsonString: cursor) ?? .null,
            "limit": .int(Int64(limit)),
        ]
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/query",
            body: AnyEncodableBody(body)
        )
    }

    public func fetchImageDetail(id: Int) async throws -> ImageDetailResponse {
        try await requestJSON(path: "/api/ios/v1/images/\(id)")
    }

    public func rotateImage(id: Int, degrees: Int = 90) async throws -> ImageRotateResponse {
        try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/\(id)/rotate",
            body: AnyEncodableBody(ImageRotateRequest(degrees: degrees))
        )
    }

    public func patchImage(id: Int, body: ImagePatchRequest) async throws {
        try await requestVoid(
            method: "PATCH",
            path: "/api/ios/v1/images/\(id)",
            body: AnyEncodableBody(body)
        )
    }

    public func addImageTag(imageID: Int, tagID: Int) async throws {
        struct Body: Encodable {
            let tagID: Int
            enum CodingKeys: String, CodingKey { case tagID = "tag_id" }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/images/\(imageID)/tags",
            body: AnyEncodableBody(Body(tagID: tagID))
        )
    }

    public func removeImageTag(imageID: Int, tagID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/images/\(imageID)/tags/\(tagID)")
    }

    public func trashImage(id: Int, deleteFile: Bool) async throws {
        struct Body: Encodable {
            let deleteFile: Bool
            enum CodingKeys: String, CodingKey { case deleteFile = "delete_file" }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/images/\(id)/trash",
            body: AnyEncodableBody(Body(deleteFile: deleteFile))
        )
    }

    private struct PhotoMapBoundsBody: Encodable {
        let west: Double
        let south: Double
        let east: Double
        let north: Double
    }

    private struct PhotoMapPostBody: Encodable {
        let bounds: PhotoMapBoundsBody
        let zoom: Int
        let personIDs: [Int]
        let dateFrom: String
        let dateTo: String

        enum CodingKeys: String, CodingKey {
            case bounds
            case zoom
            case personIDs = "person_ids"
            case dateFrom = "date_from"
            case dateTo = "date_to"
        }
    }

    public func queryPhotoMap(_ req: PhotoMapQueryRequest) async throws -> PhotoMapResponse {
        let bounds = PhotoMapBoundsBody(
            west: req.west ?? -180,
            south: req.south ?? -85,
            east: req.east ?? 180,
            north: req.north ?? 85
        )
        let body = PhotoMapPostBody(
            bounds: bounds,
            zoom: req.zoom ?? 2,
            personIDs: [],
            dateFrom: "",
            dateTo: ""
        )
        self.lastPhotoMapQuery = body
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/map",
            body: AnyEncodableBody(body)
        )
    }

    public func fetchPhotoMapCluster(_ req: PhotoMapClusterRequest) async throws -> PhotoMapClusterResponse {
        struct ClusterBody: Encodable {
            let query: PhotoMapPostBody
            let cellKey: String
            let cursor: String
            let limit: Int

            enum CodingKeys: String, CodingKey {
                case query
                case cellKey = "cell_key"
                case cursor
                case limit
            }
        }
        let query = self.lastPhotoMapQuery ?? PhotoMapPostBody(
            bounds: PhotoMapBoundsBody(
                west: req.west ?? -180,
                south: req.south ?? -85,
                east: req.east ?? 180,
                north: req.north ?? 85
            ),
            zoom: 2,
            personIDs: [],
            dateFrom: "",
            dateTo: ""
        )
        let body = ClusterBody(
            query: query,
            cellKey: req.clusterKey,
            cursor: "",
            limit: req.limit ?? 120
        )
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/map/cluster",
            body: AnyEncodableBody(body)
        )
    }

    public func fetchAnniversaries(date: String? = nil) async throws -> AnniversariesResponse {
        var items: [URLQueryItem] = []
        if let date, !date.isEmpty {
            items.append(URLQueryItem(name: "date", value: date))
        }
        return try await requestJSON(path: "/api/ios/v1/anniversaries", queryItems: items)
    }

    // MARK: - Tags, People, Collections

    public func fetchTags() async throws -> [MediaTag] {
        let envelope: ListEnvelope<MediaTag> = try await requestJSON(path: "/api/ios/v1/tags")
        return envelope.items
    }

    public func createTag(name: String, color: String, category: String) async throws -> MediaTag {
        struct Body: Encodable {
            let name: String
            let color: String
            let category: String
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/tags",
            body: AnyEncodableBody(Body(name: name, color: color, category: category))
        )
    }

    public func fetchPeople(query: String = "", sort: String = "", limit: Int = 100) async throws -> [PersonItem] {
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if !sort.isEmpty { items.append(URLQueryItem(name: "sort", value: sort)) }
        let envelope: ListEnvelope<PersonItem> = try await requestJSON(path: "/api/ios/v1/people", queryItems: items)
        return envelope.items
    }

    public func fetchPersonDetail(id: Int) async throws -> PersonDetailResponse {
        try await requestJSON(path: "/api/ios/v1/people/\(id)")
    }

    public func fetchCollections(query: String = "", limit: Int = 100) async throws -> [CollectionItem] {
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        let envelope: ListEnvelope<CollectionItem> = try await requestJSON(path: "/api/ios/v1/collections", queryItems: items)
        return envelope.items
    }

    public func fetchCollectionDetail(id: Int) async throws -> CollectionDetailResponse {
        try await requestJSON(path: "/api/ios/v1/collections/\(id)")
    }

    // MARK: - Search & Explore & Short Feed

    public func unifiedSearch(query: String, limit: Int = 20) async throws -> UnifiedSearchResponse {
        try await requestJSON(
            path: "/api/ios/v1/search",
            queryItems: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "limit", value: String(limit))
            ]
        )
    }

    public func searchByImage(base64: String, videoID: Int? = nil, atMs: Int64? = nil, limit: Int = 24) async throws -> SceneSearchResponse {
        struct Body: Encodable {
            let imageBase64: String
            let videoID: Int?
            let atMs: Int64?
            let limit: Int
            enum CodingKeys: String, CodingKey {
                case imageBase64 = "image_base64"
                case videoID = "video_id"
                case atMs = "at_ms"
                case limit
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/search/by-image",
            body: AnyEncodableBody(Body(imageBase64: base64, videoID: videoID, atMs: atMs, limit: limit))
        )
    }

    public func openExplore(scope: String) async throws -> ExploreResult {
        try await requestJSON(
            path: "/api/ios/v1/explore/open",
            queryItems: [URLQueryItem(name: "scope", value: scope)]
        )
    }

    public func fetchExploreItems(_ req: ExploreItemsRequest) async throws -> ExploreCardsResponse {
        try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/explore/items",
            body: AnyEncodableBody(req)
        )
    }

    public func updateExplore(_ req: ExploreUpdateRequest) async throws -> ExploreResult {
        try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/explore/update",
            body: AnyEncodableBody(req)
        )
    }

    public func fetchShortFeedScopes() async throws -> [ShortFeedScope] {
        let envelope: ListEnvelope<ShortFeedScope> = try await requestJSON(path: "/api/ios/v1/short-feed/scopes")
        return envelope.items
    }

    public func fetchShortFeedNext(scope: String, media: String, exclude: [String]) async throws -> ShortFeedItem {
        var items: [URLQueryItem] = []
        if !scope.isEmpty { items.append(URLQueryItem(name: "scope", value: scope)) }
        if !media.isEmpty { items.append(URLQueryItem(name: "media", value: media)) }
        if !exclude.isEmpty {
            items.append(URLQueryItem(name: "exclude", value: exclude.joined(separator: ",")))
        }
        return try await requestJSON(
            path: "/api/ios/v1/short-feed/next",
            queryItems: items
        )
    }

    // MARK: - Watchlist, Charts, Diary, Recap, Insights

    public func fetchWatchlist(query: String = "", cursor: Int = 0, limit: Int = 40) async throws -> WatchlistResponse {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "cursor", value: String(cursor)),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        return try await requestJSON(path: "/api/ios/v1/watchlist", queryItems: items)
    }

    public func createWatchlist(title: String, kind: String) async throws {
        struct Body: Encodable {
            let title: String
            let kind: String
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/watchlist",
            body: AnyEncodableBody(Body(title: title, kind: kind))
        )
    }

    public func deleteWatchlist(id: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/watchlist/\(id)")
    }

    public func fetchCharts(year: Int, sort: String, page: Int) async throws -> MovieChartsResponse {
        try await requestJSON(
            path: "/api/ios/v1/charts",
            queryItems: [
                URLQueryItem(name: "year", value: String(year)),
                URLQueryItem(name: "sort", value: sort),
                URLQueryItem(name: "page", value: String(page))
            ]
        )
    }

    public func markChart(doubanID: String, mark: String) async throws {
        struct Body: Encodable {
            let mark: String
        }
        let encodedID = doubanID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doubanID
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/charts/\(encodedID)/mark",
            body: AnyEncodableBody(Body(mark: mark))
        )
    }

    public func fetchWatched() async throws -> WatchedResponse {
        try await requestJSON(path: "/api/ios/v1/watched")
    }

    public func saveDiary(_ req: DiarySaveRequest) async throws {
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/diary",
            body: AnyEncodableBody(req)
        )
    }

    public func deleteDiary(id: Int, revision: UInt64) async throws {
        try await requestVoid(
            method: "DELETE",
            path: "/api/ios/v1/diary/\(id)",
            queryItems: [URLQueryItem(name: "revision", value: String(revision))]
        )
    }

    public func fetchRecap(period: String, year: Int, month: Int) async throws -> RecapResponse {
        try await requestJSON(
            path: "/api/ios/v1/recap",
            queryItems: [
                URLQueryItem(name: "period", value: period),
                URLQueryItem(name: "year", value: String(year)),
                URLQueryItem(name: "month", value: String(month))
            ]
        )
    }

    public func fetchInsights() async throws -> InsightsResponse {
        try await requestJSON(path: "/api/ios/v1/insights")
    }

    // MARK: - Trash, Tasks, Queue, Remote, BT, Downloads

    public func fetchTrash(kind: String, limit: Int = 100) async throws -> TrashResponse {
        try await requestJSON(
            path: "/api/ios/v1/trash",
            queryItems: [
                URLQueryItem(name: "kind", value: kind),
                URLQueryItem(name: "limit", value: String(limit))
            ]
        )
    }

    public func restoreTrash(kind: String, ids: [Int]) async throws {
        struct Body: Encodable {
            let kind: String
            let ids: [Int]
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/trash/restore",
            body: AnyEncodableBody(Body(kind: kind, ids: ids))
        )
    }

    public func fetchTasks() async throws -> TasksResponse {
        let response: TasksResponse = try await requestJSON(path: "/api/ios/v1/tasks")
        self.activeTaskCount = response.activeCount
        return response
    }

    public func triggerTaskAction(_ req: TaskActionRequest) async throws {
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/tasks/action",
            body: AnyEncodableBody(req)
        )
    }

    public func fetchQueue() async throws -> QueueResponse {
        try await requestJSON(path: "/api/ios/v1/queue")
    }

    public func editQueue(_ req: QueueEditRequest) async throws -> QueueResponse {
        var normalized = req
        if normalized.action == "append" {
            normalized.action = "append_videos"
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/queue/edit",
            body: AnyEncodableBody(normalized)
        )
    }

    public func remotePlay(videoID: Int? = nil, queueEntryID: Int? = nil, queueRevision: UInt64? = nil) async throws {
        struct Body: Encodable {
            let videoID: Int?
            let queueEntryID: Int?
            let queueRevision: UInt64?
            enum CodingKeys: String, CodingKey {
                case videoID = "video_id"
                case queueEntryID = "queue_entry_id"
                case queueRevision = "queue_revision"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/remote/play",
            body: AnyEncodableBody(Body(videoID: videoID, queueEntryID: queueEntryID, queueRevision: queueRevision))
        )
    }

    public func remoteControl(action: String, token: String? = nil, revision: UInt64? = nil) async throws {
        struct Body: Encodable {
            let action: String
            let token: String?
            let revision: UInt64?
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/remote/control",
            body: AnyEncodableBody(Body(action: action, token: token, revision: revision))
        )
    }

    public func fetchBTStatus() async throws -> BTStatusResponse {
        try await requestJSON(path: "/api/ios/v1/bt/status")
    }

    public func searchBT(query: String, indexerIDs: [Int] = []) async throws -> BTSearchResponse {
        var items: [URLQueryItem] = [URLQueryItem(name: "q", value: query)]
        if !indexerIDs.isEmpty {
            items.append(URLQueryItem(name: "indexer_ids", value: indexerIDs.map(String.init).joined(separator: ",")))
        }
        return try await requestJSON(
            path: "/api/ios/v1/bt/search",
            queryItems: items
        )
    }

    public func fetchBTDetail(token: String) async throws -> BTResourceDetail {
        let encodedToken = token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? token
        return try await requestJSON(path: "/api/ios/v1/bt/detail/\(encodedToken)")
    }

    public func previewBT(token: String) async throws -> BTTaskItem {
        struct Body: Encodable { let token: String }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/bt/preview",
            body: AnyEncodableBody(Body(token: token))
        )
    }

    public func submitBT(_ req: BTSubmitRequest) async throws -> BTTaskItem {
        try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/bt/submit",
            body: AnyEncodableBody(req)
        )
    }

    public func controlBT(_ req: BTControlRequest) async throws -> BTTaskItem {
        try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/bt/control",
            body: AnyEncodableBody(req)
        )
    }

    public func fetchDownloads() async throws -> DownloadsResponse {
        try await requestJSON(path: "/api/ios/v1/downloads")
    }

    public func browserDownloadAction(id: String, action: String, videoID: Int? = nil) async throws {
        struct Body: Encodable {
            let action: String
            let videoID: Int?
            enum CodingKeys: String, CodingKey {
                case action
                case videoID = "video_id"
            }
        }
        let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/downloads/browser/\(encodedID)/action",
            body: AnyEncodableBody(Body(action: action, videoID: videoID))
        )
    }

    // MARK: - Authenticated Binary Fetch

    public func authenticatedData(path: String) async throws -> Data {
        let (data, _) = try await performRawRequest(method: "GET", path: path, accept: "*/*")
        return data
    }
}
