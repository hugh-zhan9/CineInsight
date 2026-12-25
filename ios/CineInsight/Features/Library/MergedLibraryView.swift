import SwiftUI

/// Merged-mode Library Hub combining Videos, Photos, People, Collections, and Photo Map
/// across all active Mac sessions in `MacFleet`.
struct MergedLibraryView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router

    // MARK: - Top Segment
    @State private var segment: LibraryView.Segment = .videos

    // MARK: - Merged Taxonomy (D2)
    @State private var mergedTags: [MergedEntity] = []
    @State private var mergedPeopleFilterList: [MergedEntity] = []
    @State private var taxonomyGeneration: UInt64 = 0
    @State private var taxonomyTask: Task<Void, Never>?

    // MARK: - Videos State
    @State private var videoSearchText: String = ""
    @State private var lastSubmittedVideoSearch: String = ""
    @State private var isGridLayout: Bool = true
    @State private var smartView: LibraryView.VideoSmartView = .all
    @State private var sortOption: LibraryView.VideoSortOption = .addedDesc
    @State private var minRating: Double = 0
    @State private var selectedTagKeys: Set<String> = []
    @State private var selectedPersonKey: String?
    @State private var unresolvedTagFilters: [MergedEntity] = []
    @State private var unresolvedPersonFilter: MergedEntity?
    @State private var collapseVersions: Bool = true

    @State private var videoPager = MergedPager<VideoCard>()
    @State private var ownedVideos: [Owned<VideoCard>] = []
    @State private var videosTotal: Int = 0
    @State private var videosHasMore: Bool = false
    @State private var videoFailedMacIDs: [String] = []
    @State private var isLoadingVideos: Bool = false
    @State private var videoError: String?
    @State private var videoGeneration: UInt64 = 0
    @State private var videoLoadTask: Task<Void, Never>?
    @State private var videoSearchTask: Task<Void, Never>?

    @State private var showFilterSheet: Bool = false
    @State private var savedViews: [Owned<SavedViewItem>] = []
    @State private var savedViewsFailed = false
    @State private var savedViewsGeneration: UInt64 = 0
    @State private var showMainMacDialog = false
    @State private var showMainMacPINSheet = false
    @State private var showSaveViewAlert: Bool = false
    @State private var newViewName: String = ""

    @State private var randomExcludeIDsByMac: [String: [Int]] = [:]
    @State private var pickedRandomVideo: Owned<VideoCard>?
    @State private var isPickingRandom: Bool = false

    // MARK: - Photos State
    @State private var photosFavoritesOnly: Bool = false
    @State private var photoSort: LibraryView.PhotoSortOption = .takenDesc
    @State private var selectedPhotoTagKey: String?
    @State private var photoPager = MergedPager<ImageCard>()
    @State private var ownedPhotos: [Owned<ImageCard>] = []
    @State private var photosHasMore: Bool = false
    @State private var photoFailedMacIDs: [String] = []
    @State private var isLoadingPhotos: Bool = false
    @State private var photoGeneration: UInt64 = 0
    @State private var photoLoadTask: Task<Void, Never>?
    @State private var photoViewerPresentation: PhotoViewerPresentation?

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let macID: String
        let images: [ImageCard]
        let initialIndex: Int
    }

    // MARK: - People State
    @State private var peopleSearch: String = ""
    @State private var lastSubmittedPeopleSearch: String = ""
    @State private var peopleSort: LibraryView.PeopleSortOption = .count
    @State private var mergedPeople: [MergedEntity] = []
    @State private var isLoadingPeople: Bool = false
    @State private var peopleGeneration: UInt64 = 0
    @State private var peopleLoadTask: Task<Void, Never>?
    @State private var peopleSearchTask: Task<Void, Never>?

    // MARK: - Collections State
    @State private var collectionsSearch: String = ""
    @State private var lastSubmittedCollectionsSearch: String = ""
    @State private var mergedCollections: [MergedEntity] = []
    @State private var isLoadingCollections: Bool = false
    @State private var collectionsGeneration: UInt64 = 0
    @State private var collectionsLoadTask: Task<Void, Never>?
    @State private var collectionsSearchTask: Task<Void, Never>?

    private var activeFilterCount: Int {
        var count = 0
        if minRating > 0 { count += 1 }
        if !selectedTagKeys.isEmpty || !unresolvedTagFilters.isEmpty {
            count += selectedTagKeys.count + unresolvedTagFilters.count
        }
        if selectedPersonKey != nil || unresolvedPersonFilter != nil { count += 1 }
        if sortOption != .addedDesc { count += 1 }
        if !collapseVersions { count += 1 }
        return count
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                topSegmentBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                Divider().overlay(CinemaTheme.hairline)

                if !fleet.visibleMergedStatusIssues.isEmpty {
                    MergedStatusBanner()
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                }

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
                        MergedPhotoMapView()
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
            await initialLoad()
        }
        .onChange(of: router.pendingLibrarySegment) { _, _ in
            Task { await handlePendingFiltersUpdate() }
        }
        .onChange(of: router.pendingLibraryTagID) { _, _ in
            Task { await handlePendingFiltersUpdate() }
        }
        .onChange(of: router.pendingLibrarySmartView) { _, _ in
            Task { await handlePendingFiltersUpdate() }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            ownedVideos.removeAll { router.isVideoDeleted($0.item.id, macID: $0.macID) }
            ownedPhotos.removeAll { router.isImageDeleted($0.item.id, macID: $0.macID) }
            scheduleRefreshActiveSegment()
        }
        .onChange(of: segment) { _, newSeg in
            ensureSegmentLoaded(newSeg)
        }
        .onChange(of: fleet.pairedMacs.map(\.macID)) { _, _ in
            scheduleTaxonomyLoad()
            Task { await loadSavedViews() }
            scheduleRefreshActiveSegment()
        }
        .onChange(of: fleet.mainMacID) { _, _ in
            Task { await loadSavedViews() }
        }
        .onChange(of: fleet.mergedStatusIssues.map(\.macID)) { oldIDs, newIDs in
            guard !Set(oldIDs).subtracting(newIDs).isEmpty else { return }
            scheduleTaxonomyLoad()
            Task { await loadSavedViews() }
            scheduleRefreshActiveSegment()
        }
        .sheet(isPresented: $showFilterSheet) {
            MergedLibraryFilterSheet(
                sortOption: $sortOption,
                minRating: $minRating,
                selectedTagKeys: $selectedTagKeys,
                selectedPersonKey: $selectedPersonKey,
                collapseVersions: $collapseVersions,
                tags: mergedTags,
                people: mergedPeopleFilterList,
                onApply: {
                    unresolvedTagFilters.removeAll()
                    unresolvedPersonFilter = nil
                    scheduleVideoReset()
                },
                onClearAll: {
                    clearVideoFiltersAndReload()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $pickedRandomVideo) { owned in
            MergedRandomPickSpotlightSheet(
                owned: owned,
                onPlay: {
                    pickedRandomVideo = nil
                    router.playVideo(owned.item, macID: owned.macID)
                },
                onOpenDetail: {
                    pickedRandomVideo = nil
                    router.openVideo(owned.item.id, macID: owned.macID)
                },
                onReroll: {
                    Task { await pickRandom(mode: "balanced") }
                }
            )
            .macSession(owned.macID)
            .presentationDetents([.height(340)])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $photoViewerPresentation) { presentation in
            PhotoViewerSheet(
                images: presentation.images,
                initialIndex: presentation.initialIndex,
                onImagesChanged: { updated in
                    syncPhotoViewerUpdates(updated, forMacID: presentation.macID)
                }
            )
            .macSession(presentation.macID)
        }
        .confirmationDialog("主 Mac 暂不可用", isPresented: $showMainMacDialog, titleVisibility: .visible) {
            let locked = fleet.mainSession?.api.pinRequired == true
            let candidates = fleet.availableMainMacCandidates
            if locked {
                Button("输入 PIN 解锁") {
                    showMainMacPINSheet = true
                }
            }
            ForEach(candidates, id: \.macID) { mac in
                let macName = fleet.displayName(for: mac.macID) ?? "Mac"
                Button("将「\(macName)」设为主 Mac 并保存") {
                    fleet.setMainMac(mac.macID)
                    router.showToast("已将「\(macName)」设为主 Mac")
                    showSaveViewAlert = true
                }
            }
            if !locked, candidates.isEmpty, let mainMacID = fleet.mainMacID {
                Button("重试连接") {
                    Task {
                        await fleet.probeMac(mainMacID)
                        if !fleet.isMainMacUnavailable { showSaveViewAlert = true }
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            let name = fleet.mainMacID.flatMap { fleet.displayName(for: $0) } ?? "Mac"
            Text("保存筛选视图需写入主 Mac「\(name)」，\(fleet.mainSession?.api.pinRequired == true ? "请先解锁 PIN" : "当前离线")。")
        }
        .sheet(isPresented: $showMainMacPINSheet) {
            if let mainMacID = fleet.mainMacID {
                PINLockView(showsCloseButton: true) {
                    showMainMacPINSheet = false
                    if !fleet.isMainMacUnavailable { showSaveViewAlert = true }
                }
                .macSession(mainMacID)
            }
        }
        .alert("保存当前筛选视图", isPresented: $showSaveViewAlert) {
            TextField("视图名称", text: $newViewName)
            Button("保存") {
                Task { await saveCurrentView() }
            }
            Button("取消", role: .cancel) { newViewName = "" }
        } message: {
            Text("将当前搜索词、排序、标签和智能视图保存到主 Mac 快捷视图。")
        }
    }

    // MARK: - Top Segmented Bar

    private var topSegmentBar: some View {
        HStack(spacing: 4) {
            ForEach(LibraryView.Segment.allCases) { item in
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
                        videoSearchTask?.cancel()
                        lastSubmittedVideoSearch = videoSearchText
                        scheduleVideoReset()
                    }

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

                    savedViewsMenu
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LibraryView.VideoSmartView.allCases) { view in
                            let active = smartView == view
                            Button {
                                smartView = view
                                scheduleVideoReset()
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
                MergedQueryFailureBanner(failedMacIDs: videoFailedMacIDs) {
                    scheduleVideoReset()
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)

                if isLoadingVideos && ownedVideos.isEmpty {
                    videoSkeletonGrid
                } else if let videoError, ownedVideos.isEmpty {
                    CinemaEmptyState(
                        icon: "exclamationmark.triangle",
                        title: "无法加载视频列表",
                        message: videoError,
                        actionTitle: "重试"
                    ) {
                        scheduleVideoReset()
                    }
                } else if ownedVideos.isEmpty {
                    CinemaEmptyState(
                        icon: "film.stack",
                        title: "没有找到匹配的影片",
                        message: "试试调整关键词、标签或清除筛选条件。",
                        actionTitle: "重置筛选"
                    ) {
                        clearVideoFiltersAndReload()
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
                                ForEach(ownedVideos) { owned in
                                    CinemaPosterCard(video: owned.item, originMacID: owned.macID) {
                                        router.openVideo(owned.item.id, macID: owned.macID)
                                    }
                                    .macSession(owned.macID)
                                    .onAppear {
                                        if owned.key == ownedVideos.last?.key {
                                            scheduleVideoLoadMore()
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(ownedVideos) { owned in
                                    detailedVideoRow(owned)
                                        .macSession(owned.macID)
                                        .onAppear {
                                            if owned.key == ownedVideos.last?.key {
                                                scheduleVideoLoadMore()
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        if isLoadingVideos && !ownedVideos.isEmpty {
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
                fleet.probeOfflineActiveMacs()
                await performVideoReset()
            }
        }
        .onChange(of: videoSearchText) { _, newValue in
            guard newValue != lastSubmittedVideoSearch else { return }
            videoSearchTask?.cancel()
            let task = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled, newValue == videoSearchText else { return }
                lastSubmittedVideoSearch = newValue
                scheduleVideoReset()
            }
            videoSearchTask = task
        }
    }

    private var savedViewsMenu: some View {
        Menu {
            Button {
                if fleet.isMainMacUnavailable {
                    showMainMacDialog = true
                } else {
                    showSaveViewAlert = true
                }
            } label: {
                Label("保存当前筛选为视图", systemImage: "plus.square.on.square")
            }

            if savedViewsFailed {
                Button("重试加载快捷视图") { Task { await loadSavedViews() } }
            }
            if !savedViews.isEmpty {
                Divider()
                let multipleMacs = Set(savedViews.map(\.macID)).count > 1
                ForEach(savedViews) { view in
                    let name = fleet.displayName(for: view.macID) ?? "Mac"
                    Menu(multipleMacs ? "\(view.item.name) · \(name)" : view.item.name) {
                        Button("应用此视图") {
                            Task { await applySavedView(view) }
                        }
                        Button("删除视图", role: .destructive) {
                            Task { await deleteSavedView(view) }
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

    private func detailedVideoRow(_ owned: Owned<VideoCard>) -> some View {
        let video = owned.item
        return HStack(spacing: 12) {
            Button {
                router.openVideo(video.id, macID: owned.macID)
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
                            MacOriginBadge(macID: owned.macID)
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
                router.playVideo(video, macID: owned.macID)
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
                            schedulePhotoReset()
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
                            schedulePhotoReset()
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
                            ForEach(LibraryView.PhotoSortOption.allCases) { opt in
                                Button {
                                    photoSort = opt
                                    schedulePhotoReset()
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

                if !mergedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if selectedPhotoTagKey != nil {
                                Button("清除标签") {
                                    selectedPhotoTagKey = nil
                                    schedulePhotoReset()
                                }
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.amber)
                                .padding(.horizontal, 8)
                            }
                            ForEach(mergedTags.prefix(20)) { tag in
                                let active = selectedPhotoTagKey == tag.id
                                Button {
                                    selectedPhotoTagKey = active ? nil : tag.id
                                    schedulePhotoReset()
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
                MergedQueryFailureBanner(failedMacIDs: photoFailedMacIDs) {
                    schedulePhotoReset()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                if isLoadingPhotos && ownedPhotos.isEmpty {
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
                } else if ownedPhotos.isEmpty {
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
                        ForEach(ownedPhotos) { owned in
                            let img = owned.item
                            Button {
                                openPhotoViewer(for: owned)
                            } label: {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        PinnedAsyncImage(
                                            path: router.versionedImagePath(img.effectiveThumbPath, imageID: img.id, macID: owned.macID),
                                            contentMode: .fill
                                        )
                                        .rotationEffect(.degrees(Double(router.imageRotation(for: img.id, macID: owned.macID))))
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if img.isFavorite {
                                            Image(systemName: "heart.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(CinemaTheme.crimson)
                                                .padding(5)
                                        }
                                    }
                                    .overlay(alignment: .bottomLeading) {
                                        MacOriginBadge(macID: owned.macID)
                                            .padding(4)
                                    }
                                    .clipped()
                            }
                            .buttonStyle(.plain)
                            .macSession(owned.macID)
                            .onAppear {
                                if owned.key == ownedPhotos.last?.key {
                                    schedulePhotoLoadMore()
                                }
                            }
                        }
                    }
                    .padding(.bottom, 28)

                    if isLoadingPhotos {
                        HStack {
                            Spacer()
                            ProgressView().tint(CinemaTheme.amber)
                            Spacer()
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
            .refreshable {
                fleet.probeOfflineActiveMacs()
                await performPhotoReset()
            }
        }
    }

    // MARK: - 3. People Tab

    private var peopleTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                searchField(placeholder: "搜索人物姓名或别名…", text: $peopleSearch) {
                    peopleSearchTask?.cancel()
                    lastSubmittedPeopleSearch = peopleSearch
                    scheduleLoadPeople()
                }

                Button {
                    peopleSort = peopleSort == .count ? .name : .count
                    scheduleLoadPeople()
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
                if isLoadingPeople && mergedPeople.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if mergedPeople.isEmpty {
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
                        ForEach(mergedPeople) { person in
                            Button {
                                router.openMergedPerson(person)
                            } label: {
                                VStack(spacing: 8) {
                                    PinnedAsyncImage(path: person.representativeThumbPath, contentMode: .fill) {
                                        ZStack {
                                            CinemaTheme.surfaceElevated
                                            Image(systemName: "person.fill")
                                                .font(.system(size: 26, weight: .light))
                                                .foregroundStyle(CinemaTheme.inkMuted)
                                        }
                                    }
                                    .macSession(person.representativeMacID)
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
                fleet.probeOfflineActiveMacs()
                await performLoadPeople()
            }
        }
        .onChange(of: peopleSearch) { _, newValue in
            guard newValue != lastSubmittedPeopleSearch else { return }
            peopleSearchTask?.cancel()
            let task = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, newValue == peopleSearch else { return }
                lastSubmittedPeopleSearch = newValue
                scheduleLoadPeople()
            }
            peopleSearchTask = task
        }
    }

    // MARK: - 4. Collections Tab

    private var collectionsTab: some View {
        VStack(spacing: 0) {
            searchField(placeholder: "搜索作品集名称…", text: $collectionsSearch) {
                collectionsSearchTask?.cancel()
                lastSubmittedCollectionsSearch = collectionsSearch
                scheduleLoadCollections()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                if isLoadingCollections && mergedCollections.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if mergedCollections.isEmpty {
                    CinemaEmptyState(
                        icon: "rectangle.stack",
                        title: "暂无作品集",
                        message: "在 Mac 端整理作品集后即可在此查看进度与连播。"
                    )
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach(mergedCollections) { col in
                            Button {
                                router.openMergedCollection(col)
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
                fleet.probeOfflineActiveMacs()
                await performLoadCollections()
            }
        }
        .onChange(of: collectionsSearch) { _, newValue in
            guard newValue != lastSubmittedCollectionsSearch else { return }
            collectionsSearchTask?.cancel()
            let task = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, newValue == collectionsSearch else { return }
                lastSubmittedCollectionsSearch = newValue
                scheduleLoadCollections()
            }
            collectionsSearchTask = task
        }
    }

    private func collectionCard(_ col: MergedEntity) -> some View {
        HStack(spacing: 14) {
            PinnedAsyncImage(path: col.representativeThumbPath, contentMode: .fill) {
                ZStack {
                    CinemaTheme.surfaceElevated
                    Image(systemName: "rectangle.stack.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            .macSession(col.representativeMacID)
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

                if !col.subtitle.isEmpty {
                    Text(col.subtitle)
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

    // MARK: - Cold Start & Pending Deep Filters

    private func initialLoad() async {
        let hasPendingTag = router.pendingLibraryTagID != nil
        consumeImmediatePendingSegmentAndSmartView()

        if hasPendingTag {
            async let viewsTask: () = loadSavedViews()
            await performTaxonomyLoad()
            _ = await viewsTask
            _ = consumePendingTagFilter()
            await performActiveSegmentLoad()
        } else {
            async let taxTask: () = performTaxonomyLoad()
            async let viewsTask: () = loadSavedViews()
            async let segTask: () = performActiveSegmentLoad()
            _ = await (taxTask, viewsTask, segTask)
        }
    }

    private func handlePendingFiltersUpdate() async {
        var needsVideoReload = consumeImmediatePendingSegmentAndSmartView()
        if router.pendingLibraryTagID != nil {
            if mergedTags.isEmpty {
                await performTaxonomyLoad()
            }
            if consumePendingTagFilter() {
                needsVideoReload = true
            }
        }
        if needsVideoReload {
            scheduleVideoReset()
        }
    }

    @discardableResult
    private func consumeImmediatePendingSegmentAndSmartView() -> Bool {
        var changed = false
        if let seg = router.pendingLibrarySegment, let target = LibraryView.Segment(rawValue: seg) {
            segment = target
            router.pendingLibrarySegment = nil
        }
        if let smart = router.pendingLibrarySmartView {
            if let mapped = LibraryView.VideoSmartView(rawValue: smart) {
                smartView = mapped
            } else if smart == "favorite" {
                smartView = .favorite
            }
            router.pendingLibrarySmartView = nil
            changed = true
        }
        return changed
    }

    @discardableResult
    private func consumePendingTagFilter() -> Bool {
        guard let tagID = router.pendingLibraryTagID else { return false }
        let sourceMacID = router.pendingLibraryTagMacID ?? fleet.currentMacID ?? ""
        router.pendingLibraryTagID = nil
        router.pendingLibraryTagMacID = nil

        unresolvedTagFilters.removeAll()
        if !sourceMacID.isEmpty,
           let matched = MergedTaxonomy.entity(forMacID: sourceMacID, entityID: tagID, in: mergedTags) {
            selectedTagKeys = [matched.id]
        } else if let fallback = mergedTags.first(where: { $0.members.values.contains(tagID) }) {
            selectedTagKeys = [fallback.id]
        } else if !sourceMacID.isEmpty {
            selectedTagKeys = []
            unresolvedTagFilters = [MergedTaxonomy.unresolvedEntity(macID: sourceMacID, entityID: tagID, kind: "tag")]
        } else {
            selectedTagKeys = []
        }
        return true
    }

    private func performActiveSegmentLoad() async {
        switch segment {
        case .videos: await performVideoReset()
        case .photos: await performPhotoReset()
        case .people: await performLoadPeople()
        case .collections: await performLoadCollections()
        case .map: break
        }
    }

    private func scheduleRefreshActiveSegment() {
        switch segment {
        case .videos: scheduleVideoReset()
        case .photos: schedulePhotoReset()
        case .people: scheduleLoadPeople()
        case .collections: scheduleLoadCollections()
        case .map: break
        }
    }

    private func ensureSegmentLoaded(_ seg: LibraryView.Segment) {
        switch seg {
        case .videos:
            if ownedVideos.isEmpty && !isLoadingVideos { scheduleVideoReset() }
        case .photos:
            if ownedPhotos.isEmpty && !isLoadingPhotos { schedulePhotoReset() }
        case .people:
            if mergedPeople.isEmpty && !isLoadingPeople { scheduleLoadPeople() }
        case .collections:
            if mergedCollections.isEmpty && !isLoadingCollections { scheduleLoadCollections() }
        case .map:
            break
        }
    }

    // MARK: - Taxonomy Loading (D2)

    private func scheduleTaxonomyLoad() {
        taxonomyTask?.cancel()
        taxonomyGeneration &+= 1
        let gen = taxonomyGeneration
        let task = Task { @MainActor in
            await loadTaxonomy(generation: gen)
        }
        taxonomyTask = task
    }

    private func performTaxonomyLoad() async {
        taxonomyTask?.cancel()
        taxonomyGeneration &+= 1
        let gen = taxonomyGeneration
        let task = Task { @MainActor in
            await loadTaxonomy(generation: gen)
        }
        taxonomyTask = task
        await task.value
    }

    private func loadTaxonomy(generation gen: UInt64) async {
        defer {
            if taxonomyGeneration == gen {
                taxonomyTask = nil
            }
        }
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if taxonomyGeneration == gen {
                mergedTags = []
                mergedPeopleFilterList = []
            }
            return
        }

        let results: [(Int, String, [MediaTag]?, [PersonItem]?)] = await withTaskGroup(
            of: (Int, String, [MediaTag]?, [PersonItem]?).self
        ) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let api = session.api
                group.addTask { @MainActor in
                    guard !Task.isCancelled else { return (idx, macID, nil, nil) }
                    async let tags = try? api.fetchTags()
                    async let ppl = try? api.fetchPeople(limit: 200)
                    return await (idx, macID, tags, ppl)
                }
            }
            var collected: [(Int, String, [MediaTag]?, [PersonItem]?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard taxonomyGeneration == gen, !Task.isCancelled else { return }

        let perMacTags: [(macID: String, items: [MediaTag])] = results.compactMap { _, macID, tags, _ in
            guard let tags else { return nil }
            return (macID, tags)
        }
        let perMacPeople: [(macID: String, items: [PersonItem])] = results.compactMap { _, macID, _, ppl in
            guard let ppl else { return nil }
            return (macID, ppl)
        }

        if !perMacTags.isEmpty || sessions.allSatisfy({ !$0.api.isConnected }) {
            mergedTags = MergedTaxonomy.mergeTags(perMacTags)
        }
        if !perMacPeople.isEmpty || sessions.allSatisfy({ !$0.api.isConnected }) {
            mergedPeopleFilterList = MergedTaxonomy.mergePeople(perMacPeople, sort: "count")
        }
    }

    // MARK: - Saved Views

    private func loadSavedViews() async {
        savedViewsGeneration &+= 1
        let gen = savedViewsGeneration
        let mainID = fleet.mainMacID
        let sessions = fleet.queryableActiveSessions.sorted {
            $0.macID == mainID && $1.macID != mainID
        }
        let viewsByMac = await withTaskGroup(of: (String, [SavedViewItem]?).self) { group in
            for session in sessions {
                let api = session.api
                group.addTask { (api.macID, try? await api.fetchViews().items) }
            }
            var byMac: [String: [SavedViewItem]] = [:]
            for await (id, items) in group { byMac[id] = items }
            return byMac
        }
        guard gen == savedViewsGeneration, !Task.isCancelled else { return }
        savedViewsFailed = viewsByMac.count < sessions.count
        savedViews = sessions.compactMap { session in
            viewsByMac[session.macID]?.map { Owned(macID: session.macID, item: $0) }
        }.flatMap { $0 }
    }

    private func saveCurrentView() async {
        let name = newViewName.trimmingCharacters(in: .whitespacesAndNewlines)
        newViewName = ""
        guard !name.isEmpty else { return }
        guard let mainSession = fleet.mainSession else {
            router.showToast("未找到主 Mac 会话", isError: true)
            return
        }

        let mainMacID = mainSession.macID
        let selectedTags = activeSelectedTags
        let translatedTagIDs = selectedTags.compactMap { $0.members[mainMacID] }
        let omittedTags = selectedTags.count - translatedTagIDs.count

        let selectedPerson = activeSelectedPerson
        let translatedPersonID = selectedPerson?.members[mainMacID]
        let omittedPerson = (selectedPerson != nil && translatedPersonID == nil)

        let req = buildVideoQueryRequest(
            tagIDs: translatedTagIDs.isEmpty ? nil : translatedTagIDs.sorted(),
            personID: translatedPersonID
        )
        do {
            try await mainSession.api.saveView(name: name, filter: req)
            await loadSavedViews()
            if omittedTags > 0 || omittedPerson {
                router.showToast("已保存到主 Mac（部分仅在其他 Mac 存在的筛选未包含）")
            } else {
                router.showToast("已保存视图「\(name)」")
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteSavedView(_ owned: Owned<SavedViewItem>) async {
        guard let api = fleet.session(for: owned.macID)?.api else {
            router.showToast("该视图所属的 Mac 已移除", isError: true)
            return
        }
        do {
            try await api.deleteView(id: owned.item.id)
            savedViews.removeAll { $0.id == owned.id }
            router.showToast("已删除保存视图")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func applySavedView(_ owned: Owned<SavedViewItem>) async {
        if mergedTags.isEmpty || mergedPeopleFilterList.isEmpty {
            await performTaxonomyLoad()
        }

        let f = owned.item.filter
        videoSearchTask?.cancel()
        videoSearchText = f.query ?? ""
        lastSubmittedVideoSearch = videoSearchText

        if let s = f.sort, let opt = LibraryView.VideoSortOption(rawValue: s) {
            sortOption = opt
        } else {
            sortOption = .addedDesc
        }

        var nextTagKeys = Set<String>()
        var nextUnresolvedTags: [MergedEntity] = []
        for tagID in f.tagIDs ?? [] {
            if let matched = MergedTaxonomy.entity(forMacID: owned.macID, entityID: tagID, in: mergedTags) {
                nextTagKeys.insert(matched.id)
            } else {
                nextUnresolvedTags.append(MergedTaxonomy.unresolvedEntity(macID: owned.macID, entityID: tagID, kind: "tag"))
            }
        }
        selectedTagKeys = nextTagKeys
        unresolvedTagFilters = nextUnresolvedTags

        if let personID = f.personID {
            if let matched = MergedTaxonomy.entity(forMacID: owned.macID, entityID: personID, in: mergedPeopleFilterList) {
                selectedPersonKey = matched.id
                unresolvedPersonFilter = nil
            } else {
                selectedPersonKey = nil
                unresolvedPersonFilter = MergedTaxonomy.unresolvedEntity(macID: owned.macID, entityID: personID, kind: "person")
            }
        } else {
            selectedPersonKey = nil
            unresolvedPersonFilter = nil
        }

        minRating = f.minRating ?? 0
        if f.favorite == true {
            smartView = .favorite
        } else if f.resumable == true {
            smartView = .continueWatching
        } else if let watched = f.watched, let mapped = LibraryView.VideoSmartView(rawValue: watched) {
            smartView = mapped
        } else {
            smartView = .all
        }

        scheduleVideoReset()
    }

    // MARK: - Video Query & Paging

    private var activeSelectedTags: [MergedEntity] {
        mergedTags.filter { selectedTagKeys.contains($0.id) } + unresolvedTagFilters
    }

    private var activeSelectedPerson: MergedEntity? {
        if let key = selectedPersonKey, let matched = mergedPeopleFilterList.first(where: { $0.id == key }) {
            return matched
        }
        return unresolvedPersonFilter
    }

    private func effectiveVideoSortMode() -> String {
        switch smartView {
        case .recentPlayed:
            return "recent_played"
        case .recentAdded:
            return "added_desc"
        default:
            return sortOption.rawValue
        }
    }

    private func buildVideoQueryRequest(
        tagIDs: [Int]?,
        personID: Int?,
        cursor: String? = nil,
        offset: Int? = nil
    ) -> VideoQueryRequest {
        var req = VideoQueryRequest(
            query: videoSearchText.isEmpty ? nil : videoSearchText,
            sort: sortOption.rawValue,
            tagIDs: tagIDs,
            personID: personID,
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

    private func clearVideoFiltersAndReload() {
        videoSearchTask?.cancel()
        smartView = .all
        sortOption = .addedDesc
        minRating = 0
        selectedTagKeys.removeAll()
        selectedPersonKey = nil
        unresolvedTagFilters.removeAll()
        unresolvedPersonFilter = nil
        collapseVersions = true
        videoSearchText = ""
        lastSubmittedVideoSearch = ""
        scheduleVideoReset()
    }

    private func scheduleVideoReset() {
        videoLoadTask?.cancel()
        videoGeneration &+= 1
        let gen = videoGeneration
        let task = Task { @MainActor in
            await resetAndLoadVideos(generation: gen)
        }
        videoLoadTask = task
    }

    private func performVideoReset() async {
        videoLoadTask?.cancel()
        videoGeneration &+= 1
        let gen = videoGeneration
        let task = Task { @MainActor in
            await resetAndLoadVideos(generation: gen)
        }
        videoLoadTask = task
        await task.value
    }

    private func resetAndLoadVideos(generation gen: UInt64) async {
        isLoadingVideos = true
        videosHasMore = false
        videoFailedMacIDs = []
        videoError = nil
        defer {
            if videoGeneration == gen {
                isLoadingVideos = false
                videoLoadTask = nil
            }
        }

        let sessions = fleet.queryableActiveSessions
        let selectedTags = activeSelectedTags
        let selectedPerson = activeSelectedPerson

        let sources: [MergedPager<VideoCard>.Source] = sessions.compactMap { session in
            guard let translated = MergedTaxonomy.translateFilter(
                for: session.macID,
                selectedTags: selectedTags,
                selectedPerson: selectedPerson
            ) else {
                return nil
            }
            let api = session.api
            let baseReq = buildVideoQueryRequest(tagIDs: translated.tagIDs, personID: translated.personID)
            return MergedPager<VideoCard>.Source(macID: session.macID) { cursor in
                var req = baseReq
                req.cursor = cursor
                req.offset = cursor == nil ? 0 : nil
                let res = try await api.queryVideos(req)
                let hasMore = res.hasMore && !(res.nextCursor ?? "").isEmpty
                return MergedPage(items: res.items, nextCursor: res.nextCursor, hasMore: hasMore, total: res.total)
            }
        }

        let strategy = MergedComparators.video(sortMode: effectiveVideoSortMode())
        videoPager.reset(sources: sources, strategy: strategy)

        let page = await videoPager.nextPage(limit: 42)
        guard videoGeneration == gen, !Task.isCancelled else { return }

        ownedVideos = page.filter { !router.isVideoDeleted($0.item.id, macID: $0.macID) }
        videosTotal = videoPager.total
        videosHasMore = videoPager.hasMore
        videoFailedMacIDs = videoPager.failedMacIDs
        if videoPager.allFailed && ownedVideos.isEmpty {
            videoError = "所有已配对 Mac 暂时无法连接，请检查网络或 PIN 解锁状态。"
        }
    }

    private func scheduleVideoLoadMore() {
        guard videosHasMore, !isLoadingVideos else { return }
        let gen = videoGeneration
        isLoadingVideos = true
        let task = Task { @MainActor in
            defer {
                if videoGeneration == gen {
                    isLoadingVideos = false
                    videoLoadTask = nil
                }
            }
            let page = await videoPager.nextPage(limit: 42)
            guard videoGeneration == gen, !Task.isCancelled else { return }
            var existing = Set(ownedVideos.map(\.key))
            let fresh = page.filter {
                !router.isVideoDeleted($0.item.id, macID: $0.macID) && existing.insert($0.key).inserted
            }
            ownedVideos.append(contentsOf: fresh)
            videosTotal = videoPager.total
            videosHasMore = videoPager.hasMore
            videoFailedMacIDs = videoPager.failedMacIDs
        }
        videoLoadTask = task
    }

    // MARK: - Random Pick (Weighted Across Participating Macs)

    private func pickRandom(mode: String, playImmediately: Bool = false) async {
        let sessions = fleet.queryableActiveSessions
        let selectedTags = activeSelectedTags
        let selectedPerson = activeSelectedPerson

        let candidates: [(session: MacSession, filter: TranslatedMacFilter, weight: Int)] = sessions.compactMap { session in
            guard let translated = MergedTaxonomy.translateFilter(
                for: session.macID,
                selectedTags: selectedTags,
                selectedPerson: selectedPerson
            ) else {
                return nil
            }
            let w = max(0, videoPager.sourceTotals[session.macID] ?? 1)
            return (session, translated, w)
        }

        guard !candidates.isEmpty else {
            router.showToast("当前筛选范围没有可随机的影片", isError: true)
            return
        }

        isPickingRandom = true
        defer { isPickingRandom = false }

        // Build weighted trial order: prefer Macs with higher total; fall back to others if one fails or returns empty.
        var remaining = candidates
        while !remaining.isEmpty {
            let totalWeight = remaining.reduce(0) { $0 + max(1, $1.weight) }
            var roll = Int.random(in: 0..<totalWeight)
            var pickedIdx = 0
            for (idx, item) in remaining.enumerated() {
                roll -= max(1, item.weight)
                if roll < 0 {
                    pickedIdx = idx
                    break
                }
            }
            let target = remaining.remove(at: pickedIdx)
            let macID = target.session.macID
            let req = RandomVideoRequest(
                mode: mode,
                excludeIDs: randomExcludeIDsByMac[macID] ?? [],
                tagIDs: target.filter.tagIDs,
                personID: target.filter.personID,
                unwatchedOnly: mode == "unwatched" ? true : nil,
                limit: 1
            )
            do {
                let res = try await target.session.api.pickRandomVideo(req)
                if let video = res.item ?? res.items.first {
                    var excludes = randomExcludeIDsByMac[macID] ?? []
                    excludes.append(video.id)
                    if excludes.count > 40 {
                        excludes.removeFirst(excludes.count - 40)
                    }
                    randomExcludeIDsByMac[macID] = excludes

                    if playImmediately {
                        router.showToast("随机命中：\(video.effectiveTitle)")
                        router.playVideo(video, macID: macID)
                    } else {
                        pickedRandomVideo = Owned(macID: macID, item: video)
                    }
                    return
                }
            } catch {
                continue
            }
        }
        router.showToast("当前筛选范围没有可随机的影片", isError: true)
    }

    // MARK: - Photos Query & Paging

    private func schedulePhotoReset() {
        photoLoadTask?.cancel()
        photoGeneration &+= 1
        let gen = photoGeneration
        let task = Task { @MainActor in
            await resetAndLoadPhotos(generation: gen)
        }
        photoLoadTask = task
    }

    private func performPhotoReset() async {
        photoLoadTask?.cancel()
        photoGeneration &+= 1
        let gen = photoGeneration
        let task = Task { @MainActor in
            await resetAndLoadPhotos(generation: gen)
        }
        photoLoadTask = task
        await task.value
    }

    private func resetAndLoadPhotos(generation gen: UInt64) async {
        isLoadingPhotos = true
        photosHasMore = false
        photoFailedMacIDs = []
        defer {
            if photoGeneration == gen {
                isLoadingPhotos = false
                photoLoadTask = nil
            }
        }

        let sessions = fleet.queryableActiveSessions
        let selectedPhotoTags: [MergedEntity] = selectedPhotoTagKey.flatMap { key in
            mergedTags.first(where: { $0.id == key }).map { [$0] }
        } ?? []

        let favoriteFlag: Bool? = photosFavoritesOnly ? true : nil
        let sortRaw = photoSort.rawValue

        let sources: [MergedPager<ImageCard>.Source] = sessions.compactMap { session in
            guard let translated = MergedTaxonomy.translateFilter(
                for: session.macID,
                selectedTags: selectedPhotoTags
            ) else {
                return nil
            }
            let api = session.api
            let tagIDs = translated.tagIDs
            return MergedPager<ImageCard>.Source(macID: session.macID) { cursor in
                let req = ImageQueryRequest(
                    sort: sortRaw,
                    favorite: favoriteFlag,
                    tagIDs: tagIDs,
                    cursor: cursor,
                    offset: nil,
                    limit: 60
                )
                let res = try await api.queryImages(req)
                let hasMore = res.hasMore && !(res.nextCursor ?? "").isEmpty
                return MergedPage(items: res.items, nextCursor: res.nextCursor, hasMore: hasMore, total: res.total)
            }
        }

        photoPager.reset(sources: sources, strategy: MergedComparators.image(sortMode: sortRaw))
        let page = await photoPager.nextPage(limit: 60)
        guard photoGeneration == gen, !Task.isCancelled else { return }

        ownedPhotos = page.filter { !router.isImageDeleted($0.item.id, macID: $0.macID) }
        photosHasMore = photoPager.hasMore
        photoFailedMacIDs = photoPager.failedMacIDs
    }

    private func schedulePhotoLoadMore() {
        guard photosHasMore, !isLoadingPhotos else { return }
        let gen = photoGeneration
        isLoadingPhotos = true
        let task = Task { @MainActor in
            defer {
                if photoGeneration == gen {
                    isLoadingPhotos = false
                    photoLoadTask = nil
                }
            }
            let page = await photoPager.nextPage(limit: 60)
            guard photoGeneration == gen, !Task.isCancelled else { return }
            var existing = Set(ownedPhotos.map(\.key))
            let fresh = page.filter {
                !router.isImageDeleted($0.item.id, macID: $0.macID) && existing.insert($0.key).inserted
            }
            ownedPhotos.append(contentsOf: fresh)
            photosHasMore = photoPager.hasMore
            photoFailedMacIDs = photoPager.failedMacIDs
        }
        photoLoadTask = task
    }

    private func openPhotoViewer(for target: Owned<ImageCard>) {
        let sameMac = ownedPhotos.filter { $0.macID == target.macID }.map(\.item)
        let idx = sameMac.firstIndex(where: { $0.id == target.item.id }) ?? 0
        photoViewerPresentation = PhotoViewerPresentation(macID: target.macID, images: sameMac, initialIndex: idx)
    }

    private func syncPhotoViewerUpdates(_ updated: [ImageCard], forMacID macID: String) {
        let byID = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        ownedPhotos = ownedPhotos.compactMap { entry in
            guard entry.macID == macID else { return entry }
            guard let refreshed = byID[entry.item.id] else { return nil }
            return Owned(macID: macID, item: refreshed)
        }
    }

    // MARK: - People Loading

    private func scheduleLoadPeople() {
        peopleLoadTask?.cancel()
        peopleGeneration &+= 1
        let gen = peopleGeneration
        let task = Task { @MainActor in
            await loadPeople(generation: gen)
        }
        peopleLoadTask = task
    }

    private func performLoadPeople() async {
        peopleLoadTask?.cancel()
        peopleGeneration &+= 1
        let gen = peopleGeneration
        let task = Task { @MainActor in
            await loadPeople(generation: gen)
        }
        peopleLoadTask = task
        await task.value
    }

    private func loadPeople(generation gen: UInt64) async {
        isLoadingPeople = true
        defer {
            if peopleGeneration == gen {
                isLoadingPeople = false
                peopleLoadTask = nil
            }
        }

        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if peopleGeneration == gen { mergedPeople = [] }
            return
        }

        let query = peopleSearch
        let sortRaw = peopleSort.rawValue

        let results: [(Int, String, [PersonItem]?)] = await withTaskGroup(of: (Int, String, [PersonItem]?).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let api = session.api
                group.addTask { @MainActor in
                    guard !Task.isCancelled else { return (idx, macID, nil) }
                    let items = try? await api.fetchPeople(query: query, sort: sortRaw, limit: 150)
                    return (idx, macID, items)
                }
            }
            var collected: [(Int, String, [PersonItem]?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard peopleGeneration == gen, !Task.isCancelled else { return }

        let perMac: [(macID: String, items: [PersonItem])] = results.compactMap { _, macID, items in
            guard let items else { return nil }
            return (macID, items)
        }
        mergedPeople = MergedTaxonomy.mergePeople(perMac, sort: sortRaw)
    }

    // MARK: - Collections Loading

    private func scheduleLoadCollections() {
        collectionsLoadTask?.cancel()
        collectionsGeneration &+= 1
        let gen = collectionsGeneration
        let task = Task { @MainActor in
            await loadCollections(generation: gen)
        }
        collectionsLoadTask = task
    }

    private func performLoadCollections() async {
        collectionsLoadTask?.cancel()
        collectionsGeneration &+= 1
        let gen = collectionsGeneration
        let task = Task { @MainActor in
            await loadCollections(generation: gen)
        }
        collectionsLoadTask = task
        await task.value
    }

    private func loadCollections(generation gen: UInt64) async {
        isLoadingCollections = true
        defer {
            if collectionsGeneration == gen {
                isLoadingCollections = false
                collectionsLoadTask = nil
            }
        }

        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if collectionsGeneration == gen { mergedCollections = [] }
            return
        }

        let query = collectionsSearch

        let results: [(Int, String, [CollectionItem]?)] = await withTaskGroup(of: (Int, String, [CollectionItem]?).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let api = session.api
                group.addTask { @MainActor in
                    guard !Task.isCancelled else { return (idx, macID, nil) }
                    let items = try? await api.fetchCollections(query: query, limit: 150)
                    return (idx, macID, items)
                }
            }
            var collected: [(Int, String, [CollectionItem]?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard collectionsGeneration == gen, !Task.isCancelled else { return }

        let perMac: [(macID: String, items: [CollectionItem])] = results.compactMap { _, macID, items in
            guard let items else { return nil }
            return (macID, items)
        }
        mergedCollections = MergedTaxonomy.mergeCollections(perMac)
    }
}

// MARK: - Per-Query Partial Failure Banner

/// Light banner for Macs whose current query failed (e.g. HTTP 5xx / decode error)
/// when not already covered by `MergedStatusBanner` (offline / PIN required).
struct MergedQueryFailureBanner: View {
    let failedMacIDs: [String]
    let onRetry: () -> Void

    @Environment(MacFleet.self) private var fleet
    @State private var dismissedMacIDs: Set<String> = []

    var body: some View {
        let coveredByFleet = Set(fleet.mergedStatusIssues.map(\.macID))
        let queryFailedIDs = failedMacIDs.filter { !coveredByFleet.contains($0) && !dismissedMacIDs.contains($0) }
        Group {
            if !queryFailedIDs.isEmpty {
                VStack(spacing: 8) {
                    ForEach(queryFailedIDs, id: \.self) { macID in
                        let name = fleet.displayName(for: macID) ?? macID
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(CinemaTheme.amberBright)

                            Text("\(name) 的结果加载失败")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(2)

                            Spacer(minLength: 6)

                            Button {
                                dismissedMacIDs.remove(macID)
                                onRetry()
                            } label: {
                                Text("重试")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(CinemaTheme.surfaceElevated)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    _ = dismissedMacIDs.insert(macID)
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("关闭提示")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.amber.opacity(0.11))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                                .stroke(CinemaTheme.amber.opacity(0.35), lineWidth: 1)
                        )
                    }
                }
            }
        }
        .onChange(of: failedMacIDs) { _, newIDs in
            dismissedMacIDs.formIntersection(newIDs)
        }
    }
}

// MARK: - Merged Filter Sheet

private struct MergedLibraryFilterSheet: View {
    @Binding var sortOption: LibraryView.VideoSortOption
    @Binding var minRating: Double
    @Binding var selectedTagKeys: Set<String>
    @Binding var selectedPersonKey: String?
    @Binding var collapseVersions: Bool
    let tags: [MergedEntity]
    let people: [MergedEntity]
    let onApply: () -> Void
    let onClearAll: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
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

                    if !tags.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("标签多选")
                                    .font(CinemaTheme.cardTitle(14))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                Spacer()
                                if !selectedTagKeys.isEmpty {
                                    Button("清空已选 (\(selectedTagKeys.count))") {
                                        selectedTagKeys.removeAll()
                                    }
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.amber)
                                }
                            }

                            CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                                ForEach(tags) { tag in
                                    let active = selectedTagKeys.contains(tag.id)
                                    Button {
                                        if active {
                                            selectedTagKeys.remove(tag.id)
                                        } else {
                                            selectedTagKeys.insert(tag.id)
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

                    if !people.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("按人物筛选")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    Button {
                                        selectedPersonKey = nil
                                    } label: {
                                        Text("全部人物")
                                            .font(.system(size: 12, weight: .semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .cinemaPill(active: selectedPersonKey == nil)
                                    }
                                    .buttonStyle(.plain)

                                    ForEach(people.prefix(30)) { person in
                                        let active = selectedPersonKey == person.id
                                        Button {
                                            selectedPersonKey = active ? nil : person.id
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

// MARK: - Merged Random Pick Spotlight Sheet

private struct MergedRandomPickSpotlightSheet: View {
    let owned: Owned<VideoCard>
    let onPlay: () -> Void
    let onOpenDetail: () -> Void
    let onReroll: () -> Void

    var body: some View {
        let video = owned.item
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
                    HStack(spacing: 6) {
                        Text("手气不错命中")
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.amber)
                        MacOriginBadge(macID: owned.macID)
                    }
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
