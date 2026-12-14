import Foundation

// MARK: - String-ID Scoped Identifier Helper

extension Owned where Item: Identifiable, Item.ID == String {
    public var scopedID: String {
        "\(macID):\(item.id)"
    }
}

// MARK: - Core Interleave & Weighted Selection Primitives

public enum MergedDiscovery {
    /// Round-robin interleaves items across Macs in each Mac's returned order.
    public static func roundRobinInterleave<Item>(
        _ lists: [(macID: String, items: [Item])],
        limit: Int? = nil
    ) -> [Owned<Item>] {
        if let limit, limit <= 0 { return [] }
        let nonEmpty = lists.filter { !$0.items.isEmpty }
        guard !nonEmpty.isEmpty else { return [] }

        let maxCount = nonEmpty.reduce(0) { $0 + $1.items.count }
        let target = limit.map { min($0, maxCount) } ?? maxCount

        var cursors = Array(repeating: 0, count: nonEmpty.count)
        var output: [Owned<Item>] = []
        output.reserveCapacity(target)

        var madeProgress = true
        while output.count < target && madeProgress {
            madeProgress = false
            for idx in nonEmpty.indices where output.count < target {
                let cursor = cursors[idx]
                if cursor < nonEmpty[idx].items.count {
                    output.append(Owned(macID: nonEmpty[idx].macID, item: nonEmpty[idx].items[cursor]))
                    cursors[idx] = cursor + 1
                    madeProgress = true
                }
            }
        }
        return output
    }

    private struct WeightedSlot<Item> {
        let macID: String
        let macOrder: Int
        let weight: Int
        let items: [Item]
        var index: Int = 0
        var emitted: Int = 0
    }

    /// Proportionally interleaves items across Macs weighted by each Mac's library size/total.
    /// Uses exact integer cross-multiplication (`emitted * bestWeight < bestEmitted * candWeight`).
    public static func weightedInterleave<Item>(
        _ lists: [(macID: String, weight: Int, items: [Item])],
        limit: Int? = nil
    ) -> [Owned<Item>] {
        if let limit, limit <= 0 { return [] }

        var slots: [WeightedSlot<Item>] = []
        slots.reserveCapacity(lists.count)
        for (idx, entry) in lists.enumerated() where !entry.items.isEmpty {
            slots.append(WeightedSlot(
                macID: entry.macID,
                macOrder: idx,
                weight: max(1, entry.weight),
                items: entry.items
            ))
        }
        guard !slots.isEmpty else { return [] }

        let totalItems = slots.reduce(0) { $0 + $1.items.count }
        let target = limit.map { min($0, totalItems) } ?? totalItems

        var output: [Owned<Item>] = []
        output.reserveCapacity(target)

        while output.count < target {
            var bestIdx: Int?
            for idx in slots.indices {
                let cand = slots[idx]
                guard cand.index < cand.items.count else { continue }
                guard let currentBest = bestIdx else {
                    bestIdx = idx
                    continue
                }
                let best = slots[currentBest]
                let lhs = Int64(cand.emitted) * Int64(best.weight)
                let rhs = Int64(best.emitted) * Int64(cand.weight)
                if lhs < rhs || (lhs == rhs && cand.macOrder < best.macOrder) {
                    bestIdx = idx
                }
            }
            guard let chosen = bestIdx else { break }
            let item = slots[chosen].items[slots[chosen].index]
            slots[chosen].index += 1
            slots[chosen].emitted += 1
            output.append(Owned(macID: slots[chosen].macID, item: item))
        }

        return output
    }

