import SwiftUI

/// Collapsible「可以合并的短视频」section embedded in `StudioHubView`.
/// Collapsed by default; expanding lists directories with clip count and total duration,
/// lets users adjust max duration, and opens `StudioMergePreviewSheet` to create merge drafts.
struct StudioMergeDiscoverySection: View {
    let api: APIClient
    let onDraftsCreated: ([EditProjectView]) -> Void

    private static let durationOptions: [(label: String, seconds: Double)] = [
        ("30 秒", 30),
        ("1 分钟", 60),
        ("3 分钟", 180),
        ("5 分钟", 300),
        ("10 分钟", 600),
    ]

    @State private var isExpanded: Bool = false
    @State private var maxDurationSeconds: Double = 60
    @State private var directories: [MergeDirectory] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?
    @State private var hasLoadedOnce: Bool = false
    @State private var previewDirectory: MergeDirectory?
    @State private var loadGeneration: Int = 0
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                isExpanded.toggle()
                if isExpanded && !hasLoadedOnce {
                    triggerDiscover()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .frame(width: 14)

                    Text("可以合并的短视频")
                        .font(CinemaTheme.cardTitle(13.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    if hasLoadedOnce && !directories.isEmpty {
                        Text(verbatim: "\(directories.count) 个目录")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }

                    Spacer()
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    // Max duration selector + refresh
                    HStack(spacing: 8) {
                        Text("单段最长")
                            .font(CinemaTheme.metadata(12))
                            .foregroundStyle(CinemaTheme.inkSecondary)

                        ForEach(Self.durationOptions, id: \.seconds) { option in
                            StudioChipButton(
                                title: option.label,
                                active: abs(maxDurationSeconds - option.seconds) < 0.1,
                                isDisabled: isLoading
                            ) {
                                guard abs(maxDurationSeconds - option.seconds) >= 0.1 else { return }
                                maxDurationSeconds = option.seconds
                                triggerDiscover()
                            }
                        }

                        Spacer()

                        StudioPillButton(
                            title: "刷新",
                            systemImage: "arrow.clockwise",
                            isDisabled: isLoading
                        ) {
                            triggerDiscover()
                        }
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在查找可以合并的短视频…")
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        .padding(.vertical, 16)
                    } else if let loadError {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(CinemaTheme.crimson)
                            Text(loadError)
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Spacer()
                            StudioPillButton(title: "重试") {
                                triggerDiscover()
                            }
                        }
                        .padding(10)
                        .background(CinemaTheme.crimson.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    } else if directories.isEmpty {
                        Text("没有找到符合条件的短视频目录")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .padding(.vertical, 10)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(directories) { dir in
                                HStack(spacing: 14) {
                                    Image(systemName: "folder")
                                        .font(.system(size: 14))
                                        .foregroundStyle(CinemaTheme.inkSecondary)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(dir.name.isEmpty ? "未命名目录" : dir.name)
                                            .font(CinemaTheme.cardTitle(13.5))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)

                                        Text(verbatim: "\(dir.videoCount) 段 · 总时长 \(MediaFormatting.durationString(seconds: dir.totalDurationSeconds))")
                                            .font(CinemaTheme.metadata(12))
                                            .foregroundStyle(CinemaTheme.inkSecondary)
                                    }

                                    Spacer()

                                    StudioPillButton(title: "查看分组…") {
                                        previewDirectory = dir
                                    }
                                }
                                .padding(.vertical, 10)

                                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                            }
                        }
                    }
                }
                .padding(.leading, 22)
            }
        }
        .onAppear {
            if isExpanded {
                triggerDiscover()
            }
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
            loadGeneration += 1
            isLoading = false
        }
        .sheet(item: $previewDirectory) { dir in
            StudioMergePreviewSheet(
                directory: dir,
                maxDurationSeconds: maxDurationSeconds,
                api: api,
                onCreated: { projects in
                    previewDirectory = nil
                    onDraftsCreated(projects)
                },
                onDismiss: {
                    previewDirectory = nil
                }
            )
        }
    }

    private func triggerDiscover() {
        loadTask?.cancel()
        loadGeneration += 1
        let gen = loadGeneration
        isLoading = true
        loadError = nil
        let targetDuration = maxDurationSeconds
        loadTask = Task {
            defer {
                if gen == loadGeneration {
                    loadTask = nil
                    isLoading = false
                }
            }
            do {
                let list = try await api.discoverMergeableShortVideos(
                    maxDurationSeconds: targetDuration,
                    minCount: 2
                )
                guard gen == loadGeneration, !Task.isCancelled else { return }
                directories = list
                hasLoadedOnce = true
            } catch is CancellationError {
                return
            } catch {
                guard gen == loadGeneration, !Task.isCancelled else { return }
                loadError = error.localizedDescription
            }
        }
    }
}

