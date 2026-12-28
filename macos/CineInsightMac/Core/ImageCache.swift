import AppKit
import Foundation

/// Thread-safe authenticated NSImage cache supporting both localhost HTTP and TLS-pinned HTTPS servers.
actor RemoteImageCache {
    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    init() {
        cache.countLimit = 450
        cache.totalCostLimit = 220 * 1024 * 1024 // ~220 MB decoded bitmap budget
    }

    func clear() {
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        cache.removeAllObjects()
    }

    func image(for url: URL, headers: [String: String], session: URLSession) async -> NSImage? {
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        let keyStr = url.absoluteString
        if let existing = inFlight[keyStr] {
            return await existing.value
        }

        let task = Task<NSImage?, Never> {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 20
            for (k, v) in headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
            do {
                let (data, response) = try await session.data(for: request)
                guard !Task.isCancelled,
                      let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let image = NSImage(data: data)
                else { return nil }
                return image
            } catch {
                return nil
            }
        }

        inFlight[keyStr] = task
        let result = await task.value
        inFlight.removeValue(forKey: keyStr)

        if let result {
            let cost = Int(result.size.width * result.size.height * 4)
            cache.setObject(result, forKey: key, cost: max(1, cost))
        }
        return result
    }
}