    /// Allocates integer per-Mac quotas summing to `totalLimit` proportionally to weights.
    /// Every positive-weight Mac gets at least 1 when `eligible.count <= totalLimit`.
    public static func allocateWeightedQuotas(
        weights: [(macID: String, weight: Int)],
        totalLimit: Int
    ) -> [(macID: String, limit: Int)] {
        guard totalLimit > 0, !weights.isEmpty else { return [] }

        let positive = weights.enumerated().compactMap { idx, entry -> (order: Int, macID: String, weight: Int)? in
            entry.weight > 0 ? (idx, entry.macID, entry.weight) : nil
        }
        let eligible: [(order: Int, macID: String, weight: Int)]
        if !positive.isEmpty {
            eligible = positive
        } else {
            eligible = weights.enumerated().map { ($0.offset, $0.element.macID, 1) }
        }

        if eligible.count >= totalLimit {
            let selected = eligible
                .sorted { lhs, rhs in
                    if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
                    return lhs.order < rhs.order
                }
                .prefix(totalLimit)
                .sorted { $0.order < $1.order }
            return selected.map { ($0.macID, 1) }
        }

        // Base 1 per eligible Mac, distribute remainder via Hamilton (largest-remainder) method.
        let remaining = totalLimit - eligible.count
        let sumWeight = eligible.reduce(0.0) { $0 + Double($1.weight) }
        var quotas = Array(repeating: 1, count: eligible.count)
        var remainders: [(idx: Int, rem: Double, weight: Int, order: Int)] = []
        remainders.reserveCapacity(eligible.count)

        var distributed = 0
        for (idx, item) in eligible.enumerated() {
            let exact = Double(remaining) * (Double(item.weight) / sumWeight)
            let floorVal = Int(floor(exact))
            quotas[idx] += floorVal
            distributed += floorVal
            remainders.append((idx, exact - Double(floorVal), item.weight, item.order))
        }

        let leftover = remaining - distributed
        if leftover > 0 {
            let ranked = remainders.sorted { lhs, rhs in
                if abs(lhs.rem - rhs.rem) > 1e-12 { return lhs.rem > rhs.rem }
                if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
                return lhs.order < rhs.order
            }
            for i in 0..<min(leftover, ranked.count) {
                quotas[ranked[i].idx] += 1
            }
        }

        return eligible.enumerated().map { idx, item in
            (item.macID, quotas[idx])
        }
    }

    /// Selects a Mac deterministically given `roll` in `[0, 1)` weighted by positive weights.
    /// Returns `nil` when no candidate has weight > 0.
    public static func pickWeightedMac(
        weights: [(macID: String, weight: Int)],
        roll: Double
    ) -> String? {
        let eligible = weights.filter { $0.weight > 0 }
        guard !eligible.isEmpty else { return nil }
        let total = eligible.reduce(Int64(0)) { $0 + Int64($1.weight) }
        guard total > 0 else { return nil }

        let clampedRoll: Double
        if roll.isNaN || roll <= 0 {
            clampedRoll = 0
        } else if roll >= 1 {
            clampedRoll = 1.0 - Double.ulpOfOne
        } else {
            clampedRoll = roll
        }

        let target = min(total - 1, max(0, Int64(floor(clampedRoll * Double(total)))))
        var running: Int64 = 0
        for entry in eligible {
            running += Int64(entry.weight)
            if target < running {
                return entry.macID
            }
        }
        return eligible.last?.macID
    }
}

// MARK: - Merged Home Data & Logic

public struct MergedCollectionProgress: Identifiable, Hashable, Sendable {
    public let id: String
    public let collectionName: String
    public let members: [String: Int]
    public let watchedCount: Int
    public let totalCount: Int
    public let nextVideo: Owned<VideoCard>?
    public let representativeMacID: String
    public let representativeID: Int

    public var progressRatio: Double {
        guard totalCount > 0 else { return 0 }
        return min(1, max(0, Double(watchedCount) / Double(totalCount)))
    }

    public func toMergedEntity() -> MergedEntity {
        MergedEntity(
            id: id,
            name: collectionName,
            members: members,
            videoCount: totalCount,
            watchedCount: watchedCount,
            representativeMacID: representativeMacID,
            representativeID: representativeID,
            representativeThumbPath: "/api/ios/v1/thumb/collection/\(representativeID)"
        )
    }
}

public struct MergedHomeSection: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public var items: [Owned<VideoCard>]
}

public struct MergedAnniversaryGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public let yearsAgo: Int
    public let year: Int
    public let dateLabel: String
    public let videos: [Owned<VideoCard>]
    public let images: [Owned<ImageCard>]
}

public struct MergedHomeData: Hashable, Sendable {
    public var continueWatching: [Owned<VideoCard>]
    public var tonightPicks: [Owned<VideoCard>]
    public var recentlyAdded: [Owned<VideoCard>]
    public var favorites: [Owned<VideoCard>]
    public var watchlistReady: [Owned<VideoCard>]
    public var collectionProgress: [MergedCollectionProgress]
    public var sections: [MergedHomeSection]
    public var anniversaryCount: Int
    public var activeTaskCount: Int
    public var stats: LibraryStats?
    public var videoWeightByMac: [String: Int]

