import AppKit
import Foundation
import Observation

enum APIError: LocalizedError, Sendable {
    case invalidURL
    case pinRequired
    case tokenRequired
    case pairRequired
    case httpStatus(Int, String, String)
    case requestTimeout(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的服务器地址"
        case .pinRequired:
            return "需要输入访问 PIN 码"
        case .tokenRequired:
            return "需要输入访问令牌（Access Token）"
        case .pairRequired:
            return "设备配对令牌无效，请在连接设置中更新"
        case .httpStatus(let status, let code, let message):
            if !message.isEmpty { return message }
            if !code.isEmpty { return "请求失败（HTTP \(status): \(code)）" }
            return "服务端错误（HTTP \(status)）"
        case .requestTimeout(let detail):
            return detail.isEmpty ? "请求超时" : detail
        case .networkError(let detail):
            return detail.isEmpty ? "网络连接失败" : detail
        }
    }

    var httpStatusCode: Int? {
        if case .httpStatus(let status, _, _) = self { return status }
        return nil
    }

    var errorCode: String? {
        if case .httpStatus(_, let code, _) = self, !code.isEmpty { return code }
        return nil
    }

    var isTimeout: Bool {
        switch self {
        case .requestTimeout:
            return true
        case .httpStatus(let status, let code, _):
            return status == 504 || code == VideoEditErrorCode.timeout
        default:
            return false
        }
    }

    var isConflict: Bool {
        if case .httpStatus(let status, let code, _) = self {
            return status == 409 || code == VideoEditErrorCode.projectConflict
        }
        return false
    }
}

private struct ErrorEnvelope: Decodable {
    let code: String?
    let error: String?
    let message: String?
}

private struct AnyEncodableBody: Encodable {
    private let _encode: (Encoder) throws -> Void
    init<T: Encodable>(_ value: T) { self._encode = value.encode(to:) }
    func encode(to encoder: Encoder) throws { try _encode(encoder) }
}

private struct ListEnvelope<Item: Decodable>: Decodable {
    let items: [Item]

    enum CodingKeys: String, CodingKey {
        case items, data, videos, tags, people, collections, scopes
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let direct = try? single.decode([Item].self) {
            items = direct
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        for key in [CodingKeys.items, .data, .videos, .tags, .people, .collections, .scopes] {
            if let list = try? c.decodeIfPresent([Item].self, forKey: key) {
                items = list
                return
            }
        }
        items = []
    }
}

@MainActor
@Observable
final class APIClient {
    private(set) var profile: ServerProfile
    private(set) var isConnected: Bool = false
    private(set) var serverName: String = "本机引擎"
    private(set) var capabilities: ServerCapabilities = ServerCapabilities()
    var pinRequired: Bool = false
    var tokenRequired: Bool = false
    var lastError: String?

    @ObservationIgnored private let keychain = KeychainStore.shared
    @ObservationIgnored private var pairingToken: String
    @ObservationIgnored private var sessionToken: String
    @ObservationIgnored private var apiSession: URLSession!
    @ObservationIgnored private var streamSession: URLSession!
    @ObservationIgnored private var longRequestSession: URLSession!
    @ObservationIgnored private let decoder = JSONDecoder()
    @ObservationIgnored private let encoder = JSONEncoder()
    @ObservationIgnored let imageCache = RemoteImageCache()
    @ObservationIgnored var onUnauthorized: (() -> Void)?

    init(profile: ServerProfile = .localDefault) {
        self.profile = profile
        self.serverName = profile.name
        self.pairingToken = keychain.load(account: keychain.tokenAccount(profileID: profile.id)) ?? ""
        self.sessionToken = keychain.load(account: keychain.sessionAccount(profileID: profile.id)) ?? ""
        rebuildSessions()
    }

    func switchProfile(_ newProfile: ServerProfile, tokenOverride: String? = nil) {
        profile = newProfile
        serverName = newProfile.name
        if let tokenOverride {
            pairingToken = tokenOverride
            if !tokenOverride.isEmpty {
                keychain.save(secret: tokenOverride, account: keychain.tokenAccount(profileID: newProfile.id))
            }
        } else {
            pairingToken = keychain.load(account: keychain.tokenAccount(profileID: newProfile.id)) ?? ""
        }
        sessionToken = keychain.load(account: keychain.sessionAccount(profileID: newProfile.id)) ?? ""
        isConnected = false
        pinRequired = false
        tokenRequired = false
        lastError = nil
        rebuildSessions()
        Task { await imageCache.clear() }
    }

    func updateSessionToken(_ token: String?) {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        sessionToken = trimmed
        if trimmed.isEmpty {
            keychain.delete(account: keychain.sessionAccount(profileID: profile.id))
        } else {
            keychain.save(secret: trimmed, account: keychain.sessionAccount(profileID: profile.id))
        }
    }

    private func rebuildSessions() {
        apiSession?.invalidateAndCancel()
        streamSession?.invalidateAndCancel()
        longRequestSession?.invalidateAndCancel()

        let delegate = TLSPinningDelegate(expectedFingerprint: profile.fingerprint)

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 150
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        apiSession = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)

        let sCfg = URLSessionConfiguration.default
        sCfg.timeoutIntervalForRequest = 30
        sCfg.timeoutIntervalForResource = 60 * 60 * 6
        sCfg.waitsForConnectivity = false
        sCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        sCfg.httpShouldSetCookies = true
        sCfg.httpCookieAcceptPolicy = .always
        streamSession = URLSession(configuration: sCfg, delegate: delegate, delegateQueue: nil)

        let lCfg = URLSessionConfiguration.default
        lCfg.timeoutIntervalForRequest = 630
        lCfg.timeoutIntervalForResource = 660
        lCfg.waitsForConnectivity = false
        lCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        lCfg.httpShouldSetCookies = true
        lCfg.httpCookieAcceptPolicy = .always
        longRequestSession = URLSession(configuration: lCfg, delegate: delegate, delegateQueue: nil)
    }

    func sessionForStreaming() -> URLSession {
        streamSession
    }

    func sessionForLongRequest() -> URLSession {
        longRequestSession
    }

