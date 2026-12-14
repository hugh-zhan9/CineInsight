import PhotosUI
import SwiftUI
import UIKit

/// Full-screen Obsidian Cinema unified search & visual reverse-image scene search modal.
struct UnifiedSearchView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @FocusState private var isSearchFocused: Bool

    @State private var unifiedResult: UnifiedSearchResponse?
    @State private var isSearchingText: Bool = false
    @State private var textError: String?

    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var pickedPreviewImage: UIImage?
    @State private var sceneMatches: [SceneSearchMatch] = []
    @State private var sceneElapsedMs: Int = 0
    @State private var isSearchingImage: Bool = false
    @State private var imageSearchError: String?

    @State private var photoViewerPresentation: PhotoViewerPresentation?

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let images: [ImageCard]
        let initialIndex: Int
    }

    init() {}

    private var isImageSearchMode: Bool {
        pickedPreviewImage != nil || isSearchingImage || !sceneMatches.isEmpty || imageSearchError != nil
    }

    var body: some View {
        if fleet.mode == .merged {
            MergedUnifiedSearchView()
        } else {
            singleModeBody
        }
    }

    private var singleModeBody: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchHeaderBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                if let noticeText = capabilityNoticeText {
                    capabilityNoticeBanner(noticeText)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                Divider().overlay(CinemaTheme.hairline)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if isImageSearchMode {
                            imageSearchResultsSection
                        } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            emptyQueryPrompt
                        } else if isSearchingText && unifiedResult == nil {
                            HStack {
                                Spacer()
                                ProgressView("正在检索片库…")
                                    .tint(CinemaTheme.amber)
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                Spacer()
                            }
                            .padding(.vertical, 52)
                        } else if let textError {
                            CinemaEmptyState(
                                icon: "exclamationmark.triangle",
                                title: "搜索失败",
                                message: textError
                            )
                        } else if let res = unifiedResult {
                            if res.isEmpty {
                                CinemaEmptyState(
                                    icon: "magnifyingglass",
                                    title: "没有找到相关内容",
                                    message: "未匹配到「\(query)」相关的影片、图片、人物或作品集。"
                                )
                            } else {
                                unifiedResultsSections(res)
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                isSearchFocused = true
            }
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if var res = unifiedResult {
                res.videos.removeAll { router.isVideoDeleted($0.id) }
                res.images.removeAll { router.isImageDeleted($0.id) }
                res.dialogueHits.removeAll { router.isVideoDeleted($0.videoID) }
                res.visualHits.removeAll { router.isVideoDeleted($0.videoID) }
                res.semanticHits.removeAll { router.isVideoDeleted($0.video.id) }
                unifiedResult = res
            }
            sceneMatches.removeAll { router.isVideoDeleted($0.videoID) }
        }
        .onChange(of: query) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && isImageSearchMode {
                clearImageSearch()
            }
            Task {
                try? await Task.sleep(for: .milliseconds(280))
                if !Task.isCancelled && query == newValue {
                    await performTextSearch(trimmed)
                }
            }
        }
        .onChange(of: pickedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePickedPhoto(newItem) }
        }
        .fullScreenCover(item: $photoViewerPresentation) { presentation in
            PhotoViewerSheet(images: presentation.images, initialIndex: presentation.initialIndex)
                .macSession(api.macID)
        }
    }

    // MARK: - Top Search Bar

    private var searchHeaderBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CinemaTheme.amber)

                TextField("搜索影片、人物、作品集、标签…", text: $query)
                    .font(.system(size: 14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .focused($isSearchFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await performTextSearch(query.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                        unifiedResult = nil
                        textError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
            )

            PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                HStack(spacing: 4) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 15, weight: .semibold))
                    Text("搜图")
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(CinemaTheme.amberBright)
                .padding(.horizontal, 11)
                .frame(height: 42)
                .background(CinemaTheme.amber.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.amber.opacity(0.45), lineWidth: 1)
                )
            }

            Button("取消") {
                router.showSearchSheet = false
                dismiss()
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(CinemaTheme.inkSecondary)
        }
    }

    private var capabilityNoticeText: String? {
        let caps = api.serverCapabilities
        if !caps.semanticSearch && !caps.sceneSearch {
            return "Mac 端尚未构建语义索引与场景索引，可在控制台任务中心触发构建。"
        } else if !caps.sceneSearch {
            return "Mac 端尚未开启或构建视觉场景索引，以图搜画面可能无结果。"
        } else if !caps.semanticSearch {
            return "Mac 端尚未构建 pgvector 语义索引，当前仅执行关键词匹配。"
        }
        return nil
    }

    private func capabilityNoticeBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(CinemaTheme.amber)
            Text(text)
                .font(CinemaTheme.caption(11.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(CinemaTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                .stroke(CinemaTheme.hairline, lineWidth: 1)
        )
    }

    private var emptyQueryPrompt: some View {
        VStack(spacing: 20) {
            CinemaEmptyState(
                icon: "sparkles.magnifyingglass",
                title: "全库统一检索",
                message: "输入片名、人物、作品集、标签关键词，或点击右上角「搜图」上传截图直接定位画面时间轴。"
            )
        }
    }

    // MARK: - Image Search Results

    private var imageSearchResultsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                if let preview = pickedPreviewImage {
                    Image(uiImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(CinemaTheme.amber, lineWidth: 1.5)
                        )
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("以图搜画面")
                        .font(CinemaTheme.sectionTitle(17))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    if isSearchingImage {
                        Text("正在比对视觉特征帧…")
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(CinemaTheme.amber)
                    } else if let imageSearchError {
                        Text(imageSearchError)
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(CinemaTheme.crimson)
                    } else {
                        Text("命中 \(sceneMatches.count) 个视觉片段 · 耗时 \(sceneElapsedMs) ms")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }

                Spacer()

                Button("清除") {
                    clearImageSearch()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(CinemaTheme.amber)
            }
            .padding(12)
            .cinemaCard()

            if isSearchingImage {
                HStack {
                    Spacer()
                    ProgressView().tint(CinemaTheme.amber)
                    Spacer()
                }
                .padding(.vertical, 32)
            } else if sceneMatches.isEmpty && imageSearchError == nil {
                CinemaEmptyState(
                    icon: "photo.badge.magnifyingglass",
                    title: "未命中相似画面",
                    message: "请尝试更换画面截图，或先在控制台构建场景索引。"
                )
            } else {
                CinemaSectionHeader(
                    title: "视觉画面命中",
                    subtitle: "点击直接从命中时间点前 2 秒开始播放"
                )

                LazyVStack(spacing: 10) {
                    ForEach(sceneMatches) { match in
                        Button {
                            let seekPos = max(0, match.timestampSeconds - 2)
                            router.showSearchSheet = false
                            dismiss()
                            router.playVideo(
                                id: match.videoID,
                                title: match.title,
                                sourceVersion: match.sourceVersion,
                                startPosition: seekPos,
                                duration: match.duration
                            )
                        } label: {
                            HStack(spacing: 12) {
                                PinnedAsyncImage(path: match.effectiveThumbPath, contentMode: .fill)
                                    .frame(width: 112, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(alignment: .bottomTrailing) {
                                        Text(match.formattedTimestamp)
                                            .font(CinemaTheme.metadata(10.5))
                                            .foregroundStyle(CinemaTheme.canvas)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(CinemaTheme.amberBright)
                                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                            .padding(4)
                                    }

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(match.title.isEmpty ? "视频 #\(match.videoID)" : match.title)
                                        .font(CinemaTheme.cardTitle(14))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(2)

                                    HStack(spacing: 8) {
                                        Text("时间点 \(match.formattedTimestamp)")
                                            .font(CinemaTheme.metadata(11.5))
                                            .foregroundStyle(CinemaTheme.amber)
                                        if match.score > 0 {
                                            Text(String(format: "相似度 %.0f%%", min(100, match.score * 100)))
                                                .font(CinemaTheme.metadata(11))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 26))
                                    .foregroundStyle(CinemaTheme.amber)
                            }
                            .padding(10)
                            .cinemaCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Unified Text Search Sections

    @ViewBuilder
    private func unifiedResultsSections(_ res: UnifiedSearchResponse) -> some View {
        // People & Collections
        if !res.people.isEmpty || !res.collections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CinemaSectionHeader(title: "人物与作品集")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(res.people) { person in
                            Button {
                                router.showSearchSheet = false
                                dismiss()
                                router.openPerson(person.id)
                            } label: {
                                VStack(spacing: 6) {
                                    let avatar = person.avatarPath.isEmpty
                                        ? "/api/ios/v1/thumb/person/\(person.id)"
                                        : person.avatarPath
                                    PinnedAsyncImage(path: avatar, contentMode: .fill)
                                        .frame(width: 58, height: 58)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(CinemaTheme.amber.opacity(0.6), lineWidth: 1.5))
                                    Text(person.name)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                        .lineLimit(1)
                                }
                                .frame(width: 72)
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(res.collections) { col in
                            Button {
                                router.showSearchSheet = false
                                dismiss()
                                router.openCollection(col.id)
                            } label: {
                                HStack(spacing: 10) {
                                    let cover = col.coverThumbPath.isEmpty
                                        ? "/api/ios/v1/thumb/collection/\(col.id)"
                                        : col.coverThumbPath
                                    PinnedAsyncImage(path: cover, contentMode: .fill)
                                        .frame(width: 46, height: 58)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(col.name)
                                            .font(CinemaTheme.cardTitle(13))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)
                                        Text("已看 \(col.watchedCount)/\(col.videoCount)")
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(CinemaTheme.amberBright)
                                    }
                                }
                                .padding(8)
                                .cinemaCard()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }

        // Videos
        if !res.videos.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CinemaSectionHeader(title: "视频", subtitle: "\(res.videos.count) 部匹配")

                LazyVStack(spacing: 10) {
                    ForEach(res.videos) { video in
                        Button {
                            router.showSearchSheet = false
                            dismiss()
                            router.openVideo(video.id)
                        } label: {
                            HStack(spacing: 12) {
                                PinnedAsyncImage(path: video.effectiveThumbPath, contentMode: .fill)
                                    .frame(width: 60, height: 84)
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                VStack(alignment: .leading, spacing: 4) {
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

                                    if video.effectiveRating > 0 {
                                        CinemaRatingBadge(rating: video.effectiveRating)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                            .padding(10)
                            .cinemaCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        // Images
        if !res.images.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CinemaSectionHeader(title: "图片", subtitle: "\(res.images.count) 张匹配")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(res.images.enumerated()), id: \.element.id) { idx, img in
                            Button {
                                photoViewerPresentation = PhotoViewerPresentation(images: res.images, initialIndex: idx)
                            } label: {
                                PinnedAsyncImage(path: router.versionedImagePath(img.effectiveThumbPath, imageID: img.id), contentMode: .fill)
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(CinemaTheme.hairline, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }

        // Tags
        if !res.tags.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CinemaSectionHeader(title: "标签")
                CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(res.tags) { tag in
                        CinemaTagChip(tag: tag, onTap: {
                            router.showSearchSheet = false
                            dismiss()
                            router.openLibraryFiltered(tagID: tag.id, segment: 0)
                        })
                    }
                }
            }
        }

        // Watchlist
        if !res.watchlist.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CinemaSectionHeader(title: "想看片单")
                ForEach(res.watchlist) { item in
                    Button {
                        if let vid = item.linkedVideoID {
                            router.showSearchSheet = false
                            dismiss()
                            router.openVideo(vid)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.inLibrary ? "checkmark.seal.fill" : "bookmark.fill")
                                .foregroundStyle(item.inLibrary ? CinemaTheme.amber : CinemaTheme.inkSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(CinemaTheme.cardTitle(13.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                if item.year > 0 || !item.genres.isEmpty {
                                    Text([item.year > 0 ? "\(item.year)" : "", item.genres].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(CinemaTheme.caption(11))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                            }
                            Spacer()
                            if item.inLibrary {
                                Text("片库已有")
                                    .font(CinemaTheme.caption(10.5))
                                    .foregroundStyle(CinemaTheme.canvas)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(CinemaTheme.amber)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(10)
                        .cinemaCard()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Actions

    private func performTextSearch(_ trimmed: String) async {
        guard !trimmed.isEmpty else {
            unifiedResult = nil
            textError = nil
            return
        }
        isSearchingText = true
        textError = nil
        defer { isSearchingText = false }
        do {
            unifiedResult = try await api.unifiedSearch(query: trimmed, limit: 24)
        } catch {
            textError = error.localizedDescription
        }
    }

    private func handlePickedPhoto(_ item: PhotosPickerItem) async {
        isSearchingImage = true
        imageSearchError = nil
        sceneMatches = []
        defer { isSearchingImage = false }

        do {
            guard let rawData = try await item.loadTransferable(type: Data.self),
                  let uiImage = UIImage(data: rawData)
            else {
                imageSearchError = "无法读取所选图片"
                return
            }
            pickedPreviewImage = uiImage
            let resized = resizeImageIfNeeded(uiImage, maxDimension: 1024)
            guard let jpegData = resized.jpegData(compressionQuality: 0.82) else {
                imageSearchError = "图片压缩失败"
                return
            }
            let base64 = jpegData.base64EncodedString()
            let res = try await api.searchByImage(base64: base64, limit: 24)
            sceneMatches = res.items
            sceneElapsedMs = res.elapsedMs
        } catch {
            imageSearchError = error.localizedDescription
        }
    }

    private func clearImageSearch() {
        pickedPhotoItem = nil
        pickedPreviewImage = nil
        sceneMatches = []
        sceneElapsedMs = 0
        imageSearchError = nil
    }

    private func resizeImageIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension, maxSide > 0 else { return image }
        let scale = maxDimension / maxSide
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