    public var heroVideo: Owned<VideoCard>? {
        continueWatching.first
            ?? tonightPicks.first
            ?? recentlyAdded.first
            ?? favorites.first
    }
}

public enum MergedHomeLogic {
    public static let continueWatchingCap = 12
    public static let tonightPicksCap = 9
    public static let recentlyAddedCap = 16
    public static let favoritesCap = 12
    public static let watchlistReadyCap = 12
    public static let collectionProgressCap = 12
    public static let sectionItemsCap = 12

    public static func libraryWeight(for response: HomeResponse) -> Int {
        if let count = response.stats?.videoCount, count > 0 {
            return count
        }
        return max(
            1,
            response.recentlyAdded.count
                + response.tonightPicks.count
                + response.continueWatching.count
                + response.favorites.count
        )
    }

    public static func sumStats(_ statsList: [LibraryStats]) -> LibraryStats? {
        guard !statsList.isEmpty else { return nil }
        var total = LibraryStats()
        for s in statsList {
            total.videoCount += s.videoCount
            total.imageCount += s.imageCount
            total.tagCount += s.tagCount
            total.personCount += s.personCount
            total.collectionCount += s.collectionCount
            total.watchedCount += s.watchedCount
            total.totalSizeBytes += s.totalSizeBytes
            total.totalDurationSeconds += s.totalDurationSeconds
        }
        return total
    }

    public static func merge(_ responses: [(macID: String, response: HomeResponse)]) -> MergedHomeData {
        var weightByMac: [String: Int] = [:]
        for entry in responses {
            weightByMac[entry.macID] = libraryWeight(for: entry.response)
        }

        let continueWatching = mergeContinueWatching(
            responses.map { ($0.macID, $0.response.continueWatching) },
            limit: continueWatchingCap
        )

        let recentlyAdded = mergeRecentlyAdded(
            responses.map { ($0.macID, $0.response.recentlyAdded) },
            limit: recentlyAddedCap
        )

        let tonightPicks = MergedDiscovery.weightedInterleave(
            responses.map { ($0.macID, weightByMac[$0.macID] ?? 1, $0.response.tonightPicks) },
            limit: tonightPicksCap
        )

        let watchlistReady = MergedDiscovery.weightedInterleave(
            responses.map { ($0.macID, weightByMac[$0.macID] ?? 1, $0.response.watchlistReady) },
            limit: watchlistReadyCap
        )

        let favorites = MergedDiscovery.weightedInterleave(
            responses.map { ($0.macID, weightByMac[$0.macID] ?? 1, $0.response.favorites) },
            limit: favoritesCap
        )

        let collectionProgress = mergeCollectionProgress(
            responses.map { ($0.macID, weightByMac[$0.macID] ?? 1, $0.response.collectionProgress) },
            limit: collectionProgressCap
        )

        let sections = mergeCustomSections(
            responses.map { ($0.macID, weightByMac[$0.macID] ?? 1, $0.response.sections) },
            itemsCap: sectionItemsCap
        )

        let stats = sumStats(responses.compactMap(\.response.stats))
        let anniversaryCount = responses.reduce(0) { $0 + max(0, $1.response.anniversaryCount) }
        let activeTaskCount = responses.reduce(0) { $0 + max(0, $1.response.activeTaskCount) }

        return MergedHomeData(
            continueWatching: continueWatching,
            tonightPicks: tonightPicks,
            recentlyAdded: recentlyAdded,
            favorites: favorites,
            watchlistReady: watchlistReady,
            collectionProgress: collectionProgress,
            sections: sections,
            anniversaryCount: anniversaryCount,
            activeTaskCount: activeTaskCount,
            stats: stats,
            videoWeightByMac: weightByMac
        )
    }

