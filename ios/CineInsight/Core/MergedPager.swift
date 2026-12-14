import Foundation

/// Wraps an item together with the ID of the Mac that owns it.
public struct Owned<Item> {
    public let macID: String
    public let item: Item

    public init(macID: String, item: Item) {
        self.macID = macID
        self.item = item
    }
}

extension Owned: Equatable where Item: Equatable {}
extension Owned: Hashable where Item: Hashable {}
extension Owned: Sendable where Item: Sendable {}

extension Owned: Identifiable where Item: Identifiable, Item.ID == Int {
    public var key: MediaKey {
        MediaKey(macID: macID, id: item.id)
    }

    public var id: MediaKey {
        key
    }
}

/// Single page returned by a per-Mac fetch closure.
public struct MergedPage<Item: Sendable>: Sendable {
    public let items: [Item]
    public let nextCursor: String?
    public let hasMore: Bool
    public let total: Int

    public init(items: [Item], nextCursor: String? = nil, hasMore: Bool, total: Int) {
        self.items = items
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.total = total
    }
}

/// K-way merge & weighted-interleave pagination engine across multiple Macs.
/// Pure logic with no UI dependencies.
@MainActor
public final class MergedPager<Item: Identifiable & Sendable> where Item.ID == Int {
    public struct Source: Sendable {
        public let macID: String
        public let fetch: @Sendable (String?) async throws -> MergedPage<Item>

        public init(
            macID: String,
            fetch: @escaping @Sendable (String?) async throws -> MergedPage<Item>
        ) {
            self.macID = macID
            self.fetch = fetch
        }
    }

    public enum Strategy: Sendable {
        /// Exact k-way merge. `.orderedAscending` means lhs appears before rhs.
        case ordered(@Sendable (Item, Item) -> ComparisonResult)
        /// Proportional interleaving weighted by each Mac's reported `total`.
        case balanced
    }

    private enum FetchOutcome: Sendable {
        case success(MergedPage<Item>)
        case failure(String)
    }

    private struct SourceState {
        let macID: String
        let macOrder: Int
        let fetch: @Sendable (String?) async throws -> MergedPage<Item>
        var buffer: [Item] = []
        var bufferIndex: Int = 0
        var cursor: String? = nil
        var hasMore: Bool = true
        var hasFetched: Bool = false
        var failed: Bool = false
        var total: Int = 0
        var emitted: Int = 0
        var seenIDs: Set<Int> = []
        var lastError: String? = nil

        var hasBufferedItem: Bool {
            bufferIndex < buffer.count
        }

        var frontItem: Item? {
            guard bufferIndex < buffer.count else { return nil }
            return buffer[bufferIndex]
        }
    }

    @MainActor
    private final class Waiter {
        let id: UInt64
        var continuation: CheckedContinuation<Bool, Never>?

        init(id: UInt64, continuation: CheckedContinuation<Bool, Never>) {
            self.id = id
            self.continuation = continuation
        }

        func resumeOnce(acquired: Bool) {
            guard let cont = continuation else { return }
            continuation = nil
            cont.resume(returning: acquired)
        }
    }

    @MainActor
    private final class RoundState {
        let generation: UInt64
        let strategy: Strategy
        var sources: [SourceState]
        var isRunning: Bool = false
        var waiters: [Waiter] = []

        init(generation: UInt64, strategy: Strategy, sources: [SourceState]) {
            self.generation = generation
            self.strategy = strategy
            self.sources = sources
        }
    }

    private var generation: UInt64 = 0
    private var nextWaiterID: UInt64 = 0
    private var current: RoundState

    public init(sources: [Source] = [], strategy: Strategy = .balanced) {
        self.current = RoundState(generation: 0, strategy: strategy, sources: [])
        reset(sources: sources, strategy: strategy)
    }

    /// Discards all prior buffered state and invalidates any in-flight or queued calls from earlier rounds.
    public func reset(sources: [Source], strategy: Strategy) {
        let oldRound = current
        generation &+= 1
        let states = sources.enumerated().map { idx, source in
            SourceState(macID: source.macID, macOrder: idx, fetch: source.fetch)
        }
        current = RoundState(generation: generation, strategy: strategy, sources: states)

        let pending = oldRound.waiters
        oldRound.waiters.removeAll()
        for waiter in pending {
            waiter.resumeOnce(acquired: false)
        }
    }

    /// Sum of reported totals across all non-failed Macs.
    public var total: Int {
        current.sources.reduce(0) { sum, source in
            source.failed ? sum : sum + source.total
        }
    }

