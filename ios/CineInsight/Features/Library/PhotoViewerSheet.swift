import SwiftUI

/// Full-screen Obsidian Cinema photo viewer with swipe paging, pinch/double-tap zoom,
/// HUD auto-hide, bottom filmstrip thumbnails, and metadata/tagging/trash actions.
struct PhotoViewerSheet: View {
    let initialImages: [ImageCard]
    let initialIndex: Int
    var onImagesChanged: (([ImageCard]) -> Void)? = nil
    var onCurrentImageChanged: ((ImageCard) -> Void)? = nil
    var onRequestMoreImages: (() async -> [ImageCard])? = nil

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var images: [ImageCard]
    @State private var currentIndex: Int
    @State private var showHUD: Bool = true
    @State private var isZoomed: Bool = false
    @State private var isLoadingMoreImages: Bool = false

    @State private var detail: ImageDetailResponse?
    @State private var isLoadingDetail: Bool = false
    @State private var showTagsSheet: Bool = false
    @State private var showInfoSheet: Bool = false
    @State private var showRatingSheet: Bool = false
    @State private var showTrashConfirm: Bool = false
    @State private var isBusy: Bool = false

    init(
        images: [ImageCard],
        initialIndex: Int = 0,
        onImagesChanged: (([ImageCard]) -> Void)? = nil,
        onCurrentImageChanged: ((ImageCard) -> Void)? = nil,
        onRequestMoreImages: (() async -> [ImageCard])? = nil
    ) {
        self.initialImages = images
        let clamped = images.isEmpty ? 0 : max(0, min(initialIndex, images.count - 1))
        self.initialIndex = clamped
        self.onImagesChanged = onImagesChanged
        self.onCurrentImageChanged = onCurrentImageChanged
        self.onRequestMoreImages = onRequestMoreImages
        _images = State(initialValue: images)
        _currentIndex = State(initialValue: clamped)
    }