/// Pure display helpers for `StudioMergePreviewSheet` (unit-testable).
enum StudioMergePreviewFormatting {
    /// Appends human-readable frame rate (e.g. "25 帧/秒", never "25/1") to the group title when available.
    static func groupDisplayTitle(group: MergeGroupPreview) -> String {
        let base = !group.suggestedTitle.isEmpty ? group.suggestedTitle : group.label
        guard let fps = StudioSpecFormatting.frameRate(group.frameRate) else {
            return base
        }
        if base.isEmpty {
            return fps
        }
        if base.contains(fps) {
            return base
        }
        return "\(base) · \(fps)"
    }

    /// Formats the secondary spec line under a merge preview group title.
    /// Omits resolution when `displayTitle` already contains it; retains resolution otherwise.
    static func groupSubtitle(group: MergeGroupPreview, displayTitle: String? = nil) -> String {
        let title = displayTitle ?? groupDisplayTitle(group: group)
        var parts: [String] = ["\(String(group.videoIDs.count)) 段"]
        if group.totalDurationSeconds > 0 {
            parts.append(MediaFormatting.durationString(seconds: group.totalDurationSeconds))
        }
        if group.width > 0 && group.height > 0 {
            let compact = "\(String(group.width))×\(String(group.height))"
            let spaced = StudioSpecFormatting.resolution(width: group.width, height: group.height)
            let asciiX = "\(String(group.width))x\(String(group.height))"
            let titleHasResolution =
                title.contains(compact) ||
                title.contains(spaced) ||
                title.lowercased().contains(asciiX.lowercased())
            if !titleHasResolution {
                parts.append(compact)
            }
        }
        if group.totalSizeBytes > 0 {
            parts.append(MediaFormatting.fileSizeString(bytes: group.totalSizeBytes))
        }
        return parts.joined(separator: " · ")
    }

    /// Resolves ordered clip filenames belonging to `group` from the preview's `clips`.
    static func clipFileNames(for group: MergeGroupPreview, clips: [MergeClipInfo]) -> [String] {
        let clipMap = Dictionary(clips.map { ($0.videoID, $0) }, uniquingKeysWith: { first, _ in first })
        return group.videoIDs.map { vid in
            if let clip = clipMap[vid] {
                let name = clip.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
                let chapter = clip.chapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !chapter.isEmpty { return chapter }
            }
            return "视频 #\(vid)"
        }
    }
}

/// Preview & group selection modal for a short-video directory (`POST /merge/preview` -> `POST /merge/create`).
struct StudioMergePreviewSheet: View {
    let directory: MergeDirectory
    let maxDurationSeconds: Double
    let api: APIClient
    let onCreated: ([EditProjectView]) -> Void
    let onDismiss: () -> Void

    private static let sortOptions: [(value: String, label: String)] = [
        (VideoEditMergeSortBy.natural, "按文件名"),
        (VideoEditMergeSortBy.recordedAt, "按拍摄时间"),
        (VideoEditMergeSortBy.mtime, "按修改时间"),
        (VideoEditMergeSortBy.duration, "按时长"),
    ]

