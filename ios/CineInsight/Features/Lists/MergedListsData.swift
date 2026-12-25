import Foundation

enum MergedListsData {
    struct Watched {
        let entries: [Owned<DiaryEntry>]
        let totalWatched: Int
        let thisYearCount: Int
        let thisMonthCount: Int
    }

    struct Recap {
        let period: String
        let year: Int
        let month: Int
        let label: String
        let overview: RecapOverview
        let topPeople: [Owned<RecapRankItem>]
        let topTags: [Owned<RecapRankItem>]
        let topVideos: [Owned<VideoCard>]
        let highlights: [String]
    }

    static func watchlistPage(_ response: WatchlistResponse) -> MergedPage<WatchlistItem> {
        MergedPage(
            items: response.items,
            nextCursor: response.nextCursor > 0 ? String(response.nextCursor) : nil,
            hasMore: response.hasMore && response.nextCursor > 0,
            // The endpoint has no collection total. Equal weights preserve round-robin order.
            total: 1
        )
    }

    static func watched(_ sources: [Owned<WatchedResponse>]) -> Watched {
        let entries = sources.flatMap { source in
            source.item.entries.map { Owned(macID: source.macID, item: $0) }
        }
        return Watched(
            entries: entries.sorted {
                $0.item.watchedDate.prefix(10) > $1.item.watchedDate.prefix(10)
            },
            totalWatched: sources.reduce(0) { $0 + $1.item.totalWatched },
            thisYearCount: sources.reduce(0) { $0 + $1.item.thisYearCount },
            thisMonthCount: sources.reduce(0) { $0 + $1.item.thisMonthCount }
        )
    }

    static func recap(_ sources: [Owned<RecapResponse>], mainMacID: String?) -> Recap? {
        let main = sources.first { $0.macID == mainMacID }?.item
        guard let periodData = main ?? sources.first?.item else { return nil }

        var overview = RecapOverview()
        var ratingSamples = 0
        var ratingSum = 0.0
        var people: [Owned<RecapRankItem>] = []
        var tags: [String: Owned<RecapRankItem>] = [:]
        var videos: [Owned<VideoCard>] = []
        for source in sources {
            let recap = source.item
            overview.plays += recap.overview.plays
            overview.videos += recap.overview.videos
            overview.durationSeconds += recap.overview.durationSeconds
            overview.activeDays += recap.overview.activeDays
            // The Mac returns no overview rating. The iOS decoder averages rated top videos.
            let ratedCount = recap.topVideos.filter { $0.effectiveRating > 0 }.count
            ratingSum += recap.overview.averageRating * Double(ratedCount)
            ratingSamples += ratedCount

            people += recap.topPeople.map { Owned(macID: source.macID, item: $0) }
            videos += recap.topVideos.map { Owned(macID: source.macID, item: $0) }
            for tag in recap.topTags {
                let key = MergedTaxonomy.normalizeName(tag.name)
                if let previous = tags[key] {
                    var combined = previous.item
                    combined.count += tag.count
                    combined.durationSeconds += tag.durationSeconds
                    tags[key] = Owned(macID: previous.macID, item: combined)
                } else {
                    tags[key] = Owned(macID: source.macID, item: tag)
                }
            }
        }
        overview.averageRating = ratingSamples == 0 ? 0 : ratingSum / Double(ratingSamples)
        return Recap(
            period: periodData.period,
            year: periodData.year,
            month: periodData.month,
            label: periodData.label,
            overview: overview,
            topPeople: Array(people.sorted { $0.item.count > $1.item.count }.prefix(5)),
            topTags: Array(tags.sorted {
                if $0.value.item.count != $1.value.item.count {
                    return $0.value.item.count > $1.value.item.count
                }
                return $0.key < $1.key
            }.prefix(10).map(\.value)),
            topVideos: Array(videos.sorted { $0.item.playCount > $1.item.playCount }.prefix(10)),
            highlights: main.flatMap { $0.highlights.isEmpty ? nil : $0.highlights }
                ?? sources.first(where: { !$0.item.highlights.isEmpty })?.item.highlights ?? []
        )
    }

    static func insights(_ sources: [Owned<InsightsResponse>]) -> InsightsResponse? {
        guard !sources.isEmpty else { return nil }
        let totals = sources.map(\.item)
        let totalVideos = totals.reduce(0) { $0 + $1.totalVideos }
        let watched = totals.reduce(0.0) { $0 + $1.watchedRatio * Double($1.totalVideos) }
        return InsightsResponse(
            totalVideos: totalVideos,
            totalImages: totals.reduce(0) { $0 + $1.totalImages },
            totalSizeBytes: totals.reduce(0) { $0 + $1.totalSizeBytes },
            totalDurationSeconds: totals.reduce(0) { $0 + $1.totalDurationSeconds },
            watchedRatio: totalVideos == 0 ? 0 : watched / Double(totalVideos),
            resolutionBuckets: buckets(totals.flatMap(\.resolutionBuckets)),
            formatBuckets: buckets(totals.flatMap(\.formatBuckets)),
            yearBuckets: buckets(totals.flatMap(\.yearBuckets)),
            tagBuckets: buckets(totals.flatMap(\.tagBuckets))
        )
    }

    private static func buckets(_ items: [InsightsBucket]) -> [InsightsBucket] {
        var byLabel: [String: InsightsBucket] = [:]
        for item in items {
            var bucket = byLabel[item.label] ?? InsightsBucket(label: item.label)
            bucket.count += item.count
            bucket.sizeBytes += item.sizeBytes
            byLabel[item.label] = bucket
        }

        // Bucket families can overlap (tags) or omit entries (unknown metadata).
        let total = items.reduce(0.0) { $0 + Double($1.count) }
        return byLabel.values.map { stored in
            var bucket = stored
            bucket.ratio = total == 0 ? 0 : Double(bucket.count) / total
            return bucket
        }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.label < $1.label
        }
    }
}
