import SwiftUI

struct StudioHDPickerCandidate: Identifiable, Equatable, Sendable {
    var id: Int { video.id }
    let video: VideoCard
    let isSameVersionGroup: Bool
}

/// Pure ranking & validation helpers for the HD replacement video picker (unit-testable).
enum StudioHDPickerLogic {
    /// Generates progressively shortened keywords for automatic prefill search when the full title
    /// yields no other candidate videos. Splits on whitespace, dots, underscores, hyphens, and brackets,
    /// stopping at the first token. Never used for user-typed manual queries.
    static func prefillSearchFallbackQueries(for rawTitle: String) -> [String] {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [""] }

        let separators = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "._-·/\\,，()[]{}（）【】「」《》—–")
        )
        let closingForOpening: [Character: Character] = [
            "(": ")", "[": "]", "{": "}",
            "（": "）", "【": "】", "「": "」", "《": "》",
        ]

        var tokenRanges: [Range<String.Index>] = []
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex {
            while idx < trimmed.endIndex, trimmed[idx].unicodeScalars.allSatisfy({ separators.contains($0) }) {
                idx = trimmed.index(after: idx)
            }
            let start = idx
            while idx < trimmed.endIndex, !trimmed[idx].unicodeScalars.allSatisfy({ separators.contains($0) }) {
                idx = trimmed.index(after: idx)
            }
            if start < idx {
                tokenRanges.append(start..<idx)
            }
        }

        guard !tokenRanges.isEmpty else { return [trimmed] }

        var queries: [String] = [trimmed]
        func appendUnique(_ q: String) {
            let clean = q.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, queries.last != clean else { return }
            queries.append(clean)
        }

        if tokenRanges.count > 1 {
            for keepCount in stride(from: tokenRanges.count - 1, through: 1, by: -1) {
                var endIdx = tokenRanges[keepCount - 1].upperBound
                if endIdx < trimmed.endIndex {
                    let nextChar = trimmed[endIdx]
                    let prefixSoFar = trimmed[..<endIdx]
                    if let matchingOpen = closingForOpening.first(where: { $0.value == nextChar })?.key,
                       prefixSoFar.contains(matchingOpen) {
                        endIdx = trimmed.index(after: endIdx)
                    }
                }
                appendUnique(String(trimmed[..<endIdx]))
            }
        }

        let firstToken = String(trimmed[tokenRanges[0]])
        appendUnique(firstToken)
        return queries
    }

    /// Excludes `currentVideoID`, puts same-version-group members first, then deduplicated search results.
    static func candidates(
        currentVideoID: Int,
        versionGroupMembers: [VideoCard],
        searchResults: [VideoCard]
    ) -> [StudioHDPickerCandidate] {
        var result: [StudioHDPickerCandidate] = []
        var seen: Set<Int> = [currentVideoID]

        for member in versionGroupMembers where !seen.contains(member.id) {
            seen.insert(member.id)
            result.append(StudioHDPickerCandidate(video: member, isSameVersionGroup: true))
        }
        for video in searchResults where !seen.contains(video.id) {
            seen.insert(video.id)
            result.append(StudioHDPickerCandidate(video: video, isSameVersionGroup: false))
        }
        return result
    }

    /// Non-blocking warnings shown when the selected candidate has non-higher resolution or very different duration.
    static func warnings(longVideo: VideoCard, hdVideo: VideoCard) -> [String] {
        var notices: [String] = []

        if hdVideo.height > 0 && longVideo.height > 0 && hdVideo.height <= longVideo.height {
            let hdSpec = hdVideo.width > 0 ? "\(hdVideo.width)×\(hdVideo.height)" : "\(hdVideo.height)p"
            let longSpec = longVideo.width > 0 ? "\(longVideo.width)×\(longVideo.height)" : "\(longVideo.height)p"
            notices.append("所选视频分辨率（\(hdSpec)）不高于当前片（\(longSpec)），仍可继续。")
        }

        if hdVideo.duration > 0 && longVideo.duration > 0 {
            let maxDur = max(hdVideo.duration, longVideo.duration)
            let diffRatio = abs(hdVideo.duration - longVideo.duration) / maxDur
            if diffRatio > 0.25 {
                notices.append("所选视频时长（\(hdVideo.formattedDuration)）与当前片（\(longVideo.formattedDuration)）相差较大，请确认是否为同一影片。")
            }
        }

        return notices
    }
}

/// Picker sheet opened from video context menu or detail view via「换成高清画面…」.
struct StudioHDPickerSheet: View {
    let longVideo: VideoCard
    let onSelectHD: (VideoCard) -> Void
    let onCancel: () -> Void

    @Environment(AppState.self) private var appState

    @State private var query: String
    @State private var versionGroupMembers: [VideoCard] = []
    @State private var searchResults: [VideoCard] = []
    @State private var selectedVideoID: Int?
    @State private var isLoading: Bool = true
    @State private var loadError: String?
    @State private var searchGeneration: Int = 0
    @State private var searchTask: Task<Void, Never>?
    @State private var versionGroupTask: Task<Void, Never>?
    @State private var programmaticQueryUpdate: String?
    @FocusState private var isSearchFocused: Bool

    init(
        longVideo: VideoCard,
        onSelectHD: @escaping (VideoCard) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.longVideo = longVideo
        self.onSelectHD = onSelectHD
        self.onCancel = onCancel
        self._query = State(initialValue: longVideo.effectiveTitle)
    }

