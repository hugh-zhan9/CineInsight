import Darwin
import Foundation
import Observation
import Security
import UIKit

private struct UpstreamSnapshot: Sendable {
    let session: URLSession
    let url: URL
    let headers: [String: String]
}

private struct MediaFileMetadata: Codable, Sendable {
    let totalSize: Int64
    let contentType: String
    let etag: String
}

public struct ProxyDiagnosticSnapshot: Sendable {
    public let videoID: Int
    public let stage: String
    public let detail: String
    public let timestamp: Date
}

private struct ChunkFetchResult: Sendable {
    let data: Data
    let fromCache: Bool
    let elapsedSeconds: Double
}

private enum ProxyError: Error {
    case notConfigured
    case upstreamStatus(Int)
    case invalidUpstreamMetadata
    case invalidRange
    case connectionClosed
    case ioFailure
}

// MARK: - Background Proxy Engine Actor

private actor MediaProxyEngine {
    static let chunkSize: Int64 = 4 * 1024 * 1024 // 4 MiB
    static let maxCacheBytes: Int64 = 6 * 1024 * 1024 * 1024 // 6 GiB
    static let minFreeDiskBytes: Int64 = 1 * 1024 * 1024 * 1024 // 1 GiB

    let baseCacheRoot: URL
    let cacheRoot: URL
    private let refreshUpstream: (@Sendable (Int) async -> UpstreamSnapshot?)?
    private var metadataCache: [String: MediaFileMetadata] = [:]
    private var inFlightChunks: [String: Task<ChunkFetchResult, Error>] = [:]
    private var prefetchTasks: [String: Task<Void, Never>] = [:]
    private var lastEvictionAt: Date = .distantPast
    private var activeProtectedFolderPath: String?

    init(
        baseCacheRoot: URL,
        cacheRoot: URL,
        refreshUpstream: (@Sendable (Int) async -> UpstreamSnapshot?)? = nil
    ) {
        self.baseCacheRoot = baseCacheRoot
        self.cacheRoot = cacheRoot
        self.refreshUpstream = refreshUpstream
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }

    // MARK: - Path Helpers

    nonisolated static func sanitizedVersion(_ version: String) -> String {
        let filtered = version.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" }
        let value = String(String.UnicodeScalarView(filtered))
        return value.isEmpty ? "v0" : String(value.prefix(64))
    }

    nonisolated static func folderName(videoID: Int, version: String) -> String {
        "\(videoID)_\(sanitizedVersion(version))"
    }

    nonisolated func videoDirectory(videoID: Int, version: String) -> URL {
        cacheRoot.appendingPathComponent(Self.folderName(videoID: videoID, version: version), isDirectory: true)
    }

    nonisolated func chunkFileURL(videoID: Int, version: String, chunkIndex: Int) -> URL {
        videoDirectory(videoID: videoID, version: version)
            .appendingPathComponent("chunk_\(chunkIndex).bin", isDirectory: false)
    }

    nonisolated func metadataFileURL(videoID: Int, version: String) -> URL {
        videoDirectory(videoID: videoID, version: version)
            .appendingPathComponent("meta.json", isDirectory: false)
    }

    private nonisolated static func readPersistedMetadata(at url: URL) -> MediaFileMetadata? {
        guard let data = try? Data(contentsOf: url),
              let meta = try? JSONDecoder().decode(MediaFileMetadata.self, from: data),
              meta.totalSize > 0
        else {
            return nil
        }
        return meta
    }

    private nonisolated static func writePersistedMetadata(_ meta: MediaFileMetadata, to url: URL, directory: URL) {
        guard let data = try? JSONEncoder().encode(meta) else { return }
        writeChunkAtomically(data: data, to: url, directory: directory)
    }

    func primeMetadata(videoID: Int, version: String, totalSize: Int64, contentType: String = "video/mp4") {
        guard videoID > 0, totalSize > 0 else { return }
        let key = Self.folderName(videoID: videoID, version: version)
        if let existing = metadataCache[key], existing.totalSize == totalSize {
            return
        }
        let ct = contentType.isEmpty ? "video/mp4" : contentType
        let meta = MediaFileMetadata(totalSize: totalSize, contentType: ct, etag: "\"\(key)\"")
        metadataCache[key] = meta
        Self.writePersistedMetadata(
            meta,
            to: metadataFileURL(videoID: videoID, version: version),
            directory: videoDirectory(videoID: videoID, version: version)
        )
    }

    func invalidateMetadata(videoID: Int, version: String) {
        let key = Self.folderName(videoID: videoID, version: version)
        metadataCache.removeValue(forKey: key)
        try? FileManager.default.removeItem(at: metadataFileURL(videoID: videoID, version: version))
    }

    func setActiveProtectedVideo(videoID: Int, version: String) {
        activeProtectedFolderPath = videoDirectory(videoID: videoID, version: version).path
    }

    func cancelAllTasks() {
        for task in inFlightChunks.values { task.cancel() }
        inFlightChunks.removeAll()
        for task in prefetchTasks.values { task.cancel() }
        prefetchTasks.removeAll()
        metadataCache.removeAll()
        activeProtectedFolderPath = nil
    }

    // MARK: - Metadata Probe

    func resolveMetadata(videoID: Int, version: String, upstream: UpstreamSnapshot) async throws -> MediaFileMetadata {
        let key = Self.folderName(videoID: videoID, version: version)
        if let cached = metadataCache[key] {
            return cached
        }

        let metaURL = metadataFileURL(videoID: videoID, version: version)
        if let persisted = Self.readPersistedMetadata(at: metaURL) {
            metadataCache[key] = persisted
            return persisted
        }

        // Try HEAD first
        var headReq = URLRequest(url: upstream.url)
        headReq.httpMethod = "HEAD"
        for (header, value) in upstream.headers {
            headReq.setValue(value, forHTTPHeaderField: header)
        }

        if let (_, response) = try? await upstream.session.data(for: headReq),
           let http = response as? HTTPURLResponse {
            if (200...299).contains(http.statusCode) {
                let length = parseContentLength(http)
                let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? "video/mp4"
                let etag = http.value(forHTTPHeaderField: "ETag") ?? "\"\(key)\""
                if length > 0 {
                    let meta = MediaFileMetadata(totalSize: length, contentType: contentType, etag: etag)
                    metadataCache[key] = meta
                    Self.writePersistedMetadata(meta, to: metaURL, directory: videoDirectory(videoID: videoID, version: version))
                    return meta
                }
            } else if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 404 {
                throw ProxyError.upstreamStatus(http.statusCode)
            }
        }

        // Fallback: 1-byte Range GET to obtain total length from Content-Range
        var probeReq = URLRequest(url: upstream.url)
        probeReq.httpMethod = "GET"
        probeReq.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        for (header, value) in upstream.headers {
            probeReq.setValue(value, forHTTPHeaderField: header)
        }

        let (_, response) = try await upstream.session.data(for: probeReq)
        guard let http = response as? HTTPURLResponse else {
            throw ProxyError.invalidUpstreamMetadata
        }
        guard (200...299).contains(http.statusCode) else {
            throw ProxyError.upstreamStatus(http.statusCode)
        }

        let total = parseTotalSizeFromContentRange(http.value(forHTTPHeaderField: "Content-Range"))
            ?? parseContentLength(http)
        guard total > 0 else {
            throw ProxyError.invalidUpstreamMetadata
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? "video/mp4"
        let etag = http.value(forHTTPHeaderField: "ETag") ?? "\"\(key)\""
        let meta = MediaFileMetadata(totalSize: total, contentType: contentType, etag: etag)
        metadataCache[key] = meta
        Self.writePersistedMetadata(meta, to: metaURL, directory: videoDirectory(videoID: videoID, version: version))
        return meta
    }

    private func parseContentLength(_ http: HTTPURLResponse) -> Int64 {
        if let raw = http.value(forHTTPHeaderField: "Content-Length"), let val = Int64(raw), val > 0 {
            return val
        }
        return http.expectedContentLength > 0 ? http.expectedContentLength : 0
    }

    private func parseTotalSizeFromContentRange(_ header: String?) -> Int64? {
        guard let header, let slash = header.lastIndex(of: "/") else { return nil }
        let suffix = header[header.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        return Int64(suffix)
    }

    // MARK: - Chunk Fetching & Caching

    func fetchChunk(
        videoID: Int,
        version: String,
        chunkIndex: Int,
        totalSize: Int64,
        upstream: UpstreamSnapshot
    ) async throws -> ChunkFetchResult {
        let chunkStart = Int64(chunkIndex) * Self.chunkSize
        guard chunkStart < totalSize else { throw ProxyError.invalidRange }
        let chunkEnd = min(totalSize - 1, chunkStart + Self.chunkSize - 1)
        let expectedLen = Int(chunkEnd - chunkStart + 1)

        let fileURL = chunkFileURL(videoID: videoID, version: version, chunkIndex: chunkIndex)
        if let diskData = readCachedChunk(at: fileURL, expectedLength: expectedLen) {
            return ChunkFetchResult(data: diskData, fromCache: true, elapsedSeconds: 0)
        }

        let chunkKey = "\(Self.folderName(videoID: videoID, version: version)):\(chunkIndex)"
        if let existing = inFlightChunks[chunkKey] {
            return try await existing.value
        }

        let dirURL = videoDirectory(videoID: videoID, version: version)
        let refreshUpstream = self.refreshUpstream
        let task = Task<ChunkFetchResult, Error> {
            var activeUpstream = upstream
            var lastErr: Error?
            for attempt in 0..<2 {
                var request = URLRequest(url: activeUpstream.url)
                request.httpMethod = "GET"
                request.setValue("bytes=\(chunkStart)-\(chunkEnd)", forHTTPHeaderField: "Range")
                for (header, value) in activeUpstream.headers {
                    request.setValue(value, forHTTPHeaderField: header)
                }

                do {
                    let start = CFAbsoluteTimeGetCurrent()
                    let (data, response) = try await activeUpstream.session.data(for: request)
                    let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - start)

                    guard let http = response as? HTTPURLResponse else {
                        throw ProxyError.invalidUpstreamMetadata
                    }
                    guard http.statusCode == 206 || http.statusCode == 200 else {
                        if http.statusCode == 416 {
                            self.invalidateMetadata(videoID: videoID, version: version)
                        }
                        throw ProxyError.upstreamStatus(http.statusCode)
                    }

                    let chunkBytes: Data
                    if http.statusCode == 200 && Int64(data.count) > Int64(expectedLen) {
                        let s = Int(chunkStart)
                        let e = min(data.count, s + expectedLen)
                        chunkBytes = data.subdata(in: s..<e)
                    } else {
                        chunkBytes = data
                    }

                    guard chunkBytes.count == expectedLen else {
                        self.invalidateMetadata(videoID: videoID, version: version)
                        throw ProxyError.ioFailure
                    }

                    Self.writeChunkAtomically(data: chunkBytes, to: fileURL, directory: dirURL)
                    return ChunkFetchResult(data: chunkBytes, fromCache: false, elapsedSeconds: elapsed)
                } catch let urlErr as URLError where attempt == 0 && !Task.isCancelled {
                    lastErr = urlErr
                    try? await Task.sleep(for: .milliseconds(250))
                    if let refreshed = await refreshUpstream?(videoID) {
                        activeUpstream = refreshed
                    }
                    continue
                } catch {
                    throw error
                }
            }
            throw lastErr ?? ProxyError.ioFailure
        }

        inFlightChunks[chunkKey] = task
        do {
            let result = try await task.value
            inFlightChunks.removeValue(forKey: chunkKey)
            evictIfNeeded(force: false)
            return result
        } catch {
            inFlightChunks.removeValue(forKey: chunkKey)
            throw error
        }
    }

    func scheduleLookahead(
        videoID: Int,
        version: String,
        afterChunkIndex: Int,
        totalSize: Int64,
        upstream: UpstreamSnapshot
    ) {
        let totalChunks = Int((totalSize + Self.chunkSize - 1) / Self.chunkSize)
        for offset in 1...2 {
            let nextIdx = afterChunkIndex + offset
            guard nextIdx < totalChunks else { break }

            let chunkStart = Int64(nextIdx) * Self.chunkSize
            let expectedLen = Int(min(totalSize - 1, chunkStart + Self.chunkSize - 1) - chunkStart + 1)
            let fileURL = chunkFileURL(videoID: videoID, version: version, chunkIndex: nextIdx)
            if Self.chunkExistsWithSize(at: fileURL, expectedLength: expectedLen) {
                continue
            }

            let key = "\(Self.folderName(videoID: videoID, version: version)):\(nextIdx)"
            if inFlightChunks[key] != nil || prefetchTasks[key] != nil {
                continue
            }

            // Cap concurrent lookahead tasks to avoid saturating Wi-Fi.
            if prefetchTasks.count >= 4 {
                break
            }

            prefetchTasks[key] = Task(priority: .utility) { [weak self] in
                guard let self else { return }
                _ = try? await self.fetchChunk(
                    videoID: videoID,
                    version: version,
                    chunkIndex: nextIdx,
                    totalSize: totalSize,
                    upstream: upstream
                )
                await self.finishPrefetch(key: key)
            }
        }
    }

    private func finishPrefetch(key: String) {
        prefetchTasks.removeValue(forKey: key)
    }

    // MARK: - Cache Disk Operations & LRU Eviction

    private func readCachedChunk(at url: URL, expectedLength: Int) -> Data? {
        guard Self.chunkExistsWithSize(at: url, expectedLength: expectedLength),
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              data.count == expectedLength
        else {
            return nil
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    nonisolated static func chunkExistsWithSize(at url: URL, expectedLength: Int) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              values.fileSize == expectedLength
        else {
            return false
        }
        return true
    }

    private nonisolated static func writeChunkAtomically(data: Data, to targetURL: URL, directory: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let tmpURL = directory.appendingPathComponent(".\(targetURL.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmpURL, options: [])
            if fm.fileExists(atPath: targetURL.path) {
                try? fm.removeItem(at: targetURL)
            }
            try fm.moveItem(at: tmpURL, to: targetURL)
        } catch {
            try? fm.removeItem(at: tmpURL)
        }
    }

    func evictIfNeeded(force: Bool) {
        let now = Date()
        if !force && now.timeIntervalSince(lastEvictionAt) < 8.0 {
            return
        }
        lastEvictionAt = now

        let fm = FileManager.default
        let availableBytes = Self.availableDiskSpace(at: baseCacheRoot)
        let neededForFreeSpace: Int64 = availableBytes < Self.minFreeDiskBytes
            ? (Self.minFreeDiskBytes - availableBytes) + (128 * 1024 * 1024)
            : 0

        let files = Self.enumerateCachedChunks(root: baseCacheRoot)
        var totalBytes = files.reduce(Int64(0)) { $0 + $1.size }
        let excessOverLimit = max(Int64(0), totalBytes - Self.maxCacheBytes)
        var bytesToFree = max(excessOverLimit, neededForFreeSpace)
        guard bytesToFree > 0 else { return }

        // Sort oldest-modified first; defer active video's folder unless disk space is critically low.
        let protected = activeProtectedFolderPath
        let sorted = files.sorted { lhs, rhs in
            let lhsProtected = lhs.folderPath == protected
            let rhsProtected = rhs.folderPath == protected
            if lhsProtected != rhsProtected {
                return !lhsProtected
            }
            return lhs.modified < rhs.modified
        }

        for entry in sorted where bytesToFree > 0 {
            if entry.folderPath == protected && neededForFreeSpace == 0 {
                continue
            }
            if (try? fm.removeItem(at: entry.url)) != nil {
                totalBytes -= entry.size
                bytesToFree -= entry.size
            }
        }

        // Clean empty <videoID>_<version> subdirectories under each Mac namespace
        if let macDirs = try? fm.contentsOfDirectory(at: baseCacheRoot, includingPropertiesForKeys: nil) {
            for macDir in macDirs {
                guard let videoDirs = try? fm.contentsOfDirectory(at: macDir, includingPropertiesForKeys: nil) else { continue }
                for folder in videoDirs {
                    if let contents = try? fm.contentsOfDirectory(atPath: folder.path), contents.isEmpty {
                        try? fm.removeItem(at: folder)
                    }
                }
            }
        }
    }

    func clearVideoCache(videoID: Int) {
        let prefix = "\(videoID)_"
        metadataCache = metadataCache.filter { !$0.key.hasPrefix(prefix) }
        for (key, task) in prefetchTasks where key.hasPrefix(prefix) {
            task.cancel()
            prefetchTasks.removeValue(forKey: key)
        }
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: nil) {
            for url in entries where url.lastPathComponent.hasPrefix(prefix) {
                try? fm.removeItem(at: url)
            }
        }
    }

    func clearAll() {
        metadataCache.removeAll()
        for task in prefetchTasks.values { task.cancel() }
        prefetchTasks.removeAll()
        let fm = FileManager.default
        try? fm.removeItem(at: cacheRoot)
        try? fm.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
    }

    nonisolated static func enumerateCachedChunks(root: URL) -> [(url: URL, folderPath: String, size: Int64, modified: Date)] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return []
        }
        var results: [(url: URL, folderPath: String, size: Int64, modified: Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "bin",
                  let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true
            else {
                continue
            }
            let size = Int64(values.fileSize ?? 0)
            let modified = values.contentModificationDate ?? .distantPast
            let folderPath = fileURL.deletingLastPathComponent().path
            results.append((fileURL, folderPath, size, modified))
        }
        return results
    }

    nonisolated static func availableDiskSpace(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        if let normal = values?.volumeAvailableCapacity, normal > 0 {
            return Int64(normal)
        }
        return Int64.max
    }
}

