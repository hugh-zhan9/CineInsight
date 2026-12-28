import SwiftUI

enum LibraryMediaTab: String, CaseIterable, Identifiable {
    case videos = "视频"
    case photos = "照片"
    var id: String { rawValue }
}

enum VideoFilterPill: String, CaseIterable, Identifiable {
    case all = "全部"
    case unwatched = "未看"
    case continueWatching = "继续观看"
    case watched = "已看"
    case favorites = "收藏"

    var id: String { rawValue }

    var smartViewValue: String? {
        switch self {
        case .all: return nil
        case .unwatched: return "unwatched"
        case .continueWatching: return "continue_watching"
        case .watched: return "watched"
        case .favorites: return "favorites"
        }
    }
}

enum VideoSortOption: String, CaseIterable, Identifiable {
    case addedDesc = "added_desc"
    case recentPlayed = "recent_played"
    case ratingDesc = "rating_desc"
    case durationDesc = "duration_desc"
    case nameAsc = "name_asc"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .addedDesc: return "最新入库"
        case .recentPlayed: return "最近播放"
        case .ratingDesc: return "评分最高"
        case .durationDesc: return "时长最长"
        case .nameAsc: return "片名 A-Z"
        }
    }
}

struct LibraryView: View {
    @Environment(AppState.self) private var appState

    @State private var mediaTab: LibraryMediaTab = .videos
    @State private var videoFilter: VideoFilterPill = .all
    @State private var photoFavoritesOnly: Bool = false
    @State private var selectedTagID: Int? = nil
    @State private var sortOption: VideoSortOption = .addedDesc
    @State private var searchText: String = ""

    @State private var allTags: [MediaTag] = []
    @State private var videos: [VideoCard] = []
    @State private var videoTotal: Int = 0
    @State private var videoCursor: String?
    @State private var videoHasMore: Bool = false

    @State private var images: [ImageCard] = []
    @State private var imageCursor: String?
    @State private var imageHasMore: Bool = false

    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    @State private var navPath: [Int] = []
    @State private var tagEditVideo: VideoCard?
    @State private var trashVideoCandidate: VideoCard?
    @State private var trashImageCandidate: ImageCard?
    @State private var activePhotoIndex: Int?
    @State private var searchDebounceTask: Task<Void, Never>?

    private let videoColumns = [GridItem(.adaptive(minimum: 224, maximum: 280), spacing: 18)]
    private let photoColumns = [GridItem(.adaptive(minimum: 180, maximum: 230), spacing: 14)]

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                CinemaTheme.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    filterBar
                    Divider().overlay(CinemaTheme.hairline)

