import SwiftUI

enum DiscoverSubTab: String, CaseIterable, Identifiable {
    case charts = "年度榜单"
    case watchlist = "想看片单"
    case watched = "观影记录"
    case btSearch = "资源搜索"
    case downloads = "下载队列"

    var id: String { rawValue }
}

struct DiscoverDownloadsView: View {
    @Environment(AppState.self) private var appState

    @State private var activeTab: DiscoverSubTab = .charts

    // 1. Movie Charts (年度榜单)
    @State private var chartYear = Calendar.current.component(.year, from: Date())
    @State private var chartSort = "release"
    @State private var chartPage = 1
    @State private var showMarkedCharts = false
    @State private var chartData: MovieChartsResponse?
    @State private var isLoadingCharts = false

    // 2. Watchlist (想看片单 — 全 5 类：电影 / 剧集 / 动画 / 综艺 / AV)
    @State private var watchlist: [WatchlistItem] = []
    @State private var isLoadingWatchlist = false
    @State private var newWatchTitle = ""
    @State private var newWatchKind: WatchlistKindOption = .movie
    @State private var kindManuallyPicked = false
    @State private var watchFilterKind: String = "all"
    @State private var watchSearchText: String = ""

    // 3. Watched Movies (观影记录)
    @State private var watchedGroups: [WatchedMovieYearGroupItem] = []
    @State private var isLoadingWatched = false

    // 4. BT Search (Prowlarr)
    @State private var btStatus: BTStatusResponse?
    @State private var btQuery = ""
    @State private var btResults: [BTSearchResult] = []
    @State private var isSearchingBT = false
    @State private var btDetail: BTResourceDetail?
    @State private var isLoadingBTDetail = false

    // 5. Downloads Queue
    @State private var downloads: DownloadsResponse?
    @State private var isLoadingDownloads = false

    private let chartGridColumns = [GridItem(.adaptive(minimum: 380, maximum: 560), spacing: 16)]
    private let watchedPosterColumns = [GridItem(.adaptive(minimum: 136, maximum: 170), spacing: 16)]

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topSubTabBar
                Divider().overlay(CinemaTheme.hairline)

