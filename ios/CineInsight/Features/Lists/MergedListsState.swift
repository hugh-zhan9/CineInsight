import Foundation
import Observation

@MainActor
@Observable
final class MergedListsState {
    enum Query: Equatable {
        case watchlist(query: String, kind: String)
        case charts(year: Int, sort: String, mainMacID: String?)
        case watched
        case queue
        case insights(period: String, year: Int, month: Int, mainMacID: String?)
    }

    struct Scope: Equatable {
        let query: Query
        let sessions: [ObjectIdentifier]
    }

    enum Content {
        case watchlist([Owned<WatchlistItem>], hasMore: Bool)
        case charts(Owned<MovieChartsResponse>)
        case watched(MergedListsData.Watched)
        case queue([Owned<QueueResponse>])
        case insights(MergedListsData.Recap?, InsightsResponse?, insightsFailed: Bool)
    }

    struct Snapshot {
        let scope: Scope
        let content: Content?
        let failedMacIDs: [String]
    }

    private(set) var snapshot: Snapshot?
    private(set) var isLoading = false
    private var pager: MergedPager<WatchlistItem>?
    private var loadTask: Task<Void, Never>?
    private var loadID: UUID?

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
        loadID = nil
        isLoading = false
    }

    func load(
        _ scope: Scope,
        sessions: [MacSession],
        more: Bool = false,
        debounce: Bool = false,
        reuseInsights: Bool = false,
        isCurrent: @escaping @MainActor () -> Bool
    ) async {
        let previous = snapshot?.scope == scope ? snapshot?.content : nil
        if more {
            guard loadTask == nil, previous != nil else { return }
        }
        loadTask?.cancel()
        let id = UUID()
        loadID = id
        isLoading = true

        let task = Task { @MainActor in
            defer {
                if self.loadID == id {
                    self.loadTask = nil
                    self.loadID = nil
                    self.isLoading = false
                }
            }
            if debounce {
                do {
                    try await Task.sleep(for: .milliseconds(280))
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, isCurrent() else { return }
            let result = await self.fetch(
                scope, sessions: sessions, more: more, previous: previous, reuseInsights: reuseInsights
            )
            guard self.loadID == id, !Task.isCancelled, isCurrent() else { return }

            if let pager = result.pager { self.pager = pager }
            self.snapshot = Snapshot(scope: scope, content: result.content, failedMacIDs: result.failedMacIDs)
        }
        loadTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func applyQueueEdit(_ result: QueueResponse, macID: String, scope: Scope) {
        guard let snapshot, snapshot.scope == scope, case .queue(var queues) = snapshot.content,
              let index = queues.firstIndex(where: { $0.macID == macID }),
              queues[index].item.revision <= result.revision
        else { return }
        cancel()
        queues[index] = Owned(macID: macID, item: result)
        self.snapshot = Snapshot(scope: scope, content: .queue(queues), failedMacIDs: snapshot.failedMacIDs)
    }

    private func fetch(
        _ scope: Scope,
        sessions: [MacSession],
        more: Bool,
        previous: Content?,
        reuseInsights: Bool
    ) async -> (content: Content?, failedMacIDs: [String], pager: MergedPager<WatchlistItem>?) {
        switch scope.query {
        case .watchlist(let query, let kind):
            let pager: MergedPager<WatchlistItem>
            let existing: [Owned<WatchlistItem>]
            if more, let currentPager = self.pager, case .watchlist(let items, true) = previous {
                pager = currentPager
                existing = items
            } else {
                pager = MergedPager(sources: sessions.map { session in
                    let api = session.api
                    return MergedPager.Source(macID: session.macID) { cursor in
                        let response = try await api.fetchWatchlist(query: query, kind: kind, cursor: cursor.flatMap(Int.init) ?? 0)
                        return MergedListsData.watchlistPage(response)
                    }
                })
                existing = []
            }
            let page = await pager.nextPage(limit: 40)
            let items = existing + page
            if items.isEmpty && pager.allFailed { return (nil, pager.failedMacIDs, pager) }
            return (.watchlist(items, hasMore: pager.hasMore), pager.failedMacIDs, pager)

        case .charts(let year, let sort, let mainMacID):
            let candidates: [MacSession]
            let existing: MovieChartsResponse?
            var failedMacIDs: [String] = []
            if more, case .charts(let charts) = previous, charts.item.hasMore {
                guard let owner = sessions.first(where: { $0.macID == charts.macID }) else {
                    return (previous, [charts.macID], nil)
                }
                candidates = [owner]
                existing = charts.item
                failedMacIDs = snapshot?.failedMacIDs ?? []
            } else {
                let available = sessions.filter { !$0.api.isUnavailableForQueries }
                let pool = available.isEmpty ? sessions : available
                candidates = pool.sorted {
                    $0.macID == mainMacID && $1.macID != mainMacID
                }
                existing = nil
                if candidates.isEmpty { return (previous, [], nil) }
            }
            for session in candidates {
                guard !Task.isCancelled else { break }
                do {
                    let page = (existing?.page ?? 0) + 1
                    var response = try await session.api.fetchCharts(year: year, sort: sort, page: page)
                    if let existing {
                        let ids = Set(existing.items.map(\.id))
                        response.items = existing.items + response.items.filter { !ids.contains($0.id) }
                    }
                    failedMacIDs.removeAll { $0 == session.macID }
                    return (.charts(Owned(macID: session.macID, item: response)), failedMacIDs, nil)
                } catch {
                    if !failedMacIDs.contains(session.macID) { failedMacIDs.append(session.macID) }
                }
            }
            return (previous, failedMacIDs, nil)

        case .watched:
            let (responses, failures) = await fetchFromMacs(sessions) { try await $0.fetchWatched() }
            let content: Content? = responses.isEmpty ? nil : .watched(MergedListsData.watched(responses))
            return (content, failures, nil)

        case .queue:
            let (responses, failures) = await fetchFromMacs(sessions) { try await $0.fetchQueue() }
            return (responses.isEmpty ? nil : .queue(responses), failures, nil)

        case .insights(let period, let year, let month, let mainMacID):
            let cached: InsightsResponse?
            if reuseInsights, let snapshot, snapshot.scope.sessions == scope.sessions,
               case .insights(_, let insights, false) = snapshot.content {
                cached = insights
            } else {
                cached = nil
            }
            async let recaps = fetchFromMacs(sessions) { try await $0.fetchRecap(period: period, year: year, month: month) }
            async let insights = fetchInsights(sessions, cached: cached)
            let ((recapResults, recapFailures), (insightsResult, insightsFailures)) = await (recaps, insights)
            let recap = MergedListsData.recap(recapResults, mainMacID: mainMacID)
            let failed = Set(recapFailures + insightsFailures)
            return (
                .insights(recap, insightsResult, insightsFailed: !insightsFailures.isEmpty),
                sessions.map(\.macID).filter { failed.contains($0) },
                nil
            )
        }
    }

    private func fetchInsights(_ sessions: [MacSession], cached: InsightsResponse?) async -> (InsightsResponse?, [String]) {
        if let cached { return (cached, []) }
        let (results, failures) = await fetchFromMacs(sessions) { try await $0.fetchInsights() }
        return (MergedListsData.insights(results), failures)
    }

    private func fetchFromMacs<Value: Sendable>(
        _ sessions: [MacSession],
        request: @escaping @Sendable (APIClient) async throws -> Value
    ) async -> ([Owned<Value>], [String]) {
        let clients = sessions.map { ($0.macID, $0.api) }
        return await withTaskGroup(of: (Int, Value?).self) { group in
            for (index, client) in clients.enumerated() {
                group.addTask {
                    do {
                        return (index, try await request(client.1))
                    } catch {
                        return (index, nil)
                    }
                }
            }
            var values: [Owned<Value>] = []
            var failures: [String] = []
            var completed: [(Int, Value?)] = []
            for await result in group { completed.append(result) }
            for (index, value) in completed.sorted(by: { $0.0 < $1.0 }) {
                let macID = clients[index].0
                if let value {
                    values.append(Owned(macID: macID, item: value))
                } else {
                    failures.append(macID)
                }
            }
            return (values, failures)
        }
    }
}