    private var candidates: [StudioHDPickerCandidate] {
        StudioHDPickerLogic.candidates(
            currentVideoID: longVideo.id,
            versionGroupMembers: versionGroupMembers,
            searchResults: searchResults
        )
    }

    private var selectedVideo: VideoCard? {
        guard let selectedVideoID else { return nil }
        return candidates.first(where: { $0.id == selectedVideoID })?.video
    }

    private var selectionWarnings: [String] {
        guard let selectedVideo else { return [] }
        return StudioHDPickerLogic.warnings(longVideo: longVideo, hdVideo: selectedVideo)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text("选择高清画面来源")
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                Text(longVideo.effectiveTitle)
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .lineLimit(1)
            }

            // Pre-filled search field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                TextField("搜索片库中的高清版本…", text: $query)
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

            // Candidate list
            Group {
                if isLoading && candidates.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在搜索影片…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else if let loadError, candidates.isEmpty {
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
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else if candidates.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "film")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Text("没有找到其他可选视频")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(candidates) { candidate in
                                candidateRow(candidate)
                            }
                        }
                    }
                    .frame(height: 300)
                }
            }

            // Warnings for resolution / duration mismatch (non-blocking)
            if !selectionWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(selectionWarnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.coralBright)
                                .padding(.top, 1)
                            Text(warning)
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(CinemaTheme.coral.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    }
                }
            }

            // Footer: Cancel left, Primary CTA right
            HStack(spacing: 10) {
                Spacer()
                StudioPillButton(title: "取消", keyboardShortcut: .cancelAction) {
                    if let ev = NSApp.currentEvent, ev.type == .keyDown,
                       let editor = (ev.window?.firstResponder ?? NSApp.keyWindow?.firstResponder) as? NSTextView,
                       editor.hasMarkedText() {
                        editor.insertText("", replacementRange: editor.markedRange())
                        return
                    }
                    cancelTasks()
                    onCancel()
                }
                StudioPrimaryButton(
                    title: "继续",
                    isDisabled: selectedVideo == nil
                ) {
                    if let selectedVideo {
                        cancelTasks()
                        onSelectHD(selectedVideo)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(CinemaTheme.surface)
        .onAppear {
            isSearchFocused = true
            startVersionGroupLoad()
            triggerPrefillSearch(rawTitle: query)
        }
        .onChange(of: query) { _, newValue in
            if programmaticQueryUpdate == newValue {
                programmaticQueryUpdate = nil
                return
            }
            programmaticQueryUpdate = nil
            triggerSearch(keyword: newValue, immediate: false)
        }
        .onDisappear {
            cancelTasks()
        }
    }

    private func candidateRow(_ candidate: StudioHDPickerCandidate) -> some View {
        let video = candidate.video
        let isSelected = selectedVideoID == video.id
        let resText: String = {
            if video.width > 0 && video.height > 0 {
                let badge = video.resolutionBadge
                return badge.isEmpty ? "\(video.width)×\(video.height)" : "\(video.width)×\(video.height) (\(badge))"
            }
            return video.resolutionBadge
        }()

        return Button {
            selectedVideoID = video.id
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
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)

                        if candidate.isSameVersionGroup {
                            Text("同版本组")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.coralBright)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 1.5)
                                .background(CinemaTheme.coral.opacity(0.14))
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

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? CinemaTheme.coral : CinemaTheme.inkSecondary)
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
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func cancelTasks() {
        searchTask?.cancel()
        searchTask = nil
        searchGeneration += 1
        versionGroupTask?.cancel()
        versionGroupTask = nil
    }

    private func startVersionGroupLoad() {
        versionGroupTask?.cancel()
        let videoID = longVideo.id
        versionGroupTask = Task {
            if let detail = try? await appState.api.fetchVideoDetail(id: videoID),
               !Task.isCancelled,
               let vg = detail.versionGroup {
                versionGroupMembers = vg.members
                    .filter { $0.videoID != videoID }
                    .map { $0.toVideoCard() }
            }
        }
    }

    private func triggerPrefillSearch(rawTitle: String) {
        searchTask?.cancel()
        searchGeneration += 1
        let gen = searchGeneration
        let fallbackQueries = StudioHDPickerLogic.prefillSearchFallbackQueries(for: rawTitle)
        let currentID = longVideo.id
        isLoading = true
        loadError = nil

        searchTask = Task {
            for (index, candidateKeyword) in fallbackQueries.enumerated() {
                guard gen == searchGeneration, !Task.isCancelled else { return }
                do {
                    let res = try await appState.api.queryVideos(
                        keyword: candidateKeyword,
                        collapseVersions: false,
                        limit: 40
                    )
                    guard gen == searchGeneration, !Task.isCancelled else { return }
                    let hasOtherCandidate = res.videos.contains { $0.id != currentID }
                    let isLast = (index == fallbackQueries.count - 1)
                    if hasOtherCandidate || isLast {
                        if query != candidateKeyword {
                            programmaticQueryUpdate = candidateKeyword
                            query = candidateKeyword
                        }
                        searchResults = res.videos
                        isLoading = false
                        return
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard gen == searchGeneration, !Task.isCancelled else { return }
                    loadError = error.localizedDescription
                    isLoading = false
                    return
                }
            }
        }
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
                let res = try await appState.api.queryVideos(
                    keyword: keyword,
                    collapseVersions: false,
                    limit: 40
                )
                guard gen == searchGeneration, !Task.isCancelled else { return }
                searchResults = res.videos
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