    /// Whether more items can still be produced by any non-failed Mac.
    public var hasMore: Bool {
        switch current.strategy {
        case .ordered:
            return current.sources.contains { !$0.failed && ($0.hasBufferedItem || $0.hasMore) }
        case .balanced:
            return current.sources.contains { source in
                guard !source.failed else { return false }
                if !source.hasFetched { return true }
                return source.total > 0 && (source.hasBufferedItem || source.hasMore)
            }
        }
    }

    /// IDs of Macs that failed during the current generation.
    public var failedMacIDs: [String] {
        current.sources.filter(\.failed).map(\.macID)
    }

    /// True when at least one source was configured and every source failed.
    public var allFailed: Bool {
        !current.sources.isEmpty && current.sources.allSatisfy(\.failed)
    }

    /// Last reported total per non-failed Mac.
    public var sourceTotals: [String: Int] {
        var result: [String: Int] = [:]
        for source in current.sources where !source.failed {
            result[source.macID] = source.total
        }
        return result
    }

    /// Produces up to `limit` items using exact k-way merge or total-weighted interleaving.
    /// Concurrent calls on the same generation are serialized so buffers are never mutated concurrently.
    public func nextPage(limit: Int) async -> [Owned<Item>] {
        let round = current
        guard limit > 0, !round.sources.isEmpty else { return [] }

        let acquired = await acquireTurn(on: round)
        guard acquired else { return [] }
        defer { releaseTurn(on: round) }

        guard current === round, !Task.isCancelled else {
            return []
        }

        var output: [Owned<Item>] = []
        output.reserveCapacity(limit)

        while output.count < limit {
            if Task.isCancelled || current !== round {
                return []
            }

            let refillIndices = indicesNeedingRefill(in: round)
            if !refillIndices.isEmpty {
                let completed = await fetchConcurrently(indices: refillIndices, round: round)
                if !completed || Task.isCancelled || current !== round {
                    return []
                }
            }

            guard let chosenIndex = pickNextSourceIndex(in: round) else {
                break
            }

            let item = round.sources[chosenIndex].buffer[round.sources[chosenIndex].bufferIndex]
            round.sources[chosenIndex].bufferIndex += 1
            round.sources[chosenIndex].emitted += 1
            if round.sources[chosenIndex].bufferIndex >= round.sources[chosenIndex].buffer.count {
                round.sources[chosenIndex].buffer.removeAll(keepingCapacity: true)
                round.sources[chosenIndex].bufferIndex = 0
            }
            output.append(Owned(macID: round.sources[chosenIndex].macID, item: item))
        }

        guard current === round, !Task.isCancelled else {
            return []
        }
        return output
    }

    // MARK: - Re-entrancy Serialization