    private static let groupModeOptions: [(value: String, label: String)] = [
        (VideoEditMergeGroupMode.autoSpec, "按规格分组"),
        (VideoEditMergeGroupMode.orientation, "按方向分组"),
        (VideoEditMergeGroupMode.single, "全部一组"),
    ]

    @State private var sortBy: String = VideoEditMergeSortBy.natural
    @State private var groupMode: String = VideoEditMergeGroupMode.autoSpec
    @State private var preview: MergeDirectoryPreview?
    @State private var selectedGroupKeys: Set<String> = []
    @State private var expandedGroupKeys: Set<String> = []
    @State private var isLoading: Bool = true
    @State private var loadError: String?
    @State private var isCreating: Bool = false
    @State private var createError: String?
    @State private var previewTask: Task<Void, Never>?

    private var selectedGroups: [MergeGroupPreview] {
        guard let preview else { return [] }
        return preview.groups.filter { selectedGroupKeys.contains($0.groupKey) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(directory.name.isEmpty ? "目录分组预览" : directory.name)
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Spacer()
                Text("单段 ≤ \(MediaFormatting.durationString(seconds: maxDurationSeconds))")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }

            // Sort & Group Mode Controls
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("排序")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .frame(width: 32, alignment: .leading)
                    ForEach(Self.sortOptions, id: \.value) { opt in
                        StudioChipButton(
                            title: opt.label,
                            active: sortBy == opt.value,
                            isDisabled: isLoading || isCreating
                        ) {
                            guard sortBy != opt.value else { return }
                            sortBy = opt.value
                            loadPreview()
                        }
                    }
                }

