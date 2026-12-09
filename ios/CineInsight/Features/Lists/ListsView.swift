import SwiftUI

/// Obsidian Dark Cinema Lists Hub: Watchlist, Movie Charts, Watched & Diary, Playback Queue, Insights & Recap.
struct ListsView: View {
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

    // MARK: - Watchlist
    @State private var watchlistQuery: String = ""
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
        VStack(spacing: 0) {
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
            await loadActiveTab()
        }
        .onChange(of: tab) { _, _ in
            Task { await loadActiveTab() }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            Task { await loadActiveTab() }
        }
        .sheet(isPresented: $showAddWatchlistSheet) {
            AddWatchlistSheet { title, kind in
                Task { await createWatchlist(title: title, kind: kind) }
            }
            .presentationDetents([.height(280)])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showDiaryEditor) {
            DiaryEditorSheet(entry: editingDiary) { req in
                Task { await saveDiary(req) }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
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
            .padding(.vertical, 10)

            List {
                if isLoadingWatchlist && watchlistItems.isEmpty {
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
                        message: "点击右上角「添加想看」记录想看的电影或剧集。",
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
                await loadWatchlist()
            }
        }
        .onChange(of: watchlistQuery) { _, newValue in
            Task {
                try? await Task.sleep(for: .milliseconds(280))
                if !Task.isCancelled && newValue == watchlistQuery {
                    await loadWatchlist()
                }
            }
        }
    }

    private func watchlistRow(_ item: WatchlistItem) -> some View {
        Button {
            if let vid = item.linkedVideoID {
                router.openVideo(vid)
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
                        Text(item.kind == "tv" ? "剧集" : "电影")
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
                        if !item.status.isEmpty {
                            Text(item.status)
                                .font(CinemaTheme.caption(10.5))
                                .foregroundStyle(CinemaTheme.inkMuted)
                        }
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

    private var chartsView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Menu {
                    let years = chartAvailableYears.isEmpty
                        ? Array((2015...Calendar.current.component(.year, from: Date())).reversed())
                        : chartAvailableYears
                    ForEach(years, id: \.self) { yr in
                        Button {
                            chartYear = yr
                            chartPage = 1
                            Task { await loadCharts(reset: true) }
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
                    ForEach([("rating", "按评分"), ("release", "按上映日期"), ("rank", "按排名")], id: \.0) { pair in
                        Button {
                            chartSort = pair.0
                            chartPage = 1
                            Task { await loadCharts(reset: true) }
                        } label: {
                            HStack {
                                Text(pair.1)
                                if chartSort == pair.0 { Image(systemName: "checkmark") }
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
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                if isLoadingCharts && chartItems.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if chartItems.isEmpty {
                    CinemaEmptyState(
                        icon: "trophy",
                        title: "暂无榜单数据",
                        message: "该年份暂无电影榜单记录，可在 Mac 端刷新豆瓣榜单。"
                    )
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(chartItems) { item in
                            chartRow(item)
                                .onAppear {
                                    if item.id == chartItems.last?.id && chartHasMore && !isLoadingCharts {
                                        chartPage += 1
                                        Task { await loadCharts(reset: false) }
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 104)
                }
            }
            .refreshable {
                chartPage = 1
                await loadCharts(reset: true)
            }
        }
    }

    private func chartRow(_ item: MovieChartItem) -> some View {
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
                        router.openVideo(vid)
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

                Spacer()

                chartMarkButton(item: item, markValue: "watched", title: "已看", icon: "checkmark.circle")
                chartMarkButton(item: item, markValue: "want", title: "想看", icon: "bookmark")
                if !item.mark.isEmpty {
                    Button {
                        Task { await markChartItem(item, mark: "clear") }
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

    private func chartMarkButton(item: MovieChartItem, markValue: String, title: String, icon: String) -> some View {
        let active = item.mark == markValue
        return Button {
            Task { await markChartItem(item, mark: markValue) }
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

    private var watchedDiaryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    if let data = watchedData {
                        kpiTile(title: "累计已看", value: "\(data.totalWatched)")
                        kpiTile(title: "今年已看", value: "\(data.thisYearCount)")
                        kpiTile(title: "本月已看", value: "\(data.thisMonthCount)")
                    }
                }

                CinemaSectionHeader(
                    title: "观影笔记",
                    subtitle: "按年份记录观影心情与短评",
                    actionTitle: "写观影笔记",
                    actionIcon: "square.and.pencil"
                ) {
                    editingDiary = nil
                    showDiaryEditor = true
                }

                if isLoadingWatched && watchedData == nil {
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
                    CinemaEmptyState(
                        icon: "book.closed",
                        title: "暂无观影笔记",
                        message: "点击「写观影笔记」记录你刚刚看完的影片。",
                        actionTitle: "写观影笔记"
                    ) {
                        editingDiary = nil
                        showDiaryEditor = true
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await loadWatched()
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

    private func diaryCard(_ entry: DiaryEntry) -> some View {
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
                        router.openVideo(vid)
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
                    showDiaryEditor = true
                } label: {
                    Text("编辑")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .buttonStyle(.plain)

                Button {
                    Task { await deleteDiary(entry) }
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
                if let queue {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(queue.status == "playing" ? CinemaTheme.emerald : CinemaTheme.amber)
                                    .frame(width: 7, height: 7)
                                Text("Mac 队列状态：\(queue.status.isEmpty ? "空闲" : queue.status)")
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
                                Task { await clearQueue(revision: queue.revision) }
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

                if isLoadingQueue && queue == nil {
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
                            queueEntryRow(entry, allVideoIDs: allVideoIDs, revision: queue?.revision ?? 0)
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
            .padding(16)
        }
        .refreshable {
            await loadQueue()
        }
    }

    private func queueEntryRow(_ entry: QueueEntry, allVideoIDs: [Int], revision: UInt64) -> some View {
        HStack(spacing: 12) {
            Button {
                router.playVideo(
                    id: entry.videoID,
                    title: entry.title,
                    startPosition: Double(entry.position),
                    duration: entry.duration,
                    queueVideoIDs: allVideoIDs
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
                        queueVideoIDs: allVideoIDs
                    )
                } label: {
                    Label("在 iPhone 播放", systemImage: "iphone")
                }

                Button {
                    Task { await pushEntryToMac(entry, revision: revision) }
                } label: {
                    Label("推送到 Mac 播放", systemImage: "desktopcomputer")
                }

                Button {
                    router.openVideo(entry.videoID)
                } label: {
                    Label("查看影片详情", systemImage: "info.circle")
                }

                Divider()

                Button(role: .destructive) {
                    Task { await removeQueueEntry(entry.id, revision: revision) }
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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Recap Card
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        CinemaSectionHeader(
                            title: "观影回顾",
                            subtitle: recap?.label.isEmpty == false ? recap?.label : nil
                        )
                    }

                    HStack(spacing: 8) {
                        ForEach([("month", "本月"), ("year", "今年"), ("live", "累计")], id: \.0) { pair in
                            Button {
                                recapPeriod = pair.0
                                Task { await loadRecap() }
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

                    if let recap {
                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: 10
                        ) {
                            recapStatBox(title: "观影时长", value: recap.overview.formattedDuration)
                            recapStatBox(title: "播放次数", value: "\(recap.overview.plays) 次")
                            recapStatBox(title: "活跃天数", value: "\(recap.overview.activeDays) 天")
                            recapStatBox(
                                title: "平均评分",
                                value: recap.overview.averageRating > 0 ? String(format: "%.1f ★", recap.overview.averageRating) : "-"
                            )
                        }

                        if !recap.highlights.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(recap.highlights, id: \.self) { line in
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

                        if !recap.topPeople.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("高频人物")
                                    .font(CinemaTheme.cardTitle(13))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(recap.topPeople.prefix(10)) { item in
                                            Button {
                                                router.openPerson(item.id)
                                            } label: {
                                                VStack(spacing: 4) {
                                                    let avatar = item.avatarPath.isEmpty
                                                        ? "/api/ios/v1/thumb/person/\(item.id)"
                                                        : item.avatarPath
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
                                                }
                                                .frame(width: 64)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    } else if isLoadingInsights {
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
                if let insights {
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
            await loadInsightsAndRecap()
        }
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

    private func loadWatchlist() async {
        isLoadingWatchlist = true
        defer { isLoadingWatchlist = false }
        do {
            let res = try await api.fetchWatchlist(query: watchlistQuery, cursor: 0, limit: 80)
            watchlistItems = res.items
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func createWatchlist(title: String, kind: String) async {
        do {
            try await api.createWatchlist(title: title, kind: kind)
            router.showToast("已加入想看片单")
            await loadWatchlist()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteWatchlistItem(_ id: Int) async {
        do {
            try await api.deleteWatchlist(id: id)
            watchlistItems.removeAll { $0.id == id }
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

    private func markChartItem(_ item: MovieChartItem, mark: String) async {
        do {
            try await api.markChart(doubanID: item.doubanID, mark: mark)
            if let idx = chartItems.firstIndex(where: { $0.id == item.id }) {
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
        case "rank": return "按排名"
        default: return sort
        }
    }

    private func loadWatched() async {
        isLoadingWatched = true
        defer { isLoadingWatched = false }
        do {
            watchedData = try await api.fetchWatched()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveDiary(_ req: DiarySaveRequest) async {
        do {
            try await api.saveDiary(req)
            router.showToast("已保存观影笔记")
            await loadWatched()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteDiary(_ entry: DiaryEntry) async {
        do {
            try await api.deleteDiary(id: entry.id, revision: entry.revision)
            await loadWatched()
            router.showToast("已删除笔记")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadQueue() async {
        isLoadingQueue = true
        defer { isLoadingQueue = false }
        do {
            queue = try await api.fetchQueue()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func pushEntryToMac(_ entry: QueueEntry, revision: UInt64) async {
        do {
            try await api.remotePlay(queueEntryID: entry.id, queueRevision: revision)
            router.showToast("已在 Mac 端开始播放「\(entry.title)」")
            await loadQueue()
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeQueueEntry(_ entryID: Int, revision: UInt64) async {
        do {
            queue = try await api.editQueue(QueueEditRequest(action: "remove", entryID: entryID, revision: revision))
            router.showToast("已移出待播队列")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func clearQueue(revision: UInt64) async {
        do {
            queue = try await api.editQueue(QueueEditRequest(action: "clear", revision: revision))
            router.showToast("已清空待播队列")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadInsightsAndRecap() async {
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
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String = ""
    @State private var kind: String = "movie"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField("输入电影或剧集名称…", text: $title)
                    .font(.system(size: 15))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .padding(12)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                            .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                    )

                HStack(spacing: 10) {
                    ForEach([("movie", "电影"), ("tv", "剧集")], id: \.0) { pair in
                        Button {
                            kind = pair.0
                        } label: {
                            Text(pair.1)
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .cinemaPill(active: kind == pair.0)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()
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
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct DiaryEditorSheet: View {
    let entry: DiaryEntry?
    let onSave: (DiarySaveRequest) -> Void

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
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