                switch activeTab {
                case .charts: chartsPane
                case .watchlist: watchlistPane
                case .watched: watchedPane
                case .btSearch: btSearchPane
                case .downloads: downloadsPane
                }
            }
        }
        .task {
            consumePendingBTSearch()
            await reloadActiveTab(openYearIfCharts: true)
        }
        .task(id: "\(activeTab.rawValue)_\(chartData?.cache.refreshing == true)_\((chartData?.backfill.pending ?? 0) > 0)") {
            guard activeTab == .charts else { return }
            let needsPoll = (chartData?.cache.refreshing == true) || ((chartData?.backfill.pending ?? 0) > 0)
            guard needsPoll else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, activeTab == .charts else { break }
                await loadCharts(openYear: false, silent: true)
            }
        }
        .onChange(of: activeTab) { _, newTab in
            Task { await reloadActiveTab(openYearIfCharts: newTab == .charts) }
        }
        .onChange(of: appState.pendingSearchQueryForBT) { _, query in
            if let query, !query.isEmpty {
                appState.pendingSearchQueryForBT = nil
                btQuery = query
                activeTab = .btSearch
                Task { await runBTSearch() }
            }
        }
        .sheet(isPresented: Binding(
            get: { btDetail != nil },
            set: { if !$0 { btDetail = nil } }
        )) {
            if let detail = btDetail {
                btDetailSheet(detail)
            }
        }
    }

    // MARK: - Unified Sub-Tab Bar + Contextual Controls

    private var topSubTabBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(DiscoverSubTab.allCases) { tab in
                    Button {
                        withAnimation(.snappy(duration: 0.18)) {
                            activeTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: activeTab == tab ? .semibold : .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6.5)
                            .cinemaPill(active: activeTab == tab)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 16)

            if activeTab == .charts {
                chartsToolbarControls
            } else if activeTab == .downloads {
                glassActionPill(icon: "arrow.clockwise", label: "刷新") {
                    Task { await loadDownloads() }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
    }

    // MARK: - 1. 年度榜单 (Movie Charts)

    private var chartsToolbarControls: some View {
        HStack(spacing: 10) {
            if let badge = chartSyncStatusText {
                HStack(spacing: 6) {
                    if chartData?.cache.refreshing == true || (chartData?.backfill.pending ?? 0) > 0 {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(badge)
                        .font(CinemaTheme.metadata(11.5))
                        .foregroundStyle(chartHasFailure ? CinemaTheme.crimson : CinemaTheme.inkMuted)
                        .lineLimit(1)
                }
            }

            // Year Menu Pill
            Menu {
                let years = availableYearsList
                ForEach(years, id: \.self) { y in
                    Button("\(String(y)) 年") {
                        chartYear = y
                        chartPage = 1
                        Task { await loadCharts(openYear: true, silent: false) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text("\(String(chartYear)) 年")
                        .font(CinemaTheme.metadata(12.5))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(CinemaTheme.inkPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Sort Pill Group
            HStack(spacing: 2) {
                sortSegmentPill(label: "按上映", value: "release")
                sortSegmentPill(label: "按评分", value: "rating")
            }
            .padding(2)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))

            // Show Marked Toggle Pill
            Button {
                showMarkedCharts.toggle()
                chartPage = 1
                Task { await loadCharts(openYear: false, silent: false) }
            } label: {
                Text("含已标")
                    .font(.system(size: 12, weight: showMarkedCharts ? .semibold : .medium))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .cinemaPill(active: showMarkedCharts)
            }
            .buttonStyle(.plain)

            // Refresh / Cancel
            if chartData?.cache.refreshing == true {
                glassActionPill(icon: "xmark", label: "停止") {
                    Task { await cancelChartRefresh() }
                }
            } else {
                glassActionPill(icon: "arrow.clockwise", label: "更新") {
                    Task { await triggerChartRefresh() }
                }
            }
        }
    }

    private func sortSegmentPill(label: String, value: String) -> some View {
        let active = chartSort == value
        return Button {
            guard chartSort != value else { return }
            chartSort = value
            chartPage = 1
            Task { await loadCharts(openYear: false, silent: false) }
        } label: {
            Text(label)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .background(active ? CinemaTheme.coral.opacity(0.15) : Color.clear)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var chartsPane: some View {
        Group {
            if isLoadingCharts && chartData == nil {
                Spacer()
                ProgressView()
                Spacer()
            } else if let data = chartData, !data.items.isEmpty {
                ScrollView {
                    VStack(spacing: 22) {
                        LazyVGrid(columns: chartGridColumns, spacing: 14) {
                            ForEach(Array(data.items.enumerated()), id: \.element.id) { index, item in
                                let rank = (data.page - 1) * data.pageSize + index + 1
                                chartMovieCard(item, rank: rank)
                            }
                        }

                        if data.totalPages > 1 {
                            HStack(spacing: 14) {
                                glassActionPill(icon: "chevron.left", label: "上一页", disabled: data.page <= 1) {
                                    chartPage = max(1, data.page - 1)
                                    Task { await loadCharts(openYear: false, silent: false) }
                                }
                                Text("\(data.page) / \(data.totalPages)")
                                    .font(CinemaTheme.metadata(12.5))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                glassActionPill(icon: "chevron.right", label: "下一页", disabled: data.page >= data.totalPages) {
                                    chartPage = min(data.totalPages, data.page + 1)
                                    Task { await loadCharts(openYear: false, silent: false) }
                                }
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                }
            } else {
                Spacer()
                CinemaEmptyState(
                    icon: "chart.bar.xaxis",
                    title: chartData?.cache.refreshing == true ? "正在同步 \(String(chartYear)) 年度榜单…" : "暂无榜单记录",
                    message: chartFailureMessage,
                    actionTitle: chartData?.cache.refreshing == true ? nil : "立即同步"
                ) {
                    Task { await triggerChartRefresh() }
                }
                Spacer()
            }
        }
    }

    private func chartMovieCard(_ item: MovieChartItem, rank: Int) -> some View {
        HStack(alignment: .top, spacing: 14) {
            // 2:3 Movie Poster
            ZStack(alignment: .topLeading) {
                if item.hasPoster {
                    RemoteAsyncImage(path: item.posterPath, contentMode: .fill) {
                        posterPlaceholder(title: item.title)
                    }
                } else {
                    posterPlaceholder(title: item.title)
                }

                Text("#\(rank)")
                    .font(CinemaTheme.metadata(10.5))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.72))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .padding(5)
            }
            .frame(width: 78, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(CinemaTheme.cardTitle(14.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)

                    if !item.originalTitle.isEmpty && item.originalTitle != item.title {
                        Text(item.originalTitle)
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 8) {
                    if item.rating > 0 {
                        CinemaRatingBadge(rating: item.rating)
                    }
                    if !item.releaseDate.isEmpty {
                        Text(item.releaseDate)
                            .font(CinemaTheme.metadata(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    } else if item.releaseScope.isEmpty {
                        Text("待定档")
                            .font(.system(size: 11))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                }

                if !item.cardSubtitle.isEmpty {
                    Text(item.cardSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    markTogglePill(label: "想看", active: item.mark == "want") {
                        Task { await markChart(item.doubanID, mark: item.mark == "want" ? "clear" : "want") }
                    }
                    markTogglePill(label: "已看", active: item.mark == "watched") {
                        Task { await markChart(item.doubanID, mark: item.mark == "watched" ? "clear" : "watched") }
                    }
                    markTogglePill(label: "略过", active: item.mark == "skip") {
                        Task { await markChart(item.doubanID, mark: item.mark == "skip" ? "clear" : "skip") }
                    }
                    Spacer()
                    glassActionPill(icon: "magnifyingglass", label: "找片") {
                        jumpToBTSearch(item.title)
                    }
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .leading)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - 2. 想看片单 (Watchlist — 全 5 类：电影 / 剧集 / 动画 / 综艺 / AV)

    private var filteredWatchlist: [WatchlistItem] {
        watchlist.filter { item in
            if watchFilterKind != "all" && item.kind != watchFilterKind {
                return false
            }
            let q = watchSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty {
                return item.title.lowercased().contains(q)
                    || item.originalTitle.lowercased().contains(q)
                    || item.genres.lowercased().contains(q)
            }
            return true
        }
    }

    private var watchlistPane: some View {
        VStack(spacing: 0) {
            // Sleek Dark-Glass Composer + All 5 Category Pills
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    // 5 Category Selector Pills (电影 / 剧集 / 动画 / 综艺 / AV)
                    HStack(spacing: 3) {
                        ForEach(WatchlistKindOption.allCases) { option in
                            let selected = newWatchKind == option
                            Button {
                                newWatchKind = option
                                kindManuallyPicked = true
                            } label: {
                                Text(option.label)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? Color.white : CinemaTheme.inkSecondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? CinemaTheme.coral : Color.clear)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))

                    // Custom Frameless Dark-Glass Input
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 14))
                            .foregroundStyle(CinemaTheme.inkMuted)
                        TextField("输入片名或番号，回车加入想看…", text: $newWatchTitle)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .onSubmit { Task { await addWatchlistItem() } }
                            .onChange(of: newWatchTitle) { _, val in
                                if val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    kindManuallyPicked = false
                                } else if !kindManuallyPicked && WatchlistKindOption.looksLikeAVCode(val) {
                                    newWatchKind = .av
                                }
                            }
                        if !newWatchTitle.isEmpty {
                            Button {
                                newWatchTitle = ""
                                kindManuallyPicked = false
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 36)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))

                    Button {
                        Task { await addWatchlistItem() }
                    } label: {
                        Text("加入想看")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .background(CinemaTheme.coral)
                            .clipShape(Capsule())
                            .opacity(newWatchTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(newWatchTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                // Filter Pills by Category + Instant Filter Search
                if !watchlist.isEmpty {
                    HStack(spacing: 8) {
                        categoryFilterPill(label: "全部", value: "all", count: watchlist.count)
                        ForEach(WatchlistKindOption.allCases) { opt in
                            let cnt = watchlist.filter { $0.kind == opt.rawValue }.count
                            categoryFilterPill(label: opt.label, value: opt.rawValue, count: cnt)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundStyle(CinemaTheme.inkMuted)
                            TextField("筛选片单…", text: $watchSearchText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .frame(width: 140)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)

            Divider().overlay(CinemaTheme.hairline)

            if isLoadingWatchlist && watchlist.isEmpty {
                Spacer()
                ProgressView()
                Spacer()
            } else if filteredWatchlist.isEmpty {
                Spacer()
                CinemaEmptyState(icon: "bookmark", title: watchlist.isEmpty ? "想看片单为空" : "暂无匹配条目")
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: chartGridColumns, spacing: 14) {
                        ForEach(filteredWatchlist) { item in
                            watchlistCard(item)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                }
            }
        }
    }

    private func categoryFilterPill(label: String, value: String, count: Int) -> some View {
        let active = watchFilterKind == value
        return Button {
            watchFilterKind = value
        } label: {
            HStack(spacing: 4) {
                Text(label)
                if count > 0 {
                    Text("\(count)")
                        .font(CinemaTheme.metadata(11))
                        .opacity(0.75)
                }
            }
            .font(.system(size: 12, weight: active ? .semibold : .medium))
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .cinemaPill(active: active)
        }
        .buttonStyle(.plain)
    }

    private func watchlistCard(_ item: WatchlistItem) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if item.hasPoster {
                    RemoteAsyncImage(path: item.posterPath, contentMode: .fill) {
                        posterPlaceholder(title: item.title)
                    }
                } else {
                    posterPlaceholder(title: item.title)
                }
            }
            .frame(width: 76, height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(CinemaTheme.cardTitle(14.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)

                    if !item.originalTitle.isEmpty && item.originalTitle != item.title {
                        Text(item.originalTitle)
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 7) {
                    Text(item.kindLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CinemaTheme.coralBright)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(CinemaTheme.coral.opacity(0.15))
                        .clipShape(Capsule())

                    if item.year > 0 {
                        Text(String(item.year))
                            .font(CinemaTheme.metadata(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    if item.rating > 0 {
                        CinemaRatingBadge(rating: item.rating)
                    }
                    if item.inLibrary {
                        Text("已在库")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(CinemaTheme.emerald)
                            .clipShape(Capsule())
                    }
                }

                let metaLine = [item.genres, item.credits].filter { !$0.isEmpty }.joined(separator: " · ")
                if !metaLine.isEmpty {
                    Text(metaLine)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                } else if !item.overview.isEmpty {
                    Text(item.overview)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    if let vid = item.linkedVideoID, vid > 0 {
                        Button {
                            appState.openVideoDetail(videoID: vid)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10))
                                Text("播放")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(CinemaTheme.coral)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    glassActionPill(icon: "magnifyingglass", label: "找片") {
                        jumpToBTSearch(item.title)
                    }

                    if item.enrichmentStatus == "failed" {
                        glassActionPill(icon: "arrow.clockwise", label: "重试补全") {
                            Task {
                                try? await appState.api.retryWatchlistEnrichment(id: item.id)
                                await loadWatchlist()
                            }
                        }
                    }

                    Spacer()

                    Button {
                        Task { await deleteWatchlistItem(item.id) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkMuted)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 134, alignment: .leading)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - 3. 观影记录 (Watched Movies by Year)

    private var watchedPane: some View {
        Group {
            if isLoadingWatched && watchedGroups.isEmpty {
                Spacer()
                ProgressView()
                Spacer()
            } else if watchedGroups.isEmpty {
                Spacer()
                CinemaEmptyState(icon: "checkmark.seal", title: "暂无观影记录")
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        ForEach(watchedGroups) { group in
                            VStack(alignment: .leading, spacing: 14) {
                                CinemaSectionHeader(
                                    title: group.year > 0 ? "\(String(group.year)) 年" : "年份待定",
                                    subtitle: "\(group.items.count) 部"
                                )
                                LazyVGrid(columns: watchedPosterColumns, spacing: 16) {
                                    ForEach(group.items) { movie in
                                        VStack(alignment: .leading, spacing: 7) {
                                            Color.clear
                                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                                .overlay {
                                                    if movie.hasPoster {
                                                        RemoteAsyncImage(path: movie.posterPath, contentMode: .fill) {
                                                            posterPlaceholder(title: movie.title)
                                                        }
                                                    } else {
                                                        posterPlaceholder(title: movie.title)
                                                    }
                                                }
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                            Text(movie.title)
                                                .font(CinemaTheme.cardTitle(13))
                                                .foregroundStyle(CinemaTheme.inkPrimary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                }
            }
        }
    }

    // MARK: - 4. Prowlarr BT Search

    private var btSearchPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14))
                        .foregroundStyle(CinemaTheme.inkMuted)
                    TextField("搜索资源关键词或片名…", text: $btQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .onSubmit { Task { await runBTSearch() } }
                    if !btQuery.isEmpty {
                        Button {
                            btQuery = ""
                            btResults = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(CinemaTheme.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))

                Button {
                    Task { await runBTSearch() }
                } label: {
                    Text(isSearchingBT ? "搜索中…" : "搜索")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 20)
                        .frame(height: 36)
                        .background(CinemaTheme.coral)
                        .clipShape(Capsule())
                        .opacity((btQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearchingBT) ? 0.45 : 1)
                }
                .buttonStyle(.plain)
                .disabled(btQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearchingBT)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)

            Divider().overlay(CinemaTheme.hairline)

            if let btStatus, !btStatus.enabled {
                Spacer()
                CinemaEmptyState(
                    icon: "magnifyingglass.circle",
                    title: "尚未配置 BT 搜索",
                    message: btStatus.error
                )
                Spacer()
            } else if isSearchingBT {
                Spacer()
                ProgressView()
                Spacer()
            } else if btResults.isEmpty {
                Spacer()
                CinemaEmptyState(icon: "sparkle.magnifyingglass", title: "输入片名搜索资源")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(btResults) { res in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(res.title)
                                        .font(CinemaTheme.cardTitle(13.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(2)
                                    HStack(spacing: 10) {
                                        Text(res.indexerName)
                                            .foregroundStyle(CinemaTheme.coralBright)
                                        Text(res.formattedSize)
                                        Text("做种 \(res.seeders)")
                                            .foregroundStyle(CinemaTheme.emerald)
                                        if !res.publishDate.isEmpty {
                                            Text(MediaFormatting.shortDate(res.publishDate))
                                        }
                                    }
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                Spacer()

                                glassActionPill(icon: "doc.text", label: "详情", disabled: isLoadingBTDetail) {
                                    Task { await openBTDetail(token: res.token) }
                                }

                                Button {
                                    Task { await submitBTQuick(token: res.token) }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 11.5))
                                        Text("下载")
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 6)
                                    .background(CinemaTheme.coral)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(14)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                }
            }
        }
    }

    private func btDetailSheet(_ detail: BTResourceDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(detail.title)
                .font(CinemaTheme.sectionTitle(17))
                .foregroundStyle(CinemaTheme.inkPrimary)

            HStack(spacing: 12) {
                Text(detail.indexerName).foregroundStyle(CinemaTheme.coralBright)
                Text(detail.formattedSize)
                Text("做种 \(detail.seeders) · 下载 \(detail.leechers)")
            }
            .font(CinemaTheme.caption(12))
            .foregroundStyle(CinemaTheme.inkSecondary)

            if !detail.overview.isEmpty {
                ScrollView {
                    Text(detail.overview)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(10)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if !detail.files.isEmpty {
                Text("包含文件（\(detail.files.count)）")
                    .font(CinemaTheme.cardTitle(13))
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(detail.files) { file in
                            HStack {
                                Text(file.name)
                                    .font(CinemaTheme.caption(12))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(file.formattedSize)
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
            }

            HStack {
                Spacer()
                Button("关闭") { btDetail = nil }
                Button("提交下载") {
                    let token = detail.token
                    btDetail = nil
                    Task { await submitBTQuick(token: token) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CinemaTheme.coral)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(CinemaTheme.surface)
    }

    // MARK: - 5. Downloads Queue

    private var downloadsPane: some View {
        Group {
            if isLoadingDownloads && downloads == nil {
                Spacer()
                ProgressView()
                Spacer()
            } else {
                let btList = downloads?.btTasks ?? []
                let browserList = downloads?.browserTasks ?? []
                if btList.isEmpty && browserList.isEmpty {
                    Spacer()
                    CinemaEmptyState(icon: "arrow.down.circle", title: "下载队列为空")
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if !btList.isEmpty {
                                CinemaSectionHeader(title: "BT 下载", subtitle: "\(btList.count)")
                                ForEach(btList) { task in
                                    btTaskRow(task)
                                }
                            }
                            if !browserList.isEmpty {
                                CinemaSectionHeader(title: "浏览器下载", subtitle: "\(browserList.count)")
                                ForEach(browserList) { item in
                                    browserDownloadRow(item)
                                }
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 20)
                    }
                }
            }
        }
    }

    private func btTaskRow(_ task: BTTaskItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(task.title)
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Spacer()
                Text(task.status)
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.coralBright)
            }
            CinemaProgressBar(progress: task.progress > 1 ? task.progress / 100.0 : task.progress, height: 4)
            HStack {
                Text("\(task.formattedSize) · \(task.formattedSpeed)")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Spacer()
                HStack(spacing: 6) {
                    glassActionPill(icon: "pause.fill", label: "暂停") { Task { await controlBTTask(task, action: "pause") } }
                    glassActionPill(icon: "play.fill", label: "继续") { Task { await controlBTTask(task, action: "resume") } }
                    glassActionPill(icon: "trash", label: "移除") { Task { await controlBTTask(task, action: "delete") } }
                }
            }
        }
        .padding(14)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private func browserDownloadRow(_ item: BrowserDownloadItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.title)
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Spacer()
                Text(item.status)
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            CinemaProgressBar(progress: item.progress > 1 ? item.progress / 100.0 : item.progress, height: 4)
            HStack {
                if !item.error.isEmpty {
                    Text(item.error).font(CinemaTheme.caption(11)).foregroundStyle(CinemaTheme.crimson)
                }
                Spacer()
                HStack(spacing: 6) {
                    glassActionPill(icon: "arrow.clockwise", label: "重试") {
                        Task {
                            try? await appState.api.browserDownloadAction(id: item.id, action: "retry")
                            await loadDownloads()
                        }
                    }
                    glassActionPill(icon: "xmark", label: "取消") {
                        Task {
                            try? await appState.api.browserDownloadAction(id: item.id, action: "cancel")
                            await loadDownloads()
                        }
                    }
                }
            }
        }
        .padding(14)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - Reusable Cinema Sub-Components

    private func posterPlaceholder(title: String) -> some View {
        ZStack {
            LinearGradient(
                colors: [CinemaTheme.surfaceElevated, CinemaTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 4) {
                Image(systemName: "film")
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(CinemaTheme.inkMuted)
                Text(String(title.prefix(2)))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkMuted)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(CinemaTheme.hairline, lineWidth: 1)
        )
    }

    private func markTogglePill(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : CinemaTheme.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(active ? CinemaTheme.coral : CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(active ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func glassActionPill(icon: String, label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(CinemaTheme.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
            .opacity(disabled ? 0.42 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - Helpers & API Calls

    private var availableYearsList: [Int] {
        if let yrs = chartData?.availableYears, !yrs.isEmpty {
            return yrs
        }
        let cur = Calendar.current.component(.year, from: Date())
        return Array(((cur - 5)...(cur + 1)).reversed())
    }

    private var chartHasFailure: Bool {
        guard let cache = chartData?.cache else { return false }
        return !cache.lastFailure.isEmpty && !cache.refreshing
    }

    private var chartFailureMessage: String {
        guard let code = chartData?.cache.lastFailure, !code.isEmpty else { return "" }
        switch code {
        case "proxy_unreachable": return "出网代理不可用"
        case "network_unreachable": return "无法连接豆瓣"
        case "source_error": return "豆瓣响应受限，请稍后重试"
        default: return code
        }
    }

    private var chartSyncStatusText: String? {
        guard let data = chartData else { return nil }
        if data.cache.refreshing {
            return "同步中…"
        }
        if data.backfill.pending > 0 && data.backfill.total > 0 {
            return "补全 \(data.backfill.total - data.backfill.pending)/\(data.backfill.total)"
        }
        if !data.cache.lastFailure.isEmpty {
            return chartFailureMessage
        }
        if data.total > 0 {
            return "\(data.total) 部"
        }
        return nil
    }

    private func jumpToBTSearch(_ title: String) {
        btQuery = title
        activeTab = .btSearch
        Task { await runBTSearch() }
    }

    private func consumePendingBTSearch() {
        if let q = appState.pendingSearchQueryForBT, !q.isEmpty {
            appState.pendingSearchQueryForBT = nil
            btQuery = q
            activeTab = .btSearch
        }
    }

    private func reloadActiveTab(openYearIfCharts: Bool) async {
        switch activeTab {
        case .charts:
            await loadCharts(openYear: openYearIfCharts, silent: false)
        case .watchlist:
            await loadWatchlist()
        case .watched:
            await loadWatched()
        case .btSearch:
            btStatus = try? await appState.api.fetchBTStatus()
            if !btQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && btResults.isEmpty {
                await runBTSearch()
            }
        case .downloads:
            await loadDownloads()
        }
    }

    private func loadWatchlist() async {
        isLoadingWatchlist = true
        defer { isLoadingWatchlist = false }
        watchlist = (try? await appState.api.fetchWatchlist().items) ?? []
    }

    private func addWatchlistItem() async {
        let title = newWatchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            try await appState.api.createWatchlist(title: title, kind: newWatchKind.rawValue)
            newWatchTitle = ""
            kindManuallyPicked = false
            await loadWatchlist()
            appState.showToast("已加入想看片单")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteWatchlistItem(_ id: Int) async {
        do {
            try await appState.api.deleteWatchlist(id: id)
            watchlist.removeAll { $0.id == id }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadCharts(openYear: Bool, silent: Bool) async {
        if !silent { isLoadingCharts = true }
        defer { if !silent { isLoadingCharts = false } }
        if let res = try? await appState.api.fetchCharts(
            year: chartYear,
            sort: chartSort,
            page: chartPage,
            showMarked: showMarkedCharts,
            openYear: openYear
        ) {
            chartData = res
        }
    }

    private func triggerChartRefresh() async {
        do {
            try await appState.api.refreshCharts(year: chartYear)
            appState.showToast("已开始同步 \(String(chartYear)) 年度榜单")
            await loadCharts(openYear: false, silent: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func cancelChartRefresh() async {
        do {
            try await appState.api.cancelChartsRefresh()
            await loadCharts(openYear: false, silent: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func markChart(_ doubanID: String, mark: String) async {
        do {
            try await appState.api.markChart(doubanID: doubanID, mark: mark)
            await loadCharts(openYear: false, silent: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadWatched() async {
        isLoadingWatched = true
        defer { isLoadingWatched = false }
        watchedGroups = (try? await appState.api.fetchWatchedMovies()) ?? []
    }

    private func runBTSearch() async {
        let q = btQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingBT = true
        defer { isSearchingBT = false }
        do {
            let res = try await appState.api.searchBT(query: q)
            btResults = res.items
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func openBTDetail(token: String) async {
        isLoadingBTDetail = true
        defer { isLoadingBTDetail = false }
        do {
            btDetail = try await appState.api.fetchBTDetail(token: token)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func submitBTQuick(token: String) async {
        do {
            try await appState.api.submitBT(token: token)
            appState.showToast("已提交至下载队列")
            activeTab = .downloads
            await loadDownloads()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadDownloads() async {
        isLoadingDownloads = true
        defer { isLoadingDownloads = false }
        downloads = try? await appState.api.fetchDownloads()
    }

    private func controlBTTask(_ task: BTTaskItem, action: String) async {
        do {
            try await appState.api.controlBT(taskID: task.id, action: action, deleteFiles: false, revision: task.revision)
            await loadDownloads()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
