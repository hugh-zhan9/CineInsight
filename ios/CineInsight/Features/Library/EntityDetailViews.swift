import SwiftUI

// MARK: - Person Detail View

struct PersonDetailView: View {
    let personID: Int

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    @State private var detail: PersonDetailResponse?
    @State private var isLoading: Bool = true
    @State private var errorMessage: String?
    @State private var selectedTab: Int = 0 // 0: 作品海报墙, 1: 关联图片
    @State private var viewerPresentation: PhotoViewerPresentation?

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let images: [ImageCard]
        let initialIndex: Int
    }

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            if isLoading && detail == nil {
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
                .padding(.top, 32)
            } else if let errorMessage, detail == nil {
                CinemaEmptyState(
                    icon: "person.crop.circle.badge.exclamationmark",
                    title: "无法加载人物信息",
                    message: errorMessage,
                    actionTitle: "重试"
                ) {
                    Task { await load() }
                }
            } else if let detail {
                VStack(alignment: .leading, spacing: 20) {
                    portraitHeader(detail)

                    if !detail.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(detail.tags) { tag in
                                    CinemaTagChip(tag: tag, onTap: {
                                        router.openLibraryFiltered(tagID: tag.id, segment: 0)
                                    })
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }

                    segmentBar(detail)

                    if selectedTab == 0 {
                        if detail.videos.isEmpty {
                            CinemaEmptyState(
                                icon: "film",
                                title: "暂无关联视频",
                                message: "该人物名下还没有已关联的影片记录。"
                            )
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(detail.videos) { video in
                                    CinemaPosterCard(video: video) {
                                        router.openVideo(video.id, macID: api.macID)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    } else {
                        if detail.images.isEmpty {
                            CinemaEmptyState(
                                icon: "photo.on.rectangle",
                                title: "暂无关联图片",
                                message: "该人物名下还没有已关联的照片或剧照。"
                            )
                        } else {
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(Array(detail.images.enumerated()), id: \.element.id) { idx, image in
                                    Button {
                                        viewerPresentation = PhotoViewerPresentation(images: detail.images, initialIndex: idx)
                                    } label: {
                                        Color.clear
                                            .aspectRatio(1, contentMode: .fit)
                                            .overlay {
                                                PinnedAsyncImage(
                                                    path: router.versionedImagePath(image.effectiveThumbPath, imageID: image.id, macID: api.macID),
                                                    contentMode: .fill
                                                )
                                            }
                                            .clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.bottom, 32)
            }
        }
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .navigationTitle(detail?.person.name ?? "人物详情")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: personID) {
            await load()
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if var current = detail {
                current.videos.removeAll { router.isVideoDeleted($0.id, macID: api.macID) }
                current.images.removeAll { router.isImageDeleted($0.id, macID: api.macID) }
                detail = current
            }
            Task { await load() }
        }
        .refreshable {
            await load()
        }
        .fullScreenCover(item: $viewerPresentation) { presentation in
            PhotoViewerSheet(images: presentation.images, initialIndex: presentation.initialIndex) { updated in
                if var current = detail {
                    current.images = updated
                    detail = current
                }
            }
            .macSession(api.macID)
        }
    }

    private func portraitHeader(_ detail: PersonDetailResponse) -> some View {
        let person = detail.person
        let avatarPath = person.avatarPath.isEmpty ? "/api/ios/v1/thumb/person/\(person.id)" : person.avatarPath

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
                .frame(width: 112, height: 112)
                .clipShape(Circle())
                .overlay(
                    Circle()
                        .stroke(CinemaTheme.amberGradient, lineWidth: 2)
                )
                .shadow(color: CinemaTheme.amber.opacity(0.2), radius: 18, y: 6)

                VStack(spacing: 4) {
                    Text(person.name.isEmpty ? "人物 #\(person.id)" : person.name)
                        .font(CinemaTheme.heroTitle(24))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .multilineTextAlignment(.center)

                    if !person.alias.isEmpty {
                        Text(person.alias)
                            .font(CinemaTheme.caption(12.5))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                }

                HStack(spacing: 10) {
                    statPill(icon: "film", value: "\(max(person.videoCount, detail.videos.count)) 部影片")
                    statPill(icon: "photo", value: "\(max(person.imageCount, detail.images.count)) 张图片")
                }

                if !person.bio.isEmpty {
                    Text(person.bio)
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

    private func segmentBar(_ detail: PersonDetailResponse) -> some View {
        HStack(spacing: 8) {
            segmentButton(title: "作品海报墙 (\(detail.videos.count))", index: 0)
            segmentButton(title: "关联图片 (\(detail.images.count))", index: 1)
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

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            detail = try await api.fetchPersonDetail(id: personID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Collection Detail View

struct CollectionDetailView: View {
    let collectionID: Int

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    @State private var detail: CollectionDetailResponse?
    @State private var isLoading: Bool = true
    @State private var isEnqueuing: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if isLoading && detail == nil {
                VStack(spacing: 16) {
                    CinemaShimmerBox().frame(height: 240)
                    CinemaShimmerBox().frame(height: 64).padding(.horizontal, 16)
                    CinemaShimmerBox().frame(height: 110).padding(.horizontal, 16)
                }
            } else if let errorMessage, detail == nil {
                CinemaEmptyState(
                    icon: "rectangle.stack.badge.minus",
                    title: "无法加载作品集",
                    message: errorMessage,
                    actionTitle: "重试"
                ) {
                    Task { await load() }
                }
            } else if let detail {
                VStack(alignment: .leading, spacing: 20) {
                    heroHeader(detail)

                    VStack(alignment: .leading, spacing: 12) {
                        CinemaSectionHeader(
                            title: "作品列表",
                            subtitle: "共 \(detail.videos.count) 部 · 点击查看详情或直接续播"
                        )

                        if detail.videos.isEmpty {
                            CinemaEmptyState(
                                icon: "film",
                                title: "作品集为空",
                                message: "当前作品集内暂无影片。"
                            )
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(Array(detail.videos.enumerated()), id: \.element.id) { index, video in
                                    collectionWorkRow(index: index + 1, video: video, queueIDs: detail.videos.map(\.id))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 36)
            }
        }
        .background(CinemaTheme.canvas.ignoresSafeArea())
        .navigationTitle(detail?.collection.name ?? "作品集")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: collectionID) {
            await load()
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if var current = detail {
                current.videos.removeAll { router.isVideoDeleted($0.id, macID: api.macID) }
                detail = current
            }
            Task { await load() }
        }
        .refreshable {
            await load()
        }
    }

    private func heroHeader(_ detail: CollectionDetailResponse) -> some View {
        let col = detail.collection
        let coverPath = col.coverThumbPath.isEmpty
            ? "/api/ios/v1/thumb/collection/\(col.id)"
            : col.coverThumbPath
        let queueIDs = detail.videos.map(\.id)
        let targetNext = detail.nextVideo
            ?? detail.videos.first(where: { !$0.isWatched })
            ?? detail.videos.first

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                PinnedAsyncImage(path: coverPath, contentMode: .fill) {
                    CinemaTheme.surfaceElevated
                }
                .frame(height: 230)
                .frame(maxWidth: .infinity)
                .clipped()

                CinemaTheme.heroBottomGradient

                VStack(alignment: .leading, spacing: 8) {
                    Text(col.name)
                        .font(CinemaTheme.heroTitle(26))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    if !col.description.isEmpty {
                        Text(col.description)
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(3)
                    }

                    HStack(spacing: 10) {
                        Text("已看 \(col.watchedCount) / \(max(col.videoCount, detail.videos.count))")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.amberBright)

                        Spacer()

                        Text(String(format: "%.0f%%", col.progressRatio * 100))
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }

                    CinemaProgressBar(progress: col.progressRatio, height: 4)
                }
                .padding(16)
            }

            HStack(spacing: 10) {
                Button {
                    if let next = targetNext {
                        router.playVideo(next, queueVideoIDs: queueIDs, macID: api.macID)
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
                    Task { await enqueueAll(videoIDs: queueIDs) }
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
                .disabled(queueIDs.isEmpty || isEnqueuing)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
        }
    }

    private func collectionWorkRow(index: Int, video: VideoCard, queueIDs: [Int]) -> some View {
        HStack(spacing: 12) {
            Button {
                router.openVideo(video.id, macID: api.macID)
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
                router.playVideo(video, queueVideoIDs: queueIDs, macID: api.macID)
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

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            detail = try await api.fetchCollectionDetail(id: collectionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func enqueueAll(videoIDs: [Int]) async {
        guard !videoIDs.isEmpty else { return }
        isEnqueuing = true
        defer { isEnqueuing = false }
        do {
            _ = try await api.editQueue(QueueEditRequest(action: "append", videoIDs: videoIDs))
            router.showToast("已将 \(videoIDs.count) 部影片加入待播队列")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}