                HStack(spacing: 6) {
                    Text("分组")
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .frame(width: 32, alignment: .leading)
                    ForEach(Self.groupModeOptions, id: \.value) { opt in
                        StudioChipButton(
                            title: opt.label,
                            active: groupMode == opt.value,
                            isDisabled: isLoading || isCreating
                        ) {
                            guard groupMode != opt.value else { return }
                            groupMode = opt.value
                            loadPreview()
                        }
                    }
                }
            }

            if let createError, !createError.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(CinemaTheme.crimson)
                    Text(createError)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }
                .padding(10)
                .background(CinemaTheme.crimson.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            }

            Group {
                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在分析目录视频规格并分组…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else if let loadError {
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 24))
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(loadError)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                        StudioPillButton(title: "重试") {
                            loadPreview()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else if let preview, !preview.groups.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView {
                            VStack(spacing: 8) {
                                ForEach(preview.groups) { group in
                                    groupRow(group, clips: preview.clips)
                                }
                            }
                        }
                        .frame(maxHeight: 280)

                        if !preview.ungroupedVideoIDs.isEmpty {
                            Text(verbatim: "另有 \(preview.ungroupedVideoIDs.count) 段单独视频未成组")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "film")
                            .font(.system(size: 22))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                        Text("该目录下没有可合并的视频分组")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                }
            }

            HStack(spacing: 10) {
                Spacer()
                StudioPillButton(title: "取消", isDisabled: isCreating, keyboardShortcut: .cancelAction) {
                    previewTask?.cancel()
                    onDismiss()
                }
                StudioPrimaryButton(
                    title: selectedGroups.count > 1 ? "建立 \(selectedGroups.count) 个合并草稿" : "建立合并草稿",
                    isDisabled: selectedGroups.isEmpty || isLoading,
                    isBusy: isCreating
                ) {
                    Task { await createSelectedDrafts() }
                }
            }
        }
        .padding(24)
        .frame(width: 560)
        .background(CinemaTheme.surface)
        .onAppear {
            loadPreview()
        }
        .onDisappear {
            previewTask?.cancel()
        }
    }

    private func groupRow(_ group: MergeGroupPreview, clips: [MergeClipInfo]) -> some View {
        let isSelected = selectedGroupKeys.contains(group.groupKey)
        let isExpanded = expandedGroupKeys.contains(group.groupKey)
        let title = StudioMergePreviewFormatting.groupDisplayTitle(group: group)
        let subtitle = StudioMergePreviewFormatting.groupSubtitle(group: group, displayTitle: title)
        let fileNames = isExpanded ? StudioMergePreviewFormatting.clipFileNames(for: group, clips: clips) : []

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Button {
                    if isSelected {
                        selectedGroupKeys.remove(group.groupKey)
                    } else {
                        selectedGroupKeys.insert(group.groupKey)
                    }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 14))
                            .foregroundStyle(isSelected ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)
                            .padding(.top, 2)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: title)
                                .font(CinemaTheme.cardTitle(13.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(1)

                            Text(verbatim: subtitle)
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }

                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isCreating)

                Button {
                    if isExpanded {
                        expandedGroupKeys.remove(group.groupKey)
                    } else {
                        expandedGroupKeys.insert(group.groupKey)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isExpanded ? "收起" : "查看文件")
                            .font(CinemaTheme.caption(11.5))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(CinemaTheme.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(isCreating)
            }
            .padding(10)

            if isExpanded && !fileNames.isEmpty {
                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(fileNames.enumerated()), id: \.offset) { idx, fileName in
                        HStack(spacing: 8) {
                            Text(verbatim: "\(idx + 1).")
                                .font(CinemaTheme.metadata(11))
                                .foregroundStyle(CinemaTheme.inkMuted)
                                .frame(width: 24, alignment: .trailing)
                            Text(verbatim: fileName)
                                .font(CinemaTheme.metadata(11.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .background(isSelected ? CinemaTheme.coral.opacity(0.08) : CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                .stroke(isSelected ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: 1)
        )
    }

    private func loadPreview() {
        previewTask?.cancel()
        isLoading = true
        loadError = nil
        createError = nil
        expandedGroupKeys = []
        let targetSort = sortBy
        let targetGroupMode = groupMode
        previewTask = Task {
            do {
                let result = try await api.previewMergeDirectory(
                    dirID: directory.dirID,
                    maxDurationSeconds: maxDurationSeconds,
                    sortBy: targetSort,
                    groupMode: targetGroupMode
                )
                guard !Task.isCancelled else { return }
                preview = result
                selectedGroupKeys = Set(result.groups.map(\.groupKey))
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                loadError = error.localizedDescription
            }
            isLoading = false
        }
    }

    private func createSelectedDrafts() async {
        guard let preview, !selectedGroups.isEmpty, !isCreating else { return }
        isCreating = true
        createError = nil
        defer { isCreating = false }

        let clipMap = Dictionary(preview.clips.map { ($0.videoID, $0) }, uniquingKeysWith: { first, _ in first })
        let specs: [BatchMergeGroupSpec] = selectedGroups.map { group in
            var chapters: [Int: String] = [:]
            for vid in group.videoIDs {
                if let clip = clipMap[vid], !clip.chapterTitle.isEmpty {
                    chapters[vid] = clip.chapterTitle
                }
            }
            return BatchMergeGroupSpec(
                title: group.suggestedTitle.isEmpty ? group.label : group.suggestedTitle,
                outputBaseName: group.suggestedOutputName,
                mode: group.suggestedMode.isEmpty ? VideoEditMode.precise : group.suggestedMode,
                videoIDs: group.videoIDs,
                chapterTitles: chapters,
                specSourceVideoID: group.videoIDs.first ?? 0,
                writeChapters: true,
                inheritTags: true,
                inheritCollections: true
            )
        }

        do {
            let projects = try await api.createBatchMergeProjects(groups: specs)
            onCreated(projects)
        } catch is CancellationError {
            return
        } catch {
            createError = error.localizedDescription
        }
    }
}
