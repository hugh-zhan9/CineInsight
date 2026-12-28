import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState

    @State private var home: HomeResponse?
    @State private var tonightItems: [TonightItem] = []
    @State private var seenTonightIDs: [Int] = []
    @State private var recentPhotos: [ImageCard] = []
    @State private var isLoading = true
    @State private var isRefreshingTonight = false
    @State private var errorMessage: String?

    // STARVEIL Full-Bleed Hero Carousel State
    @State private var heroIndex: Int = 0
    @State private var isHeroHovered: Bool = false

    @State private var tagEditVideo: VideoCard?
    @State private var trashCandidate: VideoCard?
    @State private var showAddRemoteSheet = false

    private let gridColumns = [GridItem(.adaptive(minimum: 224, maximum: 290), spacing: 18)]
    private let photoColumns = [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 16)]

    private var heroSlides: [VideoCard] {
        guard let home else { return [] }
        var seen = Set<Int>()
        var list: [VideoCard] = []
        let candidates = home.continueWatching + tonightItems.map(\.video) + (home.hero.map { [$0] } ?? []) + home.recentlyAdded
        for v in candidates where seen.insert(v.id).inserted {
            list.append(v)
            if list.count >= 6 { break }
        }
        return list
    }

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            if isLoading && home == nil {
                ProgressView()
                    .controlSize(.large)
            } else if home != nil {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 34) {
                        // 1. STARVEIL 100% Edge-to-Edge Full-Bleed Hero Carousel
                        if !heroSlides.isEmpty {
                            starveilHeroCarousel(slides: heroSlides)
                        } else {
                            emptyLibraryShowcaseHero
                        }

                        // 2. Dedicated Stacked Cinema Shelves (no tiny sub-tab toggles!)
                        VStack(alignment: .leading, spacing: 34) {
                            if let home, (!home.continueWatching.isEmpty || !tonightItems.isEmpty || !home.recentlyAdded.isEmpty) {
                                continueWatchingSection(videos: home.continueWatching)
                            }

                            if !tonightItems.isEmpty {
                                tonightShelfSection
                            }

                            if let home, !home.recentlyAdded.isEmpty {
                                horizontalVideoShelf(
                                    title: "最近添加",
                                    subtitle: home.stats.map { "近期新收录入库 · 共 \($0.videoCount) 部影片" } ?? "近期新收录进片库的影片",
                                    videos: home.recentlyAdded,
                                    actionTitle: "全部片库",
                                    actionIcon: "arrow.right"
                                ) {
                                    appState.selectedSection = .library
                                }
                            }

                            if let home, !home.favorites.isEmpty {
                                horizontalVideoShelf(
                                    title: "我的收藏",
                                    subtitle: "已标记喜爱的精选影片",
                                    videos: home.favorites
                                )
                            }

                            if !recentPhotos.isEmpty {
                                recentPhotosSection
                            }
                        }
                        .padding(.horizontal, 36)
                        .padding(.bottom, 42)
                    }
                }
                .ignoresSafeArea(.container, edges: .top)
            } else {
                VStack {
                    Spacer()
                    CinemaEmptyState(
                        icon: "bolt.horizontal.circle",
                        title: "正在连接本机引擎",
                        message: errorMessage ?? appState.daemon.state.label,
                        actionTitle: "立即重连"
                    ) {
                        Task {
                            await appState.connectToActiveServer()
                            await loadHome(silent: false)
                        }
                    }
                    Spacer()
                }
            }
        }
        .task {
            await loadHome(silent: false)
        }
        .task(id: heroSlides.count) {
            guard heroSlides.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled else { break }
                if !isHeroHovered && !heroSlides.isEmpty {
                    withAnimation(.easeInOut(duration: 0.45)) {
                        heroIndex = (heroIndex + 1) % heroSlides.count
                    }
                }
            }
        }
        .onChange(of: appState.libraryRefreshToken) { _, _ in
            Task { await loadHome(silent: true) }
        }
        .onChange(of: appState.activeProfile.id) { _, _ in
            heroIndex = 0
            Task { await loadHome(silent: false) }
        }
        .sheet(item: $tagEditVideo) { video in
            VideoTagEditorSheet(videoID: video.id, videoTitle: video.effectiveTitle, assignedTags: video.tags) { _ in
                Task { await loadHome(silent: true) }
            }
        }
        .sheet(isPresented: $showAddRemoteSheet) {
            AddRemoteServerSheet()
                .environment(appState)
        }
        .confirmationDialog(
            "将「\(trashCandidate?.effectiveTitle ?? "")」移入废纸篓？",
            isPresented: Binding(
                get: { trashCandidate != nil },
                set: { if !$0 { trashCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let video = trashCandidate {
                Button("仅移除片库记录（保留原文件）") { executeTrash(video, deleteFile: false) }
                Button("移入系统废纸篓", role: .destructive) { executeTrash(video, deleteFile: true) }
            }
            Button("取消", role: .cancel) { trashCandidate = nil }
        }
    }

    // MARK: - 1. STARVEIL Full-Bleed Hero Carousel

    private func starveilHeroCarousel(slides: [VideoCard]) -> some View {
        let safeIndex = min(max(0, heroIndex), max(0, slides.count - 1))
        let video = slides[safeIndex]
        let isResumable = video.isResumable

        return ZStack {
            // Full-bleed HD 1280px background frame (with instant thumbnail underlay while loading)
            ZStack {
                RemoteAsyncImage(path: video.landscapeThumbPath, contentMode: .fill) {
                    AtmosphericCinemaBackdrop()
                }
                .blur(radius: 10)

                RemoteAsyncImage(
                    path: video.hdFramePath,
                    queryItems: video.hdFrameQueryItems,
                    contentMode: .fill
                ) {
                    Color.clear
                }
            }
            .id(video.id)
            .brightness(-0.04)
            .frame(height: 510)
            .frame(maxWidth: .infinity)
            .clipped()
            .transition(.opacity)

            // Smooth multi-directional cinema vignette melting seamlessly into canvas
            CinemaTheme.heroLeadingGradient
            CinemaTheme.heroBottomGradient

            // Left / Right Carousel Arrows
            if slides.count > 1 {
                HStack {
                    CarouselArrowButton(systemImage: "chevron.left") {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            heroIndex = (safeIndex - 1 + slides.count) % slides.count
                        }
                    }
                    Spacer()
                    CarouselArrowButton(systemImage: "chevron.right") {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            heroIndex = (safeIndex + 1) % slides.count
                        }
                    }
                }
                .padding(.horizontal, 28)
            }

            // Bottom-Left Hero Typography & Controls (exact STARVEIL hierarchy)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()

                VStack(alignment: .leading, spacing: 14) {
                    Text(isResumable ? "继续放映" : "精选推荐")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.16))
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Text(video.effectiveTitle)
                        .font(CinemaTheme.heroTitle(40))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                        .shadow(color: Color.black.opacity(0.35), radius: 12, y: 4)
                        .frame(maxWidth: 680, alignment: .leading)

                    Text(heroSubtitleLine(for: video, isResumable: isResumable))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .lineLimit(1)

                    // STARVEIL 3-Button Row: White Play Pill + Frosted Detail Pill + Circular Heart
                    HStack(spacing: 12) {
                        Button {
                            appState.playVideo(
                                id: video.id,
                                title: video.effectiveTitle,
                                startSeconds: isResumable ? video.watchPosition : 0,
                                duration: video.duration
                            )
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .black))
                                Text(isResumable ? "继续播放" : "播放")
                                    .font(.system(size: 14.5, weight: .bold))
                            }
                            .foregroundStyle(Color(red: 0.06, green: 0.07, blue: 0.09))
                            .padding(.horizontal, 26)
                            .frame(height: 42)
                            .background(Color.white)
                            .clipShape(Capsule())
                            .shadow(color: Color.black.opacity(0.28), radius: 14, y: 4)
                        }
                        .buttonStyle(.plain)

                        Button {
                            appState.openVideoDetail(videoID: video.id)
                        } label: {
                            HStack(spacing: 6) {
                                Text("影片详情")
                                    .font(.system(size: 14, weight: .semibold))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 11.5, weight: .bold))
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 22)
                            .frame(height: 42)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)

                        Button {
                            toggleHeroFavorite(video)
                        } label: {
                            Image(systemName: video.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(video.isFavorite ? CinemaTheme.coralBright : Color.white)
                                .frame(width: 42, height: 42)
                                .background(Color.white.opacity(0.15))
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .help(video.isFavorite ? "取消收藏" : "收藏")

                        Button {
                            Task { await appState.openVideoInIINA(videoID: video.id) }
                        } label: {
                            Image(systemName: "play.rectangle.on.rectangle")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.88))
                                .frame(width: 42, height: 42)
                                .background(Color.white.opacity(0.12))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help("用 IINA 打开")
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 48)
                .padding(.bottom, 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Bottom-Center STARVEIL Carousel Pill Dots (━━ • • • •)
            if slides.count > 1 {
                VStack {
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(0..<slides.count, id: \.self) { idx in
                            Button {
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    heroIndex = idx
                                }
                            } label: {
                                Capsule()
                                    .fill(idx == safeIndex ? Color.white : Color.white.opacity(0.32))
                                    .frame(width: idx == safeIndex ? 22 : 6, height: 5.5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 18)
                }
            }
        }
        .frame(height: 510)
        .onHover { isHeroHovered = $0 }
    }

    // MARK: - Empty Library Full-Bleed Cinema Welcome Hero (when 0 videos in DB)

    private var emptyLibraryShowcaseHero: some View {
        ZStack(alignment: .bottomLeading) {
            AtmosphericCinemaBackdrop()
                .frame(height: 500)
                .frame(maxWidth: .infinity)
                .clipped()

            CinemaTheme.heroLeadingGradient
            CinemaTheme.heroBottomGradient

            VStack(alignment: .leading, spacing: 14) {
                Text("私人光影放映厅")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text("开始构建你的专属影库与图库")
                    .font(CinemaTheme.heroTitle(38))
                    .foregroundStyle(Color.white)

                Text("支持 4K libmpv 零拷贝硬解、IINA 无缝联动、无损图库浏览与 AI 人文观影导览。")
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.78))

                HStack(spacing: 12) {
                    if appState.activeProfile.isLocal {
                        Button {
                            appState.promptAndAddLocalDirectory(kind: "video")
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .black))
                                Text("添加影片目录")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            .foregroundStyle(Color(red: 0.06, green: 0.07, blue: 0.09))
                            .padding(.horizontal, 24)
                            .frame(height: 42)
                            .background(Color.white)
                            .clipShape(Capsule())
                            .shadow(color: Color.black.opacity(0.28), radius: 14, y: 4)
                        }
                        .buttonStyle(.plain)

                        Button {
                            appState.promptAndAddLocalDirectory(kind: "image")
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("添加图片目录")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 20)
                            .frame(height: 42)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        showAddRemoteSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Text("连接远程 NAS / Mac")
                                .font(.system(size: 13.5, weight: .medium))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(Color.white.opacity(0.9))
                        .padding(.horizontal, 18)
                        .frame(height: 42)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 48)
            .padding(.bottom, 48)
        }
        .frame(height: 500)
    }

    // MARK: - 2. Dedicated Stacked Horizontal Shelves

    private func continueWatchingSection(videos: [VideoCard]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "继续观看",
                subtitle: videos.isEmpty ? "播放任意视频中途退出后，将自动在此记录进度以便接着看" : "从上次停下的位置即刻续播",
                actionTitle: videos.isEmpty ? nil : "查看全部",
                actionIcon: videos.isEmpty ? nil : "arrow.right"
            ) {
                appState.openLibrary(filter: .continueWatching)
            }

            if videos.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "play.circle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(CinemaTheme.coralBright.opacity(0.9))
                    Text("当前还没有未看完的影片 · 点击任一视频播放后中途返回（内置播放器或 IINA），断点续播都会自动出现在这里。")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .background(CinemaTheme.surface.opacity(0.75))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 18) {
                        ForEach(videos) { video in
                            VideoPosterCard(
                                video: video,
                                subtitleLine: video.resumeSubtitleText,
                                landscape: true,
                                onOpenDetail: { appState.openVideoDetail(videoID: video.id) },
                                onEditTags: { tagEditVideo = video },
                                onRequestTrash: { trashCandidate = video }
                            )
                            .frame(width: 274)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var tonightShelfSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "今晚看什么",
                subtitle: "均衡随机抽取，播放越少越优先浮现",
                actionTitle: isRefreshingTonight ? "刷新中…" : "换一批",
                actionIcon: "arrow.triangle.2.circlepath"
            ) {
                guard !isRefreshingTonight else { return }
                Task { await refreshTonight() }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(tonightItems) { item in
                        VideoPosterCard(
                            video: item.video,
                            landscape: true,
                            onOpenDetail: { appState.openVideoDetail(videoID: item.video.id) },
                            onEditTags: { tagEditVideo = item.video },
                            onRequestTrash: { trashCandidate = item.video }
                        )
                        .frame(width: 274)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func horizontalVideoShelf(
        title: String,
        subtitle: String,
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

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(videos) { video in
                        VideoPosterCard(
                            video: video,
                            landscape: true,
                            onOpenDetail: { appState.openVideoDetail(videoID: video.id) },
                            onEditTags: { tagEditVideo = video },
                            onRequestTrash: { trashCandidate = video }
                        )
                        .frame(width: 274)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var recentPhotosSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "图库精选",
                subtitle: "最近收录的高清照片与画册",
                actionTitle: "打开图库",
                actionIcon: "photo.on.rectangle.angled"
            ) {
                appState.selectedSection = .photos
            }

            LazyVGrid(columns: photoColumns, spacing: 14) {
                ForEach(recentPhotos.prefix(6)) { img in
                    Button {
                        appState.selectedSection = .photos
                    } label: {
                        RemoteAsyncImage(path: img.thumbPath, contentMode: .fill) {
                            CinemaTheme.surfaceElevated
                        }
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Helpers & Data Loading

    private func heroSubtitleLine(for video: VideoCard, isResumable: Bool) -> String {
        var parts: [String] = []
        if video.year > 0 { parts.append(String(video.year)) }
        if !video.cleanDisplayTags.isEmpty {
            parts.append(video.cleanDisplayTags.prefix(3).map(\.name).joined(separator: " / "))
        }
        if !video.resolutionBadge.isEmpty { parts.append(video.resolutionBadge) }
        if video.duration > 0 { parts.append(video.formattedDuration) }
        if video.rating > 0 { parts.append(String(format: "★ %.1f", video.rating)) }
        if isResumable {
            parts.append("已观看至 \(MediaFormatting.durationString(seconds: video.watchPosition))")
        }
        return parts.isEmpty ? "本地高清典藏 · 支持内嵌硬解与 IINA 播放" : parts.joined(separator: " · ")
    }

    private func toggleHeroFavorite(_ video: VideoCard) {
        let next = !video.isFavorite
        Task {
            do {
                try await appState.api.patchVideo(id: video.id, favorite: next)
                appState.showToast(next ? "已加入收藏" : "已取消收藏")
                await loadHome(silent: true)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func loadHome(silent: Bool) async {
        if !silent { isLoading = true }
        defer { isLoading = false }
        do {
            async let homeReq = appState.api.fetchHome()
            async let photosReq = try? appState.api.queryImages(limit: 6)
            let fetched = try await homeReq
            let photos = await photosReq
            home = fetched
            tonightItems = fetched.tonight
            seenTonightIDs = fetched.tonight.map(\.video.id)
            recentPhotos = photos?.images ?? []
            appState.activeTaskCount = fetched.activeTaskCount
            if heroIndex >= max(1, heroSlides.count) {
                heroIndex = 0
            }
            errorMessage = nil
        } catch APIError.pinRequired, APIError.tokenRequired {
            appState.showAuthSheet = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshTonight() async {
        isRefreshingTonight = true
        defer { isRefreshingTonight = false }
        do {
            let fresh = try await appState.api.refreshTonight(excludeIDs: seenTonightIDs, limit: 9)
            if fresh.isEmpty {
                seenTonightIDs = []
                let reset = try await appState.api.refreshTonight(excludeIDs: [], limit: 9)
                tonightItems = reset
                seenTonightIDs = reset.map(\.video.id)
            } else {
                tonightItems = fresh
                seenTonightIDs.append(contentsOf: fresh.map(\.video.id))
            }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func executeTrash(_ video: VideoCard, deleteFile: Bool) {
        trashCandidate = nil
        Task {
            do {
                try await appState.api.trashVideo(id: video.id, deleteFile: deleteFile)
                appState.showToast(deleteFile ? "已移入废纸篓" : "已从片库移除记录")
                appState.libraryRefreshToken += 1
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Carousel Arrow & Atmospheric Cinema Backdrop

private struct CarouselArrowButton: View {
    let systemImage: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.white.opacity(hovered ? 1.0 : 0.78))
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(hovered ? 0.22 : 0.12))
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct AtmosphericCinemaBackdrop: View {
    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.06, green: 0.11, blue: 0.18),
                        Color(red: 0.13, green: 0.15, blue: 0.22),
                        Color(red: 0.22, green: 0.15, blue: 0.17),
                        Color(red: 0.06, green: 0.07, blue: 0.10),
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: size.height)
                )
            )
            // Warm cinematic horizon glow
            let glowCenter = CGPoint(x: size.width * 0.68, y: size.height * 0.42)
            context.fill(
                Path(ellipseIn: CGRect(
                    x: glowCenter.x - size.width * 0.36,
                    y: glowCenter.y - size.height * 0.46,
                    width: size.width * 0.72,
                    height: size.height * 0.92
                )),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 0.96, green: 0.56, blue: 0.38).opacity(0.32),
                        Color(red: 0.35, green: 0.65, blue: 0.86).opacity(0.14),
                        .clear,
                    ]),
                    center: glowCenter,
                    startRadius: 10,
                    endRadius: size.width * 0.42
                )
            )
            // Soft anamorphic bokeh circles
            let bokeh: [(CGFloat, CGFloat, CGFloat, Color)] = [
                (0.58, 0.28, 74, Color(red: 0.98, green: 0.68, blue: 0.42).opacity(0.14)),
                (0.74, 0.35, 110, Color(red: 0.96, green: 0.34, blue: 0.47).opacity(0.13)),
                (0.83, 0.24, 62, Color(red: 0.45, green: 0.78, blue: 0.98).opacity(0.15)),
                (0.64, 0.52, 88, Color(red: 0.98, green: 0.76, blue: 0.52).opacity(0.11)),
                (0.46, 0.38, 54, Color(red: 0.52, green: 0.76, blue: 0.95).opacity(0.10)),
            ]
            for (nx, ny, r, col) in bokeh {
                let c = CGRect(x: size.width * nx - r, y: size.height * ny - r * 0.78, width: r * 2.2, height: r * 1.56)
                context.fill(Path(ellipseIn: c), with: .color(col))
            }
        }
    }
}
