import SwiftUI

@MainActor
private func loadRepresentativeHeader<Detail: Sendable>(
    _ entity: MergedEntity,
    sessions: [MacSession],
    fetch: @escaping @Sendable (APIClient, Int) async throws -> Detail
) async -> (String, Detail)? {
    let candidates = sessions.compactMap { session in
        entity.members[session.macID].map { (api: session.api, id: $0) }
    }.sorted {
        $0.api.macID == entity.representativeMacID && $1.api.macID != entity.representativeMacID
    }
    return await withTaskGroup(of: (Int, Detail?).self) { group in
        for (index, candidate) in candidates.enumerated() {
            group.addTask { (index, try? await fetch(candidate.api, candidate.id)) }
        }
        var pending = Set(candidates.indices)
        var bestIndex = candidates.count
        var best: (String, Detail)?
        for await (index, detail) in group {
            pending.remove(index)
            if let detail, index < bestIndex {
                best = (candidates[index].api.macID, detail)
                bestIndex = index
            }
            if !pending.contains(where: { $0 < bestIndex }) {
                group.cancelAll()
                break
            }
        }
        return best
    }
}

// MARK: - Merged Person Detail View

/// Merged-mode Person Detail: header metadata is loaded from the Mac with the most works
/// for this person, while videos and images are paginated across all Macs owning this name.
struct MergedPersonDetailView: View {
    let entity: MergedEntity

    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let macID: String
        let images: [ImageCard]
        let initialIndex: Int
    }

    @State private var headerDetail: PersonDetailResponse?
    @State private var headerMacID: String
    @State private var isLoadingHeader: Bool = true
    @State private var selectedTab: Int = 0

    @State private var videoPager = MergedPager<VideoCard>()
    @State private var ownedVideos: [Owned<VideoCard>] = []
    @State private var videosTotal: Int = 0
    @State private var videosHasMore: Bool = false
    @State private var videoFailedMacIDs: [String] = []
    @State private var isLoadingVideos: Bool = false

    @State private var imagePager = MergedPager<ImageCard>()
    @State private var ownedImages: [Owned<ImageCard>] = []
    @State private var imagesTotal: Int = 0
    @State private var imagesHasMore: Bool = false
    @State private var imageFailedMacIDs: [String] = []
    @State private var isLoadingImages: Bool = false

    @State private var loadGeneration: UInt64 = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var loadMoreTask: Task<Void, Never>?
    @State private var viewerPresentation: PhotoViewerPresentation?

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    init(entity: MergedEntity) {
        self.entity = entity
        _headerMacID = State(initialValue: entity.representativeMacID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !fleet.visibleMergedStatusIssues.isEmpty {
                    MergedStatusBanner()
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                if isLoadingHeader && headerDetail == nil && ownedVideos.isEmpty && ownedImages.isEmpty {
                    VStack(spacing: 16) {
                        CinemaShimmerBox()
                            .frame(width: 112, height: 112)
                            .clipShape(Circle())
                        CinemaShimmerBox()
                            .frame(height: 22)
                            .padding(.horizontal, 80)
                        CinemaShimmerBox()
                            .frame(height: 180)
                            .padding(.horizontal, 16)
                    }
                    .padding(.top, 24)
                } else {
                    portraitHeader

                    if let tags = headerDetail?.tags, !tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(tags) { tag in
                                    CinemaTagChip(tag: tag, onTap: {
                                        router.openLibraryFiltered(tagID: tag.id, tagMacID: headerMacID, segment: 0)
                                    })
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    segmentBar

                    if selectedTab == 0 {
                        MergedQueryFailureBanner(failedMacIDs: videoFailedMacIDs) {
                            scheduleFullReload()
                        }
                        .padding(.horizontal, 16)

                        if isLoadingVideos && ownedVideos.isEmpty {
                            ProgressView().tint(CinemaTheme.amber)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                        } else if ownedVideos.isEmpty {
                            CinemaEmptyState(
                                icon: "film",
                                title: "暂无关联视频",
                                message: "该人物名下还没有已关联的影片记录。"
                            )
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(ownedVideos) { owned in
                                    CinemaPosterCard(video: owned.item, originMacID: owned.macID) {
                                        router.openVideo(owned.item.id, macID: owned.macID)
                                    }
                                    .macSession(owned.macID)
                                    .onAppear {
                                        if owned.key == ownedVideos.last?.key {
                                            scheduleLoadMoreVideos()
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)

                            if isLoadingVideos {
                                ProgressView().tint(CinemaTheme.amber)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                        }
                    } else {
                        MergedQueryFailureBanner(failedMacIDs: imageFailedMacIDs) {
                            scheduleFullReload()
                        }
                        .padding(.horizontal, 16)

                        if isLoadingImages && ownedImages.isEmpty {
                            ProgressView().tint(CinemaTheme.amber)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
                        } else if ownedImages.isEmpty {
                            CinemaEmptyState(
                                icon: "photo.on.rectangle",
                                title: "暂无关联图片",
                                message: "该人物名下还没有已关联的照片或剧照。"
                            )
                        } else {
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(ownedImages) { owned in
                                    let image = owned.item
                                    Button {
                                        openPhotoViewer(for: owned)
                                    } label: {
                                        Color.clear
                                            .aspectRatio(1, contentMode: .fit)
                                            .overlay {
                                                PinnedAsyncImage(
                                                    path: router.versionedImagePath(image.effectiveThumbPath, imageID: image.id, macID: owned.macID),
                                                    contentMode: .fill
                                                )
                                                .rotationEffect(.degrees(Double(router.imageRotation(for: image.id, macID: owned.macID))))
                                            }
                                            .overlay(alignment: .bottomLeading) {
                                                MacOriginBadge(macID: owned.macID)
                                                    .padding(4)
                                            }
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .macSession(owned.macID)
                                    .onAppear {
                                        if owned.key == ownedImages.last?.key {
                                            scheduleLoadMoreImages()
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, 16)

                            if isLoadingImages {
                                ProgressView().tint(CinemaTheme.amber)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 32)
        }
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .navigationTitle(headerDetail?.person.name ?? entity.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: entity.id) {
            scheduleFullReload()
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab == 1 && ownedImages.isEmpty && imagesHasMore && !isLoadingImages {
                scheduleLoadMoreImages()
            }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            ownedVideos.removeAll { router.isVideoDeleted($0.item.id, macID: $0.macID) }
            ownedImages.removeAll { router.isImageDeleted($0.item.id, macID: $0.macID) }
            scheduleFullReload()
        }
        .onChange(of: fleet.mergedStatusIssues.map(\.macID)) { oldIDs, newIDs in
            if !Set(oldIDs).subtracting(newIDs).isEmpty {
                scheduleFullReload()
            }
        }
        .refreshable {
            fleet.probeOfflineActiveMacs()
            await performFullReload()
        }
        .fullScreenCover(item: $viewerPresentation) { presentation in
            PhotoViewerSheet(images: presentation.images, initialIndex: presentation.initialIndex) { updated in
                syncViewerUpdates(updated, forMacID: presentation.macID)
            }
            .macSession(presentation.macID)
        }
    }

    private var portraitHeader: some View {
        let person = headerDetail?.person
        let displayName = (person?.name.isEmpty == false ? person?.name : nil) ?? entity.name
        let displayAlias = (person?.alias.isEmpty == false ? person?.alias : nil) ?? entity.subtitle
        let displayBio = person?.bio ?? ""
        let avatarPath: String = {
            if let p = person {
                return p.avatarPath.isEmpty ? "/api/ios/v1/thumb/person/\(p.id)" : p.avatarPath
            }
            return entity.representativeThumbPath
        }()
        let totalVideoCount = max(entity.videoCount, videosTotal, ownedVideos.count)
        let totalImageCount = max(entity.imageCount, imagesTotal, ownedImages.count)

        return ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [CinemaTheme.surfaceElevated, CinemaTheme.canvas],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 14) {
                PinnedAsyncImage(path: avatarPath, contentMode: .fill) {
                    ZStack {
                        CinemaTheme.surfaceElevated
                        Image(systemName: "person.fill")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                }
                .macSession(headerMacID)
                .frame(width: 112, height: 112)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(CinemaTheme.amberGradient, lineWidth: 2)
                )
                .shadow(color: CinemaTheme.amber.opacity(0.2), radius: 18, y: 6)

                VStack(spacing: 4) {
                    Text(displayName)
                        .font(CinemaTheme.heroTitle(24))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .multilineTextAlignment(.center)

                    if !displayAlias.isEmpty {
                        Text(displayAlias)
                            .font(CinemaTheme.caption(12.5))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                }

                HStack(spacing: 10) {
                    statPill(icon: "film", value: "\(totalVideoCount) 部影片")
                    statPill(icon: "photo", value: "\(totalImageCount) 张图片")
                }

                if !displayBio.isEmpty {
                    Text(displayBio)
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 24)
                }
            }
            .padding(.top, 18)
            .padding(.bottom, 12)
        }
    }

    private func statPill(icon: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(CinemaTheme.amber)
            Text(value)
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.inkPrimary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(CinemaTheme.surface)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
    }

    private var segmentBar: some View {
        HStack(spacing: 8) {
            segmentButton(title: "作品海报墙 (\(max(videosTotal, ownedVideos.count)))", index: 0)
            segmentButton(title: "关联图片 (\(max(imagesTotal, ownedImages.count)))", index: 1)
        }
        .padding(.horizontal, 16)
    }

    private func segmentButton(title: String, index: Int) -> some View {
        let active = selectedTab == index
        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                selectedTab = index
            }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .cinemaPill(active: active)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loading

    private func scheduleFullReload() {
        loadTask?.cancel()
        loadMoreTask?.cancel()
        loadGeneration &+= 1
        let gen = loadGeneration
        let task = Task { @MainActor in
            await loadAll(generation: gen)
        }
        loadTask = task
    }

    private func performFullReload() async {
        loadTask?.cancel()
        loadMoreTask?.cancel()
        loadGeneration &+= 1
        let gen = loadGeneration
        let task = Task { @MainActor in
            await loadAll(generation: gen)
        }
        loadTask = task
        await task.value
    }

    private func loadAll(generation gen: UInt64) async {
        isLoadingHeader = true
        isLoadingVideos = true
        isLoadingImages = true
        videosHasMore = false
        imagesHasMore = false
        videoFailedMacIDs = []
        imageFailedMacIDs = []
        defer {
            if loadGeneration == gen {
                isLoadingHeader = false
                isLoadingVideos = false
                isLoadingImages = false
                loadTask = nil
            }
        }

        let sessions = fleet.queryableActiveSessions
        let videoSources: [MergedPager<VideoCard>.Source] = sessions.compactMap { session in
            guard let personID = entity.members[session.macID] else { return nil }
            let api = session.api
            return MergedPager<VideoCard>.Source(macID: session.macID) { cursor in
                let req = VideoQueryRequest(
                    sort: "added_desc",
                    personID: personID,
                    cursor: cursor,
                    offset: cursor == nil ? 0 : nil,
                    limit: 42
                )
                let res = try await api.queryVideos(req)
                let hasMore = res.hasMore && !(res.nextCursor ?? "").isEmpty
                return MergedPage(items: res.items, nextCursor: res.nextCursor, hasMore: hasMore, total: res.total)
            }
        }

        let imageSources: [MergedPager<ImageCard>.Source] = sessions.compactMap { session in
            guard let personID = entity.members[session.macID] else { return nil }
            let api = session.api
            return MergedPager<ImageCard>.Source(macID: session.macID) { cursor in
                let req = ImageQueryRequest(
                    sort: "taken_desc",
                    personID: personID,
                    cursor: cursor,
                    offset: nil,
                    limit: 60
                )
                let res = try await api.queryImages(req)
                let hasMore = res.hasMore && !(res.nextCursor ?? "").isEmpty
                return MergedPage(items: res.items, nextCursor: res.nextCursor, hasMore: hasMore, total: res.total)
            }
        }

        videoPager.reset(sources: videoSources, strategy: MergedComparators.video(sortMode: "added_desc"))
        imagePager.reset(sources: imageSources, strategy: MergedComparators.image(sortMode: "taken_desc"))

        async let fetchedHeader: (String, PersonDetailResponse)? = loadRepresentativeHeader(entity, sessions: sessions) {
            try await $0.fetchPersonDetail(id: $1)
        }
        async let firstVideos = videoPager.nextPage(limit: 42)
        async let firstImages = imagePager.nextPage(limit: 60)

        let (resolvedHeader, videosPage, imagesPage) = await (fetchedHeader, firstVideos, firstImages)
        guard loadGeneration == gen, !Task.isCancelled else { return }

        if let (macID, detail) = resolvedHeader {
            headerMacID = macID
            headerDetail = detail
        }

        ownedVideos = videosPage.filter { !router.isVideoDeleted($0.item.id, macID: $0.macID) }
        videosTotal = videoPager.total
        videosHasMore = videoPager.hasMore
        videoFailedMacIDs = videoPager.failedMacIDs

        ownedImages = imagesPage.filter { !router.isImageDeleted($0.item.id, macID: $0.macID) }
        imagesTotal = imagePager.total
        imagesHasMore = imagePager.hasMore
        imageFailedMacIDs = imagePager.failedMacIDs
    }

    private func scheduleLoadMoreVideos() {
        guard videosHasMore, !isLoadingVideos else { return }
        let gen = loadGeneration
        isLoadingVideos = true
        let task = Task { @MainActor in
            defer {
                if loadGeneration == gen {
                    isLoadingVideos = false
                    loadMoreTask = nil
                }
            }
            let page = await videoPager.nextPage(limit: 42)
            guard loadGeneration == gen, !Task.isCancelled else { return }
            var existing = Set(ownedVideos.map(\.key))
            let fresh = page.filter {
                !router.isVideoDeleted($0.item.id, macID: $0.macID) && existing.insert($0.key).inserted
            }
            ownedVideos.append(contentsOf: fresh)
            videosTotal = videoPager.total
            videosHasMore = videoPager.hasMore
            videoFailedMacIDs = videoPager.failedMacIDs
        }
        loadMoreTask = task
    }

    private func scheduleLoadMoreImages() {
        guard imagesHasMore, !isLoadingImages else { return }
        let gen = loadGeneration
        isLoadingImages = true
        let task = Task { @MainActor in
            defer {
                if loadGeneration == gen {
                    isLoadingImages = false
                    loadMoreTask = nil
                }
            }
            let page = await imagePager.nextPage(limit: 60)
            guard loadGeneration == gen, !Task.isCancelled else { return }
            var existing = Set(ownedImages.map(\.key))
            let fresh = page.filter {
                !router.isImageDeleted($0.item.id, macID: $0.macID) && existing.insert($0.key).inserted
            }
            ownedImages.append(contentsOf: fresh)
            imagesTotal = imagePager.total
            imagesHasMore = imagePager.hasMore
            imageFailedMacIDs = imagePager.failedMacIDs
        }
        loadMoreTask = task
    }

    private func openPhotoViewer(for target: Owned<ImageCard>) {
        let sameMac = ownedImages.filter { $0.macID == target.macID }.map(\.item)
        let idx = sameMac.firstIndex(where: { $0.id == target.item.id }) ?? 0
        viewerPresentation = PhotoViewerPresentation(macID: target.macID, images: sameMac, initialIndex: idx)
    }

    private func syncViewerUpdates(_ updated: [ImageCard], forMacID macID: String) {
        let byID = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        ownedImages = ownedImages.compactMap { entry in
            guard entry.macID == macID else { return entry }
            guard let refreshed = byID[entry.item.id] else { return nil }
            return Owned(macID: macID, item: refreshed)
        }
    }
}

// MARK: - Merged Collection Detail View

/// Merged-mode Collection Detail: header metadata from the Mac with the most works in this
/// collection, and works queried across all Macs owning this collection name via `MergedPager`.
struct MergedCollectionDetailView: View {
    let entity: MergedEntity

    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router

    @State private var headerDetail: CollectionDetailResponse?
    @State private var headerMacID: String
    @State private var isLoading: Bool = true
    @State private var isEnqueuing: Bool = false

    @State private var videoPager = MergedPager<VideoCard>()
    @State private var ownedVideos: [Owned<VideoCard>] = []
    @State private var videosTotal: Int = 0
    @State private var videosHasMore: Bool = false
    @State private var videoFailedMacIDs: [String] = []
    @State private var isLoadingMore: Bool = false

    @State private var loadGeneration: UInt64 = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var loadMoreTask: Task<Void, Never>?

    init(entity: MergedEntity) {
        self.entity = entity
        _headerMacID = State(initialValue: entity.representativeMacID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !fleet.visibleMergedStatusIssues.isEmpty {
                    MergedStatusBanner()
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                if isLoading && headerDetail == nil && ownedVideos.isEmpty {
                    VStack(spacing: 16) {
                        CinemaShimmerBox().frame(height: 240)
                        CinemaShimmerBox().frame(height: 64).padding(.horizontal, 16)
                        CinemaShimmerBox().frame(height: 110).padding(.horizontal, 16)
                    }
                } else {
                    heroHeader

                    VStack(alignment: .leading, spacing: 12) {
                        MergedQueryFailureBanner(failedMacIDs: videoFailedMacIDs) {
                            scheduleFullReload()
                        }

                        CinemaSectionHeader(
                            title: "作品列表",
                            subtitle: "共 \(max(videosTotal, ownedVideos.count)) 部 · 点击查看详情或直接续播"
                        )

                        if ownedVideos.isEmpty {
                            CinemaEmptyState(
                                icon: "film",
                                title: "作品集为空",
                                message: "当前作品集内暂无影片。"
                            )
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(Array(ownedVideos.enumerated()), id: \.element.key) { index, owned in
                                    collectionWorkRow(index: index + 1, owned: owned)
                                        .macSession(owned.macID)
                                        .onAppear {
                                            if owned.key == ownedVideos.last?.key {
                                                scheduleLoadMore()
                                            }
                                        }
                                }
                            }

                            if isLoadingMore {
                                ProgressView().tint(CinemaTheme.amber)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 36)
        }
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .navigationTitle(headerDetail?.collection.name ?? entity.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: entity.id) {
            scheduleFullReload()
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            ownedVideos.removeAll { router.isVideoDeleted($0.item.id, macID: $0.macID) }
            scheduleFullReload()
        }
        .onChange(of: fleet.mergedStatusIssues.map(\.macID)) { oldIDs, newIDs in
            if !Set(oldIDs).subtracting(newIDs).isEmpty {
                scheduleFullReload()
            }
        }
        .refreshable {
            fleet.probeOfflineActiveMacs()
            await performFullReload()
        }
    }

    private var heroHeader: some View {
        let col = headerDetail?.collection
        let displayName = (col?.name.isEmpty == false ? col?.name : nil) ?? entity.name
        let displayDesc = (col?.description.isEmpty == false ? col?.description : nil) ?? entity.subtitle
        let coverPath: String = {
            if let col {
                return col.coverThumbPath.isEmpty ? "/api/ios/v1/thumb/collection/\(col.id)" : col.coverThumbPath
            }
            return entity.representativeThumbPath
        }()
        let totalCount = max(entity.videoCount, videosTotal, ownedVideos.count)
        let watchedCount = ownedVideos.isEmpty
            ? entity.watchedCount
            : max(entity.watchedCount, ownedVideos.filter(\.item.isWatched).count)
        let ratio = totalCount > 0 ? min(1, max(0, Double(watchedCount) / Double(totalCount))) : 0

        let targetNext = ownedVideos.first(where: { !$0.item.isWatched }) ?? ownedVideos.first

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                PinnedAsyncImage(path: coverPath, contentMode: .fill) {
                    CinemaTheme.surfaceElevated
                }
                .macSession(headerMacID)
                .frame(height: 230)
                .frame(maxWidth: .infinity)
                .clipped()

                CinemaTheme.heroBottomGradient

                VStack(alignment: .leading, spacing: 8) {
                    Text(displayName)
                        .font(CinemaTheme.heroTitle(26))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    if !displayDesc.isEmpty {
                        Text(displayDesc)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(3)
                    }

                    HStack(spacing: 10) {
                        Text("已看 \(watchedCount) / \(totalCount)")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.amberBright)

                        Spacer()

                        Text(String(format: "%.0f%%", ratio * 100))
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }

                    CinemaProgressBar(progress: ratio, height: 4)
                }
                .padding(16)
            }

            HStack(spacing: 10) {
                Button {
                    if let next = targetNext {
                        let sameMacQueue = ownedVideos.filter { $0.macID == next.macID }.map(\.item.id)
                        router.playVideo(next.item, queueVideoIDs: sameMacQueue, macID: next.macID)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text(targetNext != nil ? "从下一部播放" : "暂无可播影片")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CinemaTheme.canvas)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(targetNext != nil ? CinemaTheme.amberGradient : LinearGradient(colors: [CinemaTheme.surfaceHighlight], startPoint: .leading, endPoint: .trailing))
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(targetNext == nil)

                Button {
                    Task { await enqueueAllByMac() }
                } label: {
                    HStack(spacing: 6) {
                        if isEnqueuing {
                            ProgressView().tint(CinemaTheme.amber).controlSize(.small)
                        } else {
                            Image(systemName: "text.badge.plus")
                        }
                        Text("全部加入待播")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                            .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(ownedVideos.isEmpty || isEnqueuing)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
    }

    private func collectionWorkRow(index: Int, owned: Owned<VideoCard>) -> some View {
        let video = owned.item
        let sameMacQueue = ownedVideos.filter { $0.macID == owned.macID }.map(\.item.id)

        return HStack(spacing: 12) {
            Button {
                router.openVideo(video.id, macID: owned.macID)
            } label: {
                HStack(spacing: 12) {
                    Text(String(format: "%02d", index))
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(video.isWatched ? CinemaTheme.emerald : CinemaTheme.amber)
                        .frame(width: 24)

                    ZStack(alignment: .bottomLeading) {
                        PinnedAsyncImage(path: video.effectiveThumbPath, contentMode: .fill)
                            .frame(width: 66, height: 94)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        if video.progressRatio > 0.02 && !video.isWatched {
                            CinemaProgressBar(progress: video.progressRatio, height: 3)
                                .padding(4)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(video.effectiveTitle)
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)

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
                            MacOriginBadge(macID: owned.macID)
                        }

                        HStack(spacing: 6) {
                            if video.isWatched {
                                statusBadge(icon: "checkmark.circle.fill", text: "已看", color: CinemaTheme.emerald)
                            } else if video.position > 0 {
                                statusBadge(icon: "clock.arrow.circlepath", text: "续播 \(video.formattedPosition)", color: CinemaTheme.amberBright)
                            } else {
                                statusBadge(icon: "circle.dotted", text: "未看", color: CinemaTheme.inkMuted)
                            }

                            if video.effectiveRating > 0 {
                                CinemaRatingBadge(rating: video.effectiveRating)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

            Button {
                router.playVideo(video, queueVideoIDs: sameMacQueue, macID: owned.macID)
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

    private func statusBadge(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(CinemaTheme.caption(10.5))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.14))
        .clipShape(Capsule())
    }

    // MARK: - Loading

    private func scheduleFullReload() {
        loadTask?.cancel()
        loadMoreTask?.cancel()
        loadGeneration &+= 1
        let gen = loadGeneration
        let task = Task { @MainActor in
            await loadAll(generation: gen)
        }
        loadTask = task
    }

    private func performFullReload() async {
        loadTask?.cancel()
        loadMoreTask?.cancel()
        loadGeneration &+= 1
        let gen = loadGeneration
        let task = Task { @MainActor in
            await loadAll(generation: gen)
        }
        loadTask = task
        await task.value
    }

    private func loadAll(generation gen: UInt64) async {
        isLoading = true
        videosHasMore = false
        videoFailedMacIDs = []
        defer {
            if loadGeneration == gen {
                isLoading = false
                loadTask = nil
            }
        }

        let sessions = fleet.queryableActiveSessions
        let sources: [MergedPager<VideoCard>.Source] = sessions.compactMap { session in
            guard let colID = entity.members[session.macID] else { return nil }
            let api = session.api
            return MergedPager<VideoCard>.Source(macID: session.macID) { cursor in
                let req = VideoQueryRequest(
                    sort: "added_desc",
                    collectionID: colID,
                    cursor: cursor,
                    offset: cursor == nil ? 0 : nil,
                    limit: 42
                )
                let res = try await api.queryVideos(req)
                let hasMore = res.hasMore && !(res.nextCursor ?? "").isEmpty
                return MergedPage(items: res.items, nextCursor: res.nextCursor, hasMore: hasMore, total: res.total)
            }
        }

        videoPager.reset(sources: sources, strategy: MergedComparators.video(sortMode: "added_desc"))

        async let fetchedHeader: (String, CollectionDetailResponse)? = loadRepresentativeHeader(entity, sessions: sessions) {
            try await $0.fetchCollectionDetail(id: $1)
        }
        async let firstPage = videoPager.nextPage(limit: 42)

        let (resolvedHeader, videosPage) = await (fetchedHeader, firstPage)
        guard loadGeneration == gen, !Task.isCancelled else { return }

        if let (macID, detail) = resolvedHeader {
            headerMacID = macID
            headerDetail = detail
        }

        ownedVideos = videosPage.filter { !router.isVideoDeleted($0.item.id, macID: $0.macID) }
        videosTotal = videoPager.total
        videosHasMore = videoPager.hasMore
        videoFailedMacIDs = videoPager.failedMacIDs
    }

    private func scheduleLoadMore() {
        guard videosHasMore, !isLoadingMore else { return }
        let gen = loadGeneration
        isLoadingMore = true
        let task = Task { @MainActor in
            defer {
                if loadGeneration == gen {
                    isLoadingMore = false
                    loadMoreTask = nil
                }
            }
            let page = await videoPager.nextPage(limit: 42)
            guard loadGeneration == gen, !Task.isCancelled else { return }
            var existing = Set(ownedVideos.map(\.key))
            let fresh = page.filter {
                !router.isVideoDeleted($0.item.id, macID: $0.macID) && existing.insert($0.key).inserted
            }
            ownedVideos.append(contentsOf: fresh)
            videosTotal = videoPager.total
            videosHasMore = videoPager.hasMore
            videoFailedMacIDs = videoPager.failedMacIDs
        }
        loadMoreTask = task
    }

    private func enqueueAllByMac() async {
        guard !ownedVideos.isEmpty else { return }
        isEnqueuing = true
        defer { isEnqueuing = false }

        var grouped: [String: [Int]] = [:]
        var macOrder: [String] = []
        for owned in ownedVideos {
            if grouped[owned.macID] == nil {
                macOrder.append(owned.macID)
            }
            grouped[owned.macID, default: []].append(owned.item.id)
        }

        var succeededCount = 0
        var failedMacNames: [String] = []
        for macID in macOrder {
            guard let ids = grouped[macID], !ids.isEmpty, let session = fleet.session(for: macID) else { continue }
            do {
                _ = try await session.api.editQueue(QueueEditRequest(action: "append", videoIDs: ids))
                succeededCount += ids.count
            } catch {
                failedMacNames.append(fleet.displayName(for: macID) ?? macID)
            }
        }

        if failedMacNames.isEmpty {
            router.showToast("已将 \(succeededCount) 部影片加入各自 Mac 待播队列")
        } else if succeededCount > 0 {
            router.showToast("已加入 \(succeededCount) 部，\(failedMacNames.joined(separator: "、")) 失败", isError: true)
        } else {
            router.showToast("加入待播队列失败（\(failedMacNames.joined(separator: "、"))）", isError: true)
        }
    }
}
