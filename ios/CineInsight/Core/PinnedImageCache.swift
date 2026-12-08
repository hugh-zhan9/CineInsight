import CryptoKit
import Foundation
import Observation
import UIKit

@MainActor
@Observable
public final class PinnedImageCache {
    @ObservationIgnored private let memoryCache: NSCache<NSString, UIImage>
    @ObservationIgnored private let diskDirectory: URL
    @ObservationIgnored private let maxDiskBytes: Int64
    @ObservationIgnored private var inFlight: [String: Task<UIImage?, Never>] = [:]
    @ObservationIgnored private nonisolated(unsafe) var memoryWarningObserver: NSObjectProtocol?
    @ObservationIgnored private let ioQueue = DispatchQueue(label: "com.cineinsight.ios.thumbcache", qos: .utility)

    public init(memoryLimitBytes: Int = 120 * 1024 * 1024, maxDiskBytes: Int64 = 256 * 1024 * 1024) {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = memoryLimitBytes
        cache.countLimit = 450
        self.memoryCache = cache
        self.maxDiskBytes = maxDiskBytes

        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        self.diskDirectory = cachesDir.appendingPathComponent("CineInsightThumbCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.clearMemory()
            }
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func image(for path: String, using client: APIClient) async -> UIImage? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let key = trimmed as NSString
        if let cached = memoryCache.object(forKey: key) {
            return cached
        }

        if let existingTask = inFlight[trimmed] {
            return await existingTask.value
        }

        let diskURL = diskFileURL(for: trimmed)
        let task = Task<UIImage?, Never> { [weak self, weak client] in
            // 1. Check disk cache off main actor.
            if let diskImage = await Self.loadDecodedImageFromDisk(url: diskURL) {
                if let self {
                    self.storeInMemory(diskImage, forKey: key)
                    self.touchDiskFile(at: diskURL)
                }
                return diskImage
            }

            // 2. Fetch over pinned TLS session.
            guard let client else { return nil }
            guard let data = try? await client.authenticatedData(path: trimmed), !data.isEmpty else {
                return nil
            }

            guard let decoded = await Self.decodeImage(data: data) else {
                return nil
            }

            if let self {
                self.storeInMemory(decoded, forKey: key)
                self.writeDiskFile(data: data, to: diskURL)
            }
            return decoded
        }

        inFlight[trimmed] = task
        let result = await task.value
        inFlight.removeValue(forKey: trimmed)
        return result
    }

    public func cachedImage(for path: String) -> UIImage? {
        memoryCache.object(forKey: path as NSString)
    }

    public func clearMemory() {
        memoryCache.removeAllObjects()
    }

    public func clearDisk() {
        let dir = diskDirectory
        ioQueue.async {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    // MARK: - Helpers

    private func storeInMemory(_ image: UIImage, forKey key: NSString) {
        let cost: Int
        if let cgImage = image.cgImage {
            cost = cgImage.bytesPerRow * cgImage.height
        } else {
            let scale = Int(image.scale)
            cost = max(1, Int(image.size.width) * Int(image.size.height) * max(1, scale * scale) * 4)
        }
        memoryCache.setObject(image, forKey: key, cost: cost)
    }

    private func diskFileURL(for path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appendingPathComponent(hex + ".img")
    }

    private nonisolated static func loadDecodedImageFromDisk(url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
            guard let raw = UIImage(data: data) else { return nil }
            return raw.preparingForDisplay() ?? raw
        }.value
    }

    private nonisolated static func decodeImage(data: Data) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let raw = UIImage(data: data) else { return nil }
            return raw.preparingForDisplay() ?? raw
        }.value
    }

    private func touchDiskFile(at url: URL) {
        ioQueue.async {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        }
    }

    private func writeDiskFile(data: Data, to url: URL) {
        let dir = diskDirectory
        let limit = maxDiskBytes
        ioQueue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let tmp = dir.appendingPathComponent(UUID().uuidString + ".tmp")
            do {
                try data.write(to: tmp, options: .atomic)
                if fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: url)
                }
                try fm.moveItem(at: tmp, to: url)
            } catch {
                try? fm.removeItem(at: tmp)
            }
            Self.pruneDiskCacheIfNeeded(directory: dir, maxBytes: limit)
        }
    }

    private nonisolated static func pruneDiskCacheIfNeeded(directory: URL, maxBytes: Int64) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return
        }
        var entries: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true
            else { continue }
            let size = Int64(values.fileSize ?? 0)
            let date = values.contentModificationDate ?? .distantPast
            entries.append((url, size, date))
            total += size
        }
        guard total > maxBytes else { return }
        let target = Int64(Double(maxBytes) * 0.8)
        entries.sort { $0.date < $1.date }
        for entry in entries where total > target {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
