import SwiftUI

/// Obsidian Dark Cinema Lists Hub: Watchlist, Movie Charts, Watched & Diary, Playback Queue, Insights & Recap.
struct ListsView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    enum ListsTab: Int, CaseIterable, Identifiable {
        case watchlist = 0
        case charts = 1
        case watched = 2
        case queue = 3
        case insights = 4

        var id: Int { rawValue }
        var title: String {
            switch self {
            case .watchlist: return "想看"
            case .charts: return "榜单"
            case .watched: return "已看笔记"
            case .queue: return "待播队列"
            case .insights: return "洞察回顾"
            }
        }
    }

    @State private var tab: ListsTab = .watchlist
    @State private var merged = MergedListsState()
    @State private var mergedRecovery = 0
    @State private var editingDiaryMacID: String?

    private struct MergedLoadTrigger: Equatable {
        let scope: MergedListsState.Scope
        let refreshToken: Int
        let recovery: Int
    }

    // MARK: - Watchlist
    @State private var watchlistQuery: String = ""
    @State private var watchlistKindFilter: String = "all"
    @State private var watchlistItems: [WatchlistItem] = []
    @State private var isLoadingWatchlist: Bool = false
    @State private var showAddWatchlistSheet: Bool = false

    // MARK: - Movie Charts
    @State private var chartYear: Int = Calendar.current.component(.year, from: Date())
    @State private var chartAvailableYears: [Int] = []
    @State private var chartSort: String = "rating"
    @State private var chartPage: Int = 1
    @State private var chartHasMore: Bool = false
    @State private var chartItems: [MovieChartItem] = []
    @State private var isLoadingCharts: Bool = false
    @State private var pendingChartMark: (item: MovieChartItem, mark: String, macID: String)?

    // MARK: - Watched & Diary
    @State private var watchedData: WatchedResponse?
    @State private var isLoadingWatched: Bool = false
    @State private var showDiaryEditor: Bool = false
    @State private var editingDiary: DiaryEntry?

    // MARK: - Queue
    @State private var queue: QueueResponse?
    @State private var isLoadingQueue: Bool = false

    // MARK: - Insights & Recap
    @State private var recapPeriod: String = "month"
    @State private var recapYear: Int = Calendar.current.component(.year, from: Date())
    @State private var recapMonth: Int = Calendar.current.component(.month, from: Date())
    @State private var recap: RecapResponse?
    @State private var insights: InsightsResponse?
    @State private var isLoadingInsights: Bool = false

    init() {}

    var body: some View {
        let trigger = mergedScope.map {
            MergedLoadTrigger(scope: $0, refreshToken: router.libraryRefreshToken, recovery: mergedRecovery)
        }
        return VStack(spacing: 0) {
            if fleet.mode == .merged {
                MergedStatusBanner()
                    .padding(.horizontal, 16)
                MergedQueryFailureBanner(failedMacIDs: mergedSnapshot?.failedMacIDs ?? []) {
                    Task { await reloadMerged() }
                }
                .padding(.horizontal, 16)
            }
            topTabBar
                .padding(.vertical, 10)

            Divider().overlay(CinemaTheme.hairline)

            Group {
                switch tab {
                case .watchlist:
                    watchlistView
                case .charts:
                    chartsView
                case .watched:
                    watchedDiaryView
                case .queue:
                    queueView
                case .insights:
                    insightsRecapView
                }
            }
        }
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .navigationTitle("片单与记录")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if fleet.mode == .single { await loadActiveTab() }
        }
        .task(id: trigger) {
            guard let trigger, trigger.scope == mergedScope,
                  trigger.refreshToken == router.libraryRefreshToken, trigger.recovery == mergedRecovery
            else { return }
            let oldQuery = merged.snapshot?.scope.query
            let debounce: Bool
            if case .watchlist(let query, let kind) = trigger.scope.query {
                let prevQuery: String? = {
                    if case .watchlist(let pq, let pk) = oldQuery, pk == kind { return pq }
                    return nil
                }()
                debounce = prevQuery.map { $0 != query } ?? !query.isEmpty
            } else {
                debounce = false
            }
            await reloadMerged(debounce: debounce, reuseInsights: oldQuery != trigger.scope.query)
        }
        .onDisappear {
            if fleet.mode == .merged { merged.cancel() }
        }
        .onChange(of: fleet.mergedStatusIssues.map(\.macID)) { oldIDs, newIDs in
            if !Set(oldIDs).subtracting(newIDs).isEmpty {
                mergedRecovery += 1
            }
        }
        .onChange(of: tab) { _, _ in
            if fleet.mode == .single { Task { await loadActiveTab() } }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if fleet.mode == .single { Task { await loadActiveTab() } }
        }
        .sheet(isPresented: $showAddWatchlistSheet) {
            AddWatchlistSheet(initialKind: watchlistKindFilter == "all" ? "movie" : watchlistKindFilter) { title, kind in
                Task { await createWatchlist(title: title, kind: kind) }
            }
            .presentationDetents(fleet.mode == .merged && fleet.isMainMacUnavailable ? [.medium, .large] : [.height(310)])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showDiaryEditor) {
            let owner = editingDiaryMacID
            DiaryEditorSheet(entry: editingDiary) { req in
                Task { await saveDiary(req, macID: owner) }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var mergedScope: MergedListsState.Scope? {
        guard fleet.mode == .merged else { return nil }
        let query: MergedListsState.Query
        switch tab {
        case .watchlist: query = .watchlist(query: watchlistQuery, kind: watchlistKindFilter)
        case .charts: query = .charts(year: chartYear, sort: chartSort, mainMacID: fleet.mainMacID)
        case .watched: query = .watched
        case .queue: query = .queue
        case .insights:
            query = .insights(period: recapPeriod, year: recapYear, month: recapMonth, mainMacID: fleet.mainMacID)
        }
        return MergedListsState.Scope(query: query, sessions: fleet.activeSessions.map(ObjectIdentifier.init))
    }

    private var mergedSnapshot: MergedListsState.Snapshot? {
        guard let snapshot = merged.snapshot, snapshot.scope == mergedScope else { return nil }
        return snapshot
    }

    private var mergedLoadFailed: Bool {
        mergedSnapshot?.failedMacIDs.isEmpty == false && fleet.onlineActiveSessions.isEmpty && mergedSnapshot?.content == nil
    }

    private var mergedRetryState: some View {
        CinemaEmptyState(
            icon: "wifi.slash",
            title: "暂时无法加载",
            message: "请检查 Mac 连接，或解锁访问 PIN 后重试。",
            actionTitle: "重试"
        ) {
            fleet.probeOfflineActiveMacs()
            Task { await reloadMerged() }
        }
    }

    private func reloadMerged(more: Bool = false, debounce: Bool = false, reuseInsights: Bool = false) async {
        guard let scope = mergedScope, !Task.isCancelled else { return }
        let sessions = fleet.queryableActiveSessions
        let refreshToken = router.libraryRefreshToken
        let recovery = mergedRecovery
        await merged.load(scope, sessions: sessions, more: more, debounce: debounce, reuseInsights: reuseInsights) {
            scope == mergedScope && refreshToken == router.libraryRefreshToken && recovery == mergedRecovery
        }
    }

    private var topTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ListsTab.allCases) { item in
                    let active = tab == item
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            tab = item
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: active ? .bold : .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .cinemaPill(active: active)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - 1. Watchlist

    private var watchlistView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    TextField("搜索想看片单…", text: $watchlistQuery)
                        .font(.system(size: 13.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await loadWatchlist() }
                        }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                )

                Button {
                    showAddWatchlistSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("添加想看")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(CinemaTheme.canvas)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(CinemaTheme.amber)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // 5-Category Filter Bar (全部 / 电影 / 剧集 / 动画 / 综艺 / AV)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    watchlistFilterChip(id: "all", label: "全部")
                    ForEach(WatchlistKindOption.allCases) { opt in
                        watchlistFilterChip(id: opt.rawValue, label: opt.label)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }

            List {
                if fleet.mode == .merged {
                    mergedWatchlistRows
                } else if isLoadingWatchlist && watchlistItems.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().tint(CinemaTheme.amber)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if watchlistItems.isEmpty {
                    CinemaEmptyState(
                        icon: "bookmark",
                        title: "想看片单为空",
                        message: "",
                        actionTitle: "添加想看"
                    ) {
                        showAddWatchlistSheet = true
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(watchlistItems) { item in
                        watchlistRow(item)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                if item.enrichmentStatus == "failed" {
                                    Button {
                                        Task { await retryWatchlistItem(item.id) }
                                    } label: {
                                        Label("重试补全", systemImage: "arrow.clockwise")
                                    }
                                    .tint(CinemaTheme.amber)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Task { await deleteWatchlistItem(item.id) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable {
                if fleet.mode == .merged { fleet.probeOfflineActiveMacs() }
                await loadWatchlist()
            }
        }
        .onChange(of: watchlistQuery) { _, newValue in
            guard fleet.mode == .single else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(280))
                if !Task.isCancelled && newValue == watchlistQuery {
                    await loadWatchlist()
                }
            }
        }
    }

    @ViewBuilder
    private var mergedWatchlistRows: some View {
        if case .watchlist(let items, let hasMore) = mergedSnapshot?.content, !items.isEmpty {
            ForEach(items) { owned in
                watchlistRow(owned.item, macID: owned.macID)
                    .macSession(owned.macID)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        if owned.item.enrichmentStatus == "failed" {
                            Button {
                                Task { await retryWatchlistItem(owned.item.id, macID: owned.macID) }
                            } label: {
                                Label("重试补全", systemImage: "arrow.clockwise")
                            }
                            .tint(CinemaTheme.amber)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            Task { await deleteWatchlistItem(owned.item.id, macID: owned.macID) }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
            }
            if hasMore {
                Button("加载更多") { Task { await reloadMerged(more: true) } }
                    .disabled(merged.isLoading)
                    .listRowBackground(Color.clear)
            }
        } else if merged.isLoading {
            ProgressView()
                .tint(CinemaTheme.amber)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else if mergedLoadFailed {
            mergedRetryState
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } else {
            CinemaEmptyState(
                icon: "bookmark",
                title: watchlistQuery.isEmpty ? "想看片单为空" : "没有匹配的想看片单条目",
                message: ""
            )
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    private func watchlistRow(_ item: WatchlistItem, macID: String? = nil) -> some View {
        Button {
            if let vid = item.linkedVideoID {
                router.openVideo(vid, macID: macID)
            }
        } label: {
            HStack(spacing: 12) {
                Group {
                    if !item.posterPath.isEmpty {
                        PinnedAsyncImage(path: item.posterPath, contentMode: .fill)
                    } else if let vid = item.linkedVideoID {
                        PinnedAsyncImage(path: "/api/ios/v1/thumb/video/\(vid)?kind=poster", contentMode: .fill)
                    } else {
                        ZStack {
                            CinemaTheme.surfaceElevated
                            Image(systemName: "film")
                                .foregroundStyle(CinemaTheme.inkMuted)
                        }
                    }
                }
                .frame(width: 58, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(CinemaTheme.cardTitle(14.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)
                        Spacer()
                        if item.inLibrary {
                            Text("片库已有")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(CinemaTheme.canvas)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(CinemaTheme.amber)
                                .clipShape(Capsule())
                        }
                    }

                    if !item.originalTitle.isEmpty {
                        Text(item.originalTitle)
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 8) {
                        Text(item.kindLabel)
                            .font(CinemaTheme.caption(10.5))
                            .foregroundStyle(CinemaTheme.amberBright)
                        if item.year > 0 {
                            Text("\(item.year)")
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        if item.rating > 0 {
                            CinemaRatingBadge(rating: item.rating)
                        }
                        if item.enrichmentStatus == "failed" {
                            Text("待重试")
                                .font(CinemaTheme.caption(10.5))
                                .foregroundStyle(CinemaTheme.crimson)
                        }
                        if let macID { MacOriginBadge(macID: macID) }
                    }

                    if !item.genres.isEmpty {
                        Text(item.genres)
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
            .cinemaCard()
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Movie Charts

    private var mergedCharts: Owned<MovieChartsResponse>? {
        guard case .charts(let result) = mergedSnapshot?.content else { return nil }
        return result
    }

    private var mainMacStatus: String {
        let name = fleet.mainMacID.flatMap { fleet.displayName(for: $0) } ?? "Mac"
        if fleet.mainSession?.api.pinRequired == true { return "主 Mac「\(name)」需要解锁 PIN" }
        return fleet.isMainMacUnavailable ? "主 Mac「\(name)」当前离线" : "当前浏览的榜单来自其他 Mac"
    }

    private var chartsView: some View {
        let charts = mergedCharts
        let scope = mergedScope
        let years = fleet.mode == .merged ? charts?.item.availableYears ?? [] : chartAvailableYears
        let sorts = ["rating", "release"]
        let items = fleet.mode == .merged ? charts?.item.items ?? [] : chartItems
        let loading = fleet.mode == .merged ? merged.isLoading : isLoadingCharts
        return VStack(spacing: 0) {
            if fleet.mode == .merged, let charts, charts.macID != fleet.mainMacID, fleet.isMainMacUnavailable {
                HStack {
                    let name = fleet.displayName(for: charts.macID) ?? "Mac"
                    Text("\(mainMacStatus)，当前浏览「\(name)」的榜单")
                        .font(CinemaTheme.caption(12))
                    Spacer(minLength: 4)
                    Button("设为主 Mac") {
                        fleet.setMainMac(charts.macID)
                        router.showToast("已将「\(name)」设为主 Mac")
                    }
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize()
                }
                .padding(10)
                .background(CinemaTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: CinemaTheme.radiusMD))
                .padding(.horizontal, 16)
            }
            HStack(spacing: 10) {
                Menu {
                    let availableYears = years.isEmpty
                        ? Array((2015...Calendar.current.component(.year, from: Date())).reversed())
                        : years
                    ForEach(availableYears, id: \.self) { yr in
                        Button {
                            chartYear = yr
                            if fleet.mode == .single {
                                chartPage = 1
                                Task { await loadCharts(reset: true) }
                            }
                        } label: {
                            HStack {
                                Text("\(yr) 年")
                                if yr == chartYear { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .font(.system(size: 12))
                        Text("\(chartYear) 年")
                            .font(CinemaTheme.metadata(13))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .cinemaPill(active: false)
                }

                Menu {
                    ForEach(sorts, id: \.self) { sort in
                        Button {
                            chartSort = sort
                            if fleet.mode == .single {
                                chartPage = 1
                                Task { await loadCharts(reset: true) }
                            }
                        } label: {
                            HStack {
                                Text(chartSortLabel(sort))
                                if chartSort == sort { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11))
                        Text(chartSortLabel(chartSort))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .cinemaPill(active: false)
                }

                Spacer()

                Button {
                    Task { await triggerChartRefresh() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text("同步")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .cinemaPill(active: false)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                if loading && items.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if items.isEmpty && fleet.mode == .merged && mergedLoadFailed {
                    mergedRetryState
                } else if items.isEmpty {
                    CinemaEmptyState(
                        icon: "trophy",
                        title: "暂无榜单记录",
                        message: "",
                        actionTitle: "立即同步"
                    ) {
                        Task { await triggerChartRefresh() }
                    }
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(items) { item in
                            if let charts {
                                chartRow(item, macID: charts.macID)
                                    .macSession(charts.macID)
                                    .onAppear {
                                        guard item.id == items.last?.id, charts.item.hasMore, !merged.isLoading else { return }
                                        Task {
                                            guard scope == mergedScope, mergedCharts?.item.page == charts.item.page else { return }
                                            await reloadMerged(more: true)
                                        }
                                    }
                            } else {
                                chartRow(item)
                                    .onAppear {
                                        if item.id == chartItems.last?.id && chartHasMore && !isLoadingCharts {
                                            chartPage += 1
                                            Task { await loadCharts(reset: false) }
                                        }
                                    }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 104)
                }
            }
            .refreshable {
                if fleet.mode == .merged {
                    fleet.probeOfflineActiveMacs()
                    await reloadMerged()
                } else {
                    chartPage = 1
                    await loadCharts(reset: true)
                }
            }
        }
        .alert("榜单标记需写入主 Mac", isPresented: Binding(
            get: { pendingChartMark != nil },
            set: { if !$0 { pendingChartMark = nil } }
        ), presenting: pendingChartMark) { pending in
            let name = fleet.displayName(for: pending.macID) ?? "Mac"
            Button("将「\(name)」设为主 Mac 并标记") {
                fleet.setMainMac(pending.macID)
                Task { await markChartItem(pending.item, mark: pending.mark, macID: pending.macID) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text(mainMacStatus)
        }
    }

    private func chartRow(_ item: MovieChartItem, macID: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("#\(item.rank)")
                    .font(CinemaTheme.metadata(13))
                    .fontWeight(.bold)
                    .foregroundStyle(item.rank <= 3 ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                    .frame(width: 30)

                if !item.posterPath.isEmpty {
                    PinnedAsyncImage(path: item.posterPath, contentMode: .fill)
                        .frame(width: 52, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(CinemaTheme.cardTitle(14.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)
                        Spacer()
                        if item.rating > 0 {
                            CinemaRatingBadge(rating: item.rating)
                        }
                    }

                    HStack(spacing: 8) {
                        if item.year > 0 {
                            Text("\(item.year)")
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        if !item.countries.isEmpty {
                            Text(item.countries)
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .lineLimit(1)
                        }
                    }

                    if !item.directors.isEmpty || !item.genres.isEmpty {
                        Text([item.directors, item.genres].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .lineLimit(1)
                    }
                }
            }

            HStack(spacing: 8) {
                if item.inLibrary, let vid = item.linkedVideoID {
                    Button {
                        router.openVideo(vid, macID: macID)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "play.rectangle.fill")
                            Text("片库已有")
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.amber)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                if let macID { MacOriginBadge(macID: macID) }

                Spacer()

                chartMarkButton(item: item, markValue: "watched", title: "已看", icon: "checkmark.circle", macID: macID)
                chartMarkButton(item: item, markValue: "want", title: "想看", icon: "bookmark", macID: macID)
                if !item.mark.isEmpty {
                    Button {
                        Task { await markChartItem(item, mark: "clear", macID: macID) }
                    } label: {
                        Text("清除")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .cinemaCard()
    }

    private func chartMarkButton(item: MovieChartItem, markValue: String, title: String, icon: String, macID: String?) -> some View {
        let active = item.mark == markValue
        return Button {
            Task { await markChartItem(item, mark: markValue, macID: macID) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: active ? "\(icon).fill" : icon)
                    .font(.system(size: 10.5))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .cinemaPill(active: active)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 3. Watched & Diary

    private var mergedWatched: MergedListsData.Watched? {
        guard case .watched(let result) = mergedSnapshot?.content else { return nil }
        return result
    }

    private var watchedDiaryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    if let data = mergedWatched {
                        kpiTile(title: "累计已看", value: "\(data.totalWatched)")
                        kpiTile(title: "今年已看", value: "\(data.thisYearCount)")
                        kpiTile(title: "本月已看", value: "\(data.thisMonthCount)")
                    } else if let data = watchedData {
                        kpiTile(title: "累计已看", value: "\(data.totalWatched)")
                        kpiTile(title: "今年已看", value: "\(data.thisYearCount)")
                        kpiTile(title: "本月已看", value: "\(data.thisMonthCount)")
                    }
                }

                CinemaSectionHeader(
                    title: "观影笔记",
                    actionTitle: "写观影笔记",
                    actionIcon: "square.and.pencil"
                ) {
                    editingDiary = nil
                    editingDiaryMacID = nil
                    showDiaryEditor = true
                }

                if fleet.mode == .merged {
                    mergedDiaryRows
                } else if isLoadingWatched && watchedData == nil {
                    HStack {
                        Spacer()
                        ProgressView().tint(CinemaTheme.amber)
                        Spacer()
                    }
                    .padding(.vertical, 36)
                } else if let entries = watchedData?.entries, !entries.isEmpty {
                    let grouped = Dictionary(grouping: entries) { entry -> String in
                        let prefix = String(entry.watchedDate.prefix(4))
                        return prefix.isEmpty ? "更早" : prefix
                    }
                    let sortedYears = grouped.keys.sorted(by: >)

                    ForEach(sortedYears, id: \.self) { yearKey in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(yearKey)
                                .font(CinemaTheme.sectionTitle(16))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.top, 4)

                            ForEach(grouped[yearKey] ?? []) { entry in
                                diaryCard(entry)
                            }
                        }
                    }
                } else {
                    emptyDiary
                }
            }
            .padding(16)
        }
        .refreshable {
            if fleet.mode == .merged { fleet.probeOfflineActiveMacs() }
            await loadWatched()
        }
    }

    @ViewBuilder
    private var mergedDiaryRows: some View {
        if let entries = mergedWatched?.entries, !entries.isEmpty {
            let groups = Dictionary(grouping: entries) {
                let year = String($0.item.watchedDate.prefix(4))
                return year.isEmpty ? "更早" : year
            }
            ForEach(groups.keys.sorted { ($0 == "更早" ? "" : $0) > ($1 == "更早" ? "" : $1) }, id: \.self) { year in
                VStack(alignment: .leading, spacing: 10) {
                    Text(year)
                        .font(CinemaTheme.sectionTitle(16))
                        .foregroundStyle(CinemaTheme.amberBright)
                        .padding(.top, 4)
                    ForEach(groups[year] ?? []) { entry in
                        diaryCard(entry.item, macID: entry.macID)
                            .macSession(entry.macID)
                    }
                }
            }
        } else if merged.isLoading {
            ProgressView().tint(CinemaTheme.amber)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
        } else if mergedLoadFailed {
            mergedRetryState
        } else {
            emptyDiary
        }
    }

    private var emptyDiary: some View {
        CinemaEmptyState(
            icon: "book.closed",
            title: "暂无观影笔记",
            message: "点击「写观影笔记」记录你刚刚看完的影片。",
            actionTitle: "写观影笔记"
        ) {
            editingDiary = nil
            editingDiaryMacID = nil
            showDiaryEditor = true
        }
    }

    private func kpiTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(CinemaTheme.heroTitle(22))
                .foregroundStyle(CinemaTheme.amberBright)
            Text(title)
                .font(CinemaTheme.caption(11))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .cinemaCard()
    }

    private func diaryCard(_ entry: DiaryEntry, macID: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                if !entry.thumbPath.isEmpty {
                    PinnedAsyncImage(path: entry.thumbPath, contentMode: .fill)
                        .frame(width: 54, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entry.title.isEmpty ? "观影记录 #\(entry.id)" : entry.title)
                            .font(CinemaTheme.cardTitle(14.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)
                        Spacer()
                        if entry.rating > 0 {
                            CinemaRatingBadge(rating: entry.rating)
                        }
                    }

                    HStack(spacing: 8) {
                        if let macID { MacOriginBadge(macID: macID) }
                        if !entry.watchedDate.isEmpty {
                            Text(entry.watchedDate)
                                .font(CinemaTheme.metadata(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        if entry.rewatch {
                            Text("重温")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CinemaTheme.amber.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }

                    if !entry.note.isEmpty {
                        Text(entry.note)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkPrimary.opacity(0.9))
                            .lineSpacing(3)
                            .padding(.top, 2)
                    }
                }
            }

            HStack(spacing: 12) {
                if let vid = entry.videoID {
                    Button {
                        router.openVideo(vid, macID: macID)
                    } label: {
                        Label("查看影片", systemImage: "film")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.amber)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button {
                    editingDiary = entry
                    editingDiaryMacID = macID
                    showDiaryEditor = true
                } label: {
                    Text("编辑")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    Task { await deleteDiary(entry, macID: macID) }
                } label: {
                    Text("删除")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.crimson)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .cinemaCard()
    }

    // MARK: - 4. Playback Queue

    private var queueView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if fleet.mode == .single {
                    queueContents(queue, loading: isLoadingQueue)
                } else if case .queue(let queues) = mergedSnapshot?.content, !queues.isEmpty {
                    ForEach(queues, id: \.macID) { owned in
                        queueContents(owned.item, loading: false, macID: owned.macID)
                    }
                } else if !merged.isLoading && mergedLoadFailed {
                    mergedRetryState
                } else {
                    queueContents(nil, loading: merged.isLoading)
                }
            }
            .padding(16)
        }
        .refreshable {
            if fleet.mode == .merged { fleet.probeOfflineActiveMacs() }
            await loadQueue()
        }
    }

    @ViewBuilder
    private func queueContents(_ queue: QueueResponse?, loading: Bool, macID: String? = nil) -> some View {
        if let queue {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(queue.status == "playing" ? CinemaTheme.emerald : CinemaTheme.amber)
                            .frame(width: 7, height: 7)
                        Text("\(macID.flatMap { fleet.displayName(for: $0) } ?? "Mac") 队列状态：\(queue.status.isEmpty ? "空闲" : queue.status)")
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    Text("共 \(queue.items.count) 项 · 播放器 \(queue.player.isEmpty ? "默认" : queue.player)")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                Spacer()
                if !queue.items.isEmpty {
                    Button("清空") {
                        Task { await clearQueue(revision: queue.revision, macID: macID) }
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.crimson)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(CinemaTheme.crimson.opacity(0.14))
                    .clipShape(Capsule())
                }
            }
            .padding(12)
            .cinemaCard()
        }

        if loading && queue == nil {
            HStack {
                Spacer()
                ProgressView().tint(CinemaTheme.amber)
                Spacer()
            }
            .padding(.vertical, 48)
        } else if let items = queue?.items, !items.isEmpty {
            let allVideoIDs = items.map(\.videoID)
            LazyVStack(spacing: 10) {
                ForEach(items) { entry in
                    if let macID {
                        queueEntryRow(entry, allVideoIDs: allVideoIDs, revision: queue?.revision ?? 0, macID: macID)
                            .macSession(macID)
                    } else {
                        queueEntryRow(entry, allVideoIDs: allVideoIDs, revision: queue?.revision ?? 0)
                    }
                }
            }
        } else {
            CinemaEmptyState(
                icon: "list.bullet.rectangle",
                title: "待播队列为空",
                message: "可在影片详情或作品集中点击「加入待播」添加影片。"
            )
        }
    }

    private func queueEntryRow(_ entry: QueueEntry, allVideoIDs: [Int], revision: UInt64, macID: String? = nil) -> some View {
        HStack(spacing: 12) {
            Button {
                router.playVideo(
                    id: entry.videoID,
                    title: entry.title,
                    startPosition: Double(entry.position),
                    duration: entry.duration,
                    queueVideoIDs: allVideoIDs,
                    macID: macID
                )
            } label: {
                HStack(spacing: 12) {
                    PinnedAsyncImage(path: entry.effectiveThumbPath, contentMode: .fill)
                        .frame(width: 84, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(entry.isCurrent ? CinemaTheme.amber : CinemaTheme.hairline, lineWidth: entry.isCurrent ? 1.5 : 1)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            if entry.isCurrent {
                                Text("当前")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(CinemaTheme.canvas)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CinemaTheme.amber)
                                    .clipShape(Capsule())
                            }
                            Text(entry.title.isEmpty ? "视频 #\(entry.videoID)" : entry.title)
                                .font(CinemaTheme.cardTitle(13.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(2)
                        }

                        if let macID { MacOriginBadge(macID: macID) }
                        if entry.duration > 0 {
                            Text(entry.formattedDuration)
                                .font(CinemaTheme.metadata(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    router.playVideo(
                        id: entry.videoID,
                        title: entry.title,
                        startPosition: Double(entry.position),
                        duration: entry.duration,
                        queueVideoIDs: allVideoIDs,
                        macID: macID
                    )
                } label: {
                    Label("在 iPhone 播放", systemImage: "iphone")
                }

                Button {
                    Task { await pushEntryToMac(entry, revision: revision, macID: macID) }
                } label: {
                    Label("推送到 Mac 播放", systemImage: "desktopcomputer")
                }

                Button {
                    router.openVideo(entry.videoID, macID: macID)
                } label: {
                    Label("查看影片详情", systemImage: "info.circle")
                }

                Divider()

                Button(role: .destructive) {
                    Task { await removeQueueEntry(entry.id, revision: revision, macID: macID) }
                } label: {
                    Label("从队列移除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 19))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(4)
            }
        }
        .padding(10)
        .cinemaCard()
    }

    // MARK: - 5. Insights & Recap

    private var insightsRecapView: some View {
        let mergedRecap: MergedListsData.Recap?
        let activeInsights: InsightsResponse?
        if case .insights(let data, let statistics, _) = mergedSnapshot?.content {
            mergedRecap = data
            activeInsights = statistics
        } else {
            mergedRecap = nil
            activeInsights = insights
        }
        let label = mergedRecap?.label ?? recap?.label
        let overview = mergedRecap?.overview ?? recap?.overview
        let highlights = mergedRecap?.highlights ?? recap?.highlights ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Recap Card
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        CinemaSectionHeader(
                            title: "观影回顾",
                            subtitle: label?.isEmpty == false ? label : nil
                        )
                    }

                    HStack(spacing: 8) {
                        ForEach([("month", "本月"), ("year", "今年"), ("live", "累计")], id: \.0) { pair in
                            Button {
                                recapPeriod = pair.0
                                if fleet.mode == .single { Task { await loadRecap() } }
                            } label: {
                                Text(pair.1)
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .cinemaPill(active: recapPeriod == pair.0)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let overview {
                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: 10
                        ) {
                            recapStatBox(title: "观影时长", value: overview.formattedDuration)
                            recapStatBox(title: "播放次数", value: "\(overview.plays) 次")
                            recapStatBox(title: "活跃天数", value: "\(overview.activeDays) 天")
                            recapStatBox(
                                title: "平均评分",
                                value: overview.averageRating > 0 ? String(format: "%.1f ★", overview.averageRating) : "-"
                            )
                        }

                        if !highlights.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(highlights, id: \.self) { line in
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "sparkle")
                                            .font(.system(size: 10))
                                            .foregroundStyle(CinemaTheme.amber)
                                            .padding(.top, 3)
                                        Text(line)
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                    }
                                }
                            }
                            .padding(10)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                        }

                        if let mergedRecap, !mergedRecap.topPeople.isEmpty {
                            recapPeopleRail {
                                ForEach(mergedRecap.topPeople) { owned in
                                    recapPersonCard(owned.item, macID: owned.macID)
                                        .macSession(owned.macID)
                                }
                            }
                        } else if let recap, !recap.topPeople.isEmpty {
                            recapPeopleRail {
                                ForEach(recap.topPeople.prefix(10)) { item in
                                    recapPersonCard(item)
                                }
                            }
                        }
                    } else if fleet.mode == .merged ? merged.isLoading : isLoadingInsights {
                        HStack {
                            Spacer()
                            ProgressView().tint(CinemaTheme.amber)
                            Spacer()
                        }
                        .padding(.vertical, 24)
                    }
                }
                .padding(14)
                .cinemaCard()

                // Insights Card
                if let insights = activeInsights {
                    VStack(alignment: .leading, spacing: 16) {
                        CinemaSectionHeader(title: "片库洞察")

                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: 10
                        ) {
                            recapStatBox(title: "视频总数", value: "\(insights.totalVideos)")
                            recapStatBox(title: "图片总数", value: "\(insights.totalImages)")
                            recapStatBox(title: "总占用空间", value: insights.formattedTotalSize)
                            recapStatBox(title: "总片长", value: insights.formattedTotalDuration)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("片库已看比例")
                                    .font(CinemaTheme.caption(12))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                Spacer()
                                Text(String(format: "%.1f%%", insights.watchedRatio * 100))
                                    .font(CinemaTheme.metadata(12))
                                    .foregroundStyle(CinemaTheme.amberBright)
                            }
                            CinemaProgressBar(progress: insights.watchedRatio, height: 5)
                        }
                        .padding(12)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))

                        bucketBarsSection(title: "分辨率分布", buckets: insights.resolutionBuckets)
                        bucketBarsSection(title: "封装格式分布", buckets: insights.formatBuckets)
                        bucketBarsSection(title: "热门标签分布", buckets: insights.tagBuckets)
                    }
                    .padding(14)
                    .cinemaCard()
                }
            }
            .padding(16)
        }
        .refreshable {
            if fleet.mode == .merged { fleet.probeOfflineActiveMacs() }
            await loadInsightsAndRecap()
        }
    }

    private func recapPeopleRail<Cards: View>(@ViewBuilder cards: () -> Cards) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("高频人物")
                .font(CinemaTheme.cardTitle(13))
                .foregroundStyle(CinemaTheme.inkSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10, content: cards)
            }
        }
    }

    private func recapPersonCard(_ item: RecapRankItem, macID: String? = nil) -> some View {
        Button {
            router.openPerson(item.id, macID: macID)
        } label: {
            VStack(spacing: 4) {
                let avatar = item.avatarPath.isEmpty ? "/api/ios/v1/thumb/person/\(item.id)" : item.avatarPath
                PinnedAsyncImage(path: avatar, contentMode: .fill)
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
                Text(item.name)
                    .font(CinemaTheme.caption(11))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Text("\(item.count) 次")
                    .font(CinemaTheme.caption(10))
                    .foregroundStyle(CinemaTheme.amber)
                if let macID { MacOriginBadge(macID: macID) }
            }
            .frame(width: 64)
        }
        .buttonStyle(.plain)
    }

    private func recapStatBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(CinemaTheme.metadata(17))
                .fontWeight(.bold)
                .foregroundStyle(CinemaTheme.amberBright)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(CinemaTheme.caption(11))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                .stroke(CinemaTheme.hairline, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func bucketBarsSection(title: String, buckets: [InsightsBucket]) -> some View {
        if !buckets.isEmpty {
            let maxCount = max(1, buckets.map(\.count).max() ?? 1)
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)

                ForEach(buckets.prefix(8)) { bucket in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(bucket.label)
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            Text(bucket.sizeBytes > 0 ? "\(bucket.count) · \(bucket.formattedSize)" : "\(bucket.count)")
                                .font(CinemaTheme.metadata(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        let ratio = bucket.ratio > 0 ? bucket.ratio : Double(bucket.count) / Double(maxCount)
                        CinemaProgressBar(progress: ratio, height: 4)
                    }
                }
            }
        }
    }

    // MARK: - API Loaders & Mutations

    private func loadActiveTab() async {
        switch tab {
        case .watchlist: await loadWatchlist()
        case .charts:
            if chartItems.isEmpty { await loadCharts(reset: true) }
        case .watched: await loadWatched()
        case .queue: await loadQueue()
        case .insights: await loadInsightsAndRecap()
        }
    }

    private func watchlistFilterChip(id: String, label: String) -> some View {
        let active = watchlistKindFilter == id
        return Button {
            watchlistKindFilter = id
            if fleet.mode == .single {
                Task { await loadWatchlist() }
            }
        } label: {
            Text(label)
                .font(.system(size: 12.5, weight: active ? .bold : .medium))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .cinemaPill(active: active)
        }
        .buttonStyle(.plain)
    }

    private func loadWatchlist() async {
        if fleet.mode == .merged {
            await reloadMerged()
            return
        }
        isLoadingWatchlist = true
        defer { isLoadingWatchlist = false }
        do {
            let res = try await api.fetchWatchlist(query: watchlistQuery, kind: watchlistKindFilter, cursor: 0, limit: 80)
            watchlistItems = res.items
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func retryWatchlistItem(_ id: Int, macID: String? = nil) async {
        guard let api = writeAPI(macID: macID) else { return }
        do {
            try await api.retryWatchlist(id: id)
            router.showToast("已重新排队补全信息")
            await loadWatchlist()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func triggerChartRefresh() async {
        guard let targetAPI = writeAPI(macID: fleet.mainSession?.macID) else { return }
        do {
            try await targetAPI.refreshCharts(year: chartYear)
            router.showToast("已开始同步 \(chartYear) 年度榜单")
            try? await Task.sleep(for: .seconds(2))
            if fleet.mode == .merged {
                await reloadMerged()
            } else {
                chartPage = 1
                await loadCharts(reset: true)
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func createWatchlist(title: String, kind: String) async {
        guard let api = writeAPI(macID: fleet.mainSession?.macID) else { return }
        do {
            try await api.createWatchlist(title: title, kind: kind)
            router.showToast("已加入想看片单")
            if fleet.mode == .single || tab == .watchlist { await loadWatchlist() }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteWatchlistItem(_ id: Int, macID: String? = nil) async {
        guard let api = writeAPI(macID: macID) else { return }
        do {
            try await api.deleteWatchlist(id: id)
            if fleet.mode == .single {
                watchlistItems.removeAll { $0.id == id }
            } else if tab == .watchlist {
                await reloadMerged()
            }
            router.showToast("已删除想看条目")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadCharts(reset: Bool) async {
        isLoadingCharts = true
        defer { isLoadingCharts = false }
        do {
            let res = try await api.fetchCharts(year: chartYear, sort: chartSort, page: chartPage)
            if !res.availableYears.isEmpty {
                chartAvailableYears = res.availableYears
            }
            if reset {
                chartItems = res.items
            } else {
                let existing = Set(chartItems.map(\.id))
                chartItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
            }
            chartHasMore = res.hasMore
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func markChartItem(_ item: MovieChartItem, mark: String, macID: String?) async {
        if fleet.mode == .merged, let macID, macID != fleet.mainMacID {
            pendingChartMark = (item, mark, macID)
            return
        }
        guard let api = writeAPI(macID: macID) else { return }
        do {
            try await api.markChart(doubanID: item.doubanID, mark: mark)
            if fleet.mode == .merged {
                if tab == .charts { await reloadMerged() }
            } else if let idx = chartItems.firstIndex(where: { $0.id == item.id }) {
                chartItems[idx].mark = (mark == "clear" ? "" : mark)
            }
            router.showToast(mark == "clear" ? "已清除标记" : "已更新榜单标记")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func chartSortLabel(_ sort: String) -> String {
        switch sort {
        case "rating": return "按评分"
        case "release": return "按上映日期"
        default: return sort
        }
    }

    private func loadWatched() async {
        if fleet.mode == .merged {
            await reloadMerged()
            return
        }
        isLoadingWatched = true
        defer { isLoadingWatched = false }
        do {
            watchedData = try await api.fetchWatched()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveDiary(_ req: DiarySaveRequest, macID: String?) async {
        let target = req.id == nil ? fleet.mainSession?.macID : macID
        guard let api = writeAPI(macID: target) else { return }
        do {
            try await api.saveDiary(req)
            router.showToast("已保存观影笔记")
            if fleet.mode == .single || tab == .watched { await loadWatched() }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteDiary(_ entry: DiaryEntry, macID: String? = nil) async {
        guard let api = writeAPI(macID: macID) else { return }
        do {
            try await api.deleteDiary(id: entry.id, revision: entry.revision)
            if fleet.mode == .single || tab == .watched { await loadWatched() }
            router.showToast("已删除笔记")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadQueue() async {
        if fleet.mode == .merged {
            await reloadMerged()
            return
        }
        isLoadingQueue = true
        defer { isLoadingQueue = false }
        do {
            queue = try await api.fetchQueue()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func pushEntryToMac(_ entry: QueueEntry, revision: UInt64, macID: String? = nil) async {
        guard let api = writeAPI(macID: macID) else { return }
        do {
            try await api.remotePlay(queueEntryID: entry.id, queueRevision: revision)
            router.showToast("已在 Mac 端开始播放「\(entry.title)」")
            if fleet.mode == .single || tab == .queue { await loadQueue() }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeQueueEntry(_ entryID: Int, revision: UInt64, macID: String? = nil) async {
        guard let api = writeAPI(macID: macID) else { return }
        let scope = mergedScope
        do {
            let updated = try await api.editQueue(QueueEditRequest(action: "remove", entryID: entryID, revision: revision))
            applyQueueEdit(updated, macID: macID, scope: scope)
            router.showToast("已移出待播队列")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func clearQueue(revision: UInt64, macID: String? = nil) async {
        guard let api = writeAPI(macID: macID) else { return }
        let scope = mergedScope
        do {
            let updated = try await api.editQueue(QueueEditRequest(action: "clear", revision: revision))
            applyQueueEdit(updated, macID: macID, scope: scope)
            router.showToast("已清空待播队列")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func writeAPI(macID: String?) -> APIClient? {
        if fleet.mode == .single { return api }
        guard let macID, let session = fleet.session(for: macID) else {
            router.showToast("找不到此操作所属的 Mac", isError: true)
            return nil
        }
        return session.api
    }

    private func applyQueueEdit(_ updated: QueueResponse, macID: String?, scope: MergedListsState.Scope?) {
        if fleet.mode == .single {
            queue = updated
        } else if let macID, let scope, scope == mergedScope {
            merged.applyQueueEdit(updated, macID: macID, scope: scope)
        }
    }

    private func loadInsightsAndRecap() async {
        if fleet.mode == .merged {
            await reloadMerged()
            return
        }
        isLoadingInsights = true
        defer { isLoadingInsights = false }
        async let rTask: () = loadRecap()
        async let iTask: () = loadInsightsOnly()
        _ = await (rTask, iTask)
    }

    private func loadInsightsOnly() async {
        if let fetched = try? await api.fetchInsights() {
            insights = fetched
        }
    }

    private func loadRecap() async {
        do {
            recap = try await api.fetchRecap(period: recapPeriod, year: recapYear, month: recapMonth)
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Supporting Sheets

private struct AddWatchlistSheet: View {
    var initialKind: String = "movie"
    let onSave: (String, String) -> Void

    @Environment(MacFleet.self) private var fleet
    @Environment(\.dismiss) private var dismiss
    @State private var title: String = ""
    @State private var kind: String = "movie"
    @State private var didAppear = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                MainMacUnavailableBanner(actionTitle: "添加想看")
                TextField("输入片名或番号…", text: $title)
                    .font(.system(size: 15))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .padding(12)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                            .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                    )
                    .onChange(of: title) { _, newValue in
                        if WatchlistKindOption.looksLikeAVCode(newValue) && kind != "av" {
                            kind = "av"
                        }
                    }

                HStack(spacing: 8) {
                    ForEach(WatchlistKindOption.allCases) { opt in
                        Button {
                            kind = opt.rawValue
                        } label: {
                            Text(opt.label)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .cinemaPill(active: kind == opt.rawValue)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()
            }
            .onAppear {
                if !didAppear {
                    didAppear = true
                    kind = initialKind
                }
            }
            .padding(18)
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("添加想看")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        onSave(trimmed, kind)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CinemaTheme.amber)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (fleet.mode == .merged && fleet.isMainMacUnavailable))
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct DiaryEditorSheet: View {
    let entry: DiaryEntry?
    let onSave: (DiarySaveRequest) -> Void

    @Environment(MacFleet.self) private var fleet
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var watchedDate: Date
    @State private var rating: Double
    @State private var note: String
    @State private var rewatch: Bool

    init(entry: DiaryEntry?, onSave: @escaping (DiarySaveRequest) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _title = State(initialValue: entry?.title ?? "")
        _rating = State(initialValue: entry?.rating ?? 4.0)
        _note = State(initialValue: entry?.note ?? "")
        _rewatch = State(initialValue: entry?.rewatch ?? false)

        if let raw = entry?.watchedDate, !raw.isEmpty {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            _watchedDate = State(initialValue: df.date(from: String(raw.prefix(10))) ?? Date())
        } else {
            _watchedDate = State(initialValue: Date())
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if entry == nil {
                        MainMacUnavailableBanner(actionTitle: "新建观影笔记")
                    }
                    TextField("影片标题…", text: $title)
                        .font(.system(size: 15))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(12)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))

                    DatePicker("观看日期", selection: $watchedDate, displayedComponents: .date)
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .tint(CinemaTheme.amber)
                        .padding(12)
                        .cinemaCard()

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("评分")
                                .font(CinemaTheme.cardTitle(13.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            Text(String(format: "%.1f ★", rating))
                                .font(CinemaTheme.metadata(13))
                                .foregroundStyle(CinemaTheme.amberBright)
                        }
                        HStack(spacing: 12) {
                            ForEach(1...5, id: \.self) { star in
                                Button {
                                    rating = Double(star)
                                } label: {
                                    Image(systemName: rating >= Double(star) ? "star.fill" : "star")
                                        .font(.system(size: 24))
                                        .foregroundStyle(rating >= Double(star) ? CinemaTheme.amber : CinemaTheme.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(12)
                    .cinemaCard()

                    Toggle("重温 / 二刷", isOn: $rewatch)
                        .tint(CinemaTheme.amber)
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(12)
                        .cinemaCard()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("观影笔记")
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        TextEditor(text: $note)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 110)
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(8)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    }
                    .padding(12)
                    .cinemaCard()
                }
                .padding(16)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle(entry == nil ? "写观影笔记" : "编辑观影笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let df = DateFormatter()
                        df.dateFormat = "yyyy-MM-dd"
                        let req = DiarySaveRequest(
                            id: entry?.id,
                            videoID: entry?.videoID,
                            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            watchedDate: df.string(from: watchedDate),
                            rating: rating,
                            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
                            rewatch: rewatch,
                            revision: entry?.revision
                        )
                        onSave(req)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CinemaTheme.amber)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (entry == nil && fleet.mode == .merged && fleet.isMainMacUnavailable))
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