    /// Merges Continue Watching by `lastPlayedAt` descending when available;
    /// falls back to round-robin interleaving when no cards carry `lastPlayedAt`.
    public static func mergeContinueWatching(
        _ perMac: [(macID: String, items: [VideoCard])],
        limit: Int = continueWatchingCap
    ) -> [Owned<VideoCard>] {
        guard limit > 0 else { return [] }

        let hasAnyTimestamp = perMac.contains { entry in
            entry.items.contains { card in
                guard let raw = card.lastPlayedAt else { return false }
                return MergedDateParser.parse(raw) != nil
            }
        }
        guard hasAnyTimestamp else {
            return MergedDiscovery.roundRobinInterleave(perMac, limit: limit)
        }

        struct Tagged {
            let macOrder: Int
            let itemOrder: Int
            let macID: String
            let card: VideoCard
            let playedAt: Date?
        }

        var flattened: [Tagged] = []
        for (macOrder, entry) in perMac.enumerated() {
            for (itemOrder, card) in entry.items.enumerated() {
                let parsed = card.lastPlayedAt.flatMap { MergedDateParser.parse($0) }
                flattened.append(Tagged(
                    macOrder: macOrder,
                    itemOrder: itemOrder,
                    macID: entry.macID,
                    card: card,
                    playedAt: parsed
                ))
            }
        }

        flattened.sort { lhs, rhs in
            switch (lhs.playedAt, rhs.playedAt) {
            case (.some(let l), .some(let r)):
                if l != r { return l > r }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            if lhs.itemOrder != rhs.itemOrder { return lhs.itemOrder < rhs.itemOrder }
            if lhs.macOrder != rhs.macOrder { return lhs.macOrder < rhs.macOrder }
            return lhs.card.id < rhs.card.id
        }

        return flattened.prefix(limit).map { Owned(macID: $0.macID, item: $0.card) }
    }

    /// Merges Recently Added by `createdAt` descending.
    public static func mergeRecentlyAdded(
        _ perMac: [(macID: String, items: [VideoCard])],
        limit: Int = recentlyAddedCap
    ) -> [Owned<VideoCard>] {
        guard limit > 0 else { return [] }

        struct Tagged {
            let macOrder: Int
            let itemOrder: Int
            let macID: String
            let card: VideoCard
            let createdDate: Date?
        }

        var flattened: [Tagged] = []
        for (macOrder, entry) in perMac.enumerated() {
            for (itemOrder, card) in entry.items.enumerated() {
                flattened.append(Tagged(
                    macOrder: macOrder,
                    itemOrder: itemOrder,
                    macID: entry.macID,
                    card: card,
                    createdDate: MergedDateParser.parse(card.createdAt)
                ))
            }
        }

        flattened.sort { lhs, rhs in
            switch (lhs.createdDate, rhs.createdDate) {
            case (.some(let l), .some(let r)):
                if l != r { return l > r }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }
            if lhs.itemOrder != rhs.itemOrder { return lhs.itemOrder < rhs.itemOrder }
            if lhs.macOrder != rhs.macOrder { return lhs.macOrder < rhs.macOrder }
            return lhs.card.id < rhs.card.id
        }

        return flattened.prefix(limit).map { Owned(macID: $0.macID, item: $0.card) }
    }

    public static func mergeCollectionProgress(
        _ perMac: [(macID: String, weight: Int, items: [CollectionProgressItem])],
        limit: Int = collectionProgressCap
    ) -> [MergedCollectionProgress] {
        guard limit > 0 else { return [] }
        let interleaved = MergedDiscovery.weightedInterleave(perMac)

        struct Acc {
            let key: String
            var name: String
            var members: [String: Int]
            var watchedCount: Int
            var totalCount: Int
            var nextVideo: Owned<VideoCard>?
            var repMacID: String
            var repID: Int
            var repTotal: Int
        }

        var order: [String] = []
        var table: [String: Acc] = [:]

        for owned in interleaved {
            let trimmed = owned.item.collectionName.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = MergedTaxonomy.normalizeName(trimmed)
            guard !key.isEmpty else { continue }

            let nextOwned = owned.item.nextVideo.map { Owned(macID: owned.macID, item: $0) }

            if var existing = table[key] {
                if existing.members[owned.macID] == nil {
                    existing.members[owned.macID] = owned.item.collectionID
                    existing.watchedCount += owned.item.watchedCount
                    existing.totalCount += owned.item.totalCount
                    if owned.item.totalCount > existing.repTotal {
                        existing.repTotal = owned.item.totalCount
                        existing.repMacID = owned.macID
                        existing.repID = owned.item.collectionID
                        if let nextOwned {
                            existing.nextVideo = nextOwned
                        }
                    } else if existing.nextVideo == nil, let nextOwned {
                        existing.nextVideo = nextOwned
                    }
                    table[key] = existing
                }
            } else {
                order.append(key)
                table[key] = Acc(
                    key: key,
                    name: trimmed,
                    members: [owned.macID: owned.item.collectionID],
                    watchedCount: owned.item.watchedCount,
                    totalCount: owned.item.totalCount,
                    nextVideo: nextOwned,
                    repMacID: owned.macID,
                    repID: owned.item.collectionID,
                    repTotal: owned.item.totalCount
                )
            }
        }

        return order.prefix(limit).compactMap { key in
            guard let acc = table[key] else { return nil }
            return MergedCollectionProgress(
                id: acc.key,
                collectionName: acc.name,
                members: acc.members,
                watchedCount: acc.watchedCount,
                totalCount: acc.totalCount,
                nextVideo: acc.nextVideo,
                representativeMacID: acc.repMacID,
                representativeID: acc.repID
            )
        }
    }

    public static func mergeCustomSections(
        _ perMac: [(macID: String, weight: Int, sections: [HomeSection])],
        itemsCap: Int = sectionItemsCap
    ) -> [MergedHomeSection] {
        struct Bucket {
            let key: String
            var title: String
            var subtitle: String
            var sources: [(macID: String, weight: Int, items: [VideoCard])]
        }

        var order: [String] = []
        var map: [String: Bucket] = [:]

        for entry in perMac {
            for sec in entry.sections where !sec.items.isEmpty {
                let rawKey = sec.key.isEmpty ? sec.title : sec.key
                let key = MergedTaxonomy.normalizeName(rawKey)
                guard !key.isEmpty else { continue }
                if var existing = map[key] {
                    if existing.subtitle.isEmpty && !sec.subtitle.isEmpty {
                        existing.subtitle = sec.subtitle
                    }
                    existing.sources.append((entry.macID, entry.weight, sec.items))
                    map[key] = existing
                } else {
                    order.append(key)
                    map[key] = Bucket(
                        key: key,
                        title: sec.title,
                        subtitle: sec.subtitle,
                        sources: [(entry.macID, entry.weight, sec.items)]
                    )
                }
            }
        }

        return order.compactMap { key in
            guard let bucket = map[key] else { return nil }
            let mergedItems = MergedDiscovery.weightedInterleave(bucket.sources, limit: itemsCap)
            guard !mergedItems.isEmpty else { return nil }
            return MergedHomeSection(
                id: bucket.key,
                title: bucket.title,
                subtitle: bucket.subtitle,
                items: mergedItems
            )
        }
    }

    public static func mergeAnniversaries(
        _ responses: [(macID: String, response: AnniversariesResponse)]
    ) -> [MergedAnniversaryGroup] {
        struct YearBucket {
            let year: Int
            var yearsAgo: Int
            var dateLabel: String
            var videosByMac: [(macID: String, items: [VideoCard])]
            var imagesByMac: [(macID: String, items: [ImageCard])]
        }

        var buckets: [Int: YearBucket] = [:]
        for entry in responses {
            for group in entry.response.groups {
                if var existing = buckets[group.year] {
                    if existing.dateLabel.isEmpty && !group.dateLabel.isEmpty {
                        existing.dateLabel = group.dateLabel
                    }
                    if !group.videos.isEmpty {
                        existing.videosByMac.append((entry.macID, group.videos))
                    }
                    if !group.images.isEmpty {
                        existing.imagesByMac.append((entry.macID, group.images))
                    }
                    buckets[group.year] = existing
                } else {
                    buckets[group.year] = YearBucket(
                        year: group.year,
                        yearsAgo: group.yearsAgo,
                        dateLabel: group.dateLabel,
                        videosByMac: group.videos.isEmpty ? [] : [(entry.macID, group.videos)],
                        imagesByMac: group.images.isEmpty ? [] : [(entry.macID, group.images)]
                    )
                }
            }
        }

        return buckets.values
            .sorted { lhs, rhs in
                if lhs.year != rhs.year { return lhs.year > rhs.year }
                return lhs.yearsAgo < rhs.yearsAgo
            }
            .map { bucket in
                MergedAnniversaryGroup(
                    id: "\(bucket.year)_\(bucket.yearsAgo)",
                    yearsAgo: bucket.yearsAgo,
                    year: bucket.year,
                    dateLabel: bucket.dateLabel,
                    videos: MergedDiscovery.roundRobinInterleave(bucket.videosByMac),
                    images: MergedDiscovery.roundRobinInterleave(bucket.imagesByMac)
                )
            }
            .filter { !$0.videos.isEmpty || !$0.images.isEmpty }
    }
}

// MARK: - Merged Search Data & Logic

public struct MergedUnifiedSearchResult: Hashable, Sendable {
    public var query: String
    public var videos: [Owned<VideoCard>]
    public var images: [Owned<ImageCard>]
    public var people: [MergedEntity]
    public var collections: [MergedEntity]
    public var tags: [MergedEntity]
    public var watchlist: [Owned<WatchlistItem>]
    public var dialogueHits: [Owned<SceneSearchMatch>]
    public var visualHits: [Owned<SceneSearchMatch>]
    public var notices: [String]

