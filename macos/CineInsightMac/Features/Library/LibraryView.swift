import AppKit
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
    var lockedMediaTab: LibraryMediaTab = .videos

    @Environment(AppState.self) private var appState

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

    @State private var tagEditVideo: VideoCard?
    @State private var trashVideoCandidate: VideoCard?
    @State private var trashImageCandidate: ImageCard?
    @State private var activePhotoIndex: Int?
    @State private var searchDebounceTask: Task<Void, Never>?
    @State private var selection = LibrarySelectionState()
    @State private var keyMonitor: Any?

    private var mediaTab: LibraryMediaTab { lockedMediaTab }
    private var canUseVideoMultiSelect: Bool {
        mediaTab == .videos && appState.api.capabilities.videoEdit
    }

    private let videoColumns = [GridItem(.adaptive(minimum: 224, maximum: 290), spacing: 20)]
    private let photoColumns = [GridItem(.adaptive(minimum: 184, maximum: 240), spacing: 14)]

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                filterBar
                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

                if mediaTab == .videos {
                    videosContent
                } else {
                    photosContent
                }
            }
        }
        .task(id: lockedMediaTab) {
            selection.exitSelectionMode()
            consumePendingNavigation()
            await loadTags()
            await reloadCurrentTab()
        }
        .onAppear {
            installSelectionKeyMonitor()
        }
        .onDisappear {
            removeSelectionKeyMonitor()
        }
        .onChange(of: videoFilter) { _, _ in
            selection.exitSelectionMode()
            Task { await reloadCurrentTab() }
        }
        .onChange(of: photoFavoritesOnly) { _, _ in Task { await reloadCurrentTab() } }
        .onChange(of: selectedTagID) { _, _ in
            selection.exitSelectionMode()
            Task { await reloadCurrentTab() }
        }
        .onChange(of: sortOption) { _, _ in
            selection.exitSelectionMode()
            Task { await reloadCurrentTab() }
        }
        .onChange(of: searchText) { _, _ in
            selection.exitSelectionMode()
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
        .onChange(of: appState.api.capabilities.videoEdit) { _, enabled in
            if !enabled {
                selection.exitSelectionMode()
            }
        }
        .onChange(of: appState.pendingVideoDetailID) { _, newID in
            if let newID {
                appState.pendingVideoDetailID = nil
                appState.openVideoDetail(videoID: newID)
            }
        }
        .onChange(of: appState.pendingLibraryTagID) { _, tagID in
            if let tagID {
                appState.pendingLibraryTagID = nil
                selectedTagID = tagID
            }
        }
        .onChange(of: appState.pendingLibraryFilter) { _, filter in
            if let filter {
                appState.pendingLibraryFilter = nil
                videoFilter = filter
            }
        }
        .onChange(of: appState.activeProfile.id) { _, _ in
            selection.exitSelectionMode()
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

    // MARK: - Filter & Inline Search Bar

    private var filterBar: some View {
        HStack(spacing: 10) {
            if mediaTab == .videos {
                ForEach(VideoFilterPill.allCases) { pill in
                    Button {
                        videoFilter = pill
                    } label: {
                        Text(pill.rawValue)
                            .font(.system(size: 12.5, weight: videoFilter == pill ? .semibold : .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .cinemaPill(active: videoFilter == pill)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Button {
                    photoFavoritesOnly = false
                } label: {
                    Text("全部图片")
                        .font(.system(size: 12.5, weight: !photoFavoritesOnly ? .semibold : .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .cinemaPill(active: !photoFavoritesOnly)
                }
                .buttonStyle(.plain)

                Button {
                    photoFavoritesOnly = true
                } label: {
                    Text("收藏")
                        .font(.system(size: 12.5, weight: photoFavoritesOnly ? .semibold : .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .cinemaPill(active: photoFavoritesOnly)
                }
                .buttonStyle(.plain)
            }

            if let name = selectedTagName {
                HStack(spacing: 4) {
                    Text("# \(name)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CinemaTheme.coralBright)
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
                .background(CinemaTheme.coral.opacity(0.14))
                .clipShape(Capsule())
            }

            Spacer(minLength: 12)

            // Inline Search Box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkMuted)
                TextField(mediaTab == .videos ? "搜索影片、标签…" : "搜索图片名称…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .frame(width: 210, height: 30)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(Capsule())

            // Tag filter menu (Videos)
            if mediaTab == .videos {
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
                    HStack(spacing: 4) {
                        Image(systemName: selectedTagID == nil ? "tag" : "tag.fill")
                            .font(.system(size: 11))
                        Text(selectedTagName ?? "标签")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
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
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 10.5))
                    Text(sortOption.label)
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(CinemaTheme.inkSecondary)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if canUseVideoMultiSelect {
                StudioPillButton(
                    title: selection.isSelecting ? "完成" : "选择",
                    active: selection.isSelecting
                ) {
                    selection.toggleSelectionMode()
                }
            }

            if appState.activeProfile.isLocal {
                Button {
                    appState.promptAndAddLocalDirectory(kind: mediaTab == .videos ? "video" : "image")
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .frame(width: 30, height: 30)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(mediaTab == .videos ? "添加影片扫描目录" : "添加图片扫描目录")
            }

            Text(mediaTab == .videos ? "\(videoTotal) 部" : "\(images.count) 张")
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 12)
        .background(CinemaTheme.canvas)
    }

    // MARK: - Videos Grid

    @ViewBuilder
    private var videosContent: some View {
        if isLoading && videos.isEmpty {
            Spacer()
            ProgressView("正在加载影片…")
            Spacer()
        } else if videos.isEmpty {
            CinemaEmptyState(
                icon: "film",
                title: searchText.isEmpty ? "片库暂无影片" : "未找到匹配的影片",
                message: errorMessage ?? "",
                actionTitle: appState.activeProfile.isLocal ? "添加影片目录" : nil
            ) {
                appState.promptAndAddLocalDirectory(kind: "video")
            }
            Spacer()
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVGrid(columns: videoColumns, spacing: 22) {
                        ForEach(videos) { video in
                            VideoPosterCard(
                                video: video,
                                landscape: true,
                                isSelectionMode: canUseVideoMultiSelect && selection.isSelecting,
                                isSelected: canUseVideoMultiSelect && selection.selectedIDs.contains(video.id),
                                onSelectClick: canUseVideoMultiSelect ? { modifier in
                                    let orderedIDs = videos.map(\.id)
                                    let handled = selection.handleCardClick(
                                        videoID: video.id,
                                        orderedIDs: orderedIDs,
                                        modifier: modifier
                                    )
                                    if !handled {
                                        appState.openVideoDetail(videoID: video.id)
                                    }
                                } : nil,
                                onOpenDetail: { appState.openVideoDetail(videoID: video.id) },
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
                            .tint(CinemaTheme.coral)
                            .padding(.bottom, 24)
                    }
                }

                if canUseVideoMultiSelect && selection.isSelecting {
                    multiSelectActionBar
                }
            }
        }
    }

    private var multiSelectActionBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])

            HStack(spacing: 12) {
                Text("已选 \(selection.count) 部")
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)

                if let limitNotice = selection.limitNoticeText {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(limitNotice)
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                } else if selection.count < LibrarySelectionState.minBatchCount {
                    Text("至少选择 2 部")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Spacer(minLength: 12)

                StudioPillButton(
                    title: "合并…",
                    isDisabled: !selection.canMerge
                ) {
                    launchBatchStudio(kind: .merge)
                }
                .help(selection.mergeDisabledReason ?? "合并所选视频")

                StudioPillButton(
                    title: "去片头片尾…",
                    isDisabled: !selection.canTrimIntro
                ) {
                    launchBatchStudio(kind: .trimIntro)
                }
                .help(selection.trimIntroDisabledReason ?? "整季批量去片头片尾")

                StudioPillButton(title: "取消") {
                    selection.exitSelectionMode()
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
            .background(CinemaTheme.surface, ignoresSafeAreaEdges: [])
        }
    }

    private func launchBatchStudio(kind: StudioEditorKind) {
        let orderedIDs = selection.orderedSelectedIDs(matching: videos.map(\.id))
        guard orderedIDs.count >= LibrarySelectionState.minBatchCount else { return }
        let title: String
        if let firstVideo = videos.first(where: { $0.id == orderedIDs.first }) {
            let suffix = kind == .merge ? " 等 \(orderedIDs.count) 段" : " 等 \(orderedIDs.count) 集"
            title = "\(firstVideo.effectiveTitle)\(suffix)"
        } else {
            title = StudioCopy.kindLabel(kind.apiKind)
        }
        selection.exitSelectionMode()
        appState.openStudioEditor(kind: kind, videoIDs: orderedIDs, title: title)
    }

    private func installSelectionKeyMonitor() {
        removeSelectionKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let hasOverlayOrSheet =
                appState.activeDetailVideoID != nil ||
                appState.activeStudioEditor != nil ||
                appState.activePlayer != nil ||
                appState.hdPickerLongVideo != nil ||
                appState.showQuickSearchSheet ||
                appState.showAuthSheet ||
                tagEditVideo != nil ||
                trashVideoCandidate != nil

            let eventWindow = event.window
            let responder = eventWindow?.firstResponder ?? NSApp.keyWindow?.firstResponder
            let isTextInputFocused = (responder is NSTextView || responder is NSTextField)

            guard LibrarySelectionShortcutGuard.shouldHandle(
                canUseMultiSelect: canUseVideoMultiSelect,
                hasActiveOverlayOrSheet: hasOverlayOrSheet,
                eventWindowIdentifier: eventWindow?.identifier?.rawValue,
                mainWindowIdentifier: AppDelegate.mainWindowID,
                windowHasAttachedSheet: eventWindow?.attachedSheet != nil,
                isTextInputFocused: isTextInputFocused
            ) else {
                return event
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 && flags.isEmpty && selection.isSelecting {
                selection.exitSelectionMode()
                return nil
            }
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "a" && !videos.isEmpty {
                selection.selectAll(orderedIDs: videos.map(\.id))
                return nil
            }
            return event
        }
    }

    private func removeSelectionKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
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
                title: searchText.isEmpty ? "图库暂无图片" : "未找到匹配的图片",
                message: errorMessage ?? "",
                actionTitle: appState.activeProfile.isLocal ? "添加图片目录" : nil
            ) {
                appState.promptAndAddLocalDirectory(kind: "image")
            }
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
            appState.openVideoDetail(videoID: id)
        }
        if let tagID = appState.pendingLibraryTagID {
            appState.pendingLibraryTagID = nil
            selectedTagID = tagID
        }
        if let filter = appState.pendingLibraryFilter {
            appState.pendingLibraryFilter = nil
            videoFilter = filter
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
                if silent {
                    selection.preserveAcrossRefresh(loadedIDs: videos.map(\.id))
                }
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
            selection.preserveAcrossRefresh(loadedIDs: videos.map(\.id))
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
                selection.removeVideo(id: video.id)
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
            Color.clear
                .aspectRatio(1.0, contentMode: .fit)
                .overlay {
                    RemoteAsyncImage(path: photo.thumbPath, contentMode: .fill) {
                        CinemaTheme.surfaceElevated
                    }
                }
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