    func authHeaders() -> [String: String] {
        var headers: [String: String] = [:]
        if !pairingToken.isEmpty {
            headers["X-CineInsight-iOS"] = pairingToken
        }
        if !sessionToken.isEmpty {
            headers["X-CineInsight-Session"] = sessionToken
        }
        return headers
    }

    func endpointURL(path: String, queryItems: [URLQueryItem] = []) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        guard var comps = URLComponents(string: profile.baseURLString + normalized) else { return nil }
        if !queryItems.isEmpty {
            var merged = comps.queryItems ?? []
            merged.append(contentsOf: queryItems)
            comps.queryItems = merged
        }
        return comps.url
    }

    func loadImage(path: String, queryItems: [URLQueryItem] = []) async -> NSImage? {
        guard let url = endpointURL(path: path, queryItems: queryItems) else { return nil }
        return await imageCache.image(for: url, headers: authHeaders(), session: apiSession)
    }

    // MARK: - Core HTTP Engine

    private func performRaw(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        body: AnyEncodableBody? = nil,
        accept: String = "application/json",
        timeout: TimeInterval? = nil,
        session: URLSession? = nil,
        disconnectOnTimeout: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = endpointURL(path: path, queryItems: queryItems) else {
            throw APIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let timeout {
            request.timeoutInterval = timeout
        }
        for (k, v) in authHeaders() {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(body)
        }

        let targetSession = session ?? apiSession!
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await targetSession.data(for: request)
        } catch let cancel as CancellationError {
            throw cancel
        } catch let urlErr as URLError {
            if urlErr.code == .cancelled { throw CancellationError() }
            let msg = describeURLError(urlErr)
            if urlErr.code == .timedOut && !disconnectOnTimeout {
                throw APIError.requestTimeout(msg)
            }
            lastError = msg
            isConnected = false
            throw APIError.networkError(msg)
        } catch {
            lastError = error.localizedDescription
            throw APIError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.networkError("无效的 HTTP 响应")
        }

        if (200...299).contains(http.statusCode) {
            isConnected = true
            lastError = nil
            return (data, http)
        }

        let env = try? decoder.decode(ErrorEnvelope.self, from: data)
        let code = (env?.code ?? env?.error ?? "").lowercased()
        let message = env?.message ?? ""

        if http.statusCode == 401 {
            let isAuthRoute = path == "/api/ios/v1/auth" || path == "/api/ios/v1/auth/status"
            if code == "token_required" {
                tokenRequired = true
                if !isAuthRoute { onUnauthorized?() }
                throw APIError.tokenRequired
            }
            pinRequired = true
            if !isAuthRoute { onUnauthorized?() }
            throw APIError.pinRequired
        }
        if http.statusCode == 403 && code == "pair_required" {
            isConnected = false
            throw APIError.pairRequired
        }

        let err = APIError.httpStatus(http.statusCode, code, message)
        if !err.isTimeout || disconnectOnTimeout {
            lastError = err.errorDescription
        }
        throw err
    }

    private func decodeCustomJSON<Response: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem],
        encodedBody: AnyEncodableBody?,
        timeout: TimeInterval,
        useLongSession: Bool,
        disconnectOnTimeout: Bool
    ) async throws -> Response {
        let (data, _) = try await performRaw(
            method: method,
            path: path,
            queryItems: queryItems,
            body: encodedBody,
            timeout: timeout,
            session: useLongSession ? longRequestSession : apiSession,
            disconnectOnTimeout: disconnectOnTimeout
        )
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            let msg = "解析响应失败：\(error.localizedDescription)"
            throw APIError.networkError(msg)
        }
    }

    func performCustomJSON<Body: Encodable, Response: Decodable>(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Body? = nil,
        timeout: TimeInterval,
        useLongSession: Bool = false,
        disconnectOnTimeout: Bool = false
    ) async throws -> Response {
        try await decodeCustomJSON(
            method: method,
            path: path,
            queryItems: queryItems,
            encodedBody: body.map { AnyEncodableBody($0) },
            timeout: timeout,
            useLongSession: useLongSession,
            disconnectOnTimeout: disconnectOnTimeout
        )
    }

    func performCustomJSON<Response: Decodable>(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        timeout: TimeInterval,
        useLongSession: Bool = false,
        disconnectOnTimeout: Bool = false
    ) async throws -> Response {
        try await decodeCustomJSON(
            method: method,
            path: path,
            queryItems: queryItems,
            encodedBody: nil,
            timeout: timeout,
            useLongSession: useLongSession,
            disconnectOnTimeout: disconnectOnTimeout
        )
    }

    func performCustomData(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        accept: String = "*/*",
        timeout: TimeInterval,
        useLongSession: Bool = false,
        disconnectOnTimeout: Bool = false
    ) async throws -> (Data, HTTPURLResponse) {
        try await performRaw(
            method: method,
            path: path,
            queryItems: queryItems,
            body: nil,
            accept: accept,
            timeout: timeout,
            session: useLongSession ? longRequestSession : apiSession,
            disconnectOnTimeout: disconnectOnTimeout
        )
    }

    private func requestJSON<T: Decodable>(
        method: String = "GET",
        path: String,
        queryItems: [URLQueryItem] = [],
        body: AnyEncodableBody? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        let (data, _) = try await performRaw(method: method, path: path, queryItems: queryItems, body: body, timeout: timeout)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let msg = "解析响应失败：\(error.localizedDescription)"
            lastError = msg
            throw APIError.networkError(msg)
        }
    }

    private func requestVoid(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: AnyEncodableBody? = nil
    ) async throws {
        _ = try await performRaw(method: method, path: path, queryItems: queryItems, body: body)
    }

    private func describeURLError(_ err: URLError) -> String {
        switch err.code {
        case .cannotConnectToHost, .cannotFindHost:
            return profile.isLocal ? "本机引擎未响应（127.0.0.1:18090）" : "无法连接服务器 \(profile.addressSummary)"
        case .timedOut:
            return "连接服务器超时"
        case .serverCertificateUntrusted, .secureConnectionFailed:
            return "TLS 证书校验未通过，请核对证书指纹"
        default:
            return err.localizedDescription
        }
    }

    // MARK: - Auth & Health

    func ping() async throws -> PingResponse {
        let resp: PingResponse = try await requestJSON(path: "/api/ios/v1/ping", timeout: 5)
        isConnected = resp.ok
        capabilities = resp.capabilities
        if !resp.serverName.isEmpty {
            serverName = profile.isLocal ? "本机引擎 · \(resp.serverName)" : resp.serverName
        }
        pinRequired = resp.pinRequired && !resp.pinAuthenticated
        return resp
    }

    func fetchAuthStatus() async throws -> AuthStatusResponse {
        let resp: AuthStatusResponse = try await requestJSON(path: "/api/ios/v1/auth/status", timeout: 5)
        isConnected = true
        capabilities = resp.capabilities
        pinRequired = resp.pinRequired && !resp.authenticated
        tokenRequired = resp.tokenRequired && !resp.authenticated
        if !resp.serverName.isEmpty {
            serverName = profile.isLocal ? "本机引擎 · \(resp.serverName)" : resp.serverName
        }
        return resp
    }

    func authenticate(pin: String? = nil, accessToken: String? = nil) async throws -> AuthResponse {
        struct Body: Encodable {
            let pin: String?
            let accessToken: String?
            enum CodingKeys: String, CodingKey {
                case pin
                case accessToken = "access_token"
            }
        }
        let resp: AuthResponse = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/auth",
            body: AnyEncodableBody(Body(pin: pin, accessToken: accessToken))
        )
        if !resp.sessionToken.isEmpty {
            updateSessionToken(resp.sessionToken)
        }
        pinRequired = false
        tokenRequired = false
        isConnected = true
        if let caps = resp.capabilities {
            capabilities = caps
        }
        return resp
    }

    // MARK: - Home

    func fetchHome() async throws -> HomeResponse {
        try await requestJSON(path: "/api/ios/v1/home")
    }

    func refreshTonight(excludeIDs: [Int] = [], limit: Int = 9) async throws -> [TonightItem] {
        struct Body: Encodable {
            let excludeIDs: [Int]
            let limit: Int
            enum CodingKeys: String, CodingKey {
                case excludeIDs = "exclude_ids"
                case limit
            }
        }
        let resp: TonightRefreshResponse = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/home/tonight/refresh",
            body: AnyEncodableBody(Body(excludeIDs: excludeIDs, limit: limit))
        )
        return resp.items
    }

    // MARK: - Library (Videos & Photos)

    func queryVideos(
        keyword: String = "",
        smartView: String? = nil,
        tagIDs: [Int] = [],
        personID: Int? = nil,
        collectionID: Int? = nil,
        sortMode: String = "added_desc",
        collapseVersions: Bool? = nil,
        cursor: String? = nil,
        limit: Int = 60
    ) async throws -> VideoQueryResponse {
        struct Body: Encodable {
            let keyword: String?
            let smartView: String?
            let tagIDs: [Int]?
            let personID: Int?
            let collectionID: Int?
            let sortMode: String
            let collapseVersions: Bool?
            let cursor: JSONValue?
            let limit: Int

            enum CodingKeys: String, CodingKey {
                case keyword
                case smartView = "smart_view"
                case tagIDs = "tag_ids"
                case personID = "person_id"
                case collectionID = "collection_id"
                case sortMode = "sort_mode"
                case collapseVersions = "collapse_versions"
                case cursor, limit
            }
        }
        let body = Body(
            keyword: keyword.isEmpty ? nil : keyword,
            smartView: smartView,
            tagIDs: tagIDs.isEmpty ? nil : tagIDs,
            personID: personID,
            collectionID: collectionID,
            sortMode: sortMode,
            collapseVersions: collapseVersions,
            cursor: JSONValue.parse(jsonString: cursor),
            limit: limit
        )
        return try await requestJSON(method: "POST", path: "/api/ios/v1/videos/query", body: AnyEncodableBody(body))
    }

    func queryImages(
        keyword: String = "",
        favoriteOnly: Bool = false,
        tagIDs: [Int] = [],
        sortMode: String = "added_desc",
        cursor: String? = nil,
        limit: Int = 80
    ) async throws -> ImageQueryResponse {
        struct Body: Encodable {
            let keyword: String?
            let favoriteOnly: Bool?
            let tagIDs: [Int]?
            let sortMode: String
            let cursor: JSONValue?
            let limit: Int

            enum CodingKeys: String, CodingKey {
                case keyword
                case favoriteOnly = "favorite_only"
                case tagIDs = "tag_ids"
                case sortMode = "sort_mode"
                case cursor, limit
            }
        }
        let body = Body(
            keyword: keyword.isEmpty ? nil : keyword,
            favoriteOnly: favoriteOnly ? true : nil,
            tagIDs: tagIDs.isEmpty ? nil : tagIDs,
            sortMode: sortMode,
            cursor: JSONValue.parse(jsonString: cursor),
            limit: limit
        )
        return try await requestJSON(method: "POST", path: "/api/ios/v1/images/query", body: AnyEncodableBody(body))
    }

    // MARK: - Video Detail, Local Info, Content Analysis, Mutations

    func fetchVideoDetail(id: Int) async throws -> VideoDetailResponse {
        try await requestJSON(path: "/api/ios/v1/videos/\(id)")
    }

    func fetchVideoLocalInfo(id: Int) async throws -> VideoLocalInfo {
        try await requestJSON(path: "/api/ios/v1/videos/\(id)/local-info", timeout: 5)
    }

    func patchVideo(
        id: Int,
        displayTitle: String? = nil,
        originalTitle: String? = nil,
        description: String? = nil,
        year: Int? = nil,
        clearYear: Bool = false,
        personalRating: Double? = nil,
        clearRating: Bool = false,
        favorite: Bool? = nil,
        watched: Bool? = nil
    ) async throws {
        struct Body: Encodable {
            let displayTitle: String?
            let originalTitle: String?
            let description: String?
            let year: Int?
            let clearYear: Bool?
            let personalRating: Double?
            let clearRating: Bool?
            let favorite: Bool?
            let watched: Bool?

            enum CodingKeys: String, CodingKey {
                case displayTitle = "display_title"
                case originalTitle = "original_title"
                case description, year, favorite, watched
                case clearYear = "clear_year"
                case personalRating = "personal_rating"
                case clearRating = "clear_rating"
            }
        }
        try await requestVoid(
            method: "PATCH",
            path: "/api/ios/v1/videos/\(id)",
            body: AnyEncodableBody(Body(
                displayTitle: displayTitle,
                originalTitle: originalTitle,
                description: description,
                year: year,
                clearYear: clearYear ? true : nil,
                personalRating: personalRating,
                clearRating: clearRating ? true : nil,
                favorite: favorite,
                watched: watched
            ))
        )
    }

    func reportWatchProgress(videoID: Int, position: Double, duration: Double, completed: Bool) async throws {
        struct Body: Encodable {
            let position: Double
            let duration: Double
            let completed: Bool
            let origin: String
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/progress",
            body: AnyEncodableBody(Body(position: position, duration: duration, completed: completed, origin: "resume"))
        )
    }

    func openControlledIINA(videoID: Int) async throws {
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/open-iina"
        )
    }

    struct SubtitleGenerationStatus: Decodable, Sendable {
        let videoID: Int
        let hasSubtitle: Bool
        let queueStatus: String
        let taskID: Int
        let lastJobStatus: String
        let lastJobMsg: String
        let supported: Bool
        let engineReady: Bool
        let srtPath: String

        enum CodingKeys: String, CodingKey {
            case videoID = "video_id"
            case hasSubtitle = "has_subtitle"
            case queueStatus = "queue_status"
            case taskID = "task_id"
            case lastJobStatus = "last_job_status"
            case lastJobMsg = "last_job_msg"
            case supported
            case engineReady = "engine_ready"
            case srtPath = "srt_path"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            videoID = c.decodeInt(.videoID)
            hasSubtitle = c.decodeBool(.hasSubtitle)
            queueStatus = c.decodeString(.queueStatus)
            taskID = c.decodeInt(.taskID)
            lastJobStatus = c.decodeString(.lastJobStatus)
            lastJobMsg = c.decodeString(.lastJobMsg)
            supported = c.decodeBool(.supported)
            engineReady = c.decodeBool(.engineReady)
            srtPath = c.decodeString(.srtPath)
        }
    }

    func fetchSubtitleGenerationStatus(videoID: Int) async throws -> SubtitleGenerationStatus {
        try await requestJSON(path: "/api/ios/v1/videos/\(videoID)/subtitle-generate")
    }

    func triggerSubtitleGeneration(videoID: Int, action: String = "start", sourceLang: String = "auto") async throws {
        struct Body: Encodable {
            let action: String
            let sourceLang: String
            enum CodingKeys: String, CodingKey {
                case action
                case sourceLang = "source_lang"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/subtitle-generate",
            body: AnyEncodableBody(Body(action: action, sourceLang: sourceLang))
        )
    }

    func downloadRawSRT(videoID: Int) async throws -> Data {
        let (data, _) = try await performRaw(
            path: "/api/ios/v1/videos/\(videoID)/subtitle",
            queryItems: [URLQueryItem(name: "format", value: "srt")]
        )
        return data
    }

    func addVideoTag(videoID: Int, tagID: Int) async throws {
        struct Body: Encodable {
            let tagID: Int
            enum CodingKeys: String, CodingKey { case tagID = "tag_id" }
        }
        try await requestVoid(method: "POST", path: "/api/ios/v1/videos/\(videoID)/tags", body: AnyEncodableBody(Body(tagID: tagID)))
    }

    func removeVideoTag(videoID: Int, tagID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/videos/\(videoID)/tags/\(tagID)")
    }

    func mutateVideoAITags(videoID: Int, action: String, candidateID: Int? = nil) async throws -> VideoAITagMutationResponse {
        struct Body: Encodable {
            let action: String
            let candidateID: Int?
            enum CodingKeys: String, CodingKey {
                case action
                case candidateID = "candidate_id"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/ai-tags",
            body: AnyEncodableBody(Body(action: action, candidateID: candidateID))
        )
    }

    func addVideoPerson(videoID: Int, personID: Int) async throws {
        struct Body: Encodable {
            let personID: Int
            enum CodingKeys: String, CodingKey { case personID = "person_id" }
        }
        try await requestVoid(method: "POST", path: "/api/ios/v1/videos/\(videoID)/people", body: AnyEncodableBody(Body(personID: personID)))
    }

    func removeVideoPerson(videoID: Int, personID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/videos/\(videoID)/people/\(personID)")
    }

    func addVideoCollection(videoID: Int, collectionID: Int) async throws {
        struct Body: Encodable {
            let collectionID: Int
            enum CodingKeys: String, CodingKey { case collectionID = "collection_id" }
        }
        try await requestVoid(method: "POST", path: "/api/ios/v1/videos/\(videoID)/collections", body: AnyEncodableBody(Body(collectionID: collectionID)))
    }

    func removeVideoCollection(videoID: Int, collectionID: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/videos/\(videoID)/collections/\(collectionID)")
    }

    func saveBookmark(videoID: Int, title: String, note: String, startMs: Int64, sourceVersion: String) async throws -> VideoBookmark {
        struct Body: Encodable {
            let title: String
            let note: String
            let startMs: Int64
            let sourceToken: String
            enum CodingKeys: String, CodingKey {
                case title, note
                case startMs = "start_ms"
                case sourceToken = "source_token"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/bookmarks",
            body: AnyEncodableBody(Body(title: title, note: note, startMs: startMs, sourceToken: sourceVersion))
        )
    }

    func deleteBookmark(videoID: Int, bookmarkID: Int, revision: UInt64) async throws {
        try await requestVoid(
            method: "DELETE",
            path: "/api/ios/v1/videos/\(videoID)/bookmarks/\(bookmarkID)",
            queryItems: [URLQueryItem(name: "revision", value: String(revision))]
        )
    }

    func trashVideo(id: Int, deleteFile: Bool, sourceVersion: String = "") async throws {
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

    // MARK: - Content Analysis

    func fetchContentAnalysis(videoID: Int) async throws -> VideoContentAnalysisPayload {
        try await requestJSON(path: "/api/ios/v1/videos/\(videoID)/content-analysis")
    }

    func startContentAnalysis(videoID: Int, qualityTier: String) async throws -> ContentAnalysisActionResponse {
        struct Body: Encodable {
            let action: String
            let qualityTier: String
            enum CodingKeys: String, CodingKey {
                case action
                case qualityTier = "quality_tier"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/content-analysis",
            body: AnyEncodableBody(Body(action: "start", qualityTier: qualityTier))
        )
    }

    func resumeContentAnalysis(videoID: Int, jobID: Int, allowPartial: Bool) async throws -> ContentAnalysisActionResponse {
        struct Body: Encodable {
            let action: String
            let jobID: Int
            let allowPartial: Bool
            enum CodingKeys: String, CodingKey {
                case action
                case jobID = "job_id"
                case allowPartial = "allow_partial"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/content-analysis",
            body: AnyEncodableBody(Body(action: "resume", jobID: jobID, allowPartial: allowPartial))
        )
    }

    func cancelContentAnalysis(videoID: Int, jobID: Int, revision: UInt64) async throws -> ContentAnalysisActionResponse {
        struct Body: Encodable {
            let action: String
            let jobID: Int
            let revision: UInt64
            enum CodingKeys: String, CodingKey {
                case action
                case jobID = "job_id"
                case revision
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/content-analysis",
            body: AnyEncodableBody(Body(action: "cancel", jobID: jobID, revision: revision))
        )
    }

    func deleteContentAnalysis(videoID: Int) async throws -> ContentAnalysisActionResponse {
        struct Body: Encodable { let action: String }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/content-analysis",
            body: AnyEncodableBody(Body(action: "delete"))
        )
    }

    // MARK: - Interactive Video QA

    func fetchVideoQAPreparation(videoID: Int) async throws -> VideoQAPreparation {
        try await requestJSON(path: "/api/ios/v1/videos/\(videoID)/qa")
    }

    func askVideoQA(
        videoID: Int,
        question: String,
        sessionID: String? = nil,
        requestID: String = UUID().uuidString,
        autoVisualInspect: Bool = true
    ) async throws -> VideoQAAnswer {
        struct Body: Encodable {
            let question: String
            let sessionID: String?
            let requestID: String
            let autoVisualInspect: Bool

            enum CodingKeys: String, CodingKey {
                case question
                case sessionID = "session_id"
                case requestID = "request_id"
                case autoVisualInspect = "auto_visual_inspect"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/qa",
            body: AnyEncodableBody(Body(
                question: question,
                sessionID: (sessionID?.isEmpty == false) ? sessionID : nil,
                requestID: requestID,
                autoVisualInspect: autoVisualInspect
            )),
            timeout: 120
        )
    }

    func cancelVideoQA(videoID: Int, requestID: String) async throws {
        struct Body: Encodable {
            let action: String
            let requestID: String
            enum CodingKeys: String, CodingKey {
                case action
                case requestID = "request_id"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/videos/\(videoID)/qa",
            body: AnyEncodableBody(Body(action: "cancel", requestID: requestID))
        )
    }

    // MARK: - Images Mutations

    func patchImage(id: Int, favorite: Bool? = nil, rating: Double? = nil, clearRating: Bool = false) async throws {
        struct Body: Encodable {
            let favorite: Bool?
            let personalRating: Double?
            let clearRating: Bool?
            enum CodingKeys: String, CodingKey {
                case favorite
                case personalRating = "personal_rating"
                case clearRating = "clear_rating"
            }
        }
        try await requestVoid(
            method: "PATCH",
            path: "/api/ios/v1/images/\(id)",
            body: AnyEncodableBody(Body(favorite: favorite, personalRating: rating, clearRating: clearRating ? true : nil))
        )
    }

    func rotateImage(id: Int, degrees: Int = 90) async throws {
        struct Body: Encodable { let degrees: Int }
        try await requestVoid(method: "POST", path: "/api/ios/v1/images/\(id)/rotate", body: AnyEncodableBody(Body(degrees: degrees)))
    }

    func trashImage(id: Int, deleteFile: Bool) async throws {
        struct Body: Encodable {
            let deleteFile: Bool
            enum CodingKeys: String, CodingKey { case deleteFile = "delete_file" }
        }
        try await requestVoid(method: "POST", path: "/api/ios/v1/images/\(id)/trash", body: AnyEncodableBody(Body(deleteFile: deleteFile)))
    }

    // MARK: - Tags, People, Collections

    func fetchTags() async throws -> [MediaTag] {
        let env: ListEnvelope<MediaTag> = try await requestJSON(path: "/api/ios/v1/tags")
        return env.items
    }

    func createTag(name: String, color: String = "#E5A93C", category: String = "") async throws -> MediaTag {
        struct Body: Encodable { let name: String; let color: String; let category: String }
        return try await requestJSON(method: "POST", path: "/api/ios/v1/tags", body: AnyEncodableBody(Body(name: name, color: color, category: category)))
    }

    func fetchPeople(query: String = "", sort: String = "count", limit: Int = 120) async throws -> [PersonItem] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if !sort.isEmpty { items.append(URLQueryItem(name: "sort", value: sort)) }
        let env: ListEnvelope<PersonItem> = try await requestJSON(path: "/api/ios/v1/people", queryItems: items)
        return env.items
    }

    func fetchPersonDetail(id: Int) async throws -> PersonDetailResponse {
        try await requestJSON(path: "/api/ios/v1/people/\(id)")
    }

    func createPerson(displayName: String, originalName: String) async throws -> PersonItem {
        struct Body: Encodable {
            let displayName: String
            let originalName: String
            enum CodingKeys: String, CodingKey {
                case displayName = "display_name"
                case originalName = "original_name"
            }
        }
        struct Resp: Decodable { let person: PersonItem }
        let r: Resp = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/people",
            body: AnyEncodableBody(Body(displayName: displayName, originalName: originalName))
        )
        return r.person
    }

    func updatePerson(id: Int, displayName: String, originalName: String) async throws -> PersonItem {
        struct Body: Encodable {
            let displayName: String
            let originalName: String
            enum CodingKeys: String, CodingKey {
                case displayName = "display_name"
                case originalName = "original_name"
            }
        }
        struct Resp: Decodable { let person: PersonItem }
        let r: Resp = try await requestJSON(
            method: "PATCH",
            path: "/api/ios/v1/people/\(id)",
            body: AnyEncodableBody(Body(displayName: displayName, originalName: originalName))
        )
        return r.person
    }

    func fetchCollections(query: String = "", limit: Int = 120) async throws -> [CollectionItem] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        let env: ListEnvelope<CollectionItem> = try await requestJSON(path: "/api/ios/v1/collections", queryItems: items)
        return env.items
    }

    func fetchCollectionDetail(id: Int) async throws -> CollectionDetailResponse {
        try await requestJSON(path: "/api/ios/v1/collections/\(id)")
    }

    func createCollection(name: String, description: String) async throws -> CollectionItem {
        struct Body: Encodable { let name: String; let description: String }
        struct Resp: Decodable { let collection: CollectionItem }
        let r: Resp = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/collections",
            body: AnyEncodableBody(Body(name: name, description: description))
        )
        return r.collection
    }

    func updateCollection(id: Int, name: String, description: String) async throws -> CollectionItem {
        struct Body: Encodable { let name: String; let description: String }
        struct Resp: Decodable { let collection: CollectionItem }
        let r: Resp = try await requestJSON(
            method: "PATCH",
            path: "/api/ios/v1/collections/\(id)",
            body: AnyEncodableBody(Body(name: name, description: description))
        )
        return r.collection
    }

    // MARK: - Explore & Short Feed

    func openExplore(scope: String) async throws -> ExploreResult {
        try await requestJSON(
            path: "/api/ios/v1/explore/open",
            queryItems: [URLQueryItem(name: "scope", value: scope)]
        )
    }

    func updateExplore(scope: String, action: String, itemKeys: [String] = []) async throws -> ExploreResult {
        struct Body: Encodable {
            let scope: String
            let action: String
            let itemKeys: [String]?
            enum CodingKeys: String, CodingKey {
                case scope, action
                case itemKeys = "item_keys"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/explore/update",
            body: AnyEncodableBody(Body(scope: scope, action: action, itemKeys: itemKeys.isEmpty ? nil : itemKeys))
        )
    }

    func fetchShortFeedScopes(media: String = "all") async throws -> [ShortFeedScope] {
        let env: ListEnvelope<ShortFeedScope> = try await requestJSON(
            path: "/api/ios/v1/short-feed/scopes",
            queryItems: media == "all" ? [] : [URLQueryItem(name: "media", value: media)]
        )
        return env.items
    }

    func fetchShortFeedNext(scope: String, media: String, exclude: [String]) async throws -> ShortFeedItem {
        var items: [URLQueryItem] = []
        if !scope.isEmpty { items.append(URLQueryItem(name: "scope", value: scope)) }
        if !media.isEmpty && media != "all" { items.append(URLQueryItem(name: "media", value: media)) }
        if !exclude.isEmpty { items.append(URLQueryItem(name: "exclude", value: exclude.joined(separator: ","))) }
        return try await requestJSON(path: "/api/ios/v1/short-feed/next", queryItems: items)
    }

    // MARK: - Discover & Downloads

    func fetchWatchlist(query: String = "") async throws -> WatchlistResponse {
        var items = [URLQueryItem(name: "limit", value: "100")]
        if !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        return try await requestJSON(path: "/api/ios/v1/watchlist", queryItems: items)
    }

    func createWatchlist(title: String, kind: String) async throws {
        struct Body: Encodable { let title: String; let kind: String }
        try await requestVoid(method: "POST", path: "/api/ios/v1/watchlist", body: AnyEncodableBody(Body(title: title, kind: kind)))
    }

    func deleteWatchlist(id: Int) async throws {
        try await requestVoid(method: "DELETE", path: "/api/ios/v1/watchlist/\(id)")
    }

    func retryWatchlistEnrichment(id: Int) async throws {
        try await requestVoid(method: "POST", path: "/api/ios/v1/watchlist/\(id)/retry")
    }

    func fetchCharts(year: Int, sort: String, page: Int = 1, showMarked: Bool = false, openYear: Bool = false) async throws -> MovieChartsResponse {
        var items = [
            URLQueryItem(name: "year", value: String(year)),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "page", value: String(page)),
        ]
        if showMarked { items.append(URLQueryItem(name: "show_marked", value: "true")) }
        if openYear { items.append(URLQueryItem(name: "open", value: "1")) }
        return try await requestJSON(path: "/api/ios/v1/charts", queryItems: items)
    }

    func refreshCharts(year: Int) async throws {
        struct Body: Encodable { let year: Int }
        try await requestVoid(method: "POST", path: "/api/ios/v1/charts/refresh", body: AnyEncodableBody(Body(year: year)))
    }

    func cancelChartsRefresh() async throws {
        try await requestVoid(method: "POST", path: "/api/ios/v1/charts/cancel")
    }

    func markChart(doubanID: String, mark: String) async throws {
        struct Body: Encodable { let mark: String }
        let encoded = doubanID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doubanID
        try await requestVoid(method: "POST", path: "/api/ios/v1/charts/\(encoded)/mark", body: AnyEncodableBody(Body(mark: mark)))
    }

    func fetchWatchedMovies() async throws -> [WatchedMovieYearGroupItem] {
        let resp: WatchedMoviesResponse = try await requestJSON(path: "/api/ios/v1/watched")
        return resp.movies
    }

    func fetchBTStatus() async throws -> BTStatusResponse {
        try await requestJSON(path: "/api/ios/v1/bt/status")
    }

    func searchBT(query: String, indexerIDs: [Int] = []) async throws -> BTSearchResponse {
        var items = [URLQueryItem(name: "q", value: query)]
        if !indexerIDs.isEmpty {
            items.append(URLQueryItem(name: "indexer_ids", value: indexerIDs.map(String.init).joined(separator: ",")))
        }
        return try await requestJSON(path: "/api/ios/v1/bt/search", queryItems: items, timeout: 40)
    }

    func fetchBTDetail(token: String) async throws -> BTResourceDetail {
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? token
        return try await requestJSON(path: "/api/ios/v1/bt/detail/\(encoded)", timeout: 30)
    }

    func submitBT(token: String, selectedFileIndexes: [Int]? = nil) async throws {
        struct Body: Encodable {
            let token: String
            let selectedFileIndexes: [Int]?
            enum CodingKeys: String, CodingKey {
                case token
                case selectedFileIndexes = "selected_file_indexes"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/bt/submit",
            body: AnyEncodableBody(Body(token: token, selectedFileIndexes: selectedFileIndexes))
        )
    }

    func controlBT(taskID: String, action: String, deleteFiles: Bool = false, revision: UInt64 = 0) async throws {
        struct Body: Encodable {
            let taskID: String
            let action: String
            let deleteFiles: Bool?
            let revision: UInt64?
            enum CodingKeys: String, CodingKey {
                case taskID = "task_id"
                case action
                case deleteFiles = "delete_files"
                case revision
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/bt/control",
            body: AnyEncodableBody(Body(taskID: taskID, action: action, deleteFiles: action == "delete" ? deleteFiles : nil, revision: revision > 0 ? revision : nil))
        )
    }

    func fetchDownloads() async throws -> DownloadsResponse {
        try await requestJSON(path: "/api/ios/v1/downloads")
    }

    func browserDownloadAction(id: String, action: String) async throws {
        struct Body: Encodable { let action: String }
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        try await requestVoid(method: "POST", path: "/api/ios/v1/downloads/browser/\(encoded)/action", body: AnyEncodableBody(Body(action: action)))
    }

    // MARK: - Inbox, Tasks & Trash

    func fetchTasks() async throws -> TasksResponse {
        try await requestJSON(path: "/api/ios/v1/tasks")
    }

    func triggerTaskAction(action: String, taskKey: String = "") async throws {
        struct Body: Encodable {
            let action: String
            let taskKey: String?
            enum CodingKeys: String, CodingKey {
                case action
                case taskKey = "task_key"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/tasks/action",
            body: AnyEncodableBody(Body(action: action, taskKey: taskKey.isEmpty ? nil : taskKey))
        )
    }

    func fetchInbox() async throws -> InboxResponse {
        try await requestJSON(path: "/api/ios/v1/inbox")
    }

    func mutateInboxAITags(kind: String = "video", action: String, candidateID: Int? = nil, candidateIDs: [Int]? = nil) async throws {
        struct Body: Encodable {
            let kind: String
            let action: String
            let candidateID: Int?
            let candidateIDs: [Int]?
            enum CodingKeys: String, CodingKey {
                case kind, action
                case candidateID = "candidate_id"
                case candidateIDs = "candidate_ids"
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/inbox/ai-tags",
            body: AnyEncodableBody(Body(kind: kind, action: action, candidateID: candidateID, candidateIDs: candidateIDs))
        )
    }

    // MARK: - Duplicate & Redundancy Cleanup

    func fetchCleanupStatus() async throws -> CleanupStatusResponse {
        try await requestJSON(path: "/api/ios/v1/cleanup/status")
    }

    func startCleanupAnalysis(kind: String) async throws -> CleanupStatusResponse {
        struct Body: Encodable { let kind: String }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/cleanup/start",
            body: AnyEncodableBody(Body(kind: kind))
        )
    }

    func cancelCleanupAnalysis(kind: String) async throws {
        struct Body: Encodable { let kind: String }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/cleanup/cancel",
            body: AnyEncodableBody(Body(kind: kind))
        )
    }

    func dismissCleanupGroup(dismissKind: String, ids: [Int], memberID: Int, category: String) async throws {
        struct Body: Encodable {
            let dismissKind: String
            let ids: [Int]
            let memberID: Int
            let category: String
            enum CodingKeys: String, CodingKey {
                case dismissKind = "dismiss_kind"
                case ids
                case memberID = "member_id"
                case category
            }
        }
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/cleanup/dismiss",
            body: AnyEncodableBody(Body(dismissKind: dismissKind, ids: ids, memberID: memberID, category: category))
        )
    }

    func executeCleanup(kind: String, deleteFile: Bool, merges: [CleanupMergeInput], deleteIDs: [Int]) async throws -> CleanupExecuteResponse {
        struct Body: Encodable {
            let kind: String
            let deleteFile: Bool
            let merges: [CleanupMergeInput]
            let deleteIDs: [Int]
            enum CodingKeys: String, CodingKey {
                case kind
                case deleteFile = "delete_file"
                case merges
                case deleteIDs = "delete_ids"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/cleanup/execute",
            body: AnyEncodableBody(Body(kind: kind, deleteFile: deleteFile, merges: merges, deleteIDs: deleteIDs)),
            timeout: 120
        )
    }

    // MARK: - Lossless Image Compression & JXL

    func fetchImageLosslessStatus() async throws -> ImageJXLStatus {
        let env: ImageJXLStatusEnvelope = try await requestJSON(path: "/api/ios/v1/images/lossless/status")
        return env.jxl
    }

    func previewImageLossless(
        directory: String = "",
        minSizeMB: Int = 0,
        imageIDs: [Int] = [],
        includeSubdirs: Bool = true
    ) async throws -> ImageJXLPreview {
        struct Body: Encodable {
            let directory: String
            let minSizeMB: Int
            let imageIDs: [Int]
            let includeSubdirs: Bool
            enum CodingKeys: String, CodingKey {
                case directory
                case minSizeMB = "min_size_mb"
                case imageIDs = "image_ids"
                case includeSubdirs = "include_subdirs"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/lossless/preview",
            body: AnyEncodableBody(Body(directory: directory, minSizeMB: minSizeMB, imageIDs: imageIDs, includeSubdirs: includeSubdirs))
        )
    }

    func startImageLossless(
        directory: String = "",
        minSizeMB: Int = 0,
        imageIDs: [Int] = [],
        includeSubdirs: Bool = true,
        allowPermanentDeleteWhenTrashUnavailable: Bool = false,
        effort: Int = 7,
        repairCorruptJPEG: Bool = false
    ) async throws -> ImageJXLStatus {
        struct Body: Encodable {
            let directory: String
            let minSizeMB: Int
            let imageIDs: [Int]
            let includeSubdirs: Bool
            let allowPermanentDeleteWhenTrashUnavailable: Bool
            let effort: Int
            let repairCorruptJPEG: Bool
            enum CodingKeys: String, CodingKey {
                case directory, effort
                case minSizeMB = "min_size_mb"
                case imageIDs = "image_ids"
                case includeSubdirs = "include_subdirs"
                case allowPermanentDeleteWhenTrashUnavailable = "allow_permanent_delete_when_trash_unavailable"
                case repairCorruptJPEG = "repair_corrupt_jpeg"
            }
        }
        let env: ImageJXLStatusEnvelope = try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/lossless/start",
            body: AnyEncodableBody(Body(
                directory: directory,
                minSizeMB: minSizeMB,
                imageIDs: imageIDs,
                includeSubdirs: includeSubdirs,
                allowPermanentDeleteWhenTrashUnavailable: allowPermanentDeleteWhenTrashUnavailable,
                effort: effort,
                repairCorruptJPEG: repairCorruptJPEG
            ))
        )
        return env.jxl
    }

    func cancelImageLossless() async throws {
        struct EmptyBody: Encodable {}
        try await requestVoid(
            method: "POST",
            path: "/api/ios/v1/images/lossless/cancel",
            body: AnyEncodableBody(EmptyBody())
        )
    }

    func singleImageLossless(imageID: Int, action: String, allowPermanentDelete: Bool = false) async throws -> SingleImageLosslessResponse {
        struct Body: Encodable {
            let imageID: Int
            let action: String
            let allowPermanentDelete: Bool
            enum CodingKeys: String, CodingKey {
                case imageID = "image_id"
                case action
                case allowPermanentDelete = "allow_permanent_delete"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/images/lossless/single",
            body: AnyEncodableBody(Body(imageID: imageID, action: action, allowPermanentDelete: allowPermanentDelete)),
            timeout: 120
        )
    }

    func fetchTrash(kind: String) async throws -> TrashResponse {
        try await requestJSON(
            path: "/api/ios/v1/trash",
            queryItems: [
                URLQueryItem(name: "kind", value: kind),
                URLQueryItem(name: "limit", value: "100"),
            ]
        )
    }

    func restoreTrash(kind: String, ids: [Int]) async throws {
        struct Body: Encodable { let kind: String; let ids: [Int] }
        try await requestVoid(method: "POST", path: "/api/ios/v1/trash/restore", body: AnyEncodableBody(Body(kind: kind, ids: ids)))
    }

    // MARK: - Settings, Directories, AI Probe, Mobile Access, Backups

    func fetchSettings() async throws -> SettingsPayload {
        try await requestJSON(path: "/api/ios/v1/settings")
    }

    func updateSettingsPatch(_ patch: [String: JSONValue]) async throws -> SettingsPayload {
        try await requestJSON(method: "PUT", path: "/api/ios/v1/settings", body: AnyEncodableBody(patch))
    }

    func probeAIConnection(slot: String, baseURL: String, apiKey: String, model: String, checkVision: Bool) async throws -> AIConnectionProbeResult {
        struct Body: Encodable {
            let slot: String
            let baseURL: String
            let apiKey: String
            let model: String
            let checkVision: Bool
            enum CodingKeys: String, CodingKey {
                case slot, model
                case baseURL = "base_url"
                case apiKey = "api_key"
                case checkVision = "check_vision"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/ai/probe",
            body: AnyEncodableBody(Body(slot: slot, baseURL: baseURL, apiKey: apiKey, model: model, checkVision: checkVision)),
            timeout: 35
        )
    }

    func fetchDirectories() async throws -> DirectoriesResponse {
        try await requestJSON(path: "/api/ios/v1/directories")
    }

    func addDirectory(kind: String, path: String, alias: String = "") async throws -> DirectoriesResponse {
        struct Body: Encodable { let kind: String; let path: String; let alias: String }
        return try await requestJSON(method: "POST", path: "/api/ios/v1/directories", body: AnyEncodableBody(Body(kind: kind, path: path, alias: alias)))
    }

    func deleteDirectory(id: Int, kind: String) async throws {
        try await requestVoid(
            method: "DELETE",
            path: "/api/ios/v1/directories/\(id)",
            queryItems: [URLQueryItem(name: "kind", value: kind)]
        )
    }

    func browseServerFilesystem(path: String? = nil) async throws -> FSBrowseResponse {
        var items: [URLQueryItem] = []
        if let path, !path.isEmpty {
            items.append(URLQueryItem(name: "path", value: path))
        }
        return try await requestJSON(path: "/api/ios/v1/fs/browse", queryItems: items)
    }

    func updateMobileAccess(enabled: Bool, pin: String = "", clearPIN: Bool = false) async throws -> IOSPairingInfo {
        struct Body: Encodable {
            let enabled: Bool
            let pin: String
            let clearPIN: Bool
            enum CodingKeys: String, CodingKey {
                case enabled, pin
                case clearPIN = "clear_pin"
            }
        }
        return try await requestJSON(
            method: "POST",
            path: "/api/ios/v1/mobile-access",
            body: AnyEncodableBody(Body(enabled: enabled, pin: pin, clearPIN: clearPIN))
        )
    }

    func createBackup() async throws -> BackupsResponse {
        struct Body: Encodable { let action: String }
        return try await requestJSON(method: "POST", path: "/api/ios/v1/backups", body: AnyEncodableBody(Body(action: "create")), timeout: 90)
    }
}
