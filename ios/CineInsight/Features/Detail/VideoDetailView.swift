import SwiftUI

/// Rich Obsidian Dark Cinema detail view for a single video.
struct VideoDetailView: View {
    let videoID: Int

    @Environment(APIClient.self) private var api
    @Environment(LocalMediaProxy.self) private var proxy
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var detail: VideoDetailResponse?
    @State private var similarVideos: [VideoCard] = []
    @State private var diaryEntries: [DiaryEntry] = []
    @State private var isLoading: Bool = true
    @State private var errorMessage: String?

    // Interactive editing & sheets
    @State private var draftRating: Double = 0
    @State private var showEditMetadataSheet: Bool = false
    @State private var showTagManagerSheet: Bool = false
    @State private var showLinkManagerSheet: Bool = false
    @State private var showAddDiarySheet: Bool = false
    @State private var showAddBookmarkSheet: Bool = false
    @State private var showFullAnalysisSummary: Bool = false
    @State private var showTechSpecs: Bool = false
    @State private var showTrashStepOne: Bool = false
    @State private var pendingTrashDeleteFile: Bool?
    @State private var showClearCacheConfirm: Bool = false
    @State private var isMutating: Bool = false

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            if isLoading && detail == nil {
                detailLoadingSkeleton
            } else if let detail {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        headerPosterStage(detail)
                        actionDeck(detail)
                            .padding(.horizontal, 18)
                        ratingDeck(detail)
                            .padding(.horizontal, 18)
                        synopsisSection(detail)
                            .padding(.horizontal, 18)
                        contentAnalysisSection(detail)
                            .padding(.horizontal, 18)
                        tagsSection(detail)
                            .padding(.horizontal, 18)
                        peopleAndCollectionsSection(detail)
                        versionAndHistorySection(detail)
                            .padding(.horizontal, 18)
                        chaptersAndBookmarksSection(detail)
                            .padding(.horizontal, 18)
                        diarySection(detail)
                            .padding(.horizontal, 18)
                        macRemoteProcessingSection(detail)
                            .padding(.horizontal, 18)
                        technicalInfoSection(detail)
                            .padding(.horizontal, 18)
                        similarSection(detail)
                        trashSection(detail)
                            .padding(.horizontal, 18)
                    }
                    .padding(.bottom, 100)
                }
                .ignoresSafeArea(edges: .top)
                .refreshable {
                    await loadDetail(silent: true)
                }
            } else if let errorMessage {
                CinemaEmptyState(
                    icon: "film.stack",
                    title: "未能加载影片详情",
                    message: errorMessage,
                    actionTitle: "重试"
                ) {
                    Task { await loadDetail(silent: false) }
                }
                .padding(.horizontal, 20)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task(id: videoID) {
            await loadDetail(silent: false)
        }
        .onChange(of: router.libraryRefreshToken) { _, _ in
            Task { await loadDetail(silent: true) }
        }
        .sheet(isPresented: $showEditMetadataSheet) {
            if let detail {
                EditMetadataSheet(detail: detail) { updatedTitle, updatedOriginal, updatedDesc, updatedYear in
                    saveMetadata(
                        displayTitle: updatedTitle,
                        originalTitle: updatedOriginal,
                        description: updatedDesc,
                        year: updatedYear
                    )
                }
            }
        }
        .sheet(isPresented: $showTagManagerSheet) {
            if let detail {
                TagManagerSheet(
                    videoID: detail.id,
                    assignedTags: detail.tags,
                    onTagsChanged: { updatedTags in
                        self.detail?.tags = updatedTags
                        router.libraryRefreshToken += 1
                    }
                )
            }
        }
        .sheet(isPresented: $showLinkManagerSheet) {
            if let detail {
                PeopleCollectionsManagerSheet(
                    videoID: detail.id,
                    assignedPeople: detail.people,
                    assignedCollections: detail.collections,
                    onChanged: {
                        Task { await loadDetail(silent: true) }
                    }
                )
            }
        }
        .sheet(isPresented: $showAddDiarySheet) {
            if let detail {
                AddDiaryNoteSheet(
                    videoID: detail.id,
                    videoTitle: detail.effectiveTitle,
                    defaultRating: detail.personalRating > 0 ? detail.personalRating : detail.rating,
                    onSaved: {
                        Task { await loadDetail(silent: true) }
                    }
                )
            }
        }
        .sheet(isPresented: $showAddBookmarkSheet) {
            if let detail {
                AddBookmarkSheet(
                    videoID: detail.id,
                    sourceVersion: detail.sourceVersion,
                    defaultPosition: detail.position,
                    onSaved: { bm in
                        self.detail?.bookmarks.append(bm)
                        self.detail?.bookmarks.sort { $0.startMs < $1.startMs }
                    }
                )
            }
        }
        .confirmationDialog(
            "选择移入废纸篓方式",
            isPresented: $showTrashStepOne,
            titleVisibility: .visible
        ) {
            Button("仅移除片库记录（保留 Mac 原文件）") {
                pendingTrashDeleteFile = false
            }
            Button("将原文件移入 Mac 废纸篓", role: .destructive) {
                pendingTrashDeleteFile = true
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("不会永久粉碎文件，仍可在控制台或 Mac 废纸篓恢复。")
        }
        .alert(
            pendingTrashDeleteFile == true ? "确认将原文件移入 Mac 废纸篓？" : "确认从片库中移除此记录？",
            isPresented: Binding(
                get: { pendingTrashDeleteFile != nil },
                set: { if !$0 { pendingTrashDeleteFile = nil } }
            )
        ) {
            Button("取消", role: .cancel) {
                pendingTrashDeleteFile = nil
            }
            Button(pendingTrashDeleteFile == true ? "移入 Mac 废纸篓" : "确认移除", role: .destructive) {
                if let deleteFile = pendingTrashDeleteFile {
                    pendingTrashDeleteFile = nil
                    executeTrash(deleteFile: deleteFile)
                }
            }
        } message: {
            if pendingTrashDeleteFile == true {
                Text("源文件将移入 Mac 系统废纸篓。")
            } else {
                Text("仅移除片库记录，原文件保留不变。")
            }
        }
        .alert("清除离线整片缓存？", isPresented: $showClearCacheConfirm) {
            Button("取消", role: .cancel) {}
            Button("清除缓存", role: .destructive) {
                proxy.clearCache(videoID: videoID)
                router.showToast("已清除本片本地缓存")
            }
        }
    }

    // MARK: - Header Poster / Fanart Stage

    private func headerPosterStage(_ detail: VideoDetailResponse) -> some View {
        let headerHeight: CGFloat = 390
        return GeometryReader { geo in
            let minY = geo.frame(in: .global).minY
            let pullOffset = minY > 0 ? -minY : 0
            let stretched = minY > 0 ? headerHeight + minY : headerHeight

            ZStack(alignment: .bottomLeading) {
                PinnedAsyncImage(
                    path: "/api/ios/v1/thumb/video/\(detail.id)?kind=thumb",
                    contentMode: .fill
                ) {
                    ZStack {
                        CinemaTheme.surfaceElevated
                        Image(systemName: "film")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                }
                .frame(width: geo.size.width, height: stretched)
                .clipped()
                .offset(y: pullOffset)

                CinemaTheme.heroBottomGradient
                    .frame(width: geo.size.width, height: stretched)
                    .offset(y: pullOffset)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if !detail.resolutionBadge.isEmpty {
                            metaBadge(detail.resolutionBadge, highlighted: true)
                        }
                        if detail.year > 0 {
                            metaBadge(String(detail.year))
                        }
                        if detail.duration > 0 {
                            metaBadge(detail.formattedDuration)
                        }
                        if detail.size > 0 {
                            metaBadge(detail.formattedSize)
                        }
                    }

                    Text(detail.effectiveTitle)
                        .font(CinemaTheme.heroTitle(26))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(3)

                    if !detail.originalTitle.isEmpty && detail.originalTitle != detail.effectiveTitle {
                        Text(detail.originalTitle)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(2)
                    }

                    if detail.position > 1 && !detail.isWatched && detail.duration > 0 {
                        let ratio = min(1, max(0, detail.position / detail.duration))
                        VStack(alignment: .leading, spacing: 4) {
                            CinemaProgressBar(progress: ratio, height: 3)
                            Text("上次观看至 \(MediaFormatting.durationString(seconds: detail.position)) · 播放 \(detail.playCount) 次")
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
        .frame(height: headerHeight)
    }

    private func metaBadge(_ text: String, highlighted: Bool = false) -> some View {
        Text(text)
            .font(CinemaTheme.metadata(11))
            .fontWeight(.semibold)
            .foregroundStyle(highlighted ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(CinemaTheme.surfaceElevated.opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(highlighted ? CinemaTheme.amber.opacity(0.35) : CinemaTheme.hairlineBright, lineWidth: 0.8)
            )
    }

    // MARK: - Action Deck

    private func actionDeck(_ detail: VideoDetailResponse) -> some View {
        let isResumable = detail.position > 1 && !detail.isWatched
        let playLabel = isResumable
            ? "继续播放 (\(MediaFormatting.durationString(seconds: detail.position)))"
            : "播放原片"

        return VStack(spacing: 12) {
            Button {
                router.playVideo(
                    id: detail.id,
                    title: detail.effectiveTitle,
                    sourceVersion: detail.sourceVersion,
                    startPosition: isResumable ? detail.position : 0,
                    duration: detail.duration,
                    macID: api.macID
                )
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .bold))
                    Text(playLabel)
                        .font(.system(size: 16, weight: .bold))
                }
                .foregroundStyle(CinemaTheme.canvas)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(CinemaTheme.amberGradient)
                .clipShape(Capsule())
                .shadow(color: CinemaTheme.amber.opacity(0.32), radius: 14, y: 4)
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    glassActionButton(
                        title: detail.isFavorite ? "已收藏" : "收藏",
                        icon: detail.isFavorite ? "heart.fill" : "heart",
                        tint: detail.isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary
                    ) {
                        toggleFavorite(detail)
                    }

                    glassActionButton(
                        title: detail.isWatched ? "已看" : "标为已看",
                        icon: detail.isWatched ? "checkmark.circle.fill" : "checkmark.circle",
                        tint: detail.isWatched ? CinemaTheme.emerald : CinemaTheme.inkPrimary
                    ) {
                        toggleWatched(detail)
                    }

                    glassActionButton(
                        title: "推到 Mac",
                        icon: "airplayvideo",
                        tint: CinemaTheme.inkPrimary
                    ) {
                        pushToMac(detail)
                    }

                    if detail.queueAvailable {
                        glassActionButton(
                            title: "加入待播",
                            icon: "text.badge.plus",
                            tint: CinemaTheme.inkPrimary
                        ) {
                            addToQueue(detail)
                        }
                    }

                    fullCachePill(detail)
                }
            }
        }
    }

    private func glassActionButton(
        title: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .cinemaPill(active: false)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func fullCachePill(_ detail: VideoDetailResponse) -> some View {
        let activeProgress = proxy.fullCacheProgress(videoID: detail.id)
        let isCached = proxy.isFullyCached(videoID: detail.id, version: detail.sourceVersion, totalSize: detail.size)

        if let progress = activeProgress, progress < 1.0 {
            Button {
                proxy.cancelFullCache(videoID: detail.id)
                router.showToast("已取消整片缓存")
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.18), lineWidth: 2.5)
                        Circle()
                            .trim(from: 0, to: CGFloat(max(0.02, progress)))
                            .stroke(CinemaTheme.amberBright, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 16, height: 16)

                    Text("缓存中 \(Int((progress * 100).rounded()))%")
                        .font(CinemaTheme.metadata(12.5))
                        .fontWeight(.semibold)
                        .foregroundStyle(CinemaTheme.amberBright)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .cinemaPill(active: false)
            }
            .buttonStyle(.plain)
        } else if isCached {
            Button {
                showClearCacheConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.icloud.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.emerald)
                    Text("已整片缓存")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.emerald)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .cinemaPill(active: false)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                proxy.startFullCache(videoID: detail.id, version: detail.sourceVersion, totalSize: detail.size)
                router.showToast("开始后台整片缓存")
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.amberBright)
                    Text("先缓存整片")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .cinemaPill(active: false)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 0–10 Half-Step Rating Deck

    private func ratingDeck(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("个人评分")
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                if draftRating > 0 {
                    Text(String(format: "%.1f / 10", draftRating))
                        .font(CinemaTheme.metadata(15))
                        .fontWeight(.bold)
                        .foregroundStyle(CinemaTheme.amberBright)
                    Button("清除") {
                        commitRating(0)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.leading, 6)
                } else if detail.rating > 0 {
                    Text("库评分 \(String(format: "%.1f", detail.rating))")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                } else {
                    Text("未评分")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }

            // 5 tactile half-step stars representing 0..10 (1.0 per half-star) + fine 0.5 slider
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { starIndex in
                    let starCeiling = Double(starIndex) * 2.0
                    let starHalf = starCeiling - 1.0
                    let fillIcon: String = {
                        if draftRating >= starCeiling { return "star.fill" }
                        if draftRating >= starHalf { return "star.leadinghalf.filled" }
                        return "star"
                    }()
                    Image(systemName: fillIcon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(draftRating >= starHalf ? CinemaTheme.amberBright : CinemaTheme.inkMuted)
                        .onTapGesture {
                            let target = abs(draftRating - starCeiling) < 0.01 ? starHalf : starCeiling
                            commitRating(target)
                        }
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        commitRating(max(0, draftRating - 0.5))
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        commitRating(min(10, draftRating + 0.5))
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(CinemaTheme.inkPrimary)
            }

            Slider(
                value: Binding(
                    get: { draftRating },
                    set: { newVal in
                        let rounded = (newVal * 2.0).rounded() / 2.0
                        draftRating = rounded
                    }
                ),
                in: 0...10,
                step: 0.5
            ) { editing in
                if !editing {
                    commitRating(draftRating)
                }
            }
            .tint(CinemaTheme.amber)
        }
        .padding(16)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - Synopsis & Metadata

    private func synopsisSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CinemaSectionHeader(
                title: "简介与资料",
                actionTitle: "编辑资料",
                actionIcon: "square.and.pencil"
            ) {
                showEditMetadataSheet = true
            }

            Text(detail.description.isEmpty ? "暂无简介" : detail.description)
                .font(.system(size: 14))
                .foregroundStyle(detail.description.isEmpty ? CinemaTheme.inkMuted : CinemaTheme.inkSecondary)
                .lineSpacing(5)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
    }

    // MARK: - AI Content Analysis

    @ViewBuilder
    private func contentAnalysisSection(_ detail: VideoDetailResponse) -> some View {
        if let analysis = detail.contentAnalysis, analysis.hasContent {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    CinemaSectionHeader(title: "AI 内容概览")
                    if analysis.isPartial {
                        metaBadge("部分覆盖")
                    } else if analysis.freshness == "stale_source" || analysis.freshness == "stale_subtitle" {
                        metaBadge("待更新")
                    }
                }

                if !analysis.oneLineSummary.isEmpty || !analysis.fullSummary.isEmpty {
                    let lead = analysis.oneLineSummary.isEmpty ? analysis.fullSummary : analysis.oneLineSummary
                    let hasExtraSummary = !analysis.fullSummary.isEmpty && analysis.fullSummary != lead
                    VStack(alignment: .leading, spacing: 10) {
                        Text(lead)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineSpacing(5)

                        if hasExtraSummary && showFullAnalysisSummary {
                            Divider().overlay(CinemaTheme.hairline)
                            Text(analysis.fullSummary)
                                .font(.system(size: 13.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .lineSpacing(5)
                        }

                        if hasExtraSummary {
                            Button(showFullAnalysisSummary ? "收起完整摘要" : "展开完整摘要") {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showFullAnalysisSummary.toggle()
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CinemaTheme.amberBright)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                }

                if !analysis.facets.isEmpty {
                    CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(analysis.facets) { facet in
                            Text(facet.value)
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(CinemaTheme.surfaceElevated)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                        }
                    }
                }

                if !analysis.highlights.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(analysis.highlights) { item in
                            Button {
                                router.playVideo(
                                    id: detail.id,
                                    title: detail.effectiveTitle,
                                    sourceVersion: detail.sourceVersion,
                                    startPosition: item.jumpSeconds,
                                    duration: detail.duration,
                                    macID: api.macID
                                )
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(item.formattedTime)
                                        .font(CinemaTheme.metadata(12))
                                        .foregroundStyle(CinemaTheme.amberBright)
                                        .frame(width: 48, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title.isEmpty ? item.description : item.title)
                                            .font(CinemaTheme.cardTitle(13.5))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(2)
                                        if !item.highlightReason.isEmpty {
                                            Text(item.highlightReason)
                                                .font(CinemaTheme.caption(11.5))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "play.circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                                .padding(12)
                                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tags

    private func tagsSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(
                title: "标签",
                actionTitle: "管理标签",
                actionIcon: "plus"
            ) {
                showTagManagerSheet = true
            }

            if detail.tags.isEmpty {
                Text("暂无标签")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkMuted)
            } else {
                CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(detail.tags) { tag in
                        CinemaTagChip(tag: tag, onTap: {
                            router.openLibraryFiltered(tagID: tag.id)
                        })
                    }
                }
            }
        }
    }

    // MARK: - People & Collections

    @ViewBuilder
    private func peopleAndCollectionsSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CinemaSectionHeader(
                title: "人物与作品集",
                actionTitle: "关联",
                actionIcon: "plus"
            ) {
                showLinkManagerSheet = true
            }
            .padding(.horizontal, 18)

            if detail.people.isEmpty && detail.collections.isEmpty {
                Text("暂无关联")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkMuted)
                    .padding(.horizontal, 18)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(detail.people) { person in
                            Button {
                                router.openPerson(person.id, macID: api.macID)
                            } label: {
                                HStack(spacing: 10) {
                                    PinnedAsyncImage(
                                        path: person.avatarPath.isEmpty ? "/api/ios/v1/thumb/person/\(person.id)" : person.avatarPath,
                                        contentMode: .fill
                                    ) {
                                        ZStack {
                                            CinemaTheme.surfaceHighlight
                                            Image(systemName: "person.fill")
                                                .foregroundStyle(CinemaTheme.inkMuted)
                                        }
                                    }
                                    .frame(width: 40, height: 40)
                                    .clipShape(Circle())

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(person.name)
                                            .font(CinemaTheme.cardTitle(13))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)
                                        Text(person.subtitle.isEmpty ? "人物" : person.subtitle)
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(detail.collections) { collection in
                            Button {
                                router.openCollection(collection.id, macID: api.macID)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "rectangle.stack.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(CinemaTheme.amber)
                                        .frame(width: 36, height: 36)
                                        .background(CinemaTheme.amber.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(collection.name)
                                            .font(CinemaTheme.cardTitle(13))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)
                                        Text(collection.subtitle.isEmpty ? "作品集" : collection.subtitle)
                                            .font(CinemaTheme.caption(11))
                                            .foregroundStyle(CinemaTheme.amberBright)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    // MARK: - Version & Play History

    @ViewBuilder
    private func versionAndHistorySection(_ detail: VideoDetailResponse) -> some View {
        if !detail.sourceVersion.isEmpty || !detail.history.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CinemaSectionHeader(title: "片源版本与动态")

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("当前版本", systemImage: "film.circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Spacer()
                        Text(detail.sourceVersion.isEmpty ? "默认版本" : detail.sourceVersion)
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }

                    HStack {
                        Label("累计放映", systemImage: "play.square")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Spacer()
                        Text("\(detail.playCount) 次")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }

                    if !detail.history.isEmpty {
                        Divider().background(CinemaTheme.hairline)
                        ForEach(detail.history.prefix(5), id: \.self) { entry in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(CinemaTheme.amber.opacity(0.6))
                                    .frame(width: 5, height: 5)
                                Text(entry)
                                    .font(CinemaTheme.caption(12))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                        }
                    }
                }
                .padding(14)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
            }
        }
    }

    // MARK: - Chapters & Bookmarks

    private func chaptersAndBookmarksSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(
                title: "章节与断点书签",
                actionTitle: "记书签",
                actionIcon: "bookmark.fill"
            ) {
                showAddBookmarkSheet = true
            }

            if detail.chapters.isEmpty && detail.bookmarks.isEmpty {
                Text("暂无章节或书签")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkMuted)
            } else {
                VStack(spacing: 8) {
                    ForEach(detail.bookmarks) { bm in
                        HStack(spacing: 12) {
                            Button {
                                router.playVideo(
                                    id: detail.id,
                                    title: detail.effectiveTitle,
                                    sourceVersion: detail.sourceVersion,
                                    startPosition: bm.startSeconds,
                                    duration: detail.duration,
                                    macID: api.macID
                                )
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(CinemaTheme.color(fromHex: bm.color))
                                        .frame(width: 8, height: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bm.title.isEmpty ? "书签 \(bm.formattedTime)" : bm.title)
                                            .font(CinemaTheme.cardTitle(13.5))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                        if !bm.note.isEmpty {
                                            Text(bm.note)
                                                .font(.system(size: 12))
                                                .foregroundStyle(CinemaTheme.inkSecondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                    Text(bm.formattedTime)
                                        .font(CinemaTheme.metadata(12))
                                        .foregroundStyle(CinemaTheme.amberBright)
                                }
                            }
                            .buttonStyle(.plain)

                            Button {
                                deleteBookmark(bm)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                    }

                    ForEach(detail.chapters) { ch in
                        Button {
                            router.playVideo(
                                id: detail.id,
                                title: detail.effectiveTitle,
                                sourceVersion: detail.sourceVersion,
                                startPosition: ch.startSeconds,
                                duration: detail.duration,
                                macID: api.macID
                            )
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "list.number")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                Text(ch.title)
                                    .font(CinemaTheme.cardTitle(13.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(ch.formattedTime)
                                    .font(CinemaTheme.metadata(12))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                            .padding(12)
                            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Watch Diary

    private func diarySection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(
                title: "观影笔记",
                actionTitle: "记一条笔记",
                actionIcon: "square.and.pencil"
            ) {
                showAddDiarySheet = true
            }

            if diaryEntries.isEmpty {
                Text("暂无观影笔记")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkMuted)
            } else {
                VStack(spacing: 10) {
                    ForEach(diaryEntries) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(entry.watchedDate.isEmpty ? "观影记录" : entry.watchedDate)
                                    .font(CinemaTheme.metadata(12))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                if entry.rewatch {
                                    Text("重温")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(CinemaTheme.canvas)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(CinemaTheme.amber)
                                        .clipShape(Capsule())
                                }
                                if entry.rating > 0 {
                                    CinemaRatingBadge(rating: entry.rating)
                                }
                                Spacer()
                                Button {
                                    deleteDiaryEntry(entry)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }

                            if !entry.note.isEmpty {
                                Text(entry.note)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .lineSpacing(4)
                            }
                        }
                        .padding(14)
                        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                    }
                }
            }
        }
    }

    // MARK: - Mac Remote Processing

    private func macRemoteProcessingSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CinemaSectionHeader(title: "Mac 远程处理")

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                remoteActionCard(
                    title: "生成字幕",
                    icon: "captions.bubble.fill"
                ) {
                    triggerMacTask(
                        taskKey: "subtitle",
                        action: "generate_subtitle",
                        params: ["video_id": "\(detail.id)"],
                        label: "生成字幕"
                    )
                }

                remoteActionCard(
                    title: "翻译字幕",
                    icon: "character.book.closed.fill"
                ) {
                    triggerMacTask(
                        taskKey: "subtitle",
                        action: "translate_subtitle",
                        params: ["video_id": "\(detail.id)"],
                        label: "翻译字幕"
                    )
                }

                remoteActionCard(
                    title: "视频超分",
                    icon: "wand.and.stars"
                ) {
                    triggerMacTask(
                        taskKey: "enhancement",
                        action: "enhance_video",
                        params: ["video_id": "\(detail.id)"],
                        label: "视频超分"
                    )
                }

                remoteActionCard(
                    title: "刷新技术信息",
                    icon: "arrow.clockwise.icloud.fill"
                ) {
                    triggerMacTask(
                        taskKey: "technical",
                        action: "technical_backfill",
                        params: ["video_id": "\(detail.id)"],
                        label: "刷新技术信息"
                    )
                }
            }
        }
    }

    private func remoteActionCard(
        title: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(CinemaTheme.amber)
                    .frame(width: 34, height: 34)
                    .background(CinemaTheme.amber.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                Text(title)
                    .font(CinemaTheme.cardTitle(13))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(11)
            .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Technical Stream Specs

    private func technicalInfoSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showTechSpecs.toggle()
                }
            } label: {
                HStack {
                    CinemaSectionHeader(title: "技术流信息")
                    Image(systemName: showTechSpecs ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }
            .buttonStyle(.plain)

            if showTechSpecs {
                VStack(spacing: 8) {
                    techRow("分辨率", detail.width > 0 && detail.height > 0 ? "\(detail.width) × \(detail.height)" : "未知")
                    techRow("视频编码", detail.codec.isEmpty ? "未知" : detail.codec.uppercased())
                    techRow("音频编码", detail.audioCodec.isEmpty ? "未知" : detail.audioCodec.uppercased())
                    techRow("帧率", detail.fps > 0 ? String(format: "%.2f fps", detail.fps) : "未知")
                    techRow("码率", detail.bitrate > 0 ? "\(detail.bitrate / 1000) kbps" : "未知")
                    techRow("文件大小", detail.formattedSize)
                    techRow("外挂字幕", detail.hasSubtitle ? "已就绪" : "暂无")
                    if !detail.path.isEmpty {
                        techRow("Mac 路径", detail.path)
                    }
                }
                .padding(14)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
            }
        }
    }

    private func techRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .frame(width: 72, alignment: .leading)
            Spacer()
            Text(value)
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    // MARK: - Similar & Recommendations

    @ViewBuilder
    private func similarSection(_ detail: VideoDetailResponse) -> some View {
        let merged = mergeSimilar(primary: detail.similar, extra: similarVideos)
        if !merged.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                CinemaSectionHeader(title: "相似影片")
                .padding(.horizontal, 18)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(merged) { card in
                            CinemaPosterCard(video: card, width: 120) {
                                router.openVideo(card.id, macID: api.macID)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    private func mergeSimilar(primary: [VideoCard], extra: [VideoCard]) -> [VideoCard] {
        var seen = Set<Int>([videoID])
        var result: [VideoCard] = []
        for item in primary + extra {
            if seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    // MARK: - Trash Section

    private func trashSection(_ detail: VideoDetailResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                showTrashStepOne = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .semibold))
                    Text("移入废纸篓")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(CinemaTheme.crimson)
                .padding(14)
                .background(CinemaTheme.crimson.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.crimson.opacity(0.3), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(isMutating)
        }
    }

    // MARK: - Skeleton

    private var detailLoadingSkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                CinemaShimmerBox()
                    .frame(height: 360)
                CinemaShimmerBox()
                    .frame(height: 48)
                    .clipShape(Capsule())
                    .padding(.horizontal, 18)
                CinemaShimmerBox()
                    .frame(height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD))
                    .padding(.horizontal, 18)
                CinemaShimmerBox()
                    .frame(height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD))
                    .padding(.horizontal, 18)
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    // MARK: - Network Mutations

    @MainActor
    private func loadDetail(silent: Bool) async {
        if !silent {
            isLoading = true
        }
        errorMessage = nil
        do {
            let fetched = try await api.fetchVideoDetail(id: videoID)
            self.detail = fetched
            self.draftRating = fetched.personalRating
            self.isLoading = false

            async let similarTask = try? api.fetchSimilarVideos(id: videoID, limit: 12)
            async let watchedTask = try? api.fetchWatched()
            if let extra = await similarTask {
                self.similarVideos = extra
            }
            if let watched = await watchedTask {
                self.diaryEntries = watched.entries.filter { $0.videoID == videoID }
            }
        } catch is CancellationError {
            isLoading = false
        } catch {
            isLoading = false
            if detail == nil {
                errorMessage = error.localizedDescription
            } else {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func toggleFavorite(_ detail: VideoDetailResponse) {
        let next = !detail.isFavorite
        self.detail?.isFavorite = next
        Task { @MainActor in
            do {
                try await api.patchVideo(id: detail.id, body: VideoPatchRequest(isFavorite: next))
                router.libraryRefreshToken += 1
            } catch {
                self.detail?.isFavorite = !next
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func toggleWatched(_ detail: VideoDetailResponse) {
        let next = !detail.isWatched
        self.detail?.isWatched = next
        Task { @MainActor in
            do {
                try await api.patchVideo(id: detail.id, body: VideoPatchRequest(isWatched: next))
                router.libraryRefreshToken += 1
            } catch {
                self.detail?.isWatched = !next
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func commitRating(_ value: Double) {
        let clamped = max(0, min(10, (value * 2.0).rounded() / 2.0))
        draftRating = clamped
        detail?.personalRating = clamped
        Task { @MainActor in
            do {
                try await api.patchVideo(id: videoID, body: VideoPatchRequest(personalRating: clamped))
                router.libraryRefreshToken += 1
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func saveMetadata(displayTitle: String, originalTitle: String, description: String, year: Int) {
        Task { @MainActor in
            do {
                try await api.patchVideo(
                    id: videoID,
                    body: VideoPatchRequest(
                        displayTitle: displayTitle,
                        originalTitle: originalTitle,
                        description: description,
                        year: year
                    )
                )
                router.showToast("已更新影片资料")
                router.libraryRefreshToken += 1
                await loadDetail(silent: true)
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func pushToMac(_ detail: VideoDetailResponse) {
        Task { @MainActor in
            do {
                try await api.remotePlay(videoID: detail.id)
                router.showToast("已推送《\(detail.effectiveTitle)》到 Mac 播放")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func addToQueue(_ detail: VideoDetailResponse) {
        Task { @MainActor in
            do {
                _ = try await api.editQueue(QueueEditRequest(action: "append_videos", videoIDs: [detail.id]))
                router.showToast("已加入 Mac 待播队列")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func deleteBookmark(_ bookmark: VideoBookmark) {
        Task { @MainActor in
            do {
                try await api.deleteBookmark(videoID: videoID, bookmarkID: bookmark.id, revision: bookmark.revision)
                detail?.bookmarks.removeAll { $0.id == bookmark.id }
                router.showToast("已删除书签")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func deleteDiaryEntry(_ entry: DiaryEntry) {
        Task { @MainActor in
            do {
                try await api.deleteDiary(id: entry.id, revision: entry.revision)
                diaryEntries.removeAll { $0.id == entry.id }
                router.showToast("已删除观影笔记")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func triggerMacTask(taskKey: String, action: String, params: [String: String], label: String) {
        Task { @MainActor in
            do {
                try await api.triggerTaskAction(TaskActionRequest(taskKey: taskKey, action: action, params: params))
                router.showToast("已通知 Mac 执行「\(label)」")
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func executeTrash(deleteFile: Bool) {
        guard let detail, !isMutating else { return }
        isMutating = true
        Task { @MainActor in
            defer { isMutating = false }
            do {
                try await api.trashVideo(id: detail.id, deleteFile: deleteFile, sourceVersion: detail.sourceVersion)
                router.markVideoDeleted(detail.id, macID: api.macID)
                router.showToast(deleteFile ? "已将原文件移入 Mac 废纸篓" : "已从片库移入回收站")
                dismiss()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Edit Metadata Sheet

private struct EditMetadataSheet: View {
    let detail: VideoDetailResponse
    let onSave: (String, String, String, Int) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var displayTitle: String
    @State private var originalTitle: String
    @State private var descriptionText: String
    @State private var yearText: String

    init(detail: VideoDetailResponse, onSave: @escaping (String, String, String, Int) -> Void) {
        self.detail = detail
        self.onSave = onSave
        _displayTitle = State(initialValue: detail.effectiveTitle)
        _originalTitle = State(initialValue: detail.originalTitle)
        _descriptionText = State(initialValue: detail.description)
        _yearText = State(initialValue: detail.year > 0 ? String(detail.year) : "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("片名与年份") {
                    TextField("显示名称", text: $displayTitle)
                    TextField("原片名", text: $originalTitle)
                    TextField("发行年份（如 2024）", text: $yearText)
                        .keyboardType(.numberPad)
                }

                Section("剧情简介") {
                    TextEditor(text: $descriptionText)
                        .frame(minHeight: 140)
                }
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.canvas)
            .navigationTitle("编辑影片资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let parsedYear = Int(yearText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? detail.year
                        onSave(
                            displayTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                            originalTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                            descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
                            parsedYear
                        )
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Tag Manager Sheet

private struct TagManagerSheet: View {
    let videoID: Int
    @State var assignedTags: [MediaTag]
    let onTagsChanged: ([MediaTag]) -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var allTags: [MediaTag] = []
    @State private var searchQuery: String = ""
    @State private var newTagName: String = ""
    @State private var selectedHex: String = "#E5A93C"
    @State private var isLoading: Bool = true
    @State private var isCreating: Bool = false

    private let colorPalette = ["#E5A93C", "#D97742", "#4CC28C", "#E2545D", "#5B9BD5", "#A78BFA"]

    private var filteredTags: [MediaTag] {
        let search = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let draft = newTagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let q = search.isEmpty ? draft : search
        if q.isEmpty { return allTags }
        return allTags.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("搜索或新建标签") {
                    TextField("输入关键词过滤或新建标签", text: $newTagName)
                        .autocorrectionDisabled()
                    HStack(spacing: 10) {
                        ForEach(colorPalette, id: \.self) { hex in
                            Circle()
                                .fill(CinemaTheme.color(fromHex: hex))
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white, lineWidth: selectedHex == hex ? 2 : 0)
                                )
                                .onTapGesture { selectedHex = hex }
                        }
                        Spacer()
                        Button(isCreating ? "创建中…" : "创建并添加") {
                            createAndAssignTag()
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(CinemaTheme.amber)
                        .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreating)
                    }
                }

                Section("全部标签") {
                    if isLoading {
                        ProgressView().tint(CinemaTheme.amber)
                    } else {
                        ForEach(filteredTags) { tag in
                            let assigned = assignedTags.contains(where: { $0.id == tag.id })
                            Button {
                                toggleTag(tag, currentlyAssigned: assigned)
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(CinemaTheme.color(fromHex: tag.color))
                                        .frame(width: 9, height: 9)
                                    Text(tag.name)
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    if assigned {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(CinemaTheme.amber)
                                    } else {
                                        Image(systemName: "circle")
                                            .foregroundStyle(CinemaTheme.inkMuted)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchQuery, prompt: "搜索标签")
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.canvas)
            .navigationTitle("管理影片标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
            .task {
                isLoading = true
                allTags = (try? await api.fetchTags()) ?? []
                isLoading = false
            }
        }
        .preferredColorScheme(.dark)
    }

    private func toggleTag(_ tag: MediaTag, currentlyAssigned: Bool) {
        Task { @MainActor in
            do {
                if currentlyAssigned {
                    try await api.removeVideoTag(videoID: videoID, tagID: tag.id)
                    assignedTags.removeAll { $0.id == tag.id }
                } else {
                    try await api.addVideoTag(videoID: videoID, tagID: tag.id)
                    assignedTags.append(tag)
                }
                onTagsChanged(assignedTags)
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func createAndAssignTag() {
        let trimmed = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isCreating else { return }
        isCreating = true
        Task { @MainActor in
            defer { isCreating = false }
            do {
                let created = try await api.createTag(name: trimmed, color: selectedHex, category: "")
                try await api.addVideoTag(videoID: videoID, tagID: created.id)
                allTags.insert(created, at: 0)
                assignedTags.append(created)
                newTagName = ""
                onTagsChanged(assignedTags)
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - People & Collections Link Sheet

private struct PeopleCollectionsManagerSheet: View {
    let videoID: Int
    @State var assignedPeople: [NamedRef]
    @State var assignedCollections: [NamedRef]
    let onChanged: () -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var segment: Int = 0
    @State private var query: String = ""
    @State private var people: [PersonItem] = []
    @State private var collections: [CollectionItem] = []
    @State private var isLoading: Bool = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("类型", selection: $segment) {
                    Text("人物").tag(0)
                    Text("作品集").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    if isLoading {
                        ProgressView().tint(CinemaTheme.amber)
                    } else if segment == 0 {
                        ForEach(filteredPeople) { person in
                            let linked = assignedPeople.contains(where: { $0.id == person.id })
                            Button {
                                togglePerson(person, linked: linked)
                            } label: {
                                HStack {
                                    Text(person.name)
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    Image(systemName: linked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(linked ? CinemaTheme.amber : CinemaTheme.inkMuted)
                                }
                            }
                        }
                    } else {
                        ForEach(filteredCollections) { col in
                            let linked = assignedCollections.contains(where: { $0.id == col.id })
                            Button {
                                toggleCollection(col, linked: linked)
                            } label: {
                                HStack {
                                    Text(col.name)
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    Image(systemName: linked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(linked ? CinemaTheme.amber : CinemaTheme.inkMuted)
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(CinemaTheme.canvas)
            .searchable(text: $query, prompt: "搜索名称")
            .navigationTitle("关联人物与作品集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
            .task {
                isLoading = true
                async let p = try? api.fetchPeople(limit: 200)
                async let c = try? api.fetchCollections(limit: 200)
                people = await p ?? []
                collections = await c ?? []
                isLoading = false
            }
        }
        .preferredColorScheme(.dark)
    }

    private var filteredPeople: [PersonItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return people }
        return people.filter { $0.name.lowercased().contains(q) || $0.alias.lowercased().contains(q) }
    }

    private var filteredCollections: [CollectionItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return collections }
        return collections.filter { $0.name.lowercased().contains(q) }
    }

    private func togglePerson(_ person: PersonItem, linked: Bool) {
        Task { @MainActor in
            do {
                if linked {
                    try await api.removeVideoPerson(videoID: videoID, personID: person.id)
                    assignedPeople.removeAll { $0.id == person.id }
                } else {
                    try await api.addVideoPerson(videoID: videoID, personID: person.id)
                    assignedPeople.append(NamedRef(id: person.id, name: person.name))
                }
                onChanged()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func toggleCollection(_ col: CollectionItem, linked: Bool) {
        Task { @MainActor in
            do {
                if linked {
                    try await api.removeVideoCollection(videoID: videoID, collectionID: col.id)
                    assignedCollections.removeAll { $0.id == col.id }
                } else {
                    try await api.addVideoCollection(videoID: videoID, collectionID: col.id)
                    assignedCollections.append(NamedRef(id: col.id, name: col.name))
                }
                onChanged()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Add Diary Note Sheet

private struct AddDiaryNoteSheet: View {
    let videoID: Int
    let videoTitle: String
    let defaultRating: Double
    let onSaved: () -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var watchedDate: Date = Date()
    @State private var rating: Double
    @State private var rewatch: Bool = false
    @State private var noteText: String = ""
    @State private var isSaving: Bool = false

    init(videoID: Int, videoTitle: String, defaultRating: Double, onSaved: @escaping () -> Void) {
        self.videoID = videoID
        self.videoTitle = videoTitle
        self.defaultRating = defaultRating
        self.onSaved = onSaved
        _rating = State(initialValue: defaultRating)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("观影日期与评分") {
                    DatePicker("日期", selection: $watchedDate, displayedComponents: .date)
                    Toggle("重温记录", isOn: $rewatch)
                    HStack {
                        Text("本次评分")
                        Spacer()
                        Text(rating > 0 ? String(format: "%.1f", rating) : "未评分")
                            .font(CinemaTheme.metadata(14))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                    Slider(value: $rating, in: 0...10, step: 0.5)
                        .tint(CinemaTheme.amber)
                }

                Section("观影感受") {
                    TextEditor(text: $noteText)
                        .frame(minHeight: 130)
                }
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.canvas)
            .navigationTitle("记观影笔记")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSaving ? "保存中…" : "保存") {
                        saveDiary()
                    }
                    .fontWeight(.bold)
                    .foregroundStyle(CinemaTheme.amber)
                    .disabled(isSaving)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func saveDiary() {
        guard !isSaving else { return }
        isSaving = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let dateString = formatter.string(from: watchedDate)

        Task { @MainActor in
            defer { isSaving = false }
            do {
                try await api.saveDiary(DiarySaveRequest(
                    videoID: videoID,
                    title: videoTitle,
                    watchedDate: dateString,
                    rating: rating > 0 ? rating : nil,
                    note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
                    rewatch: rewatch
                ))
                router.showToast("已保存观影笔记")
                onSaved()
                dismiss()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Add Bookmark Sheet

private struct AddBookmarkSheet: View {
    let videoID: Int
    let sourceVersion: String
    let defaultPosition: Double
    let onSaved: (VideoBookmark) -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var titleText: String = ""
    @State private var noteText: String = ""
    @State private var minutesInput: String = ""
    @State private var secondsInput: String = ""
    @State private var isSaving: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("时间点") {
                    HStack {
                        TextField("分", text: $minutesInput)
                            .keyboardType(.numberPad)
                        Text("分")
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        TextField("秒", text: $secondsInput)
                            .keyboardType(.numberPad)
                        Text("秒")
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }
                Section("书签内容") {
                    TextField("标题（可选）", text: $titleText)
                    TextField("备注说明（可选）", text: $noteText)
                }
            }
            .scrollContentBackground(.hidden)
            .background(CinemaTheme.canvas)
            .navigationTitle("新增断点书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSaving ? "保存中…" : "保存") {
                        saveBookmark()
                    }
                    .fontWeight(.bold)
                    .foregroundStyle(CinemaTheme.amber)
                    .disabled(isSaving)
                }
            }
            .onAppear {
                let total = max(0, Int(defaultPosition.rounded(.down)))
                minutesInput = String(total / 60)
                secondsInput = String(total % 60)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func saveBookmark() {
        guard !isSaving else { return }
        isSaving = true
        let mins = max(0, Int(minutesInput) ?? 0)
        let secs = max(0, min(59, Int(secondsInput) ?? 0))
        let totalSeconds = Double(mins * 60 + secs)
        let startMs = Int64((totalSeconds * 1000.0).rounded())
        let trimmedTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty
            ? "书签 \(MediaFormatting.durationString(seconds: totalSeconds))"
            : trimmedTitle

        Task { @MainActor in
            defer { isSaving = false }
            do {
                let saved = try await api.saveBookmark(
                    videoID: videoID,
                    body: BookmarkSaveRequest(
                        title: resolvedTitle,
                        note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
                        startMs: startMs,
                        sourceVersion: sourceVersion.isEmpty ? nil : sourceVersion
                    )
                )
                onSaved(saved)
                router.showToast("已记录书签")
                dismiss()
            } catch {
                router.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
