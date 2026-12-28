import SwiftUI

enum ExploreModeTab: String, CaseIterable, Identifiable {
    case gallery = "画廊发现"
    case shortFeed = "随心连播"
    var id: String { rawValue }
}

enum ExploreScopeOption: String, CaseIterable, Identifiable {
    case all = "all"
    case video = "video"
    case image = "image"
    case favorites = "favorites"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "全部"
        case .video: return "视频"
        case .image: return "照片"
        case .favorites: return "收藏"
        }
    }
}

struct ExploreView: View {
    @Environment(AppState.self) private var appState

    @State private var mode: ExploreModeTab = .gallery
    @State private var scope: ExploreScopeOption = .all
    @State private var exploreResult: ExploreResult?
    @State private var isLoadingGallery = false
    @State private var errorMessage: String?

    // Short feed state
    @State private var feedScopes: [ShortFeedScope] = []
    @State private var selectedFeedScope: String = ""
    @State private var currentFeedItem: ShortFeedItem?
    @State private var seenFeedKeys: [String] = []
    @State private var isLoadingFeed = false

    private let columns = [GridItem(.adaptive(minimum: 224, maximum: 290), spacing: 18)]

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topFilterBar
                Divider().overlay(CinemaTheme.hairline)

                if mode == .gallery {
                    galleryContent
                } else {
                    shortFeedContent
                }
            }
        }
        .task {
            await loadGallery()
            await loadShortFeedScopes()
        }
        .onChange(of: scope) { _, _ in
            Task { await loadGallery() }
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .shortFeed && currentFeedItem == nil {
                Task { await loadNextShortFeed() }
            }
        }
    }

    private var topFilterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(ExploreModeTab.allCases) { tab in
                    Button {
                        mode = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: mode == tab ? .semibold : .medium))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .cinemaPill(active: mode == tab)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().frame(height: 16).overlay(CinemaTheme.hairline)

            if mode == .gallery {
                ForEach(ExploreScopeOption.allCases) { opt in
                    Button {
                        scope = opt
                    } label: {
                        Text(opt.label)
                            .font(.system(size: 12.5, weight: scope == opt ? .semibold : .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .foregroundStyle(scope == opt ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                            .background(scope == opt ? CinemaTheme.coral.opacity(0.14) : Color.clear)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if let res = exploreResult {
                    Text("本轮剩余 \(res.remaining) / \(res.total)")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Button {
                    Task { await advanceGallery() }
                } label: {
                    Label("换一批", systemImage: "shuffle")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    Task { await reshuffleGallery() }
                } label: {
                    Label("新一轮", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            selectedFeedScope = ""
                            seenFeedKeys = []
                            Task { await loadNextShortFeed() }
                        } label: {
                            Text("全库随机")
                                .font(.system(size: 12.5, weight: selectedFeedScope.isEmpty ? .semibold : .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .cinemaPill(active: selectedFeedScope.isEmpty)
                        }
                        .buttonStyle(.plain)

                        ForEach(feedScopes) { sc in
                            let active = selectedFeedScope == sc.key
                            Button {
                                selectedFeedScope = sc.key
                                seenFeedKeys = []
                                Task { await loadNextShortFeed() }
                            } label: {
                                Text("\(sc.name) (\(sc.count))")
                                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .cinemaPill(active: active)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                Button {
                    Task { await loadNextShortFeed() }
                } label: {
                    Label("下一条", systemImage: "forward.end.fill")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var galleryContent: some View {
        if isLoadingGallery && exploreResult == nil {
            Spacer()
            ProgressView("正在展开探索画廊…").tint(CinemaTheme.amber)
            Spacer()
        } else if let items = exploreResult?.items, !items.isEmpty {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(items) { item in
                        ExploreGalleryTile(item: item) {
                            if item.kind == "video" {
                                appState.openVideoDetail(videoID: item.itemID)
                            }
                        } onPlay: {
                            if item.kind == "video" {
                                appState.playVideo(id: item.itemID, title: item.title, duration: item.duration)
                            }
                        }
                    }
                }
                .padding(24)

                HStack(spacing: 12) {
                    Button {
                        Task { await advanceGallery() }
                    } label: {
                        Label("换下一批", systemImage: "shuffle")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 10)
                            .background(CinemaTheme.amberGradient)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 32)
            }
        } else {
            CinemaEmptyState(
                icon: "sparkles.tv",
                title: "暂无可探索内容",
                message: errorMessage ?? "尝试切换范围或扫描更多视频与照片。",
                actionTitle: "重新随机"
            ) {
                Task { await reshuffleGallery() }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var shortFeedContent: some View {
        if isLoadingFeed && currentFeedItem == nil {
            Spacer()
            ProgressView("正在抽取推荐…").tint(CinemaTheme.amber)
            Spacer()
        } else if let item = currentFeedItem {
            VStack(spacing: 20) {
                ZStack(alignment: .bottomLeading) {
                    RemoteAsyncImage(path: item.kind == "image" ? item.effectiveMediaPath : item.effectiveThumbPath, contentMode: .fit) {
                        CinemaTheme.surfaceElevated
                    }
                    .frame(maxWidth: 880, maxHeight: 490)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))

                    if item.kind == "video" {
                        Button {
                            appState.playVideo(id: item.itemID, title: item.title, duration: item.duration, forceEmbedded: true)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(CinemaTheme.canvas)
                                .frame(width: 62, height: 62)
                                .background(CinemaTheme.amberGradient)
                                .clipShape(Circle())
                                .shadow(color: CinemaTheme.amber.opacity(0.45), radius: 16, y: 4)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: 880, maxHeight: 490)
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                        .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                )

                VStack(spacing: 10) {
                    Text(item.title)
                        .font(CinemaTheme.sectionTitle(20))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(2)

                    HStack(spacing: 12) {
                        if item.kind == "video" {
                            Button {
                                appState.playVideo(id: item.itemID, title: item.title, duration: item.duration, forceEmbedded: true)
                            } label: {
                                Label("立即播放", systemImage: "play.fill")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundStyle(CinemaTheme.canvas)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 9)
                                    .background(CinemaTheme.amberGradient)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                appState.openVideoDetail(videoID: item.itemID)
                            } label: {
                                Label("详情", systemImage: "info.circle")
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .cinemaPill(active: false)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            toggleShortFeedFavorite(item)
                        } label: {
                            Label(item.isFavorite ? "已收藏" : "收藏", systemImage: item.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(item.isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .cinemaPill(active: false)
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await loadNextShortFeed() }
                        } label: {
                            Label(isLoadingFeed ? "抽取中…" : "下一条", systemImage: "forward.fill")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(CinemaTheme.amberBright)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(CinemaTheme.amber.opacity(0.15))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoadingFeed)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            CinemaEmptyState(
                icon: "play.square.stack",
                title: "当前范围暂无更多推荐",
                message: "可以切换范围或重置已浏览记录。",
                actionTitle: "重新抽取"
            ) {
                seenFeedKeys = []
                Task { await loadNextShortFeed() }
            }
            Spacer()
        }
    }

    // MARK: - API

    private func loadGallery() async {
        isLoadingGallery = true
        defer { isLoadingGallery = false }
        do {
            exploreResult = try await appState.api.openExplore(scope: scope.rawValue)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func advanceGallery() async {
        isLoadingGallery = true
        defer { isLoadingGallery = false }
        let keys = exploreResult?.items.map(\.itemKey) ?? []
        do {
            exploreResult = try await appState.api.updateExplore(scope: scope.rawValue, action: "advance", itemKeys: keys)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func reshuffleGallery() async {
        isLoadingGallery = true
        defer { isLoadingGallery = false }
        do {
            exploreResult = try await appState.api.updateExplore(scope: scope.rawValue, action: "reshuffle")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadShortFeedScopes() async {
        feedScopes = (try? await appState.api.fetchShortFeedScopes()) ?? []
    }

    private func loadNextShortFeed() async {
        isLoadingFeed = true
        defer { isLoadingFeed = false }
        do {
            let next = try await appState.api.fetchShortFeedNext(
                scope: selectedFeedScope,
                media: "all",
                exclude: Array(seenFeedKeys.suffix(40))
            )
            currentFeedItem = next
            seenFeedKeys.append(next.itemKey)
        } catch {
            if !seenFeedKeys.isEmpty {
                seenFeedKeys = []
                currentFeedItem = try? await appState.api.fetchShortFeedNext(scope: selectedFeedScope, media: "all", exclude: [])
            } else {
                currentFeedItem = nil
            }
        }
    }

    private func toggleShortFeedFavorite(_ item: ShortFeedItem) {
        let next = !item.isFavorite
        currentFeedItem?.isFavorite = next
        Task {
            do {
                if item.kind == "video" {
                    try await appState.api.patchVideo(id: item.itemID, favorite: next)
                } else {
                    try await appState.api.patchImage(id: item.itemID, favorite: next)
                }
            } catch {
                currentFeedItem?.isFavorite = !next
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

private struct ExploreGalleryTile: View {
    let item: ExploreCard
    let onTap: () -> Void
    let onPlay: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                RemoteAsyncImage(path: item.effectiveThumbPath, contentMode: .fill) {
                    CinemaTheme.surfaceElevated
                }
                .aspectRatio(16.0 / 10.0, contentMode: .fill)
                .clipped()

                LinearGradient(colors: [.clear, Color.black.opacity(0.68)], startPoint: .center, endPoint: .bottom)

                if hovered && item.kind == "video" {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .frame(width: 40, height: 40)
                            .background(CinemaTheme.amberGradient)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                HStack {
                    CinemaMetaBadge(text: item.kind == "video" ? "视频" : "照片")
                    Spacer()
                    if item.kind == "video" && item.duration > 0 {
                        CinemaMetaBadge(text: item.formattedDuration)
                    }
                }
                .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(hovered ? CinemaTheme.amberBorder : CinemaTheme.hairline, lineWidth: hovered ? 1.2 : 1)
            )

            Text(item.title)
                .font(CinemaTheme.cardTitle(13))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: onTap)
    }
}