    public var isEmpty: Bool {
        videos.isEmpty
            && images.isEmpty
            && people.isEmpty
            && collections.isEmpty
            && tags.isEmpty
            && watchlist.isEmpty
            && dialogueHits.isEmpty
            && visualHits.isEmpty
    }
}

public struct MergedImageSearchResult: Hashable, Sendable {
    public var matches: [Owned<SceneSearchMatch>]
    public var elapsedMs: Int
}

public enum MergedSearchLogic {
    public static func mergeTextSearch(
        query: String,
        responses: [(macID: String, response: UnifiedSearchResponse)],
        limit: Int = 24
    ) -> MergedUnifiedSearchResult {
        let cap = max(0, limit)
        let videos = MergedDiscovery.roundRobinInterleave(
            responses.map { ($0.macID, $0.response.videos) },
            limit: cap
        )
        let images = MergedDiscovery.roundRobinInterleave(
            responses.map { ($0.macID, $0.response.images) },
            limit: cap
        )
        let watchlist = MergedDiscovery.roundRobinInterleave(
            responses.map { ($0.macID, $0.response.watchlist) },
            limit: cap
        )
        let dialogueHits = MergedDiscovery.roundRobinInterleave(
            responses.map { ($0.macID, $0.response.dialogueHits) },
            limit: cap
        )
        let visualHits = MergedDiscovery.roundRobinInterleave(
            responses.map { ($0.macID, $0.response.visualHits) },
            limit: cap
        )

        let people = Array(
            MergedTaxonomy.mergePeople(
                responses.map { ($0.macID, $0.response.people) },
                sort: "count"
            ).prefix(cap)
        )
        let collections = Array(
            MergedTaxonomy.mergeCollections(
                responses.map { ($0.macID, $0.response.collections) }
            ).prefix(cap)
        )
        let tags = Array(
            MergedTaxonomy.mergeTags(
                responses.map { ($0.macID, $0.response.tags) }
            ).prefix(cap)
        )

        var seenNotices = Set<String>()
        var notices: [String] = []
        for entry in responses {
            for note in entry.response.notices {
                let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, seenNotices.insert(trimmed).inserted {
                    notices.append(trimmed)
                }
            }
        }

        return MergedUnifiedSearchResult(
            query: query,
            videos: videos,
            images: images,
            people: people,
            collections: collections,
            tags: tags,
            watchlist: watchlist,
            dialogueHits: dialogueHits,
            visualHits: visualHits,
            notices: notices
        )
    }

