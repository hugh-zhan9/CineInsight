import SwiftUI

enum DiscoverSubTab: String, CaseIterable, Identifiable {
    case watchlist = "想看片单"
    case charts = "热门榜单"
    case btSearch = "资源搜索"
    case downloads = "下载队列"
    var id: String { rawValue }
}

struct DiscoverDownloadsView: View {
    @Environment(AppState.self) private var appState

    @State private var activeTab: DiscoverSubTab = .watchlist

    // Watchlist
    @State private var watchlist: [WatchlistItem] = []
    @State private var newWatchTitle = ""
    @State private var newWatchKind = "movie"

    // Charts
    @State private var chartYear = Calendar.current.component(.year, from: Date())
    @State private var chartSort = "release"
    @State private var chartData: MovieChartsResponse?
    @State private var isLoadingCharts = false

    // BT Search (Prowlarr)
    @State private var btStatus: BTStatusResponse?
    @State private var btQuery = ""
    @State private var btResults: [BTSearchResult] = []
    @State private var isSearchingBT = false
    @State private var btDetail: BTResourceDetail?
    @State private var isLoadingBTDetail = false

    // Downloads
    @State private var downloads: DownloadsResponse?
    @State private var isLoadingDownloads = false

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                headerTabBar
                Divider().overlay(CinemaTheme.hairline)

