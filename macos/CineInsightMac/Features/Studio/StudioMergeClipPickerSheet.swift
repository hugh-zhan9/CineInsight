import SwiftUI

/// Multi-select video picker sheet opened from the merge editor's trailing「添加片段…」card.
/// Reuses `api.queryVideos`, disables already-present videos (no duplicates), and enforces the 500-clip cap.
struct StudioMergeClipPickerSheet: View {
    let existingVideoIDs: Set<Int>
    let remainingCapacity: Int
    let onAddVideos: ([VideoCard]) -> Void
    let onCancel: () -> Void

    @Environment(AppState.self) private var appState

    @State private var query: String = ""
    @State private var results: [VideoCard] = []
    @State private var selectedVideosByID: [Int: VideoCard] = [:]
    @State private var selectedOrder: [Int] = []
    @State private var isLoading: Bool = true
    @State private var loadError: String?
    @State private var searchGeneration: Int = 0
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    private var selectedCount: Int { selectedOrder.count }
    private var slotsLeftAfterSelection: Int { max(0, remainingCapacity - selectedCount) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Text("添加片段")
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                Text(remainingCapacity > 0 ? "还可添加 \(slotsLeftAfterSelection) 段（上限 \(StudioMergeLimits.maxSources)）" : "已达 \(StudioMergeLimits.maxSources) 段上限")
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
            .background(CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                    .stroke(isSearchFocused ? CinemaTheme.hairlineBright : CinemaTheme.hairline, lineWidth: 1)
            )

            Group {
                if isLoading && results.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载影片…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 300)
                } else if let loadError, results.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(loadError)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                        StudioPillButton(title: "重试") {
                            triggerSearch(keyword: query, immediate: true)
                        }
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
                        }
                    }
                    .frame(height: 320)
                }
            }

            HStack(spacing: 10) {
                if selectedCount > 0 {
                    Text("已选 \(selectedCount) 段")
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                Spacer()
                StudioPillButton(title: "取消") {
                    cancelSearch()
                    onCancel()
                }
                StudioPrimaryButton(
                    title: selectedCount > 0 ? "添加 \(selectedCount) 段" : "添加",
                    isDisabled: selectedCount == 0
                ) {
                    let chosen = selectedOrder.compactMap { selectedVideosByID[$0] }
                    cancelSearch()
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
            cancelSearch()
        }
    }

    private func candidateRow(_ video: VideoCard) -> some View {
        let alreadyAdded = existingVideoIDs.contains(video.id)
        let isSelected = selectedVideosByID[video.id] != nil
        let limitBlocked = !isSelected && slotsLeftAfterSelection <= 0
        let disabled = alreadyAdded || limitBlocked

        let resText: String = {
            if video.width > 0 && video.height > 0 {
                return "\(video.width) × \(video.height)"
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
                        Text(video.effectiveTitle)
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
                            Text(video.formattedDuration)
                        }
                        if !resText.isEmpty {
                            Text(resText)
                        }
                        if video.size > 0 {
                            Text(video.formattedSize)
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

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
    }

    private func triggerSearch(keyword rawKeyword: String, immediate: Bool) {
        searchTask?.cancel()
        searchGeneration += 1
        let gen = searchGeneration
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        isLoading = true
        loadError = nil

        searchTask = Task {
            if !immediate {
                try? await Task.sleep(for: .milliseconds(240))
            }
            guard gen == searchGeneration, !Task.isCancelled else { return }
            do {
                let resp = try await appState.api.queryVideos(
                    keyword: keyword,
                    collapseVersions: false,
                    limit: 50
                )
                guard gen == searchGeneration, !Task.isCancelled else { return }
                results = resp.videos
                isLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard gen == searchGeneration, !Task.isCancelled else { return }
                loadError = error.localizedDescription
                isLoading = false
            }
        }
    }
}