    /// Merges reverse-image search matches by descending `score` if any match has `score > 0`,
    /// otherwise falls back to round-robin interleaving across Macs.
    public static func mergeImageSearch(
        responses: [(macID: String, response: SceneSearchResponse)],
        limit: Int = 24
    ) -> MergedImageSearchResult {
        let cap = max(0, limit)
        let elapsedMs = responses.map(\.response.elapsedMs).max() ?? 0
        guard cap > 0, !responses.isEmpty else {
            return MergedImageSearchResult(matches: [], elapsedMs: elapsedMs)
        }

        let hasAnyScore = responses.contains { entry in
            entry.response.items.contains { $0.score > 0 }
        }
        guard hasAnyScore else {
            let interleaved = MergedDiscovery.roundRobinInterleave(
                responses.map { ($0.macID, $0.response.items) },
                limit: cap
            )
            return MergedImageSearchResult(matches: interleaved, elapsedMs: elapsedMs)
        }

        struct TaggedMatch {
            let macOrder: Int
            let itemOrder: Int
            let macID: String
            let match: SceneSearchMatch
        }

        var all: [TaggedMatch] = []
        for (macOrder, entry) in responses.enumerated() {
            for (itemOrder, match) in entry.response.items.enumerated() {
                all.append(TaggedMatch(
                    macOrder: macOrder,
                    itemOrder: itemOrder,
                    macID: entry.macID,
                    match: match
                ))
            }
        }

        all.sort { lhs, rhs in
            let lScored = lhs.match.score > 0
            let rScored = rhs.match.score > 0
            if lScored != rScored { return lScored }
            if lScored && rScored && lhs.match.score != rhs.match.score {
                return lhs.match.score > rhs.match.score
            }
            if lhs.itemOrder != rhs.itemOrder { return lhs.itemOrder < rhs.itemOrder }
            if lhs.macOrder != rhs.macOrder { return lhs.macOrder < rhs.macOrder }
            return lhs.match.id < rhs.match.id
        }

        let merged = all.prefix(cap).map { Owned(macID: $0.macID, item: $0.match) }
        return MergedImageSearchResult(matches: merged, elapsedMs: elapsedMs)
    }
}

// MARK: - Merged Explore & Short Feed Logic

public struct MergedShortFeedScope: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let totalCount: Int
    public let perMacKey: [String: String]
    public let perMacCount: [String: Int]