// MARK: - LocalMediaProxy

@MainActor
@Observable
public final class LocalMediaProxy {
    public private(set) var networkMbps: Double = 0
    public private(set) var cachedHitBytes: Int64 = 0
    public private(set) var totalServedBytes: Int64 = 0
    public private(set) var activeFullCaches: [Int: Double] = [:]
    public private(set) var listeningPort: UInt16 = 0
    public private(set) var isRunning: Bool = false
    public private(set) var lastDiagnostic: ProxyDiagnosticSnapshot?

    @ObservationIgnored private weak var apiClient: APIClient?
    @ObservationIgnored private let baseCacheRoot: URL
    @ObservationIgnored private var currentMacID: String?
    @ObservationIgnored private var switchGeneration: UInt64 = 0
    @ObservationIgnored private nonisolated(unsafe) var nonce: String = ""
    @ObservationIgnored private nonisolated(unsafe) var nonceBytes: [UInt8] = []
    @ObservationIgnored private nonisolated(unsafe) var engine: MediaProxyEngine?
    @ObservationIgnored private nonisolated(unsafe) var activeClientConnections: [UUID: (fd: Int32, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private let listenerQueue = DispatchQueue(label: "com.cineinsight.ios.mediaproxy.listener", qos: .userInitiated)
    @ObservationIgnored private let clientIOQueue = DispatchQueue(label: "com.cineinsight.ios.mediaproxy.io", qos: .userInitiated, attributes: .concurrent)
    @ObservationIgnored private let stateLock = NSLock()
    @ObservationIgnored private nonisolated(unsafe) var listenSource: DispatchSourceRead?
    @ObservationIgnored private nonisolated(unsafe) var listeningFD: Int32 = -1
    @ObservationIgnored private nonisolated(unsafe) var syncedPort: UInt16 = 0
    @ObservationIgnored private var fullCacheTasks: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private nonisolated(unsafe) var foregroundObserver: NSObjectProtocol?

    public static func baseCacheDirectory() -> URL {
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return cachesDir.appendingPathComponent("CineInsightMediaCache", isDirectory: true)
    }

    public static func macCacheDirectory(forMacID macID: String) -> URL {
        baseCacheDirectory().appendingPathComponent(macID, isDirectory: true)
    }

    public nonisolated static func removeDiskCache(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = cachesDir
            .appendingPathComponent("CineInsightMediaCache", isDirectory: true)
            .appendingPathComponent(macID, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    public nonisolated static func migrateLegacyCache(toMacID macID: String?) {
        let fm = FileManager.default
        let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let baseRoot = cachesDir.appendingPathComponent("CineInsightMediaCache", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(at: baseRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return
        }
        let legacyEntries = entries.filter { !PairingConfig.isValidHex64($0.lastPathComponent) }
        guard !legacyEntries.isEmpty else { return }

        if let macID, !macID.isEmpty {
            let targetDir = baseRoot.appendingPathComponent(macID, isDirectory: true)
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
            for item in legacyEntries {
                let dst = targetDir.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: dst.path) {
                    try? fm.removeItem(at: item)
                } else {
                    try? fm.moveItem(at: item, to: dst)
                }
            }
        } else {
            for item in legacyEntries {
                try? fm.removeItem(at: item)
            }
        }
    }

    private static func generateNonce() -> (String, [UInt8]) {
        var randomBytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        let hexNonce = randomBytes.map { String(format: "%02x", $0) }.joined()
        return (hexNonce, Array(hexNonce.utf8))
    }

    private func makeEngine(forMacID macID: String) -> MediaProxyEngine {
        let macRoot = baseCacheRoot.appendingPathComponent(macID, isDirectory: true)
        return MediaProxyEngine(baseCacheRoot: baseCacheRoot, cacheRoot: macRoot) { [weak apiClient] videoID in
            await Self.refreshUpstreamSnapshot(client: apiClient, expectedMacID: macID, videoID: videoID)
        }
    }

    private nonisolated func currentEngine() -> MediaProxyEngine? {
        stateLock.lock()
        let current = engine
        stateLock.unlock()
        return current
    }

    private nonisolated func currentNonce() -> (String, [UInt8]) {
        stateLock.lock()
        let pair = (nonce, nonceBytes)
        stateLock.unlock()
        return pair
    }

    @discardableResult
    private func swapEngine(to newEngine: MediaProxyEngine?) -> MediaProxyEngine? {
        stateLock.lock()
        let old = engine
        engine = newEngine
        stateLock.unlock()
        return old
    }

    private func rotateNonce() {
        let (hex, bytes) = Self.generateNonce()
        stateLock.lock()
        nonce = hex
        nonceBytes = bytes
        stateLock.unlock()
    }

    private nonisolated func unregisterClientConnection(_ id: UUID) {
        stateLock.withLock {
            _ = activeClientConnections.removeValue(forKey: id)
        }
    }

    private func cancelActiveClientConnections() {
        let conns: [(fd: Int32, task: Task<Void, Never>)] = stateLock.withLock {
            let values = Array(activeClientConnections.values)
            activeClientConnections.removeAll()
            for entry in values {
                _ = Darwin.shutdown(entry.fd, SHUT_RDWR)
            }
            return values
        }
        for entry in conns {
            entry.task.cancel()
        }
    }

    public init(apiClient: APIClient) {
        self.apiClient = apiClient

        let (hexNonce, bytes) = Self.generateNonce()
        self.nonce = hexNonce
        self.nonceBytes = bytes

        self.baseCacheRoot = Self.baseCacheDirectory()
        try? FileManager.default.createDirectory(at: baseCacheRoot, withIntermediateDirectories: true)

        if let macID = apiClient.currentMacID {
            self.currentMacID = macID
            self.engine = makeEngine(forMacID: macID)
        }

        apiClient.onRemoveMacMediaCache = { [weak self] macID in
            self?.removeCache(forMacID: macID)
        }

        self.foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentMacID != nil else { return }
                _ = self.ensureListeningPort()
            }
        }

        if currentMacID != nil {
            start()
        }
    }

    public func switchMac(to macID: String?) {
        let hasEngine = (currentEngine() != nil)
        if currentMacID == macID && hasEngine == (macID != nil) {
            return
        }
        switchGeneration &+= 1
        cancelAllFullCaches()
        cancelActiveClientConnections()
        networkMbps = 0
        cachedHitBytes = 0
        totalServedBytes = 0
        lastDiagnostic = nil
        rotateNonce()

        currentMacID = macID
        let newEngine = macID.map { makeEngine(forMacID: $0) }
        if let oldEngine = swapEngine(to: newEngine) {
            Task { await oldEngine.cancelAllTasks() }
        }
    }

    public func removeCache(forMacID macID: String) {
        guard !macID.isEmpty else { return }
        if currentMacID == macID {
            switchGeneration &+= 1
            cancelAllFullCaches()
            cancelActiveClientConnections()
            networkMbps = 0
            cachedHitBytes = 0
            totalServedBytes = 0
            lastDiagnostic = nil
            rotateNonce()
            currentMacID = nil
            let oldEngine = swapEngine(to: nil)
            Task {
                await oldEngine?.cancelAllTasks()
                Self.removeDiskCache(forMacID: macID)
            }
        } else {
            Self.removeDiskCache(forMacID: macID)
        }
    }

    deinit {
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        listenSource?.cancel()
    }

    // MARK: - POSIX IPv4 Loopback Listener Lifecycle

    public func start() {
        stateLock.lock()
        let existingPort = syncedPort
        let existingActive = listenSource != nil && listeningFD >= 0 && existingPort > 0
        stateLock.unlock()

        if existingActive && Self.isLoopbackPortReachable(existingPort) {
            if listeningPort != existingPort || !isRunning {
                listeningPort = existingPort
                isRunning = true
            }
            return
        }

        // Tear down any dead/reclaimed socket before binding a fresh IPv4 loopback port.
        stateLock.lock()
        let staleSource = listenSource
        listenSource = nil
        listeningFD = -1
        syncedPort = 0
        stateLock.unlock()
        staleSource?.cancel()

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            let errNo = errno
            listeningPort = 0
            isRunning = false
            recordDiagnostic(videoID: 0, stage: "listener_socket_failed", detail: "socket() errno=\(errNo)")
            return
        }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let errNo = errno
            Darwin.close(fd)
            listeningPort = 0
            isRunning = false
            recordDiagnostic(videoID: 0, stage: "listener_bind_failed", detail: "bind(127.0.0.1:0) errno=\(errNo)")
            return
        }

        guard Darwin.listen(fd, 64) == 0 else {
            let errNo = errno
            Darwin.close(fd)
            listeningPort = 0
            isRunning = false
            recordDiagnostic(videoID: 0, stage: "listener_listen_failed", detail: "listen() errno=\(errNo)")
            return
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &boundLen)
            }
        }
        let port = nameResult == 0 ? UInt16(bigEndian: boundAddr.sin_port) : 0
        guard port > 0 else {
            Darwin.close(fd)
            listeningPort = 0
            isRunning = false
            recordDiagnostic(videoID: 0, stage: "listener_port_failed", detail: "getsockname() returned port 0")
            return
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: listenerQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections(listenFD: fd, source: source)
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }

        stateLock.lock()
        self.listenSource = source
        self.listeningFD = fd
        self.syncedPort = port
        stateLock.unlock()

        source.resume()
        listeningPort = port
        isRunning = true
    }

    public func stop() {
        cancelAllFullCaches()
        cancelActiveClientConnections()
        stateLock.lock()
        let activeSource = listenSource
        listenSource = nil
        listeningFD = -1
        syncedPort = 0
        stateLock.unlock()
        activeSource?.cancel()
        listeningPort = 0
        isRunning = false
    }

    public func proxyURL(forVideoID id: Int, sourceVersion: String) -> URL? {
        guard id > 0, currentMacID != nil else { return nil }
        let port = ensureListeningPort()
        guard port > 0 else { return nil }

        let (activeNonce, _) = currentNonce()
        let safeVer = MediaProxyEngine.sanitizedVersion(sourceVersion)
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = "/v1/\(activeNonce)/video/\(id)"
        components.queryItems = [URLQueryItem(name: "v", value: safeVer)]
        return components.url
    }

    private func ensureListeningPort() -> UInt16 {
        stateLock.lock()
        let existing = syncedPort
        let hasActive = listenSource != nil && listeningFD >= 0 && existing > 0
        stateLock.unlock()

        if hasActive && Self.isLoopbackPortReachable(existing) {
            if listeningPort != existing || !isRunning {
                listeningPort = existing
                isRunning = true
            }
            return existing
        }

        start()

        stateLock.lock()
        let resolved = syncedPort
        stateLock.unlock()
        if resolved > 0 && (listeningPort != resolved || !isRunning) {
            listeningPort = resolved
            isRunning = true
        }
        return resolved
    }

    private nonisolated static func isLoopbackPortReachable(_ port: UInt16) -> Bool {
        guard port > 0 else { return false }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var yes: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private nonisolated func acceptPendingConnections(listenFD: Int32, source: DispatchSourceRead) {
        while true {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
            }

            if clientFD >= 0 {
                handleIncomingFD(clientFD)
                continue
            }

            let errNo = errno
            if errNo == EAGAIN || errNo == EWOULDBLOCK || errNo == EINTR || errNo == ECONNABORTED {
                break
            }

            // Listening socket became invalid (e.g. reclaimed by iOS in background); clear so next play restarts cleanly.
            stateLock.lock()
            let matchesCurrent = (self.listeningFD == listenFD)
            if matchesCurrent {
                self.listenSource = nil
                self.listeningFD = -1
                self.syncedPort = 0
            }
            stateLock.unlock()

            if matchesCurrent {
                source.cancel()
                Task { @MainActor [weak self] in
                    self?.listeningPort = 0
                    self?.isRunning = false
                    self?.recordDiagnostic(videoID: 0, stage: "listener_reclaimed", detail: "accept() errno=\(errNo)")
                }
            }
            break
        }
    }

    public func primeMetadata(videoID: Int, version: String, totalSize: Int64, contentType: String = "video/mp4") async {
        guard videoID > 0, totalSize > 0, let engine = currentEngine() else { return }
        let safeVersion = MediaProxyEngine.sanitizedVersion(version)
        await engine.primeMetadata(videoID: videoID, version: safeVersion, totalSize: totalSize, contentType: contentType)
    }

    public func diagnosticSummary(forVideoID videoID: Int) -> String? {
        if let diag = lastDiagnostic {
            let isRelevant = diag.videoID == 0 || diag.videoID == videoID
            if isRelevant && Date().timeIntervalSince(diag.timestamp) < 60 {
                return "[\(diag.stage)] \(diag.detail)"
            }
        }
        return "[no_proxy_request] port=\(listeningPort) running=\(isRunning)"
    }

    private func recordDiagnostic(videoID: Int, stage: String, detail: String) {
        lastDiagnostic = ProxyDiagnosticSnapshot(videoID: videoID, stage: stage, detail: detail, timestamp: Date())
    }

    // MARK: - Explicit Full-Video Pre-Cache ("先缓存整片")

    public func startFullCache(videoID: Int, version: String, totalSize: Int64) {
        guard videoID > 0, let activeEngine = currentEngine() else { return }
        fullCacheTasks[videoID]?.cancel()
        activeFullCaches[videoID] = 0.0

        let gen = switchGeneration
        let safeVersion = MediaProxyEngine.sanitizedVersion(version)
        let upstream = makeUpstreamSnapshot(videoID: videoID)

        fullCacheTasks[videoID] = Task(priority: .utility) { [weak self] in
            guard let self, let upstream else {
                await MainActor.run {
                    guard let self, self.switchGeneration == gen else { return }
                    self.activeFullCaches.removeValue(forKey: videoID)
                    self.fullCacheTasks.removeValue(forKey: videoID)
                }
                return
            }

            do {
                let resolvedSize: Int64
                if totalSize > 0 {
                    resolvedSize = totalSize
                    await activeEngine.primeMetadata(videoID: videoID, version: safeVersion, totalSize: totalSize)
                } else {
                    let meta = try await activeEngine.resolveMetadata(videoID: videoID, version: safeVersion, upstream: upstream)
                    resolvedSize = meta.totalSize
                }

                guard resolvedSize > 0 else {
                    await MainActor.run {
                        guard self.switchGeneration == gen else { return }
                        self.activeFullCaches.removeValue(forKey: videoID)
                        self.fullCacheTasks.removeValue(forKey: videoID)
                    }
                    return
                }

                await activeEngine.setActiveProtectedVideo(videoID: videoID, version: safeVersion)
                let totalChunks = Int((resolvedSize + MediaProxyEngine.chunkSize - 1) / MediaProxyEngine.chunkSize)
                var completedChunks = 0

                // Count already cached chunks first for accurate initial progress.
                var pendingIndices: [Int] = []
                pendingIndices.reserveCapacity(totalChunks)
                for idx in 0..<totalChunks {
                    let chunkStart = Int64(idx) * MediaProxyEngine.chunkSize
                    let expectedLen = Int(min(resolvedSize - 1, chunkStart + MediaProxyEngine.chunkSize - 1) - chunkStart + 1)
                    let fileURL = activeEngine.chunkFileURL(videoID: videoID, version: safeVersion, chunkIndex: idx)
                    if MediaProxyEngine.chunkExistsWithSize(at: fileURL, expectedLength: expectedLen) {
                        completedChunks += 1
                    } else {
                        pendingIndices.append(idx)
                    }
                }

                await MainActor.run {
                    guard self.switchGeneration == gen else { return }
                    self.activeFullCaches[videoID] = totalChunks > 0 ? Double(completedChunks) / Double(totalChunks) : 1.0
                }

                // Download missing chunks with bounded concurrency (2 concurrent workers).
                var nextPos = 0
                try await withThrowingTaskGroup(of: ChunkFetchResult.self) { group in
                    let maxConcurrent = 2
                    while nextPos < pendingIndices.count && nextPos < maxConcurrent {
                        let idx = pendingIndices[nextPos]
                        nextPos += 1
                        group.addTask {
                            try await activeEngine.fetchChunk(
                                videoID: videoID,
                                version: safeVersion,
                                chunkIndex: idx,
                                totalSize: resolvedSize,
                                upstream: upstream
                            )
                        }
                    }

                    while let result = try await group.next() {
                        try Task.checkCancellation()
                        completedChunks += 1
                        let progress = Double(completedChunks) / Double(totalChunks)
                        await MainActor.run {
                            guard self.switchGeneration == gen else { return }
                            self.recordTelemetry(bytes: Int64(result.data.count), fromCache: result.fromCache, elapsedSeconds: result.elapsedSeconds)
                            self.activeFullCaches[videoID] = min(1.0, progress)
                        }

                        if nextPos < pendingIndices.count {
                            let idx = pendingIndices[nextPos]
                            nextPos += 1
                            group.addTask {
                                try await activeEngine.fetchChunk(
                                    videoID: videoID,
                                    version: safeVersion,
                                    chunkIndex: idx,
                                    totalSize: resolvedSize,
                                    upstream: upstream
                                )
                            }
                        }
                    }
                }

                await activeEngine.evictIfNeeded(force: true)
                await MainActor.run {
                    guard self.switchGeneration == gen else { return }
                    self.activeFullCaches[videoID] = 1.0
                    self.fullCacheTasks.removeValue(forKey: videoID)
                }
            } catch {
                await MainActor.run {
                    guard self.switchGeneration == gen else { return }
                    self.activeFullCaches.removeValue(forKey: videoID)
                    self.fullCacheTasks.removeValue(forKey: videoID)
                }
            }
        }
    }

    public func cancelFullCache(videoID: Int) {
        fullCacheTasks[videoID]?.cancel()
        fullCacheTasks.removeValue(forKey: videoID)
        activeFullCaches.removeValue(forKey: videoID)
    }

    private func cancelAllFullCaches() {
        for task in fullCacheTasks.values {
            task.cancel()
        }
        fullCacheTasks.removeAll()
        activeFullCaches.removeAll()
    }

    public func fullCacheProgress(videoID: Int) -> Double? {
        activeFullCaches[videoID]
    }

    public func isFullyCached(videoID: Int, version: String, totalSize: Int64) -> Bool {
        guard videoID > 0, totalSize > 0, let activeEngine = currentEngine() else { return false }
        let safeVersion = MediaProxyEngine.sanitizedVersion(version)
        let totalChunks = Int((totalSize + MediaProxyEngine.chunkSize - 1) / MediaProxyEngine.chunkSize)
        guard totalChunks > 0 else { return false }

        for idx in 0..<totalChunks {
            let chunkStart = Int64(idx) * MediaProxyEngine.chunkSize
            let expectedLen = Int(min(totalSize - 1, chunkStart + MediaProxyEngine.chunkSize - 1) - chunkStart + 1)
            let url = activeEngine.chunkFileURL(videoID: videoID, version: safeVersion, chunkIndex: idx)
            if !MediaProxyEngine.chunkExistsWithSize(at: url, expectedLength: expectedLen) {
                return false
            }
        }
        return true
    }

    public func clearCache(videoID: Int) {
        cancelFullCache(videoID: videoID)
        guard let activeEngine = currentEngine() else { return }
        Task {
            await activeEngine.clearVideoCache(videoID: videoID)
        }
    }

    public func clearAllCache() {
        cancelAllFullCaches()
        cachedHitBytes = 0
        totalServedBytes = 0
        networkMbps = 0
        guard let activeEngine = currentEngine() else { return }
        Task {
            await activeEngine.clearAll()
        }
    }

    public func totalCacheBytes() -> Int64 {
        guard let macID = currentMacID else { return 0 }
        return MediaProxyEngine.enumerateCachedChunks(root: Self.macCacheDirectory(forMacID: macID))
            .reduce(Int64(0)) { $0 + $1.size }
    }

    // MARK: - Telemetry & Upstream Snapshot

    private static func makeUpstreamSnapshot(client: APIClient, videoID: Int) -> UpstreamSnapshot? {
        guard let session = client.urlSessionForProxy(),
              let url = client.endpointURL(path: "/api/ios/v1/media/video/\(videoID)")
        else {
            return nil
        }
        return UpstreamSnapshot(session: session, url: url, headers: client.authHeaders())
    }

    private static func refreshUpstreamSnapshot(client: APIClient?, expectedMacID: String, videoID: Int) async -> UpstreamSnapshot? {
        guard let client, client.currentMacID == expectedMacID else { return nil }
        _ = await client.reselectHost()
        guard client.currentMacID == expectedMacID else { return nil }
        return makeUpstreamSnapshot(client: client, videoID: videoID)
    }

    private func makeUpstreamSnapshot(videoID: Int) -> UpstreamSnapshot? {
        guard let client = apiClient else { return nil }
        return Self.makeUpstreamSnapshot(client: client, videoID: videoID)
    }

    private func recordTelemetry(bytes: Int64, fromCache: Bool, elapsedSeconds: Double) {
        totalServedBytes += bytes
        if fromCache {
            cachedHitBytes += bytes
        } else if elapsedSeconds > 0 {
            let instantMbps = (Double(bytes) * 8.0) / (elapsedSeconds * 1_000_000.0)
            if networkMbps <= 0 {
                networkMbps = instantMbps
            } else {
                networkMbps = networkMbps * 0.65 + instantMbps * 0.35
            }
        }
    }

    // MARK: - Loopback HTTP Connection Handling (POSIX Sockets)

    private nonisolated func handleIncomingFD(_ clientFD: Int32) {
        var yes: Int32 = 1
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = Darwin.setsockopt(clientFD, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
        let flags = Darwin.fcntl(clientFD, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK)
        }
        var recvTimeout = timeval(tv_sec: 15, tv_usec: 0)
        var sendTimeout = timeval(tv_sec: 30, tv_usec: 0)
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &recvTimeout, socklen_t(MemoryLayout<timeval>.size))
        _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout, socklen_t(MemoryLayout<timeval>.size))

        let connID = UUID()
        stateLock.withLock {
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else {
                    Darwin.close(clientFD)
                    return
                }
                await self.serveClientFD(clientFD, connectionID: connID)
            }
            activeClientConnections[connID] = (clientFD, task)
        }
    }

    private nonisolated func serveClientFD(_ fd: Int32, connectionID: UUID) async {
        defer {
            unregisterClientConnection(connectionID)
            Darwin.close(fd)
        }

        let headerRead = await readHTTPHeaders(from: fd)
        guard case .headers(let headerData) = headerRead else {
            // Silent close on empty health-check probe or immediate peer EOF.
            if case .malformed = headerRead {
                await sendSimpleResponse(fd, status: "400 Bad Request")
                await finishClientFD(fd)
            }
            return
        }

        guard let request = parseHTTPRequest(headerData) else {
            await sendSimpleResponse(fd, status: "400 Bad Request")
            await finishClientFD(fd)
            return
        }

        guard request.method == "GET" || request.method == "HEAD" else {
            await sendSimpleResponse(fd, status: "405 Method Not Allowed")
            await finishClientFD(fd)
            return
        }

        guard let target = parseProxyTarget(pathAndQuery: request.target) else {
            await MainActor.run {
                self.recordDiagnostic(videoID: 0, stage: "proxy_403", detail: "本地代理请求路径或令牌无效：\(request.target)")
            }
            await sendSimpleResponse(fd, status: "403 Forbidden")
            await finishClientFD(fd)
            return
        }

        let snapshotInfo: (engine: MediaProxyEngine, upstream: UpstreamSnapshot, gen: UInt64)? = await MainActor.run {
            guard let activeEngine = self.currentEngine(),
                  let upstream = self.makeUpstreamSnapshot(videoID: target.videoID)
            else {
                self.recordDiagnostic(videoID: target.videoID, stage: "proxy_503", detail: "未配对或上游连接不可用")
                return nil
            }
            return (activeEngine, upstream, self.switchGeneration)
        }
        guard let (activeEngine, upstream, gen) = snapshotInfo else {
            await sendSimpleResponse(fd, status: "503 Service Unavailable")
            await finishClientFD(fd)
            return
        }

        await activeEngine.setActiveProtectedVideo(videoID: target.videoID, version: target.version)
        await MainActor.run {
            guard self.switchGeneration == gen else { return }
            self.recordDiagnostic(
                videoID: target.videoID,
                stage: "req_\(request.method.lowercased())",
                detail: "range=\(request.headers["range"] ?? "none")"
            )
        }

        let metadata: MediaFileMetadata
        do {
            metadata = try await activeEngine.resolveMetadata(videoID: target.videoID, version: target.version, upstream: upstream)
        } catch ProxyError.upstreamStatus(let code) {
            await MainActor.run {
                guard self.switchGeneration == gen else { return }
                self.recordDiagnostic(videoID: target.videoID, stage: "meta_http_\(code)", detail: "Mac 服务端返回 HTTP \(code)")
            }
            await sendSimpleResponse(fd, status: "\(code) Upstream Error")
            await finishClientFD(fd)
            return
        } catch {
            await MainActor.run {
                guard self.switchGeneration == gen else { return }
                self.recordDiagnostic(videoID: target.videoID, stage: "meta_502", detail: "读取片源元数据失败：\(error.localizedDescription)")
            }
            await sendSimpleResponse(fd, status: "502 Bad Gateway")
            await finishClientFD(fd)
            return
        }

        let totalSize = metadata.totalSize
        let rangeResult = parseByteRange(header: request.headers["range"], totalSize: totalSize)
        guard let (rangeStart, rangeEnd, isPartial) = rangeResult else {
            let extra = "Content-Range: bytes */\(totalSize)\r\n"
            await sendSimpleResponse(fd, status: "416 Range Not Satisfiable", extraHeaders: extra)
            await finishClientFD(fd)
            return
        }

        let contentLength = rangeEnd - rangeStart + 1
        var headerLines = isPartial
            ? "HTTP/1.1 206 Partial Content\r\n"
            : "HTTP/1.1 200 OK\r\n"
        headerLines += "Content-Type: \(metadata.contentType)\r\n"
        headerLines += "Accept-Ranges: bytes\r\n"
        headerLines += "Content-Length: \(contentLength)\r\n"
        if isPartial {
            headerLines += "Content-Range: bytes \(rangeStart)-\(rangeEnd)/\(totalSize)\r\n"
        }
        if !metadata.etag.isEmpty {
            headerLines += "ETag: \(metadata.etag)\r\n"
        }
        headerLines += "Cache-Control: no-store\r\n"
        headerLines += "Connection: close\r\n\r\n"

        guard await sendData(Data(headerLines.utf8), on: fd) else {
            return
        }

        if request.method == "HEAD" {
            await MainActor.run {
                guard self.switchGeneration == gen else { return }
                self.recordDiagnostic(
                    videoID: target.videoID,
                    stage: "head_ok",
                    detail: "size=\(totalSize) type=\(metadata.contentType)"
                )
            }
            await finishClientFD(fd)
            return
        }

        let chunkSize = MediaProxyEngine.chunkSize
        let firstChunk = Int(rangeStart / chunkSize)
        let lastChunk = Int(rangeEnd / chunkSize)
        var bytesSentForRequest: Int64 = 0

        for chunkIdx in firstChunk...lastChunk {
            if Task.isCancelled { break }
            do {
                let chunkResult = try await activeEngine.fetchChunk(
                    videoID: target.videoID,
                    version: target.version,
                    chunkIndex: chunkIdx,
                    totalSize: totalSize,
                    upstream: upstream
                )

                await activeEngine.scheduleLookahead(
                    videoID: target.videoID,
                    version: target.version,
                    afterChunkIndex: chunkIdx,
                    totalSize: totalSize,
                    upstream: upstream
                )

                let chunkStart = Int64(chunkIdx) * chunkSize
                let sliceStart = max(0, Int(rangeStart - chunkStart))
                let sliceEndExclusive = min(chunkResult.data.count, Int(rangeEnd - chunkStart) + 1)
                guard sliceEndExclusive > sliceStart else { continue }

                let slice = chunkResult.data.subdata(in: sliceStart..<sliceEndExclusive)
                await MainActor.run {
                    guard self.switchGeneration == gen else { return }
                    self.recordTelemetry(
                        bytes: Int64(slice.count),
                        fromCache: chunkResult.fromCache,
                        elapsedSeconds: chunkResult.elapsedSeconds
                    )
                }

                // Stream in 256 KiB slices for responsive seek cancellation.
                let step = 256 * 1024
                var offset = 0
                while offset < slice.count {
                    if Task.isCancelled { return }
                    let end = min(slice.count, offset + step)
                    let part = slice.subdata(in: offset..<end)
                    let ok = await sendData(part, on: fd)
                    if !ok { return }
                    bytesSentForRequest += Int64(part.count)
                    offset = end
                }
            } catch {
                await MainActor.run {
                    guard self.switchGeneration == gen else { return }
                    self.recordDiagnostic(
                        videoID: target.videoID,
                        stage: "chunk_\(chunkIdx)_failed",
                        detail: "分块 #\(chunkIdx) 读取失败：\(error.localizedDescription)"
                    )
                }
                return
            }
        }

        let finalBytesSent = bytesSentForRequest
        await MainActor.run {
            guard self.switchGeneration == gen else { return }
            self.recordDiagnostic(
                videoID: target.videoID,
                stage: "stream_ok",
                detail: "sent=\(finalBytesSent)/\(contentLength) size=\(totalSize)"
            )
        }
        await finishClientFD(fd)
    }

    // MARK: - HTTP Wire Parsing & Writing

    private struct ParsedRequest {
        let method: String
        let target: String
        let headers: [String: String]
    }

    private struct ProxyTarget {
        let videoID: Int
        let version: String
    }

    private nonisolated func parseProxyTarget(pathAndQuery: String) -> ProxyTarget? {
        let lower = pathAndQuery.lowercased()
        let fullURLString = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
            ? pathAndQuery
            : "http://127.0.0.1" + pathAndQuery
        guard let components = URLComponents(string: fullURLString) else {
            return nil
        }
        let parts = components.path.split(separator: "/").map(String.init)
        // Expected: /v1/<nonce>/video/<id>
        guard parts.count == 4,
              parts[0] == "v1",
              parts[2] == "video",
              let videoID = Int(parts[3]),
              videoID > 0
        else {
            return nil
        }

        let providedNonce = Array(parts[1].utf8)
        let (_, expectedNonceBytes) = currentNonce()
        guard TLSPinningDelegate.constantTimeEquals(providedNonce, expectedNonceBytes) else {
            return nil
        }

        let version = components.queryItems?.first(where: { $0.name == "v" })?.value ?? "v0"
        return ProxyTarget(videoID: videoID, version: MediaProxyEngine.sanitizedVersion(version))
    }

    private nonisolated func parseHTTPRequest(_ data: Data) -> ParsedRequest? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        let lines = raw.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            if let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[name] = value
            }
        }
        return ParsedRequest(method: parts[0].uppercased(), target: parts[1], headers: headers)
    }

    private nonisolated func parseByteRange(header: String?, totalSize: Int64) -> (Int64, Int64, Bool)? {
        guard totalSize > 0 else { return nil }
        guard let header, !header.isEmpty else {
            return (0, totalSize - 1, false)
        }
        let trimmed = header.trimmingCharacters(in: .whitespaces)
        guard trimmed.lowercased().hasPrefix("bytes=") else {
            return (0, totalSize - 1, false)
        }

        let spec = String(trimmed.dropFirst(6)).split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let dashIdx = spec.firstIndex(of: "-") else { return nil }
        let startPart = String(spec[..<dashIdx]).trimmingCharacters(in: .whitespaces)
        let endPart = String(spec[spec.index(after: dashIdx)...]).trimmingCharacters(in: .whitespaces)

        if startPart.isEmpty {
            // Suffix range: bytes=-N
            guard let suffix = Int64(endPart), suffix > 0 else { return nil }
            let start = max(0, totalSize - suffix)
            return (start, totalSize - 1, true)
        }

        guard let start = Int64(startPart), start >= 0, start < totalSize else {
            return nil
        }

        let end: Int64
        if endPart.isEmpty {
            end = totalSize - 1
        } else if let parsedEnd = Int64(endPart), parsedEnd >= start {
            end = min(totalSize - 1, parsedEnd)
        } else {
            return nil
        }
        return (start, end, true)
    }

    private enum HeaderReadResult: Sendable {
        case headers(Data)
        case emptyEOF
        case malformed
    }

    private nonisolated func readHTTPHeaders(from fd: Int32) async -> HeaderReadResult {
        await withCheckedContinuation { continuation in
            clientIOQueue.async {
                var buffer = Data()
                let terminator = Data([0x0D, 0x0A, 0x0D, 0x0A])
                let maxHeaderSize = 16 * 1024
                var temp = [UInt8](repeating: 0, count: 4096)

                while buffer.count < maxHeaderSize {
                    let n = temp.withUnsafeMutableBytes { rawBuf in
                        Darwin.recv(fd, rawBuf.baseAddress, rawBuf.count, 0)
                    }
                    if n > 0 {
                        buffer.append(temp, count: n)
                        if let range = buffer.range(of: terminator) {
                            continuation.resume(returning: .headers(buffer.subdata(in: 0..<range.upperBound)))
                            return
                        }
                    } else if n == 0 {
                        continuation.resume(returning: buffer.isEmpty ? .emptyEOF : .malformed)
                        return
                    } else {
                        if errno == EINTR { continue }
                        continuation.resume(returning: buffer.isEmpty ? .emptyEOF : .malformed)
                        return
                    }
                }
                continuation.resume(returning: .malformed)
            }
        }
    }

    private nonisolated func sendSimpleResponse(_ fd: Int32, status: String, extraHeaders: String = "") async {
        let response = "HTTP/1.1 \(status)\r\n\(extraHeaders)Content-Length: 0\r\nConnection: close\r\n\r\n"
        _ = await sendData(Data(response.utf8), on: fd)
    }

    private nonisolated func sendData(_ data: Data, on fd: Int32) async -> Bool {
        guard !data.isEmpty else { return true }
        return await withCheckedContinuation { continuation in
            clientIOQueue.async {
                let ok = data.withUnsafeBytes { rawBuf -> Bool in
                    guard let base = rawBuf.baseAddress else { return true }
                    var sent = 0
                    while sent < rawBuf.count {
                        let written = Darwin.send(fd, base.advanced(by: sent), rawBuf.count - sent, 0)
                        if written > 0 {
                            sent += written
                        } else if written < 0 && errno == EINTR {
                            continue
                        } else {
                            return false
                        }
                    }
                    return true
                }
                continuation.resume(returning: ok)
            }
        }
    }

    /// Sends a clean kernel TCP FIN (SHUT_WR) and briefly waits for peer FIN so FFmpeg/libmpv
    /// drains all buffered bytes cleanly without ever receiving ECONNRESET.
    private nonisolated func finishClientFD(_ fd: Int32) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            clientIOQueue.async {
                _ = Darwin.shutdown(fd, SHUT_WR)
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = Darwin.poll(&pfd, 1, 1000)
                if ready > 0 {
                    var drain = [UInt8](repeating: 0, count: 64)
                    _ = drain.withUnsafeMutableBytes { rawBuf in
                        Darwin.recv(fd, rawBuf.baseAddress, rawBuf.count, 0)
                    }
                }
                continuation.resume()
            }
        }
    }
}