    private func acquireTurn(on round: RoundState) async -> Bool {
        guard current === round, !Task.isCancelled else { return false }
        if !round.isRunning {
            round.isRunning = true
            return true
        }

        nextWaiterID &+= 1
        let waiterID = nextWaiterID

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                if self.current !== round || Task.isCancelled {
                    cont.resume(returning: false)
                    return
                }
                if !round.isRunning {
                    round.isRunning = true
                    cont.resume(returning: true)
                    return
                }
                round.waiters.append(Waiter(id: waiterID, continuation: cont))
            }
        } onCancel: {
            Task { @MainActor [weak round] in
                guard let round else { return }
                if let idx = round.waiters.firstIndex(where: { $0.id == waiterID }) {
                    let removed = round.waiters.remove(at: idx)
                    removed.resumeOnce(acquired: false)
                }
            }
        }
    }

    private func releaseTurn(on round: RoundState) {
        if current !== round {
            round.isRunning = false
            let pending = round.waiters
            round.waiters.removeAll()
            for waiter in pending {
                waiter.resumeOnce(acquired: false)
            }
            return
        }

        while !round.waiters.isEmpty {
            let next = round.waiters.removeFirst()
            if next.continuation != nil {
                next.resumeOnce(acquired: true)
                return
            }
        }
        round.isRunning = false
    }

    // MARK: - Refill & Selection

    private func indicesNeedingRefill(in round: RoundState) -> [Int] {
        var indices: [Int] = []
        for idx in round.sources.indices {
            let source = round.sources[idx]
            guard !source.failed, source.hasMore, !source.hasBufferedItem else { continue }
            if case .balanced = round.strategy, source.hasFetched, source.total <= 0 {
                continue
            }
            indices.append(idx)
        }
        return indices
    }

    private func fetchConcurrently(indices: [Int], round: RoundState) async -> Bool {
        let requests: [(index: Int, cursor: String?, fetch: @Sendable (String?) async throws -> MergedPage<Item>)] = indices.map { idx in
            (idx, round.sources[idx].cursor, round.sources[idx].fetch)
        }

        let outcomes: [(Int, FetchOutcome)] = await withTaskGroup(of: (Int, FetchOutcome).self) { group in
            for req in requests {
                group.addTask {
                    do {
                        let page = try await req.fetch(req.cursor)
                        return (req.index, .success(page))
                    } catch {
                        // Distinguish caller cancellation after group joins; a source-level
                        // CancellationError (e.g. session invalidated) is handled as failure of that source.
                        return (req.index, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, FetchOutcome)] = []
            collected.reserveCapacity(requests.count)
            for await pair in group {
                collected.append(pair)
            }
            return collected
        }

        guard current === round, !Task.isCancelled else {
            return false
        }

        for (idx, outcome) in outcomes {
            guard round.sources.indices.contains(idx) else { continue }
            switch outcome {
            case .failure(let message):
                round.sources[idx].failed = true
                round.sources[idx].hasMore = false
                round.sources[idx].hasFetched = true
                round.sources[idx].total = 0
                round.sources[idx].buffer.removeAll(keepingCapacity: false)
                round.sources[idx].bufferIndex = 0
                round.sources[idx].lastError = message
            case .success(let page):
                let prevCursor = round.sources[idx].cursor
                round.sources[idx].hasFetched = true
                round.sources[idx].total = max(0, page.total)
                round.sources[idx].cursor = page.nextCursor

                var fresh: [Item] = []
                fresh.reserveCapacity(page.items.count)
                for item in page.items {
                    if round.sources[idx].seenIDs.insert(item.id).inserted {
                        fresh.append(item)
                    }
                }
                if !fresh.isEmpty {
                    round.sources[idx].buffer.append(contentsOf: fresh)
                }

                // Prevent infinite refetch loops when a server reports hasMore on an empty or stalled page.
                if page.items.isEmpty || (fresh.isEmpty && page.nextCursor == prevCursor) {
                    round.sources[idx].hasMore = false
                } else {
                    round.sources[idx].hasMore = page.hasMore
                }
            }
        }
        return true
    }

    private func pickNextSourceIndex(in round: RoundState) -> Int? {
        switch round.strategy {
        case .ordered(let comparator):
            var bestIndex: Int?
            for idx in round.sources.indices {
                let candidate = round.sources[idx]
                guard !candidate.failed, let candidateItem = candidate.frontItem else { continue }
                guard let currentBest = bestIndex else {
                    bestIndex = idx
                    continue
                }
                let bestSource = round.sources[currentBest]
                guard let bestItem = bestSource.frontItem else {
                    bestIndex = idx
                    continue
                }
                if comesBefore(
                    lhs: (candidate.macOrder, candidateItem),
                    rhs: (bestSource.macOrder, bestItem),
                    comparator: comparator
                ) {
                    bestIndex = idx
                }
            }
            return bestIndex

        case .balanced:
            var bestIndex: Int?
            for idx in round.sources.indices {
                let candidate = round.sources[idx]
                guard !candidate.failed, candidate.total > 0, candidate.hasBufferedItem else { continue }
                guard let currentBest = bestIndex else {
                    bestIndex = idx
                    continue
                }
                let bestSource = round.sources[currentBest]
                let lhsCross = Int64(candidate.emitted) * Int64(bestSource.total)
                let rhsCross = Int64(bestSource.emitted) * Int64(candidate.total)
                if lhsCross < rhsCross {
                    bestIndex = idx
                } else if lhsCross == rhsCross {
                    if candidate.macOrder < bestSource.macOrder {
                        bestIndex = idx
                    } else if candidate.macOrder == bestSource.macOrder,
                              let lhsItem = candidate.frontItem,
                              let rhsItem = bestSource.frontItem,
                              lhsItem.id < rhsItem.id {
                        bestIndex = idx
                    }
                }
            }
            return bestIndex
        }
    }

    private func comesBefore(
        lhs: (macOrder: Int, item: Item),
        rhs: (macOrder: Int, item: Item),
        comparator: (Item, Item) -> ComparisonResult
    ) -> Bool {
        switch comparator(lhs.item, rhs.item) {
        case .orderedAscending:
            return true
        case .orderedDescending:
            return false
        case .orderedSame:
            if lhs.macOrder != rhs.macOrder {
                return lhs.macOrder < rhs.macOrder
            }
            return lhs.item.id < rhs.item.id
        }
    }
}

// MARK: - Date Parsing & Media Comparators (D5)

public enum MergedDateParser {
    private static let fractionalISO = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let standardISO = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    /// Parses RFC3339 / RFC3339Nano / ISO8601 and common SQLite timestamp strings.
    /// Returns `nil` for empty or unparseable strings.
    public static func parse(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Direct ISO8601 (handles Z, +HH:MM, and fractional seconds up to nanoseconds).
        if let date = try? fractionalISO.parse(trimmed) {
            return date
        }
        if let date = try? standardISO.parse(trimmed) {
            return date
        }

        // Normalize space-separated timestamps like "2026-12-13 18:20:48" or "2026-12-13 18:20:48+08:00".
        if trimmed.count >= 19, trimmed[trimmed.index(trimmed.startIndex, offsetBy: 10)] == " " {
            var isoLike = trimmed
            isoLike.replaceSubrange(
                isoLike.index(isoLike.startIndex, offsetBy: 10)..<isoLike.index(isoLike.startIndex, offsetBy: 11),
                with: "T"
            )
            let hasZone = isoLike.hasSuffix("Z")
                || isoLike.hasSuffix("z")
                || isoLike.dropFirst(19).contains("+")
                || isoLike.dropFirst(19).contains("-")
            if !hasZone {
                isoLike.append("Z")
            }
            if let date = try? fractionalISO.parse(isoLike) {
                return date
            }
            if let date = try? standardISO.parse(isoLike) {
                return date
            }
        }

        // Date-only fallback "yyyy-MM-dd".
        if trimmed.count == 10 {
            if let date = try? standardISO.parse(trimmed + "T00:00:00Z") {
                return date
            }
        }

        return nil
    }

    public static func compareDescending(_ lhsRaw: String, _ rhsRaw: String) -> ComparisonResult {
        switch (parse(lhsRaw), parse(rhsRaw)) {
        case (.some(let l), .some(let r)):
            if l > r { return .orderedAscending }
            if l < r { return .orderedDescending }
            return .orderedSame
        case (.some, .none):
            return .orderedAscending
        case (.none, .some):
            return .orderedDescending
        case (.none, .none):
            return .orderedSame
        }
    }
}

public enum MergedComparators {
    /// Returns the merge strategy for `VideoCard` matching server sort modes (D5).
    /// `recent_played` falls back to `.balanced` because `VideoCard` does not carry `lastPlayedAt`.
    public static func video(sortMode: String) -> MergedPager<VideoCard>.Strategy {
        switch sortMode {
        case "balanced", "recent_played":
            return .balanced
        case "year_desc":
            return .ordered { lhs, rhs in
                let lValid = lhs.year > 0
                let rValid = rhs.year > 0
                if lValid != rValid { return lValid ? .orderedAscending : .orderedDescending }
                if lhs.year > rhs.year { return .orderedAscending }
                if lhs.year < rhs.year { return .orderedDescending }
                return .orderedSame
            }
        case "rating_desc":
            return .ordered { lhs, rhs in
                let l = lhs.effectiveRating
                let r = rhs.effectiveRating
                if l > r { return .orderedAscending }
                if l < r { return .orderedDescending }
                return .orderedSame
            }
        case "title_asc":
            return .ordered { lhs, rhs in
                lhs.effectiveTitle.localizedStandardCompare(rhs.effectiveTitle)
            }
        default: // "added_desc"
            return .ordered { lhs, rhs in
                MergedDateParser.compareDescending(lhs.createdAt, rhs.createdAt)
            }
        }
    }

    /// Returns the merge strategy for `ImageCard` matching server sort modes.
    /// `added_desc` falls back to `.balanced` because `ImageCard` does not carry `createdAt`.
    public static func image(sortMode: String) -> MergedPager<ImageCard>.Strategy {
        switch sortMode {
        case "added_desc", "balanced":
            return .balanced
        case "rating_desc":
            return .ordered { lhs, rhs in
                if lhs.rating > rhs.rating { return .orderedAscending }
                if lhs.rating < rhs.rating { return .orderedDescending }
                return .orderedSame
            }
        default: // "taken_desc"
            return .ordered { lhs, rhs in
                MergedDateParser.compareDescending(lhs.takenAt, rhs.takenAt)
            }
        }
    }
}
