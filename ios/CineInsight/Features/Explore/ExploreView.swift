import SwiftUI
import UIKit

/// Obsidian Dark Cinema Visual Discovery: Short Feed (随心刷), Gallery (画廊), and Zoom Wall (媒体墙).
struct ExploreView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    enum ExploreMode: Int, CaseIterable, Identifiable {
        case shortFeed = 0
        case gallery = 1
        case zoomWall = 2

        var id: Int { rawValue }
        var title: String {
            switch self {
            case .shortFeed: return "随心刷"
            case .gallery: return "画廊"
            case .zoomWall: return "媒体墙"
            }
        }
    }

    @State private var mode: ExploreMode = .shortFeed

    // MARK: - Short Feed State
    @State private var feedItems: [ShortFeedItem] = []
    @State private var activeFeedID: String?
    @State private var feedScopes: [ShortFeedScope] = []
    @State private var currentFeedScope: String = "all"
    @State private var currentFeedMedia: String = "all"
    @State private var showFeedScopeSheet: Bool = false
    @State private var isLoadingFeed: Bool = false
    @State private var feedError: String?
    @State private var ratingTargetItem: ShortFeedItem?
    @State private var trashTargetItem: ShortFeedItem?

    // MARK: - Gallery & Zoom Wall State
    @State private var exploreScope: String = "all"
    @State private var exploreSessionID: String = ""
    @State private var exploreRound: Int = 1
    @State private var exploreTotal: Int = 0
    @State private var exploreRemaining: Int = 0
    @State private var exploreCards: [ExploreCard] = []
    @State private var latestExploreBatch: [ExploreCard] = []
    @State private var galleryIndex: Int = 0
    @State private var zoomColumns: Double = 3
    @State private var isLoadingExplore: Bool = false
    @State private var isAutoAdvancingExplore: Bool = false
    @State private var zoomWallExhausted: Bool = false
    @State private var exploreError: String?

    @State private var photoViewerPresentation: PhotoViewerPresentation?

    private enum PhotoViewerSource { case shortFeed, explore }

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let images: [ImageCard]
        let initialIndex: Int
        var source: PhotoViewerSource = .explore
        var openSameDirectory: Bool = false
    }

    init() {}

    var body: some View {
        if fleet.mode == .merged {
            MergedExploreView()
        } else {
            singleModeBody
        }
    }

    private var singleModeBody: some View {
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

            // Floating translucent top mode switcher
            floatingModeHeader
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
        .navigationBarHidden(true)
        .task {
            if feedItems.isEmpty {
                await loadInitialShortFeed()
            }
        }
        .onChange(of: mode) { _, newMode in
            if (newMode == .gallery || newMode == .zoomWall) && exploreCards.isEmpty {
                Task { await openExploreSession(scope: exploreScope) }
            }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            pruneDeletedExploreItems()
        }
        .sheet(isPresented: $showFeedScopeSheet) {
            ShortFeedScopeSheet(
                scopes: feedScopes,
                selectedScope: $currentFeedScope,
                selectedMedia: $currentFeedMedia
            ) {
                Task {
                    feedItems.removeAll()
                    activeFeedID = nil
                    await loadInitialShortFeed()
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $ratingTargetItem) { item in
            ExploreRatingSheet(item: item) { newRating in
                Task { await rateFeedItem(item, rating: newRating) }
            }
            .presentationDetents([.height(230)])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            "将当前内容移入 Mac 废纸篓？",
            isPresented: Binding(
                get: { trashTargetItem != nil },
                set: { if !$0 { trashTargetItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("仅从片库移除（保留磁盘文件）") {
                if let target = trashTargetItem {
                    Task { await trashFeedItem(target, deleteFile: false) }
                }
            }
            Button("移入 Mac 废纸篓并移除", role: .destructive) {
                if let target = trashTargetItem {
                    Task { await trashFeedItem(target, deleteFile: true) }
                }
            }
            Button("取消", role: .cancel) { trashTargetItem = nil }
        }
        .fullScreenCover(item: $photoViewerPresentation) { presentation in
            PhotoViewerSheet(
                images: presentation.images,
                initialIndex: presentation.initialIndex,
                initialOpenSameDirectory: presentation.openSameDirectory,
                onCurrentImageChanged: { card in
                    switch presentation.source {
                    case .shortFeed:
                        if let match = feedItems.first(where: { $0.kind == "image" && $0.itemID == card.id }) {
                            activeFeedID = match.id
                        }
                    case .explore:
                        if let idx = exploreCards.firstIndex(where: { $0.kind == "image" && $0.itemID == card.id }) {
                            galleryIndex = idx
                            let match = exploreCards[idx]
                            Task { await markExplorePresented(match) }
                        }
                    }
                },
                onRequestMoreImages: {
                    switch presentation.source {
                    case .shortFeed:
                        return await fetchMoreShortFeedImages(count: 3)
                    case .explore:
                        return await fetchMoreExploreImages()
                    }
                }
            )
            .macSession(api.macID)
        }
    }

    // MARK: - Top Floating Pill Switcher

    private var floatingModeHeader: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(ExploreMode.allCases) { item in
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
                    Task {
                        if feedScopes.isEmpty, let loaded = try? await api.fetchShortFeedScopes() {
                            feedScopes = loaded
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .semibold))
                        Text(currentScopeDisplayTitle)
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
                            Task { await openExploreSession(scope: scope) }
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

    private var currentScopeDisplayTitle: String {
        if let found = feedScopes.first(where: { $0.key == currentFeedScope }) {
            return found.name
        }
        return "范围"
    }

    private func switchMode(_ target: ExploreMode) {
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
                            Task { await loadInitialShortFeed() }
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
                        ForEach(feedItems) { item in
                            shortFeedPage(item)
                                .containerRelativeFrame([.horizontal, .vertical])
                                .id(item.id)
                                .onAppear {
                                    router.recordShortFeedSeen(item.itemKey)
                                    if item.id == feedItems.last?.id || feedItems.suffix(2).contains(where: { $0.id == item.id }) {
                                        Task { await appendNextFeedItems(count: 2) }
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

    private func shortFeedPage(_ item: ShortFeedItem) -> some View {
        ZStack {
            // Constrained background canvas so landscape thumbnails with `.fill` never
            // stretch the ZStack wider than the screen and push metadata/rail off-screen.
            Color.black
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if item.kind == "image" {
                        let angle = router.imageRotation(for: item.itemID)
                        GeometryReader { geo in
                            let isQuarterTurn = (angle % 180) != 0
                            PinnedAsyncImage(
                                path: router.versionedImagePath(item.effectiveMediaPath, imageID: item.itemID),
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
                            // Subtle ambient backdrop so full-frame landscape videos never look cropped or stark.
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
                        openShortFeedPhoto(item)
                    } else {
                        router.playVideo(
                            id: item.itemID,
                            title: item.title,
                            sourceVersion: item.sourceVersion,
                            startPosition: item.position,
                            duration: item.duration
                        )
                    }
                }
                .simultaneousGesture(shortFeedModeGesture)

            // Bottom readability gradient strictly ignores touches so it never blocks the center play trigger.
            VStack {
                Spacer()
                CinemaTheme.heroBottomGradient
                    .frame(height: 300)
            }
            .allowsHitTesting(false)

            // Metadata + Right action rail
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
                                                segment: item.kind == "image" ? 1 : 0
                                            )
                                        })
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Right-hand frosted glass action rail
                    VStack(spacing: 14) {
                        railButton(
                            icon: item.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                            label: "点赞",
                            tint: item.isLiked ? CinemaTheme.amberBright : CinemaTheme.inkPrimary
                        ) {
                            Task { await toggleFeedLike(item) }
                        }

                        railButton(
                            icon: item.isFavorite ? "heart.fill" : "heart",
                            label: "收藏",
                            tint: item.isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary
                        ) {
                            Task { await toggleFeedFavorite(item) }
                        }

                        railButton(
                            icon: "star",
                            label: "评分",
                            tint: CinemaTheme.inkPrimary
                        ) {
                            ratingTargetItem = item
                        }

                        railButton(
                            icon: item.kind == "image" ? "arrow.up.left.and.arrow.down.right" : "info.circle",
                            label: "详情",
                            tint: CinemaTheme.inkPrimary
                        ) {
                            if item.kind == "image" {
                                openShortFeedPhoto(item)
                            } else {
                                router.openVideo(item.itemID)
                            }
                        }

                        if item.kind == "image" {
                            railButton(icon: "folder", label: "同目录", tint: CinemaTheme.inkPrimary) {
                                openShortFeedPhoto(item, openSameDirectory: true)
                            }
                        }

                        railButton(
                            icon: "trash",
                            label: "移出",
                            tint: CinemaTheme.crimson
                        ) {
                            trashTargetItem = item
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

            // Central Cinema Play Trigger sits ABOVE background & gradient so it is always tappable.
            if item.kind != "image" {
                Button {
                    router.playVideo(
                        id: item.itemID,
                        title: item.title,
                        sourceVersion: item.sourceVersion,
                        startPosition: item.position,
                        duration: item.duration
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

    private var galleryView: some View {
        VStack(spacing: 16) {
            Spacer().frame(height: 54)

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
                    Task { await openExploreSession(scope: exploreScope) }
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
                    Task { await advanceExploreBatch(action: "next_round") }
                }
                Spacer()
            } else {
                TabView(selection: $galleryIndex) {
                    ForEach(Array(exploreCards.enumerated()), id: \.element.id) { idx, card in
                        gallerySpotlightCard(card)
                            .padding(.horizontal, 16)
                            .tag(idx)
                    }

                    // Trailing sentinel page: swiping past the last card automatically advances to the next batch.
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
                        Task { await advanceExploreBatch(action: "advance") }
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await advanceExploreBatch(action: "advance") }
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
                        Task { await advanceExploreBatch(action: "next_round") }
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

    private func gallerySpotlightCard(_ card: ExploreCard) -> some View {
        let thumbPath = card.kind == "image"
            ? router.versionedImagePath(card.effectiveThumbPath, imageID: card.itemID)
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

                        let angle = card.kind == "image" ? router.imageRotation(for: card.itemID) : 0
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
                                duration: card.duration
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
                            openExploreCardSameDirectory(card)
                        } else {
                            openExploreCardDetail(card)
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
        .onTapGesture { openExploreCardDetail(card) }
    }

    // MARK: - 3. Zoom Wall Mode

    private func zoomWallAspectRatio(for card: ExploreCard) -> CGFloat {
        if card.width > 0 && card.height > 0 {
            var w = CGFloat(card.width)
            var h = CGFloat(card.height)
            if card.kind == "image" && (router.imageRotation(for: card.itemID) % 180) != 0 {
                swap(&w, &h)
            }
            return min(1.85, max(0.55, w / h))
        }
        return card.kind == "image" ? 0.82 : 1.5
    }

    private func zoomWallMasonryColumns(count colCount: Int) -> [[ExploreCard]] {
        var columns = Array(repeating: [ExploreCard](), count: colCount)
        var heights = Array(repeating: CGFloat(0), count: colCount)
        for card in exploreCards {
            var minIdx = 0
            for colIdx in 1..<colCount where heights[colIdx] < heights[minIdx] {
                minIdx = colIdx
            }
            columns[minIdx].append(card)
            heights[minIdx] += (1.0 / zoomWallAspectRatio(for: card)) + 0.08
        }
        return columns
    }

    private var zoomWallView: some View {
        VStack(spacing: 12) {
            Spacer().frame(height: 54)

            VStack(spacing: 10) {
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
                        Task { await advanceExploreBatch(action: "advance") }
                    }
                } else {
                    let colCount = max(2, min(4, Int(zoomColumns.rounded())))
                    let columns = zoomWallMasonryColumns(count: colCount)
                    LazyVStack(spacing: 0) {
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(0..<colCount, id: \.self) { colIdx in
                                let colCards = columns[colIdx]
                                LazyVStack(spacing: 6) {
                                    ForEach(colCards) { card in
                                        Button {
                                            openExploreCardDetail(card)
                                        } label: {
                                            Color.clear
                                                .aspectRatio(zoomWallAspectRatio(for: card), contentMode: .fit)
                                                .overlay {
                                                    let thumbPath = card.kind == "image"
                                                        ? router.versionedImagePath(card.effectiveThumbPath, imageID: card.itemID)
                                                        : card.effectiveThumbPath
                                                    PinnedAsyncImage(path: thumbPath, contentMode: .fill)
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
                                        .onAppear {
                                            if colCards.suffix(2).contains(where: { $0.id == card.id }) {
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
                                    Task {
                                        zoomWallExhausted = false
                                        await advanceExploreBatch(action: "next_round")
                                    }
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
            .refreshable {
                if exploreCards.isEmpty {
                    await openExploreSession(scope: exploreScope)
                } else {
                    await advanceExploreBatch(action: "advance")
                }
            }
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

    // MARK: - Actions

    private func loadInitialShortFeed() async {
        isLoadingFeed = true
        feedError = nil
        defer { isLoadingFeed = false }
        await appendNextFeedItems(count: 3)
        if feedItems.isEmpty && feedError == nil {
            feedError = "当前范围没有可探索的内容"
        }
    }

    private func shortFeedExcludeKeys() -> [String] {
        var seen = Set<String>()
        var combined: [String] = []
        // Include both currently loaded cards and persisted recently-seen history across sessions.
        for key in feedItems.map(\.itemKey) + router.recentShortFeedKeys {
            if seen.insert(key).inserted {
                combined.append(key)
            }
        }
        return Array(combined.suffix(120))
    }

    private func appendNextFeedItems(count: Int) async {
        for _ in 0..<count {
            let exclude = shortFeedExcludeKeys()
            do {
                let next = try await api.fetchShortFeedNext(
                    scope: currentFeedScope,
                    media: currentFeedMedia,
                    exclude: exclude
                )
                if !feedItems.contains(where: { $0.itemKey == next.itemKey }) {
                    feedItems.append(next)
                    router.recordShortFeedSeen(next.itemKey)
                    if activeFeedID == nil {
                        activeFeedID = next.id
                    }
                }
            } catch {
                if feedItems.isEmpty {
                    feedError = error.localizedDescription
                }
                break
            }
        }
    }

    private func toggleFeedFavorite(_ item: ShortFeedItem) async {
        let next = !item.isFavorite
        do {
            if item.kind == "image" {
                try await api.patchImage(id: item.itemID, body: ImagePatchRequest(isFavorite: next))
            } else {
                try await api.patchVideo(id: item.itemID, body: VideoPatchRequest(isFavorite: next))
            }
            if let idx = feedItems.firstIndex(where: { $0.id == item.id }) {
                feedItems[idx].isFavorite = next
            }
            router.showToast(next ? "已加入收藏" : "已取消收藏")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func toggleFeedLike(_ item: ShortFeedItem) async {
        let next = !item.isLiked
        do {
            if item.kind == "image" {
                try await api.patchImage(id: item.itemID, body: ImagePatchRequest(isLiked: next))
            } else {
                try await api.patchVideo(id: item.itemID, body: VideoPatchRequest(isFavorite: next))
            }
            if let idx = feedItems.firstIndex(where: { $0.id == item.id }) {
                feedItems[idx].isLiked = next
                if item.kind != "image" {
                    feedItems[idx].isFavorite = next
                }
            }
            router.showToast(next ? "已点赞" : "已取消点赞")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func rateFeedItem(_ item: ShortFeedItem, rating: Double) async {
        do {
            if item.kind == "image" {
                try await api.patchImage(id: item.itemID, body: ImagePatchRequest(rating: rating))
            } else {
                try await api.patchVideo(id: item.itemID, body: VideoPatchRequest(personalRating: rating))
            }
            router.showToast(rating > 0 ? String(format: "已评分 %.1f ★", rating) : "已清除评分")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func trashFeedItem(_ item: ShortFeedItem, deleteFile: Bool) async {
        trashTargetItem = nil
        do {
            if item.kind == "image" {
                try await api.trashImage(id: item.itemID, deleteFile: deleteFile)
            } else {
                try await api.trashVideo(id: item.itemID, deleteFile: deleteFile, sourceVersion: item.sourceVersion)
            }

            let removedIdx = feedItems.firstIndex(where: { $0.id == item.id }) ?? 0
            feedItems.removeAll { $0.id == item.id }
            exploreCards.removeAll { $0.kind == item.kind && $0.itemID == item.itemID }
            if feedItems.isEmpty {
                activeFeedID = nil
            } else {
                let targetIdx = min(removedIdx, feedItems.count - 1)
                activeFeedID = feedItems[targetIdx].id
            }

            if item.kind == "image" {
                router.markImageDeleted(item.itemID)
            } else {
                router.markVideoDeleted(item.itemID)
            }

            router.showToast(deleteFile ? "已移入 Mac 废纸篓" : "已从片库移除")
            let remainingAhead = feedItems.isEmpty ? 0 : (feedItems.count - 1 - min(removedIdx, feedItems.count - 1))
            if remainingAhead < 2 {
                await appendNextFeedItems(count: 2)
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func pruneDeletedExploreItems() {
        let removedFeed = feedItems.contains { item in
            item.kind == "image"
                ? router.isImageDeleted(item.itemID)
                : router.isVideoDeleted(item.itemID)
        }
        if removedFeed {
            let oldActiveIdx = activeFeedID.flatMap { id in
                feedItems.firstIndex(where: { $0.id == id })
            } ?? 0
            feedItems.removeAll { item in
                item.kind == "image"
                    ? router.isImageDeleted(item.itemID)
                    : router.isVideoDeleted(item.itemID)
            }
            if activeFeedID == nil || !feedItems.contains(where: { $0.id == activeFeedID }) {
                if feedItems.isEmpty {
                    activeFeedID = nil
                } else {
                    let targetIdx = min(oldActiveIdx, feedItems.count - 1)
                    activeFeedID = feedItems[targetIdx].id
                }
            }
            let currentIdx = activeFeedID.flatMap { id in
                feedItems.firstIndex(where: { $0.id == id })
            } ?? 0
            if feedItems.count - 1 - currentIdx < 2 {
                Task { await appendNextFeedItems(count: 2) }
            }
        }

        let currentCardID = exploreCards.indices.contains(galleryIndex) ? exploreCards[galleryIndex].id : nil
        let beforeExplore = exploreCards.count
        exploreCards.removeAll { card in
            card.kind == "image"
                ? router.isImageDeleted(card.itemID)
                : router.isVideoDeleted(card.itemID)
        }
        if exploreCards.count != beforeExplore {
            galleryIndex = currentCardID.flatMap { id in exploreCards.firstIndex { $0.id == id } }
                ?? max(0, min(galleryIndex, exploreCards.count - 1))
            if exploreCards.isEmpty && (mode == .gallery || mode == .zoomWall) {
                Task { await openExploreSession(scope: exploreScope) }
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

    private func openShortFeedPhoto(_ item: ShortFeedItem, openSameDirectory: Bool = false) {
        let imageCards = feedItems
            .filter { $0.kind == "image" }
            .map(makeImageCard(from:))
        let initialIdx = imageCards.firstIndex(where: { $0.id == item.itemID }) ?? 0
        let list = imageCards.isEmpty ? [makeImageCard(from: item)] : imageCards
        photoViewerPresentation = PhotoViewerPresentation(
            images: list,
            initialIndex: initialIdx,
            source: .shortFeed,
            openSameDirectory: openSameDirectory
        )
    }

    private func fetchMoreShortFeedImages(count: Int) async -> [ImageCard] {
        var added: [ImageCard] = []
        for _ in 0..<count {
            let exclude = shortFeedExcludeKeys()
            do {
                let next = try await api.fetchShortFeedNext(
                    scope: currentFeedScope,
                    media: "image",
                    exclude: exclude
                )
                guard next.kind == "image" else { continue }
                if !feedItems.contains(where: { $0.itemKey == next.itemKey }) {
                    feedItems.append(next)
                    router.recordShortFeedSeen(next.itemKey)
                    added.append(makeImageCard(from: next))
                }
            } catch {
                break
            }
        }
        return added
    }

    private func openExploreSession(scope: String) async {
        zoomWallExhausted = false
        isLoadingExplore = true
        exploreError = nil
        galleryIndex = 0
        defer { isLoadingExplore = false }

        do {
            let res = try await api.openExplore(scope: scope)
            exploreSessionID = res.sessionID
            exploreRound = max(1, res.round)
            exploreTotal = res.total
            exploreRemaining = res.remaining
            if res.items.isEmpty {
                let batch = try await api.fetchExploreItems(
                    ExploreItemsRequest(scope: scope, sessionID: res.sessionID, count: 24)
                )
                exploreCards = batch.items
                exploreRemaining = batch.remaining
            } else {
                exploreCards = res.items
            }
            latestExploreBatch = exploreCards
            if mode == .gallery, let first = exploreCards.first {
                Task { await markExplorePresented(first) }
            }
        } catch {
            exploreError = error.localizedDescription
        }
    }

    private func advanceExploreBatch(action: String) async {
        guard !isLoadingExplore && !isAutoAdvancingExplore else { return }
        zoomWallExhausted = false
        isLoadingExplore = true
        defer { isLoadingExplore = false }
        let displayedEntryIDs = exploreCards.map(\.entryID).filter { $0 > 0 }
        let displayedKeys = exploreCards.map(\.itemKey)
        do {
            let updated = try await api.updateExplore(
                ExploreUpdateRequest(
                    scope: exploreScope,
                    action: action,
                    itemKeys: action == "advance" ? displayedKeys : nil,
                    entryIDs: action == "advance" ? displayedEntryIDs : nil,
                    sessionID: exploreSessionID
                )
            )
            exploreSessionID = updated.sessionID
            if action == "next_round" {
                exploreRound += 1
            } else {
                exploreRound = max(exploreRound, updated.round)
            }
            exploreTotal = updated.total
            exploreRemaining = updated.remaining
            if !updated.items.isEmpty {
                exploreCards = updated.items
            } else {
                let batch = try await api.fetchExploreItems(
                    ExploreItemsRequest(
                        scope: exploreScope,
                        sessionID: updated.sessionID,
                        count: 24,
                        excludeKeys: displayedKeys
                    )
                )
                exploreCards = batch.items
                exploreRemaining = batch.remaining
            }
            latestExploreBatch = exploreCards
            galleryIndex = 0
            if mode == .gallery, let first = exploreCards.first {
                Task { await markExplorePresented(first) }
            }
        } catch {
            if !exploreCards.isEmpty && galleryIndex >= exploreCards.count {
                galleryIndex = exploreCards.count - 1
            }
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    /// Automatically marks the current Zoom Wall batch seen and appends the next fresh batch on scroll-to-bottom.
    private func autoAppendZoomWallBatch() async {
        guard mode == .zoomWall, !exploreCards.isEmpty, !isLoadingExplore,
              !isAutoAdvancingExplore, !zoomWallExhausted else { return }
        isAutoAdvancingExplore = true
        defer { isAutoAdvancingExplore = false }

        let scope = exploreScope
        let displayedEntryIDs = exploreCards.map(\.entryID).filter { $0 > 0 }
        let displayedKeys = exploreCards.map(\.itemKey)
        var existingKeys = Set(displayedKeys)
        let isFresh: (ExploreCard) -> Bool = { card in
            let deleted = card.kind == "image"
                ? router.isImageDeleted(card.itemID)
                : router.isVideoDeleted(card.itemID)
            return !deleted && existingKeys.insert(card.itemKey).inserted
        }

        do {
            let updated = try await api.updateExplore(
                ExploreUpdateRequest(
                    scope: scope,
                    action: "advance",
                    itemKeys: displayedKeys,
                    entryIDs: displayedEntryIDs,
                    sessionID: exploreSessionID
                )
            )
            guard exploreScope == scope else { return }
            exploreSessionID = updated.sessionID
            exploreRound = max(exploreRound, updated.round)
            exploreTotal = updated.total
            exploreRemaining = updated.remaining
            var batchItems = updated.items
            var fresh = batchItems.filter(isFresh)

            if fresh.isEmpty {
                let batch = try await api.fetchExploreItems(
                    ExploreItemsRequest(scope: scope, sessionID: exploreSessionID, count: 24, excludeKeys: displayedKeys)
                )
                guard exploreScope == scope else { return }
                exploreRemaining = batch.remaining
                batchItems = batch.items
                fresh = batchItems.filter(isFresh)
            }

            if fresh.isEmpty && exploreRemaining == 0 {
                if exploreTotal > 0 && exploreCards.count >= exploreTotal {
                    zoomWallExhausted = true
                } else {
                    let nextRound = try await api.updateExplore(
                        ExploreUpdateRequest(scope: scope, action: "next_round", sessionID: exploreSessionID)
                    )
                    guard exploreScope == scope else { return }
                    exploreSessionID = nextRound.sessionID
                    exploreRound = max(exploreRound + 1, nextRound.round)
                    exploreTotal = nextRound.total
                    exploreRemaining = nextRound.remaining
                    batchItems = nextRound.items
                    fresh = batchItems.filter(isFresh)
                    zoomWallExhausted = fresh.isEmpty
                }
            }

            latestExploreBatch = batchItems
            if !fresh.isEmpty {
                exploreCards.append(contentsOf: fresh)
            }
        } catch {
            if exploreScope == scope {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func markExplorePresented(_ card: ExploreCard) async {
        _ = try? await api.updateExplore(
            ExploreUpdateRequest(
                scope: exploreScope,
                action: "present",
                itemKey: card.itemKey,
                itemID: card.itemID,
                kind: card.kind,
                sessionID: exploreSessionID
            )
        )
    }

    private func fetchMoreExploreImages() async -> [ImageCard] {
        guard !isLoadingExplore && !isAutoAdvancingExplore else { return [] }
        isAutoAdvancingExplore = true
        defer { isAutoAdvancingExplore = false }

        do {
            for _ in 0..<3 {
                let displayedKeys = latestExploreBatch.map(\.itemKey)
                let displayedEntryIDs = latestExploreBatch.map(\.entryID).filter { $0 > 0 }
                var updated = try await api.updateExplore(
                    ExploreUpdateRequest(
                        scope: exploreScope,
                        action: "advance",
                        itemKeys: displayedKeys,
                        entryIDs: displayedEntryIDs,
                        sessionID: exploreSessionID
                    )
                )
                if updated.items.isEmpty {
                    let batch = try await api.fetchExploreItems(
                        ExploreItemsRequest(scope: exploreScope, sessionID: updated.sessionID, excludeKeys: displayedKeys)
                    )
                    updated.items = batch.items
                    updated.remaining = batch.remaining
                    if updated.items.isEmpty && updated.remaining == 0 {
                        updated = try await api.updateExplore(
                            ExploreUpdateRequest(scope: exploreScope, action: "next_round", sessionID: updated.sessionID)
                        )
                        exploreRound += 1
                    }
                }
                exploreSessionID = updated.sessionID
                exploreRound = max(exploreRound, updated.round)
                exploreTotal = updated.total
                exploreRemaining = updated.remaining
                latestExploreBatch = updated.items

                var existingKeys = Set(exploreCards.map(\.itemKey))
                let fresh = updated.items.filter { card in
                    let deleted = card.kind == "image"
                        ? router.isImageDeleted(card.itemID)
                        : router.isVideoDeleted(card.itemID)
                    return !deleted && existingKeys.insert(card.itemKey).inserted
                }
                exploreCards.append(contentsOf: fresh)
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

    private func openExploreCardDetail(_ card: ExploreCard, openSameDirectory: Bool = false) {
        if card.kind == "image" {
            let imageCards = exploreCards
                .filter { $0.kind == "image" }
                .map(makeImageCard(from:))
            let idx = imageCards.firstIndex(where: { $0.id == card.itemID }) ?? 0
            photoViewerPresentation = PhotoViewerPresentation(
                images: imageCards, initialIndex: idx, openSameDirectory: openSameDirectory
            )
        } else {
            router.openVideo(card.itemID)
        }
    }

    private func openExploreCardSameDirectory(_ card: ExploreCard) {
        openExploreCardDetail(card, openSameDirectory: true)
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

// MARK: - Short Feed Scope Sheet

private struct ShortFeedScopeSheet: View {
    let scopes: [ShortFeedScope]
    @Binding var selectedScope: String
    @Binding var selectedMedia: String
    let onApply: () -> Void

    @Environment(\.dismiss) private var dismiss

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
                                    selectedMedia = pair.0
                                } label: {
                                    Text(pair.1)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .cinemaPill(active: selectedMedia == pair.0)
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
                                    let active = selectedScope == scope.key
                                    Button {
                                        selectedScope = scope.key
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
                                            Text("\(scope.count)")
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
                    .padding(14)
                    .cinemaCard()
                }
                .padding(16)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("随心刷范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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

private struct ExploreRatingSheet: View {
    let item: ShortFeedItem
    let onSelect: (Double) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Text(item.title.isEmpty ? "评分" : item.title)
                .font(CinemaTheme.sectionTitle(17))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(1)

            HStack(spacing: 14) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        onSelect(Double(star))
                        dismiss()
                    } label: {
                        Image(systemName: "star.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(CinemaTheme.amber)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button("清除评分") {
                onSelect(0)
                dismiss()
            }
            .font(CinemaTheme.caption(12.5))
            .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CinemaTheme.canvas)
    }
}
