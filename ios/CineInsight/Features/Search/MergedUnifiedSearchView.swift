import PhotosUI
import SwiftUI
import UIKit

/// Merged-mode unified search & reverse-image scene search across all active Macs.
struct MergedUnifiedSearchView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @FocusState private var isSearchFocused: Bool

    @State private var unifiedResult: MergedUnifiedSearchResult?
    @State private var isSearchingText: Bool = false
    @State private var textError: String?
    @State private var textFailedMacIDs: [String] = []
    @State private var textSearchTask: Task<Void, Never>?
    @State private var textSearchGeneration: UInt64 = 0

    @State private var pickedPhotoItem: PhotosPickerItem?
    @State private var pickedPreviewImage: UIImage?
    @State private var lastImageBase64: String?
    @State private var sceneMatches: [Owned<SceneSearchMatch>] = []
    @State private var sceneElapsedMs: Int = 0
    @State private var isSearchingImage: Bool = false
    @State private var imageSearchError: String?
    @State private var imageFailedMacIDs: [String] = []
    @State private var imageSearchTask: Task<Void, Never>?
    @State private var imageSearchGeneration: UInt64 = 0

    @State private var photoViewerPresentation: PhotoViewerPresentation?

    private struct PhotoViewerPresentation: Identifiable {
        let id = UUID()
        let macID: String
        let images: [ImageCard]
        let initialIndex: Int
    }

    private var isImageSearchMode: Bool {
        pickedPreviewImage != nil || isSearchingImage || !sceneMatches.isEmpty || imageSearchError != nil
    }

    private var activeFailedMacIDs: [String] {
        isImageSearchMode ? imageFailedMacIDs : textFailedMacIDs
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchHeaderBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                MergedStatusBanner()
                    .padding(.horizontal, 16)
                    .padding(.bottom, fleet.visibleMergedStatusIssues.isEmpty ? 0 : 8)

                if !activeFailedMacIDs.isEmpty {
                    MergedQueryFailureBanner(failedMacIDs: activeFailedMacIDs) {
                        if isImageSearchMode {
                            retryImageSearch()
                        } else {
                            scheduleTextSearch(query, debounce: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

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
                                ProgressView("正在检索所有 Mac 片库…")
                                    .tint(CinemaTheme.amber)
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                Spacer()
                            }
                            .padding(.vertical, 52)
                        } else if let textError {
                            CinemaEmptyState(
                                icon: "exclamationmark.triangle",
                                title: "搜索失败",
                                message: textError,
                                actionTitle: "重试"
                            ) {
                                scheduleTextSearch(query, debounce: false)
                            }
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
        .onDisappear {
            textSearchTask?.cancel()
            imageSearchTask?.cancel()
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            if var res = unifiedResult {
                res.videos.removeAll { router.isVideoDeleted($0.item.id, macID: $0.macID) }
                res.images.removeAll { router.isImageDeleted($0.item.id, macID: $0.macID) }
                res.dialogueHits.removeAll { router.isVideoDeleted($0.item.videoID, macID: $0.macID) }
                res.visualHits.removeAll { router.isVideoDeleted($0.item.videoID, macID: $0.macID) }
                unifiedResult = res
            }
            sceneMatches.removeAll { router.isVideoDeleted($0.item.videoID, macID: $0.macID) }
        }
        .onChange(of: query) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && isImageSearchMode {
                clearImageSearch()
            }
            scheduleTextSearch(newValue, debounce: true)
        }
        .onChange(of: pickedPhotoItem) { _, newItem in
            guard let newItem else { return }
            schedulePhotoSearch(newItem)
        }
        .fullScreenCover(item: $photoViewerPresentation) { presentation in
            PhotoViewerSheet(images: presentation.images, initialIndex: presentation.initialIndex)
                .macSession(presentation.macID)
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
                        scheduleTextSearch(query, debounce: false)
                    }

                if !query.isEmpty {
                    Button {
                        textSearchTask?.cancel()
                        textSearchGeneration &+= 1
                        query = ""
                        unifiedResult = nil
                        textError = nil
                        textFailedMacIDs = []
                        isSearchingText = false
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
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else { return nil }
        let anySemantic = sessions.contains { $0.api.serverCapabilities.semanticSearch }
        let anyScene = sessions.contains { $0.api.serverCapabilities.sceneSearch }
        if !anySemantic && !anyScene {
            return "各台 Mac 尚未构建语义索引与场景索引，可在控制台任务中心触发构建。"
        } else if !anyScene {
            return "各台 Mac 尚未开启或构建视觉场景索引，以图搜画面可能无结果。"
        } else if !anySemantic {
            return "各台 Mac 尚未构建 pgvector 语义索引，当前仅执行关键词匹配。"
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
                message: "同时检索所有 Mac 的影片、人物、作品集、标签关键词，或点击右上角「搜图」上传截图直接定位画面时间轴。"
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
                        Text("正在比对各台 Mac 视觉特征帧…")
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
                    ForEach(sceneMatches, id: \.scopedID) { owned in
                        let match = owned.item
                        Button {
                            let seekPos = max(0, match.timestampSeconds - 2)
                            router.showSearchSheet = false
                            dismiss()
                            router.playVideo(
                                id: match.videoID,
                                title: match.title,
                                sourceVersion: match.sourceVersion,
                                startPosition: seekPos,
                                duration: match.duration,
                                macID: owned.macID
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
                                        MacOriginBadge(macID: owned.macID)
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
                        .macSession(owned.macID)
                    }
                }
            }
        }
    }

    // MARK: - Unified Text Search Sections

    @ViewBuilder
    private func unifiedResultsSections(_ res: MergedUnifiedSearchResult) -> some View {
        // People & Collections (merged by normalized name)
        if !res.people.isEmpty || !res.collections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CinemaSectionHeader(title: "人物与作品集")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(res.people) { person in
                            Button {
                                router.showSearchSheet = false
                                dismiss()
                                router.openMergedPerson(person)
                            } label: {
                                VStack(spacing: 6) {
                                    let avatar = person.representativeThumbPath.isEmpty
                                        ? "/api/ios/v1/thumb/person/\(person.representativeID)"
                                        : person.representativeThumbPath
                                    PinnedAsyncImage(path: avatar, contentMode: .fill)
                                        .macSession(person.representativeMacID)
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
                                router.openMergedCollection(col)
                            } label: {
                                HStack(spacing: 10) {
                                    let cover = col.representativeThumbPath.isEmpty
                                        ? "/api/ios/v1/thumb/collection/\(col.representativeID)"
                                        : col.representativeThumbPath
                                    PinnedAsyncImage(path: cover, contentMode: .fill)
                                        .macSession(col.representativeMacID)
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
                    ForEach(res.videos) { owned in
                        let video = owned.item
                        Button {
                            router.showSearchSheet = false
                            dismiss()
                            router.openVideo(video.id, macID: owned.macID)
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

                                    HStack(spacing: 6) {
                                        if video.effectiveRating > 0 {
                                            CinemaRatingBadge(rating: video.effectiveRating)
                                        }
                                        MacOriginBadge(macID: owned.macID)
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
                        .macSession(owned.macID)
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
                        ForEach(res.images) { owned in
                            let img = owned.item
                            Button {
                                let sameMacImages = res.images
                                    .filter { $0.macID == owned.macID }
                                    .map(\.item)
                                let initialIdx = sameMacImages.firstIndex(where: { $0.id == img.id }) ?? 0
                                photoViewerPresentation = PhotoViewerPresentation(
                                    macID: owned.macID,
                                    images: sameMacImages,
                                    initialIndex: initialIdx
                                )
                            } label: {
                                PinnedAsyncImage(
                                    path: router.versionedImagePath(img.effectiveThumbPath, imageID: img.id, macID: owned.macID),
                                    contentMode: .fill
                                )
                                .frame(width: 96, height: 96)
                                .overlay(alignment: .topLeading) {
                                    MacOriginBadge(macID: owned.macID)
                                        .padding(4)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .macSession(owned.macID)
                        }
                    }
                }
            }
        }

        // Tags (merged by normalized name)
        if !res.tags.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CinemaSectionHeader(title: "标签")
                CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(res.tags) { tag in
                        let chipTag = MediaTag(
                            id: tag.representativeID,
                            name: tag.name,
                            color: tag.color,
                            videoCount: tag.videoCount,
                            imageCount: tag.imageCount
                        )
                        CinemaTagChip(tag: chipTag, onTap: {
                            router.showSearchSheet = false
                            dismiss()
                            router.openLibraryFiltered(
                                tagID: tag.representativeID,
                                tagMacID: tag.representativeMacID,
                                segment: 0
                            )
                        })
                    }
                }
            }
        }

        // Watchlist
        if !res.watchlist.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CinemaSectionHeader(title: "想看片单")
                ForEach(res.watchlist) { owned in
                    let item = owned.item
                    Button {
                        if let vid = item.linkedVideoID {
                            router.showSearchSheet = false
                            dismiss()
                            router.openVideo(vid, macID: owned.macID)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.inLibrary ? "checkmark.seal.fill" : "bookmark.fill")
                                .foregroundStyle(item.inLibrary ? CinemaTheme.amber : CinemaTheme.inkSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(item.title)
                                        .font(CinemaTheme.cardTitle(13.5))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    MacOriginBadge(macID: owned.macID)
                                }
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

    private func scheduleTextSearch(_ rawQuery: String, debounce: Bool) {
        textSearchTask?.cancel()
        textSearchGeneration &+= 1
        let gen = textSearchGeneration
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            unifiedResult = nil
            textError = nil
            textFailedMacIDs = []
            isSearchingText = false
            return
        }

        let task = Task { @MainActor in
            if debounce {
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled, gen == textSearchGeneration else { return }
            }
            await executeTextSearch(trimmed, generation: gen)
        }
        textSearchTask = task
    }

    @MainActor
    private func executeTextSearch(_ trimmed: String, generation gen: UInt64) async {
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if gen == textSearchGeneration {
                unifiedResult = nil
                textError = "当前没有可用的 Mac 连接"
                textFailedMacIDs = []
                isSearchingText = false
            }
            return
        }

        isSearchingText = true
        textError = nil
        defer {
            if gen == textSearchGeneration {
                isSearchingText = false
            }
        }

        enum SearchOutcome: Sendable {
            case success(UnifiedSearchResponse)
            case failure(String)
        }

        let results: [(Int, String, SearchOutcome)] = await withTaskGroup(of: (Int, String, SearchOutcome).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let client = session.api
                group.addTask {
                    do {
                        let resp = try await client.unifiedSearch(query: trimmed, limit: 24)
                        return (idx, macID, .success(resp))
                    } catch {
                        return (idx, macID, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, String, SearchOutcome)] = []
            collected.reserveCapacity(sessions.count)
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled, gen == textSearchGeneration else { return }

        var successes: [(macID: String, response: UnifiedSearchResponse)] = []
        var failed: [String] = []
        var firstError: String?

        for (_, macID, outcome) in results {
            switch outcome {
            case .success(let resp):
                successes.append((macID: macID, response: resp))
            case .failure(let message):
                failed.append(macID)
                if firstError == nil { firstError = message }
            }
        }

        textFailedMacIDs = failed
        if successes.isEmpty {
            unifiedResult = nil
            textError = firstError ?? "搜索失败"
            return
        }

        unifiedResult = MergedSearchLogic.mergeTextSearch(
            query: trimmed,
            responses: successes,
            limit: 24
        )
        textError = nil
    }

    private func schedulePhotoSearch(_ item: PhotosPickerItem) {
        imageSearchTask?.cancel()
        imageSearchGeneration &+= 1
        let gen = imageSearchGeneration
        isSearchingImage = true
        imageSearchError = nil
        imageFailedMacIDs = []
        sceneMatches = []

        let task = Task { @MainActor in
            defer {
                if gen == imageSearchGeneration {
                    isSearchingImage = false
                }
            }

            do {
                guard let rawData = try await item.loadTransferable(type: Data.self),
                      let uiImage = UIImage(data: rawData)
                else {
                    if gen == imageSearchGeneration {
                        imageSearchError = "无法读取所选图片"
                    }
                    return
                }
                guard !Task.isCancelled, gen == imageSearchGeneration else { return }
                pickedPreviewImage = uiImage
                let resized = resizeImageIfNeeded(uiImage, maxDimension: 1024)
                guard let jpegData = resized.jpegData(compressionQuality: 0.82) else {
                    imageSearchError = "图片压缩失败"
                    return
                }
                let base64 = jpegData.base64EncodedString()
                lastImageBase64 = base64
                await executeImageSearch(base64: base64, generation: gen)
            } catch {
                if !Task.isCancelled, gen == imageSearchGeneration {
                    imageSearchError = error.localizedDescription
                }
            }
        }
        imageSearchTask = task
    }

    private func retryImageSearch() {
        guard let base64 = lastImageBase64, !base64.isEmpty else { return }
        imageSearchTask?.cancel()
        imageSearchGeneration &+= 1
        let gen = imageSearchGeneration
        isSearchingImage = true
        imageSearchError = nil
        imageFailedMacIDs = []

        let task = Task { @MainActor in
            defer {
                if gen == imageSearchGeneration {
                    isSearchingImage = false
                }
            }
            await executeImageSearch(base64: base64, generation: gen)
        }
        imageSearchTask = task
    }

    @MainActor
    private func executeImageSearch(base64: String, generation gen: UInt64) async {
        let sessions = fleet.queryableActiveSessions
        guard !sessions.isEmpty else {
            if gen == imageSearchGeneration {
                imageSearchError = "当前没有可用的 Mac 连接"
                imageFailedMacIDs = []
            }
            return
        }

        enum ImageOutcome: Sendable {
            case success(SceneSearchResponse)
            case failure(String)
        }

        let results: [(Int, String, ImageOutcome)] = await withTaskGroup(of: (Int, String, ImageOutcome).self) { group in
            for (idx, session) in sessions.enumerated() {
                let macID = session.macID
                let client = session.api
                group.addTask {
                    do {
                        let resp = try await client.searchByImage(base64: base64, limit: 24)
                        return (idx, macID, .success(resp))
                    } catch {
                        return (idx, macID, .failure(error.localizedDescription))
                    }
                }
            }
            var collected: [(Int, String, ImageOutcome)] = []
            collected.reserveCapacity(sessions.count)
            for await item in group {
                collected.append(item)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        guard !Task.isCancelled, gen == imageSearchGeneration else { return }

        var successes: [(macID: String, response: SceneSearchResponse)] = []
        var failed: [String] = []
        var firstError: String?

        for (_, macID, outcome) in results {
            switch outcome {
            case .success(let resp):
                successes.append((macID: macID, response: resp))
            case .failure(let message):
                failed.append(macID)
                if firstError == nil { firstError = message }
            }
        }

        imageFailedMacIDs = failed
        if successes.isEmpty {
            sceneMatches = []
            sceneElapsedMs = 0
            imageSearchError = firstError ?? "以图搜画面失败"
            return
        }

        let merged = MergedSearchLogic.mergeImageSearch(responses: successes, limit: 24)
        sceneMatches = merged.matches
        sceneElapsedMs = merged.elapsedMs
        imageSearchError = nil
    }

    private func clearImageSearch() {
        imageSearchTask?.cancel()
        imageSearchGeneration &+= 1
        pickedPhotoItem = nil
        pickedPreviewImage = nil
        lastImageBase64 = nil
        sceneMatches = []
        sceneElapsedMs = 0
        imageSearchError = nil
        imageFailedMacIDs = []
        isSearchingImage = false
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
