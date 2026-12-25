import SwiftUI
import UIKit

/// Merged-mode Obsidian Dark Cinema Visual Discovery: Short Feed (随心刷), Gallery (画廊), and Zoom Wall (媒体墙).
struct MergedExploreView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router

    @State private var mode: ExploreView.ExploreMode = .shortFeed

    // MARK: - Short Feed State
    @State private var feedItems: [Owned<ShortFeedItem>] = []
    @State private var activeFeedID: String?
    @State private var mergedScopes: [MergedShortFeedScope] = []
    @State private var selectedScopeID: String = ""
    @State private var currentFeedMedia: String = "all"
    @State private var showFeedScopeSheet: Bool = false
    @State private var isLoadingFeed: Bool = false
    @State private var isAppendingFeed: Bool = false
    @State private var pendingFeedAppendCount: Int = 0
    @State private var feedError: String?
    @State private var feedFailedMacIDs: [String] = []
    @State private var exhaustedFeedMacIDs: Set<String> = []
    @State private var feedGeneration: UInt64 = 0
    @State private var feedTask: Task<Void, Never>?
    @State private var ratingTarget: OwnedFeedTarget?
    @State private var trashTarget: Owned<ShortFeedItem>?

    // MARK: - Gallery & Zoom Wall State
    private struct PerMacExploreSession {
        let macID: String
        var sessionID: String
        var round: Int
        var total: Int
        var remaining: Int
        var buffer: [ExploreCard]
        var emitted: Int
        var exhausted: Bool
        var failed: Bool
    }

    @State private var exploreScope: String = "all"
    @State private var exploreSessions: [String: PerMacExploreSession] = [:]
    @State private var exploreSessionOrder: [String] = []
    @State private var exploreCards: [Owned<ExploreCard>] = []
    @State private var galleryIndex: Int = 0
    @State private var zoomColumns: Double = 3
    @State private var isLoadingExplore: Bool = false
    @State private var isAutoAdvancingExplore: Bool = false
    @State private var zoomWallExhausted: Bool = false
    @State private var exploreError: String?
    @State private var exploreFailedMacIDs: [String] = []
    @State private var exploreGeneration: UInt64 = 0
    @State private var exploreTask: Task<Void, Never>?

    @State private var photoViewerPresentation: PhotoViewerPresentation?

    private enum PhotoViewerSource { case shortFeed, explore }

    private struct OwnedFeedTarget: Identifiable {
        let owned: Owned<ShortFeedItem>
        var id: String { owned.scopedID }
    }

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let macID: String
        let images: [ImageCard]
        let initialIndex: Int
        var source: PhotoViewerSource = .explore
        var openSameDirectory: Bool = false
    }

    private var activeSessionIDs: [String] {
        fleet.activeSessions.map(\.macID)
    }

    private var selectedScope: MergedShortFeedScope? {
        if !selectedScopeID.isEmpty, let matched = mergedScopes.first(where: { $0.id == selectedScopeID }) {
            return matched
        }
        return mergedScopes.first(where: { $0.perMacKey.values.contains("all") }) ?? mergedScopes.first
    }

    private var exploreTotal: Int {
        exploreSessions.values.reduce(0) { $1.failed ? $0 : $0 + $1.total }
    }

    private var exploreRemaining: Int {
        exploreSessions.values.reduce(0) { $1.failed ? $0 : $0 + $1.remaining }
    }

    private var exploreRound: Int {
        let maxRound = exploreSessions.values
            .filter { !$0.failed }
            .map(\.round)
            .max() ?? 1
        return max(1, maxRound)
    }

    var body: some View {
        ZStack(alignment: .top) {
            CinemaTheme.canvas.ignoresSafeArea()

            Group {
                switch mode {
                case .shortFeed:
                    shortFeedView
                case .gallery:
                    galleryView
                case .zoomWall:
                    zoomWallView
                }
            }

            VStack(spacing: 8) {
                floatingModeHeader

                if mode == .shortFeed {
                    MergedStatusBanner()

                    if !feedFailedMacIDs.isEmpty {
                        MergedQueryFailureBanner(failedMacIDs: feedFailedMacIDs) {
                            scheduleResetShortFeed()
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .navigationBarHidden(true)
        .task {
            if feedItems.isEmpty {
                await performResetShortFeed()
            }
        }
        .onChange(of: activeSessionIDs) { _, _ in
            if mode == .shortFeed {
                scheduleResetShortFeed()
            } else {
                scheduleOpenExploreSession(scope: exploreScope)
            }
        }
        .onChange(of: fleet.mergedStatusIssues.map(\.macID)) { oldIDs, newIDs in
            let recovered = Set(oldIDs).subtracting(newIDs)
            guard !recovered.isEmpty else { return }
            exhaustedFeedMacIDs.subtract(recovered)
            feedFailedMacIDs.removeAll { recovered.contains($0) }
            exploreFailedMacIDs.removeAll { recovered.contains($0) }
            for id in recovered { exploreSessions[id]?.failed = false }
            if mode == .shortFeed && feedItems.isEmpty {
                scheduleResetShortFeed()
            } else if (mode == .gallery || mode == .zoomWall) && exploreCards.isEmpty {
                scheduleOpenExploreSession(scope: exploreScope)
            } else {
                Task { await loadFeedScopes(media: currentFeedMedia, generation: feedGeneration) }
            }
        }
        .onChange(of: mode) { _, newMode in
            if (newMode == .gallery || newMode == .zoomWall) && exploreCards.isEmpty {
                scheduleOpenExploreSession(scope: exploreScope)
            }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            pruneDeletedExploreItems()
        }
        .sheet(isPresented: $showFeedScopeSheet) {
            MergedShortFeedScopeSheet(
                initialScopes: mergedScopes,
                initialScopeID: selectedScopeID,
                initialMedia: currentFeedMedia,
                loadScopesForMedia: { media in
                    await fetchMergedScopesSnapshot(media: media)
                },
                onApply: { newScopeID, newMedia, loadedScopes in
                    selectedScopeID = newScopeID
                    currentFeedMedia = newMedia
                    if !loadedScopes.isEmpty {
                        mergedScopes = loadedScopes
                    }
                    scheduleResetShortFeed()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $ratingTarget) { target in
            MergedExploreRatingSheet(item: target.owned.item) { newRating in
                Task { await rateFeedItem(target.owned, rating: newRating) }
            }
            .presentationDetents([.height(230)])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "将当前内容移入 Mac 废纸篓？",
            isPresented: Binding(
                get: { trashTarget != nil },
                set: { if !$0 { trashTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("仅从片库移除（保留磁盘文件）") {
                if let target = trashTarget {
                    Task { await trashFeedItem(target, deleteFile: false) }
                }
            }
            Button("移入 Mac 废纸篓并移除", role: .destructive) {
                if let target = trashTarget {
                    Task { await trashFeedItem(target, deleteFile: true) }
                }
            }
            Button("取消", role: .cancel) { trashTarget = nil }
        }
        .fullScreenCover(item: $photoViewerPresentation) { presentation in
            PhotoViewerSheet(
                images: presentation.images,
                initialIndex: presentation.initialIndex,
                initialOpenSameDirectory: presentation.openSameDirectory,
                onCurrentImageChanged: { card in
                    switch presentation.source {
                    case .shortFeed:
                        if let match = feedItems.first(where: {
                            $0.macID == presentation.macID && $0.item.kind == "image" && $0.item.itemID == card.id
                        }) {
                            activeFeedID = match.scopedID
                        }
                    case .explore:
                        if let idx = exploreCards.firstIndex(where: {
                            $0.macID == presentation.macID && $0.item.kind == "image" && $0.item.itemID == card.id
                        }) {
                            galleryIndex = idx
                            let match = exploreCards[idx]
                            Task { await markExplorePresented(match) }
                        }
                    }
                },
                onRequestMoreImages: {
                    switch presentation.source {
                    case .shortFeed:
                        return await fetchMoreShortFeedImages(for: presentation.macID, count: 3)
                    case .explore:
                        return await fetchMoreExploreImages(for: presentation.macID)
                    }
                }
            )
            .macSession(presentation.macID)
        }
    }

    // MARK: - Top Floating Pill Switcher

    private var floatingModeHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(ExploreView.ExploreMode.allCases) { item in
                    let active = mode == item
                    Button {
                        switchMode(item)
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? CinemaTheme.canvas : CinemaTheme.inkPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(active ? CinemaTheme.amber : Color.clear)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))

            Spacer()

            if mode == .shortFeed {
                Button {
                    showFeedScopeSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .semibold))
                        Text(selectedScope?.name ?? "范围")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(CinemaTheme.amberBright)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.amber.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
            } else {
                Menu {
                    ForEach(["all", "videos", "images", "favorites"], id: \.self) { scope in
                        Button {
                            exploreScope = scope
                            zoomWallExhausted = false
                            scheduleOpenExploreSession(scope: scope)
                        } label: {
                            HStack {
                                Text(exploreScopeTitle(scope))
                                if exploreScope == scope {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                        Text(exploreScopeTitle(exploreScope))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(CinemaTheme.amberBright)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.amber.opacity(0.45), lineWidth: 1))
                }
            }
        }
    }

    private func switchMode(_ target: ExploreView.ExploreMode) {
        guard target != mode else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            mode = target
        }
    }

    // MARK: - 1. Short Feed

    private var shortFeedView: some View {
        Group {
            if feedItems.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    if isLoadingFeed {
                        ProgressView("正在挑选内容…")
                            .tint(CinemaTheme.amber)
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    } else if let feedError {
                        CinemaEmptyState(
                            icon: "sparkles",
                            title: "随心刷暂无内容",
                            message: feedError,
                            actionTitle: "重试"
                        ) {
                            scheduleResetShortFeed()
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .simultaneousGesture(shortFeedModeGesture)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(feedItems, id: \.scopedID) { owned in
                            shortFeedPage(owned)
                                .containerRelativeFrame([.horizontal, .vertical])
                                .id(owned.scopedID)
                                .onAppear {
                                    router.recordShortFeedSeen(owned.item.itemKey, macID: owned.macID)
                                    if owned.scopedID == feedItems.last?.scopedID
                                        || feedItems.suffix(2).contains(where: { $0.scopedID == owned.scopedID }) {
                                        requestAppendFeedItems(count: 2)
                                    }
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $activeFeedID)
                .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private var shortFeedModeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width
                if dx < -70 && abs(dx) > abs(value.translation.height) * 1.7 {
                    switchMode(.gallery)
                }
            }
    }

    private func shortFeedPage(_ owned: Owned<ShortFeedItem>) -> some View {
        let item = owned.item
        let macID = owned.macID
        return ZStack {
            Color.black
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if item.kind == "image" {
                        let angle = router.imageRotation(for: item.itemID, macID: macID)
                        GeometryReader { geo in
                            let isQuarterTurn = (angle % 180) != 0
                            PinnedAsyncImage(
                                path: router.versionedImagePath(item.effectiveMediaPath, imageID: item.itemID, macID: macID),
                                contentMode: .fit
                            ) {
                                CinemaShimmerBox()
                            }
                            .frame(
                                width: isQuarterTurn ? geo.size.height : geo.size.width,
                                height: isQuarterTurn ? geo.size.width : geo.size.height
                            )
                            .rotationEffect(.degrees(Double(angle)))
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                    } else {
                        ZStack {
                            PinnedAsyncImage(path: item.effectiveThumbPath, contentMode: .fill) {
                                CinemaTheme.surfaceElevated
                            }
                            .blur(radius: 26)
                            .opacity(0.32)

                            PinnedAsyncImage(path: item.effectiveThumbPath, contentMode: .fit) {
                                CinemaTheme.surfaceElevated
                            }
                        }
                        .overlay(Color.black.opacity(0.22))
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture {
                    if item.kind == "image" {
                        openShortFeedPhoto(owned)
                    } else {
                        router.playVideo(
                            id: item.itemID,
                            title: item.title,
                            sourceVersion: item.sourceVersion,
                            startPosition: item.position,
                            duration: item.duration,
                            macID: macID
                        )
                    }
                }
                .simultaneousGesture(shortFeedModeGesture)

            VStack {
                Spacer()
                CinemaTheme.heroBottomGradient
                    .frame(height: 300)
            }
            .allowsHitTesting(false)

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(item.kind == "image" ? "照片" : "影片")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(CinemaTheme.canvas)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(CinemaTheme.amber)
                                .clipShape(Capsule())

                            if item.kind != "image" && item.duration > 0 {
                                Text(MediaFormatting.durationString(seconds: item.duration))
                                    .font(CinemaTheme.metadata(11.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.ultraThinMaterial)
                                    .clipShape(Capsule())
                            }

                            if item.hasSubtitle {
                                Text("字幕")
                                    .font(CinemaTheme.caption(10.5))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(.ultraThinMaterial)
                                    .clipShape(Capsule())
                            }

                            MacOriginBadge(macID: macID)
                        }

                        Text(item.title.isEmpty ? "#\(item.itemID)" : item.title)
                            .font(CinemaTheme.heroTitle(22))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)

                        if !item.detail.isEmpty {
                            Text(item.detail)
                                .font(.system(size: 13))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .lineLimit(2)
                        }

                        if !item.tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(item.tags.prefix(6)) { tag in
                                        CinemaTagChip(tag: tag, onTap: {
                                            router.openLibraryFiltered(
                                                tagID: tag.id,
                                                tagMacID: macID,
                                                segment: item.kind == "image" ? 1 : 0
                                            )
                                        })
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 14) {
                        railButton(
                            icon: item.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                            label: "点赞",
                            tint: item.isLiked ? CinemaTheme.amberBright : CinemaTheme.inkPrimary
                        ) {
                            Task { await toggleFeedLike(owned) }
                        }

                        railButton(
                            icon: item.isFavorite ? "heart.fill" : "heart",
                            label: "收藏",
                            tint: item.isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary
                        ) {
                            Task { await toggleFeedFavorite(owned) }
                        }

                        railButton(
                            icon: "star",
                            label: "评分",
                            tint: CinemaTheme.inkPrimary
                        ) {
                            ratingTarget = OwnedFeedTarget(owned: owned)
                        }

                        railButton(
                            icon: item.kind == "image" ? "arrow.up.left.and.arrow.down.right" : "info.circle",
                            label: "详情",
                            tint: CinemaTheme.inkPrimary
                        ) {
                            if item.kind == "image" {
                                openShortFeedPhoto(owned)
                            } else {
                                router.openVideo(item.itemID, macID: macID)
                            }
                        }

                        if item.kind == "image" {
                            railButton(icon: "folder", label: "同目录", tint: CinemaTheme.inkPrimary) {
                                openShortFeedPhoto(owned, openSameDirectory: true)
                            }
                        }

                        railButton(
                            icon: "trash",
                            label: "移出",
                            tint: CinemaTheme.crimson
                        ) {
                            trashTarget = owned
                        }
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 8)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                            .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                    )
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 124)
            }

            if item.kind != "image" {
                Button {
                    router.playVideo(
                        id: item.itemID,
                        title: item.title,
                        sourceVersion: item.sourceVersion,
                        startPosition: item.position,
                        duration: item.duration,
                        macID: macID
                    )
                } label: {
                    ZStack {
                        Circle()
                            .fill(.ultraThinMaterial)
                            .frame(width: 74, height: 74)
                            .overlay(Circle().stroke(CinemaTheme.amberGradient, lineWidth: 2))
                            .shadow(color: CinemaTheme.amber.opacity(0.35), radius: 18)

                        Image(systemName: "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(CinemaTheme.amberBright)
                            .offset(x: 2)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .macSession(macID)
    }

    private func railButton(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(CinemaTheme.caption(10))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 2. Gallery Mode

    private func refreshExplore() async {
        fleet.probeOfflineActiveMacs()
        if exploreCards.isEmpty {
            await performOpenExploreSession(scope: exploreScope)
        } else {
            await performAdvanceExploreBatch(action: "advance")
        }
    }

    private var galleryView: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 54)

            MergedStatusBanner()
                .padding(.horizontal, 16)

            if !exploreFailedMacIDs.isEmpty {
                MergedQueryFailureBanner(failedMacIDs: exploreFailedMacIDs) {
                    scheduleOpenExploreSession(scope: exploreScope)
                }
                .padding(.horizontal, 16)
            }

            roundProgressBanner
                .padding(.horizontal, 16)

            if isLoadingExplore && exploreCards.isEmpty {
                Spacer()
                ProgressView("正在准备探索画廊…")
                    .tint(CinemaTheme.amber)
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Spacer()
            } else if let exploreError, exploreCards.isEmpty {
                Spacer()
                CinemaEmptyState(
                    icon: "photo.stack",
                    title: "画廊加载失败",
                    message: exploreError,
                    actionTitle: "重试"
                ) {
                    scheduleOpenExploreSession(scope: exploreScope)
                }
                Spacer()
            } else if exploreCards.isEmpty {
                Spacer()
                CinemaEmptyState(
                    icon: "sparkles",
                    title: "当前范围已探索完毕",
                    message: "点击开启下一轮无放回随机探索。",
                    actionTitle: "开始下一轮"
                ) {
                    scheduleAdvanceExploreBatch(action: "next_round")
                }
                Spacer()
            } else {
                TabView(selection: $galleryIndex) {
                    ForEach(Array(exploreCards.enumerated()), id: \.element.scopedID) { idx, owned in
                        gallerySpotlightCard(owned)
                            .padding(.horizontal, 16)
                            .tag(idx)
                    }

                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(CinemaTheme.amber)
                        Text("正在加载下一批未看内容…")
                            .font(CinemaTheme.caption(13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 16)
                    .tag(exploreCards.count)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: galleryIndex) { _, idx in
                    guard photoViewerPresentation == nil else { return }
                    if exploreCards.indices.contains(idx) {
                        let card = exploreCards[idx]
                        Task { await markExplorePresented(card) }
                    } else if idx >= exploreCards.count && !exploreCards.isEmpty {
                        scheduleAdvanceExploreBatch(action: "advance")
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await refreshExplore() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("换一批")
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        scheduleAdvanceExploreBatch(action: "next_round")
                    } label: {
                        Text("下一轮")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                                    .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 92)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    let fromLeftEdge = value.startLocation.x < 36 && dx > 55 && dx > abs(dy) * 1.4
                    let fromFirstCard = galleryIndex == 0 && dx > 65 && dx > abs(dy) * 1.6
                    if fromLeftEdge || fromFirstCard || (dy > 85 && dy > abs(dx) * 1.6) {
                        switchMode(.shortFeed)
                    } else if dy < -85 && abs(dy) > abs(dx) * 1.6 {
                        switchMode(.zoomWall)
                    }
                }
        )
    }

    private func gallerySpotlightCard(_ owned: Owned<ExploreCard>) -> some View {
        let card = owned.item
        let macID = owned.macID
        let thumbPath = card.kind == "image"
            ? router.versionedImagePath(card.effectiveThumbPath, imageID: card.itemID, macID: macID)
            : card.effectiveThumbPath
        return ZStack(alignment: .bottomLeading) {
            Color.black
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    ZStack {
                        PinnedAsyncImage(path: thumbPath, contentMode: .fill) {
                            CinemaShimmerBox()
                        }
                        .blur(radius: 24)
                        .opacity(0.32)

                        let angle = card.kind == "image" ? router.imageRotation(for: card.itemID, macID: macID) : 0
                        GeometryReader { geo in
                            let isQuarterTurn = (angle % 180) != 0
                            PinnedAsyncImage(path: thumbPath, contentMode: .fit) {
                                CinemaShimmerBox()
                            }
                            .frame(
                                width: isQuarterTurn ? geo.size.height : geo.size.width,
                                height: isQuarterTurn ? geo.size.width : geo.size.height
                            )
                            .rotationEffect(.degrees(Double(angle)))
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                    }
                }
                .clipped()

            CinemaTheme.heroBottomGradient
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(card.kind == "image" ? "照片" : "影片")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(CinemaTheme.amber)
                        .clipShape(Capsule())

                    if card.duration > 0 {
                        Text(card.formattedDuration)
                            .font(CinemaTheme.metadata(11.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial)
                            .clipShape(Capsule())
                    }

                    MacOriginBadge(macID: macID)

                    Spacer()

                    if card.isFavorite {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(CinemaTheme.crimson)
                    }
                }

                Text(card.title.isEmpty ? "#\(card.itemID)" : card.title)
                    .font(CinemaTheme.heroTitle(22))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)

                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(2)
                }

                HStack(spacing: 10) {
                    if card.kind != "image" {
                        Button {
                            router.playVideo(
                                id: card.itemID,
                                title: card.title,
                                sourceVersion: card.sourceVersion,
                                duration: card.duration,
                                macID: macID
                            )
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill")
                                Text("播放")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background(CinemaTheme.amber)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        if card.kind == "image" {
                            openExploreCardDetail(owned, openSameDirectory: true)
                        } else {
                            openExploreCardDetail(owned)
                        }
                    } label: {
                        Group {
                            if card.kind == "image" {
                                Label("同目录", systemImage: "folder")
                            } else {
                                Text("打开详情")
                            }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
        }
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusXL, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusXL, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { openExploreCardDetail(owned) }
        .macSession(macID)
    }

    // MARK: - 3. Zoom Wall Mode

    private func zoomWallAspectRatio(for owned: Owned<ExploreCard>) -> CGFloat {
        let card = owned.item
        if card.width > 0 && card.height > 0 {
            var w = CGFloat(card.width)
            var h = CGFloat(card.height)
            if card.kind == "image" && (router.imageRotation(for: card.itemID, macID: owned.macID) % 180) != 0 {
                swap(&w, &h)
            }
            return min(1.85, max(0.55, w / h))
        }
        return card.kind == "image" ? 0.82 : 1.5
    }

    private func zoomWallMasonryColumns(count colCount: Int) -> [[Owned<ExploreCard>]] {
        var columns = Array(repeating: [Owned<ExploreCard>](), count: colCount)
        var heights = Array(repeating: CGFloat(0), count: colCount)
        for owned in exploreCards {
            var minIdx = 0
            for colIdx in 1..<colCount where heights[colIdx] < heights[minIdx] {
                minIdx = colIdx
            }
            columns[minIdx].append(owned)
            heights[minIdx] += (1.0 / zoomWallAspectRatio(for: owned)) + 0.08
        }
        return columns
    }

    private var zoomWallView: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 54)

            VStack(spacing: 10) {
                MergedStatusBanner()

                if !exploreFailedMacIDs.isEmpty {
                    MergedQueryFailureBanner(failedMacIDs: exploreFailedMacIDs) {
                        scheduleOpenExploreSession(scope: exploreScope)
                    }
                }

                roundProgressBanner

                HStack(spacing: 12) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    Slider(value: $zoomColumns, in: 2...4, step: 1)
                        .tint(CinemaTheme.amber)
                    Text("\(Int(zoomColumns)) 列")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.amberBright)
                        .frame(width: 36, alignment: .trailing)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .cinemaCard()
            }
            .padding(.horizontal, 16)

            ScrollView {
                if isLoadingExplore && exploreCards.isEmpty {
                    ProgressView().tint(CinemaTheme.amber).padding(.top, 48)
                } else if exploreCards.isEmpty {
                    CinemaEmptyState(
                        icon: "square.grid.3x3",
                        title: "探索墙为空",
                        message: "换一批或开启下一轮以载入更多内容。",
                        actionTitle: "换一批"
                    ) {
                        scheduleAdvanceExploreBatch(action: "advance")
                    }
                } else {
                    let colCount = max(2, min(4, Int(zoomColumns.rounded())))
                    let columns = zoomWallMasonryColumns(count: colCount)
                    LazyVStack(spacing: 0) {
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(0..<colCount, id: \.self) { colIdx in
                                let colCards = columns[colIdx]
                                LazyVStack(spacing: 6) {
                                    ForEach(colCards, id: \.scopedID) { owned in
                                        let card = owned.item
                                        let macID = owned.macID
                                        Button {
                                            openExploreCardDetail(owned)
                                        } label: {
                                            Color.clear
                                                .aspectRatio(zoomWallAspectRatio(for: owned), contentMode: .fit)
                                                .overlay {
                                                    let thumbPath = card.kind == "image"
                                                        ? router.versionedImagePath(card.effectiveThumbPath, imageID: card.itemID, macID: macID)
                                                        : card.effectiveThumbPath
                                                    PinnedAsyncImage(path: thumbPath, contentMode: .fill)
                                                }
                                                .overlay(alignment: .topLeading) {
                                                    MacOriginBadge(macID: macID)
                                                        .padding(4)
                                                }
                                                .overlay(alignment: .bottomTrailing) {
                                                    if card.kind != "image" && card.duration > 0 {
                                                        Text(card.formattedDuration)
                                                            .font(CinemaTheme.caption(9.5))
                                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 2)
                                                            .background(CinemaTheme.canvas.opacity(0.78))
                                                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                                            .padding(4)
                                                    }
                                                }
                                                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                        .macSession(macID)
                                        .onAppear {
                                            if colCards.suffix(2).contains(where: { $0.scopedID == owned.scopedID }) {
                                                Task { await autoAppendZoomWallBatch() }
                                            }
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }

                        VStack(spacing: 8) {
                            if isLoadingExplore || isAutoAdvancingExplore {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).tint(CinemaTheme.amber)
                                    Text("正在加载更多…")
                                }
                            } else if zoomWallExhausted {
                                Text("已浏览全部 \(exploreCards.count) 项")
                                Button("开启新一轮") {
                                    zoomWallExhausted = false
                                    scheduleAdvanceExploreBatch(action: "next_round")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(CinemaTheme.amber.opacity(0.12), in: Capsule())
                            } else {
                                Button("上滑加载更多") {
                                    Task { await autoAppendZoomWallBatch() }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.top, 20)
                        .padding(.bottom, 96)
                        .id(exploreCards.count)
                        .onAppear {
                            Task { await autoAppendZoomWallBatch() }
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            .refreshable { await refreshExplore() }
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        let dx = value.translation.width
                        if dx > 65 && dx > abs(value.translation.height) * 1.6 {
                            switchMode(.gallery)
                        }
                    }
            )
        }
    }

    private var roundProgressBanner: some View {
        let seen = max(0, exploreTotal - exploreRemaining)
        let ratio = exploreTotal > 0 ? Double(seen) / Double(exploreTotal) : 0

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("第 \(exploreRound) 轮探索")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.amberBright)
                Spacer()
                Text("已看 \(seen) / \(exploreTotal) · 剩余 \(exploreRemaining)")
                    .font(CinemaTheme.caption(11))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            CinemaProgressBar(progress: ratio, height: 3)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .cinemaCard()
    }

    // MARK: - Short Feed Actions

    private func scheduleResetShortFeed() {
        feedTask?.cancel()
        feedGeneration &+= 1
        let gen = feedGeneration
        let task = Task { @MainActor in
            await executeResetShortFeed(generation: gen)
        }
        feedTask = task
    }

    private func performResetShortFeed() async {
        feedTask?.cancel()
        feedGeneration &+= 1
        let gen = feedGeneration
        let task = Task { @MainActor in
            await executeResetShortFeed(generation: gen)
        }
        feedTask = task
        await task.value
    }

    @MainActor
    private func executeResetShortFeed(generation gen: UInt64) async {
        feedItems.removeAll()
        activeFeedID = nil
        exhaustedFeedMacIDs.removeAll()
        feedFailedMacIDs = []
        pendingFeedAppendCount = 0
        isAppendingFeed = false
        isLoadingFeed = true
        feedError = nil
        defer {
            if gen == feedGeneration {
                isLoadingFeed = false
            }
        }

        await loadFeedScopes(media: currentFeedMedia, generation: gen)
        guard !Task.isCancelled, gen == feedGeneration else { return }

        await drainFeedAppends(initialCount: 3, generation: gen)
        guard !Task.isCancelled, gen == feedGeneration else { return }

        if feedItems.isEmpty && feedError == nil {
            feedError = "当前范围没有可探索的内容"
        }
    }

    @MainActor
    private func loadFeedScopes(media: String, generation gen: UInt64) async {
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if gen == feedGeneration {
                mergedScopes = []
                feedFailedMacIDs = []
            }
            return
        }

        enum ScopeOutcome: Sendable {
            case success([ShortFeedScope])
            case failure(String)
        }

        let results: [(Int, String, ScopeOutcome)] = await withTaskGroup(of: (Int, String, ScopeOutcome).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let client = session.api
                group.addTask {
                    do {
                        let list = try await client.fetchShortFeedScopes(media: media)
                        return (idx, macID, .success(list))
                    } catch {
                        return (idx, macID, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, String, ScopeOutcome)] = []
            collected.reserveCapacity(sessions.count)
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled, gen == feedGeneration else { return }

        var successes: [(macID: String, scopes: [ShortFeedScope])] = []
        var failed: [String] = []
        for (_, macID, outcome) in results {
            switch outcome {
            case .success(let scopes):
                successes.append((macID: macID, scopes: scopes))
            case .failure:
                failed.append(macID)
            }
        }

        feedFailedMacIDs = failed
        let merged = MergedExploreLogic.mergeShortFeedScopes(successes)
        mergedScopes = merged
        if !selectedScopeID.isEmpty, !merged.contains(where: { $0.id == selectedScopeID }) {
            selectedScopeID = merged.first(where: { $0.perMacKey.values.contains("all") })?.id ?? merged.first?.id ?? ""
        } else if selectedScopeID.isEmpty {
            selectedScopeID = merged.first(where: { $0.perMacKey.values.contains("all") })?.id ?? merged.first?.id ?? ""
        }
    }

    @MainActor
    private func fetchMergedScopesSnapshot(media: String) async -> [MergedShortFeedScope] {
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else { return [] }
        let results: [(Int, String, [ShortFeedScope]?)] = await withTaskGroup(of: (Int, String, [ShortFeedScope]?).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let client = session.api
                group.addTask {
                    let list = try? await client.fetchShortFeedScopes(media: media)
                    return (idx, macID, list)
                }
            }
            var collected: [(Int, String, [ShortFeedScope]?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }
        let successes: [(macID: String, scopes: [ShortFeedScope])] = results.compactMap { _, macID, scopes in
            guard let scopes else { return nil }
            return (macID: macID, scopes: scopes)
        }
        return MergedExploreLogic.mergeShortFeedScopes(successes)
    }

    private func shortFeedExcludeKeys(for macID: String) -> [String] {
        var seen = Set<String>()
        var combined: [String] = []
        let loadedForMac = feedItems
            .filter { $0.macID == macID }
            .map(\.item.itemKey)
        for key in loadedForMac + router.shortFeedSeenKeys(for: macID) {
            if seen.insert(key).inserted {
                combined.append(key)
            }
        }
        return Array(combined.suffix(AppRouter.maxShortFeedSeenKeys))
    }

    private func requestAppendFeedItems(count: Int) {
        guard count > 0 else { return }
        if isAppendingFeed {
            pendingFeedAppendCount += count
            return
        }
        let gen = feedGeneration
        Task { @MainActor in
            await drainFeedAppends(initialCount: count, generation: gen)
        }
    }

    @MainActor
    private func drainFeedAppends(initialCount: Int, generation gen: UInt64) async {
        guard !isAppendingFeed else {
            pendingFeedAppendCount += initialCount
            return
        }
        isAppendingFeed = true
        defer {
            if gen == feedGeneration {
                isAppendingFeed = false
            }
        }

        var remaining = initialCount
        while remaining > 0 {
            guard !Task.isCancelled, gen == feedGeneration else { return }
            remaining -= 1
            let added = await fetchOneWeightedFeedItem(generation: gen)
            if !added {
                pendingFeedAppendCount = 0
                break
            }
            if remaining == 0 && pendingFeedAppendCount > 0 {
                remaining = min(pendingFeedAppendCount, 4)
                pendingFeedAppendCount = 0
            }
        }
    }

    @MainActor
    private func fetchOneWeightedFeedItem(generation gen: UInt64) async -> Bool {
        let activeSessions = fleet.queryableActiveSessions
        guard !activeSessions.isEmpty else { return false }
        let activeIDs = activeSessions.map(\.macID)
        let scope = selectedScope
        var trialExcluded = exhaustedFeedMacIDs
        var lastError: String?

        while true {
            guard !Task.isCancelled, gen == feedGeneration else { return false }
            let weights = MergedExploreLogic.shortFeedWeights(
                for: scope,
                activeMacIDs: activeIDs,
                excludedMacIDs: trialExcluded
            )
            guard let macID = MergedDiscovery.pickWeightedMac(
                weights: weights,
                roll: Double.random(in: 0..<1)
            ), let session = fleet.session(for: macID) else {
                if feedItems.isEmpty, let lastError {
                    feedError = lastError
                }
                return false
            }

            let localScopeKey = scope?.perMacKey[macID] ?? "all"
            let exclude = shortFeedExcludeKeys(for: macID)
            do {
                let next = try await session.api.fetchShortFeedNext(
                    scope: localScopeKey,
                    media: currentFeedMedia,
                    exclude: exclude
                )
                guard !Task.isCancelled, gen == feedGeneration else { return false }
                let alreadyInFeed = feedItems.contains { $0.macID == macID && $0.item.itemKey == next.itemKey }
                if alreadyInFeed {
                    trialExcluded.insert(macID)
                    continue
                }
                let owned = Owned(macID: macID, item: next)
                feedItems.append(owned)
                router.recordShortFeedSeen(next.itemKey, macID: macID)
                if activeFeedID == nil {
                    activeFeedID = owned.scopedID
                }
                return true
            } catch {
                guard !Task.isCancelled, gen == feedGeneration else { return false }
                trialExcluded.insert(macID)
                exhaustedFeedMacIDs.insert(macID)
                if case APIError.httpStatus(404, _, _) = error { continue }
                lastError = error.localizedDescription
                if !feedFailedMacIDs.contains(macID) {
                    feedFailedMacIDs.append(macID)
                }
            }
        }
    }

    private func toggleFeedFavorite(_ owned: Owned<ShortFeedItem>) async {
        guard let session = fleet.session(for: owned.macID) else {
            router.showToast("该内容所属的 Mac 已移除", isError: true)
            return
        }
        let item = owned.item
        let next = !item.isFavorite
        do {
            if item.kind == "image" {
                try await session.api.patchImage(id: item.itemID, body: ImagePatchRequest(isFavorite: next))
            } else {
                try await session.api.patchVideo(id: item.itemID, body: VideoPatchRequest(isFavorite: next))
            }
            if let idx = feedItems.firstIndex(where: { $0.scopedID == owned.scopedID }) {
                var updated = feedItems[idx].item
                updated.isFavorite = next
                feedItems[idx] = Owned(macID: owned.macID, item: updated)
            }
            router.showToast(next ? "已加入收藏" : "已取消收藏")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func toggleFeedLike(_ owned: Owned<ShortFeedItem>) async {
        guard let session = fleet.session(for: owned.macID) else {
            router.showToast("该内容所属的 Mac 已移除", isError: true)
            return
        }
        let item = owned.item
        let next = !item.isLiked
        do {
            if item.kind == "image" {
                try await session.api.patchImage(id: item.itemID, body: ImagePatchRequest(isLiked: next))
            } else {
                try await session.api.patchVideo(id: item.itemID, body: VideoPatchRequest(isFavorite: next))
            }
            if let idx = feedItems.firstIndex(where: { $0.scopedID == owned.scopedID }) {
                var updated = feedItems[idx].item
                updated.isLiked = next
                if item.kind != "image" {
                    updated.isFavorite = next
                }
                feedItems[idx] = Owned(macID: owned.macID, item: updated)
            }
            router.showToast(next ? "已点赞" : "已取消点赞")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func rateFeedItem(_ owned: Owned<ShortFeedItem>, rating: Double) async {
        guard let session = fleet.session(for: owned.macID) else {
            router.showToast("该内容所属的 Mac 已移除", isError: true)
            return
        }
        let item = owned.item
        do {
            if item.kind == "image" {
                try await session.api.patchImage(id: item.itemID, body: ImagePatchRequest(rating: rating))
            } else {
                try await session.api.patchVideo(id: item.itemID, body: VideoPatchRequest(personalRating: rating))
            }
            router.showToast(rating > 0 ? String(format: "已评分 %.1f ★", rating) : "已清除评分")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func trashFeedItem(_ owned: Owned<ShortFeedItem>, deleteFile: Bool) async {
        trashTarget = nil
        guard let session = fleet.session(for: owned.macID) else {
            router.showToast("该内容所属的 Mac 已移除", isError: true)
            return
        }
        let item = owned.item
        let macID = owned.macID
        do {
            if item.kind == "image" {
                try await session.api.trashImage(id: item.itemID, deleteFile: deleteFile)
            } else {
                try await session.api.trashVideo(id: item.itemID, deleteFile: deleteFile, sourceVersion: item.sourceVersion)
            }

            let removedIdx = feedItems.firstIndex(where: { $0.scopedID == owned.scopedID }) ?? 0
            feedItems.removeAll { $0.scopedID == owned.scopedID }
            exploreCards.removeAll { $0.macID == macID && $0.item.kind == item.kind && $0.item.itemID == item.itemID }
            if feedItems.isEmpty {
                activeFeedID = nil
            } else {
                let targetIdx = min(removedIdx, feedItems.count - 1)
                activeFeedID = feedItems[targetIdx].scopedID
            }

            if item.kind == "image" {
                router.markImageDeleted(item.itemID, macID: macID)
            } else {
                router.markVideoDeleted(item.itemID, macID: macID)
            }

            router.showToast(deleteFile ? "已移入 Mac 废纸篓" : "已从片库移除")
            let remainingAhead = feedItems.isEmpty ? 0 : (feedItems.count - 1 - min(removedIdx, feedItems.count - 1))
            if remainingAhead < 2 {
                requestAppendFeedItems(count: 2)
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func pruneDeletedExploreItems() {
        let removedFeed = feedItems.contains { owned in
            owned.item.kind == "image"
                ? router.isImageDeleted(owned.item.itemID, macID: owned.macID)
                : router.isVideoDeleted(owned.item.itemID, macID: owned.macID)
        }
        if removedFeed {
            let oldActiveIdx = activeFeedID.flatMap { id in
                feedItems.firstIndex(where: { $0.scopedID == id })
            } ?? 0
            feedItems.removeAll { owned in
                owned.item.kind == "image"
                    ? router.isImageDeleted(owned.item.itemID, macID: owned.macID)
                    : router.isVideoDeleted(owned.item.itemID, macID: owned.macID)
            }
            if activeFeedID == nil || !feedItems.contains(where: { $0.scopedID == activeFeedID }) {
                if feedItems.isEmpty {
                    activeFeedID = nil
                } else {
                    let targetIdx = min(oldActiveIdx, feedItems.count - 1)
                    activeFeedID = feedItems[targetIdx].scopedID
                }
            }
            let currentIdx = activeFeedID.flatMap { id in
                feedItems.firstIndex(where: { $0.scopedID == id })
            } ?? 0
            if feedItems.count - 1 - currentIdx < 2 {
                requestAppendFeedItems(count: 2)
            }
        }

        let currentCardID = exploreCards.indices.contains(galleryIndex) ? exploreCards[galleryIndex].scopedID : nil
        let beforeExplore = exploreCards.count
        exploreCards.removeAll { owned in
            owned.item.kind == "image"
                ? router.isImageDeleted(owned.item.itemID, macID: owned.macID)
                : router.isVideoDeleted(owned.item.itemID, macID: owned.macID)
        }
        if exploreCards.count != beforeExplore {
            galleryIndex = currentCardID.flatMap { id in exploreCards.firstIndex { $0.scopedID == id } }
                ?? max(0, min(galleryIndex, exploreCards.count - 1))
            if exploreCards.isEmpty && (mode == .gallery || mode == .zoomWall) {
                scheduleOpenExploreSession(scope: exploreScope)
            }
        }
    }

    private func makeImageCard(from item: ShortFeedItem) -> ImageCard {
        ImageCard(
            id: item.itemID,
            title: item.title,
            name: item.title,
            width: item.width,
            height: item.height,
            isFavorite: item.isFavorite,
            isLiked: item.isLiked,
            thumbPath: item.thumbPath,
            mediaPath: item.mediaPath,
            tags: item.tags
        )
    }

    private func openShortFeedPhoto(_ owned: Owned<ShortFeedItem>, openSameDirectory: Bool = false) {
        let sameMacImages = feedItems
            .filter { $0.macID == owned.macID && $0.item.kind == "image" }
            .map { makeImageCard(from: $0.item) }
        let initialIdx = sameMacImages.firstIndex(where: { $0.id == owned.item.itemID }) ?? 0
        let list = sameMacImages.isEmpty ? [makeImageCard(from: owned.item)] : sameMacImages
        photoViewerPresentation = PhotoViewerPresentation(
            macID: owned.macID,
            images: list,
            initialIndex: initialIdx,
            source: .shortFeed,
            openSameDirectory: openSameDirectory
        )
    }

    private func fetchMoreShortFeedImages(for macID: String, count: Int) async -> [ImageCard] {
        guard let session = fleet.session(for: macID) else { return [] }
        let localScopeKey = selectedScope?.perMacKey[macID] ?? "all"
        let gen = feedGeneration
        var added: [ImageCard] = []
        for _ in 0..<count {
            let exclude = shortFeedExcludeKeys(for: macID)
            do {
                let next = try await session.api.fetchShortFeedNext(
                    scope: localScopeKey,
                    media: "image",
                    exclude: exclude
                )
                guard !Task.isCancelled, gen == feedGeneration else { break }
                guard next.kind == "image" else { continue }
                if !feedItems.contains(where: { $0.macID == macID && $0.item.itemKey == next.itemKey }) {
                    feedItems.append(Owned(macID: macID, item: next))
                    router.recordShortFeedSeen(next.itemKey, macID: macID)
                    added.append(makeImageCard(from: next))
                }
            } catch {
                break
            }
        }
        return added
    }

    // MARK: - Explore Session Actions (Per-Mac Sessions + Weighted Interleave)

    private func scheduleOpenExploreSession(scope: String) {
        exploreTask?.cancel()
        exploreGeneration &+= 1
        let gen = exploreGeneration
        let task = Task { @MainActor in
            await executeOpenExploreSession(scope: scope, generation: gen)
        }
        exploreTask = task
    }

    private func performOpenExploreSession(scope: String) async {
        exploreTask?.cancel()
        exploreGeneration &+= 1
        let gen = exploreGeneration
        let task = Task { @MainActor in
            await executeOpenExploreSession(scope: scope, generation: gen)
        }
        exploreTask = task
        await task.value
    }

    @MainActor
    private func executeOpenExploreSession(scope: String, generation gen: UInt64) async {
        let sessions = fleet.queryableActiveSessions
        zoomWallExhausted = false
        isAutoAdvancingExplore = false
        isLoadingExplore = true
        exploreError = nil
        galleryIndex = 0
        defer {
            if gen == exploreGeneration {
                isLoadingExplore = false
            }
        }

        guard !sessions.isEmpty else {
            if gen == exploreGeneration {
                exploreSessions = [:]
                exploreSessionOrder = []
                exploreCards = []
                exploreFailedMacIDs = []
            }
            return
        }

        enum OpenOutcome: Sendable {
            case success(ExploreResult, [ExploreCard], Int)
            case failure(String)
        }

        let results: [(Int, String, OpenOutcome)] = await withTaskGroup(of: (Int, String, OpenOutcome).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let client = session.api
                group.addTask {
                    do {
                        let res = try await client.openExplore(scope: scope)
                        var items = res.items
                        var remaining = res.remaining
                        if items.isEmpty {
                            let batch = try await client.fetchExploreItems(
                                ExploreItemsRequest(scope: scope, sessionID: res.sessionID, count: 24)
                            )
                            items = batch.items
                            remaining = batch.remaining
                        }
                        return (idx, macID, .success(res, items, remaining))
                    } catch {
                        return (idx, macID, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, String, OpenOutcome)] = []
            collected.reserveCapacity(sessions.count)
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled, gen == exploreGeneration else { return }

        var newStates: [String: PerMacExploreSession] = [:]
        var newOrder: [String] = []
        var failed: [String] = []
        var firstError: String?
        var successCount = 0

        for (_, macID, outcome) in results {
            newOrder.append(macID)
            switch outcome {
            case .success(let res, let items, let remaining):
                successCount += 1
                newStates[macID] = PerMacExploreSession(
                    macID: macID,
                    sessionID: res.sessionID,
                    round: max(1, res.round),
                    total: res.total,
                    remaining: remaining,
                    buffer: items,
                    emitted: 0,
                    exhausted: items.isEmpty && remaining == 0,
                    failed: false
                )
            case .failure(let message):
                failed.append(macID)
                if firstError == nil { firstError = message }
                newStates[macID] = PerMacExploreSession(
                    macID: macID,
                    sessionID: "",
                    round: 1,
                    total: 0,
                    remaining: 0,
                    buffer: [],
                    emitted: 0,
                    exhausted: true,
                    failed: true
                )
            }
        }

        exploreSessions = newStates
        exploreSessionOrder = newOrder
        exploreFailedMacIDs = failed

        if successCount == 0 {
            exploreCards = []
            exploreError = firstError ?? "探索加载失败"
            return
        }

        let batch = drawWeightedExploreBatch(limit: 24, existingKeys: [])
        exploreCards = batch
        if mode == .gallery, let first = exploreCards.first {
            Task { await markExplorePresented(first) }
        }
    }

    private func scheduleAdvanceExploreBatch(action: String) {
        guard !isLoadingExplore && !isAutoAdvancingExplore else { return }
        exploreTask?.cancel()
        exploreGeneration &+= 1
        let gen = exploreGeneration
        let task = Task { @MainActor in
            await executeAdvanceExploreBatch(action: action, generation: gen)
        }
        exploreTask = task
    }

    private func performAdvanceExploreBatch(action: String) async {
        guard !isLoadingExplore && !isAutoAdvancingExplore else { return }
        exploreTask?.cancel()
        exploreGeneration &+= 1
        let gen = exploreGeneration
        let task = Task { @MainActor in
            await executeAdvanceExploreBatch(action: action, generation: gen)
        }
        exploreTask = task
        await task.value
    }

    @MainActor
    private func executeAdvanceExploreBatch(action: String, generation gen: UInt64) async {
        let scope = exploreScope
        zoomWallExhausted = false
        isLoadingExplore = true
        defer {
            if gen == exploreGeneration {
                isLoadingExplore = false
            }
        }

        let activeSessions = fleet.queryableActiveSessions
        guard !activeSessions.isEmpty else { return }

        var displayedByMac: [String: [ExploreCard]] = [:]
        for owned in exploreCards {
            displayedByMac[owned.macID, default: []].append(owned.item)
        }

        // For "advance", only advance Macs that aren't failed; for "next_round", retry all active Macs.
        let targets: [MacSession] = activeSessions.filter { session in
            if action == "next_round" { return true }
            return exploreSessions[session.macID]?.failed != true
        }
        let targetSessions = targets.isEmpty ? activeSessions : targets
        let sessionSnapshot = exploreSessions

        enum AdvanceOutcome: Sendable {
            case success(ExploreResult, [ExploreCard], Int)
            case failure(String)
        }

        let results: [(Int, String, AdvanceOutcome)] = await withTaskGroup(of: (Int, String, AdvanceOutcome).self) { group in
            for (idx, session) in targetSessions.enumerated() {
                let macID = session.macID
                let client = session.api
                let prior = sessionSnapshot[macID]
                let macCards = displayedByMac[macID] ?? []
                let macKeys = macCards.map(\.itemKey)
                let macEntryIDs = macCards.map(\.entryID).filter { $0 > 0 }
                let sid = prior?.sessionID ?? ""

                group.addTask {
                    do {
                        let updated = try await client.updateExplore(
                            ExploreUpdateRequest(
                                scope: scope,
                                action: action,
                                itemKeys: action == "advance" ? macKeys : nil,
                                entryIDs: action == "advance" ? macEntryIDs : nil,
                                sessionID: sid.isEmpty ? nil : sid
                            )
                        )
                        var items = updated.items
                        var remaining = updated.remaining
                        if items.isEmpty {
                            let batch = try await client.fetchExploreItems(
                                ExploreItemsRequest(
                                    scope: scope,
                                    sessionID: updated.sessionID,
                                    count: 24,
                                    excludeKeys: macKeys
                                )
                            )
                            items = batch.items
                            remaining = batch.remaining
                        }
                        return (idx, macID, .success(updated, items, remaining))
                    } catch {
                        return (idx, macID, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, String, AdvanceOutcome)] = []
            collected.reserveCapacity(targetSessions.count)
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled, gen == exploreGeneration, exploreScope == scope else { return }

        var failed = Set(exploreFailedMacIDs)
        var firstError: String?
        var successCount = 0

        for (_, macID, outcome) in results {
            switch outcome {
            case .success(let updated, let items, let remaining):
                successCount += 1
                failed.remove(macID)
                let prevRound = exploreSessions[macID]?.round ?? 1
                let nextRound = action == "next_round"
                    ? max(prevRound + 1, updated.round)
                    : max(prevRound, updated.round)
                exploreSessions[macID] = PerMacExploreSession(
                    macID: macID,
                    sessionID: updated.sessionID,
                    round: max(1, nextRound),
                    total: updated.total,
                    remaining: remaining,
                    buffer: items,
                    emitted: 0,
                    exhausted: items.isEmpty && remaining == 0,
                    failed: false
                )
            case .failure(let message):
                failed.insert(macID)
                if firstError == nil { firstError = message }
                if var existing = exploreSessions[macID] {
                    existing.failed = true
                    exploreSessions[macID] = existing
                }
            }
        }

        exploreSessionOrder = activeSessions.map(\.macID)
        exploreFailedMacIDs = exploreSessionOrder.filter { failed.contains($0) }

        if successCount == 0 {
            if !exploreCards.isEmpty && galleryIndex >= exploreCards.count {
                galleryIndex = exploreCards.count - 1
            }
            router.showToast(firstError ?? "换一批失败", isError: true)
            return
        }

        let batch = drawWeightedExploreBatch(limit: 24, existingKeys: [])
        exploreCards = batch
        galleryIndex = 0
        if mode == .gallery, let first = exploreCards.first {
            Task { await markExplorePresented(first) }
        }
    }

    /// Marks current Zoom Wall batch seen per Mac and appends the next weighted-interleaved batch.
    @MainActor
    private func autoAppendZoomWallBatch() async {
        guard mode == .zoomWall, !exploreCards.isEmpty, !isLoadingExplore,
              !isAutoAdvancingExplore, !zoomWallExhausted else { return }
        isAutoAdvancingExplore = true
        let gen = exploreGeneration
        let scope = exploreScope
        defer {
            if gen == exploreGeneration {
                isAutoAdvancingExplore = false
            }
        }

        let existingScopedKeys = Set(exploreCards.map { "\($0.macID):\($0.item.itemKey)" })

        // First drain any already-buffered cards from per-Mac sessions before issuing network calls.
        let bufferedFresh = drawWeightedExploreBatch(limit: 24, existingKeys: existingScopedKeys)
        if !bufferedFresh.isEmpty {
            exploreCards.append(contentsOf: bufferedFresh)
            return
        }

        // Refill non-failed, non-exhausted Macs with empty buffers.
        let refillMacIDs = exploreSessionOrder.filter { macID in
            guard let state = exploreSessions[macID] else { return false }
            return !state.failed && !state.exhausted && state.buffer.isEmpty
        }
        guard !refillMacIDs.isEmpty else {
            zoomWallExhausted = true
            return
        }

        var displayedByMac: [String: [ExploreCard]] = [:]
        for owned in exploreCards {
            displayedByMac[owned.macID, default: []].append(owned.item)
        }
        let sessionSnapshot = exploreSessions

        enum RefillOutcome: Sendable {
            case success(ExploreResult, [ExploreCard], Int, Bool)
            case failure(String)
        }

        let results: [(Int, String, RefillOutcome)] = await withTaskGroup(of: (Int, String, RefillOutcome).self) { group in
            for (idx, macID) in refillMacIDs.enumerated() {
                guard let session = fleet.session(for: macID), let state = sessionSnapshot[macID] else { continue }
                let client = session.api
                let macCards = displayedByMac[macID] ?? []
                let macKeys = macCards.map(\.itemKey)
                let macEntryIDs = macCards.map(\.entryID).filter { $0 > 0 }
                let displayedCount = macCards.count
                let sid = state.sessionID

                group.addTask {
                    do {
                        var updated = try await client.updateExplore(
                            ExploreUpdateRequest(
                                scope: scope,
                                action: "advance",
                                itemKeys: macKeys,
                                entryIDs: macEntryIDs,
                                sessionID: sid.isEmpty ? nil : sid
                            )
                        )
                        var items = updated.items
                        var remaining = updated.remaining
                        var macExhausted = false

                        let existingSet = Set(macKeys)
                        var hasFresh = items.contains { !existingSet.contains($0.itemKey) }
                        if !hasFresh {
                            let batch = try await client.fetchExploreItems(
                                ExploreItemsRequest(scope: scope, sessionID: updated.sessionID, count: 24, excludeKeys: macKeys)
                            )
                            items = batch.items
                            remaining = batch.remaining
                            hasFresh = items.contains { !existingSet.contains($0.itemKey) }
                        }

                        if !hasFresh && remaining == 0 {
                            if updated.total > 0 && displayedCount >= updated.total {
                                macExhausted = true
                            } else {
                                updated = try await client.updateExplore(
                                    ExploreUpdateRequest(scope: scope, action: "next_round", sessionID: updated.sessionID)
                                )
                                items = updated.items
                                remaining = updated.remaining
                                macExhausted = !items.contains { !existingSet.contains($0.itemKey) }
                            }
                        }

                        return (idx, macID, .success(updated, items, remaining, macExhausted))
                    } catch {
                        return (idx, macID, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, String, RefillOutcome)] = []
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled, gen == exploreGeneration, exploreScope == scope else { return }

        var failed = Set(exploreFailedMacIDs)
        for (_, macID, outcome) in results {
            switch outcome {
            case .success(let updated, let items, let remaining, let macExhausted):
                failed.remove(macID)
                if var state = exploreSessions[macID] {
                    state.sessionID = updated.sessionID
                    state.round = max(state.round, updated.round)
                    state.total = updated.total
                    state.remaining = remaining
                    state.buffer = items
                    state.exhausted = macExhausted
                    state.failed = false
                    exploreSessions[macID] = state
                }
            case .failure:
                failed.insert(macID)
                if var state = exploreSessions[macID] {
                    state.failed = true
                    state.exhausted = true
                    exploreSessions[macID] = state
                }
            }
        }
        exploreFailedMacIDs = exploreSessionOrder.filter { failed.contains($0) }

        let fresh = drawWeightedExploreBatch(limit: 24, existingKeys: existingScopedKeys)
        if !fresh.isEmpty {
            exploreCards.append(contentsOf: fresh)
        } else {
            let anyRemaining = exploreSessions.values.contains { !$0.failed && !$0.exhausted }
            if !anyRemaining {
                zoomWallExhausted = true
            }
        }
    }

    /// Draws up to `limit` fresh cards across per-Mac buffers weighted by each Mac's `total`
    /// while mutating per-Mac buffers and `emitted` counters proportionally.
    @MainActor
    private func drawWeightedExploreBatch(limit: Int, existingKeys: Set<String>) -> [Owned<ExploreCard>] {
        guard limit > 0 else { return [] }
        var seen = existingKeys
        var output: [Owned<ExploreCard>] = []
        output.reserveCapacity(limit)

        // Filter out already-seen or deleted cards from the front of each buffer on demand.
        func popNextFresh(macID: String) -> ExploreCard? {
            guard var state = exploreSessions[macID] else { return nil }
            defer { exploreSessions[macID] = state }
            while !state.buffer.isEmpty {
                let card = state.buffer.removeFirst()
                let deleted = card.kind == "image"
                    ? router.isImageDeleted(card.itemID, macID: macID)
                    : router.isVideoDeleted(card.itemID, macID: macID)
                let scopedKey = "\(macID):\(card.itemKey)"
                if !deleted && seen.insert(scopedKey).inserted {
                    state.emitted += 1
                    return card
                }
            }
            return nil
        }

        while output.count < limit {
            var bestMacID: String?
            var bestOrder: Int = 0
            var bestEmitted: Int = 0
            var bestWeight: Int = 1

            for (order, macID) in exploreSessionOrder.enumerated() {
                guard let state = exploreSessions[macID], !state.failed, !state.buffer.isEmpty else { continue }
                let weight = max(1, state.total)
                if bestMacID == nil {
                    bestMacID = macID
                    bestOrder = order
                    bestEmitted = state.emitted
                    bestWeight = weight
                } else {
                    let lhs = Int64(state.emitted) * Int64(bestWeight)
                    let rhs = Int64(bestEmitted) * Int64(weight)
                    if lhs < rhs || (lhs == rhs && order < bestOrder) {
                        bestMacID = macID
                        bestOrder = order
                        bestEmitted = state.emitted
                        bestWeight = weight
                    }
                }
            }

            guard let chosenMacID = bestMacID else { break }
            if let card = popNextFresh(macID: chosenMacID) {
                output.append(Owned(macID: chosenMacID, item: card))
            }
        }

        return output
    }

    @MainActor
    private func markExplorePresented(_ owned: Owned<ExploreCard>) async {
        let macID = owned.macID
        guard let session = fleet.session(for: macID) else { return }
        let gen = exploreGeneration
        let scope = exploreScope
        let sid = exploreSessions[macID]?.sessionID
        let card = owned.item
        guard let updated = try? await session.api.updateExplore(
            ExploreUpdateRequest(
                scope: scope,
                action: "present",
                itemKey: card.itemKey,
                itemID: card.itemID,
                kind: card.kind,
                sessionID: (sid?.isEmpty == false) ? sid : nil
            )
        ) else { return }
        guard gen == exploreGeneration, exploreScope == scope else { return }
        if var state = exploreSessions[macID] {
            state.sessionID = updated.sessionID
            state.round = max(state.round, updated.round)
            state.total = updated.total
            state.remaining = updated.remaining
            exploreSessions[macID] = state
        }
    }

    @MainActor
    private func fetchMoreExploreImages(for macID: String) async -> [ImageCard] {
        guard let session = fleet.session(for: macID), !isLoadingExplore, !isAutoAdvancingExplore else {
            return []
        }
        isAutoAdvancingExplore = true
        let gen = exploreGeneration
        let scope = exploreScope
        defer {
            if gen == exploreGeneration {
                isAutoAdvancingExplore = false
            }
        }

        do {
            for _ in 0..<3 {
                let macDisplayed = exploreCards.filter { $0.macID == macID }.map(\.item)
                let macKeys = macDisplayed.map(\.itemKey)
                let macEntryIDs = macDisplayed.map(\.entryID).filter { $0 > 0 }
                let sid = exploreSessions[macID]?.sessionID ?? ""

                var updated = try await session.api.updateExplore(
                    ExploreUpdateRequest(
                        scope: scope,
                        action: "advance",
                        itemKeys: macKeys,
                        entryIDs: macEntryIDs,
                        sessionID: sid.isEmpty ? nil : sid
                    )
                )
                guard !Task.isCancelled, gen == exploreGeneration, exploreScope == scope else { return [] }

                if updated.items.isEmpty {
                    let batch = try await session.api.fetchExploreItems(
                        ExploreItemsRequest(scope: scope, sessionID: updated.sessionID, excludeKeys: macKeys)
                    )
                    guard !Task.isCancelled, gen == exploreGeneration, exploreScope == scope else { return [] }
                    updated.items = batch.items
                    updated.remaining = batch.remaining
                    if updated.items.isEmpty && updated.remaining == 0 {
                        updated = try await session.api.updateExplore(
                            ExploreUpdateRequest(scope: scope, action: "next_round", sessionID: updated.sessionID)
                        )
                        guard !Task.isCancelled, gen == exploreGeneration, exploreScope == scope else { return [] }
                    }
                }

                if var state = exploreSessions[macID] {
                    state.sessionID = updated.sessionID
                    state.round = max(state.round, updated.round)
                    state.total = updated.total
                    state.remaining = updated.remaining
                    exploreSessions[macID] = state
                }

                var existingKeys = Set(exploreCards.filter { $0.macID == macID }.map(\.item.itemKey))
                let fresh = updated.items.filter { card in
                    let deleted = card.kind == "image"
                        ? router.isImageDeleted(card.itemID, macID: macID)
                        : router.isVideoDeleted(card.itemID, macID: macID)
                    return !deleted && existingKeys.insert(card.itemKey).inserted
                }
                exploreCards.append(contentsOf: fresh.map { Owned(macID: macID, item: $0) })
                let newImages = fresh.filter { $0.kind == "image" }.map(makeImageCard(from:))
                if !newImages.isEmpty {
                    return newImages
                }
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
        return []
    }

    private func makeImageCard(from card: ExploreCard) -> ImageCard {
        ImageCard(
            id: card.itemID,
            title: card.title,
            name: card.title,
            width: card.width,
            height: card.height,
            isFavorite: card.isFavorite,
            thumbPath: card.thumbPath,
            mediaPath: card.mediaPath
        )
    }

    private func openExploreCardDetail(_ owned: Owned<ExploreCard>, openSameDirectory: Bool = false) {
        if owned.item.kind == "image" {
            let sameMacImages = exploreCards
                .filter { $0.macID == owned.macID && $0.item.kind == "image" }
                .map { makeImageCard(from: $0.item) }
            let idx = sameMacImages.firstIndex(where: { $0.id == owned.item.itemID }) ?? 0
            let list = sameMacImages.isEmpty ? [makeImageCard(from: owned.item)] : sameMacImages
            photoViewerPresentation = PhotoViewerPresentation(
                macID: owned.macID,
                images: list,
                initialIndex: idx,
                source: .explore,
                openSameDirectory: openSameDirectory
            )
        } else {
            router.openVideo(owned.item.itemID, macID: owned.macID)
        }
    }

    private func exploreScopeTitle(_ scope: String) -> String {
        switch scope {
        case "all": return "全库探索"
        case "videos": return "仅视频"
        case "images": return "仅图片"
        case "favorites": return "仅收藏"
        default: return scope
        }
    }
}

// MARK: - Merged Short Feed Scope Sheet

private struct MergedShortFeedScopeSheet: View {
    let loadScopesForMedia: (String) async -> [MergedShortFeedScope]
    let onApply: (String, String, [MergedShortFeedScope]) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var scopes: [MergedShortFeedScope]
    @State private var draftScopeID: String
    @State private var draftMedia: String
    @State private var scopeLoadGeneration: UInt64 = 0

    init(
        initialScopes: [MergedShortFeedScope],
        initialScopeID: String,
        initialMedia: String,
        loadScopesForMedia: @escaping (String) async -> [MergedShortFeedScope],
        onApply: @escaping (String, String, [MergedShortFeedScope]) -> Void
    ) {
        self._scopes = State(initialValue: initialScopes)
        self._draftScopeID = State(initialValue: initialScopeID)
        self._draftMedia = State(initialValue: initialMedia)
        self.loadScopesForMedia = loadScopesForMedia
        self.onApply = onApply
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("媒体类型")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        HStack(spacing: 8) {
                            ForEach([("all", "全部"), ("video", "仅视频"), ("image", "仅图片")], id: \.0) { pair in
                                Button {
                                    if draftMedia != pair.0 {
                                        draftMedia = pair.0
                                        reloadScopes(for: pair.0)
                                    }
                                } label: {
                                    Text(pair.1)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .cinemaPill(active: draftMedia == pair.0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .cinemaCard()

                    VStack(alignment: .leading, spacing: 10) {
                        Text("探索范围")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)

                        if scopes.isEmpty {
                            Text("正在读取可用范围，或保持默认「全库」范围。")
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(scopes) { scope in
                                    let active = draftScopeID == scope.id
                                    Button {
                                        draftScopeID = scope.id
                                    } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(scope.name)
                                                    .font(CinemaTheme.cardTitle(14))
                                                    .foregroundStyle(active ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
                                                if !scope.description.isEmpty {
                                                    Text(scope.description)
                                                        .font(CinemaTheme.caption(11))
                                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                                }
                                            }
                                            Spacer()
                                            Text("\(scope.totalCount)")
                                                .font(CinemaTheme.metadata(12))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                            if active {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(CinemaTheme.amber)
                                            }
                                        }
                                        .padding(12)
                                        .background(active ? CinemaTheme.amber.opacity(0.12) : CinemaTheme.surfaceElevated)
                                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                                                .stroke(active ? CinemaTheme.amber.opacity(0.55) : CinemaTheme.hairline, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("随心刷范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") {
                        dismiss()
                        onApply(draftScopeID, draftMedia, scopes)
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CinemaTheme.amber)
                }
            }
            .task {
                if scopes.isEmpty {
                    reloadScopes(for: draftMedia)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func reloadScopes(for media: String) {
        scopeLoadGeneration &+= 1
        let gen = scopeLoadGeneration
        Task { @MainActor in
            let loaded = await loadScopesForMedia(media)
            guard gen == scopeLoadGeneration else { return }
            scopes = loaded
            if !loaded.contains(where: { $0.id == draftScopeID }) {
                draftScopeID = loaded.first(where: { $0.perMacKey.values.contains("all") })?.id ?? loaded.first?.id ?? ""
            }
        }
    }
}

// MARK: - Merged Explore Rating Sheet

private struct MergedExploreRatingSheet: View {
    let item: ShortFeedItem
    let onSave: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rating: Double = 8.0

    var body: some View {
        VStack(spacing: 16) {
            Text(item.title.isEmpty ? "为当前内容评分" : item.title)
                .font(CinemaTheme.sectionTitle(16))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(1)

            Text(rating > 0 ? String(format: "%.1f / 10", rating) : "未评分")
                .font(CinemaTheme.metadata(22))
                .foregroundStyle(CinemaTheme.amberBright)

            Slider(value: $rating, in: 0...10, step: 0.5)
                .tint(CinemaTheme.amber)
                .padding(.horizontal, 12)

            HStack(spacing: 12) {
                Button("清除评分") {
                    onSave(0)
                    dismiss()
                }
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Capsule())

                Button("保存评分") {
                    onSave(rating)
                    dismiss()
                }
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(CinemaTheme.canvas)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(CinemaTheme.amberGradient)
                .clipShape(Capsule())
            }
        }
        .padding(20)
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}
