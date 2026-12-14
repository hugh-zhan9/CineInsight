import SwiftUI

/// Obsidian Dark Cinema Screening Room ("放映") home screen.
struct HomeView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    @State private var home: HomeResponse?
    @State private var isLoading: Bool = true
    @State private var isRefreshingTonight: Bool = false
    @State private var errorMessage: String?

    @State private var showAnniversarySheet: Bool = false
    @State private var anniversaryData: AnniversariesResponse?
    @State private var isLoadingAnniversary: Bool = false

    @State private var pulseActiveDot: Bool = false

    private var heroVideo: VideoCard? {
        guard let home else { return nil }
        return home.continueWatching.first
            ?? home.tonightPicks.first
            ?? home.recentlyAdded.first
            ?? home.favorites.first
    }

    private var isHeroResumable: Bool {
        guard let hero = heroVideo else { return false }
        return hero.position > 1 && !hero.isWatched
    }

    var body: some View {
        if fleet.mode == .merged {
            MergedHomeView()
        } else {
            singleModeBody
        }
    }

    private var singleModeBody: some View {
        ZStack(alignment: .top) {
            CinemaTheme.canvas.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 26) {
                    if isLoading && home == nil {
                        loadingSkeleton
                    } else if let home {
                        if let hero = heroVideo {
                            heroStage(hero)
                        } else {
                            emptyHeroBanner
                        }

                        if !home.continueWatching.isEmpty {
                            continueWatchingRail(home.continueWatching)
                        }

                        if !home.tonightPicks.isEmpty {
                            tonightPicksRail(home.tonightPicks)
                        }

                        if !home.collectionProgress.isEmpty {
                            collectionProgressRail(home.collectionProgress)
                        }

                        if !home.recentlyAdded.isEmpty {
                            posterRail(
                                title: "最近入库",
                                subtitle: "新近扫描进入片库的影片",
                                videos: home.recentlyAdded,
                                actionTitle: "全部",
                                actionIcon: "chevron.right"
                            ) {
                                router.openLibraryFiltered(segment: 0)
                            }
                        }

                        if !home.watchlistReady.isEmpty {
                            posterRail(
                                title: "想看片库已有",
                                subtitle: "你在想看清单标记且已入库的片目",
                                videos: home.watchlistReady
                            )
                        }

                        if !home.favorites.isEmpty {
                            posterRail(
                                title: "私人珍藏",
                                subtitle: nil,
                                videos: home.favorites
                            )
                        }

                        if home.anniversaryCount > 0 {
                            anniversaryBanner(count: home.anniversaryCount)
                        }

                        ForEach(home.sections) { section in
                            if !section.items.isEmpty {
                                posterRail(
                                    title: section.title,
                                    subtitle: section.subtitle.isEmpty ? nil : section.subtitle,
                                    videos: section.items
                                )
                            }
                        }

                        if let stats = home.stats {
                            libraryStatsStrip(stats)
                        }
                    } else if let errorMessage {
                        errorStateView(errorMessage)
                            .padding(.top, 110)
                    }
                }
                .padding(.bottom, 110)
            }
            .ignoresSafeArea(edges: .top)
            .refreshable {
                await loadHome(silent: true)
            }

            floatingTopOverlay
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if home == nil {
                await loadHome(silent: false)
            }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if var current = home {
                current.continueWatching.removeAll { router.isVideoDeleted($0.id) }
                current.tonightPicks.removeAll { router.isVideoDeleted($0.id) }
                current.recentlyAdded.removeAll { router.isVideoDeleted($0.id) }
                current.favorites.removeAll { router.isVideoDeleted($0.id) }
                current.watchlistReady.removeAll { router.isVideoDeleted($0.id) }
                home = current
            }
            Task {
                await loadHome(silent: true)
            }
        }
        .sheet(isPresented: $showAnniversarySheet) {
            AnniversarySheetView(
                data: anniversaryData,
                isLoading: isLoadingAnniversary,
                onSelectVideo: { videoID in
                    showAnniversarySheet = false
                    router.openVideo(videoID)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Floating Top Bar

    private var floatingTopOverlay: some View {
        HStack(spacing: 10) {
            Button {
                router.showSearchSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amber)
                    Text("搜索影片、人物、标签或以图搜画面…")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
                .background(CinemaTheme.canvas.opacity(0.45))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }
            .buttonStyle(.plain)

            if api.activeTaskCount > 0 {
                Button {
                    router.selectedTab = .console
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(CinemaTheme.emerald)
                            .frame(width: 7, height: 7)
                            .scaleEffect(pulseActiveDot ? 1.25 : 0.85)
                            .opacity(pulseActiveDot ? 1.0 : 0.65)
                        Text("\(api.activeTaskCount)")
                            .font(CinemaTheme.metadata(12))
                            .fontWeight(.bold)
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                    .background(CinemaTheme.canvas.opacity(0.45))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.emerald.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                        pulseActiveDot = true
                    }
                }
            }

            Button {
                router.selectedTab = .lists
            } label: {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .frame(width: 38, height: 38)
                    .background(.ultraThinMaterial)
                    .background(CinemaTheme.canvas.opacity(0.45))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("待播队列与片单")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(CinemaTheme.topChromeGradient.ignoresSafeArea(edges: .top))
    }

    // MARK: - Full-Bleed Hero Stage

    private func heroStage(_ video: VideoCard) -> some View {
        let heroHeight: CGFloat = 468
        let isResumable = video.position > 1 && !video.isWatched

        return GeometryReader { geo in
            let minY = geo.frame(in: .global).minY
            let pullDownOffset = minY > 0 ? -minY : 0
            let stretchedHeight = minY > 0 ? heroHeight + minY : heroHeight
            let parallaxY = minY < 0 ? -minY * 0.28 : 0

            ZStack(alignment: .bottomLeading) {
                PinnedAsyncImage(
                    path: "/api/ios/v1/thumb/video/\(video.id)?kind=thumb",
                    contentMode: .fill
                ) {
                    ZStack {
                        CinemaTheme.surfaceElevated
                        Image(systemName: "film")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                }
                .frame(width: geo.size.width, height: stretchedHeight)
                .offset(y: parallaxY)
                .clipped()
                .offset(y: pullDownOffset)

                CinemaTheme.heroBottomGradient
                    .frame(width: geo.size.width, height: stretchedHeight)
                    .offset(y: pullDownOffset)

                // Top ambient vignette so floating bar reads cleanly
                CinemaTheme.topChromeGradient
                    .frame(height: 120)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .offset(y: pullDownOffset)

                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: isResumable ? "play.circle.fill" : "sparkles")
                                .font(.system(size: 10.5, weight: .bold))
                            Text(isResumable ? "继续放映" : "今日主推放映")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(CinemaTheme.amberBright)
                        .clipShape(Capsule())

                        if !video.resolutionBadge.isEmpty {
                            heroMetaPill(video.resolutionBadge, accent: true)
                        }
                        if video.year > 0 {
                            heroMetaPill(String(video.year))
                        }
                        if video.effectiveRating > 0 {
                            CinemaRatingBadge(rating: video.effectiveRating)
                        }
                    }

                    Text(video.effectiveTitle)
                        .font(CinemaTheme.heroTitle(28))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(2)
                        .shadow(color: CinemaTheme.canvas.opacity(0.65), radius: 8, y: 2)

                    if isResumable && video.duration > 0 {
                        VStack(alignment: .leading, spacing: 5) {
                            CinemaProgressBar(progress: video.progressRatio, height: 3.5)
                            Text("已放映 \(video.formattedPosition) / \(video.formattedDuration)")
                                .font(CinemaTheme.metadata(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        .padding(.top, 2)
                    } else if video.duration > 0 {
                        Text("片长 \(video.formattedDuration) · \(video.formattedSize)")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }

                    HStack(spacing: 10) {
                        Button {
                            router.playVideo(video)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                Text(isResumable ? "继续播放" : "立即播放")
                                    .font(.system(size: 14.5, weight: .bold))
                            }
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(CinemaTheme.amberGradient)
                            .clipShape(Capsule())
                            .shadow(color: CinemaTheme.amber.opacity(0.35), radius: 12, y: 4)
                        }
                        .buttonStyle(.plain)

                        Button {
                            router.openVideo(video.id)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text("详情")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial)
                            .background(CinemaTheme.surfaceElevated.opacity(0.55))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Button {
                            pushToMac(videoID: video.id, title: video.effectiveTitle)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "airplayvideo")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("推到 Mac")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial)
                            .background(CinemaTheme.surfaceElevated.opacity(0.55))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 22)
            }
        }
        .frame(height: heroHeight)
    }

    private func heroMetaPill(_ text: String, accent: Bool = false) -> some View {
        Text(text)
            .font(CinemaTheme.metadata(11))
            .fontWeight(.semibold)
            .foregroundStyle(accent ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(CinemaTheme.surfaceElevated.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(CinemaTheme.hairlineBright, lineWidth: 0.8)
            )
    }

    private var emptyHeroBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("私人放映厅")
                .font(CinemaTheme.heroTitle(28))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Text("片库暂未检测到可放映的影片，请前往「控制台」扫描 Mac 视频目录。")
                .font(.system(size: 13.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 112)
        .padding(.bottom, 12)
    }

    // MARK: - Editorial Rails

    private func continueWatchingRail(_ videos: [VideoCard]) -> some View {
        let queueIDs = videos.map(\.id)
        return VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "继续观看",
                subtitle: "同步 Mac 端与本机的播放断点"
            )
            .padding(.horizontal, 18)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(videos) { video in
                        CinemaLandscapeCard(video: video, width: 238) {
                            router.playVideo(video, queueVideoIDs: queueIDs)
                        }
                        .contextMenu {
                            Button {
                                router.playVideo(video, queueVideoIDs: queueIDs)
                            } label: {
                                Label("继续播放", systemImage: "play.fill")
                            }
                            Button {
                                router.openVideo(video.id)
                            } label: {
                                Label("影片详情", systemImage: "info.circle")
                            }
                            Button {
                                pushToMac(videoID: video.id, title: video.effectiveTitle)
                            } label: {
                                Label("推到 Mac 播放", systemImage: "airplayvideo")
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func tonightPicksRail(_ videos: [VideoCard]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "今晚看什么",
                subtitle: "私人策展精选推荐",
                actionTitle: isRefreshingTonight ? "刷新中…" : "换一批",
                actionIcon: "arrow.triangle.2.circlepath"
            ) {
                refreshTonightPicks()
            }
            .padding(.horizontal, 18)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(videos) { video in
                        tonightSpotlightCard(video)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func tonightSpotlightCard(_ video: VideoCard) -> some View {
        Button {
            router.openVideo(video.id)
        } label: {
            ZStack(alignment: .bottomLeading) {
                PinnedAsyncImage(
                    path: video.thumbPath.isEmpty ? "/api/ios/v1/thumb/video/\(video.id)?kind=thumb" : video.thumbPath,
                    contentMode: .fill
                ) {
                    ZStack {
                        CinemaTheme.surfaceElevated
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                }
                .frame(width: 268, height: 162)
                .clipped()

                LinearGradient(
                    colors: [.clear, CinemaTheme.canvas.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if video.effectiveRating > 0 {
                            CinemaRatingBadge(rating: video.effectiveRating)
                        }
                        if !video.resolutionBadge.isEmpty {
                            Text(video.resolutionBadge)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(CinemaTheme.canvas.opacity(0.76))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        Spacer()
                        if video.duration > 0 {
                            Text(video.formattedDuration)
                                .font(CinemaTheme.caption(10.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }

                    Text(video.effectiveTitle)
                        .font(CinemaTheme.cardTitle(14.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)
                }
                .padding(12)
            }
            .frame(width: 268, height: 162)
            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
        .buttonStyle(.plain)
    }

    private func collectionProgressRail(_ items: [CollectionProgressItem]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "追到哪了",
                subtitle: "系列合集与剧集进度"
            )
            .padding(.horizontal, 18)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        Button {
                            router.openCollection(item.collectionID)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                ZStack(alignment: .bottomLeading) {
                                    if let next = item.nextVideo {
                                        PinnedAsyncImage(
                                            path: "/api/ios/v1/thumb/video/\(next.id)?kind=thumb",
                                            contentMode: .fill
                                        )
                                        .frame(width: 214, height: 112)
                                        .clipped()
                                    } else {
                                        ZStack {
                                            CinemaTheme.surfaceElevated
                                            Image(systemName: "rectangle.stack.fill")
                                                .font(.system(size: 24, weight: .light))
                                                .foregroundStyle(CinemaTheme.amber.opacity(0.65))
                                        }
                                        .frame(width: 214, height: 112)
                                    }

                                    LinearGradient(
                                        colors: [.clear, CinemaTheme.canvas.opacity(0.88)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    .frame(height: 54)

                                    HStack {
                                        Text("第 \(item.watchedCount)/\(item.totalCount) 部")
                                            .font(CinemaTheme.metadata(11))
                                            .fontWeight(.bold)
                                            .foregroundStyle(CinemaTheme.amberBright)
                                        Spacer()
                                        Text("\(Int((item.progressRatio * 100).rounded()))%")
                                            .font(CinemaTheme.caption(10.5))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 8)
                                }

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.collectionName)
                                        .font(CinemaTheme.cardTitle(13.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(1)

                                    CinemaProgressBar(progress: item.progressRatio, height: 3)

                                    if let next = item.nextVideo {
                                        Text("下一部：\(next.effectiveTitle)")
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.bottom, 12)
                            }
                            .frame(width: 214)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func posterRail(
        title: String,
        subtitle: String?,
        videos: [VideoCard],
        actionTitle: String? = nil,
        actionIcon: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: title,
                subtitle: subtitle,
                actionTitle: actionTitle,
                actionIcon: actionIcon,
                action: action
            )
            .padding(.horizontal, 18)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(videos) { video in
                        CinemaPosterCard(video: video, width: 122) {
                            router.openVideo(video.id)
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
        }
    }

    private func anniversaryBanner(count: Int) -> some View {
        Button {
            openAnniversarySheet()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(CinemaTheme.amber.opacity(0.15))
                        .frame(width: 52, height: 52)
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amberBright)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("那年今天")
                        .font(CinemaTheme.sectionTitle(17))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Text("往年今日共有 \(count) 份影像回忆留存，点击重温")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CinemaTheme.amber)
            }
            .padding(16)
            .background(
                LinearGradient(
                    colors: [CinemaTheme.surfaceElevated, CinemaTheme.surface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(CinemaTheme.amber.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
    }

    private func libraryStatsStrip(_ stats: LibraryStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(title: "片库概览")
                .padding(.horizontal, 18)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                statTile(label: "馆藏影片", value: "\(stats.videoCount)", icon: "film")
                statTile(label: "精选照片", value: "\(stats.imageCount)", icon: "photo.on.rectangle")
                statTile(label: "已看影片", value: "\(stats.watchedCount)", icon: "checkmark.circle")
                statTile(label: "片库总容量", value: MediaFormatting.fileSizeString(bytes: stats.totalSizeBytes), icon: "externaldrive")
            }
            .padding(.horizontal, 18)
        }
    }

    private func statTile(label: String, value: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(CinemaTheme.amber)
                .frame(width: 34, height: 34)
                .background(CinemaTheme.amber.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(CinemaTheme.metadata(16))
                    .fontWeight(.bold)
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Text(label)
                    .font(.system(size: 11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            Spacer()
        }
        .padding(12)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - Loading & Error Skeletons

    private var loadingSkeleton: some View {
        VStack(alignment: .leading, spacing: 24) {
            CinemaShimmerBox()
                .frame(height: 460)

            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    CinemaShimmerBox()
                        .frame(width: 120, height: 20)
                        .clipShape(Capsule())
                        .padding(.horizontal, 18)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(0..<4, id: \.self) { _ in
                                CinemaShimmerBox()
                                    .frame(width: 122, height: 183)
                                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2))
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }
            }
        }
    }

    private func errorStateView(_ message: String) -> some View {
        CinemaEmptyState(
            icon: "wifi.exclamationmark",
            title: "放映厅连接受阻",
            message: message,
            actionTitle: "重试连接"
        ) {
            Task { await loadHome(silent: false) }
        }
        .padding(.horizontal, 18)
    }

    // MARK: - Data Actions

    @MainActor
    private func loadHome(silent: Bool) async {
        if !silent {
            isLoading = true
        }
        errorMessage = nil
        do {
            let response = try await api.fetchHome()
            withAnimation(.easeOut(duration: 0.22)) {
                self.home = response
                self.isLoading = false
            }
        } catch is CancellationError {
            isLoading = false
        } catch {
            isLoading = false
            if home == nil {
                errorMessage = error.localizedDescription
            } else {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func refreshTonightPicks() {
        guard !isRefreshingTonight else { return }
        isRefreshingTonight = true
        let exclude = home?.tonightPicks.map(\.id) ?? []

        Task { @MainActor in
            defer { isRefreshingTonight = false }
            do {
                let refreshed = try await api.refreshTonight(excludeIDs: exclude, limit: 9)
                withAnimation(.easeInOut(duration: 0.25)) {
                    home?.tonightPicks = refreshed.items
                }
                if refreshed.exhausted {
                    router.showToast("已完成一轮筛选，即将循环推荐")
                }
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func pushToMac(videoID: Int, title: String) {
        Task { @MainActor in
            do {
                try await api.remotePlay(videoID: videoID)
                router.showToast("已推送《\(title)》到 Mac 播放")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func openAnniversarySheet() {
        showAnniversarySheet = true
        guard anniversaryData == nil && !isLoadingAnniversary else { return }
        isLoadingAnniversary = true
        Task { @MainActor in
            defer { isLoadingAnniversary = false }
            do {
                anniversaryData = try await api.fetchAnniversaries()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Anniversary Memory Sheet

private struct AnniversarySheetView: View {
    let data: AnniversariesResponse?
    let isLoading: Bool
    let onSelectVideo: (Int) -> Void

    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                CinemaTheme.canvas.ignoresSafeArea()

                if isLoading {
                    ProgressView()
                        .tint(CinemaTheme.amber)
                } else if let data, !data.groups.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            ForEach(data.groups) { group in
                                VStack(alignment: .leading, spacing: 12) {
                                    CinemaSectionHeader(
                                        title: "\(group.yearsAgo) 年前的今天",
                                        subtitle: group.dateLabel.isEmpty ? "\(group.year) 年" : group.dateLabel
                                    )

                                    if !group.videos.isEmpty {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 12) {
                                                ForEach(group.videos) { video in
                                                    CinemaPosterCard(video: video, width: 112) {
                                                        onSelectVideo(video.id)
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    if !group.images.isEmpty {
                                        LazyVGrid(
                                            columns: [
                                                GridItem(.flexible(), spacing: 8),
                                                GridItem(.flexible(), spacing: 8),
                                                GridItem(.flexible(), spacing: 8)
                                            ],
                                            spacing: 8
                                        ) {
                                            ForEach(group.images) { image in
                                                PinnedAsyncImage(path: router.versionedImagePath(image.effectiveThumbPath, imageID: image.id), contentMode: .fill)
                                                    .frame(height: 108)
                                                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(18)
                    }
                } else {
                    CinemaEmptyState(
                        icon: "photo.on.rectangle.angled",
                        title: "暂无往年今日记忆",
                        message: "今日未匹配到历史拍摄照片或影片记录。"
                    )
                }
            }
            .navigationTitle("那年今天")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