    public init(
        id: String,
        name: String,
        description: String = "",
        totalCount: Int = 0,
        perMacKey: [String: String] = [:],
        perMacCount: [String: Int] = [:]
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.totalCount = totalCount
        self.perMacKey = perMacKey
        self.perMacCount = perMacCount
    }
}

public enum MergedExploreLogic {
    /// Merges Short Feed scopes across Macs by normalized name (fallback to normalized key).
    public static func mergeShortFeedScopes(
        _ perMac: [(macID: String, scopes: [ShortFeedScope])]
    ) -> [MergedShortFeedScope] {
        struct Acc {
            let id: String
            var name: String
            var description: String
            var totalCount: Int
            var perMacKey: [String: String]
            var perMacCount: [String: Int]
        }

        var order: [String] = []
        var table: [String: Acc] = [:]

        for entry in perMac {
            for scope in entry.scopes {
                let displayName = scope.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallbackKey = scope.key.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalized = MergedTaxonomy.normalizeName(displayName.isEmpty ? fallbackKey : displayName)
                guard !normalized.isEmpty else { continue }
                let safeCount = max(0, scope.count)

                if var existing = table[normalized] {
                    if existing.perMacKey[entry.macID] == nil {
                        existing.perMacKey[entry.macID] = scope.key
                        existing.perMacCount[entry.macID] = safeCount
                        existing.totalCount += safeCount
                    } else {
                        existing.perMacCount[entry.macID, default: 0] += safeCount
                        existing.totalCount += safeCount
                    }
                    if existing.description.isEmpty && !scope.description.isEmpty {
                        existing.description = scope.description
                    }
                    table[normalized] = existing
                } else {
                    order.append(normalized)
                    table[normalized] = Acc(
                        id: normalized,
                        name: displayName.isEmpty ? fallbackKey : displayName,
                        description: scope.description,
                        totalCount: safeCount,
                        perMacKey: [entry.macID: scope.key],
                        perMacCount: [entry.macID: safeCount]
                    )
                }
            }
        }

        return order.compactMap { key in
            guard let acc = table[key] else { return nil }
            return MergedShortFeedScope(
                id: acc.id,
                name: acc.name,
                description: acc.description,
                totalCount: acc.totalCount,
                perMacKey: acc.perMacKey,
                perMacCount: acc.perMacCount
            )
        }
    }

    /// Computes per-Mac weights for the active Short Feed scope (skipping excluded or 0-count Macs).
    public static func shortFeedWeights(
        for scope: MergedShortFeedScope?,
        activeMacIDs: [String],
        excludedMacIDs: Set<String> = []
    ) -> [(macID: String, weight: Int)] {
        var result: [(macID: String, weight: Int)] = []
        for macID in activeMacIDs where !excludedMacIDs.contains(macID) {
            if let scope {
                guard scope.perMacKey[macID] != nil else { continue }
                let count = scope.perMacCount[macID] ?? 0
                if count > 0 {
                    result.append((macID, count))
                }
            } else {
                result.append((macID, 1))
            }
        }
        return result
    }

    /// Weighted-interleaves Explore cards from per-Mac batches by each Mac's total library size.
    public static func interleaveExploreCards(
        _ perMac: [(macID: String, total: Int, items: [ExploreCard])],
        limit: Int = 24
    ) -> [Owned<ExploreCard>] {
        MergedDiscovery.weightedInterleave(
            perMac.map { ($0.macID, max(1, $0.total), $0.items) },
            limit: limit
        )
    }
}