                    if mediaTab == .videos {
                        videosContent
                    } else {
                        photosContent
                    }
                }
            }
            .navigationTitle("片库")
            .searchable(text: $searchText, placement: .toolbar, prompt: mediaTab == .videos ? "搜索影片、标签…" : "搜索照片…")
            .navigationDestination(for: Int.self) { videoID in
                VideoDetailView(videoID: videoID)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("", selection: $mediaTab) {
                        ForEach(LibraryMediaTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)
                }

                ToolbarItemGroup(placement: .automatic) {
                    // Tag filter menu
                    Menu {
                        Button {
                            selectedTagID = nil
                        } label: {
                            Label("全部标签", systemImage: selectedTagID == nil ? "checkmark" : "")
                        }
                        if !allTags.isEmpty {
                            Divider()
                            ForEach(allTags) { tag in
                                Button {
                                    selectedTagID = tag.id
                                } label: {
                                    Label(tag.name, systemImage: selectedTagID == tag.id ? "checkmark" : "")
                                }
                            }
                        }
                    } label: {
                        Label(
                            selectedTagName ?? "标签",
                            systemImage: selectedTagID == nil ? "tag" : "tag.fill"
                        )
                    }

                    // Sort menu
                    Menu {
                        ForEach(VideoSortOption.allCases) { option in
                            Button {
                                sortOption = option
                            } label: {
                                Label(option.label, systemImage: sortOption == option ? "checkmark" : "")
                            }
                        }
                    } label: {
                        Label(sortOption.label, systemImage: "arrow.up.arrow.down")
                    }

                    Button {
                        Task { await reloadCurrentTab() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .task {
            consumePendingNavigation()
            await loadTags()
            await reloadCurrentTab()
        }
        .onChange(of: mediaTab) { _, _ in Task { await reloadCurrentTab() } }
        .onChange(of: videoFilter) { _, _ in Task { await reloadCurrentTab() } }
        .onChange(of: photoFavoritesOnly) { _, _ in Task { await reloadCurrentTab() } }
        .onChange(of: selectedTagID) { _, _ in Task { await reloadCurrentTab() } }
        .onChange(of: sortOption) { _, _ in Task { await reloadCurrentTab() } }
        .onChange(of: searchText) { _, _ in
            searchDebounceTask?.cancel()
            searchDebounceTask = Task {
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                await reloadCurrentTab()
            }
        }
        .onChange(of: appState.libraryRefreshToken) { _, _ in
            Task { await reloadCurrentTab(silent: true) }
        }
        .onChange(of: appState.pendingVideoDetailID) { _, newID in
            if let newID {
                appState.pendingVideoDetailID = nil
                navPath.append(newID)
            }
        }
        .onChange(of: appState.pendingLibraryTagID) { _, tagID in
            if let tagID {
                appState.pendingLibraryTagID = nil
                mediaTab = .videos
                selectedTagID = tagID
            }
        }
        .onChange(of: appState.activeProfile.id) { _, _ in
            navPath.removeAll()
            Task {
                await loadTags()
                await reloadCurrentTab()
            }
        }
        .sheet(item: $tagEditVideo) { video in
            VideoTagEditorSheet(videoID: video.id, videoTitle: video.effectiveTitle, assignedTags: video.tags) { _ in
                Task { await reloadCurrentTab(silent: true) }
            }
        }
        .sheet(isPresented: Binding(
            get: { activePhotoIndex != nil },
            set: { if !$0 { activePhotoIndex = nil } }
        )) {
            if let idx = activePhotoIndex, images.indices.contains(idx) {
                PhotoViewerSheet(images: images, initialIndex: idx) {
                    Task { await reloadCurrentTab(silent: true) }
                }
            }
        }
        .confirmationDialog(
            "将「\(trashVideoCandidate?.effectiveTitle ?? "")」移入废纸篓？",
            isPresented: Binding(
                get: { trashVideoCandidate != nil },
                set: { if !$0 { trashVideoCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let video = trashVideoCandidate {
                Button("仅移除片库记录（保留原文件）") { trashVideo(video, deleteFile: false) }
                Button("移入系统废纸篓", role: .destructive) { trashVideo(video, deleteFile: true) }
            }
            Button("取消", role: .cancel) { trashVideoCandidate = nil }
        }
        .confirmationDialog(
            "将「\(trashImageCandidate?.name ?? "")」移入废纸篓？",
            isPresented: Binding(
                get: { trashImageCandidate != nil },
                set: { if !$0 { trashImageCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let img = trashImageCandidate {
                Button("仅移除片库记录（保留原文件）") { trashImage(img, deleteFile: false) }
                Button("移入系统废纸篓", role: .destructive) { trashImage(img, deleteFile: true) }
            }
            Button("取消", role: .cancel) { trashImageCandidate = nil }
        }
    }

    private var selectedTagName: String? {
        guard let selectedTagID else { return nil }
        return allTags.first(where: { $0.id == selectedTagID })?.name
    }

    // MARK: - Filter Pill Bar

    private var filterBar: some View {
        HStack(spacing: 10) {
            if mediaTab == .videos {
                ForEach(VideoFilterPill.allCases) { pill in
                    Button {
                        videoFilter = pill
                    } label: {
                        Text(pill.rawValue)
                            .font(.system(size: 12.5, weight: videoFilter == pill ? .bold : .medium))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .cinemaPill(active: videoFilter == pill)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button {
                    photoFavoritesOnly = false
                } label: {
                    Text("全部照片")
                        .font(.system(size: 12.5, weight: !photoFavoritesOnly ? .bold : .medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .cinemaPill(active: !photoFavoritesOnly)
                }
                .buttonStyle(.plain)

                Button {
                    photoFavoritesOnly = true
                } label: {
                    Text("收藏")
                        .font(.system(size: 12.5, weight: photoFavoritesOnly ? .bold : .medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .cinemaPill(active: photoFavoritesOnly)
                }
                .buttonStyle(.plain)
            }

            if let name = selectedTagName {
                HStack(spacing: 4) {
                    Text("# \(name)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Button {
                        selectedTagID = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(CinemaTheme.amber.opacity(0.14))
                .clipShape(Capsule())
            }

            Spacer()

            if mediaTab == .videos {
                Text("\(videoTotal) 部")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            } else {
                Text("\(images.count) 张")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(CinemaTheme.canvas)
    }

    // MARK: - Videos Grid

    @ViewBuilder
    private var videosContent: some View {
        if isLoading && videos.isEmpty {
            Spacer()
            ProgressView("正在加载影片…").tint(CinemaTheme.amber)
            Spacer()
        } else if videos.isEmpty {
            CinemaEmptyState(
                icon: "film",
                title: searchText.isEmpty ? "当前筛选下暂无影片" : "未找到匹配的影片",
                message: errorMessage ?? "尝试切换筛选条件或在设置中添加扫描目录。"
            )
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: videoColumns, spacing: 22) {
                    ForEach(videos) { video in
                        VideoPosterCard(
                            video: video,
                            landscape: true,
                            onOpenDetail: { navPath.append(video.id) },
                            onEditTags: { tagEditVideo = video },
                            onRequestTrash: { trashVideoCandidate = video }
                        )
                        .onAppear {
                            if video.id == videos.last?.id && videoHasMore && !isLoadingMore {
                                Task { await loadMoreVideos() }
                            }
                        }
                    }
                }
                .padding(24)

                if isLoadingMore {
                    ProgressView()
                        .tint(CinemaTheme.amber)
                        .padding(.bottom, 24)
                }
            }
        }
    }

    // MARK: - Photos Grid

    @ViewBuilder
    private var photosContent: some View {
        if isLoading && images.isEmpty {
            Spacer()
            ProgressView("正在加载照片…").tint(CinemaTheme.amber)
            Spacer()
        } else if images.isEmpty {
            CinemaEmptyState(
                icon: "photo.on.rectangle.angled",
                title: "当前筛选下暂无照片",
                message: errorMessage ?? "前往「设置 → 片库」添加照片目录后即可浏览。"
            )
            Spacer()
        } else {
            ScrollView {
                LazyVGrid(columns: photoColumns, spacing: 14) {
                    ForEach(Array(images.enumerated()), id: \.element.id) { idx, photo in
                        PhotoTileView(photo: photo)
                            .onTapGesture { activePhotoIndex = idx }
                            .contextMenu {
                                Button { activePhotoIndex = idx } label: {
                                    Label("查看大图", systemImage: "eye")
                                }
                                Button {
                                    Task {
                                        try? await appState.api.patchImage(id: photo.id, favorite: !photo.isFavorite)
                                        await reloadCurrentTab(silent: true)
                                    }
                                } label: {
                                    Label(photo.isFavorite ? "取消收藏" : "收藏", systemImage: photo.isFavorite ? "heart.slash" : "heart")
                                }
                                Button {
                                    Task {
                                        try? await appState.api.rotateImage(id: photo.id, degrees: 90)
                                        await appState.api.imageCache.clear()
                                        await reloadCurrentTab(silent: true)
                                    }
                                } label: {
                                    Label("顺时针旋转 90°", systemImage: "rotate.right")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    trashImageCandidate = photo
                                } label: {
                                    Label("移入废纸篓…", systemImage: "trash")
                                }
                            }
                            .onAppear {
                                if photo.id == images.last?.id && imageHasMore && !isLoadingMore {
                                    Task { await loadMoreImages() }
                                }
                            }
                    }
                }
                .padding(24)

                if isLoadingMore {
                    ProgressView().tint(CinemaTheme.amber).padding(.bottom, 24)
                }
            }
        }
    }

    // MARK: - Queries

    private func consumePendingNavigation() {
        if let id = appState.pendingVideoDetailID {
            appState.pendingVideoDetailID = nil
            navPath.append(id)
        }
        if let tagID = appState.pendingLibraryTagID {
            appState.pendingLibraryTagID = nil
            selectedTagID = tagID
        }
    }

    private func loadTags() async {
        allTags = (try? await appState.api.fetchTags()) ?? []
    }

    private func reloadCurrentTab(silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { isLoading = false }
        errorMessage = nil

        if mediaTab == .videos {
            do {
                let res = try await appState.api.queryVideos(
                    keyword: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
                    smartView: videoFilter.smartViewValue,
                    tagIDs: selectedTagID.map { [$0] } ?? [],
                    sortMode: sortOption.rawValue,
                    cursor: nil,
                    limit: 60
                )
                videos = res.videos
                videoTotal = res.total
                videoCursor = res.nextCursor
                videoHasMore = res.hasMore
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            do {
                let imgSort: String = switch sortOption {
                case .addedDesc, .recentPlayed: "added_desc"
                case .ratingDesc: "rating_desc"
                case .durationDesc: "size_desc"
                case .nameAsc: "name_asc"
                }
                let res = try await appState.api.queryImages(
                    keyword: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
                    favoriteOnly: photoFavoritesOnly,
                    tagIDs: selectedTagID.map { [$0] } ?? [],
                    sortMode: imgSort,
                    cursor: nil,
                    limit: 80
                )
                images = res.images
                imageCursor = res.nextCursor
                imageHasMore = res.hasMore
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadMoreVideos() async {
        guard let cursor = videoCursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let res = try? await appState.api.queryVideos(
            keyword: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
            smartView: videoFilter.smartViewValue,
            tagIDs: selectedTagID.map { [$0] } ?? [],
            sortMode: sortOption.rawValue,
            cursor: cursor,
            limit: 60
        ) {
            let existing = Set(videos.map(\.id))
            videos.append(contentsOf: res.videos.filter { !existing.contains($0.id) })
            videoCursor = res.nextCursor
            videoHasMore = res.hasMore
        }
    }

    private func loadMoreImages() async {
        guard let cursor = imageCursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let res = try? await appState.api.queryImages(
            keyword: searchText.trimmingCharacters(in: .whitespacesAndNewlines),
            favoriteOnly: photoFavoritesOnly,
            tagIDs: selectedTagID.map { [$0] } ?? [],
            sortMode: "added_desc",
            cursor: cursor,
            limit: 80
        ) {
            let existing = Set(images.map(\.id))
            images.append(contentsOf: res.images.filter { !existing.contains($0.id) })
            imageCursor = res.nextCursor
            imageHasMore = res.hasMore
        }
    }

    private func trashVideo(_ video: VideoCard, deleteFile: Bool) {
        trashVideoCandidate = nil
        Task {
            do {
                try await appState.api.trashVideo(id: video.id, deleteFile: deleteFile)
                videos.removeAll { $0.id == video.id }
                videoTotal = max(0, videoTotal - 1)
                appState.showToast(deleteFile ? "已移入废纸篓" : "已从片库移除记录")
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func trashImage(_ image: ImageCard, deleteFile: Bool) {
        trashImageCandidate = nil
        Task {
            do {
                try await appState.api.trashImage(id: image.id, deleteFile: deleteFile)
                images.removeAll { $0.id == image.id }
                appState.showToast(deleteFile ? "照片已移入废纸篓" : "已移除照片记录")
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

private struct PhotoTileView: View {
    let photo: ImageCard
    @State private var hovered = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteAsyncImage(path: photo.thumbPath, contentMode: .fill) {
                CinemaTheme.surfaceElevated
            }
            .aspectRatio(1.0, contentMode: .fill)
            .clipped()

            if photo.isFavorite {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "heart.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(CinemaTheme.crimson)
                            .padding(5)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .padding(7)
                    Spacer()
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                .stroke(hovered ? CinemaTheme.amberBorder : CinemaTheme.hairline, lineWidth: hovered ? 1.3 : 1)
        )
        .scaleEffect(hovered ? 1.02 : 1.0)
        .animation(.easeOut(duration: 0.14), value: hovered)
        .onHover { hovered = $0 }
    }
}