                switch activeTab {
                case .watchlist: watchlistPane
                case .charts: chartsPane
                case .btSearch: btSearchPane
                case .downloads: downloadsPane
                }
            }
        }
        .navigationTitle("找片与下载")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    Task { await reloadActiveTab() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
        }
        .task {
            consumePendingBTSearch()
            await reloadActiveTab()
        }
        .onChange(of: activeTab) { _, _ in
            Task { await reloadActiveTab() }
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

    private var headerTabBar: some View {
        HStack(spacing: 10) {
            ForEach(DiscoverSubTab.allCases) { tab in
                Button {
                    activeTab = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: activeTab == tab ? .bold : .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .cinemaPill(active: activeTab == tab)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    // MARK: - 1. Watchlist

    private var watchlistPane: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                TextField("添加想看的电影或剧集…", text: $newWatchTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await addWatchlistItem() } }

                Picker("", selection: $newWatchKind) {
                    Text("电影").tag("movie")
                    Text("剧集").tag("series")
                }
                .frame(width: 86)

                Button("加入想看") { Task { await addWatchlistItem() } }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(newWatchTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            if watchlist.isEmpty {
                CinemaEmptyState(icon: "bookmark", title: "想看片单为空", message: "在上方输入片名，或从「热门榜单」一键标记想看。")
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(watchlist) { item in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(item.title)
                                            .font(CinemaTheme.cardTitle(14))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                        if item.year > 0 {
                                            Text(String(item.year))
                                                .font(CinemaTheme.caption(11.5))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                        }
                                        if item.rating > 0 {
                                            CinemaRatingBadge(rating: item.rating)
                                        }
                                        if item.inLibrary {
                                            Text("已在片库")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(CinemaTheme.canvas)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(CinemaTheme.emerald)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    if !item.genres.isEmpty || !item.originalTitle.isEmpty {
                                        Text([item.originalTitle, item.genres].filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(CinemaTheme.caption(11.5))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()

                                if let vid = item.linkedVideoID, vid > 0 {
                                    Button("查看影片") { appState.openVideoDetail(videoID: vid) }
                                        .buttonStyle(.bordered)
                                }

                                Button("搜资源") {
                                    btQuery = item.title
                                    activeTab = .btSearch
                                    Task { await runBTSearch() }
                                }
                                .buttonStyle(.bordered)

                                Button(role: .destructive) {
                                    Task { await deleteWatchlistItem(item.id) }
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(14)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    // MARK: - 2. Charts

    private var chartsPane: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Picker("年份", selection: $chartYear) {
                    let years = chartData?.availableYears.isEmpty == false
                        ? chartData!.availableYears
                        : Array((2020...Calendar.current.component(.year, from: Date())).reversed())
                    ForEach(years, id: \.self) { y in
                        Text("\(y) 年").tag(y)
                    }
                }
                .frame(width: 120)
                .onChange(of: chartYear) { _, _ in Task { await loadCharts() } }

                Picker("排序", selection: $chartSort) {
                    Text("按上映").tag("release")
                    Text("按评分").tag("rating")
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
                .onChange(of: chartSort) { _, _ in Task { await loadCharts() } }

                Spacer()
                if let total = chartData?.total {
                    Text("共 \(total) 部")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)

            if isLoadingCharts && chartData == nil {
                Spacer()
                ProgressView("正在加载榜单…").tint(CinemaTheme.amber)
                Spacer()
            } else if let items = chartData?.items, !items.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(items) { item in
                            HStack(spacing: 14) {
                                Text(item.rank > 0 ? "#\(item.rank)" : "·")
                                    .font(CinemaTheme.metadata(14))
                                    .fontWeight(.bold)
                                    .foregroundStyle(CinemaTheme.amberBright)
                                    .frame(width: 36, alignment: .leading)

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(item.title)
                                            .font(CinemaTheme.cardTitle(14))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                        if item.rating > 0 {
                                            CinemaRatingBadge(rating: item.rating)
                                        }
                                        if item.inLibrary {
                                            Text("已在库")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(CinemaTheme.canvas)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(CinemaTheme.emerald)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text([item.directors, item.countries, item.genres].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                HStack(spacing: 8) {
                                    Button(item.mark == "want" ? "已想看" : "想看") {
                                        Task { await markChart(item.doubanID, mark: item.mark == "want" ? "clear" : "want") }
                                    }
                                    .buttonStyle(.bordered)

                                    Button("搜资源") {
                                        btQuery = item.title
                                        activeTab = .btSearch
                                        Task { await runBTSearch() }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CinemaTheme.amber)
                                }
                            }
                            .padding(14)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
            } else {
                CinemaEmptyState(icon: "chart.bar", title: "暂无榜单数据", message: "当前年份暂无电影榜单记录。")
                Spacer()
            }
        }
    }

    // MARK: - 3. Prowlarr BT Search

    private var btSearchPane: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                TextField("通过 Prowlarr 搜索片源关键词…", text: $btQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await runBTSearch() } }

                Button(isSearchingBT ? "搜索中…" : "搜索") {
                    Task { await runBTSearch() }
                }
                .buttonStyle(.borderedProminent)
                .tint(CinemaTheme.amber)
                .disabled(btQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearchingBT)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)

            if let btStatus, !btStatus.enabled {
                CinemaEmptyState(
                    icon: "magnifyingglass.circle",
                    title: "Prowlarr / qBittorrent 尚未配置",
                    message: btStatus.error.isEmpty ? "配置 BT 连接后即可直接搜索资源并推送下载。" : btStatus.error
                )
                Spacer()
            } else if isSearchingBT {
                Spacer()
                ProgressView("正在查询索引器…").tint(CinemaTheme.amber)
                Spacer()
            } else if btResults.isEmpty {
                CinemaEmptyState(
                    icon: "sparkle.magnifyingglass",
                    title: "输入片名开始找片",
                    message: "支持从想看片单或榜单直接跳转搜索，点击条目可查看文件清单并提交下载。"
                )
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(btResults) { res in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(res.title)
                                        .font(CinemaTheme.cardTitle(13.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(2)
                                    HStack(spacing: 10) {
                                        Text(res.indexerName)
                                            .foregroundStyle(CinemaTheme.amberBright)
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

                                Button("详情") {
                                    Task { await openBTDetail(token: res.token) }
                                }
                                .buttonStyle(.bordered)
                                .disabled(isLoadingBTDetail)

                                Button("下载") {
                                    Task { await submitBTQuick(token: res.token) }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(CinemaTheme.amber)
                            }
                            .padding(14)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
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
                Text(detail.indexerName).foregroundStyle(CinemaTheme.amberBright)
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
                .tint(CinemaTheme.amber)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(CinemaTheme.surface)
    }

    // MARK: - 4. Downloads Queue

    private var downloadsPane: some View {
        Group {
            if isLoadingDownloads && downloads == nil {
                Spacer()
                ProgressView("正在加载下载队列…").tint(CinemaTheme.amber)
                Spacer()
            } else {
                let btList = downloads?.btTasks ?? []
                let browserList = downloads?.browserTasks ?? []
                if btList.isEmpty && browserList.isEmpty {
                    CinemaEmptyState(icon: "arrow.down.circle", title: "下载队列为空", message: "当前没有进行中或近期下载任务。")
                    Spacer()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if !btList.isEmpty {
                                CinemaSectionHeader(title: "BT 下载", subtitle: "\(btList.count) 项")
                                ForEach(btList) { task in
                                    btTaskRow(task)
                                }
                            }
                            if !browserList.isEmpty {
                                CinemaSectionHeader(title: "浏览器下载", subtitle: "\(browserList.count) 项")
                                ForEach(browserList) { item in
                                    browserDownloadRow(item)
                                }
                            }
                        }
                        .padding(24)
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
                    .foregroundStyle(CinemaTheme.amberBright)
            }
            CinemaProgressBar(progress: task.progress > 1 ? task.progress / 100.0 : task.progress, height: 4)
            HStack {
                Text("\(task.formattedSize) · \(task.formattedSpeed)")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Spacer()
                HStack(spacing: 8) {
                    Button("暂停") { Task { await controlBTTask(task, action: "pause") } }
                    Button("继续") { Task { await controlBTTask(task, action: "resume") } }
                    Button("删除", role: .destructive) { Task { await controlBTTask(task, action: "delete") } }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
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
                Button("重试") {
                    Task {
                        try? await appState.api.browserDownloadAction(id: item.id, action: "retry")
                        await loadDownloads()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("取消") {
                    Task {
                        try? await appState.api.browserDownloadAction(id: item.id, action: "cancel")
                        await loadDownloads()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - API Calls

    private func consumePendingBTSearch() {
        if let q = appState.pendingSearchQueryForBT, !q.isEmpty {
            appState.pendingSearchQueryForBT = nil
            btQuery = q
            activeTab = .btSearch
        }
    }

    private func reloadActiveTab() async {
        switch activeTab {
        case .watchlist:
            watchlist = (try? await appState.api.fetchWatchlist().items) ?? []
        case .charts:
            await loadCharts()
        case .btSearch:
            btStatus = try? await appState.api.fetchBTStatus()
            if !btQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && btResults.isEmpty {
                await runBTSearch()
            }
        case .downloads:
            await loadDownloads()
        }
    }

    private func addWatchlistItem() async {
        let title = newWatchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            try await appState.api.createWatchlist(title: title, kind: newWatchKind)
            newWatchTitle = ""
            watchlist = (try? await appState.api.fetchWatchlist().items) ?? []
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

    private func loadCharts() async {
        isLoadingCharts = true
        defer { isLoadingCharts = false }
        chartData = try? await appState.api.fetchCharts(year: chartYear, sort: chartSort)
    }

    private func markChart(_ doubanID: String, mark: String) async {
        do {
            try await appState.api.markChart(doubanID: doubanID, mark: mark)
            await loadCharts()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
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
