import SwiftUI

/// Obsidian Dark Cinema Library Hub: Videos, Photos, People, Collections, and Photo Map.
struct LibraryView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    enum Segment: Int, CaseIterable, Identifiable {
        case videos = 0
        case photos = 1
        case people = 2
        case collections = 3
        case map = 4

        var id: Int { rawValue }
        var title: String {
            switch self {
            case .videos: return "视频"
            case .photos: return "图片"
            case .people: return "人物"
            case .collections: return "作品集"
            case .map: return "地图"
            }
        }
    }

    enum VideoSmartView: String, CaseIterable, Identifiable {
        case all = "all"
        case unwatched = "unwatched"
        case continueWatching = "continue_watching"
        case watched = "watched"
        case favorite = "favorites"
        case liked = "liked"
        case recentPlayed = "recent_played"
        case recentAdded = "recent_added"
        case untagged = "untagged"
        case noSubtitle = "no_subtitle"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .unwatched: return "未看"
            case .continueWatching: return "在看"
            case .watched: return "已看"
            case .favorite: return "收藏"
            case .liked: return "点赞"
            case .recentPlayed: return "最近播放"
            case .recentAdded: return "最近添加"
            case .untagged: return "未打标签"
            case .noSubtitle: return "无字幕"
            }
        }
    }

    enum VideoSortOption: String, CaseIterable, Identifiable {
        case addedDesc = "added_desc"
        case yearDesc = "year_desc"
        case titleAsc = "title_asc"
        case ratingDesc = "rating_desc"
        case balanced = "balanced"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .addedDesc: return "最近添加"
            case .yearDesc: return "年份"
            case .titleAsc: return "片名"
            case .ratingDesc: return "评分"
            case .balanced: return "均衡"
            }
        }
    }

    enum PhotoSortOption: String, CaseIterable, Identifiable {
        case takenDesc = "taken_desc"
        case addedDesc = "added_desc"
        case ratingDesc = "rating_desc"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .takenDesc: return "拍摄时间"
            case .addedDesc: return "最近添加"
            case .ratingDesc: return "评分"
            }
        }
    }

    enum PeopleSortOption: String, CaseIterable, Identifiable {
        case count = "count"
        case name = "name"

        var id: String { rawValue }
        var title: String { rawValue == "count" ? "出现次数" : "名称" }
    }

    // MARK: - Top Segment
    @State private var segment: Segment = .videos

    // MARK: - Shared Taxonomy
    @State private var allTags: [MediaTag] = []
    @State private var allPeople: [PersonItem] = []

    // MARK: - Videos State
    @State private var videoSearchText: String = ""
    @State private var isGridLayout: Bool = true
    @State private var smartView: VideoSmartView = .all
    @State private var sortOption: VideoSortOption = .addedDesc
    @State private var minRating: Double = 0
    @State private var selectedTagIDs: Set<Int> = []
    @State private var selectedPersonID: Int?
    @State private var collapseVersions: Bool = true

    @State private var videos: [VideoCard] = []
    @State private var videosTotal: Int = 0
    @State private var videosHasMore: Bool = false
    @State private var videosCursor: String?
    @State private var videosOffset: Int = 0
    @State private var isLoadingVideos: Bool = false
    @State private var videoError: String?

    @State private var showFilterSheet: Bool = false
    @State private var savedViews: [SavedViewItem] = []
    @State private var showSaveViewAlert: Bool = false
    @State private var newViewName: String = ""

    @State private var randomExcludeIDs: [Int] = []
    @State private var pickedRandomVideo: VideoCard?
    @State private var isPickingRandom: Bool = false

    // MARK: - Photos State
    @State private var photosFavoritesOnly: Bool = false
    @State private var photoSort: PhotoSortOption = .takenDesc
    @State private var photoTagID: Int?
    @State private var photos: [ImageCard] = []
    @State private var photosHasMore: Bool = false
    @State private var photosOffset: Int = 0
    @State private var isLoadingPhotos: Bool = false
    @State private var photoViewerPresentation: PhotoViewerPresentation?

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let images: [ImageCard]
        let initialIndex: Int
    }

    // MARK: - People State
    @State private var peopleSearch: String = ""
    @State private var peopleSort: PeopleSortOption = .count
    @State private var people: [PersonItem] = []
    @State private var isLoadingPeople: Bool = false

    // MARK: - Collections State
    @State private var collectionsSearch: String = ""
    @State private var collections: [CollectionItem] = []
    @State private var isLoadingCollections: Bool = false

    init() {}

    private var activeFilterCount: Int {
        var count = 0
        if minRating > 0 { count += 1 }
        if !selectedTagIDs.isEmpty { count += selectedTagIDs.count }
        if selectedPersonID != nil { count += 1 }
        if sortOption != .addedDesc { count += 1 }
        if !collapseVersions { count += 1 }
        return count
    }

    var body: some View {
        if fleet.mode == .merged {
            MergedLibraryView()
        } else {
            singleModeBody
        }
    }

    private var singleModeBody: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                topSegmentBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                Divider().overlay(CinemaTheme.hairline)

                Group {
                    switch segment {
                    case .videos:
                        videosTab
                    case .photos:
                        photosTab
                    case .people:
                        peopleTab
                    case .collections:
                        collectionsTab
                    case .map:
                        PhotoMapView()
                    }
                }
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())

            if segment == .videos {
                luckyFloatingPill
                    .padding(.trailing, 18)
                    .padding(.bottom, 92)
            }
        }
        .navigationTitle("片库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    router.showSearchSheet = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .task {
            consumePendingFilters()
            async let tagsTask: () = loadTaxonomy()
            async let viewsTask: () = loadSavedViews()
            async let videosTask: () = resetAndLoadVideos()
            _ = await (tagsTask, viewsTask, videosTask)
        }
        .onChange(of: router.pendingLibrarySegment) { _, _ in
            consumePendingFilters()
        }
        .onChange(of: router.pendingLibraryTagID) { _, _ in
            consumePendingFilters()
        }
        .onChange(of: router.pendingLibrarySmartView) { _, _ in
            consumePendingFilters()
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            videos.removeAll { router.isVideoDeleted($0.id) }
            photos.removeAll { router.isImageDeleted($0.id) }
            Task { await refreshActiveSegment() }
        }
        .onChange(of: segment) { _, newSeg in
            Task { await ensureSegmentLoaded(newSeg) }
        }
        .sheet(isPresented: $showFilterSheet) {
            LibraryFilterSheet(
                sortOption: $sortOption,
                minRating: $minRating,
                selectedTagIDs: $selectedTagIDs,
                selectedPersonID: $selectedPersonID,
                collapseVersions: $collapseVersions,
                tags: allTags,
                people: allPeople,
                onApply: {
                    Task { await resetAndLoadVideos() }
                },
                onClearAll: {
                    sortOption = .addedDesc
                    minRating = 0
                    selectedTagIDs.removeAll()
                    selectedPersonID = nil
                    collapseVersions = true
                    smartView = .all
                    videoSearchText = ""
                    Task { await resetAndLoadVideos() }
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $pickedRandomVideo) { video in
            RandomPickSpotlightSheet(
                video: video,
                onPlay: {
                    pickedRandomVideo = nil
                    router.playVideo(video)
                },
                onOpenDetail: {
                    pickedRandomVideo = nil
                    router.openVideo(video.id)
                },
                onReroll: {
                    Task { await pickRandom(mode: "balanced") }
                }
            )
            .presentationDetents([.height(340)])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $photoViewerPresentation) { presentation in
            PhotoViewerSheet(
                images: presentation.images,
                initialIndex: presentation.initialIndex,
                onImagesChanged: { photos = $0 },
                onRequestMoreImages: {
                    guard photosHasMore else { return [] }
                    let beforeCount = photos.count
                    await loadMorePhotos()
                    guard photos.count > beforeCount else { return [] }
                    return Array(photos[beforeCount...])
                }
            )
            .macSession(api.macID)
        }
        .alert("保存当前筛选视图", isPresented: $showSaveViewAlert) {
            TextField("视图名称", text: $newViewName)
            Button("保存") {
                Task { await saveCurrentView() }
            }
            Button("取消", role: .cancel) { newViewName = "" }
        } message: {
            Text("将当前搜索词、排序、标签和智能视图保存为快捷视图。")
        }
    }

    // MARK: - Top Segmented Bar

    private var topSegmentBar: some View {
        HStack(spacing: 4) {
            ForEach(Segment.allCases) { item in
                let active = segment == item
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        segment = item
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? CinemaTheme.canvas : CinemaTheme.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            Group {
                                if active {
                                    CinemaTheme.amber
                                } else {
                                    Color.clear
                                }
                            }
                        )
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(CinemaTheme.surface)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
    }

    // MARK: - 1. Videos Tab

    private var videosTab: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    searchField(placeholder: "搜索片名、原名或文件名…", text: $videoSearchText) {
                        Task { await resetAndLoadVideos() }
                    }

                    // Layout Toggle
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isGridLayout.toggle()
                        }
                    } label: {
                        Image(systemName: isGridLayout ? "list.bullet" : "square.grid.3x3")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .frame(width: 38, height: 38)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                                    .stroke(CinemaTheme.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    // Filter Sheet Button with Badge
                    Button {
                        showFilterSheet = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(activeFilterCount > 0 ? CinemaTheme.amber : CinemaTheme.inkPrimary)
                                .frame(width: 38, height: 38)
                                .background(CinemaTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                                        .stroke(activeFilterCount > 0 ? CinemaTheme.amber.opacity(0.6) : CinemaTheme.hairline, lineWidth: 1)
                                )

                            if activeFilterCount > 0 {
                                Text("\(activeFilterCount)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(CinemaTheme.canvas)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(CinemaTheme.amberBright)
                                    .clipShape(Capsule())
                                    .offset(x: 4, y: -4)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    // Saved Views Menu
                    savedViewsMenu
                }
                .padding(.horizontal, 16)

                // Smart Views horizontal pill bar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(VideoSmartView.allCases) { view in
                            let active = smartView == view
                            Button {
                                smartView = view
                                Task { await resetAndLoadVideos() }
                            } label: {
                                Text(view.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .cinemaPill(active: active)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 10)
            .background(CinemaTheme.canvas)

            ScrollView {
                if isLoadingVideos && videos.isEmpty {
                    videoSkeletonGrid
                } else if let videoError, videos.isEmpty {
                    CinemaEmptyState(
                        icon: "exclamationmark.triangle",
                        title: "无法加载视频列表",
                        message: videoError,
                        actionTitle: "重试"
                    ) {
                        Task { await resetAndLoadVideos() }
                    }
                } else if videos.isEmpty {
                    CinemaEmptyState(
                        icon: "film.stack",
                        title: "没有找到匹配的影片",
                        message: "试试调整关键词、标签或清除筛选条件。",
                        actionTitle: "重置筛选"
                    ) {
                        smartView = .all
                        sortOption = .addedDesc
                        minRating = 0
                        selectedTagIDs.removeAll()
                        selectedPersonID = nil
                        videoSearchText = ""
                        Task { await resetAndLoadVideos() }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("共 \(videosTotal) 部影片")
                                .font(CinemaTheme.metadata(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                            Spacer()
                            Text(sortOption.title)
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.amber)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)

                        if isGridLayout {
                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)
                                ],
                                spacing: 14
                            ) {
                                ForEach(videos) { video in
                                    CinemaPosterCard(video: video) {
                                        router.openVideo(video.id)
                                    }
                                    .onAppear {
                                        if video.id == videos.last?.id {
                                            Task { await loadMoreVideos() }
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(videos) { video in
                                    detailedVideoRow(video)
                                        .onAppear {
                                            if video.id == videos.last?.id {
                                                Task { await loadMoreVideos() }
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        if isLoadingVideos && !videos.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView().tint(CinemaTheme.amber)
                                Spacer()
                            }
                            .padding(.vertical, 16)
                        }
                    }
                    .padding(.bottom, 152)
                }
            }
            .refreshable {
                await resetAndLoadVideos()
            }
        }
        .onChange(of: videoSearchText) { _, newValue in
            Task {
                try? await Task.sleep(for: .milliseconds(320))
                if !Task.isCancelled && newValue == videoSearchText {
                    await resetAndLoadVideos()
                }
            }
        }
    }

    private var savedViewsMenu: some View {
        Menu {
            Button {
                showSaveViewAlert = true
            } label: {
                Label("保存当前筛选为视图", systemImage: "plus.square.on.square")
            }

            if !savedViews.isEmpty {
                Divider()
                ForEach(savedViews) { view in
                    Menu(view.name) {
                        Button("应用此视图") {
                            applySavedView(view)
                        }
                        Button("删除视图", role: .destructive) {
                            Task { await deleteSavedView(view.id) }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "bookmark.square")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(savedViews.isEmpty ? CinemaTheme.inkPrimary : CinemaTheme.amberBright)
                .frame(width: 38, height: 38)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                )
        }
    }

    private func detailedVideoRow(_ video: VideoCard) -> some View {
        HStack(spacing: 12) {
            Button {
                router.openVideo(video.id)
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomLeading) {
                        PinnedAsyncImage(path: video.effectiveThumbPath, contentMode: .fill)
                            .frame(width: 72, height: 102)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        if video.progressRatio > 0.02 && !video.isWatched {
                            CinemaProgressBar(progress: video.progressRatio, height: 3)
                                .padding(4)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(video.effectiveTitle)
                            .font(CinemaTheme.cardTitle(14.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)

                        if !video.originalTitle.isEmpty && video.originalTitle != video.effectiveTitle {
                            Text(video.originalTitle)
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 8) {
                            if video.year > 0 {
                                Text("\(video.year)")
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                            if video.duration > 0 {
                                Text(video.formattedDuration)
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                            if !video.resolutionBadge.isEmpty {
                                Text(video.resolutionBadge)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(CinemaTheme.amberBright)
                            }
                            if video.size > 0 {
                                Text(video.formattedSize)
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                        }

                        HStack(spacing: 6) {
                            if video.effectiveRating > 0 {
                                CinemaRatingBadge(rating: video.effectiveRating)
                            }
                            if video.isFavorite {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(CinemaTheme.crimson)
                            }
                            if video.isWatched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(CinemaTheme.emerald)
                            }
                            ForEach(video.tags.prefix(3)) { tag in
                                Text(tag.name)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(CinemaTheme.color(fromHex: tag.color))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CinemaTheme.color(fromHex: tag.color).opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

            Button {
                router.playVideo(video)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(CinemaTheme.amber)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .cinemaCard()
    }

    private var luckyFloatingPill: some View {
        Menu {
            Button {
                Task { await pickRandom(mode: "balanced", playImmediately: true) }
            } label: {
                Label("均衡随机 · 立即播放", systemImage: "dice.fill")
            }

            Button {
                Task { await pickRandom(mode: "unwatched", playImmediately: true) }
            } label: {
                Label("仅未看 · 立即播放", systemImage: "eye.slash")
            }

            Button {
                Task { await pickRandom(mode: "favorites", playImmediately: true) }
            } label: {
                Label("仅收藏 · 立即播放", systemImage: "heart.fill")
            }

            Divider()

            Button {
                Task { await pickRandom(mode: "balanced", playImmediately: false) }
            } label: {
                Label("抽一部先看看详情", systemImage: "sparkles.rectangle.stack")
            }
        } label: {
            HStack(spacing: 6) {
                if isPickingRandom {
                    ProgressView()
                        .controlSize(.small)
                        .tint(CinemaTheme.canvas)
                } else {
                    Image(systemName: "dice.fill")
                        .font(.system(size: 13, weight: .bold))
                }
                Text("手气不错")
                    .font(.system(size: 13.5, weight: .bold))
            }
            .foregroundStyle(CinemaTheme.canvas)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(CinemaTheme.amberGradient)
            .clipShape(Capsule())
            .shadow(color: CinemaTheme.amber.opacity(0.45), radius: 14, y: 5)
        }
    }

    private var videoSkeletonGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ],
            spacing: 14
        ) {
            ForEach(0..<9, id: \.self) { _ in
                CinemaShimmerBox()
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
            }
        }
        .padding(16)
    }

    // MARK: - 2. Photos Tab

    private var photosTab: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            photosFavoritesOnly = false
                            Task { await resetAndLoadPhotos() }
                        } label: {
                            Text("全部")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .cinemaPill(active: !photosFavoritesOnly)
                        }
                        .buttonStyle(.plain)

                        Button {
                            photosFavoritesOnly = true
                            Task { await resetAndLoadPhotos() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 10))
                                Text("收藏")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .cinemaPill(active: photosFavoritesOnly)
                        }
                        .buttonStyle(.plain)

                        Menu {
                            ForEach(PhotoSortOption.allCases) { opt in
                                Button {
                                    photoSort = opt
                                    Task { await resetAndLoadPhotos() }
                                } label: {
                                    HStack {
                                        Text(opt.title)
                                        if photoSort == opt {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up.arrow.down")
                                    .font(.system(size: 10))
                                Text("排序: \(photoSort.title)")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .cinemaPill(active: false)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if !allTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if photoTagID != nil {
                                Button("清除标签") {
                                    photoTagID = nil
                                    Task { await resetAndLoadPhotos() }
                                }
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.amber)
                                .padding(.horizontal, 8)
                            }
                            ForEach(allTags.prefix(20)) { tag in
                                let active = photoTagID == tag.id
                                Button {
                                    photoTagID = active ? nil : tag.id
                                    Task { await resetAndLoadPhotos() }
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(CinemaTheme.color(fromHex: tag.color))
                                            .frame(width: 6, height: 6)
                                        Text(tag.name)
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .cinemaPill(active: active)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.vertical, 10)

            ScrollView {
                if isLoadingPhotos && photos.isEmpty {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 2),
                            GridItem(.flexible(), spacing: 2),
                            GridItem(.flexible(), spacing: 2)
                        ],
                        spacing: 2
                    ) {
                        ForEach(0..<15, id: \.self) { _ in
                            CinemaShimmerBox().aspectRatio(1, contentMode: .fit)
                        }
                    }
                } else if photos.isEmpty {
                    CinemaEmptyState(
                        icon: "photo.on.rectangle.angled",
                        title: "暂无图片",
                        message: "当前筛选条件下没有找到图片。"
                    )
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 2),
                            GridItem(.flexible(), spacing: 2),
                            GridItem(.flexible(), spacing: 2)
                        ],
                        spacing: 2
                    ) {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { idx, img in
                            Button {
                                photoViewerPresentation = PhotoViewerPresentation(images: photos, initialIndex: idx)
                            } label: {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        PinnedAsyncImage(
                                            path: router.versionedImagePath(img.effectiveThumbPath, imageID: img.id),
                                            contentMode: .fill
                                        )
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if img.isFavorite {
                                            Image(systemName: "heart.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(CinemaTheme.crimson)
                                                .padding(5)
                                        }
                                    }
                                    .clipped()
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if img.id == photos.last?.id {
                                    Task { await loadMorePhotos() }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 28)
                }
            }
            .refreshable {
                await resetAndLoadPhotos()
            }
        }
    }

    // MARK: - 3. People Tab

    private var peopleTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                searchField(placeholder: "搜索人物姓名或别名…", text: $peopleSearch) {
                    Task { await loadPeople() }
                }

                Button {
                    peopleSort = peopleSort == .count ? .name : .count
                    Task { await loadPeople() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                        Text(peopleSort.title)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .cinemaPill(active: false)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                if isLoadingPeople && people.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if people.isEmpty {
                    CinemaEmptyState(
                        icon: "person.2",
                        title: "暂无人物",
                        message: "可在控制台运行人脸分析或手动关联演员/人物。"
                    )
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 14),
                            GridItem(.flexible(), spacing: 14),
                            GridItem(.flexible(), spacing: 14)
                        ],
                        spacing: 18
                    ) {
                        ForEach(people) { person in
                            Button {
                                router.openPerson(person.id)
                            } label: {
                                VStack(spacing: 8) {
                                    let avatarPath = person.avatarPath.isEmpty
                                        ? "/api/ios/v1/thumb/person/\(person.id)"
                                        : person.avatarPath
                                    PinnedAsyncImage(path: avatarPath, contentMode: .fill) {
                                        ZStack {
                                            CinemaTheme.surfaceElevated
                                            Image(systemName: "person.fill")
                                                .font(.system(size: 26, weight: .light))
                                                .foregroundStyle(CinemaTheme.inkMuted)
                                        }
                                    }
                                    .frame(width: 92, height: 92)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1.5))

                                    Text(person.name)
                                        .font(CinemaTheme.cardTitle(13))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        if person.videoCount > 0 {
                                            Text("\(person.videoCount)片")
                                                .font(CinemaTheme.caption(10))
                                                .foregroundStyle(CinemaTheme.amberBright)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(CinemaTheme.amber.opacity(0.14))
                                                .clipShape(Capsule())
                                        }
                                        if person.imageCount > 0 {
                                            Text("\(person.imageCount)图")
                                                .font(CinemaTheme.caption(10))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(CinemaTheme.surfaceElevated)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .refreshable {
                await loadPeople()
            }
        }
        .onChange(of: peopleSearch) { _, newValue in
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled && newValue == peopleSearch {
                    await loadPeople()
                }
            }
        }
    }

    // MARK: - 4. Collections Tab

    private var collectionsTab: some View {
        VStack(spacing: 0) {
            searchField(placeholder: "搜索作品集名称…", text: $collectionsSearch) {
                Task { await loadCollections() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                if isLoadingCollections && collections.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if collections.isEmpty {
                    CinemaEmptyState(
                        icon: "rectangle.stack",
                        title: "暂无作品集",
                        message: "在 Mac 端整理作品集后即可在此查看进度与连播。"
                    )
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(collections) { col in
                            Button {
                                router.openCollection(col.id)
                            } label: {
                                collectionCard(col)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .refreshable {
                await loadCollections()
            }
        }
        .onChange(of: collectionsSearch) { _, newValue in
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled && newValue == collectionsSearch {
                    await loadCollections()
                }
            }
        }
    }

    private func collectionCard(_ col: CollectionItem) -> some View {
        let coverPath = col.coverThumbPath.isEmpty
            ? "/api/ios/v1/thumb/collection/\(col.id)"
            : col.coverThumbPath

        return HStack(spacing: 14) {
            PinnedAsyncImage(path: coverPath, contentMode: .fill) {
                ZStack {
                    CinemaTheme.surfaceElevated
                    Image(systemName: "rectangle.stack.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            .frame(width: 96, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                    .stroke(CinemaTheme.hairline, lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 8) {
                Text(col.name)
                    .font(CinemaTheme.sectionTitle(17))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)

                if !col.description.isEmpty {
                    Text(col.description)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                HStack {
                    Text("已看 \(col.watchedCount) / \(col.videoCount)")
                        .font(CinemaTheme.metadata(11.5))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Spacer()
                    Text(String(format: "%.0f%%", col.progressRatio * 100))
                        .font(CinemaTheme.metadata(11))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                CinemaProgressBar(progress: col.progressRatio, height: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .cinemaCard()
    }

    // MARK: - Helpers

    private func searchField(placeholder: String, text: Binding<String>, onSubmit: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(CinemaTheme.inkSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .submitLabel(.search)
                .onSubmit(onSubmit)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                    onSubmit()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
                .buttonStyle(.plain)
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
    }

    // MARK: - Pending Deep Filters & Data Loading

    private func consumePendingFilters() {
        var needsVideoReload = false

        if let seg = router.pendingLibrarySegment, let target = Segment(rawValue: seg) {
            segment = target
            router.pendingLibrarySegment = nil
        }
        if let tagID = router.pendingLibraryTagID {
            selectedTagIDs = [tagID]
            router.pendingLibraryTagID = nil
            needsVideoReload = true
        }
        if let smart = router.pendingLibrarySmartView {
            if let mapped = VideoSmartView(rawValue: smart) {
                smartView = mapped
            } else if smart == "favorite" {
                smartView = .favorite
            }
            router.pendingLibrarySmartView = nil
            needsVideoReload = true
        }
        if needsVideoReload {
            Task { await resetAndLoadVideos() }
        }
    }

    private func refreshActiveSegment() async {
        switch segment {
        case .videos: await resetAndLoadVideos()
        case .photos: await resetAndLoadPhotos()
        case .people: await loadPeople()
        case .collections: await loadCollections()
        case .map: break
        }
    }

    private func ensureSegmentLoaded(_ seg: Segment) async {
        switch seg {
        case .videos:
            if videos.isEmpty { await resetAndLoadVideos() }
        case .photos:
            if photos.isEmpty { await resetAndLoadPhotos() }
        case .people:
            if people.isEmpty { await loadPeople() }
        case .collections:
            if collections.isEmpty { await loadCollections() }
        case .map:
            break
        }
    }

    private func loadTaxonomy() async {
        async let tags = try? api.fetchTags()
        async let ppl = try? api.fetchPeople(limit: 200)
        if let loadedTags = await tags {
            allTags = loadedTags
        }
        if let loadedPeople = await ppl {
            allPeople = loadedPeople
        }
    }

    private func loadSavedViews() async {
        if let res = try? await api.fetchViews() {
            savedViews = res.items
        }
    }

    private func buildVideoQueryRequest(cursor: String? = nil, offset: Int? = nil) -> VideoQueryRequest {
        var req = VideoQueryRequest(
            query: videoSearchText.isEmpty ? nil : videoSearchText,
            sort: sortOption.rawValue,
            tagIDs: selectedTagIDs.isEmpty ? nil : Array(selectedTagIDs).sorted(),
            personID: selectedPersonID,
            minRating: minRating > 0 ? minRating : nil,
            cursor: cursor,
            offset: offset,
            limit: 42
        )

        switch smartView {
        case .all:
            break
        case .unwatched:
            req.watched = "unwatched"
        case .continueWatching:
            req.resumable = true
        case .watched:
            req.watched = "watched"
        case .favorite:
            req.favorite = true
        case .liked:
            req.watched = "liked"
        case .recentPlayed:
            req.sort = "recent_played"
        case .recentAdded:
            req.sort = "added_desc"
        case .untagged:
            req.watched = "untagged"
        case .noSubtitle:
            req.watched = "no_subtitle"
        }
        return req
    }

    private func resetAndLoadVideos() async {
        isLoadingVideos = true
        videoError = nil
        videosCursor = nil
        videosOffset = 0
        defer { isLoadingVideos = false }

        do {
            let res = try await api.queryVideos(buildVideoQueryRequest(cursor: nil, offset: 0))
            videos = res.items
            videosTotal = res.total
            videosHasMore = res.hasMore
            videosCursor = res.nextCursor
            videosOffset = res.nextOffset > 0 ? res.nextOffset : res.items.count
        } catch {
            videoError = error.localizedDescription
        }
    }

    private func loadMoreVideos() async {
        guard videosHasMore, !isLoadingVideos else { return }
        isLoadingVideos = true
        defer { isLoadingVideos = false }

        do {
            let res = try await api.queryVideos(buildVideoQueryRequest(cursor: videosCursor, offset: videosOffset))
            let existingIDs = Set(videos.map(\.id))
            let newItems = res.items.filter { !existingIDs.contains($0.id) }
            videos.append(contentsOf: newItems)
            videosTotal = res.total
            videosHasMore = res.hasMore
            videosCursor = res.nextCursor
            videosOffset = res.nextOffset > 0 ? res.nextOffset : videos.count
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveCurrentView() async {
        let name = newViewName.trimmingCharacters(in: .whitespacesAndNewlines)
        newViewName = ""
        guard !name.isEmpty else { return }
        do {
            try await api.saveView(name: name, filter: buildVideoQueryRequest())
            await loadSavedViews()
            router.showToast("已保存视图「\(name)」")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteSavedView(_ id: Int) async {
        do {
            try await api.deleteView(id: id)
            savedViews.removeAll { $0.id == id }
            router.showToast("已删除保存视图")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func applySavedView(_ view: SavedViewItem) {
        let f = view.filter
        videoSearchText = f.query ?? ""
        if let s = f.sort, let opt = VideoSortOption(rawValue: s) {
            sortOption = opt
        }
        selectedTagIDs = Set(f.tagIDs ?? [])
        selectedPersonID = f.personID
        minRating = f.minRating ?? 0
        if f.favorite == true {
            smartView = .favorite
        } else if f.resumable == true {
            smartView = .continueWatching
        } else if f.watched == "unwatched" {
            smartView = .unwatched
        } else if f.watched == "watched" {
            smartView = .watched
        } else {
            smartView = .all
        }
        Task { await resetAndLoadVideos() }
    }

    private func pickRandom(mode: String, playImmediately: Bool = false) async {
        isPickingRandom = true
        defer { isPickingRandom = false }
        let req = RandomVideoRequest(
            mode: mode,
            excludeIDs: randomExcludeIDs,
            tagIDs: selectedTagIDs.isEmpty ? nil : Array(selectedTagIDs),
            personID: selectedPersonID,
            unwatchedOnly: mode == "unwatched" ? true : nil,
            limit: 1
        )
        do {
            let res = try await api.pickRandomVideo(req)
            if let video = res.item ?? res.items.first {
                randomExcludeIDs.append(video.id)
                if randomExcludeIDs.count > 40 {
                    randomExcludeIDs.removeFirst(randomExcludeIDs.count - 40)
                }
                if playImmediately {
                    router.showToast("随机命中：\(video.effectiveTitle)")
                    router.playVideo(video)
                } else {
                    pickedRandomVideo = video
                }
            } else {
                router.showToast("当前筛选范围没有可随机的影片", isError: true)
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func resetAndLoadPhotos() async {
        isLoadingPhotos = true
        photosOffset = 0
        defer { isLoadingPhotos = false }
        let req = ImageQueryRequest(
            sort: photoSort.rawValue,
            favorite: photosFavoritesOnly ? true : nil,
            tagIDs: photoTagID.map { [$0] },
            offset: 0,
            limit: 60
        )
        do {
            let res = try await api.queryImages(req)
            photos = res.items
            photosHasMore = res.hasMore
            photosOffset = res.nextOffset > 0 ? res.nextOffset : res.items.count
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadMorePhotos() async {
        guard photosHasMore, !isLoadingPhotos else { return }
        isLoadingPhotos = true
        defer { isLoadingPhotos = false }
        let req = ImageQueryRequest(
            sort: photoSort.rawValue,
            favorite: photosFavoritesOnly ? true : nil,
            tagIDs: photoTagID.map { [$0] },
            offset: photosOffset,
            limit: 60
        )
        do {
            let res = try await api.queryImages(req)
            let existing = Set(photos.map(\.id))
            photos.append(contentsOf: res.items.filter { !existing.contains($0.id) })
            photosHasMore = res.hasMore
            photosOffset = res.nextOffset > 0 ? res.nextOffset : photos.count
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadPeople() async {
        isLoadingPeople = true
        defer { isLoadingPeople = false }
        do {
            people = try await api.fetchPeople(query: peopleSearch, sort: peopleSort.rawValue, limit: 150)
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadCollections() async {
        isLoadingCollections = true
        defer { isLoadingCollections = false }
        do {
            collections = try await api.fetchCollections(query: collectionsSearch, limit: 150)
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Filter Sheet

private struct LibraryFilterSheet: View {
    @Binding var sortOption: LibraryView.VideoSortOption
    @Binding var minRating: Double
    @Binding var selectedTagIDs: Set<Int>
    @Binding var selectedPersonID: Int?
    @Binding var collapseVersions: Bool
    let tags: [MediaTag]
    let people: [PersonItem]
    let onApply: () -> Void
    let onClearAll: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Sort Mode
                    VStack(alignment: .leading, spacing: 10) {
                        Text("排序方式")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)

                        CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                            ForEach(LibraryView.VideoSortOption.allCases) { opt in
                                Button {
                                    sortOption = opt
                                } label: {
                                    Text(opt.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .cinemaPill(active: sortOption == opt)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .cinemaCard()

                    // Minimum Rating
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最低评分")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            Text(minRating > 0 ? String(format: "%.1f ★ 以上", minRating) : "不限")
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.amber)
                        }

                        HStack(spacing: 8) {
                            ForEach([0.0, 3.0, 3.5, 4.0, 4.5], id: \.self) { val in
                                Button {
                                    minRating = val
                                } label: {
                                    Text(val == 0 ? "不限" : String(format: "%.1f+", val))
                                        .font(CinemaTheme.metadata(12))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .cinemaPill(active: abs(minRating - val) < 0.01)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .cinemaCard()

                    // Tags Multi-Select
                    if !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("标签多选")
                                    .font(CinemaTheme.cardTitle(14))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                Spacer()
                                if !selectedTagIDs.isEmpty {
                                    Button("清空已选 (\(selectedTagIDs.count))") {
                                        selectedTagIDs.removeAll()
                                    }
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.amber)
                                }
                            }

                            CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                                ForEach(tags) { tag in
                                    let active = selectedTagIDs.contains(tag.id)
                                    Button {
                                        if active {
                                            selectedTagIDs.remove(tag.id)
                                        } else {
                                            selectedTagIDs.insert(tag.id)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(CinemaTheme.color(fromHex: tag.color))
                                                .frame(width: 6, height: 6)
                                            Text(tag.name)
                                                .font(.system(size: 12, weight: .medium))
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .cinemaPill(active: active)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .cinemaCard()
                    }

                    // Person Filter
                    if !people.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("按人物筛选")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    Button {
                                        selectedPersonID = nil
                                    } label: {
                                        Text("全部人物")
                                            .font(.system(size: 12, weight: .semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .cinemaPill(active: selectedPersonID == nil)
                                    }
                                    .buttonStyle(.plain)

                                    ForEach(people.prefix(30)) { person in
                                        let active = selectedPersonID == person.id
                                        Button {
                                            selectedPersonID = active ? nil : person.id
                                        } label: {
                                            Text(person.name)
                                                .font(.system(size: 12, weight: .medium))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .cinemaPill(active: active)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .cinemaCard()
                    }

                    // Collapse Versions Toggle
                    Toggle(isOn: $collapseVersions) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("合并同片多版本")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Text("关闭后将展开显示所有同源版本文件")
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                    .tint(CinemaTheme.amber)
                    .padding(14)
                    .cinemaCard()
                }
                .padding(16)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("片库筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("全部清除") {
                        onClearAll()
                        dismiss()
                    }
                    .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") {
                        onApply()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Random Pick Spotlight Sheet

private struct RandomPickSpotlightSheet: View {
    let video: VideoCard
    let onPlay: () -> Void
    let onOpenDetail: () -> Void
    let onReroll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                PinnedAsyncImage(path: video.effectiveThumbPath, contentMode: .fill)
                    .frame(width: 90, height: 130)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                            .stroke(CinemaTheme.amber.opacity(0.45), lineWidth: 1)
                    )

                VStack(alignment: .leading, spacing: 6) {
                    Text("手气不错命中")
                        .font(CinemaTheme.caption(11))
                        .foregroundStyle(CinemaTheme.amber)
                    Text(video.effectiveTitle)
                        .font(CinemaTheme.sectionTitle(19))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        if video.year > 0 {
                            Text("\(video.year)")
                                .font(CinemaTheme.metadata(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        if video.duration > 0 {
                            Text(video.formattedDuration)
                                .font(CinemaTheme.metadata(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        if video.effectiveRating > 0 {
                            CinemaRatingBadge(rating: video.effectiveRating)
                        }
                    }

                    if !video.detail.isEmpty {
                        Text(video.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button(action: onPlay) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("立即播放")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CinemaTheme.canvas)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(CinemaTheme.amberGradient)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(action: onOpenDetail) {
                    Text("详情")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)

                Button(action: onReroll) {
                    Image(systemName: "dice.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amber)
                        .padding(12)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}
