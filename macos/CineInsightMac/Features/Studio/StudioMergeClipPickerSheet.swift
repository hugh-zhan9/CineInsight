import AppKit
import SwiftUI

/// Reliably focuses the picker's search `NSTextField` once the modal overlay enters the key window,
/// preventing SwiftUI overlay transition animations from dropping `@FocusState` focus.
private struct PickerSearchFocusAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> AnchorNSView { AnchorNSView() }
    func updateNSView(_ nsView: AnchorNSView, context: Context) {}

    final class AnchorNSView: NSView {
        private var didRequestFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !didRequestFocus else { return }
            didRequestFocus = true
            DispatchQueue.main.async { [weak self] in
                guard let self, let win = self.window, let root = win.contentView else { return }
                let anchorRect = self.convert(self.bounds, to: nil)
                if let tf = Self.findClosestEditableTextField(in: root, toWindowRect: anchorRect) {
                    win.makeFirstResponder(tf)
                }
            }
        }

        private static func findClosestEditableTextField(in root: NSView, toWindowRect anchor: NSRect) -> NSTextField? {
            var best: (tf: NSTextField, dist: CGFloat)?
            func walk(_ view: NSView) {
                if let tf = view as? NSTextField, tf.isEditable, !tf.isHiddenOrHasHiddenAncestor {
                    let r = tf.convert(tf.bounds, to: nil)
                    let d = hypot(r.midX - anchor.midX, r.midY - anchor.midY)
                    if best == nil || d < best!.dist {
                        best = (tf, d)
                    }
                }
                for sub in view.subviews { walk(sub) }
            }
            walk(root)
            if let best, best.dist < 120 {
                return best.tf
            }
            return nil
        }
    }
}

/// Multi-select video picker sheet opened from the merge editor's trailing「添加片段…」card.
/// Reuses `api.queryVideos` with cursor pagination, disables already-present videos (no duplicates),
/// enforces the 500-clip cap, surfaces search/load-more errors visibly, and discards stale responses.
struct StudioMergeClipPickerSheet: View {
    let existingVideoIDs: Set<Int>
    let remainingCapacity: Int
    let onAddVideos: ([VideoCard]) -> Void
    let onCancel: () -> Void

    @Environment(AppState.self) private var appState

    @State private var query: String = ""
    @State private var results: [VideoCard] = []
    @State private var loadedKeyword: String? = nil
    @State private var totalCount: Int = 0
    @State private var nextCursor: String? = nil
    @State private var hasMore: Bool = false

    @State private var selectedVideosByID: [Int: VideoCard] = [:]
    @State private var selectedOrder: [Int] = []

    @State private var isLoading: Bool = true
    @State private var loadError: String? = nil
    @State private var isLoadingMore: Bool = false
    @State private var loadMoreError: String? = nil

    @State private var searchGeneration: Int = 0
    @State private var inFlightKeyword: String? = nil
    @State private var searchTask: Task<Void, Never>?
    @State private var loadMoreTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    private static let pageSize = 50

    private var selectedCount: Int { selectedOrder.count }
    private var slotsLeftAfterSelection: Int { max(0, remainingCapacity - selectedCount) }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Text("添加片段")
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                Text(verbatim: remainingCapacity > 0
                    ? "还可添加 \(String(slotsLeftAfterSelection)) 段（上限 \(String(StudioMergeLimits.maxSources))）"
                    : "已达 \(String(StudioMergeLimits.maxSources)) 段上限")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(remainingCapacity > 0 ? CinemaTheme.inkSecondary : CinemaTheme.crimson)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                TextField("搜索片库中的视频…", text: $query)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .focused($isSearchFocused)
                    .onSubmit {
                        triggerSearch(keyword: query, immediate: true)
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(
                ZStack {
                    CinemaTheme.surfaceElevated
                    PickerSearchFocusAnchor().allowsHitTesting(false)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(isSearchFocused ? CinemaTheme.hairlineBright : CinemaTheme.hairline, lineWidth: 1)
            )

            // Item 7: Always surface search failure visibly even when results from the same keyword exist.
            if let loadError, !results.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.crimson)
                    Text(verbatim: loadError)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(2)
                    Spacer()
                    StudioPillButton(title: "重试") {
                        triggerSearch(keyword: query, immediate: true)
                    }
                }
                .padding(10)
                .background(CinemaTheme.crimson.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            }