    private var currentImage: ImageCard? {
        guard images.indices.contains(currentIndex) else { return nil }
        return images[currentIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if images.isEmpty {
                CinemaEmptyState(
                    icon: "photo",
                    title: "暂无图片",
                    message: "当前列表没有可预览的图片。",
                    actionTitle: "关闭"
                ) {
                    dismiss()
                }
            } else {
                TabView(selection: $currentIndex) {
                    ForEach(Array(images.enumerated()), id: \.element.id) { index, img in
                        ZoomableCinemaPhotoPage(
                            path: img.effectiveMediaPath,
                            isActive: index == currentIndex,
                            rotationDegrees: router.imageRotation(for: img.id),
                            onSingleTap: {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    showHUD.toggle()
                                }
                            },
                            onZoomStateChanged: { zoomed in
                                isZoomed = zoomed
                            }
                        )
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }

            if showHUD, let img = currentImage {
                VStack(spacing: 0) {
                    topHUD(img)
                    Spacer()
                    bottomHUD(img)
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!showHUD)
        .task(id: currentImage?.id) {
            if let img = currentImage {
                onCurrentImageChanged?(img)
            }
            await loadCurrentDetail()
            await prefetchMoreImagesIfNeeded()
        }
        .sheet(isPresented: $showTagsSheet) {
            if let img = currentImage {
                PhotoTagsEditorSheet(
                    imageID: img.id,
                    initialTags: detail?.tags ?? img.tags
                ) { updatedTags in
                    updateCurrentImage { card in
                        card.tags = updatedTags
                    }
                    if var currentDetail = detail, currentDetail.id == img.id {
                        currentDetail.tags = updatedTags
                        detail = currentDetail
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showInfoSheet) {
            if let img = currentImage {
                PhotoEXIFInfoSheet(image: img, detail: detail, isLoading: isLoadingDetail)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showRatingSheet) {
            if let img = currentImage {
                PhotoRatingSheet(currentRating: img.rating) { newRating in
                    Task { await setRating(newRating, for: img) }
                }
                .presentationDetents([.height(230)])
                .presentationDragIndicator(.visible)
            }
        }
        .confirmationDialog(
            "将图片移入 Mac 废纸篓？",
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("仅从片库移除（保留磁盘文件）") {
                if let img = currentImage {
                    Task { await trashCurrentImage(img, deleteFile: false) }
                }
            }
            Button("移入 Mac 废纸篓并移除", role: .destructive) {
                if let img = currentImage {
                    Task { await trashCurrentImage(img, deleteFile: true) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("可选择仅从析微影策片库移除记录，或同步将源文件移入 Mac 废纸篓。")
        }
    }

    // MARK: - HUD Chrome

    private func topHUD(_ img: ImageCard) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(img.title.isEmpty ? "图片 #\(img.id)" : img.title)
                        .font(CinemaTheme.cardTitle(14))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text("\(currentIndex + 1) / \(images.count)")
                            .font(CinemaTheme.metadata(11))
                            .foregroundStyle(CinemaTheme.amberBright)
                        if img.width > 0 && img.height > 0 {
                            Text("\(img.width)×\(img.height)")
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        if img.size > 0 {
                            Text(img.formattedSize)
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                }

                Spacer()

                if img.rating > 0 {
                    CinemaRatingBadge(rating: img.rating)
                }

                let angle = router.imageRotation(for: img.id)
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        _ = router.rotateImage90CW(img.id)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rotate.right")
                            .font(.system(size: 14, weight: .semibold))
                        if angle > 0 {
                            Text("\(angle)°")
                                .font(CinemaTheme.metadata(11))
                        }
                    }
                    .foregroundStyle(angle > 0 ? CinemaTheme.amberBright : CinemaTheme.inkPrimary)
                    .padding(.horizontal, angle > 0 ? 10 : 0)
                    .frame(minWidth: 36, minHeight: 36)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(angle > 0 ? CinemaTheme.amber.opacity(0.6) : CinemaTheme.hairlineBright, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .background(CinemaTheme.topChromeGradient)
    }

    private func bottomHUD(_ img: ImageCard) -> some View {
        VStack(spacing: 10) {
            if !img.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(img.tags) { tag in
                            CinemaTagChip(tag: tag)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if images.count > 1 {
                filmstrip
            }

            actionDock(img)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
        .padding(.top, 22)
        .background(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: CinemaTheme.canvas.opacity(0.75), location: 0.35),
                    .init(color: CinemaTheme.canvas.opacity(0.95), location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(images.enumerated()), id: \.element.id) { idx, thumb in
                        let selected = idx == currentIndex
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) {
                                currentIndex = idx
                            }
                        } label: {
                            PinnedAsyncImage(path: thumb.effectiveThumbPath, contentMode: .fill)
                                .frame(width: selected ? 44 : 36, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(selected ? CinemaTheme.amber : CinemaTheme.hairline, lineWidth: selected ? 2 : 1)
                                )
                                .opacity(selected ? 1.0 : 0.6)
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 52)
            .onChange(of: currentIndex) { _, newIdx in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(newIdx, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(currentIndex, anchor: .center)
            }
        }
    }

    private func actionDock(_ img: ImageCard) -> some View {
        HStack(spacing: 0) {
            dockButton(
                icon: img.isFavorite ? "heart.fill" : "heart",
                label: "收藏",
                tint: img.isFavorite ? CinemaTheme.crimson : CinemaTheme.inkPrimary
            ) {
                Task { await toggleFavorite(img) }
            }

            dockButton(
                icon: img.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                label: "点赞",
                tint: img.isLiked ? CinemaTheme.amberBright : CinemaTheme.inkPrimary
            ) {
                Task { await toggleLike(img) }
            }

            dockButton(
                icon: img.rating > 0 ? "star.fill" : "star",
                label: img.rating > 0 ? String(format: "%.1f", img.rating) : "评分",
                tint: img.rating > 0 ? CinemaTheme.amber : CinemaTheme.inkPrimary
            ) {
                showRatingSheet = true
            }

            dockButton(
                icon: "tag",
                label: "标签",
                tint: CinemaTheme.inkPrimary
            ) {
                showTagsSheet = true
            }

            dockButton(
                icon: "info.circle",
                label: "EXIF",
                tint: CinemaTheme.inkPrimary
            ) {
                showInfoSheet = true
            }

            dockButton(
                icon: "trash",
                label: "删除",
                tint: CinemaTheme.crimson
            ) {
                showTrashConfirm = true
            }
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .disabled(isBusy)
    }

    private func dockButton(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint)
                Text(label)
                    .font(CinemaTheme.caption(10))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func loadCurrentDetail() async {
        guard let img = currentImage else { return }
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        if let fetched = try? await api.fetchImageDetail(id: img.id) {
            detail = fetched
        }
    }

    private func prefetchMoreImagesIfNeeded() async {
        guard let onRequestMoreImages, !isLoadingMoreImages else { return }
        guard images.count - currentIndex <= 2 else { return }
        isLoadingMoreImages = true
        defer { isLoadingMoreImages = false }

        let incoming = await onRequestMoreImages()
        guard !incoming.isEmpty else { return }
        let existingIDs = Set(images.map(\.id))
        let fresh = incoming.filter { !existingIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }
        images.append(contentsOf: fresh)
        onImagesChanged?(images)
    }

    private func updateCurrentImage(_ transform: (inout ImageCard) -> Void) {
        guard images.indices.contains(currentIndex) else { return }
        transform(&images[currentIndex])
        onImagesChanged?(images)
    }

    private func toggleFavorite(_ img: ImageCard) async {
        let next = !img.isFavorite
        isBusy = true
        defer { isBusy = false }
        do {
            try await api.patchImage(id: img.id, body: ImagePatchRequest(isFavorite: next))
            updateCurrentImage { $0.isFavorite = next }
            if var d = detail, d.id == img.id {
                d.isFavorite = next
                detail = d
            }
            router.showToast(next ? "已加入收藏" : "已取消收藏")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func toggleLike(_ img: ImageCard) async {
        let next = !img.isLiked
        isBusy = true
        defer { isBusy = false }
        do {
            try await api.patchImage(id: img.id, body: ImagePatchRequest(isLiked: next))
            updateCurrentImage { $0.isLiked = next }
            if var d = detail, d.id == img.id {
                d.isLiked = next
                detail = d
            }
            router.showToast(next ? "已点赞" : "已取消点赞")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func setRating(_ rating: Double, for img: ImageCard) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await api.patchImage(id: img.id, body: ImagePatchRequest(rating: rating))
            updateCurrentImage { $0.rating = rating }
            if var d = detail, d.id == img.id {
                d.rating = rating
                detail = d
            }
            router.showToast(rating > 0 ? String(format: "已评分 %.1f ★", rating) : "已清除评分")
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func trashCurrentImage(_ img: ImageCard, deleteFile: Bool) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await api.trashImage(id: img.id, deleteFile: deleteFile)
            let removedIdx = currentIndex
            images.remove(at: removedIdx)
            onImagesChanged?(images)
            router.markImageDeleted(img.id)
            router.showToast(deleteFile ? "已移入 Mac 废纸篓" : "已从片库移除")
            if images.isEmpty {
                dismiss()
            } else {
                currentIndex = min(removedIdx, images.count - 1)
            }
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Zoomable Page

private struct ZoomableCinemaPhotoPage: View {
    let path: String
    let isActive: Bool
    let rotationDegrees: Int
    let onSingleTap: () -> Void
    let onZoomStateChanged: (Bool) -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            let isQuarterTurn = (rotationDegrees % 180) != 0
            let fittedWidth = isQuarterTurn ? geo.size.height : geo.size.width
            let fittedHeight = isQuarterTurn ? geo.size.width : geo.size.height

            ZStack {
                Color.black
                PinnedAsyncImage(path: path, contentMode: .fit) {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(CinemaTheme.amber)
                        Text("加载高清原图…")
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }
                .frame(width: fittedWidth, height: fittedHeight)
                .rotationEffect(.degrees(Double(rotationDegrees)))
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .contentShape(Rectangle())
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            let next = max(1.0, min(5.0, lastScale * value))
                            scale = next
                            onZoomStateChanged(next > 1.02)
                        }
                        .onEnded { _ in
                            if scale < 1.05 {
                                resetZoom()
                            } else {
                                lastScale = scale
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            guard scale > 1.05 else { return }
                            offset = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height
                            )
                        }
                        .onEnded { _ in
                            guard scale > 1.05 else { return }
                            lastOffset = offset
                        },
                    including: scale > 1.05 ? .all : .subviews
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                        if scale > 1.1 {
                            resetZoom()
                        } else {
                            scale = 2.5
                            lastScale = 2.5
                            offset = .zero
                            lastOffset = .zero
                            onZoomStateChanged(true)
                        }
                    }
                }
                .onTapGesture(count: 1) {
                    onSingleTap()
                }
            }
        }
        .onChange(of: isActive) { _, active in
            if !active && scale != 1.0 {
                resetZoom()
            }
        }
        .onChange(of: rotationDegrees) { _, _ in
            if scale != 1.0 || offset != .zero {
                resetZoom()
            }
        }
    }

    private func resetZoom() {
        withAnimation(.easeOut(duration: 0.2)) {
            scale = 1.0
            lastScale = 1.0
            offset = .zero
            lastOffset = .zero
            onZoomStateChanged(false)
        }
    }
}

// MARK: - Rating, Tags & EXIF Sheets

private struct PhotoRatingSheet: View {
    let currentRating: Double
    let onSelect: (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Double

    init(currentRating: Double, onSelect: @escaping (Double) -> Void) {
        self.currentRating = currentRating
        self.onSelect = onSelect
        _selected = State(initialValue: currentRating)
    }

    var body: some View {
        VStack(spacing: 18) {
            Text("图片评分")
                .font(CinemaTheme.sectionTitle(18))
                .foregroundStyle(CinemaTheme.inkPrimary)

            HStack(spacing: 14) {
                ForEach(1...5, id: \.self) { star in
                    Button {
                        selected = Double(star)
                        onSelect(Double(star))
                        dismiss()
                    } label: {
                        Image(systemName: selected >= Double(star) ? "star.fill" : "star")
                            .font(.system(size: 28))
                            .foregroundStyle(selected >= Double(star) ? CinemaTheme.amber : CinemaTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }

            if selected > 0 {
                Button("清除评分") {
                    onSelect(0)
                    dismiss()
                }
                .font(CinemaTheme.caption(13))
                .foregroundStyle(CinemaTheme.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CinemaTheme.canvas)
    }
}

private struct PhotoTagsEditorSheet: View {
    let imageID: Int
    let initialTags: [MediaTag]
    let onUpdated: ([MediaTag]) -> Void

    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var assignedTags: [MediaTag]
    @State private var allTags: [MediaTag] = []
    @State private var newTagName: String = ""
    @State private var isLoading: Bool = false

    init(imageID: Int, initialTags: [MediaTag], onUpdated: @escaping ([MediaTag]) -> Void) {
        self.imageID = imageID
        self.initialTags = initialTags
        self.onUpdated = onUpdated
        _assignedTags = State(initialValue: initialTags)
    }

    private var filteredAllTags: [MediaTag] {
        let q = newTagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return allTags }
        return allTags.filter { $0.name.lowercased().contains(q) }
    }

    private var exactTagMatch: MediaTag? {
        let q = newTagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        return allTags.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == q }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("已关联标签")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)

                        if assignedTags.isEmpty {
                            Text("暂未添加标签，点击下方标签即可关联")
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        } else {
                            CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                                ForEach(assignedTags) { tag in
                                    CinemaTagChip(tag: tag, removable: true) {
                                        Task { await toggleTag(tag) }
                                    } onRemove: {
                                        Task { await toggleTag(tag) }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .cinemaCard()

                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13))
                                .foregroundStyle(CinemaTheme.inkMuted)
                            TextField("搜索或新建标签…", text: $newTagName)
                                .font(.system(size: 14))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .autocorrectionDisabled()
                            if !newTagName.isEmpty {
                                Button {
                                    newTagName = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                                .stroke(CinemaTheme.hairline, lineWidth: 1)
                        )

                        Button(exactTagMatch != nil ? "添加标签" : "创建并添加") {
                            if let existing = exactTagMatch {
                                let alreadyAssigned = assignedTags.contains(where: { $0.id == existing.id })
                                if !alreadyAssigned {
                                    Task { await toggleTag(existing) }
                                }
                                newTagName = ""
                            } else {
                                Task { await createAndAssignTag() }
                            }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.amber)
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                        .disabled(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "全部标签" : "匹配标签")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Text("\(filteredAllTags.count)")
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(CinemaTheme.surfaceElevated)
                                .clipShape(Capsule())
                            Spacer()
                        }

                        if isLoading && allTags.isEmpty {
                            ProgressView().tint(CinemaTheme.amber)
                        } else if filteredAllTags.isEmpty {
                            Text("没有匹配的已有标签，点击右侧「创建并添加」即可新建。")
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        } else {
                            let assignedIDs = Set(assignedTags.map(\.id))
                            CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                                ForEach(filteredAllTags) { tag in
                                    let active = assignedIDs.contains(tag.id)
                                    Button {
                                        Task { await toggleTag(tag) }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(CinemaTheme.color(fromHex: tag.color))
                                                .frame(width: 6, height: 6)
                                            Text(tag.name)
                                                .font(.system(size: 12, weight: .medium))
                                            if active {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10, weight: .bold))
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .cinemaPill(active: active)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .cinemaCard()
                }
                .padding(16)
                .padding(.bottom, 40)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("图片标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(CinemaTheme.amber)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            isLoading = true
            defer { isLoading = false }
            if let tags = try? await api.fetchTags() {
                allTags = tags
            }
        }
    }

    private func toggleTag(_ tag: MediaTag) async {
        let exists = assignedTags.contains { $0.id == tag.id }
        do {
            if exists {
                try await api.removeImageTag(imageID: imageID, tagID: tag.id)
                assignedTags.removeAll { $0.id == tag.id }
            } else {
                try await api.addImageTag(imageID: imageID, tagID: tag.id)
                assignedTags.append(tag)
            }
            onUpdated(assignedTags)
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }

    private func createAndAssignTag() async {
        let trimmed = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let created = try await api.createTag(name: trimmed, color: "#E5A93C", category: "custom")
            allTags.insert(created, at: 0)
            try await api.addImageTag(imageID: imageID, tagID: created.id)
            assignedTags.append(created)
            newTagName = ""
            onUpdated(assignedTags)
        } catch {
            router.showToast(error.localizedDescription, isError: true)
        }
    }
}

private struct PhotoEXIFInfoSheet: View {
    let image: ImageCard
    let detail: ImageDetailResponse?
    let isLoading: Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if isLoading && detail == nil {
                        HStack {
                            Spacer()
                            ProgressView().tint(CinemaTheme.amber)
                            Spacer()
                        }
                        .padding(.vertical, 24)
                    }

                    infoSection("文件信息", rows: [
                        ("文件名", detail?.name ?? image.name),
                        ("格式", (detail?.format ?? image.format).uppercased()),
                        ("分辨率", "\(detail?.width ?? image.width) × \(detail?.height ?? image.height)"),
                        ("文件大小", detail?.formattedSize ?? image.formattedSize),
                        ("拍摄时间", detail?.takenAt.isEmpty == false ? (detail?.takenAt ?? "") : image.takenAt),
                        ("Mac 路径", detail?.path ?? ""),
                    ])

                    let camera = detail?.cameraModel ?? ""
                    let lens = detail?.lensModel ?? ""
                    let aperture = detail?.aperture ?? ""
                    let shutter = detail?.shutterSpeed ?? ""
                    let iso = detail?.iso ?? 0
                    infoSection("相机 EXIF", rows: [
                        ("相机型号", camera),
                        ("镜头", lens),
                        ("光圈", aperture),
                        ("快门速度", shutter),
                        ("ISO", iso > 0 ? "\(iso)" : ""),
                    ])

                    let lat = detail?.latitude ?? image.latitude
                    let lon = detail?.longitude ?? image.longitude
                    let locName = detail?.locationName ?? ""
                    if lat != nil || lon != nil || !locName.isEmpty {
                        let coordText: String = {
                            if let lat, let lon {
                                return String(format: "%.5f, %.5f", lat, lon)
                            }
                            return ""
                        }()
                        infoSection("地理位置", rows: [
                            ("地点", locName),
                            ("坐标", coordText),
                        ])
                    }

                    if let people = detail?.people, !people.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("出镜人物")
                                .font(CinemaTheme.cardTitle(14))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                                ForEach(people) { person in
                                    Text(person.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(CinemaTheme.amberBright)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(CinemaTheme.amber.opacity(0.14))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(14)
                        .cinemaCard()
                    }
                }
                .padding(16)
            }
            .background(CinemaTheme.canvas.ignoresSafeArea())
            .navigationTitle("EXIF 与元数据")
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

    @ViewBuilder
    private func infoSection(_ title: String, rows: [(String, String)]) -> some View {
        let visible = rows.filter { !$0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !visible.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                VStack(spacing: 8) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { idx, row in
                        HStack(alignment: .top, spacing: 12) {
                            Text(row.0)
                                .font(CinemaTheme.caption(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .frame(width: 72, alignment: .leading)
                            Text(row.1)
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if idx < visible.count - 1 {
                            Divider().overlay(CinemaTheme.hairline)
                        }
                    }
                }
            }
            .padding(14)
            .cinemaCard()
        }
    }
}
