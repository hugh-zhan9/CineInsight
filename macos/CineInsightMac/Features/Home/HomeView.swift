import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState

    @State private var home: HomeResponse?
    @State private var tonightItems: [TonightItem] = []
    @State private var seenTonightIDs: [Int] = []
    @State private var isLoading = true
    @State private var isRefreshingTonight = false
    @State private var errorMessage: String?

    @State private var navPath: [Int] = []
    @State private var tagEditVideo: VideoCard?
    @State private var trashCandidate: VideoCard?

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                CinemaTheme.canvas.ignoresSafeArea()

                if isLoading && home == nil {
                    ProgressView("正在加载片库…")
                        .tint(CinemaTheme.amber)
                        .foregroundStyle(CinemaTheme.inkSecondary)
                } else if let home {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 32) {
                            if let hero = resolvedHero(home) {
                                heroStage(hero)
                            }

                            if !home.continueWatching.isEmpty {
                                videoRailSection(
                                    title: "继续观看",
                                    subtitle: "\(home.continueWatching.count) 部未看完",
                                    videos: home.continueWatching
                                )
                            }

                            if !tonightItems.isEmpty {
                                tonightRailSection
                            }

                            if !home.recentlyAdded.isEmpty {
                                videoRailSection(
                                    title: "最近入库",
                                    subtitle: home.stats.map { "共 \($0.videoCount) 部影片" },
                                    videos: home.recentlyAdded
                                )
                            }

                            if home.continueWatching.isEmpty && tonightItems.isEmpty && home.recentlyAdded.isEmpty {
                                CinemaEmptyState(
                                    icon: "film.stack",
                                    title: "片库尚为空",
                                    message: "前往「设置 → 片库」添加本地影片目录，立即开启你的私人放映厅。",
                                    actionTitle: "立即扫描片库"
                                ) {
                                    Task {
                                        await appState.triggerQuickScan()
                                        await loadHome(silent: true)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 24)
                    }
                } else {
                    CinemaEmptyState(
                        icon: "bolt.horizontal.circle",
                        title: "未能连接到片库引擎",
                        message: errorMessage ?? appState.daemon.state.label,
                        actionTitle: "重新连接"
                    ) {
                        Task {
                            await appState.connectToActiveServer()
                            await loadHome(silent: false)
                        }
                    }
                }
            }
            .navigationTitle("首页")
            .navigationDestination(for: Int.self) { videoID in
                VideoDetailView(videoID: videoID)
            }
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await loadHome(silent: false) }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .help("刷新首页（⌘R）")
                }
            }
        }
        .task {
            await loadHome(silent: false)
        }
        .onChange(of: appState.libraryRefreshToken) { _, _ in
            Task { await loadHome(silent: true) }
        }
        .onChange(of: appState.activeProfile.id) { _, _ in
            navPath.removeAll()
            Task { await loadHome(silent: false) }
        }
        .sheet(item: $tagEditVideo) { video in
            VideoTagEditorSheet(videoID: video.id, videoTitle: video.effectiveTitle, assignedTags: video.tags) { _ in
                Task { await loadHome(silent: true) }
            }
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

    private func resolvedHero(_ home: HomeResponse) -> VideoCard? {
        home.continueWatching.first ?? tonightItems.first?.video ?? home.hero ?? home.recentlyAdded.first
    }

    private func heroStage(_ video: VideoCard) -> some View {
        let isResumable = !video.isWatched && video.watchPosition > 2
        return ZStack(alignment: .bottomLeading) {
            RemoteAsyncImage(path: video.landscapeThumbPath, contentMode: .fill) {
                CinemaTheme.surfaceElevated
            }
            .frame(height: 310)
            .frame(maxWidth: .infinity)
            .clipped()

            CinemaTheme.heroLeadingGradient
            CinemaTheme.heroBottomGradient

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(isResumable ? "继续放映" : "今晚推荐")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(CinemaTheme.amber)
                        .clipShape(Capsule())

                    if !video.resolutionBadge.isEmpty {
                        CinemaMetaBadge(text: video.resolutionBadge, highlighted: true)
                    }
                    if video.year > 0 {
                        CinemaMetaBadge(text: String(video.year))
                    }
                    if video.duration > 0 {
                        CinemaMetaBadge(text: video.formattedDuration)
                    }
                    if video.rating > 0 {
                        CinemaRatingBadge(rating: video.rating)
                    }
                }

                Text(video.effectiveTitle)
                    .font(CinemaTheme.heroTitle(30))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: 620, alignment: .leading)

                if isResumable && video.duration > 0 {
                    HStack(spacing: 10) {
                        CinemaProgressBar(progress: video.progressRatio, height: 3.5)
                            .frame(width: 220)
                        Text("已观看至 \(MediaFormatting.durationString(seconds: video.watchPosition))")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        appState.playVideo(
                            id: video.id,
                            title: video.effectiveTitle,
                            startSeconds: isResumable ? video.watchPosition : 0,
                            duration: video.duration
                        )
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(isResumable ? "继续播放" : "立即播放")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(Capsule())
                        .shadow(color: CinemaTheme.amber.opacity(0.35), radius: 12, y: 3)
                    }
                    .buttonStyle(.plain)

                    Button {
                        navPath.append(video.id)
                    } label: {
                        Label("影片详情", systemImage: "info.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .cinemaPill(active: false)
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await appState.openVideoInIINA(videoID: video.id) }
                    } label: {
                        Label("用 IINA 打开", systemImage: "play.rectangle.on.rectangle")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .cinemaPill(active: false)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
            .padding(28)
        }
        .frame(height: 310)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
    }

    private func videoRailSection(title: String, subtitle: String? = nil, videos: [VideoCard]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(title: title, subtitle: subtitle)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(videos) { video in
                        VideoPosterCard(
                            video: video,
                            landscape: true,
                            onOpenDetail: { navPath.append(video.id) },
                            onEditTags: { tagEditVideo = video },
                            onRequestTrash: { trashCandidate = video }
                        )
                        .frame(width: 248)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var tonightRailSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "今晚看什么",
                subtitle: "精选推荐",
                actionTitle: isRefreshingTonight ? "正在换一批…" : "换一批",
                actionIcon: "arrow.triangle.2.circlepath"
            ) {
                guard !isRefreshingTonight else { return }
                Task { await refreshTonight() }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 16) {
                    ForEach(tonightItems) { item in
                        VideoPosterCard(
                            video: item.video,
                            subtitleLine: item.reasons.first,
                            landscape: true,
                            onOpenDetail: { navPath.append(item.video.id) },
                            onEditTags: { tagEditVideo = item.video },
                            onRequestTrash: { trashCandidate = item.video }
                        )
                        .frame(width: 248)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Data Loading

    private func loadHome(silent: Bool) async {
        if !silent { isLoading = true }
        defer { isLoading = false }
        do {
            let fetched = try await appState.api.fetchHome()
            home = fetched
            tonightItems = fetched.tonight
            seenTonightIDs = fetched.tonight.map(\.video.id)
            appState.activeTaskCount = fetched.activeTaskCount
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