            Group {
                if let loadError, results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(verbatim: loadError)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                        StudioPillButton(title: "重试") {
                            triggerSearch(keyword: query, immediate: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else if isLoading && results.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载影片…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else if results.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "film")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Text("没有找到匹配的视频")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(results) { video in
                                candidateRow(video)
                            }
                            paginationFooter
                        }
                    }
                    .frame(height: 320)
                }
            }

            HStack(spacing: 10) {
                if selectedCount > 0 {
                    Text(verbatim: "已选 \(String(selectedCount)) 段")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                Spacer()
                StudioPillButton(title: "取消") {
                    cancelTasks()
                    onCancel()
                }
                StudioPrimaryButton(
                    title: selectedCount > 0 ? "添加 \(String(selectedCount)) 段" : "添加",
                    isDisabled: selectedCount == 0
                ) {
                    let chosen = selectedOrder.compactMap { selectedVideosByID[$0] }
                    cancelTasks()
                    onAddVideos(chosen)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(CinemaTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 28, y: 12)
        .onAppear {
            isSearchFocused = true
            triggerSearch(keyword: query, immediate: true)
        }
        .onChange(of: query) { _, newValue in
            triggerSearch(keyword: newValue, immediate: false)
        }
        .onDisappear {
            cancelTasks()
        }
    }

    @ViewBuilder
    private var paginationFooter: some View {
        if let loadMoreError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.crimson)
                Text(verbatim: loadMoreError)
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .lineLimit(1)
                Spacer()
                StudioPillButton(title: "重试") {
                    loadNextPage()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        } else if isLoadingMore {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在加载更多…")
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        } else if hasMore && nextCursor != nil {
            HStack {
                Spacer()
                StudioPillButton(title: "加载更多") {
                    loadNextPage()
                }
                Spacer()
            }
            .padding(.vertical, 6)
            .onAppear {
                loadNextPage()
            }
        } else if !results.isEmpty {
            let countLabel = totalCount > results.count
                ? "已加载 \(String(results.count)) / 共 \(String(totalCount)) 个视频"
                : "共 \(String(results.count)) 个视频"
            Text(verbatim: countLabel)
                .font(CinemaTheme.caption(11.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
    }

    private func candidateRow(_ video: VideoCard) -> some View {
        let alreadyAdded = existingVideoIDs.contains(video.id)
        let isSelected = selectedVideosByID[video.id] != nil
        let limitBlocked = !isSelected && slotsLeftAfterSelection <= 0
        let disabled = alreadyAdded || limitBlocked

        let resText: String = {
            if video.width > 0 && video.height > 0 {
                return StudioSpecFormatting.resolution(width: video.width, height: video.height)
            }
            return video.resolutionBadge
        }()

        return Button {
            guard !disabled else { return }
            toggleSelection(video)
        } label: {
            HStack(spacing: 12) {
                Color.clear
                    .frame(width: 96, height: 54)
                    .overlay {
                        RemoteAsyncImage(path: video.landscapeThumbPath, contentMode: .fill) {
                            ZStack {
                                CinemaTheme.surfaceElevated
                                Image(systemName: "film")
                                    .font(.system(size: 14))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    .clipped()

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: video.effectiveTitle)
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(alreadyAdded ? CinemaTheme.inkSecondary : CinemaTheme.inkPrimary)
                            .lineLimit(1)

                        if alreadyAdded {
                            Text("已在列表中")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 1.5)
                                .background(CinemaTheme.surfaceHighlight)
                                .clipShape(Capsule())
                        }
                    }

                    HStack(spacing: 10) {
                        if video.duration > 0 {
                            Text(verbatim: video.formattedDuration)
                        }
                        if !resText.isEmpty {
                            Text(verbatim: resText)
                        }
                        if video.size > 0 {
                            Text(verbatim: video.formattedSize)
                        }
                    }
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Spacer(minLength: 8)

                if alreadyAdded {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 16))
                        .foregroundStyle(CinemaTheme.inkMuted)
                } else {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 16))
                        .foregroundStyle(isSelected ? CinemaTheme.coral : CinemaTheme.inkSecondary)
                }
            }
            .padding(10)
            .background(isSelected ? CinemaTheme.coral.opacity(0.08) : CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(isSelected ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1.0)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggleSelection(_ video: VideoCard) {
        if selectedVideosByID[video.id] != nil {
            selectedVideosByID.removeValue(forKey: video.id)
            selectedOrder.removeAll { $0 == video.id }
        } else if slotsLeftAfterSelection > 0 {
            selectedVideosByID[video.id] = video
            selectedOrder.append(video.id)
        }
    }

    private func cancelTasks() {
        searchTask?.cancel()
        searchTask = nil
        inFlightKeyword = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        searchGeneration += 1
    }

    private func triggerSearch(keyword rawKeyword: String, immediate: Bool) {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !immediate && inFlightKeyword == keyword && searchTask != nil {
            return
        }
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        searchGeneration += 1
        let gen = searchGeneration
        inFlightKeyword = keyword

        isLoading = true
        loadError = nil
        isLoadingMore = false
        loadMoreError = nil
        nextCursor = nil
        hasMore = false

        searchTask = Task {
            defer {
                if gen == searchGeneration {
                    searchTask = nil
                    inFlightKeyword = nil
                }
            }
            if !immediate {
                try? await Task.sleep(for: .milliseconds(240))
            }
            guard gen == searchGeneration, !Task.isCancelled else { return }
            do {
                let resp = try await appState.api.queryVideos(
                    keyword: keyword,
                    collapseVersions: false,
                    cursor: nil,
                    limit: Self.pageSize
                )
                guard gen == searchGeneration, !Task.isCancelled else { return }
                results = resp.videos
                loadedKeyword = keyword
                totalCount = resp.total
                nextCursor = resp.nextCursor
                hasMore = resp.hasMore && resp.nextCursor != nil
                loadError = nil
                isLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard gen == searchGeneration, !Task.isCancelled else { return }
                // Never leave stale results from a DIFFERENT keyword masquerading as results for the failed search.
                if loadedKeyword != keyword {
                    results = []
                    loadedKeyword = nil
                    totalCount = 0
                }
                nextCursor = nil
                hasMore = false
                loadError = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func loadNextPage() {
        guard !isLoading, !isLoadingMore, hasMore, let cursor = nextCursor, !cursor.isEmpty else {
            return
        }
        let gen = searchGeneration
        let keyword = loadedKeyword ?? trimmedQuery
        isLoadingMore = true
        loadMoreError = nil

        loadMoreTask = Task {
            defer {
                if gen == searchGeneration {
                    loadMoreTask = nil
                    isLoadingMore = false
                }
            }
            do {
                let resp = try await appState.api.queryVideos(
                    keyword: keyword,
                    collapseVersions: false,
                    cursor: cursor,
                    limit: Self.pageSize
                )
                guard gen == searchGeneration, !Task.isCancelled else { return }
                let existing = Set(results.map(\.id))
                let fresh = resp.videos.filter { !existing.contains($0.id) }
                results.append(contentsOf: fresh)
                totalCount = max(totalCount, resp.total)
                nextCursor = resp.nextCursor
                hasMore = resp.hasMore && resp.nextCursor != nil && !fresh.isEmpty
                loadMoreError = nil
            } catch is CancellationError {
                return
            } catch {
                guard gen == searchGeneration, !Task.isCancelled else { return }
                loadMoreError = error.localizedDescription
            }
        }
    }
}
